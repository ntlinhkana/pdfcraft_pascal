unit pcannotdata;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, DOM, fpjson, pcbase, pcdocument, pcqpdf, pcqpdfapi;

function CollectPdfAnnotations(Source, Target: TQPdf; const Selected: TStringArray;
  Repairs: TJSONArray): TQObj;
function ImportAnnotations(Doc: TPdfDocument; Source: TQPdf; Items: TQObj;
  Repairs: TJSONArray; out Imported: Integer): TBytes;
procedure ReadXfdfAnnotations(Q: TQPdf; Section: TDOMNode; Items: TQObj; Repairs: TJSONArray);
procedure WriteXfdfAnnotations(Q: TQPdf; Items: TQObj; Buffer: TMemoryStream; Repairs: TJSONArray);

implementation

uses Math, XMLWrite, pcxml, pcannotobjects;

const
  MaxExchangeComments = 10000;
  CommentTypes: array[0..14] of record
    Subtype, Tag: ShortString;
  end = (
    (Subtype:'/Text'; Tag:'text'), (Subtype:'/FreeText'; Tag:'freetext'),
    (Subtype:'/Line'; Tag:'line'), (Subtype:'/Square'; Tag:'square'),
    (Subtype:'/Circle'; Tag:'circle'), (Subtype:'/Polygon'; Tag:'polygon'),
    (Subtype:'/PolyLine'; Tag:'polyline'), (Subtype:'/Highlight'; Tag:'highlight'),
    (Subtype:'/Underline'; Tag:'underline'), (Subtype:'/Squiggly'; Tag:'squiggly'),
    (Subtype:'/StrikeOut'; Tag:'strikeout'), (Subtype:'/Stamp'; Tag:'stamp'),
    (Subtype:'/Caret'; Tag:'caret'), (Subtype:'/Ink'; Tag:'ink'),
    (Subtype:'/Redact'; Tag:'redact'));
  TextAttributes: array[0..6] of record
    Key, Attribute: ShortString;
  end = (
    (Key:'/NM'; Attribute:'name'), (Key:'/T'; Attribute:'title'),
    (Key:'/Subj'; Attribute:'subject'), (Key:'/M'; Attribute:'date'),
    (Key:'/CreationDate'; Attribute:'creationdate'), (Key:'/State'; Attribute:'state'),
    (Key:'/StateModel'; Attribute:'statemodel'));
  NameAttributes: array[0..3] of record
    Key, Attribute: ShortString;
  end = (
    (Key:'/Name'; Attribute:'icon'), (Key:'/RT'; Attribute:'replyType'),
    (Key:'/IT'; Attribute:'intent'), (Key:'/Sy'; Attribute:'symbol'));
  CommentKeys: array[0..44] of ShortString = (
    '/Rect', '/Contents', '/NM', '/T', '/Subj', '/M', '/CreationDate', '/State',
    '/StateModel', '/Name', '/RT', '/IT', '/Sy', '/F', '/C', '/IC', '/CA', '/ca',
    '/BS', '/BE', '/Border', '/QuadPoints', '/L', '/LE', '/CL', '/RD', '/Vertices',
    '/InkList', '/DA', '/DS', '/RC', '/Q', '/Rotate', '/AS', '/LL', '/LLE', '/LLO',
    '/Cap', '/CP', '/CO', '/Measure', '/Open', '/OverlayText', '/Repeat', '/OC');
  FlagNames: array[0..9] of ShortString = (
    'invisible', 'hidden', 'print', 'nozoom', 'norotate', 'noview',
    'readonly', 'locked', 'togglenoview', 'lockedcontents');

type
  TAnnotationTransfer = record
    Source, Target, Page: TQObj;
    PageNumber, ParentIndex: Integer;
    Name, ReadName: string;
    Selected: Boolean;
  end;

function AnnotationTag(const Subtype: string): string;
var
  I: Integer;
begin
  for I := Low(CommentTypes) to High(CommentTypes) do
    if CommentTypes[I].Subtype = Subtype then Exit(CommentTypes[I].Tag);
  Result := '';
end;

function AnnotationSubtype(const Tag: string): string;
var
  I: Integer;
begin
  for I := Low(CommentTypes) to High(CommentTypes) do
    if CommentTypes[I].Tag = Tag then Exit(CommentTypes[I].Subtype);
  Result := '';
end;

function ObjectKey(Q: TQPdf; Value: TQObj): string;
var
  Id: Integer;
begin
  Id := Q.ObjId(Value);
  if Id = 0 then Exit('');
  Result := IntToStr(Id) + ':' + IntToStr(Q.ObjGen(Value));
end;

function FindObjectIndex(Q: TQPdf; Map: TStringList; Obj: TQObj): Integer;
var
  Position: Integer;
  Key: string;
begin
  Key := ObjectKey(Q, Obj);
  if Key = '' then Exit(-1);
  Position := Map.IndexOf(Key);
  if Position < 0 then Exit(-1);
  Result := PtrInt(Map.Objects[Position]) - 1;
end;

function NewMap: TStringList;
begin
  Result := TStringList.Create;
  Result.Sorted := True;
  Result.CaseSensitive := True;
  Result.Duplicates := dupIgnore;
end;

function PageKey(Page: Integer; const Name: string): string;
begin
  Result := IntToStr(Page) + ':' + Name;
