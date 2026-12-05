unit pcfilldialog;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Forms, fpjson, pcchrome;

function PrepareSignature(Owner: TForm; Initials: Boolean; Saved: TJSONData; const Theme: TChromeTheme;
  out Draft: TJSONObject): TModalResult;

implementation

uses Classes, SysUtils, Types, Math, Windows, Controls, Graphics, ExtCtrls, StdCtrls, Dialogs,
  LCLType, Base64, pcbase, pcedits, pcfillmarks, pcraster, pcdialogs, pcsignaturephoto, pcsignatureview;

const
  PadWidth = 534;
  PadHeight = 130;
  StoredImageSide = 600;

type
  TSignatureMode = (smType, smDraw, smImage, smScan);
  TSignaturePad = class(TCustomControl)
  private
    FTheme: TChromeTheme;
    FMode: TSignatureMode;
    FName: string;
    FStrokes: TSignatureStrokes;
    FImage, FScan: TPixels;
    FInStroke: Boolean;
    FOnChanged: TNotifyEvent;
    procedure AddPoint(X, Y: Integer);
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  end;

  TSignatureDialog = class(TForm)
  private
    FTheme: TChromeTheme;
    FPad: TSignaturePad;
    FName: TEdit;
    FImageData, FScanData: string;
    FPhotoSource: TBytes;
    FInfo, FError: TLabel;
    FModes: array[TSignatureMode] of TChromeButton;
    FUndo, FClear, FBrowse, FPlace: TChromeButton;
    FChoosePhoto, FPhotoPath, FAdjustPhoto: TChromeButton;
    FRemember: TCheckBox;
    procedure ChangeMode(Sender: TObject);
    procedure Changed(Sender: TObject);
    procedure Browse(Sender: TObject);
    procedure ScanPhoto(Sender: TObject);
    procedure Clear(Sender: TObject);
    procedure Undo(Sender: TObject);
    procedure Accept(Sender: TObject);
    procedure Cancel(Sender: TObject);
    procedure Remove(Sender: TObject);
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor CreateDialog(AOwner: TForm; Initials: Boolean; Saved: TJSONData; const Theme: TChromeTheme);
    function Draft: TJSONObject;
  end;

procedure TSignaturePad.Paint;
var
  P: TPdfPoint;
  Ink: TPdfPoints;
  I, X, Y, FontPixels: Integer;
  Factor: Double;
  Bounds: TRect;
  Bitmap: Windows.TBitmapInfo;
  Picture: TPixels;
begin
  Canvas.Brush.Color := clWhite;
  Canvas.FillRect(ClientRect);
  Canvas.Pen.Color := FTheme.Border;
  Canvas.Brush.Style := bsClear;
  Canvas.Rectangle(ClientRect);
  Canvas.Brush.Style := bsSolid;
  Canvas.Font.Assign(Font);
  Canvas.Font.Color := clBlack;
  case FMode of
    smType:
      begin
        Canvas.Font.Name := 'Segoe Script';
        FontPixels := 48;
        repeat
          Canvas.Font.Height := -FontPixels;
          if Canvas.TextWidth(FName) < Width - 32 then Break;
          Dec(FontPixels, 2);
        until FontPixels <= 14;
        DrawChromeText(Canvas, Types.Rect(16, 0, Width - 16, Height), FName, clBlack, taCenter);
      end;
    smDraw:
      begin
        Canvas.Pen.Width := 2;
        Canvas.Pen.Color := clBlack;
        for Ink in FStrokes do
          for I := 0 to High(Ink) do
          begin
            P := Ink[I];
            X := Round(P.X * ClientWidth);
            Y := Round(P.Y * ClientHeight);
            if I = 0 then
            begin
              Canvas.Pixels[X, Y] := clBlack;
              Canvas.MoveTo(X, Y);
            end
            else Canvas.LineTo(X, Y);
          end;
      end;
    smImage, smScan:
      begin
        if FMode = smScan then Picture := FScan else Picture := FImage;
        if Picture.Width <= 0 then Exit;
        Factor := Math.Min((ClientWidth - 32) / Picture.Width, (ClientHeight - 24) / Picture.Height);
        X := Max(1, Round(Picture.Width * Factor));
        Y := Max(1, Round(Picture.Height * Factor));
        Bounds := BoundsRect;
        Bitmap := Default(Windows.TBitmapInfo);
        Bitmap.bmiHeader.biSize := SizeOf(Bitmap.bmiHeader);
        Bitmap.bmiHeader.biWidth := Picture.Width;
        Bitmap.bmiHeader.biHeight := -Picture.Height;
        Bitmap.bmiHeader.biPlanes := 1;
        Bitmap.bmiHeader.biBitCount := 32;
        SetStretchBltMode(Canvas.Handle, HALFTONE);
        Windows.StretchDIBits(Canvas.Handle, (Bounds.Width - X) div 2, (Bounds.Height - Y) div 2, X, Y,
          0, 0, Picture.Width, Picture.Height, Pointer(Picture.BGRA), Bitmap, DIB_RGB_COLORS, SRCCOPY);
      end;
  end;
