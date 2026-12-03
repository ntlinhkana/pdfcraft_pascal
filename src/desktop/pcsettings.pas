unit pcsettings;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fpjson, pcbase, pcsession;

type
  TDesktopSettings = class
  private
    FFolder, FRecovery: string;
    FData: TJSONObject;
    function RecoveryName(const Id, Extension: string): string;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Save;
    procedure Capture(Session: TPdfSession; Page: Integer);
    procedure ClearRecovery(const Id: string);
    function Recoveries: TStringArray;
    function RecoveryInfo(const Id: string): TJSONObject;
    function Restore(Workspace: TPdfWorkspace; const Id, Password: string): TPdfSession;
    property Data: TJSONObject read FData;
  end;

implementation

uses pccommands, sha1;

function Digest(const Data: TBytes): string;
begin
  Result := SHA1Print(SHA1String(BytesString(Data)));
end;

constructor TDesktopSettings.Create;
var
  Value: TJSONData;
  Name: string;
begin
  inherited Create;
  FFolder := IncludeTrailingPathDelimiter(AppDataFolder);
  FRecovery := FFolder + 'recovery\';
  if not ForceDirectories(FRecovery) then raise EPdf.Create('Could not create the crash recovery folder');
  Name := FFolder + 'settings.json';
  FData := TJSONObject.Create;
  if FileExists(Name) then
  begin
    Value := ParseJson(BytesString(ReadBytes(Name, MaxProtocolBytes)));
    if Value.JSONType <> jtObject then
    begin
      Value.Free;
      raise EPdf.Create('Desktop settings must be a JSON object');
    end;
    FreeAndNil(FData);
    FData := TJSONObject(Value);
  end;
end;

destructor TDesktopSettings.Destroy;
begin
  FData.Free;
  inherited Destroy;
end;

procedure TDesktopSettings.Save;
begin
  WriteAtomic(FFolder + 'settings.json', StringBytes(FData.AsJSON));
end;

function TDesktopSettings.RecoveryName(const Id, Extension: string): string;
var
  Ch: Char;
begin
  if Length(Id) <> 36 then raise EPdf.Create('Invalid recovery identifier');
  for Ch in Id do
    if not (Ch in ['0'..'9', 'A'..'F', 'a'..'f', '-']) then
      raise EPdf.Create('Invalid recovery identifier');
  Result := FRecovery + Id + Extension;
end;

procedure TDesktopSettings.Capture(Session: TPdfSession; Page: Integer);
var
  Info: TJSONObject;
  Bytes: TBytes;
  DataName, InfoName, OldHash, Hash: string;
begin
  if not Session.Dirty then
  begin
    ClearRecovery(Session.Id);
    Exit;
  end;
  Bytes := Session.Doc.Bytes;
  Hash := Digest(Bytes);
  InfoName := RecoveryName(Session.Id, '.json');
  DataName := RecoveryName(Session.Id, '-' + Hash + '.pdf');
  OldHash := '';
  if FileExists(InfoName) then
  begin
    Info := RecoveryInfo(Session.Id);
    try
      OldHash := Info.Get('snapshot', '');
      if (OldHash = Hash) and (Info.Get('page', 0) = Page) then Exit;
    finally
      Info.Free;
    end;
  end;
  if not FileExists(DataName) then WriteAtomic(DataName, Bytes);
  Info := TJSONObject.Create(['title', Session.Title, 'path', Session.Path,
    'baseline', Digest(Session.SavedBytes), 'snapshot', Hash, 'page', Page,
    'encrypted', Session.Doc.Access.Encrypted]);
  try
    WriteAtomic(InfoName, StringBytes(Info.AsJSON));
  finally
    Info.Free;
  end;
  if (OldHash <> '') and (OldHash <> Hash) then
  begin
    if (Length(OldHash) = 40) and (StringReplace(OldHash, '\', '', [rfReplaceAll]) = OldHash) and
      (Pos('/', OldHash) = 0) and (Pos(':', OldHash) = 0) then
      DeleteFile(RecoveryName(Session.Id, '-' + OldHash + '.pdf'));
  end;
end;

procedure TDesktopSettings.ClearRecovery(const Id: string);
var
  InfoFile, Pattern: string;
  Search: TSearchRec;
begin
  InfoFile := RecoveryName(Id, '.json');
  if FileExists(InfoFile) and not DeleteFile(InfoFile) then
    raise EPdf.Create('Could not clear this recovery entry');
  Pattern := RecoveryName(Id, '-*.pdf');
  if FindFirst(Pattern, faAnyFile, Search) = 0 then
  try
    repeat
      if (Search.Attr and faDirectory) = 0 then DeleteFile(FRecovery + Search.Name);
    until FindNext(Search) <> 0;
  finally
    FindClose(Search);
  end;
end;

function TDesktopSettings.Recoveries: TStringArray;
var
  Search: TSearchRec;
  Id: string;
  N: Integer;
begin
  Result := nil;
  if FindFirst(FRecovery + '*.json', faAnyFile, Search) <> 0 then Exit;
  try
    repeat
      if (Search.Attr and faDirectory) <> 0 then Continue;
      Id := ChangeFileExt(Search.Name, '');
      if Length(Id) <> 36 then Continue;
      N := Length(Result);
      SetLength(Result, N + 1);
      Result[N] := Id;
    until FindNext(Search) <> 0;
  finally
    FindClose(Search);
  end;
end;

function TDesktopSettings.RecoveryInfo(const Id: string): TJSONObject;
var
  V: TJSONData;
begin
  V := ParseJson(BytesString(ReadBytes(RecoveryName(Id, '.json'), 65536)));
  if V.JSONType <> jtObject then
  begin
    V.Free;
    raise EPdf.Create('Invalid recovery manifest');
  end;
  Result := TJSONObject(V);
end;

function TDesktopSettings.Restore(Workspace: TPdfWorkspace; const Id, Password: string): TPdfSession;
var
  Info: TJSONObject;
  RecoveredBytes, Baseline: TBytes;
  Path, Snapshot, Title: string;
  Ch: Char;
begin
  Info := RecoveryInfo(Id);
  try
    Snapshot := Info.Get('snapshot', '');
    if Length(Snapshot) <> 40 then raise EPdf.Create('Invalid recovery manifest checksum');
    for Ch in Snapshot do
      if not (Ch in ['0'..'9', 'a'..'f', 'A'..'F']) then raise EPdf.Create('Invalid recovery checksum');
    RecoveredBytes := ReadBytes(RecoveryName(Id, '-' + Snapshot + '.pdf'));
    if Digest(RecoveredBytes) <> Snapshot then raise EPdf.Create('Recovery snapshot has changed');
    Path := Info.Get('path', '');
    Title := Info.Get('title', 'Recovered.pdf');
    Baseline := nil;
    if (Path <> '') and FileExists(Path) and (Workspace.FindPath(Path) = nil) then
    begin
      Baseline := ReadBytes(Path);
      if Digest(Baseline) <> Info.Get('baseline', '') then
      begin
        Path := '';
        Baseline := nil;
      end;
    end
    else Path := '';
    Result := Workspace.Add(RecoveredBytes, Password, Path, 'Recovered ' + Title);
    Result.RestoreBaseline(Baseline);
    Capture(Result, Info.Get('page', 1));
    ClearRecovery(Id);
  finally
    Info.Free;
  end;
end;

end.
