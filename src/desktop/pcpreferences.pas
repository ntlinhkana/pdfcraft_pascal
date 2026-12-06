unit pcpreferences;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Forms, fpjson, pcchrome;

function EditPreferences(Owner: TForm; const Theme: TChromeTheme;
  Current, Defaults: TJSONObject; out Changes: TJSONObject): Boolean;

implementation

uses Classes, SysUtils, Math, Graphics, Controls, StdCtrls, ExtCtrls, Windows,
  LCLType, pcbase, pcdialogs, pcfillmarks;

type
  TSection = (psGeneral, psAppearance, psDocuments, psComment, psFillSign);
  TPreference = (prSystemTitleBar, prToolsSide, prRailSide, prScrollAnimation, prReopen, prRestoreView, prReload,
    prSecuredNotice, prRecentFiles, prTheme, prHighlightFields, prLayout, prPageGaps,
    prFullScreenFill, prFullScreenEscape, prDefaultZoom, prCustomZoom, prAlwaysDefaultView,
    prScrollSpeed, prTools, prInspector,
    prCommentAuthor, prLockFillSign, prDatePattern, prDateLanguage);
  TPreferenceKind = (pkCheck, pkChoice, pkInteger, pkText, pkEditableChoice);

  TRow = record
    Container: TPanel;
    Editor: TWinControl;
  end;

const
  SettingRowHeight = 40;
  SectionNames: array[TSection] of string = ('General & Interface', 'Appearance',
    'Documents and view', 'Comment', 'Fill & Sign');
  Specs: array[TPreference] of record
    Section: TSection;
    Kind: TPreferenceKind;
    Key, Caption, Detail: string;
  end = (
    (Section:psGeneral; Kind:pkCheck; Key:'system_title_bar';
      Caption:'Use the Windows title bar'; Detail:''),
    (Section:psGeneral; Kind:pkChoice; Key:'tools_side';
      Caption:'Tools panel side'; Detail:''),
    (Section:psGeneral; Kind:pkChoice; Key:'rail_side';
      Caption:'Navigation rail side'; Detail:''),
    (Section:psGeneral; Kind:pkChoice; Key:'scroll_animation';
      Caption:'Animation effects'; Detail:''),
    (Section:psGeneral; Kind:pkCheck; Key:'reopen_last_session';
      Caption:'Reopen the files from the last session'; Detail:''),
    (Section:psGeneral; Kind:pkCheck; Key:'restore_last_view';
      Caption:'Restore the last page, zoom and layout when reopening a document'; Detail:''),
    (Section:psGeneral; Kind:pkCheck; Key:'reload_changed_files';
      Caption:'Reload documents when their files change on disk'; Detail:''),
    (Section:psGeneral; Kind:pkCheck; Key:'show_secured_notice';
      Caption:'Show a notice when a document is secured'; Detail:''),
    (Section:psGeneral; Kind:pkInteger; Key:'recent_limit';
      Caption:'Recent files to keep'; Detail:''),
    (Section:psAppearance; Kind:pkChoice; Key:'theme';
      Caption:'Theme'; Detail:''),
    (Section:psAppearance; Kind:pkCheck; Key:'highlight_fields';
      Caption:'Highlight form fields'; Detail:''),
    (Section:psDocuments; Kind:pkChoice; Key:'layout';
      Caption:'Default page display'; Detail:''),
    (Section:psDocuments; Kind:pkCheck; Key:'page_gaps';
      Caption:'Show gaps between pages'; Detail:''),
    (Section:psDocuments; Kind:pkCheck; Key:'full_screen_fill';
      Caption:'Full screen fills the screen with one page at a time'; Detail:''),
    (Section:psDocuments; Kind:pkCheck; Key:'full_screen_escape';
      Caption:'Esc leaves full screen'; Detail:''),
    (Section:psDocuments; Kind:pkChoice; Key:'default_zoom';
      Caption:'Default zoom'; Detail:''),
    (Section:psDocuments; Kind:pkInteger; Key:'custom_zoom';
      Caption:'Custom zoom (%)'; Detail:''),
    (Section:psDocuments; Kind:pkCheck; Key:'always_default_view';
      Caption:'Always use my default zoom and page layout'; Detail:''),
    (Section:psDocuments; Kind:pkChoice; Key:'scroll_speed';
      Caption:'Scroll speed'; Detail:'Mouse wheel and arrow keys'),
    (Section:psDocuments; Kind:pkCheck; Key:'tools_open';
      Caption:'Show the Tools panel'; Detail:''),
    (Section:psDocuments; Kind:pkCheck; Key:'inspector_open';
      Caption:'Show the inspector panel'; Detail:''),
    (Section:psComment; Kind:pkText; Key:'comment_author';
      Caption:'Name on new comments'; Detail:''),
    (Section:psFillSign; Kind:pkCheck; Key:'fill_lock_on_save';
      Caption:'Flatten Fill && Sign when saving'; Detail:'Text, marks and signatures become part of the page.'),
    (Section:psFillSign; Kind:pkEditableChoice; Key:'fill_date_format';
      Caption:'Date pattern'; Detail:'Use d, m and y to show the day, month and year.'),
    (Section:psFillSign; Kind:pkEditableChoice; Key:'fill_date_language';
      Caption:'Date language'; Detail:'Use auto or a Windows language code such as vi-VN.')
  );
  Themes: array[0..2] of string = ('system', 'light', 'dark');

