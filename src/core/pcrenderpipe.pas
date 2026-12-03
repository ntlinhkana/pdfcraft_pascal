unit pcrenderpipe;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, Windows, Process, pcbase;

type
  TRenderCancelled = function: Boolean of object;
  TPdfRenderClient = class
  private type
    TRenderInput = class
    private
      FGuard: TRTLCriticalSection;
      FBytes: TBytes;
      FMapping: THandle;
      FClients: Integer;
    public
      constructor Create(const Bytes: TBytes);
      destructor Destroy; override;
      function DuplicateReadAccess(Target: THandle): THandle;
    end;
  private
    FProcess: TProcess;
    FJob, FSignal, FOutputFile, FCancelEvent: THandle;
    FOutputPixels: Pointer;
    FCapacity: Integer;
    FInput: TRenderInput;
    FPassword: UTF8String;
    FCancelled: TRenderCancelled;
    FRenderPending: Boolean;
    FCancelDeadline: QWord;
    procedure Start;
    procedure Stop;
    function ShareHandle(Handle: THandle): THandle;
    procedure EnsureBuffer(Size: Integer);
    procedure Receive(var Buffer; Count: Integer; Deadline: QWord);
    function ReceiveSize(Maximum: Integer; Deadline: QWord): Integer;
  public
    constructor Create(Cancelled: TRenderCancelled = nil);
    destructor Destroy; override;
    function Render(const Bytes: TBytes; const Password: UTF8String; Page, Width, Height,
      Rotation: Integer; const Area: TRect; WithAnnotations: Boolean = True;
      ForPrint: Boolean = False; HighlightFields: Boolean = False): TPixels;
  end;

const
  RenderWorkerArgument = '--render-worker';

procedure RunRenderWorker;

implementation

uses Math, pcdocument;

const
  OperationStart = 1;
  OperationOpen = 2;
  OperationBuffer = 3;
  OperationRender = 4;
  MaxMessage = 16384;
  MaxPixels = 32 * 1024 * 1024;
  RenderTimeout = 8000;
  CancelTimeout = 120;
  CancelledReply = Low(LongInt);
  JobKillOnClose = $2000;
  JobLimitProcessMemory = $0100;
  ExtendedLimitInformation = 9;

type
  TRequest = packed record
    Operation, DataLength, PasswordLength, Page, Width, Height, Rotation, Flags: LongInt;
    Area: TRect;
    Shared, CancelEvent: QWord;
  end;

{$push}{$packrecords c}
  TJobBasicLimit = record
    ProcessTime, JobTime: Int64;
    Flags: DWORD;
    MinWorkingSet, MaxWorkingSet: SizeUInt;
    ActiveProcesses: DWORD;
    Affinity: PtrUInt;
    PriorityClass, SchedulingClass: DWORD;
  end;
  TJobExtendedLimit = record
    Basic: TJobBasicLimit;
    IoCounters: array[0..5] of QWord;
    ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory: SizeUInt;
  end;
{$pop}

function NewWindowsJob(Attributes: Pointer; Name: PWideChar): THandle; stdcall;
  external 'kernel32.dll' name 'CreateJobObjectW';
function SetWindowsJob(Job: THandle; InfoClass: DWORD; Info: Pointer; Size: DWORD): LongBool; stdcall;
  external 'kernel32.dll' name 'SetInformationJobObject';
function AttachToWindowsJob(Job, ProcessHandle: THandle): LongBool; stdcall;
  external 'kernel32.dll' name 'AssignProcessToJobObject';

var
  InputGuard: TRTLCriticalSection;
  ActiveInputs: TList;

constructor TPdfRenderClient.TRenderInput.Create(const Bytes: TBytes);
begin
  inherited Create;
  InitCriticalSection(FGuard);
  FBytes := Bytes;
end;

destructor TPdfRenderClient.TRenderInput.Destroy;
begin
  if FMapping <> 0 then CloseHandle(FMapping);
  DoneCriticalSection(FGuard);
  inherited Destroy;
end;

function TPdfRenderClient.TRenderInput.DuplicateReadAccess(Target: THandle): THandle;
var
  Mapping: THandle;
  View: Pointer;
