unit pccontent;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, pcbase, pcdocument, pcedits, pcraster, pcqpdf, pcqpdfapi;

type
  TPdfTextStyle = record
    Size: Double;
    RGB: LongWord;
    Font: string;
  end;
  TPageDecoration = record
    Kind, Text: string;
    Size, Opacity, Angle: Double;
    RGB: LongWord;
    FirstNumber, Digits: Integer;
  end;

function DefaultTextStyle: TPdfTextStyle;
function ImagePdf(const Frames: TPixelFrames; DPI: Integer): TBytes;
function CreateRasterImage(Q: TQPdf; const Image: TPixels): TQObj;
procedure PlaceImage(Q: TQPdf; Page: TQObj; const Image: TPixels; const Box: TPdfRect);
function TextPdf(const Body: string; Width, Height: Double; const Style: TPdfTextStyle): TBytes;
function AddContentText(Doc: TPdfDocument; Page: Integer; X, Y: Double;
  const Value: string; const Style: TPdfTextStyle): TBytes;
function AddContentImage(Doc: TPdfDocument; Page: Integer; const Image: TPixels;
  const Box: TPdfRect): TBytes;
function AddLink(Doc: TPdfDocument; Page, ToPage: Integer; const Url: string; const Box: TPdfRect): TBytes;
function CropPdf(Doc: TPdfDocument; const Pages: TIntArray; const Box: TPdfRect; Reset: Boolean): TBytes;
function DecoratePdf(Doc: TPdfDocument; const Pages: TIntArray; const Spec: TPageDecoration;
  Delete: Boolean): TBytes;
function ReducePdf(Doc: TPdfDocument): TBytes;
function ExportDocumentText(Doc: TPdfDocument; const Pages: TIntArray; const Kind: string): TBytes;
function CopyDictionary(Q: TQPdf; Old: TQObj): TQObj;
function AddResource(Q: TQPdf; Page: TQObj; const Group, Prefix: string; Resource: TQObj): string;
function NumericArray(Q: TQPdf; const Values: array of Double): TQObj;
function ColorOperands(RGB: LongWord): RawByteString;
procedure ChangeContents(Q: TQPdf; Page: TQObj; const Decoration: string; Prepend: Boolean;
  Stream: TQObj);

implementation

uses Math, pcpages;

function DefaultTextStyle: TPdfTextStyle;
begin
  Result.Size := 12;
  Result.RGB := 0;
  Result.Font := 'Helvetica';
end;

function NumericArray(Q: TQPdf; const Values: array of Double): TQObj;
var
  X: Double;
begin
  Result := Q.NewArray;
  for X in Values do Q.Add(Result, Q.NewNumber(X));
end;

function CopyDictionary(Q: TQPdf; Old: TQObj): TQObj;
var
  Key: string;
begin
  Result := Q.NewDict;
  for Key in Q.Keys(Old) do Q.Put(Result, Key, Q.Key(Old, Key));
end;

function AddResource(Q: TQPdf; Page: TQObj; const Group, Prefix: string; Resource: TQObj): string;
var
  Res, ResGroup: TQObj;
  I: Integer;
begin
  Res := CopyDictionary(Q, Q.InheritedKey(Page, '/Resources'));
  ResGroup := CopyDictionary(Q, Q.Key(Res, Group));
  I := 0;
  Result := Prefix;
  while Q.Has(ResGroup, Result) do
  begin
    Inc(I);
    Result := Prefix + IntToStr(I);
  end;
  Q.Put(ResGroup, Result, Resource);
  Q.Put(Res, Group, ResGroup);
  Q.Put(Page, '/Resources', Res);
end;

procedure ChangeContents(Q: TQPdf; Page: TQObj; const Decoration: string; Prepend: Boolean;
  Stream: TQObj);
