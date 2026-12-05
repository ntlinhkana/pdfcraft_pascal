unit pccameraview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Forms, pcbase, pcdocument, pcchrome;

function RunCameraDialog(Owner: TForm; const Theme: TChromeTheme; Doc: TPdfDocument;
  Page: Integer; out Data: TBytes): Boolean;

implementation

uses Classes, Types, Math, Windows, Graphics, Controls, StdCtrls, ExtCtrls, ComCtrls,
  LCLType, pccamera, pcscanclean;

type
  TCameraCanvas = class(TCustomControl)
  private
    FTheme: TChromeTheme;
    FPhoto: TPixels;
    FSize: TPageSize;
    FCorners: TCameraQuad;
    FCorner: Integer;
    FDrag: Boolean;
    function PhotoRect: TRect;
    function CornerPosition(Index: Integer; const Box: TRect): TPoint;
    procedure SetCorner(X, Y: Double);
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  end;

  TCameraTask = class(TThread)
  private
    FSource: TBytes;
    FPassword: UTF8String;
    FPage, FLevel: Integer;
    FLook: TCameraLook;
    FPreview: Boolean;
    function Cancelled: Boolean;
  protected
    procedure Execute; override;
  public
    Corners: TCameraQuad;
    Detected: Boolean;
    Photo: TPixels;
    Data: TBytes;
    Problem: string;
    constructor Create(const Source: TBytes; const Password: UTF8String; Page: Integer;
      Preview: Boolean; const AQuad: TCameraQuad; Look: TCameraLook; Level: Integer);
  end;

  TCameraDialog = class(TForm)
  private
    FSource, FData: TBytes;
    FPassword: UTF8String;
    FPage: Integer;
    FCanvas: TCameraCanvas;
    FLook: TComboBox;
    FLevel: TTrackBar;
    FLevelLabel, FStatus: TLabel;
    FApply, FCancel, FDetect, FReset: TChromeButton;
    FTimer: TTimer;
    FTask: TCameraTask;
    FDetectedCorners: TCameraQuad;
    FDetected: Boolean;
    procedure SetReady;
    procedure SetLook(Sender: TObject);
    procedure UseDetected(Sender: TObject);
    procedure ResetCorners(Sender: TObject);
    procedure Apply(Sender: TObject);
    procedure Cancel(Sender: TObject);
    procedure CheckClose(Sender: TObject; var Allowed: Boolean);
    procedure Poll(Sender: TObject);
  protected
    procedure DoShow; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor CreateCamera(AOwner: TForm; const Theme: TChromeTheme; Doc: TPdfDocument; Page: Integer);
    destructor Destroy; override;
  end;

function TCameraCanvas.PhotoRect: TRect;
var
  W, H, Inset: Integer;
  Scale: Double;
begin
  Result := Types.Rect(0, 0, 0, 0);
  Inset := Scale96ToForm(12);
  if (FPhoto.Width <= 0) or (FPhoto.Height <= 0) or (Width <= 2 * Inset) or (Height <= 2 * Inset) then Exit;
  Scale := Math.Min((Width - 2 * Inset) / FPhoto.Width, (Height - 2 * Inset) / FPhoto.Height);
  W := Round(FPhoto.Width * Scale);
  H := Round(FPhoto.Height * Scale);
  Result := Types.Bounds((Width - W) div 2, (Height - H) div 2, W, H);
end;

function TCameraCanvas.CornerPosition(Index: Integer; const Box: TRect): TPoint;
begin
  Result.X := Box.Left + Round(FCorners[Index].X * Box.Width / FSize.Width);
  Result.Y := Box.Top + Round(FCorners[Index].Y * Box.Height / FSize.Height);
end;

procedure TCameraCanvas.SetCorner(X, Y: Double);
begin
  FCorners[FCorner].X := EnsureRange(X, 0, FSize.Width);
  FCorners[FCorner].Y := EnsureRange(Y, 0, FSize.Height);
  Invalidate;
end;

procedure TCameraCanvas.Paint;
var
  Box: TRect;
  Bitmap: Windows.TBitmapInfo;
  Corners: array[0..4] of TPoint;
  I, Radius: Integer;
