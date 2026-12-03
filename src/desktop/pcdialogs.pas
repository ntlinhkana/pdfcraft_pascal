unit pcdialogs;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, Controls, Graphics, Forms, StdCtrls, ExtCtrls,
  ComCtrls, fpjson, pcbase, pcchrome, pcdocument, pcsession;

type
  TModalLayoutForm = class(TForm)
  public
    constructor CreateNew(AOwner: TComponent; Num: Integer = 0); override;
    function ShowModal: Integer; override;
  end;

  TPaletteItem = record
    Id: Integer;
    LabelText, Section, Keywords: string;
    Glyph: Word;
    Enabled: Boolean;
  end;
  TPaletteItems = array of TPaletteItem;
  TDialogField = record
    LabelText, Value: string;
    Secret, Locked: Boolean;
  end;
  TDialogFields = array of TDialogField;
  TPickSourceFiles = function(Multi: Boolean; out Files: TStringArray): Boolean of object;

function Field(const LabelText, Value: string; Secret: Boolean = False;
  Locked: Boolean = False): TDialogField;
function EditFields(Owner: TForm; const Title: string; var Fields: TDialogFields;
  const Confirm: string = 'OK'; const CheckLabel: string = ''; Checked: PBoolean = nil;
  const CheckLabel2: string = ''; Checked2: PBoolean = nil): Boolean;
function ChooseValue(Owner: TForm; const Title, LabelText, Current: string;
  const Options: TStringArray; AllowText: Boolean; out Value: string): Boolean;
function ChooseValues(Owner: TForm; const Title, LabelText: string; const Options: TStringArray;
  const Initial: TIntArray; out Values: TStringArray): Boolean;
function EditLongText(Owner: TForm; const Title, LabelText: string; var Text: string;
  Decorative: PBoolean = nil): Boolean;
function EditPdfTextDialog(Owner: TForm; const Theme: TChromeTheme; const Problem: string;
  var Text: string; out SaveAfter: Boolean): Boolean;
function PasswordDialog(Owner: TForm; const Title: string; out Password: string): Boolean;
function ChooseSavePath(Owner: TForm; const Suggested, Filter, Extension, StartFolder: string;
  const Theme: TChromeTheme; out Target: string): Boolean;
function WaitForPdfValidation(Owner: TForm; const Theme: TChromeTheme; Poll: TValidationPoll): Boolean;
function WaitForPdfWork(Owner: TForm; const Theme: TChromeTheme; Poll: TValidationPoll;
  const Title, Detail, CancelText: string): Boolean;
function RecoverChangesDialog(Owner: TForm; const DocumentTitle: string): Boolean;
function ConfirmPdfAction(Owner: TForm; const Title, Detail, MainLabel, SecondLabel: string;
  IncludeCancel: Boolean; const Theme: TChromeTheme): Integer;
function CombineFilesDialog(Owner: TForm; const Theme: TChromeTheme; PickFiles: TPickSourceFiles;
  out Files: TStringArray): Boolean;
function CommandPalette(Owner: TForm; const Items: TPaletteItems; const Theme: TChromeTheme;
  Dark: Boolean; TopOffset: Integer; out Choice: Integer): Boolean;
function PropertiesDialog(Owner: TForm; Info: TJSONObject; Editable: Boolean;
  out Changes: TJSONObject; SecurityTab: Boolean = False): Boolean;
function FormFieldPropertiesDialog(Owner: TForm; const FieldInfo: TFormField;
  Info: TJSONObject; out Changes: TJSONObject): Boolean;

implementation

uses LCLType, StrUtils, Math, Windows, Dialogs;

