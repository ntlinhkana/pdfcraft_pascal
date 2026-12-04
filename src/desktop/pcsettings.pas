unit pcsettings;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fpjson, pcbase, pcsession;

const DefaultRecentFiles = 12;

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
    function LastView(const Path: string): TJSONObject;
    procedure RememberFileView(const Path: string; Page, Layout, Rotation: Integer; Zoom: Double);
    procedure Capture(Session: TPdfSession; Page: Integer);
    procedure ClearRecovery(const Id: string);
    function Recoveries: TStringArray;
    function RecoveryInfo(const Id: string): TJSONObject;
    function Restore(Workspace: TPdfWorkspace; const Id, Password: string): TPdfSession;
    property Data: TJSONObject read FData;
  end;

function DefaultDesktopPreferences: TJSONObject;

implementation

uses pccommands, sha1;

function DefaultDesktopPreferences: TJSONObject;
begin
  Result := TJSONObject.Create(['theme', 'system', 'layout', 0, 'scroll_speed', 1,
    'tools_open', True, 'inspector_open', True, 'tools_side', 0, 'rail_side', 1,
    'reopen_last_session', False,
    'restore_last_view', True, 'reload_changed_files', True, 'show_secured_notice', True,
    'recent_limit', DefaultRecentFiles, 'comment_author', '', 'fill_lock_on_save', False,
    'fill_date_format', 'm/d/yyyy', 'fill_date_language', 'auto', 'highlight_fields', False,
    'system_title_bar', False, 'scroll_animation', 0, 'page_gaps', True,
    'default_zoom', 0, 'custom_zoom', 100, 'always_default_view', False,
    'full_screen_fill', True, 'full_screen_escape', True]);
end;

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
  // Profiles from before Preferences automatically reopened their saved tabs.
  if FData.Find('reopen_last_session') = nil then
    FData.Booleans['reopen_last_session'] := FData.Find('tabs') <> nil;
  if (FData.Find('recent_limit') = nil) and (FData.Find('recent') <> nil) then
    FData.Integers['recent_limit'] := 20;
  if FData.Find('theme') = nil then
  begin
    FData.Strings['theme'] := 'system';
    if FData.Find('dark') <> nil then
      if FData.Get('dark', False) then FData.Strings['theme'] := 'dark'
      else FData.Strings['theme'] := 'light';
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

function TDesktopSettings.LastView(const Path: string): TJSONObject;
var
  Rows, Row: TJSONData;
  I: Integer;
begin
  Result := nil;
  if Path = '' then Exit;
  Rows := FData.Find('last_views');
  if Rows = nil then Rows := FData.Find('tabs');
  if (Rows = nil) or (Rows.JSONType <> jtArray) then Exit;
  for I := 0 to Rows.Count - 1 do
  begin
    Row := Rows.Items[I];
    if (Row.JSONType = jtObject) and SamePath(TJSONObject(Row).Get('path', ''), Path) then
      Exit(TJSONObject(Row));
  end;
end;

procedure TDesktopSettings.RememberFileView(const Path: string; Page, Layout, Rotation: Integer; Zoom: Double);
const
  MaxViews = 100;
var
  Value: TJSONData;
  Rows: TJSONArray;
  I: Integer;
begin
  if Path = '' then Exit;
  Value := FData.Find('last_views');
  if (Value = nil) or (Value.JSONType <> jtArray) then
  begin
    Rows := TJSONArray.Create;
    FData.Arrays['last_views'] := Rows;
  end
  else Rows := TJSONArray(Value);
  for I := Rows.Count - 1 downto 0 do
    if (Rows[I].JSONType = jtObject) and SamePath(Rows.Objects[I].Get('path', ''), Path) then Rows.Delete(I);
  Rows.Insert(0, TJSONObject.Create(['path', Path, 'page', Page, 'layout', Layout,
    'zoom', Zoom, 'rotation', Rotation]));
  while Rows.Count > MaxViews do Rows.Delete(Rows.Count - 1);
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