type
  TPreferencesForm = class(TModalLayoutForm)
  private
    FCurrent, FDefaults, FChanges: TJSONObject;
    FTheme: TChromeTheme;
    FSections: array[TSection] of TChromeFrame;
    FRows: array[TPreference] of TRow;
    FSearch: TEdit;
    FBody: TDarkScrollContainer;
    FEmpty, FExample, FError: TLabel;
    FReady: Boolean;
    function MakeLabel(ParentControl: TWinControl; const LabelText: string; X, Y: Integer): TLabel;
    function MakeButton(ParentControl: TWinControl; const LabelText: string;
      X, Y, W: Integer; Style: TChromeButtonStyle; Handler: TNotifyEvent): TChromeButton;
    procedure MakeRow(Preference: TPreference);
    procedure RevealFocusedSetting(Sender: TObject);
    procedure SetValues(Values: TJSONObject);
    procedure RefreshRows(Sender: TObject);
    procedure UpdateDate(Sender: TObject);
    procedure RestoreDefaults(Sender: TObject);
    procedure ApplyChanges(Sender: TObject);
    procedure CancelChanges(Sender: TObject);
    procedure ShowPreferences(Sender: TObject);
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor CreatePreferences(AOwner: TForm; const Theme: TChromeTheme;
      Current, Defaults: TJSONObject);
    destructor Destroy; override;
  end;

function TPreferencesForm.MakeLabel(ParentControl: TWinControl; const LabelText: string;
  X, Y: Integer): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := ParentControl;
  Result.Caption := LabelText;
  Result.ShowAccelChar := False;
  Result.Left := X;
  Result.Top := Y;
end;

function TPreferencesForm.MakeButton(ParentControl: TWinControl; const LabelText: string;
  X, Y, W: Integer; Style: TChromeButtonStyle; Handler: TNotifyEvent): TChromeButton;
begin
  Result := TChromeButton.Create(Self);
  Result.Parent := ParentControl;
  Result.SetBounds(X, Y, W, 34);
  Result.Caption := LabelText;
  Result.AccessibleName := LabelText;
  Result.Style := Style;
  Result.UseTheme(FTheme);
  Result.OnClick := Handler;
end;

procedure TPreferencesForm.MakeRow(Preference: TPreference);
var
  Row: TPanel;
  Box: TCheckBox;
  Choice: TComboBox;
  Edit: TEdit;
  Prompt, Detail: TLabel;
  LabelText: string;
