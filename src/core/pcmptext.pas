unit pcmptext;

{$mode objfpc}{$H+}{$codepage utf8}{$pointermath on}

interface

uses pcbase, pcmupdfapi;

type
  TPCMTextRange = record
    Start, Count: Integer;
  end;
  TPCMTextRanges = array of TPCMTextRange;
  TPCMCharArray = array of TPCMChar;
  TPCMCodepoints = array of LongWord;
  TPCMSearchIndex = record
    Values: TPCMCodepoints;
    Owners: TIntArray;
    Boundaries: array of Boolean;
    Used: Integer;
    WordBreak: Boolean;
  end;

function PCMRect(const Source: TPCMRect): TPdfRect;
function PCMReadText(Chars: PPCMChar; Start, Count: Integer): string;
function PCMPatternText(Chars: PPCMChar; Count: Integer; out Positions: TIntArray): UnicodeString;
function PCMTextRects(Chars: PPCMChar; Start, Count: Integer): TPdfRects;
function PCMHasText(Chars: PPCMChar; Count: Integer): Boolean;
function PCMGlyphRects(Chars: PPCMChar; Count: Integer): TPdfRects;
function PCMTextPosition(Chars: PPCMChar; Count: Integer; X, Y, Tolerance: Double): Integer;
function PCMSearchText(Chars: PPCMChar; Count: Integer; const Query: string;
  Limit: Integer; CaseSensitive, WholeWord: Boolean): TPCMTextRanges;
function PCMIndexText(Chars: PPCMChar; Count: Integer; CaseSensitive: Boolean): TPCMSearchIndex;
function PCMSearchIndexed(const Page, Needle: TPCMSearchIndex; Limit: Integer;
  WholeWord: Boolean): TPCMTextRanges;
function PCMIndexQuery(const Query: string; CaseSensitive: Boolean): TPCMSearchIndex;

implementation

uses Math, SysUtils, Character, UnicodeData, pcgeometry;

function PCMRect(const Source: TPCMRect): TPdfRect;
begin
  Result.Left := Source.Left;
  Result.Right := Source.Right;
  Result.Bottom := Source.Bottom;
  Result.Top := Source.Top;
end;

procedure WriteCodepoint(var Dest: UnicodeString; var Used: Integer; Code: LongWord);
begin
  Inc(Used);
  if Code <= $FFFF then
    Dest[Used] := WideChar(Code)
  else
  begin
    Dec(Code, $10000);
    Dest[Used] := WideChar($D800 + (Code shr 10));
    Inc(Used);
    Dest[Used] := WideChar($DC00 + (Code and $3FF));
  end;
end;

function PCMReadText(Chars: PPCMChar; Start, Count: Integer): string;
var
  Buffer: UnicodeString;
  I, Used: Integer;
begin
  Used := 0;
  SetLength(Buffer, 2 * Count);
  for I := Start to Start + Count - 1 do
    WriteCodepoint(Buffer, Used, Chars[I].Codepoint);
  SetLength(Buffer, Used);
  Result := UTF8Encode(Buffer);
end;

function PCMPatternText(Chars: PPCMChar; Count: Integer; out Positions: TIntArray): UnicodeString;
var
  I, Used, Before: Integer;
  Code: LongWord;
  Space: Boolean;
begin
  SetLength(Result, 2 * Count);
  SetLength(Positions, 2 * Count);
  Used := 0;
  Space := True;
  for I := 0 to Count - 1 do
  begin
    Code := Chars[I].Codepoint;
    if (Code < 32) or GetProps(Code)^.WhiteSpace then
    begin
      if Space then Continue;
      Code := 32;
    end;
    Space := Code = 32;
    Before := Used;
    WriteCodepoint(Result, Used, Code);
    Positions[Before] := I;
    if Used - Before = 2 then Positions[Before + 1] := I;
  end;
  if Space and (Used > 0) then Dec(Used);
  SetLength(Result, Used);
  SetLength(Positions, Used);
end;

function PCMTextRects(Chars: PPCMChar; Start, Count: Integer): TPdfRects;
var
  I, Used: Integer;
  Line: LongWord;
  R: TPdfRect;
begin
  Result := nil;
  Used := 0;
  Line := High(LongWord);
  for I := Start to Start + Count - 1 do
  begin
    if (Chars[I].Flags and PCM_CHAR_LINE_BREAK) <> 0 then Continue;
    R := PCMRect(Chars[I].Bounds);
    if not HasArea(R) then Continue;
    if Chars[I].Line <> Line then
    begin
      if Used >= 100000 then raise EPdf.Create('Too many rectangles for this text selection');
      if Used = Length(Result) then SetLength(Result, Max(16, Used * 2));
      Result[Used] := R;
      Inc(Used);
      Line := Chars[I].Line;
    end
    else
      with Result[Used - 1] do
      begin
        Left := Min(Left, R.Left);
        Right := Max(Right, R.Right);
        Top := Max(Top, R.Top);
        Bottom := Min(Bottom, R.Bottom);
      end;
  end;
  SetLength(Result, Used);
