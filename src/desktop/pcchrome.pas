unit pcchrome;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, Windows, Graphics, Controls, ExtCtrls, Forms, StdCtrls, ComCtrls, LCLType, LMessages;

type
  TChromeTheme = record
    TabBand, Surface, Workspace, Hover, Selected, Border, Text, Muted, Accent,
      Primary, PrimaryText, Disabled: TColor;
  end;
  TChromeButtonStyle = (cbPlain, cbMode, cbOutline, cbPrimary, cbCard, cbTile, cbPill);
  TChromeFrame = class(TPanel)
  private
    FEdge, FOutside: TColor;
  protected
    procedure Paint; override;
  public
    procedure UseFrame(Outside, Edge: TColor);
  end;

  TDarkScrollContainer = class;

  TDarkOverlayScrollbar = class(TCustomControl)
  private
    FContainer: TDarkScrollContainer;
    FHover, FDragging: Boolean;
    FDragStart, FStartPosition: Integer;
    procedure UpdateMetrics;
  protected
    procedure CreateWnd; override;
    procedure Paint; override;
    procedure MouseEnter; override;
    procedure MouseLeave; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure UseTheme(const Theme: TChromeTheme);
    procedure RefreshMetrics;
  end;

  TDarkScrollContainer = class(TScrollBox)
  private
    FOverlay: TDarkOverlayScrollbar;
    FContent: TPanel;
    FTimer: TTimer;
    FTheme: TChromeTheme;
    FTarget, FCurrent: Double;
    FWheelRemainder: Integer;
    FAnimating, FAdopting: Boolean;
    procedure Tick(Sender: TObject);
    function MaxScroll: Integer;
    procedure SetScroll(Value: Integer);
  protected
    procedure CreateWnd; override;
    procedure Resize; override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure UseTheme(const Theme: TChromeTheme);
    procedure ScrollBySmooth(Delta: Integer);
    procedure ScrollWheel(WheelDelta: Integer);
    procedure StopScroll;
    procedure RefreshScrollbar;
    procedure ScrollInView(Control: TControl); reintroduce;
    property Content: TPanel read FContent;
    property ScrollPosition: Double read FCurrent;
    property Overflow: Integer read MaxScroll;
  end;

  TChromeButton = class(TCustomControl)
  private
    FTheme: TChromeTheme;
    FGlyph: Word;
    FShortcut, FDetail: string;
    FGlyphTone: TColor;
    FStyle: TChromeButtonStyle;
    FSelected, FHover, FPressed, FIconOnly: Boolean;
    procedure SetSelected(Value: Boolean);
  protected
    procedure CreateWnd; override;
    procedure Paint; override;
    procedure MouseEnter; override;
    procedure MouseLeave; override;
    procedure CancelPress;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure EnabledChanged; override;
    procedure TextChanged; override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure UseTheme(const Theme: TChromeTheme);
    procedure Press;
    property Glyph: Word read FGlyph write FGlyph;
    property IconOnly: Boolean read FIconOnly write FIconOnly;
    property Style: TChromeButtonStyle read FStyle write FStyle;
    property ShortcutText: string read FShortcut write FShortcut;
    property Detail: string read FDetail write FDetail;
    property GlyphTone: TColor read FGlyphTone write FGlyphTone;
    property Selected: Boolean read FSelected write SetSelected;
  published
    property Action;
    property Caption;
    property OnClick;
    property OnDragOver;
    property OnDragDrop;
  end;

{$I pcchrome_controls.inc}

  TTabIndexEvent = procedure(Sender: TObject; Index: Integer) of object;
  TDocumentStrip = class(TCustomControl)
  private
    FTabs: TStringList;
    FTheme: TChromeTheme;
    FActive, FHover, FScroll: Integer;
    FOnChange, FOnOpen: TNotifyEvent;
    FOnClose: TTabIndexEvent;
    FOpenButton: TChromeButton;
    procedure OpenClick(Sender: TObject);
    procedure PlaceOpenButton;
    procedure WMHitTest(var Msg: TLMessage); message LM_NCHITTEST;
    function TabWidth(Index: Integer): Integer;
    function TabRect(Index: Integer): TRect;
    function CloseRect(Index: Integer): TRect;
    function OpenRect: TRect;
    function TotalWidth: Integer;
    procedure ScrollTo(Value: Integer);
    procedure SetTabIndex(Value: Integer);
    procedure TabsChanged(Sender: TObject);
  protected
    procedure CreateWnd; override;
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure UseTheme(const Theme: TChromeTheme);
    function IndexOfTabAt(X, Y: Integer): Integer;
    property Tabs: TStringList read FTabs;
    property TabIndex: Integer read FActive write SetTabIndex;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
    property OnOpen: TNotifyEvent read FOnOpen write FOnOpen;
    property OnClose: TTabIndexEvent read FOnClose write FOnClose;
  published
    property OnMouseUp;
  end;

const
  IconHome = 1;
  IconOpen = 2;
  IconDocument = 3;
  IconSave = 4;
  IconPrint = 5;
  IconInfo = 6;
  IconSearch = 7;
  IconPanel = 8;
  IconAdd = 9;
  IconClose = 10;
  IconChevronUp = 11;
  IconChevronDown = 12;
  IconZoomIn = 13;
  IconZoomOut = 14;
  IconFit = 15;
  IconRotate = 16;
  IconFull = 17;
  IconPages = 18;
  IconBookmark = 19;
  IconComment = 20;
  IconField = 21;
  IconLayer = 22;
  IconAttachment = 23;
  IconMoon = 24;
  IconSun = 25;
  IconGrid = 26;
  IconScan = 27;
  IconEdit = 28;
  IconPen = 29;
  IconLock = 30;
  IconCertificate = 31;
  IconExport = 32;
  IconCursor = 33;
  IconHand = 34;
  IconHighlight = 35;
  IconLink = 36;
  IconCreate = 37;
  IconCompress = 38;
  IconCompare = 39;
  IconAccessibility = 40;
  IconSignature = 41;
  IconStamp = 42;
  IconSettings = 43;
  IconLayout = 44;

