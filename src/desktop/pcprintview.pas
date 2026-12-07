unit pcprintview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Windows, Forms, fpjson, pcbase, pcsession, pcprinting, pcchrome;

type
  TPrintDestination = (pdCancel, pdPdf, pdPrinter);

function ConfigurePrint(Owner: TForm; Session: TPdfSession; CurrentPage: Integer;
  const Selected: TIntArray; Settings: TJSONObject; const Theme: TChromeTheme;
  const Selection: TPdfRect;
  out Config: TPrintConfig; out Paper, Orientation: string; out AsImage: Boolean;
  out Device: HDC): TPrintDestination;
function PrintArguments(const Config: TPrintConfig; const Paper, Orientation: string;
  AsImage: Boolean): TJSONObject;

implementation

uses Classes, SysUtils, Math, Types, Controls, StdCtrls, ExtCtrls, Graphics,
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

  TPrintCheckBox = class(TCheckBox)
  private
    FLabel: TLabel;
    FTheme: TChromeTheme;
  protected
    procedure VisibleChanged; override;
    procedure EnabledChanged; override;
    procedure DoEnter; override;
    procedure DoExit; override;
  end;

  TPrintForm = class(TThemedForm)
  private
    FSession: TPdfSession;
    FCurrentPage, FSheet, FSheets: Integer;
    FSelection: TPdfRect;
    FSelectedPages: string;
    FPrinter, FPaper, FOrientation, FScale, FMode, FSide, FParity, FTwoSided: TDarkComboBox;
    FHandlingTabs: TDarkSegmentTabs;
    FPageRange, FScaleValue, FGrid, FCopies, FMargin, FDpi: TDarkEdit;
    FRightBinding, FGray, FMarks, FReverse, FBorders, FCollate, FImagePdf: TDarkCheckBox;
    FStatus, FSheetNumber, FGridLabel, FSideLabel, FScaleLabel: TLabel;
    FOptions, FAdvanced: TPanel;
    FPreview: TSheetPreview;
    FTimers: TTimer;
    FWorker: TPreviewTask;
    FPrevious, FNext, FAllPages, FCurrent, FSelected, FAdvancedButton, FDriverButton: TDarkPillButton;
    FSave, FPrint: TDarkPillButton;
    FQueued, FUpdating, FAsImage: Boolean;
    FDue: QWord;
    FConfig: TPrintConfig;
    FDevice: HDC;
    FPaperName, FOrientationName: string;
    FDestination: TPrintDestination;
    procedure Changed(Sender: TObject);
    procedure Navigate(Sender: TObject);
    procedure CheckPreview(Sender: TObject);
    procedure Confirm(Sender: TObject);
    procedure Cancel(Sender: TObject);
    procedure ChoosePages(Sender: TObject);
    procedure ToggleAdvanced(Sender: TObject);
    function ReadOptions(out Config: TPrintConfig; out Paper: TPageSize): Boolean;
    procedure HandlingTabChanged(Sender: TObject);
  protected
    procedure DoShow; override;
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

procedure TPrintCheckBox.EnabledChanged;
begin
  inherited EnabledChanged;
  if FLabel = nil then Exit;
  if Enabled then FLabel.Font.Color := FTheme.Text
  else FLabel.Font.Color := FTheme.Disabled;
end;

procedure TPrintCheckBox.VisibleChanged;
begin
  inherited VisibleChanged;
  if FLabel <> nil then FLabel.Visible := Visible;
end;

procedure TPrintCheckBox.DoEnter;
begin
  inherited DoEnter;
  if FLabel <> nil then FLabel.Font.Style := [fsUnderline];
end;

procedure TPrintCheckBox.DoExit;
begin
  inherited DoExit;
  if FLabel <> nil then FLabel.Font.Style := [];
end;

procedure TSheetPreview.Paint;
var
  Bitmap: Windows.TBitmapInfo;
  Bounds: TRect;
  Factor: Double;
  Inset: Integer;