end;

procedure RecordRepair(Repairs: TJSONArray; Page: Integer; const Name, Issue, MessageText: string);
begin
  if Repairs.Count >= MaxExchangeComments then raise EPdf.Create('Annotation repairs exceed the report limit');
  Repairs.Add(TJSONObject.Create(['page', Page, 'name', Copy(Name, 1, 1024), 'issue', Issue,
    'message', Copy(MessageText, 1, 1024)]));
end;

function ValidRectangle(Q: TQPdf; Obj: TQObj): Boolean;
var
  I: Integer;
  Value: Double;
begin
  if Q.Count(Obj) <> 4 then Exit(False);
  for I := 0 to 3 do
  begin
    if not Q.IsNumber(Q.Item(Obj, I)) then Exit(False);
    Value := Q.NumberValue(Q.Item(Obj, I));
    if IsNan(Value) or IsInfinite(Value) or (Abs(Value) > 10000000) then Exit(False);
  end;
  Result := True;
end;

procedure CopyAnnotation(Source, Target: TQPdf; Input, Output: TQObj; Page: Integer;
  const Name: string; var Budget: TAnnotationObjectBudget; Repairs: TJSONArray);
var
  Key, Kind: string;
  Value, Popup, NewPopup, Copy: TQObj;
  BeforeAppearance: TAnnotationObjectBudget;
begin
  Kind := Source.NameValue(Source.Key(Input, '/Subtype'));
  Target.Put(Output, '/Type', Target.NewName('/Annot'));
  Target.Put(Output, '/Subtype', Target.NewName(Kind));
  for Key in CommentKeys do
  begin
    Value := Source.Key(Input, Key);
    if Source.IsNull(Value) then Continue;
    if Key = '/OC' then
      RecordRepair(Repairs, Page, Name, 'layer', 'The source comment layer was omitted')
    else Target.Put(Output, Key, CopyAnnotationObject(Source, Target, Value, Budget));
  end;
  Target.Put(Output, '/NM', Target.NewText(Name));
  Popup := Source.Key(Input, '/Popup');
  if Source.IsDict(Popup) and ValidRectangle(Source, Source.Key(Popup, '/Rect')) then
  begin
    NewPopup := Target.Indirect(Target.NewDict);
    Target.Put(NewPopup, '/Type', Target.NewName('/Annot'));
    Target.Put(NewPopup, '/Subtype', Target.NewName('/Popup'));
    Target.Put(NewPopup, '/Parent', Output);
    Target.Put(NewPopup, '/Rect', CopyAnnotationObject(Source, Target, Source.Key(Popup, '/Rect'), Budget));
    if Source.Has(Popup, '/Open') then
      Target.Put(NewPopup, '/Open', CopyAnnotationObject(Source, Target, Source.Key(Popup, '/Open'), Budget));
    Target.Put(Output, '/Popup', NewPopup);
  end;
  Value := Source.Key(Input, '/AP');
  if not Source.IsDict(Value) then Exit;
  if Kind = '/Redact' then Exit;
  BeforeAppearance := Budget;
  try
    Copy := CopyAnnotationObject(Source, Target, Value, Budget);
    Target.Put(Output, '/AP', Copy);
  except
    on E: EPdf do
    begin
      Budget := BeforeAppearance;
      RecordRepair(Repairs, Page, Name, 'appearance', E.Message);
    end;
  end;
end;

function CollectPdfAnnotations(Source, Target: TQPdf; const Selected: TStringArray;
  Repairs: TJSONArray): TQObj;
var
  Rows: array of TAnnotationTransfer;
  Refs, Requested, Seen: TStringList;
  Annotations, Obj, Annotation: TQObj;
  Page, I, J, Count, Parent, Depth: Integer;
  Key, Subtype: string;
  Budget: TAnnotationObjectBudget;