function WorkbenchTheme(Dark: Boolean): TChromeTheme;
procedure DrawChromeText(Canvas: TCanvas; const Bounds: TRect; const Value: string;
  Color: TColor; Alignment: TAlignment = taLeftJustify);
procedure DrawChromeParagraph(Canvas: TCanvas; const Bounds: TRect; const Value: string; Color: TColor);
procedure DrawChromeIcon(Canvas: TCanvas; const Bounds: TRect; Glyph: Word; Color: TColor;
  Size: Integer = 16);
procedure ChromeCard(Canvas: TCanvas; const Bounds: TRect; Fill, Edge: TColor; Radius: Integer = 8);
procedure SetNativeTheme(Control: TWinControl; Dark: Boolean);
function SafeScale(Control: TControl; Value: Integer): Integer;
function AccessibilityReady(Control: TControl): Boolean;
procedure ApplyChromeControls(Control: TWinControl; const Theme: TChromeTheme; Dark: Boolean);
procedure SetTitleTheme(Control: TWinControl; Dark: Boolean);

implementation

uses Math, LCLIntf, pcicons;

{$I pcchrome_controls_impl.inc}

function WorkbenchTheme(Dark: Boolean): TChromeTheme;
begin
  if Dark then
  begin
    Result.TabBand := RGBToColor(27, 27, 30);
    Result.Surface := RGBToColor(38, 38, 42);
    Result.Workspace := RGBToColor(25, 25, 28);
    Result.Hover := RGBToColor(49, 49, 56);
    Result.Selected := RGBToColor(42, 57, 83);
    Result.Border := RGBToColor(62, 62, 70);
    Result.Text := RGBToColor(244, 244, 247);
    Result.Muted := RGBToColor(174, 174, 185);
    Result.Accent := RGBToColor(133, 178, 255);
    Result.Primary := RGBToColor(139, 180, 255);
    Result.PrimaryText := RGBToColor(20, 34, 56);
    Result.Disabled := RGBToColor(125, 125, 136);
  end
  else
  begin
    Result.TabBand := RGBToColor(233, 233, 235);
    Result.Surface := clWhite;
    Result.Workspace := RGBToColor(241, 241, 243);
    Result.Hover := RGBToColor(237, 237, 242);
    Result.Selected := RGBToColor(224, 234, 255);
    Result.Border := RGBToColor(215, 215, 223);
    Result.Text := RGBToColor(32, 33, 41);
    Result.Muted := RGBToColor(89, 91, 106);
    Result.Accent := RGBToColor(27, 85, 192);
    Result.Primary := RGBToColor(26, 87, 199);
    Result.PrimaryText := clWhite;
    Result.Disabled := RGBToColor(118, 119, 133);
  end;
end;

procedure DrawChromeParagraph(Canvas: TCanvas; const Bounds: TRect; const Value: string; Color: TColor);
var
  Style: TTextStyle;
begin
  Style := Default(TTextStyle);
  Style.Layout := tlTop;
  Style.Wordbreak := True;
  Style.Clipping := True;
  Style.EndEllipsis := True;
  Canvas.Font.Color := Color;
  Canvas.TextRect(Bounds, Bounds.Left, Bounds.Top, Value, Style);
end;

procedure DrawChromeText(Canvas: TCanvas; const Bounds: TRect; const Value: string;
  Color: TColor; Alignment: TAlignment);
var
  Style: TTextStyle;
begin
  if (Value = '') or (Bounds.Right <= Bounds.Left) or (Bounds.Bottom <= Bounds.Top) then Exit;
  Style := Default(TTextStyle);
  Style.Alignment := Alignment;
  Style.Layout := tlCenter;
  Style.SingleLine := True;
  Style.EndEllipsis := True;
  Style.Clipping := True;
  Canvas.Font.Color := Color;
  Canvas.TextRect(Bounds, Bounds.Left, Bounds.Top, Value, Style);
end;

