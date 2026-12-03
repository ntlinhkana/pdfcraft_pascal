unit pcscrollclock;

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils, Windows;

const
  ScrollFrameMessage = WM_USER + $19A;

type
  TScrollFrameClock = class(TThread)
  private
    FGuard: TRTLCriticalSection;
    FWake, FTimer: THandle;
    FWindow: HWND;
    FFrequency, FInterval, FNextFrame: Int64;
    FSequence: WParam;
    FPosted: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;
    function Enable(Window: HWND; RefreshRate: Integer): WParam;
    procedure Disable;
    procedure FrameFinished(Sequence: WParam);
  end;

function MonitorRefreshRate(Window: HWND): Integer;
function ScrollAnimationAllowed: Boolean;

implementation

const
  HighResolutionTimer = $00000002;
  TimerSetAndWait = $0002 or $00100000;
  TimerUnitsPerSecond = 10000000;
  ClientAreaAnimation = $1042;
  NearestMonitor = 2;

type
  TDisplayMonitor = record
    Size: DWORD;
    Bounds, WorkArea: TRect;
    Flags: DWORD;
    Device: array[0..31] of WideChar;
  end;

function HighResolutionWaitableTimer(Attributes: Pointer; Name: PWideChar;
  Flags, Access: DWORD): THandle; stdcall; external 'kernel32.dll' name 'CreateWaitableTimerExW';
function GetDisplayMonitor(Monitor: HMONITOR; Info: Pointer): LongBool;
  stdcall; external 'user32.dll' name 'GetMonitorInfoW';
function DisplayForWindow(Window: HWND; Flags: DWORD): HMONITOR;
  stdcall; external 'user32.dll' name 'MonitorFromWindow';

function MonitorRefreshRate(Window: HWND): Integer;
var
  Monitor: TDisplayMonitor;
  Mode: TDevModeW;
begin
  Result := 60;
  Monitor := Default(TDisplayMonitor);
  Monitor.Size := SizeOf(Monitor);
  Mode := Default(TDevModeW);
  Mode.dmSize := SizeOf(Mode);
  if GetDisplayMonitor(DisplayForWindow(Window, NearestMonitor), @Monitor) and
    EnumDisplaySettingsW(@Monitor.Device[0], DWORD(ENUM_CURRENT_SETTINGS), Mode) and
    (Mode.dmDisplayFrequency >= 30) and (Mode.dmDisplayFrequency <= 360) then
    Result := Mode.dmDisplayFrequency;
end;

function ScrollAnimationAllowed: Boolean;
var
  Enabled: LongBool;
begin
  Enabled := True;
  SystemParametersInfoW(ClientAreaAnimation, 0, @Enabled, 0);
  Result := Enabled;
end;

constructor TScrollFrameClock.Create;
begin
  inherited Create(True);
  InitCriticalSection(FGuard);
  if not QueryPerformanceFrequency(FFrequency) then RaiseLastOSError;
  FWake := CreateEventW(nil, False, False, nil);
  if FWake = 0 then RaiseLastOSError;
  FTimer := HighResolutionWaitableTimer(nil, nil, HighResolutionTimer, TimerSetAndWait);
  if FTimer = 0 then FTimer := CreateWaitableTimerW(nil, False, nil);
  if FTimer = 0 then RaiseLastOSError;
  Start;
end;

destructor TScrollFrameClock.Destroy;
begin
  Terminate;
  if (FWake <> 0) and (FTimer <> 0) then
  begin
    SetEvent(FWake);
    WaitFor;
  end;
  if FTimer <> 0 then CloseHandle(FTimer);
  if FWake <> 0 then CloseHandle(FWake);
  DoneCriticalSection(FGuard);
  inherited Destroy;
end;

function TScrollFrameClock.Enable(Window: HWND; RefreshRate: Integer): WParam;
begin
  EnterCriticalSection(FGuard);
  try
    Inc(FSequence);
    Result := FSequence;
    FWindow := Window;
    FInterval := FFrequency div RefreshRate;
    QueryPerformanceCounter(FNextFrame);
    Inc(FNextFrame, FInterval);
    FPosted := False;
  finally
    LeaveCriticalSection(FGuard);
  end;
  SetEvent(FWake);
end;

procedure TScrollFrameClock.Disable;
begin
  EnterCriticalSection(FGuard);
  try
    FWindow := 0;
    FPosted := False;
  finally
    LeaveCriticalSection(FGuard);
  end;
  SetEvent(FWake);
end;

procedure TScrollFrameClock.FrameFinished(Sequence: WParam);
begin
  EnterCriticalSection(FGuard);
  try
    if Sequence = FSequence then FPosted := False;
  finally
    LeaveCriticalSection(FGuard);
  end;
end;

procedure TScrollFrameClock.Execute;
var
  Events: array[0..1] of THandle;
  Trigger: DWORD;
  Current, Due: Int64;
begin
  Events[0] := FWake;
  Events[1] := FTimer;
  while not Terminated do
  begin
    Trigger := WaitForMultipleObjects(Length(Events), @Events[0], False, INFINITE);
    if Terminated or (Trigger = WAIT_FAILED) then Break;
    EnterCriticalSection(FGuard);
    try
      if FWindow = 0 then CancelWaitableTimer(FTimer)
      else
      begin
        QueryPerformanceCounter(Current);
        if Current >= FNextFrame then
        begin
          if not FPosted then FPosted := PostMessage(FWindow, ScrollFrameMessage, FSequence, 0);
          Inc(FNextFrame, ((Current - FNextFrame) div FInterval + 1) * FInterval);
        end;
        Due := -((TimerUnitsPerSecond * (FNextFrame - Current) + FFrequency - 1) div FFrequency);
        SetWaitableTimer(FTimer, Due, 0, nil, nil, False);
      end;
    finally
      LeaveCriticalSection(FGuard);
    end;
  end;
end;

end.
