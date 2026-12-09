unit pcfillpanel;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Controls, Forms, StdCtrls, ExtCtrls, Graphics, fpjson,
  pcbase, pcfillmarks, pcchrome;

type
  TFillToolEvent = procedure(Sender: TObject; const Kind: string) of object;
  TFillItemEvent = procedure(Sender: TObject; const Operation: string; Values: TJSONObject) of object;

  TFillSignPanel = class(TDarkScrollContainer)
  private
    FBody: TPanel;
    FTools: array[0..7] of TChromeButton;
    FText: TMemo;
    FSize, FColor, FBorder, FDateFormat, FLanguage: TEdit;
    FBounds: array[0..3] of TEdit;
    FShape: TComboBox;
    FItems: TListBox;
    FRows: TPlacedFillMarks;
    FSelect, FApply, FMove, FLock, FDelete, FFlatten, FCancel: TChromeButton;
    FStatus: TStaticText;
    FPage: TLabel;
    FLabels: array of TLabel;
    FCanComment, FCanModify: Boolean;
    FPageNumber, FRevision: Integer;
    FSessionId: string;
    FOnTool: TFillToolEvent;
    FOnItem: TFillItemEvent;
    function Labelled(const CaptionText: string): TLabel;
    function Edit(const CaptionText: string): TEdit;
    function Button(const CaptionText: string; Handler: TNotifyEvent): TChromeButton;
    procedure ToolClick(Sender: TObject);
    procedure ItemClick(Sender: TObject);
    procedure SelectionChanged(Sender: TObject);
    function StyleValues: TJSONObject;
    function SelectedIndex: Integer;
    procedure FitControls;
  protected
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure ApplyTheme(const Theme: TChromeTheme);
    procedure LoadDefaults(Settings: TJSONObject);
    procedure ReloadDateSettings(Settings: TJSONObject);
    procedure SetItems(Page: Integer; const Rows: TPlacedFillMarks; CanComment, CanModify: Boolean;
      const SessionId: string = ''; Revision: Integer = -1);
    procedure SelectItem(const Id: string);
    procedure SetTool(const Kind: string);
    procedure Status(const MessageText: string);
    function Draft(const Kind: string): TJSONObject;
    procedure FocusText;
    property OnTool: TFillToolEvent read FOnTool write FOnTool;
    property OnItem: TFillItemEvent read FOnItem write FOnItem;
  end;

implementation

uses Math, LCLType, Windows;

procedure NotifyAccessibility(Event: DWORD; Wnd: HWND; ObjectId, ChildId: LongInt); stdcall;
  external 'user32.dll' name 'NotifyWinEvent';

const
  ToolKinds: array[0..7] of string = ('text', 'date', 'check', 'cross', 'dot', 'line', 'signature', 'initials');

resourcestring
  SText = 'Text';
  SDate = 'Date';
  SCheck = 'Check';
  SCross = 'Cross';
  SDot = 'Dot';
  SLine = 'Line';
  SSignature = 'Signature';
  SInitials = 'Initials';
  SContent = 'Text to place or edit';
  SSize = 'Size (pt)';
  SColour = 'Colour (#RRGGBB)';
  SBorder = 'Border (pt)';
  SShape = 'Border shape';
  SDateFormat = 'Date pattern';
  SLanguage = 'Date language';
  SSelect = 'Select on page';
  SApply = 'Apply text';
  SMove = 'Apply bounds';
  SLock = 'Lock item';
  SUnlock = 'Unlock item';
  SDelete = 'Delete item';
  SFlatten = 'Flatten all items';
  SCancel = 'Cancel placement';
  SLeft = 'Left (pt)';
  STop = 'Top (pt)';
  SWidth = 'Width (pt)';
  SHeight = 'Height (pt)';
  SPlaced = 'Placed items on page %d';
  SReady = 'Choose a tool, then click the page or press Enter. Select a placed item below to edit it.';

constructor TFillSignPanel.Create(AOwner: TComponent);
var
  I: Integer;
  Captions: array[0..7] of string;