begin
  LabelText := Specs[Preference].Caption;
  Row := TPanel.Create(Self);
  Row.Parent := FSections[Specs[Preference].Section];
  Row.BevelOuter := bvNone;
  Row.ParentColor := True;
  Row.SetBounds(12, 36, 584, 42);
  FRows[Preference].Container := Row;
  if Specs[Preference].Kind = pkCheck then
  begin
    Box := TCheckBox.Create(Self);
    Box.Parent := Row;
    Box.SetBounds(4, 4, 572, 30);
    Box.Anchors := [akLeft, akTop, akRight];
    Box.Caption := LabelText;
    FRows[Preference].Editor := Box;
  end
  else
  begin
    Prompt := MakeLabel(Row, LabelText, 7, 11);
    if Specs[Preference].Kind in [pkChoice, pkEditableChoice] then
    begin
      Choice := TComboBox.Create(Self);
      Choice.Parent := Row;
      Choice.Color := FTheme.Surface;
      Choice.Style := csDropDownList;
      if Specs[Preference].Kind = pkEditableChoice then Choice.Style := csDropDown;
      case Preference of
        prTheme: Choice.Items.AddStrings(['System', 'Light', 'Dark']);
        prToolsSide, prRailSide: Choice.Items.AddStrings(['Left', 'Right']);
        prScrollAnimation: Choice.Items.AddStrings(['Use system setting', 'On', 'Off']);
        prLayout: Choice.Items.AddStrings(['Continuous', 'Single page', 'Two-page view',
          'Two-page view, continuous', 'Two-page view with cover', 'Two-page view with cover, continuous']);
        prDefaultZoom: Choice.Items.AddStrings(['Fit page', 'Fit width', 'Fit height', 'Actual size', 'Custom']);
        prScrollSpeed: Choice.Items.AddStrings(['Slow', 'Normal', 'Fast']);
        prDatePattern: Choice.Items.AddStrings(['m/d/yyyy', 'mm/dd/yyyy', 'dd/mm/yyyy',
          'yyyy-mm-dd', 'd mmmm yyyy', 'mmmm d, yyyy']);
        prDateLanguage: Choice.Items.AddStrings(['auto', 'en-US', 'en-GB', 'es-ES',
          'fr-FR', 'de-DE', 'ar-SA', 'ja-JP', 'vi-VN', 'zh-CN', 'he-IL']);
      end;
      Choice.DropDownCount := Min(10, Choice.Items.Count);
      Choice.SetBounds(332, 5, 246, 30);
      Choice.Anchors := [akTop, akRight];
      if Preference in [prDatePattern, prDateLanguage] then Choice.OnChange := @UpdateDate;
      FRows[Preference].Editor := Choice;
    end
    else
    begin
      Edit := TEdit.Create(Self);
      Edit.Parent := Row;
      Edit.Color := FTheme.Surface;
      Edit.SetBounds(332, 5, 246, 30);
      Edit.Anchors := [akTop, akRight];
      Edit.NumbersOnly := Specs[Preference].Kind = pkInteger;
      if Edit.NumbersOnly then
      begin
        Edit.Width := 66;
        Edit.Left := 512;
      end;
      FRows[Preference].Editor := Edit;
    end;
    Prompt.FocusControl := FRows[Preference].Editor;
  end;
  FRows[Preference].Editor.AccessibleName := StringReplace(LabelText, '&&', '&', [rfReplaceAll]);
  TWinControl(FRows[Preference].Editor).OnEnter := @RevealFocusedSetting;
  if Specs[Preference].Detail <> '' then
  begin
    Detail := MakeLabel(Row, Specs[Preference].Detail, 7, 38);
    Detail.Font.Color := FTheme.Muted;
    FRows[Preference].Editor.AccessibleDescription := Detail.Caption;
  end;
end;

procedure TPreferencesForm.RevealFocusedSetting(Sender: TObject);
begin
  FBody.ScrollInView(TWinControl(Sender));
end;

constructor TPreferencesForm.CreatePreferences(AOwner: TForm; const Theme: TChromeTheme;
  Current, Defaults: TJSONObject);
var
  Footer: TPanel;
  Section: TSection;
  Preference: TPreference;
  Button: TChromeButton;
  Card: TChromeFrame;
  Heading, SearchPrompt: TLabel;
