unit pcpages;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, pcbase, pcdocument, pcqpdf, pcqpdfapi;

type
  TPdfDocuments = array of TPdfDocument;

function ReorderPdf(Doc: TPdfDocument; const Order: TIntArray; FullOutput: Boolean = False): TBytes;
function InsertBlankPdf(Doc: TPdfDocument; BeforePage: Integer; Width, Height: Double): TBytes;
function InsertPdf(Doc, Source: TPdfDocument; BeforePage: Integer; const Selection: TIntArray;
  const SourceTitle: string = ''): TBytes;
function ReplacePagesPdf(Doc, Source: TPdfDocument; const Targets, Sources: TIntArray): TBytes;
function CombinePdf(const Docs: TPdfDocuments; const Titles: TStringArray): TBytes;
function ExtractPdf(Doc: TPdfDocument; const Selection: TIntArray): TBytes;
function BlankPdf(Width, Height: Double): TBytes;
procedure AddBlank(Q: TQPdf; BeforePage: Integer; Width, Height: Double);
function SlicePages(FirstPage, LastPage: Integer): TIntArray;
function MovedOrder(Count: Integer; const Selection: TIntArray; Direction: Integer): TIntArray;
function MoveSelectedOrder(Count: Integer; const Selection: TIntArray; Position: Integer): TIntArray;
function ReverseSelectedOrder(Count: Integer; const Selection: TIntArray): TIntArray;
function NameTree(Q: TQPdf; const Kind: string): TStringList;
procedure WriteNameTree(Q: TQPdf; const Kind: string; Tree: TStringList);
function OutlineRoot(Dest: TQPdf): TQObj;
procedure AppendOutline(Dest: TQPdf; Parent, Item: TQObj);
function PageDestination(Q: TQPdf; Page: TQObj): TQObj;
function OpeningDestination(Q: TQPdf): TQObj;
function PhysicalDestinationPage(Q: TQPdf; Destination: TQObj): Integer;

implementation

uses FGL, Math, pcpagelabels;

type
  TObjectMap = specialize TFPGMap<Int64, TQObj>;
  TFieldNames = specialize TFPGMap<string, Integer>;

function RefId(Pdf: TQPdf; Obj: TQObj): Int64;
begin
  Result := (Int64(Pdf.ObjId(Obj)) shl 32) or LongWord(Pdf.ObjGen(Obj));
end;

function PageMap(Pdf: TQPdf): TObjectMap;
var
  I: Integer;
  Page: TQObj;
begin
  Result := TObjectMap.Create;
  try
    Result.Sorted := True;
    for I := 1 to Pdf.PageCount do
    begin
      Page := Pdf.Page(I);
      Result.Add(RefId(Pdf, Page), Page);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function SlicePages(FirstPage, LastPage: Integer): TIntArray;
var
  I: Integer;
begin
  Result := nil;
  if (FirstPage < 1) or (LastPage < FirstPage) or (LastPage > MaxPages) then
    raise EPdf.Create('Invalid page slice');
  SetLength(Result, LastPage - FirstPage + 1);
  for I := 0 to High(Result) do Result[I] := FirstPage + I;
end;

procedure ValidateSelection(const Selection: TIntArray; Count: Integer);
var
  Seen: array of Boolean;
  P: Integer;
begin
  if (Length(Selection) < 1) or (Length(Selection) > Count) then
    raise EPdf.Create('Select at least one page');
  SetLength(Seen, Count + 1);
  for P in Selection do
  begin
    if (P < 1) or (P > Count) then raise EPdf.Create('Page number is out of range');
    if Seen[P] then raise EPdf.Create('A page can appear only once in a selection');
    Seen[P] := True;
  end;
end;

procedure CollectNames(Q: TQPdf; Node: TQObj; Names: TStringList; Depth: Integer);
var
  Arr, K: TQObj;
  I: Integer;
begin
  if not Q.IsDict(Node) then Exit;
  if Depth > 64 then raise EPdf.Create('PDF name tree exceeds the nesting limit');
  Arr := Q.Key(Node, '/Names');
  I := 0;
  while I + 1 < Q.Count(Arr) do
  begin
    if Names.Count >= 30000 then raise EPdf.Create('PDF name tree exceeds the entry limit');
    K := Q.Item(Arr, I);
    if Q.IsString(K) then Names.AddObject(Q.TextValue(K), TObject(PtrUInt(Q.Item(Arr, I + 1))));
    Inc(I, 2);
  end;
  Arr := Q.Key(Node, '/Kids');
  for I := 0 to Q.Count(Arr) - 1 do CollectNames(Q, Q.Item(Arr, I), Names, Depth + 1);
end;

function NameTree(Q: TQPdf; const Kind: string): TStringList;
var
  Root, Old: TQObj;
  Key: string;
begin
  Result := TStringList.Create;
  try
    Result.CaseSensitive := True;
    Result.Sorted := True;
    Result.Duplicates := dupIgnore;
    Root := Q.Root;
    CollectNames(Q, Q.Key(Q.Key(Root, '/Names'), Kind), Result, 0);
    if Kind = '/Dests' then
    begin
      Old := Q.Key(Root, '/Dests');
      for Key in Q.Keys(Old) do Result.AddObject(Copy(Key, 2, MaxInt),
        TObject(PtrUInt(Q.Key(Old, Key))));
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure WriteNameTree(Q: TQPdf; const Kind: string; Tree: TStringList);
var
  Names, Leaf, Entries: TQObj;
  I: Integer;
begin
  Names := Q.Key(Q.Root, '/Names');
  if not Q.IsDict(Names) then
  begin
    Names := Q.NewDict;
    Q.Put(Q.Root, '/Names', Names);
  end;
  if Kind = '/Dests' then Q.Remove(Q.Root, '/Dests');
  if Tree.Count = 0 then
  begin
    Q.Remove(Names, Kind);
    Exit;
  end;
  Leaf := Q.NewDict;
  Entries := Q.NewArray;
  Q.Put(Leaf, '/Names', Entries);
  for I := 0 to Tree.Count - 1 do
  begin
    Q.Add(Entries, Q.NewText(Tree[I]));
    Q.Add(Entries, TQObj(PtrUInt(Tree.Objects[I])));
  end;
  Q.Put(Names, Kind, Q.Indirect(Leaf));
