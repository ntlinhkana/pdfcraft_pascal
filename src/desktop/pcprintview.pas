unit pcprintview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Forms, fpjson, pcbase, pcsession, pcprinting, pcchrome;

type
  TPrintDestination = (pdCancel, pdPdf, pdPrinter);

function ConfigurePrint(Owner: TForm; Session: TPdfSession; CurrentPage: Integer;
  const Selected: TIntArray; Settings: TJSONObject; const Theme: TChromeTheme;
  const Selection: TPdfRect;
  out Config: TPrintConfig; out Paper, Orientation: string; out AsImage: Boolean): TPrintDestination;
function PrintArguments(const Config: TPrintConfig; const Paper, Orientation: string;
  AsImage: Boolean): TJSONObject;

implementation

uses Classes, SysUtils, Math, Types, Windows, Controls, StdCtrls, ExtCtrls, Graphics,
  LCLType, pcdocument, pcrenderpipe, pcgeometry;

const
  ScaleNames: array[TPrintScale] of string = ('fit', 'actual', 'shrink', 'custom');
  ModeNames: array[TPrintMode] of string = ('single', 'two-up', 'four-up', 'booklet', 'multiple');
  SideNames: array[TBookletSide] of string = ('both', 'front', 'back');

type
  TSheetPreview = class(TCustomControl)
  private
    FTheme: TChromeTheme;
    FPixels: TPixels;
  protected
    procedure Paint; override;
  public
    procedure UpdateImage(const Pixels: TPixels);
  end;

  TPreviewTask = class(TThread)
  private
    FBytes: TBytes;
    FPassword: UTF8String;
    FConfig: TPrintConfig;
    FPaper: TPageSize;
    FSheet: Integer;
    function Cancelled: Boolean;
  protected
    procedure Execute; override;
  public
    Pixels: TPixels;
    Sheets: Integer;
    Error: string;
    constructor Create(Session: TPdfSession; const Config: TPrintConfig; const Paper: TPageSize; Sheet: Integer);
  end;

  TPrintForm = class(TForm)
  private
    FSession: TPdfSession;
    FSettings: TJSONObject;
    FCurrentPage, FSheet, FSheets: Integer;
    FSelection: TPdfRect;
    FPageRange, FScaleValue, FGrid, FCopies, FMargin, FDpi: TEdit;
    FPaper, FOrientation, FScale, FMode, FSide: TComboBox;
    FRightBinding, FGray, FMarks, FReverse, FBorders, FCollate, FImagePdf: TCheckBox;
    FParity: TComboBox;
    FStatus, FSheetNumber: TLabel;
    FPreview: TSheetPreview;
    FTimers: TTimer;
    FWorker: TPreviewTask;
    FPrevious, FNext, FSave, FPrint: TChromeButton;
    FQueued, FUpdating, FAsImage: Boolean;
    FDue: QWord;
    FConfig: TPrintConfig;
    FPaperName, FOrientationName: string;
    FDestination: TPrintDestination;
    procedure Changed(Sender: TObject);
    procedure Navigate(Sender: TObject);
    procedure CheckPreview(Sender: TObject);
    procedure Confirm(Sender: TObject);
    procedure Cancel(Sender: TObject);
    function ReadOptions(out Config: TPrintConfig; out Paper: TPageSize): Boolean;
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor CreatePrint(AOwner: TForm; Session: TPdfSession; CurrentPage: Integer;
      const Selected: TIntArray; Settings: TJSONObject; const Theme: TChromeTheme; const Selection: TPdfRect);
    destructor Destroy; override;
  end;

function PrintArguments(const Config: TPrintConfig; const Paper, Orientation: string;
  AsImage: Boolean): TJSONObject;
var
  Pages: TJSONArray;
  P: Integer;
  Binding: string;