var
  Content, Arr: TQObj;
  I: Integer;
  procedure Keep(Obj: TQObj);
  begin
    if not Q.IsStream(Obj) then Exit;
    if (Decoration <> '') and (Q.NameValue(Q.Key(qpdf_oh_get_dict(Q.Handle, Obj), '/PCDecoration')) =
      Decoration) then Exit;
    Q.Add(Arr, Obj);
  end;
begin
  Content := Q.Key(Page, '/Contents');
  Arr := Q.NewArray;
  if Prepend and (Stream <> 0) then Q.Add(Arr, Stream);
  if (not Prepend) and (Stream <> 0) and not Q.IsNull(Content) then Q.Add(Arr, Q.NewStream('q'#10));
  if Q.IsArray(Content) then
    for I := 0 to Q.Count(Content) - 1 do Keep(Q.Item(Content, I))
  else Keep(Content);
  if (not Prepend) and (Stream <> 0) then
  begin
    if not Q.IsNull(Content) then Q.Add(Arr, Q.NewStream('Q'#10));
    Q.Add(Arr, Stream);
  end;
  Q.Put(Page, '/Contents', Arr);
end;

function ColorOperands(RGB: LongWord): RawByteString;
begin
  Result := PdfNumber(((RGB shr 16) and 255) / 255) + ' ' +
    PdfNumber(((RGB shr 8) and 255) / 255) + ' ' + PdfNumber((RGB and 255) / 255);
end;

procedure CheckBox(const R: TPdfRect);
begin
  if IsNan(R.Left) or IsNan(R.Bottom) or IsNan(R.Right) or IsNan(R.Top) or
    (Abs(R.Left) > 1000000) or (Abs(R.Bottom) > 1000000) or (Abs(R.Right) > 1000000) or
    (Abs(R.Top) > 1000000) or (R.Right <= R.Left) or (R.Top <= R.Bottom) then
    raise EPdf.Create('Bounds must be a finite, non-empty rectangle in PDF points');
end;

function TextResource(Q: TQPdf; Page: TQObj; const Font: string): string;
const
  Fonts: array[0..11] of string = ('Helvetica', 'Helvetica-Bold', 'Helvetica-Oblique', 'Helvetica-BoldOblique',
    'Times-Roman', 'Times-Bold', 'Times-Italic', 'Times-BoldItalic', 'Courier', 'Courier-Bold',
    'Courier-Oblique', 'Courier-BoldOblique');
var
  F: TQObj;
  Name: string;
  Valid: Boolean;
begin
  Valid := False;
  for Name in Fonts do
    if Name = Font then
    begin
      Valid := True;
      Break;
    end;
  if not Valid then raise EPdf.Create('Choose a supported standard PDF font');
  F := Q.NewDict;
  Q.Put(F, '/Type', Q.NewName('/Font'));
  Q.Put(F, '/Subtype', Q.NewName('/Type1'));
  Q.Put(F, '/BaseFont', Q.NewName('/' + Font));
  Q.Put(F, '/Encoding', Q.NewName('/WinAnsiEncoding'));
  Result := AddResource(Q, Page, '/Font', '/PCtext', Q.Indirect(F));
end;

function TextOps(const Name, Value: string; X, Y, Angle: Double; const Style: TPdfTextStyle): RawByteString;
var
  S: string;
  Cosine, Sine: Double;
begin
  if (Style.Size < 1) or (Style.Size > 500) or IsNan(Style.Size) then
    raise EPdf.Create('Font size must be from 1 to 500 points');
  if (Length(Value) > 1024 * 1024) or (Pos(#0, Value) <> 0) then raise EPdf.Create('Text exceeds the size limit');
  Cosine := Cos(DegToRad(Angle));
  Sine := Sin(DegToRad(Angle));
  Result := 'BT ' + ColorOperands(Style.RGB) + ' rg ' + Name + ' ' + PdfNumber(Style.Size) + ' Tf ' +
    PdfNumber(Style.Size * 1.25) + ' TL ' + PdfNumber(Cosine) + ' ' + PdfNumber(Sine) + ' ' +
    PdfNumber(-Sine) + ' ' + PdfNumber(Cosine) + ' ' + PdfNumber(X) + ' ' +
    PdfNumber(Y) + ' Tm'#10;
  for S in StringReplace(StringReplace(Value, #13, '', [rfReplaceAll]), #9, '    ', [rfReplaceAll]).Split([#10]) do
    Result := Result + '<' + WinAnsiHex(S) + '> Tj T*'#10;
  Result := Result + 'ET'#10;
end;

function TextPdf(const Body: string; Width, Height: Double; const Style: TPdfTextStyle): TBytes;
var
  Q: TQPdf;
  Page: TQObj;
  S, Chunk, FontName: string;
  Line: UnicodeString;
  Needed, MaxRows, C, N, Ind, Last, First: Integer;
begin
  if (Trim(Body) = '') or (Length(Body) > 4 * 1024 * 1024) then raise EPdf.Create('Supply document text up to 4 MiB');
  if (Width < 144) or (Height < 144) or (Width > 14400) or (Height > 14400) or
    IsNan(Width) or IsNan(Height) then raise EPdf.Create('Text dimensions must be from 144 to 14400 points');
  if (Style.Size < 1) or (Style.Size > 500) or IsNan(Style.Size) then
    raise EPdf.Create('Font size must be from 1 to 500 points');
  Needed := Max(1, Floor((Width - 72) / (Style.Size * 0.62)));
  MaxRows := Max(1, Floor((Height - 72) / (Style.Size * 1.25)));
  Q := TQPdf.Create;
  try
    Chunk := '';
    N := 0;
    C := 0;
    for S in StringReplace(Body, #13, '', [rfReplaceAll]).Split([#10]) do
    begin
      Line := UTF8Decode(S);
      First := 1;
      repeat
        Inc(C);
        Last := Min(First + Needed - 1, Length(Line));
        if Last < Length(Line) then
        begin
          Ind := Last;
          while (Ind > First) and (Line[Ind] <> ' ') do Dec(Ind);
          if Line[Ind] = ' ' then Last := Ind;
        end;
        Chunk := Chunk + UTF8Encode(Copy(Line, First, Last - First + 1)) + #10;
        First := Last + 1;
        while (First <= Length(Line)) and (Line[First] = ' ') do Inc(First);
        if C >= MaxRows then
        begin
          Inc(N);
          if N > 10000 then raise EPdf.Create('Text produces too many PDF pages');
          AddBlank(Q, 0, Width, Height);
          Page := Q.Page(N);
          FontName := TextResource(Q, Page, Style.Font);
          Q.Put(Page, '/Contents', Q.NewStream('q'#10 + TextOps(FontName, Chunk, 36,
            Height - 36 - Style.Size, 0, Style) + 'Q'#10));
          Chunk := '';
          C := 0;
        end;
      until First > Length(Line);
    end;
    if C > 0 then
    begin
      AddBlank(Q, 0, Width, Height);
      Page := Q.Page(N + 1);
      FontName := TextResource(Q, Page, Style.Font);
      Q.Put(Page, '/Contents', Q.NewStream('q'#10 + TextOps(FontName, Chunk, 36,
        Height - 36 - Style.Size, 0, Style) + 'Q'#10));
    end;
    Result := Q.Rewrite;
  finally
    Q.Free;
  end;
end;

function AddContentText(Doc: TPdfDocument; Page: Integer; X, Y: Double; const Value: string;
  const Style: TPdfTextStyle): TBytes;
var
  Q: TQPdf;
  P: TQObj;
  FontName: string;
begin
  Doc.Require(pcModify);
  if (Trim(Value) = '') or IsNan(X) or IsNan(Y) or (Abs(X) > 1000000) or (Abs(Y) > 1000000) then
    raise EPdf.Create('Provide text and finite page coordinates');
  Q := Doc.OpenObjects;
  try
    P := Q.Page(Page);
    FontName := TextResource(Q, P, Style.Font);
    ChangeContents(Q, P, '', False, Q.NewStream('q'#10 + TextOps(FontName, Value, X, Y, 0, Style) + 'Q'#10));
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function ImageStream(Q: TQPdf; const Image: TPixels; Data: RawByteString; Mask: Boolean): TQObj;
var
  Props: TQObj;
begin
  Result := Q.NewStream(Data);
  Props := qpdf_oh_get_dict(Q.Handle, Result);
  Q.Put(Props, '/Type', Q.NewName('/XObject'));
  Q.Put(Props, '/Subtype', Q.NewName('/Image'));
  Q.Put(Props, '/Width', Q.NewInt(Image.Width));
  Q.Put(Props, '/Height', Q.NewInt(Image.Height));
  if Mask then Q.Put(Props, '/ColorSpace', Q.NewName('/DeviceGray'))
  else Q.Put(Props, '/ColorSpace', Q.NewName('/DeviceRGB'));
  Q.Put(Props, '/BitsPerComponent', Q.NewInt(8));
end;

function CreateRasterImage(Q: TQPdf; const Image: TPixels): TQObj;
var
  RGB, Alpha: RawByteString;
  I, P, J: Integer;
  HasAlpha: Boolean;
begin
  if (Image.Width < 1) or (Image.Height < 1) or
    (Int64(Image.Width) * Image.Height * 4 <> Length(Image.BGRA)) or
    (Int64(Image.Width) * Image.Height > 32000000) then raise EPdf.Create('Invalid source image');
  P := Image.Width * Image.Height;
  SetLength(RGB, P * 3);
  J := 0;
  HasAlpha := False;
  for I := 0 to P - 1 do
  begin
    RGB[J + 1] := Char(Image.BGRA[I * 4 + 2]);
    RGB[J + 2] := Char(Image.BGRA[I * 4 + 1]);
    RGB[J + 3] := Char(Image.BGRA[I * 4]);
    HasAlpha := HasAlpha or (Image.BGRA[I * 4 + 3] <> 255);
    Inc(J, 3);
  end;
  Result := ImageStream(Q, Image, RGB, False);
  if HasAlpha then
  begin
    SetLength(Alpha, P);
    for I := 0 to P - 1 do Alpha[I + 1] := Char(Image.BGRA[I * 4 + 3]);
    Q.Put(qpdf_oh_get_dict(Q.Handle, Result), '/SMask', ImageStream(Q, Image, Alpha, True));
  end;
end;

procedure PlaceImage(Q: TQPdf; Page: TQObj; const Image: TPixels; const Box: TPdfRect);
var
  Resource: string;
begin
  CheckBox(Box);
  Resource := AddResource(Q, Page, '/XObject', '/PCimage', CreateRasterImage(Q, Image));
  ChangeContents(Q, Page, '', False, Q.NewStream('q ' + PdfNumber(Box.Right - Box.Left) +
    ' 0 0 ' + PdfNumber(Box.Top - Box.Bottom) + ' ' + PdfNumber(Box.Left) + ' ' +
    PdfNumber(Box.Bottom) + ' cm ' + Resource + ' Do Q'#10));
end;

function ImagePdf(const Frames: TPixelFrames; DPI: Integer): TBytes;
var
  Q: TQPdf;
  Frame: TPixels;
  Box: TPdfRect;
  I: Integer;
begin
  if (Length(Frames) < 1) or (Length(Frames) > 1000) or (DPI < 36) or (DPI > 1200) then
    raise EPdf.Create('Provide one to 1000 image pages and a DPI from 36 to 1200');
  Q := TQPdf.Create;
  try
    Q.BeginWrite;
    qpdf_set_minimum_pdf_version(Q.Handle, '1.4');
    Box.Left := 0;
    Box.Bottom := 0;
    I := 0;
    for Frame in Frames do
    begin
      Box.Right := Frame.Width * 72.0 / DPI;
      Box.Top := Frame.Height * 72.0 / DPI;
      AddBlank(Q, 0, Box.Right, Box.Top);
      Inc(I);
      PlaceImage(Q, Q.Page(I), Frame, Box);
    end;
    Result := Q.EndWrite;
  finally
    Q.Free;
  end;
end;

function AddContentImage(Doc: TPdfDocument; Page: Integer; const Image: TPixels; const Box: TPdfRect): TBytes;
var
  Q: TQPdf;
begin
  Doc.Require(pcModify);
  Q := Doc.OpenObjects;
  try
    PlaceImage(Q, Q.Page(Page), Image, Box);
    if string(qpdf_get_pdf_version(Q.Handle)) < '1.4' then Q.Put(Q.Root, '/Version', Q.NewName('/1.4'));
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function AddLink(Doc: TPdfDocument; Page, ToPage: Integer; const Url: string; const Box: TPdfRect): TBytes;
var
  Q: TQPdf;
  P, Target, Links, Annot, Action: TQObj;
  C: Char;
begin
  Doc.Require(pcModify);
  CheckBox(Box);
  if (ToPage > 0) = (Url <> '') then raise EPdf.Create('Provide an internal page or a web URL');
  if Url <> '' then
  begin
    if (Length(Url) > 8192) or
      ((Copy(LowerCase(Url), 1, 7) <> 'http://') and (Copy(LowerCase(Url), 1, 8) <> 'https://')) then
      raise EPdf.Create('A link URL must start with http:// or https://');
    for C in Url do if Ord(C) <= 32 then raise EPdf.Create('A link URL cannot contain whitespace');
  end;
  Q := Doc.OpenObjects;
  try
    P := Q.Page(Page);
    Links := Q.Key(P, '/Annots');
    if not Q.IsArray(Links) then
    begin
      Links := Q.NewArray;
      Q.Put(P, '/Annots', Links);
    end;
    Annot := Q.Indirect(Q.NewDict);
    Q.Put(Annot, '/Type', Q.NewName('/Annot'));
    Q.Put(Annot, '/Subtype', Q.NewName('/Link'));
    Q.Put(Annot, '/Rect', NumericArray(Q, [Box.Left, Box.Bottom, Box.Right, Box.Top]));
    Q.Put(Annot, '/Border', NumericArray(Q, [0, 0, 0]));
    Q.Put(Annot, '/P', P);
    if ToPage > 0 then
    begin
      Target := Q.NewArray;
      Q.Add(Target, Q.Page(ToPage));
      Q.Add(Target, Q.NewName('/Fit'));
      Q.Put(Annot, '/Dest', Target);
    end
    else
    begin
      Action := Q.NewDict;
      Q.Put(Action, '/S', Q.NewName('/URI'));
      Q.Put(Action, '/URI', qpdf_oh_new_binary_string(Q.Handle, PAnsiChar(Url), Length(Url)));
      Q.Put(Annot, '/A', Action);
    end;
    Q.Add(Links, Annot);
    if Q.ObjId(Links) > 0 then Result := SaveObjects(Doc, Q, TQObjects.Create(Links, Annot))
    else Result := SaveObjects(Doc, Q, TQObjects.Create(P, Annot));
  finally
    Q.Free;
  end;
end;

function CropPdf(Doc: TPdfDocument; const Pages: TIntArray; const Box: TPdfRect; Reset: Boolean): TBytes;
var
  Q: TQPdf;
  Changed: TQObjects;
  P, M: TQObj;
  I: Integer;
  Source, R: TPdfRect;
begin
  Doc.Require(pcAssemble);
  if Length(Pages) = 0 then raise EPdf.Create('Select pages to crop');
  if not Reset then CheckBox(Box);
  Q := Doc.OpenObjects;
  try
    SetLength(Changed, Length(Pages));
    for I := 0 to High(Pages) do
    begin
      P := Q.Page(Pages[I]);
      if Reset then Q.Put(P, '/CropBox', Q.InheritedKey(P, '/MediaBox'))
      else
      begin
        M := Q.InheritedKey(P, '/MediaBox');
        Source.Left := Q.NumberValue(Q.Item(M, 0));
        Source.Bottom := Q.NumberValue(Q.Item(M, 1));
        Source.Right := Q.NumberValue(Q.Item(M, 2));
        Source.Top := Q.NumberValue(Q.Item(M, 3));
        R.Left := Max(Box.Left, Source.Left);
        R.Right := Min(Box.Right, Source.Right);
        R.Bottom := Max(Box.Bottom, Source.Bottom);
        R.Top := Min(Box.Top, Source.Top);
        CheckBox(R);
        Q.Put(P, '/CropBox', NumericArray(Q, [R.Left, R.Bottom, R.Right, R.Top]));
      end;
      Changed[I] := P;
    end;
    Result := SaveObjects(Doc, Q, Changed);
  finally
    Q.Free;
  end;
end;

function DecoratePdf(Doc: TPdfDocument; const Pages: TIntArray; const Spec: TPageDecoration;
  Delete: Boolean): TBytes;
var
  Q: TQPdf;
  P, Stream, Dict, GS: TQObj;
  Kind, Token, Value, FontName, GSName: string;
  Body: RawByteString;
  Bounds: TPdfRect;
  Style: TPdfTextStyle;
  I, Page, Num: Integer;
  X, Y: Double;
  OnBottom: Boolean;
begin
  Doc.Require(pcModify);
  Kind := LowerCase(Spec.Kind);
  case Kind of
    'header': Token := '/Header';
    'footer': Token := '/Footer';
    'watermark': Token := '/Watermark';
    'background': Token := '/Background';
    'bates': Token := '/Bates';
    else raise EPdf.Create('Choose header, footer, watermark, background, or Bates numbering');
  end;
  if Length(Pages) = 0 then raise EPdf.Create('Select pages for the decoration');
  if not Delete and (Kind <> 'background') and (Kind <> 'bates') and (Spec.Text = '') then
    raise EPdf.Create('Enter text for the decoration');
  if not Delete and (IsNan(Spec.Opacity) or IsNan(Spec.Angle) or (Spec.Opacity < 0) or
    (Spec.Opacity > 1) or (Abs(Spec.Angle) > 360)) then raise EPdf.Create('Invalid decoration appearance');
  if (Kind = 'bates') and not Delete and ((Spec.FirstNumber < 0) or (Spec.Digits < 1) or (Spec.Digits > 15)
    or (Int64(Spec.FirstNumber) + Length(Pages) > High(Integer))) then raise EPdf.Create('Invalid Bates numbering range');
  Style := DefaultTextStyle;
  Style.Size := Spec.Size;
  Style.RGB := Spec.RGB;
  OnBottom := Kind = 'background';
  Q := Doc.OpenObjects;
  try
    for I := 0 to High(Pages) do
    begin
      Page := Pages[I];
      P := Q.Page(Page);
      Stream := 0;
      if not Delete then
      begin
        Bounds := Doc.PageBounds(Page);
        Value := StringReplace(Spec.Text, '{page}', Doc.PageLabel(Page), [rfReplaceAll]);
        Value := StringReplace(Value, '{pages}', IntToStr(Doc.PageCount), [rfReplaceAll]);
        Value := StringReplace(Value, '{date}', FormatDateTime('yyyy-mm-dd', Date), [rfReplaceAll]);
        X := Bounds.Left + 36;
        Y := Bounds.Top - 36;
        if (Kind = 'footer') or (Kind = 'bates') then Y := Bounds.Bottom + 36;
        if Kind = 'watermark' then
        begin
          X := (Bounds.Left + Bounds.Right) / 2 - Length(UTF8Decode(Value)) * Style.Size / 4;
          Y := (Bounds.Bottom + Bounds.Top) / 2;
        end;
        if Kind = 'bates' then
        begin
          Num := Spec.FirstNumber + I;
          Value := Value + Format('%.*d', [Spec.Digits, Num]);
        end;
        GS := Q.NewDict;
        Q.Put(GS, '/CA', Q.NewNumber(Spec.Opacity));
        Q.Put(GS, '/ca', Q.NewNumber(Spec.Opacity));
        GSName := AddResource(Q, P, '/ExtGState', '/PCalpha', GS);
        Body := 'q ' + GSName + ' gs'#10;
        if OnBottom then Body := Body + ColorOperands(Spec.RGB) + ' rg ' + PdfNumber(Bounds.Left) +
          ' ' + PdfNumber(Bounds.Bottom) + ' ' + PdfNumber(Bounds.Right - Bounds.Left) +
          ' ' + PdfNumber(Bounds.Top - Bounds.Bottom) + ' re f'#10
        else
        begin
          FontName := TextResource(Q, P, Style.Font);
          Body := Body + TextOps(FontName, Value, X, Y, Spec.Angle, Style);
        end;
        Stream := Q.NewStream(Body + 'Q'#10);
        Dict := qpdf_oh_get_dict(Q.Handle, Stream);
        Q.Put(Dict, '/PCDecoration', Q.NewName(Token));
      end;
      ChangeContents(Q, P, Token, OnBottom, Stream);
    end;
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function ReducePdf(Doc: TPdfDocument): TBytes;
var
  Q: TQPdf;
begin
  Doc.Require(pcModify);
  Q := Doc.OpenObjects;
  try
    Q.BeginWrite;
    qpdf_set_object_stream_mode(Q.Handle, 2);
    Result := Q.EndWrite;
    if Length(Result) >= Length(Doc.Bytes) then Result := Doc.Bytes;
  finally
    Q.Free;
  end;
end;

function ExportDocumentText(Doc: TPdfDocument; const Pages: TIntArray; const Kind: string): TBytes;
var
  Page, I: Integer;
  Output: RawByteString;
  Text, LabelText: string;
  W: UnicodeString;

  function Html(const S: string): string;
  begin
    Result := StringReplace(S, '&', '&amp;', [rfReplaceAll]);
    Result := StringReplace(Result, '<', '&lt;', [rfReplaceAll]);
    Result := StringReplace(Result, '>', '&gt;', [rfReplaceAll]);
  end;

begin
  Doc.Require(pcCopy);
  if (Kind <> 'text') and (Kind <> 'html') and (Kind <> 'rtf') then
    raise EPdf.Create('Text export format must be text, HTML, or RTF');
  Output := '';
  if Kind = 'html' then Output := '<!doctype html><html lang="en"><meta charset="utf-8"><title>' +
    Html(Doc.Metadata('Title')) + '</title><body>'#10;
  if Kind = 'rtf' then Output := '{\rtf1\ansi\uc1 '#10;
  for Page in Pages do
  begin
    Text := Doc.Text(Page);
    LabelText := Doc.PageLabel(Page);
    if Kind = 'text' then
    begin
      if Output <> '' then Output := Output + #12#10;
      Output := Output + Text + #10;
    end
    else if Kind = 'html' then
      Output := Output + '<section><h2>' + Html(LabelText) + '</h2><pre>' + Html(Text) + '</pre></section>'#10
    else
    begin
      if Output[Length(Output)] <> #10 then Output := Output + '\page '#10;
      W := UTF8Decode(Text);
      for I := 1 to Length(W) do
        case W[I] of
          #10: Output := Output + '\par '#10;
          #13: ;
          #9: Output := Output + '\tab ';
          '{', '}', '\': Output := Output + '\' + Char(W[I]);
          else
            if (W[I] >= #32) and (W[I] <= #126) then Output := Output + Char(W[I])
            else Output := Output + '\u' + IntToStr(SmallInt(Word(W[I]))) + '?';
        end;
      Output := Output + '\par ';
    end;
    if Length(Output) > 32 * 1024 * 1024 then raise EPdf.Create('Text export exceeds the size limit');
  end;
  if Kind = 'html' then Output := Output + '</body></html>'#10;
  if Kind = 'rtf' then Output := Output + '}';
  Result := StringBytes(Output);
end;

end.