begin
  inherited Create(AOwner);
  if AOwner is TWinControl then Parent := TWinControl(AOwner);
  BorderStyle := bsNone;
  HorzScrollBar.Visible := False;
  VertScrollBar.Tracking := True;
  FBody := TPanel.Create(Self);
  FBody.Parent := Self;
  FBody.BevelOuter := bvNone;
  Captions[0] := SText; Captions[1] := SDate; Captions[2] := SCheck; Captions[3] := SCross;
  Captions[4] := SDot; Captions[5] := SLine; Captions[6] := SSignature; Captions[7] := SInitials;
  for I := 0 to High(FTools) do
  begin
    FTools[I] := Button(Captions[I], @ToolClick);
    FTools[I].Tag := I;
    FTools[I].Style := cbMode;
  end;
  Labelled(SContent);
  FText := TMemo.Create(Self);
  FText.Parent := FBody;
  if AccessibilityReady(FText) then FText.AccessibleName := SContent;
  FText.MaxLength := 8192;
  FText.ScrollBars := ssVertical;
  FText.WantTabs := False;
  FSize := Edit(SSize);
  FColor := Edit(SColour);
  FBorder := Edit(SBorder);
  Labelled(SShape);
  FShape := TComboBox.Create(Self);
  FShape.Parent := FBody;
  FShape.Style := csDropDownList;
  if AccessibilityReady(FShape) then FShape.AccessibleName := SShape;
  FShape.Items.AddStrings(['rectangle', 'oval', 'circle']);
  FShape.ItemIndex := 0;
  FDateFormat := Edit(SDateFormat);
  FLanguage := Edit(SLanguage);
  FPage := Labelled(Format(SPlaced, [1]));
  FItems := TListBox.Create(Self);
  FItems.Parent := FBody;
  if AccessibilityReady(FItems) then FItems.AccessibleName := FPage.Caption;
  FItems.OnClick := @SelectionChanged;
  FSelect := Button(SSelect, @ItemClick);
  FApply := Button(SApply, @ItemClick);
  FLock := Button(SLock, @ItemClick);
  FDelete := Button(SDelete, @ItemClick);
  FBounds[0] := Edit(SLeft); FBounds[1] := Edit(STop);
  FBounds[2] := Edit(SWidth); FBounds[3] := Edit(SHeight);
  FMove := Button(SMove, @ItemClick);
  FFlatten := Button(SFlatten, @ItemClick);
  FCancel := Button(SCancel, @ItemClick);
  FStatus := TStaticText.Create(Self);
  FStatus.Parent := FBody;
  FStatus.Caption := SReady;
  if AccessibilityReady(FStatus) then FStatus.AccessibleName := SReady;
  FStatus.AutoSize := False;
  LoadDefaults(nil);
  SetItems(1, nil, False, False);
end;

function TFillSignPanel.Labelled(const CaptionText: string): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := FBody;
  Result.Caption := CaptionText;
  if AccessibilityReady(Result) then Result.AccessibleName := CaptionText;
  Result.AutoSize := False;
  Insert(Result, FLabels, Length(FLabels));
end;

function TFillSignPanel.Edit(const CaptionText: string): TEdit;
begin
  Labelled(CaptionText);
  Result := TEdit.Create(Self);
  Result.Parent := FBody;
  if AccessibilityReady(Result) then Result.AccessibleName := CaptionText;
  Result.MaxLength := 120;
end;

function TFillSignPanel.Button(const CaptionText: string; Handler: TNotifyEvent): TChromeButton;
begin
  Result := TChromeButton.Create(Self);
  Result.Parent := FBody;
  Result.Caption := CaptionText;
  if AccessibilityReady(Result) then Result.AccessibleName := CaptionText;
  Result.Style := cbOutline;
  Result.OnClick := Handler;
end;