end;

function ExplicitDestination(Q: TQPdf; Value: TQObj; Names: TStringList): TQObj;
var
  Index, Depth: Integer;
  OwnedNames: TStringList;
begin
  Result := 0;
  OwnedNames := nil;
  try
    for Depth := 0 to 32 do
    begin
      if Q.IsArray(Value) then Exit(Value);
      if Q.IsDict(Value) then Value := Q.Key(Value, '/D')
      else if Q.IsName(Value) or Q.IsString(Value) then
      begin
        if Names = nil then
        begin
          OwnedNames := NameTree(Q, '/Dests');
          Names := OwnedNames;
        end;
        Index := Names.IndexOf(Q.TextValue(Value));
        if Index < 0 then Exit;
        Value := TQObj(PtrUInt(Names.Objects[Index]));
      end
      else Exit;
    end;
  finally
    OwnedNames.Free;
  end;
end;

function OpeningDestination(Q: TQPdf): TQObj;
var
  Action: TQObj;
begin
  Action := Q.Key(Q.Root, '/OpenAction');
  if Q.IsDict(Action) and (Q.NameValue(Q.Key(Action, '/S')) <> '/GoTo') then Exit(0);
  Result := ExplicitDestination(Q, Action, nil);
end;

function PhysicalDestinationPage(Q: TQPdf; Destination: TQObj): Integer;
var
  Target: TQObj;
  I: Integer;
begin
  Result := 0;
  Target := Q.Item(Destination, 0);
  if Q.ObjId(Target) <= 0 then Exit;
  for I := 1 to Q.PageCount do
    if Q.SameObject(Q.Page(I), Target) then Exit(I);
end;

function MapDest(Dest, Src: TQPdf; Old: TQObj; Pages: TObjectMap;
  Names: TStringList): TQObj;
var
  PageIndex, I: Integer;
  NewPage, Value: TQObj;
begin
  Result := 0;
  Old := ExplicitDestination(Src, Old, Names);
  if Src.Count(Old) < 2 then Exit;
  PageIndex := Pages.IndexOf(RefId(Src, Src.Item(Old, 0)));
  if PageIndex < 0 then Exit;
  NewPage := Pages.Data[PageIndex];
  Result := Dest.NewArray;
  Dest.Add(Result, NewPage);
  for I := 1 to Src.Count(Old) - 1 do
  begin
    Value := Src.Item(Old, I);
    if Src = Dest then
      Dest.Add(Result, Value)
    else if Src.IsName(Value) then
      Dest.Add(Result, Dest.NewName(Src.NameValue(Value)))
    else if Src.IsNumber(Value) then
      Dest.Add(Result, Dest.NewNumber(Src.NumberValue(Value)))
    else
      Dest.Add(Result, qpdf_oh_new_null(Dest.Handle));
  end;
end;

procedure FixLink(Dest, Src: TQPdf; NewLink, OldLink: TQObj; Map: TObjectMap;
  Names: TStringList);
var
  OldAction, Target, NewAction: TQObj;
begin
  OldAction := Src.Key(OldLink, '/A');
  if Src.NameValue(Src.Key(OldAction, '/S')) = '/GoTo' then
  begin
    Target := MapDest(Dest, Src, Src.Key(OldAction, '/D'), Map, Names);
    if Target = 0 then Dest.Remove(NewLink, '/A')
    else
    begin
      NewAction := Dest.Key(NewLink, '/A');
      if not Dest.IsDict(NewAction) then
      begin
        NewAction := Dest.NewDict;
        Dest.Put(NewLink, '/A', NewAction);
      end;
      Dest.Put(NewAction, '/S', Dest.NewName('/GoTo'));
      Dest.Put(NewAction, '/D', Target);
    end;
  end
  else if Src.Has(OldLink, '/Dest') then
  begin
    Target := MapDest(Dest, Src, Src.Key(OldLink, '/Dest'), Map, Names);
    if Target = 0 then Dest.Remove(NewLink, '/Dest')
    else Dest.Put(NewLink, '/Dest', Target);
  end;
end;

procedure FixAnnoLinks(Dest, Src: TQPdf; OldPage, NewPage: TQObj;
  Map: TObjectMap; Names: TStringList);
var
  OldList, NewList, OldAnn, NewAnn: TQObj;
  I: Integer;
begin
  OldList := Src.Key(OldPage, '/Annots');
  NewList := Dest.Key(NewPage, '/Annots');
  if Src.Count(OldList) <> Dest.Count(NewList) then
    raise EPdf.Create('A copied page changed its annotation count');
  for I := 0 to Src.Count(OldList) - 1 do
  begin
    OldAnn := Src.Item(OldList, I);
    NewAnn := Dest.Item(NewList, I);
    if not Dest.IsDict(NewAnn) then Continue;
    if Src.NameValue(Src.Key(OldAnn, '/Subtype')) = '/Link' then
      FixLink(Dest, Src, NewAnn, OldAnn, Map, Names);
    if (Src <> Dest) and (Src.Has(OldAnn, '/P') or
      (Src.NameValue(Src.Key(OldAnn, '/Subtype')) = '/Widget')) then
      Dest.Put(NewAnn, '/P', NewPage);
  end;
end;

procedure AddUnique(Tree: TStringList; const Name: string; Value: TQObj);
var
  K: string;
  N: Integer;
begin
  K := Name;
  N := 1;
  while Tree.IndexOf(K) >= 0 do
  begin
    Inc(N);
    K := Name + ' (' + IntToStr(N) + ')';
  end;
  Tree.AddObject(K, TObject(PtrUInt(Value)));
end;

procedure ImportDestinations(Dest, Src: TQPdf; Map: TObjectMap;
  Names, Output: TStringList);
var
  I: Integer;
  Target: TQObj;
