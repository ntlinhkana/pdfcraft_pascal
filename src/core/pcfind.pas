unit pcfind;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Windows, pcbase, pcdocument;

const
  FindResultLimit = 3000;

type
  TFindRequest = record
    Bytes: TBytes;
    Password, Query: UTF8String;
    FromPage: Integer;
    MatchCase, WholeWords: Boolean;
  end;

  TFindUpdate = record
    Matches: TTextMatches;
    Unreadable: Integer;
    Error: string;
    StartedAt, FirstMatchAt: QWord;
    Complete: Boolean;
  end;

  TPdfFindWorker = class(TThread)
  private
    FLock: TRTLCriticalSection;
    FWake: THandle;
    FSerial: QWord;
    FRequest: TFindRequest;
    FUpdate: TFindUpdate;
    FHasUpdate: Boolean;
    FOpened: TPdfDocument;
    function IsCurrent(Serial: QWord): Boolean;
    procedure Publish(Serial: QWord; var Update: TFindUpdate);
    procedure Find(const Request: TFindRequest; Serial: QWord);
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Submit(const Request: TFindRequest);
    procedure Cancel;
    function Take(out Update: TFindUpdate): Boolean;
  end;

implementation

constructor TPdfFindWorker.Create;
begin
  inherited Create(True);
  InitCriticalSection(FLock);
  FWake := CreateEventW(nil, False, False, nil);
  if FWake = 0 then RaiseLastOSError;
  Start;
end;

destructor TPdfFindWorker.Destroy;
begin
  Terminate;
  if FWake <> 0 then
  begin
    SetEvent(FWake);
    WaitFor;
    CloseHandle(FWake);
  end;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TPdfFindWorker.Submit(const Request: TFindRequest);
begin
  EnterCriticalSection(FLock);
  try
    Inc(FSerial);
    FRequest := Request;
    FUpdate := Default(TFindUpdate);
    FHasUpdate := False;
  finally
    LeaveCriticalSection(FLock);
  end;
  SetEvent(FWake);
end;

procedure TPdfFindWorker.Cancel;
begin
  Submit(Default(TFindRequest));
end;

function TPdfFindWorker.Take(out Update: TFindUpdate): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FHasUpdate;
    Update := FUpdate;
    FUpdate := Default(TFindUpdate);
    FHasUpdate := False;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TPdfFindWorker.IsCurrent(Serial: QWord): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := not Terminated and (Serial = FSerial);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TPdfFindWorker.Publish(Serial: QWord; var Update: TFindUpdate);
var
  I, N: Integer;
begin
  EnterCriticalSection(FLock);
  try
    if Terminated or (Serial <> FSerial) then Exit;
    N := Length(FUpdate.Matches);
    SetLength(FUpdate.Matches, N + Length(Update.Matches));
    for I := 0 to High(Update.Matches) do FUpdate.Matches[N + I] := Update.Matches[I];
    FUpdate.Unreadable := Update.Unreadable;
    FUpdate.Error := Update.Error;
    FUpdate.StartedAt := Update.StartedAt;
    FUpdate.FirstMatchAt := Update.FirstMatchAt;
    FUpdate.Complete := Update.Complete;
    FHasUpdate := True;
  finally
    LeaveCriticalSection(FLock);
  end;
  Update.Matches := nil;
end;

procedure TPdfFindWorker.Find(const Request: TFindRequest; Serial: QWord);
var
  Update: TFindUpdate;
  Hits: TTextMatches;
  Doc: TPdfDocument;
  PageIndex, I, N, Total, Offset: Integer;
  LastPublish: QWord;
begin
  Update := Default(TFindUpdate);
  Update.StartedAt := GetTickCount64;
  LastPublish := Update.StartedAt;
  Total := 0;
  try
    if (FOpened = nil) or (Pointer(FOpened.Bytes) <> Pointer(Request.Bytes)) or
      (FOpened.Password <> Request.Password) then
    begin
      FreeAndNil(FOpened);
      FOpened := TPdfDocument.Create(Request.Bytes, Request.Password);
    end;
    Doc := FOpened;
    for Offset := 0 to Doc.PageCount - 1 do
    begin
      if not IsCurrent(Serial) then Exit;
      PageIndex := (Request.FromPage - 1 + Offset) mod Doc.PageCount + 1;
      try
        Hits := Doc.SearchPage(PageIndex, Request.Query, FindResultLimit - Total,
          Request.MatchCase, Request.WholeWords);
        if Length(Hits) > 0 then
        begin
          N := Length(Update.Matches);
          SetLength(Update.Matches, N + Length(Hits));
          for I := 0 to High(Hits) do Update.Matches[N + I] := Hits[I];
          Inc(Total, Length(Hits));
          if Update.FirstMatchAt = 0 then
          begin
            Update.FirstMatchAt := GetTickCount64;
            Publish(Serial, Update);
            LastPublish := Update.FirstMatchAt;
          end;
          if Total >= FindResultLimit then Break;
        end;
      except
        on E: Exception do
        begin
          Inc(Update.Unreadable);
          Update.Error := E.Message;
        end;
      end;
      if (Length(Update.Matches) > 0) and (GetTickCount64 - LastPublish >= 30) then
      begin
        Publish(Serial, Update);
        LastPublish := GetTickCount64;
      end;
    end;
  except
    on E: Exception do
    begin
      Inc(Update.Unreadable);
      Update.Error := E.Message;
    end;
  end;
  Update.Complete := True;
  Publish(Serial, Update);
end;

procedure TPdfFindWorker.Execute;
var
  Request: TFindRequest;
  Serial: QWord;
begin
  InitWorker;
  try
    while not Terminated do
    begin
      if WaitForSingleObject(FWake, INFINITE) <> WAIT_OBJECT_0 then Break;
      if Terminated then Break;
      EnterCriticalSection(FLock);
      try
        Request := FRequest;
        Serial := FSerial;
      finally
        LeaveCriticalSection(FLock);
      end;
      if Request.Query <> '' then Find(Request, Serial) else FreeAndNil(FOpened);
      Request := Default(TFindRequest);
    end;
  finally
    FreeAndNil(FOpened);
  end;
end;

end.
