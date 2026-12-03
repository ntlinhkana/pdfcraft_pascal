unit pcscancleanview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Forms, pcbase, pcdocument, pcchrome, pcscanclean;

function RunScanCleanDialog(Owner: TForm; const Theme: TChromeTheme; Dark: Boolean;
  Doc: TPdfDocument; CurrentPage: Integer; out Data: TBytes; out Report: TScanCleanReport): Boolean;

implementation

uses Classes, Controls, StdCtrls, ExtCtrls, ComCtrls, Graphics, LCLType;

type
  TScanCleanTask = class(TThread)
  private
    FSource: TBytes;
    FPassword: UTF8String;
    FPages: TIntArray;
    FOptions: TScanCleanOptions;
    function AbortRequested: Boolean;
  protected
    procedure Execute; override;
  public
    Data: TBytes;
    Report: TScanCleanReport;
    Problem: string;
    constructor Create(const Bytes: TBytes; const Password: UTF8String; const Pages: TIntArray;
      const Options: TScanCleanOptions);
  end;

  TScanCleanDialog = class(TForm)
  private
    FSource: TBytes;
    FPassword: UTF8String;
    FCurrentPage, FPageCount: Integer;
    FAll, FCurrent, FRange: TRadioButton;
    FFrom, FTo, FLevel: TEdit;
    FSlider: TTrackBar;
    FStatus: TLabel;
    FEdgeShadows, FDespeckle: TCheckBox;
    FStart, FCancel: TChromeButton;
    FPoll: TTimer;
    FTask: TScanCleanTask;
    FData: TBytes;
    FReport: TScanCleanReport;
    function AddLabel(AParent: TWinControl; const Value: string; X, Y: Integer;
      Target: TWinControl = nil): TLabel;
    procedure RefreshSettings(Sender: TObject);
    procedure SliderChanged(Sender: TObject);
    procedure LevelChanged(Sender: TObject);
    procedure SetBusy(Busy: Boolean);
    procedure StartClick(Sender: TObject);
    procedure CancelClick(Sender: TObject);
    procedure QueryClose(Sender: TObject; var CanClose: Boolean);
    procedure PollResult(Sender: TObject);
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor CreateForScan(AOwner: TForm; const Theme: TChromeTheme; Dark: Boolean;
      Doc: TPdfDocument; CurrentPage: Integer);
    destructor Destroy; override;
  end;

constructor TScanCleanTask.Create(const Bytes: TBytes; const Password: UTF8String;
  const Pages: TIntArray; const Options: TScanCleanOptions);
begin
  inherited Create(True);
  FSource := Bytes;
  FPassword := Password;
  FPages := Pages;
  FOptions := Options;
end;

function TScanCleanTask.AbortRequested: Boolean;
begin
  Result := Terminated;
end;

procedure TScanCleanTask.Execute;
var
  Doc: TPdfDocument;
begin
  InitWorker;
  Doc := nil;
  try
    try
      if Terminated then Exit;
      Doc := TPdfDocument.Create(FSource, FPassword);
      Data := CleanScannedPages(Doc, FPages, FOptions, @AbortRequested, Report);
    except
      on E: EPdfScanCancelled do Terminate;
      on E: Exception do Problem := E.Message;
    end;
  finally
    Doc.Free;
  end;
end;

function TScanCleanDialog.AddLabel(AParent: TWinControl; const Value: string; X, Y: Integer;
  Target: TWinControl): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := AParent;
  Result.Caption := Value;
  Result.Transparent := True;
  Result.Left := X;
  Result.Top := Y;
  Result.FocusControl := Target;
end;

constructor TScanCleanDialog.CreateForScan(AOwner: TForm; const Theme: TChromeTheme;
  Dark: Boolean; Doc: TPdfDocument; CurrentPage: Integer);
