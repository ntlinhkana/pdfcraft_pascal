unit pcgrid;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, Types, SysUtils, Controls, ExtCtrls, Graphics, Grids, StdCtrls, LCLType,
  pcbase, pcdocument, pcsession, pcview;

type
  TGridPageEvent = procedure(Sender: TObject; Page: Integer) of object;
  TGridDropEvent = procedure(Sender: TObject; const Pages: TIntArray; BeforePage: Integer) of object;

  TPageGrid = class(TDrawGrid)
  private
    FSession: TPdfSession;
    FWorker: TTileWorker;
    FTimer: TTimer;
    FStamp, FTick: QWord;
    FVersion, FPage, FAnchor, FZoom: Integer;
    FSingleColumn: Boolean;
    FDown: TPoint;
    FDragPage, FDropAt: Integer;
    FStartSelected, FDragging: Boolean;
    FSelected: array of Boolean;
    FLabel: TStringArray;
    FCache: array of TTile;
    FText, FBackground, FSelectedColor, FOutline: TColor;
    FOnPage: TGridPageEvent;
    FOnDrop: TGridDropEvent;
    procedure Draw(Sender: TObject; ACol, ARow: Integer; ARect: TRect; State: TGridDrawState);
    procedure Poll(Sender: TObject);
    procedure Reflow;
    procedure Pick(Page: Integer; Shift: TShiftState);
    procedure SetZoom(Value: Integer);
  protected
    procedure Resize; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Attach(Session: TPdfSession; CurrentPage: Integer);
    procedure ShowPage(Page: Integer);
    function SelectedPages: TIntArray;
    procedure SelectPages(const Pages: TIntArray);
    procedure UseTheme(Background, TextColor, SelectionColor, Outline: TColor);
    property ThumbnailZoom: Integer read FZoom write SetZoom;
    property SingleColumn: Boolean read FSingleColumn write FSingleColumn;
    property OnPage: TGridPageEvent read FOnPage write FOnPage;
    property OnDrop: TGridDropEvent read FOnDrop write FOnDrop;
  end;

implementation

uses Math;

const
  ThumbCache = 80;

constructor TPageGrid.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  DefaultDrawing := False;
  FixedCols := 0;
  FixedRows := 0;
  ColCount := 1;
  RowCount := 1;
  Options := [goThumbTracking, goSmoothScroll];
  ScrollBars := ssAutoVertical;
  DoubleBuffered := True;
  TabStop := True;
  AccessibleName := 'Page thumbnails';
  AccessibleDescription := 'Use arrows to move. Hold Shift to select a range, or use Control and Space to toggle a page.';
  OnDrawCell := @Draw;
  FPage := 1;
  FZoom := 100;
  FWorker := TTileWorker.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 70;
  FTimer.OnTimer := @Poll;
  FTimer.Enabled := True;
  UseTheme(RGBToColor(245, 248, 251), RGBToColor(27, 44, 61), RGBToColor(215, 230, 252),
    RGBToColor(50, 115, 209));
end;

destructor TPageGrid.Destroy;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  FreeAndNil(FWorker);
  inherited Destroy;
end;

procedure TPageGrid.UseTheme(Background, TextColor, SelectionColor, Outline: TColor);
begin
  FText := TextColor;
  FBackground := Background;
  FSelectedColor := SelectionColor;
  FOutline := Outline;
  Color := Background;
  Invalidate;
end;

procedure TPageGrid.Reflow;
var
  Cols, Count: Integer;
begin
  if FWorker = nil then Exit;
  DefaultRowHeight := 54 + Round(100 * FZoom / 100);
  Cols := 1;
  if not FSingleColumn then Cols := Max(1, (ClientWidth - 20) div (62 + FZoom));
  Count := Length(FSelected);
  ColCount := Cols;
  RowCount := Max(1, (Count + Cols - 1) div Cols);
  DefaultColWidth := Max(42, (ClientWidth - 1) div Cols);
  if (FPage >= 1) and (FPage <= Count) then
  begin
    Col := (FPage - 1) mod Cols;
    Row := (FPage - 1) div Cols;
  end
  else Row := 0;
  if Row < TopRow then TopRow := Row;
  Invalidate;
end;

procedure TPageGrid.Resize;
begin
  inherited Resize;
  Reflow;
end;

procedure TPageGrid.Attach(Session: TPdfSession; CurrentPage: Integer);
var
  N: Integer;
begin
  if (Session <> FSession) or ((Session <> nil) and (Session.Version <> FVersion)) then
  begin
    if Session <> FSession then
    begin
      FSelected := nil;
      FAnchor := 0;
    end;
    FSession := Session;
    Inc(FStamp);
    FCache := nil;
    FWorker.Clear(Session = nil);
    FLabel := nil;
    N := 0;
    if Session <> nil then
    begin
      FVersion := Session.Version;
      N := Session.Doc.PageCount;
    end;
    SetLength(FSelected, N);
    SetLength(FLabel, N);
    FPage := EnsureRange(CurrentPage, 1, Max(1, N));
    Reflow;
  end;
  if FPage <> CurrentPage then ShowPage(CurrentPage);