procedure DrawFallbackIcon(Canvas: TCanvas; const Bounds: TRect; Glyph: Word; Color: TColor);
var R: TRect; MidX, MidY, S: Integer;
begin
  R := Bounds; S := Max(2, Min(R.Width, R.Height) div 4);
  MidX := (R.Left + R.Right) div 2; MidY := (R.Top + R.Bottom) div 2;
  Canvas.Pen.Color := Color; Canvas.Pen.Width := Max(1, S div 3); Canvas.Brush.Style := bsClear;
  case Glyph mod 12 of
    0: begin Canvas.MoveTo(R.Left + S, R.Top + S); Canvas.LineTo(MidX, R.Bottom - S); Canvas.LineTo(R.Right - S, R.Top + S); Canvas.LineTo(R.Left + S, R.Top + S); end;
    1: begin Canvas.RoundRect(R.Left + S, R.Top + S, R.Right - S, R.Bottom - S, S, S); Canvas.MoveTo(MidX, R.Top); Canvas.LineTo(MidX, R.Top + S); end;
    2: begin Canvas.Ellipse(R.Left + S, R.Top + S, R.Right - S, R.Bottom - S); Canvas.MoveTo(R.Right - S, R.Bottom - S); Canvas.LineTo(R.Right, R.Bottom); end;
    3: begin Canvas.MoveTo(MidX, R.Top + S); Canvas.LineTo(MidX, R.Bottom - S); Canvas.MoveTo(R.Left + S, MidY); Canvas.LineTo(R.Right - S, MidY); end;
    4: begin Canvas.MoveTo(R.Left + S, MidY); Canvas.LineTo(R.Right - S, MidY); Canvas.MoveTo(R.Right - 2*S, R.Top + S); Canvas.LineTo(R.Right - S, MidY); Canvas.LineTo(R.Right - 2*S, R.Bottom - S); end;
    5: begin Canvas.Rectangle(R.Left + S, R.Top + S, R.Right - S, R.Bottom - S); Canvas.MoveTo(R.Left, R.Top); Canvas.LineTo(R.Left + S, R.Top + S); end;
    6: begin Canvas.Ellipse(R.Left + S, R.Top + S, R.Right - S, R.Bottom - S); Canvas.MoveTo(R.Left, MidY); Canvas.LineTo(R.Right, MidY); end;
    7: begin Canvas.MoveTo(R.Left + S, R.Bottom - S); Canvas.LineTo(R.Right - S, R.Top + S); Canvas.MoveTo(R.Left + S, R.Top + S); Canvas.LineTo(R.Right - S, R.Bottom - S); end;
    8: begin Canvas.MoveTo(R.Left + S, R.Bottom - S); Canvas.LineTo(MidX, R.Top + S); Canvas.LineTo(R.Right - S, R.Bottom - S); end;
    9: begin Canvas.RoundRect(R.Left + S, R.Top + S, R.Right - S, R.Bottom - S, S, S); Canvas.LineTo(R.Left + S, R.Top + S); end;
    10: begin Canvas.MoveTo(R.Left + S, MidY); Canvas.LineTo(R.Right - S, MidY); Canvas.MoveTo(MidX, R.Top + S); Canvas.LineTo(MidX, R.Bottom - S); Canvas.Ellipse(MidX-S div 2, MidY-S div 2, MidX+S div 2, MidY+S div 2); end;
    else begin Canvas.Ellipse(R.Left + S, R.Top + S, R.Right - S, R.Bottom - S); Canvas.MoveTo(R.Left + S, R.Top + S); Canvas.LineTo(R.Right - S, R.Bottom - S); end;
  end;
  Canvas.Pen.Width := 1; Canvas.Brush.Style := bsSolid;
end;

procedure DrawChromeIcon(Canvas: TCanvas; const Bounds: TRect; Glyph: Word; Color: TColor;
  Size: Integer);
begin
  if Glyph = 0 then Exit;
  if DrawAtlasIcon(Canvas.Handle, Bounds, Glyph, Size, Color) then Exit;
  DrawFallbackIcon(Canvas, Bounds, Glyph, Color);
end;

procedure ChromeCard(Canvas: TCanvas; const Bounds: TRect; Fill, Edge: TColor; Radius: Integer);
begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := Fill;
  Canvas.Pen.Color := Edge;
  Canvas.RoundRect(Bounds.Left, Bounds.Top, Bounds.Right, Bounds.Bottom, Radius, Radius);
end;

constructor TDarkOverlayScrollbar.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FContainer := TDarkScrollContainer(AOwner);
  ControlStyle := ControlStyle - [csOpaque];
  Width := SafeScale(Self, 6);
  TabStop := False;
  Cursor := crSizeNS;
end;

procedure TDarkOverlayScrollbar.UseTheme(const Theme: TChromeTheme);
begin
  if FContainer <> nil then FContainer.FTheme := Theme;
  Invalidate;
end;

procedure TDarkOverlayScrollbar.UpdateMetrics;
begin
  if FContainer = nil then Exit;
  SetBounds(Max(0, FContainer.ClientWidth - SafeScale(FContainer, 6)), 0,
    SafeScale(FContainer, 6), FContainer.ClientHeight);
  BringToFront;
  Invalidate;
end;

procedure TDarkOverlayScrollbar.RefreshMetrics;
begin
  UpdateMetrics;
end;

procedure TDarkOverlayScrollbar.Paint;
var
  Range, Page, Travel, Thumb, ThumbTop: Integer;
  R: TRect;
begin
  if FContainer = nil then Exit;
  Range := FContainer.FContent.Height;
  Page := Max(1, FContainer.ClientHeight);
  if (Range <= Page) or not Visible then Exit;
  Thumb := Max(Scale96ToForm(24), MulDiv(Height, Page, Range));
  Thumb := Min(Height, Thumb);
  Travel := Max(1, Height - Thumb);
  ThumbTop := MulDiv(Round(FContainer.FCurrent), Travel, FContainer.MaxScroll);
  R := Types.Rect(0, ThumbTop, Width, ThumbTop + Thumb);
  if not FHover and not FDragging and not FContainer.FAnimating then Exit;
  ChromeCard(Canvas, R, FContainer.FTheme.Accent, FContainer.FTheme.Accent, Width);
end;

procedure TDarkOverlayScrollbar.MouseEnter;
begin
  inherited MouseEnter;
  FHover := True;
  Invalidate;
end;

procedure TDarkOverlayScrollbar.MouseLeave;
begin
  inherited MouseLeave;
  if not FDragging then FHover := False;
  Invalidate;
end;

procedure TDarkOverlayScrollbar.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Range, Page, Travel, Thumb, ThumbTop: Integer;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (Button <> mbLeft) or (FContainer = nil) then Exit;
  Range := FContainer.FContent.Height;
  Page := Max(1, FContainer.ClientHeight);
  if Range <= Page then Exit;
  Thumb := Max(Scale96ToForm(24), MulDiv(Height, Page, Range));
  Thumb := Min(Height, Thumb);
  Travel := Max(1, Height - Thumb);
  ThumbTop := MulDiv(Round(FContainer.FCurrent), Travel, FContainer.MaxScroll);
  if (Y >= ThumbTop) and (Y < ThumbTop + Thumb) then
  begin
    FDragging := True;
    FDragStart := Y;
    FStartPosition := Round(FContainer.FCurrent);
    MouseCapture := True;
    FContainer.StopScroll;
  end
  else if Y < ThumbTop then FContainer.ScrollBySmooth(-FContainer.ClientHeight)
  else FContainer.ScrollBySmooth(FContainer.ClientHeight);
  Invalidate;
end;

