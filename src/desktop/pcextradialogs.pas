unit pcextradialogs;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Windows, Forms, fpjson, pcsession, pcprinting, pcchrome, pcmpedittext;

type
  TCompareOutput = (coClosed, coMarked, coPdfReport);
  TComparisonSource = record
    Session: TPdfSession;
    Path: string;
  end;

procedure ShowReport(Owner: TForm; const Title: string; Report: TJSONData);
function ChooseAccessibilityFix(Owner: TForm; Report: TJSONObject; CanFix: Boolean;
  out Rule: string): Boolean;
procedure ShowPlainText(Owner: TForm; const Title, Content: string);
function ChooseComparisonSources(Owner: TForm; Workspace: TPdfWorkspace;
  const Theme: TChromeTheme; out Older, Newer: TComparisonSource; out Pages: string): Boolean;
function CompareDocuments(Owner: TForm; First, Second: TPdfSession; const Pages: string;
  out OutputPdf: TBytes; out CommentCount, FirstMarkedPage: Integer): TCompareOutput;
function RunTextReplacement(Owner: TForm; const Theme: TChromeTheme; Session: TPdfSession;
  const Options: TTextReplaceOptions; out OutputPdf: TBytes; out Report: TTextReplaceReport): Boolean;
procedure SendToPrinter(Owner: TForm; Session: TPdfSession; Device: HDC; const Config: TPrintConfig);

implementation

uses Classes, Math, Controls, StdCtrls, ExtCtrls, Dialogs, ComCtrls, Graphics, pcbase,
  pcdocument, pcview, pcstructure, pccomparecomments, pccomparereport, pcdialogs;

type
  TCompareTaskKind = (ctCompare, ctMark, ctReport);

  TCompareTask = class(TThread)
  private
    FLeft, FRight: TBytes;
    FLeftPass, FRightPass: UTF8String;
    FOldTitle, FNewTitle: string;
    FKind: TCompareTaskKind;
    FText, FRaster: Boolean;
    FSelectedPages: TIntArray;
    FCancel: THandle;
    FSourceReport: TJSONObject;
  protected
    procedure Execute; override;
  public
    Output: TJSONObject;
    OutputPdf: TBytes;
    CommentCount, FirstMarkedPage: Integer;
    Problem: string;
    Cancelled: Boolean;
    constructor Create(First, Second: TPdfSession; Text, Raster: Boolean; Comparison: TJSONObject = nil;
      Kind: TCompareTaskKind = ctCompare; const SelectedPages: TIntArray = nil);
    destructor Destroy; override;
    procedure Cancel;
  end;

  TPrintTask = class(TThread)
  private
    FData: TBytes;
    FPassword: UTF8String;
    FTitle: string;
    FDevice: HDC;
    FConfig: TPrintConfig;
  protected
    procedure Execute; override;
  public
    Problem: string;
    constructor Create(Session: TPdfSession; Device: HDC; const Config: TPrintConfig);
  end;

  TTextReplaceTask = class(TThread)
  private
    FData, FOutput: TBytes;
    FPassword: UTF8String;
    FOptions: TTextReplaceOptions;
    FReport: TTextReplaceReport;
    FCancel: THandle;
    FProblem: string;
    FCancelled: Boolean;
    function Poll: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(Session: TPdfSession; const Options: TTextReplaceOptions);
    destructor Destroy; override;
  end;

  TReportForm = class(TForm)
  private
    FReport: TJSONData;
    procedure SaveClick(Sender: TObject);
  public
    constructor CreateReport(AOwner: TForm; const ReportTitle: string; Report: TJSONData);
  end;

  TAccessibilityReportForm = class(TReportForm)
  private
    FChecks: TListView;
    FFix: TButton;
    FCanFix: Boolean;
    function SelectedRule: string;
    procedure SelectionChanged(Sender: TObject; Item: TListItem; Selected: Boolean);
  public
    constructor CreateChecks(AOwner: TForm; Report: TJSONObject; CanFix: Boolean);
  end;

  TCompareSetupForm = class(TModalLayoutForm)
  private
    FOlder, FNewer: TComboBox;
    FPages: TEdit;
    FStatus: TLabel;
    FStart: TButton;
    FOlderChoice, FNewerChoice: TComparisonSource;
    procedure Browse(Sender: TObject);
    procedure Changed(Sender: TObject);
    procedure Confirm(Sender: TObject);
    function ReadSource(Input: TComboBox; out Source: TComparisonSource): Boolean;
  public
    constructor CreateSetup(AOwner: TForm; Workspace: TPdfWorkspace; const Theme: TChromeTheme);
  end;

  TCompareForm = class(TForm)
  private
    FLeft, FRight: TPdfSession;
    FLeftView, FRightView: TPageView;
    FLeftPanel, FHolder: TPanel;
    FStatus: TLabel;
    FRows: TListBox;
    FDetails: TMemo;
    FRaster, FText: TCheckBox;
    FPages: TEdit;
    FReport, FCompare, FCancelCompare, FMark, FPdfReport: TButton;
    FTask: TCompareTask;
    FOutput: TJSONObject;
    FTimer: TTimer;
    FOutputPdf: TBytes;
    FCommentCount, FFirstMarkedPage: Integer;
    FClosing: Boolean;
    procedure BeginCompare(Sender: TObject);
    procedure MarkDifferences(Sender: TObject);
    procedure CreatePdfReport(Sender: TObject);
    procedure SetBusy(const Status: string);
    procedure CancelCompare(Sender: TObject);
    procedure Poll(Sender: TObject);
    procedure PagePicked(Sender: TObject);
    procedure ShowSide(View: TPageView; Session: TPdfSession; Page: Integer;
      Rectangles: TJSONArray; Highlight: Boolean);
    procedure ShowExport(Sender: TObject);
    procedure FitSides(Sender: TObject);
    procedure CanFinish(Sender: TObject; var CanClose: Boolean);
  public
    constructor CreateCompare(AOwner: TForm; First, Second: TPdfSession; const Pages: string);
    destructor Destroy; override;
  end;

  TPrintStatus = class(TForm)
  private
    FTask: TPrintTask;
    FStatus: TLabel;
    FTimer: TTimer;
    procedure Poll(Sender: TObject);
    procedure CanFinish(Sender: TObject; var CanClose: Boolean);
  public
    constructor CreateStatus(AOwner: TForm; Session: TPdfSession; Device: HDC;
      const Config: TPrintConfig);
    destructor Destroy; override;
  end;

