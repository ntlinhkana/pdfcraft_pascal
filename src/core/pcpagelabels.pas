unit pcpagelabels;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase, pcqpdf, pcqpdfapi;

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

implementation

uses Math, FGL;

const
  MaxRangeWork = 400000;
  MaxPrefixBytes = 4 * 1024 * 1024;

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

end.
