unit pctoolbaredit;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, Controls, Graphics, StdCtrls, ExtCtrls, Forms, ActnList, Menus,
  LMessages, pcbase, pcchrome;

const
  ToolbarDropMessage = LM_USER + $228;

type
  TToolbarCommand = record
    Action: TAction;
    Id, LabelText, Section, Shortcut: string;
    Glyph: Word;
    Alternatives: TIntArray;
  end;
  TToolbarCommands = array of TToolbarCommand;

  TQuickToolbar = class(TChromeFrame)
  private
    FTheme: TChromeTheme;
    FCommands: TToolbarCommands;
    FFixed, FPinned: TIntArray;
    FSlots, FFixedSlots: array of TChromeButton;
    FScroll: TDarkScrollContainer;
    FGear: TChromeButton;
    FEditor: TChromeFrame;
    FSearch: TEdit;
    FCommandScroll: TDarkScrollContainer;
    FCommandButtons: array of TChromeButton;
    FSelectedId: Integer;
    FToggle, FEarlier, FLater: TChromeButton;
    FOnChanged: TNotifyEvent;
    function CanPin(Id: Integer): Boolean;
    function UserIndex(Id: Integer): Integer;
    function Selection: Integer;
    procedure RebuildSlots;
    procedure RebuildList(Selected: Integer);
    procedure SelectCommand(Id: Integer);
    procedure ExecuteCommand(Id: Integer);
    procedure CommandButtonEnter(Sender: TObject);
    procedure CommandButtonClick(Sender: TObject);
    procedure FilterChanged(Sender: TObject);
    procedure FilterKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DropTool(Id: Integer; FromRail: Boolean; const At: TPoint);
    procedure CommitDrop(var Message: TLMessage); message ToolbarDropMessage;
    procedure ToggleEditor(Sender: TObject);
    procedure ToggleTool(Sender: TObject);
    procedure MoveTool(Sender: TObject);
    procedure RestoreDefaults(Sender: TObject);
    procedure Pin(Id, BeforeIndex: Integer);
    procedure Unpin(Id: Integer);
    procedure Changed(Id: Integer);
    procedure MakeEditor;
    function GetEditing: Boolean;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Initialize(const Commands: TToolbarCommands; const Fixed, Pinned: TIntArray);
    procedure ApplyTheme(const Theme: TChromeTheme);
    procedure PositionAt(X, Y, MaxHeight, SpaceRight: Integer);
    procedure ShowEditor;
    procedure CloseEditor(Sender: TObject);
    procedure SelectTool(Id: Integer);
    property Pinned: TIntArray read FPinned;
    property Editing: Boolean read GetEditing;
    property OnChanged: TNotifyEvent read FOnChanged write FOnChanged;
  end;

implementation

uses Math, Windows, LCLType, pcworkbenchstate;

type
  TToolbarButtonKind = (tbCommand, tbFixed, tbPinned);

  TToolbarButton = class(TChromeButton)
  private
    FToolbar: TQuickToolbar;
    FKind: TToolbarButtonKind;
    FStart: TPoint;
    FMayDrag, FDragging: Boolean;
  protected
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  end;

  TToolbarSlot = class(TToolbarButton)
  private
    FMenuPressed: Boolean;
    procedure ShowChoices;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  end;

procedure TToolbarButton.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Button <> mbLeft then Exit;
  FDragging := False;
  Cursor := crHandPoint;
  FMayDrag := Enabled and (FKind <> tbFixed) and FToolbar.Editing and FToolbar.CanPin(Tag);
  if not FMayDrag then Exit;
  FStart := Types.Point(X, Y);
  FToolbar.SelectCommand(Tag);
end;

procedure TToolbarButton.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseMove(Shift, X, Y);
  if not FMayDrag or FDragging or not (ssLeft in Shift) then Exit;
  if Max(Abs(X - FStart.X), Abs(Y - FStart.Y)) < Scale96ToForm(6) then Exit;
  FDragging := True;
  Cursor := crDrag;
end;