begin
  Canvas.Brush.Color := FTheme.Workspace;
  Canvas.FillRect(ClientRect);
  Box := PhotoRect;
  if (Box.Width < 1) or (Box.Height < 1) then Exit;
  Bitmap := Default(Windows.TBitmapInfo);
  Bitmap.bmiHeader.biSize := SizeOf(Bitmap.bmiHeader);
  Bitmap.bmiHeader.biWidth := FPhoto.Width;
  Bitmap.bmiHeader.biHeight := -FPhoto.Height;
  Bitmap.bmiHeader.biPlanes := 1;
  Bitmap.bmiHeader.biBitCount := 32;
  Bitmap.bmiHeader.biCompression := BI_RGB;
  SetStretchBltMode(Canvas.Handle, HALFTONE);
  Windows.StretchDIBits(Canvas.Handle, Box.Left, Box.Top, Box.Width, Box.Height, 0, 0,
    FPhoto.Width, FPhoto.Height, Pointer(FPhoto.BGRA), Bitmap, DIB_RGB_COLORS, SRCCOPY);
  for I := 0 to 3 do Corners[I] := CornerPosition(I, Box);
  Corners[4] := Corners[0];
  Canvas.Pen.Color := clBlack;
  Canvas.Pen.Width := Scale96ToForm(4);
  Canvas.Polyline(Corners);
  Canvas.Pen.Color := FTheme.Accent;
  Canvas.Pen.Width := Scale96ToForm(2);
  Canvas.Polyline(Corners);
  Radius := Scale96ToForm(8);
  for I := 0 to 3 do
  begin
    Canvas.Brush.Color := clWhite;
    if I = FCorner then Canvas.Brush.Color := FTheme.Accent;
    Canvas.Pen.Color := clBlack;
    Canvas.Ellipse(Corners[I].X - Radius, Corners[I].Y - Radius,
      Corners[I].X + Radius, Corners[I].Y + Radius);
  end;
end;

procedure TCameraCanvas.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Box: TRect;
  Corner: TPoint;
  I: Integer;
  Distance, Nearest: Double;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (Button <> mbLeft) or (FPhoto.BGRA = nil) then Exit;
  Box := PhotoRect;
  Nearest := Scale96ToForm(18);
  for I := 0 to 3 do
  begin
    Corner := CornerPosition(I, Box);
    Distance := Hypot(X - Corner.X, Y - Corner.Y);
    if Distance >= Nearest then Continue;
    Nearest := Distance;
    FCorner := I;
  end;
  if Nearest >= Scale96ToForm(18) then Exit;
  FDrag := True;
  SetFocus;
  MouseCapture := True;
  Invalidate;
end;

procedure TCameraCanvas.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  Box: TRect;
begin
  inherited MouseMove(Shift, X, Y);
  if not FDrag then Exit;
  Box := PhotoRect;
  if (Box.Width > 0) and (Box.Height > 0) then
    SetCorner((X - Box.Left) * FSize.Width / Box.Width, (Y - Box.Top) * FSize.Height / Box.Height);
end;

procedure TCameraCanvas.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if Button = mbLeft then
  begin
    FDrag := False;
    MouseCapture := False;
  end;
end;

procedure TCameraCanvas.KeyDown(var Key: Word; Shift: TShiftState);
var
  Step: Double;
  Corner: TCameraPoint;
begin
  if FPhoto.BGRA = nil then
  begin
    inherited KeyDown(Key, Shift);
    Exit;
  end;
  Step := 1;
  if ssShift in Shift then Step := 10;
  Corner := FCorners[FCorner];
  case Key of
    Ord('1')..Ord('4'):
      begin
        FCorner := Key - Ord('1');
        Invalidate;
      end;
    VK_LEFT: SetCorner(Corner.X - Step, Corner.Y);
    VK_RIGHT: SetCorner(Corner.X + Step, Corner.Y);
    VK_UP: SetCorner(Corner.X, Corner.Y - Step);
    VK_DOWN: SetCorner(Corner.X, Corner.Y + Step);
    else
      begin
        inherited KeyDown(Key, Shift);
        Exit;
      end;
  end;
  Key := 0;
end;

constructor TCameraTask.Create(const Source: TBytes; const Password: UTF8String; Page: Integer;
  Preview: Boolean; const AQuad: TCameraQuad; Look: TCameraLook; Level: Integer);
begin
  inherited Create(True);
  FSource := Source;
  FPassword := Password;
  FPage := Page;
  FPreview := Preview;
  Corners := AQuad;
  FLook := Look;
  FLevel := Level;
end;

function TCameraTask.Cancelled: Boolean;
begin
  Result := Terminated;
end;

procedure TCameraTask.Execute;
var
  Doc: TPdfDocument;
begin
  InitWorker;
  Doc := nil;
  try
    try
      if Terminated then Exit;
      Doc := TPdfDocument.Create(FSource, FPassword);
      if FPreview then Photo := CameraPreview(Doc, FPage, @Cancelled, Corners, Detected)
      else Data := EnhanceCameraPage(Doc, FPage, Corners, False, FLook, FLevel, @Cancelled);
    except
      on E: EPdfScanCancelled do Terminate;
      on E: Exception do Problem := E.Message;
    end;
  finally
    Doc.Free;
  end;