procedure TFillSignPanel.LoadDefaults(Settings: TJSONObject);
begin
  FSize.Text := '10'; FColor.Text := '#000000'; FBorder.Text := '0';
  FDateFormat.Text := 'm/d/yyyy'; FLanguage.Text := 'auto';
  if Settings = nil then Exit;
  FSize.Text := FloatToStr(Settings.Get('fill_text_size', 10.0));
  FColor.Text := Settings.Get('fill_text_color', '#000000');
  FBorder.Text := FloatToStr(Settings.Get('fill_border', 0.0));
  FShape.ItemIndex := FShape.Items.IndexOf(Settings.Get('fill_border_shape', 'rectangle'));
  if FShape.ItemIndex < 0 then FShape.ItemIndex := 0;
  ReloadDateSettings(Settings);
end;

procedure TFillSignPanel.ReloadDateSettings(Settings: TJSONObject);
begin
  if Settings = nil then Exit;
  FDateFormat.Text := Settings.Get('fill_date_format', 'm/d/yyyy');
  FLanguage.Text := Settings.Get('fill_date_language', 'auto');
end;

procedure TFillSignPanel.FitControls;
var
  G, W, Half, Y, I, LabelAt: Integer;
  procedure Full(Control: TControl; Height96: Integer);
  begin
    Control.SetBounds(G, Y, W, Scale96ToForm(Height96));
    Inc(Y, Scale96ToForm(Height96 + 5));
  end;
  procedure Pair(A, B: TControl; Height96: Integer; KeepColumns: Boolean = False);
  begin
    if (W < Scale96ToForm(260)) and not KeepColumns then
    begin
      Full(A, Height96);
      Full(B, Height96);
      Exit;
    end;
    A.SetBounds(G, Y, Half, Scale96ToForm(Height96));
    B.SetBounds(G + Half + G, Y, W - Half - G, Scale96ToForm(Height96));
    Inc(Y, Scale96ToForm(Height96 + 5));
  end;
  procedure LabelPair(A, B: TControl);
  begin
    if W < Scale96ToForm(260) then
    begin
      Full(FLabels[LabelAt], 20);
      Full(A, 28);
      Full(FLabels[LabelAt + 1], 20);
      Full(B, 28);
    end
    else
    begin
      Pair(FLabels[LabelAt], FLabels[LabelAt + 1], 20);
      Pair(A, B, 28);
    end;
    Inc(LabelAt, 2);
  end;
begin
  if FStatus = nil then Exit;
  G := Scale96ToForm(8);
  W := Max(1, ClientWidth - 2 * G - Scale96ToForm(4));
  Half := (W - G) div 2;
  Y := G;
  for I := 0 to 3 do Pair(FTools[I * 2], FTools[I * 2 + 1], 32, True);
  Full(FLabels[0], 20);
  Full(FText, 62);
  LabelAt := 1;
  LabelPair(FSize, FColor);
  LabelPair(FBorder, FShape);
  LabelPair(FDateFormat, FLanguage);
  Full(FPage, 22);
  Full(FItems, 88);
  Pair(FSelect, FApply, 32);
  Pair(FLock, FDelete, 32);
  LabelAt := 8;
  LabelPair(FBounds[0], FBounds[1]);
  LabelPair(FBounds[2], FBounds[3]);
  Full(FMove, 32);
  Full(FFlatten, 32);
  Full(FCancel, 32);
  Full(FStatus, 72);
  FBody.SetBounds(0, 0, ClientWidth, Y);
end;

procedure TFillSignPanel.Resize;
begin
  inherited Resize;
  FitControls;
end;

procedure TFillSignPanel.ApplyTheme(const Theme: TChromeTheme);
var
  I: Integer;
  C: TControl;
begin
  UseTheme(Theme);
  Color := Theme.Surface;
  FBody.Color := Theme.Surface;
  Font.Color := Theme.Text;
  for I := 0 to FBody.ControlCount - 1 do
  begin
    C := FBody.Controls[I];
    if C is TChromeButton then TChromeButton(C).UseTheme(Theme)
    else if C is TEdit then begin TEdit(C).Color := Theme.Surface; TEdit(C).Font.Color := Theme.Text; end
    else if C is TMemo then begin TMemo(C).Color := Theme.Surface; TMemo(C).Font.Color := Theme.Text; end
    else if C is TListBox then begin TListBox(C).Color := Theme.Surface; TListBox(C).Font.Color := Theme.Text; end
    else if C is TComboBox then begin TComboBox(C).Color := Theme.Surface; TComboBox(C).Font.Color := Theme.Text; end;
  end;
  FitControls;
