unit pcocrview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Forms, pcbase, pcsession, pccommands, pcocr, pcsettings, pcchrome;

function ReviewScan(Owner: TForm; Commands: TPdfCommands; Settings: TDesktopSettings; Session: TPdfSession; const Pages: TIntArray;
  const Options: TOcrOptions; const Theme: TChromeTheme; Editable: Boolean;
  out Recognized: TOcrPages; out Destination: string): Boolean;
function RunOcrFolder(Owner: TForm; const Source, Destination: string;
  const Options: TOcrOptions): string;

implementation

uses Windows, Types, Math, StrUtils, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls, Dialogs,
  LCLType, fpjson, pcdocument, pcedits, pcdialogs, pcview, pcocrjobs, pcocrreview;

type
  TProtectedOcrJob = class
  private
    FId: QWord;
    FResult: TOcrResult;
  public
    constructor Create(Doc: TPdfDocument; const Pages: TIntArray; const Options: TOcrOptions);
    destructor Destroy; override;
    function Finished: Boolean;
  end;

  TFolderTask = class(TThread)
  private
    FSource, FDestination: string;
    FOptions: TOcrOptions;
    FCurrent, FTotal: LongInt;
    function StopBeforeFile(FileIndex, FileCount: Integer): Boolean;
  protected
    procedure Execute; override;
  public
    ResultText, Problem: string;
    NotRun, SkippedFiles: Integer;
    constructor Create(const Source, Destination: string; const Options: TOcrOptions);
    procedure Progress(out Current, Total: Integer);
  end;

  TOcrPreview = class(TCustomControl)
  private
    FDoc: TPdfDocument;
    FWords: TOcrWords;
    FBoxes: array of TRect;
    FImage: TPixels;
    FImagePlaced: TRect;
    FPage, FWord: Integer;
    FDragging, FSelecting: Boolean;
    FStart, FEnd: TPoint;
    FRegion: TPdfRect;
    FOnWord, FOnRegion: TNotifyEvent;
    procedure SetWord(Value: Integer);
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure ClearPage;
    procedure SetPage(Doc: TPdfDocument; Page: Integer; const Words: TOcrWords);
    property WordIndex: Integer read FWord write SetWord;
    property Region: TPdfRect read FRegion;
    property Selecting: Boolean read FSelecting write FSelecting;
    property OnWord: TNotifyEvent read FOnWord write FOnWord;
    property OnRegion: TNotifyEvent read FOnRegion write FOnRegion;
  end;

  TOcrVerify = class(TForm)
  private type
    TReviewChange = record
      PageIndex, WordIndex, Selection: Integer;
      PreviousWord: TOcrWord;
      PreviousPage: TOcrPage;
    end;
  private
    FCommands: TPdfCommands;
    FSettings: TDesktopSettings;
    FDictionary: TStringList;
    FDictionaryKey: string;
    FSession: TPdfSession;
    FEditable: Boolean;
    FDestination: string;
    FOptions: TOcrOptions;
    FInitialPages: TIntArray;
    FJob: QWord;
    FTimer: TTimer;
    FPreview: TOcrPreview;
    FPageList: TComboBox;
    FWords: TListView;
    FEdit: TEdit;
    FStatus: TLabel;
    FApply, FNext, FRegion, FUpdate, FUndo, FCancel, FDictionaryButton: TButton;
    FPages: TOcrPages;
    FReviewHistory: array of TReviewChange;
    FUpdatingRegion: Boolean;
    FPageIndex, FWordIndex: Integer;
    FSelectedRegion: TPdfRect;
    procedure CancelWork;
    procedure StartWork(const Pages: TIntArray; HasRegion: Boolean; const Region: TPdfRect);
    procedure BeginWork(Sender: TObject);
    procedure Poll(Sender: TObject);
    procedure FillWords;
    procedure PickPage(Sender: TObject);
    procedure PickWord(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure PickPreview(Sender: TObject);
    procedure NextSuspect(Sender: TObject);
    procedure UpdateWord(Sender: TObject);
    procedure UndoReview(Sender: TObject);
    procedure ReviewKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Remember(const Change: TReviewChange);
    procedure SelectWord(Index: Integer);
    procedure EditDictionary(Sender: TObject);
    function IsKnownWord(const Value: string): Boolean;
    procedure SelectRegion(Sender: TObject);
    procedure ReadRegion(Sender: TObject);
    procedure AllowClose(Sender: TObject; var CanClose: Boolean);
    procedure SetBusy(Value: Boolean);
    procedure SetStatus(const Value: string);
    procedure Accept(Sender: TObject);
    function SaveEditable: Boolean;
  public
    constructor CreateVerify(AOwner: TForm; Commands: TPdfCommands; Settings: TDesktopSettings;
      Session: TPdfSession; const Pages: TIntArray;
      const Options: TOcrOptions; Editable: Boolean);
    destructor Destroy; override;
  end;

  TBatchDialog = class(TForm)
  private
    FTask: TFolderTask;
    FTimer: TTimer;
    FStatus: TLabel;
    FAction: TButton;
    FText: TMemo;
    procedure Poll(Sender: TObject);
    procedure ClickAction(Sender: TObject);
    procedure RequestStop;
    procedure AllowClose(Sender: TObject; var CanClose: Boolean);
  public
    constructor CreateBatch(AOwner: TForm; const Source, Destination: string; const Options: TOcrOptions);
    destructor Destroy; override;
  end;

var
  OcrWorker: TOcrWorker;

constructor TProtectedOcrJob.Create(Doc: TPdfDocument; const Pages: TIntArray; const Options: TOcrOptions);
begin
  inherited Create;
  if OcrWorker = nil then OcrWorker := TOcrWorker.Create;
  FId := OcrWorker.Submit(Doc, Pages, Options, False, Default(TPdfRect));
end;

destructor TProtectedOcrJob.Destroy;
begin
  if FId <> 0 then OcrWorker.Cancel(FId);
  inherited Destroy;
end;

function TProtectedOcrJob.Finished: Boolean;
begin
  Result := OcrWorker.TakeResult(FId, FResult);
  if not Result then Exit;
  FId := 0;
  if FResult.Problem <> '' then raise EPdf.Create(FResult.Problem);
end;

constructor TFolderTask.Create(const Source, Destination: string; const Options: TOcrOptions);
begin
  inherited Create(True);
  FSource := Source;
  FDestination := Destination;
  FOptions := Options;
  Start;
end;

function TFolderTask.StopBeforeFile(FileIndex, FileCount: Integer): Boolean;
begin
  Result := Terminated;
  if Result then
    NotRun := FileCount - FileIndex
  else
  begin
    InterlockedExchange(FTotal, FileCount);
    InterlockedExchange(FCurrent, FileIndex + 1);
  end;
end;

procedure TFolderTask.Progress(out Current, Total: Integer);
begin
  Current := InterlockedCompareExchange(FCurrent, 0, 0);
  Total := InterlockedCompareExchange(FTotal, 0, 0);
end;

procedure TFolderTask.Execute;
var
  Workspace: TPdfWorkspace;
  Commands: TPdfCommands;
  Args, Row: TJSONObject;
  Value: TJSONData;
  Results, Skipped: TJSONArray;
  I: Integer;
begin
  InitWorker;
  Workspace := nil;
  Commands := nil;
  Args := nil;
  Value := nil;
  try
    try
      Workspace := TPdfWorkspace.Create;
      Commands := TPdfCommands.Create(Workspace);
      Commands.OcrBatchStopRequested := @StopBeforeFile;
      Args := TJSONObject.Create(['folder', FSource, 'out_dir', FDestination,
        'language', FOptions.Language, 'dpi', FOptions.DPI, 'auto_rotate', FOptions.AutoRotate,
        'deskew', FOptions.Deskew, 'denoise', FOptions.Denoise, 'binarize', FOptions.Binarize,
        'allow_existing_text', FOptions.AllowExistingText, 'skip_text_files', FOptions.SkipTextFiles]);
      Value := Commands.Execute('ocr_recognize_files', Args);
      Results := TJSONArray(Value);
      for I := 0 to Results.Count - 1 do
      begin
        Row := Results.Objects[I];
        ResultText := ResultText + Row.Get('file', '') + '  ';
        if Row.Find('skipped') <> nil then
        begin
          Inc(SkippedFiles);
          ResultText := ResultText + 'Skipped: ' + Row.Strings['skipped'];
        end
        else if Row.Get('ok', False) then ResultText := ResultText + Row.Get('out', '')
        else ResultText := ResultText + Row.Get('error', 'OCR failed');
        if Row.Find('ocr_skipped') <> nil then
        begin
          Skipped := Row.Arrays['ocr_skipped'];
          if Skipped.Count > 0 then ResultText := ResultText + Format('  (%d skipped)', [Skipped.Count]);
        end;
        ResultText := ResultText + LineEnding;
      end;
    except
      on E: Exception do Problem := E.Message;
    end;
  finally
    Value.Free;
    Args.Free;
    Commands.Free;
    Workspace.Free;
  end;
end;

constructor TOcrPreview.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  DoubleBuffered := True;
  AccessibleName := 'Scan and recognized word boxes';
  AccessibleDescription := 'The word list exposes confidence and supports editing with the keyboard.';
  FWord := -1;
end;

procedure TOcrPreview.SetWord(Value: Integer);
begin
  if Value = FWord then Exit;
  FWord := Value;
  Invalidate;
end;

procedure TOcrPreview.ClearPage;
begin
  FDoc := nil;
  FPage := 0;
  FWord := -1;
  FImage := Default(TPixels);
  FImagePlaced := Default(TRect);
  FWords := nil;
  FBoxes := nil;
  FSelecting := False;
  Invalidate;
end;

procedure TOcrPreview.SetPage(Doc: TPdfDocument; Page: Integer; const Words: TOcrWords);
var
  Size: TPageSize;
  Scale: Double;
  W, H, I: Integer;
  A, B: TPoint;
begin
  if (Doc <> FDoc) or (FPage <> Page) then
  begin
    Size := Doc.PageSize(Page);
    Scale := Min(1300 / Size.Width, 1500 / Size.Height);
    W := Max(1, Round(Size.Width * Scale));
    H := Max(1, Round(Size.Height * Scale));
    FImage := Doc.Render(Page, W, H, 0, Types.Rect(0, 0, W, H), False);
  end;
  FDoc := Doc;
  FPage := Page;
  FWords := Words;
  FWord := -1;
  SetLength(FBoxes, Length(Words));
  for I := 0 to High(Words) do
  begin
    A := Doc.PageToPixel(Page, FImage.Width, FImage.Height, 0, Words[I].Box.Left, Words[I].Box.Bottom);
    B := Doc.PageToPixel(Page, FImage.Width, FImage.Height, 0, Words[I].Box.Right, Words[I].Box.Top);
    FBoxes[I] := Types.Rect(Min(A.X, B.X), Min(A.Y, B.Y), Max(A.X, B.X), Max(A.Y, B.Y));
  end;
  Invalidate;
end;

procedure TOcrPreview.Paint;
var
  Bitmap: TBitmap;
  Scale: Double;
  W, H, I: Integer;
  R: TRect;
begin
  Canvas.Brush.Color := RGBToColor(220, 229, 238);
  Canvas.FillRect(ClientRect);
  if Length(FImage.BGRA) = 0 then Exit;
  Scale := Max(0.001, Min((ClientWidth - 24) / FImage.Width, (ClientHeight - 24) / FImage.Height));
  W := Round(FImage.Width * Scale);
  H := Round(FImage.Height * Scale);
  FImagePlaced := Types.Rect((ClientWidth - W) div 2, (ClientHeight - H) div 2,
    (ClientWidth + W) div 2, (ClientHeight + H) div 2);
  Bitmap := TBitmap.Create;
  try
    Bitmap.SetSize(FImage.Width, FImage.Height);
    DrawPixels(Bitmap.Canvas.Handle, FImage, 0, 0);
    Canvas.StretchDraw(FImagePlaced, Bitmap);
  finally
    Bitmap.Free;
  end;
  Canvas.Brush.Style := bsClear;
  for I := 0 to High(FBoxes) do
  begin
    if I = FWord then Canvas.Pen.Color := RGBToColor(17, 79, 191)
    else if FWords[I].Confidence < 55 then Canvas.Pen.Color := RGBToColor(165, 36, 41)
    else if FWords[I].Confidence < 80 then Canvas.Pen.Color := RGBToColor(160, 93, 2)
    else Canvas.Pen.Color := RGBToColor(40, 122, 80);
    Canvas.Pen.Width := 1 + Ord(I = FWord) * 2;
    R := FBoxes[I];
    Canvas.Rectangle(Types.Rect(FImagePlaced.Left + Round(R.Left * Scale),
      FImagePlaced.Top + Round(R.Top * Scale), FImagePlaced.Left + Round(R.Right * Scale),
      FImagePlaced.Top + Round(R.Bottom * Scale)));
  end;
  if FDragging then
  begin
    Canvas.Pen.Color := RGBToColor(17, 79, 191);
    Canvas.Pen.Width := 2;
    Canvas.Rectangle(Types.Rect(Min(FStart.X, FEnd.X), Min(FStart.Y, FEnd.Y),
      Max(FStart.X, FEnd.X), Max(FStart.Y, FEnd.Y)));
  end;
  Canvas.Pen.Width := 1;
  Canvas.Brush.Style := bsSolid;
end;

procedure TOcrPreview.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
  P: TPoint;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (Button <> mbLeft) or not Types.PtInRect(FImagePlaced, Types.Point(X, Y)) then Exit;
  if FSelecting then
  begin
    FStart := Types.Point(X, Y);
    FEnd := FStart;
    FDragging := True;
    MouseCapture := True;
    Exit;
  end;
  P.X := Round((X - FImagePlaced.Left) * FImage.Width / Max(1, FImagePlaced.Width));
  P.Y := Round((Y - FImagePlaced.Top) * FImage.Height / Max(1, FImagePlaced.Height));
  for I := 0 to High(FBoxes) do
    if Types.PtInRect(FBoxes[I], P) then
    begin
      WordIndex := I;
      if Assigned(FOnWord) then FOnWord(Self);
      Break;
    end;
end;

procedure TOcrPreview.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseMove(Shift, X, Y);
  if not FDragging then Exit;
  FEnd := Types.Point(EnsureRange(X, FImagePlaced.Left, FImagePlaced.Right),
    EnsureRange(Y, FImagePlaced.Top, FImagePlaced.Bottom));
  Invalidate;
end;

procedure TOcrPreview.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  X1, Y1, X2, Y2: Double;
  function Pixel(P: TPoint): TPoint;
  begin
    Result.X := Round((P.X - FImagePlaced.Left) * FImage.Width / Max(1, FImagePlaced.Width));
    Result.Y := Round((P.Y - FImagePlaced.Top) * FImage.Height / Max(1, FImagePlaced.Height));
  end;
  procedure Translate(P: TPoint; out XX, YY: Double);
  begin
    P := Pixel(P);
    FDoc.PixelToPage(FPage, FImage.Width, FImage.Height, 0, P.X, P.Y, XX, YY);
  end;
begin
  inherited MouseUp(Button, Shift, X, Y);
  if not FDragging then Exit;
  FDragging := False;
  MouseCapture := False;
  Invalidate;
  if (Abs(FStart.X - FEnd.X) < 4) or (Abs(FStart.Y - FEnd.Y) < 4) then Exit;
  FSelecting := False;
  Translate(FStart, X1, Y1);
  Translate(FEnd, X2, Y2);
  FRegion.Left := Min(X1, X2);
  FRegion.Bottom := Min(Y1, Y2);
  FRegion.Right := Max(X1, X2);
  FRegion.Top := Max(Y1, Y2);
  if Assigned(FOnRegion) then FOnRegion(Self);
end;

function AddButton(Owner: TForm; Parent: TWinControl; const LabelText: string;
  X, Y, Width: Integer; Click: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Owner);
  Result.Parent := Parent;
  Result.Caption := LabelText;
  Result.AccessibleName := LabelText;
  Result.SetBounds(X, Y, Width, 30);
  Result.OnClick := Click;
end;

constructor TOcrVerify.CreateVerify(AOwner: TForm; Commands: TPdfCommands; Settings: TDesktopSettings; Session: TPdfSession;
  const Pages: TIntArray; const Options: TOcrOptions; Editable: Boolean);
var
  Header, Bottom, Buttons, Rail, EditPanel: TPanel;
  LabelText: TLabel;
  Stored: string;
begin
  inherited CreateNew(AOwner);
  FCommands := Commands;
  FSettings := Settings;
  FSession := Session;
  FEditable := Editable;
  FInitialPages := Pages;
  FOptions := Options;
  FDictionaryKey := 'ocr_dictionary_' + Options.Language;
  FDictionary := TStringList.Create;
  FDictionary.Sorted := True;
  FDictionary.CaseSensitive := True;
  FDictionary.Duplicates := dupIgnore;
  Stored := Settings.Data.Get(FDictionaryKey, '');
  if Length(Stored) <= 64 * 1024 then FDictionary.Text := Stored;
  FPageIndex := 0;
  FWordIndex := -1;
  Caption := 'OCR Verify';
  Position := poOwnerFormCenter;
  Width := Min(1070, AOwner.Width);
  Height := Min(745, AOwner.Height);
  Constraints.MinWidth := 660;
  Constraints.MinHeight := 430;
  Font.Assign(AOwner.Font);
  KeyPreview := True;
  OnKeyDown := @ReviewKey;
  Header := TPanel.Create(Self);
  Header.Parent := Self;
  Header.Align := alTop;
  Header.Height := 45;
  Header.BevelOuter := bvNone;
  LabelText := TLabel.Create(Self);
  LabelText.Parent := Header;
  LabelText.Caption := 'Page';
  LabelText.SetBounds(12, 14, 35, 24);
  FPageList := TComboBox.Create(Self);
  FPageList.Parent := Header;
  FPageList.SetBounds(53, 8, 130, 28);
  FPageList.Style := csDropDownList;
  FPageList.AccessibleName := 'OCR review page';
  FPageList.OnChange := @PickPage;
  LabelText.FocusControl := FPageList;
  FNext := AddButton(Self, Header, 'Next suspect', 195, 7, 106, @NextSuspect);
  FRegion := AddButton(Self, Header, 'Re-OCR region', 310, 7, 118, @SelectRegion);
  FDictionaryButton := AddButton(Self, Header, 'Dictionary…', 437, 7, 94, @EditDictionary);
  LabelText := TLabel.Create(Self);
  LabelText.Parent := Header;
  LabelText.Caption := 'Confidence: high ≥80, review 55–79, low <55';
  LabelText.SetBounds(542, 14, 297, 24);

  Bottom := TPanel.Create(Self);
  Bottom.Parent := Self;
  Bottom.Align := alBottom;
  Bottom.Height := 52;
  Bottom.BevelOuter := bvNone;
  FStatus := TLabel.Create(Self);
  FStatus.Parent := Bottom;
  FStatus.SetBounds(12, 16, 375, 20);
  Buttons := TPanel.Create(Self);
  Buttons.Parent := Bottom;
  Buttons.Align := alRight;
  Buttons.Width := 286;
  Buttons.BevelOuter := bvNone;
  FCancel := AddButton(Self, Buttons, 'Cancel', 10, 10, 82, nil);
  FCancel.ModalResult := mrCancel;
  FCancel.Cancel := True;
  if Editable then FApply := AddButton(Self, Buttons, 'Save editable PDF…', 104, 10, 166, @Accept)
  else FApply := AddButton(Self, Buttons, 'Apply searchable text', 104, 10, 166, @Accept);

  Rail := TPanel.Create(Self);
  Rail.Parent := Self;
  Rail.Align := alRight;
  Rail.Width := 330;
  Rail.BevelOuter := bvNone;
  EditPanel := TPanel.Create(Self);
  EditPanel.Parent := Rail;
  EditPanel.Align := alBottom;
  EditPanel.Height := 113;
  EditPanel.BevelOuter := bvNone;
  LabelText := TLabel.Create(Self);
  LabelText.Parent := EditPanel;
  LabelText.Caption := 'Selected word';
  LabelText.SetBounds(8, 10, 240, 22);
  FEdit := TEdit.Create(Self);
  FEdit.Parent := EditPanel;
  FEdit.SetBounds(8, 31, 211, 29);
  FEdit.AccessibleName := 'Selected word correction';
  FEdit.AccessibleDescription := 'Press Enter to store the correction.';
  LabelText.FocusControl := FEdit;
  FUpdate := AddButton(Self, EditPanel, 'Update word', 226, 30, 95, @UpdateWord);
  FUndo := AddButton(Self, EditPanel, 'Undo review edit', 8, 69, 130, @UndoReview);
  FWords := TListView.Create(Self);
  FWords.Parent := Rail;
  FWords.Align := alClient;
  FWords.ReadOnly := True;
  FWords.RowSelect := True;
  FWords.HideSelection := False;
  FWords.AccessibleName := 'Recognized words and confidence';
  FWords.ViewStyle := vsReport;
  FWords.OnSelectItem := @PickWord;
  with FWords.Columns.Add do begin Caption := 'Word'; Width := 211; end;
  with FWords.Columns.Add do begin Caption := 'Confidence'; Width := 104; end;

  FPreview := TOcrPreview.Create(Self);
  FPreview.Parent := Self;
  FPreview.Align := alClient;
  FPreview.OnWord := @PickPreview;
  FPreview.OnRegion := @ReadRegion;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 80;
  FTimer.OnTimer := @Poll;
  OnShow := @BeginWork;
  OnCloseQuery := @AllowClose;
end;

destructor TOcrVerify.Destroy;
begin
  CancelWork;
  FDictionary.Free;
  inherited Destroy;
end;

procedure TOcrVerify.CancelWork;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  if FJob <> 0 then
  begin
    OcrWorker.Cancel(FJob);
    FJob := 0;
  end;
end;

procedure TOcrVerify.StartWork(const Pages: TIntArray; HasRegion: Boolean; const Region: TPdfRect);
begin
  if OcrWorker = nil then OcrWorker := TOcrWorker.Create;
  FJob := OcrWorker.Submit(FSession.Doc, Pages, FOptions, HasRegion, Region);
  SetBusy(True);
  FTimer.Enabled := True;
end;

procedure TOcrVerify.BeginWork(Sender: TObject);
begin
  OnShow := nil;
  StartWork(FInitialPages, False, Default(TPdfRect));
end;

procedure TOcrVerify.SetStatus(const Value: string);
begin
  FStatus.Caption := Value;
  FStatus.AccessibleDescription := Value;
end;

procedure TOcrVerify.SetBusy(Value: Boolean);
var
  P: TOcrPage;
  HasWords: Boolean;
begin
  HasWords := False;
  if not Value then
    for P in FPages do
      if Length(P.Words) > 0 then
      begin
        HasWords := True;
        Break;
      end;
  FPageList.Enabled := not Value;
  FNext.Enabled := HasWords;
  FRegion.Enabled := not Value and (Length(FPages) > 0) and not FPages[FPageIndex].ReadFailed;
  FWords.Enabled := not Value;
  FEdit.Enabled := not Value and (FWordIndex >= 0);
  FUpdate.Enabled := FEdit.Enabled;
  FUndo.Enabled := not Value and (Length(FReviewHistory) > 0);
  FDictionaryButton.Enabled := not Value;
  FApply.Enabled := HasWords;
end;

procedure TOcrVerify.Poll(Sender: TObject);
var
  P: TOcrPage;
  W: TOcrWord;
  RevisedWords: TOcrWords;
  Region: TPdfRect;
  X, Y: Double;
  I, N, Total, FirstNew: Integer;
  LabelText: string;
  Value: TOcrResult;
  Change: TReviewChange;
begin
  if FJob = 0 then Exit;
  if not OcrWorker.TakeResult(FJob, Value) then
  begin
    if FUpdatingRegion then Total := 1 else Total := Length(FInitialPages);
    SetStatus(Format('Recognizing  %d / %d', [OcrWorker.Completed(FJob), Total]));
    Exit;
  end;
  FJob := 0;
  FTimer.Enabled := False;
  FirstNew := -1;
  try
    if Value.Problem <> '' then
    begin
      SetStatus(Value.Problem);
      Exit;
    end;
    if FUpdatingRegion then
    begin
      Region := FSelectedRegion;
      P := Value.Pages[0];
      if Length(P.Words) = 0 then
      begin
        SetStatus('No words found in this region');
        Exit;
      end;
      SetLength(RevisedWords, Length(FPages[FPageIndex].Words) + Length(P.Words));
      N := 0;
      for W in FPages[FPageIndex].Words do
      begin
        X := (W.Box.Left + W.Box.Right) / 2;
        Y := (W.Box.Top + W.Box.Bottom) / 2;
        if (X >= Region.Left) and (X <= Region.Right) and (Y >= Region.Bottom) and (Y <= Region.Top) then
          Continue;
        RevisedWords[N] := W;
        Inc(N);
      end;
      FirstNew := N;
      for W in P.Words do
      begin
        RevisedWords[N] := W;
        Inc(N);
      end;
      SetLength(RevisedWords, N);
      Change := Default(TReviewChange);
      Change.PageIndex := FPageIndex;
      Change.WordIndex := -1;
      Change.Selection := FWordIndex;
      Change.PreviousPage := FPages[FPageIndex];
      Remember(Change);
      FPages[FPageIndex].Words := RevisedWords;
      if FPages[FPageIndex].SkipReason <> '' then
        FPageList.Items[FPageIndex] := FSession.Doc.PageLabel(FPages[FPageIndex].Page);
      FPages[FPageIndex].SkipReason := '';
    end
    else
    begin
      FPages := Value.Pages;
      FPageList.Items.BeginUpdate;
      try
        FPageList.Clear;
        FPageIndex := 0;
        for I := 0 to High(FPages) do
        begin
          LabelText := FSession.Doc.PageLabel(FPages[I].Page);
          if FPages[I].SkipReason <> '' then LabelText := LabelText + ' (skipped)';
          FPageList.Items.Add(LabelText);
          if (Length(FPages[FPageIndex].Words) = 0) and (Length(FPages[I].Words) > 0) then
            FPageIndex := I;
        end;
        FPageList.ItemIndex := FPageIndex;
      finally
        FPageList.Items.EndUpdate;
      end;
    end;
    FillWords;
    SelectWord(FirstNew);
  finally
    SetBusy(False);
    FUpdatingRegion := False;
  end;
end;

procedure TOcrVerify.FillWords;
var
  W: TOcrWord;
  Item: TListItem;
  Sum: Double;
  Suspects, Count: Integer;
begin
  FWordIndex := -1;
  FEdit.Text := '';
  Sum := 0;
  Suspects := 0;
  FWords.Items.BeginUpdate;
  try
    FWords.Items.Clear;
    for W in FPages[FPageIndex].Words do
    begin
      Item := FWords.Items.Add;
      Item.Caption := W.Value;
      if W.Confidence > 100 then Item.SubItems.Add('Corrected')
      else if IsKnownWord(W.Value) then Item.SubItems.Add('Dictionary')
      else Item.SubItems.Add(Format('%.0f%%', [W.Confidence]));
      if (W.Confidence < 80) and not IsKnownWord(W.Value) then Inc(Suspects);
      Sum := Sum + Min(100, W.Confidence);
    end;
  finally
    FWords.Items.EndUpdate;
  end;
  if FPages[FPageIndex].ReadFailed then FPreview.ClearPage
  else FPreview.SetPage(FSession.Doc, FPages[FPageIndex].Page, FPages[FPageIndex].Words);
  Count := Length(FPages[FPageIndex].Words);
  if FPages[FPageIndex].SkipReason <> '' then SetStatus(FPages[FPageIndex].SkipReason + '. OCR skipped it.')
  else if Count = 0 then
  begin
    if FPages[FPageIndex].ExistingWords > 0 then SetStatus('Only existing text was recognized on this page')
    else SetStatus('This page has no recognized words');
  end
  else SetStatus(Format('%d words  |  %.0f%% average  |  %d to review', [Count, Sum / Count, Suspects]));
end;

procedure TOcrVerify.PickPage(Sender: TObject);
begin
  if (FPageList.ItemIndex < 0) or (FPageList.ItemIndex > High(FPages)) then Exit;
  FPageIndex := FPageList.ItemIndex;
  FillWords;
  SetBusy(False);
end;

procedure TOcrVerify.PickWord(Sender: TObject; Item: TListItem; Selected: Boolean);
begin
  if not Selected or (Item = nil) or (Length(FPages) = 0) then Exit;
  FWordIndex := Item.Index;
  if FWordIndex > High(FPages[FPageIndex].Words) then Exit;
  FEdit.Text := FPages[FPageIndex].Words[FWordIndex].Value;
  FPreview.WordIndex := FWordIndex;
  if FJob = 0 then SetBusy(False);
end;

procedure TOcrVerify.PickPreview(Sender: TObject);
begin
  if (FPreview.WordIndex < 0) or (FPreview.WordIndex >= FWords.Items.Count) then Exit;
  FWords.Selected := FWords.Items[FPreview.WordIndex];
  FWords.Selected.MakeVisible(False);
end;

procedure TOcrVerify.NextSuspect(Sender: TObject);
var
  P, K, Start, Count: Integer;
begin
  P := FPageIndex;
  Start := FWordIndex + 1;
  for Count := 0 to Length(FPages) do
  begin
    for K := Start to High(FPages[P].Words) do
      if (FPages[P].Words[K].Confidence < 80) and not IsKnownWord(FPages[P].Words[K].Value) then
      begin
        if P <> FPageIndex then
        begin
          FPageList.ItemIndex := P;
          PickPage(Self);
        end;
        FWords.Selected := FWords.Items[K];
        FWords.Selected.MakeVisible(False);
        if FEdit.CanFocus then FEdit.SetFocus;
        Exit;
      end;
    P := (P + 1) mod Length(FPages);
    Start := 0;
  end;
  SetStatus('No uncertain words remain outside the dictionary');
end;

procedure TOcrVerify.UpdateWord(Sender: TObject);
var
  K: Integer;
  Change: TReviewChange;
  Value: string;
begin
  K := FWordIndex;
  if (FJob <> 0) or (K < 0) or (K > High(FPages[FPageIndex].Words)) then Exit;
  Value := FEdit.Text;
  if (Length(Value) > MaxOcrCorrectionWordBytes) or (Pos(#0, Value) <> 0) then
  begin
    SetStatus('The correction must fit in 4,096 UTF-8 bytes');
    Exit;
  end;
  if Value = FPages[FPageIndex].Words[K].Value then Exit;
  Change := Default(TReviewChange);
  Change.PageIndex := FPageIndex;
  Change.WordIndex := K;
  Change.Selection := K;
  Change.PreviousWord := FPages[FPageIndex].Words[K];
  Remember(Change);
  FPages[FPageIndex].Words[K].Value := Value;
  FPages[FPageIndex].Words[K].Confidence := 101;
  FillWords;
  SelectWord(K);
  SetBusy(False);
end;

procedure TOcrVerify.Remember(const Change: TReviewChange);
var
  N: Integer;
begin
  N := Length(FReviewHistory);
  SetLength(FReviewHistory, N + 1);
  FReviewHistory[N] := Change;
end;

procedure TOcrVerify.SelectWord(Index: Integer);
begin
  if (Index < 0) or (Index >= FWords.Items.Count) then Exit;
  FWords.Selected := FWords.Items[Index];
  FWords.Selected.MakeVisible(False);
end;

procedure TOcrVerify.UndoReview(Sender: TObject);
var
  Change: TReviewChange;
  Index: Integer;
  PageLabel: string;
begin
  if (FJob <> 0) or (Length(FReviewHistory) = 0) then Exit;
  Index := High(FReviewHistory);
  Change := FReviewHistory[Index];
  SetLength(FReviewHistory, Index);
  FPageIndex := Change.PageIndex;
  if Change.WordIndex >= 0 then
    FPages[FPageIndex].Words[Change.WordIndex] := Change.PreviousWord
  else
  begin
    FPages[FPageIndex] := Change.PreviousPage;
    PageLabel := FSession.Doc.PageLabel(Change.PreviousPage.Page);
    if Change.PreviousPage.SkipReason <> '' then PageLabel := PageLabel + ' (skipped)';
    FPageList.Items[FPageIndex] := PageLabel;
  end;
  FPageList.ItemIndex := FPageIndex;
  FillWords;
  SelectWord(Change.Selection);
  SetBusy(False);
end;

procedure TOcrVerify.ReviewKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_RETURN) and (Shift = []) and FEdit.Focused then
  begin
    Key := 0;
    UpdateWord(Self);
  end
  else if (Key = Ord('Z')) and (Shift = [ssCtrl]) and FUndo.Enabled then
  begin
    if FEdit.Focused and (FWordIndex >= 0) and
      (FEdit.Text <> FPages[FPageIndex].Words[FWordIndex].Value) then Exit;
    Key := 0;
    UndoReview(Self);
  end;
end;

function TOcrVerify.IsKnownWord(const Value: string): Boolean;
begin
  Result := (FDictionary.Count > 0) and (FDictionary.IndexOf(OcrDictionaryKey(Value)) >= 0);
end;

procedure TOcrVerify.EditDictionary(Sender: TObject);
var
  Candidate: TStringList;
  Edited, WordText, WordKey, PriorEntry: string;
  HadEntry: Boolean;
  I, KeyIndex: Integer;
begin
  Edited := FDictionary.Text;
  if (FWordIndex >= 0) and (Trim(FEdit.Text) <> '') and not IsKnownWord(FEdit.Text) then
    Edited := Edited + Trim(FEdit.Text) + LineEnding;
  if not EditLongText(Self, 'OCR dictionary', 'Accepted words for ' + FOptions.Language + ', one per line', Edited) then Exit;
  if Length(Edited) > 64 * 1024 then
  begin
    SetStatus('The OCR dictionary can be up to 64 KiB');
    Exit;
  end;
  Candidate := TStringList.Create;
  try
    Candidate.Sorted := True;
    Candidate.CaseSensitive := True;
    Candidate.Duplicates := dupIgnore;
    for WordText in Edited.Split([#13, #10]) do
    begin
      WordKey := OcrDictionaryKey(WordText);
      if WordKey = '' then Continue;
      if (Length(WordKey) > 512) or (Pos(#0, WordKey) > 0) then
      begin
        SetStatus('A dictionary word exceeds its length limit');
        Exit;
      end;
      Candidate.Add(WordKey);
    end;
    PriorEntry := FSettings.Data.Get(FDictionaryKey, '');
    HadEntry := FSettings.Data.Find(FDictionaryKey) <> nil;
    FSettings.Data.Strings[FDictionaryKey] := Candidate.Text;
    try
      FSettings.Save;
    except
      on E: Exception do
      begin
        if HadEntry then FSettings.Data.Strings[FDictionaryKey] := PriorEntry
        else FSettings.Data.Delete(FDictionaryKey);
        SetStatus(E.Message);
        Exit;
      end;
    end;
    FDictionary.Assign(Candidate);
    if Length(FPages) > 0 then
    begin
      KeyIndex := FWordIndex;
      FillWords;
      if (KeyIndex >= 0) and (KeyIndex < FWords.Items.Count) then FWords.Selected := FWords.Items[KeyIndex];
    end;
    I := FDictionary.Count;
    SetStatus(Format('Saved %d accepted dictionary words', [I]));
  finally
    Candidate.Free;
  end;
end;

procedure TOcrVerify.SelectRegion(Sender: TObject);
var
  F: TDialogFields;
  B: TPdfRect;
  Mode: string;
begin
  if not ChooseValue(Self, 'Re-OCR region', 'Region selection', 'Draw on the page',
    TStringArray.Create('Draw on the page', 'Enter coordinates', 'Entire page'), False, Mode) then Exit;
  if Mode = 'Draw on the page' then
  begin
    FPreview.Selecting := True;
    SetStatus('Draw a rectangle over the scan');
    Exit;
  end;
  B := FSession.Doc.PageBounds(FPages[FPageIndex].Page);
  if Mode = 'Enter coordinates' then
  begin
    F := TDialogFields.Create(Field('Left, PDF points', FloatToStr(B.Left)),
      Field('Bottom, PDF points', FloatToStr(B.Bottom)), Field('Right, PDF points', FloatToStr(B.Right)),
      Field('Top, PDF points', FloatToStr(B.Top)));
    if not EditFields(Self, 'OCR region coordinates', F, 'Recognize') then Exit;
    if not TryStrToFloat(F[0].Value, B.Left) or not TryStrToFloat(F[1].Value, B.Bottom) or
      not TryStrToFloat(F[2].Value, B.Right) or not TryStrToFloat(F[3].Value, B.Top) or
      (B.Left >= B.Right) or (B.Bottom >= B.Top) then
    begin
      SetStatus('The region coordinates must form a rectangle');
      Exit;
    end;
  end;
  FSelectedRegion := B;
  ReadRegion(Self);
end;

procedure TOcrVerify.ReadRegion(Sender: TObject);
begin
  if FJob <> 0 then Exit;
  if Sender = FPreview then FSelectedRegion := FPreview.Region;
  FUpdatingRegion := True;
  StartWork(TIntArray.Create(FPages[FPageIndex].Page), True, FSelectedRegion);
end;

procedure TOcrVerify.AllowClose(Sender: TObject; var CanClose: Boolean);
begin
  CancelWork;
  CanClose := True;
end;

procedure TOcrVerify.Accept(Sender: TObject);
var
  P: TOcrPage;
  W: TOcrWord;
begin
  for P in FPages do
    for W in P.Words do
      if Trim(W.Value) <> '' then
      begin
        if not FEditable or SaveEditable then ModalResult := mrOk;
        Exit;
      end;
  SetStatus('Recognize at least one word before applying');
end;

function TOcrVerify.SaveEditable: Boolean;
var
  Dialog: TSaveDialog;
begin
  Result := False;
  Dialog := TSaveDialog.Create(Self);
  try
    Dialog.Filter := 'PDF files|*.pdf';
    Dialog.DefaultExt := 'pdf';
    Dialog.FileName := ChangeFileExt(FSession.Title, '_ocr.pdf');
    Dialog.Options := [ofPathMustExist, ofNoChangeDir];
    if not Dialog.Execute then Exit;
    try
      FCommands.ExportEditableOcr(FSession, FPages, Dialog.FileName);
      FDestination := Dialog.FileName;
      Result := True;
    except
      on E: Exception do MessageDlg('Save editable PDF', E.Message, mtError, [mbOK], 0);
    end;
  finally
    Dialog.Free;
  end;
end;

function ReviewScan(Owner: TForm; Commands: TPdfCommands; Settings: TDesktopSettings; Session: TPdfSession; const Pages: TIntArray;
  const Options: TOcrOptions; const Theme: TChromeTheme; Editable: Boolean;
  out Recognized: TOcrPages; out Destination: string): Boolean;
var
  Form: TOcrVerify;
  Job: TProtectedOcrJob;
begin
  if Length(Pages) > 1000 then raise EPdf.Create('OCR Verify supports at most 1000 pages per job');
  Recognized := nil;
  Destination := '';
  if not (pcCopy in Session.Doc.Access.Allowed) then
  begin
    if Editable then Session.Doc.Require(pcCopy);
    Session.Doc.Require(pcModify);
    Job := TProtectedOcrJob.Create(Session.Doc, Pages, Options);
    try
      Result := WaitForPdfWork(Owner, Theme, @Job.Finished, 'Recognizing text',
        'Reading the selected pages to add searchable text…', 'Cancel');
      if Result then Recognized := Job.FResult.Pages;
    finally
      Job.Free;
    end;
    Exit;
  end;
  Form := TOcrVerify.CreateVerify(Owner, Commands, Settings, Session, Pages, Options, Editable);
  SetTitleTheme(Form, GetRValue(ColorToRGB(Theme.Surface)) < 128);
  try
    Result := Form.ShowModal = mrOk;
    if Result then
    begin
      Recognized := Form.FPages;
      Destination := Form.FDestination;
    end;
  finally
    Form.Free;
  end;
end;

constructor TBatchDialog.CreateBatch(AOwner: TForm; const Source, Destination: string;
  const Options: TOcrOptions);
begin
  inherited CreateNew(AOwner);
  Caption := 'Recognize a folder of PDFs';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 675;
  ClientHeight := 370;
  Font.Assign(AOwner.Font);
  FStatus := TLabel.Create(Self);
  FStatus.Parent := Self;
  FStatus.SetBounds(15, 15, 640, 23);
  FStatus.Caption := 'Recognizing PDFs…';
  FText := TMemo.Create(Self);
  FText.Parent := Self;
  FText.SetBounds(15, 47, 645, 263);
  FText.ReadOnly := True;
  FText.ScrollBars := ssAutoVertical;
  FText.AccessibleName := 'Batch OCR results';
  FAction := AddButton(Self, Self, 'Cancel', 565, 324, 95, @ClickAction);
  FAction.Cancel := True;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := @Poll;
  OnCloseQuery := @AllowClose;
  FTask := TFolderTask.Create(Source, Destination, Options);
end;

destructor TBatchDialog.Destroy;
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

procedure TBatchDialog.Poll(Sender: TObject);
var
  Current, Total: Integer;
  MessageText: string;
begin
  if not FTask.Finished then
  begin
    if FAction.Enabled then
    begin
      FTask.Progress(Current, Total);
      if Current > 0 then
      begin
        MessageText := Format('Recognizing PDF %d of %d…', [Current, Total]);
        if FStatus.Caption <> MessageText then FStatus.Caption := MessageText;
      end;
    end;
    Exit;
  end;
  FTask.WaitFor;
  FTimer.Enabled := False;
  if FTask.Problem <> '' then FStatus.Caption := FTask.Problem
  else
  begin
    if FTask.NotRun = 1 then FStatus.Caption := 'Batch canceled. 1 file was not run.'
    else if FTask.NotRun > 1 then
      FStatus.Caption := Format('Batch canceled. %d files were not run.', [FTask.NotRun])
    else if FTask.SkippedFiles = 1 then FStatus.Caption := 'Batch finished. 1 file already had text.'
    else if FTask.SkippedFiles > 1 then
      FStatus.Caption := Format('Batch finished. %d files already had text.', [FTask.SkippedFiles])
    else FStatus.Caption := 'Batch finished. Review the result for each file.';
    FText.Text := FTask.ResultText;
  end;
  FAction.Caption := 'Close';
  FAction.AccessibleName := FAction.Caption;
  FAction.Enabled := True;
end;

procedure TBatchDialog.ClickAction(Sender: TObject);
begin
  if FTimer.Enabled then RequestStop
  else ModalResult := mrOk;
end;

procedure TBatchDialog.RequestStop;
begin
  if not FAction.Enabled then Exit;
  FTask.Terminate;
  FAction.Enabled := False;
  FStatus.Caption := 'Stopping after the current file…';
end;

procedure TBatchDialog.AllowClose(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not FTimer.Enabled;
  if not CanClose then RequestStop;
end;

function RunOcrFolder(Owner: TForm; const Source, Destination: string;
  const Options: TOcrOptions): string;
var
  Form: TBatchDialog;
begin
  Form := TBatchDialog.CreateBatch(Owner, Source, Destination, Options);
  try
    Form.ShowModal;
    Result := Form.FStatus.Caption;
  finally
    Form.Free;
  end;
end;

finalization
  OcrWorker.Free;

end.