begin
  Pages := TJSONArray.Create;
  if Config.RightBinding then Binding := 'right' else Binding := 'left';
  try
    for P in Config.Pages do Pages.Add(P);
    Result := TJSONObject.Create(['pages', Pages, 'scaling', ScaleNames[Config.Scale],
      'scale', Config.CustomPercent, 'mode', ModeNames[Config.Mode], 'cols', Config.Columns,
      'rows', Config.Rows, 'booklet_side', SideNames[Config.BookletSide], 'binding', Binding,
      'copies', Config.Copies, 'collate', Config.Collate, 'grayscale', Config.Gray, 'marks', Config.Marks,
      'reverse', Config.Reverse, 'odd', Config.OddOnly, 'even', Config.EvenOnly, 'border', Config.Borders,
      'paper', Paper, 'orientation', Orientation, 'margin', Config.Margin, 'dpi', Config.DPI,
      'as_image', AsImage]);
    Pages := nil;
    if Config.HasArea then Result.Add('area', TJSONArray.Create([Config.Area.Left,
      Config.Area.Bottom, Config.Area.Right, Config.Area.Top]));
  finally
    Pages.Free;
  end;
end;

procedure TSheetPreview.Paint;
var
  Bitmap: Windows.TBitmapInfo;
  Bounds: TRect;
  Factor: Double;
begin
  Canvas.Brush.Color := FTheme.Workspace;
  Canvas.FillRect(ClientRect);
  if (FPixels.Width <= 0) or (FPixels.Height <= 0) or (Width < 34) or (Height < 34) then Exit;
  Factor := Math.Min((Width - 32) / FPixels.Width, (Height - 32) / FPixels.Height);
  Bounds.Left := (Width - Round(FPixels.Width * Factor)) div 2;
  Bounds.Top := (Height - Round(FPixels.Height * Factor)) div 2;
  Bounds.Right := Width - Bounds.Left;
  Bounds.Bottom := Height - Bounds.Top;
  Canvas.Brush.Color := FTheme.Border;
  Canvas.FillRect(Types.Rect(Bounds.Left - 1, Bounds.Top - 1, Bounds.Right + 1, Bounds.Bottom + 1));
  Bitmap := Default(Windows.TBitmapInfo);
  Bitmap.bmiHeader.biSize := SizeOf(Bitmap.bmiHeader);
  Bitmap.bmiHeader.biWidth := FPixels.Width;
  Bitmap.bmiHeader.biHeight := -FPixels.Height;
  Bitmap.bmiHeader.biPlanes := 1;
  Bitmap.bmiHeader.biBitCount := 32;
  Bitmap.bmiHeader.biCompression := BI_RGB;
  SetStretchBltMode(Canvas.Handle, HALFTONE);
  Windows.StretchDIBits(Canvas.Handle, Bounds.Left, Bounds.Top, Bounds.Width, Bounds.Height,
    0, 0, FPixels.Width, FPixels.Height, Pointer(FPixels.BGRA), Bitmap, DIB_RGB_COLORS, SRCCOPY);
end;

procedure TSheetPreview.UpdateImage(const Pixels: TPixels);
begin
  FPixels := Pixels;
  Invalidate;
end;

constructor TPreviewTask.Create(Session: TPdfSession; const Config: TPrintConfig; const Paper: TPageSize; Sheet: Integer);
begin
  inherited Create(True);
  FBytes := Session.Doc.Bytes;
  FPassword := Session.Doc.Password;
  FConfig := Config;
  FPaper := Paper;
  FSheet := Sheet;
  Start;
end;

function TPreviewTask.Cancelled: Boolean;
begin
  Result := Terminated;
end;

procedure TPreviewTask.Execute;
var
  Renderer: TPdfRenderClient;
  Doc: TPdfDocument;
  Plan: TIntArray;
  DPI: Integer;
begin
  InitWorker;
  Doc := nil;
  Renderer := nil;
  try
    try
      Plan := PrintPlan(FConfig);
      Sheets := PrintSheetCount(Plan, FConfig);
      FSheet := EnsureRange(FSheet, 1, Sheets);
      DPI := EnsureRange(Round(72 * 1050 / Math.Max(FPaper.Width, FPaper.Height)), 12, 120);
      Doc := TPdfDocument.Create(FBytes, FPassword);
      Renderer := TPdfRenderClient.Create(@Cancelled);
      Pixels := RenderPrintSheet(Doc, Renderer, FConfig, Plan, FSheet, FPaper, DPI);
    except
      on E: Exception do if not Terminated then Error := E.Message;
    end;
  finally
    Renderer.Free;
    Doc.Free;
    FBytes := nil;
    FPassword := '';
  end;
end;