end;

procedure TSignaturePad.AddPoint(X, Y: Integer);
var
  P: TPdfPoint;
  Stroke, Count: Integer;
begin
  if not FInStroke or (ClientWidth < 1) or (ClientHeight < 1) then Exit;
  Stroke := High(FStrokes);
  Count := Length(FStrokes[Stroke]);
  if Count >= 400 then Exit;
  P.X := EnsureRange(X, 2, ClientWidth - 3) / ClientWidth;
  P.Y := EnsureRange(Y, 2, ClientHeight - 3) / ClientHeight;
  if (Count > 0) and (Abs(FStrokes[Stroke][Count - 1].X - P.X) * ClientWidth +
    Abs(FStrokes[Stroke][Count - 1].Y - P.Y) * ClientHeight < 2) then Exit;
  Insert(P, FStrokes[Stroke], Count);
  Invalidate;
end;

procedure TSignaturePad.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (FMode <> smDraw) or (Button <> mbLeft) or (Length(FStrokes) >= 15) then Exit;
  if CanFocus then SetFocus;
  SetLength(FStrokes, Length(FStrokes) + 1);
  FInStroke := True;
  MouseCapture := True;
  AddPoint(X, Y);
end;

procedure TSignaturePad.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseMove(Shift, X, Y);
  AddPoint(X, Y);
end;

procedure TSignaturePad.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if not FInStroke or (Button <> mbLeft) then Exit;
  AddPoint(X, Y);
  FInStroke := False;
  MouseCapture := False;
  if Assigned(FOnChanged) then FOnChanged(Self);
end;

function WhitePreview(const Image: TPixels): TPixels;
var
  I, C, Opacity: Integer;
begin
  Result := Image;
  Result.BGRA := Copy(Image.BGRA);
  for I := 0 to Image.Width * Image.Height - 1 do
  begin
    Opacity := Image.BGRA[I * 4 + 3];
    for C := 0 to 2 do Result.BGRA[I * 4 + C] := (Image.BGRA[I * 4 + C] * Opacity + 255 * (255 - Opacity) + 127) div 255;
    Result.BGRA[I * 4 + 3] := 255;
  end;
end;

constructor TSignatureDialog.CreateDialog(AOwner: TForm; Initials: Boolean; Saved: TJSONData; const Theme: TChromeTheme);
const
  Labels: array[TSignatureMode] of string = ('Type', 'Draw', 'Image', 'Scan');
var
  Mode, StartingMode: TSignatureMode;
  Heading: TLabel;
  Source: TJSONObject;
  Strokes, Stroke, Point: TJSONArray;
  I, J: Integer;

  function Button(const Text: string; X, Y, W: Integer;
    Action: TNotifyEvent; Style: TChromeButtonStyle = cbOutline): TChromeButton;
  begin
    Result := TChromeButton.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(X, Y, W, 33);
    Result.Caption := Text;
    Result.AccessibleName := Text;
    Result.UseTheme(Theme);
    Result.Style := Style;
    Result.OnClick := Action;
  end;

  function LabelAt(const Text: string; X, Y: Integer): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Self;
    Result.Caption := Text;
    Result.Font.Color := Theme.Text;
    Result.Left := X;
    Result.Top := Y;
  end;

