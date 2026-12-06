unit pcsignatureview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Forms, pcbase, pcchrome;

function ScanSignatureDialog(AOwner: TForm; const Theme: TChromeTheme; const Source: TBytes;
  out Signature: TBytes): Boolean;

implementation

uses Classes, Types, Math, Windows, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls,
  LCLType, pcsignaturephoto, pcscanclean;

type
  TFrameGesture = (fgNone, fgDraw, fgMove, fgResize);

  TPhotoCanvas = class(TCustomControl)
  private
    FPhoto: TPixels;
    FTheme: TChromeTheme;
    FFrame, FOriginal: TRect;
    FStart: TPoint;
    FGesture: TFrameGesture;
    function PhotoBounds: TRect;
    function ToPhoto(X, Y: Integer): TPoint;
    procedure MoveFrame(X, Y: Integer);
    procedure ResizeFrame(X, Y: Integer);
  protected
    procedure Paint; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  end;

  TSignatureScanTask = class(TThread)
  private
    FSource: TBytes;
    FPhoto: TPixels;
    FLevel: Integer;
    function Cancelled: Boolean;
  protected
    procedure Execute; override;
  public
    Photo: TPixels;
    Frame: TRect;
    Image: TBytes;
    Problem: string;
    constructor LoadPhoto(const Encoded: TBytes);
    constructor ScanFrame(const Original: TPixels; const Area: TRect; Sensitivity: Integer);
  end;

  TSignaturePhotoForm = class(TForm)
  private
    FSource, FImage: TBytes;
    FCanvas: TPhotoCanvas;
    FLeft, FRight, FCancel, FApply: TChromeButton;
    FStatus, FLevelLabel: TLabel;
    FLevel: TTrackBar;
    FTimer: TTimer;
    FTask: TSignatureScanTask;
    procedure Refresh;
    procedure LevelChanged(Sender: TObject);
    procedure Rotate(Sender: TObject);
    procedure Cancel(Sender: TObject);
    procedure Confirm(Sender: TObject);
    procedure CheckClose(Sender: TObject; var Allowed: Boolean);
    procedure CheckTask(Sender: TObject);
  protected
    procedure DoShow; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor CreateScan(AOwner: TForm; const Theme: TChromeTheme; const Source: TBytes);
    destructor Destroy; override;
  end;

function TPhotoCanvas.PhotoBounds: TRect;
var
  Factor: Double;
  W, H, Border: Integer;
begin
  Result := Types.Rect(0, 0, 0, 0);
  Border := Scale96ToForm(12);
  if (FPhoto.Width < 1) or (FPhoto.Height < 1) or (Width <= 2 * Border) or (Height <= 2 * Border) then Exit;
  Factor := Math.Min((Width - 2 * Border) / FPhoto.Width, (Height - 2 * Border) / FPhoto.Height);
  W := Round(FPhoto.Width * Factor);
  H := Round(FPhoto.Height * Factor);
  Result := Types.Bounds((Width - W) div 2, (Height - H) div 2, W, H);
end;

function TPhotoCanvas.ToPhoto(X, Y: Integer): TPoint;
var
  Box: TRect;
begin
  Box := PhotoBounds;
  Result.X := EnsureRange(Round((X - Box.Left) * FPhoto.Width / Max(1, Box.Width)), 0, FPhoto.Width);
  Result.Y := EnsureRange(Round((Y - Box.Top) * FPhoto.Height / Max(1, Box.Height)), 0, FPhoto.Height);
end;

procedure TPhotoCanvas.Paint;
var
  Box, Area: TRect;
  Bitmap: Windows.TBitmapInfo;
  Radius: Integer;
