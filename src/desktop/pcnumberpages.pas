unit pcnumberpages;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Forms, fpjson, pcbase, pcchrome;

function NumberPagesDialog(Owner: TForm; const Theme: TChromeTheme; Count, Current: Integer;
  const Selected: TIntArray; out Arguments: TJSONObject): Boolean;

implementation

uses Classes, SysUtils, Math, Controls, Graphics, StdCtrls, pcdialogs, pcpagelabels;

type
  TNumberPagesForm = class(TModalLayoutForm)
  private
    FFromPage, FToPage, FStart, FPrefix: TEdit;
    FStyle: TComboBox;
    FPreview: TLabel;
    FApply: TButton;
    FCount: Integer;
    FDark: Boolean;
    procedure UpdatePreview(Sender: TObject);
    procedure Shown(Sender: TObject);
  public
    constructor CreateNumbering(AOwner: TForm; const Theme: TChromeTheme; Count, First, Last: Integer);
    function Values: TJSONObject;
  end;

constructor TNumberPagesForm.CreateNumbering(AOwner: TForm; const Theme: TChromeTheme; Count, First, Last: Integer);
const
  Samples: array[0..5] of string = ('1, 2, 3', 'i, ii, iii', 'I, II, III', 'a, b, c', 'A, B, C', 'None (prefix only)');
var
  CancelButton: TButton;
  Sample: string;

  procedure LabelFor(Control: TWinControl; const CaptionText: string; X, Y: Integer);
  var
    LabelControl: TLabel;
  begin
    LabelControl := TLabel.Create(Self);
    LabelControl.Parent := Self;
    LabelControl.Caption := CaptionText;
    LabelControl.Left := X;
    LabelControl.Top := Y;
    LabelControl.FocusControl := Control;
    Control.AccessibleName := CaptionText;
  end;

  function AddEdit(const Title, Value: string; X, Y, Width: Integer): TEdit;
  begin
    Result := TEdit.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(X, Y + 22, Width, 29);
    Result.Color := Theme.Workspace;
    Result.Font.Color := Theme.Text;
    Result.Text := Value;
    LabelFor(Result, Title, X, Y);
  end;

begin
  inherited CreateNew(AOwner);
  FCount := Count;
  Caption := 'Number pages';
  Color := Theme.Surface;
  Font.Color := Theme.Text;
  FDark := Theme.Surface = WorkbenchTheme(True).Surface;
  OnShow := @Shown;
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 470;
  ClientHeight := 333;
  FFromPage := AddEdit('From page', IntToStr(First), 22, 18, 200);
  FToPage := AddEdit(Format('To page (of %d)', [Count]), IntToStr(Last), 246, 18, 202);
  FStyle := TComboBox.Create(Self);
  FStyle.Parent := Self;
  FStyle.Style := csDropDownList;
  FStyle.SetBounds(22, 108, 264, 29);
  FStyle.Color := Theme.Workspace;
  FStyle.Font.Color := Theme.Text;
  for Sample in Samples do FStyle.Items.Add(Sample);
  FStyle.ItemIndex := 0;
  LabelFor(FStyle, 'Numbering style', 22, 86);
  FStart := AddEdit('Start at', '1', 306, 86, 142);
  FPrefix := AddEdit('Prefix', '', 22, 150, 426);
  FPreview := TLabel.Create(Self);
  FPreview.Parent := Self;
  FPreview.AutoSize := False;
  FPreview.WordWrap := True;
  FPreview.SetBounds(22, 216, 426, 55);
  FPreview.AccessibleName := 'Page label preview';
  FPreview.ShowHint := True;
  CancelButton := TButton.Create(Self);
  CancelButton.Parent := Self;
  CancelButton.Caption := 'Cancel';
  CancelButton.Cancel := True;
  CancelButton.ModalResult := mrCancel;
  CancelButton.SetBounds(232, 281, 96, 32);
  FApply := TButton.Create(Self);
  FApply.Parent := Self;
  FApply.Caption := 'Number pages';
  FApply.Default := True;
  FApply.ModalResult := mrOK;
  FApply.SetBounds(338, 281, 110, 32);
  FFromPage.OnChange := @UpdatePreview;
  FToPage.OnChange := @UpdatePreview;
  FStart.OnChange := @UpdatePreview;
  FPrefix.OnChange := @UpdatePreview;
  FStyle.OnChange := @UpdatePreview;
  ActiveControl := FFromPage;
  UpdatePreview(nil);
end;

procedure TNumberPagesForm.Shown(Sender: TObject);
var
  I: Integer;
begin
  SetTitleTheme(Self, FDark);
  for I := 0 to ControlCount - 1 do
    if Controls[I] is TWinControl then SetNativeTheme(TWinControl(Controls[I]), FDark);
end;

procedure TNumberPagesForm.UpdatePreview(Sender: TObject);
var
  First, Last, Start: Integer;
begin
  FApply.Enabled := False;
  FStart.Enabled := FStyle.ItemIndex <> High(NumberingStyles);
  try
    First := RequireInt(FFromPage.Text, 'From page', 1, FCount);
    Last := RequireInt(FToPage.Text, 'To page', First, FCount);
    if FStart.Enabled then Start := RequireInt(FStart.Text, 'Start at', 1, 99999) else Start := 1;
    FPreview.Caption := 'Labels: ' + NumberingPreview(First, Last, NumberingStyles[FStyle.ItemIndex], FPrefix.Text, Start) +
      '. Later pages keep their labels.';
    FApply.Enabled := True;
  except
    on E: EPdf do FPreview.Caption := E.Message;
  end;
  FPreview.Hint := FPreview.Caption;
end;

function TNumberPagesForm.Values: TJSONObject;
var
  Start: Integer;
begin
  if FStart.Enabled then Start := StrToInt(FStart.Text) else Start := 1;
  Result := TJSONObject.Create(['from', StrToInt(FFromPage.Text), 'to', StrToInt(FToPage.Text),
    'style', NumberingStyles[FStyle.ItemIndex], 'prefix', FPrefix.Text, 'start', Start]);
end;

function NumberPagesDialog(Owner: TForm; const Theme: TChromeTheme; Count, Current: Integer;
  const Selected: TIntArray; out Arguments: TJSONObject): Boolean;
var
  Dialog: TNumberPagesForm;
  First, Last, Page: Integer;
begin
  Arguments := nil;
  First := Current;
  Last := Current;
  if Length(Selected) > 0 then
  begin
    First := Count;
    Last := 1;
    for Page in Selected do
    begin
      First := Min(First, Page);
      Last := Max(Last, Page);
    end;
  end;
  Dialog := TNumberPagesForm.CreateNumbering(Owner, Theme, Count, First, Last);
  try
    Result := Dialog.ShowModal = mrOK;
    if Result then Arguments := Dialog.Values;
  finally
    Dialog.Free;
  end;
end;

end.