procedure TToolbarButton.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
  begin
    FMayDrag := False;
    if FDragging then
    begin
      FDragging := False;
      Cursor := crHandPoint;
      CancelPress;
      FToolbar.DropTool(Tag, FKind = tbPinned, ClientToScreen(Types.Point(X, Y)));
      Exit;
    end;
  end;
  inherited MouseUp(Button, Shift, X, Y);
end;

procedure TToolbarSlot.Paint;
var
  W: Integer;
begin
  inherited Paint;
  if PopupMenu = nil then Exit;
  W := Scale96ToForm(10);
  DrawChromeIcon(Canvas, Types.Rect(Width - W - 1, Height - W - 1, Width - 1, Height - 1),
    IconChevronDown, FToolbar.FTheme.Muted, W);
end;

procedure TToolbarSlot.ShowChoices;
var
  At: TPoint;
begin
  At := ClientToScreen(Types.Point(Width, 0));
  PopupMenu.Popup(At.X, At.Y);
end;

procedure TToolbarSlot.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and (PopupMenu <> nil) and
    (X >= Width - Scale96ToForm(14)) and (Y >= Height - Scale96ToForm(14)) then
  begin
    FMenuPressed := True;
    MouseCapture := True;
  end
  else inherited MouseDown(Button, Shift, X, Y);
end;

procedure TToolbarSlot.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and FMenuPressed then
  begin
    FMenuPressed := False;
    MouseCapture := False;
    if PtInRect(ClientRect, Types.Point(X, Y)) then ShowChoices;
  end
  else inherited MouseUp(Button, Shift, X, Y);
end;

procedure TToolbarSlot.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if (PopupMenu <> nil) and ((Key = VK_APPS) or ((Key = VK_DOWN) and (Shift = [ssAlt]))) then
  begin
    Key := 0;
    ShowChoices;
  end
  else inherited KeyDown(Key, Shift);
end;

constructor TQuickToolbar.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  BevelOuter := bvNone;
  BorderWidth := 4;
  FGear := TChromeButton.Create(Self);
  FGear.Parent := Self;
  FGear.Align := alBottom;
  FGear.Height := 36;
  FGear.Caption := 'Edit toolbar';
  if GetParentForm(FGear) <> nil then FGear.AccessibleName := FGear.Caption;
  FGear.Glyph := IconSettings;
  FGear.IconOnly := True;
  FGear.Hint := FGear.Caption;
  FGear.ShowHint := True;
  FSelectedId := -1;
  FGear.OnClick := @ToggleEditor;
  FScroll := TDarkScrollContainer.Create(Self);
  FScroll.Parent := Self;
  FScroll.Align := alClient;
  FScroll.BorderStyle := bsNone;
  FScroll.HorzScrollBar.Visible := False;
end;

procedure TQuickToolbar.Initialize(const Commands: TToolbarCommands; const Fixed, Pinned: TIntArray);
begin
  FCommands := Commands;
  FFixed := Fixed;
  FPinned := Pinned;
  SetLength(FSlots, Length(Commands));
  SetLength(FFixedSlots, Length(Commands));
  RebuildSlots;
end;

procedure TQuickToolbar.ApplyTheme(const Theme: TChromeTheme);
var
  Slot: TChromeButton;
  Component: TComponent;
begin
  FTheme := Theme;
  Color := Theme.Surface;
  FScroll.Color := Theme.Surface;
  UseFrame(Theme.Workspace, Theme.Border);
  FGear.UseTheme(Theme);
  for Slot in FSlots do
    if Slot <> nil then Slot.UseTheme(Theme);
  for Slot in FFixedSlots do
    if Slot <> nil then Slot.UseTheme(Theme);
  if FEditor = nil then Exit;
  FEditor.Color := Theme.Surface;
  FEditor.UseFrame(Theme.Workspace, Theme.Border);
  FEditor.Font.Color := Theme.Text;
  FSearch.Color := Theme.Workspace;
  if FCommandScroll <> nil then
  begin
    FCommandScroll.Color := Theme.Surface;
    for Slot in FCommandButtons do
      if Slot <> nil then Slot.UseTheme(Theme);
  end;
  for Component in FEditor do
    if Component is TChromeButton then TChromeButton(Component).UseTheme(Theme)
    else if Component is TPanel then
    begin
      TPanel(Component).Color := Theme.Surface;
      TPanel(Component).Font.Color := Theme.Text;
    end
    else if Component is TLabel then TLabel(Component).Font.Color := Theme.Text;