begin
  Result := 0;
  EnterCriticalSection(FGuard);
  try
    if FMapping = 0 then
    begin
      Mapping := CreateFileMappingW(INVALID_HANDLE_VALUE, nil, PAGE_READWRITE, 0, Length(FBytes), nil);
      if Mapping = 0 then RaiseLastOSError;
      try
        View := MapViewOfFile(Mapping, FILE_MAP_WRITE, 0, 0, Length(FBytes));
        if View = nil then RaiseLastOSError;
        try
          Move(FBytes[0], View^, Length(FBytes));
        finally
          UnmapViewOfFile(View);
        end;
        FMapping := Mapping;
        Mapping := 0;
      finally
        if Mapping <> 0 then CloseHandle(Mapping);
      end;
    end;
    // Workers may read the shared snapshot but cannot map it writable.
    if not DuplicateHandle(GetCurrentProcess, FMapping, Target, @Result, FILE_MAP_READ, False, 0) then
      RaiseLastOSError;
  finally
    LeaveCriticalSection(FGuard);
  end;
end;

function AcquireRenderInput(const Bytes: TBytes): TPdfRenderClient.TRenderInput;
var
  I: Integer;
  Input: TPdfRenderClient.TRenderInput;
begin
  EnterCriticalSection(InputGuard);
  try
    for I := 0 to ActiveInputs.Count - 1 do
    begin
      Input := TPdfRenderClient.TRenderInput(ActiveInputs[I]);
      if Pointer(Input.FBytes) = Pointer(Bytes) then
      begin
        Inc(Input.FClients);
        Exit(Input);
      end;
    end;
    Result := TPdfRenderClient.TRenderInput.Create(Bytes);
    try
      ActiveInputs.Add(Result);
      Result.FClients := 1;
    except
      Result.Free;
      raise;
    end;
  finally
    LeaveCriticalSection(InputGuard);
  end;
end;

procedure ReleaseRenderInput(var Input: TPdfRenderClient.TRenderInput);
var
  Unused: TPdfRenderClient.TRenderInput;
begin
  if Input = nil then Exit;
  Unused := nil;
  EnterCriticalSection(InputGuard);
  try
    Dec(Input.FClients);
    if Input.FClients = 0 then
    begin
      ActiveInputs.Remove(Input);
      Unused := Input;
    end;
    Input := nil;
  finally
    LeaveCriticalSection(InputGuard);
  end;
  Unused.Free;
end;

function BufferSize(Width, Height: Integer): Integer;
begin
  if (Width < 1) or (Height < 1) or (Int64(Width) * Height > MaxPixels) then
    raise EPdf.Create('Render area exceeds the bitmap size limit');
  Result := Width * Height * 4;
end;

constructor TPdfRenderClient.Create(Cancelled: TRenderCancelled);
begin
  inherited Create;
  FCancelled := Cancelled;
end;

destructor TPdfRenderClient.Destroy;
begin
  Stop;
  inherited Destroy;
end;

procedure TPdfRenderClient.Start;
var
  Limits: TJobExtendedLimit;
  Req: TRequest;
begin
  FJob := NewWindowsJob(nil, nil);
  if FJob = 0 then RaiseLastOSError;
  Limits := Default(TJobExtendedLimit);
  Limits.Basic.Flags := JobKillOnClose or JobLimitProcessMemory;
  Limits.ProcessMemory := SizeUInt(2048) * 1024 * 1024;
  if not SetWindowsJob(FJob, ExtendedLimitInformation, @Limits, SizeOf(Limits)) then RaiseLastOSError;
  FProcess := TProcess.Create(nil);
  FProcess.Executable := AppFolder + 'pdfcraft-pas-cli.exe';
  FProcess.Parameters.Add(RenderWorkerArgument);
  FProcess.Options := [poUsePipes, poNoConsole];
  FProcess.Execute;
  if not AttachToWindowsJob(FJob, FProcess.ProcessHandle) then RaiseLastOSError;
  FSignal := CreateEventW(nil, False, False, nil);
  if FSignal = 0 then RaiseLastOSError;
  FCancelEvent := CreateEventW(nil, True, False, nil);
  if FCancelEvent = 0 then RaiseLastOSError;
  Req := Default(TRequest);
  Req.Operation := OperationStart;
  Req.Shared := ShareHandle(FSignal);
  Req.CancelEvent := ShareHandle(FCancelEvent);
  FProcess.Input.WriteBuffer(Req, SizeOf(Req));
  ReceiveSize(0, GetTickCount64 + RenderTimeout);
