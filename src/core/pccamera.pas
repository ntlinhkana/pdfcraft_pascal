unit pccamera;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase, pcdocument, pcscanclean;

type
  TCameraPoint = packed record
    X, Y: Double;
  end;
  TCameraQuad = array[0..3] of TCameraPoint;
  TCameraLook = (clOriginal, clColour, clGreyscale, clBlackWhite);

function CameraLook(const Name: string): TCameraLook;
function CameraInset(const Size: TPageSize): TCameraQuad;
function CameraPreview(Doc: TPdfDocument; Page: Integer; Cancel: TScanCleanCancelled;
  out Corners: TCameraQuad; out Detected: Boolean): TPixels;
function EnhanceCameraPage(Doc: TPdfDocument; Page: Integer; var Corners: TCameraQuad;
  AutoDetect: Boolean; Look: TCameraLook; Level: Integer; Cancel: TScanCleanCancelled = nil): TBytes;

implementation

uses Math, Types, pcgeometry, pcqpdf, pcqpdfapi, pcpages, pcrenderpipe;

const
  MaxCameraPixels = 32000000;
  MaxCameraDimension = 32768;
  MaxCameraScale = 600 / 72;
  PreviewSide = 1200;

type
  TCameraImage = packed record
    Width, Height, Bits, Components: LongWord;
  end;

procedure CameraCancelled(Cancel: TScanCleanCancelled);
begin
  if Assigned(Cancel) and Cancel() then raise EPdfScanCancelled.Create('Camera enhancement cancelled');
end;

function CameraLook(const Name: string): TCameraLook;
begin
  case Name of
    'original': Result := clOriginal;
    'colour': Result := clColour;
    'greyscale': Result := clGreyscale;
    'bw': Result := clBlackWhite;
    else raise EPdf.Create('Choose original, colour, greyscale, or bw for the camera image');
  end;
end;

function CameraRaster(Doc: TPdfDocument; Page: Integer; const Size: TPageSize;
  Scale: Double; Renderer: TPdfRenderClient): TPixels;
var
  W, H: Integer;
begin
  if (Size.Width <= 0) or (Size.Height <= 0) then raise EPdf.Create('Invalid camera page size');
  Scale := Min(Scale, Min(MaxCameraDimension / Max(Size.Width, Size.Height),
    Sqrt(MaxCameraPixels / (Size.Width * Size.Height))));
  W := Max(2, Trunc(Size.Width * Scale));
  H := Max(2, Trunc(Size.Height * Scale));
  try
    Result := Renderer.Render(Doc.Bytes, Doc.Password, Page, W, H, 0, Types.Rect(0, 0, W, H), False);
  except
    on E: EPdfRenderCancelled do raise EPdfScanCancelled.Create('Camera enhancement cancelled');
  end;
end;

function CameraInset(const Size: TPageSize): TCameraQuad;
begin
  Result[0].X := Size.Width * 0.05;
  Result[0].Y := Size.Height * 0.05;
  Result[1].X := Size.Width * 0.95;
  Result[1].Y := Result[0].Y;
  Result[2].X := Result[1].X;
  Result[2].Y := Size.Height * 0.95;
  Result[3].X := Result[0].X;
  Result[3].Y := Result[2].Y;
end;

function FindCameraEdges(Doc: TPdfDocument; Page: Integer; const Size: TPageSize;
  Renderer: TPdfRenderClient; Cancel: TScanCleanCancelled;
  out Corners: TCameraQuad; out Detected: Boolean): TPixels;
var
  Reply: RawByteString;
  I: Integer;
begin
  Result := CameraRaster(Doc, Page, Size,
    Min(MaxCameraScale, PreviewSide / Max(1, Max(Size.Width, Size.Height))), Renderer);
  Reply := ProcessCameraImage(Result, cioDetect, 0, 0, '', Cancel);
  if (Reply <> '') and (Length(Reply) <> SizeOf(Corners)) then
    raise EPdf.Create('The scan image worker returned invalid corners');
  Detected := Reply <> '';
  if Detected then
  begin
    Move(Reply[1], Corners, SizeOf(Corners));
    for I := 0 to 3 do
    begin
      Corners[I].X := EnsureRange(Corners[I].X * Size.Width / Result.Width, 0, Size.Width);
      Corners[I].Y := EnsureRange(Corners[I].Y * Size.Height / Result.Height, 0, Size.Height);
    end;
  end
  else Corners := CameraInset(Size);
end;

function CameraPreview(Doc: TPdfDocument; Page: Integer; Cancel: TScanCleanCancelled;
  out Corners: TCameraQuad; out Detected: Boolean): TPixels;
var
  Renderer: TPdfRenderClient;
begin
  Doc.Require(pcAssemble);
  CameraCancelled(Cancel);
  Renderer := TPdfRenderClient.Create(TRenderCancelled(Cancel));
  try
    Result := FindCameraEdges(Doc, Page, Doc.PageSize(Page), Renderer, Cancel, Corners, Detected);
  finally
    Renderer.Free;
  end;
end;

function OriginalScale(Doc: TPdfDocument; Page: Integer): Double;
var
  Item: TArtwork;
  Scale: Double;
begin
  Scale := 0;
  for Item in Doc.Artwork(Page) do
    if not Item.IsForm and (Item.PixelWidth > 1) and (Item.PixelHeight > 1) and HasArea(Item.Bounds) then
      Scale := Max(Scale, Max(Item.PixelWidth / (Item.Bounds.Right - Item.Bounds.Left),
        Item.PixelHeight / (Item.Bounds.Top - Item.Bounds.Bottom)));
  if Scale = 0 then Scale := 300 / 72;
  Result := EnsureRange(Scale, 1, MaxCameraScale);
