unit pcredact;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase, pcdocument, pcrenderpipe;

type
  TRedactionMark = record
    Page: Integer;
    Box: TPdfRect;
    Fill: LongWord;
    Overlay: string;
    RepeatOverlay: Boolean;
  end;
  TRedactionMarks = array of TRedactionMark;

function ListRedactions(Doc: TPdfDocument): TRedactionMarks;
function MarkRedactions(Doc: TPdfDocument; const Marks: TRedactionMarks; const Author: string): TBytes;
function ClearRedactions(Doc: TPdfDocument; out Count: Integer): TBytes;
function RedactedRasterCopy(Doc: TPdfDocument; Renderer: TPdfRenderClient; DPI: Integer;
  EncryptedOutput: Boolean = False): TBytes;
function RedactedDocumentCopy(Doc: TPdfDocument; const Pages: TIntArray;
  Cancelled: TRenderCancelled = nil): TBytes;
function MakeRedactedCopySearchable(const Bytes: TBytes; DPI: Integer; const Language: string;
  Cancelled: TRenderCancelled; out Words: Integer): TBytes;

implementation

uses Math, Types, Windows, pcgeometry, pccontent, pcqpdf, pcqpdfapi, pcpages, pcsession, pcocr, pcmupdfapi;

const
  MaxMarks = 10000;
  PixelBudget = 80000000;

function ArrayOf(Q: TQPdf; const Numbers: array of Double): TQObj;
var
  Value: Double;
begin
  Result := Q.NewArray;
  for Value in Numbers do Q.Add(Result, Q.NewNumber(Value));
end;

function SafeCoordinate(Value: Double): Boolean;
begin
  Result := not (IsNan(Value) or IsInfinite(Value)) and (Abs(Value) < 10000000);
end;

function ValidMarkBox(const Box: TPdfRect): Boolean;
begin
  Result := SafeCoordinate(Box.Left) and SafeCoordinate(Box.Right) and SafeCoordinate(Box.Bottom) and
    SafeCoordinate(Box.Top) and HasArea(Box);
end;

function IsRedaction(Q: TQPdf; Annotation: TQObj): Boolean;
begin
  Result := Q.NameValue(Q.Key(Annotation, '/Subtype')) = '/Redact';
end;

function ReadMarks(Q: TQPdf; const Selected: TIntArray = nil): TRedactionMarks;
var
  Page, I, Used, PageCount: Integer;
  Annots, Annotation, Bounds, Color, RepeatValue: TQObj;
  M: TRedactionMark;
  Box: TPdfRect;
  Included: array of Boolean;

  function NumberValue(Obj: TQObj; Index: Integer): Double;
  var
    V: TQObj;
  begin
    V := Q.Item(Obj, Index);
    if not Q.IsNumber(V) then raise EPdf.Create('A redaction mark has invalid coordinates or colour');
    Result := Q.NumberValue(V);
    if not SafeCoordinate(Result) then raise EPdf.Create('A redaction mark has out-of-range coordinates or colour');
  end;

  function ReadColor(Index: Integer): LongWord;
  begin
    Result := Round(EnsureRange(NumberValue(Color, Index), Double(0), Double(1)) * 255);
  end;

  procedure AddBox(const Region: TPdfRect);
  begin
    if not ValidMarkBox(Region) then raise EPdf.Create('A redaction mark has an empty rectangle');
    if Used >= MaxMarks then raise EPdf.Create('The PDF has too many redaction marks');
    if Used = Length(Result) then SetLength(Result, Max(16, 2 * Used));
    M.Box := Region;
    Result[Used] := M;
    Inc(Used);
  end;

  procedure ReadQuads(Quads: TQObj);
  var
    PointCount, K, Corner: Integer;
    X, Y: Double;
    Region: TPdfRect;
  begin
    PointCount := Q.Count(Quads);
    if (PointCount mod 8 <> 0) or (PointCount > MaxMarks * 8) then
      raise EPdf.Create('A redaction mark has an invalid quadrilateral');
    for K := 0 to PointCount div 8 - 1 do
    begin
      Region.Left := NumberValue(Quads, K * 8);
      Region.Bottom := NumberValue(Quads, K * 8 + 1);
      Region.Right := Region.Left;
      Region.Top := Region.Bottom;
      for Corner := 1 to 3 do
      begin
        X := NumberValue(Quads, K * 8 + Corner * 2);
        Y := NumberValue(Quads, K * 8 + Corner * 2 + 1);
        Region.Left := Math.Min(Region.Left, X);
        Region.Bottom := Math.Min(Region.Bottom, Y);
        Region.Right := Math.Max(Region.Right, X);
        Region.Top := Math.Max(Region.Top, Y);
      end;
      AddBox(Region);
    end;
  end;

