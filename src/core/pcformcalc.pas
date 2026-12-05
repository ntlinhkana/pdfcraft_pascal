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
    procedure Apply(Q: TQPdf; Form: TQObj; var PixelBudget: Int64);
  end;

procedure UpdateFilledAppearances(Q: TQPdf; Form, Field: TQObj; var PixelBudget: Int64);

implementation

uses Math, StrUtils, fpjson, jsonparser, pcformappearance, pcfieldnotation;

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

function NumericValue(const Text: string; const Format: TFormatSettings): Double;
var
  S: string;
  C, D: Integer;
  Negative: Boolean;
begin
  S := StringsReplace(Trim(Text), [' ', #9, #10, #13, '$', UTF8String('€'), UTF8String('£'), UTF8String('¥'), '''', '%'],
    ['', '', '', '', '', '', '', '', '', ''], [rfReplaceAll]);
  Negative := (Length(S) >= 2) and (S[1] = '(') and (S[Length(S)] = ')');
  if Negative then S := Copy(S, 2, Length(S) - 2);
  C := RPos(',', S);
  D := RPos('.', S);
  if (C > 0) and (((D > 0) and (C > D)) or ((D = 0) and (Length(S) - C <> 3))) then
    S := StringReplace(StringReplace(S, '.', '', [rfReplaceAll]), ',', '.', [rfReplaceAll])
  else S := StringReplace(S, ',', '', [rfReplaceAll]);
  if not TryStrToFloat(S, Result, Format) or IsNan(Result) or IsInfinite(Result) then Result := 0;
  if Negative then Result := -Result;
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

procedure TFormCalculations.RegisterField(Q: TQPdf; Field, Kids: TQObj; const Name: string);
var
  Action, Widget: TQObj;
  I, Id: Integer;
  Entry: TEntry;
  Kind: string;
begin
  FNames.AddObject(Name, TObject(PtrUInt(Field)));
  Action := Q.Key(Q.Key(Field, '/AA'), '/C');
  if not Q.IsDict(Action) then
    for I := 0 to Q.Count(Kids) - 1 do
    begin
      Widget := Q.Item(Kids, I);
      Action := Q.Key(Q.Key(Widget, '/AA'), '/C');
      if Q.IsDict(Action) then Break;
    end;
  if Q.NameValue(Q.Key(Action, '/S')) <> '/JavaScript' then Exit;
  Kind := Q.NameValue(Q.InheritedKey(Field, '/FT'));
  if (Kind <> '/Tx') and ((Kind <> '/Ch') or ((Q.IntegerValue(Q.InheritedKey(Field, '/Ff')) and $20000) = 0)) then Exit;
  Id := Q.ObjId(Field);
  if (Id <= 0) or (FIds.IndexOf(Id) >= 0) then Exit;
  Entry := TEntry.Create;
  FEntries.Add(Entry);
  Entry.Field := Field;
  Entry.Script := Q.Key(Action, '/JS');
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

procedure TFormCalculations.Apply(Q: TQPdf; Form: TQObj; var PixelBudget: Int64);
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
      N := NumericValue(Q.TextValue(Current), Format);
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
    if Q.IsStream(Entry.Script) then
    begin
      try Code := Q.DecodedStream(Entry.Script, 65536); except on E: EPdf do Exit; end;
      if Copy(Code, 1, 3) = #$EF#$BB#$BF then Delete(Code, 1, 3);
    end
    else Code := Q.TextValue(Entry.Script);
    if Length(Code) > 65536 then Exit;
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
    UpdateFilledAppearances(Q, Form, Entry.Field, PixelBudget);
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