begin
  for I := 0 to Names.Count - 1 do
  begin
    Target := MapDest(Dest, Src, TQObj(PtrUInt(Names.Objects[I])), Map, Names);
    if Target <> 0 then AddUnique(Output, Names[I], Target);
  end;
end;

function OutlineRoot(Dest: TQPdf): TQObj;
begin
  Result := Dest.Indirect(Dest.NewDict);
  Dest.Put(Result, '/Type', Dest.NewName('/Outlines'));
end;

procedure AppendOutline(Dest: TQPdf; Parent, Item: TQObj);
var
  Previous: TQObj;
begin
  Previous := Dest.Key(Parent, '/Last');
  Dest.Put(Item, '/Parent', Parent);
  if Dest.IsNull(Previous) then Dest.Put(Parent, '/First', Item)
  else
  begin
    Dest.Put(Item, '/Prev', Previous);
    Dest.Put(Previous, '/Next', Item);
  end;
  Dest.Put(Parent, '/Last', Item);
end;

function ImportOutline(Dest, Src: TQPdf; Parent, Old: TQObj; Map: TObjectMap;
  Names: TStringList; Depth: Integer; var Budget: Integer): Integer;
var
  Child, V, A, NewAction: TQObj;
  Descendants: Integer;
begin
  if Depth > 64 then raise EPdf.Create('Bookmark tree exceeds the nesting limit');
  Result := 0;
  while Src.IsDict(Old) do
  begin
    Dec(Budget);
    if Budget < 0 then raise EPdf.Create('Bookmark tree exceeds the entry limit');
    Child := Dest.Indirect(Dest.NewDict);
    Dest.Put(Child, '/Title', Dest.NewText(Src.TextValue(Src.Key(Old, '/Title'))));
    V := Src.Key(Old, '/F');
    if Src.IsNumber(V) then Dest.Put(Child, '/F', Dest.NewInt(Src.IntegerValue(V)));
    V := Src.Key(Old, '/C');
    if Src.IsArray(V) then Dest.Put(Child, '/C', Dest.Foreign(Src, V));
    A := Src.Key(Old, '/A');
    if Src.IsDict(A) then
    begin
      if Src.NameValue(Src.Key(A, '/S')) <> '/GoTo' then
      begin
        NewAction := Dest.Foreign(Src, A);
        Dest.Put(Child, '/A', NewAction);
      end;
    end;
    FixLink(Dest, Src, Child, Old, Map, Names);
    Descendants := ImportOutline(Dest, Src, Child, Src.Key(Old, '/First'), Map,
      Names, Depth + 1, Budget);
    if Descendants <> 0 then
    begin
      if Src.IntegerValue(Src.Key(Old, '/Count')) < 0 then
        Dest.Put(Child, '/Count', Dest.NewInt(-Descendants))
      else
        Dest.Put(Child, '/Count', Dest.NewInt(Descendants));
    end;
    if Dest.Has(Child, '/A') or Dest.Has(Child, '/Dest') or (Descendants > 0) or
      (not Src.Has(Old, '/A') and not Src.Has(Old, '/Dest')) then
    begin
      AppendOutline(Dest, Parent, Child);
      Inc(Result);
      if Src.IntegerValue(Src.Key(Old, '/Count')) > 0 then Inc(Result, Descendants);
    end;
    Old := Src.Key(Old, '/Next');
  end;
end;

function PageDestination(Q: TQPdf; Page: TQObj): TQObj;
begin
  Result := Q.NewArray;
  Q.Add(Result, Page);
  Q.Add(Result, Q.NewName('/Fit'));
end;

procedure AdjustPageTree(Q: TQPdf; const Order: TIntArray);
var
  I: Integer;
  Pages, Kids, Item: TQObj;
begin
  Q.Check('Resolve inherited page properties', qpdf_push_inherited_attributes_to_page(Q.Handle));
  Pages := Q.Key(Q.Root, '/Pages');
  Kids := Q.NewArray;
  for I in Order do
  begin
    Item := Q.Page(I);
    Q.Put(Item, '/Parent', Pages);
    Q.Add(Kids, Item);
  end;
  Q.Put(Pages, '/Kids', Kids);
  Q.Put(Pages, '/Count', Q.NewInt(Length(Order)));
  Q.Check('Update page order', qpdf_update_all_pages_cache(Q.Handle));
end;

procedure PruneFields(Q: TQPdf);
var
  Kept: TObjectMap;
  Form, Annots, A, Fields, NewFields, CalcOrder, NewOrder: TQObj;
  I, J, Budget: Integer;

  function KeepField(Field: TQObj; Depth: Integer): Boolean;
  var
    Kids, NewKids, Item: TQObj;
    P: Integer;
  begin
    if Depth > 64 then raise EPdf.Create('Form field tree exceeds the nesting limit');
    Dec(Budget);
    if Budget < 0 then raise EPdf.Create('Form field tree exceeds the item limit');
    if Q.NameValue(Q.Key(Field, '/Subtype')) = '/Widget' then
      Exit(Kept.IndexOf(RefId(Q, Field)) >= 0);
    Kids := Q.Key(Field, '/Kids');
    Result := True;
    if Q.Count(Kids) > 0 then
    begin
      NewKids := Q.NewArray;
      for P := 0 to Q.Count(Kids) - 1 do
      begin
        Item := Q.Item(Kids, P);
        if KeepField(Item, Depth + 1) then Q.Add(NewKids, Item);
      end;
      Result := Q.Count(NewKids) > 0;
      if Q.Count(NewKids) <> Q.Count(Kids) then Q.Put(Field, '/Kids', NewKids);
    end;
    if Result and (Q.Count(CalcOrder) > 0) and (Q.ObjId(Field) > 0) then
      Kept.Add(RefId(Q, Field), Field);
  end;