begin
  inherited CreateNew(AOwner);
  FCurrent := Current;
  FDefaults := Defaults;
  FTheme := Theme;
  Caption := 'Preferences';
  AccessibleName := Caption;
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  KeyPreview := True;
  ClientWidth := 660;
  ClientHeight := 520;
  Font.Color := Theme.Text;
  Color := Theme.Workspace;

  FSearch := TEdit.Create(Self);
  FSearch.Parent := Self;
  FSearch.Color := Theme.Surface;
  FSearch.SetBounds(114, 14, 246, 30);
  SearchPrompt := MakeLabel(Self, 'Search settings', 14, 20);
  SearchPrompt.FocusControl := FSearch;
  FSearch.AccessibleName := 'Search settings';
  FSearch.OnChange := @RefreshRows;
  FBody := TDarkScrollContainer.Create(Self);
  FBody.Parent := Self;
  FBody.SetBounds(14, 54, 646, 402);
  FBody.Anchors := [akLeft, akTop, akRight, akBottom];
  FBody.BorderStyle := bsNone;
  FBody.HorzScrollBar.Visible := False;
  FBody.VertScrollBar.Tracking := True;
  FBody.UseTheme(Theme);
  FBody.Color := Theme.Workspace;
  FBody.AccessibleName := 'Settings';
  FEmpty := MakeLabel(FBody, 'No settings match your search.', 1, 5);
  FEmpty.Font.Color := Theme.Muted;
  for Section := Low(TSection) to High(TSection) do
  begin
    Card := TChromeFrame.Create(Self);
    Card.Parent := FBody;
    Card.BevelOuter := bvNone;
    Card.Color := Theme.Surface;
    Card.UseFrame(Theme.Workspace, Theme.Border);
    Card.SetBounds(0, 0, 620, 120);
    Card.AccessibleName := SectionNames[Section];
    Heading := MakeLabel(Card, SectionNames[Section], 14, 10);
    Heading.Font.Height := -19;
    Heading.Font.Style := [fsBold];
    FSections[Section] := Card;
  end;
  for Preference := Low(TPreference) to High(TPreference) do MakeRow(Preference);
  FExample := MakeLabel(FSections[psFillSign], '', 19, 0);
  FExample.AccessibleName := 'Date preview';
  FExample.Font.Color := Theme.Muted;

  Footer := TPanel.Create(Self);
  Footer.Parent := Self;
  Footer.SetBounds(0, 462, 660, 58);
  Footer.Anchors := [akLeft, akRight, akBottom];
  Footer.BevelOuter := bvNone;
  Footer.Color := Theme.Surface;
  MakeButton(Footer, 'Restore defaults', 12, 12, 144, cbPlain, @RestoreDefaults);
  FError := MakeLabel(Footer, '', 166, 13);
  FError.SetBounds(166, 10, 254, 42);
  FError.AutoSize := False;
  FError.WordWrap := True;
  FError.AccessibleName := 'Preferences status';
  Button := MakeButton(Footer, 'Cancel', 432, 12, 102, cbOutline, @CancelChanges);
  Button.Anchors := [akTop, akRight];
  Button := MakeButton(Footer, 'OK', 545, 12, 102, cbPrimary, @ApplyChanges);
  Button.Anchors := [akTop, akRight];

  SetValues(FCurrent);
  ActiveControl := FSearch;
  OnShow := @ShowPreferences;
end;

destructor TPreferencesForm.Destroy;
begin
  FChanges.Free;
  inherited Destroy;
end;

procedure TPreferencesForm.SetValues(Values: TJSONObject);
var
  Preference: TPreference;
  Editor: TWinControl;
  Key, Value: string;
  Index: Integer;
begin
  for Preference := Low(TPreference) to High(TPreference) do
  begin
    Editor := FRows[Preference].Editor;
    Key := Specs[Preference].Key;
    case Specs[Preference].Kind of
      pkCheck: TCheckBox(Editor).Checked := Values.Get(Key, FDefaults.Get(Key, False));
      pkInteger: TEdit(Editor).Text := IntToStr(Values.Get(Key, FDefaults.Get(Key, 0)));
      pkText: TEdit(Editor).Text := Values.Get(Key, FDefaults.Get(Key, ''));
      pkEditableChoice: TComboBox(Editor).Text := Values.Get(Key, FDefaults.Get(Key, ''));
      pkChoice:
        begin
          if Preference = prTheme then
          begin
            Value := Values.Get(Key, FDefaults.Get(Key, 'system'));
            Index := 0;
            if SameText(Value, 'light') then Index := 1;
            if SameText(Value, 'dark') then Index := 2;
          end
          else Index := Values.Get(Key, FDefaults.Get(Key, 0));
          TComboBox(Editor).ItemIndex := EnsureRange(Index, 0, TComboBox(Editor).Items.Count - 1);
        end;
    end;
  end;
  UpdateDate(nil);
