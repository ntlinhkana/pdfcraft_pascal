unit pccontrol;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Windows, WinSock2, fpjson, pcbase;

const
  ControlReadyMessage = WM_USER + $1A5;

type
  TControlHandler = function(const Method: string; Params: TJSONObject): TJSONData of object;
  TControlClient = record
    Socket: TSocket;
    Started: QWord;
    Input, Output: RawByteString;
    Sent: Integer;
  end;

  TControlServer = class
  private
    FToken, FTokenPath: string;
    FListener: TSocket;
    FStarted, FPolling: Boolean;
    FWindow: HWND;
    FClients: array of TControlClient;
    FHandler: TControlHandler;
    procedure Accept;
    procedure CloseClient(Index: Integer);
    function Reply(const Line: RawByteString): RawByteString;
  public
    constructor Create(Port: Word; const TokenPath: string; Handler: TControlHandler);
    destructor Destroy; override;
    procedure NotifyWindow(Window: HWND);
    procedure Poll;
  end;

function ReadOwnerToken(const FileName: string): string;
function CallControl(Port: Word; const TokenPath, Method: string; Params: TJSONObject): TJSONData;

implementation

uses pccommands;

const
  MaxClients = 8;
  MaxRequest = 64 * 1024;
  MaxReply = 32 * 1024 * 1024;
  SecureDacl = $1000;
  ReadControlAccess = $00020000;

function ConvertSidW(Sid: PSID; out Text: PWideChar): LongBool;
  stdcall; external 'advapi32.dll' name 'ConvertSidToStringSidW';
function ParseSidW(Text: PWideChar; out Sid: PSID): LongBool;
  stdcall; external 'advapi32.dll' name 'ConvertStringSidToSidW';
function ParseSecurityW(Text: PWideChar; Revision: DWORD; out Descriptor: Pointer;
  Size: PDWORD): LongBool; stdcall;
  external 'advapi32.dll' name 'ConvertStringSecurityDescriptorToSecurityDescriptorW';
function ReadSecurity(Handle: THandle; Kind, Flags: DWORD; Owner, Group, Dacl,
  Sacl: PPointer; out Descriptor: Pointer): DWORD;
  stdcall; external 'advapi32.dll' name 'GetSecurityInfo';
function ReadControl(Descriptor: Pointer; out Control: Word; out Revision: DWORD): LongBool;
  stdcall; external 'advapi32.dll' name 'GetSecurityDescriptorControl';
function FetchAce(Acl: Pointer; Index: DWORD; out Ace: Pointer): LongBool;
  stdcall; external 'advapi32.dll' name 'GetAce';
function ValidSid(Sid: PSID): LongBool;
  stdcall; external 'advapi32.dll' name 'IsValidSid';
function SameSid(A, B: PSID): LongBool;
  stdcall; external 'advapi32.dll' name 'EqualSid';
function SecureRandom(Algorithm: THandle; Buffer: PByte; Size, Flags: ULONG): LongInt;
  stdcall; external 'bcrypt.dll' name 'BCryptGenRandom';

type
  PAclHeader = ^TAclHeader;
  TAclHeader = packed record
    Revision, Reserved: Byte;
    Length, Count, Reserved2: Word;
  end;
  PAceLayout = ^TAceLayout;
  TAceLayout = packed record
    Kind, Flags: Byte;
    Size: Word;
    Mask, SidStart: DWORD;
  end;

function CurrentSid(out Storage: TBytes): PSID;
var
  Token: THandle;
  Size: DWORD;
begin
  Token := 0;
  Size := 0;
  if not OpenProcessToken(GetCurrentProcess, TOKEN_QUERY, Token) then RaiseLastOSError;
  try
    GetTokenInformation(Token, TokenUser, nil, 0, Size);
    if (Size < SizeOf(Pointer)) or (Size > 65536) then
      raise EPdf.Create('Could not determine the Windows user SID');
    SetLength(Storage, Size);
    if not GetTokenInformation(Token, TokenUser, Pointer(Storage), Size, Size) then RaiseLastOSError;
    Result := PSID(PPointer(Pointer(Storage))^);
    if not ValidSid(Result) then raise EPdf.Create('Invalid Windows user SID');
  finally
    CloseHandle(Token);
  end;
end;

