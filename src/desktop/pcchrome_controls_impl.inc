constructor TDarkEdit.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FTheme := WorkbenchTheme(True);
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
  FEditor := TEdit.Create(Self);
  FEditor.Parent := Self;
  FEditor.BorderStyle := bsNone;
  FEditor.AutoSize := False;
  FEditor.Color := FTheme.Workspace;
  FEditor.Font.Color := FTheme.Text;
  Height := 32;
end;

procedure TDarkEdit.Resize;
var G: Integer;
begin
  inherited Resize;
  if FEditor = nil then Exit;
  G := SafeScale(Self, 9);
  if FSearch then FEditor.SetBounds(G * 3, G div 2, Max(1, Width - G * 4), Max(1, Height - G))
  else FEditor.SetBounds(G, G div 2, Max(1, Width - G * 2), Max(1, Height - G));
end;

procedure TDarkEdit.Paint;
begin
  Canvas.Brush.Color := Parent.Color;
  Canvas.FillRect(ClientRect);
  ChromeCard(Canvas, Types.Rect(0, 0, Width - 1, Height - 1), FTheme.Workspace, FTheme.Border, SafeScale(Self, 14));
  if FSearch then DrawChromeIcon(Canvas, Types.Rect(5, 0, SafeScale(Self, 25), Height), IconSearch, FTheme.Muted, SafeScale(Self, 15));
end;

procedure TDarkEdit.UseTheme(const Theme: TChromeTheme);
begin
  FTheme := Theme;
  FEditor.Color := Theme.Workspace;
  FEditor.Font.Color := Theme.Text;
  Resize;
  Invalidate;
end;

function TDarkEdit.GetText: string;
begin Result := FEditor.Text; end;
procedure TDarkEdit.SetText(const Value: string);
begin FEditor.Text := Value; end;
function TDarkEdit.GetHintText: string;
begin Result := FEditor.TextHint; end;
procedure TDarkEdit.SetHintText(const Value: string);
begin FEditor.TextHint := Value; end;
procedure TDarkEdit.SetChange(Value: TNotifyEvent);
begin FEditor.OnChange := Value; end;
procedure TDarkEdit.SetEditorKey(Value: TKeyEvent);
begin FEditor.OnKeyDown := Value; end;
procedure TDarkEdit.FocusEditor;
begin if FEditor.CanFocus then FEditor.SetFocus; end;

constructor TDarkCheckBox.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FTheme := WorkbenchTheme(True);
  DoubleBuffered := True;
  TabStop := True;
  Height := 26;
  Cursor := crHandPoint;
end;
constructor TDarkRadio.Create(AOwner: TComponent);
begin inherited Create(AOwner); Radio := True; end;
constructor TDarkPillButton.Create(AOwner: TComponent);
begin inherited Create(AOwner); Style := cbPill; end;

procedure TDarkCheckBox.SetChecked(Value: Boolean);
begin
  if Value = FChecked then Exit;
  FChecked := Value;
  Invalidate;
  if AccessibilityReady(Self) then
    if Value then AccessibleValue := 'Checked' else AccessibleValue := 'Not checked';
  if Assigned(FOnChange) then FOnChange(Self);
end;
procedure TDarkCheckBox.Click;
begin
  if not Enabled then Exit;
  if CanFocus then SetFocus;
  if FRadio then Checked := True else Checked := not Checked;
  inherited Click;
end;
procedure TDarkCheckBox.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if (Key in [VK_SPACE, VK_RETURN]) and (Shift = []) then begin Key := 0; Click; end
  else inherited KeyDown(Key, Shift);
end;
procedure TDarkCheckBox.Paint;
var R: TRect; S, X, Y: Integer; Fore: TColor;
begin
  Canvas.Brush.Color := Parent.Color;
  Canvas.FillRect(ClientRect);
  S := SafeScale(Self, 15); Y := (Height - S) div 2;
  R := Types.Rect(2, Y, 2 + S, Y + S);
  Canvas.Brush.Color := FTheme.Surface; Canvas.Pen.Color := FTheme.Muted;
  if Focused then Canvas.Pen.Color := FTheme.Accent;
  if FChecked then begin Canvas.Brush.Color := FTheme.Primary; Canvas.Pen.Color := FTheme.Primary; end;
  if FRadio then Canvas.Ellipse(R) else Canvas.RoundRect(R.Left, R.Top, R.Right, R.Bottom, 4, 4);
  if FChecked then begin
    Canvas.Pen.Color := FTheme.PrimaryText; Canvas.Pen.Width := Max(1, SafeScale(Self, 2));
    if FRadio then begin InflateRect(R, -S div 3, -S div 3); Canvas.Brush.Color := FTheme.PrimaryText; Canvas.Ellipse(R); end
    else begin Canvas.MoveTo(5, Y + S div 2); Canvas.LineTo(2 + S div 2, Y + S - 4); Canvas.LineTo(S - 1, Y + 3); end;
    Canvas.Pen.Width := 1;
  end;
  Fore := FTheme.Text; if not Enabled then Fore := FTheme.Disabled;
  X := S + SafeScale(Self, 9);
  Canvas.Font.Assign(Font);
  DrawChromeText(Canvas, Types.Rect(X, 0, Width, Height), Caption, Fore);
