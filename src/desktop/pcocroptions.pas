unit pcocroptions;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Forms, fpjson, pcbase, pcchrome, pcocr;

function ConfigureOcr(Owner: TForm; const Theme: TChromeTheme; const Settings: TJSONObject;
  Folder: Boolean; PageCount, CurrentPage: Integer; AllowEditable: Boolean;
  out Options: TOcrOptions; out Pages: TIntArray; out Editable: Boolean): Boolean;
procedure StoreOcrSelection(Settings: TJSONObject; const Options: TOcrOptions; Editable, Folder: Boolean;
  AllowEditable: Boolean = True);

implementation

uses Classes, SysUtils, Types, Math, Windows, Graphics, Controls, StdCtrls, ExtCtrls, LCLType;

const
  SettingsName = 'ocr_options';
  ReviewPageLimit = 1000;

type
  TOcrOptionCheck = class(TCheckBox)
  private
    FLabel: TLabel;
  protected
    procedure DoEnter; override;
    procedure DoExit; override;
  end;

  TOcrOptionsForm = class(TForm)
  private
    FTheme: TChromeTheme;
    FModels: TStringArray;
    FLanguages: TListBox;
    FPages, FDpi: TEdit;
    FOutput: TComboBox;
    FAutoRotate, FDeskew, FDenoise, FBinarize, FReadText, FSkipFiles: TCheckBox;
    FStatus: TLabel;
    FConfirm, FAll, FCurrent: TChromeButton;
    FFolder: Boolean;
    FPageCount, FCurrentPage: Integer;
    FOptions: TOcrOptions;
    FSelectedPages: TIntArray;
    FEditable: Boolean;
    function ReadValues(out Options: TOcrOptions; out Pages: TIntArray; out Editable: Boolean): string;
    procedure Changed(Sender: TObject);
    procedure ModelSelectionChanged(Sender: TObject; User: Boolean);
    procedure PaintOutput(Control: TWinControl; Index: Integer; Bounds: TRect; State: TOwnerDrawState);
    procedure SetPages(Sender: TObject);
    procedure Confirm(Sender: TObject);
    procedure Cancel(Sender: TObject);
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor CreateOcr(AOwner: TForm; const Theme: TChromeTheme; Settings: TJSONObject;
      Folder: Boolean; PageCount, CurrentPage: Integer; AllowEditable: Boolean);
  end;

function OcrPreferences(const Settings: TJSONObject): TJSONObject;
var
  Value: TJSONData;
begin
  Result := nil;
  if Settings = nil then Exit;
  Value := Settings.Find(SettingsName);
  if Value is TJSONObject then Result := TJSONObject(Value);
end;

procedure StoreOcrSelection(Settings: TJSONObject; const Options: TOcrOptions; Editable, Folder: Boolean;
  AllowEditable: Boolean);
var
  Saved: TJSONObject;
begin
  if Settings = nil then Exit;
  Saved := OcrPreferences(Settings);
  if Saved = nil then
  begin
    Saved := TJSONObject.Create;
    Settings.Objects[SettingsName] := Saved;
  end;
  Saved.Strings['language'] := Options.Language;
  Saved.Integers['dpi'] := Options.DPI;
  Saved.Booleans['auto_rotate'] := Options.AutoRotate;
  Saved.Booleans['deskew'] := Options.Deskew;
  Saved.Booleans['denoise'] := Options.Denoise;
  Saved.Booleans['binarize'] := Options.Binarize;
  Saved.Booleans['allow_existing_text'] := Options.AllowExistingText;
  if Folder then Saved.Booleans['skip_text_files'] := Options.SkipTextFiles
  else if AllowEditable then Saved.Booleans['editable'] := Editable;
end;

function OcrLanguageLabel(const Model: string): string;
begin
  case Model of
    'ara': Result := 'Arabic';
    'chi_sim': Result := 'Chinese (Simplified)';
    'deu': Result := 'German';
    'eng': Result := 'English';
    'fra': Result := 'French';
    'heb': Result := 'Hebrew';
    'jpn': Result := 'Japanese';
    'jpn_vert': Result := 'Japanese (vertical)';
    'spa': Result := 'Spanish';
    'vie': Result := 'Vietnamese';
    else Exit(Model);
  end;
  Result := Result + ' (' + Model + ')';
end;

procedure TOcrOptionCheck.DoEnter;
begin
  inherited DoEnter;
  if FLabel <> nil then FLabel.Font.Style := [fsUnderline];
end;

procedure TOcrOptionCheck.DoExit;
begin
  inherited DoExit;
  if FLabel <> nil then FLabel.Font.Style := [];
end;