function Button(Owner: TForm; Parent: TWinControl; const Value: string; X, Y, W: Integer;
  Click: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Owner);
  Result.Parent := Parent;
  Result.Caption := Value;
  Result.AccessibleName := Value;
  Result.SetBounds(X, Y, W, 30);
  Result.OnClick := Click;
end;

constructor TCompareTask.Create(First, Second: TPdfSession; Text, Raster: Boolean; Comparison: TJSONObject;
  Kind: TCompareTaskKind; const SelectedPages: TIntArray);
begin
  inherited Create(True);
  FKind := Kind;
  FOldTitle := First.Title;
  FNewTitle := Second.Title;
  if Comparison = nil then
  begin
    FLeft := First.Doc.Bytes;
    FLeftPass := First.Doc.Password;
  end
  else FSourceReport := TJSONObject(Comparison.Clone);
  FRight := Second.Doc.Bytes;
  FRightPass := Second.Doc.Password;
  FText := Text;
  FRaster := Raster;
  FSelectedPages := SelectedPages;
  FCancel := CreateEventW(nil, True, False, nil);
  if FCancel = 0 then RaiseLastOSError;
  Start;
end;

destructor TCompareTask.Destroy;
begin
  if FCancel <> 0 then
  begin
    Cancel;
    WaitFor;
    CloseHandle(FCancel);
  end;
  FSourceReport.Free;
  Output.Free;
  inherited Destroy;
end;

procedure TCompareTask.Cancel;
begin
  SetEvent(FCancel);
end;

procedure TCompareTask.Execute;
var
  Left, Right: TPdfDocument;
begin
  InitWorker;
  Left := nil;
  Right := nil;
  try
    try
      if FKind = ctReport then
      begin
        OutputPdf := CompareReportPdf(FSourceReport, FOldTitle, FNewTitle, FCancel);
        if WaitForSingleObject(FCancel, 0) = WAIT_OBJECT_0 then Cancelled := True;
        Exit;
      end;
      Right := TPdfDocument.Create(FRight, FRightPass);
      if FSourceReport = nil then
      begin
        Left := TPdfDocument.Create(FLeft, FLeftPass);
        Output := ComparePdf(Left, Right, FRaster, FText, 500, FCancel, FSelectedPages);
      end
      else OutputPdf := MarkComparisonDifferences(Right, FSourceReport, CommentCount, FirstMarkedPage, FCancel);
    except
      on E: EPdfRenderCancelled do Cancelled := True;
      on E: Exception do Problem := E.Message;
    end;
  finally
    Right.Free;
    Left.Free;
  end;
end;

constructor TPrintTask.Create(Session: TPdfSession; Device: HDC; const Config: TPrintConfig);
begin
  inherited Create(True);
  FData := Session.Doc.Bytes;
  FPassword := Session.Doc.Password;
  FTitle := Session.Title;
  FDevice := Device;
  FConfig := Config;
  Start;
end;

procedure TPrintTask.Execute;
var
  Doc: TPdfDocument;
begin
  InitWorker;
  Doc := nil;
  try
    try
      Doc := TPdfDocument.Create(FData, FPassword);
      PrintToDevice(Doc, FTitle, FDevice, FConfig);
    except
      on E: Exception do Problem := E.Message;
    end;
  finally
    Doc.Free;
    DeleteDC(FDevice);
  end;
end;

constructor TReportForm.CreateReport(AOwner: TForm; const ReportTitle: string; Report: TJSONData);
var
  Bottom: TPanel;
  TextView: TMemo;
  CloseButton: TButton;
begin
  inherited CreateNew(AOwner);
  FReport := Report;
  Caption := ReportTitle;
  Position := poOwnerFormCenter;
  ClientWidth := 620;
  ClientHeight := 470;
  Font.Assign(AOwner.Font);
  Bottom := TPanel.Create(Self);
  Bottom.Parent := Self;
  Bottom.Align := alBottom;
  Bottom.Height := 48;
  Bottom.BevelOuter := bvNone;
  Button(Self, Bottom, 'Save report…', 12, 8, 110, @SaveClick);
  CloseButton := Button(Self, Bottom, 'Close', 517, 8, 90, nil);
  CloseButton.Anchors := [akTop, akRight];
  CloseButton.ModalResult := mrCancel;
  CloseButton.Cancel := True;
  TextView := TMemo.Create(Self);
  TextView.Parent := Self;
  TextView.Align := alClient;
  TextView.AccessibleName := ReportTitle;
  TextView.ReadOnly := True;
  TextView.ScrollBars := ssAutoBoth;
  TextView.WordWrap := False;
  TextView.Text := Report.FormatJSON;
end;

procedure TReportForm.SaveClick(Sender: TObject);
var
  Dialog: TSaveDialog;
begin
  Dialog := TSaveDialog.Create(Self);
  try
    Dialog.Filter := 'JSON report|*.json';
    Dialog.DefaultExt := 'json';
    Dialog.Options := [ofOverwritePrompt, ofPathMustExist];
    if Dialog.Execute then
      try
        WriteAtomic(AbsolutePath(Dialog.FileName), StringBytes(FReport.FormatJSON));
      except
        on E: Exception do MessageDlg(E.Message, mtError, [mbOK], 0);
      end;
  finally
    Dialog.Free;
  end;