end;

procedure TPageGrid.ShowPage(Page: Integer);
begin
  if (Page < 1) or (Page > Length(FSelected)) then Exit;
  FPage := Page;
  Col := (Page - 1) mod ColCount;
  Row := (Page - 1) div ColCount;
  Invalidate;
end;

procedure TPageGrid.SetZoom(Value: Integer);
begin
  Value := EnsureRange(Value, 50, 150);
  if Value = FZoom then Exit;
  FZoom := Value;
  Inc(FStamp);
  FCache := nil;
  FWorker.Clear;
  Reflow;
end;

procedure TPageGrid.Draw(Sender: TObject; ACol, ARow: Integer; ARect: TRect; State: TGridDrawState);
var
  I, P, W, H, X, Y, Maximum: Integer;
  Size: TPageSize;
  Scale: Double;
  Job: TTileJob;
  R: TRect;
  S: string;
  Found: Boolean;
begin
  P := ARow * ColCount + ACol + 1;
  Canvas.Brush.Color := FBackground;
  if (P <= Length(FSelected)) and FSelected[P - 1] then Canvas.Brush.Color := FSelectedColor;
  Canvas.FillRect(ARect);
  if (FSession = nil) or (P > Length(FSelected)) then Exit;
  try
    if FLabel[P - 1] = '' then FLabel[P - 1] := FSession.Doc.PageLabel(P);
    Size := FSession.Doc.PageSize(P);
    Maximum := Min(ARect.Width - 30, Round(120 * FZoom / 100));
    Scale := Min(Max(1, Maximum) / Size.Width, Max(1, ARect.Height - 38) / Size.Height);
    W := Max(1, Round(Size.Width * Scale));
    H := Max(1, Round(Size.Height * Scale));
    X := ARect.Left + (ARect.Width - W) div 2;
    Y := ARect.Top + 10;
    Canvas.Brush.Color := clWhite;
    R := Rect(X - 1, Y - 1, X + W + 1, Y + H + 1);
    if P = FPage then Canvas.Pen.Color := FOutline
    else Canvas.Pen.Color := RGBToColor(170, 182, 192);
    Canvas.Rectangle(R);
    Job.Key.Stamp := FStamp;
    Job.Key.Page := P;
    Job.Key.Width := W;
    Job.Key.Height := H;
    Job.Key.Rotation := 0;
    Job.Key.X := 0;
    Job.Key.Y := 0;
    Job.Key.Preview := False;
    Found := False;
    for I := 0 to High(FCache) do
      if SameTile(Job.Key, FCache[I].Key) then
      begin
        Inc(FTick);
        FCache[I].Recent := FTick;
        DrawPixels(Canvas.Handle, FCache[I].Pixels, X, Y);
        Found := True;
        Break;
      end;
    if not Found then
    begin
      Job.Area := Rect(0, 0, W, H);
      Job.Bytes := FSession.Doc.Bytes;
      Job.Password := FSession.Doc.Password;
      Job.HighlightFields := False;
      Job.Priority := 0;
      FWorker.Enqueue(Job);
    end;
    S := FLabel[P - 1];
  except
    S := 'Page ' + IntToStr(P) + ' unavailable';
    H := ARect.Height div 2;
    Y := ARect.Top;
  end;
  Canvas.Font.Assign(Font);
  Canvas.Font.Color := FText;
  if P = FPage then Canvas.Font.Style := [fsBold];
  Canvas.Brush.Style := bsClear;
  Canvas.TextOut(ARect.Left + Max(3, (ARect.Width - Canvas.TextWidth(S)) div 2), Y + H + 6, S);
  Canvas.Brush.Style := bsSolid;
  if (P = FPage) and Focused then
    Canvas.DrawFocusRect(Rect(ARect.Left + 2, ARect.Top + 2, ARect.Right - 2, ARect.Bottom - 2));
  if FDragging then
  begin
    Canvas.Brush.Color := FOutline;
    if P = FDropAt then Canvas.FillRect(Rect(ARect.Left + 1, ARect.Top + 6, ARect.Left + 4, ARect.Bottom - 6));
    if (P = Length(FSelected)) and (FDropAt = P + 1) then
      Canvas.FillRect(Rect(ARect.Right - 4, ARect.Top + 6, ARect.Right - 1, ARect.Bottom - 6));
  end;
end;

procedure TPageGrid.Poll(Sender: TObject);
var
  Tile: TTile;
  I, Oldest: Integer;
  HaveNewTiles: Boolean;
begin
  HaveNewTiles := False;
  while FWorker.Take(Tile) do
  begin
    if Tile.Key.Stamp <> FStamp then Continue;
    Inc(FTick);
    Tile.Recent := FTick;
    I := Length(FCache);
    if I < ThumbCache then SetLength(FCache, I + 1)
    else
    begin
      Oldest := 0;
      for I := 1 to High(FCache) do
        if FCache[I].Recent < FCache[Oldest].Recent then Oldest := I;
      I := Oldest;
    end;
    FCache[I] := Tile;
    HaveNewTiles := True;
  end;
  if HaveNewTiles then Invalidate;