constructor TOcrOptionsForm.CreateOcr(AOwner: TForm; const Theme: TChromeTheme; Settings: TJSONObject;
  Folder: Boolean; PageCount, CurrentPage: Integer; AllowEditable: Boolean);
var
  Saved: TJSONObject;
  Filters: TChromeFrame;
  Options: TOcrOptions;
  Language, Selected: string;
  Dark, Editable: Boolean;
  I: Integer;

  function LabelAt(AParent: TWinControl; const Text: string; X, Y, W: Integer;
    Tone: TColor; Target: TWinControl = nil): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := AParent;
    Result.AutoSize := False;
    Result.SetBounds(X, Y, W, 24);
    Result.Caption := Text;
    Result.Transparent := True;
    Result.Layout := tlCenter;
    Result.Font.Color := Tone;
    Result.FocusControl := Target;
  end;

  function TextBox(const Name, Text: string; X, Y, W: Integer): TEdit;
  begin
    Result := TEdit.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(X, Y, W, 29);
    Result.Text := Text;
    Result.AccessibleName := Name;
    Result.Color := Theme.Surface;
    Result.Font.Color := Theme.Text;
    Result.OnChange := @Changed;
    SetNativeTheme(Result, Dark);
  end;

  function Check(const Name: string; Y: Integer; Checked: Boolean): TCheckBox;
  var
    Box: TOcrOptionCheck;
  begin
    Box := TOcrOptionCheck.Create(Self);
    Box.Parent := Filters;
    Box.AutoSize := False;
    Box.SetBounds(12, Y, 382, 27);
    Box.AccessibleName := Name;
    Box.FLabel := LabelAt(Filters, Name, 34, Y, 354, Theme.Text);
    Box.FLabel.Height := 27;
    Box.FLabel.AccessibleRole := larIgnore;
    Box.Checked := Checked;
    Result := Box;
  end;

  function Button(const Name: string; X, Y, W: Integer; Style: TChromeButtonStyle;
    Handler: TNotifyEvent): TChromeButton;
  begin
    Result := TChromeButton.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(X, Y, W, 33);
    Result.Caption := Name;
    Result.AccessibleName := Name;
    Result.UseTheme(Theme);
    Result.Style := Style;
    Result.OnClick := Handler;
  end;