var
  Description, Heading: TLabel;
  Options: TScanCleanOptions;
  PageGroup, FilterGroup: TChromeFrame;

  function Group(Y: Integer): TChromeFrame;
  begin
    Result := TChromeFrame.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(12, Y, 682, 118);
    Result.Color := Theme.Workspace;
    Result.UseFrame(Theme.Surface, Theme.Border);
  end;

  function PageChoice(const LabelText: string; Y: Integer): TRadioButton;
  begin
    Result := TRadioButton.Create(Self);
    Result.Parent := PageGroup;
    Result.SetBounds(8, Y, 250, 30);
    Result.Caption := LabelText;
    Result.AccessibleName := LabelText;
    Result.OnChange := @RefreshSettings;
  end;

  function NumberField(AParent: TWinControl; const LabelText: string;
    X, Y, Current: Integer): TEdit;
  begin
    Result := TEdit.Create(Self);
    Result.Parent := AParent;
    Result.SetBounds(X, Y, 90, 30);
    Result.Text := IntToStr(Current);
    Result.AccessibleName := LabelText;
    Result.Color := Theme.Surface;
    Result.Alignment := taCenter;
    Result.NumbersOnly := True;
    SetNativeTheme(Result, Dark);
  end;

  function CheckBox(const LabelText: string; Y: Integer; Checked: Boolean): TCheckBox;
  begin
    Result := TCheckBox.Create(Self);
    Result.Parent := FilterGroup;
    Result.SetBounds(8, Y, 280, 30);
    Result.Caption := LabelText;
    Result.AccessibleName := LabelText;
    Result.Checked := Checked;
    Result.OnChange := @RefreshSettings;
  end;

  function ActionButton(const LabelText: string; X: Integer; Style: TChromeButtonStyle;
    Handler: TNotifyEvent): TChromeButton;
  begin
    Result := TChromeButton.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(X, 409, 90, 30);
    Result.Caption := LabelText;
    Result.AccessibleName := LabelText;
    Result.Style := Style;
    Result.UseTheme(Theme);
    Result.OnClick := Handler;
  end;

begin
  inherited CreateNew(AOwner);
  FSource := Doc.Bytes;
  FPassword := Doc.Password;
  FPageCount := Doc.PageCount;
  FCurrentPage := CurrentPage;
  Options := DefaultScanCleanOptions;
  Caption := 'Enhance scanned file';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 706;
  ClientHeight := 451;
  KeyPreview := True;
  Font.Assign(AOwner.Font);
  Font.Color := Theme.Text;
  Color := Theme.Surface;
  OnCloseQuery := @QueryClose;

  Heading := AddLabel(Self, 'Enhance Scanned File', 12, 14);
  Heading.Font.Height := -18;
  Heading.Font.Style := [fsBold];
  Description := AddLabel(Self, 'Clean up the scan image while keeping recognized text, comments and links.', 20, 59);
  Description.SetBounds(20, 59, 670, 25);
  Description.AutoSize := False;
  Description.WordWrap := True;
  AddLabel(Self, 'Pages', 12, 89).Font.Color := Theme.Muted;
  PageGroup := Group(116);
  FAll := PageChoice('All pages', 8);
  FAll.Checked := True;
  FCurrent := PageChoice(Format('Current page (%d)', [CurrentPage]), 44);
  FRange := PageChoice('Pages from', 80);
  FRange.Width := 104;
  FFrom := NumberField(PageGroup, 'Pages from', 108, 80, 1);
  FTo := NumberField(PageGroup, 'To page', 220, 80, FPageCount);
  AddLabel(PageGroup, 'to', 202, 86, FTo);
  AddLabel(PageGroup, 'of ' + IntToStr(FPageCount), 317, 86);

  AddLabel(Self, 'Filters', 12, 245).Font.Color := Theme.Muted;
  FilterGroup := Group(272);
  FLevel := NumberField(FilterGroup, 'Background removal', 584, 8, Options.Level);
  FLevel.OnChange := @LevelChanged;
  AddLabel(FilterGroup, 'Background removal', 8, 15, FLevel);
  FSlider := TTrackBar.Create(Self);
  FSlider.Parent := FilterGroup;
  FSlider.SetBounds(151, 5, 416, 37);
  FSlider.Min := 0;
  FSlider.Max := 100;
  FSlider.Position := Options.Level;
  FSlider.TickStyle := tsNone;
  FSlider.AccessibleName := 'Background removal slider';
  FSlider.OnChange := @SliderChanged;
  SetNativeTheme(FSlider, Dark);
  FEdgeShadows := CheckBox('Edge shadow removal', 44, Options.EdgeShadows);
  FDespeckle := CheckBox('Despeckle', 80, Options.Despeckle);

  FStatus := AddLabel(Self, '', 12, 398);
  FStatus.SetBounds(12, 398, 488, 41);
  FStatus.AutoSize := False;
  FStatus.WordWrap := True;
  FStatus.AccessibleName := 'Scan cleanup status';
  FStart := ActionButton('Enhance', 517, cbPrimary, @StartClick);
  FCancel := ActionButton('Cancel', 606, cbPlain, @CancelClick);
  FPoll := TTimer.Create(Self);
  FPoll.Enabled := False;
  FPoll.Interval := 20;
  FPoll.OnTimer := @PollResult;

  SetTitleTheme(Self, Dark);
  ActiveControl := FAll;
  RefreshSettings(nil);
end;

destructor TScanCleanDialog.Destroy;
begin
  if FPoll <> nil then FPoll.Enabled := False;
  if FTask <> nil then
  begin
    FTask.Terminate;
    FTask.WaitFor;
    FTask.Free;
  end;
  inherited Destroy;