begin
  Result := nil;
  Used := 0;
  PageCount := Q.PageCount;
  if Length(Selected) > 0 then
  begin
    SetLength(Included, PageCount + 1);
    for Page in Selected do
    begin
      if (Page < 1) or (Page > PageCount) then raise EPdf.Create('Page number is out of range');
      Included[Page] := True;
    end;
  end;
  for Page := 1 to PageCount do
  begin
    if (Length(Included) > 0) and not Included[Page] then Continue;
    Annots := Q.Key(Q.Page(Page), '/Annots');
    if Q.Count(Annots) > MaxMarks then raise EPdf.Create('A page exceeds the annotation count limit');
    for I := 0 to Q.Count(Annots) - 1 do
    begin
      Annotation := Q.Item(Annots, I);
      if not IsRedaction(Q, Annotation) then Continue;
      M.Page := Page;
      M.Fill := 0;
      Color := Q.Key(Annotation, '/IC');
      if Q.Count(Color) = 3 then M.Fill := (ReadColor(0) shl 16) or (ReadColor(1) shl 8) or ReadColor(2)
      else if Q.Count(Color) = 1 then M.Fill := ReadColor(0) * $010101;
      M.Overlay := Q.TextValue(Q.Key(Annotation, '/OverlayText'));
      if Length(M.Overlay) > 4096 then raise EPdf.Create('Redaction label exceeds its length limit');
      RepeatValue := Q.Key(Annotation, '/Repeat');
      M.RepeatOverlay := (RepeatValue <> 0) and (qpdf_oh_is_bool(Q.Handle, RepeatValue) <> 0) and
        (qpdf_oh_get_bool_value(Q.Handle, RepeatValue) <> 0);
      Bounds := Q.Key(Annotation, '/QuadPoints');
      if Q.Count(Bounds) > 0 then ReadQuads(Bounds)
      else
      begin
        Bounds := Q.Key(Annotation, '/Rect');
        Box.Left := NumberValue(Bounds, 0);
        Box.Bottom := NumberValue(Bounds, 1);
        Box.Right := NumberValue(Bounds, 2);
        Box.Top := NumberValue(Bounds, 3);
        AddBox(Box);
      end;
    end;
  end;
  SetLength(Result, Used);
end;

function ListRedactions(Doc: TPdfDocument): TRedactionMarks;
var
  Q: TQPdf;
begin
  Q := Doc.OpenObjects;
  try
    Result := ReadMarks(Q);
  finally
    Q.Free;
  end;
end;

function MarkRedactions(Doc: TPdfDocument; const Marks: TRedactionMarks; const Author: string): TBytes;
var
  Q: TQPdf;
  P, Annots, Annot, Normal, Form, Appearance: TQObj;
  M: TRedactionMark;
  W, H: Double;
  N: Integer;