end;

function TFillSignPanel.SelectedIndex: Integer;
begin
  Result := FItems.ItemIndex;
  if (Result < 0) or (Result >= Length(FRows)) then Result := -1;
end;

procedure TFillSignPanel.SelectionChanged(Sender: TObject);
var
  I: Integer;
  M: TPlacedFillMark;
begin
  I := SelectedIndex;
  if I >= 0 then
  begin
    M := FRows[I];
    FText.Text := M.Text;
    if M.Editable then
    begin
      FSize.Text := FloatToStr(M.FontSize); FColor.Text := '#' + IntToHex(M.Color, 6);
      FBorder.Text := FloatToStr(M.Border);
      FShape.ItemIndex := FShape.Items.IndexOf(M.BorderShape);
    end;
    FBounds[0].Text := FloatToStr(M.Box.Left); FBounds[1].Text := FloatToStr(M.Box.Bottom);
    FBounds[2].Text := FloatToStr(M.Box.Right - M.Box.Left);
    FBounds[3].Text := FloatToStr(M.Box.Top - M.Box.Bottom);
  end
  else M := Default(TPlacedFillMark);
  FSelect.Enabled := (I >= 0) and not M.Locked and FCanComment;
  FApply.Enabled := (I >= 0) and M.Editable and not M.Locked and FCanComment;
  FMove.Enabled := (I >= 0) and not M.Locked and FCanComment;
  FDelete.Enabled := FMove.Enabled;
  FLock.Enabled := (I >= 0) and FCanComment;
  if M.Locked then FLock.Caption := SUnlock else FLock.Caption := SLock;
  if AccessibilityReady(FLock) then FLock.AccessibleName := FLock.Caption;
end;

procedure TFillSignPanel.SetItems(Page: Integer; const Rows: TPlacedFillMarks; CanComment, CanModify: Boolean;
  const SessionId: string; Revision: Integer);
var
  Id, LabelText: string;
  I: Integer;
