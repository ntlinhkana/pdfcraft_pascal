unit pcocrjobs;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Windows, pcbase, pcdocument, pcocr;

type
  TOcrResult = record
    Pages: TOcrPages;
    Problem: string;
  end;

  TOcrWorker = class(TThread)
  private type
    TRequest = record
      Id: QWord;
      Bytes: TBytes;
      Password: UTF8String;
      Pages: TIntArray;
      Options: TOcrOptions;
      Region: TPdfRect;
      HasRegion: Boolean;
    end;
  private
    FLock: TRTLCriticalSection;
    FLockReady: Boolean;
    FWake, FCancel: THandle;
    FNext, FRequested, FActive, FReady: QWord;
    FCompleted: Integer;
    FPending: TRequest;
    FResult: TOcrResult;
    function IsCanceled: Boolean;
    function Recognize(const Request: TRequest): TOcrResult;
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;
    function Submit(Doc: TPdfDocument; const Pages: TIntArray; const Options: TOcrOptions;
      HasRegion: Boolean; const Region: TPdfRect): QWord;
    procedure Cancel(Job: QWord);
    function Completed(Job: QWord): Integer;
    function TakeResult(Job: QWord; out Value: TOcrResult): Boolean;
  end;

implementation

function CancelRecognition(State: Pointer; Words: LongInt): LongBool; cdecl;
begin
  Result := TOcrWorker(State).IsCanceled;
end;

constructor TOcrWorker.Create;
begin
  inherited Create(True);
  InitCriticalSection(FLock);
  FLockReady := True;
  FWake := CreateEventW(nil, False, False, nil);
  if FWake = 0 then RaiseLastOSError;
  FCancel := CreateEventW(nil, True, False, nil);
  if FCancel = 0 then RaiseLastOSError;
  Start;
end;

destructor TOcrWorker.Destroy;
begin
  Terminate;
  if FLockReady then
  begin
    EnterCriticalSection(FLock);
    try
      FRequested := 0;
      FPending := Default(TRequest);
      if FCancel <> 0 then SetEvent(FCancel);
      if FWake <> 0 then SetEvent(FWake);
    finally
      LeaveCriticalSection(FLock);
    end;
  end;
  inherited Destroy;
  if FCancel <> 0 then CloseHandle(FCancel);
  if FWake <> 0 then CloseHandle(FWake);
  if FLockReady then DoneCriticalSection(FLock);
end;

function TOcrWorker.Submit(Doc: TPdfDocument; const Pages: TIntArray; const Options: TOcrOptions;
  HasRegion: Boolean; const Region: TPdfRect): QWord;
begin
  EnterCriticalSection(FLock);
  try
    Inc(FNext);
    Result := FNext;
    FRequested := Result;
    FPending.Id := Result;
    FPending.Bytes := Doc.Bytes;
    FPending.Password := Doc.Password;
    FPending.Pages := Copy(Pages);
    FPending.Options := Options;
    FPending.Region := Region;
    FPending.HasRegion := HasRegion;
    FReady := 0;
    FResult := Default(TOcrResult);
    FCompleted := 0;
    if FActive <> 0 then SetEvent(FCancel);
    SetEvent(FWake);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TOcrWorker.Cancel(Job: QWord);
begin
  EnterCriticalSection(FLock);
  try
    if FRequested <> Job then Exit;
    FRequested := 0;
    if FPending.Id = Job then FPending := Default(TRequest);
    if FActive = Job then SetEvent(FCancel);
    FReady := 0;
    FResult := Default(TOcrResult);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TOcrWorker.Completed(Job: QWord): Integer;
begin
  EnterCriticalSection(FLock);
  try
    if (Job <> 0) and (FRequested = Job) then Result := FCompleted else Result := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TOcrWorker.TakeResult(Job: QWord; out Value: TOcrResult): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := (Job <> 0) and (FReady = Job);
    if not Result then Exit;
    Value := FResult;
    FReady := 0;
    FRequested := 0;
    FResult := Default(TOcrResult);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TOcrWorker.IsCanceled: Boolean;
begin
  Result := WaitForSingleObject(FCancel, 0) = WAIT_OBJECT_0;
end;

function TOcrWorker.Recognize(const Request: TRequest): TOcrResult;
var
  Doc: TPdfDocument;
  Engine: TOcrEngine;
  Options: TOcrOptions;
  I, N: Integer;
begin
  Result := Default(TOcrResult);
  Doc := nil;
  Engine := nil;
  try
    try
      if IsCanceled then Exit;
      Doc := TPdfDocument.Create(Request.Bytes, Request.Password);
      Doc.Require(pcCopy);
      Doc.Require(pcModify);
      if IsCanceled then Exit;
      Options := Request.Options;
      if Request.HasRegion then Options.AllowExistingText := True;
      Engine := TOcrEngine.Create(Options, @CancelRecognition, Self, FCancel);
      SetLength(Result.Pages, Length(Request.Pages));
      N := 0;
      for I := 0 to High(Request.Pages) do
      begin
        if IsCanceled then Exit;
        if Request.HasRegion then
          Result.Pages[I] := Engine.Recognize(Doc, Request.Pages[I], Request.Region, True)
        else Result.Pages[I] := Engine.RecognizeOrSkip(Doc, Request.Pages[I]);
        Inc(N, Length(Result.Pages[I].Words));
        if N > 400000 then raise EPdf.Create('This OCR review exceeds the word limit');
        EnterCriticalSection(FLock);
        try
          if FRequested = Request.Id then FCompleted := I + 1;
        finally
          LeaveCriticalSection(FLock);
        end;
      end;
    except
      on E: Exception do Result.Problem := E.Message;
    end;
  finally
    Engine.Free;
    Doc.Free;
  end;
end;

procedure TOcrWorker.Execute;
var
  Request: TRequest;
  Value: TOcrResult;
begin
  InitWorker;
  while WaitForSingleObject(FWake, INFINITE) = WAIT_OBJECT_0 do
  begin
    EnterCriticalSection(FLock);
    try
      if Terminated then Exit;
      Request := FPending;
      FPending := Default(TRequest);
      FActive := Request.Id;
      ResetEvent(FCancel);
    finally
      LeaveCriticalSection(FLock);
    end;
    if Request.Id = 0 then Continue;

    Value := Recognize(Request);
    EnterCriticalSection(FLock);
    try
      FActive := 0;
      // Cancel or a newer submission invalidates any late result from Tesseract.
      if FRequested = Request.Id then
      begin
        FResult := Value;
        FReady := Request.Id;
      end;
    finally
      LeaveCriticalSection(FLock);
    end;
    Request := Default(TRequest);
    Value := Default(TOcrResult);
  end;
end;

end.
