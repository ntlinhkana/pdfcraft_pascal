unit pcdecorative;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase, pcdocument;

function MarkFigureDecorative(Doc: TPdfDocument; FigureNumber: Integer): TBytes;

implementation

uses Classes, Math, StrUtils, FGL, pcqpdf, pcqpdfapi, pcpdfsyntax;

const
  ArtifactBegin = '/Artifact BMC';

type
  TSeenReferences = specialize TFPGMap<Int64, Boolean>;
  TMarkedIds = specialize TFPGMap<Integer, Boolean>;
  TProgramSpan = record
    First, After: SizeInt;
  end;
  TProgramSpans = array of TProgramSpan;
  TContentStreams = array of TContentStream;

function IsPdfInteger(Q: TQPdf; Value: TQObj): Boolean;
begin
  Result := (Value <> 0) and (qpdf_oh_is_integer(Q.Handle, Value) <> 0);
end;

procedure CheckReference(Q: TQPdf; Value: TQObj);
begin
  if (Q.ObjId(Value) > 0) and
    (qpdf_get_object_by_id(Q.Handle, Q.ObjId(Value), Q.ObjGen(Value)) = 0) then
    raise EPdf.Create('The figure points to an invalid PDF reference');
end;

procedure RememberReference(Q: TQPdf; Seen: TSeenReferences; Value: TQObj);
var
  Key: Int64;
begin
  if Q.ObjId(Value) <= 0 then Exit;
  CheckReference(Q, Value);
  Key := (Int64(Q.ObjId(Value)) shl 32) or LongWord(Q.ObjGen(Value));
  if Seen.IndexOf(Key) >= 0 then raise EPdf.Create('The PDF has a cyclic or shared structure tree');
  Seen.Add(Key, True);
end;

procedure FindFigure(Q: TQPdf; Root: TQObj; Number: Integer; out Figure, Parent, Page: TQObj);
var
  RoleMap: TQObj;
  Seen: TSeenReferences;
  Remaining: Integer;

  procedure Visit(Node, Owner, PageRef: TQObj; Depth: Integer);
  var
    I: Integer;
    Ref: TQObj;
    Role: string;
  begin
    if not (Q.IsArray(Node) or Q.IsDict(Node)) then Exit;
    Dec(Remaining);
    if (Depth > 64) or (Remaining < 0) then raise EPdf.Create('The structure tree exceeds the editing limit');
    RememberReference(Q, Seen, Node);
    if Q.IsArray(Node) then
    begin
      for I := 0 to Q.Count(Node) - 1 do Visit(Q.Item(Node, I), Owner, PageRef, Depth + 1);
      Exit;
    end;
    if not Q.Has(Node, '/S') then Exit;
    if Q.Has(Node, '/Pg') then
    begin
      Ref := Q.Key(Node, '/Pg');
      CheckReference(Q, Ref);
      PageRef := Ref;
    end;
    if Q.ObjId(Node) = Number then
    begin
      Role := Q.NameValue(Q.Key(Node, '/S'));
      for I := 1 to 64 do
      begin
        if (Role = '') or (Role = '/Figure') then Break;
        Role := Q.NameValue(Q.Key(RoleMap, Role));
      end;
      if Role <> '/Figure' then raise EPdf.Create('The selected structure object is not a figure');
      if (Q.ObjId(Owner) <= 0) or not Q.SameObject(Owner, Q.Key(Node, '/P')) then
        raise EPdf.Create('The figure does not have a valid structure-tree parent');
      Figure := Node;
      Parent := Owner;
      Page := PageRef;
    end;
    Visit(Q.Key(Node, '/K'), Node, PageRef, Depth + 1);
  end;

begin
  Figure := 0;
  Parent := 0;
  Page := 0;
  RoleMap := Q.Key(Root, '/RoleMap');
  Remaining := 100000;
  Seen := TSeenReferences.Create;
  try
    Seen.Sorted := True;
    Visit(Q.Key(Root, '/K'), Root, Q.Key(Root, '/Pg'), 0);
  finally
    Seen.Free;
  end;
  if Figure = 0 then raise EPdf.Create('The figure no longer exists in the document structure');
end;