end;

function TQuickToolbar.GetEditing: Boolean;
begin
  Result := (FEditor <> nil) and FEditor.Visible;
end;

function TQuickToolbar.UserIndex(Id: Integer): Integer;
begin
  for Result := 0 to High(FPinned) do
    if FPinned[Result] = Id then Exit;
  Result := -1;
end;

function TQuickToolbar.CanPin(Id: Integer): Boolean;
var
  Fixed: Integer;
begin
  if (Id < 0) or (Id > High(FCommands)) or (FCommands[Id].Action = nil) then Exit(False);
  for Fixed in FFixed do
    if Fixed = Id then Exit(Length(FCommands[Id].Alternatives) > 0);
  Result := True;
end;

procedure TQuickToolbar.RebuildSlots;
var
  Id, Seen: Integer;
  Slot: TChromeButton;

  procedure AddSlot(Id: Integer; Fixed: Boolean);
  var
    Menu: TPopupMenu;
    Item: TMenuItem;
    Alternative: Integer;
  begin
    if Fixed then Slot := FFixedSlots[Id] else Slot := FSlots[Id];
    if Slot = nil then
    begin
      Slot := TToolbarSlot.Create(Self);
      TToolbarSlot(Slot).FToolbar := Self;
      Slot.Parent := FScroll;
      Slot.Tag := Id;
      if Fixed then TToolbarSlot(Slot).FKind := tbFixed
      else TToolbarSlot(Slot).FKind := tbPinned;
      Slot.Action := FCommands[Id].Action;
      if GetParentForm(Slot) <> nil then Slot.AccessibleName := FCommands[Id].LabelText;
      Slot.Hint := FCommands[Id].LabelText;
      Slot.ShowHint := True;
      Slot.IconOnly := True;
      Slot.Glyph := FCommands[Id].Glyph;
      Slot.UseTheme(FTheme);
      if Fixed then
      begin
        FFixedSlots[Id] := Slot;
        if Length(FCommands[Id].Alternatives) > 0 then
        begin
          Menu := TPopupMenu.Create(Slot);
          for Alternative in FCommands[Id].Alternatives do
          begin
            Item := TMenuItem.Create(Menu);
            Item.Action := FCommands[Alternative].Action;
            Menu.Items.Add(Item);
          end;
          TToolbarSlot(Slot).PopupMenu := Menu;
          if GetParentForm(Slot) <> nil then
            Slot.AccessibleDescription := 'Open the tool group with Alt+Down or the context menu key.';
        end;
      end
      else FSlots[Id] := Slot;
    end;
    Slot.SetBounds(0, Scale96ToForm(Seen * 38), Scale96ToForm(36), Scale96ToForm(36));
    Slot.TabOrder := Seen;
    Slot.Visible := True;
    Inc(Seen);
  end;

begin
  FScroll.DisableAlign;
  try
    for Slot in FSlots do
      if Slot <> nil then Slot.Visible := False;
    Seen := 0;
    for Id in FFixed do AddSlot(Id, True);
    for Id in FPinned do AddSlot(Id, False);
  finally
    FScroll.EnableAlign;
  end;
end;

procedure TQuickToolbar.PositionAt(X, Y, MaxHeight, SpaceRight: Integer);
var
  Wanted, W: Integer;
begin
  Wanted := Scale96ToForm(48 + 38 * (Length(FFixed) + Length(FPinned)));
  W := Scale96ToForm(47);
  if Wanted > MaxHeight then Inc(W, Scale96ToForm(16));
  SetBounds(X, Y, W, Max(Scale96ToForm(44), Min(Wanted, MaxHeight)));
  if FEditor <> nil then
    FEditor.SetBounds(Left + Width + Scale96ToForm(3), Top,
      Max(Scale96ToForm(220), Min(Scale96ToForm(314), SpaceRight - Width)), Max(0, MaxHeight));
end;

