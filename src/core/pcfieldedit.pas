unit pcfieldedit;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fpjson, pcbase, pcdocument;

function GetFieldProperties(Doc: TPdfDocument; const Name: string): TJSONObject;
function SetFieldProperties(Doc: TPdfDocument; const Names: TStringArray; Props: TJSONObject): TBytes;
function DeleteField(Doc: TPdfDocument; const Name: string; Widget: Integer): TBytes;
function SetTabOrder(Doc: TPdfDocument; const Pages: TIntArray; const Order: string): TBytes;
function ListTabOrder(Doc: TPdfDocument; const Pages: TIntArray): TJSONObject;

implementation

uses Classes, Math, pcqpdf, pcqpdfapi, pcgeometry, pccontent, pcforms, pcformappearance, pcformcalc;

type
  TFieldEntry = record
    Node, Children, Container: TQObj;
    Index: Integer;
    ParentName: string;
  end;

function FindField(Q: TQPdf; Form: TQObj; const Name: string): TFieldEntry;
var
  Hit: TFieldEntry;
  Remaining: Integer;

  procedure Search(Entries: TQObj; const Prefix: string; Depth: Integer);
  var
    I: Integer;
    Node, Children: TQObj;
    Part, FullName: string;
  begin
    if Depth > 64 then raise EPdf.Create('Form field nesting exceeds its limit');
    for I := 0 to Q.Count(Entries) - 1 do
    begin
      Dec(Remaining);
      if Remaining < 0 then raise EPdf.Create('The form field tree exceeds its size limit');
      Node := Q.Item(Entries, I);
      if not Q.IsDict(Node) then Continue;
      Part := Q.TextValue(Q.Key(Node, '/T'));
      if (Part = '') and (Q.NameValue(Q.Key(Node, '/Subtype')) = '/Widget') then Continue;
      FullName := Prefix;
      if Part <> '' then
      begin
        if FullName <> '' then FullName := FullName + '.';
        FullName := FullName + Part;
      end;
      Children := Q.Key(Node, '/Kids');
      if FullName = Name then
      begin
        if Hit.Node <> 0 then raise EPdf.Create('More than one field has the name ' + Name);
        Hit.Node := Node;
        Hit.Children := Children;
        Hit.Container := Entries;
        Hit.Index := I;
        Hit.ParentName := Prefix;
      end;
      Search(Children, FullName, Depth + 1);
    end;
  end;

begin
  if Name = '' then raise EPdf.Create('Enter a form field name');
  Hit := Default(TFieldEntry);
  Remaining := 50000;
  Search(Q.Key(Form, '/Fields'), '', 0);
  Result := Hit;
end;

function WidgetsFor(Q: TQPdf; const Entry: TFieldEntry): TQObjects;
var
  I, Count: Integer;
begin
  Result := nil;
  Count := Q.Count(Entry.Children);
  if Count > 10000 then raise EPdf.Create('The field has too many widgets');
  if Count = 0 then
  begin
    if Q.NameValue(Q.Key(Entry.Node, '/Subtype')) = '/Widget' then Result := TQObjects.Create(Entry.Node);
    Exit;
  end;
  SetLength(Result, Count);
  for I := 0 to Count - 1 do
  begin
    Result[I] := Q.Item(Entry.Children, I);
    if Q.Has(Result[I], '/T') or (Q.NameValue(Q.Key(Result[I], '/Subtype')) <> '/Widget') then
      raise EPdf.Create('Choose an individual field from this field group');
  end;
end;

function FormRoot(Doc: TPdfDocument; Q: TQPdf): TQObj;
begin
  Doc.Require(pcModify);
  Doc.Require(pcForm);
  Result := Q.Key(Q.Root, '/AcroForm');
  if Q.Has(Result, '/XFA') then raise EPdf.Create('XFA fields require a dynamic form engine');
  if not Q.IsDict(Result) then raise EPdf.Create('This document has no interactive form');
end;