begin
  Form := Q.Key(Q.Root, '/AcroForm');
  if not Q.IsDict(Form) then Exit;
  if Q.Has(Form, '/XFA') then
    raise EPdf.Create('Changing the page set of an XFA form would lose its dynamic layout');
  CalcOrder := Q.Key(Form, '/CO');
  Kept := TObjectMap.Create;
  try
    Kept.Sorted := True;
    Kept.Duplicates := dupIgnore;
    for I := 1 to Q.PageCount do
    begin
      Annots := Q.Key(Q.Page(I), '/Annots');
      for J := 0 to Q.Count(Annots) - 1 do
      begin
        A := Q.Item(Annots, J);
        if Q.NameValue(Q.Key(A, '/Subtype')) = '/Widget' then Kept.Add(RefId(Q, A), A);
      end;
    end;
    Fields := Q.Key(Form, '/Fields');
    NewFields := Q.NewArray;
    Budget := 50000;
    for I := 0 to Q.Count(Fields) - 1 do
    begin
      A := Q.Item(Fields, I);
      if KeepField(A, 0) then Q.Add(NewFields, A);
    end;
    if Q.Count(NewFields) <> Q.Count(Fields) then Q.Put(Form, '/Fields', NewFields);
    if Q.Count(CalcOrder) > 0 then
    begin
      NewOrder := Q.NewArray;
      for I := 0 to Q.Count(CalcOrder) - 1 do
      begin
        A := Q.Item(CalcOrder, I);
        if Kept.IndexOf(RefId(Q, A)) >= 0 then Q.Add(NewOrder, A);
      end;
      if Q.Count(NewOrder) = 0 then Q.Remove(Form, '/CO')
      else if Q.Count(NewOrder) <> Q.Count(CalcOrder) then Q.Put(Form, '/CO', NewOrder);
    end;
  finally
    Kept.Free;
  end;
end;

function ReorderPdf(Doc: TPdfDocument; const Order: TIntArray; FullOutput: Boolean): TBytes;
var
  Q: TQPdf;
  Pages: TObjectMap;
  Names, OutNames: TStringList;
  Ranges: TPageLabelRanges;
  Labels: TPageLabelOutput;
  Outlines, OldOutlines, Page: TQObj;
  I, Budget, Visible, OpenPage: Integer;
  Identity: Boolean;
begin
  Doc.Require(pcAssemble);
  ValidateSelection(Order, Doc.PageCount);
  Identity := Length(Order) = Doc.PageCount;
  for I := 0 to High(Order) do
    if Order[I] <> I + 1 then Identity := False;
  if Identity then Exit(Doc.Bytes);
  Q := Doc.OpenObjects;
  try
    if FullOutput or (Length(Order) <> Doc.PageCount) then Ranges := ReadPageLabelRanges(Q);
    if Length(Order) <> Doc.PageCount then
    begin
      OpenPage := PhysicalDestinationPage(Q, OpeningDestination(Q));
      if OpenPage > 0 then
      begin
        for I in Order do
          if I = OpenPage then
          begin
            OpenPage := 0;
            Break;
          end;
        if OpenPage > 0 then Q.Remove(Q.Root, '/OpenAction');
      end;
    end;
    AdjustPageTree(Q, Order);
    if FullOutput then
    begin
      Labels := Default(TPageLabelOutput);
      AppendPageLabels(Labels, Ranges, Order);
      WritePageLabels(Q, Labels);
    end
    else if Length(Order) <> Doc.PageCount then AdjustDeletedPageLabels(Q, Ranges, Order);
    if Length(Order) <> Doc.PageCount then
    begin
      Pages := PageMap(Q);
      Names := nil;
      OutNames := nil;
      try
        Names := NameTree(Q, '/Dests');
        OutNames := TStringList.Create;
        OutNames.Sorted := True;
        OutNames.CaseSensitive := True;
        for I := 1 to Q.PageCount do
        begin
          Page := Q.Page(I);
          FixAnnoLinks(Q, Q, Page, Page, Pages, Names);
        end;
        ImportDestinations(Q, Q, Pages, Names, OutNames);
        if Names.Count > 0 then WriteNameTree(Q, '/Dests', OutNames);
        OldOutlines := Q.Key(Q.Root, '/Outlines');
        if Q.IsDict(OldOutlines) then
        begin
          Outlines := OutlineRoot(Q);
          Budget := 30000;
          Visible := ImportOutline(Q, Q, Outlines, Q.Key(OldOutlines, '/First'), Pages,
            Names, 0, Budget);
          Q.Put(Outlines, '/Count', Q.NewInt(Visible));
          Q.Put(Q.Root, '/Outlines', Outlines);
        end;
        PruneFields(Q);
      finally
        OutNames.Free;
        Names.Free;
        Pages.Free;
      end;
    end;
    if FullOutput then Result := Q.Rewrite else Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

procedure AddBlank(Q: TQPdf; BeforePage: Integer; Width, Height: Double);
var
  NewPage, Size: TQObj;
begin
  if IsNan(Width) or IsNan(Height) or (Width < 1) or (Height < 1) or
    (Width > 14400) or (Height > 14400) then raise EPdf.Create('Invalid blank page dimensions');
  NewPage := Q.Indirect(Q.NewDict);
  Q.Put(NewPage, '/Type', Q.NewName('/Page'));
  Q.Put(NewPage, '/Resources', Q.NewDict);
  Size := Q.NewArray;
  Q.Add(Size, Q.NewInt(0));
  Q.Add(Size, Q.NewInt(0));
  Q.Add(Size, Q.NewNumber(Width));
  Q.Add(Size, Q.NewNumber(Height));
  Q.Put(NewPage, '/MediaBox', Size);
  Q.AddPage(Q, NewPage, BeforePage);
end;

function BlankPdf(Width, Height: Double): TBytes;
var
  Q: TQPdf;
begin
  Q := TQPdf.Create;
  try
    AddBlank(Q, 1, Width, Height);
    Result := Q.Rewrite;
  finally
    Q.Free;
  end;
end;

function InsertBlankPdf(Doc: TPdfDocument; BeforePage: Integer; Width, Height: Double): TBytes;
var
  Q: TQPdf;
  Labels: TQObj;