procedure TDarkOverlayScrollbar.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  Range, Page, Travel, Thumb, Value: Integer;
begin
  inherited MouseMove(Shift, X, Y);
  if not FDragging or (FContainer = nil) or not (ssLeft in Shift) then Exit;
  Range := FContainer.FContent.Height;
  Page := Max(1, FContainer.ClientHeight);
  Thumb := Max(Scale96ToForm(24), MulDiv(Height, Page, Range));
  Thumb := Min(Height, Thumb);
  Travel := Max(1, Height - Thumb);
  Value := FStartPosition + MulDiv(Y - FDragStart, FContainer.MaxScroll, Travel);
  FContainer.StopScroll;
  FContainer.SetScroll(Value);
end;

procedure TDarkOverlayScrollbar.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if Button <> mbLeft then Exit;
  FDragging := False;
  MouseCapture := False;
  FHover := PtInRect(ClientRect, Types.Point(X, Y));
  Invalidate;
end;

constructor TDarkScrollContainer.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  BorderStyle := bsNone;
  AutoScroll := False;
  HorzScrollBar.Visible := False;
  VertScrollBar.Visible := False;
  FTheme := WorkbenchTheme(False);
  FContent := TPanel.Create(Self);
  FContent.Parent := Self;
  FContent.Align := alNone;
  FContent.BevelOuter := bvNone;
  FContent.ParentBackground := False;
  FContent.Left := 0;
  FContent.Top := 0;
  FContent.Width := ClientWidth;
  FContent.Height := ClientHeight;
  FOverlay := TDarkOverlayScrollbar.Create(Self);
  FOverlay.Parent := Self;
  FOverlay.Anchors := [akTop, akRight, akBottom];
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 16;
  FTimer.OnTimer := @Tick;
  FTimer.Enabled := False;
end;

destructor TDarkScrollContainer.Destroy;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  inherited Destroy;
end;

function TDarkScrollContainer.MaxScroll: Integer;
var I, Bottom: Integer;
begin
  Result := 0;
  if FContent = nil then Exit;
  Bottom := ClientHeight;
  for I := 0 to FContent.ControlCount - 1 do
    Bottom := Max(Bottom, FContent.Controls[I].Top + FContent.Controls[I].Height);
  if FContent.Width < ClientWidth then FContent.Width := ClientWidth;
  if FContent.Height <> Bottom then FContent.Height := Bottom;
  Result := Max(0, Bottom - ClientHeight);
end;

procedure TDarkOverlayScrollbar.CreateWnd;
begin
  inherited CreateWnd;
end;

procedure TDarkScrollContainer.CreateWnd;
begin
  inherited CreateWnd;
  if HandleAllocated then
  begin
    ShowScrollBar(Handle, SB_VERT, False);
    ShowScrollBar(Handle, SB_HORZ, False);
  end;
  RefreshScrollbar;
end;

procedure TDarkScrollContainer.Resize;
var I: Integer;
begin
  inherited Resize;
  if FContent = nil then Exit;
  if FAdopting then Exit;
  FAdopting := True;
  try
    if FContent.Width <> ClientWidth then FContent.Width := ClientWidth;
    for I := ControlCount - 1 downto 0 do
      if (Controls[I] <> FContent) and (Controls[I] <> FOverlay) then
        Controls[I].Parent := FContent;
    FContent.Top := -EnsureRange(Round(FCurrent), 0, MaxScroll);
  finally
    FAdopting := False;
  end;
  RefreshScrollbar;
end;

procedure TDarkScrollContainer.ScrollInView(Control: TControl);
var TopAt, BottomAt, Position: Integer;
begin
  if (Control = nil) or (Control.Parent <> FContent) then Exit;
  TopAt := Control.Top;
  BottomAt := TopAt + Control.Height;
  Position := Round(FCurrent);
  if TopAt < Position then Position := TopAt
  else if BottomAt > Position + ClientHeight then Position := BottomAt - ClientHeight;
  SetScroll(Position);
end;

procedure TDarkScrollContainer.SetScroll(Value: Integer);
begin
  Value := EnsureRange(Value, 0, MaxScroll);
  FTarget := Value;
  FCurrent := Value;
  if FContent <> nil then FContent.Top := -Value;
  RefreshScrollbar;
end;

procedure TDarkScrollContainer.ScrollBySmooth(Delta: Integer);
begin
  if MaxScroll <= 0 then Exit;
  if not FAnimating then
  begin
    FCurrent := EnsureRange(Round(FCurrent), 0, MaxScroll);
    FTarget := FCurrent;
  end;
  FTarget := EnsureRange(Round(FTarget + Delta), 0, MaxScroll);
  FAnimating := True;
  FTimer.Enabled := True;
  RefreshScrollbar;
end;

function TDarkScrollContainer.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  ScrollWheel(WheelDelta);
  Result := True;
end;

procedure TDarkScrollContainer.ScrollWheel(WheelDelta: Integer);
var
  Notches: Integer;
begin
  Inc(FWheelRemainder, WheelDelta);
  Notches := FWheelRemainder div WHEEL_DELTA;
  FWheelRemainder := FWheelRemainder mod WHEEL_DELTA;
  if Notches <> 0 then ScrollBySmooth(-Notches * SafeScale(Self, 100));
end;

procedure TDarkScrollContainer.StopScroll;
begin
  FAnimating := False;
  FTimer.Enabled := False;
  FTarget := EnsureRange(Round(FCurrent), 0, MaxScroll);
  FCurrent := FTarget;
  if FContent <> nil then FContent.Top := -Round(FCurrent);
  RefreshScrollbar;
end;

procedure TDarkScrollContainer.Tick(Sender: TObject);
var
  Position: Integer;
begin
  if not FAnimating then Exit;
  FCurrent := FCurrent + (FTarget - FCurrent) * 0.28;
  if Abs(FTarget - FCurrent) < 0.5 then
  begin
    FCurrent := FTarget;
    FAnimating := False;
    FTimer.Enabled := False;
  end;
  Position := EnsureRange(Round(FCurrent), 0, MaxScroll);
  if FContent <> nil then FContent.Top := -Position;
  RefreshScrollbar;