function WidgetPage(Q: TQPdf; Widget: TQObj): Integer;
var
  Page, I: Integer;
  Annots, Parent: TQObj;
begin
  Parent := Q.Key(Widget, '/P');
  for Page := 1 to Q.PageCount do
    if (Q.ObjId(Parent) > 0) and Q.SameObject(Parent, Q.Page(Page)) then Exit(Page);
  for Page := 1 to Q.PageCount do
  begin
    Annots := Q.Key(Q.Page(Page), '/Annots');
    if Q.Count(Annots) > 10000 then raise EPdf.Create('A page exceeds the annotation count limit');
    for I := 0 to Q.Count(Annots) - 1 do if Q.SameObject(Q.Item(Annots, I), Widget) then Exit(Page);
  end;
  raise EPdf.Create('The widget is not associated with a page');
end;

function FieldLocked(Q: TQPdf; Node: TQObj): Boolean;
var
  Value: TQObj;
begin
  Value := Q.Key(Node, '/PCFormLocked');
  Result := (qpdf_oh_is_bool(Q.Handle, Value) <> 0) and (qpdf_oh_get_bool_value(Q.Handle, Value) <> 0);
end;

function GetFieldProperties(Doc: TPdfDocument; const Name: string): TJSONObject;
var
  Q: TQPdf;
  Form, Widget, Bounds, DefaultValue, Settings: TQObj;
  Entry: TFieldEntry;
  Widgets: TQObjects;
  Page: Integer;
  Box: TPdfRect;
  Align: string;
begin
  Q := Doc.OpenObjects;
  try
    Form := Q.Key(Q.Root, '/AcroForm');
    if Q.Has(Form, '/XFA') then raise EPdf.Create('XFA fields require a dynamic form engine');
    Entry := FindField(Q, Form, Name);
    if Entry.Node = 0 then raise EPdf.Create('Form field was not found: ' + Name);
    Widgets := WidgetsFor(Q, Entry);
    case Q.IntegerValue(Q.InheritedKey(Entry.Node, '/Q')) of
      1: Align := 'center';
      2: Align := 'right';
      else Align := 'left';
    end;
    DefaultValue := Q.InheritedKey(Entry.Node, '/DV');
    Result := TJSONObject.Create(['name', Name, 'field_type', Q.NameValue(Q.InheritedKey(Entry.Node, '/FT')),
      'flags', Q.IntegerValue(Q.InheritedKey(Entry.Node, '/Ff')), 'locked', FieldLocked(Q, Entry.Node),
      'align', Align, 'max_length', Q.IntegerValue(Q.InheritedKey(Entry.Node, '/MaxLen')),
      'widget_count', Length(Widgets), 'default', Q.TextValue(DefaultValue)]);
    try
      if Length(Widgets) <> 1 then Exit;
      Widget := Widgets[0];
      Settings := Q.Key(Widget, '/MK');
      Result.Add('rotation', Q.IntegerValue(Q.Key(Settings, '/R')));
      Result.Add('caption', Q.TextValue(Q.Key(Settings, '/CA')));
      Bounds := Q.Key(Widget, '/Rect');
      if Q.Count(Bounds) <> 4 then Exit;
      Page := WidgetPage(Q, Widget);
      Box.Left := Q.NumberValue(Q.Item(Bounds, 0));
      Box.Bottom := Q.NumberValue(Q.Item(Bounds, 1));
      Box.Right := Q.NumberValue(Q.Item(Bounds, 2));
      Box.Top := Q.NumberValue(Q.Item(Bounds, 3));
      Box := MapBox(Doc.DisplayMatrix(Page), Box);
      Result.Add('page', Page);
      Result.Add('rect', TJSONArray.Create([Box.Left, Box.Bottom, Box.Right, Box.Top]));
    except
      Result.Free;
      raise;
    end;
  finally
    Q.Free;
  end;
end;