begin
  Doc.Require(pcAssemble);
  if (BeforePage < 1) or (BeforePage > Doc.PageCount + 1) or (Doc.PageCount >= MaxPages) then
    raise EPdf.Create('Insertion position is out of range');
  Q := Doc.OpenObjects;
  try
    Labels := DetachPageLabels(Q);
    AddBlank(Q, BeforePage, Width, Height);
    if Labels <> 0 then Q.Put(Q.Root, '/PageLabels', Labels);
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function EnsureArray(Q: TQPdf; Obj: TQObj; const Key: string): TQObj;
begin
  Result := Q.Key(Obj, Key);
  if Q.IsArray(Result) then Exit;
  Result := Q.NewArray;
  Q.Put(Obj, Key, Result);
end;

procedure MergeResources(Dest, Src: TQPdf; ToDict, FromDict: TQObj);
var
  Group, Key: string;
  FromGroup, ToGroup: TQObj;
begin
  for Group in Src.Keys(FromDict) do
  begin
    FromGroup := Src.Key(FromDict, Group);
    if not Src.IsDict(FromGroup) then Continue;
    ToGroup := Dest.Key(ToDict, Group);
    if not Dest.IsDict(ToGroup) then
      Dest.Put(ToDict, Group, Dest.Foreign(Src, FromGroup))
    else
      for Key in Src.Keys(FromGroup) do
        if not Dest.Has(ToGroup, Key) then
          Dest.Put(ToGroup, Key, Dest.Foreign(Src, Src.Key(FromGroup, Key)));
  end;
end;

procedure CollectFieldRoots(Q: TQPdf; Roots: TFPList; SkipStart, SkipCount: Integer);
var
  Seen: TObjectMap;
  Fields, Annots, Widget, Field, Parent: TQObj;
  Page, I, Depth: Integer;

  procedure AddRoot(Root: TQObj);
  var
    Id: Int64;
  begin
    if not Q.IsDict(Root) then Exit;
    Id := RefId(Q, Root);
    if Id <> 0 then
    begin
      if Seen.IndexOf(Id) >= 0 then Exit;
      Seen.Add(Id, Root);
    end;
    Roots.Add(Pointer(PtrUInt(Root)));
  end;

begin
  Seen := TObjectMap.Create;
  try
    Seen.Sorted := True;
    Fields := Q.Key(Q.Key(Q.Root, '/AcroForm'), '/Fields');
    for I := 0 to Q.Count(Fields) - 1 do AddRoot(Q.Item(Fields, I));
    // Some writers omit widget roots from AcroForm. Discover their field
    // identity from existing pages, excluding pages this import just grafted.
    for Page := 1 to Q.PageCount do
    begin
      if (Page >= SkipStart) and (Page - SkipStart < SkipCount) then Continue;
      Annots := Q.Key(Q.Page(Page), '/Annots');
      for I := 0 to Q.Count(Annots) - 1 do
      begin
        Widget := Q.Item(Annots, I);
        if Q.NameValue(Q.Key(Widget, '/Subtype')) <> '/Widget' then Continue;
        Field := Widget;
        for Depth := 0 to 64 do
        begin
          Parent := Q.Key(Field, '/Parent');
          if not Q.IsDict(Parent) then Break;
          if Depth = 64 then raise EPdf.Create('Form field tree exceeds the nesting limit');
          Field := Parent;
        end;
        AddRoot(Field);
      end;
    end;
  finally
    Seen.Free;
  end;
end;

procedure RegisterImportedFieldNames(Dest: TQPdf; Taken: TFieldNames; Existing, Incoming: TFPList);
var
  Reserved: TFieldNames;
  Seen: TObjectMap;
  Budget: Integer;

  procedure Walk(Field: TQObj; const Prefix: string; Depth: Integer; Names: TFieldNames; Rename: Boolean);
  var
    Kids: TQObj;
    Id: Int64;
    Name, Qualified, Candidate, NewName: string;
    I, N: Integer;
  begin
    if not Dest.IsDict(Field) then Exit;
    if Depth > 64 then raise EPdf.Create('Form field tree exceeds the nesting limit');
    Id := RefId(Dest, Field);
    if Id <> 0 then
    begin
      if Seen.IndexOf(Id) >= 0 then Exit;
      Seen.Add(Id, Field);
    end;
    Dec(Budget);
    if Budget < 0 then raise EPdf.Create('Form field tree exceeds the item limit');
    Name := Dest.TextValue(Dest.Key(Field, '/T'));
    Qualified := Prefix;
    if Name <> '' then
    begin
      Qualified := Prefix + Name;
      I := Names.IndexOf(Qualified);
      if Rename and (I >= 0) then
      begin
        N := Names.Data[I];
        repeat
          NewName := Name + '-' + IntToStr(N);
          Inc(N);
          Candidate := Prefix + NewName;
        until (Names.IndexOf(Candidate) < 0) and (Reserved.IndexOf(Candidate) < 0);
        Names.Data[I] := N;
        Dest.Put(Field, '/T', Dest.NewText(NewName));
        Qualified := Candidate;
        I := -1;
      end;
      if I < 0 then Names.Add(Qualified, 1);
      Qualified := Qualified + '.';
    end;
    Kids := Dest.Key(Field, '/Kids');
    for I := 0 to Dest.Count(Kids) - 1 do Walk(Dest.Item(Kids, I), Qualified, Depth + 1, Names, Rename);
  end;

  procedure Scan(Roots: TFPList; Names: TFieldNames; Rename: Boolean);
  var
    I: Integer;
  begin
    Seen.Clear;
    Budget := 50000;
    for I := 0 to Roots.Count - 1 do Walk(TQObj(PtrUInt(Roots[I])), '', 0, Names, Rename);
  end;

begin
  Reserved := TFieldNames.Create;
  Seen := TObjectMap.Create;
  try
    Reserved.Sorted := True;
    Seen.Sorted := True;
    if Existing <> nil then Scan(Existing, Taken, False);
    Scan(Incoming, Reserved, False);
    Scan(Incoming, Taken, True);
  finally
    Seen.Free;
    Reserved.Free;
  end;
end;

procedure AppendForeignArray(Dest, Src: TQPdf; DestArr, SrcArr: TQObj);
var
  I: Integer;
begin
  for I := 0 to Src.Count(SrcArr) - 1 do
    Dest.Add(DestArr, Dest.Foreign(Src, Src.Item(SrcArr, I)));