end;
procedure TDarkCheckBox.UseTheme(const Theme: TChromeTheme);
begin FTheme := Theme; Invalidate; end;
procedure TDarkCheckBox.DoEnter;
begin inherited DoEnter; Invalidate; end;
procedure TDarkCheckBox.DoExit;
begin inherited DoExit; Invalidate; end;

constructor TDarkSegmentTabs.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  BevelOuter := bvNone;
  FTheme := WorkbenchTheme(True);
  FItems := TStringList.Create;
  FItems.OnChange := @ItemsChanged;
  FIndex := 0;
  Height := 32;
end;
destructor TDarkSegmentTabs.Destroy;
begin FItems.Free; inherited Destroy; end;
procedure TDarkSegmentTabs.ItemsChanged(Sender: TObject);
var I: Integer;
begin
  for I := 0 to High(FButtons) do FButtons[I].Free;
  SetLength(FButtons, FItems.Count);
  for I := 0 to High(FButtons) do begin
    FButtons[I] := TChromeButton.Create(Self); FButtons[I].Parent := Self;
    FButtons[I].Caption := FItems[I]; FButtons[I].Tag := I;
    FButtons[I].OnClick := @Pick; FButtons[I].Style := cbMode;
    FButtons[I].UseTheme(FTheme); FButtons[I].Selected := I = FIndex;
  end;
  Resize;
end;
procedure TDarkSegmentTabs.Resize;
var I, N: Integer;
begin
  inherited Resize; N := Length(FButtons); if N = 0 then Exit;
  for I := 0 to N - 1 do FButtons[I].SetBounds(I * ClientWidth div N, 0, (I+1)*ClientWidth div N-I*ClientWidth div N, ClientHeight);
end;
procedure TDarkSegmentTabs.SetIndex(Value: Integer);
var I: Integer;
begin
  if (Value < 0) or (Value >= FItems.Count) then Exit;
  if FIndex = Value then Exit;
  FIndex := Value;
  for I := 0 to High(FButtons) do FButtons[I].Selected := I = Value;
  if Assigned(FOnChange) then FOnChange(Self);
end;
procedure TDarkSegmentTabs.Pick(Sender: TObject);
begin SetIndex(TControl(Sender).Tag); end;
procedure TDarkSegmentTabs.UseTheme(const Theme: TChromeTheme);
var B: TChromeButton;
begin FTheme := Theme; Color := Theme.Surface; for B in FButtons do B.UseTheme(Theme); end;

constructor TDarkComboBox.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FItems := TStringList.Create;
  FIndex := -1;
  FTheme := WorkbenchTheme(True);
  DoubleBuffered := True;
  TabStop := True; Height := 30; Cursor := crHandPoint;
end;
destructor TDarkComboBox.Destroy;
begin FPopup.Free; FItems.Free; inherited Destroy; end;
function TDarkComboBox.GetText: string;
begin Result := ''; if (FIndex >= 0) and (FIndex < FItems.Count) then Result := FItems[FIndex]; end;
procedure TDarkComboBox.SetText(const Value: string);
begin SetIndex(FItems.IndexOf(Value)); end;
procedure TDarkComboBox.SetIndex(Value: Integer);
begin
  if (Value < -1) or (Value >= FItems.Count) or (Value = FIndex) then Exit;
  FIndex := Value; Invalidate;
  if AccessibilityReady(Self) then AccessibleValue := Text;
  if Assigned(FOnChange) then FOnChange(Self);