procedure VerifyOwnerOnly(FileHandle: THandle);
var
  Info: TByHandleFileInformation;
  TokenBytes: TBytes;
  UserSid, SystemSid, Owner, Subject: PSID;
  Descriptor, Dacl, Ace: Pointer;
  Code, Revision: DWORD;
  Control: Word;
  HasOwner: Boolean;
  I: Integer;
begin
  if not GetFileInformationByHandle(FileHandle, Info) then RaiseLastOSError;
  if (GetFileType(FileHandle) <> FILE_TYPE_DISK) or (Info.nNumberOfLinks <> 1) or
    ((Info.dwFileAttributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT)) <> 0) then
    raise EPdf.Create('The control token must be a regular, single-link file');
  UserSid := CurrentSid(TokenBytes);
  SystemSid := nil;
  Descriptor := nil;
  try
    if not ParseSidW('S-1-5-18', SystemSid) then RaiseLastOSError;
    Code := ReadSecurity(FileHandle, 1, OWNER_SECURITY_INFORMATION or DACL_SECURITY_INFORMATION,
      @Owner, nil, @Dacl, nil, Descriptor);
    if Code <> ERROR_SUCCESS then RaiseLastOSError(Code);
    if (Owner = nil) or (Dacl = nil) or not SameSid(Owner, UserSid) or
      not ReadControl(Descriptor, Control, Revision) or ((Control and SecureDacl) = 0) then
      raise EPdf.Create('The control token requires a protected access list and the current user as owner');
    HasOwner := False;
    if PAclHeader(Dacl)^.Count > 2 then raise EPdf.Create('The control token access list is too broad');
    for I := 0 to Integer(PAclHeader(Dacl)^.Count) - 1 do
    begin
      if not FetchAce(Dacl, I, Ace) then RaiseLastOSError;
      if (PAceLayout(Ace)^.Kind <> 0) or (PAceLayout(Ace)^.Flags <> 0) or
        (PAceLayout(Ace)^.Size < SizeOf(TAceLayout)) then
        raise EPdf.Create('The control token has an unexpected access entry');
      Subject := PSID(@PAceLayout(Ace)^.SidStart);
      if not ValidSid(Subject) or (not SameSid(Subject, UserSid) and not SameSid(Subject, SystemSid)) then
        raise EPdf.Create('The control token grants access to another account');
      if SameSid(Subject, UserSid) then HasOwner := True;
    end;
    if not HasOwner then raise EPdf.Create('The control token has no owner access entry');
  finally
    if Descriptor <> nil then LocalFree(HLOCAL(Descriptor));
    if SystemSid <> nil then LocalFree(HLOCAL(SystemSid));
  end;
end;

function ReadOwnerToken(const FileName: string): string;
var
  F: THandle;
  N: DWORD;
  Buf: array[0..128] of Char;
  C: Char;
begin
  F := CreateFileW(PWideChar(UTF8Decode(AbsolutePath(FileName))),
    GENERIC_READ or ReadControlAccess, FILE_SHARE_READ, nil, OPEN_EXISTING, OpenReparsePoint, 0);
  if F = INVALID_HANDLE_VALUE then RaiseLastOSError;
  try
    VerifyOwnerOnly(F);
    N := 0;
    if not ReadFile(F, Buf[0], SizeOf(Buf), N, nil) then RaiseLastOSError;
    if (N < 64) or (N >= SizeOf(Buf)) then raise EPdf.Create('Invalid control token length');
    SetString(Result, PChar(@Buf[0]), N);
    Result := Trim(Result);
    if Length(Result) <> 64 then raise EPdf.Create('Invalid control token length');
    for C in Result do
      if not (C in ['0'..'9', 'a'..'f']) then raise EPdf.Create('Invalid control token');
  finally
    CloseHandle(F);
  end;
end;

function CreateOwnerToken(const Path: string): string;
var
  Bytes: array[0..31] of Byte;
  TokenBytes: TBytes;
  Sid: PSID;
  SidString: PWideChar;
  Sddl: UnicodeString;
  Descriptor: Pointer;
  Attr: TSecurityAttributes;
  F: THandle;
  N: DWORD;
  I: Integer;
  Key: string;
  Completed, Created: Boolean;