end;

function TPdfRenderClient.ShareHandle(Handle: THandle): THandle;
begin
  Result := 0;
  if not DuplicateHandle(GetCurrentProcess, Handle, FProcess.ProcessHandle, @Result, 0,
    False, DUPLICATE_SAME_ACCESS) then RaiseLastOSError;
end;

procedure TPdfRenderClient.EnsureBuffer(Size: Integer);
var
  Req: TRequest;
begin
  if FCapacity >= Size then Exit;
  if FOutputPixels <> nil then UnmapViewOfFile(FOutputPixels);
  FOutputPixels := nil;
  if FOutputFile <> 0 then CloseHandle(FOutputFile);
  FCapacity := Max(Size, 1024 * 1024);
  FOutputFile := CreateFileMappingW(INVALID_HANDLE_VALUE, nil, PAGE_READWRITE, 0, FCapacity, nil);
  if FOutputFile = 0 then RaiseLastOSError;
  FOutputPixels := MapViewOfFile(FOutputFile, FILE_MAP_READ, 0, 0, FCapacity);
  if FOutputPixels = nil then RaiseLastOSError;
  Req := Default(TRequest);
  Req.Operation := OperationBuffer;
  Req.Shared := ShareHandle(FOutputFile);
  Req.DataLength := FCapacity;
  FProcess.Input.WriteBuffer(Req, SizeOf(Req));
  ReceiveSize(0, GetTickCount64 + RenderTimeout);
end;

procedure TPdfRenderClient.Stop;
begin
  if FProcess <> nil then
  begin
    FProcess.CloseInput;
    if FProcess.Running and not FProcess.WaitOnExit(200) then
      FProcess.Terminate(1);
    FreeAndNil(FProcess);
  end;
  if FJob <> 0 then
  begin
    CloseHandle(FJob);
    FJob := 0;
  end;
  if FSignal <> 0 then CloseHandle(FSignal);
  FSignal := 0;
  if FCancelEvent <> 0 then CloseHandle(FCancelEvent);
  FCancelEvent := 0;
  if FOutputPixels <> nil then UnmapViewOfFile(FOutputPixels);
  FOutputPixels := nil;
  if FOutputFile <> 0 then CloseHandle(FOutputFile);
  FOutputFile := 0;
  FCapacity := 0;
  ReleaseRenderInput(FInput);
  FPassword := '';
end;

procedure TPdfRenderClient.Receive(var Buffer; Count: Integer; Deadline: QWord);
var
  Target: PByte;
  Available, Got: Integer;
  Now: QWord;
begin
  Target := @Buffer;
  while Count > 0 do
  begin
    Available := Min(Count, FProcess.Output.NumBytesAvailable);
    if Available <= 0 then
    begin
      Now := GetTickCount64;
      if Assigned(FCancelled) and FCancelled() then
      begin
        if not FRenderPending then raise EPdf.Create('Page rendering was cancelled');
        if FCancelDeadline = 0 then
        begin
          SetEvent(FCancelEvent);
          FCancelDeadline := Now + CancelTimeout;
        end;
      end;
      if (FCancelDeadline > 0) and (Now >= FCancelDeadline) then raise EPdf.Create('Page rendering was cancelled');
      if Now >= Deadline then raise EPdf.Create('Page rendering timed out');
      if not FProcess.Running then raise EPdf.Create('The PDF renderer exited while processing this page');
      WaitForSingleObject(FSignal, 20);
      Continue;
    end;
    Got := FProcess.Output.Read(Target^, Available);
    if Got <= 0 then raise EPdf.Create('The PDF renderer closed its response');
    Inc(Target, Got);
    Dec(Count, Got);
  end;
end;

function TPdfRenderClient.ReceiveSize(Maximum: Integer; Deadline: QWord): Integer;
var
  Detail: RawByteString;