end;

procedure ShowReport(Owner: TForm; const Title: string; Report: TJSONData);
var
  Dialog: TReportForm;
begin
  Dialog := TReportForm.CreateReport(Owner, Title, Report);
  try
    Dialog.ShowModal;
  finally
    Dialog.Free;
  end;
end;

constructor TAccessibilityReportForm.CreateChecks(AOwner: TForm; Report: TJSONObject; CanFix: Boolean);
var
  Bottom, Actions: TPanel;
  CloseButton: TButton;
  Row: TListItem;
  Check: TJSONObject;
  Checks: TJSONArray;
  I: Integer;
  CheckName, Status: string;

  procedure AddColumn(const CaptionText: string; ColumnWidth: Integer);
  var
    Column: TListColumn;
  begin
    Column := FChecks.Columns.Add;
    Column.Caption := CaptionText;
    Column.Width := ColumnWidth;
  end;

begin
  inherited CreateNew(AOwner);
  FReport := Report;
  FCanFix := CanFix;
  Caption := 'Accessibility properties';
  Position := poOwnerFormCenter;
  ClientWidth := 710;
  ClientHeight := 382;
  Font.Assign(AOwner.Font);
  Constraints.MinWidth := 600;
  Constraints.MinHeight := 300;
  Bottom := TPanel.Create(Self);
  Bottom.Parent := Self;
  Bottom.Align := alBottom;
  Bottom.BevelOuter := bvNone;
  Bottom.Height := 46;
  Button(Self, Bottom, 'Save report…', 12, 8, 115, @SaveClick);
  Actions := TPanel.Create(Self);
  Actions.Parent := Bottom;
  Actions.Align := alRight;
  Actions.Width := 272;
  Actions.BevelOuter := bvNone;
  FFix := Button(Self, Actions, 'Fix selected check', 0, 8, 145, nil);
  FFix.ModalResult := mrOk;
  FFix.Default := True;
  CloseButton := Button(Self, Actions, 'Close', 156, 8, 102, nil);
  CloseButton.Cancel := True;
  CloseButton.ModalResult := mrCancel;
  FChecks := TListView.Create(Self);
  FChecks.Parent := Self;
  FChecks.Align := alClient;
  FChecks.ViewStyle := vsReport;
  FChecks.ReadOnly := True;
  FChecks.RowSelect := True;
  FChecks.HideSelection := False;
  FChecks.AccessibleName := 'Accessibility checks';
  AddColumn('Check', 186);
  AddColumn('Result', 100);
  AddColumn('Details', 392);
  Checks := Report.Arrays['checks'];
  for I := 0 to Checks.Count - 1 do
  begin
    Check := Checks.Objects[I];
    CheckName := Check.Strings['check'];
    case CheckName of
      'document_title': CheckName := 'Document title';
      'document_language': CheckName := 'Primary language';
      'tag_tree': CheckName := 'Structure tags';
      'figure_alt_text': CheckName := 'Figure alternate text';
      'bookmark_names': CheckName := 'Bookmark names';
      'long_document_outline': CheckName := 'Bookmarks in long documents';
      'window_title': CheckName := 'Title bar';
      'tab_order': CheckName := 'Tab order';
      'form_tags': CheckName := 'Form field tags';
      'reading_order': CheckName := 'Reading order';
    end;
    Status := Check.Strings['status'];
    case Status of
      'pass': Status := 'Passed';
      'fail': Status := 'Failed';
      'manual': Status := 'Manual review';
      'not_applicable': Status := 'Not applicable';
    end;
    Row := FChecks.Items.Add;
    Row.Caption := CheckName;
    Row.SubItems.Add(Status);
    Row.SubItems.Add(Check.Strings['detail']);
  end;
  FChecks.OnSelectItem := @SelectionChanged;
  if FChecks.Items.Count > 0 then FChecks.Selected := FChecks.Items[0];
  FFix.Enabled := SelectedRule <> '';
  ActiveControl := FChecks;
end;

function TAccessibilityReportForm.SelectedRule: string;
var
  Check: TJSONObject;
begin
  Result := '';
  if not FCanFix or (FChecks.Selected = nil) then Exit;
  Check := TJSONObject(FReport).Arrays['checks'].Objects[FChecks.Selected.Index];
  if Check.Strings['status'] <> 'fail' then Exit;
  case Check.Strings['check'] of
    'document_title', 'window_title': Result := 'title';
    'document_language': Result := 'primary-language';
    'tab_order': Result := 'tab-order';
    'form_tags': Result := 'form-tags';
  end;
end;

procedure TAccessibilityReportForm.SelectionChanged(Sender: TObject; Item: TListItem; Selected: Boolean);
begin
  FFix.Enabled := SelectedRule <> '';
end;

function ChooseAccessibilityFix(Owner: TForm; Report: TJSONObject; CanFix: Boolean;
  out Rule: string): Boolean;
var
  Dialog: TAccessibilityReportForm;
begin
  Rule := '';
  Dialog := TAccessibilityReportForm.CreateChecks(Owner, Report, CanFix);
  try
    if Dialog.ShowModal = mrOk then Rule := Dialog.SelectedRule;
    Result := Rule <> '';
  finally
    Dialog.Free;
  end;
end;

procedure ShowPlainText(Owner: TForm; const Title, Content: string);
var
  Dialog: TForm;
  Bottom: TPanel;
  View: TMemo;
  CloseButton: TButton;