procedure CollectMarkedIds(Q: TQPdf; Figure, Page: TQObj; Ids: TMarkedIds);
var
  Seen: TSeenReferences;
  Remaining: Integer;

  procedure Collect(Item: TQObj; Depth: Integer);
  var
    I: Integer;
    Id: Int64;
    Owner: TQObj;
    Fields: TStringArray;
  begin
    Dec(Remaining);
    if (Depth > 64) or (Remaining < 0) then raise EPdf.Create('The figure has too many content references');
    RememberReference(Q, Seen, Item);
    if Q.IsArray(Item) then
    begin
      for I := 0 to Q.Count(Item) - 1 do Collect(Q.Item(Item, I), Depth + 1);
      Exit;
    end;
    if Q.IsDict(Item) then
    begin
      // An explicit null stream or page qualifier is also an invalid page content reference.
      Fields := Q.Keys(Item);
      if IndexStr('/S', Fields) >= 0 then raise EPdf.Create('The figure has child structure elements');
      if (IndexStr('/Stm', Fields) >= 0) or (IndexStr('/StmOwn', Fields) >= 0) or
        (Q.NameValue(Q.Key(Item, '/Type')) <> '/MCR') then
        raise EPdf.Create('This action supports page content, not form, annotation, or object references');
      if IndexStr('/Pg', Fields) >= 0 then
      begin
        Owner := Q.Key(Item, '/Pg');
        CheckReference(Q, Owner);
        if (Q.ObjId(Owner) <= 0) or not Q.SameObject(Owner, Page) then
          raise EPdf.Create('The figure content points to a different or invalid page');
      end;
      Item := Q.Key(Item, '/MCID');
    end;
    if not IsPdfInteger(Q, Item) then raise EPdf.Create('The figure has an invalid marked-content ID');
    Id := Q.IntegerValue(Item);
    if (Id < 0) or (Id > High(Integer)) then raise EPdf.Create('The figure has an invalid marked-content ID');
    if Ids.IndexOf(Id) >= 0 then raise EPdf.Create('The figure lists a marked-content ID twice');
    Ids.Add(Id, False);
  end;

begin
  Remaining := 4096;
  Seen := TSeenReferences.Create;
  try
    Seen.Sorted := True;
    Collect(Q.Key(Figure, '/K'), 0);
  finally
    Seen.Free;
  end;
  if Ids.Count = 0 then raise EPdf.Create('The figure has no directly owned marked content');
end;

function FindParentSlots(Q: TQPdf; Tree: TQObj; Key: Int64): TQObj;
var
  Seen: TSeenReferences;
  Slots: TQObj;
  Remaining: Integer;

  procedure Visit(Node: TQObj; Depth: Integer);
  var
    I: Integer;
    Numbers, Children, Number: TQObj;
  begin
    Dec(Remaining);
    if (Depth > 64) or (Remaining < 0) or not Q.IsDict(Node) then
      raise EPdf.Create('The parent tree is invalid or exceeds the editing limit');
    RememberReference(Q, Seen, Node);
    Numbers := Q.Key(Node, '/Nums');
    Children := Q.Key(Node, '/Kids');
    if not Q.IsNull(Numbers) then
    begin
      if not Q.IsArray(Numbers) then raise EPdf.Create('The parent-tree number list is invalid');
      I := 0;
      while I + 1 < Q.Count(Numbers) do
      begin
        Number := Q.Item(Numbers, I);
        if IsPdfInteger(Q, Number) and (Q.IntegerValue(Number) = Key) then
        begin
          if Slots <> 0 then raise EPdf.Create('The parent tree contains multiple slots for this page');
          Slots := Q.Item(Numbers, I + 1);
          if not Q.IsArray(Slots) then raise EPdf.Create('The page does not have an array of parent-tree slots');
          CheckReference(Q, Slots);
        end;
        Inc(I, 2);
      end;
    end;
    if not Q.IsNull(Children) then
    begin
      if not Q.IsArray(Children) then raise EPdf.Create('The parent-tree children are invalid');
      for I := 0 to Q.Count(Children) - 1 do Visit(Q.Item(Children, I), Depth + 1);
    end;
  end;

begin
  Remaining := 100000;
  Slots := 0;
  Seen := TSeenReferences.Create;
  try
    Seen.Sorted := True;
    Visit(Tree, 0);
  finally
    Seen.Free;
  end;
  if Slots = 0 then raise EPdf.Create('The figure page is missing its parent-tree slots');
  Result := Slots;