begin
  Result := Target.NewArray;
  Rows := nil;
  Refs := NewMap;
  Requested := nil;
  Seen := nil;
  try
    Requested := NewMap;
    Seen := NewMap;
    for Key in Selected do Requested.Add(Key);
    Count := 0;
    for Page := 1 to Source.PageCount do
    begin
      Annotations := Source.Key(Source.Page(Page), '/Annots');
      if Source.Count(Annotations) > MaxExchangeComments then raise EPdf.Create('The page has too many annotations for data exchange');
      for I := 0 to Source.Count(Annotations) - 1 do
      begin
        Obj := Source.Item(Annotations, I);
        Subtype := Source.NameValue(Source.Key(Obj, '/Subtype'));
        if AnnotationTag(Subtype) = '' then
        begin
          if Subtype = '/FileAttachment' then
            RecordRepair(Repairs, Page, Source.TextValue(Source.Key(Obj, '/NM')), 'type', 'File attachment comments were omitted');
          Continue;
        end;
        if Count >= MaxExchangeComments then raise EPdf.Create('The PDF has too many comments for one data exchange');
        if Count = Length(Rows) then SetLength(Rows, Max(32, Count * 2));
        Rows[Count].Source := Obj;
        Rows[Count].PageNumber := Page;
        Rows[Count].Name := Source.TextValue(Source.Key(Obj, '/NM'));
        Rows[Count].ReadName := Rows[Count].Name;
        if Rows[Count].ReadName = '' then
        begin
          if Source.ObjId(Obj) > 0 then Rows[Count].ReadName := 'object-' + IntToStr(Source.ObjId(Obj))
          else Rows[Count].ReadName := 'item-' + IntToStr(I + 1);
          Rows[Count].Name := 'comment-' + IntToStr(Page) + '-' + Rows[Count].ReadName;
        end;
        Rows[Count].Selected := (Requested.Count = 0) or
          (Requested.IndexOf(PageKey(Page, Rows[Count].ReadName)) >= 0);
        if Rows[Count].Selected and (Requested.Count > 0) then Seen.Add(PageKey(Page, Rows[Count].ReadName));
        Key := ObjectKey(Source, Obj);
        if Key <> '' then Refs.AddObject(Key, TObject(PtrInt(Count + 1)));
        Inc(Count);
      end;
    end;
    if Seen.Count <> Requested.Count then raise EPdf.Create('One or more selected comments could not be exported');
    Budget := AnnotationObjectBudget;
    for I := 0 to Count - 1 do Rows[I].ParentIndex :=
      FindObjectIndex(Source, Refs, Source.Key(Rows[I].Source, '/IRT'));
    for I := 0 to Count - 1 do
    begin
      if not Rows[I].Selected then
      begin
        Parent := Rows[I].ParentIndex;
        Depth := 0;
        while (Parent >= 0) and (Depth < 64) do
        begin
          if Rows[Parent].Selected then
          begin
            Rows[I].Selected := True;
            Break;
          end;
          Parent := Rows[Parent].ParentIndex;
          Inc(Depth);
        end;
      end;
      if not Rows[I].Selected then Continue;
      if not ValidRectangle(Source, Source.Key(Rows[I].Source, '/Rect')) then
      begin
        RecordRepair(Repairs, Rows[I].PageNumber, Rows[I].Name, 'geometry', 'The comment has an invalid rectangle');
        Continue;
      end;
      Annotation := Target.Indirect(Target.NewDict);
      CopyAnnotation(Source, Target, Rows[I].Source, Annotation, Rows[I].PageNumber, Rows[I].Name, Budget, Repairs);
      Target.Put(Annotation, '/Page', Target.NewInt(Rows[I].PageNumber - 1));
      Rows[I].Target := Annotation;
      Target.Add(Result, Annotation);
    end;
    for I := 0 to Count - 1 do
    begin
      J := Rows[I].ParentIndex;
      if (Rows[I].Target <> 0) and (J >= 0) and (J <> I) and (Rows[J].Target <> 0) then
        Target.Put(Rows[I].Target, '/IRT', Rows[J].Target);
    end;
  finally
    Seen.Free;
    Requested.Free;
    Refs.Free;
  end;
end;

function ImportAnnotations(Doc: TPdfDocument; Source: TQPdf; Items: TQObj;
  Repairs: TJSONArray; out Imported: Integer): TBytes;
var
  Target: TQPdf;
  Rows: array of TAnnotationTransfer;
  PageAnnotations: TQObjects;
  Existing, IncomingRefs, IncomingNames: TStringList;
  PageRef, Input, Ann, Parent, Popup, Linked: TQObj;
  Page, I, J, Position, N, Depth: Integer;
  Key, Name, Kind, ParentName: string;
  Budget: TAnnotationObjectBudget;
  PageOffset: Int64;

  function PageItems(Index: Integer): TQObj;
  var
    Obj: TQObj;
    K: Integer;
    Identifier: string;
  begin
    if PageAnnotations[Index - 1] <> 0 then Exit(PageAnnotations[Index - 1]);
    PageRef := Target.Page(Index);
    Result := Target.Key(PageRef, '/Annots');
    if not Target.IsArray(Result) then
    begin
      Result := Target.NewArray;
      Target.Put(PageRef, '/Annots', Result);
    end;
    if Target.Count(Result) > MaxExchangeComments then raise EPdf.Create('The target page has too many annotations');
    PageAnnotations[Index - 1] := Result;
    for K := 0 to Target.Count(Result) - 1 do
    begin
      Obj := Target.Item(Result, K);
      if AnnotationTag(Target.NameValue(Target.Key(Obj, '/Subtype'))) = '' then Continue;
      Identifier := Target.TextValue(Target.Key(Obj, '/NM'));
      if Identifier <> '' then Existing.AddObject(PageKey(Index, Identifier), TObject(PtrInt(Obj)));
    end;
  end;

  procedure ReplaceExisting(Obj, ArrayRef: TQObj);
  var
    OldPopup: TQObj;
    K: Integer;
    PropertyName: string;
  begin
    OldPopup := Target.Key(Obj, '/Popup');
    if Target.IsDict(OldPopup) then
      for K := Target.Count(ArrayRef) - 1 downto 0 do
        if Target.SameObject(Target.Item(ArrayRef, K), OldPopup) then Target.Erase(ArrayRef, K);
    for PropertyName in Target.Keys(Obj) do Target.Remove(Obj, PropertyName);
  end;