constructor TPrintForm.CreatePrint(AOwner: TForm; Session: TPdfSession; CurrentPage: Integer;
  const Selected: TIntArray; Settings: TJSONObject; const Theme: TChromeTheme; const Selection: TPdfRect);
var
  OptionsPanel, PreviewPanel, Footer, FooterButtons, Navigation: TPanel;
  Heading: TLabel;
  CancelButton: TChromeButton;
  P: Integer;
  PageText: string;

  function Panel(Parent: TWinControl; Align: TAlign; Width, Height: Integer): TPanel;
  begin
    Result := TPanel.Create(Self);
    Result.Parent := Parent;
    Result.Align := Align;
    Result.Width := Width;
    Result.Height := Height;
    Result.Color := Theme.Surface;
    Result.BevelOuter := bvNone;
    Result.ParentBackground := False;
  end;

  function LabelAt(Parent: TWinControl; const Title: string; X, Y: Integer): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Parent;
    Result.Caption := Title;
    Result.Font.Color := Theme.Text;
    Result.Left := X;
    Result.Top := Y;
  end;

  function Input(const Title, Value: string; X, Y, Width: Integer): TEdit;
  begin
    Result := TEdit.Create(Self);
    Result.Parent := OptionsPanel;
    Result.SetBounds(X, Y + 20, Width, 26);
    Result.Text := Value;
    Result.Color := Theme.Surface;
    Result.Font.Color := Theme.Text;
    Result.AccessibleName := Title;
    LabelAt(OptionsPanel, Title, X, Y).FocusControl := Result;
    Result.OnChange := @Changed;
  end;

  function Picker(const Title, Value: string; const Values: array of string;
    X, Y, Width: Integer; AllowText: Boolean = False): TComboBox;
  var
    Item: string;
  begin
    Result := TComboBox.Create(Self);
    Result.Parent := OptionsPanel;
    Result.SetBounds(X, Y + 20, Width, 26);
    if AllowText then Result.Style := csDropDown else Result.Style := csDropDownList;
    for Item in Values do Result.Items.Add(Item);
    Result.ItemIndex := Result.Items.IndexOf(Value);
    if AllowText then Result.Text := Value;
    if (Result.ItemIndex < 0) and not AllowText then Result.ItemIndex := 0;
    Result.Color := Theme.Surface;
    Result.Font.Color := Theme.Text;
    Result.AccessibleName := Title;
    LabelAt(OptionsPanel, Title, X, Y).FocusControl := Result;
    Result.OnChange := @Changed;
  end;

  function Check(const Title: string; Checked: Boolean; X, Y, Width: Integer): TCheckBox;
  begin
    Result := TCheckBox.Create(Self);
    Result.Parent := OptionsPanel;
    Result.SetBounds(X, Y, Width, 22);
    Result.Caption := Title;
    Result.Font.Color := Theme.Text;
    Result.AccessibleName := Title;
    Result.Checked := Checked;
    Result.OnChange := @Changed;
  end;

  function Button(Parent: TWinControl; const Title: string; X, Y, Width: Integer;
    Click: TNotifyEvent): TChromeButton;
  begin
    Result := TChromeButton.Create(Self);
    Result.Parent := Parent;
    Result.SetBounds(X, Y, Width, 32);
    Result.Caption := Title;
    Result.AccessibleName := Title;
    Result.UseTheme(Theme);
    Result.Style := cbOutline;
    Result.OnClick := Click;
  end;