begin
  Result := 0;
  Receive(Result, SizeOf(Result), Deadline);
  if FRenderPending and (Result = CancelledReply) then raise EPdfRenderCancelled.Create('Page rendering was cancelled');
  if (Result < -MaxMessage) or (Result > Maximum) then
    raise EPdf.Create('The renderer returned an invalid response');
  if Result < 0 then
  begin
    SetLength(Detail, -Result);
    Receive(Detail[1], Length(Detail), Deadline);
    raise EPdf.Create(string(Detail));
  end;
end;

function TPdfRenderClient.Render(const Bytes: TBytes; const Password: UTF8String; Page, Width, Height,
  Rotation: Integer; const Area: TRect; WithAnnotations, ForPrint, HighlightFields: Boolean): TPixels;
var
  Req: TRequest;
  Size: Integer;
  Deadline: QWord;
  Input: TRenderInput;
begin
  Result := Default(TPixels);
  Result.Width := Area.Width;
  Result.Height := Area.Height;
  Size := BufferSize(Result.Width, Result.Height);
  try
    if FProcess = nil then Start;
    if (FInput = nil) or (Pointer(Bytes) <> Pointer(FInput.FBytes)) or (Password <> FPassword) then
    begin
      Req := Default(TRequest);
      Req.Operation := OperationOpen;
      Req.DataLength := Length(Bytes);
      Req.PasswordLength := Length(Password);
      if (Req.DataLength < 1) or (Req.DataLength > MaxPdfBytes) or (Req.PasswordLength > 4096) then
        raise EPdf.Create('The PDF snapshot or password exceeds the renderer input limit');
      Input := AcquireRenderInput(Bytes);
      try
        Req.Shared := Input.DuplicateReadAccess(FProcess.ProcessHandle);
        FProcess.Input.WriteBuffer(Req, SizeOf(Req));
        if Req.PasswordLength > 0 then FProcess.Input.WriteBuffer(Password[1], Req.PasswordLength);
        ReceiveSize(0, GetTickCount64 + RenderTimeout);
        ReleaseRenderInput(FInput);
        FInput := Input;
        Input := nil;
        FPassword := Password;
      finally
        ReleaseRenderInput(Input);
      end;
    end;
    EnsureBuffer(Size);
    Req := Default(TRequest);
    Req.Operation := OperationRender;
    Req.Page := Page;
    Req.Width := Width;
    Req.Height := Height;
    Req.Rotation := Rotation;
    Req.Flags := Ord(WithAnnotations) or (Ord(ForPrint) shl 1) or (Ord(HighlightFields) shl 2);
    Req.Area := Area;
    ResetEvent(FCancelEvent);
    FRenderPending := True;
    try
      FProcess.Input.WriteBuffer(Req, SizeOf(Req));
      Deadline := GetTickCount64 + RenderTimeout;
      if ReceiveSize(Size, Deadline) <> Size then raise EPdf.Create('The renderer returned incomplete pixels');
    finally
      FRenderPending := False;
      FCancelDeadline := 0;
    end;
    SetLength(Result.BGRA, Size);
    Move(FOutputPixels^, Result.BGRA[0], Size);
  except
    on E: EPdfRenderCancelled do raise;
    on E: Exception do
    begin
      Stop;
      raise;
    end;
  end;
end;

function ReadPipe(Handle: THandle; var Buffer; Count: Integer; AllowEnd: Boolean): Boolean;
var
  Target: PByte;
  Got: DWORD;
  Started: Boolean;
begin
  Target := @Buffer;
  Started := False;
  while Count > 0 do
  begin
    if not ReadFile(Handle, Target^, Count, Got, nil) then
    begin
      if AllowEnd and not Started and (GetLastError = ERROR_BROKEN_PIPE) then Exit(False);
      RaiseLastOSError;
    end;
    if Got = 0 then
    begin
      if AllowEnd and not Started then Exit(False);
      raise EPdf.Create('Incomplete renderer request');
    end;
    Started := True;
    Dec(Count, Got);
    Inc(Target, Got);
  end;
  Result := True;
end;

procedure WritePipe(Handle: THandle; const Buffer; Count: Integer);
var
  Source: PByte;
  Written: DWORD;
begin
  Source := @Buffer;
  while Count > 0 do
  begin
    if not WriteFile(Handle, Source^, Count, Written, nil) then RaiseLastOSError;
    if Written = 0 then raise EPdf.Create('Renderer output closed');
    Dec(Count, Written);
    Inc(Source, Written);
  end;
