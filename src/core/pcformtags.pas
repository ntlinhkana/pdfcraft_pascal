unit pcformtags;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcdocument;

function TagFormFields(Doc: TPdfDocument): TBytes;
function UntaggedFormWidgetCount(Doc: TPdfDocument): Integer;

implementation

uses Math, FGL, pcbase, pcqpdf, pcqpdfapi;

type
  TWidgetRef = record
    Page, Widget: TQObj;
  end;
  TWidgetRefs = array of TWidgetRef;
  TReferenceCounts = specialize TFPGMap<Int64, Integer>;

function RefKey(Q: TQPdf; Obj: TQObj): Int64;
begin
  Result := (Int64(Q.ObjId(Obj)) shl 32) or LongWord(Q.ObjGen(Obj));
end;

function FirstVisit(Q: TQPdf; Seen: TReferenceCounts; Obj: TQObj): Boolean;
var
  Key: Int64;
begin
  if Q.ObjId(Obj) <= 0 then Exit(True);
  Key := RefKey(Q, Obj);
  Result := Seen.IndexOf(Key) < 0;
  if Result then Seen.Add(Key, 0);
end;

function IsInteger(Q: TQPdf; Obj: TQObj): Boolean;
begin
  Result := (Obj <> 0) and (qpdf_oh_is_integer(Q.Handle, Obj) <> 0);
end;

function IsWidget(Q: TQPdf; Obj: TQObj): Boolean;
begin
  Result := (Q.ObjId(Obj) > 0) and (Q.NameValue(Q.Key(Obj, '/Subtype')) = '/Widget');
end;

function HasStructureParent(Q: TQPdf; Widget: TQObj): Boolean;
var
  Parent: TQObj;
begin
  Parent := Q.Key(Widget, '/StructParent');
  Result := IsInteger(Q, Parent) and (Q.IntegerValue(Parent) >= 0);
end;

function UntaggedWidgets(Q: TQPdf): TWidgetRefs;
var
  Arrays, Seen: TReferenceCounts;
  Page, Annots, Widget: TQObj;
  I, J, N: Integer;
begin
  Result := nil;
  Arrays := TReferenceCounts.Create;
  Seen := nil;
  try
    Seen := TReferenceCounts.Create;
    Arrays.Sorted := True;
    Seen.Sorted := True;
    N := 0;
    for I := 1 to Q.PageCount do
    begin
      Page := Q.Page(I);
      Annots := Q.Key(Page, '/Annots');
      if not Q.IsArray(Annots) or not FirstVisit(Q, Arrays, Annots) then Continue;
      for J := 0 to Q.Count(Annots) - 1 do
      begin
        Widget := Q.Item(Annots, J);
        if not IsWidget(Q, Widget) or not FirstVisit(Q, Seen, Widget) then Continue;
        if HasStructureParent(Q, Widget) then Continue;
        if N = Length(Result) then SetLength(Result, Max(16, N * 2));
        Result[N].Page := Page;
        Result[N].Widget := Widget;
        Inc(N);
      end;
    end;
    SetLength(Result, N);
  finally
    Seen.Free;
    Arrays.Free;
  end;
end;

function UntaggedFormWidgetCount(Doc: TPdfDocument): Integer;
var
  Q: TQPdf;
  Counts: TReferenceCounts;
  Annots, Widget: TQObj;
  I, J, N, Existing: Integer;
  Key: Int64;
  Tagged: Boolean;
begin
  Result := 0;
  Q := Doc.OpenObjects;
  Counts := nil;
  try
    Tagged := Q.IsDict(Q.Key(Q.Root, '/StructTreeRoot'));
    Counts := TReferenceCounts.Create;
    Counts.Sorted := True;
    for I := 1 to Q.PageCount do
    begin
      Annots := Q.Key(Q.Page(I), '/Annots');
      if not Q.IsArray(Annots) then Continue;
      Key := RefKey(Q, Annots);
      Existing := -1;
      if Key <> 0 then Existing := Counts.IndexOf(Key);
      if Existing >= 0 then Inc(Result, Counts.Data[Existing])
      else
      begin
        N := 0;
        for J := 0 to Q.Count(Annots) - 1 do
        begin
          Widget := Q.Item(Annots, J);
          if IsWidget(Q, Widget) and (not Tagged or not HasStructureParent(Q, Widget)) then Inc(N);
        end;
        if Key <> 0 then Counts.Add(Key, N);
        Inc(Result, N);
      end;
    end;
  finally
    Counts.Free;
    Q.Free;
  end;
end;

function CopyArray(Q: TQPdf; Source: TQObj): TQObj;
var
  I: Integer;
begin
  Result := Q.NewArray;
  if Q.IsArray(Source) then
    for I := 0 to Q.Count(Source) - 1 do Q.Add(Result, Q.Item(Source, I))
  else if not Q.IsNull(Source) then Q.Add(Result, Source);
end;

procedure ReadTree(Q: TQPdf; Structure: TQObj; out DocumentTag, ParentTree, Nums: TQObj;
  out FirstKey: Int64);
var
  I: Integer;
  Entry: TQObj;
  Key: Int64;