end;

function PCMHasText(Chars: PPCMChar; Count: Integer): Boolean;
var
  I: Integer;
  Code: LongWord;
begin
  for I := 0 to Count - 1 do
  begin
    Code := Chars[I].Codepoint;
    if (Code >= 32) and not GetProps(Code)^.WhiteSpace then Exit(True);
  end;
  Result := False;
end;

function PCMGlyphRects(Chars: PPCMChar; Count: Integer): TPdfRects;
var
  I, Used: Integer;
  Code: LongWord;
  R: TPdfRect;
begin
  Result := nil;
  SetLength(Result, Count);
  Used := 0;
  for I := 0 to Count - 1 do
  begin
    Code := Chars[I].Codepoint;
    if (Code < 32) or GetProps(Code)^.WhiteSpace then Continue;
    R := PCMRect(Chars[I].Bounds);
    if not HasArea(R) then Continue;
    Result[Used] := R;
    Inc(Used);
  end;
  SetLength(Result, Used);
end;

function PCMTextPosition(Chars: PPCMChar; Count: Integer; X, Y, Tolerance: Double): Integer;
var
  I: Integer;
  R: TPdfRect;
  DX, DY, Distance, Center, Best, BestCenter: Double;
begin
  Result := -1;
  Best := 2 * Sqr(Tolerance);
  BestCenter := MaxDouble;
  for I := 0 to Count - 1 do
  begin
    R := PCMRect(Chars[I].Bounds);
    if not HasArea(R) then Continue;
    DX := Max(0.0, Max(R.Left - X, X - R.Right));
    DY := Max(0.0, Max(R.Bottom - Y, Y - R.Top));
    if (DX > Tolerance) or (DY > Tolerance) then Continue;
    Distance := Sqr(DX) + Sqr(DY);
    if Distance > Best then Continue;
    Center := Sqr(X - (R.Left + R.Right) / 2) + Sqr(Y - (R.Bottom + R.Top) / 2);
    if (Distance = Best) and (Center >= BestCenter) then Continue;
    Best := Distance;
    BestCenter := Center;
    Result := I;
  end;
end;

function UnspacedScript(Code: LongWord): Boolean;
begin
  Result := ((Code >= $2E80) and (Code <= $2FFF)) or
    ((Code >= $3040) and (Code <= $30FF)) or
    ((Code >= $31F0) and (Code <= $31FF)) or
    ((Code >= $3400) and (Code <= $9FFF)) or
    ((Code >= $F900) and (Code <= $FAFF)) or
    ((Code >= $FF65) and (Code <= $FF9F)) or
    ((Code >= $20000) and (Code <= $323AF)) or
    ((Code >= $0E00) and (Code <= $0EFF)) or
    ((Code >= $1000) and (Code <= $109F)) or
    ((Code >= $1780) and (Code <= $17FF));
end;

function WordNeighbor(Code: LongWord): Boolean;
var
  Category: TUnicodeCategory;
begin
  Category := TUnicodeCategory(GetProps(Code)^.Category);
  Result := (Category in [TUnicodeCategory.ucDecimalNumber, TUnicodeCategory.ucLetterNumber,
    TUnicodeCategory.ucOtherNumber]) or
    (not UnspacedScript(Code) and (Category in
      [TUnicodeCategory.ucUppercaseLetter, TUnicodeCategory.ucLowercaseLetter,
      TUnicodeCategory.ucTitlecaseLetter, TUnicodeCategory.ucModifierLetter,
      TUnicodeCategory.ucOtherLetter]));
end;

function Fold(Code: LongWord): LongWord;
begin
  case Code of
    Ord('I'), $130, $131: Result := Ord('i');
    $3A3, $3C2: Result := $3C3;
    else
    begin
      Result := LongWord(GetProps(Code)^.SimpleLowerCase);
      if Result = 0 then Result := Code;
    end;
  end;
end;

procedure AppendSearchChar(var Text: TPCMSearchIndex; Code: LongWord; Owner: Integer;
  CaseSensitive: Boolean);
var
  NewSize: Integer;
  procedure Add(Value: LongWord);
  begin
    if Text.Used = Length(Text.Values) then
    begin
      NewSize := Max(16, Text.Used * 2);
      SetLength(Text.Values, NewSize);
      SetLength(Text.Owners, NewSize);
      SetLength(Text.Boundaries, NewSize);
    end;
    Text.Values[Text.Used] := Value;
    Text.Owners[Text.Used] := Owner;
    Text.Boundaries[Text.Used] := Text.WordBreak;
    Text.WordBreak := False;
    Inc(Text.Used);
  end;
