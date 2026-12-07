unit pcforms;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fpjson, pcbase, pcdocument, pcqpdf, pcqpdfapi;

type
  TPdfFormButtonKind = (pbaUnsupported, pbaReset, pbaNamed, pbaGoTo, pbaUri);
  TPdfFormButtonAction = record
    Kind: TPdfFormButtonKind;
    Fields: TJSONArray; // Owned by the caller; nil for an unrestricted reset.
    Value: string;
    Page: Integer;
  end;

  TFormDefinition = record
    Name, Kind, Initial, LabelText: string;
    Choices: TStringArray;
    Bounds: TPdfRect;
    ReadOnly, Required, Multiline, EditableChoice, MultiSelect: Boolean;
  end;

function CreateFormField(Doc: TPdfDocument; Page: Integer; const Definition: TFormDefinition): TBytes;
function ExportFormData(Doc: TPdfDocument): TJSONObject;
function ImportFormData(Doc: TPdfDocument; Values: TJSONObject): TBytes;
function ReadFormButtonAction(Doc: TPdfDocument; Page: Integer; const Name: string; X, Y: Double;
  out Action: TPdfFormButtonAction): Boolean;
function FullFieldName(Q: TQPdf; Widget: TQObj): string;
function FormFieldCount(Doc: TPdfDocument): Integer;

implementation

uses Classes, Math, StrUtils, pcedits, pcpages, pcformappearance;

function WalkFields(Q: TQPdf; Names: TStrings): Integer;
var
  Fields: TQObj;
  Budget, I: Integer;

  function CountEntry(Field: TQObj; Depth: Integer; const InheritedType, Prefix: string): Integer;
  var
    Kids, Entry: TQObj;
    Kind, Name, Part: string;
    J: Integer;
    HasSubfield: Boolean;
  begin
    if not Q.IsDict(Field) then Exit(0);
    Dec(Budget);
    if (Depth > 64) or (Budget < 0) then raise EPdf.Create('Form field tree exceeds its limit');
    Kind := Q.NameValue(Q.Key(Field, '/FT'));
    if Kind = '' then Kind := InheritedType;
    Name := Prefix;
    if Names <> nil then
    begin
      Part := Q.TextValue(Q.Key(Field, '/T'));
      if Part <> '' then
        if Name = '' then Name := Part else Name := Name + '.' + Part;
    end;
    Kids := Q.Key(Field, '/Kids');
    Result := 0;
    HasSubfield := False;
    for J := 0 to Q.Count(Kids) - 1 do
    begin
      Entry := Q.Item(Kids, J);
      if (Q.NameValue(Q.Key(Entry, '/Subtype')) = '/Widget') and
        not (Q.Has(Entry, '/T') or Q.Has(Entry, '/FT')) then Continue;
      HasSubfield := True;
      Inc(Result, CountEntry(Entry, Depth + 1, Kind, Name));
    end;
    if not HasSubfield and ((Kind = '/Btn') or (Kind = '/Tx') or (Kind = '/Ch') or (Kind = '/Sig')) then
    begin
      Result := 1;
      if (Names <> nil) and (Name <> '') then Names.Add(Name);
    end;
  end;

begin
  Result := 0;
  Fields := Q.Key(Q.Key(Q.Root, '/AcroForm'), '/Fields');
  Budget := 100000;
  for I := 0 to Q.Count(Fields) - 1 do Inc(Result, CountEntry(Q.Item(Fields, I), 1, '', ''));
end;

function FormFieldCount(Doc: TPdfDocument): Integer;
var
  Q: TQPdf;
begin
  if Doc.FormType <> 1 then Exit(0);
  Q := Doc.OpenObjects;
  try
    Result := WalkFields(Q, nil);
  finally
    Q.Free;
  end;
end;

function Arrays(Q: TQPdf; const Values: array of Double): TQObj;
var
  V: Double;
begin
  Result := Q.NewArray;
  for V in Values do Q.Add(Result, Q.NewNumber(V));
end;

function FullFieldName(Q: TQPdf; Widget: TQObj): string;
var
  Part: string;
  I: Integer;
begin
  Result := '';
  for I := 1 to 64 do
  begin
    if not Q.IsDict(Widget) then Exit;
    Part := Q.TextValue(Q.Key(Widget, '/T'));
    if Part <> '' then
      if Result = '' then Result := Part else Result := Part + '.' + Result;
    Widget := Q.Key(Widget, '/Parent');
  end;
  raise EPdf.Create('Form field nesting exceeds its limit');