begin
  Doc.Require(pcComment);
  Imported := 0;
  N := Source.Count(Items);
  if N > MaxExchangeComments then raise EPdf.Create('The data file has too many comments');
  if N = 0 then Exit(Doc.Bytes);
  Target := nil;
  Existing := NewMap;
  IncomingRefs := nil;
  IncomingNames := nil;
  try
    IncomingRefs := NewMap;
    IncomingNames := NewMap;
    Target := Doc.OpenObjects;
    SetLength(Rows, N);
    SetLength(PageAnnotations, Target.PageCount);
    Budget := AnnotationObjectBudget;
    for I := 0 to High(Rows) do
    begin
      Rows[I].ParentIndex := -1;
      Input := Source.Item(Items, I);
      Kind := Source.NameValue(Source.Key(Input, '/Subtype'));
      Name := Source.TextValue(Source.Key(Input, '/NM'));
      if Length(Name) > 4096 then raise EPdf.Create('An annotation name is too long');
      if not Source.IsNumber(Source.Key(Input, '/Page')) then
      begin
        RecordRepair(Repairs, 0, Name, 'page', 'The comment has no page number');
        Continue;
      end;
      PageOffset := Source.IntegerValue(Source.Key(Input, '/Page'));
      if (PageOffset < 0) or (PageOffset >= Target.PageCount) then
      begin
        RecordRepair(Repairs, 0, Name, 'page', 'The comment’s page is outside the target document');
        Continue;
      end;
      Page := PageOffset + 1;
      if AnnotationTag(Kind) = '' then
      begin
        RecordRepair(Repairs, Page, Name, 'type', 'Unsupported comment type ' + Copy(Kind, 2, MaxInt));
        Continue;
      end;
      if not ValidRectangle(Source, Source.Key(Input, '/Rect')) then
      begin
        RecordRepair(Repairs, Page, Name, 'geometry', 'The comment has an invalid rectangle');
        Continue;
      end;
      if Name = '' then Name := NewId;
      Key := PageKey(Page, Name);
      if IncomingNames.IndexOf(Key) >= 0 then
      begin
        RecordRepair(Repairs, Page, Name, 'duplicate', 'More than one incoming comment has this name on the page');
        Continue;
      end;
      Ann := PageItems(Page);
      PageRef := Target.Page(Page);
      Position := Existing.IndexOf(Key);
      if Position >= 0 then
      begin
        Rows[I].Target := PtrInt(Existing.Objects[Position]);
        ReplaceExisting(Rows[I].Target, Ann);
      end
      else
      begin
        if Target.Count(Ann) >= MaxExchangeComments then raise EPdf.Create('The page annotation limit would be exceeded');
        Rows[I].Target := Target.Indirect(Target.NewDict);
        Target.Add(Ann, Rows[I].Target);
      end;
      Rows[I].Source := Input;
      Rows[I].Page := PageRef;
      Rows[I].PageNumber := Page;
      Rows[I].Name := Name;
      CopyAnnotation(Source, Target, Input, Rows[I].Target, Page, Name, Budget, Repairs);
      Target.Put(Rows[I].Target, '/P', PageRef);
      Popup := Target.Key(Rows[I].Target, '/Popup');
      if Target.IsDict(Popup) then
      begin
        if Target.Count(Ann) >= MaxExchangeComments then raise EPdf.Create('The page annotation limit would be exceeded');
        Target.Put(Popup, '/P', PageRef);
        Target.Add(Ann, Popup);
      end;
      IncomingNames.AddObject(Key, TObject(PtrInt(I + 1)));
      Key := ObjectKey(Source, Input);
      if Key <> '' then IncomingRefs.AddObject(Key, TObject(PtrInt(I + 1)));
      Inc(Imported);
    end;
    for I := 0 to High(Rows) do
    begin
      if Rows[I].Target = 0 then Continue;
      Parent := Source.Key(Rows[I].Source, '/IRT');
      if Source.IsDict(Parent) then ParentName := Source.TextValue(Source.Key(Parent, '/NM'))
      else ParentName := Source.TextValue(Source.Key(Rows[I].Source, '/PCReplyTo'));
      J := FindObjectIndex(Source, IncomingRefs, Parent);
      Key := PageKey(Rows[I].PageNumber, ParentName);
      if (J < 0) and (ParentName <> '') then
      begin
        Position := IncomingNames.IndexOf(Key);
        if Position >= 0 then J := PtrInt(IncomingNames.Objects[Position]) - 1;
      end;
      Rows[I].ReadName := ParentName;
      Rows[I].ParentIndex := J;
    end;
    for I := 0 to High(Rows) do
    begin
      if Rows[I].Target = 0 then Continue;
      J := Rows[I].ParentIndex;
      Linked := 0;
      if J >= 0 then
      begin
        Position := J;
        Depth := 0;
        while (Position >= 0) and (Position <> I) and (Depth < 64) do
        begin
          Position := Rows[Position].ParentIndex;
          Inc(Depth);
        end;
        if Position < 0 then Linked := Rows[J].Target
        else RecordRepair(Repairs, Rows[I].PageNumber, Rows[I].Name, 'thread', 'The reply chain is cyclic or too deep');
      end
      else if Rows[I].ReadName <> '' then
      begin
        Position := Existing.IndexOf(PageKey(Rows[I].PageNumber, Rows[I].ReadName));
        if Position >= 0 then Linked := PtrInt(Existing.Objects[Position])
        else RecordRepair(Repairs, Rows[I].PageNumber, Rows[I].Name, 'thread', 'The reply’s parent could not be found');
      end;
      if Linked <> 0 then Target.Put(Rows[I].Target, '/IRT', Linked);
    end;
    if Imported > 0 then Result := Target.Edited else Result := Doc.Bytes;
  finally
    IncomingNames.Free;
    IncomingRefs.Free;
    Existing.Free;
    Target.Free;
  end;