begin
  Canvas.Brush.Color := FTheme.Workspace;
  Canvas.FillRect(ClientRect);
  Inset := Scale96ToForm(16);
  if (FPixels.Width <= 0) or (FPixels.Height <= 0) or (Width <= 2 * Inset) or (Height <= 2 * Inset) then Exit;
  Factor := Math.Min((Width - 2 * Inset) / FPixels.Width, (Height - 2 * Inset) / FPixels.Height);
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
  PreviewPanel, Footer, FooterButtons, Navigation: TPanel;
  OptionScroll: TDarkScrollContainer;
  Heading: TLabel;
  P: Integer;
  PageText, PrinterName: string;
  Printers: TStringArray;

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

  function Input(Parent: TWinControl; const Title, Value: string; X, Y, Width: Integer;
    ALabel: TLabel = nil): TDarkEdit;
  begin
    Result := TDarkEdit.Create(Self);
    Result.Parent := Parent;
    Result.SetBounds(X, Y + 20, Width, 30);
    Result.Text := Value;
    Result.UseTheme(Theme);
    Result.TextHint := Title;
    if ALabel = nil then ALabel := LabelAt(Parent, Title, X, Y);
    Result.OnChange := @Changed;
  end;

  function Picker(Parent: TWinControl; const Title, Value: string; const Values: array of string;
    X, Y, Width: Integer; AllowText: Boolean = False; ALabel: TLabel = nil): TDarkComboBox;
  var Item: string;
  begin
    Result := TDarkComboBox.Create(Self);
    Result.Parent := Parent;
    Result.SetBounds(X, Y + 20, Width, 30);
    for Item in Values do Result.Items.Add(Item);
    Result.Text := Value;
    Result.UseTheme(Theme);
    if ALabel = nil then ALabel := LabelAt(Parent, Title, X, Y);
    Result.OnChange := @Changed;
  end;

  function Check(Parent: TWinControl; const Title: string; Checked: Boolean; X, Y, Width: Integer): TDarkCheckBox;
  begin
    Result := TDarkCheckBox.Create(Self);
    Result.Parent := Parent;
    Result.SetBounds(X, Y, Width, 28);
    Result.Caption := Title;
    Result.Checked := Checked;
    Result.UseTheme(Theme);
    Result.OnChange := @Changed;
  end;

  function Button(Parent: TWinControl; const Title: string; X, Y, Width: Integer;
    Click: TNotifyEvent): TDarkPillButton;
  begin
    Result := TDarkPillButton.Create(Self);
    Result.Parent := Parent;
    Result.SetBounds(X, Y, Width, 34);
    Result.Caption := Title;
    Result.UseTheme(Theme);
    Result.OnClick := Click;
  end;

  function FooterButton(const Title: string; X, Width: Integer; Click: TNotifyEvent): TDarkPillButton;
  begin
    Result := TDarkPillButton.Create(Self);
    Result.Parent := FooterButtons;
    Result.SetBounds(X, 10, Width, 34);
    Result.Caption := Title;
    Result.UseTheme(Theme);
    Result.OnClick := Click;
  end;