end;

procedure TDarkScrollContainer.KeyDown(var Key: Word; Shift: TShiftState);
begin
  StopScroll;
  case Key of
    VK_UP: ScrollBySmooth(-SafeScale(Self, 40));
    VK_DOWN: ScrollBySmooth(SafeScale(Self, 40));
    VK_PRIOR: ScrollBySmooth(-ClientHeight);
    VK_NEXT: ScrollBySmooth(ClientHeight);
    VK_HOME: SetScroll(0);
    VK_END: SetScroll(MaxScroll);
    else begin inherited KeyDown(Key, Shift); Exit; end;
  end;
  Key := 0;
end;

procedure TDarkScrollContainer.UseTheme(const Theme: TChromeTheme);
begin
  FTheme := Theme;
  Color := Theme.Surface;
  FOverlay.UseTheme(Theme);
  RefreshScrollbar;
end;

procedure TDarkScrollContainer.RefreshScrollbar;
begin
  if HandleAllocated then
  begin
    ShowScrollBar(Handle, SB_VERT, False);
    ShowScrollBar(Handle, SB_HORZ, False);
  end;
  if FOverlay = nil then Exit;
  FOverlay.Visible := False;
  if (FContent = nil) or not HandleAllocated then Exit;
  FOverlay.Visible := FContent.Height > ClientHeight;
  if FOverlay.Visible then FOverlay.RefreshMetrics;
end;

function ApplyWindowTheme(Window: HWND; AppName, ClassNames: PWideChar): HResult; stdcall;
  external 'uxtheme.dll' name 'SetWindowTheme';
function ApplyDwmAttribute(Window: HWND; Attribute: DWORD; Value: Pointer; Size: DWORD): HResult; stdcall;
  external 'dwmapi.dll' name 'DwmSetWindowAttribute';

procedure SetNativeTheme(Control: TWinControl; Dark: Boolean);
var
  I: Integer;
  Child: TControl;
begin
  if Control = nil then Exit;
  if Control.HandleAllocated then
  begin
    if Dark then ApplyWindowTheme(Control.Handle, 'DarkMode_Explorer', nil)
    else ApplyWindowTheme(Control.Handle, 'Explorer', nil);
  end;
  for I := 0 to Control.ControlCount - 1 do
  begin
    Child := Control.Controls[I];
    if Child is TWinControl then SetNativeTheme(TWinControl(Child), Dark);
  end;
end;

function SafeScale(Control: TControl; Value: Integer): Integer;
var
  ParentControl: TControl;
begin
  Result := Value;
  ParentControl := Control;
  while ParentControl <> nil do
  begin
    if ParentControl is TCustomForm then
    begin
      if TCustomForm(ParentControl).HandleAllocated then
        Result := Control.Scale96ToForm(Value);
      Exit;
    end;
    ParentControl := ParentControl.Parent;
  end;
end;

function AccessibilityReady(Control: TControl): Boolean;
var
  ParentControl: TControl;
begin
  Result := False;
  ParentControl := Control;
  while ParentControl <> nil do
  begin
    if ParentControl is TCustomForm then
    begin
      Result := TCustomForm(ParentControl).HandleAllocated;
      Exit;
    end;
    ParentControl := ParentControl.Parent;
  end;
end;

procedure ApplyChromeControls(Control: TWinControl; const Theme: TChromeTheme; Dark: Boolean);
var
  I: Integer;
  Child: TControl;
begin
  if Control = nil then Exit;
  SetNativeTheme(Control, Dark);
  for I := 0 to Control.ControlCount - 1 do
  begin
    Child := Control.Controls[I];
    if Child is TChromeButton then
    begin
      TChromeButton(Child).UseTheme(Theme);
      if AccessibilityReady(Child) then
      begin
        TChromeButton(Child).AccessibleRole := larButton;
        if TChromeButton(Child).AccessibleName = '' then
          TChromeButton(Child).AccessibleName := TChromeButton(Child).Caption;
      end;
    end
    else if Child is TDarkScrollContainer then
    begin
      TDarkScrollContainer(Child).UseTheme(Theme);
      if AccessibilityReady(Child) then
      begin
        TDarkScrollContainer(Child).AccessibleRole := larScrollBar;
        if TDarkScrollContainer(Child).AccessibleName = '' then
          TDarkScrollContainer(Child).AccessibleName := 'Scrollable panel';
      end;
    end
    else if Child is TDarkOverlayScrollbar then
    begin
      if AccessibilityReady(Child) then
      begin
        TDarkOverlayScrollbar(Child).AccessibleRole := larScrollBar;
        TDarkOverlayScrollbar(Child).AccessibleName := 'Vertical scroll bar';
      end;
    end
    else if Child is TDocumentStrip then
    begin
      if AccessibilityReady(Child) then
      begin
        TDocumentStrip(Child).AccessibleRole := larTabControl;
        if TDocumentStrip(Child).AccessibleName = '' then
          TDocumentStrip(Child).AccessibleName := 'Open PDF documents';
        TDocumentStrip(Child).AccessibleDescription :=
          'Use Left and Right to switch tabs, or Delete to close the selected tab.';
      end;
    end
    else if Child is TEdit then
    begin
      TEdit(Child).Color := Theme.Surface;
      TEdit(Child).Font.Color := Theme.Text;
    end
    else if Child is TMemo then
    begin
      TMemo(Child).Color := Theme.Surface;
      TMemo(Child).Font.Color := Theme.Text;
    end
    else if Child is TComboBox then
    begin
      TComboBox(Child).Color := Theme.Surface;
      TComboBox(Child).Font.Color := Theme.Text;
    end
    else if Child is TListBox then
    begin
      TListBox(Child).Color := Theme.Surface;
      TListBox(Child).Font.Color := Theme.Text;
    end
    else if Child is TListView then
    begin
      TListView(Child).Color := Theme.Surface;
      TListView(Child).Font.Color := Theme.Text;
    end
    else if Child is TTreeView then
    begin
      TTreeView(Child).Color := Theme.Surface;
      TTreeView(Child).Font.Color := Theme.Text;
    end
    else if Child is TCheckBox then
    begin
      TCheckBox(Child).Color := Theme.Surface;
      TCheckBox(Child).Font.Color := Theme.Text;
    end
    else if Child is TButton then
    begin
      TButton(Child).Color := Theme.Surface;
      TButton(Child).Font.Color := Theme.Text;
    end;
    if Child is TWinControl then ApplyChromeControls(TWinControl(Child), Theme, Dark);
  end;
