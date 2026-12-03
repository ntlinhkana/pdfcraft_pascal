unit pcoutlinefonts;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fgl, pcbase, pcqpdf, pcqpdfapi, pcocrglyph;

type
  TOutlineTextRun = record
    FontName, Codes: RawByteString;
    Advance: Double;
  end;
  TOutlineTextRuns = array of TOutlineTextRun;

  TPdfOutlineFonts = class
  private type
    TCodePointMap = specialize TFPGMap<Cardinal, Integer>;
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
    function FitText(const Value: UnicodeString; Available: Double): Integer;
    function Encode(const WordText: UnicodeString; out Ink: TPdfRect): TOutlineTextRuns;
    procedure PutFonts(Q: TQPdf; Fonts: TQObj);
  end;

implementation

uses Classes, Math;

constructor TPdfOutlineFonts.Create;
begin
  inherited Create;
  FIndex := TCodePointMap.Create;
  FIndex.Sorted := True;
end;

destructor TPdfOutlineFonts.Destroy;
begin
  FOutlineSource.Free;
  FIndex.Free;
  inherited Destroy;
end;

function TPdfOutlineFonts.GlyphIndex(CodePoint: Cardinal): Integer;
var
  Existing: Integer;
  Outline: TOcrOutline;
begin
  Existing := FIndex.IndexOf(CodePoint);
  if Existing >= 0 then Exit(FIndex.Data[Existing]);
  Result := Length(FGlyphs);
  if Result >= MaxGlyphs then
    raise EPdf.Create('The output needs more than 2,400 different outline glyphs');
  if FOutlineSource = nil then FOutlineSource := TOcrGlyphOutlines.Create;
  Outline := FOutlineSource.Read(CodePoint);
  SetLength(FGlyphs, Result + 1);
  FGlyphs[Result].CodePoint := CodePoint;
  FGlyphs[Result].Outline := Outline;
  FIndex.Add(CodePoint, Result);
end;

function TPdfOutlineFonts.FitText(const Value: UnicodeString; Available: Double): Integer;
var
  CodePoint: Cardinal;
  Used, Advance: Double;
  Glyph: Integer;
begin
  Result := 0;
  Used := 0;
  for CodePoint in UnicodeStringToUCS4String(Value) do
  begin
    if CodePoint = 0 then Break;
    Glyph := GlyphIndex(CodePoint);
    Advance := FGlyphs[Glyph].Outline.Advance;
    if (Result > 0) and (Used + Advance > Available) then Exit;
    Used := Used + Advance;
    Inc(Result, 1 + Ord(CodePoint > $FFFF));
  end;
end;

function TPdfOutlineFonts.Encode(const WordText: UnicodeString; out Ink: TPdfRect): TOutlineTextRuns;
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

function TPdfOutlineFonts.MakeFont(Q: TQPdf; First, Count: Integer): TQObj;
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

procedure TPdfOutlineFonts.PutFonts(Q: TQPdf; Fonts: TQObj);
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

end.