begin
  Canvas.Brush.Color := FTheme.Workspace;
  Canvas.FillRect(ClientRect);
  Box := PhotoBounds;
  if (Box.Width = 0) or (Box.Height = 0) then Exit;
  Bitmap := Default(Windows.TBitmapInfo);
  Bitmap.bmiHeader.biSize := SizeOf(Bitmap.bmiHeader);
  Bitmap.bmiHeader.biWidth := FPhoto.Width;
  Bitmap.bmiHeader.biHeight := -FPhoto.Height;
  Bitmap.bmiHeader.biPlanes := 1;
  Bitmap.bmiHeader.biBitCount := 32;
  SetStretchBltMode(Canvas.Handle, HALFTONE);
  Windows.StretchDIBits(Canvas.Handle, Box.Left, Box.Top, Box.Width, Box.Height, 0, 0,
    FPhoto.Width, FPhoto.Height, Pointer(FPhoto.BGRA), Bitmap, DIB_RGB_COLORS, SRCCOPY);
  Area.Left := Box.Left + MulDiv(FFrame.Left, Box.Width, FPhoto.Width);
  Area.Top := Box.Top + MulDiv(FFrame.Top, Box.Height, FPhoto.Height);
  Area.Right := Box.Left + MulDiv(FFrame.Right, Box.Width, FPhoto.Width);
  Area.Bottom := Box.Top + MulDiv(FFrame.Bottom, Box.Height, FPhoto.Height);
  Canvas.Brush.Style := bsClear;
  Canvas.Pen.Color := clBlack;
  Canvas.Pen.Width := Scale96ToForm(4);
  Canvas.Rectangle(Area);
  Canvas.Pen.Color := FTheme.Accent;
  Canvas.Pen.Width := Scale96ToForm(2);
  Canvas.Rectangle(Area);
  Radius := Scale96ToForm(5);
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := FTheme.Accent;
  Canvas.FillRect(Types.Rect(Area.Right - Radius, Area.Bottom - Radius, Area.Right + Radius, Area.Bottom + Radius));
end;

procedure TPhotoCanvas.MoveFrame(X, Y: Integer);
begin
  X := EnsureRange(X, -FOriginal.Left, FPhoto.Width - FOriginal.Right);
  Y := EnsureRange(Y, -FOriginal.Top, FPhoto.Height - FOriginal.Bottom);
  FFrame := Types.Rect(FOriginal.Left + X, FOriginal.Top + Y, FOriginal.Right + X, FOriginal.Bottom + Y);
  Invalidate;
end;

procedure TPhotoCanvas.ResizeFrame(X, Y: Integer);
begin
  FFrame.Right := EnsureRange(X, FFrame.Left + 1, FPhoto.Width);
  FFrame.Bottom := EnsureRange(Y, FFrame.Top + 1, FPhoto.Height);
  Invalidate;
end;

procedure TPhotoCanvas.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Box: TRect;
  RX, RY: Integer;
begin
  inherited MouseDown(Button, Shift, X, Y);
  Box := PhotoBounds;
  if (Button <> mbLeft) or not Types.PtInRect(Box, Types.Point(X, Y)) then Exit;
  FStart := ToPhoto(X, Y);
  RX := Box.Left + MulDiv(FFrame.Right, Box.Width, FPhoto.Width);
  RY := Box.Top + MulDiv(FFrame.Bottom, Box.Height, FPhoto.Height);
  FOriginal := FFrame;
  if (Abs(X - RX) <= Scale96ToForm(11)) and (Abs(Y - RY) <= Scale96ToForm(11)) then FGesture := fgResize
  else if Types.PtInRect(FFrame, FStart) then FGesture := fgMove
  else FGesture := fgDraw;
  SetFocus;
  MouseCapture := True;
end;

procedure TPhotoCanvas.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  P: TPoint;
begin
  inherited MouseMove(Shift, X, Y);
  if FGesture = fgNone then Exit;
  P := ToPhoto(X, Y);
  case FGesture of
    fgMove: MoveFrame(P.X - FStart.X, P.Y - FStart.Y);
    fgResize: ResizeFrame(P.X, P.Y);
    fgDraw:
      begin
        if (P.X = FStart.X) or (P.Y = FStart.Y) then Exit;
        FFrame := Types.Rect(Min(P.X, FStart.X), Min(P.Y, FStart.Y), Max(P.X, FStart.X), Max(P.Y, FStart.Y));
        Invalidate;
      end;
  end;
end;

procedure TPhotoCanvas.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if (Button <> mbLeft) or (FGesture = fgNone) then Exit;
  MouseMove(Shift, X, Y);
  FGesture := fgNone;
  MouseCapture := False;
end;

procedure TPhotoCanvas.KeyDown(var Key: Word; Shift: TShiftState);
var
  X, Y, Step: Integer;
