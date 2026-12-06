unit pcfillmarks;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, pcbase, pcdocument, pcedits;

type
  TSignatureStrokes = array of TPdfPoints;
  TFillMark = record
    Kind, Text, Author, BorderShape: string;
    X, Y, FontSize, Border: Double;
    Color, BorderColor: LongWord;
    Strokes: TSignatureStrokes;
    Image: TPixels;
  end;
  TPlacedFillMark = record
    Id, Kind, Text, Author, BorderShape: string;
    Box: TPdfRect;
    FontSize, Border: Double;
    Color, BorderColor: LongWord;
    Locked, Editable: Boolean;
  end;
  TPlacedFillMarks = array of TPlacedFillMark;

function FillDate(const Pattern, Language: string): string;
function ReadSignatureImage(const Data: TBytes; MaxSide: Integer = 1280): TPixels;
function AddFillMark(Doc: TPdfDocument; Page: Integer; const Mark: TFillMark; out Id: string): TBytes;
function FillMarksOnPage(Doc: TPdfDocument; Page: Integer): TPlacedFillMarks;
function MoveFillMark(Doc: TPdfDocument; Page: Integer; const Id: string; const Box: TPdfRect): TBytes;
function EditFillMark(Doc: TPdfDocument; Page: Integer; const Id: string; const Mark: TFillMark): TBytes;
function DeleteFillMark(Doc: TPdfDocument; Page: Integer; const Id: string): TBytes;
function LockFillMark(Doc: TPdfDocument; Page: Integer; const Id: string; Locked: Boolean): TBytes;
function FlattenFillMarks(Doc: TPdfDocument; const Pages: TIntArray; out Count: Integer): TBytes;

implementation

uses Windows, Math, Types, pcgeometry, pcqpdf, pcqpdfapi, pccontent, pcraster,
  pcoutlinefonts, pcpdfsyntax;

const
  MaxMarkCount = 10000;
  FontUnits = 128;
  MaxStrokePoints = 6000;

function DateFormatEx(Locale: PWideChar; Flags: DWORD; Date: Pointer; Pattern, Dest: PWideChar;
  Size: Integer; Calendar: Pointer): Integer; stdcall; external 'kernel32.dll' name 'GetDateFormatEx';
function GlyphIndices(DC: HDC; Text: PWideChar; Size: Integer; Dest: PWord;
  Flags: DWORD): DWORD; stdcall; external 'gdi32.dll' name 'GetGlyphIndicesW';

function FillDate(const Pattern, Language: string): string;
var
  LocalDate: TSystemTime;
  Locale, Token: UnicodeString;
  Buffer: array[0..127] of WideChar;
  I, J, N: Integer;
  C: Char;
begin
  if (Pattern = '') or (Length(Pattern) > 120) then raise EPdf.Create('Enter a date pattern of up to 120 bytes');
  Locale := UTF8Decode(Language);
  if (Language = '') or (Language = 'auto') then Locale := 'en-US';
  GetLocalTime(LocalDate);
  Result := '';
  I := 1;
  while I <= Length(Pattern) do
  begin
    C := Pattern[I];
    if C in ['d', 'm', 'y'] then
    begin
      J := I;
      while (J <= Length(Pattern)) and (Pattern[J] = C) do Inc(J);
      if ((C = 'y') and not (J - I in [2, 4])) or (J - I > 4) then
        raise EPdf.Create('Use date codes d, dd, ddd, dddd, m, mm, mmm, mmmm, yy, or yyyy');
      if C = 'm' then C := 'M';
      Token := UTF8Decode(StringOfChar(C, J - I));
      N := DateFormatEx(PWideChar(Locale), 0, @LocalDate, PWideChar(Token), @Buffer[0], Length(Buffer), nil);
      if N < 1 then raise EPdf.Create('Windows could not format the date in that language');
      SetString(Token, PWideChar(@Buffer[0]), N - 1);
      Result := Result + UTF8Encode(Token);
      I := J;
      Continue;
    end;
    if C = '\' then
    begin
      Inc(I);
      if I > Length(Pattern) then raise EPdf.Create('A date pattern escape needs a following character');
      C := Pattern[I];
    end
    else if C in ['H', 'h', 'M', 's', 't'] then
      raise EPdf.Create('Time letters in a date pattern need an escape');
    Result := Result + C;
    Inc(I);
  end;
end;

function XY(X, Y: Double): string;
begin
  Result := PdfNumber(X) + ' ' + PdfNumber(Y);
end;

function MatrixText(const M: TPdfAffine): string;
begin
  Result := XY(M.A, M.B) + ' ' + XY(M.C, M.D) + ' ' + XY(M.E, M.F);
end;

function ReadSignatureImage(const Data: TBytes; MaxSide: Integer): TPixels;
var
  Frames: TPixelFrames;
  Scale: Double;
  X, Y, SX, SY: Integer;
  Source: TPixels;
  Header: RawByteString;
