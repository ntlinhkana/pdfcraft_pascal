unit pcpagelabels;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase, pcqpdf, pcqpdfapi, pcdocument;

const
  NumberingStyles: array[0..5] of string = ('decimal', 'lower-roman', 'upper-roman',
    'lower-alpha', 'upper-alpha', 'none');

type
  TPageLabelRange = record
    StartPage: Integer; // One-based physical page.
    First: Int64;
    Style, Prefix: string;
  end;
  TPageLabelRanges = array of TPageLabelRange;
  TPageLabelOutput = record
    Ranges: TPageLabelRanges;
    Used, Pages, PrefixBytes: Integer;
    HasLabels: Boolean;
  end;

function ReadPageLabelRanges(Q: TQPdf): TPageLabelRanges;
function DetachPageLabels(Q: TQPdf): TQObj;
procedure AppendPageLabels(var Output: TPageLabelOutput; const Ranges: TPageLabelRanges;
  const Selection: TIntArray);
procedure WritePageLabels(Q: TQPdf; const Output: TPageLabelOutput);
procedure AdjustDeletedPageLabels(Q: TQPdf; const Ranges: TPageLabelRanges; const Kept: TIntArray);
function NumberPagesPdf(Doc: TPdfDocument; FromPage, ToPage: Integer;
  const Style, Prefix: string; StartNumber: Int64): TBytes;
function NumberingPreview(FromPage, ToPage: Integer; const Style, Prefix: string; StartNumber: Int64): string;

implementation

uses Math, FGL;

const
  MaxRangeWork = 400000;
  MaxPrefixBytes = 4 * 1024 * 1024;
  MaxLabelBytes = 1024;
  StyleNames: array[0..5] of string = ('/D', '/r', '/R', '/a', '/A', '');

function DetachPageLabels(Q: TQPdf): TQObj;
begin
  Result := 0;
  if not Q.Has(Q.Root, '/PageLabels') then Exit;
  // MuPDF updates attached ranges as it inserts individual pages. Inserts in the
  // editor retain the destination's numbering sections at their physical slots.
  Result := Q.Key(Q.Root, '/PageLabels');
  Q.Remove(Q.Root, '/PageLabels');
end;

function ReadPageLabelRanges(Q: TQPdf): TPageLabelRanges;
type
  TNumberTree = specialize TFPGMap<Integer, TQObj>;
var
  Sorted: TNumberTree;
  Root, Spec, StartValue: TQObj;
  I, Work, PrefixBytes: Integer;

  procedure ReadNode(Node: TQObj; Depth: Integer);
  var
    Nums, Kids, Key: TQObj;
    J, Index: Integer;
    N: Int64;
  begin
    Dec(Work);
    if (Depth > 64) or (Work < 0) then raise EPdf.Create('Page label number tree exceeds the editing limit');
    Nums := Q.Key(Node, '/Nums');
    J := 0;
    while J + 1 < Q.Count(Nums) do
    begin
      Dec(Work);
      if Work < 0 then raise EPdf.Create('Too many page label ranges');
      Key := Q.Item(Nums, J);
      N := Q.IntegerValue(Key);
      if (qpdf_oh_is_integer(Q.Handle, Key) <> 0) and (N >= 0) and (N < High(Integer)) and
        Q.IsDict(Q.Item(Nums, J + 1)) then
      begin
        Index := Sorted.IndexOf(N + 1);
        if Index < 0 then Sorted.Add(N + 1, Q.Item(Nums, J + 1))
        else Sorted.Data[Index] := Q.Item(Nums, J + 1);
      end;
      Inc(J, 2);
    end;
    Kids := Q.Key(Node, '/Kids');
    for J := 0 to Q.Count(Kids) - 1 do ReadNode(Q.Item(Kids, J), Depth + 1);
  end;