begin
  inherited CreateNew(AOwner);
  FUpdating := True;
  FSession := Session;
  FSettings := Settings;
  FCurrentPage := CurrentPage;
  FSelection := Selection;
  FSheet := 1;
  Caption := 'Print';
  Color := Theme.Surface;
  Font.Assign(AOwner.Font);
  Font.Color := Theme.Text;
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  KeyPreview := True;
  ClientWidth := 933;
  ClientHeight := 642;
  Footer := Panel(Self, alBottom, 0, 54);
  FooterButtons := Panel(Footer, alRight, 426, 54);
  FStatus := LabelAt(Footer, '', 16, 18);
  FStatus.AccessibleName := 'Print preview status';
  FStatus.AutoSize := False;
  FStatus.Width := 480;
  FStatus.Height := 24;
  CancelButton := Button(FooterButtons, 'Cancel', 12, 10, 82, @Cancel);
  FPrint := Button(FooterButtons, 'Choose printer…', 106, 10, 148, @Confirm);
  FSave := Button(FooterButtons, 'Save as PDF…', 266, 10, 141, @Confirm);
  FSave.Style := cbPrimary;
  CancelButton.Hint := 'Escape';
  CancelButton.ShowHint := True;
  OptionsPanel := Panel(Self, alLeft, 350, 0);
  Heading := LabelAt(OptionsPanel, 'Print settings', 16, 12);
  Heading.Font.Height := -19;
  Heading.Font.Style := [fsBold];
  PageText := '';
  for P in Selected do
  begin
    if PageText <> '' then PageText := PageText + ',';
    PageText := PageText + IntToStr(P);
  end;
  if PageText = '' then PageText := 'all';
  FPageRange := Input('Pages', PageText, 16, 48, 314);
  FPageRange.AccessibleDescription := 'Enter all, current, or a range such as 1, 3-5.';
  PageText := Settings.Get('print_paper', 'Letter');
  if SameText(PageText, 'page') then PageText := 'Match page';
  FPaper := Picker('Paper', PageText,
    ['Letter', 'Legal', 'Tabloid', 'A0', 'A1', 'A2', 'A3', 'A4', 'A5', 'A6', 'Match page'], 16, 100, 150, True);
  FOrientation := Picker('Orientation', 'Auto', ['Auto', 'Portrait', 'Landscape'], 181, 100, 149);
  FMode := Picker('Layout', 'Single page', ['Single page', 'Two per sheet', 'Four per sheet', 'Booklet', 'Multiple pages'], 16, 152, 150);
  FGrid := Input('Columns × rows', '2x2', 181, 152, 149);
  FScale := Picker('Page sizing', 'Fit', ['Fit', 'Actual size', 'Shrink oversized', 'Custom scale'], 16, 204, 150);
  FScale.ItemIndex := Ord(PrintScale(Settings.Get('print_scale', 'fit')));
  FScaleValue := Input('Scale (%)', Settings.Get('print_percent', '100'), 181, 204, 149);
  FMargin := Input('Margins (points)', Settings.Get('print_margin', '0'), 16, 256, 150);
  FDpi := Input('Resolution (DPI)', Settings.Get('print_dpi', '300'), 181, 256, 149);
  if not (pcPrintHigh in FSession.Doc.Access.Allowed) and (StrToIntDef(FDpi.Text, 300) > 150) then FDpi.Text := '150';
  FSide := Picker('Booklet sides', 'Both sides', ['Both sides', 'Front only', 'Back only'], 16, 308, 150);
  FParity := Picker('Page filter', 'All pages', ['All pages', 'Odd pages', 'Even pages'], 181, 308, 149);
  FCopies := Input('Copies', '1', 16, 360, 135);
  FRightBinding := Check('Right binding', False, 181, 379, 149);
  FCollate := Check('Collate', Settings.Get('print_collate', True), 16, 418, 133);
  FGray := Check('Grayscale', Settings.Get('print_gray', False), 181, 418, 149);
  FReverse := Check('Reverse pages', False, 16, 447, 145);
  FBorders := Check('Page borders', False, 181, 447, 149);
  FMarks := Check('Comments and forms', Settings.Get('print_marks', True), 16, 476, 308);
  FImagePdf := Check('Save as image PDF', Settings.Get('print_image', False), 16, 505, 308);
  if HasArea(FSelection) then
  begin
    FPageRange.Text := IntToStr(CurrentPage);
    FPageRange.ReadOnly := True;
    FMode.Enabled := False;
    FParity.Enabled := False;
    FImagePdf.Checked := True;
    LabelAt(OptionsPanel, 'Only the selected rectangle will print.', 16, 550);
  end;
  PreviewPanel := Panel(Self, alClient, 0, 0);
  PreviewPanel.Color := Theme.Workspace;
  Navigation := Panel(PreviewPanel, alBottom, 0, 43);
  FPrevious := Button(Navigation, 'Previous sheet', 12, 5, 140, @Navigate);
  FNext := Button(Navigation, 'Next sheet', 162, 5, 102, @Navigate);
  FSheetNumber := LabelAt(Navigation, '', 282, 11);
  FSheetNumber.AccessibleName := 'Sheet number';
  FPreview := TSheetPreview.Create(Self);
  FPreview.Parent := PreviewPanel;
  FPreview.FTheme := Theme;
  FPreview.Align := alClient;
  FPreview.AccessibleName := 'Print sheet preview';
  FTimers := TTimer.Create(Self);
  FTimers.Interval := 40;
  FTimers.OnTimer := @CheckPreview;
  FUpdating := False;
  ActiveControl := FPageRange;
  Changed(Self);
