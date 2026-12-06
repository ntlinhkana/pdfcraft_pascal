unit pcinlineedit;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Controls, Forms, StdCtrls, ExtCtrls, LCLType, pcbase, pcchrome;

type
  TTextEditContext = record
    SessionId: string;
    Version, Page, ObjectNumber: Integer;
  end;
  TInlineTextCommit = procedure(Sender: TObject; const Context: TTextEditContext;
    const Value: string) of object;

  TInlineTextEditor = class(TPanel)
  private
    FText: TMemo;
    FHeading, FStatus: TStaticText;
    FApply, FCancel: TChromeButton;
    FContext: TTextEditContext;
    FOriginal, FError: string;
    FOnCommit: TInlineTextCommit;
    FOnEnd: TNotifyEvent;
    FCommitting: Boolean;
    function GetModified: Boolean;
    procedure ApplyClick(Sender: TObject);
    procedure CancelClick(Sender: TObject);
    procedure TextKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Finish;
  protected
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure StartEdit(const Context: TTextEditContext; const Value: string);
    function Commit: Boolean;
    procedure Cancel;
    procedure HandleKey(var Key: Word; Shift: TShiftState);
    procedure UseTheme(const Theme: TChromeTheme);
    property Context: TTextEditContext read FContext;
    property Modified: Boolean read GetModified;
    property ErrorText: string read FError;
    property OnCommit: TInlineTextCommit read FOnCommit write FOnCommit;
    property OnEnd: TNotifyEvent read FOnEnd write FOnEnd;
  end;

implementation

uses Math, Windows;

procedure NotifyEditStatus(Event: DWORD; Wnd: HWND; ObjectId, ChildId: LongInt); stdcall;
  external 'user32.dll' name 'NotifyWinEvent';

resourcestring
  SEditPageText = 'Edit page text';
  SApply = 'Apply text';
  SCancel = 'Cancel';
  SInstructions = 'Ctrl+Enter applies. Escape cancels. The PDF keeps its original font.';
  SPending = 'Apply or cancel the current paragraph before editing another one.';

constructor TInlineTextEditor.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  Visible := False;
  BevelOuter := bvNone;
  BorderWidth := 1;
  FHeading := TStaticText.Create(Self);
  FHeading.Parent := Self;
  FHeading.AutoSize := False;
  FHeading.Caption := SEditPageText;
  if AccessibilityReady(FHeading) then FHeading.AccessibleName := SEditPageText;
  FText := TMemo.Create(Self);
  FText.Parent := Self;
  if AccessibilityReady(FText) then
  begin
    FText.AccessibleName := SEditPageText;
    FText.AccessibleDescription := SInstructions;
  end;
  FText.ScrollBars := ssVertical;
  FText.WordWrap := True;
  FText.WantTabs := False;
  FText.MaxLength := 65536;
  FText.OnKeyDown := @TextKey;
  FApply := TChromeButton.Create(Self);
  FApply.Parent := Self;
  FApply.Caption := SApply;
  if AccessibilityReady(FApply) then FApply.AccessibleName := SApply;
  FApply.Style := cbPrimary;
  FApply.ShortcutText := 'Ctrl+Enter';
  FApply.OnClick := @ApplyClick;
  FCancel := TChromeButton.Create(Self);
  FCancel.Parent := Self;
  FCancel.Caption := SCancel;
  if AccessibilityReady(FCancel) then FCancel.AccessibleName := SCancel;
  FCancel.Style := cbOutline;
  FCancel.OnClick := @CancelClick;
  FStatus := TStaticText.Create(Self);
  FStatus.Parent := Self;
  FStatus.AutoSize := False;
  FStatus.Caption := SInstructions;
  if AccessibilityReady(FStatus) then FStatus.AccessibleName := SInstructions;
  SetBounds(0, 0, 420, 220);
end;

procedure TInlineTextEditor.Resize;
var
  G, H, W, ButtonW: Integer;
begin
  inherited Resize;
  if (FStatus = nil) or (GetParentForm(Self) = nil) then Exit;
  G := Scale96ToForm(8);
  H := Scale96ToForm(30);
  W := Max(1, ClientWidth - G * 2);
  ButtonW := Min(Scale96ToForm(112), (W - G) div 2);
  FHeading.SetBounds(G, G, W, Scale96ToForm(23));
  FText.SetBounds(G, Scale96ToForm(34), W, Max(Scale96ToForm(48), ClientHeight - Scale96ToForm(112)));
  FApply.SetBounds(G, ClientHeight - Scale96ToForm(70), ButtonW, H);
  FCancel.SetBounds(G + ButtonW + G, FApply.Top, ButtonW, H);
  FStatus.SetBounds(G, ClientHeight - Scale96ToForm(34), W, Scale96ToForm(32));