begin
  Result := nil;
  Root := Q.Key(Q.Root, '/PageLabels');
  if not Q.IsDict(Root) then Exit;
  Sorted := TNumberTree.Create;
  try
    Sorted.Sorted := True;
    Work := MaxRangeWork;
    ReadNode(Root, 0);
    SetLength(Result, Sorted.Count);
    PrefixBytes := 0;
    for I := 0 to Sorted.Count - 1 do
    begin
      Spec := Sorted.Data[I];
      Result[I].StartPage := Sorted.Keys[I];
      Result[I].Prefix := Q.TextValue(Q.Key(Spec, '/P'));
      if Length(Result[I].Prefix) > 1024 then raise EPdf.Create('Page label prefix exceeds 1024 bytes');
      Inc(PrefixBytes, Length(Result[I].Prefix));
      if PrefixBytes > MaxPrefixBytes then raise EPdf.Create('Page label prefixes exceed the total editing limit');
      Result[I].Style := Q.NameValue(Q.Key(Spec, '/S'));
      case Result[I].Style of
        '/D', '/r', '/R', '/a', '/A': ;
        else Result[I].Style := '';
      end;
      StartValue := Q.Key(Spec, '/St');
      Result[I].First := Max(Int64(1), Q.IntegerValue(StartValue));
    end;
  finally
    Sorted.Free;
  end;
end;

procedure AddRange(var Output: TPageLabelOutput; const Value: TPageLabelRange);
var
  Previous: TPageLabelRange;
begin
  if Output.Used > 0 then
  begin
    Previous := Output.Ranges[Output.Used - 1];
    if (Value.Style = Previous.Style) and (Value.Prefix = Previous.Prefix) and
      (((Value.Style = '') and (Value.First = Previous.First)) or
      ((Value.Style <> '') and (Value.First - Previous.First = Value.StartPage - Previous.StartPage))) then Exit;
  end;
  Inc(Output.PrefixBytes, Length(Value.Prefix));
  if Output.PrefixBytes > MaxPrefixBytes then raise EPdf.Create('Page label prefixes exceed the total editing limit');
  if Output.Used = Length(Output.Ranges) then SetLength(Output.Ranges, Max(4, Output.Used * 2));
  Output.Ranges[Output.Used] := Value;
  Inc(Output.Used);
end;

procedure AppendPageLabels(var Output: TPageLabelOutput; const Ranges: TPageLabelRanges;
  const Selection: TIntArray);
var
  Index, LowIndex, HighIndex, Mid, Page: Integer;
  Value: TPageLabelRange;
begin
  Output.HasLabels := Output.HasLabels or (Length(Ranges) > 0);
  Index := -1;
  for Page in Selection do
  begin
    if ((Index >= 0) and (Page < Ranges[Index].StartPage)) or
      ((Index < High(Ranges)) and (Page >= Ranges[Index + 1].StartPage)) then
    begin
      LowIndex := 0;
      HighIndex := Length(Ranges);
      while LowIndex < HighIndex do
      begin
        Mid := LowIndex + (HighIndex - LowIndex) div 2;
        if Ranges[Mid].StartPage <= Page then LowIndex := Mid + 1 else HighIndex := Mid;
      end;
      Index := LowIndex - 1;
    end;
    if Index >= 0 then
    begin
      Value := Ranges[Index];
      if (Value.Style = '') and (Value.Prefix = '') then
      begin
        Value.Style := '/D';
        Value.First := Value.StartPage;
      end;
      if Value.Style <> '' then
        if Value.First <= Int64(High(LongWord)) - (Page - Value.StartPage) then
          Inc(Value.First, Page - Value.StartPage)
        else begin
          Value.Style := '/D';
          Value.Prefix := '';
          Value.First := Page;
        end;
    end
    else begin
      Value.Style := '/D';
      Value.Prefix := '';
      Value.First := Page;
    end;
    Inc(Output.Pages);
    Value.StartPage := Output.Pages;
    AddRange(Output, Value);
  end;
end;

procedure WritePageLabels(Q: TQPdf; const Output: TPageLabelOutput);
var
  Root, Nums, Spec: TQObj;
  I: Integer;
begin
  if not Output.HasLabels or (Output.Used = 0) then
  begin
    if Q.Has(Q.Root, '/PageLabels') then Q.Remove(Q.Root, '/PageLabels');
    Exit;
  end;
  Root := Q.NewDict;
  Nums := Q.NewArray;
  for I := 0 to Output.Used - 1 do
  begin
    Spec := Q.NewDict;
    with Output.Ranges[I] do
    begin
      if Style <> '' then Q.Put(Spec, '/S', Q.NewName(Style));
      if Prefix <> '' then Q.Put(Spec, '/P', Q.NewText(Prefix));
      if First <> 1 then Q.Put(Spec, '/St', Q.NewInt(First));
      Q.Add(Nums, Q.NewInt(StartPage - 1));
    end;
    Q.Add(Nums, Q.Indirect(Spec));
  end;
  Q.Put(Root, '/Nums', Nums);
  Q.Put(Q.Root, '/PageLabels', Q.Indirect(Root));