end;

procedure ImportForms(Dest, Src: TQPdf; BeforePage, PageCount: Integer; KnownNames: TFieldNames);
var
  SourceForm, DestForm, Fields, F, R, DR, Order: TQObj;
  Existing, Incoming: TFPList;
  I: Integer;
begin
  SourceForm := Src.Key(Src.Root, '/AcroForm');
  if Src.Has(SourceForm, '/XFA') then
    raise EPdf.Create('Merging an XFA form would lose its dynamic layout');
  Incoming := TFPList.Create;
  Existing := nil;
  try
    CollectFieldRoots(Src, Incoming, 0, 0);
    if Incoming.Count = 0 then Exit;
    if (Src <> Dest) and (KnownNames = nil) then
    begin
      Existing := TFPList.Create;
      CollectFieldRoots(Dest, Existing, BeforePage, PageCount);
    end;
    DestForm := Dest.Key(Dest.Root, '/AcroForm');
    if not Dest.IsDict(DestForm) then
    begin
      if Src.IsDict(SourceForm) then DestForm := Dest.Foreign(Src, SourceForm)
      else DestForm := Dest.NewDict;
      Dest.Put(Dest.Root, '/AcroForm', DestForm);
      Dest.Put(DestForm, '/Fields', Dest.NewArray);
    end
    else if Dest <> Src then
    begin
      Order := Src.Key(SourceForm, '/CO');
      if Src.Count(Order) > 0 then
        AppendForeignArray(Dest, Src, EnsureArray(Dest, DestForm, '/CO'), Order);
    end;
    if Dest.Has(DestForm, '/XFA') then
      raise EPdf.Create('Merging into an XFA form would lose its dynamic layout');
    if Dest = Src then Dest.Put(DestForm, '/Fields', Dest.NewArray);
    Fields := EnsureArray(Dest, DestForm, '/Fields');
    R := Src.Key(SourceForm, '/DR');
    if (Dest <> Src) and Src.IsDict(R) then
    begin
      DR := Dest.Key(DestForm, '/DR');
      if not Dest.IsDict(DR) then Dest.Put(DestForm, '/DR', Dest.Foreign(Src, R))
      else MergeResources(Dest, Src, DR, R);
    end;
    for I := 0 to Incoming.Count - 1 do
    begin
      F := Dest.Foreign(Src, TQObj(PtrUInt(Incoming[I])));
      Incoming[I] := Pointer(PtrUInt(F));
      if (Dest <> Src) and Src.Has(SourceForm, '/DA') and not Dest.Has(F, '/DA') then
        Dest.Put(F, '/DA', Dest.Foreign(Src, Src.Key(SourceForm, '/DA')));
      Dest.Add(Fields, F);
    end;
    if KnownNames <> nil then RegisterImportedFieldNames(Dest, KnownNames, Existing, Incoming)
    else begin
      KnownNames := TFieldNames.Create;
      try
        KnownNames.Sorted := True;
        RegisterImportedFieldNames(Dest, KnownNames, Existing, Incoming);
      finally
        KnownNames.Free;
      end;
    end;
  finally
    Existing.Free;
    Incoming.Free;
  end;
end;

function InRefs(Q: TQPdf; Arr, Obj: TQObj): Boolean;
var
  I: Integer;
begin
  for I := 0 to Q.Count(Arr) - 1 do
    if Q.SameObject(Q.Item(Arr, I), Obj) then Exit(True);
  Result := False;
end;

procedure ImportLayers(Dest, Src: TQPdf);
const
  ConfigurationKeys: array[0..3] of string = ('/Order', '/RBGroups', '/AS', '/Locked');
var
  SourceProps, SourceD, SourceLayers, SourceOn, SourceOff, Props, Config,
    Layers, OnList, OffList, Layer, Imported: TQObj;
  I: Integer;
  Visible: Boolean;
  Key: string;
begin
  SourceProps := Src.Key(Src.Root, '/OCProperties');
  if not Src.IsDict(SourceProps) then Exit;
  Props := Dest.Key(Dest.Root, '/OCProperties');
  if not Dest.IsDict(Props) then
  begin
    Dest.Put(Dest.Root, '/OCProperties', Dest.Foreign(Src, SourceProps));
    Exit;
  end;
  Config := Dest.Key(Props, '/D');
  if not Dest.IsDict(Config) then
  begin
    Config := Dest.NewDict;
    Dest.Put(Props, '/D', Config);
  end;
  SourceD := Src.Key(SourceProps, '/D');
  SourceLayers := Src.Key(SourceProps, '/OCGs');
  SourceOn := Src.Key(SourceD, '/ON');
  SourceOff := Src.Key(SourceD, '/OFF');
  Layers := EnsureArray(Dest, Props, '/OCGs');
  OnList := EnsureArray(Dest, Config, '/ON');
  OffList := EnsureArray(Dest, Config, '/OFF');
  for I := 0 to Src.Count(SourceLayers) - 1 do
  begin
    Layer := Src.Item(SourceLayers, I);
    Imported := Dest.Foreign(Src, Layer);
    Dest.Add(Layers, Imported);
    Visible := not InRefs(Src, SourceOff, Layer) and
      ((Src.NameValue(Src.Key(SourceD, '/BaseState')) <> '/OFF') or InRefs(Src, SourceOn, Layer));
    if Visible then Dest.Add(OnList, Imported) else Dest.Add(OffList, Imported);
  end;
  for Key in ConfigurationKeys do
    if Src.Count(Src.Key(SourceD, Key)) > 0 then
      AppendForeignArray(Dest, Src, EnsureArray(Dest, Config, Key), Src.Key(SourceD, Key));
  if Src.Count(Src.Key(SourceProps, '/Configs')) > 0 then
    AppendForeignArray(Dest, Src, EnsureArray(Dest, Props, '/Configs'),
      Src.Key(SourceProps, '/Configs'));
end;

procedure ImportAttachments(Dest, Src: TQPdf; Output: TStringList);
var
  Tree: TStringList;
  I: Integer;
  SourceAF: TQObj;