end;

function CameraPicturePdf(const Encoded: RawByteString; Scale: Double): TBytes;
var
  Q: TQPdf;
  Image, Properties, Filter, Page, XObjects, Resources: TQObj;
  Header: TCameraImage;
  W, H: Double;
begin
  if Length(Encoded) <= SizeOf(Header) then raise EPdf.Create('The scan image worker returned no picture');
  Move(Encoded[1], Header, SizeOf(Header));
  if (Header.Width = 0) or (Header.Height = 0) or (Header.Width > MaxCameraDimension) or
    (Header.Height > MaxCameraDimension) or (Int64(Header.Width) * Header.Height > MaxCameraPixels) or
    not (Header.Components in [1, 3]) or not (Header.Bits in [1, 8]) or
    ((Header.Bits = 1) and (Header.Components <> 1)) then
    raise EPdf.Create('The scan image worker returned invalid picture dimensions or format');
  W := Max(1, Header.Width / Scale);
  H := Max(1, Header.Height / Scale);
  Q := TQPdf.Create;
  try
    AddBlank(Q, 1, W, H);
    Page := Q.Page(1);
    Image := Q.NewStream('');
    if Header.Bits = 1 then Filter := Q.NewName('/FlateDecode')
    else Filter := Q.NewName('/DCTDecode');
    qpdf_oh_replace_stream_data(Q.Handle, Image, @Encoded[SizeOf(Header) + 1],
      Length(Encoded) - SizeOf(Header), Filter, qpdf_oh_new_null(Q.Handle));
    Q.Check('Write enhanced camera image');
    Properties := qpdf_oh_get_dict(Q.Handle, Image);
    Q.Put(Properties, '/Type', Q.NewName('/XObject'));
    Q.Put(Properties, '/Subtype', Q.NewName('/Image'));
    Q.Put(Properties, '/Width', Q.NewInt(Header.Width));
    Q.Put(Properties, '/Height', Q.NewInt(Header.Height));
    Q.Put(Properties, '/BitsPerComponent', Q.NewInt(Header.Bits));
    if Header.Components = 3 then Q.Put(Properties, '/ColorSpace', Q.NewName('/DeviceRGB'))
    else Q.Put(Properties, '/ColorSpace', Q.NewName('/DeviceGray'));
    XObjects := Q.NewDict;
    Q.Put(XObjects, '/Camera', Image);
    Resources := Q.NewDict;
    Q.Put(Resources, '/XObject', XObjects);
    Q.Put(Page, '/Resources', Resources);
    Q.Put(Page, '/Contents', Q.NewStream('q ' + PdfNumber(W) + ' 0 0 ' + PdfNumber(H) +
      ' 0 0 cm /Camera Do Q'#10));
    Result := Q.Rewrite;
  finally
    Q.Free;
  end;
end;

function EnhanceCameraPage(Doc: TPdfDocument; Page: Integer; var Corners: TCameraQuad;
  AutoDetect: Boolean; Look: TCameraLook; Level: Integer; Cancel: TScanCleanCancelled): TBytes;
var
  Input: TPixels;
  PixelCorners: TCameraQuad;
  Size: TPageSize;
  Detected: Boolean;
  I: Integer;
  Parameters, Encoded: RawByteString;
  Picture: TPdfDocument;
  Renderer: TPdfRenderClient;
begin
  Doc.Require(pcAssemble);
  CameraCancelled(Cancel);
  if (Level < 0) or (Level > 100) then raise EPdf.Create('Camera enhancement must be between 0 and 100');
  Size := Doc.PageSize(Page);
  Renderer := TPdfRenderClient.Create(TRenderCancelled(Cancel));
  try
    if AutoDetect then
    begin
      FindCameraEdges(Doc, Page, Size, Renderer, Cancel, Corners, Detected);
      if not Detected then raise EPdf.Create('Could not find the document edges. Choose the four corners.');
    end;
    for I := 0 to 3 do
      if IsNan(Corners[I].X) or IsNan(Corners[I].Y) or IsInfinite(Corners[I].X) or IsInfinite(Corners[I].Y) or
        (Abs(Corners[I].X) > Size.Width * 4) or (Abs(Corners[I].Y) > Size.Height * 4) then
        raise EPdf.Create('The camera corners are out of range');
    Input := CameraRaster(Doc, Page, Size, OriginalScale(Doc, Page), Renderer);
  finally
    Renderer.Free;
  end;
  for I := 0 to 3 do
  begin
    PixelCorners[I].X := Corners[I].X * Input.Width / Size.Width;
    PixelCorners[I].Y := Corners[I].Y * Input.Height / Size.Height;
  end;
  SetString(Parameters, PAnsiChar(@PixelCorners), SizeOf(PixelCorners));
  Encoded := ProcessCameraImage(Input, cioStraighten, Level, Ord(Look), Parameters, Cancel);
  Input.BGRA := nil;
  CameraCancelled(Cancel);
  Picture := TPdfDocument.Create(CameraPicturePdf(Encoded, Input.Width / Size.Width), '');
  try
    Result := ReplacePagesPdf(Doc, Picture, TIntArray.Create(Page), TIntArray.Create(1));
    CameraCancelled(Cancel);
  finally
    Picture.Free;
  end;
end;

end.
