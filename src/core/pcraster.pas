unit pcraster;

{$mode objfpc}{$H+}{$codepage utf8}{$packrecords c}

interface

uses SysUtils, Classes, pcbase;

type
  TPixelFrames = array of TPixels;

function DecodeFrames(const Bytes: TBytes): TPixelFrames;
function EncodeRaster(const Pixels: TPixels; const Kind: string; PreserveAlpha: Boolean = False): TBytes;

implementation

uses Windows, ActiveX;

type
  TStartup = record
    Version: DWORD;
    Debug: Pointer;
    NoThread, NoCodecs: LongBool;
  end;
  TImageArea = record
    X, Y, W, H: Integer;
  end;
  TLockData = record
    Width, Height: DWORD;
    Stride, Format: LongInt;
    Scan: PByte;
    Reserved: PtrUInt;
  end;

const
  Argb32 = $0026200A;
  MaxPixels = 32000000;
  FramePages: TGUID = '{7462DC86-6180-4C7E-8E3F-EE7333A7A483}';
  TiffFormat: TGUID = '{B96B3CB1-0728-11D3-9D7B-0000F81EF32E}';
  JpegFormat: TGUID = '{B96B3CAE-0728-11D3-9D7B-0000F81EF32E}';
  PngFormat: TGUID = '{B96B3CAF-0728-11D3-9D7B-0000F81EF32E}';
  BmpFormat: TGUID = '{B96B3CAB-0728-11D3-9D7B-0000F81EF32E}';
  JpegEncoder: TGUID = '{557CF401-1A04-11D3-9A73-0000F81EF32E}';
  TiffEncoder: TGUID = '{557CF405-1A04-11D3-9A73-0000F81EF32E}';
  BmpEncoder: TGUID = '{557CF400-1A04-11D3-9A73-0000F81EF32E}';

function StartGraphics(out Token: PtrUInt; const Input: TStartup; Output: Pointer): Integer;
  stdcall; external 'gdiplus.dll' name 'GdiplusStartup';
procedure StopGraphics(Token: PtrUInt);
  stdcall; external 'gdiplus.dll' name 'GdiplusShutdown';
function CreateDecoded(Stream: Pointer; out Bitmap: Pointer): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipCreateBitmapFromStream';
function DestroyImage(Image: Pointer): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipDisposeImage';
function ImageWidth(Image: Pointer; out Width: DWORD): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipGetImageWidth';
function ImageHeight(Image: Pointer; out Height: DWORD): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipGetImageHeight';
function ImageFormat(Image: Pointer; out Guid: TGUID): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipGetImageRawFormat';
function ImageFrames(Image: Pointer; const FrameType: TGUID; out Count: DWORD): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipImageGetFrameCount';
function SelectFrame(Image: Pointer; const FrameType: TGUID; Index: DWORD): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipImageSelectActiveFrame';
function LockPixels(Bitmap: Pointer; const Area: TImageArea; Flags, Format: LongInt; out Data: TLockData): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipBitmapLockBits';
function UnlockPixels(Bitmap: Pointer; const Data: TLockData): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipBitmapUnlockBits';
function CreateBufferImage(Width, Height, Stride, Format: LongInt; Scan: PByte;
  out Bitmap: Pointer): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipCreateBitmapFromScan0';
function SaveEncoded(Image, Stream: Pointer; const Encoder: TGUID; Params: Pointer): Integer;
  stdcall; external 'gdiplus.dll' name 'GdipSaveImageToStream';

procedure RequireOk(Status: Integer; const Operation: string);
begin
  if Status <> 0 then raise EPdf.CreateFmt('%s failed (Windows imaging error %d)', [Operation, Status]);
end;

function InitializeGraphics: PtrUInt;
var
  Settings: TStartup;
begin
  Settings := Default(TStartup);
  Settings.Version := 1;
  Settings.NoCodecs := True; // Use Microsoft's in-box codecs only.
  RequireOk(StartGraphics(Result, Settings, nil), 'Initialize Windows imaging');
end;

function DecodeFrames(const Bytes: TBytes): TPixelFrames;
var
  Token: PtrUInt;
  Image: Pointer;
  Stream: IStream;
  Data: TMemoryStream;
  Locked: TLockData;
  Area: TImageArea;
  Format: TGUID;
  Width, Height, Count, I, Y: DWORD;
  Budget: Int64;
