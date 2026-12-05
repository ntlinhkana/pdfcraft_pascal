unit pcformcalc;

{$mode objfpc}{$H+}{$codepage utf8}{$modeswitch nestedprocvars}

interface

uses Classes, SysUtils, FGL, pcbase, pcqpdf, pcqpdfapi;

type
  TFormCalculations = class
  private type
    TEntry = class
      Field, Script: TQObj;
      Processed: Boolean;
    end;
    TEntries = specialize TFPGObjectList<TEntry>;
    TById = specialize TFPGMap<Integer, TEntry>;
  private
    FNames: TStringList;
    FEntries: TEntries;
    FIds: TById;
  public
    constructor Create;
    destructor Destroy; override;
    procedure RegisterField(Q: TQPdf; Field, Kids: TQObj; const Name: string);
    procedure Apply(Q: TQPdf; Form: TQObj; var PixelBudget: Int64; var Changed: Boolean);
  end;

procedure UpdateFilledAppearances(Q: TQPdf; Form, Field: TQObj; var PixelBudget: Int64);
function FormTextLength(const Text: UTF8String): SizeInt;
procedure ValidateTextField(Q: TQPdf; Field, Kids: TQObj; const Name, Text: string);

implementation

uses Math, StrUtils, Character, fpjson, jsonparser, pcformappearance, pcfieldnotation;

type
  TCalcOp = (coSum, coProduct, coAverage, coMinimum, coMaximum);

function SimpleFormula(const Code: string; Names: TStrings; out Operation: TCalcOp): Boolean;
const
  Operators: array[TCalcOp] of string = ('SUM','PRD','AVG','MIN','MAX');