begin
  inherited CreateNew(AOwner);
  DesignTimePPI := 96;
  Scaled := True;
  FUpdating := True;
  FSession := Session;
  FCurrentPage := CurrentPage;
  FSelection := Selection;
  FSheet := 1;
  Caption := 'Print';
  Color := Theme.Workspace;
  SetTitleTheme(Self, GetRValue(ColorToRGB(Theme.Surface)) < 128);
  Font.Name := AOwner.Font.Name;
  Font.Size := AOwner.Font.Size;
  Font.Color := Theme.Text;
  BorderStyle := bsSizeable;
  Position := poOwnerFormCenter;
  KeyPreview := True;
  ClientWidth := 1114;
  ClientHeight := 756;
  Constraints.MinWidth := 700;
  Constraints.MinHeight := 440;
  Footer := Panel(Self, alBottom, 0, 51);
  FooterButtons := Panel(Footer, alRight, 397, 51);
  FStatus := LabelAt(Footer, '', 16, 11);
  FStatus.AccessibleName := 'Print preview status';
  FStatus.AutoSize := False;
  FStatus.WordWrap := True;
  FStatus.Width := ClientWidth - FooterButtons.Width - 32;
  FStatus.Height := 37;
  FStatus.Anchors := [akLeft, akTop, akRight];
  FooterButton('Cancel', 10, 77, @Cancel);
  FPrint := FooterButton('Print', 98, 110, @Confirm);
  FSave := FooterButton('Save as PDF…', 216, 138, @Confirm);
  OptionScroll := TDarkScrollContainer.Create(Self);
  OptionScroll.Parent := Self;
  OptionScroll.Align := alLeft;
  OptionScroll.Width := 346;
  OptionScroll.BorderStyle := bsNone;
  OptionScroll.AutoScroll := True;
  OptionScroll.HorzScrollBar.Visible := False;
  OptionScroll.UseTheme(Theme);
  OptionScroll.Color := Theme.Surface;
  FOptions := Panel(OptionScroll, alNone, 325, 770);
  Heading := LabelAt(FOptions, 'Printer', 16, 13);
  Heading.Font.Style := [fsBold];
  Printers := AvailablePrinters;
  SetLength(Printers, Length(Printers) + 1);
  for P := High(Printers) downto 1 do Printers[P] := Printers[P - 1];
  Printers[0] := 'Save as PDF';
  PrinterName := Settings.Get('print_printer', 'Save as PDF');
  FPrinter := Picker(FOptions, 'Printer', PrinterName, Printers, 16, 37, 293, True);
  FDriverButton := Button(FOptions, 'Properties…', 16, 78, 126, @Confirm);
  FTwoSided := Picker(FOptions, 'Two-sided', 'Printer default',
    ['Printer default', 'Off', 'Long edge', 'Short edge'], 170, 78, 139);
  FCopies := Input(FOptions, 'Copies', '1', 16, 115, 140);
  Heading := LabelAt(FOptions, 'Paper', 16, 155);
  Heading.Font.Style := [fsBold];
  PageText := Settings.Get('print_paper', 'Letter');
  if SameText(PageText, 'page') then PageText := 'Match page';
  FPaper := Picker(FOptions, 'Paper size', PageText,
    ['Letter', 'Legal', 'Tabloid', 'A0', 'A1', 'A2', 'A3', 'A4', 'A5', 'A6', 'Match page'], 16, 179, 140, True);
  FOrientation := Picker(FOptions, 'Orientation', 'Auto', ['Auto', 'Portrait', 'Landscape'], 170, 179, 139);
  Heading := LabelAt(FOptions, 'Pages to Print', 16, 262);
  Heading.Font.Style := [fsBold];
  for P in Selected do
  begin
    if FSelectedPages <> '' then FSelectedPages := FSelectedPages + ',';
    FSelectedPages := FSelectedPages + IntToStr(P);
  end;
  FAllPages := Button(FOptions, 'All', 16, 286, 58, @ChoosePages);
  FAllPages.AccessibleDescription := 'Print every page';
  FCurrent := Button(FOptions, 'Current page', 82, 286, 110, @ChoosePages);
  FSelected := Button(FOptions, 'Selected', 200, 286, 109, @ChoosePages);
  FSelected.AccessibleName := 'Selected pages';
  FSelected.Visible := FSelectedPages <> '';
  PageText := FSelectedPages;
  if PageText = '' then PageText := 'all';
  FPageRange := Input(FOptions, 'Pages', PageText, 16, 324, 293);
  FPageRange.AccessibleDescription := 'Enter all, current, or a range such as 1, 3-5.';
  Heading := LabelAt(FOptions, 'Page Sizing and Handling', 16, 388);
  Heading.Font.Style := [fsBold];
  FHandlingTabs := TDarkSegmentTabs.Create(Self);
  FHandlingTabs.Parent := FOptions;
  FHandlingTabs.SetBounds(16, 412, 293, 34);
  FHandlingTabs.Items.AddStrings(['Size', 'Poster', 'Multiple', 'Booklet', 'Label']);
  FHandlingTabs.ItemIndex := 0;
  FHandlingTabs.UseTheme(Theme);
  FHandlingTabs.OnChange := @HandlingTabChanged;
  FMode := Picker(FOptions, 'Layout', 'Single page',
    ['Single page', 'Two per sheet', 'Four per sheet', 'Booklet', 'Multiple pages'], 16, 412, 140);
  FMode.Visible := False;
  FScale := Picker(FOptions, 'Page sizing', 'Fit', ['Fit', 'Actual size', 'Shrink oversized', 'Custom scale'], 170, 412, 139);
  FScale.ItemIndex := Ord(PrintScale(Settings.Get('print_scale', 'fit')));
  FGridLabel := LabelAt(FOptions, 'Columns × rows', 16, 304);
  FGrid := Input(FOptions, 'Columns × rows', '2x2', 16, 464, 140, FGridLabel);
  FSideLabel := LabelAt(FOptions, 'Booklet sides', 16, 304);
  FSide := Picker(FOptions, 'Booklet sides', 'Both sides',
    ['Both sides', 'Front only', 'Back only'], 16, 464, 140, False, FSideLabel);
  FScaleLabel := LabelAt(FOptions, 'Scale (%)', 170, 304);
  FScaleValue := Input(FOptions, 'Scale (%)', Settings.Get('print_percent', '100'), 170, 464, 139, FScaleLabel);
  FRightBinding := Check(FOptions, 'Right binding', False, 170, 490, 139);
  FMarks := Check(FOptions, 'Include comments and forms', Settings.Get('print_marks', True), 16, 524, 293);
  FAdvancedButton := Button(FOptions, 'More options', 16, 557, 293, @ToggleAdvanced);
  FAdvanced := Panel(FOptions, alNone, 325, 168);
  FAdvanced.Top := 601;
  FAdvanced.Visible := False;
  FParity := Picker(FAdvanced, 'Page filter', 'All pages', ['All pages', 'Odd pages', 'Even pages'], 16, 8, 140);
  FMargin := Input(FAdvanced, 'Margins (points)', Settings.Get('print_margin', '0'), 16, 56, 140);
  FDpi := Input(FAdvanced, 'Resolution (DPI)', Settings.Get('print_dpi', '300'), 170, 56, 139);
  if not (pcPrintHigh in FSession.Doc.Access.Allowed) and (StrToIntDef(FDpi.Text, 300) > 150) then FDpi.Text := '150';
  FReverse := Check(FAdvanced, 'Reverse pages', False, 16, 106, 140);
  FCollate := Check(FAdvanced, 'Collate', Settings.Get('print_collate', True), 170, 106, 139);
  FBorders := Check(FAdvanced, 'Page borders', False, 16, 129, 140);
  FGray := Check(FAdvanced, 'Grayscale', Settings.Get('print_gray', False), 170, 129, 139);
  FImagePdf := Check(FAdvanced, 'Save as image PDF', Settings.Get('print_image', False), 16, 151, 293);
  if HasArea(FSelection) then
  begin
    FPageRange.Text := IntToStr(CurrentPage);
    FPageRange.Editor.ReadOnly := True;
    FAllPages.Visible := False;
    FCurrent.Visible := False;
    FSelected.Visible := False;
    FMode.Enabled := False;
    FParity.Enabled := False;
    FImagePdf.Checked := True;
    LabelAt(FOptions, 'Only the selected area will print.', 16, 137);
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
  if FDevice <> 0 then DeleteDC(FDevice);
  inherited Destroy;