begin
  Tree := NameTree(Src, '/EmbeddedFiles');
  try
    for I := 0 to Tree.Count - 1 do AddUnique(Output, Tree[I],
      Dest.Foreign(Src, TQObj(PtrUInt(Tree.Objects[I]))));
  finally
    Tree.Free;
  end;
  SourceAF := Src.Key(Src.Root, '/AF');
  if (Dest <> Src) and (Src.Count(SourceAF) > 0) then
    AppendForeignArray(Dest, Src, EnsureArray(Dest, Dest.Root, '/AF'), SourceAF);
end;

procedure ImportDocument(Dest, Src: TQPdf; const Selection: TIntArray;
  BeforePage: Integer; const Title: string; Outlines: TQObj;
  Destinations, Attachments: TStringList; KnownNames: TFieldNames; IncludeAttachments: Boolean = True);
var
  Map: TObjectMap;
  Names: TStringList;
  I, Budget, Visible: Integer;
  OldPage, NewPage, Node, Parent: TQObj;
begin
  if Src <> Dest then
    for I := 0 to High(Selection) do
      Dest.AddPage(Src, Src.Page(Selection[I]), BeforePage + I);
  Map := TObjectMap.Create;
  Names := nil;
  try
    Map.Sorted := True;
    for I := 0 to High(Selection) do
    begin
      OldPage := Src.Page(Selection[I]);
      NewPage := Dest.Page(BeforePage + I);
      Map.Add(RefId(Src, OldPage), NewPage);
    end;
    Names := NameTree(Src, '/Dests');
    for I := 0 to High(Selection) do
      FixAnnoLinks(Dest, Src, Src.Page(Selection[I]), Dest.Page(BeforePage + I), Map, Names);
    ImportDestinations(Dest, Src, Map, Names, Destinations);
    Parent := Outlines;
    if Title <> '' then
    begin
      Node := Dest.Indirect(Dest.NewDict);
      Dest.Put(Node, '/Title', Dest.NewText(Title));
      Dest.Put(Node, '/Dest', PageDestination(Dest, Dest.Page(BeforePage)));
      AppendOutline(Dest, Outlines, Node);
      Parent := Node;
    end;
    Budget := 30000;
    Visible := ImportOutline(Dest, Src, Parent,
      Src.Key(Src.Key(Src.Root, '/Outlines'), '/First'), Map, Names, 0, Budget);
    if Parent <> Outlines then
    begin
      if Visible > 0 then Dest.Put(Parent, '/Count', Dest.NewInt(Visible));
      Inc(Visible);
    end;
    Dest.Put(Outlines, '/Count',
      Dest.NewInt(Dest.IntegerValue(Dest.Key(Outlines, '/Count')) + Visible));
    ImportForms(Dest, Src, BeforePage, Length(Selection), KnownNames);
    if Src <> Dest then ImportLayers(Dest, Src);
    if IncludeAttachments then ImportAttachments(Dest, Src, Attachments);
  finally
    Names.Free;
    Map.Free;
  end;
end;

function CombinePdf(const Docs: TPdfDocuments; const Titles: TStringArray): TBytes;
var
  Pdfs: array of TQPdf;
  Dest: TQPdf;
  Destinations, Attachments: TStringList;
  Labels: TPageLabelOutput;
  SourcePages: TIntArray;
  I, Posn, Total: Integer;
  Outlines: TQObj;
  KnownNames: TFieldNames;
begin
  if (Length(Docs) < 2) or (Length(Docs) > 1000) or (Length(Titles) <> Length(Docs)) then
    raise EPdf.Create('Combine requires between two and 1000 documents');
  SetLength(Pdfs, Length(Docs));
  Total := 0;
  Destinations := nil;
  Attachments := nil;
  KnownNames := nil;
  try
    for I := 0 to High(Docs) do
    begin
      Docs[I].Require(pcCopy);
      Docs[I].Require(pcAssemble);
      Inc(Total, Docs[I].PageCount);
      if Total > MaxPages then raise EPdf.Create('Combined PDF exceeds the page limit');
      Pdfs[I] := Docs[I].OpenObjects;
    end;
    Labels := Default(TPageLabelOutput);
    Dest := Pdfs[0];
    Outlines := OutlineRoot(Dest);
    Destinations := TStringList.Create;
    Destinations.CaseSensitive := True;
    Destinations.Sorted := True;
    Attachments := TStringList.Create;
    Attachments.CaseSensitive := True;
    Attachments.Sorted := True;
    KnownNames := TFieldNames.Create;
    KnownNames.Sorted := True;
    Posn := 1;
    for I := 0 to High(Docs) do
    begin
      SourcePages := AllPages(Docs[I].PageCount);
      AppendPageLabels(Labels, ReadPageLabelRanges(Pdfs[I]), SourcePages);
      if I = 0 then DetachPageLabels(Dest);
      ImportDocument(Dest, Pdfs[I], SourcePages, Posn,
        Titles[I], Outlines, Destinations, Attachments, KnownNames);
      Inc(Posn, Length(SourcePages));
    end;
    if Destinations.Count > 0 then WriteNameTree(Dest, '/Dests', Destinations);
    if Attachments.Count > 0 then WriteNameTree(Dest, '/EmbeddedFiles', Attachments);
    Dest.Put(Dest.Root, '/Outlines', Outlines);
    WritePageLabels(Dest, Labels);
    Dest.BeginWrite;
    qpdf_set_preserve_encryption(Dest.Handle, 0);
    Result := Dest.EndWrite;
  finally
    KnownNames.Free;
    Attachments.Free;
    Destinations.Free;
    for I := 0 to High(Pdfs) do Pdfs[I].Free;
  end;
end;

function InsertPdf(Doc, Source: TPdfDocument; BeforePage: Integer; const Selection: TIntArray;
  const SourceTitle: string): TBytes;
var
  Dest, Src: TQPdf;
  Subset: TPdfDocument;
  SourcePages: TIntArray;
  Outlines: TQObj;
  Destinations, Attachments: TStringList;
  Labels: TQObj;
