unit pccombineview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses
  Classes, SysUtils, Types, Controls, Graphics, Forms, StdCtrls, ExtCtrls,
  Dialogs, Menus, Contnrs, LCLType, pcbase, pcchrome, pcdocument;

type
  TCombinePickFiles = function(Multi: Boolean; out Files: TStringArray): Boolean of object;
  TCombinePasswordEvent = function(Sender: TObject; const FileName, Problem: string;
    out Password: string): Boolean of object;
  TCombineResultEvent = procedure(Sender: TObject; const Data: TBytes;
    const Caption: string) of object;

  TCombineSource = class
  public
    Name, Path, Password, Range, Problem, Note: string;
    PdfBytes: TBytes;
    PageCount: Integer;
    Locked, Selected, OpenDocument: Boolean;
    function Clone: TCombineSource;
    function Selection: TIntArray;
    function RangeError: string;
  end;

  TCombineView = class;

  TCombineRow = class(TChromeFrame)
  private
    FView: TCombineView;
    FIndex: Integer;
    FDragX, FDragY: Integer;
    FDragging: Boolean;
  protected
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor CreateRow(AOwner: TComponent; AView: TCombineView; Index: Integer);
  end;

  TCombineView = class(TChromeFrame)
  private
    FTheme: TChromeTheme;
    FDark: Boolean;
    FEntries, FRows: TObjectList;
    FUndo, FRedo: TList;
    FScroll: TScrollBox;
    FListHost, FHeader, FToolbar, FFooter: TPanel;
    FTitle, FHint, FSummary, FEmpty, FProblem: TLabel;
    FCombine, FAdd, FOpen, FUp, FDown, FRemove, FUnlock, FUndoButton,
      FRedoButton, FGridButton, FListButton, FClose: TChromeButton;
    FGrid: Boolean;
    FAnchor, FDragIndex: Integer;
    FDragging: Boolean;
    FOnPickFiles: TCombinePickFiles;
    FOnPassword: TCombinePasswordEvent;
    FOnResult: TCombineResultEvent;
    FOnOpenDocuments: TNotifyEvent;
    FOnClose: TNotifyEvent;
    procedure AddFilesClick(Sender: TObject);
    procedure AddOpenClick(Sender: TObject);
    procedure AddFolderClick(Sender: TObject);
    procedure MoveUpClick(Sender: TObject);
    procedure MoveDownClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure UnlockClick(Sender: TObject);
    procedure UndoClick(Sender: TObject);
    procedure RedoClick(Sender: TObject);
    procedure GridClick(Sender: TObject);
    procedure ListClick(Sender: TObject);
    procedure CombineClick(Sender: TObject);
    procedure CloseClick(Sender: TObject);
    procedure RangeExit(Sender: TObject);
    procedure RangeKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure RowClick(Sender: TObject);
    procedure RefreshRows;
    procedure UpdateButtons;
    procedure UpdateSummary;
    procedure SaveSnapshot;
    procedure ClearHistory(List: TList);
    function MakeSnapshot: TObject;
    procedure RestoreSnapshot(ASnapshot: TObject);
    procedure SelectRow(Index: Integer; Shift: TShiftState);
    procedure BeginRowDrag(Index: Integer);
    procedure EndRowDrag(Index: Integer; const Point: TPoint);
    procedure MoveTo(Index, Destination: Integer);
    procedure SetRange(Index: Integer; const Value: string);
    procedure SetNativeControls;
    function CreateButton(const ACaption: string; X, AWidth: Integer; Glyph: Word;
      Handler: TNotifyEvent; Style: TChromeButtonStyle = cbOutline): TChromeButton;
    function OpenSource(const APath, APassword: string; out Source: TCombineSource): Boolean;
    function AddOne(const APath: string): Boolean;
    function BuildCombined(out Data: TBytes; out ACaption: string): Boolean;
    function EntryAt(Index: Integer): TCombineSource;
    function SelectedCount: Integer;
    function FirstSelected: Integer;
    function HasLockedSelection: Boolean;
    function StatusText(Source: TCombineSource): string;
    procedure SetMessage(const Value: string; Bad: Boolean = False);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure UseTheme(const Theme: TChromeTheme; Dark: Boolean);
    procedure Clear;
    procedure AddPaths(const APaths: TStringArray; Dropped: Boolean = False);
    procedure AddPath(const APath: string; Dropped: Boolean = False);
    procedure AddSource(const AName, APath: string; const Data: TBytes;
      const APassword, ANote: string; OpenDocument: Boolean = False);
    procedure AddDropped(const APaths: array of string);
    procedure AddOpenDocument(const AName, APath: string; const Data: TBytes;
      const APassword, ANote: string);
    procedure UnlockSelected;
    function CanUndo: Boolean;
    function CanRedo: Boolean;
    property OnPickFiles: TCombinePickFiles read FOnPickFiles write FOnPickFiles;
    property OnPassword: TCombinePasswordEvent read FOnPassword write FOnPassword;
    property OnResult: TCombineResultEvent read FOnResult write FOnResult;
    property OnOpenDocuments: TNotifyEvent read FOnOpenDocuments write FOnOpenDocuments;
    property OnClose: TNotifyEvent read FOnClose write FOnClose;
    property Count: Integer read SelectedCount;
  end;