begin
  Dialog := TModalLayoutForm.CreateNew(Owner);
  try
    Dialog.Caption := Title;
    Dialog.Position := poOwnerFormCenter;
    Dialog.ClientWidth := 655;
    Dialog.ClientHeight := 480;
    Bottom := TPanel.Create(Dialog);
    Bottom.Parent := Dialog;
    Bottom.Align := alBottom;
    Bottom.Height := 46;
    Bottom.BevelOuter := bvNone;
    CloseButton := Button(Dialog, Bottom, 'Close', 550, 7, 91, nil);
    CloseButton.Anchors := [akRight, akTop];
    CloseButton.Cancel := True;
    CloseButton.ModalResult := mrCancel;
    View := TMemo.Create(Dialog);
    View.Parent := Dialog;
    View.Align := alClient;
    View.AccessibleName := Title;
    View.ScrollBars := ssAutoVertical;
    View.ReadOnly := True;
    View.Text := Content;
    Dialog.ActiveControl := View;
    Dialog.ShowModal;
  finally
    Dialog.Free;
  end;
end;

constructor TCompareSetupForm.CreateSetup(AOwner: TForm; Workspace: TPdfWorkspace;
  const Theme: TChromeTheme);
var
  I, Current: Integer;
  Session: TPdfSession;
  Suffix: string;
  CancelButton, BrowseButton: TButton;
  LabelText: TLabel;

  procedure LabelFor(const Value: string; Y: Integer; FocusControl: TWinControl);
  var
    Prompt: TLabel;
  begin
    Prompt := TLabel.Create(Self);
    Prompt.Parent := Self;
    Prompt.Caption := Value;
    Prompt.SetBounds(18, Y, 482, 20);
    Prompt.FocusControl := FocusControl;
  end;

  function SourceInput(const Title: string; Y: Integer): TComboBox;
  begin
    Result := TComboBox.Create(Self);
    Result.Parent := Self;
    Result.Style := csDropDown;
    Result.AutoComplete := False;
    Result.Color := Theme.Surface;
    Result.AccessibleName := Title;
    Result.AccessibleDescription := 'Choose an open tab, enter a PDF path, or use Browse.';
    Result.SetBounds(18, Y + 22, 482, 30);
    Result.OnChange := @Changed;
    LabelFor(Title, Y, Result);
    BrowseButton := Button(Self, Self, 'Browse…', 514, Y + 22, 88, @Browse);
    BrowseButton.AccessibleName := 'Browse for ' + LowerCase(Title);
    BrowseButton.Tag := PtrInt(Result);
  end;

begin
  inherited CreateNew(AOwner);
  Caption := 'Compare files';
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  ClientWidth := 620;
  ClientHeight := 320;
  Color := Theme.Surface;
  Font.Color := Theme.Text;
  FOlder := SourceInput('Older PDF', 16);
  FNewer := SourceInput('Newer PDF', 79);
  FPages := TEdit.Create(Self);
  FPages.Parent := Self;
  FPages.SetBounds(18, 164, 482, 30);
  FPages.Color := Theme.Surface;
  FPages.AccessibleName := 'Pages to compare';
  FPages.TextHint := 'All pages';
  LabelFor('Pages in the newer PDF', 142, FPages);
  FPages.OnChange := @Changed;
  LabelText := TLabel.Create(Self);
  LabelText.Parent := Self;
  LabelText.SetBounds(18, 203, 584, 23);
  LabelText.Caption := 'Choose open tabs or files. Page ranges use the newer PDF.';
  LabelText.Font.Color := Theme.Muted;
  FStatus := TLabel.Create(Self);
  FStatus.Parent := Self;
  FStatus.SetBounds(18, 228, 584, 41);
  FStatus.AutoSize := False;
  FStatus.WordWrap := True;
  FStatus.AccessibleName := 'Comparison setup status';
  FStart := Button(Self, Self, 'Compare', 392, 273, 102, @Confirm);
  FStart.Default := True;
  CancelButton := Button(Self, Self, 'Cancel', 500, 273, 102, nil);
  CancelButton.Cancel := True;
  CancelButton.ModalResult := mrCancel;
  Current := -1;
  for I := 0 to Workspace.Count - 1 do
  begin
    Session := Workspace[I];
    Suffix := Session.Path;
    if Suffix = '' then Suffix := Format('Unsaved tab %d', [Session.Number]);
    FOlder.Items.AddObject(Session.Title + UTF8String('  ·  ') + Suffix, Session);
    FNewer.Items.AddObject(FOlder.Items[I], Session);
    if Session = Workspace.Active then Current := I;
  end;
  FNewer.ItemIndex := Current;
  if FOlder.Items.Count > 1 then
    if Current = 0 then FOlder.ItemIndex := 1 else FOlder.ItemIndex := 0;
  ActiveControl := FOlder;
  Changed(Self);
end;

procedure TCompareSetupForm.Browse(Sender: TObject);
var
  Dialog: TOpenDialog;
  Input: TComboBox;
begin
  Input := TComboBox(Pointer(TButton(Sender).Tag));
  Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Title := 'Choose the ' + LowerCase(Input.AccessibleName);
    Dialog.Filter := 'PDF files|*.pdf';
    Dialog.Options := [ofFileMustExist, ofPathMustExist, ofEnableSizing, ofNoChangeDir];
    if (Input.ItemIndex < 0) and FileExists(Input.Text) then
      Dialog.InitialDir := ExtractFileDir(Input.Text);
    if Dialog.Execute then
    begin
      Input.ItemIndex := -1;
      Input.Text := Dialog.FileName;
      Changed(Input);
    end;
  finally
    Dialog.Free;
  end;
  ActiveControl := Input;
end;

procedure TCompareSetupForm.Changed(Sender: TObject);
begin
  if FStart = nil then Exit;
  FStatus.Caption := '';
  FStart.Enabled := (Trim(FOlder.Text) <> '') and (Trim(FNewer.Text) <> '');
end;

function TCompareSetupForm.ReadSource(Input: TComboBox; out Source: TComparisonSource): Boolean;
var
  Value: string;