type
  TPdfTextMemo = class(TMemo)
  public
    property AutoSelect;
  end;

  TDecorativeCheckBox = class(TCheckBox)
  protected
    procedure DoClickOnChange; override;
  public
    AltText: TMemo;
  end;

  TPdfTextEditForm = class(TModalLayoutForm)
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  end;

  TCombineFilesForm = class(TForm)
  private
    FFiles: TListBox;
    FPath: TEdit;
    FPathStatus: TLabel;
    FPick: TPickSourceFiles;
    FAdd, FEarlier, FLater, FRemove, FCombine: TButton;
    procedure AddFiles(Sender: TObject);
    procedure AddPath(Sender: TObject);
    procedure PathKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure MoveFile(Sender: TObject);
    procedure RemoveFile(Sender: TObject);
    procedure SelectionChanged(Sender: TObject; User: Boolean);
    procedure UpdateButtons;
  public
    constructor CreateCombine(AOwner: TForm; const Theme: TChromeTheme; PickFiles: TPickSourceFiles);
  end;

  TSavePathForm = class(TForm)
  private
    FPath: TEdit;
    FStatus: TLabel;
    FFilter, FExtension, FFolder, FTarget: string;
    procedure Browse(Sender: TObject);
    procedure Save(Sender: TObject);
    procedure Cancel(Sender: TObject);
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor CreateSave(AOwner: TForm; const Suggested, Filter, Extension, StartFolder: string;
      const Theme: TChromeTheme);
  end;

  TPdfWorkForm = class(TForm)
  private
    FPoll: TValidationPoll;
    FTimer: TTimer;
    FError: string;
    procedure Check(Sender: TObject);
    procedure CancelWork(Sender: TObject);
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor CreateProgress(AOwner: TForm; const Theme: TChromeTheme; Poll: TValidationPoll;
      const Title, Detail, CancelText: string);
  end;

  TPaletteForm = class(TForm)
  private
    FItems: TPaletteItems;
    FTheme: TChromeTheme;
    FSearch: TEdit;
    FList: TListBox;
    FEmpty: TLabel;
    FDark: Boolean;
    FPPI, FTopOffset, FHover: Integer;
    function Px(Value: Integer): Integer;
    function MatchIndex: Integer;
    procedure LayoutMatches;
    procedure RoundedWindow(Sender: TObject);
    procedure Changed(Sender: TObject);
    procedure KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DrawMatch(Control: TWinControl; Index: Integer; Bounds: TRect; State: LCLType.TOwnerDrawState);
    procedure PointToMatch(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure LeaveList(Sender: TObject);
    procedure ClickMatch(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure Selected(Sender: TObject);
  protected
    procedure Paint; override;
  public
    constructor CreatePalette(AOwner: TForm; const Items: TPaletteItems;
      const Theme: TChromeTheme; Dark: Boolean; TopOffset: Integer);
    function Choice: Integer;
  end;

function DocumentsFolder(Owner: HWND; Kind: Integer; Token: THandle; Flags: DWORD; Path: PWideChar): HResult;
  stdcall; external 'shell32.dll' name 'SHGetFolderPathW';

constructor TPdfWorkForm.CreateProgress(AOwner: TForm; const Theme: TChromeTheme; Poll: TValidationPoll;
  const Title, Detail, CancelText: string);
var
  Notice: TLabel;
  CancelButton: TChromeButton;
begin
  inherited CreateNew(AOwner);
  FPoll := Poll;
  Caption := Title;
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 390;
  ClientHeight := 106;
  KeyPreview := True;
  Color := Theme.Surface;
  Font.Assign(AOwner.Font);
  Font.Color := Theme.Text;
  Notice := TLabel.Create(Self);
  Notice.Parent := Self;
  Notice.SetBounds(16, 18, 358, 30);
  Notice.Caption := Detail;
  CancelButton := TChromeButton.Create(Self);
  CancelButton.Parent := Self;
  CancelButton.UseTheme(Theme);
  CancelButton.SetBounds(261, 56, 113, 32);
  CancelButton.Caption := CancelText;
  CancelButton.AccessibleName := CancelButton.Caption;
  CancelButton.Style := cbOutline;
  CancelButton.OnClick := @CancelWork;
  ActiveControl := CancelButton;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 25;
  FTimer.OnTimer := @Check;
  FTimer.Enabled := True;
end;

procedure TPdfWorkForm.Check(Sender: TObject);
begin
  try
    if not FPoll() then Exit;
    FTimer.Enabled := False;
    ModalResult := mrOk;
  except
    on E: Exception do
    begin
      FTimer.Enabled := False;
      FError := E.Message;
      ModalResult := mrAbort;
    end;
  end;
end;

procedure TPdfWorkForm.CancelWork(Sender: TObject);
begin
  FTimer.Enabled := False;
  ModalResult := mrCancel;
end;

procedure TPdfWorkForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if Key <> VK_ESCAPE then inherited KeyDown(Key, Shift)
  else
  begin
    Key := 0;
    CancelWork(Self);
  end;
end;

function WaitForPdfValidation(Owner: TForm; const Theme: TChromeTheme; Poll: TValidationPoll): Boolean;
begin
  Result := WaitForPdfWork(Owner, Theme, Poll, 'Saving PDF',
    'Checking the PDF before replacing the file…', 'Cancel save');
end;

function WaitForPdfWork(Owner: TForm; const Theme: TChromeTheme; Poll: TValidationPoll;
  const Title, Detail, CancelText: string): Boolean;
var
  Dialog: TPdfWorkForm;
begin
  Dialog := TPdfWorkForm.CreateProgress(Owner, Theme, Poll, Title, Detail, CancelText);
  try
    Result := Dialog.ShowModal = mrOk;
    if Dialog.FError <> '' then raise EPdf.Create(Dialog.FError);
  finally
    Dialog.Free;
  end;
end;

constructor TSavePathForm.CreateSave(AOwner: TForm; const Suggested, Filter, Extension, StartFolder: string;
  const Theme: TChromeTheme);
var
  Buffer: array[0..MAX_PATH] of WideChar;
  B: TChromeButton;
  Prompt, Title: TLabel;

  function Button(const LabelText: string; X, Y, W: Integer; Handler: TNotifyEvent): TChromeButton;
  begin
    Result := TChromeButton.Create(Self);
    Result.Parent := Self;
    Result.Caption := LabelText;
    Result.AccessibleName := LabelText;
    Result.UseTheme(Theme);
    Result.Style := cbOutline;
    Result.SetBounds(X, Y, W, 32);
    Result.OnClick := Handler;
  end;

begin
  inherited CreateNew(AOwner);
  Caption := 'Save ' + UpperCase(Extension) + ' as';
  if Extension = '' then Caption := 'Save file as';
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  ClientWidth := 590;
  ClientHeight := 211;
  KeyPreview := True;
  Color := Theme.Surface;
  Font.Assign(AOwner.Font);
  Font.Color := Theme.Text;
  FExtension := Extension;
  FFilter := Filter;
  FFolder := StartFolder;
  if not DirectoryExists(FFolder) then
  begin
    Buffer[0] := #0;
    if DocumentsFolder(0, 5, 0, 0, @Buffer[0]) = 0 then FFolder := UTF8Encode(UnicodeString(PWideChar(@Buffer[0])));
    if not DirectoryExists(FFolder) then FFolder := GetCurrentDir;
  end;
  Title := TLabel.Create(Self);
  Title.Parent := Self;
  Title.Caption := Caption;
  Title.Left := 18;
  Title.Top := 12;
  Title.Font.Height := -20;
  Title.Font.Style := [fsBold];
  Prompt := TLabel.Create(Self);
  Prompt.Parent := Self;
  Prompt.Left := 18;
  Prompt.Top := 48;
  Prompt.Caption := 'File path';
  FPath := TEdit.Create(Self);
  FPath.Parent := Self;
  FPath.SetBounds(18, 69, 448, 30);
  FPath.Color := Theme.Surface;
  FPath.Font.Color := Theme.Text;
  FPath.AccessibleName := Prompt.Caption;
  FPath.AccessibleDescription := 'Enter a full path or a filename in the suggested folder.';
  Prompt.FocusControl := FPath;
  FPath.Text := Suggested;
  if ExtractFilePath(Suggested) = '' then FPath.Text := IncludeTrailingPathDelimiter(FFolder) + Suggested;
  Button('Browse…', 478, 65, 94, @Browse);
  FStatus := TLabel.Create(Self);
  FStatus.Parent := Self;
  FStatus.SetBounds(18, 111, 554, 42);
  FStatus.AutoSize := False;
  FStatus.WordWrap := True;
  FStatus.AccessibleName := 'Save status';
  Button('Cancel', 370, 162, 93, @Cancel);
  B := Button('Save file', 477, 162, 95, @Save);
  B.Style := cbPrimary;
  ActiveControl := FPath;
end;

procedure TSavePathForm.Browse(Sender: TObject);
var
  Dialog: TSaveDialog;
begin
  Dialog := TSaveDialog.Create(Self);
  try
    Dialog.Filter := FFilter;
    Dialog.DefaultExt := FExtension;
    Dialog.InitialDir := ExtractFileDir(FPath.Text);
    Dialog.FileName := ExtractFileName(FPath.Text);
    Dialog.Options := [ofPathMustExist, ofEnableSizing, ofNoChangeDir];
    if Dialog.Execute then FPath.Text := Dialog.FileName;
  finally
    Dialog.Free;
  end;
  ActiveControl := FPath;
end;

procedure TSavePathForm.Save(Sender: TObject);
var
  Candidate: string;
begin
  try
    Candidate := Trim(FPath.Text);
    if (Length(Candidate) >= 2) and (Candidate[1] = '"') and (Candidate[Length(Candidate)] = '"') then
      Candidate := Copy(Candidate, 2, Length(Candidate) - 2);
    if (Candidate = '') or (ExtractFileName(Candidate) = '') or DirectoryExists(Candidate) then
      raise EPdf.Create('Enter the filename you want to save.');
    if ExtractFilePath(Candidate) = '' then Candidate := IncludeTrailingPathDelimiter(FFolder) + Candidate;
    if (FExtension <> '') and (ExtractFileExt(Candidate) = '') then Candidate := Candidate + '.' + FExtension;
    Candidate := AbsolutePath(Candidate);
    if not DirectoryExists(ExtractFileDir(Candidate)) then raise EPdf.Create('The selected folder does not exist.');
    if DirectoryExists(Candidate) then raise EPdf.Create('A folder already has that name.');
    if FileExists(Candidate) and (MessageDlg('Replace file',
      ExtractFileName(Candidate) + ' already exists. Replace it?', mtConfirmation, [mbYes, mbNo], 0) <> mrYes) then Exit;
    FTarget := Candidate;
    ModalResult := mrOk;
  except
    on E: Exception do
    begin
      FStatus.Caption := E.Message;
      ActiveControl := FPath;
    end;
  end;
end;

procedure TSavePathForm.Cancel(Sender: TObject);
begin
  ModalResult := mrCancel;
end;

procedure TSavePathForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_RETURN) and (ActiveControl = FPath) then
  begin
    Key := 0;
    Save(Self);
  end
  else if Key = VK_ESCAPE then
  begin
    Key := 0;
    Cancel(Self);
  end
  else inherited KeyDown(Key, Shift);
end;

function ChooseSavePath(Owner: TForm; const Suggested, Filter, Extension, StartFolder: string;
  const Theme: TChromeTheme; out Target: string): Boolean;
var
  Dialog: TSavePathForm;
begin
  Target := '';
  Dialog := TSavePathForm.CreateSave(Owner, Suggested, Filter, Extension, StartFolder, Theme);
  try
    Result := Dialog.ShowModal = mrOk;
    if Result then Target := Dialog.FTarget;
  finally
    Dialog.Free;
  end;
end;

function Field(const LabelText, Value: string; Secret, Locked: Boolean): TDialogField;
begin
  Result.LabelText := LabelText;
  Result.Value := Value;
  Result.Secret := Secret;
  Result.Locked := Locked;
end;

constructor TModalLayoutForm.CreateNew(AOwner: TComponent; Num: Integer);
begin
  inherited CreateNew(AOwner, Num);
  // These callers add the controls after CreateNew has returned. Let LCL
  // scale the complete dialog once its design-coordinate layout is ready.
  Scaled := False;
  if AOwner is TForm then
  begin
    Font.Name := TForm(AOwner).Font.Name;
    Font.Size := TForm(AOwner).Font.Size;
    Font.Style := TForm(AOwner).Font.Style;
  end;
end;

function TModalLayoutForm.ShowModal: Integer;
begin
  Scaled := True;
  Result := inherited ShowModal;
end;

function NewDialog(Owner: TForm; const Title: string; Width, Height: Integer): TForm;
begin
  Result := TModalLayoutForm.CreateNew(Owner);
  Result.Caption := Title;
  Result.Position := poOwnerFormCenter;
  Result.BorderStyle := bsDialog;
  Result.ClientWidth := Width;
  Result.ClientHeight := Height;
end;

function AddButton(Owner: TForm; const Caption: string; Right, ModalCode: Integer): TButton;
begin
  Result := TButton.Create(Owner);
  Result.Parent := Owner;
  Result.Caption := Caption;
  Result.SetBounds(Owner.ClientWidth - Right - 100, Owner.ClientHeight - 45, 100, 29);
  Result.Anchors := [akRight, akBottom];
  Result.ModalResult := ModalCode;
  Result.Default := ModalCode = mrOk;
  Result.Cancel := ModalCode = mrCancel;
end;

constructor TCombineFilesForm.CreateCombine(AOwner: TForm; const Theme: TChromeTheme; PickFiles: TPickSourceFiles);
var
  PathLabel: TLabel;
  AddPathButton: TButton;

  function SourceButton(const LabelText: string; X, Width: Integer; Handler: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Self;
    Result.Caption := LabelText;
    Result.SetBounds(X, 13, Width, 30);
    Result.OnClick := Handler;
  end;

begin
  inherited CreateNew(AOwner);
  FPick := PickFiles;
  Caption := 'Combine files';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 660;
  ClientHeight := 400;
  Font.Assign(AOwner.Font);
  Color := Theme.Surface;
  Font.Color := Theme.Text;
  FAdd := SourceButton('Add files…', 16, 106, @AddFiles);
  FEarlier := SourceButton('Move earlier', 130, 104, @MoveFile);
  FEarlier.Tag := -1;
  FLater := SourceButton('Move later', 242, 94, @MoveFile);
  FLater.Tag := 1;
  FRemove := SourceButton('Remove', 344, 82, @RemoveFile);
  PathLabel := TLabel.Create(Self);
  PathLabel.Parent := Self;
  PathLabel.Caption := 'File path';
  PathLabel.SetBounds(16, 57, 65, 20);
  FPath := TEdit.Create(Self);
  FPath.Parent := Self;
  FPath.SetBounds(91, 52, 451, 30);
  FPath.AccessibleName := PathLabel.Caption;
  FPath.Color := Theme.Surface;
  FPath.Font.Color := Theme.Text;
  FPath.OnKeyDown := @PathKey;
  PathLabel.FocusControl := FPath;
  AddPathButton := SourceButton('Add path', 550, 94, @AddPath);
  AddPathButton.Top := 50;
  FPathStatus := TLabel.Create(Self);
  FPathStatus.Parent := Self;
  FPathStatus.SetBounds(16, 83, 628, 20);
  FPathStatus.AutoSize := False;
  FFiles := TListBox.Create(Self);
  FFiles.Parent := Self;
  FFiles.SetBounds(16, 112, 628, 225);
  FFiles.Color := Theme.Surface;
  FFiles.Font.Color := Theme.Text;
  FFiles.AccessibleName := 'Files to combine';
  FFiles.AccessibleDescription := 'Documents are combined in order from top to bottom.';
  FFiles.OnSelectionChange := @SelectionChanged;
  AddButton(Self, 'Cancel', 16, mrCancel);
  FCombine := AddButton(Self, 'Combine', 126, mrOk);
  ActiveControl := FAdd;
  UpdateButtons;
end;

procedure TCombineFilesForm.SelectionChanged(Sender: TObject; User: Boolean);
begin
  UpdateButtons;
end;

procedure TCombineFilesForm.UpdateButtons;
begin
  FRemove.Enabled := FFiles.ItemIndex >= 0;
  FEarlier.Enabled := FFiles.ItemIndex > 0;
  FLater.Enabled := FRemove.Enabled and (FFiles.ItemIndex < FFiles.Count - 1);
  FCombine.Enabled := FFiles.Count >= 2;
end;

procedure TCombineFilesForm.AddFiles(Sender: TObject);
var
  Files: TStringArray;
  Path: string;
begin
  if not FPick(True, Files) then Exit;
  for Path in Files do FFiles.Items.Add(Path);
  FFiles.ItemIndex := FFiles.Count - 1;
  FPathStatus.Caption := '';
  UpdateButtons;
end;

procedure TCombineFilesForm.AddPath(Sender: TObject);
var
  Path: string;
begin
  Path := Trim(FPath.Text);
  if (Length(Path) >= 2) and (Path[1] = '"') and (Path[Length(Path)] = '"') then
    Path := Copy(Path, 2, Length(Path) - 2);
  try
    if Path = '' then raise EPdf.Create('Enter the path of an existing document.');
    Path := AbsolutePath(Path);
    if not FileExists(Path) then raise EPdf.Create('The file at that path could not be found.');
    FFiles.ItemIndex := FFiles.Items.Add(Path);
    FPath.Clear;
    FPathStatus.Caption := '';
    UpdateButtons;
  except
    on E: EPdf do FPathStatus.Caption := E.Message;
  end;
  FPath.SetFocus;
end;

procedure TCombineFilesForm.PathKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key <> VK_RETURN then Exit;
  Key := 0;
  AddPath(Sender);
end;

procedure TCombineFilesForm.MoveFile(Sender: TObject);
var
  Index, Destination: Integer;
begin
  Index := FFiles.ItemIndex;
  Destination := Index + TButton(Sender).Tag;
  if (Index < 0) or (Destination < 0) or (Destination >= FFiles.Count) then Exit;
  FFiles.Items.Exchange(Index, Destination);
  FFiles.ItemIndex := Destination;
  UpdateButtons;
end;

procedure TCombineFilesForm.RemoveFile(Sender: TObject);
var
  Index: Integer;
begin
  Index := FFiles.ItemIndex;
  if Index < 0 then Exit;
  FFiles.Items.Delete(Index);
  FFiles.ItemIndex := Min(Index, FFiles.Count - 1);
  UpdateButtons;
end;

function CombineFilesDialog(Owner: TForm; const Theme: TChromeTheme; PickFiles: TPickSourceFiles;
  out Files: TStringArray): Boolean;
var
  Dialog: TCombineFilesForm;
  I: Integer;
begin
  Files := nil;
  Dialog := TCombineFilesForm.CreateCombine(Owner, Theme, PickFiles);
  try
    Result := (Dialog.ShowModal = mrOk) and (Dialog.FFiles.Count >= 2);
    if Result then
    begin
      SetLength(Files, Dialog.FFiles.Count);
      for I := 0 to High(Files) do Files[I] := Dialog.FFiles.Items[I];
    end;
  finally
    Dialog.Free;
  end;
end;

procedure AddLabel(Owner: TComponent; Parent: TWinControl; const Text: string;
  X, Y: Integer; Buddy: TWinControl);
var
  L: TLabel;
begin
  L := TLabel.Create(Owner);
  L.Parent := Parent;
  L.Caption := Text;
  L.Left := X;
  L.Top := Y;
  L.FocusControl := Buddy;
  if Buddy <> nil then Buddy.AccessibleName := StringReplace(Text, '&', '', [rfReplaceAll]);
end;

function EditFields(Owner: TForm; const Title: string; var Fields: TDialogFields;
  const Confirm, CheckLabel: string; Checked: PBoolean; const CheckLabel2: string;
  Checked2: PBoolean): Boolean;
var
  Form: TForm;
  I, Y, Height: Integer;
  Edits: array of TEdit;
  Check, Check2: TCheckBox;

  function AddCheck(const Caption: string; State: PBoolean): TCheckBox;
  begin
    Result := nil;
    if State = nil then Exit;
    Result := TCheckBox.Create(Form);
    Result.Parent := Form;
    Result.SetBounds(16, Y, 448, 25);
    Result.Caption := Caption;
    Result.AccessibleName := Caption;
    Result.Checked := State^;
    Inc(Y, 28);
  end;

begin
  Height := 72 + 55 * Length(Fields);
  if Checked <> nil then Inc(Height, 28);
  if Checked2 <> nil then Inc(Height, 28);
  Form := NewDialog(Owner, Title, 480, Height);
  try
    SetLength(Edits, Length(Fields));
    for I := 0 to High(Fields) do
    begin
      Y := 16 + I * 55;
      Edits[I] := TEdit.Create(Form);
      Edits[I].Parent := Form;
      Edits[I].SetBounds(16, Y + 19, 448, 27);
      Edits[I].Text := Fields[I].Value;
      Edits[I].ReadOnly := Fields[I].Locked;
      if Fields[I].Secret then Edits[I].PasswordChar := '*';
      AddLabel(Form, Form, Fields[I].LabelText, 16, Y, Edits[I]);
    end;
    Y := 10 + 55 * Length(Fields);
    Check := AddCheck(CheckLabel, Checked);
    Check2 := AddCheck(CheckLabel2, Checked2);
    AddButton(Form, 'Cancel', 16, mrCancel);
    AddButton(Form, Confirm, 126, mrOk);
    if Length(Edits) > 0 then Form.ActiveControl := Edits[0];
    Result := Form.ShowModal = mrOk;
    if Result then
    begin
      for I := 0 to High(Fields) do Fields[I].Value := Edits[I].Text;
      if Check <> nil then Checked^ := Check.Checked;
      if Check2 <> nil then Checked2^ := Check2.Checked;
    end;
  finally
    Form.Free;
  end;
end;

function ChooseValue(Owner: TForm; const Title, LabelText, Current: string;
  const Options: TStringArray; AllowText: Boolean; out Value: string): Boolean;
var
  Form: TForm;
  Choices: TComboBox;
  S: string;
begin
  Form := NewDialog(Owner, Title, 460, 130);
  try
    Choices := TComboBox.Create(Form);
    Choices.Parent := Form;
    Choices.SetBounds(16, 39, 428, 27);
    if AllowText then Choices.Style := csDropDown else Choices.Style := csDropDownList;
    for S in Options do Choices.Items.Add(S);
    Choices.ItemIndex := Choices.Items.IndexOf(Current);
    if AllowText then Choices.Text := Current;
    AddLabel(Form, Form, LabelText, 16, 16, Choices);
    AddButton(Form, 'Cancel', 16, mrCancel);
    AddButton(Form, 'Apply', 126, mrOk);
    Form.ActiveControl := Choices;
    Result := Form.ShowModal = mrOk;
    if Result then
    begin
      if not AllowText and (Choices.ItemIndex < 0) then Exit(False);
      Value := Choices.Text;
    end;
  finally
    Form.Free;
  end;
end;

function ChooseValues(Owner: TForm; const Title, LabelText: string; const Options: TStringArray;
  const Initial: TIntArray; out Values: TStringArray): Boolean;
var
  Dialog: TForm;
  List: TListBox;
  Value: string;
  I, N: Integer;
begin
  Values := nil;
  Dialog := NewDialog(Owner, Title, 450, 355);
  try
    List := TListBox.Create(Dialog);
    List.Parent := Dialog;
    List.MultiSelect := True;
    List.ExtendedSelect := True;
    List.SetBounds(16, 42, 418, 252);
    List.AccessibleName := LabelText;
    List.AccessibleDescription := 'Hold Control to choose several options or Shift to select a range.';
    for Value in Options do List.Items.Add(Value);
    for I in Initial do if (I > 0) and (I <= List.Count) then List.Selected[I - 1] := True;
    AddLabel(Dialog, Dialog, LabelText, 16, 16, List);
    AddButton(Dialog, 'Cancel', 16, mrCancel);
    AddButton(Dialog, 'Apply', 126, mrOk);
    Dialog.ActiveControl := List;
    Result := Dialog.ShowModal = mrOk;
    if not Result then Exit;
    SetLength(Values, List.Count);
    N := 0;
    for I := 0 to List.Count - 1 do
      if List.Selected[I] then
      begin
        Values[N] := List.Items[I];
        Inc(N);
      end;
    SetLength(Values, N);
  finally
    Dialog.Free;
  end;
end;

procedure TDecorativeCheckBox.DoClickOnChange;
begin
  inherited DoClickOnChange;
  if AltText <> nil then AltText.Enabled := not Checked;
end;

function EditLongText(Owner: TForm; const Title, LabelText: string; var Text: string;
  Decorative: PBoolean): Boolean;
var
  Dialog: TForm;
  Memo: TMemo;
  Artifact: TDecorativeCheckBox;
begin
  Dialog := NewDialog(Owner, Title, 520, 305);
  try
    Artifact := nil;
    Memo := TMemo.Create(Dialog);
    Memo.Parent := Dialog;
    Memo.SetBounds(16, 41, 488, 204);
    Memo.ScrollBars := ssAutoVertical;
    Memo.Text := Text;
    Memo.AccessibleName := LabelText;
    AddLabel(Dialog, Dialog, LabelText, 16, 16, Memo);
    if Decorative <> nil then
    begin
      Memo.Height := 176;
      Artifact := TDecorativeCheckBox.Create(Dialog);
      Artifact.Parent := Dialog;
      Artifact.AltText := Memo;
      Artifact.Left := 16;
      Artifact.Top := 229;
      Artifact.Caption := 'Mark as decorative';
      Artifact.AccessibleName := Artifact.Caption;
      Artifact.AccessibleDescription := 'The artwork stays visible and is skipped by assistive technology.';
    end;
    AddButton(Dialog, 'Cancel', 16, mrCancel);
    AddButton(Dialog, 'Apply', 126, mrOk);
    Dialog.ActiveControl := Memo;
    Result := Dialog.ShowModal = mrOk;
    if Result then
    begin
      Text := Memo.Text;
      if Decorative <> nil then Decorative^ := Artifact.Checked;
    end;
  finally
    Dialog.Free;
  end;
end;

procedure TPdfTextEditForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if Shift = [ssCtrl] then
    case Key of
      VK_A:
        if ActiveControl is TMemo then
        begin
          TMemo(ActiveControl).SelectAll;
          Key := 0;
        end;
      VK_S:
        begin
          ModalResult := mrYes;
          Key := 0;
        end;
      VK_RETURN:
        begin
          ModalResult := mrOk;
          Key := 0;
        end;
    end;
  if Key <> 0 then inherited KeyDown(Key, Shift);
end;

function EditPdfTextDialog(Owner: TForm; const Theme: TChromeTheme; const Problem: string;
  var Text: string; out SaveAfter: Boolean): Boolean;
var
  Dialog: TPdfTextEditForm;
  Memo: TPdfTextMemo;
  Status: TLabel;
  Choice: Integer;
begin
  Dialog := TPdfTextEditForm.CreateNew(Owner);
  try
    Dialog.Caption := 'Edit existing text';
    Dialog.Position := poOwnerFormCenter;
    Dialog.BorderStyle := bsDialog;
    Dialog.ClientWidth := 582;
    Dialog.ClientHeight := 323;
    Dialog.KeyPreview := True;
    Dialog.Color := Theme.Surface;
    Dialog.Font.Color := Theme.Text;
    Memo := TPdfTextMemo.Create(Dialog);
    Memo.Parent := Dialog;
    Memo.SetBounds(16, 41, 550, 190);
    Memo.ScrollBars := ssAutoVertical;
    Memo.AutoSelect := True;
    Memo.Color := Theme.Surface;
    Memo.Font.Color := Theme.Text;
    Memo.AccessibleName := 'Replacement text';
    Memo.AccessibleDescription := 'Control+Enter applies changes. Control+S applies and saves the PDF.';
    Memo.Text := Text;
    AddLabel(Dialog, Dialog, 'Replacement text', 16, 16, Memo);
    Status := TLabel.Create(Dialog);
    Status.Parent := Dialog;
    Status.SetBounds(16, 237, 550, 37);
    Status.AutoSize := False;
    Status.WordWrap := True;
    Status.Caption := Problem;
    AddButton(Dialog, 'Cancel', 16, mrCancel);
    AddButton(Dialog, 'Apply', 126, mrOk);
    AddButton(Dialog, 'Save PDF', 236, mrYes);
    Dialog.ActiveControl := Memo;
    Choice := Dialog.ShowModal;
    Result := Choice in [mrOk, mrYes];
    SaveAfter := Choice = mrYes;
    if Result then Text := Memo.Text;
  finally
    Dialog.Free;
  end;
end;

function FormFieldPropertiesDialog(Owner: TForm; const FieldInfo: TFormField;
  Info: TJSONObject; out Changes: TJSONObject): Boolean;
const
  Coordinates: array[0..3] of string = ('Left', 'Top', 'Right', 'Bottom');
var
  Dialog: TForm;
  Pages: TPageControl;
  General, Options, Layout: TTabSheet;
  FieldName, Tooltip, DefaultValue, MaximumLength, Caption: TEdit;
  Required, ReadOnly, Locked, Multiline: TCheckBox;
  PositionEdits: array[0..3] of TEdit;
  Align, Rotation: TComboBox;
  Bounds, NewBounds: TJSONArray;
  NamePart, OldAlignment: string;
  OldRotation, I, N: Integer;
  Number: Double;
  TextField, ChoiceField, DrawsAppearance, Moved: Boolean;

  function Tab(const LabelText: string): TTabSheet;
  begin
    Result := TTabSheet.Create(Dialog);
    Result.PageControl := Pages;
    Result.Caption := LabelText;
  end;

  function Input(EditPage: TTabSheet; const LabelText, Value: string; X, Y, Width: Integer): TEdit;
  begin
    Result := TEdit.Create(Dialog);
    Result.Parent := EditPage;
    Result.SetBounds(X, Y + 20, Width, 25);
    Result.Text := Value;
    AddLabel(Dialog, EditPage, LabelText, X, Y, Result);
  end;

  function Check(EditPage: TTabSheet; const LabelText: string; Y: Integer;
    Value: Boolean): TCheckBox;
  begin
    Result := TCheckBox.Create(Dialog);
    Result.Parent := EditPage;
    Result.Caption := LabelText;
    Result.AccessibleName := LabelText;
    Result.SetBounds(16, Y, 380, 25);
    Result.Checked := Value;
  end;

  function Picker(const LabelText, Value: string; const Values: array of string;
    Y: Integer): TComboBox;
  var
    Choice: string;
  begin
    Result := TComboBox.Create(Dialog);
    Result.Parent := Layout;
    Result.Style := csDropDownList;
    Result.SetBounds(16, Y + 20, 160, 25);
    for Choice in Values do Result.Items.Add(Choice);
    Result.ItemIndex := Result.Items.IndexOf(Value);
    AddLabel(Dialog, Layout, LabelText, 16, Y, Result);
  end;

begin
  Changes := nil;
  if Info.Booleans['locked'] then
  begin
    Result := MessageDlg('Unlock field properties for ' + FieldInfo.Name + '?',
      mtConfirmation, [mbYes, mbNo], 0) = mrYes;
    if Result then Changes := TJSONObject.Create(['locked', False]);
    Exit;
  end;
  NamePart := Copy(FieldInfo.Name, RPos('.', FieldInfo.Name) + 1, MaxInt);
  TextField := FieldInfo.Kind = 6;
  ChoiceField := FieldInfo.Kind in [4, 5];
  DrawsAppearance := TextField or ChoiceField or (FieldInfo.Kind = 1);
  Bounds := nil;
  if Info.Find('rect') <> nil then Bounds := Info.Arrays['rect'];
  Dialog := NewDialog(Owner, 'Field properties', 502, 359);
  try
    Pages := TPageControl.Create(Dialog);
    Pages.Parent := Dialog;
    Pages.SetBounds(14, 13, 474, 286);
    General := Tab('General');
    FieldName := Input(General, 'Field name', NamePart, 16, 13, 414);
    Tooltip := Input(General, 'Tooltip', FieldInfo.Tooltip, 16, 65, 414);
    ReadOnly := Check(General, 'Read-only', 122, (FieldInfo.Flags and 1) <> 0);
    Required := Check(General, 'Required', 153, (FieldInfo.Flags and 2) <> 0);
    Locked := Check(General, 'Lock field properties', 184, False);
    DefaultValue := nil;
    MaximumLength := nil;
    Multiline := nil;
    Caption := nil;
    Align := nil;
    Rotation := nil;
    OldAlignment := Info.Strings['align'];
    OldRotation := Info.Get('rotation', 0);
    if TextField or ChoiceField or ((FieldInfo.Kind = 1) and (Bounds <> nil)) then
    begin
      Options := Tab('Options');
      if TextField or ChoiceField then
        DefaultValue := Input(Options, 'Reset value', Info.Strings['default'], 16, 13, 414);
      if TextField then
      begin
        MaximumLength := Input(Options, 'Maximum length (0 for unlimited)',
          IntToStr(Info.Int64s['max_length']), 16, 65, 225);
        Multiline := Check(Options, 'Multiple lines', 120, (FieldInfo.Flags and $1000) <> 0);
      end;
      if FieldInfo.Kind = 1 then Caption := Input(Options, 'Button caption', Info.Strings['caption'], 16, 13, 414);
    end;
    if (Bounds <> nil) or TextField or ChoiceField then
    begin
      Layout := Tab('Layout');
      if Bounds <> nil then
        for I := 0 to 3 do PositionEdits[I] := Input(Layout,
          Coordinates[I] + ' (points from upper left)', FloatToStr(Bounds.Floats[I]),
          16 + (I mod 2) * 220, 13 + (I div 2) * 53, 201);
      if TextField or ChoiceField then Align := Picker('Alignment', OldAlignment, ['left', 'center', 'right'], 122);
      if DrawsAppearance and (Bounds <> nil) then
        Rotation := Picker('Rotation (degrees)', IntToStr(OldRotation), ['0', '90', '180', '270'], 175);
    end;
    Pages.ActivePage := General;
    AddButton(Dialog, 'Cancel', 16, mrCancel);
    AddButton(Dialog, 'Apply', 126, mrOk);
    Dialog.ActiveControl := FieldName;
    Result := Dialog.ShowModal = mrOk;
    if not Result then Exit;
    Changes := TJSONObject.Create;
    try
      if FieldName.Text <> NamePart then Changes.Add('name', FieldName.Text);
      if Tooltip.Text <> FieldInfo.Tooltip then Changes.Add('tooltip', Tooltip.Text);
      if ReadOnly.Checked <> ((FieldInfo.Flags and 1) <> 0) then Changes.Add('read_only', ReadOnly.Checked);
      if Required.Checked <> ((FieldInfo.Flags and 2) <> 0) then Changes.Add('required', Required.Checked);
      if Locked.Checked then Changes.Add('locked', True);
      if (DefaultValue <> nil) and (DefaultValue.Text <> Info.Strings['default']) then
        Changes.Add('default', DefaultValue.Text);
      if (Caption <> nil) and (Caption.Text <> Info.Strings['caption']) then Changes.Add('caption', Caption.Text);
      if MaximumLength <> nil then
      begin
        N := RequireInt(Trim(MaximumLength.Text), 'Maximum length', 0, 65536);
        if N <> Info.Int64s['max_length'] then Changes.Add('max_length', N);
      end;
      if (Multiline <> nil) and (Multiline.Checked <> ((FieldInfo.Flags and $1000) <> 0)) then
        Changes.Add('multiline', Multiline.Checked);
      if (Align <> nil) and (Align.Text <> OldAlignment) then Changes.Add('align', Align.Text);
      if (Rotation <> nil) and (Rotation.ItemIndex >= 0) and (StrToInt(Rotation.Text) <> OldRotation) then
        Changes.Add('rotation', StrToInt(Rotation.Text));
      if Bounds <> nil then
      begin
        NewBounds := TJSONArray.Create;
        try
          Moved := False;
          for I := 0 to 3 do
          begin
            if not TryStrToFloat(Trim(PositionEdits[I].Text), Number) or IsNan(Number) or IsInfinite(Number) then
              raise EPdf.Create(Coordinates[I] + ' must be a number');
            if Abs(Number - Bounds.Floats[I]) > 0.000001 then Moved := True;
            NewBounds.Add(Number);
          end;
          if Moved then
          begin
            Changes.Add('rect', NewBounds);
            NewBounds := nil;
          end;
        finally
          NewBounds.Free;
        end;
      end;
    except
      FreeAndNil(Changes);
      raise;
    end;
  finally
    Dialog.Free;
  end;
end;

function PasswordDialog(Owner: TForm; const Title: string; out Password: string): Boolean;
var
  Fields: TDialogFields;
begin
  Fields := TDialogFields.Create(Field('&Password', '', True));
  Result := EditFields(Owner, Title, Fields, 'Unlock');
  if Result then Password := Fields[0].Value else Password := '';
end;

function RecoverChangesDialog(Owner: TForm; const DocumentTitle: string): Boolean;
var
  Dialog: TForm;
  Note: TLabel;
begin
  Dialog := NewDialog(Owner, 'Recover unsaved changes', 460, 128);
  try
    Note := TLabel.Create(Dialog);
    Note.Parent := Dialog;
    Note.AutoSize := False;
    Note.WordWrap := True;
    Note.SetBounds(16, 16, 428, 58);
    Note.Caption := 'Recover unsaved changes to ' + DocumentTitle + '?';
    AddButton(Dialog, 'Later', 16, mrCancel);
    Dialog.ActiveControl := AddButton(Dialog, 'Recover', 126, mrOk);
    Result := Dialog.ShowModal = mrOk;
  finally
    Dialog.Free;
  end;
end;

function ConfirmPdfAction(Owner: TForm; const Title, Detail, MainLabel, SecondLabel: string;
  IncludeCancel: Boolean; const Theme: TChromeTheme): Integer;
var
  Dialog: TForm;
  Note: TLabel;
  MainButton, SecondButton: TButton;
  Right: Integer;
begin
  Dialog := NewDialog(Owner, Title, 530, 172);
  try
    Dialog.Color := Theme.Surface;
    Dialog.Font.Color := Theme.Text;
    Note := TLabel.Create(Dialog);
    Note.Parent := Dialog;
    Note.AutoSize := False;
    Note.WordWrap := True;
    Note.SetBounds(16, 16, 498, 98);
    Note.Caption := Detail;
    Right := 16;
    if IncludeCancel then
    begin
      AddButton(Dialog, 'Cancel', Right, mrCancel);
      Inc(Right, 110);
    end;
    SecondButton := AddButton(Dialog, SecondLabel, Right, mrNo);
    SecondButton.Cancel := not IncludeCancel;
    MainButton := AddButton(Dialog, MainLabel, Right + 110, mrYes);
    MainButton.Default := True;
    Dialog.ActiveControl := MainButton;
    Result := Dialog.ShowModal;
  finally
    Dialog.Free;
  end;
end;

constructor TPaletteForm.CreatePalette(AOwner: TForm; const Items: TPaletteItems;
  const Theme: TChromeTheme; Dark: Boolean; TopOffset: Integer);
begin
  inherited CreateNew(AOwner);
  FItems := Items;
  FTheme := Theme;
  FDark := Dark;
  FPPI := AOwner.PixelsPerInch;
  FTopOffset := TopOffset;
  FHover := -1;
  Caption := 'Command palette';
  AccessibleName := Caption;
  DoubleBuffered := True;
  Position := poDesigned;
  BorderStyle := bsNone;
  Scaled := False;
  KeyPreview := True;
  OnKeyDown := @KeyPressed;
  Color := FTheme.Surface;
  Font.Assign(AOwner.Font);
  Font.Color := FTheme.Text;
  FSearch := TEdit.Create(Self);
  FSearch.Parent := Self;
  FSearch.AutoSize := False;
  FSearch.BorderStyle := bsNone;
  FSearch.Color := FTheme.Surface;
  FSearch.Font.Height := -Px(17);
  FSearch.TextHint := 'Find tools and commands';
  FSearch.AccessibleName := 'Find tools and commands';
  FSearch.OnChange := @Changed;
  FList := TListBox.Create(Self);
  FList.Parent := Self;
  FList.Color := FTheme.Surface;
  FList.BorderStyle := bsNone;
  FList.Style := lbOwnerDrawFixed;
  FList.ItemHeight := Px(47);
  FList.Font.Height := -Px(15);
  FList.AccessibleName := 'Matching commands';
  FList.OnDblClick := @Selected;
  FList.OnDrawItem := @DrawMatch;
  FList.OnMouseMove := @PointToMatch;
  FList.OnMouseLeave := @LeaveList;
  FList.OnMouseUp := @ClickMatch;
  FEmpty := TLabel.Create(Self);
  FEmpty.Parent := Self;
  FEmpty.Caption := 'No matching commands';
  FEmpty.Left := Px(20);
  FEmpty.Top := Px(58);
  FEmpty.Font.Color := FTheme.Muted;
  OnShow := @RoundedWindow;
  ActiveControl := FSearch;
  Changed(Self);
end;

function TPaletteForm.Px(Value: Integer): Integer;
begin
  Result := MulDiv(Value, FPPI, 96);
end;

procedure TPaletteForm.LayoutMatches;
var
  Host: TForm;
  Origin: TPoint;
  Rows, W, H, AvailableHeight: Integer;
begin
  Host := TForm(Owner);
  W := Math.Min(Px(646), Math.Max(Px(250), Host.ClientWidth - Px(24)));
  AvailableHeight := Math.Max(Px(120), Host.ClientHeight - FTopOffset - Px(12));
  Rows := Math.Min(12, Math.Max(1, (AvailableHeight - Px(62)) div FList.ItemHeight));
  Rows := Math.Min(Rows, Math.Max(1, FList.Count));
  H := Px(62) + FList.ItemHeight * Rows;
  Origin := Host.ClientToScreen(Types.Point((Host.ClientWidth - W) div 2, FTopOffset));
  SetBounds(Origin.X, Origin.Y, W, H);
  FSearch.SetBounds(Px(42), Px(12), W - Px(58), Px(24));
  FList.SetBounds(Px(12), Px(48), W - Px(24), FList.ItemHeight * Rows);
  FList.Visible := FList.Count > 0;
  FEmpty.Visible := not FList.Visible;
  if Visible then RoundedWindow(Self);
end;

procedure TPaletteForm.RoundedWindow(Sender: TObject);
var
  Region: HRGN;
begin
  Region := CreateRoundRectRgn(0, 0, Width + 1, Height + 1, Px(28), Px(28));
  if (Region <> 0) and (SetWindowRgn(Handle, Region, True) = 0) then DeleteObject(Region);
  if FList.HandleAllocated then
    Windows.SendMessage(FList.Handle, LB_SETITEMHEIGHT, 0, FList.ItemHeight);
  SetNativeTheme(FSearch, FDark);
  SetNativeTheme(FList, FDark);
end;

procedure TPaletteForm.Paint;
begin
  ChromeCard(Canvas, ClientRect, FTheme.Surface, FTheme.Border, Px(14));
  DrawChromeIcon(Canvas, Types.Rect(Px(10), 0, Px(35), Px(41)), IconSearch, FTheme.Muted, Px(17));
  Canvas.Pen.Color := FTheme.Border;
  Canvas.Line(Px(12), Px(41), ClientWidth - Px(12), Px(41));
end;

procedure TPaletteForm.Changed(Sender: TObject);
var
  I, FirstEnabled: Integer;
  Term, Query, SearchText: string;
  Words: TStringArray;
  Include: Boolean;
begin
  Query := UTF8Encode(UnicodeLowerCase(UTF8Decode(Trim(FSearch.Text))));
  Words := Query.Split([' ', #9]);
  FirstEnabled := -1;
  FHover := -1;
  FList.Items.BeginUpdate;
  try
    FList.Clear;
    for I := Low(FItems) to High(FItems) do
    begin
      SearchText := UTF8Encode(UnicodeLowerCase(UTF8Decode(FItems[I].LabelText + ' ' + FItems[I].Keywords)));
      Include := True;
      for Term in Words do
        if (Term <> '') and (Pos(Term, SearchText) = 0) then
        begin
          Include := False;
          Break;
        end;
      if not Include then Continue;
      if FItems[I].Enabled and (FirstEnabled < 0) then FirstEnabled := FList.Count;
      FList.Items.AddObject(FItems[I].LabelText, TObject(PtrInt(I + 1)));
    end;
    FList.ItemIndex := FirstEnabled;
  finally
    FList.Items.EndUpdate;
  end;
  LayoutMatches;
end;

procedure TPaletteForm.DrawMatch(Control: TWinControl; Index: Integer; Bounds: TRect; State: LCLType.TOwnerDrawState);
var
  Item: TPaletteItem;
  Back, Fore: TColor;
  WidthForSection: Integer;
  R: TRect;
  C: TCanvas;
begin
  if (Index < 0) or (Index >= FList.Count) then Exit;
  Item := FItems[PtrInt(FList.Items.Objects[Index]) - 1];
  C := FList.Canvas;
  C.Brush.Style := bsSolid;
  C.Brush.Color := FTheme.Surface;
  C.FillRect(Bounds);
  Back := FTheme.Surface;
  Fore := FTheme.Text;
  if not Item.Enabled then Fore := FTheme.Disabled
  else if (LCLType.odSelected in State) then Back := FTheme.Selected
  else if Index = FHover then Back := FTheme.Hover;
  R := Bounds;
  InflateRect(R, 0, -Px(3));
  if Back <> FTheme.Surface then ChromeCard(C, R, Back, Back, Px(7));
  DrawChromeIcon(C, Types.Rect(Bounds.Left + Px(7), Bounds.Top,
    Bounds.Left + Px(32), Bounds.Bottom), Item.Glyph, Fore, Px(18));
  WidthForSection := Math.Min(Px(165), (Bounds.Right - Bounds.Left) div 3);
  C.Font.Height := -Px(15);
  DrawChromeText(C, Types.Rect(Bounds.Left + Px(40), Bounds.Top, Bounds.Right - WidthForSection,
    Bounds.Bottom), Item.LabelText, Fore);
  C.Font.Height := -Px(13);
  DrawChromeText(C, Types.Rect(Bounds.Right - WidthForSection + Px(8), Bounds.Top, Bounds.Right - Px(11),
    Bounds.Bottom), Item.Section, FTheme.Muted, taRightJustify);
end;

procedure TPaletteForm.PointToMatch(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  Hit: Integer;
begin
  Hit := FList.ItemAtPos(Types.Point(X, Y), True);
  if Hit = FHover then Exit;
  FHover := Hit;
  FList.Invalidate;
end;

procedure TPaletteForm.LeaveList(Sender: TObject);
begin
  FHover := -1;
  FList.Invalidate;
end;

procedure TPaletteForm.ClickMatch(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and (FList.ItemAtPos(Types.Point(X, Y), True) >= 0) then Selected(Sender);
end;

procedure TPaletteForm.KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  RowIndex, Step: Integer;
begin
  if (Key = VK_ESCAPE) or ((Key = VK_K) and (ssCtrl in Shift)) then
  begin
    ModalResult := mrCancel;
    Key := 0;
  end
  else if Key = VK_RETURN then
  begin
    Selected(Sender);
    Key := 0;
  end
  else if (Key in [VK_UP, VK_DOWN]) and (FList.Count > 0) then
  begin
    if Key = VK_UP then Step := -1 else Step := 1;
    RowIndex := FList.ItemIndex + Step;
    while (RowIndex >= 0) and (RowIndex < FList.Count) do
    begin
      if FItems[PtrInt(FList.Items.Objects[RowIndex]) - 1].Enabled then
      begin
        FList.ItemIndex := RowIndex;
        if RowIndex < FList.TopIndex then FList.TopIndex := RowIndex
        else if RowIndex >= FList.TopIndex + FList.Height div FList.ItemHeight then
          FList.TopIndex := RowIndex - FList.Height div FList.ItemHeight + 1;
        Break;
      end;
      Inc(RowIndex, Step);
    end;
    Key := 0;
  end;
end;

procedure TPaletteForm.Selected(Sender: TObject);
begin
  if Choice >= 0 then ModalResult := mrOk;
end;

function TPaletteForm.Choice: Integer;
var
  Index: Integer;
begin
  Result := -1;
  Index := MatchIndex;
  if (Index >= 0) and FItems[Index].Enabled then Result := FItems[Index].Id;
end;

function TPaletteForm.MatchIndex: Integer;
begin
  Result := -1;
  if FList.ItemIndex >= 0 then Result := PtrInt(FList.Items.Objects[FList.ItemIndex]) - 1;
end;

function CommandPalette(Owner: TForm; const Items: TPaletteItems; const Theme: TChromeTheme;
  Dark: Boolean; TopOffset: Integer; out Choice: Integer): Boolean;
var
  Form: TPaletteForm;
begin
  Form := TPaletteForm.CreatePalette(Owner, Items, Theme, Dark, TopOffset);
  try
    Result := Form.ShowModal = mrOk;
    Choice := Form.Choice;
    Result := Result and (Choice >= 0);
  finally
    Form.Free;
  end;
end;

function PropertiesDialog(Owner: TForm; Info: TJSONObject; Editable: Boolean;
  out Changes: TJSONObject; SecurityTab: Boolean): Boolean;
const
  Labels: array[0..5] of string = ('&Title', '&Author', '&Subject', '&Keywords', '&Creator', '&Producer');
  Keys: array[0..5] of string = ('title', 'author', 'subject', 'keywords', 'creator', 'producer');
  SecurityKeys: array[0..6] of string = ('copy', 'assemble', 'modify', 'comment',
    'fill_forms', 'print', 'high_resolution_print');
  SecurityLabels: array[0..6] of string = ('Copy and export', 'Page assembly', 'Content editing',
    'Comments', 'Form filling', 'Printing', 'High-resolution printing');
  ViewFlags: array[0..6] of string = ('fit_window', 'center_window', 'full_screen', 'display_title',
    'hide_menubar', 'hide_toolbar', 'hide_window_ui');
  ViewFlagLabels: array[0..6] of string = ('Fit window to page', 'Center window', 'Open full screen',
    'Show document title', 'Hide menu bar', 'Hide toolbar', 'Hide window controls');
  NavigationValues: array[0..4] of string = ('page', 'bookmarks', 'pages', 'attachments', 'layers');
  NavigationLabels: array[0..4] of string = ('Page only', 'Bookmarks', 'Thumbnails', 'Attachments', 'Layers');
  LayoutValues: array[0..6] of string = ('default', 'single', 'continuous', 'two_up', 'two_up_continuous',
    'two_up_cover', 'two_up_continuous_cover');
  LayoutLabels: array[0..6] of string = ('Default', 'Single page', 'Continuous', 'Two pages',
    'Two-page continuous', 'Two pages with cover', 'Two-page continuous with cover');
  ZoomValues: array[0..5] of string = ('default', 'actual', 'fit_page', 'fit_width', 'fit_height', 'fit_visible');
  ZoomLabels: array[0..5] of string = ('Default', 'Actual size', 'Fit page', 'Fit width', 'Fit height', 'Fit visible content');
  BindingValues: array[0..1] of string = ('left', 'right');
  BindingLabels: array[0..1] of string = ('Left edge', 'Right edge');
var
  Form: TForm;
  Pages: TPageControl;
  Description, InitialView, Security, Fonts, Advanced: TTabSheet;
  Edits: array[0..5] of TEdit;
  Flags: array[0..6] of TCheckBox;
  Navigation, Layout, Magnification, Binding: TComboBox;
  OpeningPage, Language: TEdit;
  Metadata, Access, Font, Initial, Updates: TJSONObject;
  V: TJSONData;
  FontList: TJSONArray;
  List: TListView;
  Row: TListItem;
  I, Y, Page: Integer;
  Status, ZoomText: string;
  Zoom: Double;

  function AddTab(const Name: string): TTabSheet;
  begin
    Result := TTabSheet.Create(Form);
    Result.PageControl := Pages;
    Result.Caption := Name;
  end;

  function YesNo(Value: Boolean): string;
  begin
    if Value then Result := 'Yes' else Result := 'No';
  end;

  function AddChoice(const LabelText, Key: string; const Names, Values: array of string;
    X, Y: Integer; UserText: Boolean = False): TComboBox;
  var
    K: Integer;
    Choice: string;
  begin
    Result := TComboBox.Create(Form);
    Result.Parent := InitialView;
    Result.SetBounds(X, Y + 18, 238, 28);
    Result.Enabled := Editable;
    if not UserText then Result.Style := csDropDownList;
    Choice := Initial.Find(Key).AsString;
    for K := Low(Names) to High(Names) do Result.Items.Add(Names[K]);
    Result.ItemIndex := 0;
    for K := Low(Values) to High(Values) do
      if Values[K] = Choice then
      begin
        Result.ItemIndex := K;
        Break;
      end;
    AddLabel(Form, InitialView, LabelText, X, Y, Result);
  end;

  function AddEdit(const LabelText, Value: string; X, Y: Integer): TEdit;
  begin
    Result := TEdit.Create(Form);
    Result.Parent := InitialView;
    Result.SetBounds(X, Y + 18, 238, 27);
    Result.Text := Value;
    Result.ReadOnly := not Editable;
    AddLabel(Form, InitialView, LabelText, X, Y, Result);
  end;

begin
  Changes := nil;
  Form := NewDialog(Owner, 'Document properties', 560, 430);
  try
    Pages := TPageControl.Create(Form);
    Pages.Parent := Form;
    Pages.SetBounds(15, 14, 530, 354);
    Pages.AccessibleName := 'Document properties categories';
    Description := AddTab('Description');
    InitialView := AddTab('Initial View');
    Security := AddTab('Security');
    Fonts := AddTab('Fonts');
    Advanced := AddTab('Advanced');
    Metadata := Info.Objects['metadata'];
    Initial := Info.Objects['initial_view'];
    for I := Low(Keys) to High(Keys) do
    begin
      Y := 13 + I * 50;
      Edits[I] := TEdit.Create(Form);
      Edits[I].Parent := Description;
      Edits[I].SetBounds(14, Y + 18, 494, 27);
      Edits[I].Text := Metadata.Get(Keys[I], '');
      Edits[I].ReadOnly := not Editable;
      AddLabel(Form, Description, Labels[I], 14, Y, Edits[I]);
    end;
    Navigation := AddChoice('Navigation', 'navigation', NavigationLabels, NavigationValues, 14, 13);
    Layout := AddChoice('Page layout', 'layout', LayoutLabels, LayoutValues, 265, 13);
    OpeningPage := AddEdit('Opening page', Initial.Find('page').AsString, 14, 69);
    Magnification := AddChoice('Magnification', 'magnification', ZoomLabels, ZoomValues, 265, 69, True);
    if Initial.Find('magnification').JSONType = jtNumber then
      Magnification.Text := FloatToStr(Initial.Floats['magnification']) + '%';
    Language := AddEdit('Document language', Initial.Strings['language'], 14, 125);
    Binding := AddChoice('Binding', 'binding', BindingLabels, BindingValues, 265, 125);
    for I := Low(ViewFlags) to High(ViewFlags) do
    begin
      Flags[I] := TCheckBox.Create(Form);
      Flags[I].Parent := InitialView;
      Flags[I].Caption := ViewFlagLabels[I];
      Flags[I].SetBounds(14 + (I div 4) * 251, 182 + (I mod 4) * 30, 226, 26);
      Flags[I].Checked := Initial.Get(ViewFlags[I], False);
      Flags[I].Enabled := Editable;
    end;
    Access := Info.Objects['security'];
    if Access.Get('encrypted', False) then
    begin
      case Access.Get('revision', -1) of
        2: Status := '40-bit RC4';
        3: Status := 'RC4';
        4: Status := 'Crypt filters (RC4 or AES-128)';
        5, 6: Status := 'AES-256';
        else Status := 'Standard PDF protection';
      end;
      AddLabel(Form, Security, Status, 14, 15, nil);
      if Access.Get('owner', False) then Status := 'Owner permissions available'
      else Status := 'User permissions';
      AddLabel(Form, Security, Status, 14, 41, nil);
    end
    else AddLabel(Form, Security, 'This document has no password protection.', 14, 15, nil);
    for I := Low(SecurityKeys) to High(SecurityKeys) do
    begin
      if Access.Get(SecurityKeys[I], False) then Status := 'Allowed' else Status := 'Restricted';
      AddLabel(Form, Security, SecurityLabels[I] + UTF8String('  ·  ') + Status, 14, 72 + 28 * I, nil);
    end;
    List := TListView.Create(Form);
    List.Parent := Fonts;
    List.Align := alClient;
    List.ViewStyle := vsReport;
    List.ReadOnly := True;
    List.RowSelect := True;
    List.AccessibleName := 'Document fonts and embedding';
    with List.Columns.Add do begin Caption := 'Font'; Width := 244; end;
    with List.Columns.Add do begin Caption := 'Type'; Width := 125; end;
    with List.Columns.Add do begin Caption := 'Embedded'; Width := 100; end;
    FontList := Info.Arrays['fonts'];
    for I := 0 to FontList.Count - 1 do
    begin
      Font := FontList.Objects[I];
      Row := List.Items.Add;
      Row.Caption := Font.Strings['name'];
      Row.SubItems.Add(Font.Strings['type']);
      Row.SubItems.Add(YesNo(Font.Get('embedded', False)));
    end;
    AddLabel(Form, Advanced, UTF8String('PDF version  ·  ') + Info.Get('pdf_version', ''), 14, 15, nil);
    AddLabel(Form, Advanced, Format('Pages  ·  %d', [Info.Get('pages', 0)]), 14, 43, nil);
    AddLabel(Form, Advanced, Format('First page  ·  %.2f × %.2f pt', [
      Info.Get('first_page_width_pt', 0.0), Info.Get('first_page_height_pt', 0.0)]), 14, 71, nil);
    AddLabel(Form, Advanced, UTF8String('Tagged  ·  ') + YesNo(Info.Get('tagged', False)), 14, 99, nil);
    AddLabel(Form, Advanced, UTF8String('Forms  ·  ') + YesNo(Info.Get('forms', False)), 14, 127, nil);
    AddLabel(Form, Advanced, Format('Layers  ·  %d', [Info.Get('layers', 0)]), 14, 155, nil);
    AddLabel(Form, Advanced, Format('Attachments  ·  %d', [Info.Get('attachments', 0)]), 14, 183, nil);
    AddLabel(Form, Advanced, UTF8String('Linearized  ·  ') + YesNo(Info.Get('linearized', False)), 14, 211, nil);
    AddButton(Form, 'Close', 16, mrCancel);
    if Editable then AddButton(Form, 'Apply', 126, mrOk);
    if SecurityTab then
    begin
      Pages.ActivePage := Security;
      Form.ActiveControl := Pages;
    end
    else
    begin
      Pages.ActivePage := Description;
      Form.ActiveControl := Edits[0];
    end;
    repeat
      Result := Form.ShowModal = mrOk;
      if not Result then Exit;
      Page := 0;
      Status := '';
      Zoom := 0;
      ZoomText := Trim(Magnification.Text);
      Y := Magnification.Items.IndexOf(ZoomText);
      if not TryStrToInt(Trim(OpeningPage.Text), Page) or (Page < 1) or (Page > Info.Integers['pages']) then
      begin
        Status := 'Enter an opening page number within the document.';
        Pages.ActivePage := InitialView;
        Form.ActiveControl := OpeningPage;
      end
      else if Y < 0 then
      begin
        if EndsText('%', ZoomText) then Delete(ZoomText, Length(ZoomText), 1);
        if not TryStrToFloat(Trim(ZoomText), Zoom) or IsNan(Zoom) or IsInfinite(Zoom) or
          (Zoom < 1) or (Zoom > 6400) then
        begin
          Status := 'Choose a magnification or enter a percentage from 1 to 6400.';
          Pages.ActivePage := InitialView;
          Form.ActiveControl := Magnification;
        end;
      end;
      if Status <> '' then MessageDlg('Document properties', Status, mtError, [mbOK], 0);
    until Status = '';
    Changes := TJSONObject.Create;
    for I := Low(Keys) to High(Keys) do
      if Edits[I].Text <> Metadata.Get(Keys[I], '') then Changes.Add(Keys[I], Edits[I].Text);
    Updates := TJSONObject.Create;
    if NavigationValues[Navigation.ItemIndex] <> Initial.Strings['navigation'] then
      Updates.Add('navigation', NavigationValues[Navigation.ItemIndex]);
    if LayoutValues[Layout.ItemIndex] <> Initial.Strings['layout'] then Updates.Add('layout', LayoutValues[Layout.ItemIndex]);
    if BindingValues[Binding.ItemIndex] <> Initial.Strings['binding'] then Updates.Add('binding', BindingValues[Binding.ItemIndex]);
    if Page <> Initial.Integers['page'] then Updates.Add('page', Page);
    if Language.Text <> Initial.Strings['language'] then Updates.Add('language', Language.Text);
    for I := Low(ViewFlags) to High(ViewFlags) do
      if Flags[I].Checked <> Initial.Booleans[ViewFlags[I]] then Updates.Add(ViewFlags[I], Flags[I].Checked);
    V := Initial.Find('magnification');
    if Y < 0 then
    begin
      if (V.JSONType <> jtNumber) or not SameValue(V.AsFloat, Zoom) then Updates.Add('magnification', Zoom);
    end
    else if (V.JSONType <> jtString) or (V.AsString <> ZoomValues[Y]) then Updates.Add('magnification', ZoomValues[Y]);
    if Updates.Count > 0 then Changes.Add('initial_view', Updates) else Updates.Free;
  finally
    Form.Free;
  end;
end;

end.