end;

procedure AdjustDeletedPageLabels(Q: TQPdf; const Ranges: TPageLabelRanges; const Kept: TIntArray);
var
  OutLabels: TPageLabelOutput;
  Value: TPageLabelRange;
  I, J: Integer;
begin
  if Length(Ranges) = 0 then Exit;
  OutLabels := Default(TPageLabelOutput);
  OutLabels.HasLabels := True;
  J := 0;
  for I := 0 to High(Ranges) do
  begin
    while (J < Length(Kept)) and (Kept[J] < Ranges[I].StartPage) do Inc(J);
    if (I < High(Ranges)) and ((J = Length(Kept)) or (Ranges[I + 1].StartPage <= Kept[J])) then Continue;
    Value := Ranges[I];
    Value.StartPage := J + 1;
    AddRange(OutLabels, Value);
  end;
  WritePageLabels(Q, OutLabels);
end;

function NewSection(StartPage: Integer; const Style, Prefix: string; First: Int64): TPageLabelRange;
var
  I: Integer;
begin
  if (First < 1) or (First > High(LongWord)) then raise EPdf.Create('The first page number is out of range');
  if Length(Prefix) > MaxLabelBytes then raise EPdf.Create('The page number prefix exceeds 1024 UTF-8 bytes');
  Result.StartPage := StartPage;
  Result.First := First;
  Result.Prefix := Prefix;
  for I := Low(NumberingStyles) to High(NumberingStyles) do
    if Style = NumberingStyles[I] then
    begin
      Result.Style := StyleNames[I];
      Exit;
    end;
  raise EPdf.Create('Choose a supported page numbering style');
end;

function SectionLabel(const Range: TPageLabelRange; Page: Integer): string;
const
  Ones: array[0..9] of string = ('','I','II','III','IV','V','VI','VII','VIII','IX');
  Tens: array[0..9] of string = ('','X','XX','XXX','XL','L','LX','LXX','LXXX','XC');
  Hundreds: array[0..9] of string = ('','C','CC','CCC','CD','D','DC','DCC','DCCC','CM');
var
  N, Copies: Int64;
  Numeral: string;
begin
  if Range.Style = '' then Exit(Range.Prefix);
  if Range.First > Int64(High(LongWord)) - (Page - Range.StartPage) then
    raise EPdf.Create('The page numbers exceed the supported integer range');
  N := Range.First + (Page - Range.StartPage);
  if (N < 1) or (N > High(LongWord)) then raise EPdf.Create('The page numbers exceed the supported integer range');
  if Range.Style = '/D' then Numeral := IntToStr(N)
  else if (Range.Style = '/A') or (Range.Style = '/a') then
  begin
    Copies := (N - 1) div 26 + 1;
    if Copies > MaxLabelBytes - Length(Range.Prefix) then raise EPdf.Create('An alphabetic page label exceeds 1024 UTF-8 bytes');
    Numeral := StringOfChar(Chr(Ord('A') + (N - 1) mod 26), Copies);
  end
  else begin
    Copies := N div 1000;
    if Copies > MaxLabelBytes - Length(Range.Prefix) then raise EPdf.Create('A Roman page label exceeds 1024 UTF-8 bytes');
    Numeral := StringOfChar('M', Copies) + Hundreds[N div 100 mod 10] + Tens[N div 10 mod 10] + Ones[N mod 10];
  end;
  if (Range.Style = '/r') or (Range.Style = '/a') then Numeral := LowerCase(Numeral);
  Result := Range.Prefix + Numeral;
  if Length(Result) > MaxLabelBytes then raise EPdf.Create('A page label exceeds 1024 UTF-8 bytes');
end;

procedure CheckSection(const Range: TPageLabelRange; LastPage: Integer);
const
  RomanDigitLength: array[0..9] of Integer = (0, 1, 2, 3, 2, 1, 2, 3, 4, 2);