end;

procedure SetTitleTheme(Control: TWinControl; Dark: Boolean);
var
  Enabled: LongBool;
  Theme: TChromeTheme;
begin
  if Control = nil then Exit;
  Theme := WorkbenchTheme(Dark);
  ApplyChromeControls(Control, Theme, Dark);
  if not Control.HandleAllocated then Exit;
  Enabled := Dark;
  if ApplyDwmAttribute(Control.Handle, 20, @Enabled, SizeOf(Enabled)) <> 0 then
    ApplyDwmAttribute(Control.Handle, 19, @Enabled, SizeOf(Enabled));
end;

procedure TChromeFrame.UseFrame(Outside, Edge: TColor);
begin
  FOutside := Outside;
  FEdge := Edge;
  Invalidate;
end;

procedure TChromeFrame.Paint;
begin
  Canvas.Brush.Color := FOutside;
  Canvas.FillRect(ClientRect);
  ChromeCard(Canvas, ClientRect, Color, FEdge, 13);
end;

constructor TChromeButton.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := (ControlStyle + [csOpaque]) - [csClickEvents];
  DoubleBuffered := True;
  TabStop := True;
  FGlyphTone := clDefault;
  Cursor := crHandPoint;
  FTheme := WorkbenchTheme(False);
end;

procedure TChromeButton.CreateWnd;
begin
  inherited CreateWnd;
end;

procedure TChromeButton.UseTheme(const Theme: TChromeTheme);
begin
  FTheme := Theme;
  Invalidate;
end;

procedure TChromeButton.SetSelected(Value: Boolean);
begin
  if FSelected = Value then Exit;
  FSelected := Value;
  Invalidate;
end;

procedure TChromeButton.Paint;
var
  R, G: TRect;
  Fore, Back, Edge, IconColor: TColor;
  TextWidth, X: Integer;
begin
  Canvas.Font.Assign(Font);
  Canvas.Brush.Color := Parent.Color;
  Canvas.FillRect(ClientRect);
  R := ClientRect;
  InflateRect(R, -1, -1);
  Fore := FTheme.Text;
  Back := Parent.Color;
  Edge := Back;
  if FStyle in [cbOutline, cbCard, cbTile, cbPill] then Edge := FTheme.Border;
  if FStyle = cbTile then Back := FTheme.Workspace;
  if FStyle = cbPill then Back := FTheme.Surface;
  if FStyle = cbPrimary then
  begin
    Fore := FTheme.PrimaryText;
    Back := FTheme.Primary;
    Edge := Back;
  end;
  if not Enabled then Fore := FTheme.Disabled
  else if FPressed or (FSelected and (FStyle <> cbMode)) then
  begin
    Back := FTheme.Selected;
    Edge := Back;
    Fore := FTheme.Accent;
  end
  else if FHover then
  begin
    Back := FTheme.Hover;
    if FStyle = cbPrimary then
    begin
      Back := FTheme.Selected;
      Fore := FTheme.Accent;
    end;
    if not (FStyle in [cbOutline, cbCard, cbTile, cbPill]) then Edge := Back;
  end;
  if Focused then Edge := FTheme.Accent;
  if (Back <> Parent.Color) or (Edge <> Back) then
  begin
    if (FStyle = cbPill) or ((FStyle = cbOutline) and (FShortcut <> '')) then
      ChromeCard(Canvas, R, Back, Edge, R.Height)
    else if FStyle in [cbCard, cbTile] then ChromeCard(Canvas, R, Back, Edge, 16)
    else ChromeCard(Canvas, R, Back, Edge);
  end;
  if FStyle = cbTile then
  begin
    DrawChromeIcon(Canvas, Types.Rect(0, Height div 5, Width, Height div 2), FGlyph, Fore, 27);
    Canvas.Font.Style := [fsBold];
    DrawChromeText(Canvas, Types.Rect(6, Height div 2, Width - 6, Height - 8), Caption, Fore, taCenter);
    Exit;
  end;
  if FStyle = cbCard then
  begin
    if FGlyphTone = clDefault then IconColor := FTheme.Accent else IconColor := FGlyphTone;
    if not Enabled then IconColor := Fore;
    DrawChromeIcon(Canvas, Types.Rect(12, 12, 36, 38), FGlyph, IconColor, 20);
    Canvas.Font.Style := [fsBold];
    DrawChromeText(Canvas, Types.Rect(43, 11, Width - 10, 38), Caption, Fore);
    Canvas.Font.Style := [];
    Canvas.Font.Height := -13;
    DrawChromeParagraph(Canvas, Types.Rect(13, 42, Width - 10, Height - 28), FDetail, FTheme.Muted);
    if FDetail <> '' then DrawChromeText(Canvas, Types.Rect(13, Height - 29, Width - 10, Height - 8),
      'Use now', IconColor);
    Exit;
  end;
  if (FStyle = cbMode) and FSelected then
  begin
    Canvas.Brush.Color := FTheme.Text;
    Canvas.FillRect(Types.Rect(7, Height - 2, Width - 7, Height));
    Canvas.Font.Style := [fsBold];
  end;
  if FIconOnly then
  begin
    DrawChromeIcon(Canvas, R, FGlyph, Fore, Scale96ToForm(17));
    Exit;
  end;
  InflateRect(R, -Min(9, Width div 5), 0);
  if FGlyph <> 0 then
  begin
    X := R.Left;
    if FShortcut = '' then
    begin
      TextWidth := Canvas.TextWidth(Caption);
      X := Max(X, (Width - TextWidth - Scale96ToForm(25)) div 2);
    end;
    G := Types.Rect(X, R.Top, X + Scale96ToForm(18), R.Bottom);
    IconColor := Fore;
    if Enabled and (FStyle <> cbPrimary) then IconColor := FTheme.Accent;
    if Enabled and (FGlyphTone <> clDefault) then IconColor := FGlyphTone;
    DrawChromeIcon(Canvas, G, FGlyph, IconColor, Scale96ToForm(16));
    R.Left := G.Right + Scale96ToForm(6);
  end;
  if FShortcut <> '' then
  begin
    TextWidth := Canvas.TextWidth(FShortcut);
    G := R;
    G.Left := G.Right - TextWidth - 6;
    DrawChromeText(Canvas, G, FShortcut, FTheme.Muted, taRightJustify);
    R.Right := G.Left - 7;
    DrawChromeText(Canvas, R, Caption, FTheme.Muted);
  end
  else if FGlyph <> 0 then DrawChromeText(Canvas, R, Caption, Fore)
  else DrawChromeText(Canvas, R, Caption, Fore, taCenter);