end;

procedure TPageGrid.Pick(Page: Integer; Shift: TShiftState);
var
  I: Integer;
begin
  if (Page < 1) or (Page > Length(FSelected)) then Exit;
  if ssShift in Shift then
  begin
    if FAnchor < 1 then FAnchor := FPage;
    if not (ssCtrl in Shift) then
      for I := 0 to High(FSelected) do FSelected[I] := False;
    for I := Min(FAnchor, Page) to Max(FAnchor, Page) do FSelected[I - 1] := True;
  end
  else
  begin
    if not (ssCtrl in Shift) then
      for I := 0 to High(FSelected) do FSelected[I] := False;
    FSelected[Page - 1] := not FSelected[Page - 1];
    FAnchor := Page;
  end;
  ShowPage(Page);
  if Assigned(FOnPage) then FOnPage(Self, Page);
end;

procedure TPageGrid.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  C, R, P: LongInt;
begin
  inherited MouseDown(Button, Shift, X, Y);
  MouseToCell(X, Y, C, R);
  if (C < 0) or (R < 0) then Exit;
  P := R * ColCount + C + 1;
  if P > Length(FSelected) then Exit;
  if Button = mbRight then
  begin
    if not FSelected[P - 1] then Pick(P, []);
    Exit;
  end;
  if Button <> mbLeft then Exit;
  if Assigned(FOnDrop) and (Shift * [ssShift, ssCtrl] = []) then
  begin
    FDragPage := P;
    FDown := Point(X, Y);
    FStartSelected := FSelected[P - 1];
    FDragging := False;
    FDropAt := 0;
    MouseCapture := True;
    if FStartSelected then Exit;
  end;
  Pick(P, Shift);
end;

procedure TPageGrid.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  C, R, P: LongInt;
  Bounds: TRect;
begin
  inherited MouseMove(Shift, X, Y);
  if FDragPage = 0 then Exit;
  if not FDragging and (Abs(X - FDown.X) + Abs(Y - FDown.Y) < 9) then Exit;
  FDragging := True;
  MouseToCell(X, Y, C, R);
  if (C < 0) or (R < 0) then P := 0
  else
  begin
    P := R * ColCount + C + 1;
    Bounds := CellRect(C, R);
    if X > (Bounds.Left + Bounds.Right) div 2 then Inc(P);
    P := Min(P, Length(FSelected) + 1);
  end;
  if FDropAt <> P then
  begin
    FDropAt := P;
    Invalidate;
  end;
end;

procedure TPageGrid.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Origin, Target: Integer;
  Dragged, Selected: Boolean;
begin
  inherited MouseUp(Button, Shift, X, Y);
  if (Button <> mbLeft) or (FDragPage = 0) then Exit;
  Origin := FDragPage;
  Target := FDropAt;
  Dragged := FDragging;
  Selected := FStartSelected;
  FDragPage := 0;
  FDropAt := 0;
  FDragging := False;
  MouseCapture := False;
  Invalidate;
  if not Dragged and Selected then Pick(Origin, []);
  if Dragged and (Target > 0) and Assigned(FOnDrop) then FOnDrop(Self, SelectedPages, Target);
end;

procedure TPageGrid.KeyDown(var Key: Word; Shift: TShiftState);
var
  P, C: Integer;
begin
  P := FPage;
  C := Length(FSelected);
  case Key of
    VK_LEFT: Dec(P);
    VK_RIGHT: Inc(P);
    VK_UP: Dec(P, ColCount);
    VK_DOWN: Inc(P, ColCount);
    VK_HOME: P := 1;
    VK_END: P := C;
    VK_SPACE: ;
    else
    begin
      inherited KeyDown(Key, Shift);
      Exit;
    end;
  end;
  if C > 0 then
  begin
    P := EnsureRange(P, 1, C);
    if (ssCtrl in Shift) and (Key <> VK_SPACE) and not (ssShift in Shift) then ShowPage(P)
    else Pick(P, Shift);
  end;
  Key := 0;
end;

function TPageGrid.SelectedPages: TIntArray;
var
  N, I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(FSelected));
  N := 0;
  for I := 0 to High(FSelected) do
    if FSelected[I] then
    begin
      Result[N] := I + 1;
      Inc(N);
    end;
  if (N = 0) and (FPage >= 1) and (FPage <= Length(FSelected)) then
  begin
    N := 1;
    Result[0] := FPage;
  end;
  SetLength(Result, N);
end;

procedure TPageGrid.SelectPages(const Pages: TIntArray);
var
  P: Integer;
begin
  if Length(FSelected) > 0 then FillChar(FSelected[0], Length(FSelected) * SizeOf(Boolean), 0);
  for P in Pages do
    if (P >= 1) and (P <= Length(FSelected)) then FSelected[P - 1] := True;
  if Length(Pages) > 0 then
  begin
    FAnchor := Pages[0];
    ShowPage(FAnchor);
  end;
  Invalidate;
end;

end.