end;

function XmlNumbers(Q: TQPdf; const Text: string; Limit: Integer): TQObj;
var
  Entries: TStringArray;
  Value: string;
  Number: Double;
  Settings: TFormatSettings;
begin
  Result := Q.NewArray;
  if Trim(Text) = '' then Exit;
  Entries := Text.Split([',', ';']);
  if Length(Entries) > Limit then raise EPdf.Create('Annotation coordinates exceed their count limit');
  Settings := DefaultFormatSettings;
  Settings.DecimalSeparator := '.';
  for Value in Entries do
  begin
    if not TryStrToFloat(Trim(Value), Number, Settings) or IsNan(Number) or IsInfinite(Number) or
      (Abs(Number) > 10000000) then raise EPdf.Create('Invalid numeric annotation attribute');
    Q.Add(Result, Q.NewNumber(Number));
  end;
end;

function HtmlColor(Q: TQPdf; const Text: string): TQObj;
var
  Color: LongWord;
begin
  if (Length(Text) <> 7) or (Text[1] <> '#') or
    not TryStrToDWord('$' + Copy(Text, 2, 6), Color) then raise EPdf.Create('Invalid annotation colour');
  Result := Q.NewArray;
  Q.Add(Result, Q.NewNumber(((Color shr 16) and 255) / 255));
  Q.Add(Result, Q.NewNumber(((Color shr 8) and 255) / 255));
  Q.Add(Result, Q.NewNumber((Color and 255) / 255));
end;

function FlagsFromXml(const Text: string): Integer;
var
  Name: string;
  I: Integer;
begin
  if not TryStrToInt(Text, Result) then
  begin
    Result := 0;
    for Name in Text.Split([',']) do
      for I := Low(FlagNames) to High(FlagNames) do
        if SameText(Trim(Name), FlagNames[I]) then Result := Result or (1 shl I);
  end;
end;