implementation

uses Math, StrUtils, pcsource, pcpages, pcsession;

type
  TCombineSnapshot = class
  public
    Entries: TObjectList;
    constructor Create;
    destructor Destroy; override;
  end;

constructor TCombineSnapshot.Create;
begin
  inherited Create;
  Entries := TObjectList.Create(True);
end;

destructor TCombineSnapshot.Destroy;
begin
  Entries.Free;
  inherited Destroy;
end;

function TCombineSource.Clone: TCombineSource;
begin
  Result := TCombineSource.Create;
  Result.Name := Name;
  Result.Path := Path;
  Result.Password := Password;
  Result.Range := Range;
  Result.Problem := Problem;
  Result.Note := Note;
  Result.PdfBytes := Copy(PdfBytes);
  Result.PageCount := PageCount;
  Result.Locked := Locked;
  Result.Selected := Selected;
  Result.OpenDocument := OpenDocument;
end;

function TCombineSource.Selection: TIntArray;
begin
  if PageCount < 1 then raise EPdf.Create('The source has no selectable pages');
  if Trim(Range) = '' then Exit(AllPages(PageCount));
  Result := ParsePages(Range, PageCount);
end;

function TCombineSource.RangeError: string;
begin
  try
    Selection;
    Result := '';
  except
    on E: Exception do Result := E.Message;
  end;
end;

constructor TCombineRow.CreateRow(AOwner: TComponent; AView: TCombineView; Index: Integer);
begin
  inherited Create(AOwner);
  FView := AView;
  FIndex := Index;
  BevelOuter := bvNone;
  ParentBackground := False;
  DoubleBuffered := True;
  TabStop := True;
end;

procedure TCombineRow.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Button <> mbLeft then Exit;
  FDragX := X;
  FDragY := Y;
  FDragging := False;
  FView.SelectRow(FIndex, Shift);
  FView.BeginRowDrag(FIndex);
end;

procedure TCombineRow.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseMove(Shift, X, Y);
  if not (ssLeft in Shift) then Exit;
  if (Abs(X - FDragX) > 5) or (Abs(Y - FDragY) > 5) then FDragging := True;
end;

procedure TCombineRow.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  P: TPoint;
begin
  inherited MouseUp(Button, Shift, X, Y);
  if (Button <> mbLeft) or not FDragging then Exit;
  P := ClientToScreen(Types.Point(X, Y));
  FView.EndRowDrag(FIndex, P);
end;

function TCombineView.CreateButton(const ACaption: string; X, AWidth: Integer;
  Glyph: Word; Handler: TNotifyEvent; Style: TChromeButtonStyle): TChromeButton;
begin
  Result := TChromeButton.Create(Self);
  Result.Parent := FToolbar;
  Result.Caption := ACaption;
  Result.Glyph := Glyph;
  Result.Style := Style;
  Result.SetBounds(X, 5, AWidth, 32);
  Result.OnClick := Handler;
  Result.Hint := ACaption;
  Result.ShowHint := True;
  Result.AccessibleName := ACaption;
end;