procedure TQuickToolbar.SelectTool(Id: Integer);
var
  I, Root, Chosen: Integer;
  Slot: TChromeButton;
begin
  // A grouped slot remembers the last alternative chosen from its menu. Rust's
  // rail does this through LastUsed; keep the same behaviour in the LCL slot by
  // rebinding the fixed button's action and accessible label to the active item.
  Root := Id;
  for I := 0 to High(FCommands) do
    if Length(FCommands[I].Alternatives) > 0 then
      for Chosen in FCommands[I].Alternatives do
        if Chosen = Id then
        begin
          Root := I;
          Break;
        end;
  if (Root >= 0) and (Root <= High(FCommands)) and
    (Length(FCommands[Root].Alternatives) > 0) then
  begin
    Slot := FFixedSlots[Root];
    if Slot <> nil then
    begin
      Chosen := ToolbarGroupCommand(Root, Root, Id, FCommands[Root].Alternatives);
      Slot.Action := FCommands[Chosen].Action;
      Slot.Glyph := FCommands[Chosen].Glyph;
      if GetParentForm(Slot) <> nil then Slot.AccessibleName := FCommands[Chosen].LabelText;
      Slot.Hint := FCommands[Chosen].LabelText;
      Slot.Selected := True;
    end;
  end;
  for I := 0 to High(FSlots) do
    if FSlots[I] <> nil then FSlots[I].Selected := I = Id;
  for I := 0 to High(FFixedSlots) do
    if (FFixedSlots[I] <> nil) and (I <> Root) then FFixedSlots[I].Selected := I = Id;
end;

procedure TQuickToolbar.MakeEditor;
var
  Header, Footer: TPanel;
  Title: TLabel;
  Dismiss, Reset: TChromeButton;

  function AddButton(Host: TWinControl; const Text: string; Click: TNotifyEvent): TChromeButton;
  begin
    Result := TChromeButton.Create(FEditor);
    Result.Parent := Host;
    Result.Caption := Text;
    if GetParentForm(Result) <> nil then Result.AccessibleName := Text;
    Result.OnClick := Click;
    Result.UseTheme(FTheme);
  end;

begin
  FEditor := TChromeFrame.Create(Self);
  FEditor.Visible := False;
  FEditor.Parent := Parent;
  FEditor.BevelOuter := bvNone;
  FEditor.BorderWidth := Scale96ToForm(8);
  if GetParentForm(FEditor) <> nil then FEditor.AccessibleName := 'Edit Toolbar drawer';
  Header := TPanel.Create(FEditor);
  Header.Parent := FEditor;
  Header.Align := alTop;
  Header.Height := Scale96ToForm(94);
  Header.BevelOuter := bvNone;
  Header.ParentBackground := False;
  FEditor.Width := Scale96ToForm(314);
  Title := TLabel.Create(FEditor);
  Title.Parent := Header;
  Title.Caption := 'Edit Toolbar';
  Title.Font.Style := [fsBold];
  Title.SetBounds(0, Scale96ToForm(3), Scale96ToForm(190), Scale96ToForm(23));
  Dismiss := AddButton(Header, 'Close Edit Toolbar', @CloseEditor);
  Dismiss.IconOnly := True;
  Dismiss.Glyph := IconClose;
  Dismiss.SetBounds(Header.ClientWidth - Scale96ToForm(28), 0, Scale96ToForm(28), Scale96ToForm(26));
  Dismiss.Anchors := [akTop, akRight];
  FSearch := TEdit.Create(FEditor);
  FSearch.Parent := Header;
  FSearch.AutoSize := False;
  FSearch.SetBounds(0, Scale96ToForm(31), Header.ClientWidth, Scale96ToForm(32));
  FSearch.Anchors := [akLeft, akTop, akRight];
  FSearch.TextHint := 'Search tools';
  if GetParentForm(FSearch) <> nil then FSearch.AccessibleName := 'Search toolbar tools';
  FSearch.OnChange := @FilterChanged;
  FSearch.OnKeyDown := @FilterKey;
  Title := TLabel.Create(FEditor);
  Title.Parent := Header;
  Title.Top := Scale96ToForm(68);
  Title.Caption := 'Drag tools to or from the toolbar.';
  Footer := TPanel.Create(FEditor);
  Footer.Parent := FEditor;
  Footer.Align := alBottom;
  Footer.Height := Scale96ToForm(76);
  Footer.BevelOuter := bvNone;
  Footer.ParentBackground := False;
  FToggle := AddButton(Footer, 'Pin tool', @ToggleTool);
  FToggle.Style := cbOutline;
  FToggle.SetBounds(0, Scale96ToForm(4), Scale96ToForm(118), Scale96ToForm(32));
  FEarlier := AddButton(Footer, 'Move tool up', @MoveTool);
  FEarlier.Glyph := IconChevronUp;
  FEarlier.IconOnly := True;
  FEarlier.Tag := -1;
  FEarlier.SetBounds(Scale96ToForm(122), Scale96ToForm(4), Scale96ToForm(32), Scale96ToForm(32));
  FLater := AddButton(Footer, 'Move tool down', @MoveTool);
  FLater.Glyph := IconChevronDown;
  FLater.IconOnly := True;
  FLater.Tag := 1;
  FLater.SetBounds(Scale96ToForm(158), Scale96ToForm(4), Scale96ToForm(32), Scale96ToForm(32));
  Reset := AddButton(Footer, 'Restore Defaults', @RestoreDefaults);
  Reset.Style := cbOutline;
  Reset.SetBounds(0, Scale96ToForm(41), Scale96ToForm(146), Scale96ToForm(32));
  FCommandScroll := TDarkScrollContainer.Create(FEditor);
  FCommandScroll.Parent := FEditor;
  FCommandScroll.Align := alClient;
  FCommandScroll.BorderStyle := bsNone;
  FCommandScroll.HorzScrollBar.Visible := False;
  FCommandScroll.VertScrollBar.Visible := False;
  if GetParentForm(FCommandScroll) <> nil then FCommandScroll.AccessibleName := 'Toolbar commands';
  ApplyTheme(FTheme);