procedure ReadXfdfAnnotations(Q: TQPdf; Section: TDOMNode; Items: TQObj; Repairs: TJSONArray);
var
  Node: TDOMNode;
  Budget: TAnnotationObjectBudget;
  PageOffset: Integer;
  Name: string;

  procedure ReadAnnotation(Element: TDOMNode);
  var
    Annot, Bounds, Values, Ink, Border, Popup: TQObj;
    Child, Gesture: TDOMNode;
    Kind, Key, Value, Other, Tag, ParentName: string;
    Xml: TMemoryStream;
    Rich: RawByteString;
    I, K: Integer;
    BeforeAppearance: TAnnotationObjectBudget;

    procedure AttributeNumbers(const Attribute: DOMString; const PdfKey: string; Limit: Integer);
    var
      Text: string;
    begin
      Text := XmlAttribute(Element, Attribute);
      if Text <> '' then Q.Put(Annot, PdfKey, XmlNumbers(Q, Text, Limit));
    end;

    procedure NumericAttribute(Dict: TQObj; const Attribute: DOMString; const PdfKey: string);
    var
      Text: string;
      ArrayObj: TQObj;
    begin
      Text := XmlAttribute(Element, Attribute);
      if Text = '' then Exit;
      ArrayObj := XmlNumbers(Q, Text, 1);
      Q.Put(Dict, PdfKey, Q.Item(ArrayObj, 0));
    end;

  begin
    Name := XmlAttribute(Element, 'name');
    PageOffset := -1;
    Value := XmlAttribute(Element, 'page');
    if not TryStrToInt(Value, PageOffset) or (PageOffset < 0) or (PageOffset > 1000000) then
      raise EPdf.Create('Invalid XFDF comment page');
    Kind := AnnotationSubtype(UTF8Encode(XmlLocalName(Element)));
    if Kind = '' then
    begin
      RecordRepair(Repairs, PageOffset + 1, Name, 'type', 'Unsupported XFDF annotation ' + UTF8Encode(XmlLocalName(Element)));
      Exit;
    end;
    Annot := Q.Indirect(Q.NewDict);
    Q.Put(Annot, '/Subtype', Q.NewName(Kind));
    Q.Put(Annot, '/Page', Q.NewInt(PageOffset));
    Bounds := XmlNumbers(Q, XmlAttribute(Element, 'rect'), 4);
    if not ValidRectangle(Q, Bounds) then raise EPdf.Create('XFDF annotation needs four rectangle coordinates');
    Q.Put(Annot, '/Rect', Bounds);
    for I := Low(TextAttributes) to High(TextAttributes) do
    begin
      Value := XmlAttribute(Element, UnicodeString(TextAttributes[I].Attribute));
      if Value <> '' then Q.Put(Annot, TextAttributes[I].Key, Q.NewText(Value));
    end;
    for I := Low(NameAttributes) to High(NameAttributes) do
    begin
      Value := XmlAttribute(Element, UnicodeString(NameAttributes[I].Attribute));
      if (Value = '') and (NameAttributes[I].Key = '/IT') then Value := XmlAttribute(Element, 'IT');
      if Value <> '' then Q.Put(Annot, NameAttributes[I].Key, Q.NewName('/' + Value));
    end;
    ParentName := XmlAttribute(Element, 'inreplyto');
    if ParentName <> '' then
    begin
      Q.Put(Annot, '/PCReplyTo', Q.NewText(ParentName));
      if not Q.Has(Annot, '/RT') then Q.Put(Annot, '/RT', Q.NewName('/R'));
    end;
    Value := XmlAttribute(Element, 'flags');
    if Value <> '' then Q.Put(Annot, '/F', Q.NewInt(FlagsFromXml(Value)));
    Value := XmlAttribute(Element, 'color');
    if Value <> '' then Q.Put(Annot, '/C', HtmlColor(Q, Value));
    Value := XmlAttribute(Element, 'interior-color');
    if Value <> '' then Q.Put(Annot, '/IC', HtmlColor(Q, Value));
    NumericAttribute(Annot, 'opacity', '/CA');
    NumericAttribute(Annot, 'rotation', '/Rotate');
    NumericAttribute(Annot, 'justification', '/Q');
    NumericAttribute(Annot, 'leaderLength', '/LL');
    NumericAttribute(Annot, 'leaderExtend', '/LLE');
    NumericAttribute(Annot, 'leaderOffset', '/LLO');
    AttributeNumbers('coords', '/QuadPoints', 32768);
    AttributeNumbers('callout', '/CL', 6);
    AttributeNumbers('fringe', '/RD', 4);
    Value := XmlAttribute(Element, 'start');
    Other := XmlAttribute(Element, 'end');
    if (Value <> '') and (Other <> '') then Q.Put(Annot, '/L', XmlNumbers(Q, Value + ',' + Other, 4));
    Value := XmlAttribute(Element, 'head');
    Other := XmlAttribute(Element, 'tail');
    if (Value <> '') or (Other <> '') then
    begin
      if Value = '' then Value := 'None';
      if Other = '' then Other := 'None';
      if Kind = '/FreeText' then Values := Q.NewName('/' + Value)
      else
      begin
        Values := Q.NewArray;
        Q.Add(Values, Q.NewName('/' + Value));
        Q.Add(Values, Q.NewName('/' + Other));
      end;
      Q.Put(Annot, '/LE', Values);
    end;
    Border := Q.NewDict;
    NumericAttribute(Border, 'width', '/W');
    Value := XmlAttribute(Element, 'style');
    if Value <> '' then
    begin
      case LowerCase(Value) of
        'solid': Value := 'S';
        'dash', 'dashed': Value := 'D';
        'bevel', 'beveled': Value := 'B';
        'inset': Value := 'I';
        'underline': Value := 'U';
      end;
      Q.Put(Border, '/S', Q.NewName('/' + Value));
    end;
    Value := XmlAttribute(Element, 'dashes');
    if Value <> '' then Q.Put(Border, '/D', XmlNumbers(Q, Value, 16));
    if Length(Q.Keys(Border)) > 0 then Q.Put(Annot, '/BS', Border);
    Child := Element.FirstChild;
    while Child <> nil do
    begin
      if Child.NodeType = ELEMENT_NODE then
      begin
        Tag := UTF8Encode(XmlLocalName(Child));
        case Tag of
          'contents', 'defaultappearance', 'defaultstyle', 'overlaytext':
            begin
              case Tag of
                'contents': Key := '/Contents';
                'defaultappearance': Key := '/DA';
                'defaultstyle': Key := '/DS';
                else Key := '/OverlayText';
              end;
              Q.Put(Annot, Key, Q.NewText(UTF8Encode(Child.TextContent)));
            end;
          'contents-richtext':
            begin
              Gesture := Child.FirstChild;
              while (Gesture <> nil) and (Gesture.NodeType <> ELEMENT_NODE) do Gesture := Gesture.NextSibling;
              if Gesture = nil then Rich := UTF8Encode(Child.TextContent)
              else
              begin
                Xml := TMemoryStream.Create;
                try
                  WriteXML(Gesture, Xml);
                  SetString(Rich, PAnsiChar(Xml.Memory), Xml.Size);
                finally
                  Xml.Free;
                end;
              end;
              Q.Put(Annot, '/RC', Q.NewText(Rich));
              if not Q.Has(Annot, '/Contents') then Q.Put(Annot, '/Contents',
                Q.NewText(UTF8Encode(Child.TextContent)));
            end;
          'vertices': Q.Put(Annot, '/Vertices', XmlNumbers(Q, UTF8Encode(Child.TextContent), 100000));
          'inklist':
            begin
              Ink := Q.NewArray;
              Gesture := Child.FirstChild;
              while Gesture <> nil do
              begin
                if (Gesture.NodeType = ELEMENT_NODE) and (XmlLocalName(Gesture) = 'gesture') then
                begin
                  if Q.Count(Ink) >= 1000 then raise EPdf.Create('XFDF ink has too many gestures');
                  Values := XmlNumbers(Q, UTF8Encode(Gesture.TextContent), 100000);
                  if Odd(Q.Count(Values)) or (Q.Count(Values) < 4) then raise EPdf.Create('Invalid XFDF ink gesture');
                  Q.Add(Ink, Values);
                end;
                Gesture := Gesture.NextSibling;
              end;
              Q.Put(Annot, '/InkList', Ink);
            end;
          'popup':
            begin
              Bounds := XmlNumbers(Q, XmlAttribute(Child, 'rect'), 4);
              if not ValidRectangle(Q, Bounds) then raise EPdf.Create('XFDF popup needs four rectangle coordinates');
              Popup := Q.Indirect(Q.NewDict);
              Q.Put(Popup, '/Rect', Bounds);
              Value := LowerCase(XmlAttribute(Child, 'open'));
              K := Ord((Value = 'yes') or (Value = 'true'));
              Q.Put(Popup, '/Open', qpdf_oh_new_bool(Q.Handle, K));
              Q.Put(Annot, '/Popup', Popup);
            end;
          'appearance':
            if Kind <> '/Redact' then
            begin
              BeforeAppearance := Budget;
              try
                Q.Put(Annot, '/AP', DecodeAnnotationAppearance(Q, UTF8Encode(Child.TextContent), Budget));
              except
                on E: Exception do
                begin
                  Budget := BeforeAppearance;
                  RecordRepair(Repairs, PageOffset + 1, Name, 'appearance', E.Message);
                end;
              end;
            end;
        end;
      end;
      Child := Child.NextSibling;
    end;
    Q.Add(Items, Annot);
  end;