constructor TCombineView.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  if AOwner is TWinControl then Parent := TWinControl(AOwner);
  Align := alClient;
  BevelOuter := bvNone;
  ParentBackground := False;
  FEntries := TObjectList.Create(True);
  FRows := TObjectList.Create(False);
  FUndo := TList.Create;
  FRedo := TList.Create;
  FGrid := True;
  FAnchor := -1;
  FDragIndex := -1;
  FTheme := WorkbenchTheme(False);

  FHeader := TPanel.Create(Self);
  FHeader.Parent := Self;
  FHeader.Align := alTop;
  FHeader.Height := 65;
  FHeader.BevelOuter := bvNone;
  FHeader.ParentBackground := False;

  FTitle := TLabel.Create(Self);
  FTitle.Parent := FHeader;
  FTitle.Caption := 'Combine files';
  FTitle.SetBounds(18, 10, 240, 25);
  FTitle.Font.Height := -20;
  FTitle.Font.Style := [fsBold];

  FHint := TLabel.Create(Self);
  FHint.Parent := FHeader;
  FHint.Caption := 'Files are combined in the order shown. Drag them to change it.';
  FHint.SetBounds(18, 38, 570, 20);
  FHint.AutoSize := False;

  FCombine := TChromeButton.Create(Self);
  FCombine.Parent := FHeader;
  FCombine.Caption := 'Combine';
  FCombine.Glyph := IconPages;
  FCombine.Style := cbPrimary;
  FCombine.SetBounds(610, 15, 125, 36);
  FCombine.OnClick := @CombineClick;
  FCombine.AccessibleName := 'Combine';

  FClose := TChromeButton.Create(Self);
  FClose.Parent := FHeader;
  FClose.Caption := 'Close';
  FClose.Glyph := IconClose;
  FClose.Style := cbPlain;
  FClose.Align := alRight;
  FClose.Width := 70;
  FClose.OnClick := @CloseClick;
  FClose.AccessibleName := 'Close combine workspace';

  FToolbar := TPanel.Create(Self);
  FToolbar.Parent := Self;
  FToolbar.Align := alTop;
  FToolbar.Height := 44;
  FToolbar.BevelOuter := bvNone;
  FToolbar.ParentBackground := False;
  FAdd := CreateButton('Add files…', 8, 102, IconAdd, @AddFilesClick, cbPill);
  FOpen := CreateButton('Add open documents', 116, 151, IconDocument, @AddOpenClick);
  FUp := CreateButton('Move up', 275, 88, IconChevronUp, @MoveUpClick);
  FDown := CreateButton('Move down', 369, 98, IconChevronDown, @MoveDownClick);
  FRemove := CreateButton('Remove', 473, 82, IconClose, @RemoveClick);
  FUnlock := CreateButton('Unlock…', 561, 90, IconLock, @UnlockClick);
  FUndoButton := CreateButton('Undo', 659, 70, IconChevronUp, @UndoClick);
  FRedoButton := CreateButton('Redo', 735, 70, IconChevronDown, @RedoClick);
  FGridButton := CreateButton('Grid', 811, 62, IconGrid, @GridClick, cbOutline);
  FListButton := CreateButton('List', 879, 62, IconLayout, @ListClick, cbOutline);

  FListHost := TPanel.Create(Self);
  FListHost.Parent := Self;
  FListHost.Align := alClient;
  FListHost.BevelOuter := bvNone;
  FListHost.ParentBackground := False;

  FScroll := TScrollBox.Create(Self);
  FScroll.Parent := FListHost;
  FScroll.Align := alClient;
  FScroll.BorderStyle := bsNone;

  FEmpty := TLabel.Create(Self);
  FEmpty.Parent := FListHost;
  FEmpty.Caption := 'Add the files to combine'#13#10'Drop PDFs, images, text files or folders here, or choose them.';
  FEmpty.AutoSize := False;
  FEmpty.Alignment := taCenter;
  FEmpty.Layout := tlCenter;
  FEmpty.SetBounds(80, 150, 620, 70);
  FEmpty.Font.Height := -17;

  FProblem := TLabel.Create(Self);
  FProblem.Parent := Self;
  FProblem.Align := alBottom;
  FProblem.Height := 25;
  FProblem.AutoSize := False;
  FProblem.BorderSpacing.Around := 8;

  FFooter := TPanel.Create(Self);
  FFooter.Parent := Self;
  FFooter.Align := alBottom;
  FFooter.Height := 28;
  FFooter.BevelOuter := bvNone;
  FFooter.ParentBackground := False;
  FSummary := TLabel.Create(Self);
  FSummary.Parent := FFooter;
  FSummary.Align := alClient;
  FSummary.Caption := '';
  FSummary.BorderSpacing.Left := 15;
  FSummary.Layout := tlCenter;

  UpdateButtons;
end;

destructor TCombineView.Destroy;
begin
  ClearHistory(FUndo);
  ClearHistory(FRedo);
  FUndo.Free;
  FRedo.Free;
  FRows.Free;
  FEntries.Free;
  inherited Destroy;
end;

procedure TCombineView.SetNativeControls;
begin
end;

procedure TCombineView.UseTheme(const Theme: TChromeTheme; Dark: Boolean);
var
  I: Integer;
begin
  FTheme := Theme;
  FDark := Dark;
  Color := Theme.Workspace;
  FHeader.Color := Theme.Workspace;
  FToolbar.Color := Theme.Workspace;
  FListHost.Color := Theme.Workspace;
  FListHost.ParentColor := False;
  FScroll.Color := Theme.Workspace;
  FScroll.ParentColor := False;
  FFooter.Color := Theme.Workspace;
  FProblem.Color := Theme.Workspace;
  FTitle.Font.Color := Theme.Text;
  FHint.Font.Color := Theme.Muted;
  FSummary.Font.Color := Theme.Muted;
  FEmpty.Font.Color := Theme.Muted;
  FProblem.Font.Color := Theme.Primary;
  for I := 0 to ComponentCount - 1 do
  begin
    if Components[I] is TChromeButton then TChromeButton(Components[I]).UseTheme(Theme)
    else if Components[I] is TLabel then TLabel(Components[I]).Font.Color := Theme.Text
    else if Components[I] is TEdit then
    begin
      TEdit(Components[I]).Color := Theme.Surface;
      TEdit(Components[I]).Font.Color := Theme.Text;
    end;
  end;
  SetNativeControls;
  RefreshRows;
end;

procedure TCombineView.ClearHistory(List: TList);
var
  I: Integer;
begin
  for I := List.Count - 1 downto 0 do TObject(List[I]).Free;
  List.Clear;
