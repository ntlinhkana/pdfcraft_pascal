unit pcview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, Windows, Math, Controls, Graphics, Forms, StdCtrls,
  LCLType, LMessages, pcbase, pcdocument, pcsession, pcrenderpipe, pcscrollclock;

const
  TileReadyMessage = WM_USER + $199;

type
  TViewLayout = (vlContinuous, vlSingle, vlTwoUp, vlTwoUpContinuous, vlTwoUpCover, vlTwoUpContinuousCover);
  TScrollSpeed = (ssSlow, ssNormal, ssFast);
  TScrollAnimation = (saSystem, saOn, saOff);
  TPagePlacement = record
    Left, Top, Width, Height, RowBottom, RowScrollWidth: Integer;
  end;
  TPagePlacements = array of TPagePlacement;
  TViewPageEvent = procedure(Sender: TObject; Page: Integer) of object;
  TViewPointEvent = function(Sender: TObject; Page: Integer; X, Y: Double): Boolean of object;
  TViewDragEvent = procedure(Sender: TObject; Page: Integer; const A, B: TPoint;
    const Path: array of TPoint) of object;
  TViewErrorEvent = procedure(Sender: TObject; const Error: string) of object;
  TViewArtworkEvent = procedure(Sender: TObject; const Operation: string; const Bounds: TPdfRect) of object;
  TViewArtworkMenuEvent = procedure(Sender: TObject; const Point: TPoint) of object;
  TViewEditTextEvent = procedure(Sender: TObject; Page, Number: Integer) of object;

  TTileKey = record
    Stamp: QWord;
    Page, Width, Height, Rotation, X, Y: Integer;
    Preview: Boolean;
  end;

  TTileJob = record
    Key: TTileKey;
    Area: TRect;
    Bytes: TBytes;
    Password: UTF8String;
    HighlightFields: Boolean;
    Priority: Integer;
  end;
  TTileJobs = array of TTileJob;

  TTile = record
    Key: TTileKey;
    Pixels: TPixels;
    Bitmap: HBITMAP;
    ByteSize: Integer;
    Error: string;
    Recent: QWord;
  end;
  TTileCache = array of TTile;

  TScrollStatistics = record
    Inputs, Frames, Interruptions, Resizes: Int64;
    DeltaX, DeltaY: Int64;
    LastFrameMs, MaxFrameMs: Double;
  end;

  TTileWorker = class(TThread)
  private
    FGuard: TRTLCriticalSection;
    FWake: THandle;
    FJobs: TTileJobs;
    FDone: TTileCache;
    FFailed: array of TTileKey;
    FCurrent: TTileKey;
    FCurrentPriority: Integer;
    FRendering: Boolean;
    FGeneration, FRunningGeneration: QWord;
    FOutdatedSince: QWord;
    FCancelledForScroll: Boolean;
    FNotifyWindow: HWND;
    FReleaseDocument: Boolean;
    function Cancelled: Boolean;
    procedure QueueNeeded(const Job: TTileJob);
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear(ReleaseDocument: Boolean = False);
    procedure Enqueue(const Job: TTileJob);
    procedure ReplaceJobs(const Jobs: TTileJobs);
    procedure NotifyWindow(Window: HWND);
    function Take(out Tile: TTile): Boolean;
  end;

  TPageView = class(TCustomControl)
  private
    FSession: TPdfSession;
    FVersion: Integer;
    FWorker, FPreviewWorker: TTileWorker;
    FScrollClock: TScrollFrameClock;
    FScrollTime, FScrollFrequency: Int64;
    FScrollSequence: WParam;
    FScrollTarget, FPendingWheel: TPoint;
    FScrollX, FScrollY: Double;
    FLayoutWidth, FLayoutHeight, FDisplayPPI: Integer;
    FScrollSpeed: TScrollSpeed;
    FScrollAnimation: TScrollAnimation;
    FPageGaps, FPresentationFill: Boolean;
    FWheelRemainderX, FWheelRemainderY, FWheelPageDelta: Integer;
    FWheelAnimating: Boolean;
    FScrollStatistics: TScrollStatistics;
    FStamp, FTick: QWord;
    FCache, FPreviews: TTileCache;
    FTileDC: HDC;
    FCacheBytes: Integer;
    FPlan, FPreviewPlan: TTileJobs;
    FForward: Boolean;
    FLayout: TViewLayout;
    FRightBinding: Boolean;
    FSize, FBaseSize: TPagePlacements;
    FPage, FRotation, FOffsetX, FOffsetY, FDocW, FDocH: Integer;
    FZoom, FFit, FRasterScale: Double;
    FBackground, FPaper, FBorder, FTextColor, FAccent: TColor;
    FMatches: TTextMatches;
    FFirstMatchPaintAt: QWord;
    FMatchPage, FSelectionPage, FAnchor, FLastChar: Integer;
    FSelectionRects: TPdfRects;
    FSelectedText, FMode: string;
    FDown, FPointerPosition, FStartOffset: TPoint;
    FDragging, FPan: Boolean;
    FHighlightFields: Boolean;
    FDownPage: Integer;
    FDragPath: array of TPoint;
    FOnPage, FOnNavigate: TViewPageEvent;
    FOnActivate: TViewPointEvent;
    FOnMarkup: TViewDragEvent;
    FOnError: TViewErrorEvent;
    FOnArtwork: TViewArtworkEvent;
    FOnArtworkMenu: TViewArtworkMenuEvent;
    FOnEditText: TViewEditTextEvent;
    FOnFillSelection: TNotifyEvent;
    FArtwork: TArtwork;
    FMarkId: string;
    FArtworkPage, FArtworkDrag: Integer;
    FArtworkPreview, FArtworkPreviewVisible: TPdfRect;
    FGripBox: TRect;
    FReportedError: string;
    procedure PaintReadyTiles(var Message: TLMessage); message TileReadyMessage;
    procedure ScrollFrame(var Message: TLMessage); message ScrollFrameMessage;
    function WheelPixels(Delta: Integer; Horizontal: Boolean): Integer;
    procedure AnimateWheel(X, Y: Integer);
    procedure ApplyWheelInput;
    procedure SetScrollSpeed(Value: TScrollSpeed);
    procedure SetScrollAnimation(Value: TScrollAnimation);
    procedure SetPageGaps(Value: Boolean);
    procedure SetPresentationFill(Value: Boolean);
    function GetPageScrollFraction: Double;
    procedure SetPageScrollFraction(Value: Double);
    procedure StopWheelScroll;
    procedure ReadDimensions;
    procedure Arrange;
    procedure SetOffset(X, Y: Integer; TrackPage: Boolean = True; FromWheel: Boolean = False);
    procedure SetPage(Value: Integer);
    procedure NavigatePage(Value: Integer);
    function AtVerticalEdge(Direction: Integer): Boolean;
    function TurnAtVerticalEdge(Direction: Integer): Boolean;
    procedure ReadHorizontally(Direction, Distance: Integer; TurnImmediately: Boolean);
    procedure SetZoom(Value: Double);
    procedure SetLayout(Value: TViewLayout);
    procedure SetRightBinding(Value: Boolean);
    procedure SetRotation(Value: Integer);
    procedure SetHighlight(Value: Boolean);
    procedure SetMode(const Value: string);
    procedure PaintPage(Index: Integer; const Clip: TRect);
    procedure PaintTile(const Key: TTileKey; const Area: TRect; DrawX, DrawY: Integer);
    procedure StoreBitmap(var Tile: TTile);
    procedure DrawTile(const Tile: TTile; const Bounds, Clipped: TRect);
    function PreviewKey(Page: Integer): TTileKey;
    procedure QueueTile(const Key: TTileKey; const Area: TRect; Priority: Integer);
    procedure QueuePreview(Page, Priority: Integer);
    procedure QueueAdjacentPage(Page: Integer);
    function PaintRects(Index: Integer; const Rects: TPdfRects; OverlayColor: TColor): Boolean;
    function ScreenBox(Index: Integer; const Bounds: TPdfRect): TRect;
    procedure PaintArtwork;
    procedure ClearArtwork;
    procedure StartArtworkDrag(GripIndex: Integer; const Point: TPoint);
    procedure NudgeArtwork(Direction: Word; Shift: TShiftState);
    procedure ArtworkDown(Button: TMouseButton; Shift: TShiftState; const Point: TPoint);
    function FillMarkDown(const Point: TPoint): Boolean;
    procedure PreviewArtwork(const Point: TPoint);
    function PageAt(P: TPoint): Integer;
    function FirstVisible: Integer;
    function LastVisible: Integer;
    function SpreadStart(Index: Integer): Integer;
    function SpreadEnd(Index: Integer): Integer;
    function ViewportLeft(const Placement: TPagePlacement): Integer; inline;
    function PagePoint(Index: Integer; const P: TPoint): TPoint;
    procedure InvalidateTiles(ReleaseDocument: Boolean = False);
    procedure UpdateScrollbars;
    procedure ScrollMessage(var Message: TLMScroll; Horizontal: Boolean);
    procedure WMHScroll(var Message: TLMScroll); message LM_HSCROLL;
    procedure WMVScroll(var Message: TLMScroll); message LM_VSCROLL;
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure CreateWnd; override;
    procedure DestroyWnd; override;
    procedure Resize; override;
    procedure Paint; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    function DoMouseWheelHorz(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Attach(Session: TPdfSession);
    function StepReadingPage(Direction: Integer): Boolean;
    procedure RevealDestination(const Destination: TPdfDestination);
    procedure MatchOverlay(const Items: TTextMatches; Current: Integer);
    procedure FocusMatch(const Match: TTextMatch);
    procedure ClearSelection;
    procedure UseTheme(Background, Paper, Border, TextColor, Accent: TColor);
    procedure SelectArtwork(Index: Integer; const Artwork: TArtwork);
    function SelectedArtwork(out Index: Integer; out Artwork: TArtwork): Boolean;
    procedure SelectFillMark(Index: Integer; const Id: string; const DisplayBox: TPdfRect);
    function SelectedFillMark(out Index: Integer; out Id: string): Boolean;
    procedure PointToPdf(Index: Integer; const P: TPoint; out X, Y: Double);
    procedure FitPage;
    procedure FitWidth;
    procedure ScrollViewport(X, Y: Integer);
    function ViewportPageBounds: TRect;
    function PageRenderQuality: string;
    property Page: Integer read FPage write SetPage;
    property FirstMatchPaintAt: QWord read FFirstMatchPaintAt;
    property OffsetX: Integer read FOffsetX;
    property OffsetY: Integer read FOffsetY;
    property ScrollStatistics: TScrollStatistics read FScrollStatistics;
    property ScrollSpeed: TScrollSpeed read FScrollSpeed write SetScrollSpeed;
    property ScrollAnimation: TScrollAnimation read FScrollAnimation write SetScrollAnimation;
    property PageGaps: Boolean read FPageGaps write SetPageGaps;
    property PresentationFill: Boolean read FPresentationFill write SetPresentationFill;
    property PageScrollFraction: Double read GetPageScrollFraction write SetPageScrollFraction;
    property Zoom: Double read FZoom write SetZoom;
    property EffectiveZoom: Double read FFit;
    property Layout: TViewLayout read FLayout write SetLayout;
    property RightBinding: Boolean read FRightBinding write SetRightBinding;
    property Rotation: Integer read FRotation write SetRotation;
    property SelectedText: string read FSelectedText;
    property HighlightFields: Boolean read FHighlightFields write SetHighlight;
    property SelectedRects: TPdfRects read FSelectionRects;
    property SelectionPage: Integer read FSelectionPage;
    property Mode: string read FMode write SetMode;
    property OnPage: TViewPageEvent read FOnPage write FOnPage;
    property OnFillSelection: TNotifyEvent read FOnFillSelection write FOnFillSelection;
    property OnNavigate: TViewPageEvent read FOnNavigate write FOnNavigate;
    property OnActivate: TViewPointEvent read FOnActivate write FOnActivate;
    property OnMarkup: TViewDragEvent read FOnMarkup write FOnMarkup;
    property OnArtwork: TViewArtworkEvent read FOnArtwork write FOnArtwork;
    property OnArtworkMenu: TViewArtworkMenuEvent read FOnArtworkMenu write FOnArtworkMenu;
    property OnEditText: TViewEditTextEvent read FOnEditText write FOnEditText;
    property OnError: TViewErrorEvent read FOnError write FOnError;
  end;

function SameTile(const A, B: TTileKey): Boolean;
procedure DrawPixels(DC: HDC; const Pixels: TPixels; X, Y: Integer);

implementation

uses LCLIntf, Win32Int, pcgeometry, pcfillmarks, pcmupdfapi;

const
  FlowLayouts = [vlContinuous, vlTwoUpContinuous, vlTwoUpContinuousCover];
  FacingLayouts = [vlTwoUp, vlTwoUpContinuous, vlTwoUpCover, vlTwoUpContinuousCover];
  CoverLayouts = [vlTwoUpCover, vlTwoUpContinuousCover];
  TileEdge = 512;
  PageGap = 26;
  MaxTileCount = 56;
  PreviewEdge = 240;
  PreviewCount = 90;
  PageCacheLimit = 96 * 1024 * 1024;
  CurrentPriority = 0;
  VisiblePriority = 1;
  NearbyPriority = 2;
  ScrollCancelDelay = 48;
  WheelNotchPoints: array[TScrollSpeed] of Integer = (50, 100, 200);
  KeyScrollPixels: array[TScrollSpeed] of Integer = (20, 40, 80);

function SameSurface(const A, B: TTileKey): Boolean;
begin
  Result := (A.Stamp = B.Stamp) and (A.Page = B.Page) and (A.Width = B.Width) and
    (A.Height = B.Height) and (A.Rotation = B.Rotation) and (A.Preview = B.Preview);
end;

function SameTile(const A, B: TTileKey): Boolean;
begin
  Result := SameSurface(A, B) and (A.X = B.X) and (A.Y = B.Y);
end;

function FindTile(const Cache: TTileCache; const Key: TTileKey): Integer;
var
  I: Integer;
begin
  for I := 0 to High(Cache) do
    if SameTile(Cache[I].Key, Key) then Exit(I);
  Result := -1;
end;

function SingleRaster(const Size: TPagePlacement): Boolean;
begin
  Result := (Size.Width <= 2200) and (Size.Height <= 2200) and
    (Int64(Size.Width) * Size.Height <= 2 * 1024 * 1024);
end;

procedure DibInfo(const Pixels: TPixels; out Info: Windows.TBitmapInfo);
begin
  Info := Default(Windows.TBitmapInfo);
  Info.bmiHeader.biSize := SizeOf(TBitmapInfoHeader);
  Info.bmiHeader.biWidth := Pixels.Width;
  Info.bmiHeader.biHeight := -Pixels.Height;
  Info.bmiHeader.biPlanes := 1;
  Info.bmiHeader.biBitCount := 32;
  Info.bmiHeader.biCompression := BI_RGB;
end;

procedure DrawPixels(DC: HDC; const Pixels: TPixels; X, Y: Integer);
var
  Info: Windows.TBitmapInfo;
begin
  if Length(Pixels.BGRA) = 0 then Exit;
  DibInfo(Pixels, Info);
  Windows.SetDIBitsToDevice(DC, X, Y, Pixels.Width, Pixels.Height, 0, 0, 0, Pixels.Height,
    Pointer(Pixels.BGRA), Info, DIB_RGB_COLORS);
end;

procedure TPageView.StoreBitmap(var Tile: TTile);
var
  Info: Windows.TBitmapInfo;
  Bits: Pointer;
begin
  Tile.ByteSize := Length(Tile.Pixels.BGRA);
  if Tile.ByteSize = 0 then Exit;
  if FTileDC = 0 then FTileDC := Windows.CreateCompatibleDC(0);
  if FTileDC = 0 then Exit;
  DibInfo(Tile.Pixels, Info);
  Tile.Bitmap := Windows.CreateDIBSection(FTileDC, Info, DIB_RGB_COLORS, Bits, 0, 0);
  if Tile.Bitmap = 0 then Exit;
  // Upload once when the canvas receives the tile and reuse the bitmap while scrolling.
  Move(Tile.Pixels.BGRA[0], Bits^, Tile.ByteSize);
  Tile.Pixels.BGRA := nil;
end;

procedure TPageView.DrawTile(const Tile: TTile; const Bounds, Clipped: TRect);
var
  Info: Windows.TBitmapInfo;
  Dest, Source: TRect;
  DC: HDC;
  Previous: HGDIOBJ;
begin
  DC := Canvas.Handle;
  if (Tile.Bitmap = 0) and not Tile.Key.Preview then
  begin
    DrawPixels(DC, Tile.Pixels, Bounds.Left, Bounds.Top);
    Exit;
  end;
  Dest := Bounds;
  Source := Types.Rect(0, 0, Tile.Pixels.Width, Tile.Pixels.Height);
  if Tile.Key.Preview and ((Bounds.Width > 16384) or (Bounds.Height > 16384)) then
  begin
    Dest := Clipped;
    Source.Left := Floor((Clipped.Left - Bounds.Left) * Tile.Pixels.Width / Bounds.Width);
    Source.Top := Floor((Clipped.Top - Bounds.Top) * Tile.Pixels.Height / Bounds.Height);
    Source.Right := Ceil((Clipped.Right - Bounds.Left) * Tile.Pixels.Width / Bounds.Width);
    Source.Bottom := Ceil((Clipped.Bottom - Bounds.Top) * Tile.Pixels.Height / Bounds.Height);
  end;
  if Tile.Bitmap = 0 then
  begin
    if Length(Tile.Pixels.BGRA) = 0 then Exit;
    DibInfo(Tile.Pixels, Info);
    Windows.StretchDIBits(DC, Dest.Left, Dest.Top, Dest.Width, Dest.Height, Source.Left, Source.Top,
      Source.Width, Source.Height, Pointer(Tile.Pixels.BGRA), Info, DIB_RGB_COLORS, SRCCOPY);
    Exit;
  end;
  Previous := Windows.SelectObject(FTileDC, Tile.Bitmap);
  if Previous = 0 then Exit;
  try
    if Tile.Key.Preview then
      Windows.StretchBlt(DC, Dest.Left, Dest.Top, Dest.Width, Dest.Height, FTileDC,
        Source.Left, Source.Top, Source.Width, Source.Height, SRCCOPY)
    else Windows.BitBlt(DC, Dest.Left, Dest.Top, Dest.Width, Dest.Height, FTileDC, 0, 0, SRCCOPY);
  finally
    Windows.SelectObject(FTileDC, Previous);
  end;
end;

procedure FreeCachedTiles(var Cache: TTileCache);
var
  Tile: TTile;
begin
  for Tile in Cache do
    if Tile.Bitmap <> 0 then Windows.DeleteObject(Tile.Bitmap);
  Cache := nil;
end;

constructor TTileWorker.Create;
begin
  inherited Create(True);
  InitCriticalSection(FGuard);
  FWake := CreateEvent(nil, False, False, nil);
  if FWake = 0 then RaiseLastOSError;
  Start;
end;

destructor TTileWorker.Destroy;
begin
  Terminate;
  if FWake <> 0 then
  begin
    SetEvent(FWake);
    WaitFor;
    CloseHandle(FWake);
  end;
  DoneCriticalSection(FGuard);
  inherited Destroy;
end;

procedure TTileWorker.Clear(ReleaseDocument: Boolean);
begin
  EnterCriticalSection(FGuard);
  try
    FJobs := nil;
    FDone := nil;
    FFailed := nil;
    Inc(FGeneration);
    FOutdatedSince := 0;
    FReleaseDocument := FReleaseDocument or ReleaseDocument;
  finally
    LeaveCriticalSection(FGuard);
  end;
  if ReleaseDocument then SetEvent(FWake);
end;

procedure TTileWorker.QueueNeeded(const Job: TTileJob);
var
  I: Integer;
begin
  for I := 0 to High(FFailed) do
    if SameSurface(FFailed[I], Job.Key) then Exit;
  if FRendering and not FCancelledForScroll and (FRunningGeneration = FGeneration) and
    SameTile(FCurrent, Job.Key) then Exit;
  if FindTile(FDone, Job.Key) >= 0 then Exit;
  if Length(FJobs) >= MaxTileCount then Exit;
  for I := 0 to High(FJobs) do
    if SameTile(FJobs[I].Key, Job.Key) then Exit;
  I := Length(FJobs);
  SetLength(FJobs, I + 1);
  FJobs[I] := Job;
end;

procedure TTileWorker.Enqueue(const Job: TTileJob);
begin
  EnterCriticalSection(FGuard);
  try
    QueueNeeded(Job);
  finally
    LeaveCriticalSection(FGuard);
  end;
  SetEvent(FWake);
end;

procedure TTileWorker.NotifyWindow(Window: HWND);
begin
  EnterCriticalSection(FGuard);
  try
    FNotifyWindow := Window;
    if (Window <> 0) and (Length(FDone) > 0) then PostMessage(Window, TileReadyMessage, 0, 0);
  finally
    LeaveCriticalSection(FGuard);
  end;
end;

procedure TTileWorker.ReplaceJobs(const Jobs: TTileJobs);
var
  Job: TTileJob;
  QueuePriority: Integer;
  StillNeeded, Urgent: Boolean;
begin
  EnterCriticalSection(FGuard);
  try
    FJobs := nil;
    StillNeeded := False;
    for QueuePriority := CurrentPriority to NearbyPriority do
      for Job in Jobs do
        if Job.Priority = QueuePriority then
        begin
          if FRendering and not FCancelledForScroll and (FRunningGeneration = FGeneration) and
            SameTile(FCurrent, Job.Key) then
          begin
            StillNeeded := True;
            FCurrentPriority := Job.Priority;
          end
          else QueueNeeded(Job);
        end;
    Urgent := (Length(FJobs) > 0) and (FJobs[0].Priority < FCurrentPriority) and
      (FCurrentPriority = NearbyPriority);
    if not FRendering or (StillNeeded and not Urgent) then FOutdatedSince := 0
    else if FOutdatedSince = 0 then FOutdatedSince := GetTickCount64;
  finally
    LeaveCriticalSection(FGuard);
  end;
  if Length(Jobs) > 0 then SetEvent(FWake);
end;

function TTileWorker.Take(out Tile: TTile): Boolean;
var
  I: Integer;
begin
  EnterCriticalSection(FGuard);
  try
    Result := Length(FDone) > 0;
    if Result then
    begin
      Tile := FDone[0];
      for I := 1 to High(FDone) do FDone[I - 1] := FDone[I];
      SetLength(FDone, Length(FDone) - 1);
    end;
  finally
    LeaveCriticalSection(FGuard);
  end;
end;

function TTileWorker.Cancelled: Boolean;
begin
  EnterCriticalSection(FGuard);
  try
    if (FOutdatedSince <> 0) and (GetTickCount64 - FOutdatedSince >= ScrollCancelDelay) then
      FCancelledForScroll := True;
    Result := Terminated or FCancelledForScroll or (FRunningGeneration <> FGeneration);
  finally
    LeaveCriticalSection(FGuard);
  end;
end;

procedure TTileWorker.Execute;
var
  Job: TTileJob;
  Tile: TTile;
  Renderer: TPdfRenderClient;
  I: Integer;
  HasJob, ReleaseDocument: Boolean;
begin
  InitWorker;
  Renderer := nil;
  try
    while not Terminated do
    begin
      EnterCriticalSection(FGuard);
      try
        ReleaseDocument := FReleaseDocument;
        FReleaseDocument := False;
        HasJob := Length(FJobs) > 0;
        if HasJob then
        begin
          Job := FJobs[0];
          FCurrent := Job.Key;
          FCurrentPriority := Job.Priority;
          FRunningGeneration := FGeneration;
          FRendering := True;
          FOutdatedSince := 0;
          FCancelledForScroll := False;
          for I := 1 to High(FJobs) do FJobs[I - 1] := FJobs[I];
          SetLength(FJobs, Length(FJobs) - 1);
        end;
      finally
        LeaveCriticalSection(FGuard);
      end;
      if ReleaseDocument then FreeAndNil(Renderer);
      if not HasJob then
      begin
        WaitForSingleObject(FWake, INFINITE);
        Continue;
      end;
      Tile := Default(TTile);
      Tile.Key := Job.Key;
      try
        if Renderer = nil then Renderer := TPdfRenderClient.Create(@Cancelled);
        Tile.Pixels := Renderer.Render(Job.Bytes, Job.Password, Job.Key.Page, Job.Key.Width, Job.Key.Height,
          Job.Key.Rotation, Job.Area, True, False, Job.HighlightFields);
      except
        on E: Exception do Tile.Error := E.Message;
      end;
      Job := Default(TTileJob);
      EnterCriticalSection(FGuard);
      try
        FRendering := False;
        if (FRunningGeneration <> FGeneration) or FCancelledForScroll then Continue;
        if Tile.Error <> '' then
        begin
          I := Length(FFailed);
          if I < 256 then
          begin
            SetLength(FFailed, I + 1);
            FFailed[I] := Tile.Key;
          end;
          for I := High(FJobs) downto 0 do
            if SameSurface(FJobs[I].Key, Tile.Key) then
              Delete(FJobs, I, 1);
        end;
        I := Length(FDone);
        if I < MaxTileCount then
        begin
          SetLength(FDone, I + 1);
          FDone[I] := Tile;
          if (I = 0) and (FNotifyWindow <> 0) then
            PostMessage(FNotifyWindow, TileReadyMessage, 0, 0);
        end;
      finally
        LeaveCriticalSection(FGuard);
      end;
    end;
  finally
    Renderer.Free;
  end;
end;

constructor TPageView.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  DoubleBuffered := True;
  TabStop := True;
  AccessibleName := 'PDF page view';
  AccessibleDescription := 'Use Page Up and Page Down to move between pages.';
  FPage := 1;
  FScrollSpeed := ssNormal;
  FPageGaps := True;
  FForward := True;
  FVersion := -1;
  FZoom := 0;
  FFit := 1;
  FDisplayPPI := Screen.PixelsPerInch;
  FRasterScale := FDisplayPPI / 72;
  FMatchPage := -1;
  FSelectionPage := -1;
  FAnchor := -1;
  FMode := 'select';
  FArtworkDrag := -1;
  FBackground := RGBToColor(228, 234, 239);
  FPaper := clWhite;
  FBorder := RGBToColor(193, 204, 214);
  FTextColor := RGBToColor(39, 53, 67);
  FAccent := RGBToColor(36, 103, 218);
  FWorker := TTileWorker.Create;
  FPreviewWorker := TTileWorker.Create;
  if HandleAllocated then
  begin
    FWorker.NotifyWindow(Handle);
    FPreviewWorker.NotifyWindow(Handle);
  end;
  QueryPerformanceFrequency(FScrollFrequency);
end;

destructor TPageView.Destroy;
begin
  StopWheelScroll;
  FreeAndNil(FScrollClock);
  FreeAndNil(FPreviewWorker);
  FreeAndNil(FWorker);
  FreeCachedTiles(FCache);
  FreeCachedTiles(FPreviews);
  if FTileDC <> 0 then Windows.DeleteDC(FTileDC);
  inherited Destroy;
end;

procedure TPageView.CreateWnd;
begin
  inherited CreateWnd;
  if FWorker <> nil then FWorker.NotifyWindow(Handle);
  if FPreviewWorker <> nil then FPreviewWorker.NotifyWindow(Handle);
end;

procedure TPageView.DestroyWnd;
begin
  StopWheelScroll;
  if FWorker <> nil then FWorker.NotifyWindow(0);
  if FPreviewWorker <> nil then FPreviewWorker.NotifyWindow(0);
  inherited DestroyWnd;
end;

procedure TPageView.CreateParams(var Params: TCreateParams);
begin
  inherited CreateParams(Params);
  Params.Style := Params.Style or WS_HSCROLL or WS_VSCROLL;
end;

procedure TPageView.UseTheme(Background, Paper, Border, TextColor, Accent: TColor);
begin
  FBackground := Background;
  FPaper := Paper;
  FBorder := Border;
  FTextColor := TextColor;
  FAccent := Accent;
  Invalidate;
end;

procedure TPageView.InvalidateTiles(ReleaseDocument: Boolean);
begin
  Inc(FStamp);
  FreeCachedTiles(FCache);
  FreeCachedTiles(FPreviews);
  FCacheBytes := 0;
  if ReleaseDocument and (FTileDC <> 0) then
  begin
    Windows.DeleteDC(FTileDC);
    FTileDC := 0;
  end;
  FReportedError := '';
  if FWorker <> nil then FWorker.Clear(ReleaseDocument);
  if FPreviewWorker <> nil then FPreviewWorker.Clear(ReleaseDocument);
end;

procedure TPageView.Attach(Session: TPdfSession);
var
  NewView: Boolean;
begin
  NewView := FSession <> Session;
  if not NewView and (Session <> nil) and (FVersion = Session.Version) then Exit;
  StopWheelScroll;
  if NewView then
  begin
    FPage := 1;
    FOffsetX := 0;
    FOffsetY := 0;
    FWheelRemainderX := 0;
    FWheelRemainderY := 0;
  end;
  FSession := Session;
  FVersion := -1;
  if FSession <> nil then FVersion := FSession.Version;
  FMatches := nil;
  FMatchPage := -1;
  ClearSelection;
  ClearArtwork;
  InvalidateTiles(Session = nil);
  ReadDimensions;
  Arrange;
end;

procedure TPageView.ReadDimensions;
var
  I: Integer;
  S: TPageSize;
begin
  FBaseSize := nil;
  if FSession = nil then Exit;
  SetLength(FBaseSize, FSession.Doc.PageCount);
  for I := 0 to High(FBaseSize) do
  begin
    try
      S := FSession.Doc.PageSize(I + 1);
      FBaseSize[I].Width := Round(EnsureRange(S.Width, 1, 30000));
      FBaseSize[I].Height := Round(EnsureRange(S.Height, 1, 30000));
    except
      on E: EPdf do
      begin
        FBaseSize[I].Width := 612;
        FBaseSize[I].Height := 792;
      end;
    end;
  end;
  FPage := EnsureRange(FPage, 1, Length(FBaseSize));
end;

function TPageView.SpreadStart(Index: Integer): Integer;
begin
  if not (FLayout in FacingLayouts) then Exit(Index);
  if FLayout in CoverLayouts then
  begin
    if Index = 0 then Exit(0);
    Exit(((Index - 1) and not 1) + 1);
  end;
  Result := Index and not 1;
end;

function TPageView.SpreadEnd(Index: Integer): Integer;
begin
  Result := Index;
  if (FLayout in FacingLayouts) and not ((FLayout in CoverLayouts) and (Index = 0)) then
    Result := Min(Index + 1, High(FBaseSize));
end;

function TPageView.ViewportLeft(const Placement: TPagePlacement): Integer;
begin
  // A spread only pans within its own width, even beside a wider spread.
  Result := Placement.Left - Min(FOffsetX, Placement.RowScrollWidth);
end;

procedure TPageView.Arrange;
var
  I, J, W, H, Y, Gap, Margin, Group, Limit, First, Last, Row, RowEnd, RowWidth, RowViewWidth, X: Integer;
  PixelsPerPoint: Double;

  function BaseWidth(Index: Integer): Integer;
  begin
    if Odd(FRotation) then Result := FBaseSize[Index].Height
    else Result := FBaseSize[Index].Width;
  end;

  function BaseHeight(Index: Integer): Integer;
  begin
    if Odd(FRotation) then Result := FBaseSize[Index].Width
    else Result := FBaseSize[Index].Height;
  end;

begin
  if Length(FBaseSize) = 0 then
  begin
    FSize := nil;
    FDocW := 0;
    FDocH := 0;
    UpdateScrollbars;
    Invalidate;
    Exit;
  end;
  if (ClientWidth < 1) or (ClientHeight < 1) then Exit;
  if HandleAllocated then FDisplayPPI := Win32Int.GetDpiForWindow(Handle);
  if FDisplayPPI < 1 then FDisplayPPI := Screen.PixelsPerInch;
  PixelsPerPoint := FDisplayPPI / 72;
  Margin := PageGap;
  if FPresentationFill then Margin := 0;
  if FPageGaps then Gap := Margin else Gap := 0;
  I := EnsureRange(FPage - 1, 0, High(FBaseSize));
  Group := SpreadStart(I);
  Limit := SpreadEnd(Group);
  W := 0;
  H := 0;
  for J := Group to Limit do
  begin
    Inc(W, BaseWidth(J));
    H := Max(H, BaseHeight(J));
  end;
  if FZoom <= 0 then
  begin
    FFit := Max(0.05, (ClientWidth - 2 * Margin - (Limit - Group) * Gap) / Max(1, W * PixelsPerPoint));
    if FZoom = -1 then FFit := Min(FFit, Max(0.05, (ClientHeight - 2 * Margin) / Max(1, H * PixelsPerPoint)))
    else if FZoom = -2 then FFit := Max(0.05, (ClientHeight - 2 * Margin) / Max(1, H * PixelsPerPoint));
    if FPresentationFill then FFit := Min(FFit, 32.0) else FFit := Min(FFit, 3.0);
  end
  else FFit := FZoom;
  FRasterScale := FFit * PixelsPerPoint;
  SetLength(FSize, Length(FBaseSize));
  FDocW := ClientWidth;
  First := Group;
  Last := Limit;
  if FLayout in FlowLayouts then
  begin
    First := 0;
    Last := High(FSize);
  end;
  Y := Margin;
  Row := First;
  while Row <= Last do
  begin
    RowEnd := SpreadEnd(Row);
    W := 0;
    H := 0;
    for J := Row to RowEnd do
    begin
      FSize[J].Width := Max(1, Round(BaseWidth(J) * FRasterScale));
      FSize[J].Height := Max(1, Round(BaseHeight(J) * FRasterScale));
      Inc(W, FSize[J].Width);
      H := Max(H, FSize[J].Height);
    end;
    Inc(W, Gap * (RowEnd - Row));
    FDocW := Max(FDocW, W + Margin * 2);
    Y := Min(High(Integer) - H - Max(Margin, Gap), Y);
    X := 0;
    for J := Row to RowEnd do
    begin
      FSize[J].Left := X;
      FSize[J].Top := Y;
      FSize[J].RowBottom := Y + H;
      Inc(X, FSize[J].Width + Gap);
    end;
    Inc(Y, H + Gap);
    Row := RowEnd + 1;
  end;
  if Gap = 0 then Inc(Y, Margin);
  if FLayout in FlowLayouts then FDocH := Y else FDocH := Max(ClientHeight, Y);
  Row := First;
  while Row <= Last do
  begin
    RowEnd := SpreadEnd(Row);
    RowWidth := FSize[RowEnd].Left + FSize[RowEnd].Width;
    RowViewWidth := Max(ClientWidth, RowWidth + 2 * Margin);
    for J := Row to RowEnd do
    begin
      if FRightBinding then FSize[J].Left := RowWidth - FSize[J].Left - FSize[J].Width;
      Inc(FSize[J].Left, (RowViewWidth - RowWidth) div 2);
      FSize[J].RowScrollWidth := RowViewWidth - ClientWidth;
      if not (FLayout in FlowLayouts) then FSize[J].Top := (FDocH - FSize[J].Height) div 2;
    end;
    Row := RowEnd + 1;
  end;
  SetOffset(FOffsetX, FOffsetY, False, FWheelAnimating);
  UpdateScrollbars;
  Invalidate;
end;

procedure TPageView.Resize;
var
  Y, P, PriorX, PriorY: Integer;
begin
  inherited Resize;
  if FWorker = nil then Exit;
  if (FLayoutWidth = ClientWidth) and (FLayoutHeight = ClientHeight) and
    (not HandleAllocated or (FDisplayPPI = Integer(Win32Int.GetDpiForWindow(Handle)))) then Exit;
  FLayoutWidth := ClientWidth;
  FLayoutHeight := ClientHeight;
  if FWheelAnimating then Inc(FScrollStatistics.Resizes);
  PriorX := FOffsetX;
  PriorY := FOffsetY;
  P := FPage - 1;
  if (FLayout in FlowLayouts) and (P >= 0) and (P <= High(FSize)) then
    Y := FOffsetY - FSize[P].Top
  else Y := -PageGap;
  Arrange;
  if (FLayout in FlowLayouts) and (P >= 0) and (P <= High(FSize)) then
    SetOffset(FOffsetX, FSize[P].Top + Y, False, FWheelAnimating);
  if FWheelAnimating then
  begin
    // Preserve the wheel travel if chrome or scrollbar changes resize the viewer mid-scroll.
    FScrollX := FOffsetX;
    FScrollY := FOffsetY;
    FScrollTarget.X := EnsureRange(Int64(FScrollTarget.X) + FOffsetX - PriorX, 0, Max(0, FDocW - ClientWidth));
    FScrollTarget.Y := EnsureRange(Int64(FScrollTarget.Y) + FOffsetY - PriorY, 0, Max(0, FDocH - ClientHeight));
  end;
end;

procedure TPageView.UpdateScrollbars;
var
  SI: Windows.TScrollInfo;
  procedure Update(Bar, Content, Available, Offset: Integer);
  begin
    SI.nMax := Max(0, Content - 1);
    SI.nPage := Max(1, Available);
    SI.nPos := Offset;
    Windows.SetScrollInfo(Handle, Bar, SI, True);
  end;
begin
  if not HandleAllocated then Exit;
  FillChar(SI, SizeOf(SI), 0);
  SI.cbSize := SizeOf(SI);
  SI.fMask := SIF_ALL;
  Update(SB_HORZ, FDocW, ClientWidth, FOffsetX);
  Update(SB_VERT, FDocH, ClientHeight, FOffsetY);
end;

procedure TPageView.ScrollMessage(var Message: TLMScroll; Horizontal: Boolean);
var
  Wanted, Step, Available, Bar: Integer;
  SI: Windows.TScrollInfo;
begin
  if Horizontal then
  begin
    Wanted := FOffsetX;
    Available := ClientWidth;
    Bar := SB_HORZ;
  end
  else
  begin
    Wanted := FOffsetY;
    Available := ClientHeight;
    Bar := SB_VERT;
  end;
  Step := Max(30, Available - 40);
  case Message.ScrollCode of
    SB_LINEUP: Dec(Wanted, 45);
    SB_LINEDOWN: Inc(Wanted, 45);
    SB_PAGEUP: Dec(Wanted, Step);
    SB_PAGEDOWN: Inc(Wanted, Step);
    SB_TOP: Wanted := 0;
    SB_BOTTOM: Wanted := High(Integer);
    SB_THUMBTRACK, SB_THUMBPOSITION:
      begin
        FillChar(SI, SizeOf(SI), 0);
        SI.cbSize := SizeOf(SI);
        SI.fMask := SIF_TRACKPOS;
        if Windows.GetScrollInfo(Handle, Bar, SI) then Wanted := SI.nTrackPos;
      end;
  end;
  if Horizontal then SetOffset(Wanted, FOffsetY) else SetOffset(FOffsetX, Wanted);
  Message.Result := 0;
end;

procedure TPageView.WMHScroll(var Message: TLMScroll);
begin
  ScrollMessage(Message, True);
end;

procedure TPageView.WMVScroll(var Message: TLMScroll);
begin
  ScrollMessage(Message, False);
end;

function TPageView.FirstVisible: Integer;
var
  L, R, Mid: Integer;
begin
  if Length(FSize) = 0 then Exit(0);
  if not (FLayout in FlowLayouts) then Exit(SpreadStart(FPage - 1) + 1);
  L := 0;
  R := High(FSize);
  while L < R do
  begin
    Mid := L + (R - L) div 2;
    if FSize[Mid].RowBottom <= FOffsetY then L := Mid + 1
    else R := Mid;
  end;
  Result := SpreadStart(L) + 1;
end;

function TPageView.LastVisible: Integer;
begin
  Result := FirstVisible;
  if Result = 0 then Exit;
  if not (FLayout in FlowLayouts) then Exit(SpreadEnd(Result - 1) + 1);
  while (Result < Length(FSize)) and (FSize[Result].Top < Int64(FOffsetY) + ClientHeight) do Inc(Result);
end;

procedure TPageView.SetOffset(X, Y: Integer; TrackPage, FromWheel: Boolean);
var
  P: Integer;
  MovedX, MovedY: Boolean;
begin
  if not FromWheel then
  begin
    FWheelPageDelta := 0;
    StopWheelScroll;
  end;
  X := EnsureRange(X, 0, Max(0, FDocW - ClientWidth));
  Y := EnsureRange(Y, 0, Max(0, FDocH - ClientHeight));
  MovedX := FOffsetX <> X;
  MovedY := FOffsetY <> Y;
  if not (MovedX or MovedY) then Exit;
  if MovedY then FForward := Y > FOffsetY;
  FOffsetX := X;
  FOffsetY := Y;
  if TrackPage and (FLayout in FlowLayouts) then
  begin
    P := FirstVisible;
    if (P > 0) and (P <> FPage) then
    begin
      FPage := P;
      if Assigned(FOnPage) then FOnPage(Self, P);
    end;
  end;
  if FromWheel and HandleAllocated then
  begin
    if MovedX then Windows.SetScrollPos(Handle, SB_HORZ, FOffsetX, True);
    if MovedY then Windows.SetScrollPos(Handle, SB_VERT, FOffsetY, True);
  end
  else UpdateScrollbars;
  Invalidate;
end;

procedure TPageView.SetPage(Value: Integer);
begin
  if Length(FBaseSize) = 0 then Exit;
  FWheelPageDelta := 0;
  StopWheelScroll;
  Value := EnsureRange(Value, 1, Length(FBaseSize));
  if FLayout in FlowLayouts then
  begin
    FPage := Value;
    if Value <= Length(FSize) then SetOffset(FOffsetX, FSize[Value - 1].Top - PageGap, False);
  end
  else
  begin
    if Value <> FPage then FForward := Value > FPage;
    FPage := Value;
    FOffsetY := 0;
    Arrange;
  end;
  if Assigned(FOnPage) then FOnPage(Self, FPage);
end;

procedure TPageView.NavigatePage(Value: Integer);
begin
  if Assigned(FOnNavigate) then FOnNavigate(Self, Value)
  else Page := Value;
end;

procedure TPageView.RevealDestination(const Destination: TPdfDestination);
var
  Doc: TPdfDocument;
  Size: TPageSize;
  Placement: TPagePlacement;
  X, Y, W, H, Ratio, UserX, UserY, KeptX, KeptY: Double;
  Pixel: TPoint;
  Offset: TPoint;
begin
  if (FSession = nil) or (Destination.Page < 1) or (Destination.Page > Length(FSize)) then Exit;
  Doc := FSession.Doc;
  KeptX := 0;
  KeptY := 0;
  if (Destination.Kind = 0) and (Destination.HasX or Destination.HasY or (Destination.Zoom > 0)) and
    (FPage >= 1) and (FPage <= Length(FSize)) then
  begin
    Placement := FSize[FPage - 1];
    if (Placement.Width > 0) and (Placement.Height > 0) then
    begin
      Doc.PixelToPage(FPage, Placement.Width, Placement.Height, FRotation,
        FOffsetX + PageGap - Placement.Left, FOffsetY - Placement.Top, UserX, UserY);
      MapPoint(Doc.DisplayMatrix(FPage), UserX, UserY, KeptX, KeptY);
    end;
  end;
  NavigatePage(Destination.Page);
  Size := Doc.PageSize(FPage);
  X := Destination.X;
  Y := Destination.Y;
  case Destination.Kind of
    PCM_VIEW_FIT: Zoom := -1;
    PCM_VIEW_WIDTH: Zoom := 0;
    PCM_VIEW_HEIGHT: Zoom := -2;
    PCM_VIEW_RECT:
      begin
        W := Destination.Width;
        H := Destination.Height;
        if Odd(FRotation) then Ratio := Min(ClientWidth / H, ClientHeight / W)
        else Ratio := Min(ClientWidth / W, ClientHeight / H);
        Zoom := Ratio * 72 / FDisplayPPI;
        X := X + W / 2;
        Y := Y + H / 2;
      end;
    else
      begin
        if Destination.Zoom > 0 then Zoom := Destination.Zoom;
        if not Destination.HasX then X := KeptX;
        if not Destination.HasY then Y := KeptY;
      end;
  end;
  if not Destination.HasX and not Destination.HasY and (Destination.Zoom <= 0) then Exit;
  Placement := FSize[FPage - 1];
  X := EnsureRange(X, 0, Size.Width);
  Y := EnsureRange(Y, 0, Size.Height);
  MapPoint(Invert(Doc.DisplayMatrix(FPage)), X, Y, UserX, UserY);
  Pixel := Doc.PageToPixel(FPage, Placement.Width, Placement.Height, FRotation, UserX, UserY);
  if Destination.Kind = PCM_VIEW_RECT then Offset := Types.Point(ClientWidth div 2, ClientHeight div 2)
  else Offset := Types.Point(PageGap, 0);
  SetOffset(EnsureRange(Placement.Left + Pixel.X - Offset.X, 0, Placement.RowScrollWidth),
    Placement.Top + Pixel.Y - Offset.Y, False);
end;

function TPageView.StepReadingPage(Direction: Integer): Boolean;
var
  First, Next: Integer;
begin
  Result := False;
  if (FPage < 1) or (FPage > Length(FSize)) or (Direction = 0) then Exit;
  First := SpreadStart(FPage - 1);
  if Direction > 0 then
  begin
    Next := SpreadEnd(First) + 1;
    if Next >= Length(FSize) then Exit;
  end
  else
  begin
    if First = 0 then Exit;
    Next := SpreadStart(First - 1);
  end;
  NavigatePage(Next + 1);
  Result := True;
end;

function TPageView.AtVerticalEdge(Direction: Integer): Boolean;
begin
  Result := not (FLayout in FlowLayouts) and
    (((Direction > 0) and (FOffsetY >= FDocH - ClientHeight)) or
     ((Direction < 0) and (FOffsetY <= 0)));
end;

function TPageView.TurnAtVerticalEdge(Direction: Integer): Boolean;
begin
  Result := AtVerticalEdge(Direction) and StepReadingPage(Direction);
  if Result and (Direction < 0) then SetOffset(FOffsetX, FDocH - ClientHeight, False);
end;

procedure TPageView.ReadHorizontally(Direction, Distance: Integer; TurnImmediately: Boolean);
var
  First, Last, Current, Limit, Next, LeftEdge, RightEdge: Integer;
  CanPan: Boolean;
begin
  if (FPage < 1) or (FPage > Length(FSize)) then Exit;
  if TurnImmediately then
  begin
    StepReadingPage(Direction);
    Exit;
  end;
  // In continuous view the scrollbar spans the widest row in the document.
  // Arrow keys and the resulting reading edge belong to the visible spread.
  Limit := FSize[FPage - 1].RowScrollWidth;
  Current := Min(FOffsetX, Limit);
  First := SpreadStart(FPage - 1);
  Last := SpreadEnd(First);
  LeftEdge := Min(FSize[First].Left, FSize[Last].Left);
  RightEdge := Max(FSize[First].Left + FSize[First].Width, FSize[Last].Left + FSize[Last].Width);
  if Direction < 0 then CanPan := Current > LeftEdge
  else CanPan := Current + ClientWidth < RightEdge;
  Next := EnsureRange(Current + Direction * Distance, 0, Limit);
  if CanPan and (Next <> Current) then
    SetOffset(Next, FOffsetY, False)
  else if StepReadingPage(Direction) then
  begin
    if Direction > 0 then Next := 0 else Next := FSize[FPage - 1].RowScrollWidth;
    SetOffset(Next, FOffsetY, False);
  end;
end;

procedure TPageView.SetZoom(Value: Double);
var
  Position: Double;
begin
  if Value > 0 then Value := EnsureRange(Value, 0.05, 32.0);
  if Abs(Value - FZoom) < 0.00001 then Exit;
  StopWheelScroll;
  Position := 0;
  if (FLayout in FlowLayouts) and (FPage >= 1) and (FPage <= Length(FSize)) then
    Position := (FOffsetY - FSize[FPage - 1].Top) / Max(1, FSize[FPage - 1].Height);
  FZoom := Value;
  Arrange;
  if (FLayout in FlowLayouts) and (FPage >= 1) and (FPage <= Length(FSize)) then
    SetOffset(FOffsetX, FSize[FPage - 1].Top + Round(Position * FSize[FPage - 1].Height), False);
end;

procedure TPageView.SetLayout(Value: TViewLayout);
begin
  if Value = FLayout then Exit;
  StopWheelScroll;
  FLayout := Value;
  FOffsetX := 0;
  FOffsetY := 0;
  Arrange;
  SetPage(FPage);
end;

procedure TPageView.SetRightBinding(Value: Boolean);
begin
  if FRightBinding = Value then Exit;
  StopWheelScroll;
  FRightBinding := Value;
  Arrange;
end;

procedure TPageView.SetRotation(Value: Integer);
begin
  Value := (Value mod 4 + 4) mod 4;
  if Value = FRotation then Exit;
  StopWheelScroll;
  FRotation := Value;
  Arrange;
  SetPage(FPage);
end;

procedure TPageView.SetHighlight(Value: Boolean);
begin
  if Value = FHighlightFields then Exit;
  FHighlightFields := Value;
  InvalidateTiles;
  Invalidate;
end;

procedure TPageView.FitPage;
begin
  Zoom := -1;
end;

procedure TPageView.FitWidth;
begin
  Zoom := 0;
end;

procedure TPageView.ScrollViewport(X, Y: Integer);
begin
  SetOffset(FOffsetX + X, FOffsetY + Y);
end;

function OldestTile(const Cache: TTileCache): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to High(Cache) do
    if Cache[I].Recent < Cache[Result].Recent then Result := I;
end;

procedure TPageView.PaintReadyTiles(var Message: TLMessage);
var
  Tile: TTile;
  Oldest, Bytes, First, Last: Integer;
  HaveNewTiles: Boolean;
begin
  Message.Result := 0;
  if (FWorker = nil) or (FPreviewWorker = nil) then Exit;
  HaveNewTiles := False;
  First := FirstVisible;
  Last := LastVisible;
  while FPreviewWorker.Take(Tile) do
  begin
    if Tile.Key.Stamp <> FStamp then Continue;
    Inc(FTick);
    Tile.Recent := FTick;
    if Length(FPreviews) >= PreviewCount then
    begin
      Oldest := OldestTile(FPreviews);
      if FPreviews[Oldest].Bitmap <> 0 then Windows.DeleteObject(FPreviews[Oldest].Bitmap);
      Delete(FPreviews, Oldest, 1);
    end;
    SetLength(FPreviews, Length(FPreviews) + 1);
    FPreviews[High(FPreviews)] := Tile;
    StoreBitmap(FPreviews[High(FPreviews)]);
    HaveNewTiles := HaveNewTiles or ((Tile.Key.Page >= First) and (Tile.Key.Page <= Last));
  end;
  while FWorker.Take(Tile) do
  begin
    if Tile.Key.Stamp <> FStamp then Continue;
    Inc(FTick);
    Tile.Recent := FTick;
    Bytes := Length(Tile.Pixels.BGRA);
    while (Length(FCache) >= MaxTileCount) or (FCacheBytes + Bytes > PageCacheLimit) do
    begin
      Oldest := OldestTile(FCache);
      Dec(FCacheBytes, FCache[Oldest].ByteSize);
      if FCache[Oldest].Bitmap <> 0 then Windows.DeleteObject(FCache[Oldest].Bitmap);
      Delete(FCache, Oldest, 1);
    end;
    SetLength(FCache, Length(FCache) + 1);
    FCache[High(FCache)] := Tile;
    StoreBitmap(FCache[High(FCache)]);
    Inc(FCacheBytes, Bytes);
    if (Tile.Error <> '') and (FReportedError <> Tile.Error) and
      (Tile.Key.Page >= First) and (Tile.Key.Page <= Last) then
    begin
      FReportedError := Tile.Error;
      if Assigned(FOnError) then FOnError(Self, Tile.Error);
    end;
    HaveNewTiles := HaveNewTiles or ((Tile.Key.Page >= First) and (Tile.Key.Page <= Last));
  end;
  if HaveNewTiles then Invalidate;
end;

function TPageView.PreviewKey(Page: Integer): TTileKey;
var
  Size: TPagePlacement;
  W, H: Integer;
  Scale: Double;
begin
  Result := Default(TTileKey);
  Size := FBaseSize[Page - 1];
  W := Size.Width;
  H := Size.Height;
  if Odd(FRotation) then
  begin
    W := Size.Height;
    H := Size.Width;
  end;
  Scale := PreviewEdge / Max(W, H);
  Result.Stamp := FStamp;
  Result.Preview := True;
  Result.Page := Page;
  Result.Width := Max(1, Round(W * Scale));
  Result.Height := Max(1, Round(H * Scale));
  Result.Rotation := FRotation;
end;

procedure TPageView.QueueTile(const Key: TTileKey; const Area: TRect; Priority: Integer);
var
  Job: TTileJob;
begin
  Job.Key := Key;
  Job.Area := Area;
  Job.Bytes := FSession.Doc.Bytes;
  Job.Password := FSession.Doc.Password;
  Job.HighlightFields := FHighlightFields;
  Job.Priority := Priority;
  if Key.Preview then Insert(Job, FPreviewPlan, Length(FPreviewPlan))
  else Insert(Job, FPlan, Length(FPlan));
end;

procedure TPageView.QueuePreview(Page, Priority: Integer);
var
  Key: TTileKey;
begin
  if (Page < 1) or (Page > Length(FBaseSize)) then Exit;
  Key := PreviewKey(Page);
  if FindTile(FPreviews, Key) < 0 then
    QueueTile(Key, Types.Rect(0, 0, Key.Width, Key.Height), Priority);
end;

procedure TPageView.QueueAdjacentPage(Page: Integer);
var
  Key: TTileKey;
  Size: TPagePlacement;
begin
  if not (FLayout in FlowLayouts) or (Page < 1) or (Page > Length(FSize)) then Exit;
  Size := FSize[Page - 1];
  if not SingleRaster(Size) then Exit;
  Key := Default(TTileKey);
  Key.Stamp := FStamp;
  Key.Page := Page;
  Key.Width := Size.Width;
  Key.Height := Size.Height;
  Key.Rotation := FRotation;
  if FindTile(FCache, Key) < 0 then QueueTile(Key, Types.Rect(0, 0, Size.Width, Size.Height), NearbyPriority);
end;

procedure TPageView.PaintTile(const Key: TTileKey; const Area: TRect; DrawX, DrawY: Integer);
var
  I: Integer;
  Bounds: TRect;
begin
  I := FindTile(FCache, Key);
  if I < 0 then
  begin
    if Key.Page = FPage then QueueTile(Key, Area, CurrentPriority)
    else QueueTile(Key, Area, VisiblePriority);
  end
  else
  begin
    Inc(FTick);
    FCache[I].Recent := FTick;
    if FCache[I].Error = '' then
    begin
      Bounds := Types.Rect(DrawX, DrawY, DrawX + Area.Width, DrawY + Area.Height);
      DrawTile(FCache[I], Bounds, Bounds);
    end;
  end;
end;

function TPageView.PaintRects(Index: Integer; const Rects: TPdfRects; OverlayColor: TColor): Boolean;
var
  Box: TPdfRect;
  S: TPagePlacement;
  A, B: TPoint;
  R: TRect;
begin
  Result := False;
  if Length(Rects) = 0 then Exit;
  S := FSize[Index - 1];
  Canvas.Brush.Style := bsClear;
  Canvas.Pen.Color := OverlayColor;
  Canvas.Pen.Width := 2;
  try
    for Box in Rects do
    begin
      A := FSession.Doc.PageToPixel(Index, S.Width, S.Height, FRotation, Box.Left, Box.Bottom);
      B := FSession.Doc.PageToPixel(Index, S.Width, S.Height, FRotation, Box.Right, Box.Top);
      R := Types.Rect(Min(A.X, B.X), Min(A.Y, B.Y), Max(A.X, B.X), Max(A.Y, B.Y));
      Types.OffsetRect(R, ViewportLeft(S), S.Top - FOffsetY);
      if not Windows.RectVisible(Canvas.Handle, R) then Continue;
      Canvas.Rectangle(R);
      Result := True;
    end;
  finally
    Canvas.Brush.Style := bsSolid;
    Canvas.Pen.Width := 1;
  end;
end;

procedure TPageView.PaintPage(Index: Integer; const Clip: TRect);
var
  S: TPagePlacement;
  R, Clipped, A: TRect;
  Key: TTileKey;
  X, Y, I, Preview, Detail, PageX: Integer;
  Full, Failed: Boolean;
begin
  S := FSize[Index - 1];
  PageX := ViewportLeft(S);
  R := Types.Rect(PageX, S.Top - FOffsetY, PageX + S.Width,
    S.Top - FOffsetY + S.Height);
  if not Types.IntersectRect(Clipped, R, Clip) then Exit;
  if not FPresentationFill then
  begin
    Canvas.Brush.Color := FBorder;
    Canvas.FillRect(Types.Rect(R.Left - 1, R.Top - 1, R.Right + 3, R.Bottom + 3));
  end;
  Canvas.Brush.Color := FPaper;
  Canvas.FillRect(R);
  Key := Default(TTileKey);
  Key.Stamp := FStamp;
  Key.Page := Index;
  Key.Width := S.Width;
  Key.Height := S.Height;
  Key.Rotation := FRotation;
  Full := SingleRaster(S);
  Preview := -1;
  Detail := -1;
  if Full then Detail := FindTile(FCache, Key);
  if (Detail < 0) or (FCache[Detail].Error <> '') then
  begin
    Preview := FindTile(FPreviews, PreviewKey(Index));
    if (Preview >= 0) and (FPreviews[Preview].Error = '') then
    begin
      Inc(FTick);
      FPreviews[Preview].Recent := FTick;
      DrawTile(FPreviews[Preview], R, Clipped);
    end
    else if Index = FPage then QueuePreview(Index, CurrentPriority)
    else QueuePreview(Index, VisiblePriority);
  end;
  Failed := False;
  for I := 0 to High(FCache) do
    if SameSurface(FCache[I].Key, Key) and (FCache[I].Error <> '') then
    begin
      Failed := True;
      Break;
    end;
  if Failed then
  begin
    if (Preview < 0) or (FPreviews[Preview].Error <> '') then
    begin
      Canvas.Font.Assign(Font);
      Canvas.Font.Color := clBlack;
      Canvas.TextOut(Clipped.Left + 14, Clipped.Top + 14, 'Could not render this page');
    end;
  end
  else if Full then PaintTile(Key, Types.Rect(0, 0, S.Width, S.Height), R.Left, R.Top)
  else
  begin
    Y := (Clipped.Top - R.Top) div TileEdge * TileEdge;
    while Y < Clipped.Bottom - R.Top do
    begin
      X := (Clipped.Left - R.Left) div TileEdge * TileEdge;
      while X < Clipped.Right - R.Left do
      begin
        Key.X := X;
        Key.Y := Y;
        A := Types.Rect(X, Y, Min(S.Width, X + TileEdge), Min(S.Height, Y + TileEdge));
        PaintTile(Key, A, R.Left + X, R.Top + Y);
        Inc(X, TileEdge);
      end;
      Inc(Y, TileEdge);
    end;
  end;
  for I := 0 to High(FMatches) do
    if FMatches[I].Page = Index then
    begin
      if I = FMatchPage then
      begin
        if PaintRects(Index, FMatches[I].Rects, RGBToColor(180, 95, 0)) and (FFirstMatchPaintAt = 0) then
          FFirstMatchPaintAt := MonotonicMicroseconds;
      end
      else PaintRects(Index, FMatches[I].Rects, RGBToColor(209, 156, 18));
    end;
  if FSelectionPage = Index then PaintRects(Index, FSelectionRects, RGBToColor(36, 103, 218));
  if FArtworkPage = Index then PaintArtwork;
end;

procedure TPageView.Paint;
var
  P, First, Last: Integer;
  R: TRect;
  CaptionText: string;
begin
  R := ClientRect;
  FPlan := nil;
  FPreviewPlan := nil;
  Canvas.Brush.Color := FBackground;
  if FPresentationFill then Canvas.Brush.Color := clBlack;
  Canvas.FillRect(R);
  if FSession = nil then
  begin
    Canvas.Font.Assign(Font);
    Canvas.Font.Color := FTextColor;
    Canvas.Font.Size := 15;
    CaptionText := 'Open a PDF to get started';
    Canvas.TextOut((ClientWidth - Canvas.TextWidth(CaptionText)) div 2,
      (ClientHeight - Canvas.TextHeight(CaptionText)) div 2, CaptionText);
    Exit;
  end;
  try
    First := FirstVisible;
    Last := LastVisible;
    if First > 0 then
    begin
      for P := First to Last do PaintPage(P, R);
      if FForward then
      begin
        for P := Last + 1 to Last + 6 do QueuePreview(P, NearbyPriority);
        QueuePreview(First - 1, NearbyPriority);
        QueueAdjacentPage(Last + 1);
      end
      else
      begin
        for P := First - 1 downto First - 6 do QueuePreview(P, NearbyPriority);
        QueuePreview(Last + 1, NearbyPriority);
        QueueAdjacentPage(First - 1);
      end;
    end;
    FWorker.ReplaceJobs(FPlan);
    FPreviewWorker.ReplaceJobs(FPreviewPlan);
    FPlan := nil;
    FPreviewPlan := nil;
    if FDragging and (FMode <> 'select') and (FMode <> 'fill-sign') and (FDownPage > 0) and not FPan then
    begin
      Canvas.Brush.Style := bsClear;
      Canvas.Pen.Color := RGBToColor(36, 103, 218);
      if (FMode = 'ink') or (FMode = 'freehand_highlight') then
      begin
        if FMode = 'freehand_highlight' then
        begin
          Canvas.Pen.Color := RGBToColor(214, 177, 32);
          Canvas.Pen.Width := Max(1, Round(14 * FRasterScale));
        end;
        Canvas.MoveTo(FDown.X, FDown.Y);
        for P := 0 to High(FDragPath) do Canvas.LineTo(FDragPath[P].X, FDragPath[P].Y);
        Canvas.Pen.Width := 1;
      end
      else
        Canvas.Rectangle(Types.Rect(Min(FDown.X, FPointerPosition.X), Min(FDown.Y, FPointerPosition.Y),
          Max(FDown.X, FPointerPosition.X), Max(FDown.Y, FPointerPosition.Y)));
      Canvas.Brush.Style := bsSolid;
    end;
  except
    on E: Exception do
      if (FReportedError <> E.Message) and Assigned(FOnError) then
      begin
        FReportedError := E.Message;
        FOnError(Self, E.Message);
      end;
  end;
end;

function TPageView.PageRenderQuality: string;
var
  Key: TTileKey;
  Placement: TPagePlacement;
  VisibleArea, Bounds: TRect;
  I, Y: Integer;
  Complete: Boolean;
begin
  if (FPage < 1) or (FPage > Length(FSize)) then Exit('empty');
  Placement := FSize[FPage - 1];
  Key := Default(TTileKey);
  Key.Stamp := FStamp;
  Key.Page := FPage;
  Key.Width := Placement.Width;
  Key.Height := Placement.Height;
  Key.Rotation := FRotation;
  for I := 0 to High(FCache) do
    if SameSurface(FCache[I].Key, Key) then
    begin
      if FCache[I].Error <> '' then Exit('error');
      if SingleRaster(Placement) then Exit('sharp');
    end;
  Bounds := ViewportPageBounds;
  if not SingleRaster(Placement) and Types.IntersectRect(VisibleArea, Bounds, ClientRect) then
  begin
    Types.OffsetRect(VisibleArea, -Bounds.Left, -Bounds.Top);
    Complete := True;
    Y := VisibleArea.Top div TileEdge * TileEdge;
    while Complete and (Y < VisibleArea.Bottom) do
    begin
      Key.Y := Y;
      Key.X := VisibleArea.Left div TileEdge * TileEdge;
      while Complete and (Key.X < VisibleArea.Right) do
      begin
        Complete := FindTile(FCache, Key) >= 0;
        Inc(Key.X, TileEdge);
      end;
      Inc(Y, TileEdge);
    end;
    if Complete then Exit('sharp');
  end;
  I := FindTile(FPreviews, PreviewKey(FPage));
  if (I >= 0) and (FPreviews[I].Error = '') then Exit('preview');
  Result := 'pending';
end;

function TPageView.PageAt(P: TPoint): Integer;
var
  I, First, PageX: Integer;
  S: TPagePlacement;
begin
  Result := 0;
  First := FirstVisible;
  if First = 0 then Exit;
  Inc(P.Y, FOffsetY);
  for I := First to LastVisible do
  begin
    S := FSize[I - 1];
    PageX := ViewportLeft(S);
    if (P.X >= PageX) and (P.X < PageX + S.Width) and (P.Y >= S.Top) and
      (P.Y < S.Top + S.Height) then Exit(I);
  end;
end;

function TPageView.PagePoint(Index: Integer; const P: TPoint): TPoint;
begin
  Result.X := P.X - ViewportLeft(FSize[Index - 1]);
  Result.Y := P.Y + FOffsetY - FSize[Index - 1].Top;
end;

procedure TPageView.PointToPdf(Index: Integer; const P: TPoint; out X, Y: Double);
var
  S: TPagePlacement;
  Local: TPoint;
begin
  S := FSize[Index - 1];
  Local := PagePoint(Index, P);
  FSession.Doc.PixelToPage(Index, S.Width, S.Height, FRotation, Local.X, Local.Y, X, Y);
end;

procedure TPageView.SetMode(const Value: string);
begin
  if FMode = Value then Exit;
  FMode := Value;
  if (Value = 'fill-sign') or (Value = 'print area') then Cursor := crCross else Cursor := crDefault;
  ClearArtwork;
  ClearSelection;
  Invalidate;
end;

procedure TPageView.ClearArtwork;
begin
  if FArtworkDrag <> -1 then MouseCapture := False;
  FArtworkDrag := -1;
  FArtworkPage := 0;
  FArtwork := Default(TArtwork);
  FMarkId := '';
  if FMode = 'edit content' then
    AccessibleDescription := 'Click artwork to select it. Use Choose artwork to select with the keyboard.'
  else if FMode = 'fill-sign' then
    AccessibleDescription := 'Click the page or press Enter to place the prepared item. Press Escape to exit.'
  else if FMode = 'print area' then
    AccessibleDescription := 'Drag over the area to print, or press Enter to enter its bounds.'
  else AccessibleDescription := 'Use Page Up and Page Down to move between pages.';
  Invalidate;
end;

procedure TPageView.SelectArtwork(Index: Integer; const Artwork: TArtwork);
begin
  FMarkId := '';
  FArtworkPage := Index;
  FArtwork := Artwork;
  AccessibleDescription := Format('Artwork %d on page %d selected. Press Shift+F10 for actions.',
    [Artwork.Number, Index]);
  if CanFocus then SetFocus;
  Invalidate;
end;

procedure TPageView.SelectFillMark(Index: Integer; const Id: string; const DisplayBox: TPdfRect);
begin
  FMarkId := Id;
  FArtworkPage := Index;
  FArtwork := Default(TArtwork);
  FArtwork.Bounds := MapBox(Invert(FSession.Doc.DisplayMatrix(Index)), DisplayBox);
  FArtwork.Visible := FArtwork.Bounds;
  AccessibleDescription := Format('Fill and Sign item on page %d selected. Drag to move it or use the corner handles to resize it.', [Index]);
  if CanFocus then SetFocus;
  Invalidate;
  if Assigned(FOnFillSelection) then FOnFillSelection(Self);
end;

function TPageView.SelectedFillMark(out Index: Integer; out Id: string): Boolean;
begin
  Index := FArtworkPage;
  Id := FMarkId;
  Result := (Id <> '') and (Index > 0);
end;

function TPageView.SelectedArtwork(out Index: Integer; out Artwork: TArtwork): Boolean;
begin
  Index := FArtworkPage;
  Artwork := FArtwork;
  Result := (FMode = 'edit content') and (Index > 0) and (Artwork.Number > 0);
end;

function TPageView.ScreenBox(Index: Integer; const Bounds: TPdfRect): TRect;
var
  A, B: TPoint;
  S: TPagePlacement;
begin
  S := FSize[Index - 1];
  A := FSession.Doc.PageToPixel(Index, S.Width, S.Height, FRotation, Bounds.Left, Bounds.Bottom);
  B := FSession.Doc.PageToPixel(Index, S.Width, S.Height, FRotation, Bounds.Right, Bounds.Top);
  Result := Types.Rect(Min(A.X, B.X), Min(A.Y, B.Y), Max(A.X, B.X), Max(A.Y, B.Y));
  Types.OffsetRect(Result, ViewportLeft(S), S.Top - FOffsetY);
end;

function TPageView.ViewportPageBounds: TRect;
var
  P: TPagePlacement;
  PageX: Integer;
begin
  if (FPage < 1) or (FPage > Length(FSize)) then Exit(Types.Rect(0, 0, 0, 0));
  P := FSize[FPage - 1];
  PageX := ViewportLeft(P);
  Result := Types.Rect(PageX, P.Top - FOffsetY, PageX + P.Width, P.Top + P.Height - FOffsetY);
end;

function Grip(const R: TRect; Index: Integer): TPoint;
begin
  if Odd(Index) then Result.X := R.Right else Result.X := R.Left;
  if Index >= 2 then Result.Y := R.Bottom else Result.Y := R.Top;
end;

procedure TPageView.PaintArtwork;
var
  Bounds: TPdfRect;
  R: TRect;
  Corner: TPoint;
  I: Integer;
begin
  if FArtworkDrag = -1 then Bounds := FArtwork.Visible else Bounds := FArtworkPreviewVisible;
  if not HasArea(Bounds) then Exit;
  R := ScreenBox(FArtworkPage, Bounds);
  Canvas.Brush.Style := bsClear;
  Canvas.Pen.Color := FAccent;
  Canvas.Pen.Width := 2;
  Canvas.Rectangle(R);
  Canvas.Pen.Width := 1;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := FPaper;
  for I := 0 to 3 do
  begin
    Corner := Grip(R, I);
    Canvas.Rectangle(Corner.X - 4, Corner.Y - 4, Corner.X + 5, Corner.Y + 5);
  end;
end;

procedure TPageView.StartArtworkDrag(GripIndex: Integer; const Point: TPoint);
begin
  FArtworkDrag := GripIndex;
  FDown := Point;
  FArtworkPreview := FArtwork.Bounds;
  FArtworkPreviewVisible := FArtwork.Visible;
  MouseCapture := True;
end;

procedure TPageView.NudgeArtwork(Direction: Word; Shift: TShiftState);
var
  Delta: Double;
  Box: TPdfRect;
begin
  if (FArtworkPage < 1) or (FMode <> 'edit content') or (FArtwork.Number < 1) or
    not Assigned(FOnArtwork) then Exit;
  Delta := 1;
  if ssShift in Shift then Delta := 10;
  Box := FArtwork.Bounds;
  case Direction of
    VK_LEFT: begin Box.Left := Box.Left - Delta; Box.Right := Box.Right - Delta; end;
    VK_RIGHT: begin Box.Left := Box.Left + Delta; Box.Right := Box.Right + Delta; end;
    VK_UP: begin Box.Bottom := Box.Bottom + Delta; Box.Top := Box.Top + Delta; end;
    VK_DOWN: begin Box.Bottom := Box.Bottom - Delta; Box.Top := Box.Top - Delta; end;
    else Exit;
  end;
  try
    FOnArtwork(Self, 'move', Box);
    FArtwork.Bounds := Box;
    FArtwork.Visible := MapBox(FSession.Doc.DisplayMatrix(FArtworkPage), Box);
    Invalidate;
  except
    on E: Exception do if Assigned(FOnError) then FOnError(Self, E.Message);
  end;
end;

function TPageView.FillMarkDown(const Point: TPoint): Boolean;
var
  Index, I: Integer;
  X, Y, DX, DY: Double;
  Marks: TPlacedFillMarks;
  Corner: TPoint;
begin
  if not (pcComment in FSession.Doc.Access.Allowed) then Exit(False);
  if FMarkId <> '' then
  begin
    FGripBox := ScreenBox(FArtworkPage, FArtwork.Visible);
    for I := 0 to 3 do
    begin
      Corner := Grip(FGripBox, I);
      if (Abs(Corner.X - Point.X) <= 7) and (Abs(Corner.Y - Point.Y) <= 7) then
      begin
        StartArtworkDrag(I, Point);
        Exit(True);
      end;
    end;
    if Types.PtInRect(FGripBox, Point) then
    begin
      StartArtworkDrag(-2, Point);
      Exit(True);
    end;
    ClearArtwork;
  end;
  Index := PageAt(Point);
  if Index < 1 then Exit(False);
  PointToPdf(Index, Point, X, Y);
  if not FSession.Doc.HasFillCandidate(Index, X, Y) then Exit(False);
  MapPoint(FSession.Doc.DisplayMatrix(Index), X, Y, DX, DY);
  Marks := FillMarksOnPage(FSession.Doc, Index);
  for I := High(Marks) downto 0 do
    if not Marks[I].Locked and InBox(Marks[I].Box, DX, DY) then
    begin
      SelectFillMark(Index, Marks[I].Id, Marks[I].Box);
      StartArtworkDrag(-2, Point);
      Exit(True);
    end;
  Result := False;
end;

procedure TPageView.ArtworkDown(Button: TMouseButton; Shift: TShiftState; const Point: TPoint);
var
  HitPage, I: Integer;
  X, Y: Double;
  Corner: TPoint;
  Items: TArtworkList;
  TextItem: TTextObject;

begin
  if CanFocus then SetFocus;
  if (Button = mbLeft) and (FArtworkPage > 0) and HasArea(FArtwork.Visible) then
  begin
    FGripBox := ScreenBox(FArtworkPage, FArtwork.Visible);
    for I := 0 to 3 do
    begin
      Corner := Grip(FGripBox, I);
      if (Abs(Corner.X - Point.X) <= 7) and (Abs(Corner.Y - Point.Y) <= 7) then
      begin
        StartArtworkDrag(I, Point);
        Exit;
      end;
    end;
  end;
  HitPage := PageAt(Point);
  ClearArtwork;
  if (HitPage = 0) or not (pcModify in FSession.Doc.Access.Allowed) then Exit;
  PointToPdf(HitPage, Point, X, Y);
  if (Button = mbLeft) and (pcCopy in FSession.Doc.Access.Allowed) and
    (FSession.Doc.TextPosition(HitPage, X, Y, 1 / Max(FRasterScale, 0.01)) >= 0) then
  begin
    if (ssDouble in Shift) and Assigned(FOnEditText) then
      for TextItem in FSession.Doc.TextObjects(HitPage) do
        if InBox(TextItem.Bounds, X, Y) then
        begin
          FOnEditText(Self, HitPage, TextItem.Number);
          Break;
        end;
    Exit;
  end;
  Items := FSession.Doc.Artwork(HitPage);
  for I := High(Items) downto 0 do
    if InBox(Items[I].Visible, X, Y) then
    begin
      SelectArtwork(HitPage, Items[I]);
      if Button = mbLeft then StartArtworkDrag(-2, Point)
      else if Assigned(FOnArtworkMenu) then FOnArtworkMenu(Self, ClientToScreen(Point));
      Exit;
    end;
end;

procedure TPageView.PreviewArtwork(const Point: TPoint);
var
  X, Y, DownX, DownY, AnchorX, AnchorY, VX, VY, SizeSquared, Scale: Double;
  Corner, Anchor: TPoint;
  M: TPdfAffine;
begin
  if FArtworkDrag = -1 then Exit;
  if FArtworkDrag = -2 then
  begin
    PointToPdf(FArtworkPage, FDown, DownX, DownY);
    PointToPdf(FArtworkPage, Point, X, Y);
    M := Affine(1, 0, 0, 1, X - DownX, Y - DownY);
  end
  else
  begin
    Corner := Grip(FGripBox, FArtworkDrag);
    Anchor := Grip(FGripBox, FArtworkDrag xor 3);
    VX := Corner.X - Anchor.X;
    VY := Corner.Y - Anchor.Y;
    SizeSquared := VX * VX + VY * VY;
    if SizeSquared < 1 then Exit;
    Scale := Max(0.03, 1 + ((Point.X - FDown.X) * VX + (Point.Y - FDown.Y) * VY) / SizeSquared);
    PointToPdf(FArtworkPage, Anchor, AnchorX, AnchorY);
    M := Affine(Scale, 0, 0, Scale, AnchorX - Scale * AnchorX, AnchorY - Scale * AnchorY);
  end;
  FArtworkPreview := MapBox(M, FArtwork.Bounds);
  FArtworkPreviewVisible := MapBox(M, FArtwork.Visible);
  Invalidate;
end;

procedure TPageView.MatchOverlay(const Items: TTextMatches; Current: Integer);
begin
  FMatches := Items;
  FMatchPage := Current;
  if Current < 0 then FFirstMatchPaintAt := 0;
  Invalidate;
end;

procedure TPageView.FocusMatch(const Match: TTextMatch);
var
  S: TPagePlacement;
  Where: TPoint;
begin
  Page := Match.Page;
  if Length(Match.Rects) = 0 then Exit;
  S := FSize[Match.Page - 1];
  Where := FSession.Doc.PageToPixel(Match.Page, S.Width, S.Height, FRotation,
    Match.Rects[0].Left, Match.Rects[0].Top);
  SetOffset(EnsureRange(S.Left + Where.X - ClientWidth div 3, 0, S.RowScrollWidth),
    S.Top + Where.Y - ClientHeight div 3, False);
end;

procedure TPageView.ClearSelection;
begin
  FSelectedText := '';
  FSelectionRects := nil;
  FSelectionPage := -1;
  FAnchor := -1;
  FLastChar := -1;
  Invalidate;
end;

procedure TPageView.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  PX, PY: Double;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if FSession <> nil then StopWheelScroll;
  if (FSession <> nil) and (FMode = 'edit content') and (Button in [mbLeft, mbRight]) then
  begin
    try
      ArtworkDown(Button, Shift, Types.Point(X, Y));
    except
      on E: Exception do if Assigned(FOnError) then FOnError(Self, E.Message);
    end;
    Exit;
  end;
  if (FSession = nil) or not (Button in [mbLeft, mbMiddle]) then Exit;
  if CanFocus then SetFocus;
  if (Button = mbLeft) and ((FMode = 'select') or (FMode = 'fill-sign')) then
    try
      if FillMarkDown(Types.Point(X, Y)) then Exit;
    except
      on E: Exception do if Assigned(FOnError) then FOnError(Self, E.Message);
    end;
  FDown := Types.Point(X, Y);
  FPointerPosition := FDown;
  FDownPage := PageAt(FDown);
  FDragging := True;
  MouseCapture := True;
  FPan := (Button = mbMiddle) or (FMode = 'hand');
  FStartOffset := Types.Point(FOffsetX, FOffsetY);
  FDragPath := nil;
  if FPan then Exit;
  ClearSelection;
  try
    if (FMode = 'select') and (FDownPage > 0) and (pcCopy in FSession.Doc.Access.Allowed) then
    begin
      PointToPdf(FDownPage, FDown, PX, PY);
      FAnchor := FSession.Doc.TextPosition(FDownPage, PX, PY, 8 / FRasterScale);
    end;
  except
    on E: Exception do if Assigned(FOnError) then FOnError(Self, E.Message);
  end;
end;

procedure TPageView.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  PX, PY: Double;
  CharIndex, N: Integer;
begin
  inherited MouseMove(Shift, X, Y);
  if FArtworkDrag <> -1 then
  begin
    PreviewArtwork(Types.Point(X, Y));
    Exit;
  end;
  if not FDragging then Exit;
  FPointerPosition := Types.Point(X, Y);
  if FPan then
  begin
    SetOffset(FStartOffset.X + FDown.X - X, FStartOffset.Y + FDown.Y - Y);
    Exit;
  end;
  if FDownPage < 1 then Exit;
  if FMode <> 'select' then
  begin
    if (FMode = 'ink') or (FMode = 'freehand_highlight') then
    begin
      N := Length(FDragPath);
      if N < 4096 then
      begin
        SetLength(FDragPath, N + 1);
        FDragPath[N] := FPointerPosition;
      end;
    end;
    Invalidate;
    Exit;
  end;
  if FAnchor < 0 then Exit;
  try
    PointToPdf(FDownPage, FPointerPosition, PX, PY);
    CharIndex := FSession.Doc.TextPosition(FDownPage, PX, PY, 30 / FRasterScale);
    if (CharIndex < 0) or (FLastChar = CharIndex) then Exit;
    FSelectedText := FSession.Doc.SelectText(FDownPage, FAnchor, CharIndex, FSelectionRects);
    FSelectionPage := FDownPage;
    FLastChar := CharIndex;
    Invalidate;
  except
    on E: Exception do if Assigned(FOnError) then FOnError(Self, E.Message);
  end;
end;

procedure TPageView.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  PX, PY: Double;
begin
  inherited MouseUp(Button, Shift, X, Y);
  if (Button = mbLeft) and (FArtworkDrag <> -1) then
  begin
    try
      PreviewArtwork(Types.Point(X, Y));
      FArtworkDrag := -1;
      MouseCapture := False;
      if Assigned(FOnArtwork) and (Abs(FDown.X - X) + Abs(FDown.Y - Y) >= 3) then
      begin
        if FMarkId <> '' then FOnArtwork(Self, 'move fill mark', FArtworkPreview)
        else FOnArtwork(Self, 'move', FArtworkPreview);
      end;
    except
      on E: Exception do if Assigned(FOnError) then FOnError(Self, E.Message);
    end;
    Invalidate;
    Exit;
  end;
  if not FDragging then Exit;
  FDragging := False;
  MouseCapture := False;
  if FPan or (FDownPage < 1) then Exit;
  try
    if (FMode <> 'select') and Assigned(FOnMarkup) then
    begin
      FOnMarkup(Self, FDownPage, FDown, Types.Point(X, Y), FDragPath);
      Invalidate;
    end
    else if (Abs(X - FDown.X) + Abs(Y - FDown.Y)) < 5 then
    begin
      PointToPdf(FDownPage, Types.Point(X, Y), PX, PY);
      if Assigned(FOnActivate) and FOnActivate(Self, FDownPage, PX, PY) then Exit;
      if FPresentationFill and (Button = mbLeft) then
        if ssShift in Shift then StepReadingPage(-1) else StepReadingPage(1);
    end;
  except
    on E: Exception do if Assigned(FOnError) then FOnError(Self, E.Message);
  end;
end;

procedure TPageView.StopWheelScroll;
begin
  if not FWheelAnimating then Exit;
  if (FOffsetX <> FScrollTarget.X) or (FOffsetY <> FScrollTarget.Y) then
    Inc(FScrollStatistics.Interruptions);
  FPendingWheel := Types.Point(0, 0);
  FWheelAnimating := False;
  if FScrollClock <> nil then FScrollClock.Disable;
end;

procedure TPageView.SetScrollSpeed(Value: TScrollSpeed);
begin
  if Value = FScrollSpeed then Exit;
  FScrollSpeed := Value;
  FWheelRemainderX := 0;
  FWheelRemainderY := 0;
end;

procedure TPageView.SetScrollAnimation(Value: TScrollAnimation);
begin
  if Value = FScrollAnimation then Exit;
  StopWheelScroll;
  FScrollAnimation := Value;
end;

procedure TPageView.SetPageGaps(Value: Boolean);
var
  PageIndex, RelativeY: Integer;
begin
  if Value = FPageGaps then Exit;
  PageIndex := FPage - 1;
  RelativeY := 0;
  if (PageIndex >= 0) and (PageIndex <= High(FSize)) then RelativeY := FOffsetY - FSize[PageIndex].Top;
  StopWheelScroll;
  FPageGaps := Value;
  Arrange;
  if (FLayout in FlowLayouts) and (PageIndex >= 0) and (PageIndex <= High(FSize)) then
    SetOffset(FOffsetX, FSize[PageIndex].Top + RelativeY, False);
end;

procedure TPageView.SetPresentationFill(Value: Boolean);
begin
  if Value = FPresentationFill then Exit;
  StopWheelScroll;
  FPresentationFill := Value;
  Arrange;
end;

function TPageView.GetPageScrollFraction: Double;
begin
  Result := 0;
  if (FLayout in FlowLayouts) and (FPage >= 1) and (FPage <= Length(FSize)) then
    Result := EnsureRange((FOffsetY - FSize[FPage - 1].Top) / Max(1, FSize[FPage - 1].Height), 0, 1);
end;

procedure TPageView.SetPageScrollFraction(Value: Double);
begin
  if (FLayout in FlowLayouts) and (FPage >= 1) and (FPage <= Length(FSize)) then
    SetOffset(FOffsetX, FSize[FPage - 1].Top + Round(Value * FSize[FPage - 1].Height), False);
end;

function TPageView.WheelPixels(Delta: Integer; Horizontal: Boolean): Integer;
var
  Distance, Pending: Int64;
  Remainder: PInteger;
begin
  if Horizontal then Remainder := @FWheelRemainderX else Remainder := @FWheelRemainderY;
  // A Windows wheel detent is 120 units. The canvas preference specifies
  // points per detent, independently of line counts in native text controls.
  Distance := MulDiv(WheelNotchPoints[FScrollSpeed], FDisplayPPI, 96);
  Pending := Int64(Delta) * Distance + Remainder^;
  Result := Pending div WHEEL_DELTA;
  Remainder^ := Pending mod WHEEL_DELTA;
end;

procedure TPageView.AnimateWheel(X, Y: Integer);
var
  Current: Int64;
begin
  if (X = 0) and (Y = 0) then Exit;
  Inc(FScrollStatistics.Inputs);
  if not FWheelAnimating then
  begin
    if (FScrollFrequency <= 0) or (FScrollAnimation = saOff) or
      ((FScrollAnimation = saSystem) and not ScrollAnimationAllowed) then
    begin
      Inc(FScrollStatistics.DeltaX, X);
      Inc(FScrollStatistics.DeltaY, Y);
      SetOffset(FOffsetX + X, FOffsetY + Y);
      Exit;
    end;
    if FScrollClock = nil then
      try
        FScrollClock := TScrollFrameClock.Create;
      except
        on EOSError do
        begin
          SetOffset(FOffsetX + X, FOffsetY + Y);
          Exit;
        end;
      end;
    FScrollTarget := Types.Point(FOffsetX, FOffsetY);
    FScrollX := FOffsetX;
    FScrollY := FOffsetY;
    QueryPerformanceCounter(Current);
    FScrollTime := Current - FScrollFrequency div 60;
    FWheelAnimating := True;
    FScrollSequence := FScrollClock.Enable(Handle, MonitorRefreshRate(Handle));
  end;
  // A precision wheel may divide a single detent among several messages in
  // one frame. Preserve the distance, then classify the combined gesture.
  FPendingWheel.X := EnsureRange(Int64(FPendingWheel.X) + X, Low(Integer), High(Integer));
  FPendingWheel.Y := EnsureRange(Int64(FPendingWheel.Y) + Y, Low(Integer), High(Integer));
end;

procedure TPageView.ApplyWheelInput;
var
  X, Y, PendingLimit: Integer;

  function NewTarget(Target, Offset, Delta, Maximum: Integer): Integer;
  var
    Pending: Int64;
  begin
    Pending := Target - Offset;
    if Sign(Pending) * Sign(Delta) < 0 then Pending := 0;
    Pending := EnsureRange(Pending + Delta, -PendingLimit, PendingLimit);
    Result := EnsureRange(Int64(Offset) + Pending, 0, Max(0, Maximum));
  end;
begin
  X := FPendingWheel.X;
  Y := FPendingWheel.Y;
  if (X = 0) and (Y = 0) then Exit;
  FPendingWheel := Types.Point(0, 0);
  PendingLimit := MulDiv(16384, FDisplayPPI, 96);
  Inc(FScrollStatistics.DeltaX, X);
  Inc(FScrollStatistics.DeltaY, Y);
  FScrollTarget.X := NewTarget(FScrollTarget.X, FOffsetX, X, FDocW - ClientWidth);
  FScrollTarget.Y := NewTarget(FScrollTarget.Y, FOffsetY, Y, FDocH - ClientHeight);
end;

procedure TPageView.ScrollFrame(var Message: TLMessage);
const
  // Pay 90% of the remaining distance per 100 ms, independent of refresh rate.
  ResponseTime = 0.1 / 2.302585092994046;
var
  Current, Painted: Int64;
  Step: Double;
  X, Y: Integer;
begin
  Message.Result := 0;
  if not FWheelAnimating or (Message.WParam <> FScrollSequence) then Exit;
  try
    QueryPerformanceCounter(Current);
    ApplyWheelInput;
    Step := 1 - Exp(-Min(0.1, (Current - FScrollTime) / FScrollFrequency) / ResponseTime);
    FScrollTime := Current;
    FScrollX := FScrollX + (FScrollTarget.X - FScrollX) * Step;
    FScrollY := FScrollY + (FScrollTarget.Y - FScrollY) * Step;
    X := Round(FScrollX);
    Y := Round(FScrollY);
    if (X <> FOffsetX) or (Y <> FOffsetY) then
    begin
      Inc(FScrollStatistics.Frames);
      SetOffset(X, Y, True, True);
      UpdateWindow(Handle);
      QueryPerformanceCounter(Painted);
      FScrollStatistics.LastFrameMs := (Painted - Current) * 1000.0 / FScrollFrequency;
      FScrollStatistics.MaxFrameMs := Max(FScrollStatistics.LastFrameMs, FScrollStatistics.MaxFrameMs);
    end;
    if (FOffsetX = FScrollTarget.X) and (FOffsetY = FScrollTarget.Y) then StopWheelScroll;
  finally
    FScrollClock.FrameFinished(Message.WParam);
  end;
end;

function TPageView.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
var
  Pending, Direction: Integer;
begin
  Result := FSession <> nil;
  if not Result then Exit;
  if (Shift * [ssCtrl, ssShift]) <> [] then FWheelPageDelta := 0;
  if ssCtrl in Shift then
    Zoom := FFit * Power(1.15, WheelDelta / 120)
  else if ssShift in Shift then
    AnimateWheel(WheelPixels(-WheelDelta, True), 0)
  else if WheelDelta <> 0 then
  begin
    Pending := WheelDelta;
    if AtVerticalEdge(-Sign(WheelDelta)) then
    begin
      // High-resolution wheels may report a single detent in several messages.
      // Accumulate the reported delta before turning a whole page or spread.
      Inc(Pending, FWheelPageDelta);
      Direction := -Sign(Pending);
      while (Abs(Pending) >= WHEEL_DELTA) and TurnAtVerticalEdge(Direction) do
        Inc(Pending, Direction * WHEEL_DELTA);
      if (Pending = 0) or AtVerticalEdge(Direction) then
      begin
        FWheelPageDelta := Pending mod WHEEL_DELTA;
        Exit;
      end;
    end;
    FWheelPageDelta := 0;
    AnimateWheel(0, WheelPixels(-Pending, False));
  end;
end;

function TPageView.DoMouseWheelHorz(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  Result := FSession <> nil;
  if Result then AnimateWheel(WheelPixels(WheelDelta, True), 0);
end;

procedure TPageView.KeyDown(var Key: Word; Shift: TShiftState);
var
  R, Area: TRect;
  Position: TPoint;
  Distance, Direction: Integer;
begin
  if (FMarkId <> '') and (Key = VK_ESCAPE) then
  begin
    ClearArtwork;
    Key := 0;
    Exit;
  end;
  if (FSession <> nil) and (FMode = 'fill-sign') and (Key = VK_RETURN) and Assigned(FOnMarkup) then
  begin
    Key := 0;
    if Types.IntersectRect(Area, ViewportPageBounds, ClientRect) then
    begin
      Position := Types.Point((Area.Left + Area.Right) div 2, (Area.Top + Area.Bottom) div 2);
      try
        FOnMarkup(Self, FPage, Position, Position, []);
      except
        on E: Exception do if Assigned(FOnError) then FOnError(Self, E.Message);
      end;
    end;
    Exit;
  end;
  if (FMarkId <> '') and (Key = VK_DELETE) and Assigned(FOnArtwork) then
  begin
    Key := 0;
    try
      FOnArtwork(Self, 'delete fill mark', FArtwork.Bounds);
    except
      on E: Exception do if Assigned(FOnError) then FOnError(Self, E.Message);
    end;
    Exit;
  end;
  if (FArtworkPage > 0) and (FMode = 'edit content') then
  begin
    if (Key in [VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN]) and not (ssAlt in Shift) then
    begin
      NudgeArtwork(Key, Shift);
      Key := 0;
      Exit;
    end;
    if ((Key = VK_APPS) or ((Key = VK_F10) and (ssShift in Shift))) and Assigned(FOnArtworkMenu) then
    begin
      R := ScreenBox(FArtworkPage, FArtwork.Visible);
      FOnArtworkMenu(Self, ClientToScreen(Types.Point(R.Left, R.Bottom)));
      Key := 0;
      Exit;
    end;
    if (Key = VK_DELETE) and Assigned(FOnArtwork) then
    begin
      try
        FOnArtwork(Self, 'delete', FArtwork.Bounds);
      except
        on E: Exception do if Assigned(FOnError) then FOnError(Self, E.Message);
      end;
      Key := 0;
      Exit;
    end;
  end;
  if FSession <> nil then
  begin
    if FPresentationFill and (Shift = []) and (Key in [VK_SPACE, VK_RETURN, VK_BACK]) then
    begin
      if Key = VK_BACK then StepReadingPage(-1) else StepReadingPage(1);
      Key := 0;
      Exit;
    end;
    Distance := MulDiv(KeyScrollPixels[FScrollSpeed], FDisplayPPI, 96);
    if (ssAlt in Shift) and (Key in [VK_HOME, VK_END, VK_PRIOR, VK_NEXT, VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN]) then
    begin
      inherited KeyDown(Key, Shift);
      Exit;
    end;
    if (ssShift in Shift) and (Key in [VK_PRIOR, VK_NEXT, VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT]) then
    begin
      if (ssCtrl in Shift) and (Key in [VK_PRIOR, VK_UP]) then Key := VK_HOME
      else if (ssCtrl in Shift) and (Key in [VK_NEXT, VK_DOWN]) then Key := VK_END
      else
      begin
        inherited KeyDown(Key, Shift);
        Exit;
      end;
    end;
    case Key of
      VK_PRIOR, VK_NEXT:
        begin
          if Key = VK_PRIOR then Direction := -1 else Direction := 1;
          if (FLayout in FlowLayouts) and not (ssCtrl in Shift) then
            SetOffset(FOffsetX, FOffsetY + Direction * Max(Distance, ClientHeight - Distance))
          else StepReadingPage(Direction);
        end;
      VK_HOME: NavigatePage(1);
      VK_END:
        begin
          NavigatePage(FSession.Doc.PageCount);
          if FLayout in FlowLayouts then SetOffset(FOffsetX, FDocH - ClientHeight, False);
        end;
      VK_UP: if not (ssCtrl in Shift) and not TurnAtVerticalEdge(-1) then SetOffset(FOffsetX, FOffsetY - Distance);
      VK_DOWN: if not (ssCtrl in Shift) and not TurnAtVerticalEdge(1) then SetOffset(FOffsetX, FOffsetY + Distance);
      VK_LEFT: ReadHorizontally(-1, Distance, ssCtrl in Shift);
      VK_RIGHT: ReadHorizontally(1, Distance, ssCtrl in Shift);
      else
      begin
        inherited KeyDown(Key, Shift);
        Exit;
      end;
    end;
  end;
  Key := 0;
end;

end.
