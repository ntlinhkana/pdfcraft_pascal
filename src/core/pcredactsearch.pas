unit pcredactsearch;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Windows, SysUtils, pcbase, pcdocument;

type
  TRedactionSearch = class
  private type
    TOpen = function(Pattern: PWideChar; Length: LongInt; Flags: LongWord; ParseError: Pointer;
      Status: PLongInt): Pointer; cdecl;
    TClose = procedure(Regex: Pointer); cdecl;
    TSetText = procedure(Regex: Pointer; Text: PWideChar; Length: LongInt; Status: PLongInt); cdecl;
    TFindNext = function(Regex: Pointer; Status: PLongInt): ShortInt; cdecl;
    TRange = function(Regex: Pointer; Group: LongInt; Status: PLongInt): LongInt; cdecl;
    TSetLimit = procedure(Regex: Pointer; Limit: LongInt; Status: PLongInt); cdecl;
  private
    FLibrary: HMODULE;
    FRegex: Pointer;
    FInput: UnicodeString;
    FValidation: string;
    FClose: TClose;
    FSetText: TSetText;
    FFindNext: TFindNext;
    FStart, FEnd: TRange;
    procedure Bind(var Proc; const Name: PAnsiChar);
  public
    constructor Create(const Pattern, Expression, Validation: string);
    destructor Destroy; override;
    function Find(Doc: TPdfDocument; Page, Limit: Integer): TTextMatches;
  end;

implementation

const
  IbanLengths =
    ' AL28 AD24 AT20 AZ28 BH22 BE16 BA20 BR29 BG22 CR22 HR21 CY28 CZ24 DK18 DO28 EE20 EG29 FO18 FI18' +
    ' FR27 GE22 DE22 GI23 GR27 GL18 GT28 HU28 IS26 IQ23 IE22 IL23 IT27 JO30 KZ20 XK20 KW30 LV21 LB28' +
    ' LI21 LT20 LU20 MT31 MR27 MU30 MD24 MC27 ME22 NL18 MK19 NO15 OM23 PK24 PS29 PL28 PT25 QA29 RO24' +
    ' SM27 SA24 RS22 SK24 SI19 ES24 SE24 CH21 TN24 TR26 UA29 AE23 GB22 VA22 VG24 BY28 LC32 SC31 ST25' +
    ' SV28 TL23 HN28 NI28 SO23 SD18 DJ27 LY25 RU33 BI27 MN20 FK18';

function Digit(C: WideChar): Boolean;
begin
  Result := (C >= '0') and (C <= '9');
end;

function IsLuhn(const Value: UnicodeString): Boolean;
var
  I, Number, Sum, Count: Integer;
  DoubleDigit: Boolean;
begin
  Sum := 0;
  Count := 0;
  DoubleDigit := False;
  for I := Length(Value) downto 1 do
  begin
    if (Value[I] = ' ') or (Value[I] = '-') then Continue;
    if not Digit(Value[I]) then Exit(False);
    Number := Ord(Value[I]) - Ord('0');
    if DoubleDigit then
    begin
      Number := 2 * Number;
      if Number > 9 then Dec(Number, 9);
    end;
    Inc(Count);
    Inc(Sum, Number);
    DoubleDigit := not DoubleDigit;
  end;
  Result := (Count >= 13) and (Count <= 19) and (Sum > 0) and (Sum mod 10 = 0);
end;

function IsMod97(const Value: UnicodeString; Iban: Boolean): Boolean;
var
  Clean: string;
  C: WideChar;
  I, Count, Remainder, Number, Offset, Expected: Integer;
  Ascii: Char;
begin
  SetLength(Clean, Length(Value));
  Count := 0;
  for C in Value do
  begin
    if (C = ' ') or (C = '-') then Continue;
    if C > #127 then Exit(False);
    Ascii := UpCase(AnsiChar(C));
    if not (Ascii in ['0'..'9', 'A'..'Z']) then Exit(False);
    if not Iban and not (Ascii in ['0'..'9']) then Exit(False);
    Inc(Count);
    Clean[Count] := Ascii;
  end;
  SetLength(Clean, Count);
  if Count = 0 then Exit(False);
  if Iban then
  begin
    if (Count < 15) or (Count > 34) or not (Clean[1] in ['A'..'Z']) or not (Clean[2] in ['A'..'Z']) or
      not (Clean[3] in ['0'..'9']) or not (Clean[4] in ['0'..'9']) then Exit(False);
    Offset := Pos(' ' + Copy(Clean, 1, 2), IbanLengths);
    if (Offset = 0) or not TryStrToInt(Copy(IbanLengths, Offset + 3, 2), Expected) or (Expected <> Count) then Exit(False);
    Clean := Copy(Clean, 5, MaxInt) + Copy(Clean, 1, 4);
  end;
  Remainder := 0;
  for I := 1 to Length(Clean) do
    if Clean[I] in ['0'..'9'] then Remainder := (Remainder * 10 + Ord(Clean[I]) - Ord('0')) mod 97
    else
    begin
      Number := Ord(Clean[I]) - Ord('A') + 10;
      Remainder := (Remainder * 100 + Number) mod 97;
    end;
  Result := Remainder = 1;