end;

procedure TInlineTextEditor.UseTheme(const Theme: TChromeTheme);
begin
  Color := Theme.Surface;
  Font.Color := Theme.Text;
  FText.Color := Theme.Surface;
  FText.Font.Color := Theme.Text;
  FHeading.Font.Color := Theme.Text;
  FStatus.Font.Color := Theme.Text;
  FApply.UseTheme(Theme);
  FCancel.UseTheme(Theme);
end;

function TInlineTextEditor.GetModified: Boolean;
begin
  Result := Visible and (FText.Text <> FOriginal);
end;

procedure TInlineTextEditor.StartEdit(const Context: TTextEditContext; const Value: string);
begin
  if (Context.SessionId = '') or (Context.Page < 1) or (Context.ObjectNumber < 1) or (Context.Version < 0) then
    raise EPdf.Create('Select a paragraph in an open PDF');
  if Visible and Modified then
  begin
    if (FContext.SessionId <> Context.SessionId) or (FContext.Page <> Context.Page) or
      (FContext.ObjectNumber <> Context.ObjectNumber) or (FContext.Version <> Context.Version) then
      raise EPdf.Create(SPending);
  end
  else
  begin
    FContext := Context;
    FOriginal := Value;
    FText.Text := Value;
    FError := '';
    FStatus.Caption := SInstructions;
    if AccessibilityReady(FStatus) then FStatus.AccessibleName := SInstructions;
  end;
  FHeading.Caption := Format('Edit page text — page %d', [Context.Page]);
  if AccessibilityReady(FHeading) then FHeading.AccessibleName := FHeading.Caption;
  Visible := True;
  BringToFront;
  if (GetParentForm(Self) <> nil) and GetParentForm(Self).Visible and FText.CanFocus then FText.SetFocus;
end;

procedure TInlineTextEditor.Finish;
begin
  if not Visible then Exit;
  Visible := False;
  FText.Clear;
  FOriginal := '';
  FError := '';
  FContext := Default(TTextEditContext);
  if Assigned(FOnEnd) then FOnEnd(Self);
end;

function TInlineTextEditor.Commit: Boolean;
var
  Target: TTextEditContext;
  Value: string;
begin
  Result := not Visible;
  if Result or FCommitting then Exit;
  if not Modified then
  begin
    Finish;
    Exit(True);
  end;
  Target := FContext;
  Value := FText.Text;
  FCommitting := True;
  try
    try
      if not Assigned(FOnCommit) then raise EPdf.Create('Text editing is not available');
      FOnCommit(Self, Target, Value);
      Finish;
      Result := True;
    except
      on E: EPdf do
      begin
        FError := E.Message;
        FStatus.Caption := FError;
        if AccessibilityReady(FStatus) then
        begin
          FStatus.AccessibleName := FError;
          FStatus.AccessibleValue := FError;
          if FStatus.HandleAllocated then NotifyEditStatus($8019, FStatus.Handle, -4, 0);
        end;
        if (GetParentForm(Self) <> nil) and GetParentForm(Self).Visible and FText.CanFocus then FText.SetFocus;
        Result := False;
      end;
    end;
  finally
    FCommitting := False;
  end;
end;

procedure TInlineTextEditor.Cancel;
begin
  if not FCommitting then Finish;
end;

procedure TInlineTextEditor.ApplyClick(Sender: TObject);
begin
  Commit;
end;

procedure TInlineTextEditor.CancelClick(Sender: TObject);
begin
  Cancel;
end;

procedure TInlineTextEditor.HandleKey(var Key: Word; Shift: TShiftState);
begin
  if not Visible then Exit;
  if (Key = VK_ESCAPE) and (Shift = []) then
  begin
    Key := 0;
    Cancel;
  end
  else if (Key = VK_RETURN) and (Shift = [ssCtrl]) then
  begin
    Key := 0;
    Commit;
  end;
end;

procedure TInlineTextEditor.TextKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  HandleKey(Key, Shift);
end;

end.