begin
  if SecureRandom(0, @Bytes[0], SizeOf(Bytes), 2) <> 0 then
    raise EPdf.Create('Windows could not generate a control token');
  Key := '';
  for I := 0 to High(Bytes) do Key := Key + LowerCase(IntToHex(Bytes[I], 2));
  Sid := CurrentSid(TokenBytes);
  if not ConvertSidW(Sid, SidString) then RaiseLastOSError;
  Descriptor := nil;
  Created := False;
  Completed := False;
  try
    Sddl := 'O:' + UnicodeString(SidString) + 'D:P(A;;FA;;;' +
      UnicodeString(SidString) + ')(A;;FA;;;SY)';
    if not ParseSecurityW(PWideChar(Sddl), 1, Descriptor, nil) then RaiseLastOSError;
    FillChar(Attr, SizeOf(Attr), 0);
    Attr.nLength := SizeOf(Attr);
    Attr.lpSecurityDescriptor := Descriptor;
    F := CreateFileW(PWideChar(UTF8Decode(Path)), GENERIC_WRITE or ReadControlAccess, 0, @Attr,
      CREATE_NEW, FILE_ATTRIBUTE_NORMAL or OpenReparsePoint, 0);
    if F = INVALID_HANDLE_VALUE then RaiseLastOSError;
    Created := True;
    try
      VerifyOwnerOnly(F);
      N := 0;
      if not WriteFile(F, Key[1], Length(Key), N, nil) or (N <> DWORD(Length(Key))) or
        not FlushFileBuffers(F) then RaiseLastOSError;
      Completed := True;
    finally
      CloseHandle(F);
    end;
    Result := Key;
  finally
    if Created and not Completed then DeleteFileW(PWideChar(UTF8Decode(Path)));
    if Descriptor <> nil then LocalFree(HLOCAL(Descriptor));
    LocalFree(HLOCAL(SidString));
  end;
end;

function SocketAddress(Port: Word): TSockAddrIn;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.sin_family := AF_INET;
  Result.sin_port := htons(Port);
  Result.sin_addr.s_addr := htonl($7F000001);
end;

procedure SocketFailure(const Action: string);
begin
  raise EPdf.CreateFmt('%s failed (Winsock %d)', [Action, WSAGetLastError()]);
end;

constructor TControlServer.Create(Port: Word; const TokenPath: string; Handler: TControlHandler);
var
  WSA: TWSAData;
  Address: TSockAddrIn;
  NonBlocking: LongWord;
  Exclusive: LongInt;
begin
  inherited Create;
  FListener := INVALID_SOCKET;
  if Port = 0 then raise EPdf.Create('A loopback control port is required');
  if TokenPath = '' then raise EPdf.Create('--control-token-file is required with --control');
  FHandler := Handler;
  if WSAStartup($0202, WSA) <> 0 then SocketFailure('Starting Winsock');
  FStarted := True;
  FListener := WinSock2.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if FListener = INVALID_SOCKET then SocketFailure('Creating control listener');
  Exclusive := 1;
  if setsockopt(FListener, SOL_SOCKET, -5, PChar(@Exclusive), SizeOf(Exclusive)) <> 0 then
    SocketFailure('Reserving the loopback port');
  Address := SocketAddress(Port);
  if WinSock2.bind(FListener, PSockAddr(@Address)^, SizeOf(Address)) <> 0 then SocketFailure('Binding loopback');
  if listen(FListener, MaxClients) <> 0 then SocketFailure('Listening on loopback');
  NonBlocking := 1;
  if ioctlsocket(FListener, LongInt(FIONBIO), NonBlocking) <> 0 then SocketFailure('Configuring the control listener');
  FTokenPath := AbsolutePath(TokenPath);
  FToken := CreateOwnerToken(FTokenPath);
end;

destructor TControlServer.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(FClients) do closesocket(FClients[I].Socket);
  if FListener <> INVALID_SOCKET then closesocket(FListener);
  if FStarted then WSACleanup;
  if FToken <> '' then
    try
      if ReadOwnerToken(FTokenPath) = FToken then DeleteFileW(PWideChar(UTF8Decode(FTokenPath)));
    except
      on E: Exception do ;
    end;
  inherited Destroy;
end;

procedure TControlServer.Accept;
var
  Client: TSocket;
  I: Integer;
  NonBlocking: LongWord;