end;

function ValidDate(const Value: UnicodeString): Boolean;
var
  Parts: TStringArray;
  DateText: string;
  First, Second, Third: Integer;
  Date: TDateTime;
begin
  DateText := UTF8Encode(Value);
  Parts := DateText.Split(['-', '/', '.']);
  if (Length(Parts) <> 3) or not TryStrToInt(Parts[0], First) or not TryStrToInt(Parts[1], Second) or
    not TryStrToInt(Parts[2], Third) then Exit(False);
  if Length(Parts[0]) = 4 then
    Exit((First >= 1000) and (First <= 9999) and TryEncodeDate(First, Second, Third, Date));
  if (Third < 1000) or (Third > 9999) then Exit(False);
  Result := TryEncodeDate(Third, First, Second, Date) or TryEncodeDate(Third, Second, First, Date);
end;

function PatternSource(const TypeName: string; out Validation: string): UnicodeString;
begin
  Validation := '';
  case LowerCase(TypeName) of
    'phone':
      Result := '(?<![\p{L}0-9])(?:\+[0-9]{1,3}[ .-]?(?:\(0\)[ .-]?)?(?:\([0-9]{2,4}\)|[0-9]{1,4})' +
        '(?:[ .-]?[0-9]{2,6}){2,4}|(?:\([0-9]{2,4}\)[ .-]?|[0-9]{3}[ .-]?)[0-9]{3}[ .-]?[0-9]{4}' +
        '|(?:[0-9]{2}[ .-]){4}[0-9]{2}|0[0-9]{2,4} [0-9]{5,8})(?![0-9])';
    'email':
      Result := '(?i)(?<![\p{L}\p{N}_.+-])[\p{L}\p{N}][\p{L}\p{N}._%+''-]{0,63}@' +
        '(?:[\p{L}\p{N}](?:[\p{L}\p{N}-]{0,61}[\p{L}\p{N}])?\.)+[\p{L}]{2,20}(?![\p{L}\p{N}-])';
    'credit-card':
      begin
        Validation := 'luhn';
        Result := '(?<![0-9])(?:[0-9]{4}[ -]?){3}[0-9]{4}(?![0-9])|' +
          '(?<![0-9])[0-9]{4}[ -][0-9]{6}[ -][0-9]{5}(?![0-9])|' +
          '(?<![0-9])[0-9]{13,19}(?![0-9])';
      end;
    'ssn': Result := '(?<![0-9])(?:[0-8][0-9]{2})-[0-9]{2}-[0-9]{4}(?![0-9])';
    'date':
      begin
        Validation := 'date';
        Result := '(?<![0-9])(?:[0-9]{4}[-/.][0-9]{1,2}[-/.][0-9]{1,2}|[0-9]{1,2}[-/.][0-9]{1,2}[-/.][0-9]{4})(?![0-9])';
      end;
    'iban':
      begin
        Validation := 'iban';
        Result := '(?<![A-Z0-9])[A-Z]{2}[0-9]{2}(?: [A-Z0-9]{4}){2,6} [A-Z0-9]{1,4}(?![A-Z0-9])|' +
          '(?<![A-Z0-9])[A-Z]{2}[0-9]{2}[A-Z0-9]{11,30}(?![A-Z0-9])';
      end;
    else raise EPdf.Create('Choose phone, email, credit-card, ssn, date, or iban');
  end;
end;

procedure TRedactionSearch.Bind(var Proc; const Name: PAnsiChar);
begin
  Pointer(Proc) := GetProcAddress(FLibrary, Name);
  if Pointer(Proc) = nil then raise EPdf.Create('Windows ICU pattern search is unavailable');
end;

constructor TRedactionSearch.Create(const Pattern, Expression, Validation: string);
var
  OpenRegex: TOpen;
  TimeLimit, StackLimit: TSetLimit;
  Status: LongInt;
  Formula: UnicodeString;