end;

procedure TPreferencesForm.RefreshRows(Sender: TObject);
var
  Y, RowY, H, W, Gap: Integer;
  Section: TSection;
  Preference: TPreference;
  Query, Entry: string;
  SectionCard: TChromeFrame;
  ShowRow, Any, MatchSection: Boolean;
begin
  if not FReady then Exit;
  Query := LowerCase(Trim(FSearch.Text));
  FBody.DisableAlign;
  try
    FBody.VertScrollBar.Position := 0;
    FBody.VertScrollBar.Increment := Scale96ToForm(SettingRowHeight div 2);
    Y := 0;
    Gap := Scale96ToForm(12);
    W := FBody.Width - Scale96ToForm(18);
    Any := False;
    for Section := Low(TSection) to High(TSection) do
    begin
      SectionCard := FSections[Section];
      MatchSection := (Query = '') or (Pos(Query, LowerCase(SectionNames[Section])) > 0);
      RowY := Scale96ToForm(40);
      for Preference := Low(TPreference) to High(TPreference) do
      begin
        if Specs[Preference].Section <> Section then Continue;
        Entry := Specs[Preference].Caption + ' ' + Specs[Preference].Detail + ' ' + Specs[Preference].Key;
        ShowRow := MatchSection or (Pos(Query, LowerCase(Entry)) > 0);
        FRows[Preference].Container.Visible := ShowRow;
        if not ShowRow then Continue;
        if Specs[Preference].Detail <> '' then H := Scale96ToForm(62) else H := Scale96ToForm(SettingRowHeight);
        FRows[Preference].Container.SetBounds(Gap, RowY, W - 2 * Gap, H);
        Inc(RowY, H);
      end;
      SectionCard.Visible := RowY > Scale96ToForm(40);
      if not SectionCard.Visible then Continue;
      if Section = psFillSign then
      begin
        FExample.Visible := FRows[prDatePattern].Container.Visible or FRows[prDateLanguage].Container.Visible;
        FExample.Top := RowY;
        if FExample.Visible then Inc(RowY, Scale96ToForm(23));
      end;
      Any := True;
      H := RowY + Gap;
      SectionCard.SetBounds(0, Y, W, H);
      Inc(Y, H + Gap);
    end;
    FEmpty.Visible := not Any;
  finally
    FBody.EnableAlign;
  end;
end;

procedure TPreferencesForm.UpdateDate(Sender: TObject);
var
  Pattern, Language: string;
begin
  if FExample = nil then Exit;
  Pattern := TComboBox(FRows[prDatePattern].Editor).Text;
  Language := Trim(TComboBox(FRows[prDateLanguage].Editor).Text);
  try
    FExample.Caption := 'Today is ' + FillDate(Pattern, Language);
  except
    on E: EPdf do FExample.Caption := E.Message;
  end;
end;

procedure TPreferencesForm.RestoreDefaults(Sender: TObject);
begin
  SetValues(FDefaults);
  FError.Caption := 'Defaults restored. Select OK to apply.';
end;

procedure TPreferencesForm.ApplyChanges(Sender: TObject);
var
  Preference: TPreference;
  Editor: TWinControl;
  Key, Value, Pattern, Language: string;
  Index, PriorIndex: Integer;
  Flag: Boolean;
  Changes: TJSONObject;

  procedure ValidateInteger(Field: TPreference; Lower, Upper: Integer; const ErrorText: string);
  begin
    Preference := Field;
    if not TryStrToInt(TEdit(FRows[Field].Editor).Text, Index) or
      (Index < Lower) or (Index > Upper) then raise EPdf.Create(ErrorText);
  end;

