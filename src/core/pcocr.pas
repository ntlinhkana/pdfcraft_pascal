unit pcocr;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Windows, Types, pcbase, pcdocument, pcedits, pctessapi;

type
  TOcrOptions = record
    Language: string;
    DPI: Integer;
    AutoRotate, Deskew, Denoise, Binarize, AllowExistingText: Boolean;
  end;

  TOcrWord = record
    Value: string;
    Confidence: Single;
    Box: TPdfRect;
    UpperLeft, LowerLeft, LowerRight: TPdfPoint;
    LineStart: Boolean;
  end;
  TOcrWords = array of TOcrWord;

  TOcrPage = record
    Page: Integer;
    Words: TOcrWords;
  end;
  TOcrPages = array of TOcrPage;

  TOcrEngine = class
  private
    FApi, FOrientation: Pointer;
    FOptions: TOcrOptions;
    FCancel: TTessCancel;
    FCancelState: Pointer;
    FRenderCancel: THandle;
    procedure CheckCancelled;
  public
    constructor Create(const Options: TOcrOptions; Cancel: TTessCancel = nil;
      CancelState: Pointer = nil; RenderCancel: THandle = 0);
    destructor Destroy; override;
    function Recognize(Doc: TPdfDocument; Page: Integer; const Region: TPdfRect;
      HasRegion: Boolean = False): TOcrPage;
  end;

function DefaultOcrOptions: TOcrOptions;
function AvailableOcrLanguages: TStringArray;
function OcrDictionaryKey(const WordText: string): string;
function OcrPdf(Doc: TPdfDocument; const Pages: TOcrPages): TBytes;
function EditableOcrPdf(Doc: TPdfDocument; const Pages: TOcrPages): TBytes;

implementation

uses Classes, Math, FGL, pcqpdf, pcqpdfapi, pcpages, pcgeometry, pcocrglyph;

type
  TGrayImage = record
    Width, Height: Integer;
    Samples: TBytes;
  end;
  TCodePointMap = specialize TFPGMap<Cardinal, Integer>;

const
  RilTextLine = 2;
  RilWord = 3;
  MaxOcrWords = 100000;
  MaxScanPixels = 14500000;

function DefaultOcrOptions: TOcrOptions;
begin
  Result := Default(TOcrOptions);
  Result.Language := 'eng';
  Result.DPI := 240;
end;

function OcrDictionaryKey(const WordText: string): string;
begin
  Result := UTF8Encode(UnicodeLowerCase(UTF8Decode(Trim(WordText))));
end;

function AvailableOcrLanguages: TStringArray;
var
  Names: TStringList;
  Match: TSearchRec;
  I: Integer;
begin
  Result := nil;
  if FindFirst(AppFolder + 'tessdata\*.traineddata', faAnyFile, Match) <> 0 then Exit;
  Names := TStringList.Create;
  try
    try
      repeat
        if ((Match.Attr and faDirectory) = 0) and (Match.Name <> 'osd.traineddata') then
          Names.Add(ChangeFileExt(Match.Name, ''));
      until FindNext(Match) <> 0;
    finally
      SysUtils.FindClose(Match);
    end;
    Names.Sort;
    SetLength(Result, Names.Count);
    for I := 0 to Names.Count - 1 do Result[I] := Names[I];
  finally
    Names.Free;
  end;
end;

constructor TOcrEngine.Create(const Options: TOcrOptions; Cancel: TTessCancel;
  CancelState: Pointer; RenderCancel: THandle);
var
  Lang, DataPath: UTF8String;
  C: Char;
begin
  inherited Create;
  FOptions := Options;
  FCancel := Cancel;
  FCancelState := CancelState;
  FRenderCancel := RenderCancel;
  if (Options.DPI < 72) or (Options.DPI > 600) then raise EPdf.Create('OCR DPI must be from 72 to 600');
  if (Options.Language = '') or (Length(Options.Language) > 64) then raise EPdf.Create('An OCR language is required');
  for C in Options.Language do
    if not (C in ['A'..'Z', 'a'..'z', '0'..'9', '_', '+']) then
      raise EPdf.Create('Invalid OCR language identifier');
  DataPath := AppFolder + 'tessdata\';
  for Lang in Options.Language.Split(['+']) do
    if (Lang = '') or (Lang = 'osd') or not FileExists(DataPath + Lang + '.traineddata') then
      raise EPdf.Create('OCR language is unavailable: ' + Lang);
  LoadTesseract;
  FApi := TessBaseAPICreate();
  if FApi = nil then raise EPdf.Create('Could not allocate the OCR engine');
  if TessBaseAPIInit3(FApi, PAnsiChar(DataPath), PAnsiChar(FOptions.Language)) <> 0 then
    raise EPdf.Create('Could not load OCR language ' + FOptions.Language);
  if FOptions.AutoRotate then
  begin
    FOrientation := TessBaseAPICreate();
    if (FOrientation = nil) or (TessBaseAPIInit3(FOrientation, PAnsiChar(DataPath), 'osd') <> 0) then
      raise EPdf.Create('OCR orientation data is unavailable');
  end;
end;

procedure TOcrEngine.CheckCancelled;
begin
  if Assigned(FCancel) and FCancel(FCancelState, 0) then raise EPdf.Create('OCR canceled');
end;

destructor TOcrEngine.Destroy;
begin
  if FOrientation <> nil then TessBaseAPIDelete(FOrientation);
  if FApi <> nil then TessBaseAPIDelete(FApi);
  inherited Destroy;
end;

function Grayscale(const P: TPixels): TGrayImage;
var
  I, J: Integer;