end;

function TCombineView.MakeSnapshot: TObject;
var
  Snapshot: TCombineSnapshot;
  I: Integer;
begin
  Snapshot := TCombineSnapshot.Create;
  for I := 0 to FEntries.Count - 1 do Snapshot.Entries.Add(TCombineSource(FEntries[I]).Clone);
  Result := Snapshot;
end;

procedure TCombineView.RestoreSnapshot(ASnapshot: TObject);
var
  S: TCombineSnapshot;
  I: Integer;
begin
  S := TCombineSnapshot(ASnapshot);
  FEntries.Free;
  FEntries := S.Entries;
  S.Entries := nil;
  S.Free;
  for I := 0 to FEntries.Count - 1 do TCombineSource(FEntries[I]).Selected := False;
  FAnchor := -1;
  RefreshRows;
end;

procedure TCombineView.SaveSnapshot;
begin
  FUndo.Add(MakeSnapshot);
  ClearHistory(FRedo);
end;

procedure TCombineView.Clear;
begin
  if FEntries.Count = 0 then Exit;
  SaveSnapshot;
  FEntries.Clear;
  RefreshRows;
end;

function TCombineView.EntryAt(Index: Integer): TCombineSource;
begin
  if (Index < 0) or (Index >= FEntries.Count) then Exit(nil);
  Result := TCombineSource(FEntries[Index]);
end;

function TCombineView.SelectedCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FEntries.Count - 1 do
    if TCombineSource(FEntries[I]).Selected then Inc(Result);
end;

function TCombineView.FirstSelected: Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to FEntries.Count - 1 do
    if TCombineSource(FEntries[I]).Selected then Exit(I);
end;

function TCombineView.HasLockedSelection: Boolean;
var
  I: Integer;
  S: TCombineSource;
begin
  Result := False;
  for I := 0 to FEntries.Count - 1 do
  begin
    S := TCombineSource(FEntries[I]);
    if S.Selected and S.Locked then Exit(True);
  end;
end;

function TCombineView.StatusText(Source: TCombineSource): string;
begin
  if Source.Locked then Result := 'Locked'
  else if Source.Problem <> '' then Result := Source.Problem
  else if Source.RangeError <> '' then Result := Source.RangeError
  else if Source.Note <> '' then Result := Source.Note
  else Result := 'Ready';
end;

procedure TCombineView.SetMessage(const Value: string; Bad: Boolean);
begin
  FProblem.Caption := Value;
  if Bad then FProblem.Font.Color := FTheme.Primary else FProblem.Font.Color := FTheme.Muted;
  FProblem.Visible := Value <> '';
end;

procedure TCombineView.UpdateSummary;
var
  I, Pages, Files: Integer;
  S: TCombineSource;
  R: string;
begin
  Files := FEntries.Count;
  Pages := 0;
  for I := 0 to FEntries.Count - 1 do
  begin
    S := TCombineSource(FEntries[I]);
    R := S.RangeError;
    if (R = '') and not S.Locked and (S.Problem = '') then
      try Inc(Pages, Length(S.Selection)); except end;
  end;
  if Files = 0 then FSummary.Caption := ''
  else FSummary.Caption := Format('%d file(s)  ·  %d page(s)', [Files, Pages]);
end;

procedure TCombineView.UpdateButtons;
begin
  FUp.Enabled := FirstSelected > 0;
  FDown.Enabled := (FirstSelected >= 0) and (FirstSelected < FEntries.Count - 1);
  FRemove.Enabled := SelectedCount > 0;
  FUnlock.Enabled := HasLockedSelection;
  FUndoButton.Enabled := CanUndo;
  FRedoButton.Enabled := CanRedo;
  FCombine.Enabled := FEntries.Count >= 2;
  FGridButton.Selected := FGrid;
  FListButton.Selected := not FGrid;
end;

procedure TCombineView.RefreshRows;
var
  I, Y, H, W: Integer;
  Row: TCombineRow;
  S: TCombineSource;
  NameLabel, Detail, Status: TLabel;
  RangeEdit: TEdit;
  Thumb: TImage;
  Doc: TPdfDocument;
  Pixels: TPixels;
  Stream: TMemoryStream;
  Size: TPageSize;
  Png: TPicture;