begin
  Budget := AnnotationObjectBudget;
  Node := Section.FirstChild;
  while Node <> nil do
  begin
    if Node.NodeType = ELEMENT_NODE then
    begin
      if Q.Count(Items) >= MaxExchangeComments then raise EPdf.Create('The XFDF contains too many annotations');
      try
        ReadAnnotation(Node);
      except
        on E: EPdf do RecordRepair(Repairs, PageOffset + 1, Name, 'annotation', E.Message);
      end;
    end;
    Node := Node.NextSibling;
  end;
end;

procedure WriteXfdfAnnotations(Q: TQPdf; Items: TQObj; Buffer: TMemoryStream; Repairs: TJSONArray);
var
  Annot, Value, Border, Popup, Parent: TQObj;
  I, J, N, Flags, Page: Integer;
  Tag, Text, Style, Name: string;
  Encoded: RawByteString;

  procedure Write(const Data: RawByteString);
  begin
    if Buffer.Size + Length(Data) > MaxProtocolBytes then raise EPdf.Create('XFDF exceeds the export size limit');
    if Data <> '' then Buffer.WriteBuffer(Data[1], Length(Data));
  end;

  procedure Attribute(const LabelText, Data: string);
  begin
    Write(' ' + LabelText + '="' + XmlEscape(Data, True) + '"');
  end;

  function Numbers(Obj: TQObj; First, After: Integer; Pairs: Boolean = False): string;
  var
    K: Integer;
    Stream: TStringStream;
  begin
    Stream := TStringStream.Create('');
    try
      for K := First to After - 1 do
      begin
        if K > First then
          if Pairs and not Odd(K - First) then Stream.WriteString(';') else Stream.WriteString(',');
        Stream.WriteString(PdfNumber(Q.NumberValue(Q.Item(Obj, K))));
      end;
      Result := Stream.DataString;
    finally
      Stream.Free;
    end;
  end;

  procedure Numeric(Dict: TQObj; const Key, LabelText: string);
  var
    Num: TQObj;
  begin
    Num := Q.Key(Dict, Key);
    if Q.IsNumber(Num) then Attribute(LabelText, PdfNumber(Q.NumberValue(Num)));
  end;

  procedure NumericList(Dict: TQObj; const Key, LabelText: string);
  var
    List: TQObj;
  begin
    List := Q.Key(Dict, Key);
    if Q.Count(List) > 0 then Attribute(LabelText, Numbers(List, 0, Q.Count(List)));
  end;

  function HexColor(Obj: TQObj): string;
  var
    Red, Green, Blue, Black: Double;

    function Hex(Value: Double): string;
    begin
      Result := IntToHex(Round(EnsureRange(Value, Double(0), Double(1)) * 255), 2);
    end;

  begin
    case Q.Count(Obj) of
      1:
        begin
          Red := Q.NumberValue(Q.Item(Obj, 0));
          Green := Red;
          Blue := Red;
        end;
      3:
        begin
          Red := Q.NumberValue(Q.Item(Obj, 0));
          Green := Q.NumberValue(Q.Item(Obj, 1));
          Blue := Q.NumberValue(Q.Item(Obj, 2));
        end;
      4:
        begin
          Black := Q.NumberValue(Q.Item(Obj, 3));
          Red := (1 - Q.NumberValue(Q.Item(Obj, 0))) * (1 - Black);
          Green := (1 - Q.NumberValue(Q.Item(Obj, 1))) * (1 - Black);
          Blue := (1 - Q.NumberValue(Q.Item(Obj, 2))) * (1 - Black);
        end;
      else Exit('');
    end;
    Result := '#' + Hex(Red) + Hex(Green) + Hex(Blue);
  end;

  procedure WriteTextChild(const Key, ChildTag: string);
  var
    TextValue: TQObj;
  begin
    TextValue := Q.Key(Annot, Key);
    if Q.IsString(TextValue) then Write('<' + ChildTag + '>' + XmlEscape(Q.TextValue(TextValue)) + '</' + ChildTag + '>');
  end;