begin
  if (Q.ObjId(Structure) <= 0) or not Q.IsDict(Structure) then
    raise EPdf.Create('The existing structure tree root must be an indirect dictionary');
  DocumentTag := Q.Key(Structure, '/K');
  if Q.IsArray(DocumentTag) and (Q.Count(DocumentTag) = 1) then DocumentTag := Q.Item(DocumentTag, 0);
  if (Q.ObjId(DocumentTag) <= 0) or (Q.NameValue(Q.Key(DocumentTag, '/S')) <> '/Document') then
    raise EPdf.Create('The structure tree root must point directly to one Document tag');
  ParentTree := Q.Key(Structure, '/ParentTree');
  if (Q.ObjId(ParentTree) <= 0) or not Q.IsDict(ParentTree) then
    raise EPdf.Create('The existing structure parent tree must be an indirect dictionary');
  Nums := Q.Key(ParentTree, '/Nums');
  if not Q.IsArray(Nums) or Odd(Q.Count(Nums)) or not Q.IsNull(Q.Key(ParentTree, '/Kids')) then
    raise EPdf.Create('The structure parent tree must contain a flat array of key and value pairs');
  FirstKey := 0;
  I := 0;
  while I < Q.Count(Nums) do
  begin
    Entry := Q.Item(Nums, I);
    if not IsInteger(Q, Entry) then raise EPdf.Create('The structure parent tree contains a non-integer key');
    Key := Q.IntegerValue(Entry);
    if (Key < 0) or (Key = High(Int64)) then raise EPdf.Create('The structure parent tree has an invalid key');
    FirstKey := Max(FirstKey, Key + 1);
    Inc(I, 2);
  end;
  Entry := Q.Key(Structure, '/ParentTreeNextKey');
  if not Q.IsNull(Entry) then
  begin
    if not IsInteger(Q, Entry) or (Q.IntegerValue(Entry) < 0) then
      raise EPdf.Create('The structure parent tree next key is invalid');
    FirstKey := Max(FirstKey, Q.IntegerValue(Entry));
  end;
end;

function TagFormFields(Doc: TPdfDocument): TBytes;
var
  Q: TQPdf;
  Root, Structure, DocumentTag, ParentTree, Kids, Nums, Form, ObjectRef, MarkInfo, OldMarkInfo: TQObj;
  Widget: TWidgetRef;
  Widgets: TWidgetRefs;
  Key: Int64;
  Name: string;
begin
  Doc.Require(pcModify);
  Q := Doc.OpenObjects;
  try
    Root := Q.Root;
    if not Q.IsDict(Q.Key(Root, '/AcroForm')) then raise EPdf.Create('The PDF has no AcroForm fields');
    Widgets := UntaggedWidgets(Q);
    if Length(Widgets) = 0 then raise EPdf.Create('The AcroForm has no untagged page widgets');

    Structure := Q.Key(Root, '/StructTreeRoot');
    if Q.IsNull(Structure) then
    begin
      Structure := Q.Indirect(Q.NewDict);
      Q.Put(Structure, '/Type', Q.NewName('/StructTreeRoot'));
      DocumentTag := Q.Indirect(Q.NewDict);
      Q.Put(DocumentTag, '/S', Q.NewName('/Document'));
      Q.Put(DocumentTag, '/P', Structure);
      ParentTree := Q.Indirect(Q.NewDict);
      Q.Put(Structure, '/K', DocumentTag);
      Q.Put(Structure, '/ParentTree', ParentTree);
      Q.Put(Root, '/StructTreeRoot', Structure);
      Nums := 0;
      Key := 0;
    end
    else ReadTree(Q, Structure, DocumentTag, ParentTree, Nums, Key);
    if Key > High(Int64) - Length(Widgets) then raise EPdf.Create('The structure parent tree has no available keys');

    Kids := CopyArray(Q, Q.Key(DocumentTag, '/K'));
    Nums := CopyArray(Q, Nums);
    for Widget in Widgets do
    begin
      ObjectRef := Q.NewDict;
      Q.Put(ObjectRef, '/Type', Q.NewName('/OBJR'));
      Q.Put(ObjectRef, '/Obj', Widget.Widget);
      Q.Put(ObjectRef, '/Pg', Widget.Page);
      Form := Q.NewDict;
      Q.Put(Form, '/S', Q.NewName('/Form'));
      Q.Put(Form, '/P', DocumentTag);
      Q.Put(Form, '/Pg', Widget.Page);
      Q.Put(Form, '/K', ObjectRef);
      Form := Q.Indirect(Form);
      Q.Put(Widget.Widget, '/StructParent', Q.NewInt(Key));
      Q.Add(Kids, Form);
      Q.Add(Nums, Q.NewInt(Key));
      Q.Add(Nums, Form);
      Inc(Key);
    end;
    Q.Put(DocumentTag, '/K', Kids);
    Q.Put(ParentTree, '/Nums', Nums);
    Q.Put(Structure, '/ParentTreeNextKey', Q.NewInt(Key));
    OldMarkInfo := Q.Key(Root, '/MarkInfo');
    MarkInfo := Q.NewDict;
    for Name in Q.Keys(OldMarkInfo) do Q.Put(MarkInfo, Name, Q.Key(OldMarkInfo, Name));
    Q.Put(MarkInfo, '/Marked', qpdf_oh_new_bool(Q.Handle, 1));
    Q.Put(Root, '/MarkInfo', MarkInfo);
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

end.