begin
  Result := Default(TGrayImage);
  Result.Width := P.Width;
  Result.Height := P.Height;
  SetLength(Result.Samples, P.Width * P.Height);
  J := 0;
  for I := 0 to High(Result.Samples) do
  begin
    Result.Samples[I] := (77 * P.BGRA[J + 2] + 150 * P.BGRA[J + 1] +
      29 * P.BGRA[J] + 128) shr 8;
    Inc(J, 4);
  end;
end;

procedure Despeckle(var Image: TGrayImage);
var
  Input: TBytes;
  X, Y, P, Neighbors: Integer;
begin
  Input := Copy(Image.Samples);
  for Y := 1 to Image.Height - 2 do
  begin
    P := Y * Image.Width + 1;
    for X := 1 to Image.Width - 2 do
    begin
      if Input[P] < 128 then
      begin
        Neighbors := Ord(Input[P - 1] < 150) + Ord(Input[P + 1] < 150) +
          Ord(Input[P - Image.Width] < 150) + Ord(Input[P + Image.Width] < 150) +
          Ord(Input[P - Image.Width - 1] < 150) + Ord(Input[P - Image.Width + 1] < 150) +
          Ord(Input[P + Image.Width - 1] < 150) + Ord(Input[P + Image.Width + 1] < 150);
        if Neighbors <= 1 then Image.Samples[P] := 255;
      end;
      Inc(P);
    end;
  end;
end;

procedure Binarize(var Image: TGrayImage);
var
  Hist: array[0..255] of Integer;
  I, Count, Threshold, ClassCount: Integer;
  Total, Prefix, Spread, Best: Double;
begin
  FillChar(Hist, SizeOf(Hist), 0);
  Total := 0;
  Count := Length(Image.Samples);
  for I in Image.Samples do Inc(Hist[I]);
  for I := 0 to 255 do Total := Total + (I * Int64(Hist[I]));
  Prefix := 0;
  ClassCount := 0;
  Threshold := 128;
  Best := -1;
  for I := 0 to 254 do
  begin
    Inc(ClassCount, Hist[I]);
    Prefix := Prefix + I * Int64(Hist[I]);
    if (ClassCount = 0) or (ClassCount = Count) then Continue;
    Spread := Sqr(Prefix * Count - Total * ClassCount) / (Int64(ClassCount) * (Count - ClassCount));
    if Spread > Best then
    begin
      Best := Spread;
      Threshold := I;
    end;
  end;
  for I := 0 to High(Image.Samples) do
    if Image.Samples[I] <= Threshold then Image.Samples[I] := 0 else Image.Samples[I] := 255;
end;

function SkewAngle(const Image: TGrayImage): Double;
var
  Ink: array of TPoint;
  Rows: TIntArray;
  Step, X, Y, P, N, Candidate, Offset, I, Pad: Integer;
  Tangent, Found, Best, Score: Double;
begin
  Result := 0;
  Step := Max(1, Round(Sqrt(Length(Image.Samples) / 85000)));
  SetLength(Ink, Min(200000, ((Image.Width + Step - 1) div Step) * ((Image.Height + Step - 1) div Step)));
  N := 0;
  Y := 0;
  while (Y < Image.Height) and (N < Length(Ink)) do
  begin
    P := Y * Image.Width;
    X := 0;
    while (X < Image.Width) and (N < Length(Ink)) do
    begin
      if Image.Samples[P + X] < 110 then
      begin
        Ink[N] := Point(X - Image.Width div 2, Y);
        Inc(N);
      end;
      Inc(X, Step);
    end;
    Inc(Y, Step);
  end;
  if N < 30 then Exit;
  Pad := Image.Width div 5 + 5;
  SetLength(Rows, Image.Height + 2 * Pad);
  Best := -1;
  Found := 0;
  for Candidate := -28 to 28 do
  begin
    Tangent := Tan(Candidate * Pi / 720);
    FillChar(Rows[0], Length(Rows) * SizeOf(Integer), 0);
    for I := 0 to N - 1 do
    begin
      Offset := Ink[I].Y + Pad + Round(Tangent * Ink[I].X);
      Inc(Rows[Offset]);
    end;
    Score := 0;
    for I := 0 to High(Rows) do Score := Score + Sqr(Double(Rows[I]));
    if (Score > Best) or ((Score = Best) and (Abs(Candidate) < Abs(Found))) then
    begin
      Best := Score;
      Found := Candidate;
    end;
  end;
  if Abs(Found) < 1 then Exit;
  Result := Found * Pi / 720;
end;

function Rotated(const Image: TGrayImage; Angle: Double): TGrayImage;
var
  CA, SA, XX, YY, HX, HY, OX, OY: Double;
  X, Y, IX, IY: Integer;
begin
  if Abs(Angle) < 0.000001 then Exit(Image);
  Result := Default(TGrayImage);
  CA := Cos(Angle);
  SA := Sin(Angle);
  Result.Width := Ceil(Abs(CA) * Image.Width + Abs(SA) * Image.Height - 0.0001);
  Result.Height := Ceil(Abs(CA) * Image.Height + Abs(SA) * Image.Width - 0.0001);
  if Int64(Result.Width) * Result.Height > MaxScanPixels * 2 then
    raise EPdf.Create('Deskewed image exceeds the OCR pixel limit');
  SetLength(Result.Samples, Result.Width * Result.Height);
  HX := Image.Width / 2;
  HY := Image.Height / 2;
  OX := Result.Width / 2;
  OY := Result.Height / 2;
  for Y := 0 to Result.Height - 1 do
  begin
    XX := -OX * CA + (Y - OY) * SA + HX;
    YY := OX * SA + (Y - OY) * CA + HY;
    for X := 0 to Result.Width - 1 do
    begin
      IX := Round(XX);
      IY := Round(YY);
      if (IX >= 0) and (IX < Image.Width) and (IY >= 0) and (IY < Image.Height) then
        Result.Samples[Y * Result.Width + X] := Image.Samples[IY * Image.Width + IX]
      else Result.Samples[Y * Result.Width + X] := 255;
      XX := XX + CA;
      YY := YY - SA;
    end;
  end;