begin
  inherited Create;
  if Pattern <> '' then
  begin
    if Validation <> '' then raise EPdf.Create('Use a custom expression to choose a checksum');
    Formula := PatternSource(Pattern, FValidation);
  end
  else
  begin
    if (Length(Expression) < 1) or (Length(Expression) > 1024) or (Pos(#0, Expression) > 0) then
      raise EPdf.Create('Enter a regular expression of up to 1024 UTF-8 bytes');
    Formula := UTF8Decode(Expression);
    FValidation := LowerCase(Validation);
    if (FValidation <> '') and (FValidation <> 'luhn') and (FValidation <> 'mod97') and
      (FValidation <> 'iban') then raise EPdf.Create('Choose luhn, mod97, or iban validation');
  end;
  FLibrary := LoadLibraryExW('icu.dll', 0, $00000800);
  if FLibrary = 0 then raise EPdf.Create('Windows ICU pattern search is unavailable');
  Bind(OpenRegex, 'uregex_open');
  Bind(FClose, 'uregex_close');
  Bind(FSetText, 'uregex_setText');
  Bind(FFindNext, 'uregex_findNext');
  Bind(FStart, 'uregex_start');
  Bind(FEnd, 'uregex_end');
  Bind(TimeLimit, 'uregex_setTimeLimit');
  Bind(StackLimit, 'uregex_setStackLimit');
  Status := 0;
  FRegex := OpenRegex(PWideChar(Formula), Length(Formula), 0, nil, @Status);
  if (FRegex = nil) or (Status > 0) then raise EPdf.Create('Invalid redaction regular expression');
  Status := 0;
  TimeLimit(FRegex, 180, @Status);
  StackLimit(FRegex, 256 * 1024, @Status);
  if Status > 0 then raise EPdf.Create('Could not set the pattern search limits');
end;

destructor TRedactionSearch.Destroy;
begin
  if FRegex <> nil then FClose(FRegex);
  if FLibrary <> 0 then FreeLibrary(FLibrary);
  inherited Destroy;
end;

function TRedactionSearch.Find(Doc: TPdfDocument; Page, Limit: Integer): TTextMatches;
var
  Positions: TIntArray;
  Status: LongInt;
  First, After, NativeStart, NativeCount, I, Used, Steps: Integer;
  Value: UnicodeString;
  Keep: Boolean;
  Match: TTextMatch;
  NewText: UnicodeString;
begin
  Result := nil;
  NewText := Doc.PatternText(Page, Positions);
  if NewText = '' then Exit;
  Status := 0;
  FSetText(FRegex, PWideChar(NewText), Length(NewText), @Status);
  if Status > 0 then raise EPdf.Create('Could not read text for the regular expression');
  FInput := NewText;
  Used := 0;
  Steps := 0;
  while FFindNext(FRegex, @Status) <> 0 do
  begin
    Inc(Steps);
    if Steps > 10000 then raise EPdf.CreateFmt('Pattern search found more than 10,000 matches on page %d', [Page]);
    First := FStart(FRegex, 0, @Status);
    After := FEnd(FRegex, 0, @Status);
    if (Status > 0) or (First < 0) or (After > Length(Positions)) then raise EPdf.Create('Pattern returned an invalid range');
    if After <= First then raise EPdf.Create('The regular expression must match text of nonzero length');
    Keep := True;
    if FValidation <> '' then
    begin
      Value := Copy(FInput, First + 1, After - First);
      case FValidation of
        'luhn': Keep := IsLuhn(Value);
        'mod97': Keep := IsMod97(Value, False);
        'iban': Keep := IsMod97(Value, True);
        'date': Keep := ValidDate(Value);
      end;
    end;
    if not Keep then Continue;
    NativeStart := Positions[First];
    NativeCount := Positions[After - 1] - NativeStart + 1;
    Match.Rects := Doc.TextRectangles(Page, NativeStart, NativeCount);
    if Length(Match.Rects) = 0 then Continue;
    if Used >= Limit then raise EPdf.Create('The pattern exceeds the redaction mark limit');
    Match.Page := Page;
    Match.Start := NativeStart;
    Match.Count := NativeCount;
    if Used = Length(Result) then
    begin
      I := Used * 2;
      if I < 32 then I := 32;
      SetLength(Result, I);
    end;
    Result[Used] := Match;
    Inc(Used);
  end;
  if Status > 0 then raise EPdf.CreateFmt('The regular expression exceeded its search limits on page %d', [Page]);
  SetLength(Result, Used);
end;

end.