end;

procedure TChromeButton.MouseEnter;
begin
  inherited MouseEnter;
  FHover := True;
  Invalidate;
end;

procedure TChromeButton.MouseLeave;
begin
  inherited MouseLeave;
  FHover := False;
  Invalidate;
end;

procedure TChromeButton.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (Button <> mbLeft) or not Enabled then Exit;
  if CanFocus then SetFocus;
  MouseCapture := True;
  FPressed := True;
  Invalidate;
end;

procedure TChromeButton.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Activate: Boolean;
begin
  inherited MouseUp(Button, Shift, X, Y);
  if (Button <> mbLeft) or not FPressed then Exit;
  Activate := Enabled and PtInRect(ClientRect, Types.Point(X, Y));
  CancelPress;
  if Activate then Click;
end;

procedure TChromeButton.CancelPress;
begin
  if not FPressed then Exit;
  FPressed := False;
  MouseCapture := False;
  Invalidate;
end;

procedure TChromeButton.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if Enabled and (Key in [VK_SPACE, VK_RETURN]) then
  begin
    Key := 0;
    Click;
  end
  else inherited KeyDown(Key, Shift);
end;

procedure TChromeButton.Press;
begin
  if Enabled and Visible then Click;
end;

procedure TChromeButton.EnabledChanged;
begin
  inherited EnabledChanged;
  Invalidate;
end;

procedure TChromeButton.TextChanged;
begin
  inherited TextChanged;
  Invalidate;
end;

procedure TChromeButton.DoEnter;
begin
  inherited DoEnter;
  Invalidate;
end;

procedure TChromeButton.DoExit;
begin
  inherited DoExit;
  Invalidate;
end;

constructor TDocumentStrip.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := (ControlStyle + [csOpaque]) - [csClickEvents];
  DoubleBuffered := True;
  TabStop := True;
  FActive := -1;
  FHover := -1;
  FTheme := WorkbenchTheme(False);
  FTabs := TStringList.Create;
  FTabs.OnChange := @TabsChanged;
  FOpenButton := TChromeButton.Create(Self);
  FOpenButton.Parent := Self;
  FOpenButton.Caption := 'Open…';
  FOpenButton.Glyph := IconAdd;
  FOpenButton.OnClick := @OpenClick;
end;

procedure TDocumentStrip.CreateWnd;
begin
  inherited CreateWnd;
end;

destructor TDocumentStrip.Destroy;
begin
  FTabs.Free;
  inherited Destroy;
end;

procedure TDocumentStrip.OpenClick(Sender: TObject);
begin
  if Assigned(FOnOpen) then FOnOpen(Self);
end;

procedure TDocumentStrip.PlaceOpenButton;
var
  R: TRect;
begin
  if (Parent = nil) or (FOpenButton = nil) then Exit;
  R := OpenRect;
  FOpenButton.BoundsRect := R;
end;

procedure TDocumentStrip.WMHitTest(var Msg: TLMessage);
var
  P: TPoint;
begin
  P := ScreenToClient(Types.Point(SmallInt(LOWORD(Msg.LParam)), SmallInt(HIWORD(Msg.LParam))));
  if (IndexOfTabAt(P.X, P.Y) < 0) and not PtInRect(OpenRect, P) then
    Msg.Result := HTTRANSPARENT
  else inherited;
end;

procedure TDocumentStrip.UseTheme(const Theme: TChromeTheme);
begin
  FTheme := Theme;
  Color := Theme.TabBand;
  FOpenButton.UseTheme(Theme);
  Invalidate;
end;

function TDocumentStrip.TabWidth(Index: Integer): Integer;
begin
  Canvas.Font.Assign(Font);
  Result := EnsureRange(Canvas.TextWidth(FTabs[Index]) + Scale96ToForm(46),
    Scale96ToForm(100), Scale96ToForm(264));
end;

function TDocumentStrip.TabRect(Index: Integer): TRect;
var
  I, X: Integer;
begin
  X := Scale96ToForm(3) - FScroll;
  for I := 0 to Index - 1 do Inc(X, TabWidth(I) + Scale96ToForm(3));
  Result := Types.Rect(X, Scale96ToForm(4), X + TabWidth(Index), Height - Scale96ToForm(2));
end;

function TDocumentStrip.CloseRect(Index: Integer): TRect;
begin
  Result := TabRect(Index);
  Result.Left := Result.Right - Scale96ToForm(27);
  Dec(Result.Right, Scale96ToForm(3));
