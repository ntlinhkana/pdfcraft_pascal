unit pcextradialogs;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Windows, Forms, fpjson, pcsession, pcprinting;

procedure ShowReport(Owner: TForm; const Title: string; Report: TJSONData);
procedure ShowPlainText(Owner: TForm; const Title, Content: string);
procedure CompareDocuments(Owner: TForm; First, Second: TPdfSession);
procedure SendToPrinter(Owner: TForm; Session: TPdfSession; Device: HDC; const Config: TPrintConfig);

implementation

uses Classes, Math, Controls, StdCtrls, ExtCtrls, Dialogs, ComCtrls, Graphics, pcbase,
  pcdocument, pcview, pcstructure;

type
  TCompareTask = class(TThread)
  private
    FLeft, FRight: TBytes;
    FLeftPass, FRightPass: UTF8String;
    FText, FRaster: Boolean;
    FCancel: THandle;
  protected
    procedure Execute; override;
  public
    Output: TJSONObject;
    Problem: string;
    Cancelled: Boolean;
    constructor Create(First, Second: TPdfSession; Text, Raster: Boolean);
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

  TReportForm = class(TForm)
  private
    FReport: TJSONData;
    procedure SaveClick(Sender: TObject);
  public
    constructor CreateReport(AOwner: TForm; const ReportTitle: string; Report: TJSONData);
  end;

  TCompareForm = class(TForm)
  private
    FLeft, FRight: TPdfSession;
    FLeftView, FRightView: TPageView;
    FLeftPanel, FHolder: TPanel;
    FStatus: TLabel;
    FRows: TListBox;
    FRaster, FText: TCheckBox;
    FReport, FCompare, FCancelCompare: TButton;
    FTask: TCompareTask;
    FOutput: TJSONObject;
    FTimer: TTimer;
    procedure BeginCompare(Sender: TObject);
    procedure CancelCompare(Sender: TObject);
    procedure Poll(Sender: TObject);
    procedure PagePicked(Sender: TObject);
    procedure ShowExport(Sender: TObject);
    procedure FitSides(Sender: TObject);
    procedure CanFinish(Sender: TObject; var CanClose: Boolean);
  public
    constructor CreateCompare(AOwner: TForm; First, Second: TPdfSession);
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

constructor TCompareTask.Create(First, Second: TPdfSession; Text, Raster: Boolean);
begin
  inherited Create(True);
  FLeft := First.Doc.Bytes;
  FLeftPass := First.Doc.Password;
  FRight := Second.Doc.Bytes;
  FRightPass := Second.Doc.Password;
  FText := Text;
  FRaster := Raster;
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
      Left := TPdfDocument.Create(FLeft, FLeftPass);
      Right := TPdfDocument.Create(FRight, FRightPass);
      Output := ComparePdf(Left, Right, FRaster, FText, 500, FCancel);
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

procedure ShowPlainText(Owner: TForm; const Title, Content: string);
var
  Dialog: TForm;
  Bottom: TPanel;
  View: TMemo;
  CloseButton: TButton;
begin
  Dialog := TForm.CreateNew(Owner);
  try
    Dialog.Caption := Title;
    Dialog.Position := poOwnerFormCenter;
    Dialog.ClientWidth := 655;
    Dialog.ClientHeight := 480;
    Dialog.Font.Assign(Owner.Font);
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

constructor TCompareForm.CreateCompare(AOwner: TForm; First, Second: TPdfSession);
var
  Header, RightPanel: TPanel;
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
  Header.Height := 46;
  Header.BevelOuter := bvNone;
  FText := TCheckBox.Create(Self);
  FText.Parent := Header;
  FText.SetBounds(12, 11, 63, 24);
  FText.Caption := 'Text';
  FText.Checked := True;
  FRaster := TCheckBox.Create(Self);
  FRaster.Parent := Header;
  FRaster.SetBounds(80, 11, 78, 24);
  FRaster.Caption := 'Visual';
  FRaster.Checked := True;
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
  FRows := TListBox.Create(Self);
  FRows.Parent := Self;
  FRows.Align := alLeft;
  FRows.Width := 166;
  FRows.AccessibleName := 'Compared pages';
  FRows.OnClick := @PagePicked;
  FHolder := TPanel.Create(Self);
  FHolder.Parent := Self;
  FHolder.Align := alClient;
  FHolder.BevelOuter := bvNone;
  FHolder.OnResize := @FitSides;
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
  FLeftView.Align := alClient;
  FLeftView.Layout := vlSingle;
  FLeftView.FitPage;
  FLeftView.Attach(First);
  FRightView := TPageView.Create(Self);
  FRightView.Parent := RightPanel;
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
  if not CanClose then CancelCompare(Sender);
end;