end;

function TOcrEngine.Recognize(Doc: TPdfDocument; Page: Integer; const Region: TPdfRect;
  HasRegion: Boolean): TOcrPage;
var
  Size: TPageSize;
  Scale, Angle, Deskew, CA, SA: Double;
  Width, Height, N, Mode, Detected, L, T, R, B: LongInt;
  Tile: TRect;
  A, C: TPoint;
  Orig, Clean, Upright: TGrayImage;
  Raster: TPixels;
  X0, Y0, XW, YW, XH, YH: Double;
  RotationConfidence, ScriptConfidence: Single;
  Iterator, PageIter, Monitor: Pointer;
  Value: PAnsiChar;
  WordEntry: TOcrWord;
  UpperRight: TPdfPoint;

  function PdfPoint(X, Y: Integer): TPdfPoint;
  var
    U, V, PX, PY: Double;
  begin
    U := X - Clean.Width / 2;
    V := Y - Clean.Height / 2;
    PX := EnsureRange(U * CA + V * SA + Orig.Width / 2, 0.0, Orig.Width) + Tile.Left;
    PY := EnsureRange(-U * SA + V * CA + Orig.Height / 2, 0.0, Orig.Height) + Tile.Top;
    Result.X := X0 + (XW - X0) * (PX / Width) + (XH - X0) * (PY / Height);
    Result.Y := Y0 + (YW - Y0) * (PX / Width) + (YH - Y0) * (PY / Height);
  end;

begin
  Result := Default(TOcrPage);
  Result.Page := Page;
  CheckCancelled;
  Doc.Require(pcCopy);
  if not HasRegion and not FOptions.AllowExistingText and (Trim(Doc.Text(Page)) <> '') then
    raise EPdf.CreateFmt('Page %d already contains text', [Page]);
  Size := Doc.PageSize(Page);
  Scale := Min(FOptions.DPI / 72, Sqrt(MaxScanPixels / (Size.Width * Size.Height)));
  Width := Max(1, Round(Size.Width * Scale));
  Height := Max(1, Round(Size.Height * Scale));
  if (Width > 20000) or (Height > 20000) then raise EPdf.Create('Page dimensions exceed the OCR limit');
  Tile := Rect(0, 0, Width, Height);
  Mode := 3; // Tesseract automatic page segmentation without orientation.
  if HasRegion then
  begin
    A := Doc.PageToPixel(Page, Width, Height, 0, Region.Left, Region.Bottom);
    C := Doc.PageToPixel(Page, Width, Height, 0, Region.Right, Region.Top);
    Tile := Rect(EnsureRange(Min(A.X, C.X), 0, Width), EnsureRange(Min(A.Y, C.Y), 0, Height),
      EnsureRange(Max(A.X, C.X), 0, Width), EnsureRange(Max(A.Y, C.Y), 0, Height));
    if (Tile.Width < 8) or (Tile.Height < 8) then raise EPdf.Create('OCR region is too small');
    Mode := 6; // One uniform block of text in a selected region.
  end;
  Raster.Width := Tile.Width;
  Raster.Height := Tile.Height;
  SetLength(Raster.BGRA, SizeInt(Tile.Width) * Tile.Height * 4);
  Doc.RenderInto(Page, Width, Height, 0, Tile, Pointer(Raster.BGRA), Length(Raster.BGRA),
    False, False, False, FRenderCancel);
  CheckCancelled;
  Orig := Grayscale(Raster);
  Raster.BGRA := nil;
  if FOptions.Denoise then Despeckle(Orig);
  CheckCancelled;
  if FOptions.Binarize then Binarize(Orig);
  CheckCancelled;
  Angle := 0;
  if (FOrientation <> nil) and not HasRegion then
  begin
    RotationConfidence := 0;
    ScriptConfidence := 0;
    Detected := 0;
    TessBaseAPISetImage(FOrientation, Pointer(Orig.Samples), Orig.Width, Orig.Height, 1, Orig.Width);
    TessBaseAPISetSourceResolution(FOrientation, Round(Scale * 72));
    // Tesseract 5.2 returns a borrowed script name. Only the orientation is needed.
    if (TessBaseAPIDetectOrientationScript(FOrientation, @Detected, @RotationConfidence,
      nil, @ScriptConfidence) <> 0) and (RotationConfidence >= 4) and
      ((Detected = 90) or (Detected = 180) or (Detected = 270)) then
      Angle := -Detected * Pi / 180;
  end;
  Upright := Rotated(Orig, Angle);
  CheckCancelled;
  Deskew := 0;
  if FOptions.Deskew then Deskew := SkewAngle(Upright);
  CheckCancelled;
  Angle := Angle + Deskew;
  if Abs(Deskew) > 0 then Clean := Rotated(Orig, Angle)
  else Clean := Upright;
  Upright.Samples := nil;
  CheckCancelled;
  CA := Cos(Angle);
  SA := Sin(Angle);
  Doc.PixelToPage(Page, Width, Height, 0, 0, 0, X0, Y0);
  Doc.PixelToPage(Page, Width, Height, 0, Width, 0, XW, YW);
  Doc.PixelToPage(Page, Width, Height, 0, 0, Height, XH, YH);
  TessBaseAPISetPageSegMode(FApi, Mode);
  TessBaseAPISetImage(FApi, Pointer(Clean.Samples), Clean.Width, Clean.Height, 1, Clean.Width);
  TessBaseAPISetSourceResolution(FApi, Round(Scale * 72));
  Monitor := TessMonitorCreate();
  if Monitor = nil then raise EPdf.Create('Could not allocate OCR progress state');
  try
    TessMonitorSetDeadlineMSecs(Monitor, 120000);
    if Assigned(FCancel) then
    begin
      TessMonitorSetCancelFunc(Monitor, FCancel);
      TessMonitorSetCancelThis(Monitor, FCancelState);
    end;
    if TessBaseAPIRecognize(FApi, Monitor) <> 0 then
      raise EPdf.CreateFmt('OCR on page %d failed, timed out, or was canceled', [Page]);
  finally
    TessMonitorDelete(Monitor);
  end;
  Iterator := TessBaseAPIGetIterator(FApi);
  if Iterator = nil then Exit;
  try
    N := 0;
    repeat
      Value := TessResultIteratorGetUTF8Text(Iterator, RilWord);
      if Value = nil then Continue;
      try
        PageIter := TessResultIteratorGetPageIteratorConst(Iterator);
        if (PageIter = nil) or (TessPageIteratorBoundingBox(PageIter, RilWord, @L, @T, @R, @B) = 0) then Continue;
        if N >= MaxOcrWords then raise EPdf.Create('OCR page exceeds the word limit');
        WordEntry.Value := Trim(UTF8String(Value));
        if WordEntry.Value = '' then Continue;
        WordEntry.Confidence := TessResultIteratorConfidence(Iterator, RilWord);
        WordEntry.LineStart := TessPageIteratorIsAtBeginningOf(PageIter, RilTextLine) <> 0;
        WordEntry.UpperLeft := PdfPoint(L, T);
        WordEntry.LowerLeft := PdfPoint(L, B);
        WordEntry.LowerRight := PdfPoint(R, B);
        UpperRight := PdfPoint(R, T);
        with WordEntry do
        begin
          Box.Left := Min(Min(UpperLeft.X, LowerLeft.X), Min(LowerRight.X, UpperRight.X));
          Box.Right := Max(Max(UpperLeft.X, LowerLeft.X), Max(LowerRight.X, UpperRight.X));
          Box.Bottom := Min(Min(UpperLeft.Y, LowerLeft.Y), Min(LowerRight.Y, UpperRight.Y));
          Box.Top := Max(Max(UpperLeft.Y, LowerLeft.Y), Max(LowerRight.Y, UpperRight.Y));
        end;
        if N = Length(Result.Words) then SetLength(Result.Words, Min(MaxOcrWords, Max(16, N * 2)));
        Result.Words[N] := WordEntry;
        Inc(N);
      finally
        TessDeleteText(Value);
      end;
    until TessResultIteratorNext(Iterator, RilWord) = 0;
    SetLength(Result.Words, N);
  finally
    TessResultIteratorDelete(Iterator);
  end;