begin
  for I := FRows.Count - 1 downto 0 do TCombineRow(FRows[I]).Free;
  FRows.Clear;
  FEmpty.Visible := FEntries.Count = 0;
  FScroll.Visible := FEntries.Count > 0;
  if FEntries.Count = 0 then
  begin
    UpdateSummary;
    UpdateButtons;
    Exit;
  end;
  FEmpty.Visible := False;
  Y := 12;
  W := Max(400, FListHost.ClientWidth - 30);
  H := IfThen(FGrid, 164, 82);
  for I := 0 to FEntries.Count - 1 do
  begin
    S := TCombineSource(FEntries[I]);
    Row := TCombineRow.CreateRow(Self, Self, I);
    Row.Parent := FScroll;
    Row.SetBounds(12, Y, W, H);
    Row.Anchors := [akLeft, akTop, akRight];
    Row.UseFrame(IfThen(S.Selected, FTheme.Selected, FTheme.Surface), FTheme.Border);
    FRows.Add(Row);

    if FGrid then
    begin
      Thumb := TImage.Create(Row);
      Thumb.Parent := Row;
      Thumb.SetBounds(10, 10, 92, 138);
      Thumb.Stretch := True;
      Thumb.Proportional := True;
      try
        if (not S.Locked) and (S.Problem = '') and (Length(S.PdfBytes) > 0) then
        begin
          Doc := TPdfDocument.Create(S.PdfBytes, S.Password);
          try
            Size := Doc.PageSize(1);
            if Size.Width > 0 then
              Pixels := Doc.Render(1, 84, Max(1, Round(84 * Size.Height / Size.Width)), 0,
                Types.Rect(0, 0, 84, Max(1, Round(84 * Size.Height / Size.Width))));
            Stream := TMemoryStream.Create;
            try
              PixelsToPng(Pixels, Stream);
              Stream.Position := 0;
              Png := TPicture.Create;
              try
                Png.LoadFromStream(Stream);
                Thumb.Picture.Assign(Png);
              finally
                Png.Free;
              end;
            finally
              Stream.Free;
            end;
          finally
            Doc.Free;
          end;
        end;
      except
        Thumb.Picture.Clear;
      end;
    end;

    NameLabel := TLabel.Create(Row);
    NameLabel.Parent := Row;
    NameLabel.Caption := S.Name;
    NameLabel.AutoSize := False;
    NameLabel.Font.Style := [fsBold];
    if FGrid then NameLabel.SetBounds(117, 13, W - 132, 24)
    else NameLabel.SetBounds(14, 10, W - 28, 22);
    NameLabel.OnClick := @RowClick;

    Detail := TLabel.Create(Row);
    Detail.Parent := Row;
    Detail.AutoSize := False;
    Detail.Caption := Format('%d page(s)  ·  %s', [S.PageCount, ExtractFileName(S.Path)]);
    if FGrid then Detail.SetBounds(117, 39, W - 132, 20)
    else Detail.SetBounds(14, 33, W - 28, 18);
    Detail.Font.Color := FTheme.Muted;
    Detail.OnClick := @RowClick;

    RangeEdit := TEdit.Create(Row);
    RangeEdit.Parent := Row;
    RangeEdit.Text := S.Range;
    RangeEdit.TextHint := 'All pages';
    RangeEdit.Tag := I;
    RangeEdit.OnExit := @RangeExit;
    RangeEdit.OnKeyDown := @RangeKey;
    RangeEdit.AccessibleName := 'Pages for ' + S.Name;
    if FGrid then RangeEdit.SetBounds(117, 73, 210, 28)
    else RangeEdit.SetBounds(W - 245, 12, 170, 27);

    Status := TLabel.Create(Row);
    Status.Parent := Row;
    Status.AutoSize := False;
    Status.Caption := StatusText(S);
    Status.Font.Color := IfThen((S.Locked or (S.Problem <> '') or (S.RangeError <> '')), FTheme.Primary, FTheme.Muted);
    if FGrid then Status.SetBounds(117, 108, W - 132, 35)
    else Status.SetBounds(14, 55, W - 275, 18);
    Status.OnClick := @RowClick;
    Inc(Y, H + 8);
  end;
  UpdateSummary;
  UpdateButtons;
  SetNativeControls;
end;

procedure TCombineView.SelectRow(Index: Integer; Shift: TShiftState);
var
  I, A, B: Integer;
begin
  if (Index < 0) or (Index >= FEntries.Count) then Exit;
  if ssCtrl in Shift then
    TCombineSource(FEntries[Index]).Selected := not TCombineSource(FEntries[Index]).Selected
  else if ssShift in Shift then
  begin
    A := FAnchor;
    if A < 0 then A := Index;
    B := Index;
    if A > B then begin I := A; A := B; B := I; end;
    for I := 0 to FEntries.Count - 1 do TCombineSource(FEntries[I]).Selected := (I >= A) and (I <= B);
  end
  else
  begin
    for I := 0 to FEntries.Count - 1 do TCombineSource(FEntries[I]).Selected := I = Index;
  end;
  FAnchor := Index;
  for I := 0 to FRows.Count - 1 do
    TCombineRow(FRows[I]).UseFrame(
      IfThen(TCombineSource(FEntries[I]).Selected, FTheme.Selected, FTheme.Surface), FTheme.Border);
  UpdateButtons;
end;

procedure TCombineView.BeginRowDrag(Index: Integer);
begin
  FDragIndex := Index;
  FDragging := False;
end;

procedure TCombineView.EndRowDrag(Index: Integer; const Point: TPoint);
var
  I, Destination: Integer;
  Local: TPoint;
  R: TRect;