begin
  inherited CreateNew(AOwner);
  FTheme := Theme;
  FFolder := Folder;
  FPageCount := PageCount;
  FCurrentPage := CurrentPage;
  FModels := AvailableOcrLanguages;
  Options := DefaultOcrOptions;
  Editable := False;
  Saved := OcrPreferences(Settings);
  if Saved <> nil then
  begin
    Options.Language := Saved.Get('language', Options.Language);
    Options.DPI := Saved.Get('dpi', Options.DPI);
    Options.AutoRotate := Saved.Get('auto_rotate', False);
    Options.Deskew := Saved.Get('deskew', False);
    Options.Denoise := Saved.Get('denoise', False);
    Options.Binarize := Saved.Get('binarize', False);
    Options.AllowExistingText := Saved.Get('allow_existing_text', False);
    Options.SkipTextFiles := Saved.Get('skip_text_files', False);
    Editable := Saved.Get('editable', False);
  end;
  if (Options.DPI < 72) or (Options.DPI > 600) then Options.DPI := DefaultOcrOptions.DPI;

  Caption := 'Recognize text';
  if Folder then Caption := 'Recognize a folder of PDFs';
  ClientWidth := 780;
  ClientHeight := 528;
  if Folder then ClientHeight := 448;
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  KeyPreview := True;
  Color := Theme.Surface;
  Font.Assign(AOwner.Font);
  Font.Color := Theme.Text;
  Dark := GetRValue(ColorToRGB(Theme.Surface)) < 128;

  FLanguages := TListBox.Create(Self);
  FLanguages.Parent := Self;
  FLanguages.SetBounds(16, 49, 310, 157);
  FLanguages.MultiSelect := True;
  FLanguages.ExtendedSelect := True;
  FLanguages.Color := Theme.Surface;
  FLanguages.Font.Color := Theme.Text;
  FLanguages.AccessibleName := 'Recognition languages';
  FLanguages.AccessibleDescription := 'Hold Control to add or remove a language, or use Shift to select a range.';
  LabelAt(Self, 'Recognition languages', 16, 18, 310, Theme.Text, FLanguages).Font.Style := [fsBold];
  for Language in FModels do FLanguages.Items.Add(OcrLanguageLabel(Language));
  Selected := '+' + Options.Language + '+';
  for I := 0 to High(FModels) do FLanguages.Selected[I] := Pos('+' + FModels[I] + '+', Selected) > 0;
  if FLanguages.SelCount = 0 then
    for I := 0 to High(FModels) do FLanguages.Selected[I] := FModels[I] = 'eng';
  if (FLanguages.SelCount = 0) and (FLanguages.Count > 0) then FLanguages.Selected[0] := True;
  FLanguages.OnSelectionChange := @ModelSelectionChanged;
  LabelAt(Self, 'Hold Ctrl to select multiple languages.', 16, 214, 310, Theme.Muted);

  FDpi := TextBox('DPI', IntToStr(Options.DPI), 16, 277, 94);
  FDpi.NumbersOnly := True;
  FDpi.MaxLength := 5;
  LabelAt(Self, 'Resolution (DPI)', 16, 251, 245, Theme.Text, FDpi);
  LabelAt(Self, '72–600 DPI', 123, 279, 160, Theme.Muted);

  if not Folder then
  begin
    FPages := TextBox('Pages', IntToStr(CurrentPage), 16, 349, 106);
    FPages.AccessibleDescription := 'Enter one-based page numbers and ranges separated by commas, or all.';
    FPages.MaxLength := 15000;
    LabelAt(Self, 'Pages', 16, 323, 310, Theme.Text, FPages);
    FCurrent := Button('Current page', 130, 347, 124, cbOutline, @SetPages);
    FAll := Button('All', 262, 347, 64, cbOutline, @SetPages);
    LabelAt(Self, 'Example: 1,3,5-8', 16, 382, 310, Theme.Muted);
    if AllowEditable then
    begin
      FOutput := TComboBox.Create(Self);
      FOutput.Parent := Self;
      FOutput.Style := csOwnerDrawFixed;
      FOutput.SetBounds(16, 433, 310, 28);
      FOutput.Color := Theme.Surface;
      FOutput.Font.Color := Theme.Text;
      FOutput.Items.Add('Searchable PDF');
      FOutput.Items.Add('Editable text PDF');
      FOutput.ItemIndex := Ord(Editable);
      FOutput.AccessibleName := 'Output type';
      FOutput.AccessibleDescription := 'Searchable adds invisible text over the scan. Editable creates a separate document.';
      FOutput.OnChange := @Changed;
      FOutput.OnDrawItem := @PaintOutput;
      LabelAt(Self, 'Output type', 16, 407, 310, Theme.Text, FOutput);
      SetNativeTheme(FOutput, Dark);
    end
    else LabelAt(Self, 'Output: Searchable PDF', 16, 411, 310, Theme.Text);
  end
  else LabelAt(Self, 'Output: one searchable PDF per input file', 16, 327, 310, Theme.Text);

  Filters := TChromeFrame.Create(Self);
  Filters.Parent := Self;
  Filters.SetBounds(344, 18, 420, 343);
  Filters.Color := Theme.Surface;
  Filters.UseFrame(Theme.Surface, Theme.Border);
  LabelAt(Filters, 'Preprocessing', 12, 12, 318, Theme.Text).Font.Style := [fsBold];
  FAutoRotate := Check('Straighten sideways or upside-down scans', 49, Options.AutoRotate);
  FDeskew := Check('Straighten skewed text lines', 84, Options.Deskew);
  FDenoise := Check('Remove scan speckle', 119, Options.Denoise);
  FBinarize := Check('Black and white (binarize)', 154, Options.Binarize);
  LabelAt(Filters, 'Existing text', 12, 206, 318, Theme.Text).Font.Style := [fsBold];
  FReadText := Check('Also recognize pages that already have text', 239, Options.AllowExistingText);
  if Folder then FSkipFiles := Check('Skip files that already contain text', 274, Options.SkipTextFiles);
  LabelAt(Filters, 'OCR engine: Tesseract', 12, 312, 318, Theme.Muted);

  FStatus := LabelAt(Self, '', 16, ClientHeight - 48, 434, Theme.Text);
  FStatus.AccessibleName := 'Recognition settings status';
  FStatus.WordWrap := True;
  FStatus.Height := 42;
  Button('Cancel', ClientWidth - 244, ClientHeight - 48, 84, cbPlain, @Cancel);
  FConfirm := Button('Recognize', ClientWidth - 151, ClientHeight - 48, 135, cbPrimary, @Confirm);
  SetNativeTheme(FLanguages, Dark);
  SetTitleTheme(Self, Dark);
  ActiveControl := FLanguages;
  Changed(nil);
end;

function TOcrOptionsForm.ReadValues(out Options: TOcrOptions; out Pages: TIntArray; out Editable: Boolean): string;
var
  I: Integer;