end;

function CreateFormField(Doc: TPdfDocument; Page: Integer; const Definition: TFormDefinition): TBytes;
var
  Q: TQPdf;
  P, Root, Form, Fields, Annots, Field, Widget, Children, Options, Resources, Fonts,
    Font, Value, AP, Normal, M, Caption: TQObj;
  F: TFormField;
  Bounds: TPdfRect;
  Names: TStringList;
  Kind, Choice, State: string;
  Flags: Integer;
  PixelBudget: Int64;
  I, PageNo, ChoiceNumber: Integer;
  Promoted, Checked: Boolean;

  function Appearance(const B: TPdfRect; const LabelText: string;
    Button, Selected: Boolean): TQObj;
  var
    S: RawByteString;
    Dict, FontRes, FontMap: TQObj;
    W, H, TextSize: Double;
  begin
    W := B.Right - B.Left;
    H := B.Top - B.Bottom;
    S := 'q 0.95 0.97 1 rg 0.26 0.37 0.51 RG 0.8 w 0.4 0.4 ' +
      PdfNumber(W - 0.8) + ' ' + PdfNumber(H - 0.8) + ' re B ';
    if Button and Selected then
      S := S + '0.08 0.29 0.6 RG 1.5 w ' + PdfNumber(W * 0.22) + ' ' + PdfNumber(H * 0.53) +
        ' m ' + PdfNumber(W * 0.42) + ' ' + PdfNumber(H * 0.28) + ' l ' +
        PdfNumber(W * 0.76) + ' ' + PdfNumber(H * 0.75) + ' l S ';
    if LabelText <> '' then
    begin
      TextSize := Min(11, H * 0.66);
      S := S + '0 g BT /PCHelv ' + PdfNumber(TextSize) + ' Tf 3 ' + PdfNumber(H * 0.28) +
        ' Td <' + WinAnsiHex(LabelText) + '> Tj ET ';
    end;
    Result := Q.NewStream(S + 'Q');
    Dict := qpdf_oh_get_dict(Q.Handle, Result);
    Q.Put(Dict, '/Type', Q.NewName('/XObject'));
    Q.Put(Dict, '/Subtype', Q.NewName('/Form'));
    Q.Put(Dict, '/BBox', Arrays(Q, [0, 0, W, H]));
    if LabelText <> '' then
    begin
      FontRes := Q.NewDict;
      FontMap := Q.NewDict;
      Q.Put(FontMap, '/PCHelv', Font);
      Q.Put(FontRes, '/Font', FontMap);
      Q.Put(Dict, '/Resources', FontRes);
    end;
  end;

  function BaseWidget(const B: TPdfRect): TQObj;
  var
    AppearanceSettings, Border: TQObj;
  begin
    Result := Q.Indirect(Q.NewDict);
    Q.Put(Result, '/Type', Q.NewName('/Annot'));
    Q.Put(Result, '/Subtype', Q.NewName('/Widget'));
    Q.Put(Result, '/F', Q.NewInt(4));
    Q.Put(Result, '/P', P);
    Q.Put(Result, '/Rect', Arrays(Q, [B.Left, B.Bottom, B.Right, B.Top]));
    AppearanceSettings := Q.NewDict;
    Q.Put(AppearanceSettings, '/BG', Arrays(Q, [0.95, 0.97, 1]));
    Q.Put(AppearanceSettings, '/BC', Arrays(Q, [0.26, 0.37, 0.51]));
    Q.Put(Result, '/MK', AppearanceSettings);
    Border := Q.NewDict;
    Q.Put(Border, '/W', Q.NewNumber(0.8));
    Q.Put(Result, '/BS', Border);
    Q.Add(Annots, Result);
  end;

  procedure ButtonAppearance(Widget: TQObj; const B: TPdfRect; const Option: string;
    IsChecked: Boolean);
  begin
    AP := Q.NewDict;
    Normal := Q.NewDict;
    Q.Put(Normal, '/Off', Appearance(B, '', True, False));
    Q.Put(Normal, '/' + Option, Appearance(B, '', True, True));
    Q.Put(AP, '/N', Normal);
    Q.Put(Widget, '/AP', AP);
    State := '/Off';
    if IsChecked then State := '/' + Option;
    Q.Put(Widget, '/AS', Q.NewName(State));
  end;