begin
  while Length(FClients) < MaxClients do
  begin
    Client := WinSock2.accept(FListener, nil, nil);
    if Client = INVALID_SOCKET then Exit;
    NonBlocking := 1;
    if ((FWindow <> 0) and
        (WSAAsyncSelect(Client, FWindow, ControlReadyMessage, FD_READ or FD_WRITE or FD_CLOSE) <> 0)) or
      ((FWindow = 0) and (ioctlsocket(Client, LongInt(FIONBIO), NonBlocking) <> 0)) then
    begin
      closesocket(Client);
      Exit;
    end;
    I := Length(FClients);
    SetLength(FClients, I + 1);
    FClients[I].Socket := Client;
    FClients[I].Started := GetTickCount64;
  end;
end;

procedure TControlServer.NotifyWindow(Window: HWND);
var
  Target: HWND;
  ListenFor, ReadWrite: LongInt;
  Client: TControlClient;
begin
  if Window = FWindow then Exit;
  Target := Window;
  ListenFor := FD_ACCEPT;
  ReadWrite := FD_READ or FD_WRITE or FD_CLOSE;
  if Target = 0 then
  begin
    Target := FWindow;
    ListenFor := 0;
    ReadWrite := 0;
  end;
  if WSAAsyncSelect(FListener, Target, ControlReadyMessage, ListenFor) <> 0 then
    SocketFailure('Updating control listener notifications');
  FWindow := Window;
  for Client in FClients do
    if WSAAsyncSelect(Client.Socket, Target, ControlReadyMessage, ReadWrite) <> 0 then
      SocketFailure('Updating control client notifications');
end;

procedure TControlServer.CloseClient(Index: Integer);
var
  I: Integer;
begin
  closesocket(FClients[Index].Socket);
  for I := Index + 1 to High(FClients) do FClients[I - 1] := FClients[I];
  SetLength(FClients, Length(FClients) - 1);
end;

function TokensMatch(const Expected, Supplied: string): Boolean;
var
  I, Difference: Integer;
begin
  if Length(Expected) <> Length(Supplied) then Exit(False);
  Difference := 0;
  for I := 1 to Length(Expected) do Difference := Difference or (Ord(Expected[I]) xor Ord(Supplied[I]));
  Result := Difference = 0;
end;

function TControlServer.Reply(const Line: RawByteString): RawByteString;
var
  Input, Data: TJSONData;
  Request, Response, Params, Empty: TJSONObject;
  Method: string;
begin
  Response := TJSONObject.Create;
  Input := nil;
  Empty := nil;
  try
    try
      Input := ParseJson(Line);
      if Input.JSONType <> jtObject then raise EPdf.Create('A JSON control request is required');
      Request := TJSONObject(Input);
      if not TokensMatch(FToken, Request.Get('token', '')) then raise EPdf.Create('Unauthorized');
      if Request.Find('id') <> nil then Response.Add('id', Request.Find('id').Clone);
      Method := Request.Get('method', '');
      if Method = '' then raise EPdf.Create('A control method is required');
      Data := Request.Find('params');
      if Data = nil then
      begin
        Empty := TJSONObject.Create;
        Params := Empty;
      end
      else if Data.JSONType = jtObject then Params := TJSONObject(Data)
      else raise EPdf.Create('Control parameters must be an object');
      Response.Add('result', FHandler(Method, Params));
      Response.Add('ok', True);
    except
      on E: Exception do
      begin
        Response.Add('ok', False);
        Response.Add('error', E.Message);
      end;
    end;
    Result := Response.AsJSON + #10;
    if Length(Result) > MaxReply then Result := '{"ok":false,"error":"Control reply exceeds the size limit"}'#10;
  finally
    Empty.Free;
    Input.Free;
    Response.Free;
  end;
end;

procedure TControlServer.Poll;
var
  I, N, Eol: Integer;
  Buf: array[0..8191] of Char;
  S: RawByteString;