end;

procedure TScanCleanDialog.RefreshSettings(Sender: TObject);
var
  Level: Integer;
begin
  if FStart = nil then Exit;
  FFrom.Enabled := FRange.Checked and (FTask = nil);
  FTo.Enabled := FFrom.Enabled;
  FStart.Enabled := (FTask = nil) and TryStrToInt(FLevel.Text, Level) and (Level >= 0) and
    (Level <= 100) and ((Level > 0) or FEdgeShadows.Checked or FDespeckle.Checked);
end;

procedure TScanCleanDialog.SliderChanged(Sender: TObject);
begin
  if StrToIntDef(FLevel.Text, -1) <> FSlider.Position then FLevel.Text := IntToStr(FSlider.Position);
  RefreshSettings(nil);
end;

procedure TScanCleanDialog.LevelChanged(Sender: TObject);
var
  Level: Integer;
begin
  if (FSlider <> nil) and TryStrToInt(FLevel.Text, Level) and (Level >= 0) and (Level <= 100) and
    (Level <> FSlider.Position) then FSlider.Position := Level;
  RefreshSettings(nil);
end;

procedure TScanCleanDialog.SetBusy(Busy: Boolean);
begin
  FAll.Enabled := not Busy;
  FCurrent.Enabled := not Busy;
  FRange.Enabled := not Busy;
  FLevel.Enabled := not Busy;
  FSlider.Enabled := not Busy;
  FEdgeShadows.Enabled := not Busy;
  FDespeckle.Enabled := not Busy;
  FPoll.Enabled := Busy;
  RefreshSettings(nil);
end;

procedure TScanCleanDialog.StartClick(Sender: TObject);
var
  Pages: TIntArray;
  Options: TScanCleanOptions;
  First, Last, I: Integer;
begin
  if FTask <> nil then Exit;
  Pages := nil;
  try
    if FCurrent.Checked then Pages := TIntArray.Create(FCurrentPage)
    else if FRange.Checked then
    begin
      First := RequireInt(FFrom.Text, 'First page', 1, FPageCount);
      Last := RequireInt(FTo.Text, 'Last page', First, FPageCount);
      SetLength(Pages, Last - First + 1);
      for I := 0 to High(Pages) do Pages[I] := First + I;
    end;
    Options.Level := RequireInt(FLevel.Text, 'Background removal', 0, 100);
    Options.EdgeShadows := FEdgeShadows.Checked;
    Options.Despeckle := FDespeckle.Checked;
    FTask := TScanCleanTask.Create(FSource, FPassword, Pages, Options);
    FTask.Start;
    FStatus.Caption := 'Cleaning scanned pages…';
    SetBusy(True);
    ActiveControl := FCancel;
  except
    on E: Exception do FStatus.Caption := E.Message;
  end;
end;

procedure TScanCleanDialog.CancelClick(Sender: TObject);
begin
  if FTask = nil then ModalResult := mrCancel
  else
  begin
    FTask.Terminate;
    FStatus.Caption := 'Cancelling…';
  end;
end;

procedure TScanCleanDialog.QueryClose(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := FTask = nil;
  if not CanClose then CancelClick(Sender);
end;

procedure TScanCleanDialog.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    CancelClick(Self);
    Key := 0;
  end
  else inherited KeyDown(Key, Shift);
end;

procedure TScanCleanDialog.PollResult(Sender: TObject);
var
  Cancelled: Boolean;
  Problem: string;
begin
  if (FTask = nil) or not FTask.Finished then Exit;
  FTask.WaitFor;
  Cancelled := FTask.AbortRequested;
  Problem := FTask.Problem;
  if not Cancelled and (Problem = '') then
  begin
    FData := FTask.Data;
    FReport := FTask.Report;
  end;
  FreeAndNil(FTask);
  SetBusy(False);
  if Cancelled then ModalResult := mrCancel
  else if Problem = '' then ModalResult := mrOk
  else
  begin
    FStatus.Caption := Problem;
    ActiveControl := FStart;
  end;
end;

function RunScanCleanDialog(Owner: TForm; const Theme: TChromeTheme; Dark: Boolean;
  Doc: TPdfDocument; CurrentPage: Integer; out Data: TBytes; out Report: TScanCleanReport): Boolean;
var
  Dialog: TScanCleanDialog;
begin
  Data := nil;
  Report := Default(TScanCleanReport);
  Dialog := TScanCleanDialog.CreateForScan(Owner, Theme, Dark, Doc, CurrentPage);
  try
    Result := Dialog.ShowModal = mrOk;
    if Result then
    begin
      Data := Dialog.FData;
      Report := Dialog.FReport;
    end;
  finally
    Dialog.Free;
  end;
end;

end.