end;

function ReadStreams(Q: TQPdf; Page: TQObj; out Spans: TContentStreams): RawByteString;
var
  Contents, Stream: TQObj;
  Decoded: RawByteString;
  ProgramBuffer: TMemoryStream;
  Count, I: Integer;
begin
  Contents := Q.Key(Page, '/Contents');
  if Q.IsArray(Contents) then Count := Q.Count(Contents) else Count := 1;
  if Count > 4096 then raise EPdf.Create('The figure page has too many content streams');
  SetLength(Spans, Count);
  ProgramBuffer := TMemoryStream.Create;
  try
    for I := 0 to Count - 1 do
    begin
      Stream := Contents;
      if Q.IsArray(Contents) then Stream := Q.Item(Contents, I);
      if not Q.IsStream(Stream) then raise EPdf.Create('The figure page has an invalid content stream');
      CheckReference(Q, Stream);
      Decoded := Q.DecodedStream(Stream, MaxPageProgram - ProgramBuffer.Size - 1);
      Spans[I].ObjectRef := Stream;
      Spans[I].First := ProgramBuffer.Size + 1;
      if Decoded <> '' then ProgramBuffer.WriteBuffer(Decoded[1], Length(Decoded));
      Spans[I].After := ProgramBuffer.Size + 1;
      // MuPDF separates streams by a space. A comment can continue in the next stream.
      ProgramBuffer.WriteByte(32);
    end;
    SetString(Result, PAnsiChar(ProgramBuffer.Memory), ProgramBuffer.Size);
  finally
    ProgramBuffer.Free;
  end;
end;

procedure ReadInlineProperties(const Data: RawByteString; const Field: TPdfToken;
  out Id: Int64; out Layer: Boolean);
var
  Reader: TPdfProgramReader;
  Dict: TPdfOperation;
  I: Integer;