begin
  inherited CreateNew(AOwner);
  FTheme := Theme;
  if Initials then Caption := 'Initials' else Caption := 'Signature';
  ClientWidth := 570;
  ClientHeight := 380;
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  KeyPreview := True;
  Color := Theme.Surface;
  Font.Assign(AOwner.Font);
  Font.Color := Theme.Text;
  Heading := LabelAt(Caption, 18, 14);
  Heading.Font.Height := -22;
  Heading.Font.Style := [fsBold];
  for Mode := Low(TSignatureMode) to High(TSignatureMode) do
  begin
    FModes[Mode] := Button(Labels[Mode], 18 + Ord(Mode) * 92, 50, 84, @ChangeMode, cbMode);
    FModes[Mode].Tag := Ord(Mode);
  end;
  FInfo := LabelAt('', 18, 95);
  FName := TEdit.Create(Self);
  FName.Parent := Self;
  FName.SetBounds(18, 116, 534, 27);
  FName.Color := Theme.Surface;
  FName.Font.Color := Theme.Text;
  FName.AccessibleName := 'Signature text';
  FName.MaxLength := 256;
  FName.OnChange := @Changed;
  FPad := TSignaturePad.Create(Self);
  FPad.Parent := Self;
  FPad.SetBounds(18, 160, PadWidth, PadHeight);
  FPad.FTheme := Theme;
  FPad.AccessibleName := 'Signature preview';
  FPad.FOnChanged := @Changed;
  FUndo := Button('Undo stroke', 18, 116, 107, @Undo);
  FClear := Button('Clear drawing', 134, 116, 120, @Clear);
  FBrowse := Button('Choose image…', 18, 116, 145, @Browse);
  FChoosePhoto := Button('Choose photo…', 18, 116, 145, @ScanPhoto);
  FPhotoPath := Button('Enter photo path…', 172, 116, 145, @ScanPhoto);
  FAdjustPhoto := Button('Adjust photo…', 326, 116, 145, @ScanPhoto);
  FRemember := TCheckBox.Create(Self);
  FRemember.Parent := Self;
  FRemember.SetBounds(18, 341, 180, 30);
  FRemember.Caption := 'Remember this signature';
  if Initials then FRemember.Caption := 'Remember these initials';
  FRemember.AccessibleName := FRemember.Caption;
  FRemember.Font.Color := Theme.Text;
  FRemember.Checked := Saved <> nil;
  if Saved <> nil then Button('Remove saved', 205, 338, 119, @Remove);
  Button('Cancel', 327, 338, 89, @Cancel);
  FPlace := Button('Use signature', 425, 338, 127, @Accept, cbPrimary);
  if Initials then FPlace.Caption := 'Use initials';
  FPlace.AccessibleName := FPlace.Caption;
  FError := LabelAt('', 18, 302);
  FError.AutoSize := False;
  FError.SetBounds(18, 302, 534, 34);
  FError.WordWrap := True;
  FError.AccessibleName := 'Signature status';
  StartingMode := smType;
  if (Saved <> nil) and (Saved.JSONType = jtObject) then
  begin
    Source := TJSONObject(Saved);
    if Source.Find('image_data') <> nil then
    begin
      FImageData := Source.Strings['image_data'];
      FPad.FImage := WhitePreview(ReadSignatureImage(StringBytes(DecodeStringBase64(FImageData, True)), StoredImageSide));
      StartingMode := smImage;
    end
    else if Source.Find('strokes') <> nil then
    begin
      Strokes := Source.Arrays['strokes'];
      if Strokes.Count > 15 then raise EPdf.Create('The saved signature has too many strokes');
      SetLength(FPad.FStrokes, Strokes.Count);
      for I := 0 to Strokes.Count - 1 do
      begin
        Stroke := TJSONArray(Strokes[I]);
        if Stroke.Count > 400 then raise EPdf.Create('The saved signature has too many points');
        SetLength(FPad.FStrokes[I], Stroke.Count);
        for J := 0 to Stroke.Count - 1 do
        begin
          Point := TJSONArray(Stroke[J]);
          FPad.FStrokes[I][J].X := Point.Floats[0] / PadWidth;
          FPad.FStrokes[I][J].Y := Point.Floats[1] / PadHeight;
        end;
      end;
      StartingMode := smDraw;
    end
    else FName.Text := Source.Get('text', '');
  end;
  ChangeMode(FModes[StartingMode]);