procedure TCompareForm.CancelCompare(Sender: TObject);
begin
  if FTask = nil then Exit;
  FTask.Cancel;
  FCancelCompare.Enabled := False;
  FStatus.Caption := 'Cancelling…';
end;

procedure TCompareForm.BeginCompare(Sender: TObject);
begin
  OnShow := nil;
  if FTask <> nil then Exit;
  if not (FRaster.Checked or FText.Checked) then
  begin
    FStatus.Caption := 'Select text or visual comparison';
    Exit;
  end;
  FStatus.Caption := 'Comparing…';
  FCompare.Enabled := False;
  FReport.Enabled := False;
  FReport.Visible := False;
  FCancelCompare.Visible := True;
  FCancelCompare.Enabled := True;
  FStatus.Left := FCancelCompare.Left + FCancelCompare.Width + 12;
  FTask := TCompareTask.Create(FLeft, FRight, FText.Checked, FRaster.Checked);
  FTimer.Enabled := True;
end;

procedure TCompareForm.Poll(Sender: TObject);
var
  I, Changes, FirstChanged: Integer;
  Rows: TJSONArray;
  Item: TJSONObject;
  Entry: string;
begin
  if (FTask = nil) or not FTask.Finished then Exit;
  FTask.WaitFor;
  FTimer.Enabled := False;
  try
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
    FOutput.Free;
    FOutput := FTask.Output;
    FTask.Output := nil;
    Rows := FOutput.Arrays['pages'];
    Changes := 0;
    FirstChanged := -1;
    FRows.Items.BeginUpdate;
    try
      FRows.Clear;
      for I := 0 to Rows.Count - 1 do
      begin
        Item := Rows.Objects[I];
        Entry := Item.Get('status', '');
        if Entry <> 'unchanged' then
        begin
          if FirstChanged < 0 then FirstChanged := I;
          Inc(Changes);
        end;
        FRows.Items.Add(IntToStr(Item.Get('page', 0)) + '  ' + Entry);
      end;
      if FRows.Count > 0 then FRows.ItemIndex := Max(0, FirstChanged);
    finally
      FRows.Items.EndUpdate;
    end;
    FStatus.Caption := Format('%d of %d page pairs changed', [Changes, Rows.Count]);
    if not FOutput.Get('complete', False) then FStatus.Caption := FStatus.Caption + ' (500-page limit)';
    FReport.Enabled := True;
    PagePicked(FRows);
  finally
    FreeAndNil(FTask);
    FCompare.Enabled := True;
    FReport.Visible := True;
    FReport.Enabled := FOutput <> nil;
    FCancelCompare.Visible := False;
    FStatus.Left := FReport.Left + FReport.Width + 14;
  end;
end;

procedure TCompareForm.PagePicked(Sender: TObject);
var
  P, I: Integer;
  Regions, Coordinates: TJSONArray;
  Item: TJSONObject;
  Marks: TTextMatches;
begin
  if (FRows.ItemIndex < 0) or (FOutput = nil) then Exit;
  P := FRows.ItemIndex + 1;
  if P <= FLeft.Doc.PageCount then
  begin
    FLeftView.Attach(FLeft);
    FLeftView.Page := P;
  end
  else FLeftView.Attach(nil);
  if P <= FRight.Doc.PageCount then
  begin
    FRightView.Attach(FRight);
    FRightView.Page := P;
    Item := FOutput.Arrays['pages'].Objects[FRows.ItemIndex];
    Regions := Item.Arrays['visual_regions'];
    Marks := nil;
    if (Regions <> nil) and (Regions.Count > 0) then
    begin
      SetLength(Marks, 1);
      Marks[0].Page := P;
      SetLength(Marks[0].Rects, Regions.Count);
      for I := 0 to Regions.Count - 1 do
      begin
        Coordinates := Regions.Arrays[I];
        Marks[0].Rects[I].Left := Coordinates.Floats[0];
        Marks[0].Rects[I].Bottom := Coordinates.Floats[1];
        Marks[0].Rects[I].Right := Coordinates.Floats[2];
        Marks[0].Rects[I].Top := Coordinates.Floats[3];
      end;
      FRightView.FocusMatch(Marks[0]);
      FRightView.MatchOverlay(Marks, 0);
    end
    else FRightView.MatchOverlay(nil, -1);
  end
  else FRightView.Attach(nil);
end;

procedure TCompareForm.ShowExport(Sender: TObject);
begin
  if FOutput <> nil then ShowReport(Self, 'PDF comparison report', FOutput);
end;

procedure CompareDocuments(Owner: TForm; First, Second: TPdfSession);
var
  Dialog: TCompareForm;
begin
  Dialog := TCompareForm.CreateCompare(Owner, First, Second);
  try
    Dialog.ShowModal;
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

end.