begin
  Id := -1;
  Layer := False;
  if (Field.Kind <> ptOperand) or (Copy(Data, Field.First, 2) <> '<<') then
    raise EPdf.Create('Invalid marked-content properties on the figure page');
  Reader := TPdfProgramReader.Create(Copy(Data, Field.First + 2, Field.After - Field.First - 4) + #10'PdfCraftPropertyEnd');
  try
    if not Reader.Next(Dict) or (Dict.Name <> 'PdfCraftPropertyEnd') or Odd(Length(Dict.Args)) then
      raise EPdf.Create('The marked-content dictionary cannot be read safely');
    I := 0;
    while I < High(Dict.Args) do
    begin
      if Dict.Args[I].Kind <> ptName then raise EPdf.Create('The marked-content dictionary has an invalid key');
      if Dict.Args[I].Value = '/MCID' then
      begin
        if (Id >= 0) or (Dict.Args[I + 1].Kind <> ptNumber) or
          not TryStrToInt64(Dict.Args[I + 1].Value, Id) or (Id < 0) then
          raise EPdf.Create('The marked-content dictionary has an invalid or ambiguous MCID');
      end;
      if Dict.Args[I].Value = '/OC' then Layer := True;
      Inc(I, 2);
    end;
  finally
    Reader.Free;
  end;
end;

function FindContent(Q: TQPdf; Page: TQObj; const Data: RawByteString; Ids: TMarkedIds): TProgramSpans;
var
  Reader: TPdfProgramReader;
  Op: TPdfOperation;
  Properties, Field, Value: TQObj;
  Id: Int64;
  Index, Depth, OpenFigure, Edits: Integer;
  Layer: Boolean;
begin
  Result := nil;
  SetLength(Result, Ids.Count);
  Edits := 0;
  Depth := 0;
  OpenFigure := -1;
  Properties := Q.Key(Q.InheritedKey(Page, '/Resources'), '/Properties');
  Reader := TPdfProgramReader.Create(Data);
  try
    while Reader.Next(Op) do
      case Op.Name of
        'BI':
          Reader.SkipInlineImage(Q, Page, Op);
        'BMC':
          begin
            if (Length(Op.Args) <> 1) or (Op.Args[0].Kind <> ptName) then
              raise EPdf.Create('The figure page has invalid marked content');
            Inc(Depth);
          end;
        'EMC':
          begin
            if (Depth <= 0) or (Length(Op.Args) <> 0) then
              raise EPdf.Create('The figure page has unbalanced marked content');
            if Depth = OpenFigure then OpenFigure := -1;
            Dec(Depth);
          end;
        'BDC', 'DP':
          begin
            if (Length(Op.Args) <> 2) or (Op.Args[0].Kind <> ptName) then
              raise EPdf.Create('The figure page has invalid marked content');
            if Op.Name = 'BDC' then Inc(Depth);
            if Op.Args[1].Kind = ptName then
            begin
              Field := Q.Key(Properties, Op.Args[1].Value);
              if not Q.IsDict(Field) then raise EPdf.Create('The figure page points to missing marked-content properties');
              CheckReference(Q, Field);
              Layer := Q.Has(Field, '/OC') or (Q.NameValue(Q.Key(Field, '/Type')) = '/OCG') or
                (Q.NameValue(Q.Key(Field, '/Type')) = '/OCMD');
              Value := Q.Key(Field, '/MCID');
              Id := -1;
              if Q.Has(Field, '/MCID') then
              begin
                if not IsPdfInteger(Q, Value) then raise EPdf.Create('Invalid marked-content ID on the page');
                Id := Q.IntegerValue(Value);
                if Id < 0 then raise EPdf.Create('Invalid marked-content ID on the page');
              end;
            end
            else ReadInlineProperties(Data, Op.Args[1], Id, Layer);
            if Id < 0 then Continue;
            if OpenFigure >= 0 then raise EPdf.Create('The figure encloses other tagged content');
            if Id > High(Integer) then Continue;
            Index := Ids.IndexOf(Id);
            if Index < 0 then Continue;
            if (Op.Name <> 'BDC') or Ids.Data[Index] or Layer or
              (Op.Args[0].Value = '/OC') or (Op.Args[0].Value = '/Artifact') then
              raise EPdf.Create('The figure content is ambiguous or controls optional-layer visibility');
            Ids.Data[Index] := True;
            Result[Edits].First := Op.First;
            Result[Edits].After := Op.After;
            Inc(Edits);
            OpenFigure := Depth;
          end;
      end;
  finally
    Reader.Free;
  end;
  if Depth <> 0 then raise EPdf.Create('The figure page has unbalanced marked content');
  if Edits <> Ids.Count then raise EPdf.Create('Some of the figure marked content could not be found on its page');
end;

procedure RewriteContent(Q: TQPdf; Page: TQObj; const Data: RawByteString;
  const Streams: TContentStreams; const Edits: TProgramSpans);
var
  Span: TContentStream;
  Current, Position, UntilEdit, I: SizeInt;
  NewContents, OldStream, NewStream, OldDict, NewDict: TQObj;
  Buffer: TMemoryStream;
  Payload, Key, Replacement: RawByteString;

  procedure AppendSource(First, After: SizeInt);
  begin
    if After > First then Buffer.WriteBuffer(Data[First], After - First);
  end;

begin
  Current := 0;
  Replacement := ArtifactBegin;
  NewContents := Q.NewArray;
  Buffer := TMemoryStream.Create;
  try
    for Span in Streams do
    begin
      OldStream := Span.ObjectRef;
      NewStream := OldStream;
      if (Current <= High(Edits)) and (Edits[Current].First < Span.After) and (Edits[Current].After > Span.First) then
      begin
        Buffer.Clear;
        Position := Span.First;
        I := Current;
        while (I <= High(Edits)) and (Edits[I].First < Span.After) do
        begin
          UntilEdit := Max(Position, Edits[I].First);
          AppendSource(Position, UntilEdit);
          if Edits[I].First >= Span.First then Buffer.WriteBuffer(Replacement[1], Length(Replacement));
          Position := Min(Span.After, Edits[I].After);
          if Edits[I].After > Span.After then Break;
          Inc(I);
        end;
        Current := I;
        AppendSource(Position, Span.After);
        SetString(Payload, PAnsiChar(Buffer.Memory), Buffer.Size);
        // This stream may be shared with another page or another occurrence in this array.
        NewStream := Q.NewStream(Payload);
        OldDict := qpdf_oh_get_dict(Q.Handle, OldStream);
        NewDict := qpdf_oh_get_dict(Q.Handle, NewStream);
        for Key in Q.Keys(OldDict) do
          if (Key <> '/Length') and (Key <> '/Filter') and (Key <> '/DecodeParms') then
            Q.Put(NewDict, Key, Q.Key(OldDict, Key));
      end;
      Q.Add(NewContents, NewStream);
    end;
  finally
    Buffer.Free;
  end;
  if Q.Count(NewContents) = 1 then NewContents := Q.Item(NewContents, 0);
  Q.Put(Page, '/Contents', NewContents);
end;

function MarkFigureDecorative(Doc: TPdfDocument; FigureNumber: Integer): TBytes;
var
  Q: TQPdf;
  Root, Figure, Parent, Page, Kids, Item, Kept, Slots, Null, Reference, OtherPage: TQObj;
  Ids: TMarkedIds;
  Streams: TContentStreams;
  Edits: TProgramSpans;
  Data: RawByteString;
  PageKey: Int64;
  I, Matches, PageIndex: Integer;
begin
  Doc.Require(pcModify);
  if FigureNumber < 1 then raise EPdf.Create('Select a tagged figure');
  Q := Doc.OpenObjects;
  Ids := nil;
  try
    Root := Q.Key(Q.Root, '/StructTreeRoot');
    if not Q.IsDict(Root) then raise EPdf.Create('The document has no structure tags');
    FindFigure(Q, Root, FigureNumber, Figure, Parent, Page);
    Ids := TMarkedIds.Create;
    Ids.Sorted := True;
    CollectMarkedIds(Q, Figure, Page, Ids);
    PageIndex := 0;
    for I := 1 to Q.PageCount do
      if Q.SameObject(Q.Page(I), Page) then PageIndex := I;
    if PageIndex = 0 then raise EPdf.Create('The figure has no valid page');
    Reference := Q.Key(Page, '/StructParents');
    if not IsPdfInteger(Q, Reference) then raise EPdf.Create('The figure page has no parent-tree key');
    PageKey := Q.IntegerValue(Reference);
    if PageKey < 0 then raise EPdf.Create('The figure page has an invalid parent-tree key');
    for I := 1 to Q.PageCount do
      if I <> PageIndex then
      begin
        OtherPage := Q.Key(Q.Page(I), '/StructParents');
        if IsPdfInteger(Q, OtherPage) and (Q.IntegerValue(OtherPage) = PageKey) then
          raise EPdf.Create('Multiple pages share the figure parent-tree key');
      end;
    Slots := FindParentSlots(Q, Q.Key(Root, '/ParentTree'), PageKey);
    for I := 0 to Ids.Count - 1 do
      if (Ids.Keys[I] >= Q.Count(Slots)) or not Q.SameObject(Q.Item(Slots, Ids.Keys[I]), Figure) then
        raise EPdf.Create('The figure does not own its marked-content parent-tree slots');
    for I := 0 to Q.Count(Slots) - 1 do
      if Q.SameObject(Q.Item(Slots, I), Figure) and (Ids.IndexOf(I) < 0) then
        raise EPdf.Create('The parent tree contains another content reference to this figure');
    Kids := Q.Key(Parent, '/K');
    Matches := 0;
    if Q.IsArray(Kids) then
    begin
      for I := 0 to Q.Count(Kids) - 1 do
        if Q.SameObject(Q.Item(Kids, I), Figure) then Inc(Matches);
    end
    else if Q.SameObject(Kids, Figure) then Matches := 1;
    if Matches <> 1 then raise EPdf.Create('The structure parent must list the figure exactly once');
    Data := ReadStreams(Q, Page, Streams);
    Edits := FindContent(Q, Page, Data, Ids);

    RewriteContent(Q, Page, Data, Streams, Edits);
    Kept := Q.NewArray;
    if Q.IsArray(Kids) then
      for I := 0 to Q.Count(Kids) - 1 do
      begin
        Item := Q.Item(Kids, I);
        if not Q.SameObject(Item, Figure) then Q.Add(Kept, Item);
      end;
    Q.Put(Parent, '/K', Kept);
    Null := qpdf_oh_new_null(Q.Handle);
    for I := 0 to Ids.Count - 1 do qpdf_oh_set_array_item(Q.Handle, Slots, Ids.Keys[I], Null);
    Q.Check('Clear figure parent-tree slots');
    Result := Q.Edited;
  finally
    Ids.Free;
    Q.Free;
  end;
end;

end.