begin
  Source := Default(TComparisonSource);
  if (Input.ItemIndex >= 0) and (Input.Text = Input.Items[Input.ItemIndex]) then
    Source.Session := TPdfSession(Input.Items.Objects[Input.ItemIndex])
  else
  begin
    Value := Trim(Input.Text);
    if (Length(Value) >= 2) and (Value[1] = '"') and (Value[Length(Value)] = '"') then
      Value := Copy(Value, 2, Length(Value) - 2);
    if Value <> '' then Source.Path := AbsolutePath(Value);
  end;
  Result := (Source.Session <> nil) or FileExists(Source.Path);
  if not Result then
  begin
    FStatus.Caption := 'Choose an existing file for ' + LowerCase(Input.AccessibleName) + '.';
    ActiveControl := Input;
  end;
end;

procedure TCompareSetupForm.Confirm(Sender: TObject);
begin
  if not ReadSource(FOlder, FOlderChoice) or not ReadSource(FNewer, FNewerChoice) then Exit;
  try
    if (FNewerChoice.Session <> nil) and (Trim(FPages.Text) <> '') then
      ParsePages(Trim(FPages.Text), FNewerChoice.Session.Doc.PageCount);
  except
    on E: EPdf do
    begin
      FStatus.Caption := E.Message;
      ActiveControl := FPages;
      Exit;
    end;
  end;
  ModalResult := mrOk;
end;

function ChooseComparisonSources(Owner: TForm; Workspace: TPdfWorkspace;
  const Theme: TChromeTheme; out Older, Newer: TComparisonSource; out Pages: string): Boolean;
var
  Dialog: TCompareSetupForm;
begin
  Dialog := TCompareSetupForm.CreateSetup(Owner, Workspace, Theme);
  try
    Result := Dialog.ShowModal = mrOk;
    if Result then
    begin
      Older := Dialog.FOlderChoice;
      Newer := Dialog.FNewerChoice;
      Pages := Trim(Dialog.FPages.Text);
    end;
  finally
    Dialog.Free;
  end;
end;

constructor TCompareForm.CreateCompare(AOwner: TForm; First, Second: TPdfSession; const Pages: string);
var
  Header, RightPanel, ResultsPanel: TPanel;
  CloseButton: TButton;
  LabelText: TLabel;
begin
  inherited CreateNew(AOwner);
  FLeft := First;
  FRight := Second;
  Caption := 'Compare PDFs';
  Position := poOwnerFormCenter;
  ClientWidth := Min(1050, AOwner.Width);
  ClientHeight := Min(710, AOwner.Height);
  Constraints.MinWidth := 680;
  Constraints.MinHeight := 460;
  Font.Assign(AOwner.Font);
  Header := TPanel.Create(Self);
  Header.Parent := Self;
  Header.Align := alTop;
  Header.Height := 80;
  Header.BevelOuter := bvNone;
  FText := TCheckBox.Create(Self);
  FText.Parent := Header;
  FText.SetBounds(12, 11, 63, 24);
  FText.Caption := 'Text';
  FText.AccessibleName := FText.Caption;
  FText.Checked := True;
  FRaster := TCheckBox.Create(Self);
  FRaster.Parent := Header;
  FRaster.SetBounds(80, 11, 78, 24);
  FRaster.Caption := 'Visual';
  FRaster.AccessibleName := FRaster.Caption;
  FRaster.Checked := True;
  FPages := TEdit.Create(Self);
  FPages.Parent := Header;
  FPages.SetBounds(65, 44, 192, 26);
  FPages.AccessibleName := 'Pages to compare';
  FPages.TextHint := 'All pages';
  FPages.Text := Pages;
  LabelText := TLabel.Create(Self);
  LabelText.Parent := Header;
  LabelText.Left := 12;
  LabelText.Top := 48;
  LabelText.Caption := '&Pages';
  LabelText.FocusControl := FPages;
  FCompare := Button(Self, Header, 'Compare', 166, 7, 91, @BeginCompare);
  FReport := Button(Self, Header, 'Report…', 266, 7, 93, @ShowExport);
  FReport.Enabled := False;
  FCancelCompare := Button(Self, Header, 'Cancel comparison', 266, 7, 140, @CancelCompare);
  FCancelCompare.Visible := False;
  FStatus := TLabel.Create(Self);
  FStatus.Parent := Header;
  FStatus.SetBounds(373, 15, 350, 19);
  CloseButton := Button(Self, Header, 'Close', ClientWidth - 97, 7, 85, nil);
  CloseButton.Anchors := [akRight, akTop];
  CloseButton.ModalResult := mrCancel;
  CloseButton.Cancel := True;
  ResultsPanel := TPanel.Create(Self);
  ResultsPanel.Parent := Self;
  ResultsPanel.Align := alLeft;
  ResultsPanel.Width := 188;
  ResultsPanel.BevelOuter := bvNone;
  FMark := Button(Self, ResultsPanel, 'Mark differences…', 0, 0, ResultsPanel.Width, @MarkDifferences);
  FMark.AccessibleDescription := 'Add text differences as comments in the newer PDF';
  FMark.Align := alBottom;
  FMark.Enabled := False;
  FPdfReport := Button(Self, ResultsPanel, 'Create PDF report', 0, 0, ResultsPanel.Width, @CreatePdfReport);
  FPdfReport.Align := alBottom;
  FPdfReport.Enabled := False;
  FRows := TListBox.Create(Self);
  FRows.Parent := ResultsPanel;
  FRows.Align := alClient;
  FRows.AccessibleName := 'Comparison results';
  FRows.OnClick := @PagePicked;
  FHolder := TPanel.Create(Self);
  FHolder.Parent := Self;
  FHolder.Align := alClient;
  FHolder.BevelOuter := bvNone;
  FHolder.OnResize := @FitSides;
  FDetails := TMemo.Create(Self);
  FDetails.Parent := FHolder;
  FDetails.Align := alBottom;
  FDetails.Height := 100;
  FDetails.ReadOnly := True;
  FDetails.ScrollBars := ssAutoVertical;
  FDetails.AccessibleName := 'Text change details';
  FDetails.Visible := False;
  FLeftPanel := TPanel.Create(Self);
  FLeftPanel.Parent := FHolder;
  FLeftPanel.Align := alLeft;
  FLeftPanel.BevelOuter := bvNone;
  FLeftPanel.Width := FHolder.Width div 2;
  RightPanel := TPanel.Create(Self);
  RightPanel.Parent := FHolder;
  RightPanel.Align := alClient;
  RightPanel.BevelOuter := bvNone;
  LabelText := TLabel.Create(Self);
  LabelText.Parent := FLeftPanel;
  LabelText.Align := alTop;
  LabelText.BorderSpacing.Around := 4;
  LabelText.Caption := First.Title;
  LabelText := TLabel.Create(Self);
  LabelText.Parent := RightPanel;
  LabelText.Align := alTop;
  LabelText.BorderSpacing.Around := 4;
  LabelText.Caption := Second.Title;
  FLeftView := TPageView.Create(Self);
  FLeftView.Parent := FLeftPanel;
  FLeftView.AccessibleName := First.Title + ' page view';
  FLeftView.Align := alClient;
  FLeftView.Layout := vlSingle;
  FLeftView.FitPage;
  FLeftView.Attach(First);
  FRightView := TPageView.Create(Self);
  FRightView.Parent := RightPanel;
  FRightView.AccessibleName := Second.Title + ' page view';
  FRightView.Align := alClient;
  FRightView.Layout := vlSingle;
  FRightView.FitPage;
  FRightView.Attach(Second);
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 70;
  FTimer.OnTimer := @Poll;
  OnCloseQuery := @CanFinish;
  OnShow := @BeginCompare;