end;

destructor TPrintForm.Destroy;
begin
  if FTimers <> nil then FTimers.Enabled := False;
  if FWorker <> nil then
  begin
    FWorker.Terminate;
    FWorker.WaitFor;
    FWorker.Free;
  end;
  inherited Destroy;
end;

procedure TPrintForm.Changed(Sender: TObject);
begin
  if FUpdating then Exit;
  FGrid.Enabled := FMode.ItemIndex = Ord(pmMultiple);
  FSide.Enabled := FMode.ItemIndex = Ord(pmBooklet);
  FRightBinding.Enabled := FSide.Enabled;
  FScaleValue.Enabled := FScale.ItemIndex = Ord(psCustom);
  FImagePdf.Enabled := not HasArea(FSelection) and not FGray.Checked and ([pcCopy, pcPrintHigh] <= FSession.Doc.Access.Allowed);
  FPrevious.Enabled := False;
  FNext.Enabled := False;
  if Sender <> Self then FSheet := 1;
  FQueued := True;
  FDue := GetTickCount64 + 120;
  if FWorker <> nil then FWorker.Terminate;
end;

procedure TPrintForm.Navigate(Sender: TObject);
begin
  if Sender = FPrevious then Dec(FSheet) else Inc(FSheet);
  FSheet := EnsureRange(FSheet, 1, Max(1, FSheets));
  Changed(Self);
end;

function TPrintForm.ReadOptions(out Config: TPrintConfig; out Paper: TPageSize): Boolean;
var
  Grid: TStringArray;
  Input, Orientation: string;
  Plan: TIntArray;
  P, PageIndex: Integer;
begin
  Result := False;
  try
    Input := Trim(FPageRange.Text);
    if SameText(Input, 'current') then Config := DefaultPrint(TIntArray.Create(FCurrentPage))
    else Config := DefaultPrint(ParsePages(Input, FSession.Doc.PageCount));
    Config.Scale := TPrintScale(FScale.ItemIndex);
    if (Config.Scale = psCustom) and not TryStrToFloat(FScaleValue.Text, Config.CustomPercent) then
      raise EPdf.Create('Enter a numeric scale percentage');
    Config.Mode := TPrintMode(FMode.ItemIndex);
    if Config.Mode = pmMultiple then
    begin
      Input := LowerCase(FGrid.Text);
      Grid := Input.Split(['x']);
      if Length(Grid) <> 2 then raise EPdf.Create('Set the print grid as columns x rows');
      Config.Columns := RequireInt(Trim(Grid[0]), 'Columns', 1, 99);
      Config.Rows := RequireInt(Trim(Grid[1]), 'Rows', 1, 99);
    end;
    if not TryStrToFloat(FMargin.Text, Config.Margin) then raise EPdf.Create('Enter margins in points');
    Config.DPI := RequireInt(FDpi.Text, 'Image resolution', 72, 600);
    Config.Copies := RequireInt(FCopies.Text, 'Copies', 1, 999);
    Config.BookletSide := TBookletSide(FSide.ItemIndex);
    Config.RightBinding := FRightBinding.Checked;
    Config.Marks := FMarks.Checked;
    Config.Gray := FGray.Checked;
    Config.Reverse := FReverse.Checked;
    Config.Collate := FCollate.Checked;
    Config.Borders := FBorders.Checked;
    Config.OddOnly := FParity.ItemIndex = 1;
    Config.EvenOnly := FParity.ItemIndex = 2;
    Config.Area := FSelection;
    Config.HasArea := HasArea(FSelection);
    Plan := PrintPlan(Config);
    Orientation := LowerCase(FOrientation.Text);
    if (Orientation = 'auto') and (Config.Mode in [pmTwoUp, pmBooklet]) then Orientation := 'landscape';
    P := Config.Pages[0];
    for PageIndex in Plan do if PageIndex > 0 then
    begin
      P := PageIndex;
      Break;
    end;
    Input := Trim(FPaper.Text);
    if SameText(Input, 'Match page') then Input := 'page';
    Paper := PrintPaper(FSession.Doc, P, Input, Orientation);
    PrintSheet(FSession.Doc, Config, Plan, 1, Paper);
    Result := True;
  except
    on E: EPdf do FStatus.Caption := E.Message;
  end;