end;
procedure TDarkComboBox.Paint;
var Fore, Edge: TColor;
begin
  Canvas.Brush.Color := Parent.Color; Canvas.FillRect(ClientRect);
  Edge := FTheme.Border; if Focused then Edge := FTheme.Accent;
  ChromeCard(Canvas, Types.Rect(0,0,Width-1,Height-1), FTheme.Workspace, Edge, SafeScale(Self, 10));
  Canvas.Font.Assign(Font); Fore := FTheme.Text; if not Enabled then Fore := FTheme.Disabled;
  DrawChromeText(Canvas, Types.Rect(SafeScale(Self,9),0,Width-SafeScale(Self,24),Height), Text, Fore);
  DrawChromeIcon(Canvas, Types.Rect(Width-SafeScale(Self,23),0,Width-4,Height), IconChevronDown, Fore, SafeScale(Self,13));
end;
procedure TDarkComboBox.UseTheme(const Theme: TChromeTheme);
begin FTheme := Theme; if FList <> nil then FList.UseTheme(Theme); Invalidate; end;
procedure TDarkComboBox.Click;
begin inherited Click; if Enabled then OpenPopup; end;
procedure TDarkComboBox.DoEnter;
begin inherited DoEnter; Invalidate; end;
procedure TDarkComboBox.DoExit;
begin inherited DoExit; Invalidate; end;
procedure TDarkComboBox.Dismiss(Sender: TObject);
begin if FPopup <> nil then FPopup.Hide; end;
procedure TDarkComboBox.Pick(Sender: TObject);
begin SetIndex(TControl(Sender).Tag); FPopup.Hide; if CanFocus then SetFocus; end;
procedure TDarkComboBox.PopupKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key in [VK_RETURN,VK_ESCAPE] then begin FPopup.Hide; Key:=0; if CanFocus then SetFocus; end
  else KeyDown(Key, Shift);
end;
procedure TDarkComboBox.KeyDown(var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_DOWN: if ssAlt in Shift then OpenPopup else SetIndex(Min(FItems.Count-1,FIndex+1));
    VK_UP: SetIndex(Max(0,FIndex-1));
    VK_HOME: SetIndex(0);
    VK_END: SetIndex(FItems.Count-1);
    VK_F4,VK_SPACE: OpenPopup;
    else begin inherited KeyDown(Key,Shift); Exit; end;
  end;
  Key := 0;
end;
procedure TDarkComboBox.OpenPopup;
var I, RowHeight, H: Integer; B: TChromeButton; At: TPoint; Work: TRect;
begin
  if FItems.Count = 0 then Exit;
  if CanFocus then SetFocus;
  if FPopup = nil then begin
    FPopup := TThemedForm.CreateNew(Self); FPopup.BorderStyle := bsNone;
    FPopup.FormStyle := fsStayOnTop; FPopup.ShowInTaskBar := stNever;
    FPopup.KeyPreview := True; FPopup.OnKeyDown := @PopupKey; FPopup.OnDeactivate := @Dismiss;
    FList := TDarkScrollContainer.Create(FPopup); FList.Parent := FPopup; FList.Align := alClient;
  end;
  while FList.Content.ControlCount > 0 do FList.Content.Controls[0].Free;
  FPopup.Color := FTheme.Surface; FList.UseTheme(FTheme);
  RowHeight := SafeScale(Self,30); H := Min(SafeScale(Self,270), FItems.Count*RowHeight+4);
  At := ClientToScreen(Types.Point(0,Height)); Work := Screen.MonitorFromPoint(At).WorkareaRect;
  if At.Y+H > Work.Bottom then At.Y := ClientToScreen(Types.Point(0,0)).Y-H;
  FPopup.SetBounds(EnsureRange(At.X,Work.Left,Max(Work.Left,Work.Right-Width)),At.Y,Width,H);
  for I:=0 to FItems.Count-1 do begin
    B:=TChromeButton.Create(FPopup); B.Parent:=FList.Content; B.Caption:=FItems[I];
    B.Tag:=I; B.OnClick:=@Pick; B.SetBounds(3,I*RowHeight,Width-SafeScale(Self,12),RowHeight);
    B.Selected:=I=FIndex; B.UseTheme(FTheme);
  end;
  FList.RefreshScrollbar; FPopup.Show;
  if FIndex>=0 then FList.ScrollInView(FList.Content.Controls[FIndex]);
end;

procedure TThemedForm.CreateWnd;
begin
  inherited CreateWnd;
  SetTitleTheme(Self, GetRValue(ColorToRGB(Color)) < 128);
end;
