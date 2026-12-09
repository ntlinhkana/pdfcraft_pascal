unit pceditpanel;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Controls, Forms, StdCtrls, ExtCtrls, pcchrome;

type
  TEditPanelCommand = procedure(Sender: TObject; const Command: string) of object;

  TEditPdfPanel = class(TDarkScrollContainer)
  private
    FBody: TPanel;
    FButtons: array of TChromeButton;
    FStatus: TStaticText;
    FOnCommand: TEditPanelCommand;
    FHasDocument, FCanModify, FCanCopy: Boolean;
    procedure CommandClick(Sender: TObject);
    procedure FitControls;
    function AddButton(const CaptionText, Command: string; Style: TChromeButtonStyle): TChromeButton;
  protected
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure ApplyTheme(const Theme: TChromeTheme);
    procedure SetAvailability(HasDocument, CanModify, CanCopy: Boolean);
    procedure FocusFirst;
    procedure SetStatus(const MessageText: string);
    property OnCommand: TEditPanelCommand read FOnCommand write FOnCommand;
  end;

implementation

uses Math, LCLType;

resourcestring
  SEditPdf = 'Edit PDF';
  SEditTextImages = 'Edit text and images';
  SEditExistingText = 'Edit existing text';
  SAddText = 'Add page text';
  SAddImage = 'Place an image';
  SChooseArtwork = 'Choose artwork';
  SCropPages = 'Crop pages';
  SAddLink = 'Create link';
  SDecorate = 'Page decorations';
  SOrganize = 'Organize pages';
  SMore = 'Use the canvas to select text or artwork. Keyboard focus stays in the selected tool.';

const
  Commands: array[0..8] of string = (
    'edit_mode', 'edit_text', 'add_text', 'add_image', 'choose_artwork', 'crop', 'add_link', 'decorate', 'organize');
  Captions: array[0..8] of string = (
    'Edit text and images', 'Edit existing text', 'Add page text', 'Place an image',
    'Choose artwork', 'Crop pages', 'Create link', 'Page decorations', 'Organize pages');

constructor TEditPdfPanel.Create(AOwner: TComponent);
var
  I: Integer;
begin
  inherited Create(AOwner);
  if AOwner is TWinControl then Parent := TWinControl(AOwner);
  BorderStyle := bsNone;
  HorzScrollBar.Visible := False;
  VertScrollBar.Tracking := True;
  FBody := TPanel.Create(Self);
  FBody.Parent := Self;
  FBody.BevelOuter := bvNone;
  for I := 0 to High(Commands) do
    if I = 0 then AddButton(Captions[I], Commands[I], cbPrimary)
    else AddButton(Captions[I], Commands[I], cbOutline);
  FStatus := TStaticText.Create(Self);
  FStatus.Parent := FBody;
  FStatus.AutoSize := False;
  FStatus.Caption := SMore;
  if AccessibilityReady(FStatus) then
  begin
    FStatus.AccessibleName := SMore;
    FStatus.AccessibleDescription := SMore;
  end;
  SetBounds(0, 0, 300, 520);
  SetAvailability(False, False, False);
end;

function TEditPdfPanel.AddButton(const CaptionText, Command: string; Style: TChromeButtonStyle): TChromeButton;
begin
  Result := TChromeButton.Create(Self);
  Result.Parent := FBody;
  Result.Caption := CaptionText;
  if AccessibilityReady(Result) then Result.AccessibleName := CaptionText;
  Result.Style := Style;
  Result.Tag := Length(FButtons);
  Result.OnClick := @CommandClick;
  Insert(Result, FButtons, Length(FButtons));
end;

procedure TEditPdfPanel.CommandClick(Sender: TObject);
begin
  if Assigned(FOnCommand) then FOnCommand(Self, Commands[TChromeButton(Sender).Tag]);
end;

procedure TEditPdfPanel.FitControls;
var
  Gap, PanelWidth, Y, ButtonHeight, I: Integer;
begin
  if (FStatus = nil) or (GetParentForm(Self) = nil) then Exit;
  Gap := Scale96ToForm(8);
  PanelWidth := Max(1, ClientWidth - Gap * 2);
  Y := Gap;
  for I := 0 to High(FButtons) do
  begin
    ButtonHeight := Scale96ToForm(38);
    FButtons[I].SetBounds(Gap, Y, PanelWidth, ButtonHeight);
    Inc(Y, ButtonHeight + Scale96ToForm(5));
  end;
  FStatus.SetBounds(Gap, Y + Gap, PanelWidth, Scale96ToForm(70));
  FBody.SetBounds(0, 0, ClientWidth, Y + Gap + FStatus.Height + Gap);
end;

procedure TEditPdfPanel.Resize;
begin
  inherited Resize;
  FitControls;
end;

procedure TEditPdfPanel.ApplyTheme(const Theme: TChromeTheme);
var
  I: Integer;
begin
  UseTheme(Theme);
  Color := Theme.Surface;
  FBody.Color := Theme.Surface;
  Font.Color := Theme.Text;
  FStatus.Font.Color := Theme.Text;
  for I := 0 to High(FButtons) do FButtons[I].UseTheme(Theme);
  FitControls;
end;

procedure TEditPdfPanel.SetAvailability(HasDocument, CanModify, CanCopy: Boolean);
var
  I: Integer;
  EnabledValue: Boolean;
begin
  FHasDocument := HasDocument;
  FCanModify := CanModify;
  FCanCopy := CanCopy;
  for I := 0 to High(FButtons) do
  begin
    case Commands[I] of
      'edit_mode', 'edit_text', 'choose_artwork': EnabledValue := HasDocument and CanModify and CanCopy;
      'add_text', 'add_image', 'crop', 'add_link', 'decorate', 'organize': EnabledValue := HasDocument and CanModify;
      else EnabledValue := HasDocument;
    end;
    FButtons[I].Enabled := EnabledValue;
  end;
end;

procedure TEditPdfPanel.FocusFirst;
var
  ParentForm: TCustomForm;
begin
  ParentForm := GetParentForm(Self);
  if (ParentForm <> nil) and ParentForm.Visible and (Length(FButtons) > 0) and
    FButtons[0].Enabled and FButtons[0].CanFocus then FButtons[0].SetFocus;
end;

procedure TEditPdfPanel.SetStatus(const MessageText: string);
begin
  FStatus.Caption := MessageText;
  if AccessibilityReady(FStatus) then
  begin
    FStatus.AccessibleName := MessageText;
    FStatus.AccessibleDescription := MessageText;
  end;
end;

end.