end;

procedure TQuickToolbar.ToggleEditor(Sender: TObject);
begin
  if Editing then CloseEditor(Sender) else ShowEditor;
end;

procedure TQuickToolbar.ShowEditor;
begin
  if not Visible then Exit;
  if FEditor = nil then MakeEditor;
  PositionAt(Left, Top, Parent.ClientHeight - Top - Scale96ToForm(6), Parent.ClientWidth - Left);
  RebuildList(-1);
  FEditor.Visible := True;
  FEditor.BringToFront;
  FGear.Selected := True;
  if FSearch.CanFocus then FSearch.SetFocus;
end;

procedure TQuickToolbar.CloseEditor(Sender: TObject);
begin
  if not Editing then Exit;
  FEditor.Visible := False;
  FGear.Selected := False;
  if (Sender <> nil) and FGear.CanFocus then FGear.SetFocus;
end;

function TQuickToolbar.Selection: Integer;
begin
  Result := FSelectedId;
end;

procedure TQuickToolbar.RebuildList(Selected: Integer);
var
  Query, Section, ShortcutLabel: string;
  Sections: TStringList;
  I, Y, CommandWidth: Integer;
  HasSection: Boolean;
  Command: TToolbarCommand;
  Header: TLabel;
  Button: TChromeButton;