const
  Ligatures: array[$FB00..$FB06] of ShortString = ('ff', 'fi', 'fl', 'ffi', 'ffl', 'st', 'st');
var
  C: AnsiChar;
begin
  case Code of
    $AD, $200C, $200D, $2060, $FEFF: Exit;
    $200B:
      begin
        Text.WordBreak := True;
        Exit;
      end;
    $FB00..$FB06:
      begin
        for C in Ligatures[Code] do Add(Ord(C));
        Exit;
      end;
  end;
  if GetProps(Code)^.WhiteSpace then
  begin
    if (Text.Used > 0) and (Text.Values[Text.Used - 1] <> 32) then Add(32);
    Exit;
  end;
  if not CaseSensitive then Code := Fold(Code);
  Add(Code);
end;

function PCMIndexQuery(const Query: string; CaseSensitive: Boolean): TPCMSearchIndex;
var
  Wide: UnicodeString;
  I: Integer;
  Code: LongWord;
begin
  Result := Default(TPCMSearchIndex);
  Wide := UTF8Decode(Query);
  I := 1;
  while I <= Length(Wide) do
  begin
    Code := Ord(Wide[I]);
    if (Code >= $D800) and (Code <= $DBFF) and (I < Length(Wide)) and
      (Ord(Wide[I + 1]) >= $DC00) and (Ord(Wide[I + 1]) <= $DFFF) then
    begin
      Code := ((Code - $D800) shl 10) + (Ord(Wide[I + 1]) - $DC00) + $10000;
      Inc(I);
    end;
    AppendSearchChar(Result, Code, 0, CaseSensitive);
    Inc(I);
  end;
  if (Result.Used > 0) and (Result.Values[Result.Used - 1] = 32) then Dec(Result.Used);
end;

function PCMIndexText(Chars: PPCMChar; Count: Integer; CaseSensitive: Boolean): TPCMSearchIndex;
var
  I: Integer;
begin
  Result := Default(TPCMSearchIndex);
  SetLength(Result.Values, Count);
  SetLength(Result.Owners, Count);
  SetLength(Result.Boundaries, Count);
  for I := 0 to Count - 1 do
    AppendSearchChar(Result, Chars[I].Codepoint, I, CaseSensitive);
end;

function PCMSearchIndexed(const Page, Needle: TPCMSearchIndex; Limit: Integer;
  WholeWord: Boolean): TPCMTextRanges;
var
  Prefix: TIntArray;
  I, N, Matched, Start: Integer;
  Whole: Boolean;
  procedure Advance(Code: LongWord);
  begin
    while (Matched > 0) and (Code <> Needle.Values[Matched]) do Matched := Prefix[Matched - 1];
    if Code = Needle.Values[Matched] then Inc(Matched);
  end;
begin
  Result := nil;
  if (Needle.Used = 0) or (Page.Used = 0) or (Limit <= 0) then Exit;
  SetLength(Prefix, Needle.Used);
  Matched := 0;
  for I := 1 to Needle.Used - 1 do
  begin
    Advance(Needle.Values[I]);
    Prefix[I] := Matched;
  end;
  Matched := 0;
  N := 0;
  for I := 0 to Page.Used - 1 do
  begin
    Advance(Page.Values[I]);
    if Matched <> Needle.Used then Continue;
    Start := I + 1 - Matched;
    Whole := not WholeWord or
      ((Page.Boundaries[Start] or (Start = 0) or not WordNeighbor(Page.Values[Start - 1])) and
      ((I + 1 = Page.Used) or Page.Boundaries[I + 1] or not WordNeighbor(Page.Values[I + 1])));
    if not Whole then
    begin
      Matched := Prefix[Matched - 1];
      Continue;
    end;
    if N = Length(Result) then SetLength(Result, Min(Limit, Max(16, N * 2)));
    Result[N].Start := Page.Owners[Start];
    Result[N].Count := Page.Owners[I] + 1 - Result[N].Start;
    Inc(N);
    if N = Limit then Break;
    Matched := 0;
  end;
  SetLength(Result, N);
end;

function PCMSearchText(Chars: PPCMChar; Count: Integer; const Query: string;
  Limit: Integer; CaseSensitive, WholeWord: Boolean): TPCMTextRanges;
begin
  Result := PCMSearchIndexed(PCMIndexText(Chars, Count, CaseSensitive),
    PCMIndexQuery(Query, CaseSensitive), Limit, WholeWord);
end;

end.
