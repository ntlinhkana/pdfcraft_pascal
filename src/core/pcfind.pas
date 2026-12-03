unit pcfind;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Windows, pcbase, pcdocument, pcmptext;

const
  FindResultLimit = 3000;
  FindReadyMessage = WM_USER + $19B;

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
    CachedPages: Integer;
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
    FNotifyWindow: HWND;
    FOpened: TPdfDocument;
    FCache: array of TPdfSearchPage;
    FCacheBytes: SizeUInt;
    FCachedPages: Integer;
    FCacheCase: Boolean;
    function IsCurrent(Serial: QWord): Boolean;
    procedure ClearCache;
    procedure Publish(Serial: QWord; var Update: TFindUpdate);
    procedure Find(const Request: TFindRequest; Serial: QWord);
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Submit(const Request: TFindRequest);
    procedure Cancel(const Retain: TBytes = nil);
    procedure NotifyWindow(Window: HWND);
    function Take(out Update: TFindUpdate): Boolean;
  end;

implementation

const
  SearchCacheLimit = 64 * 1024 * 1024;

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

procedure TPdfFindWorker.Cancel(const Retain: TBytes);
var
  Keep: TFindRequest;
begin
  Keep := Default(TFindRequest);
  Keep.Bytes := Retain;
  Submit(Keep);
end;

procedure TPdfFindWorker.NotifyWindow(Window: HWND);
begin
  EnterCriticalSection(FLock);
  try
    FNotifyWindow := Window;
    if (Window <> 0) and FHasUpdate then PostMessage(Window, FindReadyMessage, 0, 0);
  finally
    LeaveCriticalSection(FLock);
  end;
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

procedure TPdfFindWorker.ClearCache;
var
  Page: TPdfSearchPage;
begin
  for Page in FCache do Page.Free;
  FCache := nil;
  FCacheBytes := 0;
  FCachedPages := 0;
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
    FUpdate.CachedPages := Update.CachedPages;
    FUpdate.Complete := Update.Complete;
    if not FHasUpdate and (FNotifyWindow <> 0) then PostMessage(FNotifyWindow, FindReadyMessage, 0, 0);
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
  IndexedPage: TPdfSearchPage;
  Needle: TPCMSearchIndex;
  OwnedPage: Boolean;
  Memory: SizeUInt;
  PageIndex, I, N, Total, Offset: Integer;
  LastPublish: QWord;
begin
  Update := Default(TFindUpdate);
  Update.StartedAt := MonotonicMicroseconds;
  LastPublish := Update.StartedAt;
  Total := 0;
  try
    if (Length(Request.Query) > 4096) or (Pos(#0, Request.Query) <> 0) then
      raise EPdf.Create('Invalid text search query');
    if (FOpened = nil) or (Pointer(FOpened.Bytes) <> Pointer(Request.Bytes)) or
      (FOpened.Password <> Request.Password) then
    begin
      ClearCache;
      FreeAndNil(FOpened);
      FOpened := TPdfDocument.Create(Request.Bytes, Request.Password);
    end;
    if FCacheCase <> Request.MatchCase then
    begin
      ClearCache;
      FCacheCase := Request.MatchCase;
    end;
    Doc := FOpened;
    Doc.Require(pcCopy);
    SetLength(FCache, Doc.PageCount);
    Needle := PCMIndexQuery(Request.Query, Request.MatchCase);
    for Offset := 0 to Doc.PageCount - 1 do
    begin
      if not IsCurrent(Serial) then Exit;
      PageIndex := (Request.FromPage - 1 + Offset) mod Doc.PageCount + 1;
      try
        IndexedPage := FCache[PageIndex - 1];
        OwnedPage := IndexedPage = nil;
        if OwnedPage then
        begin
          IndexedPage := Doc.IndexSearchPage(PageIndex, Request.MatchCase);
          Memory := IndexedPage.MemoryBytes;
          if Memory <= SearchCacheLimit - FCacheBytes then
          begin
            FCache[PageIndex - 1] := IndexedPage;
            Inc(FCacheBytes, Memory);
            Inc(FCachedPages);
            OwnedPage := False;
          end;
        end;
        try
          Hits := IndexedPage.Search(Needle, FindResultLimit - Total, Request.WholeWords);
        finally
          if OwnedPage then IndexedPage.Free;
        end;
        Update.CachedPages := FCachedPages;
        if Length(Hits) > 0 then
        begin
          N := Length(Update.Matches);
          SetLength(Update.Matches, N + Length(Hits));
          for I := 0 to High(Hits) do Update.Matches[N + I] := Hits[I];
          Inc(Total, Length(Hits));
          if Update.FirstMatchAt = 0 then
          begin
            Update.FirstMatchAt := MonotonicMicroseconds;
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
      if (Length(Update.Matches) > 0) and (MonotonicMicroseconds - LastPublish >= 30000) then
      begin
        Publish(Serial, Update);
        LastPublish := MonotonicMicroseconds;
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
      if Request.Query <> '' then Find(Request, Serial)
      else if (FOpened <> nil) and (Pointer(FOpened.Bytes) <> Pointer(Request.Bytes)) then
      begin
        ClearCache;
        FreeAndNil(FOpened);
      end;
      Request := Default(TFindRequest);
    end;
  finally
    ClearCache;
    FreeAndNil(FOpened);
  end;
end;

end.