begin
  Header := BytesString(Copy(Data, 0, 8));
  if (Length(Data) > 4 * 1024 * 1024) or
    ((Header <> #$89'PNG'#13#10#26#10) and (Copy(Header, 1, 3) <> #$FF#$D8#$FF)) then
    raise EPdf.Create('Choose a PNG or JPEG signature image up to 4 MiB');
  Frames := DecodeFrames(Data);
  Source := Frames[0];
  if (Source.Width > 8192) or (Source.Height > 8192) then
    raise EPdf.Create('A signature image can be up to 8192 pixels on either side');
  Scale := Math.Min(1.0, MaxSide / Math.Max(Source.Width, Source.Height));
  if Scale >= 1 then Exit(Source);
  Result := Default(TPixels);
  Result.Width := Max(1, Round(Source.Width * Scale));
  Result.Height := Max(1, Round(Source.Height * Scale));
  SetLength(Result.BGRA, Result.Width * Result.Height * 4);
  for Y := 0 to Result.Height - 1 do
  begin
    SY := Min(Source.Height - 1, Trunc((Y + 0.5) / Scale));
    for X := 0 to Result.Width - 1 do
    begin
      SX := Min(Source.Width - 1, Trunc((X + 0.5) / Scale));
      Move(Source.BGRA[(SY * Source.Width + SX) * 4], Result.BGRA[(Y * Result.Width + X) * 4], 4);
    end;
  end;
end;

function Outline(const Text: string; Script: Boolean; out Bounds: TPdfRect): RawByteString;
const
  BodyFonts: array[0..5] of UnicodeString = ('Arial', 'Segoe UI', 'Segoe UI Symbol', 'Microsoft YaHei UI',
    'Yu Gothic UI', 'Malgun Gothic');
var
  DC: HDC;
  Font, Old: HGDIOBJ;
  Desc: TLogFontW;
  Points: array of TPoint;
  TypesOfPoint: TBytes;
  Glyphs: array of Word;
  Name, Wide: UnicodeString;
  Count, I: Integer;
  Complete: Boolean;
  Commands: TStringBuilder;

  function FontWithGlyphs(const Face: UnicodeString): Boolean;
  var
    J: Integer;
  begin
    Desc := Default(TLogFontW);
    Desc.lfHeight := -FontUnits;
    Desc.lfCharSet := DEFAULT_CHARSET;
    Desc.lfOutPrecision := OUT_TT_ONLY_PRECIS;
    Desc.lfItalic := Ord(Script and (Face <> 'Segoe Script') and (Face <> 'Segoe Print'));
    Move(Face[1], Desc.lfFaceName[0], Min(Length(Face), LF_FACESIZE - 1) * SizeOf(WideChar));
    Font := CreateFontIndirectW(Desc);
    if Font = 0 then Exit(False);
    Old := SelectObject(DC, Font);
    Result := (Old <> 0) and (GlyphIndices(DC, PWideChar(Wide), Length(Wide), @Glyphs[0], 1) = DWORD(Length(Wide)));
    if Result then
      for J := 0 to High(Glyphs) do
        if Glyphs[J] = $FFFF then
        begin
          Result := False;
          Break;
        end;
    if not Result then
    begin
      if Old <> 0 then SelectObject(DC, Old);
      DeleteObject(Font);
      Font := 0;
    end;
  end;

  procedure PointAt(Index: Integer);
  var
    P: TPoint;
  begin
    P := Points[Index];
    Commands.Append(XY(P.X, -P.Y)).Append(' ');
  end;

begin
  Wide := UTF8Decode(Text);
  if (Wide = '') or (Length(Wide) > 4096) then raise EPdf.Create('Enter text of up to 4096 characters');
  Font := 0;
  Old := 0;
  DC := CreateCompatibleDC(0);
  if DC = 0 then RaiseLastOSError;
  try
    SetLength(Glyphs, Length(Wide));
    Complete := Script and (FontWithGlyphs('Segoe Script') or FontWithGlyphs('Segoe Print'));
    if not Complete then
      for Name in BodyFonts do
        if FontWithGlyphs(Name) then
        begin
          Complete := True;
          Break;
        end;
    if not Complete then raise EPdf.Create('The installed fonts cannot draw all of those characters');
    SetBkMode(DC, TRANSPARENT);
    SetTextAlign(DC, TA_LEFT or TA_BASELINE);
    if not BeginPath(DC) or not TextOutW(DC, 0, 0, PWideChar(Wide), Length(Wide)) or not EndPath(DC) then
      raise EPdf.Create('Windows could not draw the text outline');
    Count := GetPath(DC, nil, nil, 0);
    if (Count < 1) or (Count > 120000) then raise EPdf.Create('The text outline is empty or too complex');
    SetLength(Points, Count);
    SetLength(TypesOfPoint, Count);
    if GetPath(DC, @Points[0], @TypesOfPoint[0], Count) <> Count then raise EPdf.Create('Could not read the text outline');
    Bounds.Left := Points[0].X;
    Bounds.Right := Points[0].X;
    Bounds.Bottom := -Points[0].Y;
    Bounds.Top := -Points[0].Y;
    for I := 1 to High(Points) do
    begin
      Bounds.Left := Math.Min(Bounds.Left, Double(Points[I].X));
      Bounds.Right := Math.Max(Bounds.Right, Double(Points[I].X));
      Bounds.Bottom := Math.Min(Bounds.Bottom, Double(-Points[I].Y));
      Bounds.Top := Math.Max(Bounds.Top, Double(-Points[I].Y));
    end;
    Commands := TStringBuilder.Create(Count * 8);
    try
      I := 0;
      while I < Count do
      begin
        PointAt(I);
        case TypesOfPoint[I] and $FE of
          PT_MOVETO: Commands.Append('m ');
          PT_LINETO: Commands.Append('l ');
          PT_BEZIERTO:
            begin
              if I + 2 >= Count then raise EPdf.Create('Windows returned an incomplete text outline');
              PointAt(I + 1);
              PointAt(I + 2);
              Inc(I, 2);
              Commands.Append('c ');
            end;
          else raise EPdf.Create('Windows returned an unsupported text outline');
        end;
        if (TypesOfPoint[I] and PT_CLOSEFIGURE) <> 0 then Commands.Append('h ');
        Inc(I);
      end;
      Commands.Append('f');
      Result := Commands.ToString;
    finally
      Commands.Free;
    end;
  finally
    if Font <> 0 then
    begin
      SelectObject(DC, Old);
      DeleteObject(Font);
    end;
    DeleteDC(DC);
  end;
end;

function ScreenRect(X, Y, W, H: Double): TPdfRect;
begin
  Result.Left := X;
  Result.Bottom := Y;
  Result.Right := X + W;
  Result.Top := Y + H;
end;

function ShapeBorder(W, H, Stroke: Double; const Shape: string): RawByteString;
const
  K = 0.55228475;
var
  X, Y, RX, RY: Double;
begin
  if Shape = 'rectangle' then
    Exit(XY(Stroke / 2, Stroke / 2) + ' ' + XY(W - Stroke, H - Stroke) + ' re S ');
  X := W / 2;
  Y := H / 2;
  RX := (W - Stroke) / 2;
  RY := (H - Stroke) / 2;
  Result := XY(X + RX, Y) + ' m ' + XY(X + RX, Y + K * RY) + ' ' +
    XY(X + K * RX, Y + RY) + ' ' + XY(X, Y + RY) + ' c ' +
    XY(X - K * RX, Y + RY) + ' ' + XY(X - RX, Y + K * RY) + ' ' + XY(X - RX, Y) + ' c ' +
    XY(X - RX, Y - K * RY) + ' ' + XY(X - K * RX, Y - RY) + ' ' + XY(X, Y - RY) + ' c ' +
    XY(X + K * RX, Y - RY) + ' ' + XY(X + RX, Y - K * RY) + ' ' + XY(X + RX, Y) + ' c S ';
end;

function UnicodeTextHex(const Text: string): RawByteString;
var
  C: WideChar;
begin
  Result := 'FEFF';
  for C in UTF8Decode(Text) do Result := Result + IntToHex(Ord(C), 4);
end;

function TextProgram(Q: TQPdf; Resources: TQObj; const Mark: TFillMark;
  out W, H, MarginX, MarginY: Double): RawByteString;
var
  Lines: TStringArray;
  Line, Portion: string;
  Wide: UnicodeString;
  Hex, Color: RawByteString;
  Font, Fonts: TQObj;
  Box: TPdfRect;
  Columns, I, Cut: Integer;
  BaseW, BaseH, Stroke, X, Y: Double;
  HasType1: Boolean;
  Outlines: TPdfOutlineFonts;
  Run: TOutlineTextRun;
begin
  if (Trim(Mark.Text) = '') or (Length(Mark.Text) > 8192) or (Pos(#0, Mark.Text) > 0) then
    raise EPdf.Create('Enter text of up to 8192 bytes');
  if IsNan(Mark.FontSize) or (Mark.FontSize < 4) or (Mark.FontSize > 300) or
    IsNan(Mark.Border) or (Mark.Border < 0) or (Mark.Border > 12) then
    raise EPdf.Create('Font size must be 4–300 pt and border width must be 0–12 pt');
  if not ((Mark.BorderShape = 'rectangle') or (Mark.BorderShape = 'oval') or (Mark.BorderShape = 'circle')) then
    raise EPdf.Create('Choose a rectangular, oval, or circular border');
  if (Mark.BorderShape <> 'rectangle') and (Mark.Border <= 0) then raise EPdf.Create('The border shape needs a border');
  Columns := Max(1, Trunc(560 / Mark.FontSize));
  Lines := nil;
  BaseW := 4;
  for Line in StringReplace(Mark.Text, #13, '', [rfReplaceAll]).Split([#10]) do
  begin
    Wide := UTF8Decode(Line);
    repeat
      Cut := Min(Columns, Length(Wide));
      if (Cut > 0) and (Cut < Length(Wide)) and (Ord(Wide[Cut]) >= $D800) and (Ord(Wide[Cut]) <= $DBFF) then Inc(Cut);
      Portion := UTF8Encode(Copy(Wide, 1, Cut));
      Delete(Wide, 1, Cut);
      Insert(Portion, Lines, Length(Lines));
      BaseW := Math.Max(BaseW, Cut * Mark.FontSize + 8);
      if Length(Lines) > 256 then raise EPdf.Create('Text would make more than 256 lines');
    until Wide = '';
  end;
  BaseH := Length(Lines) * Mark.FontSize * 1.2 + 8;
  Stroke := Mark.Border;
  W := BaseW + Stroke * 2;
  H := BaseH + Stroke * 2;
  if Mark.BorderShape = 'oval' then
  begin
    W := BaseW * Sqrt(2) + Stroke * 2;
    H := BaseH * Sqrt(2) + Stroke * 2;
  end
  else if Mark.BorderShape = 'circle' then
  begin
    W := Sqrt(Sqr(BaseW) + Sqr(BaseH)) + Stroke * 2;
    H := W;
  end;
  MarginX := (W - BaseW) / 2;
  MarginY := (H - BaseH) / 2;
  Color := ColorOperands(Mark.Color);
  Result := '';
  if Stroke > 0 then Result := ColorOperands(Mark.BorderColor) + ' RG ' + PdfNumber(Stroke) + ' w ' +
    ShapeBorder(W, H, Stroke, Mark.BorderShape);
  Result := Result + Color + ' rg ';
  Y := H - MarginY - 4 - Mark.FontSize;
  HasType1 := False;
  Outlines := nil;
  try
    for I := 0 to High(Lines) do
    begin
      Line := Lines[I];
      if Trim(Line) <> '' then
      begin
        Hex := '';
        try
          Hex := WinAnsiHex(Line);
        except
          on E: EPdf do Hex := '';
        end;
        Result := Result + '/Span << /ActualText <' + UnicodeTextHex(Line) + '> >> BDC ';
        if Hex <> '' then
        begin
          HasType1 := True;
          Result := Result + 'BT /Helv ' + PdfNumber(Mark.FontSize) + ' Tf ' + XY(MarginX + 4, Y) +
            ' Td <' + Hex + '> Tj ET ';
        end
        else
        begin
          if Outlines = nil then Outlines := TPdfOutlineFonts.Create;
          X := MarginX + 4;
          for Run in Outlines.Encode(UTF8Decode(Line), Box) do
          begin
            Result := Result + 'BT ' + Run.FontName + ' ' + PdfNumber(Mark.FontSize) + ' Tf ' +
              XY(X, Y) + ' Td <' + Run.Codes + '> Tj ET ';
            X := X + Run.Advance * Mark.FontSize / 1000;
          end;
        end;
        Result := Result + 'EMC ';
      end;
      Y := Y - Mark.FontSize * 1.2;
    end;
    Fonts := Q.NewDict;
    if HasType1 then
    begin
      Font := Q.NewDict;
      Q.Put(Font, '/Type', Q.NewName('/Font'));
      Q.Put(Font, '/Subtype', Q.NewName('/Type1'));
      Q.Put(Font, '/BaseFont', Q.NewName('/Helvetica'));
      Q.Put(Font, '/Encoding', Q.NewName('/WinAnsiEncoding'));
      Q.Put(Fonts, '/Helv', Font);
    end;
    if Outlines <> nil then Outlines.PutFonts(Q, Fonts);
    Q.Put(Resources, '/Font', Fonts);
  finally
    Outlines.Free;
  end;
end;

function DrawnProgram(const Strokes: TSignatureStrokes; TargetH: Double; out W, H: Double): RawByteString;
var
  Ink: TPdfPoints;
  P: TPdfPoint;
  Bounds: TPdfRect;
  Commands: TStringBuilder;
  Count, I: Integer;
  Scale: Double;
begin
  if (Length(Strokes) = 0) or (Length(Strokes) > 128) then raise EPdf.Create('Draw between one and 128 strokes');
  Bounds := Default(TPdfRect);
  Count := 0;
  for Ink in Strokes do
    for P in Ink do
    begin
      if IsNan(P.X) or IsNan(P.Y) or (Abs(P.X) > 1000000) or (Abs(P.Y) > 1000000) then
        raise EPdf.Create('A signature point is out of range');
      if Count = 0 then Bounds := ScreenRect(P.X, P.Y, 0, 0);
      Bounds.Left := Math.Min(Bounds.Left, P.X);
      Bounds.Right := Math.Max(Bounds.Right, P.X);
      Bounds.Bottom := Math.Min(Bounds.Bottom, P.Y);
      Bounds.Top := Math.Max(Bounds.Top, P.Y);
      Inc(Count);
      if Count > MaxStrokePoints then raise EPdf.Create('The drawn signature exceeds its point limit');
    end;
  if Count < 2 then raise EPdf.Create('Draw at least two signature points');
  Scale := Math.Min(146 / Math.Max(1.0, Bounds.Right - Bounds.Left),
    (TargetH - 4) / Math.Max(1.0, Bounds.Top - Bounds.Bottom));
  W := (Bounds.Right - Bounds.Left) * Scale + 4;
  H := (Bounds.Top - Bounds.Bottom) * Scale + 4;
  Commands := TStringBuilder.Create(Count * 16);
  try
    Commands.Append('1.6 w 1 J 1 j ');
    for Ink in Strokes do
    begin
      if Length(Ink) = 0 then Continue;
      for I := 0 to High(Ink) do
      begin
        P := Ink[I];
        Commands.Append(XY(2 + (P.X - Bounds.Left) * Scale, 2 + (Bounds.Top - P.Y) * Scale));
        if I = 0 then Commands.Append(' m ') else Commands.Append(' l ');
      end;
      if Length(Ink) = 1 then Commands.Append(XY(2 + (P.X - Bounds.Left) * Scale,
        2 + (Bounds.Top - P.Y) * Scale)).Append(' l ');
      Commands.Append('S ');
    end;
    Result := Commands.ToString;
  finally
    Commands.Free;
  end;
end;

function GraphicProgram(Q: TQPdf; Resources: TQObj; const Mark: TFillMark; out W, H: Double;
  out Stamp: string): RawByteString;
var
  Box: TPdfRect;
  Paths: RawByteString;
  Images: TQObj;
  Scale, TargetH: Double;
begin
  W := 14;
  H := 14;
  Paths := '1.4 w 1 J 1 j ';
  case Mark.Kind of
    'check': begin Stamp := '/PCCheck'; Paths := Paths + '2 7 m 5 3 l 12 12 l S'; end;
    'cross': begin Stamp := '/PCCross'; Paths := Paths + '3 3 m 11 11 l 3 11 m 11 3 l S'; end;
    'dot': begin Stamp := '/PCDot'; Paths := Paths + '7 7 m 7 7 l 4 w S'; end;
    'line': begin Stamp := '/PCLine'; W := 24; Paths := Paths + '1 7 m 23 7 l S'; end;
    'signature', 'initials':
      begin
        Stamp := '/PCTypedSignature';
        TargetH := 32;
        if Mark.Kind = 'initials' then TargetH := 24;
        if Mark.Image.Width > 0 then
        begin
          if Mark.Kind = 'signature' then Stamp := '/PCCustomSignature' else Stamp := '/PCCustomInitials';
          Scale := Math.Min(150 / Mark.Image.Width, TargetH / Mark.Image.Height);
          W := Mark.Image.Width * Scale;
          H := Mark.Image.Height * Scale;
          Images := Q.NewDict;
          Q.Put(Images, '/Image', CreateRasterImage(Q, Mark.Image));
          Q.Put(Resources, '/XObject', Images);
          Paths := MatrixText(Affine(W, 0, 0, H, 0, 0)) + ' cm /Image Do';
        end
        else if Length(Mark.Strokes) > 0 then
          Paths := DrawnProgram(Mark.Strokes, TargetH, W, H)
        else
        begin
          if (Trim(Mark.Text) = '') or (Length(Mark.Text) > 1024) or (Pos(#0, Mark.Text) > 0) then
            raise EPdf.Create('Type a signature or provide an image or drawing');
          Paths := Outline(Mark.Text, True, Box);
          Scale := Math.Min(146 / Math.Max(1.0, Box.Right - Box.Left),
            (TargetH - 4) / Math.Max(1.0, Box.Top - Box.Bottom));
          W := (Box.Right - Box.Left) * Scale + 4;
          H := (Box.Top - Box.Bottom) * Scale + 4;
          Paths := MatrixText(Affine(Scale, 0, 0, Scale, 2 - Box.Left * Scale,
            2 - Box.Bottom * Scale)) + ' cm ' + Paths;
        end;
      end;
    else raise EPdf.Create('Choose text, date, check, cross, dot, line, signature, or initials');
  end;
  Result := ColorOperands(Mark.Color) + ' RG ' + ColorOperands(Mark.Color) + ' rg ' + Paths;
end;

procedure CheckPosition(Doc: TPdfDocument; Page: Integer; const Box: TPdfRect);
begin
  if not HasArea(Box) or (Abs(Box.Left) > 1000000) or (Abs(Box.Right) > 1000000) or
    (Abs(Box.Bottom) > 1000000) or (Abs(Box.Top) > 1000000) or
    not HasArea(IntersectBox(Doc.PageBounds(Page), Box)) then
    raise EPdf.Create('The mark must intersect the PDF page');
end;

procedure PutFillStyle(Q: TQPdf; A: TQObj; const Mark: TFillMark);
var
  Style: TQObj;
begin
  Style := Q.NewDict;
  Q.Put(Style, '/FontSize', Q.NewNumber(Mark.FontSize));
  Q.Put(Style, '/Color', Q.NewInt(Mark.Color));
  Q.Put(Style, '/Border', Q.NewNumber(Mark.Border));
  Q.Put(Style, '/BorderColor', Q.NewInt(Mark.BorderColor));
  Q.Put(Style, '/BorderShape', Q.NewText(Mark.BorderShape));
  Q.Put(A, '/PCFillStyle', Style);
  if (Mark.Kind = 'text') or (Mark.Kind = 'date') then
    Q.Put(A, '/DA', Q.NewText('/Helv ' + PdfNumber(Mark.FontSize) + ' Tf ' + ColorOperands(Mark.Color) + ' rg'));
end;

function FillAppearance(Doc: TPdfDocument; Q: TQPdf; Page: Integer; const Mark: TFillMark;
  KeepTopLeft: Boolean; out Box: TPdfRect; out Stamp: string): TQObj;
var
  Resources, Form, Dict: TQObj;
  Local, User: TPdfAffine;
  W, H, X, Y, MarginX, MarginY: Double;
  ProgramText: RawByteString;
begin
  if IsNan(Mark.X) or IsNan(Mark.Y) or (Abs(Mark.X) > 1000000) or (Abs(Mark.Y) > 1000000) or
    (Length(Mark.Author) > 1024) then raise EPdf.Create('The mark location or author is out of range');
  User := Invert(Doc.DisplayMatrix(Page));
  Resources := Q.NewDict;
  X := Mark.X;
  Y := Mark.Y;
  Stamp := '';
  if (Mark.Kind = 'text') or (Mark.Kind = 'date') then
  begin
    ProgramText := TextProgram(Q, Resources, Mark, W, H, MarginX, MarginY);
    if not KeepTopLeft then
    begin
      X := X - MarginX;
      Y := Y - MarginY;
    end;
  end
  else
  begin
    ProgramText := GraphicProgram(Q, Resources, Mark, W, H, Stamp);
    if not KeepTopLeft then
    begin
      if (Mark.Kind <> 'signature') and (Mark.Kind <> 'initials') then X := X - W / 2;
      Y := Y - H / 2;
    end;
  end;
  Box := MapBox(User, ScreenRect(X, Y, W, H));
  CheckPosition(Doc, Page, Box);
  Local := Compose(Affine(1, 0, 0, 1, -Box.Left, -Box.Bottom),
    Compose(User, Affine(1, 0, 0, -1, X, Y + H)));
  Form := Q.NewStream('q ' + MatrixText(Local) + ' cm ' + ProgramText + ' Q'#10);
  Dict := qpdf_oh_get_dict(Q.Handle, Form);
  Q.Put(Dict, '/Type', Q.NewName('/XObject'));
  Q.Put(Dict, '/Subtype', Q.NewName('/Form'));
  Q.Put(Dict, '/BBox', NumericArray(Q, [0, 0, Box.Right - Box.Left, Box.Top - Box.Bottom]));
  Q.Put(Dict, '/Resources', Resources);
  Result := Q.NewDict;
  Q.Put(Result, '/N', Form);
end;

function AddFillMark(Doc: TPdfDocument; Page: Integer; const Mark: TFillMark; out Id: string): TBytes;
var
  Q: TQPdf;
  P, Annots, A, AP: TQObj;
  Box: TPdfRect;
  Stamp, Subtype: string;
begin
  Doc.Require(pcComment);
  Q := Doc.OpenObjects;
  try
    P := Q.Page(Page);
    Annots := Q.Key(P, '/Annots');
    if Q.Count(Annots) >= MaxMarkCount then raise EPdf.Create('This page has too many annotations');
    AP := FillAppearance(Doc, Q, Page, Mark, False, Box, Stamp);
    if (Mark.Kind = 'text') or (Mark.Kind = 'date') then Subtype := '/FreeText' else Subtype := '/Stamp';
    A := Q.Indirect(Q.NewDict);
    Id := NewId;
    Q.Put(A, '/Type', Q.NewName('/Annot'));
    Q.Put(A, '/Subtype', Q.NewName(Subtype));
    Q.Put(A, '/NM', Q.NewText(Id));
    Q.Put(A, '/Rect', NumericArray(Q, [Box.Left, Box.Bottom, Box.Right, Box.Top]));
    Q.Put(A, '/F', Q.NewInt(4));
    Q.Put(A, '/P', P);
    Q.Put(A, '/PCFillSign', qpdf_oh_new_bool(Q.Handle, 1));
    Q.Put(A, '/PCFillKind', Q.NewName('/' + Mark.Kind));
    Q.Put(A, '/AP', AP);
    PutFillStyle(Q, A, Mark);
    if Mark.Author <> '' then Q.Put(A, '/T', Q.NewText(Mark.Author));
    if Mark.Text <> '' then Q.Put(A, '/Contents', Q.NewText(Mark.Text));
    if Subtype = '/FreeText' then
      Q.Put(A, '/IT', Q.NewName('/FreeTextTypeWriter'))
    else
    begin
      Q.Put(A, '/Name', Q.NewName(Stamp));
      if Mark.Image.Width > 0 then Q.Put(A, '/PCPictureImage', qpdf_oh_new_bool(Q.Handle, 1));
    end;
    if not Q.IsArray(Annots) then
    begin
      Annots := Q.NewArray;
      Q.Put(P, '/Annots', Annots);
    end;
    Q.Add(Annots, A);
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function IsTrue(Q: TQPdf; ObjectValue: TQObj): Boolean;
begin
  Result := (ObjectValue <> 0) and (qpdf_oh_is_bool(Q.Handle, ObjectValue) <> 0) and
    (qpdf_oh_get_bool_value(Q.Handle, ObjectValue) <> 0);
end;

function FillKind(Q: TQPdf; A: TQObj): string;
var
  Subtype, Stamp: string;
begin
  Result := '';
  Subtype := Q.NameValue(Q.Key(A, '/Subtype'));
  if IsTrue(Q, Q.Key(A, '/PCFillSign')) then
  begin
    if (Subtype = '/Widget') or (Subtype = '/Popup') or (Subtype = '/Link') then Exit;
    Result := Copy(Q.NameValue(Q.Key(A, '/PCFillKind')), 2, MaxInt);
    if Result <> '' then Exit;
    Result := 'mark';
  end;
  if (Subtype = '/FreeText') and (Q.NameValue(Q.Key(A, '/IT')) = '/FreeTextTypeWriter') then Exit('text');
  if (Subtype = '/Ink') and (Q.TextValue(Q.Key(A, '/Subj')) = 'Signature') then Exit('signature');
  if Subtype <> '/Stamp' then Exit;
  Stamp := Q.NameValue(Q.Key(A, '/Name'));
  case Stamp of
    '/PCCheck': Result := 'check';
    '/PCCross': Result := 'cross';
    '/PCDot': Result := 'dot';
    '/PCLine': Result := 'line';
    '/PCTypedSignature': Result := 'signature';
    '/PCCustomSignature', '/PCCustomInitials':
      if IsTrue(Q, Q.Key(A, '/PCPictureImage')) then
        if Stamp = '/PCCustomInitials' then Result := 'initials' else Result := 'signature';
  end;
end;

function ReadBox(Q: TQPdf; ArrayObject: TQObj): TPdfRect;
begin
  if Q.Count(ArrayObject) <> 4 then raise EPdf.Create('A fill mark has an invalid rectangle');
  Result.Left := Q.NumberValue(Q.Item(ArrayObject, 0));
  Result.Bottom := Q.NumberValue(Q.Item(ArrayObject, 1));
  Result.Right := Q.NumberValue(Q.Item(ArrayObject, 2));
  Result.Top := Q.NumberValue(Q.Item(ArrayObject, 3));
  if not HasArea(Result) then raise EPdf.Create('A fill mark has an empty rectangle');
end;

function FillId(Q: TQPdf; A: TQObj; Index: Integer): string;
begin
  Result := Q.TextValue(Q.Key(A, '/NM'));
  if Result = '' then
    if Q.ObjId(A) > 0 then Result := 'object-' + IntToStr(Q.ObjId(A)) + '-' + IntToStr(Q.ObjGen(A))
    else Result := 'item-' + IntToStr(Index);
end;

procedure PreserveFillIds(Q: TQPdf; Annots: TQObj);
var
  I: Integer;
  A: TQObj;
begin
  for I := 0 to Q.Count(Annots) - 1 do
  begin
    A := Q.Item(Annots, I);
    if (FillKind(Q, A) <> '') and (Q.TextValue(Q.Key(A, '/NM')) = '') then
      Q.Put(A, '/NM', Q.NewText(FillId(Q, A, I)));
  end;
end;

procedure ReadFillStyle(Q: TQPdf; A: TQObj; var M: TPlacedFillMark);
var
  Style: TQObj;
  Reader: TPdfProgramReader;
  Op: TPdfOperation;
  DA: string;
  R, G, B: Double;
begin
  M.Text := Q.TextValue(Q.Key(A, '/Contents'));
  M.Author := Q.TextValue(Q.Key(A, '/T'));
  M.Editable := (M.Kind = 'text') or (M.Kind = 'date');
  M.FontSize := 10;
  M.Color := 0;
  M.Border := 0;
  M.BorderShape := 'rectangle';
  DA := Q.TextValue(Q.Key(A, '/DA'));
  if (DA <> '') and (Length(DA) <= 4096) then
  begin
    Reader := TPdfProgramReader.Create(DA);
    try
      while Reader.Next(Op) do
        if (Op.Name = 'Tf') and (Length(Op.Args) = 2) and (Op.Args[1].Kind = ptNumber) then
        begin
          if (Op.Args[1].Number >= 4) and (Op.Args[1].Number <= 300) then M.FontSize := Op.Args[1].Number;
        end
        else if (Op.Name = 'rg') and (Length(Op.Args) = 3) and (Op.Args[0].Kind = ptNumber) and
          (Op.Args[1].Kind = ptNumber) and (Op.Args[2].Kind = ptNumber) then
        begin
          R := EnsureRange(Op.Args[0].Number, 0.0, 1.0);
          G := EnsureRange(Op.Args[1].Number, 0.0, 1.0);
          B := EnsureRange(Op.Args[2].Number, 0.0, 1.0);
          M.Color := (Round(R * 255) shl 16) or (Round(G * 255) shl 8) or Round(B * 255);
        end;
    finally
      Reader.Free;
    end;
  end;
  M.BorderColor := M.Color;
  Style := Q.Key(A, '/PCFillStyle');
  if Q.IsNull(Style) then Exit;
  M.FontSize := Q.NumberValue(Q.Key(Style, '/FontSize'));
  M.Color := Q.IntegerValue(Q.Key(Style, '/Color')) and $FFFFFF;
  M.Border := Q.NumberValue(Q.Key(Style, '/Border'));
  M.BorderColor := Q.IntegerValue(Q.Key(Style, '/BorderColor')) and $FFFFFF;
  M.BorderShape := Q.TextValue(Q.Key(Style, '/BorderShape'));
end;

function FindFillMark(Q: TQPdf; Page: Integer; const Id: string; AllowLocked: Boolean;
  out Annots: TQObj; out Index: Integer): TQObj;
var
  I: Integer;
  A: TQObj;
  Flags: Int64;
begin
  if (Id = '') or (Length(Id) > 1024) then raise EPdf.Create('Choose a Fill & Sign item');
  Annots := Q.Key(Q.Page(Page), '/Annots');
  if Q.Count(Annots) > MaxMarkCount then raise EPdf.Create('This page has too many annotations');
  PreserveFillIds(Q, Annots);
  for I := 0 to Q.Count(Annots) - 1 do
  begin
    A := Q.Item(Annots, I);
    if (FillId(Q, A, I) <> Id) or (FillKind(Q, A) = '') then Continue;
    Flags := Q.IntegerValue(Q.Key(A, '/F'));
    if ((Flags and (1 or 2 or 32 or 64)) <> 0) or
      (not AllowLocked and ((Flags and (128 or 512)) <> 0)) then
      raise EPdf.Create('This mark is hidden, read-only or locked');
    Index := I;
    Exit(A);
  end;
  raise EPdf.Create('The fill mark was not found');
end;

function FillMarksOnPage(Doc: TPdfDocument; Page: Integer): TPlacedFillMarks;
var
  Q: TQPdf;
  Annots, A: TQObj;
  I: Integer;
  Flags: Int64;
  M: TPlacedFillMark;
  Display: TPdfAffine;
begin
  Result := nil;
  Display := Doc.DisplayMatrix(Page);
  Q := Doc.OpenObjects;
  try
    Annots := Q.Key(Q.Page(Page), '/Annots');
    if Q.Count(Annots) > MaxMarkCount then raise EPdf.Create('This page has too many annotations');
    for I := 0 to Q.Count(Annots) - 1 do
    begin
      A := Q.Item(Annots, I);
      M.Kind := FillKind(Q, A);
      if M.Kind = '' then Continue;
      Flags := Q.IntegerValue(Q.Key(A, '/F'));
      if (Flags and (1 or 2 or 32)) <> 0 then Continue;
      M.Id := FillId(Q, A, I);
      M.Locked := (Flags and (64 or 128 or 512)) <> 0;
      M.Box := MapBox(Display, ReadBox(Q, Q.Key(A, '/Rect')));
      ReadFillStyle(Q, A, M);
      Insert(M, Result, Length(Result));
    end;
  finally
    Q.Free;
  end;
end;

function MoveFillMark(Doc: TPdfDocument; Page: Integer; const Id: string; const Box: TPdfRect): TBytes;
var
  Q: TQPdf;
  Annots, A: TQObj;
  I: Integer;
  UserBox: TPdfRect;
begin
  Doc.Require(pcComment);
  if not HasArea(Box) then raise EPdf.Create('The new mark rectangle must have an area');
  UserBox := MapBox(Invert(Doc.DisplayMatrix(Page)), Box);
  CheckPosition(Doc, Page, UserBox);
  Q := Doc.OpenObjects;
  try
    A := FindFillMark(Q, Page, Id, False, Annots, I);
    Q.Put(A, '/Rect', NumericArray(Q, [UserBox.Left, UserBox.Bottom, UserBox.Right, UserBox.Top]));
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function EditFillMark(Doc: TPdfDocument; Page: Integer; const Id: string; const Mark: TFillMark): TBytes;
var
  Q: TQPdf;
  A, Annots, AP: TQObj;
  Index: Integer;
  Updated: TFillMark;
  Box, Previous: TPdfRect;
  Stamp, Kind: string;
begin
  Doc.Require(pcComment);
  Q := Doc.OpenObjects;
  try
    A := FindFillMark(Q, Page, Id, False, Annots, Index);
    Kind := FillKind(Q, A);
    if (Kind <> 'text') and (Kind <> 'date') then
      raise EPdf.Create('Text and style editing apply only to text and dates');
    Updated := Mark;
    Updated.Kind := Kind;
    Previous := MapBox(Doc.DisplayMatrix(Page), ReadBox(Q, Q.Key(A, '/Rect')));
    Updated.X := Previous.Left;
    Updated.Y := Previous.Bottom;
    AP := FillAppearance(Doc, Q, Page, Updated, True, Box, Stamp);
    Q.Put(A, '/AP', AP);
    Q.Put(A, '/Contents', Q.NewText(Updated.Text));
    Q.Put(A, '/Rect', NumericArray(Q, [Box.Left, Box.Bottom, Box.Right, Box.Top]));
    PutFillStyle(Q, A, Updated);
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function DeleteFillMark(Doc: TPdfDocument; Page: Integer; const Id: string): TBytes;
var
  Q: TQPdf;
  Annots: TQObj;
  Index: Integer;
begin
  Doc.Require(pcComment);
  Q := Doc.OpenObjects;
  try
    FindFillMark(Q, Page, Id, False, Annots, Index);
    Q.Erase(Annots, Index);
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function LockFillMark(Doc: TPdfDocument; Page: Integer; const Id: string; Locked: Boolean): TBytes;
var
  Q: TQPdf;
  A, Annots: TQObj;
  Index: Integer;
  Flags, Previous: Int64;
begin
  Doc.Require(pcComment);
  Q := Doc.OpenObjects;
  try
    A := FindFillMark(Q, Page, Id, True, Annots, Index);
    Previous := Q.IntegerValue(Q.Key(A, '/F'));
    Flags := Previous and not (128 or 512);
    if Locked then Flags := Flags or 128 or 512;
    if Flags = Previous then Exit(Doc.Bytes);
    Q.Put(A, '/F', Q.NewInt(Flags));
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function FlattenFillMarks(Doc: TPdfDocument; const Pages: TIntArray; out Count: Integer): TBytes;
var
  Q: TQPdf;
  Page, I: Integer;
  P, Annots, Kept, A, Normal, Dict, Transform: TQObj;
  Box, Drawn: TPdfRect;
  Content: TStringBuilder;
  Name: string;
  M: TPdfAffine;
  SX, SY: Double;
begin
  Doc.Require(pcModify);
  if Length(Doc.Signatures) > 0 then raise EPdf.Create('A digitally signed PDF cannot flatten its Fill & Sign marks');
  Count := 0;
  Q := Doc.OpenObjects;
  try
    for Page in Pages do
    begin
      P := Q.Page(Page);
      Annots := Q.Key(P, '/Annots');
      if Q.Count(Annots) = 0 then Continue;
      if Q.Count(Annots) > MaxMarkCount then raise EPdf.Create('This page has too many annotations');
      Content := TStringBuilder.Create;
      try
        Kept := Q.NewArray;
        for I := 0 to Q.Count(Annots) - 1 do
        begin
          A := Q.Item(Annots, I);
          if (FillKind(Q, A) = '') or ((Q.IntegerValue(Q.Key(A, '/F')) and (1 or 2 or 32)) <> 0) then
          begin
            Q.Add(Kept, A);
            Continue;
          end;
          Normal := Q.Key(Q.Key(A, '/AP'), '/N');
          if not Q.IsStream(Normal) then raise EPdf.Create('A visible fill mark has no normal appearance to flatten');
          Dict := qpdf_oh_get_dict(Q.Handle, Normal);
          Box := ReadBox(Q, Q.Key(A, '/Rect'));
          Drawn := ReadBox(Q, Q.Key(Dict, '/BBox'));
          Transform := Q.Key(Dict, '/Matrix');
          if not Q.IsNull(Transform) then
          begin
            if Q.Count(Transform) <> 6 then raise EPdf.Create('A fill mark has an invalid appearance transform');
            M := Affine(Q.NumberValue(Q.Item(Transform, 0)), Q.NumberValue(Q.Item(Transform, 1)),
              Q.NumberValue(Q.Item(Transform, 2)), Q.NumberValue(Q.Item(Transform, 3)),
              Q.NumberValue(Q.Item(Transform, 4)), Q.NumberValue(Q.Item(Transform, 5)));
            Drawn := MapBox(M, Drawn);
            if not HasArea(Drawn) then raise EPdf.Create('A fill mark has an empty appearance');
          end;
          SX := (Box.Right - Box.Left) / (Drawn.Right - Drawn.Left);
          SY := (Box.Top - Box.Bottom) / (Drawn.Top - Drawn.Bottom);
          Name := AddResource(Q, P, '/XObject', '/PCFS', Normal);
          Content.Append('q ').Append(MatrixText(Affine(SX, 0, 0, SY,
            Box.Left - SX * Drawn.Left, Box.Bottom - SY * Drawn.Bottom))).Append(' cm ').Append(Name).Append(' Do Q'#10);
          Inc(Count);
          if Count > MaxMarkCount then raise EPdf.Create('Too many fill marks for one flatten operation');
        end;
        if Content.Length > 0 then
        begin
          ChangeContents(Q, P, '', False, Q.NewStream(Content.ToString));
          Q.Put(P, '/Annots', Kept);
        end;
      finally
        Content.Free;
      end;
    end;
    if Count = 0 then Exit(Doc.Bytes);
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

end.