begin
  FError.Caption := '';
  try
    ValidateInteger(prRecentFiles, 0, 50, 'Enter a recent file limit between 0 and 50.');
    ValidateInteger(prCustomZoom, 5, 3200, 'Enter a custom zoom between 5% and 3200%.');
    Pattern := TComboBox(FRows[prDatePattern].Editor).Text;
    Language := Trim(TComboBox(FRows[prDateLanguage].Editor).Text);
    Preference := prDateLanguage;
    FillDate('d', Language);
    Preference := prDatePattern;
    FillDate(Pattern, Language);
  except
    on E: EPdf do
    begin
      FSearch.Clear;
      RefreshRows(nil);
      FRows[Preference].Editor.SetFocus;
      if FRows[Preference].Editor is TEdit then TEdit(FRows[Preference].Editor).SelectAll;
      FError.Caption := E.Message;
      Exit;
    end;
  end;
  Changes := TJSONObject.Create;
  try
    for Preference := Low(TPreference) to High(TPreference) do
    begin
      Editor := FRows[Preference].Editor;
      Key := Specs[Preference].Key;
      case Specs[Preference].Kind of
        pkCheck:
          begin
            Flag := TCheckBox(Editor).Checked;
            if Flag <> FCurrent.Get(Key, FDefaults.Get(Key, False)) then Changes.Add(Key, Flag);
          end;
        pkInteger, pkChoice:
          begin
            if Preference = prTheme then
            begin
              Value := Themes[TComboBox(Editor).ItemIndex];
              if not SameText(Value, FCurrent.Get(Key, FDefaults.Get(Key, 'system'))) then Changes.Add(Key, Value);
            end
            else
            begin
              if Specs[Preference].Kind = pkInteger then Index := StrToInt(TEdit(Editor).Text)
              else Index := TComboBox(Editor).ItemIndex;
              PriorIndex := FCurrent.Get(Key, FDefaults.Get(Key, 0));
              if Index <> PriorIndex then Changes.Add(Key, Index);
            end;
          end;
        pkText, pkEditableChoice:
          begin
            case Preference of
              prDatePattern: Value := Pattern;
              prDateLanguage: Value := Language;
              else Value := TEdit(Editor).Text;
            end;
            if Value <> FCurrent.Get(Key, FDefaults.Get(Key, '')) then Changes.Add(Key, Value);
          end;
      end;
    end;
    FChanges := Changes;
    Changes := nil;
    ModalResult := mrOk;
  finally
    Changes.Free;
  end;
end;

procedure TPreferencesForm.CancelChanges(Sender: TObject);
begin
  ModalResult := mrCancel;
end;

procedure TPreferencesForm.ShowPreferences(Sender: TObject);
var
  Preference: TPreference;
  Dark: Boolean;
begin
  FReady := True;
  RefreshRows(nil);
  Dark := ColorToRGB(FTheme.Text) = ColorToRGB(WorkbenchTheme(True).Text);
  SetTitleTheme(Self, Dark);
  SetNativeTheme(FSearch, Dark);
  for Preference := Low(TPreference) to High(TPreference) do
    SetNativeTheme(FRows[Preference].Editor, Dark);
end;

procedure TPreferencesForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_F) and (Shift = [ssCtrl]) then
  begin
    FSearch.SetFocus;
    FSearch.SelectAll;
    Key := 0;
  end
  else if (Key = VK_ESCAPE) and (Shift = []) then
  begin
    if (ActiveControl is TComboBox) and TComboBox(ActiveControl).DroppedDown then Exit;
    CancelChanges(nil);
    Key := 0;
  end
  else if (Key = VK_RETURN) and (Shift = [ssCtrl]) then
  begin
    ApplyChanges(nil);
    Key := 0;
  end;
  inherited KeyDown(Key, Shift);
end;

function EditPreferences(Owner: TForm; const Theme: TChromeTheme;
  Current, Defaults: TJSONObject; out Changes: TJSONObject): Boolean;
var
  Dialog: TPreferencesForm;
begin
  Changes := nil;
  Dialog := TPreferencesForm.CreatePreferences(Owner, Theme, Current, Defaults);
  try
    Result := Dialog.ShowModal = mrOk;
    if Result then
    begin
      Changes := Dialog.FChanges;
      Dialog.FChanges := nil;
    end;
  finally
    Dialog.Free;
  end;
end;

end.