var
  Posn: Integer;
  Op: TCalcOp;
  Value, CloseList, Part: string;
  Supported: Boolean;

  procedure SkipSpace;
  begin
    while (Posn <= Length(Code)) and (Code[Posn] in [#9,#10,#13,' ']) do Inc(Posn);
  end;

  function Token(const S: string): Boolean;
  begin
    SkipSpace;
    Result := Copy(Code, Posn, Length(S)) = S;
    if Result then Inc(Posn, Length(S));
  end;

  function Quoted(out S: string): Boolean;
  var
    Start: Integer;
    Quote: Char;
    Parsed: TJSONData;
  begin
    Result := False;
    SkipSpace;
    if (Posn > Length(Code)) or not (Code[Posn] in ['"', '''']) then Exit;
    Start := Posn;
    Quote := Code[Posn];
    Inc(Posn);
    while Posn <= Length(Code) do
    begin
      if Code[Posn] = Quote then
      begin
        Inc(Posn);
        try
          Parsed := GetJSON(Copy(Code, Start, Posn - Start));
          try S := Parsed.AsString; finally Parsed.Free; end;
        except
          on E: EParserError do Exit;
        end;
        Exit(True);
      end;
      if Code[Posn] = '\' then Inc(Posn);
      Inc(Posn);
    end;
  end;

begin
  Result := False;
  Posn := 1;
  if not Token('AFSimple_Calculate') or not Token('(') or not Quoted(Value) or not Token(',') then Exit;
  Supported := False;
  for Op := Low(TCalcOp) to High(TCalcOp) do
    if Value = Operators[Op] then
    begin
      Operation := Op;
      Supported := True;
      Break;
    end;
  if not Supported then Exit;
  if Token('[') then CloseList := ']'
  else if Token('new') then
  begin
    if (Posn > Length(Code)) or not (Code[Posn] in [#9,#10,#13,' ']) then Exit;
    if not Token('Array') or not Token('(') then Exit;
    CloseList := ')';
  end
  else CloseList := '';
  if CloseList = '' then
  begin
    if not Quoted(Value) then Exit;
    for Part in Value.Split([',']) do
      if Trim(Part) <> '' then Names.Add(Trim(Part));
  end
  else if not Token(CloseList) then
  begin
    repeat
      if not Quoted(Value) then Exit;
      Names.Add(Value);
    until not Token(',');
    if not Token(CloseList) then Exit;
  end;
  if not Token(')') then Exit;
  Token(';');
  SkipSpace;
  Result := Posn > Length(Code);
end;

function FormTextLength(const Text: UTF8String): SizeInt;
var
  I: SizeInt;
begin
  Result := 0;
  for I := 1 to Length(Text) do
    if (Byte(Text[I]) and $C0) <> $80 then Inc(Result);
end;

function TryFormNumber(const Text: string; const Format: TFormatSettings; out Value: Double): Boolean;
var
  S: string;
  U: UnicodeString;
  C, D, I, N: Integer;
  Negative: Boolean;
begin
  U := UTF8Decode(Text);
  N := 0;
  for I := 1 to Length(U) do
  begin
    if TCharacter.IsWhiteSpace(U[I]) then Continue;
    case Ord(U[I]) of
      $24, $27, $25, $A3, $A5, $20AC: Continue;
    end;
    Inc(N);
    U[N] := U[I];
  end;
  SetLength(U, N);
  S := UTF8Encode(U);
  Negative := (Length(S) >= 2) and (S[1] = '(') and (S[Length(S)] = ')');
  if Negative then S := Copy(S, 2, Length(S) - 2);
  C := RPos(',', S);
  D := RPos('.', S);
  if (C > 0) and (((D > 0) and (C > D)) or ((D = 0) and (Length(S) - C <> 3))) then
    S := StringReplace(StringReplace(S, '.', '', [rfReplaceAll]), ',', '.', [rfReplaceAll])
  else S := StringReplace(S, ',', '', [rfReplaceAll]);
  Result := TryStrToFloat(S, Value, Format) and not IsNan(Value) and not IsInfinite(Value);
  if not Result then Value := 0 else if Negative then Value := -Value;
end;

function NumberString(Value: Double; const Format: TFormatSettings): string;
var
  Parsed: Double;
  Precision, ExponentPos, Exponent, DecimalPos: Integer;
  Sign: string;
begin
  if IsNan(Value) or IsInfinite(Value) or (Value = 0) then Exit('0');
  if (Abs(Value) < 1e15) and (Frac(Value) = 0) then Exit(IntToStr(Trunc(Value)));
  for Precision := 1 to 17 do
  begin
    // The Win64 RTL limits FloatToStrF to fifteen digits. Str supplies the
    // full seventeen digits needed to round-trip an IEEE double when necessary.
    Str(Value:Precision + 7, Result);
    Result := Trim(Result);
    if TryStrToFloat(Result, Parsed, Format) and (Parsed = Value) then Break;
  end;
  ExponentPos := Pos('E', UpperCase(Result));
  if ExponentPos = 0 then Exit;
  Exponent := StrToInt(Copy(Result, ExponentPos + 1, MaxInt));
  SetLength(Result, ExponentPos - 1);
  Sign := '';
  if Result[1] = '-' then begin Sign := '-'; Delete(Result, 1, 1); end;
  DecimalPos := Pos('.', Result);
  if DecimalPos = 0 then DecimalPos := Length(Result) + 1
  else begin
    while (Length(Result) > DecimalPos) and (Result[Length(Result)] = '0') do SetLength(Result, Length(Result) - 1);
    Delete(Result, DecimalPos, 1);
  end;
  Inc(DecimalPos, Exponent);
  if DecimalPos <= 1 then Result := '0.' + StringOfChar('0', 1 - DecimalPos) + Result
  else if DecimalPos > Length(Result) then Result := Result + StringOfChar('0', DecimalPos - Length(Result) - 1)
  else Insert('.', Result, DecimalPos);
  Result := Sign + Result;
end;

constructor TFormCalculations.Create;
begin
  inherited Create;
  FNames := TStringList.Create;
  FNames.CaseSensitive := True;
  FNames.Duplicates := dupAccept;
  FEntries := TEntries.Create(True);
  FIds := TById.Create;
  FIds.Sorted := True;
end;

destructor TFormCalculations.Destroy;
begin
  FIds.Free;
  FEntries.Free;
  FNames.Free;
  inherited Destroy;
end;

function FieldActionScript(Q: TQPdf; Field, Kids: TQObj; const EventKey: string): TQObj;
var
  Actions, Action: TQObj;
begin
  Actions := Q.Key(Field, '/AA');
  if not Q.IsDict(Actions) and (Q.Count(Kids) = 1) then Actions := Q.Key(Q.Item(Kids, 0), '/AA');
  Action := Q.Key(Actions, EventKey);
  if Q.NameValue(Q.Key(Action, '/S')) <> '/JavaScript' then Exit(0);
  Result := Q.Key(Action, '/JS');
end;

function ActionText(Q: TQPdf; Script: TQObj): string;
begin
  if Script = 0 then Exit('');
  if Q.IsStream(Script) then
  begin
    try Result := Q.DecodedStream(Script, 65536); except on E: EPdf do Exit(''); end;
    if Copy(Result, 1, 3) = #$EF#$BB#$BF then Delete(Result, 1, 3);
  end
  else Result := Q.TextValue(Script);
  if Length(Result) > 65536 then Result := '';
end;

function FindCallArguments(const Code, Helper: string; out Arguments: string): Boolean;
const
  Space = [#9..#13, ' '];
  Ident = ['A'..'Z', 'a'..'z', '0'..'9', '_', '$', #128..#255];
var
  I, Start, Depth: Integer;
  Dot, Target: Boolean;
  C, Quote: Char;
begin
  Result := False;
  I := 1;
  Depth := 0;
  Start := 0;
  Dot := False;
  Target := False;
  while I <= Length(Code) do
  begin
    C := Code[I];
    if C in Space then begin Inc(I); Continue; end;
    if Copy(Code, I, 2) = '//' then
    begin
      Inc(I, 2);
      while (I <= Length(Code)) and not (Code[I] in [#10,#13]) do Inc(I);
      Continue;
    end;
    if Copy(Code, I, 2) = '/*' then
    begin
      I := PosEx('*/', Code, I + 2);
      if I = 0 then Exit;
      Inc(I, 2);
      Continue;
    end;
    if C in ['''', '"', #96] then
    begin
      Quote := C;
      Inc(I);
      while (I <= Length(Code)) and (Code[I] <> Quote) do
      begin
        if Code[I] = '\' then Inc(I);
        Inc(I);
      end;
      Inc(I);
    end
    else if (Depth = 0) and (C in Ident) then
    begin
      Start := I;
      repeat Inc(I) until (I > Length(Code)) or not (Code[I] in Ident);
      Target := not Dot and (Copy(Code, Start, I - Start) = Helper);
      Dot := False;
      Continue;
    end
    else
    begin
      Inc(I);
      if (C = '(') and (Target or (Depth > 0)) then
      begin
        if Depth = 0 then Start := I;
        Inc(Depth);
      end
      else if (C = ')') and (Depth > 0) then
      begin
        Dec(Depth);
        if Depth = 0 then
        begin
          Arguments := Copy(Code, Start, I - Start - 1);
          Exit(True);
        end;
      end;
    end;
    Dot := C = '.';
    Target := False;
  end;
end;

procedure ValidateTextField(Q: TQPdf; Field, Kids: TQObj; const Name, Text: string);
var
  Arguments: string;
  Args: TStringArray;
  I: Integer;
  Enabled: array[0..1] of Boolean;
  Bound: array[0..1] of Double;
  Numeric: Double;
  Format: TFormatSettings;

  function Literal(const Arg: string; out Truth: Boolean; out Number: Double; out IsNumber: Boolean): Boolean;
  var
    S: string;
  begin
    S := Trim(Arg);
    Result := True;
    IsNumber := True;
    if S = 'true' then Number := 1
    else if S = 'false' then Number := 0
    else if (Length(S) >= 2) and (S[1] in ['''', '"']) and (S[Length(S)] = S[1]) then
    begin
      S := Copy(S, 2, Length(S) - 2);
      if (Pos('"', S) > 0) or (Pos('''', S) > 0) then Exit(False);
      Truth := S <> '';
      IsNumber := TryStrToFloat(Trim(S), Number, Format) and not IsNan(Number) and not IsInfinite(Number);
      Exit;
    end
    else if not TryStrToFloat(S, Number, Format) or IsNan(Number) or IsInfinite(Number) then Exit(False);
    Truth := Number <> 0;
  end;

var
  Truth, IsNumber: Boolean;
begin
  if Trim(Text) = '' then Exit;
  if not FindCallArguments(ActionText(Q, FieldActionScript(Q, Field, Kids, '/V')), 'AFRange_Validate', Arguments) then Exit;
  Args := Arguments.Split([',']);
  if Length(Args) > 4 then Exit;
  Format := DefaultFormatSettings;
  Format.DecimalSeparator := '.';
  Enabled[0] := False;
  Enabled[1] := False;
  for I := 0 to High(Args) do
  begin
    if not Literal(Args[I], Truth, Numeric, IsNumber) then Exit;
    if not Odd(I) then Enabled[I div 2] := Truth
    else if Enabled[I div 2] then
    begin
      if not IsNumber then Exit;
      Bound[I div 2] := Numeric;
    end;
  end;
  if Odd(Length(Args)) and Enabled[High(Args) div 2] then Exit;
  if not TryFormNumber(Text, Format, Numeric) then Exit;
  if Enabled[0] and (Numeric < Bound[0]) then
    raise EPdf.Create(Name + ' must be greater than or equal to ' + NumberString(Bound[0], Format));
  if Enabled[1] and (Numeric > Bound[1]) then
    raise EPdf.Create(Name + ' must be less than or equal to ' + NumberString(Bound[1], Format));
end;

procedure TFormCalculations.RegisterField(Q: TQPdf; Field, Kids: TQObj; const Name: string);
var
  Script: TQObj;
  Id: Integer;
  Entry: TEntry;
  Kind: string;
begin
  FNames.AddObject(Name, TObject(PtrUInt(Field)));
  Script := FieldActionScript(Q, Field, Kids, '/C');
  if Script = 0 then Exit;
  Kind := Q.NameValue(Q.InheritedKey(Field, '/FT'));
  if (Kind <> '/Tx') and ((Kind <> '/Ch') or ((Q.IntegerValue(Q.InheritedKey(Field, '/Ff')) and $20000) = 0)) then Exit;
  Id := Q.ObjId(Field);
  if (Id <= 0) or (FIds.IndexOf(Id) >= 0) then Exit;
  Entry := TEntry.Create;
  FEntries.Add(Entry);
  Entry.Field := Field;
  Entry.Script := Script;
  FIds.Add(Id, Entry);
end;

procedure UpdateFilledAppearances(Q: TQPdf; Form, Field: TQObj; var PixelBudget: Int64);
var
  Kids: TQObj;
  I: Integer;
begin
  Kids := Q.Key(Field, '/Kids');
  if Q.Count(Kids) = 0 then UpdateFieldAppearance(Q, Form, Field, Field, PixelBudget)
  else for I := 0 to Q.Count(Kids) - 1 do UpdateFieldAppearance(Q, Form, Field, Q.Item(Kids, I), PixelBudget);
  if string(qpdf_get_pdf_version(Q.Handle)) < '1.4' then Q.Put(Q.Root, '/Version', Q.NewName('/1.4'));
end;

procedure TFormCalculations.Apply(Q: TQPdf; Form: TQObj; var PixelBudget: Int64; var Changed: Boolean);
var
  Order: TQObj;
  Names: TStringList;
  Format: TFormatSettings;
  Work, I, Idx: Integer;

  procedure Evaluate(Entry: TEntry);
  var
    Code, Text: string;
    Op: TCalcOp;
    Count, Selected: Integer;
    Total: Double;
    Selection: TQObj;

    function FieldNumber(Index: Integer; out N: Double): Boolean;
    var
      Current: TQObj;
    begin
      Dec(Work);
      if Work < 0 then raise EPdf.Create('The form calculations exceed the field value limit');
      Current := Q.InheritedKey(TQObj(PtrUInt(FNames.Objects[Index])), '/V');
      if Q.IsArray(Current) then Current := Q.Item(Current, 0);
      if Q.IsNull(Current) then Exit(False);
      TryFormNumber(Q.TextValue(Current), Format, N);
      Result := True;
    end;

    function FirstNumber(const Field: string): Double;
    var
      Index: Integer;
      Group: string;
    begin
      if FNames.Find(Field, Index) then
        while (Index < FNames.Count) and (FNames[Index] = Field) do
        begin
          if FieldNumber(Index, Result) then Exit;
          Inc(Index);
        end;
      Group := Field + '.';
      FNames.Find(Group, Index);
      while (Index < FNames.Count) and StartsStr(Group, FNames[Index]) do
      begin
        if FieldNumber(Index, Result) then Exit;
        Inc(Index);
      end;
      Result := 0;
    end;

    procedure IncludeValue(Index: Integer);
    var
      N: Double;
    begin
      if not FieldNumber(Index, N) then Exit;
      case Op of
        coSum, coAverage: Total := Total + N;
        coProduct: Total := Total * N;
        coMinimum: if (Count = 0) or (N < Total) then Total := N;
        coMaximum: if (Count = 0) or (N > Total) then Total := N;
      end;
      Inc(Count);
    end;

    procedure Aggregate;
    var
      Posn: Integer;
      Field, Prefix: string;
    begin
      Count := 0;
      Total := 0;
      if Op = coProduct then Total := 1;
      for Field in Names do
      begin
        if FNames.Find(Field, Posn) then
          while (Posn < FNames.Count) and (FNames[Posn] = Field) do
          begin
            IncludeValue(Posn);
            Inc(Posn);
          end;
        Prefix := Field + '.';
        FNames.Find(Prefix, Posn);
        while (Posn < FNames.Count) and StartsStr(Prefix, FNames[Posn]) do
        begin
          IncludeValue(Posn);
          Inc(Posn);
        end;
      end;
      if Count = 0 then Total := 0 else if Op = coAverage then Total := Total / Count;
    end;

    function SelectComboOption(var NewValue: string): Integer;
    var
      Options, Choice: TQObj;
      J, DisplayMatch: Integer;
      ExportValue: string;
    begin
      Options := Q.InheritedKey(Entry.Field, '/Opt');
      DisplayMatch := -1;
      for J := 0 to Q.Count(Options) - 1 do
      begin
        Choice := Q.Item(Options, J);
        if Q.IsArray(Choice) then
        begin
          ExportValue := Q.TextValue(Q.Item(Choice, 0));
          if (DisplayMatch < 0) and (Q.TextValue(Q.Item(Choice, 1)) = NewValue) then DisplayMatch := J;
        end
        else ExportValue := Q.TextValue(Choice);
        if ExportValue = NewValue then Exit(J);
      end;
      if DisplayMatch >= 0 then NewValue := Q.TextValue(Q.Item(Q.Item(Options, DisplayMatch), 0));
      Result := DisplayMatch;
    end;

  begin
    if Entry.Processed then Exit;
    Entry.Processed := True;
    Code := ActionText(Q, Entry.Script);
    Names.Clear;
    if SimpleFormula(Code, Names, Op) then Aggregate
    else if not CalculateNotation(Code, @FirstNumber, Format, Total) then Exit;
    Text := NumberString(Total, Format);
    Selected := -1;
    if Q.NameValue(Q.InheritedKey(Entry.Field, '/FT')) = '/Ch' then Selected := SelectComboOption(Text);
    if Text = Q.TextValue(Q.InheritedKey(Entry.Field, '/V')) then Exit;
    if Selected >= 0 then
    begin
      Selection := Q.NewArray;
      Q.Add(Selection, Q.NewInt(Selected));
      Q.Put(Entry.Field, '/I', Selection);
    end
    else if Q.Has(Entry.Field, '/I') then Q.Remove(Entry.Field, '/I');
    Q.Put(Entry.Field, '/V', Q.NewText(Text));
    if Q.Has(Entry.Field, '/RV') then Q.Remove(Entry.Field, '/RV');
    UpdateFilledAppearances(Q, Form, Entry.Field, PixelBudget);
    Changed := True;
  end;

begin
  if FEntries.Count = 0 then Exit;
  FNames.Sorted := True;
  Names := TStringList.Create;
  try
    Format := DefaultFormatSettings;
    Format.DecimalSeparator := '.';
    Work := 1 shl 20;
    Order := Q.Key(Form, '/CO');
    for I := 0 to Q.Count(Order) - 1 do
    begin
      Idx := FIds.IndexOf(Q.ObjId(Q.Item(Order, I)));
      if Idx >= 0 then Evaluate(FIds.Data[Idx]);
    end;
    for I := 0 to FEntries.Count - 1 do Evaluate(FEntries[I]);
  finally
    Names.Free;
  end;
end;

end.
