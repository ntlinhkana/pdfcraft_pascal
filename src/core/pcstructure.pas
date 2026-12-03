unit pcstructure;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fpjson, pcbase, pcdocument;

function EditBookmarks(Doc: TPdfDocument; const Operation, Title: string;
  Item, Parent, Page: Integer): TBytes;
function AddAttachment(Doc: TPdfDocument; const Name, Description: string; const Data: TBytes): TBytes;
function RemoveAttachment(Doc: TPdfDocument; const Name: string): TBytes;
function SetDocumentLanguage(Doc: TPdfDocument; const Language: string): TBytes;
function AccessibilityChecks(Doc: TPdfDocument): TJSONObject;
function FixAccessibility(Doc: TPdfDocument; const Rule, Value, FileName: string;
  out EditName: string): TBytes;
function AccessibilityRuleStatus(Doc: TPdfDocument; const Rule: string): string;
function AccessibilityFigures(Doc: TPdfDocument): TJSONObject;
function SetFigureAltText(Doc: TPdfDocument; Number: Integer; const Text: string): TBytes;
function SanitizePdf(Doc: TPdfDocument; Metadata, Attachments, Actions: Boolean): TBytes;
function ComparePdf(Left, Right: TPdfDocument; Raster, Text: Boolean; MaxPagePairs: Integer;
  CancelEvent: THandle = 0; const SelectedPages: TIntArray = nil): TJSONObject;

implementation

uses Classes, Types, Windows, Math, FGL, pcpages, pcedits, pcqpdf, pcqpdfapi, pccomparetext, pcgeometry,
  pcfieldedit, pcformtags;

type
  TSeenObjects = specialize TFPGMap<Int64, Boolean>;
  TPageNumbers = specialize TFPGMap<Int64, Integer>;
  TFigureTag = record
    ObjectRef, PageRef: TQObj;
  end;
  TFigureTags = array of TFigureTag;

function NoteId(Q: TQPdf; Obj: TQObj): Int64;
begin
  Result := (Int64(Q.ObjId(Obj)) shl 32) or LongWord(Q.ObjGen(Obj));
end;

function FigureRole(Q: TQPdf; RoleMap, Node: TQObj): Boolean;
var
  Role: string;
  I: Integer;
begin
  Role := Q.NameValue(Q.Key(Node, '/S'));
  for I := 0 to 63 do
  begin
    if Role = '/Figure' then Exit(True);
    if Role = '' then Exit(False);
    Role := Q.NameValue(Q.Key(RoleMap, Role));
  end;
  Result := False;
end;

function FigureTags(Q: TQPdf): TFigureTags;
var
  Root, RoleMap: TQObj;
  Seen: TSeenObjects;
  Count, Budget: Integer;

  procedure Visit(Node, ParentPage: TQObj; Depth: Integer);
  var
    Ident: Int64;
    Candidate, Child: TQObj;
    I: Integer;
  begin
    if not (Q.IsDict(Node) or Q.IsArray(Node)) then Exit;
    Dec(Budget);
    if (Depth > 64) or (Budget < 0) then raise EPdf.Create('The structure tree exceeds the inspection limit');
    Ident := NoteId(Q, Node);
    if Ident <> 0 then
    begin
      if Seen.IndexOf(Ident) >= 0 then Exit;
      Seen.Add(Ident, True);
    end;
    if Q.IsArray(Node) then
    begin
      for I := 0 to Q.Count(Node) - 1 do Visit(Q.Item(Node, I), ParentPage, Depth + 1);
      Exit;
    end;
    Candidate := Q.Key(Node, '/Pg');
    if Q.ObjId(Candidate) > 0 then ParentPage := Candidate;
    Child := Q.Key(Node, '/K');
    if (Ident <> 0) and FigureRole(Q, RoleMap, Node) then
    begin
      if Count >= 30000 then raise EPdf.Create('The document contains too many figures to list');
      if Count = Length(Result) then SetLength(Result, Max(32, Count * 2));
      Result[Count].ObjectRef := Node;
      Result[Count].PageRef := ParentPage;
      if Q.IsNull(ParentPage) and Q.IsDict(Child) then Result[Count].PageRef := Q.Key(Child, '/Pg');
      Inc(Count);
    end;
    Visit(Child, ParentPage, Depth + 1);
  end;