begin
  if FPolling then Exit;
  FPolling := True;
  try
    Accept;
    for I := High(FClients) downto 0 do
    begin
      if GetTickCount64 - FClients[I].Started > 8000 then
      begin
        CloseClient(I);
        Continue;
      end;
      if FClients[I].Output = '' then
      begin
        N := recv(FClients[I].Socket, Buf[0], SizeOf(Buf), 0);
        if N <= 0 then
        begin
          if (N = 0) or (WSAGetLastError <> WSAEWOULDBLOCK) then CloseClient(I);
          Continue;
        end;
        SetString(S, PChar(@Buf[0]), N);
        FClients[I].Input := FClients[I].Input + S;
        if Length(FClients[I].Input) > MaxRequest then
        begin
          CloseClient(I);
          Continue;
        end;
        Eol := Pos(#10, FClients[I].Input);
        if Eol = 0 then Continue;
        FClients[I].Output := Reply(Copy(FClients[I].Input, 1, Eol - 1));
        FClients[I].Input := '';
        FClients[I].Started := GetTickCount64;
      end;
      N := send(FClients[I].Socket, FClients[I].Output[FClients[I].Sent + 1],
        Length(FClients[I].Output) - FClients[I].Sent, 0);
      if N < 0 then
      begin
        if WSAGetLastError <> WSAEWOULDBLOCK then CloseClient(I);
        Continue;
      end;
      Inc(FClients[I].Sent, N);
      if (N = 0) or (FClients[I].Sent = Length(FClients[I].Output)) then CloseClient(I)
      else if FWindow <> 0 then PostMessage(FWindow, ControlReadyMessage, 0, 0);
    end;
  finally
    FPolling := False;
  end;
end;

function CallControl(Port: Word; const TokenPath, Method: string; Params: TJSONObject): TJSONData;
var
  WSA: TWSAData;
  Address: TSockAddrIn;
  Socket: TSocket;
  Timeout: DWORD;
  Request, Response: TJSONObject;
  Value: TJSONData;
  Line, Data, Chunk: RawByteString;
  N, Offset, BreakAt: Integer;
  Buf: array[0..8191] of Char;
begin
  Request := TJSONObject.Create(['method', Method]);
  try
    Request.Add('token', ReadOwnerToken(TokenPath));
    if Params <> nil then Request.Add('params', Params.Clone);
    Line := Request.AsJSON + #10;
  finally
    Request.Free;
  end;
  if Length(Line) > MaxRequest then raise EPdf.Create('Control request exceeds the size limit');
  if WSAStartup($0202, WSA) <> 0 then SocketFailure('Starting Winsock');
  Socket := INVALID_SOCKET;
  try
    Socket := WinSock2.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if Socket = INVALID_SOCKET then SocketFailure('Creating control socket');
    Timeout := 8000;
    if setsockopt(Socket, SOL_SOCKET, SO_RCVTIMEO, PChar(@Timeout), SizeOf(Timeout)) <> 0 then
      SocketFailure('Setting control read timeout');
    if setsockopt(Socket, SOL_SOCKET, SO_SNDTIMEO, PChar(@Timeout), SizeOf(Timeout)) <> 0 then
      SocketFailure('Setting control write timeout');
    Address := SocketAddress(Port);
    if WinSock2.connect(Socket, PSockAddr(@Address)^, SizeOf(Address)) <> 0 then SocketFailure('Connecting to PdfCraft-Pas');
    Offset := 0;
    while Offset < Length(Line) do
    begin
      N := send(Socket, Line[Offset + 1], Length(Line) - Offset, 0);
      if N <= 0 then SocketFailure('Sending control request');
      Inc(Offset, N);
    end;
    Data := '';
    repeat
      N := recv(Socket, Buf[0], SizeOf(Buf), 0);
      if N < 0 then SocketFailure('Reading control response');
      if N = 0 then Break;
      SetString(Chunk, PChar(@Buf[0]), N);
      BreakAt := Pos(#10, Chunk);
      if BreakAt > 0 then SetLength(Chunk, BreakAt - 1);
      Data := Data + Chunk;
      if Length(Data) > MaxReply then raise EPdf.Create('Control response exceeds the size limit');
      if BreakAt > 0 then Break;
    until False;
  finally
    if Socket <> INVALID_SOCKET then closesocket(Socket);
    WSACleanup;
  end;
  Value := GetJSON(UTF8String(Data), True);
  try
    if Value.JSONType <> jtObject then raise EPdf.Create('Invalid desktop control reply');
    Response := TJSONObject(Value);
    if not Response.Get('ok', False) then raise EPdf.Create(Response.Get('error', 'Desktop control failed'));
    Result := Response.Find('result');
    if Result = nil then raise EPdf.Create('The desktop control reply had no result');
    Result := Result.Clone;
  finally
    Value.Free;
  end;
end;

end.