end;

procedure TPrintForm.HandlingTabChanged(Sender: TObject);
begin
  if FHandlingTabs = nil then Exit;
  FMode.ItemIndex := FHandlingTabs.ItemIndex;
  Changed(Sender);
end;

procedure TPrintForm.Changed(Sender: TObject);
var
  PageRange: string;
begin
  if FUpdating then Exit;
  FGrid.Visible := FMode.ItemIndex = Ord(pmMultiple);
  FGridLabel.Visible := FGrid.Visible;
  FSide.Visible := FMode.ItemIndex = Ord(pmBooklet);
  FSideLabel.Visible := FSide.Visible;
  FRightBinding.Visible := FSide.Visible;
  FScaleValue.Visible := (FScale.ItemIndex = Ord(psCustom)) and not FSide.Visible;
  FScaleLabel.Visible := FScaleValue.Visible;
  PageRange := Trim(FPageRange.Text);
  FAllPages.Selected := SameText(PageRange, 'all');
  FCurrent.Selected := SameText(PageRange, 'current');
  FSelected.Selected := (FSelectedPages <> '') and (PageRange = FSelectedPages);
  FImagePdf.Enabled := not HasArea(FSelection) and not FGray.Checked and ([pcCopy, pcPrintHigh] <= FSession.Doc.Access.Allowed);
  FSave.Enabled := False;
  FPrint.Enabled := False;
  FPrevious.Enabled := False;
  FNext.Enabled := False;
  if Sender <> Self then
  begin
    FSheet := 1;
    FPreview.UpdateImage(Default(TPixels));
    FSheetNumber.Caption := '';
  end;
  FQueued := True;
  FDue := GetTickCount64 + 120;
  if FWorker <> nil then FWorker.Terminate;