begin
  Result := nil;
  Root := Q.Key(Q.Root, '/StructTreeRoot');
  if not Q.IsDict(Root) then Exit;
  RoleMap := Q.Key(Root, '/RoleMap');
  Budget := 100000;
  Count := 0;
  Seen := TSeenObjects.Create;
  try
    Seen.Sorted := True;
    Visit(Q.Key(Root, '/K'), Q.Key(Root, '/Pg'), 0);
    SetLength(Result, Count);
  finally
    Seen.Free;
  end;
end;

function EditBookmarks(Doc: TPdfDocument; const Operation, Title: string;
  Item, Parent, Page: Integer): TBytes;
var
  Q: TQPdf;
  Nodes: TQObjects;
  Root, Outlines, B, ParentObj, Previous, Following: TQObj;
  Used, Budget: Integer;

  procedure Gather(First: TQObj; Depth: Integer);
  begin
    while Q.IsDict(First) do
    begin
      if (Depth > 64) or (Used >= 30000) then raise EPdf.Create('Bookmark tree exceeds supported limits');
      if Used = Length(Nodes) then SetLength(Nodes, Min(30000, Max(32, Used * 2)));
      Nodes[Used] := First;
      Inc(Used);
      Gather(Q.Key(First, '/First'), Depth + 1);
      First := Q.Key(First, '/Next');
    end;
  end;

  function ResetCount(Parent: TQObj; Depth: Integer): Integer;
  var
    Item, Child: TQObj;
    Count: Integer;
    Closed: Boolean;
  begin
    Result := 0;
    Child := Q.Key(Parent, '/First');
    while Q.IsDict(Child) do
    begin
      if (Depth > 64) or (Budget <= 0) then raise EPdf.Create('Bookmark tree exceeds supported limits');
      Dec(Budget);
      Item := Child;
      Closed := Q.IntegerValue(Q.Key(Item, '/Count')) < 0;
      Count := ResetCount(Item, Depth + 1);
      if Count <> 0 then
      begin
        if Closed then Q.Put(Item, '/Count', Q.NewInt(-Count))
        else Q.Put(Item, '/Count', Q.NewInt(Count));
      end
      else Q.Remove(Item, '/Count');
      Inc(Result);
      if not Closed then Inc(Result, Count);
      Child := Q.Key(Child, '/Next');
    end;
  end;