end;

procedure RunRenderWorker;
var
  Input, Output, ReplySignal, BufferMap, InputMap, CancelEvent: THandle;
  MappedPixels: Pointer;
  Req: TRequest;
  Doc: TPdfDocument;
  Password, Detail: RawByteString;
  Size, Capacity: LongInt;
begin
  Input := GetStdHandle(STD_INPUT_HANDLE);
  Output := GetStdHandle(STD_OUTPUT_HANDLE);
  if (GetFileType(Input) <> FILE_TYPE_PIPE) or (GetFileType(Output) <> FILE_TYPE_PIPE) then
    raise EPdf.Create('Start the renderer through PdfCraft-Pas');
  Doc := nil;
  ReplySignal := 0;
  CancelEvent := 0;
  BufferMap := 0;
  MappedPixels := nil;
  Capacity := 0;
  try
    while ReadPipe(Input, Req, SizeOf(Req), True) do
    begin
      Size := 0;
      try
        case Req.Operation of
          OperationStart:
            begin
              if ReplySignal <> 0 then raise EPdf.Create('Renderer already initialized');
              ReplySignal := THandle(Req.Shared);
              CancelEvent := THandle(Req.CancelEvent);
            end;
          OperationOpen:
            begin
              if (Req.DataLength < 1) or (Req.DataLength > MaxPdfBytes) or
                (Req.PasswordLength < 0) or (Req.PasswordLength > 4096) then
                raise EPdf.Create('Invalid render worker input');
              FreeAndNil(Doc);
              SetLength(Password, Req.PasswordLength);
              if Password <> '' then ReadPipe(Input, Password[1], Length(Password), False);
              InputMap := THandle(Req.Shared);
              try
                Doc := TPdfDocument.CreateRenderSnapshot(InputMap, Req.DataLength, UTF8String(Password));
              finally
                CloseHandle(InputMap);
                Password := '';
              end;
            end;
          OperationBuffer:
            begin
              if (Req.DataLength < 1) or (Req.DataLength > MaxPixels * 4) then
                raise EPdf.Create('Invalid shared raster buffer size');
              if MappedPixels <> nil then UnmapViewOfFile(MappedPixels);
              if BufferMap <> 0 then CloseHandle(BufferMap);
              Capacity := Req.DataLength;
              BufferMap := THandle(Req.Shared);
              MappedPixels := MapViewOfFile(BufferMap, FILE_MAP_WRITE, 0, 0, Capacity);
              if MappedPixels = nil then RaiseLastOSError;
            end;
          OperationRender:
            begin
              if Doc = nil then raise EPdf.Create('Open a PDF before rendering');
              Doc.RenderInto(Req.Page, Req.Width, Req.Height, Req.Rotation, Req.Area, MappedPixels, Capacity,
                (Req.Flags and 1) <> 0, (Req.Flags and 2) <> 0, (Req.Flags and 4) <> 0, CancelEvent);
              Size := BufferSize(Req.Area.Width, Req.Area.Height);
            end;
          else raise EPdf.Create('Unknown render worker operation');
        end;
      except
        on E: EPdfRenderCancelled do Size := CancelledReply;
        on E: Exception do
        begin
          Detail := Copy(E.Message, 1, MaxMessage);
          if Detail = '' then Detail := 'Could not render the PDF';
          Size := -Length(Detail);
        end;
      end;
      WritePipe(Output, Size, SizeOf(Size));
      if ReplySignal <> 0 then SetEvent(ReplySignal);
      if (Size < 0) and (Size <> CancelledReply) then WritePipe(Output, Detail[1], -Size);
    end;
  finally
    if ReplySignal <> 0 then CloseHandle(ReplySignal);
    if CancelEvent <> 0 then CloseHandle(CancelEvent);
    if MappedPixels <> nil then UnmapViewOfFile(MappedPixels);
    if BufferMap <> 0 then CloseHandle(BufferMap);
    Doc.Free;
  end;
end;

initialization
  InitCriticalSection(InputGuard);
  ActiveInputs := TList.Create;
finalization
  ActiveInputs.Free;
  DoneCriticalSection(InputGuard);
end.