function SetFieldProperties(Doc: TPdfDocument; const Names: TStringArray; Props: TJSONObject): TBytes;
var
  Q: TQPdf;
  Form, Node, Widget, MK, OptionArray, V, NewDefault, N, Selection: TQObj;
  Entry, Duplicate: TFieldEntry;
  Widgets: TQObjects;
  FieldName, Kind, Wanted, Key, NamePart, Current: string;
  OptionalFlags: TJSONObject;
  Flags, PixelBudget, Limit: Int64;
  R: TPdfRect;
  Numbers: array[0..3] of Double;
  Values: TJSONArray;
  I, Index, Rotation: Integer;
  CanDraw, UpdateDrawing, Push, HasRect, ChangeOptions: Boolean;

  procedure SetFlag(Options: TJSONObject; const PropertyName: string; Mask: Int64; Invert: Boolean = False);
  var
    Item: TJSONData;
  begin
    Item := Options.Find(PropertyName);
    if Item = nil then Exit;
    if Item.JSONType <> jtBoolean then raise EPdf.Create('Expected a boolean for ' + PropertyName);
    if Item.AsBoolean xor Invert then Flags := Flags or Mask else Flags := Flags and not Mask;
  end;

  procedure SetText(Obj: TQObj; const PdfKey, PropertyName: string);
  begin
    if Props.Find(PropertyName) = nil then Exit;
    Wanted := Props.Strings[PropertyName];
    if Length(Wanted) > 65536 then raise EPdf.Create('The field property exceeds the text limit');
    Q.Put(Obj, PdfKey, Q.NewText(Wanted));
  end;

  function SelectOptions(Options: TJSONArray; const ExportValue: string): Integer;
  var
    K: Integer;
  begin
    for K := 0 to Options.Count - 1 do
      if Options.Strings[K] = ExportValue then Exit(K);
    Result := -1;
  end;

  procedure CheckSelected;
  var
    Count, K, Choice: Integer;
    Selected: array of Boolean;
  begin
    if Values.Count > 1000 then raise EPdf.Create('A field supports up to 1000 choices');
    OptionArray := Q.NewArray;
    for K := 0 to Values.Count - 1 do
    begin
      if Values[K].JSONType <> jtString then raise EPdf.Create('Field choices must be text');
      if Length(Values.Strings[K]) > 4096 then raise EPdf.Create('Field choice exceeds its text limit');
      Q.Add(OptionArray, Q.NewText(Values.Strings[K]));
    end;
    V := Q.InheritedKey(Node, '/V');
    Count := Q.Count(V);
    if Count > 10000 then raise EPdf.Create('The field has too many selected options');
    if not Q.IsArray(V) then Count := 1;
    SetLength(Selected, Values.Count);
    for K := 0 to Count - 1 do
    begin
      if Q.IsArray(V) then Current := Q.TextValue(Q.Item(V, K)) else Current := Q.TextValue(V);
      if Current = '' then Continue;
      Choice := SelectOptions(Values, Current);
      if Choice >= 0 then Selected[Choice] := True
      else if (Flags and $40000) = 0 then raise EPdf.Create('Clear the selected value before removing that option');
    end;
    Selection := Q.NewArray;
    for K := 0 to High(Selected) do if Selected[K] then Q.Add(Selection, Q.NewInt(K));
    Q.Put(Node, '/Opt', OptionArray);
    if Q.Count(Selection) > 0 then Q.Put(Node, '/I', Selection) else Q.Remove(Node, '/I');
  end;