begin
  Id := '';
  I := SelectedIndex;
  if I >= 0 then Id := FRows[I].Id;
  FRows := Rows;
  FPageNumber := Page;
  FSessionId := SessionId;
  FRevision := Revision;
  FCanComment := CanComment; FCanModify := CanModify;
  FItems.Items.BeginUpdate;
  try
    FItems.Clear;
    for I := 0 to High(FRows) do
    begin
      LabelText := FRows[I].Kind;
      if FRows[I].Text <> '' then LabelText := LabelText + ': ' + StringReplace(FRows[I].Text, #10, ' ', [rfReplaceAll]);
      if FRows[I].Locked then LabelText := LabelText + ' [locked]';
      FItems.Items.Add(LabelText);
    end;
  finally FItems.Items.EndUpdate; end;
  FPage.Caption := Format(SPlaced, [Page]);
  if AccessibilityReady(FItems) then FItems.AccessibleName := FPage.Caption;
  for I := 0 to High(FTools) do FTools[I].Enabled := CanComment;
  FFlatten.Enabled := CanModify;
  SelectItem(Id);
end;

procedure TFillSignPanel.SelectItem(const Id: string);
var
  I: Integer;
begin
  FItems.ItemIndex := -1;
  for I := 0 to High(FRows) do
    if FRows[I].Id = Id then begin FItems.ItemIndex := I; Break; end;
  SelectionChanged(nil);
end;

function TFillSignPanel.StyleValues: TJSONObject;
var
  Size, Border: Double;
  RGB: LongWord;
  Value: string;
begin
  if not TryStrToFloat(FSize.Text, Size) or not TryStrToFloat(FBorder.Text, Border) or
    IsNan(Size) or IsNan(Border) or (Size < 4) or (Size > 300) or (Border < 0) or (Border > 12) then
    raise EPdf.Create('Text size must be 4–300 pt and border width must be 0–12 pt');
  Value := Trim(FColor.Text);
  if (Length(Value) <> 7) or (Value[1] <> '#') or not TryStrToDWord('$' + Copy(Value, 2, 6), RGB) then
    raise EPdf.Create('Enter a colour as #RRGGBB');
  if (FShape.ItemIndex < 0) or ((FShape.Text <> 'rectangle') and (Border = 0)) then
    raise EPdf.Create('Choose a border width for an oval or circle');
  Result := TJSONObject.Create(['text', FText.Text, 'font_size', Size, 'color', Value,
    'border', Border, 'border_shape', FShape.Text]);
end;

function TFillSignPanel.Draft(const Kind: string): TJSONObject;
begin
  if (Kind = 'text') or (Kind = 'date') then
  begin
    Result := StyleValues;
    if Kind = 'date' then
    begin
      Result.Delete('text');
      Result.Add('format', FDateFormat.Text);
      Result.Add('language', FLanguage.Text);
    end
    else if Trim(FText.Text) = '' then
    begin
      Result.Free;
      raise EPdf.Create('Enter the text to place');
    end;
  end
  else Result := TJSONObject.Create;
end;

procedure TFillSignPanel.ToolClick(Sender: TObject);
begin
  try
    if Assigned(FOnTool) then FOnTool(Self, ToolKinds[TControl(Sender).Tag]);
  except on E: Exception do begin Status(E.Message); FocusText; end; end;
end;

procedure TFillSignPanel.ItemClick(Sender: TObject);
var
  Values: TJSONObject;
  Operation: string;
  I: Integer;
  Numbers: array[0..3] of Double;
begin
  Values := nil;
  try
    try
      Operation := '';
      I := SelectedIndex;
      if Sender = FFlatten then Operation := 'flatten'
      else if Sender = FCancel then Operation := 'cancel'
      else
      begin
        if I < 0 then raise EPdf.Create('Select a placed item');
        Values := TJSONObject.Create(['id', FRows[I].Id]);
        if Sender = FSelect then Operation := 'select'
        else if Sender = FApply then
        begin
          Values.Free;
          Values := nil;
          Values := StyleValues;
          Values.Add('id', FRows[I].Id);
          Operation := 'edit';
        end
        else if Sender = FLock then
        begin Operation := 'lock'; Values.Add('locked', not FRows[I].Locked); end
        else if Sender = FDelete then Operation := 'delete'
        else if Sender = FMove then
        begin
          for I := 0 to 3 do
            if not TryStrToFloat(FBounds[I].Text, Numbers[I]) or IsNan(Numbers[I]) or IsInfinite(Numbers[I]) then
              raise EPdf.Create('Enter finite bounds in points');
          if (Numbers[2] <= 0) or (Numbers[3] <= 0) then raise EPdf.Create('Width and height must be positive');
          Values.Add('rect', TJSONArray.Create([Numbers[0], Numbers[1], Numbers[0]+Numbers[2], Numbers[1]+Numbers[3]]));
          Operation := 'move';
        end;
      end;
      if Values = nil then Values := TJSONObject.Create;
      Values.Add('page', FPageNumber);
      Values.Add('session', FSessionId);
      Values.Add('revision', FRevision);
      if (Operation <> '') and Assigned(FOnItem) then FOnItem(Self, Operation, Values);
    except on E: Exception do Status(E.Message); end;
  finally Values.Free; end;
end;

procedure TFillSignPanel.SetTool(const Kind: string);
var
  I: Integer;
begin
  for I := 0 to High(FTools) do FTools[I].Selected := ToolKinds[I] = Kind;
end;

procedure TFillSignPanel.Status(const MessageText: string);
begin
  FStatus.Caption := MessageText;
  if AccessibilityReady(FStatus) then
  begin
    FStatus.AccessibleName := MessageText;
    FStatus.AccessibleValue := MessageText;
    if FStatus.HandleAllocated then NotifyAccessibility($8019, FStatus.Handle, -4, 0);
  end;
end;

procedure TFillSignPanel.FocusText;
begin
  if FText.CanFocus then FText.SetFocus;
end;

end.