end;

procedure TSignatureDialog.ChangeMode(Sender: TObject);
var
  Mode: TSignatureMode;
begin
  FPad.FMode := TSignatureMode(TComponent(Sender).Tag);
  for Mode := Low(TSignatureMode) to High(TSignatureMode) do FModes[Mode].Selected := Mode = FPad.FMode;
  FName.Visible := FPad.FMode = smType;
  FUndo.Visible := FPad.FMode = smDraw;
  FClear.Visible := FUndo.Visible;
  FBrowse.Visible := FPad.FMode = smImage;
  FChoosePhoto.Visible := FPad.FMode = smScan;
  FPhotoPath.Visible := FChoosePhoto.Visible;
  FAdjustPhoto.Visible := FChoosePhoto.Visible;
  FPad.TabStop := FPad.FMode = smDraw;
  case FPad.FMode of
    smType: FInfo.Caption := 'Enter your name or initials';
    smDraw: FInfo.Caption := 'Draw in the box. Ctrl+Z takes back the last stroke.';
    smImage: FInfo.Caption := 'Choose a PNG or JPEG image of your signature';
    smScan: FInfo.Caption := 'Choose a photo of a signature on paper';
  end;
  Changed(Self);
  if FName.Visible then ActiveControl := FName
  else if FBrowse.Visible then ActiveControl := FBrowse
  else if FChoosePhoto.Visible then ActiveControl := FChoosePhoto
  else ActiveControl := FPad;
end;

procedure TSignatureDialog.Changed(Sender: TObject);
var
  Stroke: TPdfPoints;
  Count: Integer;
begin
  if FPad = nil then Exit;
  FPad.FName := FName.Text;
  FPad.Invalidate;
  if FPlace = nil then Exit;
  Count := 0;
  for Stroke in FPad.FStrokes do Inc(Count, Length(Stroke));
  case FPad.FMode of
    smType: FPlace.Enabled := Trim(FName.Text) <> '';
    smDraw: FPlace.Enabled := Count > 1;
    smImage: FPlace.Enabled := FPad.FImage.Width > 0;
    smScan: FPlace.Enabled := FPad.FScan.Width > 0;
  end;
  FAdjustPhoto.Enabled := Length(FPhotoSource) > 0;
  FUndo.Enabled := Count > 0;
  FClear.Enabled := Count > 0;
  FError.Caption := '';
end;

procedure TSignatureDialog.ScanPhoto(Sender: TObject);
var
  Picker: TOpenDialog;
  Source, Ink: TBytes;
  Fields: TDialogFields;
  Path: string;
begin
  try
    Source := FPhotoSource;
    if Sender <> FAdjustPhoto then
    begin
      if Sender = FPhotoPath then
      begin
        Fields := TDialogFields.Create(Field('Photo path', ''));
        if not EditFields(Self, 'Open signature photo', Fields, 'Open photo') then Exit;
        Path := Trim(Fields[0].Value);
      end
      else
      begin
        Picker := TOpenDialog.Create(Self);
        try
          Picker.Title := 'Open signature photo';
          Picker.Filter := 'Signature photos|*.png;*.jpg;*.jpeg';
          Picker.Options := [ofFileMustExist, ofPathMustExist, ofNoChangeDir];
          if not Picker.Execute then Exit;
          Path := Picker.FileName;
        finally
          Picker.Free;
        end;
      end;
      Source := ReadBytes(Path, SignaturePhotoBytes);
    end;
    if not ScanSignatureDialog(Self, FTheme, Source, Ink) then Exit;
    FPad.FScan := WhitePreview(ReadSignatureImage(Ink, StoredImageSide));
    FScanData := EncodeStringBase64(BytesString(Ink));
    FPhotoSource := Source;
    Changed(Self);
    ActiveControl := FPlace;
  except
    on E: Exception do FError.Caption := E.Message;
  end;