end;

constructor TCameraDialog.CreateCamera(AOwner: TForm; const Theme: TChromeTheme;
  Doc: TPdfDocument; Page: Integer);
var
  Footer: TPanel;
  Dark: Boolean;

  function NewLabel(const Value: string; X, Y: Integer): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Footer;
    Result.SetBounds(X, Y, 80, 24);
    Result.Caption := Value;
    Result.Transparent := True;
  end;

  function Button(const Name: string; X, Y, W: Integer; Style: TChromeButtonStyle;
    Action: TNotifyEvent): TChromeButton;
  begin
    Result := TChromeButton.Create(Self);
    Result.Parent := Footer;
    Result.SetBounds(X, Y, W, 32);
    Result.Caption := Name;
    Result.AccessibleName := Name;
    Result.UseTheme(Theme);
    Result.Style := Style;
    Result.OnClick := Action;
  end;

begin
  inherited CreateNew(AOwner, 1);
  FSource := Doc.Bytes;
  FPassword := Doc.Password;
  FPage := Page;
  Caption := 'Enhance camera image';
  Position := poOwnerFormCenter;
  BorderStyle := bsSizeable;
  ClientWidth := 760;
  ClientHeight := 630;
  Constraints.MinWidth := 760;
  Constraints.MinHeight := 468;
  KeyPreview := True;
  Font.Assign(AOwner.Font);
  Font.Color := Theme.Text;
  Color := Theme.Surface;
  Dark := GetRValue(ColorToRGB(Theme.Surface)) < 128;
  OnCloseQuery := @CheckClose;

  FCanvas := TCameraCanvas.Create(Self);
  FCanvas.Parent := Self;
  FCanvas.Align := alClient;
  FCanvas.FTheme := Theme;
  FCanvas.FSize := Doc.PageSize(Page);
  FCanvas.AccessibleName := 'Camera image corners. Press one through four to select a corner and arrow keys to move it.';
  FCanvas.TabStop := True;

  Footer := TPanel.Create(Self);
  Footer.Parent := Self;
  Footer.SetBounds(0, ClientHeight - 112, ClientWidth, 112);
  Footer.Align := alBottom;
  Footer.Color := Theme.Surface;
  Footer.BevelOuter := bvNone;
  FStatus := NewLabel('', 14, 8);
  FStatus.SetBounds(14, 8, Footer.ClientWidth - 28, 25);
  FStatus.AutoSize := False;
  FStatus.Anchors := [akLeft, akTop, akRight];
  FStatus.AccessibleName := 'Camera enhancement status';

  FLook := TComboBox.Create(Self);
  FLook.Parent := Footer;
  FLook.Style := csDropDownList;
  FLook.Items.Add('Original');
  FLook.Items.Add('Colour');
  FLook.Items.Add('Greyscale');
  FLook.Items.Add('Black and white');
  FLook.ItemIndex := Ord(clColour);
  FLook.SetBounds(14, 64, 158, 32);
  FLook.AccessibleName := 'Appearance';
  NewLabel('Appearance', 14, 42).FocusControl := FLook;

  FLevel := TTrackBar.Create(Self);
  FLevel.Parent := Footer;
  FLevel.SetBounds(187, 63, 150, 36);
  FLevel.Max := 100;
  FLevel.Position := 50;
  FLevel.TickStyle := tsNone;
  FLevel.AccessibleName := 'Enhancement level';
  FLevelLabel := NewLabel('', 187, 42);
  FLevelLabel.FocusControl := FLevel;
  FLook.OnChange := @SetLook;
  FLevel.OnChange := @SetLook;

  FDetect := Button('Detected corners', 362, 34, 138, cbOutline, @UseDetected);
  FReset := Button('Reset corners', 362, 73, 138, cbOutline, @ResetCorners);
  FDetect.Anchors := [akRight, akTop];
  FReset.Anchors := [akRight, akTop];
  FCancel := Button('Cancel', 525, 65, 91, cbPlain, @Cancel);
  FApply := Button('Enhance page', 624, 65, 120, cbPrimary, @Apply);
  FCancel.Anchors := [akRight, akTop];
  FApply.Anchors := [akRight, akTop];

  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 18;
  FTimer.OnTimer := @Poll;
  SetNativeTheme(FLook, Dark);
  SetNativeTheme(FLevel, Dark);
  SetTitleTheme(Self, Dark);
  SetReady;
end;