begin
  Doc.Require(pcComment);
  if Length(Marks) = 0 then Exit(Doc.Bytes);
  if (Length(Marks) > MaxMarks) or (Length(Author) > 1024) then raise EPdf.Create('Redaction marks exceed the input limit');
  Q := Doc.OpenObjects;
  try
    N := Length(ReadMarks(Q));
    if N + Length(Marks) > MaxMarks then raise EPdf.Create('The PDF has too many redaction marks');
    for M in Marks do
    begin
      if (Length(M.Overlay) > 4096) or (Pos(#0, M.Overlay) > 0) then
        raise EPdf.Create('Redaction label exceeds its limits');
      if not ValidMarkBox(M.Box) or not HasArea(IntersectBox(M.Box, Doc.PageBounds(M.Page))) then
        raise EPdf.Create('A redaction rectangle must intersect its page');
      P := Q.Page(M.Page);
      Annots := Q.Key(P, '/Annots');
      if not Q.IsArray(Annots) then
      begin
        Annots := Q.NewArray;
        Q.Put(P, '/Annots', Annots);
      end;
      Annot := Q.Indirect(Q.NewDict);
      Q.Put(Annot, '/Type', Q.NewName('/Annot'));
      Q.Put(Annot, '/Subtype', Q.NewName('/Redact'));
      Q.Put(Annot, '/NM', Q.NewText(NewId));
      Q.Put(Annot, '/T', Q.NewText(Author));
      Q.Put(Annot, '/P', P);
      Q.Put(Annot, '/F', Q.NewInt(4));
      Q.Put(Annot, '/Rect', ArrayOf(Q, [M.Box.Left, M.Box.Bottom, M.Box.Right, M.Box.Top]));
      Q.Put(Annot, '/IC', ArrayOf(Q, [((M.Fill shr 16) and 255) / 255,
        ((M.Fill shr 8) and 255) / 255, (M.Fill and 255) / 255]));
      if M.Overlay <> '' then
      begin
        Q.Put(Annot, '/OverlayText', Q.NewText(M.Overlay));
        Q.Put(Annot, '/DA', Q.NewText('/Helvetica 11 Tf 1 g'));
        Q.Put(Annot, '/Q', Q.NewInt(1));
        if M.RepeatOverlay then Q.Put(Annot, '/Repeat', qpdf_oh_new_bool(Q.Handle, 1));
      end;
      W := M.Box.Right - M.Box.Left;
      H := M.Box.Top - M.Box.Bottom;
      Normal := Q.NewStream('q 0.85 0.05 0.16 RG 1 w [3 2] 0 d 0 0 ' + PdfNumber(W) +
        ' ' + PdfNumber(H) + ' re S Q'#10);
      Form := qpdf_oh_get_dict(Q.Handle, Normal);
      Q.Put(Form, '/Type', Q.NewName('/XObject'));
      Q.Put(Form, '/Subtype', Q.NewName('/Form'));
      Q.Put(Form, '/BBox', ArrayOf(Q, [0, 0, W, H]));
      Appearance := Q.NewDict;
      Q.Put(Appearance, '/N', Normal);
      Q.Put(Annot, '/AP', Appearance);
      Q.Add(Annots, Annot);
    end;
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function ClearRedactions(Doc: TPdfDocument; out Count: Integer): TBytes;
var
  Q: TQPdf;
  Page, I: Integer;
  Annots: TQObj;
begin
  Doc.Require(pcComment);
  Count := 0;
  Q := Doc.OpenObjects;
  try
    for Page := 1 to Q.PageCount do
    begin
      Annots := Q.Key(Q.Page(Page), '/Annots');
      for I := Q.Count(Annots) - 1 downto 0 do
        if IsRedaction(Q, Q.Item(Annots, I)) then
        begin
          Q.Erase(Annots, I);
          Inc(Count);
        end;
    end;
    if Count > 0 then Result := Q.Edited else Result := Doc.Bytes;
  finally
    Q.Free;
  end;
end;

procedure DrawOverlay(var Image: TPixels; const Rect: TRect; const Mark: TRedactionMark;
  FontPixels: Integer);
var
  DC: HDC;
  Bitmap, Brush, Font, SavedBitmap, SavedFont: HGDIOBJ;
  BitmapInfo: Windows.TBitmapInfo;
  Bits: Pointer;
  Ink: PLongWord;
  LabelText: UnicodeString;
  Area: TRect;
  TextSize: TSize;
  W, H, X, Y, I, Luma, MeasuredHeight: Integer;
  Foreground, Background: COLORREF;

  procedure SelectFont(Size: Integer);
  begin
    if SavedFont <> 0 then SelectObject(DC, SavedFont);
    if Font <> 0 then DeleteObject(Font);
    Font := CreateFontW(-Size, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
      CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH, 'Arial');
    if Font = 0 then raise EPdf.Create('Windows could not prepare the redaction label');
    SavedFont := SelectObject(DC, Font);
  end;

begin
  W := Rect.Width;
  H := Rect.Height;
  FontPixels := Math.Min(FontPixels, H - 2);
  if (W < 4) or (FontPixels < 4) then raise EPdf.Create('Increase the resolution or make the redaction label box larger');
  LabelText := UTF8Decode(StringReplace(StringReplace(Mark.Overlay, #13, ' ', [rfReplaceAll]),
    #10, ' ', [rfReplaceAll]));
  DC := CreateCompatibleDC(0);
  if DC = 0 then RaiseLastOSError;
  Bitmap := 0;
  Brush := 0;
  Font := 0;
  SavedBitmap := 0;
  SavedFont := 0;
  try
    BitmapInfo := Default(Windows.TBitmapInfo);
    BitmapInfo.bmiHeader.biSize := SizeOf(BitmapInfo.bmiHeader);
    BitmapInfo.bmiHeader.biWidth := W;
    BitmapInfo.bmiHeader.biHeight := -H;
    BitmapInfo.bmiHeader.biPlanes := 1;
    BitmapInfo.bmiHeader.biBitCount := 32;
    BitmapInfo.bmiHeader.biCompression := BI_RGB;
    Bitmap := Windows.CreateDIBSection(DC, BitmapInfo, DIB_RGB_COLORS, Bits, 0, 0);
    if (Bitmap = 0) or (Bits = nil) then RaiseLastOSError;
    SavedBitmap := SelectObject(DC, Bitmap);
    Background := Windows.RGB((Mark.Fill shr 16) and 255, (Mark.Fill shr 8) and 255, Mark.Fill and 255);
    Brush := CreateSolidBrush(Background);
    if Brush = 0 then RaiseLastOSError;
    Area := Types.Rect(0, 0, W, H);
    Windows.FillRect(DC, Area, Brush);
    Luma := (77 * GetRValue(Background) + 150 * GetGValue(Background) + 29 * GetBValue(Background)) shr 8;
    if Luma >= 125 then Foreground := 0 else Foreground := $FFFFFF;
    Windows.SetTextColor(DC, Foreground);
    SetBkMode(DC, TRANSPARENT);
    SelectFont(FontPixels);
    if not GetTextExtentPoint32W(DC, PWideChar(LabelText), Length(LabelText), TextSize) then RaiseLastOSError;
    if TextSize.cx > W - 4 then
    begin
      FontPixels := Trunc(Int64(FontPixels) * (W - 4) / TextSize.cx);
      if FontPixels < 4 then raise EPdf.Create('Make the redaction label box wider or shorten the label');
      SelectFont(FontPixels);
      if not GetTextExtentPoint32W(DC, PWideChar(LabelText), Length(LabelText), TextSize) then RaiseLastOSError;
    end;
    if Mark.RepeatOverlay then
    begin
      Y := 1;
      MeasuredHeight := Math.Max(1, TextSize.cy + FontPixels div 2);
      while Y + TextSize.cy <= H do
      begin
        X := 2;
        while X + TextSize.cx < W do
        begin
          TextOutW(DC, X, Y, PWideChar(LabelText), Length(LabelText));
          Inc(X, Math.Max(1, TextSize.cx + FontPixels));
        end;
        Inc(Y, MeasuredHeight);
      end;
    end
    else if DrawTextW(DC, PWideChar(LabelText), Length(LabelText), Area,
      DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX) = 0 then
      raise EPdf.Create('Could not draw the redaction label');
    GdiFlush;
    Ink := PLongWord(Bits);
    for I := 1 to W * H do
    begin
      Ink^ := Ink^ or $FF000000;
      Inc(Ink);
    end;
    for Y := 0 to H - 1 do
      Move(PByte(Bits)[Y * W * 4], Image.BGRA[((Rect.Top + Y) * Image.Width + Rect.Left) * 4], W * 4);
  finally
    if SavedFont <> 0 then SelectObject(DC, SavedFont);
    if Font <> 0 then DeleteObject(Font);
    if SavedBitmap <> 0 then SelectObject(DC, SavedBitmap);
    if Bitmap <> 0 then DeleteObject(Bitmap);
    if Brush <> 0 then DeleteObject(Brush);
    DeleteDC(DC);
  end;
end;

procedure CoverPixels(var Image: TPixels; const Size: TPageSize; const Mark: TRedactionMark;
  const PageMatrix: TPdfAffine; var Budget: Int64);
var
  R: TPdfRect;
  L, T, Right, Bottom, X, Y: Integer;
  Color: LongWord;
  Scan: PLongWord;
begin
  R := MapBox(PageMatrix, Mark.Box);
  L := Floor(EnsureRange(R.Left / Size.Width * Image.Width - 1, Double(0), Double(Image.Width)));
  T := Floor(EnsureRange(R.Bottom / Size.Height * Image.Height - 1, Double(0), Double(Image.Height)));
  Right := Ceil(EnsureRange(R.Right / Size.Width * Image.Width + 1, Double(0), Double(Image.Width)));
  Bottom := Ceil(EnsureRange(R.Top / Size.Height * Image.Height + 1, Double(0), Double(Image.Height)));
  if (Right <= L) or (Bottom <= T) then raise EPdf.Create('A marked area could not be covered in the output');
  Dec(Budget, Int64(Right - L) * (Bottom - T));
  if Budget < 0 then raise EPdf.Create('The redaction marks exceed their pixel budget');
  if Trim(Mark.Overlay) <> '' then
  begin
    DrawOverlay(Image, Types.Rect(L, T, Right, Bottom), Mark,
      Math.Max(4, Round(11 * Image.Height / Size.Height)));
    Exit;
  end;
  Color := Mark.Fill or $FF000000;
  for Y := T to Bottom - 1 do
  begin
    Scan := PLongWord(@Image.BGRA[(Y * Image.Width + L) * 4]);
    for X := L to Right - 1 do
    begin
      Scan^ := Color;
      Inc(Scan);
    end;
  end;
end;

function RedactedRasterCopy(Doc: TPdfDocument; Renderer: TPdfRenderClient; DPI: Integer;
  EncryptedOutput: Boolean): TBytes;
var
  Q: TQPdf;
  RenderDocument: TPdfDocument;
  Marks: TRedactionMarks;
  Page, I, Removed, BaseW, BaseH: Integer;
  Size: TPageSize;
  Image: TPixels;
  Box: TPdfRect;
  M: TPdfAffine;
  Total, CoverBudget: Int64;
begin
  Doc.Require(pcModify);
  Doc.Require(pcCopy);
  if Doc.Access.Encrypted and (not Doc.Access.Owner or not EncryptedOutput) then
    raise EPdfPermission.Create('Encrypted documents require owner access and a new owner password for the redacted copy');
  if (DPI < 72) or (DPI > 300) then raise EPdf.Create('Choose a redaction output resolution between 72 and 300 DPI');
  Marks := ListRedactions(Doc);
  if Length(Marks) = 0 then raise EPdf.Create('Mark at least one area before applying redactions');
  RenderDocument := TPdfDocument.Create(ClearRedactions(Doc, Removed), Doc.Password);
  Q := nil;
  try
    Q := TQPdf.Create;
    Total := 0;
    CoverBudget := PixelBudget;
    I := 0;
    for Page := 1 to RenderDocument.PageCount do
    begin
      Size := RenderDocument.PageSize(Page);
      if (Size.Width > 30000) or (Size.Height > 30000) then raise EPdf.Create('A page is too large for the redaction output');
      BaseW := Ceil(Size.Width * DPI / 72);
      BaseH := Ceil(Size.Height * DPI / 72);
      Inc(Total, Int64(BaseW) * BaseH);
      if (Int64(BaseW) * BaseH > 32000000) or (Total > PixelBudget) then
        raise EPdf.Create('The redacted copy exceeds the pixel budget. Select a lower DPI or split the document first.');
      if Renderer <> nil then Image := Renderer.Render(RenderDocument.Bytes, RenderDocument.Password, Page, BaseW, BaseH,
        0, Types.Rect(0, 0, BaseW, BaseH), True, False, False)
      else Image := RenderDocument.Render(Page, BaseW, BaseH, 0, Types.Rect(0, 0, BaseW, BaseH));
      M := RenderDocument.DisplayMatrix(Page);
      while (I < Length(Marks)) and (Marks[I].Page = Page) do
      begin
        CoverPixels(Image, Size, Marks[I], M, CoverBudget);
        Inc(I);
      end;
      Box := Default(TPdfRect);
      Box.Right := Size.Width;
      Box.Top := Size.Height;
      AddBlank(Q, 0, Box.Right, Box.Top);
      PlaceImage(Q, Q.Page(Page), Image, Box);
    end;
    if I <> Length(Marks) then raise EPdf.Create('Some redaction marks were outside the output page range');
    // An entirely new catalogue and content streams contain only the covered pixels.
    Result := Q.Rewrite;
    VerifyPdf(Result, '');
  finally
    Q.Free;
    RenderDocument.Free;
  end;
end;

function NativeRedactionCancelled(User: Pointer): LongInt; cdecl;
type
  PRenderCancelled = ^TRenderCancelled;
begin
  try
    Result := Ord(Assigned(PRenderCancelled(User)^) and PRenderCancelled(User)^());
  except
    Result := 1;
  end;
end;

function AddRedactionLabels(const Bytes: TBytes; const Marks: TRedactionMarks;
  Cancelled: TRenderCancelled): TBytes;
var
  HasLabels: Boolean;
  Mark: TRedactionMark;
  LabelImage: TPixels;
  Work: TQPdf;
  Budget: Int64;
begin
  HasLabels := False;
  for Mark in Marks do
    if Trim(Mark.Overlay) <> '' then
    begin
      HasLabels := True;
      Break;
    end;
  if not HasLabels then Exit(Bytes);
  Work := TQPdf.Create(Bytes, '');
  try
    Budget := PixelBudget;
    for Mark in Marks do
    begin
      if Trim(Mark.Overlay) = '' then Continue;
      if Assigned(Cancelled) and Cancelled() then raise EPdf.Create('Redaction export cancelled');
      LabelImage.Width := Max(1, Ceil(2 * (Mark.Box.Right - Mark.Box.Left)));
      LabelImage.Height := Max(1, Ceil(2 * (Mark.Box.Top - Mark.Box.Bottom)));
      Dec(Budget, Int64(LabelImage.Width) * LabelImage.Height);
      if (LabelImage.Width > 8192) or (LabelImage.Height > 8192) or (Budget < 0) then
        raise EPdf.Create('The redaction labels exceed the output size limit');
      SetLength(LabelImage.BGRA, LabelImage.Width * LabelImage.Height * 4);
      DrawOverlay(LabelImage, Types.Rect(0, 0, LabelImage.Width, LabelImage.Height), Mark, 22);
      PlaceImage(Work, Work.Page(Mark.Page), LabelImage, Mark.Box);
    end;
    Result := Work.Rewrite;
  finally
    Work.Free;
  end;
end;

function RedactedDocumentCopy(Doc: TPdfDocument; const Pages: TIntArray;
  Cancelled: TRenderCancelled): TBytes;
var
  ObjectDoc: TQPdf;
  Native: Pointer;
  Info: TPCMDocInfo;
  Failure: TPCMError;
  Buffer: TPCMBuffer;
  Marks: TRedactionMarks;
  Areas: array of TPCMRedaction;
  I: Integer;
begin
  Doc.Require(pcModify);
  Doc.Require(pcCopy);
  Doc.Require(pcComment);
  if Doc.Access.Encrypted then
    raise EPdfPermission.Create('Text-preserving redaction requires an unencrypted PDF');
  if Length(Doc.Signatures) > 0 then
    raise EPdfPermission.Create('Remove digital signatures before applying redactions to a copy');
  ObjectDoc := Doc.OpenObjects;
  try
    Marks := ReadMarks(ObjectDoc, Pages);
  finally
    ObjectDoc.Free;
  end;
  if Length(Marks) = 0 then raise EPdf.Create('Mark at least one area on the selected pages');
  SetLength(Areas, Length(Marks));
  for I := 0 to High(Marks) do
  begin
    Areas[I].Page := Marks[I].Page - 1;
    Areas[I].Box.Left := Marks[I].Box.Left;
    Areas[I].Box.Bottom := Marks[I].Box.Bottom;
    Areas[I].Box.Right := Marks[I].Box.Right;
    Areas[I].Box.Top := Marks[I].Box.Top;
    Areas[I].RGB := Marks[I].Fill;
  end;
  PCMCheck(PCMDocOpen(Pointer(Doc.Bytes), Length(Doc.Bytes), PAnsiChar(Doc.Password), Native,
    Info, Failure), Failure, 'Open PDF for redaction');
  try
    PCMCheck(PCMDocRedact(Native, @Areas[0], Length(Areas), @NativeRedactionCancelled, @Cancelled,
      Buffer, Failure), Failure, 'Apply content redactions');
    try
      Result := nil;
      SetLength(Result, Buffer.Length);
      Move(Buffer.Data^, Result[0], Buffer.Length);
    finally
      PCMDocBufferDrop(Native, Buffer);
    end;
  finally
    PCMDocDrop(Native);
  end;
  Result := AddRedactionLabels(Result, Marks, Cancelled);
  VerifyPdf(Result, '');
  ObjectDoc := TQPdf.Create(Result, '');
  try
    if ObjectDoc.Has(ObjectDoc.Trailer, '/Prev') then
      raise EPdf.Create('The redacted copy still includes a prior PDF revision');
  finally
    ObjectDoc.Free;
  end;
end;

function IsOcrCancelled(State: Pointer; Words: LongInt): LongBool; cdecl;
type
  PRenderCancelled = ^TRenderCancelled;
begin
  Result := (State <> nil) and Assigned(PRenderCancelled(State)^) and PRenderCancelled(State)^();
end;

function MakeRedactedCopySearchable(const Bytes: TBytes; DPI: Integer; const Language: string;
  Cancelled: TRenderCancelled; out Words: Integer): TBytes;
var
  Doc, Updated: TPdfDocument;
  Engine: TOcrEngine;
  Options: TOcrOptions;
  Pages: TOcrPages;
  Q: TQPdf;
  Page: Integer;
begin
  Words := 0;
  Doc := TPdfDocument.Create(Bytes, '');
  Engine := nil;
  try
    Options := DefaultOcrOptions;
    Options.Language := Language;
    Options.DPI := EnsureRange(DPI, 150, 300);
    Engine := TOcrEngine.Create(Options, @IsOcrCancelled, @Cancelled);
    SetLength(Pages, Doc.PageCount);
    for Page := 1 to Doc.PageCount do
    begin
      if Assigned(Cancelled) and Cancelled() then raise EPdf.Create('Redaction OCR cancelled');
      Pages[Page - 1] := Engine.Recognize(Doc, Page, Default(TPdfRect));
      Inc(Words, Length(Pages[Page - 1].Words));
      if Words > 400000 then raise EPdf.Create('The redacted copy has too many OCR words');
    end;
    if Words = 0 then Exit(Bytes);
    Updated := TPdfDocument.Create(OcrPdf(Doc, Pages), '');
    try
      Q := Updated.OpenObjects;
      try
        Result := Q.Rewrite;
      finally
        Q.Free;
      end;
    finally
      Updated.Free;
    end;
    VerifyPdf(Result, '');
  finally
    Engine.Free;
    Doc.Free;
  end;
end;

end.