var
  I: Integer;
  N, Last: Int64;
begin
  if LastPage < Range.StartPage then Exit;
  SectionLabel(Range, LastPage);
  if (Range.Style <> '/r') and (Range.Style <> '/R') then Exit;
  Last := Range.First + LastPage - Range.StartPage;
  if Length(Range.Prefix) + Last div 1000 + 12 <= MaxLabelBytes then Exit;
  // Any earlier complete thousand has a smaller longest numeral than the latest
  // complete thousand. Only that thousand and the final partial one can overflow.
  for I := Max(Range.StartPage, LastPage - Integer(Last mod 1000) - 1000) to LastPage - 1 do
  begin
    N := Range.First + I - Range.StartPage;
    if Length(Range.Prefix) + N div 1000 + RomanDigitLength[N div 100 mod 10] +
      RomanDigitLength[N div 10 mod 10] + RomanDigitLength[N mod 10] > MaxLabelBytes then
      raise EPdf.Create('A Roman page label exceeds 1024 UTF-8 bytes');
  end;
end;

function NumberingPreview(FromPage, ToPage: Integer; const Style, Prefix: string; StartNumber: Int64): string;
var
  Range: TPageLabelRange;
begin
  if (FromPage < 1) or (ToPage < FromPage) then raise EPdf.Create('The first page must precede or equal the last page');
  Range := NewSection(FromPage, Style, Prefix, StartNumber);
  CheckSection(Range, ToPage);
  Result := SectionLabel(Range, FromPage);
  if FromPage < ToPage then Result := Result + ', ' + SectionLabel(Range, FromPage + 1);
  if FromPage + 1 < ToPage then Result := Result + UTF8String(' … ') + SectionLabel(Range, ToPage);
end;

function NumberPagesPdf(Doc: TPdfDocument; FromPage, ToPage: Integer;
  const Style, Prefix: string; StartNumber: Int64): TBytes;
var
  Q: TQPdf;
  Old: TPageLabelRanges;
  Output: TPageLabelOutput;
  Updated, Following, Physical: TPageLabelRange;
  I, LastPage: Integer;
begin
  Doc.Require(pcAssemble);
  if (FromPage < 1) or (ToPage < FromPage) or (ToPage > Doc.PageCount) then
    raise EPdf.Create('Choose a page range within the document');
  Updated := NewSection(FromPage, Style, Prefix, StartNumber);
  Physical := NewSection(1, 'decimal', '', 1);
  Q := Doc.OpenObjects;
  try
    Old := ReadPageLabelRanges(Q);
    Output := Default(TPageLabelOutput);
    Output.HasLabels := True;
    Following := Physical;
    if (FromPage > 1) and ((Length(Old) = 0) or (Old[0].StartPage > 1)) then AddRange(Output, Physical);
    for I := 0 to High(Old) do
    begin
      if Old[I].StartPage > ToPage + 1 then Break;
      if Old[I].StartPage < FromPage then AddRange(Output, Old[I]);
      Following := Old[I];
    end;
    AddRange(Output, Updated);
    if ToPage < Doc.PageCount then
    begin
      if Following.Style <> '' then
      begin
        if Following.First > Int64(High(LongWord)) - (ToPage + 1 - Following.StartPage) then
          raise EPdf.Create('The following page number exceeds the supported integer range');
        Inc(Following.First, ToPage + 1 - Following.StartPage);
      end;
      Following.StartPage := ToPage + 1;
      AddRange(Output, Following);
      for I := 0 to High(Old) do
        if Old[I].StartPage > ToPage + 1 then AddRange(Output, Old[I]);
    end;
    for I := 0 to Output.Used - 1 do
    begin
      LastPage := Doc.PageCount;
      if I + 1 < Output.Used then LastPage := Min(LastPage, Output.Ranges[I + 1].StartPage - 1);
      CheckSection(Output.Ranges[I], LastPage);
    end;
    if (Output.Used = 1) and (Output.Ranges[0].Style = '/D') and (Output.Ranges[0].Prefix = '') and
      (Output.Ranges[0].First = 1) then Output.HasLabels := False;
    if not Output.HasLabels and not Q.Has(Q.Root, '/PageLabels') then Exit(Doc.Bytes);
    WritePageLabels(Q, Output);
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

end.