destructor TCameraDialog.Destroy;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  if FTask <> nil then
  begin
    FTask.Terminate;
    FTask.WaitFor;
    FTask.Free;
  end;
  inherited Destroy;
end;

procedure TCameraDialog.DoShow;
begin
  inherited DoShow;
  if (FTask <> nil) or (FCanvas.FPhoto.BGRA <> nil) then Exit;
  FTask := TCameraTask.Create(FSource, FPassword, FPage, True, Default(TCameraQuad), clColour, 50);
  FTask.Start;
  FStatus.Caption := 'Looking for the document edges…';
  SetReady;
end;

procedure TCameraDialog.SetReady;
var
  Ready: Boolean;
begin
  Ready := (FTask = nil) and (FCanvas.FPhoto.BGRA <> nil);
  FCanvas.Enabled := Ready;
  FLook.Enabled := Ready;
  FApply.Enabled := Ready;
  FReset.Enabled := Ready;
  FDetect.Enabled := Ready and FDetected;
  FTimer.Enabled := FTask <> nil;
  SetLook(nil);
end;

procedure TCameraDialog.SetLook(Sender: TObject);
begin
  FLevel.Enabled := FLook.Enabled and (FLook.ItemIndex <> Ord(clOriginal));
  if FLook.ItemIndex = Ord(clBlackWhite) then FLevelLabel.Caption := Format('Threshold (%d)', [FLevel.Position])
  else FLevelLabel.Caption := Format('Cleanup level (%d)', [FLevel.Position]);
end;

procedure TCameraDialog.UseDetected(Sender: TObject);
begin
  if not FDetected then Exit;
  FCanvas.FCorners := FDetectedCorners;
  FCanvas.Invalidate;
end;

procedure TCameraDialog.ResetCorners(Sender: TObject);
begin
  FCanvas.FCorners := CameraInset(FCanvas.FSize);
  FCanvas.Invalidate;
end;

procedure TCameraDialog.Apply(Sender: TObject);
begin
  if not FApply.Enabled then Exit;
  FTask := TCameraTask.Create(FSource, FPassword, FPage, False, FCanvas.FCorners,
    TCameraLook(FLook.ItemIndex), FLevel.Position);
  FTask.Start;
  FStatus.Caption := 'Straightening the photographed page…';
  SetReady;
  ActiveControl := FCancel;
end;

procedure TCameraDialog.Cancel(Sender: TObject);
begin
  if FTask = nil then ModalResult := mrCancel
  else
  begin
    FTask.Terminate;
    FStatus.Caption := 'Cancelling…';
  end;
end;

procedure TCameraDialog.CheckClose(Sender: TObject; var Allowed: Boolean);
begin
  Allowed := FTask = nil;
  if not Allowed then Cancel(Sender);
end;

procedure TCameraDialog.Poll(Sender: TObject);
var
  Stopped, Preview: Boolean;
  Problem: string;
begin
  if (FTask = nil) or not FTask.Finished then Exit;
  FTask.WaitFor;
  Stopped := FTask.Cancelled;
  Preview := FTask.FPreview;
  Problem := FTask.Problem;
  if not Stopped and (Problem = '') then
    if Preview then
    begin
      FCanvas.FPhoto := FTask.Photo;
      FCanvas.FCorners := FTask.Corners;
      FDetected := FTask.Detected;
      FDetectedCorners := FTask.Corners;
      FCanvas.Invalidate;
    end
    else FData := FTask.Data;
  FreeAndNil(FTask);
  SetReady;
  if Stopped then ModalResult := mrCancel
  else if Problem <> '' then FStatus.Caption := Problem
  else if not Preview then ModalResult := mrOk
  else
  begin
    if FDetected then FStatus.Caption := 'Drag a corner to adjust it. With the preview focused, use 1–4 and the arrow keys.'
    else FStatus.Caption := 'Edges were unclear. Drag all four corners onto the photographed document.';
    ActiveControl := FCanvas;
  end;
end;

procedure TCameraDialog.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    Cancel(Self);
    Key := 0;
  end
  else inherited KeyDown(Key, Shift);
end;

function RunCameraDialog(Owner: TForm; const Theme: TChromeTheme; Doc: TPdfDocument;
  Page: Integer; out Data: TBytes): Boolean;
var
  Dialog: TCameraDialog;
begin
  Data := nil;
  Doc.Require(pcAssemble);
  Dialog := TCameraDialog.CreateCamera(Owner, Theme, Doc, Page);
  try
    Result := Dialog.ShowModal = mrOk;
    if Result then Data := Dialog.FData;
  finally
    Dialog.Free;
  end;
end;

end.