begin
  if FCommandScroll = nil then Exit;
  Query := UTF8Encode(UnicodeLowerCase(UTF8Decode(Trim(FSearch.Text))));
  FSelectedId := -1;
  while FCommandScroll.ControlCount > 0 do FCommandScroll.Controls[0].Free;
  SetLength(FCommandButtons, 0);
  Sections := TStringList.Create;
  try
    Sections.Add('View');
    for Command in FCommands do
      if (Command.Action <> nil) and (Sections.IndexOf(Command.Section) < 0) then Sections.Add(Command.Section);
    Y := Scale96ToForm(6);
    CommandWidth := Max(Scale96ToForm(180), FCommandScroll.ClientWidth - Scale96ToForm(16));
    for Section in Sections do
    begin
      HasSection := False;
      for I := 0 to High(FCommands) do
      begin
        Command := FCommands[I];
        if (Command.Action = nil) or (Command.Section <> Section) then Continue;
        if (Query <> '') and (Pos(Query, UTF8Encode(UnicodeLowerCase(UTF8Decode(
          Command.LabelText + ' ' + Command.Id + ' ' + Command.Section)))) = 0) then Continue;
        if not HasSection then
        begin
          Header := TLabel.Create(FEditor);
          Header.Parent := FCommandScroll;
          Header.Caption := Section;
          Header.Font.Style := [fsBold];
          Header.Font.Color := FTheme.Muted;
          Header.SetBounds(Scale96ToForm(6), Y, CommandWidth, Scale96ToForm(24));
          Header.Anchors := [akLeft, akTop, akRight];
          Inc(Y, Scale96ToForm(25));
          HasSection := True;
        end;
        Button := TToolbarButton.Create(FEditor);
        TToolbarButton(Button).FToolbar := Self;
        Button.Parent := FCommandScroll;
        Button.Action := nil;
        Button.Enabled := Command.Action.Enabled;
        Button.Caption := Command.LabelText;
        if GetParentForm(Button) <> nil then Button.AccessibleName := Command.LabelText;
        Button.Hint := Command.LabelText;
        Button.ShowHint := True;
        Button.Glyph := Command.Glyph;
        Button.IconOnly := False;
        Button.Style := cbCard;
        ShortcutLabel := Command.Shortcut;
        if UserIndex(I) >= 0 then ShortcutLabel := 'Pinned'
        else if not CanPin(I) then ShortcutLabel := 'On toolbar';
        Button.ShortcutText := ShortcutLabel;
        Button.Tag := I;
        Button.SetBounds(Scale96ToForm(4), Y, CommandWidth, Scale96ToForm(36));
        Button.Anchors := [akLeft, akTop, akRight];
        Button.OnClick := @CommandButtonClick;
        Button.OnEnter := @CommandButtonEnter;
        Button.OnKeyDown := @FilterKey;
        Button.UseTheme(FTheme);
        SetLength(FCommandButtons, Length(FCommandButtons) + 1);
        FCommandButtons[High(FCommandButtons)] := Button;
        if I = Selected then FSelectedId := I;
        Inc(Y, Scale96ToForm(40));
      end;
    end;
  finally
    Sections.Free;
  end;
  if FSelectedId < 0 then
    for Button in FCommandButtons do
      if Button.Enabled then
      begin
        FSelectedId := Button.Tag;
        Break;
      end;
  SelectCommand(FSelectedId);
end;

procedure TQuickToolbar.CommandButtonClick(Sender: TObject);
begin
  ExecuteCommand(TControl(Sender).Tag);
end;

procedure TQuickToolbar.CommandButtonEnter(Sender: TObject);
begin
  SelectCommand(TControl(Sender).Tag);
end;

procedure TQuickToolbar.ExecuteCommand(Id: Integer);
begin
  if (Id >= 0) and (Id <= High(FCommands)) and
    (FCommands[Id].Action <> nil) and FCommands[Id].Action.Enabled then
  begin
    SelectCommand(Id);
    FCommands[Id].Action.Execute;
  end;
end;

procedure TQuickToolbar.SelectCommand(Id: Integer);
var
  At: Integer;
  Button: TChromeButton;
begin
  FSelectedId := Id;
  for Button in FCommandButtons do Button.Selected := Button.Tag = Id;
  At := UserIndex(Id);
  if At < 0 then FToggle.Caption := 'Pin tool' else FToggle.Caption := 'Remove tool';
  if GetParentForm(FToggle) <> nil then FToggle.AccessibleName := FToggle.Caption;
  FToggle.Enabled := CanPin(Id);
  FEarlier.Enabled := At > 0;
  FLater.Enabled := (At >= 0) and (At < High(FPinned));
end;

procedure TQuickToolbar.FilterChanged(Sender: TObject);
begin
  RebuildList(-1);
end;