begin
  Write('<annots>'#10);
  for I := 0 to Q.Count(Items) - 1 do
  begin
    Annot := Q.Item(Items, I);
    Tag := AnnotationTag(Q.NameValue(Q.Key(Annot, '/Subtype')));
    if Tag = '' then Continue;
    Page := Q.IntegerValue(Q.Key(Annot, '/Page'));
    Name := Q.TextValue(Q.Key(Annot, '/NM'));
    Write('<' + Tag);
    Attribute('page', IntToStr(Page));
    NumericList(Annot, '/Rect', 'rect');
    for J := Low(TextAttributes) to High(TextAttributes) do
    begin
      Text := Q.TextValue(Q.Key(Annot, TextAttributes[J].Key));
      if Text <> '' then Attribute(TextAttributes[J].Attribute, Text);
    end;
    for J := Low(NameAttributes) to High(NameAttributes) do
    begin
      Text := Q.TextValue(Q.Key(Annot, NameAttributes[J].Key));
      if Text <> '' then Attribute(NameAttributes[J].Attribute, Text);
    end;
    Parent := Q.Key(Annot, '/IRT');
    Text := Q.TextValue(Q.Key(Parent, '/NM'));
    if Text <> '' then Attribute('inreplyto', Text);
    Flags := Q.IntegerValue(Q.Key(Annot, '/F')) and $3FF;
    Text := '';
    for J := Low(FlagNames) to High(FlagNames) do
      if (Flags and (1 shl J)) <> 0 then
      begin
        if Text <> '' then Text := Text + ',';
        Text := Text + FlagNames[J];
      end;
    if Text <> '' then Attribute('flags', Text);
    Text := HexColor(Q.Key(Annot, '/C'));
    if Text <> '' then Attribute('color', Text);
    Text := HexColor(Q.Key(Annot, '/IC'));
    if Text <> '' then Attribute('interior-color', Text);
    Numeric(Annot, '/CA', 'opacity');
    Numeric(Annot, '/Rotate', 'rotation');
    Numeric(Annot, '/Q', 'justification');
    Numeric(Annot, '/LL', 'leaderLength');
    Numeric(Annot, '/LLE', 'leaderExtend');
    Numeric(Annot, '/LLO', 'leaderOffset');
    NumericList(Annot, '/QuadPoints', 'coords');
    NumericList(Annot, '/CL', 'callout');
    NumericList(Annot, '/RD', 'fringe');
    Value := Q.Key(Annot, '/L');
    if Q.Count(Value) = 4 then
    begin
      Attribute('start', Numbers(Value, 0, 2));
      Attribute('end', Numbers(Value, 2, 4));
    end;
    Value := Q.Key(Annot, '/LE');
    if Q.Count(Value) = 2 then
    begin
      Attribute('head', Q.TextValue(Q.Item(Value, 0)));
      Attribute('tail', Q.TextValue(Q.Item(Value, 1)));
    end
    else if Q.IsName(Value) then Attribute('head', Q.TextValue(Value));
    Border := Q.Key(Annot, '/BS');
    Numeric(Border, '/W', 'width');
    NumericList(Border, '/D', 'dashes');
    Style := Q.TextValue(Q.Key(Border, '/S'));
    if Style <> '' then Attribute('style', Style);
    Write('>');
    WriteTextChild('/Contents', 'contents');
    WriteTextChild('/RC', 'contents-richtext');
    WriteTextChild('/DA', 'defaultappearance');
    WriteTextChild('/DS', 'defaultstyle');
    WriteTextChild('/OverlayText', 'overlaytext');
    Value := Q.Key(Annot, '/Vertices');
    if Q.Count(Value) > 0 then Write('<vertices>' + Numbers(Value, 0, Q.Count(Value), True) + '</vertices>');
    Value := Q.Key(Annot, '/InkList');
    if Q.Count(Value) > 0 then
    begin
      Write('<inklist>');
      for J := 0 to Q.Count(Value) - 1 do
      begin
        N := Q.Count(Q.Item(Value, J));
        Write('<gesture>' + Numbers(Q.Item(Value, J), 0, N, True) + '</gesture>');
      end;
      Write('</inklist>');
    end;
    Popup := Q.Key(Annot, '/Popup');
    if ValidRectangle(Q, Q.Key(Popup, '/Rect')) then
    begin
      Write('<popup');
      Attribute('page', IntToStr(Page));
      NumericList(Popup, '/Rect', 'rect');
      Text := 'no';
      Value := Q.Key(Popup, '/Open');
      if (Value <> 0) and (qpdf_oh_is_bool(Q.Handle, Value) <> 0) and
        (qpdf_oh_get_bool_value(Q.Handle, Value) <> 0) then Text := 'yes';
      Attribute('open', Text);
      Write('/>');
    end;
    if Tag <> 'redact' then
    begin
      Encoded := '';
      try
        Encoded := EncodeAnnotationAppearance(Q, Annot, (MaxProtocolBytes - Buffer.Size - 32) * 3 div 4);
      except
        on E: EPdf do RecordRepair(Repairs, Page + 1, Name, 'appearance', E.Message);
      end;
      if Encoded <> '' then Write('<appearance>' + Encoded + '</appearance>');
    end;
    Write('</' + Tag + '>'#10);
  end;
  Write('</annots>'#10);
end;

end.