end;

function TDocumentStrip.TotalWidth: Integer;
var
  I: Integer;
begin
  Result := Scale96ToForm(3);
  for I := 0 to FTabs.Count - 1 do Inc(Result, TabWidth(I) + Scale96ToForm(3));
  Inc(Result, Scale96ToForm(96));
end;

function TDocumentStrip.OpenRect: TRect;
var
  X: Integer;
begin
  X := Max(0, Min(ClientWidth - Scale96ToForm(94), TotalWidth - Scale96ToForm(94) - FScroll));
  Result := Types.Rect(X, Scale96ToForm(3), Min(ClientWidth, X + Scale96ToForm(92)), Height - Scale96ToForm(3));
end;

procedure TDocumentStrip.ScrollTo(Value: Integer);
begin
  if Parent = nil then Exit;
  FScroll := EnsureRange(Value, 0, Max(0, TotalWidth - ClientWidth));
  PlaceOpenButton;
  Invalidate;
end;

procedure TDocumentStrip.SetTabIndex(Value: Integer);
var
  R: TRect;
  SelectionChanged: Boolean;
begin
  Value := EnsureRange(Value, -1, FTabs.Count - 1);
  SelectionChanged := Value <> FActive;
  FActive := Value;
  if Value >= 0 then
  begin
    R := TabRect(Value);
    if R.Left < 0 then ScrollTo(FScroll + R.Left - 3)
    else if R.Right > ClientWidth - Scale96ToForm(96) then ScrollTo(FScroll + R.Right - ClientWidth + Scale96ToForm(96));
  end;
  Invalidate;
  if SelectionChanged and Assigned(FOnChange) then FOnChange(Self);
end;

procedure TDocumentStrip.TabsChanged(Sender: TObject);
begin
  FActive := Min(FActive, FTabs.Count - 1);
  ScrollTo(FScroll);
end;

function TDocumentStrip.IndexOfTabAt(X, Y: Integer): Integer;
var
  I: Integer;
begin
  if X >= OpenRect.Left then Exit(-1);
  for I := 0 to FTabs.Count - 1 do
    if PtInRect(TabRect(I), Types.Point(X, Y)) then Exit(I);
  Result := -1;
end;

procedure TDocumentStrip.Paint;
var
  I: Integer;
  R, G, CaptionBounds: TRect;
  Title: string;
  Dirty: Boolean;
  Tone: TColor;
begin
  Canvas.Font.Assign(Font);
  Canvas.Brush.Color := FTheme.TabBand;
  Canvas.FillRect(ClientRect);
  for I := 0 to FTabs.Count - 1 do
  begin
    R := TabRect(I);
    if R.Right < 0 then Continue;
    if R.Left >= ClientWidth then Break;
    if I = FActive then
    begin
      if Focused then Tone := FTheme.Accent else Tone := FTheme.Surface;
      ChromeCard(Canvas, R, FTheme.Surface, Tone, 11);
    end
    else if I = FHover then ChromeCard(Canvas, R, FTheme.Hover, FTheme.Hover, 11);
    Title := FTabs[I];
    Dirty := Pos(UTF8String('● '), Title) = 1;
    if Dirty then System.Delete(Title, 1, Length(UTF8String('● ')));
    CaptionBounds := Types.Rect(R.Left + Scale96ToForm(10), R.Top, CloseRect(I).Left, R.Bottom);
    DrawChromeText(Canvas, CaptionBounds, Title, FTheme.Text);
    G := CloseRect(I);
    if Dirty and (I <> FHover) then
    begin
      Canvas.Brush.Color := FTheme.Accent;
      Canvas.Pen.Color := FTheme.Accent;
      Canvas.Ellipse(G.Left + 8, (G.Top + G.Bottom) div 2 - 3,
        G.Left + 14, (G.Top + G.Bottom) div 2 + 3);
    end
    else DrawChromeIcon(Canvas, G, IconClose, FTheme.Muted, Scale96ToForm(12));
  end;

end;

procedure TDocumentStrip.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  Hovered: Integer;
begin
  inherited MouseMove(Shift, X, Y);
  Hovered := IndexOfTabAt(X, Y);
  if (Hovered < 0) and PtInRect(OpenRect, Types.Point(X, Y)) then Hovered := -2;
  if Hovered = FHover then Exit;
  FHover := Hovered;
  Invalidate;
end;

procedure TDocumentStrip.MouseLeave;
begin
  inherited MouseLeave;
  FHover := -1;
  Invalidate;
end;

procedure TDocumentStrip.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Index: Integer;
begin
  inherited MouseUp(Button, Shift, X, Y);
  if Button <> mbLeft then Exit;
  Index := IndexOfTabAt(X, Y);
  if Index < 0 then
  begin
    if PtInRect(OpenRect, Types.Point(X, Y)) and Assigned(FOnOpen) then FOnOpen(Self);
    Exit;
  end;
  if PtInRect(CloseRect(Index), Types.Point(X, Y)) and Assigned(FOnClose) then
  begin
    FOnClose(Self, Index);
    Exit;
  end;
  if CanFocus then SetFocus;
  TabIndex := Index;
end;

procedure TDocumentStrip.KeyDown(var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_LEFT: TabIndex := Max(0, FActive - 1);
    VK_RIGHT: TabIndex := FActive + 1;
    VK_HOME: TabIndex := 0;
    VK_END: TabIndex := FTabs.Count - 1;
    VK_DELETE: if (FActive >= 0) and Assigned(FOnClose) then FOnClose(Self, FActive);
    else
    begin
      inherited KeyDown(Key, Shift);
      Exit;
    end;
  end;
  Key := 0;
end;

function TDocumentStrip.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  ScrollTo(FScroll - WheelDelta);
  Result := True;
end;

procedure TDocumentStrip.Resize;
begin
  inherited Resize;
  if FTabs <> nil then ScrollTo(FScroll);
end;

end.