procedure TQuickToolbar.FilterKey(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  I, At, Step: Integer;
begin
  if Key = VK_ESCAPE then
  begin
    Key := 0;
    CloseEditor(Self);
  end
  else if (Key = VK_RETURN) and (Sender = FSearch) then
  begin
    Key := 0;
    ExecuteCommand(Selection);
  end
  else if (Key in [VK_DOWN, VK_UP]) and (Shift = []) then
  begin
    Step := 1;
    if Key = VK_UP then Step := -1;
    Key := 0;
    At := -1;
    for I := 0 to High(FCommandButtons) do
      if FCommandButtons[I] = Sender then
      begin
        At := I;
        Break;
      end;
    Inc(At, Step);
    while (At >= 0) and (At <= High(FCommandButtons)) do
    begin
      if FCommandButtons[At].CanFocus then
      begin
        FCommandButtons[At].SetFocus;
        Exit;
      end;
      Inc(At, Step);
    end;
    if (Step < 0) and FSearch.CanFocus then FSearch.SetFocus;
  end;
end;

procedure TQuickToolbar.ToggleTool(Sender: TObject);
var
  Id: Integer;
begin
  Id := Selection;
  if Id < 0 then Exit;
  if UserIndex(Id) >= 0 then Unpin(Id) else Pin(Id, Length(FPinned));
end;

procedure TQuickToolbar.MoveTool(Sender: TObject);
var
  Id, At, Next: Integer;
begin
  Id := Selection;
  At := UserIndex(Id);
  if At < 0 then Exit;
  Next := At + TControl(Sender).Tag;
  if (Next < 0) or (Next > High(FPinned)) then Exit;
  FPinned[At] := FPinned[Next];
  FPinned[Next] := Id;
  Changed(Id);
end;

procedure TQuickToolbar.RestoreDefaults(Sender: TObject);
begin
  if Length(FPinned) = 0 then Exit;
  FPinned := nil;
  Changed(Selection);
end;

procedure TQuickToolbar.Pin(Id, BeforeIndex: Integer);
var
  Previous: Integer;
begin
  if not CanPin(Id) then Exit;
  Previous := UserIndex(Id);
  if Previous >= 0 then
  begin
    if Previous < BeforeIndex then Dec(BeforeIndex);
    if Previous = BeforeIndex then Exit;
    Delete(FPinned, Previous, 1);
  end;
  Insert(Id, FPinned, EnsureRange(BeforeIndex, 0, Length(FPinned)));
  Changed(Id);
end;

procedure TQuickToolbar.Unpin(Id: Integer);
var
  At: Integer;
begin
  At := UserIndex(Id);
  if At < 0 then Exit;
  Delete(FPinned, At, 1);
  Changed(Id);
end;

procedure TQuickToolbar.Changed(Id: Integer);
begin
  RebuildSlots;
  PositionAt(Left, Top, Parent.ClientHeight - Top - Scale96ToForm(6), Parent.ClientWidth - Left);
  RebuildList(Id);
  if Assigned(FOnChanged) then FOnChanged(Self);
end;

procedure TQuickToolbar.DropTool(Id: Integer; FromRail: Boolean; const At: TPoint);
var
  Index, I: Integer;
  Slot: TChromeButton;
begin
  if not Editing then Exit;
  if FromRail and PtInRect(FEditor.ClientRect, FEditor.ScreenToClient(At)) then Index := -1
  else if PtInRect(ClientRect, ScreenToClient(At)) then
  begin
    Index := Length(FPinned);
    if PtInRect(FScroll.ClientRect, FScroll.ScreenToClient(At)) then
      for I := 0 to High(FPinned) do
      begin
        Slot := FSlots[FPinned[I]];
        if Slot.ScreenToClient(At).Y >= Slot.Height div 2 then Continue;
        Index := I;
        Break;
      end;
  end
  else Exit;
  // Updating the drawer can destroy the button that is still processing mouse-up.
  Windows.PostMessage(Handle, ToolbarDropMessage, Id, Index);
end;

procedure TQuickToolbar.CommitDrop(var Message: TLMessage);
begin
  Message.Result := 0;
  if not Editing then Exit;
  if Message.LParam < 0 then Unpin(Message.WParam)
  else Pin(Message.WParam, Message.LParam);
end;

end.