begin
  Doc.Require(pcAssemble);
  if (Length(Title) > 65536) or (Pos(#0, Title) <> 0) then raise EPdf.Create('Bookmark title is too long');
  Q := Doc.OpenObjects;
  try
    Root := Q.Root;
    Outlines := Q.Key(Root, '/Outlines');
    if not Q.IsDict(Outlines) then
    begin
      Outlines := OutlineRoot(Q);
      Q.Put(Root, '/Outlines', Outlines);
    end;
    Used := 0;
    Gather(Q.Key(Outlines, '/First'), 0);
    case Operation of
      'add':
        begin
          if (Parent < 0) or (Parent > Used) or (Trim(Title) = '') or (Page < 1) then
            raise EPdf.Create('Provide a title, page, and optional parent bookmark');
          ParentObj := Outlines;
          if Parent > 0 then ParentObj := Nodes[Parent - 1];
          B := Q.Indirect(Q.NewDict);
          Q.Put(B, '/Title', Q.NewText(Title));
          Q.Put(B, '/Dest', PageDestination(Q, Q.Page(Page)));
          AppendOutline(Q, ParentObj, B);
        end;
      'edit':
        begin
          if (Item < 1) or (Item > Used) then raise EPdf.Create('Bookmark number is out of range');
          if (Title = '') and (Page = 0) then Exit(Doc.Bytes);
          B := Nodes[Item - 1];
          if Title <> '' then Q.Put(B, '/Title', Q.NewText(Title));
          if Page > 0 then
          begin
            Q.Remove(B, '/A');
            Q.Put(B, '/Dest', PageDestination(Q, Q.Page(Page)));
          end;
        end;
      'delete':
        begin
          if (Item < 1) or (Item > Used) then raise EPdf.Create('Bookmark number is out of range');
          B := Nodes[Item - 1];
          ParentObj := Q.Key(B, '/Parent');
          Previous := Q.Key(B, '/Prev');
          Following := Q.Key(B, '/Next');
          if not Q.IsDict(ParentObj) then raise EPdf.Create('Bookmark has no valid parent');
          if Q.IsDict(Previous) then
          begin
            if Q.IsDict(Following) then Q.Put(Previous, '/Next', Following)
            else Q.Remove(Previous, '/Next');
          end
          else if Q.IsDict(Following) then Q.Put(ParentObj, '/First', Following)
          else Q.Remove(ParentObj, '/First');
          if Q.IsDict(Following) then
          begin
            if Q.IsDict(Previous) then Q.Put(Following, '/Prev', Previous)
            else Q.Remove(Following, '/Prev');
          end
          else if Q.IsDict(Previous) then Q.Put(ParentObj, '/Last', Previous)
          else Q.Remove(ParentObj, '/Last');
        end;
      else raise EPdf.Create('Unknown bookmark edit');
    end;
    Budget := 30000;
    Q.Put(Outlines, '/Count', Q.NewInt(ResetCount(Outlines, 0)));
    if not Q.Has(Outlines, '/First') then Q.Remove(Root, '/Outlines');
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function AddAttachment(Doc: TPdfDocument; const Name, Description: string; const Data: TBytes): TBytes;
var
  Q: TQPdf;
  Tree: TStringList;
  Stream, StreamDict, Params, Spec, FileDict: TQObj;
  C: Char;
begin
  Doc.Require(pcModify);
  if (Name = '') or (Length(Name) > 4096) or (Length(Description) > 16384) or
    (Length(Data) > 128 * 1024 * 1024) then raise EPdf.Create('Invalid attachment name or size');
  for C in Name do if C in [#0..#31, '/', '\', ':'] then raise EPdf.Create('Attachment requires a basename');
  Q := Doc.OpenObjects;
  Tree := nil;
  try
    Tree := NameTree(Q, '/EmbeddedFiles');
    if Tree.IndexOf(Name) >= 0 then raise EPdf.Create('An attachment already has this name');
    Stream := Q.NewStream(BytesString(Data));
    StreamDict := qpdf_oh_get_dict(Q.Handle, Stream);
    Q.Put(StreamDict, '/Type', Q.NewName('/EmbeddedFile'));
    Params := Q.NewDict;
    Q.Put(Params, '/Size', Q.NewInt(Length(Data)));
    Q.Put(StreamDict, '/Params', Params);
    Spec := Q.Indirect(Q.NewDict);
    Q.Put(Spec, '/Type', Q.NewName('/Filespec'));
    Q.Put(Spec, '/F', Q.NewText(Name));
    Q.Put(Spec, '/UF', Q.NewText(Name));
    if Description <> '' then Q.Put(Spec, '/Desc', Q.NewText(Description));
    FileDict := Q.NewDict;
    Q.Put(FileDict, '/F', Stream);
    Q.Put(FileDict, '/UF', Stream);
    Q.Put(Spec, '/EF', FileDict);
    Tree.AddObject(Name, TObject(PtrUInt(Spec)));
    WriteNameTree(Q, '/EmbeddedFiles', Tree);
    if string(qpdf_get_pdf_version(Q.Handle)) < '1.7' then Q.Put(Q.Root, '/Version', Q.NewName('/1.7'));
    Result := Q.Edited;
  finally
    Tree.Free;
    Q.Free;
  end;
end;

function RemoveAttachment(Doc: TPdfDocument; const Name: string): TBytes;
var
  Q: TQPdf;
  Tree: TStringList;
  Index: Integer;
  Spec, AF: TQObj;
begin
  Doc.Require(pcModify);
  Q := Doc.OpenObjects;
  Tree := nil;
  try
    Tree := NameTree(Q, '/EmbeddedFiles');
    Index := Tree.IndexOf(Name);
    if Index < 0 then raise EPdf.Create('The attachment was not found');
    Spec := TQObj(PtrUInt(Tree.Objects[Index]));
    Tree.Delete(Index);
    AF := Q.Key(Q.Root, '/AF');
    for Index := Q.Count(AF) - 1 downto 0 do
      if Q.SameObject(Spec, Q.Item(AF, Index)) then Q.Erase(AF, Index);
    WriteNameTree(Q, '/EmbeddedFiles', Tree);
    Result := Q.Edited;
  finally
    Tree.Free;
    Q.Free;
  end;
end;

function SetDocumentLanguage(Doc: TPdfDocument; const Language: string): TBytes;
var
  Q: TQPdf;
  Root: TQObj;
  C: Char;
begin
  Doc.Require(pcModify);
  if Length(Language) > 63 then raise EPdf.Create('The language tag is too long');
  for C in Language do
    if not (C in ['A'..'Z', 'a'..'z', '0'..'9', '-']) then
      raise EPdf.Create('Use a BCP 47 tag such as en or ja-JP');
  if (Language <> '') and (not (Language[1] in ['A'..'Z', 'a'..'z']) or
    (Language[Length(Language)] = '-') or (Pos('--', Language) > 0)) then
    raise EPdf.Create('The language tag is invalid');
  Q := Doc.OpenObjects;
  try
    Root := Q.Root;
    if Q.TextValue(Q.Key(Root, '/Lang')) = Language then Exit(Doc.Bytes);
    if Language = '' then Q.Remove(Root, '/Lang')
    else Q.Put(Root, '/Lang', Q.NewText(Language));
    Result := SaveObjects(Doc, Q, TQObjects.Create(Root));
  finally
    Q.Free;
  end;
end;

function PagesWithoutStructureOrder(Q: TQPdf): Integer;
var
  I: Integer;
  Page: TQObj;
begin
  Result := 0;
  for I := 1 to Q.PageCount do
  begin
    Page := Q.Page(I);
    if (Q.Count(Q.Key(Page, '/Annots')) > 0) and (Q.NameValue(Q.Key(Page, '/Tabs')) <> '/S') then
      Inc(Result);
  end;
end;

function FixAccessibility(Doc: TPdfDocument; const Rule, Value, FileName: string;
  out EditName: string): TBytes;
var
  Text, Extension: string;
  Fields: TStringList;
  Pages: TIntArray;
  I: Integer;
begin
  Text := Trim(Value);
  case Rule of
    'primary-language':
      begin
        if Text = '' then raise EPdf.Create('Enter the document language, for example en-US');
        EditName := 'Change initial view';
        Result := SetDocumentLanguage(Doc, Text);
      end;
    'title':
      begin
        EditName := 'Set document title';
        if Text = '' then Text := Doc.Metadata('Title');
        if Trim(Text) = '' then
        begin
          Text := FileName;
          Extension := ExtractFileExt(Text);
          if (Extension = '.pdf') or (Extension = '.PDF') then Text := ChangeFileExt(Text, '');
        end;
        Fields := TStringList.Create;
        try
          Fields.Add('Title=' + Text);
          Result := MetadataPdf(Doc, Fields, True);
        finally
          Fields.Free;
        end;
      end;
    'tab-order':
      begin
        EditName := 'Set tab order';
        SetLength(Pages, Doc.PageCount);
        for I := 0 to High(Pages) do Pages[I] := I + 1;
        Result := SetTabOrder(Doc, Pages, 'structure');
      end;
    else raise EPdf.Create('No automatic accessibility fix for ' + Rule);
  end;
end;

function AccessibilityRuleStatus(Doc: TPdfDocument; const Rule: string): string;
var
  Q: TQPdf;
  Passed: Boolean;
begin
  Q := Doc.OpenObjects;
  try
    case Rule of
      'primary-language': Passed := Trim(Q.TextValue(Q.Key(Q.Root, '/Lang'))) <> '';
      'title': Passed := (Trim(Doc.Metadata('Title')) <> '') and DisplaysDocumentTitle(Q);
      'tab-order': Passed := PagesWithoutStructureOrder(Q) = 0;
      else raise EPdf.Create('No automatic accessibility fix for ' + Rule);
    end;
    if Passed then Result := 'passed' else Result := 'failed';
  finally
    Q.Free;
  end;
end;

function AccessibilityChecks(Doc: TPdfDocument): TJSONObject;
var
  Q: TQPdf;
  Root, Tree, RoleMap: TQObj;
  Checks: TJSONArray;
  Budget, Figures, Missing, EmptyOutline, BadTabOrder, UntaggedWidgets, I: Integer;
  Lang, TitleText: string;
  Bookmarks: TBookmarks;

  procedure Entry(const Check, Status, Detail: string);
  begin
    Checks.Add(TJSONObject.Create(['check', Check, 'status', Status, 'detail', Detail]));
  end;

  procedure CheckFlag(const Check, Detail: string; Passed: Boolean);
  begin
    if Passed then Entry(Check, 'pass', Detail) else Entry(Check, 'fail', Detail);
  end;

  procedure Scan(Obj: TQObj; Depth: Integer);
  var
    J: Integer;
  begin
    Dec(Budget);
    if (Depth > 64) or (Budget < 0) then raise EPdf.Create('The structure tree exceeds the inspection limit');
    if Q.IsDict(Obj) then
    begin
      if FigureRole(Q, RoleMap, Obj) then
      begin
        Inc(Figures);
        if Trim(Q.TextValue(Q.Key(Obj, '/Alt'))) = '' then Inc(Missing);
      end;
      Scan(Q.Key(Obj, '/K'), Depth + 1);
    end;
    if Q.IsArray(Obj) then
      for J := 0 to Q.Count(Obj) - 1 do Scan(Q.Item(Obj, J), Depth + 1);
  end;

begin
  Q := Doc.OpenObjects;
  try
    Root := Q.Root;
    Tree := Q.Key(Root, '/StructTreeRoot');
    RoleMap := Q.Key(Tree, '/RoleMap');
    Lang := Trim(Q.TextValue(Q.Key(Root, '/Lang')));
    TitleText := Trim(Doc.Metadata('Title'));
    Figures := 0;
    Missing := 0;
    Budget := 100000;
    Scan(Q.Key(Tree, '/K'), 0);
    Bookmarks := Doc.Bookmarks;
    EmptyOutline := 0;
    for I := 0 to High(Bookmarks) do
      if Trim(Bookmarks[I].Title) = '' then Inc(EmptyOutline);
    BadTabOrder := PagesWithoutStructureOrder(Q);
    Checks := TJSONArray.Create;
    Result := TJSONObject.Create(['checks', Checks, 'language', Lang, 'title', TitleText]);
    try
      CheckFlag('document_title', TitleText, TitleText <> '');
      CheckFlag('document_language', Lang, Lang <> '');
      CheckFlag('tag_tree', 'Document structure tree', Q.IsDict(Tree));
      if Figures = 0 then Entry('figure_alt_text', 'not_applicable', 'No tagged figures')
      else CheckFlag('figure_alt_text', IntToStr(Missing) + ' figures missing alternate text', Missing = 0);
      CheckFlag('bookmark_names', IntToStr(EmptyOutline) + ' empty bookmark titles', EmptyOutline = 0);
      if Doc.PageCount >= 21 then CheckFlag('long_document_outline', IntToStr(Length(Bookmarks)) + ' bookmarks',
        Length(Bookmarks) > 0);
      CheckFlag('window_title', 'Use the document title in the title bar', DisplaysDocumentTitle(Q));
      CheckFlag('tab_order', IntToStr(BadTabOrder) + ' pages with annotations lack structure-order tabbing',
        BadTabOrder = 0);
      if Doc.FormType = 0 then Entry('form_tags', 'not_applicable', 'No AcroForm fields')
      else
      begin
        UntaggedWidgets := UntaggedFormWidgetCount(Doc);
        CheckFlag('form_tags', IntToStr(UntaggedWidgets) + ' form widgets lack tags', UntaggedWidgets = 0);
      end;
      Entry('reading_order', 'manual', 'Review page content and tags in reading order');
    except
      Result.Free;
      raise;
    end;
  finally
    Q.Free;
  end;
end;

function AccessibilityFigures(Doc: TPdfDocument): TJSONObject;
var
  Q: TQPdf;
  PageNumbers: TPageNumbers;
  Tags: TFigureTags;
  Tag: TFigureTag;
  Figures: TJSONArray;
  Row: TJSONObject;
  Value, Attributes, Layout: TQObj;
  I, Index, Page: Integer;
  Bounds: TPdfRect;
begin
  Q := Doc.OpenObjects;
  PageNumbers := nil;
  Figures := nil;
  try
    Tags := FigureTags(Q);
    Figures := TJSONArray.Create;
    if Length(Tags) > 0 then
    begin
      PageNumbers := TPageNumbers.Create;
      PageNumbers.Sorted := True;
      for I := 1 to Q.PageCount do PageNumbers.Add(NoteId(Q, Q.Page(I)), I);
    end;
    for Tag in Tags do
    begin
      Row := TJSONObject.Create(['figure', Q.ObjId(Tag.ObjectRef)]);
      Figures.Add(Row);
      Value := Q.Key(Tag.ObjectRef, '/Alt');
      if Q.IsString(Value) then Row.Add('alt', Q.TextValue(Value))
      else Row.Add('alt', TJSONNull.Create);
      Index := PageNumbers.IndexOf(NoteId(Q, Tag.PageRef));
      if Index < 0 then
      begin
        Row.Add('page', TJSONNull.Create);
        Row.Add('rect', TJSONNull.Create);
        Continue;
      end;
      Page := PageNumbers.Data[Index];
      Row.Add('page', Page);
      Attributes := Q.Key(Tag.ObjectRef, '/A');
      Layout := Attributes;
      if Q.IsArray(Attributes) then
        for I := 0 to Q.Count(Attributes) - 1 do
        begin
          Layout := Q.Item(Attributes, I);
          if Q.IsArray(Q.Key(Layout, '/BBox')) then Break;
        end;
      Value := Q.Key(Layout, '/BBox');
      if Q.IsArray(Value) and (Q.Count(Value) = 4) then
      begin
        Bounds.Left := Q.NumberValue(Q.Item(Value, 0));
        Bounds.Bottom := Q.NumberValue(Q.Item(Value, 1));
        Bounds.Right := Q.NumberValue(Q.Item(Value, 2));
        Bounds.Top := Q.NumberValue(Q.Item(Value, 3));
        Bounds := MapBox(Doc.DisplayMatrix(Page), Bounds);
        if HasArea(Bounds) then
        begin
          Row.Add('rect', TJSONArray.Create([Bounds.Left, Bounds.Bottom, Bounds.Right, Bounds.Top]));
          Continue;
        end;
      end;
      Row.Add('rect', TJSONNull.Create);
    end;
    Result := TJSONObject.Create(['count', Length(Tags), 'figures', Figures]);
    Figures := nil;
  finally
    Figures.Free;
    PageNumbers.Free;
    Q.Free;
  end;
end;

function SetFigureAltText(Doc: TPdfDocument; Number: Integer; const Text: string): TBytes;
var
  Q: TQPdf;
  Tag: TFigureTag;
  Value: TQObj;
begin
  Doc.Require(pcModify);
  if (Length(Text) > 65536) or (Pos(#0, Text) > 0) then
    raise EPdf.Create('Provide alternate text up to 65,536 UTF-8 bytes');
  Q := Doc.OpenObjects;
  try
    for Tag in FigureTags(Q) do
      if Q.ObjId(Tag.ObjectRef) = Number then
      begin
        Value := Q.Key(Tag.ObjectRef, '/Alt');
        if Text = '' then
        begin
          if Q.IsNull(Value) then Exit(Doc.Bytes);
          Q.Remove(Tag.ObjectRef, '/Alt');
        end
        else
        begin
          if Q.TextValue(Value) = Text then Exit(Doc.Bytes);
          Q.Put(Tag.ObjectRef, '/Alt', Q.NewText(Text));
        end;
        Exit(SaveObjects(Doc, Q, TQObjects.Create(Tag.ObjectRef)));
      end;
    raise EPdf.Create('The figure no longer exists in this document');
  finally
    Q.Free;
  end;
end;

function SanitizePdf(Doc: TPdfDocument; Metadata, Attachments, Actions: Boolean): TBytes;
var
  Q: TQPdf;
  Seen: TSeenObjects;
  Root, NameDict: TQObj;
  Budget: Integer;

  procedure Visit(Obj: TQObj; Depth: Integer);
  var
    Key: string;
    I: Integer;
    Number: Int64;
    WasNew: Boolean;
    Value: TQObj;
  begin
    if not (Q.IsArray(Obj) or Q.IsDict(Obj) or Q.IsStream(Obj)) then Exit;
    if Depth > 128 then raise EPdf.Create('Document structure exceeds the sanitization depth limit');
    Number := NoteId(Q, Obj);
    if Number <> 0 then
    begin
      WasNew := Seen.IndexOf(Number) < 0;
      if not WasNew then Exit;
      Seen.Add(Number, True);
    end;
    Dec(Budget);
    if Budget < 0 then raise EPdf.Create('Document structure exceeds the sanitization object limit');
    if Q.IsArray(Obj) then
    begin
      for I := 0 to Q.Count(Obj) - 1 do Visit(Q.Item(Obj, I), Depth + 1);
      Exit;
    end;
    if Q.IsStream(Obj) then Obj := qpdf_oh_get_dict(Q.Handle, Obj);
    if Actions then
    begin
      Q.Remove(Obj, '/AA');
      Q.Remove(Obj, '/OpenAction');
      Q.Remove(Obj, '/JS');
      if (Q.NameValue(Q.Key(Obj, '/S')) = '/JavaScript') or (Q.NameValue(Q.Key(Obj, '/S')) = '/Launch') then
      begin
        Q.Remove(Obj, '/S');
        Q.Remove(Obj, '/Next');
      end;
    end;
    if Attachments then
    begin
      Q.Remove(Obj, '/AF');
      Q.Remove(Obj, '/EF');
      if Q.NameValue(Q.Key(Obj, '/Subtype')) = '/FileAttachment' then Q.Remove(Obj, '/FS');
    end;
    if Metadata then
    begin
      Q.Remove(Obj, '/Metadata');
      Q.Remove(Obj, '/PieceInfo');
    end;
    for Key in Q.Keys(Obj) do
    begin
      Value := Q.Key(Obj, Key);
      Visit(Value, Depth + 1);
    end;
  end;

begin
  Doc.Require(pcModify);
  if not (Metadata or Attachments or Actions) then Exit(Doc.Bytes);
  Q := Doc.OpenObjects;
  Seen := nil;
  try
    Seen := TSeenObjects.Create;
    Seen.Sorted := True;
    Budget := 350000;
    Root := Q.Root;
    NameDict := Q.Key(Root, '/Names');
    if Q.IsDict(NameDict) then
    begin
      if Actions then Q.Remove(NameDict, '/JavaScript');
      if Attachments then Q.Remove(NameDict, '/EmbeddedFiles');
    end;
    if Metadata then Q.Remove(Q.Trailer, '/Info');
    Visit(Root, 0);
    Result := Q.Rewrite;
  finally
    Seen.Free;
    Q.Free;
  end;
end;

procedure CheckComparison(CancelEvent: THandle);
begin
  if (CancelEvent <> 0) and (WaitForSingleObject(CancelEvent, 0) = WAIT_OBJECT_0) then
    raise EPdfRenderCancelled.Create('Comparison cancelled');
end;

function CompareRaster(Doc: TPdfDocument; Page: Integer; CancelEvent: THandle): TPixels;
var
  Size: TPageSize;
  Scale: Double;
begin
  Result := Default(TPixels);
  Size := Doc.PageSize(Page);
  Scale := Min(1.0, 1100 / Max(Size.Width, Size.Height));
  Result.Width := Max(1, Round(Size.Width * Scale));
  Result.Height := Max(1, Round(Size.Height * Scale));
  SetLength(Result.BGRA, Result.Width * Result.Height * 4);
  Doc.RenderInto(Page, Result.Width, Result.Height, 0, Types.Rect(0, 0, Result.Width, Result.Height),
    Pointer(Result.BGRA), Length(Result.BGRA), True, False, False, CancelEvent);
end;

procedure PixelDifferences(const Old, New: TPixels; Doc: TPdfDocument; Page: Integer;
  Regions: TJSONArray; CancelEvent: THandle; out Changed: Integer);
const
  BlockSize = 8;
  Difference = 24;
var
  Dirty: array of Boolean;
  Pending: TIntArray;
  X, Y, I, J, CX, CY, DX, DY, Offset, Count, W, H: Integer;
  MinX, MaxX, MinY, MaxY: Integer;
  X1, Y1, X2, Y2: Double;
begin
  W := (New.Width + BlockSize - 1) div BlockSize;
  H := (New.Height + BlockSize - 1) div BlockSize;
  SetLength(Dirty, W * H);
  SetLength(Pending, Length(Dirty));
  Changed := 0;
  for Y := 0 to New.Height - 1 do
  begin
    if Y mod 32 = 0 then CheckComparison(CancelEvent);
    Offset := (Y * Old.Height div New.Height) * Old.Width;
    for X := 0 to New.Width - 1 do
    begin
      I := (Offset + X * Old.Width div New.Width) * 4;
      J := (Y * New.Width + X) * 4;
      if (Abs(Integer(Old.BGRA[I]) - New.BGRA[J]) > Difference) or
        (Abs(Integer(Old.BGRA[I + 1]) - New.BGRA[J + 1]) > Difference) or
        (Abs(Integer(Old.BGRA[I + 2]) - New.BGRA[J + 2]) > Difference) then
      begin
        Dirty[(Y div BlockSize) * W + X div BlockSize] := True;
        Inc(Changed);
      end;
    end;
  end;
  for I := 0 to High(Dirty) do
  begin
    if not Dirty[I] then Continue;
    MinX := I mod W;
    MaxX := MinX;
    MinY := I div W;
    MaxY := MinY;
    Pending[0] := I;
    Count := 1;
    Dirty[I] := False;
    while Count > 0 do
    begin
      Dec(Count);
      J := Pending[Count];
      CX := J mod W;
      CY := J div W;
      MinX := Min(MinX, CX);
      MaxX := Max(MaxX, CX);
      MinY := Min(MinY, CY);
      MaxY := Max(MaxY, CY);
      for DY := Max(0, CY - 2) to Min(H - 1, CY + 2) do
        for DX := Max(0, CX - 2) to Min(W - 1, CX + 2) do
        begin
          J := DY * W + DX;
          if Dirty[J] then
          begin
            Dirty[J] := False;
            Pending[Count] := J;
            Inc(Count);
          end;
        end;
    end;
    Doc.PixelToPage(Page, New.Width, New.Height, 0, MinX * BlockSize, MinY * BlockSize, X1, Y1);
    Doc.PixelToPage(Page, New.Width, New.Height, 0, Min(New.Width, (MaxX + 1) * BlockSize),
      Min(New.Height, (MaxY + 1) * BlockSize), X2, Y2);
    Regions.Add(TJSONArray.Create([Min(X1, X2), Min(Y1, Y2), Max(X1, X2), Max(Y1, Y2)]));
  end;
end;

function ComparePdf(Left, Right: TPdfDocument; Raster, Text: Boolean; MaxPagePairs: Integer;
  CancelEvent: THandle; const SelectedPages: TIntArray): TJSONObject;
var
  Pages, Regions: TJSONArray;
  Item: TJSONObject;
  P, N, Changed, WordPages, Requested, Compared: Integer;
  LS, RS: TPageSize;
  A, B: TPixels;
  TextChanges, Scope: TBytes;
  PairPages: TIntArray;
  SameDimensions, Identical, Same, TextSame, VisualSame, Complete: Boolean;
begin
  if not (Raster or Text) then raise EPdf.Create('Choose text comparison, visual comparison, or both');
  Left.Require(pcCopy);
  Right.Require(pcCopy);
  N := Max(Left.PageCount, Right.PageCount);
  if (MaxPagePairs < 1) or (MaxPagePairs > 5000) then raise EPdf.Create('Invalid page comparison limit');
  WordPages := Min(N, MaxPagePairs);
  if Length(SelectedPages) = 0 then
  begin
    PairPages := AllPages(WordPages);
    Complete := WordPages = N;
  end
  else
  begin
    WordPages := N;
    SetLength(Scope, Right.PageCount);
    for P in SelectedPages do
    begin
      if (P < 1) or (P > Right.PageCount) then
        raise EPdf.CreateFmt('Page %d is outside the newer PDF', [P]);
      Scope[P - 1] := 1;
    end;
    SetLength(PairPages, Min(Length(SelectedPages), MaxPagePairs));
    Requested := 0;
    Compared := 0;
    for P := 1 to Right.PageCount do
      if Scope[P - 1] <> 0 then
      begin
        Inc(Requested);
        if Compared = Length(PairPages) then Scope[P - 1] := 0
        else
        begin
          PairPages[Compared] := P;
          Inc(Compared);
        end;
      end;
    SetLength(PairPages, Compared);
    Complete := Compared = Requested;
  end;
  Identical := BytesEqual(Left.Bytes, Right.Bytes);
  Pages := TJSONArray.Create;
  Result := TJSONObject.Create(['left_pages', Left.PageCount, 'right_pages', Right.PageCount,
    'complete', Complete, 'visual_compared', Raster, 'pages', Pages]);
  try
    if Text then CompareDocumentWords(Left, Right, WordPages, Identical, CancelEvent, Result, TextChanges, Scope);
    for P in PairPages do
    begin
      CheckComparison(CancelEvent);
      Item := TJSONObject.Create(['page', P]);
      Pages.Add(Item);
      if (P > Left.PageCount) or (P > Right.PageCount) then
      begin
        if P > Left.PageCount then Item.Add('status', 'added')
        else Item.Add('status', 'removed');
        Continue;
      end;
      TextSame := True;
      VisualSame := True;
      if Text then
      begin
        TextSame := TextChanges[P - 1] = 0;
        Item.Add('text_same', TextSame);
      end;
      if Raster then
      begin
        LS := Left.PageSize(P);
        RS := Right.PageSize(P);
        SameDimensions := (Abs(LS.Width - RS.Width) <= 0.01) and (Abs(LS.Height - RS.Height) <= 0.01);
        Item.Add('same_dimensions', SameDimensions);
        Regions := TJSONArray.Create;
        Item.Add('visual_regions', Regions);
        if not Identical then
        begin
          A := CompareRaster(Left, P, CancelEvent);
          B := CompareRaster(Right, P, CancelEvent);
          if not BytesEqual(A.BGRA, B.BGRA) or not SameDimensions then
            PixelDifferences(A, B, Right, P, Regions, CancelEvent, Changed)
          else Changed := 0;
          VisualSame := (Changed = 0) and SameDimensions;
          Item.Add('changed_pixels_ratio', Changed / (B.Width * B.Height));
        end
        else Item.Add('changed_pixels_ratio', 0.0);
        Item.Add('visual_same', VisualSame);
      end;
      Same := TextSame and VisualSame;
      if Same then Item.Add('status', 'unchanged') else Item.Add('status', 'changed');
    end;
  except
    Result.Free;
    raise;
  end;
end;

end.