begin
  if (Index < 0) or (Index >= FRows.Count) then Exit;
  Local := FScroll.ScreenToClient(Point);
  Destination := FEntries.Count;
  for I := 0 to FRows.Count - 1 do
  begin
    R := TControl(FRows[I]).BoundsRect;
    if Local.Y < R.Top + R.Height div 2 then begin Destination := I; Break; end;
  end;
  if Destination > Index then Dec(Destination);
  if Destination <> Index then MoveTo(Index, Destination);
  FDragIndex := -1;
end;

procedure TCombineView.MoveTo(Index, Destination: Integer);
var
  Obj: TObject;
begin
  if (Index < 0) or (Index >= FEntries.Count) or (Destination < 0) or
    (Destination >= FEntries.Count) or (Index = Destination) then Exit;
  SaveSnapshot;
  Obj := FEntries.Extract(FEntries[Index]);
  FEntries.Insert(Destination, Obj);
  RefreshRows;
end;

procedure TCombineView.SetRange(Index: Integer; const Value: string);
var
  S: TCombineSource;
  V: string;
begin
  S := EntryAt(Index);
  if S = nil then Exit;
  V := Trim(Value);
  if S.Range = V then Exit;
  SaveSnapshot;
  S.Range := V;
  UpdateSummary;
  UpdateButtons;
end;

procedure TCombineView.RangeExit(Sender: TObject);
begin
  SetRange(TEdit(Sender).Tag, TEdit(Sender).Text);
end;

procedure TCombineView.RangeKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_RETURN then
  begin
    Key := 0;
    SetRange(TEdit(Sender).Tag, TEdit(Sender).Text);
    TEdit(Sender).SelectAll;
  end;
end;

procedure TCombineView.RowClick(Sender: TObject);
var
  Row: TCombineRow;
begin
  Row := TCombineRow(TControl(Sender).Parent);
  if Row <> nil then SelectRow(Row.FIndex, []);
end;

procedure TCombineView.AddFilesClick(Sender: TObject);
var
  Files: TStringArray;
  Menu: TPopupMenu;
  Item: TMenuItem;
  P: TPoint;
begin
  if not Assigned(FOnPickFiles) then Exit;
  if FOnPickFiles(True, Files) then AddPaths(Files);
  Menu := TPopupMenu.Create(Self);
  try
    Item := TMenuItem.Create(Menu); Item.Caption := 'Add folder…'; Item.OnClick := @AddFolderClick; Menu.Items.Add(Item);
    Item := TMenuItem.Create(Menu); Item.Caption := 'Add folder and subfolders…'; Item.Tag := 1; Item.OnClick := @AddFolderClick; Menu.Items.Add(Item);
    P := FAdd.ClientToScreen(Types.Point(0, FAdd.Height));
    Menu.PopUp(P.X, P.Y);
  finally
    Menu.Free;
  end;
end;

procedure TCombineView.AddOpenClick(Sender: TObject);
begin
  if Assigned(FOnOpenDocuments) then FOnOpenDocuments(Self);
end;

procedure TCombineView.AddFolderClick(Sender: TObject);
var
  Dir: string;
  Files: TStringArray;
  Recursive: Boolean;
  SR: TSearchRec;
  Stack: TStringList;
  Root: string;
  Ext: string;
  function IsSource(const Name: string): Boolean;
  begin
    Ext := LowerCase(ExtractFileExt(Name));
    Result := (Ext = '.pdf') or (Pos(Ext, '.png.jpg.jpeg.bmp.tif.tiff.txt.doc.docx.xls.xlsx.ppt.pptx.odt.ods.odp.rtf') > 0);
  end;
begin
  Files := nil;
  Recursive := (Sender is TMenuItem) and (TMenuItem(Sender).Tag = 1);
  if not SelectDirectory('Add folder to combine', '', Dir) then Exit;
  Stack := TStringList.Create;
  try
    Stack.Add(Dir);
    while Stack.Count > 0 do
    begin
      Root := Stack[Stack.Count - 1];
      Stack.Delete(Stack.Count - 1);
      if FindFirst(IncludeTrailingPathDelimiter(Root) + '*', faAnyFile, SR) = 0 then
      try
        repeat
          if (SR.Name = '.') or (SR.Name = '..') then Continue;
          if (SR.Attr and faDirectory) <> 0 then
          begin
            if Recursive and (SR.Name[1] <> '.') then Stack.Add(IncludeTrailingPathDelimiter(Root) + SR.Name);
          end
          else if IsSource(SR.Name) then
          begin
            SetLength(Files, Length(Files) + 1);
            Files[High(Files)] := IncludeTrailingPathDelimiter(Root) + SR.Name;
            if Length(Files) >= 1000 then Break;
          end;
        until FindNext(SR) <> 0;
      finally
        FindClose(SR);
      end;
    end;
  finally
    Stack.Free;
  end;
  if Length(Files) = 0 then SetMessage('No PDFs, images or text files found in the selected folder.', True)
  else AddPaths(Files);
end;