end;

procedure TSignatureDialog.Browse(Sender: TObject);
var
  Dialog: TOpenDialog;
  Image: TPixels;
begin
  Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := 'Signature images|*.png;*.jpg;*.jpeg';
    Dialog.Options := [ofFileMustExist, ofPathMustExist, ofNoChangeDir];
    if Dialog.Execute then
      try
        Image := ReadSignatureImage(ReadBytes(Dialog.FileName, 4 * 1024 * 1024), StoredImageSide);
        FImageData := EncodeStringBase64(BytesString(EncodeRaster(Image, 'png', True)));
        FPad.FImage := WhitePreview(Image);
        Changed(Self);
      except
        on E: Exception do FError.Caption := E.Message;
      end;
  finally
    Dialog.Free;
  end;
end;

procedure TSignatureDialog.Clear(Sender: TObject);
begin
  FPad.FStrokes := nil;
  Changed(Self);
end;

procedure TSignatureDialog.Undo(Sender: TObject);
begin
  if Length(FPad.FStrokes) = 0 then Exit;
  SetLength(FPad.FStrokes, Length(FPad.FStrokes) - 1);
  Changed(Self);
end;

procedure TSignatureDialog.Accept(Sender: TObject);
begin
  if FPlace.Enabled then ModalResult := mrOk;
end;

procedure TSignatureDialog.Cancel(Sender: TObject);
begin
  ModalResult := mrCancel;
end;

procedure TSignatureDialog.Remove(Sender: TObject);
begin
  ModalResult := mrAbort;
end;

procedure TSignatureDialog.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_Z) and (ssCtrl in Shift) and (FPad.FMode = smDraw) then
  begin
    Undo(Self);
    Key := 0;
  end
  else if Key = VK_ESCAPE then
  begin
    Cancel(Self);
    Key := 0;
  end
  else if (Key = VK_RETURN) and (ActiveControl = FName) then
  begin
    Accept(Self);
    Key := 0;
  end
  else inherited KeyDown(Key, Shift);
end;

function TSignatureDialog.Draft: TJSONObject;
var
  Strokes, Stroke: TJSONArray;
  Ink: TPdfPoints;
  P: TPdfPoint;
begin
  Result := TJSONObject.Create;
  try
    case FPad.FMode of
      smType: Result.Add('text', FName.Text);
      smDraw:
        begin
          Strokes := TJSONArray.Create;
          Result.Add('strokes', Strokes);
          for Ink in FPad.FStrokes do
          begin
            Stroke := TJSONArray.Create;
            Strokes.Add(Stroke);
            for P in Ink do Stroke.Add(TJSONArray.Create([P.X * PadWidth, P.Y * PadHeight]));
          end;
        end;
      smImage: Result.Add('image_data', FImageData);
      smScan: Result.Add('image_data', FScanData);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function PrepareSignature(Owner: TForm; Initials: Boolean; Saved: TJSONData; const Theme: TChromeTheme;
  out Draft: TJSONObject): TModalResult;
var
  Dialog: TSignatureDialog;
begin
  Draft := nil;
  Dialog := TSignatureDialog.CreateDialog(Owner, Initials, Saved, Theme);
  try
    Result := Dialog.ShowModal;
    if Result <> mrOk then Exit;
    Draft := Dialog.Draft;
    if Dialog.FRemember.Checked then Draft.Add('remember', True);
  finally
    Dialog.Free;
  end;
end;

end.