end;

procedure TPrintForm.ChoosePages(Sender: TObject);
begin
  if Sender = FAllPages then FPageRange.Text := 'all'
  else if Sender = FCurrent then FPageRange.Text := 'current'
  else FPageRange.Text := FSelectedPages;
end;

procedure TPrintForm.ToggleAdvanced(Sender: TObject);
begin
  FAdvanced.Visible := not FAdvanced.Visible;
  if FAdvanced.Visible then
  begin
    FOptions.Height := Scale96ToForm(608);
    FAdvancedButton.Caption := 'Fewer options';
  end
  else
  begin
    FOptions.Height := Scale96ToForm(437);
    FAdvancedButton.Caption := 'More options';
  end;
  FAdvancedButton.AccessibleName := FAdvancedButton.Caption;
end;

procedure TPrintForm.DoShow;
var
  Work: TRect;
  MaxWidth, MaxHeight: Integer;
begin
  inherited DoShow;
  Work := Monitor.WorkareaRect;
  MaxWidth := Work.Width - Scale96ToForm(24);
  MaxHeight := Work.Height - Scale96ToForm(24);
  if (MaxWidth > 0) and (Width > MaxWidth) then Width := Max(Constraints.MinWidth, MaxWidth);
  if (MaxHeight > 0) and (Height > MaxHeight) then Height := Max(Constraints.MinHeight, MaxHeight);
  if (Width <= Work.Width) and (Height <= Work.Height) then
    SetBounds(EnsureRange(Left, Work.Left, Work.Right - Width),
      EnsureRange(Top, Work.Top, Work.Bottom - Height), Width, Height);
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
        FSave.Enabled := True;
        FPrint.Enabled := True;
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
  Copies: Integer;
  Collate: Boolean;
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
  if Sender = FSave then FDestination := pdPdf
  else
  begin
    try
      if not PickPrintDevice(Handle, FDevice, Copies, Collate) then Exit;
    except
      on E: EPdf do
      begin
        FStatus.Caption := E.Message;
        Exit;
      end;
    end;
    if Copies > 1 then
    begin
      FConfig.Copies := Copies;
      FConfig.Collate := Collate;
    end;
    FDestination := pdPrinter;
  end;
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
  out Config: TPrintConfig; out Paper, Orientation: string; out AsImage: Boolean;
  out Device: HDC): TPrintDestination;
var
  Dialog: TPrintForm;
begin
  Result := pdCancel;
  Device := 0;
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
    if Result <> pdCancel then
    begin
      Settings.Strings['print_paper'] := Dialog.FPaper.Text;
      Device := Dialog.FDevice;
      Dialog.FDevice := 0;
    end;
  finally
    Dialog.Free;
  end;
end;

end.