end;

destructor TCompareForm.Destroy;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  if FTask <> nil then
  begin
    FTask.Cancel;
    FTask.Free;
  end;
  FOutput.Free;
  inherited Destroy;
end;

procedure TCompareForm.FitSides(Sender: TObject);
begin
  if FLeftPanel <> nil then FLeftPanel.Width := FHolder.ClientWidth div 2;
end;

procedure TCompareForm.CanFinish(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := FTask = nil;
  if not CanClose then
  begin
    FClosing := True;
    CancelCompare(Sender);
  end;
end;

procedure TCompareForm.CancelCompare(Sender: TObject);
begin
  if FTask = nil then Exit;
  FTask.Cancel;
  FCancelCompare.Enabled := False;
  FStatus.Caption := 'Cancelling…';
end;

procedure TCompareForm.MarkDifferences(Sender: TObject);
var
  Marks: TJSONArray;
begin
  if (FTask <> nil) or (FOutput = nil) then Exit;
  Marks := FOutput.Arrays['changes'];
  if (Marks = nil) or (Marks.Count = 0) then Exit;
  FTask := TCompareTask.Create(FLeft, FRight, False, False, FOutput, ctMark);
  SetBusy('Marking differences…');
end;

procedure TCompareForm.CreatePdfReport(Sender: TObject);
begin
  if (FTask <> nil) or (FOutput = nil) then Exit;
  FTask := TCompareTask.Create(FLeft, FRight, False, False, FOutput, ctReport);
  SetBusy('Creating PDF report…');
end;

procedure TCompareForm.SetBusy(const Status: string);
begin
  FStatus.Caption := Status;
  FText.Enabled := False;
  FRaster.Enabled := False;
  FCompare.Enabled := False;
  FReport.Visible := False;
  FMark.Enabled := False;
  FPdfReport.Enabled := False;
  FCancelCompare.Visible := True;
  FCancelCompare.Enabled := True;
  FStatus.Left := FCancelCompare.Left + FCancelCompare.Width + 12;
  FTimer.Enabled := True;
end;

procedure TCompareForm.BeginCompare(Sender: TObject);
var
  Selected: TIntArray;
begin
  OnShow := nil;
  if FTask <> nil then Exit;
  if not (FRaster.Checked or FText.Checked) then
  begin
    FStatus.Caption := 'Select text or visual comparison';
    Exit;
  end;
  Selected := nil;
  try
    if Trim(FPages.Text) <> '' then Selected := ParsePages(Trim(FPages.Text), FRight.Doc.PageCount);
  except
    on E: EPdf do
    begin
      FStatus.Caption := E.Message;
      FPages.SetFocus;
      Exit;
    end;
  end;
  FTask := TCompareTask.Create(FLeft, FRight, FText.Checked, FRaster.Checked, nil, ctCompare, Selected);
  SetBusy('Comparing…');
end;

procedure TCompareForm.Poll(Sender: TObject);
var
  I, Changes, FirstChanged: Integer;
  Rows, TextChanges: TJSONArray;
  Item: TJSONObject;
  Entry: string;
begin
  if (FTask = nil) or not FTask.Finished then Exit;
  FTask.WaitFor;
  FTimer.Enabled := False;
  try
    if FClosing then
    begin
      ModalResult := mrCancel;
      Exit;
    end;
    if FTask.Problem <> '' then
    begin
      FStatus.Caption := FTask.Problem;
      Exit;
    end;
    if FTask.Cancelled then
    begin
      FStatus.Caption := 'Comparison cancelled';
      Exit;
    end;
    if FTask.FKind = ctReport then
    begin
      FOutputPdf := FTask.OutputPdf;
      ModalResult := mrYes;
      Exit;
    end;
    if FTask.FKind = ctMark then
    begin
      if FTask.CommentCount = 0 then
      begin
        FStatus.Caption := 'There are no text differences with page locations to mark';
        Exit;
      end;
      FOutputPdf := FTask.OutputPdf;
      FCommentCount := FTask.CommentCount;
      FFirstMarkedPage := FTask.FirstMarkedPage;
      ModalResult := mrOk;
      Exit;
    end;
    FOutput.Free;
    FOutput := FTask.Output;
    FTask.Output := nil;
    Rows := FOutput.Arrays['pages'];
    Changes := 0;
    FirstChanged := -1;
    FRows.Items.BeginUpdate;
    try
      FRows.Clear;
      if FRaster.Checked then
        for I := 0 to Rows.Count - 1 do
        begin
          Item := Rows.Objects[I];
          Entry := Item.Get('status', '');
          if Entry <> 'unchanged' then
          begin
            if FirstChanged < 0 then FirstChanged := I;
            Inc(Changes);
          end;
          FRows.Items.AddObject(IntToStr(Item.Get('page', 0)) + '  ' + Entry, TObject(PtrInt(I + 1)));
        end;
      TextChanges := FOutput.Arrays['changes'];
      if TextChanges <> nil then
        for I := 0 to TextChanges.Count - 1 do
        begin
          Item := TextChanges.Objects[I];
          Entry := Item.Get('kind', '');
          if Entry <> '' then Entry[1] := UpCase(Entry[1]);
          Entry := Format('%s  ·  %d → %d', [Entry, Item.Objects['old'].Get('page', 1),
            Item.Objects['new'].Get('page', 1)]);
          FRows.Items.AddObject(Entry, TObject(-PtrInt(I + 1)));
        end;
      if FRows.Count > 0 then FRows.ItemIndex := Max(0, FirstChanged);
    finally
      FRows.Items.EndUpdate;
    end;
    if FRaster.Checked then FStatus.Caption := Format('%d of %d page pairs changed', [Changes, Rows.Count])
    else FStatus.Caption := Format('%d replaced, %d inserted, %d deleted', [FOutput.Get('replaced', 0),
      FOutput.Get('inserted', 0), FOutput.Get('deleted', 0)]);
    if not FOutput.Get('complete', False) then FStatus.Caption := FStatus.Caption + ' (500-page limit)';
    if FOutput.Get('text_changes_truncated', False) then
      FStatus.Caption := FStatus.Caption + ' (first 500 text changes shown)';
    FReport.Enabled := True;
    if FRows.Count = 0 then
    begin
      FDetails.Clear;
      FDetails.Visible := False;
      FLeftView.MatchOverlay(nil, -1);
      FRightView.MatchOverlay(nil, -1);
    end;
    PagePicked(FRows);
  finally
    FreeAndNil(FTask);
    FText.Enabled := True;
    FRaster.Enabled := True;
    FCompare.Enabled := True;
    FReport.Visible := True;
    FReport.Enabled := FOutput <> nil;
    FPdfReport.Enabled := FOutput <> nil;
    FMark.Enabled := False;
    if (FOutput <> nil) and FOutput.Get('complete', False) and
      not FOutput.Get('text_changes_truncated', False) and (pcComment in FRight.Doc.Access.Allowed) then
    begin
      TextChanges := FOutput.Arrays['changes'];
      FMark.Enabled := (TextChanges <> nil) and (TextChanges.Count > 0);
    end;
    FCancelCompare.Visible := False;
    FStatus.Left := FReport.Left + FReport.Width + 14;
  end;
end;

procedure TCompareForm.ShowSide(View: TPageView; Session: TPdfSession; Page: Integer;
  Rectangles: TJSONArray; Highlight: Boolean);
var
  I: Integer;
  Coordinates: TJSONArray;
  Marks: TTextMatches;
begin
  if (Page > Session.Doc.PageCount) or (Page < 1) then
  begin
    View.Attach(nil);
    Exit;
  end
  else View.Attach(Session);
  View.Page := Page;
  Marks := nil;
  if (Rectangles <> nil) and (Rectangles.Count > 0) then
  begin
    SetLength(Marks, 1);
    Marks[0].Page := Page;
    SetLength(Marks[0].Rects, Rectangles.Count);
    for I := 0 to Rectangles.Count - 1 do
    begin
      Coordinates := Rectangles.Arrays[I];
      Marks[0].Rects[I].Left := Coordinates.Floats[0];
      Marks[0].Rects[I].Bottom := Coordinates.Floats[1];
      Marks[0].Rects[I].Right := Coordinates.Floats[2];
      Marks[0].Rects[I].Top := Coordinates.Floats[3];
    end;
    View.FocusMatch(Marks[0]);
  end;
  if Highlight and (Length(Marks) > 0) then View.MatchOverlay(Marks, 0)
  else View.MatchOverlay(nil, -1);
end;

procedure TCompareForm.PagePicked(Sender: TObject);
var
  Row, Page: Integer;
  Item, OldSide, NewSide: TJSONObject;
  OldRectangles, NewRectangles: TJSONArray;
  OldHighlight, NewHighlight: Boolean;

  function SideText(Side: TJSONObject; const LabelText: string): string;
  begin
    Result := Side.Get('text', '');
    if Side.Get('text_truncated', False) then Result := Result + UTF8String('…');
    Result := Format('%s · page %d', [LabelText, Side.Get('page', 1)]) + LineEnding + Result;
  end;

begin
  if (FRows.ItemIndex < 0) or (FOutput = nil) then Exit;
  Row := PtrInt(FRows.Items.Objects[FRows.ItemIndex]);
  FDetails.Visible := Row < 0;
  if Row > 0 then
  begin
    Item := FOutput.Arrays['pages'].Objects[Row - 1];
    Page := Item.Get('page', 1);
    ShowSide(FLeftView, FLeft, Page, nil, False);
    ShowSide(FRightView, FRight, Page, Item.Arrays['visual_regions'], True);
  end
  else if Row < 0 then
  begin
    Item := FOutput.Arrays['changes'].Objects[-Row - 1];
    OldSide := Item.Objects['old'];
    NewSide := Item.Objects['new'];
    OldRectangles := OldSide.Arrays['rects'];
    NewRectangles := NewSide.Arrays['rects'];
    OldHighlight := (OldRectangles <> nil) and (OldRectangles.Count > 0);
    NewHighlight := (NewRectangles <> nil) and (NewRectangles.Count > 0);
    if not OldHighlight then OldRectangles := OldSide.Arrays['near'];
    if not NewHighlight then NewRectangles := NewSide.Arrays['near'];
    ShowSide(FLeftView, FLeft, OldSide.Get('page', 1), OldRectangles, OldHighlight);
    ShowSide(FRightView, FRight, NewSide.Get('page', 1), NewRectangles, NewHighlight);
    FDetails.Text := SideText(OldSide, 'Old') + LineEnding + LineEnding + SideText(NewSide, 'New');
  end;
end;

procedure TCompareForm.ShowExport(Sender: TObject);
begin
  if FOutput <> nil then ShowReport(Self, 'PDF comparison report', FOutput);
end;

function CompareDocuments(Owner: TForm; First, Second: TPdfSession; const Pages: string;
  out OutputPdf: TBytes; out CommentCount, FirstMarkedPage: Integer): TCompareOutput;
var
  Dialog: TCompareForm;
begin
  OutputPdf := nil;
  CommentCount := 0;
  FirstMarkedPage := 0;
  Dialog := TCompareForm.CreateCompare(Owner, First, Second, Pages);
  try
    case Dialog.ShowModal of
      mrOk: Result := coMarked;
      mrYes: Result := coPdfReport;
      else Exit(coClosed);
    end;
    OutputPdf := Dialog.FOutputPdf;
    CommentCount := Dialog.FCommentCount;
    FirstMarkedPage := Dialog.FFirstMarkedPage;
  finally
    Dialog.Free;
  end;
end;

constructor TPrintStatus.CreateStatus(AOwner: TForm; Session: TPdfSession; Device: HDC;
  const Config: TPrintConfig);
begin
  inherited CreateNew(AOwner);
  Caption := 'Print PDF';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 390;
  ClientHeight := 74;
  Font.Assign(AOwner.Font);
  FStatus := TLabel.Create(Self);
  FStatus.Parent := Self;
  FStatus.SetBounds(13, 22, 361, 22);
  FStatus.Caption := 'Sending pages to the printer…';
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := @Poll;
  OnCloseQuery := @CanFinish;
  FTask := TPrintTask.Create(Session, Device, Config);
end;

destructor TPrintStatus.Destroy;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  if FTask <> nil then
  begin
    FTask.WaitFor;
    FTask.Free;
  end;
  inherited Destroy;
end;

procedure TPrintStatus.CanFinish(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := FTask.Finished;
end;

procedure TPrintStatus.Poll(Sender: TObject);
begin
  if FTask.Finished then
  begin
    FTimer.Enabled := False;
    ModalResult := mrOk;
  end;
end;

procedure SendToPrinter(Owner: TForm; Session: TPdfSession; Device: HDC;
  const Config: TPrintConfig);
var
  Progress: TPrintStatus;
begin
  try
    Progress := TPrintStatus.CreateStatus(Owner, Session, Device, Config);
  except
    DeleteDC(Device);
    raise;
  end;
  try
    Progress.ShowModal;
    Progress.FTask.WaitFor;
    if Progress.FTask.Problem <> '' then raise EPdf.Create(Progress.FTask.Problem);
  finally
    Progress.Free;
  end;
end;

constructor TTextReplaceTask.Create(Session: TPdfSession; const Options: TTextReplaceOptions);
begin
  inherited Create(True);
  FData := Session.Doc.Bytes;
  FPassword := Session.Doc.Password;
  FOptions := Options;
  FCancel := CreateEventW(nil, True, False, nil);
  if FCancel = 0 then RaiseLastOSError;
  Start;
end;

destructor TTextReplaceTask.Destroy;
begin
  Terminate;
  if FCancel <> 0 then SetEvent(FCancel);
  inherited Destroy;
  if FCancel <> 0 then CloseHandle(FCancel);
end;

function TTextReplaceTask.Poll: Boolean;
begin
  Result := Finished;
end;

procedure TTextReplaceTask.Execute;
var
  Doc: TPdfDocument;
begin
  InitWorker;
  Doc := nil;
  try
    try
      Doc := TPdfDocument.Create(FData, FPassword);
      FOutput := ReplaceTextMatches(Doc, nil, FOptions, FReport, FCancel);
    except
      on E: EPdfRenderCancelled do FCancelled := True;
      on E: Exception do FProblem := E.Message;
    end;
  finally
    Doc.Free;
  end;
end;

function RunTextReplacement(Owner: TForm; const Theme: TChromeTheme; Session: TPdfSession;
  const Options: TTextReplaceOptions; out OutputPdf: TBytes; out Report: TTextReplaceReport): Boolean;
var
  Task: TTextReplaceTask;
begin
  Result := False;
  OutputPdf := nil;
  Report := Default(TTextReplaceReport);
  Task := TTextReplaceTask.Create(Session, Options);
  try
    if WaitForSingleObject(Task.Handle, 40) <> WAIT_OBJECT_0 then
      if not WaitForPdfWork(Owner, Theme, @Task.Poll, 'Replacing text',
        'Checking and updating editable page text…', 'Cancel') then Exit;
    Task.WaitFor;
    if Task.FProblem <> '' then raise EPdf.Create(Task.FProblem);
    if Task.FCancelled then Exit;
    OutputPdf := Task.FOutput;
    Report := Task.FReport;
    Result := True;
  finally
    Task.Free;
  end;
end;

end.