end;

procedure TPrintForm.CheckPreview(Sender: TObject);
var
  Paper: TPageSize;
  Config: TPrintConfig;
begin
  if (FWorker <> nil) and FWorker.Finished then
  begin
    if not FQueued then
    begin
      if FWorker.Error = '' then
      begin
        FSheets := FWorker.Sheets;
        FSheet := EnsureRange(FSheet, 1, FSheets);
        FPreview.UpdateImage(FWorker.Pixels);
        FStatus.Caption := '';
        FSheetNumber.Caption := Format('Sheet %d of %d', [FSheet, FSheets]);
        FPrevious.Enabled := FSheet > 1;
        FNext.Enabled := FSheet < FSheets;
      end
      else FStatus.Caption := FWorker.Error;
    end;
    FreeAndNil(FWorker);
  end;
  if FQueued and (FWorker = nil) and (GetTickCount64 >= FDue) then
  begin
    FQueued := False;
    if not ReadOptions(Config, Paper) then
    begin
      FPreview.UpdateImage(Default(TPixels));
      FSheetNumber.Caption := '';
      Exit;
    end;
    FStatus.Caption := 'Rendering preview…';
    FWorker := TPreviewTask.Create(FSession, Config, Paper, FSheet);
  end;
end;

procedure TPrintForm.Confirm(Sender: TObject);
var
  Paper: TPageSize;
begin
  if not ReadOptions(FConfig, Paper) then Exit;
  FAsImage := FImagePdf.Checked or not FImagePdf.Enabled;
  if (Sender = FSave) and FAsImage and (FConfig.DPI > 150) and not (pcPrintHigh in FSession.Doc.Access.Allowed) then
  begin
    FStatus.Caption := 'The PDF allows printing at up to 150 DPI';
    FDpi.SetFocus;
    Exit;
  end;
  FPaperName := Trim(FPaper.Text);
  if SameText(FPaperName, 'Match page') then FPaperName := 'page';
  FOrientationName := LowerCase(FOrientation.Text);
  if Sender = FSave then FDestination := pdPdf else FDestination := pdPrinter;
  ModalResult := mrOk;
end;

procedure TPrintForm.Cancel(Sender: TObject);
begin
  ModalResult := mrCancel;
end;

procedure TPrintForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    Key := 0;
    ModalResult := mrCancel;
  end
  else inherited KeyDown(Key, Shift);
end;

function ConfigurePrint(Owner: TForm; Session: TPdfSession; CurrentPage: Integer;
  const Selected: TIntArray; Settings: TJSONObject; const Theme: TChromeTheme;
  const Selection: TPdfRect;
  out Config: TPrintConfig; out Paper, Orientation: string; out AsImage: Boolean): TPrintDestination;
var
  Dialog: TPrintForm;
begin
  Result := pdCancel;
  Dialog := TPrintForm.CreatePrint(Owner, Session, CurrentPage, Selected, Settings, Theme, Selection);
  try
    if Dialog.ShowModal = mrOk then
    begin
      Result := Dialog.FDestination;
      Config := Dialog.FConfig;
      Paper := Dialog.FPaperName;
      Orientation := Dialog.FOrientationName;
      AsImage := Dialog.FAsImage;
      Settings.Strings['print_scale'] := ScaleNames[Config.Scale];
      Settings.Strings['print_percent'] := FloatToStr(Config.CustomPercent);
      Settings.Strings['print_margin'] := FloatToStr(Config.Margin);
      Settings.Strings['print_dpi'] := IntToStr(Config.DPI);
      Settings.Booleans['print_gray'] := Config.Gray;
      Settings.Booleans['print_collate'] := Config.Collate;
      Settings.Booleans['print_marks'] := Config.Marks;
      Settings.Booleans['print_image'] := Dialog.FImagePdf.Checked;
    end;
    Settings.Strings['print_paper'] := Dialog.FPaper.Text;
  finally
    Dialog.Free;
  end;
end;

end.