end;

function CloneDict(Q: TQPdf; Source: TQObj): TQObj;
var
  Name: string;
begin
  Result := Q.NewDict;
  for Name in Q.Keys(Source) do Q.Put(Result, Name, Q.Key(Source, Name));
end;

function InvisibleFont(Q: TQPdf; const CodePoints: TCodePointMap): TQObj;
var
  CIDFont, CIDInfo, FontDescriptor, Box, Kids: TQObj;
  Data: RawByteString;
  I, EndBlock: Integer;
  CP: Cardinal;
  HexUnicode: string;
begin
  Data := '/CIDInit /ProcSet findresource begin'#10'12 dict begin'#10'begincmap'#10 +
    '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def'#10 +
    '/CMapName /PdfCraftPasUnicode def /CMapType 2 def'#10 +
    '1 begincodespacerange <0000> <FFFF> endcodespacerange'#10;
  I := 0;
  while I < CodePoints.Count do
  begin
    EndBlock := Min(CodePoints.Count, I + 100);
    Data := Data + IntToStr(EndBlock - I) + ' beginbfchar'#10;
    while I < EndBlock do
    begin
      CP := CodePoints.Keys[I];
      if CP <= $FFFF then HexUnicode := IntToHex(CP, 4)
      else
      begin
        Dec(CP, $10000);
        HexUnicode := IntToHex($D800 or (CP shr 10), 4) + IntToHex($DC00 or (CP and $3FF), 4);
      end;
      Data := Data + '<' + IntToHex(CodePoints.Data[I], 4) + '> <' + HexUnicode + '>'#10;
      Inc(I);
    end;
    Data := Data + 'endbfchar'#10;
  end;
  Data := Data + 'endcmap CMapName currentdict /CMap defineresource pop end end'#10;
  CIDInfo := Q.NewDict;
  Q.Put(CIDInfo, '/Registry', Q.NewText('Adobe'));
  Q.Put(CIDInfo, '/Ordering', Q.NewText('Identity'));
  Q.Put(CIDInfo, '/Supplement', Q.NewInt(0));
  FontDescriptor := Q.NewDict;
  Q.Put(FontDescriptor, '/Type', Q.NewName('/FontDescriptor'));
  Q.Put(FontDescriptor, '/FontName', Q.NewName('/Helvetica'));
  Q.Put(FontDescriptor, '/Flags', Q.NewInt(4));
  Q.Put(FontDescriptor, '/Ascent', Q.NewInt(800));
  Q.Put(FontDescriptor, '/Descent', Q.NewInt(-200));
  Q.Put(FontDescriptor, '/CapHeight', Q.NewInt(720));
  Q.Put(FontDescriptor, '/ItalicAngle', Q.NewInt(0));
  Q.Put(FontDescriptor, '/StemV', Q.NewInt(80));
  Box := Q.NewArray;
  Q.Add(Box, Q.NewInt(0)); Q.Add(Box, Q.NewInt(-200));
  Q.Add(Box, Q.NewInt(1000)); Q.Add(Box, Q.NewInt(900));
  Q.Put(FontDescriptor, '/FontBBox', Box);
  CIDFont := Q.NewDict;
  Q.Put(CIDFont, '/Type', Q.NewName('/Font'));
  Q.Put(CIDFont, '/Subtype', Q.NewName('/CIDFontType2'));
  Q.Put(CIDFont, '/BaseFont', Q.NewName('/Helvetica'));
  Q.Put(CIDFont, '/CIDSystemInfo', CIDInfo);
  Q.Put(CIDFont, '/FontDescriptor', Q.Indirect(FontDescriptor));
  Q.Put(CIDFont, '/DW', Q.NewInt(1000));
  Q.Put(CIDFont, '/CIDToGIDMap', Q.NewName('/Identity'));
  Kids := Q.NewArray;
  Q.Add(Kids, Q.Indirect(CIDFont));
  Result := Q.NewDict;
  Q.Put(Result, '/Type', Q.NewName('/Font'));
  Q.Put(Result, '/Subtype', Q.NewName('/Type0'));
  Q.Put(Result, '/BaseFont', Q.NewName('/Helvetica'));
  Q.Put(Result, '/Encoding', Q.NewName('/Identity-H'));
  Q.Put(Result, '/DescendantFonts', Kids);
  Q.Put(Result, '/ToUnicode', Q.NewStream(Data));
  Result := Q.Indirect(Result);