begin
  Doc.Require(pcAssemble);
  Source.Require(pcCopy);
  Source.Require(pcAssemble);
  if (BeforePage < 1) or (BeforePage > Doc.PageCount + 1) or
    (Doc.PageCount + Length(Selection) > MaxPages) then
    raise EPdf.Create('Insertion position or resulting page count is out of range');
  Subset := nil;
  Src := nil;
  Destinations := nil;
  Attachments := nil;
  Dest := Doc.OpenObjects;
  try
    Subset := TPdfDocument.Create(ReorderPdf(Source, Selection, True), Source.Password);
    Src := Subset.OpenObjects;
    SourcePages := AllPages(Subset.PageCount);
    Destinations := NameTree(Dest, '/Dests');
    Attachments := NameTree(Dest, '/EmbeddedFiles');
    Outlines := Dest.Key(Dest.Root, '/Outlines');
    if not Dest.IsDict(Outlines) then Outlines := OutlineRoot(Dest);
    Labels := DetachPageLabels(Dest);
    ImportDocument(Dest, Src, SourcePages, BeforePage, SourceTitle, Outlines,
      Destinations, Attachments, nil, Doc <> Source);
    if Destinations.Count > 0 then WriteNameTree(Dest, '/Dests', Destinations);
    if Attachments.Count > 0 then WriteNameTree(Dest, '/EmbeddedFiles', Attachments);
    if Dest.Has(Outlines, '/First') then Dest.Put(Dest.Root, '/Outlines', Outlines);
    if Labels <> 0 then Dest.Put(Dest.Root, '/PageLabels', Labels);
    Result := Dest.Edited;
  finally
    Attachments.Free;
    Destinations.Free;
    Dest.Free;
    Src.Free;
    Subset.Free;
  end;
end;

function ReplacePagesPdf(Doc, Source: TPdfDocument; const Targets, Sources: TIntArray): TBytes;
const
  Shown: array[0..9] of string = ('/Contents', '/Resources', '/MediaBox', '/CropBox',
    '/BleedBox', '/TrimBox', '/ArtBox', '/Rotate', '/Group', '/UserUnit');
var
  Dest, Src: TQPdf;
  I: Integer;
  OldPage, NewPage, Value: TQObj;
  Key: string;
begin
  Doc.Require(pcAssemble);
  Source.Require(pcAssemble);
  Source.Require(pcCopy);
  if Length(Targets) <> Length(Sources) then raise EPdf.Create('Source and replacement page counts must match');
  ValidateSelection(Targets, Doc.PageCount);
  ValidateSelection(Sources, Source.PageCount);
  Dest := Doc.OpenObjects;
  Src := nil;
  try
    Src := Source.OpenObjects;
    for I := 0 to High(Targets) do
    begin
      OldPage := Dest.Page(Targets[I]);
      NewPage := Src.Page(Sources[I]);
      for Key in Shown do
      begin
        case Key of
          '/Resources', '/MediaBox', '/CropBox', '/Rotate': Value := Src.InheritedKey(NewPage, Key);
          else Value := Src.Key(NewPage, Key);
        end;
        if Src.IsNull(Value) and (Key = '/CropBox') then Value := Src.InheritedKey(NewPage, '/MediaBox');
        if not Src.IsNull(Value) then Dest.Put(OldPage, Key, Dest.Foreign(Src, Value))
        else if Key = '/Resources' then Dest.Put(OldPage, Key, Dest.NewDict)
        else if Key = '/Rotate' then Dest.Put(OldPage, Key, Dest.NewInt(0))
        else Dest.Remove(OldPage, Key);
      end;
    end;
    ImportLayers(Dest, Src);
    Result := Dest.Edited;
  finally
    Src.Free;
    Dest.Free;
  end;
end;

function ExtractPdf(Doc: TPdfDocument; const Selection: TIntArray): TBytes;
begin
  Doc.Require(pcCopy);
  Result := ReorderPdf(Doc, Selection, True);
end;

function MovedOrder(Count: Integer; const Selection: TIntArray; Direction: Integer): TIntArray;
var
  Picked: array of Boolean;
  I, J, N: Integer;
begin
  ValidateSelection(Selection, Count);
  if (Direction <> -1) and (Direction <> 1) then raise EPdf.Create('Move direction must be earlier or later');
  SetLength(Picked, Count + 1);
  for I in Selection do Picked[I] := True;
  Result := AllPages(Count);
  if Direction < 0 then I := 1 else I := Count - 2;
  while (I >= 0) and (I < Count) do
  begin
    J := I + Direction;
    if (J >= 0) and (J < Count) and Picked[Result[I]] and not Picked[Result[J]] then
    begin
      N := Result[I];
      Result[I] := Result[J];
      Result[J] := N;
    end;
    Dec(I, Direction);
  end;
end;

function MoveSelectedOrder(Count: Integer; const Selection: TIntArray; Position: Integer): TIntArray;
var
  Picked: array of Boolean;
  P, At, Rest: Integer;
begin
  ValidateSelection(Selection, Count);
  Position := EnsureRange(Position, 1, Count - Length(Selection) + 1);
  SetLength(Picked, Count + 1);
  for P in Selection do Picked[P] := True;
  Result := AllPages(Count);
  At := Position - 1;
  Rest := 0;
  for P := 1 to Count do
    if Picked[P] then
    begin
      Result[At] := P;
      Inc(At);
    end
    else
    begin
      if Rest = Position - 1 then Inc(Rest, Length(Selection));
      Result[Rest] := P;
      Inc(Rest);
    end;
end;

function ReverseSelectedOrder(Count: Integer; const Selection: TIntArray): TIntArray;
var
  Picked: array of Boolean;
  P, J: Integer;
begin
  ValidateSelection(Selection, Count);
  if Length(Selection) < 2 then raise EPdf.Create('Select at least two pages to reverse');
  SetLength(Picked, Count + 1);
  for P in Selection do Picked[P] := True;
  Result := AllPages(Count);
  J := Count;
  for P := 1 to Count do
    if Picked[P] then
    begin
      while not Picked[J] do Dec(J);
      Result[P - 1] := J;
      Dec(J);
    end;
end;

end.