begin
  if FPhoto.BGRA <> nil then
  begin
    Step := Max(1, FPhoto.Width div 180);
    X := 0;
    Y := 0;
    case Key of
      VK_LEFT: X := -Step;
      VK_RIGHT: X := Step;
      VK_UP: Y := -Step;
      VK_DOWN: Y := Step;
    end;
    if (X <> 0) or (Y <> 0) then
    begin
      if ssShift in Shift then ResizeFrame(FFrame.Right + X, FFrame.Bottom + Y)
      else
      begin
        FOriginal := FFrame;
        MoveFrame(X, Y);
      end;
      Key := 0;
      Exit;
    end;
  end;
  inherited KeyDown(Key, Shift);
end;

constructor TSignatureScanTask.LoadPhoto(const Encoded: TBytes);
begin
  inherited Create(True);
  FSource := Encoded;
end;

constructor TSignatureScanTask.ScanFrame(const Original: TPixels; const Area: TRect; Sensitivity: Integer);
begin
  inherited Create(True);
  FPhoto := Original;
  Frame := Area;
  FLevel := Sensitivity;
end;

function TSignatureScanTask.Cancelled: Boolean;
begin
  Result := Terminated;
end;

procedure TSignatureScanTask.Execute;
begin
  InitWorker;
  try
    if FPhoto.BGRA = nil then Photo := PrepareSignaturePhoto(FSource, Frame, @Cancelled)
    else Image := ScanSignatureFrame(FPhoto, Frame, FLevel, @Cancelled);
  except
    on E: EPdfScanCancelled do Terminate;
    on E: Exception do Problem := E.Message;
  end;
end;

constructor TSignaturePhotoForm.CreateScan(AOwner: TForm; const Theme: TChromeTheme; const Source: TBytes);
var
  Footer: TPanel;
  Dark: Boolean;

  function Button(const Text: string; X, W: Integer; Style: TChromeButtonStyle;
    Handler: TNotifyEvent): TChromeButton;
  begin
    Result := TChromeButton.Create(Self);
    Result.Parent := Footer;
    Result.SetBounds(X, 40, W, 32);
    Result.Caption := Text;
    Result.AccessibleName := Text;
    Result.UseTheme(Theme);
    Result.Style := Style;
    Result.OnClick := Handler;
  end;

begin
  inherited CreateNew(AOwner);
  FSource := Source;
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  KeyPreview := True;
  Caption := 'Scan signature photo';
  ClientWidth := 700;
  ClientHeight := 506;
  Color := Theme.Surface;
  Font.Assign(AOwner.Font);
  Font.Color := Theme.Text;
  Dark := GetRValue(ColorToRGB(Theme.Surface)) < 128;
  OnCloseQuery := @CheckClose;
  FCanvas := TPhotoCanvas.Create(Self);
  FCanvas.Parent := Self;
  FCanvas.Align := alClient;
  FCanvas.FTheme := Theme;
  FCanvas.TabStop := True;
  FCanvas.AccessibleName := 'Signature photo frame. Use arrow keys to move and Shift plus arrows to resize.';
  Footer := TPanel.Create(Self);
  Footer.Parent := Self;
  Footer.SetBounds(0, ClientHeight - 86, ClientWidth, 86);
  Footer.Align := alBottom;
  Footer.Color := Theme.Surface;
  Footer.BevelOuter := bvNone;
  FStatus := TLabel.Create(Self);
  FStatus.Parent := Footer;
  FStatus.AutoSize := False;
  FStatus.SetBounds(14, 6, 670, 24);
  FStatus.AccessibleName := 'Signature scanning status';
  FLevelLabel := TLabel.Create(Self);
  FLevelLabel.Parent := Footer;
  FLevelLabel.SetBounds(14, 35, 125, 22);
  FLevel := TTrackBar.Create(Self);
  FLevel.Parent := Footer;
  FLevel.SetBounds(9, 55, 235, 25);
  FLevel.Max := 100;
  FLevel.Position := SignatureInkSensitivity;
  FLevel.TickStyle := tsNone;
  FLevel.AccessibleName := 'Ink sensitivity';
  FLevelLabel.FocusControl := FLevel;
  FLevel.OnChange := @LevelChanged;
  FLeft := Button('Rotate left', 254, 100, cbOutline, @Rotate);
  FRight := Button('Rotate right', 363, 100, cbOutline, @Rotate);
  FCancel := Button('Cancel', 486, 86, cbPlain, @Cancel);
  FApply := Button('Use scan', 582, 103, cbPrimary, @Confirm);
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 20;
  FTimer.OnTimer := @CheckTask;
  SetNativeTheme(FLevel, Dark);
  SetTitleTheme(Self, Dark);
  Refresh;