procedure TCombineView.MoveUpClick(Sender: TObject);
var
  I: Integer;
begin
  I := FirstSelected;
  if I > 0 then MoveTo(I, I - 1);
end;

procedure TCombineView.MoveDownClick(Sender: TObject);
var
  I: Integer;
begin
  I := FirstSelected;
  if (I >= 0) and (I < FEntries.Count - 1) then MoveTo(I, I + 1);
end;

procedure TCombineView.RemoveClick(Sender: TObject);
var
  I: Integer;
begin
  if SelectedCount = 0 then Exit;
  SaveSnapshot;
  for I := FEntries.Count - 1 downto 0 do
    if TCombineSource(FEntries[I]).Selected then FEntries.Delete(I);
  RefreshRows;
end;

procedure TCombineView.UnlockClick(Sender: TObject);
begin
  UnlockSelected;
end;

procedure TCombineView.UndoClick(Sender: TObject);
var
  S: TObject;
begin
  if not CanUndo then Exit;
  FRedo.Add(MakeSnapshot);
  S := TObject(FUndo.Last);
  FUndo.Delete(FUndo.Count - 1);
  RestoreSnapshot(S);
end;

procedure TCombineView.RedoClick(Sender: TObject);
var
  S: TObject;
begin
  if not CanRedo then Exit;
  FUndo.Add(MakeSnapshot);
  S := TObject(FRedo.Last);
  FRedo.Delete(FRedo.Count - 1);
  RestoreSnapshot(S);
end;

function TCombineView.CanUndo: Boolean;
begin
  Result := FUndo.Count > 0;
end;

function TCombineView.CanRedo: Boolean;
begin
  Result := FRedo.Count > 0;
end;

procedure TCombineView.GridClick(Sender: TObject);
begin
  if FGrid then Exit;
  FGrid := True;
  RefreshRows;
end;

procedure TCombineView.ListClick(Sender: TObject);
begin
  if not FGrid then Exit;
  FGrid := False;
  RefreshRows;
end;

procedure TCombineView.CloseClick(Sender: TObject);
begin
  if Assigned(FOnClose) then FOnClose(Self);
end;

procedure TCombineView.CombineClick(Sender: TObject);
var
  Data: TBytes;
  CombinedCaption: string;
begin
  SetMessage('');
  try
    if not BuildCombined(Data, CombinedCaption) then Exit;
    if Assigned(FOnResult) then FOnResult(Self, Data, CombinedCaption);
  except
    on E: Exception do SetMessage(E.Message, True);
  end;
end;

function TCombineView.OpenSource(const APath, APassword: string; out Source: TCombineSource): Boolean;
var
  Data: TBytes;
  Doc: TPdfDocument;
  CanCombine: Boolean;
begin
  Result := False;
  Source := TCombineSource.Create;
  try
    Source.Path := AbsolutePath(APath);
    Source.Name := ExtractFileName(APath);
    Data := ReadPdfSource(Source.Path, False, False, nil);
    Doc := TPdfDocument.Create(Data, APassword);
    try
      Source.PdfBytes := Data;
      Source.PageCount := Doc.PageCount;
      Source.Password := Doc.Password;
      CanCombine := not (Doc.Access.Encrypted and not ([pcCopy, pcAssemble] <= Doc.Access.Allowed));
      if not CanCombine then
      begin
        Source.Problem := 'Security settings do not allow combining pages';
        Source.Locked := True;
      end;
    finally
      Doc.Free;
    end;
    if CanCombine then Source.Locked := False;
    Result := True;
  except
    on E: EPdfPassword do
    begin
      Source.PdfBytes := ReadBytes(Source.Path);
      Source.Locked := True;
      Source.Problem := 'Password-protected';
      Result := True;
    end;
    on E: Exception do
    begin
      Source.Problem := E.Message;
      try Source.PdfBytes := ReadBytes(Source.Path); except end;
      Result := True;
    end;
  end;
  if Result then Exit;
  Source.Free;
  Source := nil;
end;

function TCombineView.AddOne(const APath: string): Boolean;
var
  Source: TCombineSource;
begin
  Result := OpenSource(APath, '', Source);
  if not Result then Exit;
  FEntries.Add(Source);
end;

procedure TCombineView.AddPath(const APath: string; Dropped: Boolean);
begin
  if Trim(APath) = '' then Exit;
  SaveSnapshot;
  if not AddOne(APath) then SetMessage('The file could not be added.', True)
  else SetMessage('');
  RefreshRows;
end;

procedure TCombineView.AddPaths(const APaths: TStringArray; Dropped: Boolean);
var
  I: Integer;
  Added: Boolean;
begin
  Added := False;
  for I := 0 to High(APaths) do
    if FileExists(APaths[I]) then
    begin
      if not Added then begin SaveSnapshot; Added := True; end;
      AddOne(APaths[I]);
    end;
  if Added then RefreshRows;
end;

procedure TCombineView.AddDropped(const APaths: array of string);
var
  I: Integer;
  Files: TStringArray;