begin
  Result := nil;
  if (Length(Bytes) = 0) or (Length(Bytes) > 128 * 1024 * 1024) then
    raise EPdf.Create('Image file is empty or exceeds 128 MiB');
  Image := nil;
  Stream := nil;
  Token := InitializeGraphics;
  try
    Data := TMemoryStream.Create;
    try
      Data.WriteBuffer(Bytes[0], Length(Bytes));
      Data.Position := 0;
      Stream := TStreamAdapter.Create(Data, soReference);
      RequireOk(CreateDecoded(Pointer(Stream), Image), 'Read image');
      RequireOk(ImageFormat(Image, Format), 'Read image format');
      if not IsEqualGUID(Format, PngFormat) and not IsEqualGUID(Format, JpegFormat) and
        not IsEqualGUID(Format, TiffFormat) and not IsEqualGUID(Format, BmpFormat) then
        raise EPdf.Create('Use a PNG, JPEG, TIFF, or BMP image');
      Count := 1;
      if IsEqualGUID(Format, TiffFormat) then
        RequireOk(ImageFrames(Image, FramePages, Count), 'Count TIFF pages');
      if (Count < 1) or (Count > 256) then raise EPdf.Create('Image contains too many pages');
      SetLength(Result, Count);
      Budget := 0;
      for I := 0 to Count - 1 do
      begin
        if Count > 1 then RequireOk(SelectFrame(Image, FramePages, I), 'Select TIFF page');
        RequireOk(ImageWidth(Image, Width), 'Read image width');
        RequireOk(ImageHeight(Image, Height), 'Read image height');
        if (Width = 0) or (Height = 0) or (Width > 32000) or (Height > 32000) or
          (Int64(Width) * Height > MaxPixels) then raise EPdf.Create('Image dimensions exceed the pixel limit');
        Inc(Budget, Int64(Width) * Height);
        if Budget > MaxPixels * Int64(2) then raise EPdf.Create('Image pages exceed the total pixel limit');
        Result[I].Width := Width;
        Result[I].Height := Height;
        SetLength(Result[I].BGRA, Width * Height * 4);
        Area := Default(TImageArea);
        Area.W := Width;
        Area.H := Height;
        RequireOk(LockPixels(Image, Area, 1, Argb32, Locked), 'Read image pixels');
        try
          if (Locked.Scan = nil) or (Abs(Int64(Locked.Stride)) < Width * 4) then
            raise EPdf.Create('Invalid decoded image stride');
          for Y := 0 to Height - 1 do
            Move((Locked.Scan + Int64(Locked.Stride) * Y)^, Result[I].BGRA[Width * Y * 4], Width * 4);
        finally
          UnlockPixels(Image, Locked);
        end;
      end;
    finally
      if Image <> nil then DestroyImage(Image);
      Stream := nil;
      Data.Free;
    end;
  finally
    StopGraphics(Token);
  end;
end;

function EncodeRaster(const Pixels: TPixels; const Kind: string; PreserveAlpha: Boolean): TBytes;
var
  Data: TMemoryStream;
  ComStream: IStream;
  Image: Pointer;
  Encoder: TGUID;
  Token: PtrUInt;
begin
  Result := nil;
  if (Pixels.Width < 1) or (Pixels.Height < 1) or
    (Int64(Pixels.Width) * Pixels.Height * 4 <> Length(Pixels.BGRA)) then
    raise EPdf.Create('Invalid raster image');
  Data := TMemoryStream.Create;
  try
    if Kind = 'png' then PixelsToPng(Pixels, Data, PreserveAlpha)
    else
    begin
      case Kind of
        'jpg', 'jpeg': Encoder := JpegEncoder;
        'tif', 'tiff': Encoder := TiffEncoder;
        'bmp': Encoder := BmpEncoder;
        else raise EPdf.Create('Image format must be PNG, JPEG, or TIFF');
      end;
      Token := InitializeGraphics;
      Image := nil;
      try
        RequireOk(CreateBufferImage(Pixels.Width, Pixels.Height, Pixels.Width * 4,
          Argb32, Pointer(Pixels.BGRA), Image), 'Prepare image output');
        ComStream := TStreamAdapter.Create(Data, soReference);
        RequireOk(SaveEncoded(Image, Pointer(ComStream), Encoder, nil), 'Encode image');
      finally
        if Image <> nil then DestroyImage(Image);
        ComStream := nil;
        StopGraphics(Token);
      end;
    end;
    if (Data.Size < 1) or (Data.Size > MaxPdfBytes) then raise EPdf.Create('The encoded image exceeds its size limit');
    SetLength(Result, Data.Size);
    Move(Data.Memory^, Result[0], Data.Size);
  finally
    Data.Free;
  end;
end;

end.