end;

function OcrPdf(Doc: TPdfDocument; const Pages: TOcrPages): TBytes;
var
  Q: TQPdf;
  Map: TCodePointMap;
  EncodedStreams: array of RawByteString;
  OcrPage: TOcrPage;
  WordEntry: TOcrWord;
  Font, Page, Res, Fonts, Old, Arr: TQObj;
  Encoded: RawByteString;
  DX, DY, HX, HY, BaseX, BaseY: Double;
  Seen: array of Boolean;
  I, J, CodeCount, WordCount: Integer;
  Key: string;

  function Encode(const Value: string; out Count: Integer): RawByteString;
  var
    W: UnicodeString;
    I, CID, Index: Integer;
    CP, Pair: Cardinal;
  begin
    Result := '';
    Count := 0;
    W := UTF8Decode(Value);
    I := 1;
    while I <= Length(W) do
    begin
      CP := Ord(W[I]);
      Inc(I);
      if (CP >= $D800) and (CP <= $DBFF) and (I <= Length(W)) then
      begin
        Pair := Ord(W[I]);
        if (Pair >= $DC00) and (Pair <= $DFFF) then
        begin
          CP := $10000 + ((CP - $D800) shl 10) + Pair - $DC00;
          Inc(I);
        end;
      end;
      if CP < 32 then CP := 32;
      Index := Map.IndexOf(CP);
      if Index < 0 then
      begin
        CID := Map.Count + 1;
        if CID >= 65535 then raise EPdf.Create('The OCR text exceeds the Unicode character limit');
        Map.Add(CP, CID);
      end
      else CID := Map.Data[Index];
      Result := Result + IntToHex(CID, 4);
      Inc(Count);
    end;
  end;