begin
  SetLength(Files, Length(APaths));
  for I := 0 to High(APaths) do Files[I] := APaths[I];
  AddPaths(Files, True);
end;

procedure TCombineView.AddSource(const AName, APath: string; const Data: TBytes;
  const APassword, ANote: string; OpenDocument: Boolean);
var
  Source: TCombineSource;
  Doc: TPdfDocument;
begin
  Source := TCombineSource.Create;
  Source.Name := AName;
  Source.Path := APath;
  Source.PdfBytes := Copy(Data);
  Source.Password := APassword;
  Source.Note := ANote;
  Source.OpenDocument := OpenDocument;
  try
    Doc := TPdfDocument.Create(Source.PdfBytes, APassword);
    try
      Source.PageCount := Doc.PageCount;
      Source.Password := Doc.Password;
      if Doc.Access.Encrypted and not ([pcCopy, pcAssemble] <= Doc.Access.Allowed) then
      begin
        Source.Locked := True;
        Source.Problem := 'Security settings do not allow combining pages';
      end;
    finally
      Doc.Free;
    end;
  except
    on E: Exception do
    begin
      Source.Locked := True;
      Source.Problem := E.Message;
    end;
  end;
  SaveSnapshot;
  FEntries.Add(Source);
  RefreshRows;
end;

procedure TCombineView.AddOpenDocument(const AName, APath: string; const Data: TBytes;
  const APassword, ANote: string);
begin
  AddSource(AName, APath, Data, APassword, ANote, True);
end;

procedure TCombineView.UnlockSelected;
var
  I: Integer;
  S: TCombineSource;
  Password: string;
  Accepted: Boolean;
begin
  if not HasLockedSelection then Exit;
  for I := 0 to FEntries.Count - 1 do
  begin
    S := TCombineSource(FEntries[I]);
    if not S.Selected or not S.Locked then Continue;
    Password := '';
    if not Assigned(FOnPassword) or not FOnPassword(Self, S.Name, S.Problem, Password) then Exit;
    try
      SaveSnapshot;
      Accepted := False;
      try
        with TPdfDocument.Create(S.PdfBytes, Password) do
        try
          Require(pcCopy);
          Require(pcAssemble);
          S.PageCount := PageCount;
          S.Password := Password;
          S.Locked := False;
          S.Problem := '';
          Accepted := True;
        finally
          Free;
        end;
      except
        on E: Exception do S.Problem := E.Message;
      end;
      if not Accepted then
      begin
        TCombineSnapshot(TObject(FUndo.Last)).Free;
        FUndo.Delete(FUndo.Count - 1);
        SetMessage('The password did not allow combining this file.', True);
      end;
    except
      on E: Exception do SetMessage(E.Message, True);
    end;
  end;
  RefreshRows;
end;

function TCombineView.BuildCombined(out Data: TBytes; out ACaption: string): Boolean;
var
  Docs: TPdfDocuments;
  Titles: TStringArray;
  Opened: TObjectList;
  I, J: Integer;
  S: TCombineSource;
  Selection: TIntArray;
  SourceDoc, SelectedDoc: TPdfDocument;
  Same: Boolean;
begin
  Result := False;
  Data := nil;
  ACaption := 'Combined.pdf';
  if FEntries.Count < 2 then raise EPdf.Create('Add at least two files to combine');
  SetLength(Docs, FEntries.Count);
  SetLength(Titles, FEntries.Count);
  Opened := TObjectList.Create(True);
  try
    for I := 0 to FEntries.Count - 1 do
    begin
      S := TCombineSource(FEntries[I]);
      if S.Locked then raise EPdf.Create(UTF8Encode(UTF8Decode(S.Name) +
        ' is locked. Use Unlock… first.'));
      if S.Problem <> '' then raise EPdf.Create(UTF8Encode(UTF8Decode(S.Name) + ': ' +
        UTF8Decode(S.Problem)));
      if S.RangeError <> '' then raise EPdf.Create('Check the pages of ' + S.Name + ': ' + S.RangeError);
      SourceDoc := TPdfDocument.Create(S.PdfBytes, S.Password);
      Opened.Add(SourceDoc);
      Selection := S.Selection;
      Same := (Length(Selection) = SourceDoc.PageCount);
      if Same then for J := 0 to High(Selection) do if Selection[J] <> J + 1 then Same := False;
      if Same then Docs[I] := SourceDoc
      else
      begin
        SelectedDoc := TPdfDocument.Create(ReorderPdf(SourceDoc, Selection, True), SourceDoc.Password);
        Opened.Add(SelectedDoc);
        Docs[I] := SelectedDoc;
      end;
      Titles[I] := ChangeFileExt(S.Name, '');
      if Titles[I] = '' then Titles[I] := S.Name;
    end;
    Data := CombinePdf(Docs, Titles);
    VerifyPdf(Data, '');
    ACaption := 'Combined.pdf';
    Result := True;
  finally
    Opened.Free;
  end;
end;

end.