begin
  Options := Default(TOcrOptions);
  Pages := nil;
  Editable := (FOutput <> nil) and (FOutput.ItemIndex = 1);
  try
    for I := 0 to High(FModels) do
      if FLanguages.Selected[I] then
      begin
        if Options.Language <> '' then Options.Language := Options.Language + '+';
        Options.Language := Options.Language + FModels[I];
      end;
    if Length(FModels) = 0 then raise EPdf.Create('No OCR language models were found in the tessdata folder');
    if Options.Language = '' then raise EPdf.Create('Choose at least one recognition language');
    if Length(Options.Language) > 64 then raise EPdf.Create('Choose a shorter combination of recognition languages');
    Options.DPI := RequireInt(Trim(FDpi.Text), 'DPI', 72, 600);
    if not FFolder then
    begin
      Pages := ParsePages(Trim(FPages.Text), FPageCount);
      if Length(Pages) > ReviewPageLimit then raise EPdf.Create('Choose at most 1000 pages for one OCR review');
    end;
    Options.AutoRotate := FAutoRotate.Checked;
    Options.Deskew := FDeskew.Checked;
    Options.Denoise := FDenoise.Checked;
    Options.Binarize := FBinarize.Checked;
    Options.AllowExistingText := FReadText.Checked;
    Options.SkipTextFiles := (FSkipFiles <> nil) and FSkipFiles.Checked;
    Result := '';
  except
    on E: EPdf do Result := E.Message;
  end;
end;

procedure TOcrOptionsForm.Changed(Sender: TObject);
var
  Options: TOcrOptions;
  Pages: TIntArray;
  Editable: Boolean;
  Problem: string;
begin
  if FConfirm = nil then Exit;
  Problem := ReadValues(Options, Pages, Editable);
  FConfirm.Enabled := Problem = '';
  if Problem <> '' then FStatus.Caption := Problem
  else if FFolder then FStatus.Caption := 'Choose the input and output folders after clicking Recognize.'
  else if FOutput = nil then FStatus.Caption := 'Recognize adds searchable text. This PDF restricts text review.'
  else if Editable then FStatus.Caption := 'Review the words before saving an editable copy.'
  else FStatus.Caption := 'Review the words before adding searchable text to this PDF.';
end;

procedure TOcrOptionsForm.ModelSelectionChanged(Sender: TObject; User: Boolean);
begin
  Changed(Sender);
end;

procedure TOcrOptionsForm.PaintOutput(Control: TWinControl; Index: Integer; Bounds: TRect; State: TOwnerDrawState);
var
  C: TCanvas;
begin
  C := FOutput.Canvas;
  C.Brush.Color := FTheme.Surface;
  if odSelected in State then C.Brush.Color := FTheme.Selected;
  C.FillRect(Bounds);
  if (Index < 0) or (Index >= FOutput.Items.Count) then Exit;
  Inc(Bounds.Left, FOutput.Scale96ToForm(5));
  DrawChromeText(C, Bounds, FOutput.Items[Index], FTheme.Text);
  if odFocused in State then C.DrawFocusRect(Bounds);
end;

procedure TOcrOptionsForm.SetPages(Sender: TObject);
begin
  if Sender = FAll then FPages.Text := 'all'
  else FPages.Text := IntToStr(FCurrentPage);
end;

procedure TOcrOptionsForm.Confirm(Sender: TObject);
begin
  FStatus.Caption := ReadValues(FOptions, FSelectedPages, FEditable);
  if FStatus.Caption = '' then ModalResult := mrOk;
end;

procedure TOcrOptionsForm.Cancel(Sender: TObject);
begin
  ModalResult := mrCancel;
end;

procedure TOcrOptionsForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    Key := 0;
    Cancel(Self);
  end
  else if (Key = VK_RETURN) and ((ActiveControl = FDpi) or (ActiveControl = FPages)) then
  begin
    Key := 0;
    if FConfirm.Enabled then Confirm(Self);
  end
  else inherited KeyDown(Key, Shift);
end;

function ConfigureOcr(Owner: TForm; const Theme: TChromeTheme; const Settings: TJSONObject;
  Folder: Boolean; PageCount, CurrentPage: Integer; AllowEditable: Boolean;
  out Options: TOcrOptions; out Pages: TIntArray; out Editable: Boolean): Boolean;
var
  Dialog: TOcrOptionsForm;
begin
  Options := Default(TOcrOptions);
  Pages := nil;
  Editable := False;
  Dialog := TOcrOptionsForm.CreateOcr(Owner, Theme, Settings, Folder, PageCount, CurrentPage, AllowEditable);
  try
    Result := Dialog.ShowModal = mrOk;
    if Result then
    begin
      Options := Dialog.FOptions;
      Pages := Dialog.FSelectedPages;
      Editable := Dialog.FEditable;
    end;
  finally
    Dialog.Free;
  end;
end;

end.