begin
  Doc.Require(pcModify);
  Doc.Require(pcCopy);
  if (Length(Pages) = 0) or (Length(Pages) > Doc.PageCount) then
    raise EPdf.Create('Choose pages with recognized text');
  Map := TCodePointMap.Create;
  Q := nil;
  try
    Map.Sorted := True;
    SetLength(Seen, Doc.PageCount + 1);
    SetLength(EncodedStreams, Length(Pages));
    WordCount := 0;
    for I := 0 to High(Pages) do
    begin
      OcrPage := Pages[I];
      if (OcrPage.Page < 1) or (OcrPage.Page > Doc.PageCount) or Seen[OcrPage.Page] then
        raise EPdf.Create('OCR page is out of range or duplicated');
      Seen[OcrPage.Page] := True;
      for WordEntry in OcrPage.Words do
      begin
        if (WordEntry.Value = '') or (Length(WordEntry.Value) > 4096) then Continue;
        Inc(WordCount);
        if WordCount > 400000 then raise EPdf.Create('The searchable PDF exceeds the OCR word limit');
        Encoded := Encode(WordEntry.Value, CodeCount);
        if CodeCount = 0 then Continue;
        DX := (WordEntry.LowerRight.X - WordEntry.LowerLeft.X) / CodeCount;
        DY := (WordEntry.LowerRight.Y - WordEntry.LowerLeft.Y) / CodeCount;
        HX := WordEntry.UpperLeft.X - WordEntry.LowerLeft.X;
        HY := WordEntry.UpperLeft.Y - WordEntry.LowerLeft.Y;
        BaseX := WordEntry.LowerLeft.X + HX * 0.22;
        BaseY := WordEntry.LowerLeft.Y + HY * 0.22;
        if (Sqr(DX) + Sqr(DY) < 0.000001) or (Sqr(HX) + Sqr(HY) < 0.000001) then Continue;
        EncodedStreams[I] := EncodedStreams[I] + PdfNumber(DX) + ' ' + PdfNumber(DY) + ' ' +
          PdfNumber(HX) + ' ' + PdfNumber(HY) + ' ' + PdfNumber(BaseX) + ' ' +
          PdfNumber(BaseY) + ' Tm <' + Encoded + '> Tj'#10;
      end;
    end;
    if WordCount = 0 then raise EPdf.Create('OCR did not produce any text');
    Q := Doc.OpenObjects;
    Font := InvisibleFont(Q, Map);
    for I := 0 to High(Pages) do
    begin
      if EncodedStreams[I] = '' then Continue;
      Page := Q.Page(Pages[I].Page);
      Res := CloneDict(Q, Q.InheritedKey(Page, '/Resources'));
      Fonts := CloneDict(Q, Q.Key(Res, '/Font'));
      Key := '/PCocr';
      J := 0;
      while Q.Has(Fonts, Key) do
      begin
        Inc(J);
        Key := '/PCocr' + IntToStr(J);
      end;
      Q.Put(Fonts, Key, Font);
      Q.Put(Res, '/Font', Fonts);
      Q.Put(Page, '/Resources', Res);
      Old := Q.Key(Page, '/Contents');
      Arr := Q.NewArray;
      // Save and restore the graphics state around existing marks.
      if (Q.Count(Old) > 0) or Q.IsStream(Old) then Q.Add(Arr, Q.NewStream('q'#10));
      if Q.IsArray(Old) then
        for J := 0 to Q.Count(Old) - 1 do Q.Add(Arr, Q.Item(Old, J))
      else if Q.IsStream(Old) then Q.Add(Arr, Old);
      if Q.Count(Arr) > 0 then Q.Add(Arr, Q.NewStream('Q'#10));
      Q.Add(Arr, Q.NewStream('q BT ' + Key + ' 1 Tf 3 Tr'#10 + EncodedStreams[I] + 'ET Q'#10));
      Q.Put(Page, '/Contents', Arr);
    end;
    Result := Q.Edited;
  finally
    Q.Free;
    Map.Free;
  end;
end;

type
  TEditableOcrRun = record
    FontName, Codes: RawByteString;
    Advance: Double;
  end;
  TEditableOcrRuns = array of TEditableOcrRun;

  TEditableOcrFonts = class
  private type
    TGlyph = record
      CodePoint: Cardinal;
      Outline: TOcrOutline;
    end;
  private const
    GlyphsPerFont = 255;
    MaxGlyphs = 2400;
  private
    FOutlineSource: TOcrGlyphOutlines;
    FIndex: TCodePointMap;
    FGlyphs: array of TGlyph;
    function GlyphIndex(CodePoint: Cardinal): Integer;
    function MakeFont(Q: TQPdf; First, Count: Integer): TQObj;
  public
    constructor Create;
    destructor Destroy; override;
    function Encode(const WordText: UnicodeString; out Ink: TPdfRect): TEditableOcrRuns;
    procedure PutFonts(Q: TQPdf; Fonts: TQObj);
  end;

constructor TEditableOcrFonts.Create;
begin
  inherited Create;
  FIndex := TCodePointMap.Create;
  FIndex.Sorted := True;
end;

destructor TEditableOcrFonts.Destroy;
begin
  FOutlineSource.Free;
  FIndex.Free;
  inherited Destroy;
end;

function TEditableOcrFonts.GlyphIndex(CodePoint: Cardinal): Integer;
var
  Existing: Integer;
  Outline: TOcrOutline;
begin
  Existing := FIndex.IndexOf(CodePoint);
  if Existing >= 0 then Exit(FIndex.Data[Existing]);
  Result := Length(FGlyphs);
  if Result >= MaxGlyphs then
    raise EPdf.Create('Editable OCR supports up to 2,400 different outline glyphs per document. Choose fewer pages or searchable PDF.');
  if FOutlineSource = nil then FOutlineSource := TOcrGlyphOutlines.Create;
  Outline := FOutlineSource.Read(CodePoint);
  SetLength(FGlyphs, Result + 1);
  FGlyphs[Result].CodePoint := CodePoint;
  FGlyphs[Result].Outline := Outline;
  FIndex.Add(CodePoint, Result);
end;

function TEditableOcrFonts.Encode(const WordText: UnicodeString; out Ink: TPdfRect): TEditableOcrRuns;
var
  Points: UCS4String;
  I, Glyph, Group, PreviousGroup, Run: Integer;
  Outline: TOcrOutline;
  Position: Double;
  HasInk: Boolean;
begin
  Result := nil;
  Ink := Default(TPdfRect);
  HasInk := False;
  Position := 0;
  Points := UnicodeStringToUCS4String(WordText);
  PreviousGroup := -1;
  Run := -1;
  for I := 0 to High(Points) do
  begin
    if Points[I] = 0 then Break;
    Glyph := GlyphIndex(Points[I]);
    Group := Glyph div GlyphsPerFont;
    if Group <> PreviousGroup then
    begin
      Inc(Run);
      SetLength(Result, Run + 1);
      Result[Run].FontName := '/OCU' + IntToStr(Group);
      PreviousGroup := Group;
    end;
    Result[Run].Codes := Result[Run].Codes + IntToHex(Glyph mod GlyphsPerFont + 1, 2);
    Outline := FGlyphs[Glyph].Outline;
    if (Outline.Right > Outline.Left) and (Outline.Top > Outline.Bottom) then
    begin
      if HasInk then
      begin
        Ink.Left := Min(Ink.Left, Position + Outline.Left);
        Ink.Bottom := Min(Ink.Bottom, Outline.Bottom);
        Ink.Right := Max(Ink.Right, Position + Outline.Right);
        Ink.Top := Max(Ink.Top, Outline.Top);
      end
      else
      begin
        Ink.Left := Position + Outline.Left;
        Ink.Bottom := Outline.Bottom;
        Ink.Right := Position + Outline.Right;
        Ink.Top := Outline.Top;
        HasInk := True;
      end;
    end;
    Position := Position + Outline.Advance;
    Result[Run].Advance := Result[Run].Advance + Outline.Advance;
  end;
end;

function Utf16Hex(CodePoint: Cardinal): RawByteString;
begin
  if CodePoint <= $FFFF then Exit(IntToHex(CodePoint, 4));
  Dec(CodePoint, $10000);
  Result := IntToHex($D800 + (CodePoint shr 10), 4) + IntToHex($DC00 + (CodePoint and $3FF), 4);
end;

function TEditableOcrFonts.MakeFont(Q: TQPdf; First, Count: Integer): TQObj;
var
  Glyphs, Widths, Encoding, Differences, Box, Matrix: TQObj;
  Glyph: TGlyph;
  I, Block: Integer;
  Bounds: TPdfRect;
  Key, GlyphHeader: RawByteString;
  CMap: TStringBuilder;
begin
  Result := Q.Indirect(Q.NewDict);
  Q.Put(Result, '/Type', Q.NewName('/Font'));
  Q.Put(Result, '/Subtype', Q.NewName('/Type3'));
  Q.Put(Result, '/Resources', Q.NewDict);
  Q.Put(Result, '/FirstChar', Q.NewInt(1));
  Q.Put(Result, '/LastChar', Q.NewInt(Count));
  Matrix := Q.NewArray;
  Q.Add(Matrix, Q.NewNumber(0.001));
  Q.Add(Matrix, Q.NewInt(0));
  Q.Add(Matrix, Q.NewInt(0));
  Q.Add(Matrix, Q.NewNumber(0.001));
  Q.Add(Matrix, Q.NewInt(0));
  Q.Add(Matrix, Q.NewInt(0));
  Q.Put(Result, '/FontMatrix', Matrix);
  Glyphs := Q.NewDict;
  Widths := Q.NewArray;
  Encoding := Q.NewDict;
  Differences := Q.NewArray;
  Q.Put(Encoding, '/Type', Q.NewName('/Encoding'));
  Q.Add(Differences, Q.NewInt(1));
  Bounds := Default(TPdfRect);
  CMap := TStringBuilder.Create;
  try
    CMap.Append('/CIDInit /ProcSet findresource begin'#10'12 dict begin'#10'begincmap'#10 +
      '/CIDSystemInfo <</Registry (Adobe) /Ordering (UCS) /Supplement 0>> def'#10 +
      '/CMapName /PdfCraft-OCR def'#10'/CMapType 2 def'#10 +
      '1 begincodespacerange'#10'<00> <FF>'#10'endcodespacerange'#10);
    for I := 0 to Count - 1 do
    begin
      Glyph := FGlyphs[First + I];
      Key := '/g' + IntToHex(I + 1, 2);
      with Glyph.Outline do
      begin
        GlyphHeader := PdfNumber(Advance) + ' 0 ' + PdfNumber(Left) + ' ' + PdfNumber(Bottom) + ' ' +
          PdfNumber(Right) + ' ' + PdfNumber(Top) + ' d1'#10;
        Q.Put(Glyphs, Key, Q.NewStream(GlyphHeader + Commands));
        Q.Add(Widths, Q.NewNumber(Advance));
        Bounds.Left := Min(Bounds.Left, Left);
        Bounds.Bottom := Min(Bounds.Bottom, Bottom);
        Bounds.Right := Max(Bounds.Right, Right);
        Bounds.Top := Max(Bounds.Top, Top);
      end;
      Q.Add(Differences, Q.NewName(Key));
      Block := I mod 100;
      if Block = 0 then CMap.Append(Min(100, Count - I)).Append(' beginbfchar'#10);
      CMap.Append('<').Append(IntToHex(I + 1, 2)).Append('> <').Append(Utf16Hex(Glyph.CodePoint)).Append('>'#10);
      if (Block = 99) or (I = Count - 1) then CMap.Append('endbfchar'#10);
    end;
    CMap.Append('endcmap CMapName currentdict /CMap defineresource pop end end'#10);
    Q.Put(Result, '/ToUnicode', Q.NewStream(CMap.ToString));
  finally
    CMap.Free;
  end;
  Box := Q.NewArray;
  Q.Add(Box, Q.NewNumber(Bounds.Left));
  Q.Add(Box, Q.NewNumber(Bounds.Bottom));
  Q.Add(Box, Q.NewNumber(Bounds.Right));
  Q.Add(Box, Q.NewNumber(Bounds.Top));
  Q.Put(Result, '/FontBBox', Box);
  Q.Put(Result, '/CharProcs', Glyphs);
  Q.Put(Result, '/Widths', Widths);
  Q.Put(Encoding, '/Differences', Differences);
  Q.Put(Result, '/Encoding', Encoding);
end;

procedure TEditableOcrFonts.PutFonts(Q: TQPdf; Fonts: TQObj);
var
  First: Integer;
begin
  First := 0;
  while First < Length(FGlyphs) do
  begin
    Q.Put(Fonts, '/OCU' + IntToStr(First div GlyphsPerFont),
      MakeFont(Q, First, Min(GlyphsPerFont, Length(FGlyphs) - First)));
    Inc(First, GlyphsPerFont);
  end;
end;

function EditableOcrPdf(Doc: TPdfDocument; const Pages: TOcrPages): TBytes;
var
  Q: TQPdf;
  PageObj, Resources, Fonts, Font: TQObj;
  OutlineFonts: TEditableOcrFonts;
  DC: HDC;
  MeasureFont, PriorFont: HGDIOBJ;
  Description: TLogFontW;
  Display: TPdfAffine;
  Extent: Windows.TSize;
  Size: TPageSize;
  Layout: array of Integer;
  Number, I, Found, Total: Integer;
  WordItem: TOcrWord;
  Body: TStringBuilder;
  Runs: TEditableOcrRuns;
  Run: TEditableOcrRun;
  Encoded: RawByteString;
  W: UnicodeString;
  Ink: TPdfRect;
  XL, YL, XR, YR, XT, YT, DX, DY, HX, HY: Double;
  Advance, Offset, Fraction, LeftOffset, BottomOffset, VerticalScale: Double;
const
  MeasureSize = 1000;
begin
  Doc.Require(pcCopy);
  if (Length(Pages) = 0) or (Length(Pages) > Doc.PageCount) or (Doc.PageCount > 10000) then
    raise EPdf.Create('Choose recognized pages in a PDF with at most 10,000 pages');
  SetLength(Layout, Doc.PageCount + 1);
  for I := 0 to High(Pages) do
  begin
    Number := Pages[I].Page;
    if (Number < 1) or (Number > Doc.PageCount) or (Layout[Number] <> 0) then
      raise EPdf.Create('OCR page is out of range or duplicated');
    Layout[Number] := I + 1;
  end;
  Q := nil;
  OutlineFonts := nil;
  MeasureFont := 0;
  PriorFont := 0;
  DC := CreateCompatibleDC(0);
  if DC = 0 then RaiseLastOSError;
  try
    Description := Default(TLogFontW);
    Description.lfHeight := -MeasureSize;
    Description.lfCharSet := ANSI_CHARSET;
    W := 'Arial';
    Move(W[1], Description.lfFaceName[0], Length(W) * SizeOf(WideChar));
    MeasureFont := CreateFontIndirectW(Description);
    if MeasureFont = 0 then RaiseLastOSError;
    PriorFont := SelectObject(DC, MeasureFont);
    if PriorFont = 0 then RaiseLastOSError;
    Q := TQPdf.Create;
    OutlineFonts := TEditableOcrFonts.Create;
    Fonts := Q.Indirect(Q.NewDict);
    Font := Q.Indirect(Q.NewDict);
    Q.Put(Font, '/Type', Q.NewName('/Font'));
    Q.Put(Font, '/Subtype', Q.NewName('/Type1'));
    Q.Put(Font, '/BaseFont', Q.NewName('/Helvetica'));
    Q.Put(Font, '/Encoding', Q.NewName('/WinAnsiEncoding'));
    Q.Put(Fonts, '/OCR', Font);
    Total := 0;
    for Number := 1 to Doc.PageCount do
    begin
      Size := Doc.PageSize(Number);
      AddBlank(Q, 0, Size.Width, Size.Height);
      Found := Layout[Number];
      if Found = 0 then Continue;
      Display := Doc.DisplayMatrix(Number);
      Body := TStringBuilder.Create;
      try
        for WordItem in Pages[Found - 1].Words do
        begin
          if Trim(WordItem.Value) = '' then Continue;
          if (Length(WordItem.Value) > 4096) or (Pos(#0, WordItem.Value) <> 0) then
            raise EPdf.Create('An OCR word exceeds its text limit');
          W := UTF8Decode(WordItem.Value);
          Runs := nil;
          try
            Encoded := WinAnsiHex(WordItem.Value);
          except
            on E: EPdf do Encoded := '';
          end;
          LeftOffset := 0;
          BottomOffset := 0.11;
          VerticalScale := 1.15;
          if Encoded <> '' then
          begin
            if not GetTextExtentPoint32W(DC, PWideChar(W), Length(W), Extent) then RaiseLastOSError;
            SetLength(Runs, 1);
            Runs[0].FontName := '/OCR';
            Runs[0].Codes := Encoded;
            Runs[0].Advance := Extent.cx;
            Advance := Extent.cx;
          end
          else
          begin
            try
              Runs := OutlineFonts.Encode(W, Ink);
            except
              on E: EPdf do raise EPdf.CreateFmt('Page %d: %s', [Number, E.Message]);
            end;
            // Tesseract boxes describe the ink, including narrow CJK punctuation.
            Advance := Ink.Right - Ink.Left;
            if (Advance <= 0) or (Ink.Top <= Ink.Bottom) then Continue;
            LeftOffset := -Ink.Left / Advance;
            BottomOffset := -Ink.Bottom / (Ink.Top - Ink.Bottom);
            VerticalScale := MeasureSize / (Ink.Top - Ink.Bottom);
          end;
          if Advance <= 0 then Continue;
          MapPoint(Display, WordItem.LowerLeft.X, WordItem.LowerLeft.Y, XL, YL);
          MapPoint(Display, WordItem.LowerRight.X, WordItem.LowerRight.Y, XR, YR);
          MapPoint(Display, WordItem.UpperLeft.X, WordItem.UpperLeft.Y, XT, YT);
          DX := (XR - XL) * MeasureSize / Advance;
          DY := (YL - YR) * MeasureSize / Advance;
          HX := (XT - XL) * VerticalScale;
          HY := (YL - YT) * VerticalScale;
          if (Sqr(DX) + Sqr(DY) < 0.000001) or (Sqr(HX) + Sqr(HY) < 0.000001) then Continue;
          Offset := 0;
          for Run in Runs do
          begin
            Fraction := LeftOffset + Offset / Advance;
            Body.Append('BT ').Append(Run.FontName).Append(' 1 Tf ').Append(PdfNumber(DX)).Append(' ')
              .Append(PdfNumber(DY)).Append(' ').Append(PdfNumber(HX)).Append(' ').Append(PdfNumber(HY)).Append(' ')
              .Append(PdfNumber(XL + (XT - XL) * BottomOffset + (XR - XL) * Fraction)).Append(' ')
              .Append(PdfNumber(Size.Height - YL + (YL - YT) * BottomOffset + (YL - YR) * Fraction))
              .Append(' Tm <').Append(Run.Codes).Append('> Tj ET'#10);
            Offset := Offset + Run.Advance;
          end;
          Inc(Total);
          if Total > 400000 then raise EPdf.Create('The editable PDF exceeds the OCR word limit');
        end;
        if Body.Length = 0 then Continue;
        PageObj := Q.Page(Number);
        Resources := Q.Key(PageObj, '/Resources');
        Q.Put(Resources, '/Font', Fonts);
        Q.Put(PageObj, '/Contents', Q.NewStream(Body.ToString));
      finally
        Body.Free;
      end;
    end;
    if Total = 0 then raise EPdf.Create('OCR did not produce editable text');
    OutlineFonts.PutFonts(Q, Fonts);
    Result := Q.Rewrite;
  finally
    OutlineFonts.Free;
    Q.Free;
    if PriorFont <> 0 then SelectObject(DC, PriorFont);
    if MeasureFont <> 0 then DeleteObject(MeasureFont);
    DeleteDC(DC);
  end;
end;

end.