begin
  Doc.Require(pcModify);
  Doc.Require(pcForm);
  if (Trim(Definition.Name) = '') or (Length(Definition.Name) > 255) or
    (Pos('.', Definition.Name) > 0) or (Pos(#0, Definition.Name) > 0) then
    raise EPdf.Create('Use a non-empty field name without periods');
  if (Length(Definition.Choices) > 256) or (Length(Definition.Initial) > 65536) then
    raise EPdf.Create('Form field input exceeds its limits');
  Bounds := Definition.Bounds;
  if IsNan(Bounds.Left) or IsNan(Bounds.Bottom) or IsNan(Bounds.Right) or IsNan(Bounds.Top) or
    (Abs(Bounds.Left) > 1000000) or (Abs(Bounds.Bottom) > 1000000) or
    (Abs(Bounds.Right) > 1000000) or (Abs(Bounds.Top) > 1000000) or
    (Bounds.Right - Bounds.Left < 4) or (Bounds.Top - Bounds.Bottom < 4) then
    raise EPdf.Create('Form field needs a finite rectangle of at least four points');
  Kind := LowerCase(Definition.Kind);
  if (Kind = 'radio') or (Kind = 'list') or (Kind = 'combo') then
  begin
    if Length(Definition.Choices) = 0 then raise EPdf.Create('A radio or choice field needs options');
    Names := TStringList.Create;
    try
      Names.CaseSensitive := True;
      for Choice in Definition.Choices do
      begin
        if (Choice = '') or (Length(Choice) > 1024) or (Pos(#0, Choice) > 0) or
          ((Kind = 'radio') and (Choice = 'Off')) or (Names.IndexOf(Choice) >= 0) then
          raise EPdf.Create('Field options must be distinct, non-empty values');
        Names.Add(Choice);
      end;
      if (Definition.Initial <> '') and (Names.IndexOf(Definition.Initial) < 0) and not
        ((Kind = 'combo') and Definition.EditableChoice) then
        raise EPdf.Create('The initial value must be a field option');
    finally
      Names.Free;
    end;
  end;
  for PageNo := 1 to Doc.PageCount do
    for F in Doc.FormFields(PageNo) do
      if (F.Name = Definition.Name) or (Copy(F.Name, 1, Length(Definition.Name) + 1) = Definition.Name + '.') then
        raise EPdf.Create('This form already has a field with the requested name');
  Q := Doc.OpenObjects;
  try
    P := Q.Page(Page);
    Root := Q.Root;
    Form := Q.Key(Root, '/AcroForm');
    if Q.Has(Form, '/XFA') then raise EPdf.Create('An XFA document needs a dynamic form editor');
    if not Q.IsDict(Form) then
    begin
      Form := Q.Indirect(Q.NewDict);
      Q.Put(Root, '/AcroForm', Form);
    end;
    Fields := Q.Key(Form, '/Fields');
    if not Q.IsArray(Fields) then
    begin
      Fields := Q.NewArray;
      Q.Put(Form, '/Fields', Fields);
    end;
    Annots := Q.Key(P, '/Annots');
    if not Q.IsArray(Annots) then
    begin
      Annots := Q.NewArray;
      Q.Put(P, '/Annots', Annots);
    end;
    Resources := Q.Key(Form, '/DR');
    if not Q.IsDict(Resources) then
    begin
      Resources := Q.NewDict;
      Q.Put(Form, '/DR', Resources);
    end;
    Fonts := Q.Key(Resources, '/Font');
    if not Q.IsDict(Fonts) then
    begin
      Fonts := Q.NewDict;
      Q.Put(Resources, '/Font', Fonts);
    end;
    Font := Q.Key(Fonts, '/PCHelv');
    if not Q.IsDict(Font) then
    begin
      Font := Q.Indirect(Q.NewDict);
      Q.Put(Font, '/Type', Q.NewName('/Font'));
      Q.Put(Font, '/Subtype', Q.NewName('/Type1'));
      Q.Put(Font, '/BaseFont', Q.NewName('/Helvetica'));
      Q.Put(Font, '/Encoding', Q.NewName('/WinAnsiEncoding'));
      Q.Put(Fonts, '/PCHelv', Font);
    end;
    Flags := Ord(Definition.ReadOnly) or (Ord(Definition.Required) shl 1);
    Promoted := Kind = 'radio';
    if Promoted then Field := Q.Indirect(Q.NewDict) else Field := BaseWidget(Bounds);
    Q.Put(Field, '/T', Q.NewText(Definition.Name));
    if Definition.LabelText <> '' then Q.Put(Field, '/TU', Q.NewText(Definition.LabelText));
    AP := 0;
    Value := 0;
    case Kind of
      'text':
        begin
          Q.Put(Field, '/FT', Q.NewName('/Tx'));
          Flags := Flags or (Ord(Definition.Multiline) shl 12);
          Value := Q.NewText(Definition.Initial);
          Q.Put(Field, '/DA', Q.NewText('/PCHelv 11 Tf 0 g'));
        end;
      'checkbox':
        begin
          Q.Put(Field, '/FT', Q.NewName('/Btn'));
          Checked := SameText(Definition.Initial, 'yes') or SameText(Definition.Initial, 'true');
          if Checked then Value := Q.NewName('/Yes') else Value := Q.NewName('/Off');
          ButtonAppearance(Field, Bounds, 'Yes', Checked);
          AP := 0;
        end;
      'radio':
        begin
          Q.Put(Field, '/FT', Q.NewName('/Btn'));
          Flags := Flags or $8000;
          Children := Q.NewArray;
          for I := 0 to High(Definition.Choices) do
          begin
            Choice := Definition.Choices[I];
            Bounds := Definition.Bounds;
            Bounds.Top := Bounds.Top - I * (Bounds.Top - Bounds.Bottom + 6);
            Bounds.Bottom := Bounds.Top - (Definition.Bounds.Top - Definition.Bounds.Bottom);
            Widget := BaseWidget(Bounds);
            Q.Put(Widget, '/Parent', Field);
            Q.Put(Widget, '/TU', Q.NewText(Choice));
            ButtonAppearance(Widget, Bounds, Choice, Choice = Definition.Initial);
            Q.Add(Children, Widget);
          end;
          Q.Put(Field, '/Kids', Children);
          State := Definition.Initial;
          if State = '' then State := 'Off';
          Value := Q.NewName('/' + State);
          AP := 0;
        end;
      'list', 'combo':
        begin
          Q.Put(Field, '/FT', Q.NewName('/Ch'));
          if Kind = 'combo' then Flags := Flags or $20000 or (Ord(Definition.EditableChoice) shl 18);
          if (Kind = 'list') and Definition.MultiSelect then Flags := Flags or $200000;
          Options := Q.NewArray;
          ChoiceNumber := -1;
          for I := 0 to High(Definition.Choices) do
          begin
            Q.Add(Options, Q.NewText(Definition.Choices[I]));
            if Definition.Choices[I] = Definition.Initial then ChoiceNumber := I;
          end;
          Q.Put(Field, '/Opt', Options);
          Q.Put(Field, '/DA', Q.NewText('/PCHelv 11 Tf 0 g'));
          if ChoiceNumber >= 0 then
          begin
            M := Q.NewArray;
            Q.Add(M, Q.NewInt(ChoiceNumber));
            Q.Put(Field, '/I', M);
          end;
          Value := Q.NewText(Definition.Initial);
        end;
      'reset-button':
        begin
          Q.Put(Field, '/FT', Q.NewName('/Btn'));
          Flags := Flags or $10000;
          Caption := Q.Key(Field, '/MK');
          Choice := Definition.LabelText;
          if Choice = '' then Choice := 'Clear form';
          Q.Put(Caption, '/CA', Q.NewText(Choice));
          Q.Put(Field, '/MK', Caption);
          M := Q.NewDict;
          Q.Put(M, '/S', Q.NewName('/ResetForm'));
          Q.Put(Field, '/A', M);
        end;
      'signature':
        begin
          Q.Put(Field, '/FT', Q.NewName('/Sig'));
          AP := Q.NewDict;
          Q.Put(AP, '/N', Appearance(Bounds, 'Sign here', False, False));
        end;
      else raise EPdf.Create('Unsupported form field type');
    end;
    if AP <> 0 then Q.Put(Field, '/AP', AP);
    Q.Put(Field, '/Ff', Q.NewInt(Flags));
    if Value <> 0 then
    begin
      Q.Put(Field, '/V', Value);
      Q.Put(Field, '/DV', Value);
    end;
    if (Kind = 'text') or (Kind = 'list') or (Kind = 'combo') or (Kind = 'reset-button') then
    begin
      PixelBudget := 32000000;
      UpdateFieldAppearance(Q, Form, Field, Field, PixelBudget);
      if (PixelBudget < 32000000) and (string(qpdf_get_pdf_version(Q.Handle)) < '1.4') then
        Q.Put(Q.Root, '/Version', Q.NewName('/1.4'));
    end;
    Q.Add(Fields, Field);
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function ExportFormData(Doc: TPdfDocument): TJSONObject;
var
  Q: TQPdf;
  Form, Fields: TQObj;
  I, Budget: Integer;

  procedure Visit(Field: TQObj; const Parent: string; Depth: Integer);
  var
    Children, Child, ValueObject, Widget, Options: TQObj;
    Leaf, Name, Kind, State, Value: string;
    N: Integer;
    Flags: Int64;
    Branch: Boolean;
    Selections: TJSONArray;
  begin
    if not Q.IsDict(Field) then Exit;
    Dec(Budget);
    if (Depth > 64) or (Budget < 0) then raise EPdf.Create('Form tree exceeds its size limit');
    Leaf := Q.TextValue(Q.Key(Field, '/T'));
    Name := Parent;
    if Leaf <> '' then
      if Parent = '' then Name := Leaf else Name := Parent + '.' + Leaf;
    Children := Q.Key(Field, '/Kids');
    Branch := False;
    for N := 0 to Q.Count(Children) - 1 do
    begin
      Child := Q.Item(Children, N);
      if Q.NameValue(Q.Key(Child, '/Subtype')) = '/Widget' then
        if not Q.Has(Child, '/T') then Continue;
      Branch := True;
      Visit(Child, Name, Depth + 1);
    end;
    if Branch or (Name = '') or (Result.Find(Name) <> nil) then Exit;
    Kind := Q.NameValue(Q.InheritedKey(Field, '/FT'));
    Flags := Q.IntegerValue(Q.InheritedKey(Field, '/Ff'));
    if (Kind <> '/Tx') and (Kind <> '/Ch') and ((Kind <> '/Btn') or ((Flags and $10000) <> 0)) then Exit;
    ValueObject := Q.InheritedKey(Field, '/V');
    if Q.IsArray(ValueObject) then
    begin
      if Q.Count(ValueObject) > 1000 then raise EPdf.Create('Field selection exceeds the export limit');
      Selections := TJSONArray.Create;
      try
        for N := 0 to Q.Count(ValueObject) - 1 do Selections.Add(Q.TextValue(Q.Item(ValueObject, N)));
        Result.Add(Name, Selections);
        Selections := nil;
      finally
        Selections.Free;
      end;
      Exit;
    end;
    Value := Q.TextValue(ValueObject);
    if Kind = '/Btn' then
    begin
      if Value = '' then Value := 'Off';
      Options := Q.InheritedKey(Field, '/Opt');
      for N := 0 to Q.Count(Options) - 1 do
      begin
        if Q.Count(Children) = 0 then Widget := Field else Widget := Q.Item(Children, N);
        if Q.TextValue(Q.Key(Widget, '/AS')) <> Value then Continue;
        State := Q.TextValue(Q.Item(Options, N));
        if State <> '' then Value := State;
        Break;
      end;
    end;
    Result.Add(Name, Value);
  end;

begin
  Doc.Require(pcCopy);
  Result := TJSONObject.Create;
  Q := nil;
  try
    try
      Q := Doc.OpenObjects;
      Form := Q.Key(Q.Root, '/AcroForm');
      if Q.Has(Form, '/XFA') then raise EPdf.Create('Exporting XFA datasets requires an XFA form engine');
      Fields := Q.Key(Form, '/Fields');
      Budget := 50000;
      for I := 0 to Q.Count(Fields) - 1 do Visit(Q.Item(Fields, I), '', 0);
    finally
      Q.Free;
    end;
  except
    Result.Free;
    raise;
  end;
end;

function ImportFormData(Doc: TPdfDocument; Values: TJSONObject): TBytes;
begin
  Result := SetFormValuesPdf(Doc, Values, False);
end;

function ResetTargets(Q: TQPdf; Action: TQObj): TJSONArray;
var
  Targets, Entry: TQObj;
  I, Count, Dot: Integer;
  Exclude, Listed: Boolean;
  All, TargetNames: TStringList;
  Candidate: string;
begin
  Result := nil;
  Targets := Q.Key(Action, '/Fields');
  if Q.IsNull(Targets) then Exit;
  if Q.IsArray(Targets) then Count := Q.Count(Targets) else Count := 1;
  if Count = 0 then Exit;
  if Count > 100000 then raise EPdf.Create('Too many reset button targets');
  TargetNames := TStringList.Create;
  All := TStringList.Create;
  try
    TargetNames.CaseSensitive := True;
    for I := 0 to Count - 1 do
    begin
      if Q.IsArray(Targets) then Entry := Q.Item(Targets, I) else Entry := Targets;
      if Q.IsDict(Entry) then Candidate := FullFieldName(Q, Entry) else Candidate := Q.TextValue(Entry);
      if Candidate <> '' then TargetNames.Add(Candidate);
    end;
    TargetNames.Sorted := True;
    Exclude := (Q.IntegerValue(Q.Key(Action, '/Flags')) and 1) <> 0;
    if TargetNames.Count = 0 then raise EPdf.Create('The reset button has no readable field targets');
    WalkFields(Q, All);
    All.CaseSensitive := True;
    All.Sort;
    Result := TJSONArray.Create;
    try
      for I := 0 to All.Count - 1 do
      begin
        Candidate := All[I];
        if (I > 0) and (Candidate = All[I - 1]) then Continue;
        repeat
          Listed := TargetNames.IndexOf(Candidate) >= 0;
          Dot := RPos('.', Candidate);
          if Dot = 0 then Break;
          SetLength(Candidate, Dot - 1);
        until Listed;
        if Listed <> Exclude then Result.Add(All[I]);
      end;
    except
      Result.Free;
      raise;
    end;
  finally
    All.Free;
    TargetNames.Free;
  end;
end;

function ReadFormButtonAction(Doc: TPdfDocument; Page: Integer; const Name: string; X, Y: Double;
  out Action: TPdfFormButtonAction): Boolean;
var
  Q: TQPdf;
  Annots, Widget, Holder, Box, Entry, Dest: TQObj;
  I, J: Integer;
  X1, Y1, X2, Y2: Double;
begin
  Result := False;
  Action := Default(TPdfFormButtonAction);
  if Name = '' then Exit;
  Q := Doc.OpenObjects;
  try
    Annots := Q.Key(Q.Page(Page), '/Annots');
    for I := 0 to Q.Count(Annots) - 1 do
    begin
      Widget := Q.Item(Annots, I);
      if (Q.NameValue(Q.Key(Widget, '/Subtype')) <> '/Widget') or
        ((Q.IntegerValue(Q.Key(Widget, '/F')) and (1 or 2 or 32)) <> 0) or
        (FullFieldName(Q, Widget) <> Name) then Continue;
      Box := Q.Key(Widget, '/Rect');
      if Q.Count(Box) <> 4 then Continue;
      X1 := Q.NumberValue(Q.Item(Box, 0));
      Y1 := Q.NumberValue(Q.Item(Box, 1));
      X2 := Q.NumberValue(Q.Item(Box, 2));
      Y2 := Q.NumberValue(Q.Item(Box, 3));
      if (X < Min(X1, X2)) or (X > Max(X1, X2)) or (Y < Min(Y1, Y2)) or (Y > Max(Y1, Y2)) then Continue;
      Holder := Widget;
      for J := 1 to 64 do
      begin
        Entry := Q.Key(Holder, '/A');
        if Q.IsNull(Entry) then Entry := Q.Key(Q.Key(Holder, '/AA'), '/U');
        if not Q.IsNull(Entry) then Break;
        Holder := Q.Key(Holder, '/Parent');
        if not Q.IsDict(Holder) then Break;
      end;
      if not Q.IsDict(Entry) then Exit;
      Action.Value := Q.TextValue(Q.Key(Entry, '/S'));
      case Action.Value of
        'ResetForm':
          begin
            Action.Kind := pbaReset;
            Action.Fields := ResetTargets(Q, Entry);
          end;
        'Named':
          begin
            Action.Value := Q.TextValue(Q.Key(Entry, '/N'));
            if Action.Value <> '' then Action.Kind := pbaNamed;
          end;
        'GoTo':
          begin
            Dest := Q.Key(Entry, '/D');
            if Q.IsArray(Dest) then Action.Page := PhysicalDestinationPage(Q, Dest);
            if Action.Page > 0 then Action.Kind := pbaGoTo;
          end;
        'URI':
          begin
            Action.Value := Q.TextValue(Q.Key(Entry, '/URI'));
            if Action.Value <> '' then Action.Kind := pbaUri;
          end;
      end;
      Exit(True);
    end;
  finally
    Q.Free;
  end;
end;

end.