end;

destructor TSignaturePhotoForm.Destroy;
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

procedure TSignaturePhotoForm.DoShow;
begin
  inherited DoShow;
  if (FTask <> nil) or (FSource = nil) then Exit;
  FTask := TSignatureScanTask.LoadPhoto(FSource);
  FSource := nil;
  FTask.Start;
  FStatus.Caption := 'Finding the signature in the photo…';
  Refresh;
end;

procedure TSignaturePhotoForm.Refresh;
var
  Ready: Boolean;
begin
  Ready := (FTask = nil) and (FCanvas.FPhoto.BGRA <> nil);
  FCanvas.Enabled := Ready;
  FApply.Enabled := Ready;
  FLeft.Enabled := Ready;
  FRight.Enabled := Ready;
  FLevel.Enabled := Ready;
  FTimer.Enabled := FTask <> nil;
  LevelChanged(nil);
end;

procedure TSignaturePhotoForm.LevelChanged(Sender: TObject);
begin
  FLevelLabel.Caption := Format('Ink sensitivity (%d)', [FLevel.Position]);
end;

procedure TSignaturePhotoForm.Rotate(Sender: TObject);
begin
  RotateSignaturePhoto(FCanvas.FPhoto, FCanvas.FFrame, Sender = FRight);
  FCanvas.Invalidate;
end;

procedure TSignaturePhotoForm.Cancel(Sender: TObject);
begin
  if FTask = nil then ModalResult := mrCancel
  else
  begin
    FTask.Terminate;
    FStatus.Caption := 'Cancelling…';
  end;
end;

procedure TSignaturePhotoForm.CheckClose(Sender: TObject; var Allowed: Boolean);
begin
  Allowed := FTask = nil;
  if not Allowed then Cancel(Sender);
end;

procedure TSignaturePhotoForm.Confirm(Sender: TObject);
begin
  if not FApply.Enabled then Exit;
  FTask := TSignatureScanTask.ScanFrame(FCanvas.FPhoto, FCanvas.FFrame, FLevel.Position);
  FTask.Start;
  FStatus.Caption := 'Separating the ink from the paper…';
  Refresh;
  ActiveControl := FCancel;
end;

procedure TSignaturePhotoForm.CheckTask(Sender: TObject);
var
  Problem: string;
  Stopped: Boolean;
begin
  if (FTask = nil) or not FTask.Finished then Exit;
  FTask.WaitFor;
  Stopped := FTask.Cancelled;
  Problem := FTask.Problem;
  if not Stopped and (Problem = '') then
  begin
    if FTask.Photo.BGRA <> nil then
    begin
      FCanvas.FPhoto := FTask.Photo;
      FCanvas.FFrame := FTask.Frame;
      FCanvas.Invalidate;
    end;
    FImage := FTask.Image;
  end;
  FreeAndNil(FTask);
  Refresh;
  if Stopped then ModalResult := mrCancel
  else if Problem <> '' then FStatus.Caption := Problem
  else if Length(FImage) > 0 then ModalResult := mrOk
  else
  begin
    FStatus.Caption := 'Drag the frame or its bottom-right corner. Draw outside it to choose a new area.';
    ActiveControl := FCanvas;
  end;
end;

procedure TSignaturePhotoForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    Cancel(Self);
    Key := 0;
  end
  else inherited KeyDown(Key, Shift);
end;

function ScanSignatureDialog(AOwner: TForm; const Theme: TChromeTheme; const Source: TBytes;
  out Signature: TBytes): Boolean;
var
  Dialog: TSignaturePhotoForm;
begin
  Signature := nil;
  Dialog := TSignaturePhotoForm.CreateScan(AOwner, Theme, Source);
  try
    Result := Dialog.ShowModal = mrOk;
    if Result then Signature := Dialog.FImage;
  finally
    Dialog.Free;
  end;
end;

end.