begin
  if (Length(Names) < 1) or (Length(Names) > 1000) then raise EPdf.Create('Choose 1 to 1000 fields');
  HasRect := Props.Find('rect') <> nil;
  ChangeOptions := Props.Find('options') <> nil;
  if (Length(Names) <> 1) and (HasRect or (Props.Find('name') <> nil) or (Props.Find('rotation') <> nil) or
    (Props.Find('caption') <> nil)) then raise EPdf.Create('Choose one field to rename, rotate, move, or relabel');
  Q := Doc.OpenObjects;
  try
    Form := FormRoot(Doc, Q);
    PixelBudget := 32000000;
    for FieldName in Names do
    begin
      Entry := FindField(Q, Form, FieldName);
      Node := Entry.Node;
      if Node = 0 then raise EPdf.Create('Form field was not found: ' + FieldName);
      Widgets := WidgetsFor(Q, Entry);
      if FieldLocked(Q, Node) and ((Props.Find('locked') = nil) or Props.Booleans['locked'] or
        (Props.Count > 1 + Ord(Props.Find('doc') <> nil) + Ord(Props.Find('field') <> nil) + Ord(Props.Find('fields') <> nil))) then
        raise EPdfPermission.Create('Unlock the field properties before changing them: ' + FieldName);
      Kind := Q.NameValue(Q.InheritedKey(Node, '/FT'));
      if (Kind = '/Sig') and not Q.IsNull(Q.InheritedKey(Node, '/V')) then
        raise EPdfPermission.Create('This field contains a digital signature');
      Flags := Q.IntegerValue(Q.InheritedKey(Node, '/Ff'));
      Push := (Kind = '/Btn') and ((Flags and $10000) <> 0);
      CanDraw := (Kind = '/Tx') or (Kind = '/Ch') or Push;
      UpdateDrawing := CanDraw and (HasRect or ChangeOptions or (Props.Find('caption') <> nil) or
        (Props.Find('rotation') <> nil) or (Props.Find('align') <> nil) or (Props.Find('multiline') <> nil) or
        (Props.Find('flags') <> nil));
      SetFlag(Props, 'read_only', 1);
      SetFlag(Props, 'required', 2);
      if Props.Find('multiline') <> nil then
      begin
        if Kind <> '/Tx' then raise EPdf.Create('Multi-line mode applies to text fields');
        SetFlag(Props, 'multiline', $1000);
      end;
      if Props.Find('name') <> nil then
      begin
        NamePart := Props.Strings['name'];
        if (Trim(NamePart) = '') or (Length(NamePart) > 1024) or (Pos('.', NamePart) > 0) or (Pos(#0, NamePart) > 0) then
          raise EPdf.Create('Enter a field name without a period');
        Wanted := NamePart;
        if Entry.ParentName <> '' then Wanted := Entry.ParentName + '.' + Wanted;
        if Wanted <> FieldName then
        begin
          if Q.Count(Q.Key(Form, '/CO')) > 0 then raise EPdf.Create('Renaming fields used in form calculations requires the script editor');
          Duplicate := FindField(Q, Form, Wanted);
          if Duplicate.Node <> 0 then raise EPdf.Create('This name is already in use: ' + Wanted);
          Q.Put(Node, '/T', Q.NewText(NamePart));
        end;
      end;
      SetText(Node, '/TU', 'tooltip');
      if Props.Find('locked') <> nil then Q.Put(Node, '/PCFormLocked', qpdf_oh_new_bool(Q.Handle, Ord(Props.Booleans['locked'])));
      if Props.Find('max_length') <> nil then
      begin
        if Kind <> '/Tx' then raise EPdf.Create('Maximum length applies to text fields');
        Limit := Props.Int64s['max_length'];
        if (Limit < 0) or (Limit > 65536) then raise EPdf.Create('Maximum field length is 0 to 65,536');
        if (Limit > 0) and (FormTextLength(Q.TextValue(Q.InheritedKey(Node, '/V'))) > Limit) then
          raise EPdf.Create('The current value is longer than the new maximum length');
        Q.Put(Node, '/MaxLen', Q.NewInt(Limit));
      end;
      if Props.Find('align') <> nil then
      begin
        if (Kind <> '/Tx') and (Kind <> '/Ch') then raise EPdf.Create('Text alignment applies to text and choice fields');
        case Props.Strings['align'] of
          'left': Index := 0;
          'center': Index := 1;
          'right': Index := 2;
          else raise EPdf.Create('Choose left, center, or right alignment');
        end;
        Q.Put(Node, '/Q', Q.NewInt(Index));
      end;
      if Props.Find('flags') <> nil then
      begin
        OptionalFlags := Props.Objects['flags'];
        for I := 0 to OptionalFlags.Count - 1 do
        begin
          Key := OptionalFlags.Names[I];
          case Key of
            'scroll', 'password', 'comb', 'spell_check', 'rich_text', 'file_select':
              if Kind <> '/Tx' then raise EPdf.Create('This flag applies to text fields: ' + Key);
            'sort', 'editable', 'multi_select', 'commit_immediately':
              if Kind <> '/Ch' then raise EPdf.Create('This flag applies to choice fields: ' + Key);
            else raise EPdf.Create('Unknown form field flag: ' + Key);
          end;
        end;
        SetFlag(OptionalFlags, 'password', $2000);
        SetFlag(OptionalFlags, 'editable', $40000);
        SetFlag(OptionalFlags, 'sort', $80000);
        SetFlag(OptionalFlags, 'file_select', $100000);
        SetFlag(OptionalFlags, 'multi_select', $200000);
        SetFlag(OptionalFlags, 'spell_check', $400000, True);
        SetFlag(OptionalFlags, 'scroll', $800000, True);
        SetFlag(OptionalFlags, 'comb', $1000000);
        SetFlag(OptionalFlags, 'rich_text', $2000000);
        SetFlag(OptionalFlags, 'commit_immediately', $4000000);
        if ((Flags and $1000000) <> 0) and (Q.IntegerValue(Q.InheritedKey(Node, '/MaxLen')) < 1) then
          raise EPdf.Create('Comb fields need a maximum length');
        if ((Flags and $40000) <> 0) and ((Flags and $20000) = 0) then raise EPdf.Create('Only combo boxes accept typed choices');
        if ((Flags and $200000) <> 0) and ((Flags and $20000) <> 0) then raise EPdf.Create('Use a list box for multiple selections');
        if (Kind = '/Ch') and ((Flags and $200000) = 0) and Q.IsArray(Q.InheritedKey(Node, '/V')) then
        begin
          V := Q.InheritedKey(Node, '/V');
          if Q.Count(V) > 1 then raise EPdf.Create('Clear extra selections before disabling multiple selections');
          Q.Put(Node, '/V', Q.NewText(Q.TextValue(Q.Item(V, 0))));
        end;
      end;
      Q.Put(Node, '/Ff', Q.NewInt(Flags));
      if Props.Find('default') <> nil then
      begin
        Wanted := Props.Strings['default'];
        if (Kind = '/Btn') and not Push then
        begin
          if Wanted = '' then Wanted := 'Off';
          NewDefault := Q.NewName('/' + Wanted);
          if Wanted <> 'Off' then
          begin
            Index := 0;
            for Widget in Widgets do
              if Q.Has(Q.Key(Q.Key(Widget, '/AP'), '/N'), '/' + Wanted) then Inc(Index);
            if Index = 0 then raise EPdf.Create('The default value must be a button on-state');
          end;
        end
        else if (Kind = '/Tx') or (Kind = '/Ch') then NewDefault := Q.NewText(Wanted)
        else raise EPdf.Create('This field type does not have a reset value');
        Q.Put(Node, '/DV', NewDefault);
      end;
      if ChangeOptions then
      begin
        if Kind <> '/Ch' then raise EPdf.Create('Only a choice field has a list of options');
        Values := Props.Arrays['options'];
        CheckSelected;
      end;
      if Props.Find('caption') <> nil then
      begin
        if not Push then raise EPdf.Create('Only a push button has a caption');
        if Length(Widgets) <> 1 then raise EPdf.Create('Choose a push button with one widget');
      end;
      if HasRect then
      begin
        if Length(Widgets) <> 1 then raise EPdf.Create('Choose a field with one widget to position');
        Values := Props.Arrays['rect'];
        if Values.Count <> 4 then raise EPdf.Create('Field position requires four coordinates');
        for I := 0 to 3 do
        begin
          if Values[I].JSONType <> jtNumber then raise EPdf.Create('Field position requires numeric coordinates');
          Numbers[I] := Values[I].AsFloat;
          if IsNan(Numbers[I]) or IsInfinite(Numbers[I]) or (Abs(Numbers[I]) > 1000000) then
            raise EPdf.Create('Field coordinate exceeds its limit');
        end;
        R.Left := Numbers[0]; R.Bottom := Numbers[1]; R.Right := Numbers[2]; R.Top := Numbers[3];
        if (R.Right - R.Left < 4) or (R.Top - R.Bottom < 4) then raise EPdf.Create('Field rectangle must be at least four points wide and high');
        R := MapBox(Invert(Doc.DisplayMatrix(WidgetPage(Q, Widgets[0]))), R);
        N := Q.NewArray;
        Q.Add(N, Q.NewNumber(R.Left)); Q.Add(N, Q.NewNumber(R.Bottom));
        Q.Add(N, Q.NewNumber(R.Right)); Q.Add(N, Q.NewNumber(R.Top));
        Q.Put(Widgets[0], '/Rect', N);
      end;
      for Widget in Widgets do
      begin
        if (Props.Find('caption') <> nil) or (Props.Find('rotation') <> nil) then
        begin
          MK := CopyDictionary(Q, Q.Key(Widget, '/MK'));
          if Props.Find('rotation') <> nil then
          begin
            if not CanDraw then raise EPdf.Create('This widget cannot safely rotate its appearance');
            Rotation := Props.Integers['rotation'];
            if (Rotation <> 0) and (Rotation <> 90) and (Rotation <> 180) and (Rotation <> 270) then
              raise EPdf.Create('Use a right-angle field rotation');
            Q.Put(MK, '/R', Q.NewInt(Rotation));
          end;
          SetText(MK, '/CA', 'caption');
          Q.Put(Widget, '/MK', MK);
        end;
        if UpdateDrawing then UpdateFieldAppearance(Q, Form, Node, Widget, PixelBudget);
      end;
    end;
    if (PixelBudget < 32000000) and (string(qpdf_get_pdf_version(Q.Handle)) < '1.4') then
      Q.Put(Q.Root, '/Version', Q.NewName('/1.4'));
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function DeleteField(Doc: TPdfDocument; const Name: string; Widget: Integer): TBytes;
var
  Q: TQPdf;
  Form, Current, P, Annots, Order, OptionList, Normal: TQObj;
  Entry: TFieldEntry;
  Widgets: TQObjects;
  Item: TQObj;
  Page, I, Removed: Integer;
  WholeField, ClearValue, ClearDefault: Boolean;
  DefaultState, Kind: string;
begin
  Q := Doc.OpenObjects;
  try
    Form := FormRoot(Doc, Q);
    Entry := FindField(Q, Form, Name);
    if Entry.Node = 0 then raise EPdf.Create('Form field was not found: ' + Name);
    if FieldLocked(Q, Entry.Node) then raise EPdfPermission.Create('Unlock the field properties before deleting it');
    Kind := Q.NameValue(Q.InheritedKey(Entry.Node, '/FT'));
    if (Kind = '/Sig') and
      not Q.IsNull(Q.InheritedKey(Entry.Node, '/V')) then raise EPdfPermission.Create('This field contains a digital signature');
    Widgets := WidgetsFor(Q, Entry);
    if (Widget < 0) or (Widget > Length(Widgets)) then raise EPdf.Create('Widget number is out of range');
    WholeField := (Widget = 0) or (Length(Widgets) = 1);
    ClearValue := False;
    if not WholeField then
    begin
      Current := Widgets[Widget - 1];
      Widgets := TQObjects.Create(Current);
      ClearValue := Q.Has(Current, '/AS') and (Q.NameValue(Q.Key(Current, '/AS')) <> '/Off');
      Q.Erase(Entry.Children, Widget - 1);
      if Kind = '/Btn' then
      begin
        OptionList := Q.Key(Entry.Node, '/Opt');
        if Q.Count(OptionList) = Q.Count(Entry.Children) + 1 then Q.Erase(OptionList, Widget - 1);
      end;
    end;
    Removed := 0;
    for Page := 1 to Q.PageCount do
    begin
      P := Q.Page(Page);
      Annots := Q.Key(P, '/Annots');
      if Q.Count(Annots) > 10000 then raise EPdf.Create('A page exceeds the annotation count limit');
      for I := Q.Count(Annots) - 1 downto 0 do
      begin
        Current := Q.Item(Annots, I);
        for Item in Widgets do
          if Q.SameObject(Current, Item) then
          begin
            Q.Erase(Annots, I);
            Inc(Removed);
            Break;
          end;
      end;
    end;
    if (Length(Widgets) > 0) and (Removed = 0) then raise EPdf.Create('The field widgets are missing from the page tree');
    if WholeField then
    begin
      Q.Erase(Entry.Container, Entry.Index);
      Order := Q.Key(Form, '/CO');
      for I := Q.Count(Order) - 1 downto 0 do
        if Q.SameObject(Q.Item(Order, I), Entry.Node) then Q.Erase(Order, I);
    end
    else if Kind = '/Btn' then
    begin
      DefaultState := Q.NameValue(Q.InheritedKey(Entry.Node, '/DV'));
      ClearDefault := (DefaultState <> '') and (DefaultState <> '/Off');
      for I := 0 to Q.Count(Entry.Children) - 1 do
      begin
        Current := Q.Item(Entry.Children, I);
        if Q.NameValue(Q.Key(Current, '/AS')) = Q.NameValue(Q.Key(Entry.Node, '/V')) then ClearValue := False;
        Normal := Q.Key(Q.Key(Current, '/AP'), '/N');
        if ClearDefault and Q.Has(Normal, DefaultState) then ClearDefault := False;
      end;
      if ClearValue then Q.Put(Entry.Node, '/V', Q.NewName('/Off'));
      if ClearDefault then Q.Put(Entry.Node, '/DV', Q.NewName('/Off'));
    end;
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function SetTabOrder(Doc: TPdfDocument; const Pages: TIntArray; const Order: string): TBytes;
var
  Q: TQPdf;
  Name: string;
  Page: Integer;
begin
  Doc.Require(pcModify);
  case Order of
    'row': Name := '/R';
    'column': Name := '/C';
    'structure': Name := '/S';
    'annotations': Name := '';
    else raise EPdf.Create('Choose row, column, structure, or annotations for the tab order');
  end;
  Q := Doc.OpenObjects;
  try
    for Page in Pages do
      if Name = '' then Q.Remove(Q.Page(Page), '/Tabs') else Q.Put(Q.Page(Page), '/Tabs', Q.NewName(Name));
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function ListTabOrder(Doc: TPdfDocument; const Pages: TIntArray): TJSONObject;
var
  Q: TQPdf;
  PagesJson: TJSONArray;
  Page: Integer;
  Order: string;
begin
  PagesJson := TJSONArray.Create;
  Q := nil;
  try
    try
      Q := Doc.OpenObjects;
      for Page in Pages do
      begin
        case Q.NameValue(Q.Key(Q.Page(Page), '/Tabs')) of
          '/R': Order := 'row';
          '/C': Order := 'column';
          '/S': Order := 'structure';
          else Order := 'annotations';
        end;
        PagesJson.Add(TJSONObject.Create(['page', Page, 'order', Order]));
      end;
      Result := TJSONObject.Create(['page_tabs', PagesJson]);
    finally
      Q.Free;
    end;
  except
    PagesJson.Free;
    raise;
  end;
end;

end.
