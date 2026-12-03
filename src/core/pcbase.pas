unit pcbase;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, Windows;

const
  MaxPdfBytes = 512 * 1024 * 1024;
  MaxPages = 100000;
  MaxProtocolBytes = 4 * 1024 * 1024;
  OpenReparsePoint = $00200000;
  MoveWriteThrough = $00000008;

type
  EPdf = class(Exception);
  EPdfPassword = class(EPdf);
  EPdfPermission = class(EPdf);
  EPdfSaveConflict = class(EPdf);
  EPdfRenderCancelled = class(EPdf);
  TAtomicFileCheck = procedure(const Path: string) of object;
  TIntArray = array of Integer;
  TStringArray = array of string;
  TPdfRect = record
    Left, Bottom, Right, Top: Double;
  end;
  TPdfRects = array of TPdfRect;
  TPixels = record
    Width, Height: Integer;
    BGRA: TBytes;
  end;

  TPathLease = class
  private
    FHandles: array of THandle;
    procedure PinDirectory(const Name: string);
  public
    Path: string;
    constructor Create(const Root, Name: string; ForWrite, Directory: Boolean);
    destructor Destroy; override;
  end;

procedure InitPlatform;
procedure InitWorker;
function MonotonicMicroseconds: QWord;
function Arguments: TStringArray;
function AppFolder: string;
function AppDataFolder: string;
function AbsolutePath(const Name: string): string;
function SamePath(const A, B: string): Boolean;
procedure SplitOpenPath(const Source: string; out Path, Fragment: string);
function DecodeOpenFragment(const Value: string): string;
function RenameTarget(const Original, NewName: string): string;
function OpenRegularFileRead(const Name: string; Limit: Int64; Restricted: Boolean;
  out Size: DWORD): THandle;
function ReadBytes(const Name: string; Limit: Int64 = MaxPdfBytes;
  Restricted: Boolean = False): TBytes;
procedure WriteAtomic(const Name: string; const Data: TBytes; Overwrite: Boolean = True;
  Check: TAtomicFileCheck = nil);
function BytesEqual(const A, B: TBytes): Boolean;
function BytesString(const Data: TBytes): RawByteString;
function StringBytes(const Data: RawByteString): TBytes;
function SecureLibrary(const Name: string): HMODULE;
function NewId: string;
function ParsePages(const Spec: string; Count: Integer): TIntArray;
function AllPages(Count: Integer): TIntArray;
function RequireInt(const Value, LabelText: string; MinValue, MaxValue: Integer): Integer;
function SecretPrep(const Value: UTF8String): UTF8String;
function PdfNumber(Value: Double): string;
procedure PixelsToPng(const Pixels: TPixels; Target: TStream; PreserveAlpha: Boolean = False);
procedure WriteStdout(const Value: RawByteString);
procedure WriteStderr(const Value: RawByteString);
function ReadProtocolLine(var Value: RawByteString): Boolean;

implementation

uses ShellApi, Math, FPImage, FPWritePNG;

type
  PWideArgs = ^TWideArgs;
  TWideArgs = array[0..32767] of PWideChar;

function GetArgsW(CommandLine: PWideChar; var Count: Integer): PWideArgs;
  stdcall; external 'shell32.dll' name 'CommandLineToArgvW';
function CompareOrdinal(A: PWideChar; ALen: Integer; B: PWideChar; BLen: Integer;
  IgnoreCase: LongInt): Integer; stdcall; external 'kernel32.dll' name 'CompareStringOrdinal';
type
  TOpenPrep = function(Profile: LongInt; Status: PLongInt): Pointer; cdecl;
  TClosePrep = procedure(Profile: Pointer); cdecl;
  TPrepare = function(Profile: Pointer; Source: PWideChar; SourceSize: LongInt;
    Dest: PWideChar; DestSize, Options: LongInt; ParseError: Pointer;
    Status: PLongInt): LongInt; cdecl;

var
  NumberFormat: TFormatSettings;
  InputBuffer: array[0..8191] of AnsiChar;
  InputPos, InputEnd: DWORD;
  PerformanceFrequency: Int64;

procedure InitPlatform;
begin
  InitWorker;
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  SetMultiByteFileSystemCodePage(CP_UTF8);
  NumberFormat := DefaultFormatSettings;
  NumberFormat.DecimalSeparator := '.';
end;

procedure InitWorker;
begin
  // The native libraries expect floating-point exceptions to be masked on every thread.
  SetExceptionMask([Low(TFPUException)..High(TFPUException)]);
end;

function MonotonicMicroseconds: QWord;
var
  Counter: Int64;
begin
  if (PerformanceFrequency > 0) and QueryPerformanceCounter(Counter) then
    Result := QWord(Counter div PerformanceFrequency) * 1000000 +
      QWord((Counter mod PerformanceFrequency) * 1000000 div PerformanceFrequency)
  else Result := GetTickCount64 * 1000;
end;

function Arguments: TStringArray;
var
  Count, I: Integer;
  Args: PWideArgs;
begin
  Result := nil;
  Args := GetArgsW(GetCommandLineW, Count);
  if Args = nil then RaiseLastOSError;
  try
    SetLength(Result, Count - 1);
    for I := 1 to Count - 1 do
      Result[I - 1] := UTF8Encode(UnicodeString(Args^[I]));
  finally
    LocalFree(HLOCAL(Args));
  end;
end;

function AppFolder: string;
var
  Buffer: UnicodeString;
  N: DWORD;
begin
  SetLength(Buffer, 32768);
  N := GetModuleFileNameW(0, PWideChar(Buffer), Length(Buffer));
  if (N = 0) or (N >= DWORD(Length(Buffer))) then RaiseLastOSError;
  SetLength(Buffer, N);
  Result := ExtractFilePath(UTF8Encode(Buffer));
end;

function AppDataFolder: string;
begin
  if FileExists(AppFolder + 'portable.txt') then
    Result := AppFolder + 'data'
  else
    Result := IncludeTrailingPathDelimiter(SysUtils.GetEnvironmentVariable('LOCALAPPDATA')) +
      'PdfCraft-Pas';
  if not ForceDirectories(Result) then
    raise EPdf.Create('Could not create the application data folder');
end;

function AbsolutePath(const Name: string): string;
begin
  if (Name = '') or (Pos(#0, Name) > 0) then raise EPdf.Create('A file path is required');
  Result := ExpandFileName(Name);
end;

function SamePath(const A, B: string): Boolean;
var
  WA, WB: UnicodeString;
begin
  WA := UTF8Decode(A);
  WB := UTF8Decode(B);
  Result := CompareOrdinal(PWideChar(WA), Length(WA), PWideChar(WB), Length(WB), 1) = 2;
end;

procedure SplitOpenPath(const Source: string; out Path, Fragment: string);
var
  Marker, FolderLength: Integer;
begin
  Path := Source;
  Fragment := '';
  FolderLength := Length(ExtractFilePath(Source));
  Marker := Pos('.pdf#', LowerCase(Copy(Source, FolderLength + 1, MaxInt)));
  if Marker = 0 then Exit;
  Inc(Marker, FolderLength);
  Path := Copy(Source, 1, Marker + 3);
  Fragment := Copy(Source, Marker + 5, 4097);
  if Length(Fragment) > 4096 then raise EPdf.Create('PDF open parameters are too long');
end;

function DecodeOpenFragment(const Value: string): string;
var
  I, Code: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(Value) do
  begin
    if (Value[I] = '%') and (I + 2 <= Length(Value)) and
      TryStrToInt('$' + Copy(Value, I + 1, 2), Code) and (Code > 0) then
    begin
      Result := Result + AnsiChar(Code);
      Inc(I, 3);
    end
    else
    begin
      Result := Result + Value[I];
      Inc(I);
    end;
  end;
end;

function RenameTarget(const Original, NewName: string): string;
const
  InvalidFilename = [#92, '/', ':', '*', '?', '"', '<', '>', '|'];
var
  Base, Name, Ext: string;
  C: Char;
  Dot: Integer;
begin
  if Original = '' then raise EPdf.Create('Save the PDF before renaming it');
  Name := NewName;
  if (Name = '') or (Name <> Trim(Name)) or (Name[Length(Name)] = '.') then
    raise EPdf.Create('Enter a file name without leading or trailing spaces or a trailing dot');
  for C in Name do
    if (C in InvalidFilename) or (Ord(C) < 32) or (Ord(C) = 127) then
      raise EPdf.Create('The file name contains a character Windows cannot use');
  Dot := Pos('.', Name);
  if Dot = 0 then Base := Name else Base := Copy(Name, 1, Dot - 1);
  Base := UpperCase(Trim(Base));
  case Base of
    'CON', 'NUL', 'PRN', 'AUX', 'CONIN$', 'CONOUT$': raise EPdf.Create('The file name is reserved by Windows');
  end;
  if (Copy(Base, 1, 3) = 'COM') or (Copy(Base, 1, 3) = 'LPT') then
    case Copy(Base, 4, MaxInt) of
      '1', '2', '3', '4', '5', '6', '7', '8', '9', '¹', '²', '³':
        raise EPdf.Create('The file name is reserved by Windows');
    end;
  Ext := ExtractFileExt(Original);
  if (Ext <> '') and not SameText(ExtractFileExt(Name), Ext) then Name := Name + Ext;
  if Length(Name) > 255 then raise EPdf.Create('The file name exceeds 255 UTF-8 bytes');
  Result := ExtractFilePath(Original) + Name;
  if Length(UTF8Decode(Result)) >= 32767 then raise EPdf.Create('The new file path is too long');
end;

function OpenRegularFileRead(const Name: string; Limit: Int64; Restricted: Boolean;
  out Size: DWORD): THandle;
var
  Info: TByHandleFileInformation;
  LengthOnDisk: Int64;
  Flags: DWORD;
begin
  Flags := FILE_FLAG_SEQUENTIAL_SCAN;
  if Restricted then Flags := Flags or OpenReparsePoint;
  Result := CreateFileW(PWideChar(UTF8Decode(Name)), GENERIC_READ, FILE_SHARE_READ,
    nil, OPEN_EXISTING, Flags, 0);
  if Result = INVALID_HANDLE_VALUE then RaiseLastOSError;
  try
    if not GetFileInformationByHandle(Result, Info) then RaiseLastOSError;
    if (GetFileType(Result) <> FILE_TYPE_DISK) or
      ((Info.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY) <> 0) or
      (Restricted and (((Info.dwFileAttributes and FILE_ATTRIBUTE_REPARSE_POINT) <> 0)
        or (Info.nNumberOfLinks <> 1))) then
      raise EPdf.Create('A regular file is required');
    LengthOnDisk := (Int64(Info.nFileSizeHigh) shl 32) or Info.nFileSizeLow;
    if (LengthOnDisk < 0) or (LengthOnDisk > Limit) or (LengthOnDisk > High(LongInt)) then
      raise EPdf.CreateFmt('File exceeds the %d MiB size limit', [Limit div (1024 * 1024)]);
    Size := DWORD(LengthOnDisk);
  except
    CloseHandle(Result);
    raise;
  end;
end;

function ReadBytes(const Name: string; Limit: Int64; Restricted: Boolean): TBytes;
var
  Handle: THandle;
  Size, Offset, Received: DWORD;
begin
  Result := nil;
  Handle := OpenRegularFileRead(Name, Limit, Restricted, Size);
  try
    SetLength(Result, Size);
    Offset := 0;
    while Offset < Size do
    begin
      Received := 0;
      if not ReadFile(Handle, Result[Offset], Size - Offset, Received, nil) then
        RaiseLastOSError;
      if Received = 0 then raise EPdf.Create('File ended while reading');
      Inc(Offset, Received);
    end;
  finally
    CloseHandle(Handle);
  end;
end;

procedure WriteAtomic(const Name: string; const Data: TBytes; Overwrite: Boolean; Check: TAtomicFileCheck);
var
  Temp, Dest: UnicodeString;
  Handle: THandle;
  Written, Offset, Flags: DWORD;
begin
  Dest := UTF8Decode(AbsolutePath(Name));
  Temp := UTF8Decode(IncludeTrailingPathDelimiter(ExtractFileDir(UTF8Encode(Dest))) +
    '.pdfcraft-' + NewId + '.tmp');
  Handle := CreateFileW(PWideChar(Temp), GENERIC_WRITE, 0, nil, CREATE_NEW,
    FILE_ATTRIBUTE_NORMAL, 0);
  if Handle = INVALID_HANDLE_VALUE then RaiseLastOSError;
  try
    try
      Offset := 0;
      while Offset < DWORD(Length(Data)) do
      begin
        Written := 0;
        if not WriteFile(Handle, Data[Offset], DWORD(Length(Data)) - Offset, Written, nil) then
          RaiseLastOSError;
        if Written = 0 then raise EPdf.Create('File write did not complete');
        Inc(Offset, Written);
      end;
      if not FlushFileBuffers(Handle) then RaiseLastOSError;
    finally
      CloseHandle(Handle);
    end;
    if Assigned(Check) then Check(UTF8Encode(Temp));
    Flags := MoveWriteThrough;
    if Overwrite then Flags := Flags or MOVEFILE_REPLACE_EXISTING;
    if not MoveFileExW(PWideChar(Temp), PWideChar(Dest), Flags) then RaiseLastOSError;
  finally
    DeleteFileW(PWideChar(Temp));
  end;
end;

function BytesEqual(const A, B: TBytes): Boolean;
begin
  Result := (Length(A) = Length(B)) and
    ((Length(A) = 0) or (Pointer(A) = Pointer(B)) or CompareMem(Pointer(A), Pointer(B), Length(A)));
end;

function BytesString(const Data: TBytes): RawByteString;
begin
  SetString(Result, PAnsiChar(Pointer(Data)), Length(Data));
end;

function StringBytes(const Data: RawByteString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(Data));
  if Length(Data) > 0 then Move(Data[1], Result[0], Length(Data));
end;

function SecureLibrary(const Name: string): HMODULE;
const
  SearchDllLoadDir = $00000100;
  SearchSystem32 = $00000800;
begin
  Result := LoadLibraryExW(PWideChar(UTF8Decode(AppFolder + Name)), 0,
    SearchDllLoadDir or SearchSystem32);
  if Result = 0 then
    raise EPdf.CreateFmt('Could not load %s from the application folder (%s)',
      [Name, SysErrorMessage(GetLastError)]);
end;

function NewId: string;
var
  Id: TGUID;
begin
  if CreateGUID(Id) <> 0 then raise EPdf.Create('Could not generate a file identifier');
  Result := Copy(GUIDToString(Id), 2, 36);
end;

function RequireInt(const Value, LabelText: string; MinValue, MaxValue: Integer): Integer;
begin
  if not TryStrToInt(Value, Result) or (Result < MinValue) or (Result > MaxValue) then
    raise EPdf.CreateFmt('%s must be an integer from %d to %d', [LabelText, MinValue, MaxValue]);
end;

function AllPages(Count: Integer): TIntArray;
var
  I: Integer;
begin
  Result := nil;
  if (Count < 0) or (Count > MaxPages) then raise EPdf.Create('Invalid page count');
  SetLength(Result, Count);
  for I := 0 to High(Result) do Result[I] := I + 1;
end;

function ParsePages(const Spec: string; Count: Integer): TIntArray;
var
  Seen: array of Boolean;
  Parts: TStringArray;
  Part: string;
  I, J, FirstPage, LastPage, Dash, N: Integer;
begin
  Result := nil;
  if (Count < 1) or (Count > MaxPages) then raise EPdf.Create('Document has no selectable pages');
  if SameText(Trim(Spec), 'all') then Exit(AllPages(Count));
  if (Spec = '') or (Length(Spec) > 2 * 1024 * 1024) then
    raise EPdf.Create('A page range such as 1,3,5-8 is required');
  Parts := Spec.Split([',']);
  SetLength(Seen, Count + 1);
  SetLength(Result, Count);
  N := 0;
  for I := 0 to High(Parts) do
  begin
    Part := Trim(Parts[I]);
    Dash := Pos('-', Part);
    if Dash = 0 then
    begin
      FirstPage := RequireInt(Part, 'Page', 1, Count);
      LastPage := FirstPage;
    end
    else
    begin
      FirstPage := RequireInt(Trim(Copy(Part, 1, Dash - 1)), 'First page', 1, Count);
      LastPage := RequireInt(Trim(Copy(Part, Dash + 1, MaxInt)), 'Last page', FirstPage, Count);
    end;
    for J := FirstPage to LastPage do
    begin
      if Seen[J] then raise EPdf.CreateFmt('Page %d appears more than once', [J]);
      Seen[J] := True;
      Result[N] := J;
      Inc(N);
    end;
  end;
  SetLength(Result, N);
end;

function SecretPrep(const Value: UTF8String): UTF8String;
var
  Source, Dest: UnicodeString;
  N, Status: LongInt;
  ICU: HMODULE;
  Profile: Pointer;
  OpenPrep: TOpenPrep;
  ClosePrep: TClosePrep;
  Prepare: TPrepare;
begin
  if Pos(#0, Value) > 0 then raise EPdf.Create('A PDF password cannot contain a NUL character');
  if Length(Value) > 4096 then raise EPdf.Create('PDF password is too long');
  if Value = '' then Exit('');
  Source := UTF8Decode(Value);
  ICU := LoadLibraryExW('icu.dll', 0, $00000800);
  if ICU = 0 then raise EPdf.Create('Unicode password preparation requires Windows ICU');
  try
    Pointer(OpenPrep) := GetProcAddress(ICU, 'usprep_openByType');
    Pointer(ClosePrep) := GetProcAddress(ICU, 'usprep_close');
    Pointer(Prepare) := GetProcAddress(ICU, 'usprep_prepare');
    if not Assigned(OpenPrep) or not Assigned(ClosePrep) or not Assigned(Prepare) then
      raise EPdf.Create('Unicode password preparation requires the Windows ICU StringPrep API');
    Status := 0;
    Profile := OpenPrep(10, @Status); // USPREP_RFC4013_SASLPREP
    if (Status > 0) or (Profile = nil) then raise EPdf.Create('Could not initialize SASLprep');
    try
      SetLength(Dest, Length(Source) * 20 + 1);
      Status := 0;
      N := Prepare(Profile, PWideChar(Source), Length(Source), PWideChar(Dest),
        Length(Dest), 0, nil, @Status);
      if (Status > 0) or (N < 0) or (N > Length(Dest)) then
        raise EPdfPassword.Create('The PDF password contains characters prohibited by SASLprep');
      SetLength(Dest, N);
      Result := UTF8Encode(Dest);
    finally
      ClosePrep(Profile);
    end;
  finally
    FreeLibrary(ICU);
  end;
end;

function PdfNumber(Value: Double): string;
begin
  if IsNan(Value) or IsInfinite(Value) then raise EPdf.Create('Invalid PDF coordinate');
  Result := FloatToStrF(Value, ffFixed, 18, 6, NumberFormat);
end;

procedure PixelsToPng(const Pixels: TPixels; Target: TStream; PreserveAlpha: Boolean);
var
  Image: TFPMemoryImage;
  Writer: TFPWriterPNG;
  Color: TFPColor;
  X, Y, P: Integer;
begin
  Image := TFPMemoryImage.Create(Pixels.Width, Pixels.Height);
  Writer := nil;
  try
    Writer := TFPWriterPNG.Create;
    Writer.UseAlpha := PreserveAlpha;
    Color.Alpha := $FFFF;
    P := 0;
    for Y := 0 to Pixels.Height - 1 do
      for X := 0 to Pixels.Width - 1 do
      begin
        Color.Blue := Pixels.BGRA[P] * 257;
        Color.Green := Pixels.BGRA[P + 1] * 257;
        Color.Red := Pixels.BGRA[P + 2] * 257;
        if PreserveAlpha then Color.Alpha := Pixels.BGRA[P + 3] * 257;
        Image.Colors[X, Y] := Color;
        Inc(P, 4);
      end;
    Image.SaveToStream(Target, Writer);
  finally
    Writer.Free;
    Image.Free;
  end;
end;

procedure WriteHandle(Handle: THandle; const Value: RawByteString);
var
  Offset, N: DWORD;
begin
  Offset := 0;
  while Offset < DWORD(Length(Value)) do
  begin
    N := 0;
    if not WriteFile(Handle, Value[Offset + 1], DWORD(Length(Value)) - Offset, N, nil) then
      RaiseLastOSError;
    if N = 0 then raise EPdf.Create('Output stream closed');
    Inc(Offset, N);
  end;
end;

procedure WriteStdout(const Value: RawByteString);
begin
  WriteHandle(GetStdHandle(STD_OUTPUT_HANDLE), Value);
end;

procedure WriteStderr(const Value: RawByteString);
begin
  WriteHandle(GetStdHandle(STD_ERROR_HANDLE), Value);
end;

function ReadProtocolLine(var Value: RawByteString): Boolean;
var
  Start, Added, Size, Capacity: DWORD;
  Found: Boolean;
begin
  Value := '';
  Size := 0;
  Capacity := 0;
  repeat
    if InputPos = InputEnd then
    begin
      InputPos := 0;
      InputEnd := 0;
      if not ReadFile(GetStdHandle(STD_INPUT_HANDLE), InputBuffer, SizeOf(InputBuffer),
        InputEnd, nil) then
      begin
        if GetLastError <> ERROR_BROKEN_PIPE then RaiseLastOSError;
        Break;
      end;
      if InputEnd = 0 then Break;
    end;
    Start := InputPos;
    while (InputPos < InputEnd) and (InputBuffer[InputPos] <> #10) do Inc(InputPos);
    Added := InputPos - Start;
    if Size + Added > MaxProtocolBytes then
      raise EPdf.Create('Protocol message exceeds the 4 MiB limit');
    if Size + Added > Capacity then
    begin
      Capacity := DWORD(Max(Int64(Capacity) * 2, Int64(Size + Added)));
      SetLength(Value, Capacity);
    end;
    if Added > 0 then Move(InputBuffer[Start], Value[Size + 1], Added);
    Inc(Size, Added);
    Found := InputPos < InputEnd;
    if Found then
    begin
      Inc(InputPos);
      if (Size > 0) and (Value[Size] = #13) then Dec(Size);
      SetLength(Value, Size);
      Exit(True);
    end;
  until False;
  SetLength(Value, Size);
  Result := Size > 0;
end;

function LocalPath(const Name: string; AllowRelative: Boolean): string;
var
  Parts: TStringArray;
  Part, Stem: string;
  Drive: Boolean;
  I, J, First: Integer;
begin
  Result := StringReplace(Name, '/', '\', [rfReplaceAll]);
  if (Result = '') or (Result[1] = '\') then raise EPdf.Create('Local paths are required');
  Drive := (Length(Result) >= 3) and (UpCase(Result[1]) in ['A'..'Z']) and
    (Result[2] = ':') and (Result[3] = '\');
  if not (Drive or AllowRelative) then raise EPdf.Create('An absolute local path is required');
  First := 1;
  if Drive then First := 4;
  Parts := Copy(Result, First, MaxInt).Split(['\']);
  for I := 0 to High(Parts) do
  begin
    Part := Parts[I];
    if (Part = '') or (Part = '.') or (Part = '..') then Continue;
    if Part[Length(Part)] in ['.', ' '] then raise EPdf.Create('Invalid path component');
    for J := 1 to Length(Part) do
      if Part[J] in [#0..#31, ':', '*', '?', '"', '<', '>', '|'] then
        raise EPdf.Create('Invalid path component');
    Stem := UpperCase(Trim(Copy(Part, 1, Pos('.', Part + '.') - 1)));
    if (Stem = 'CON') or (Stem = 'PRN') or (Stem = 'AUX') or (Stem = 'NUL') or
      (Stem = 'CONIN$') or (Stem = 'CONOUT$') or
      (Copy(Stem, 1, 3) = 'COM') and (Length(Stem) <= 5) or
      (Copy(Stem, 1, 3) = 'LPT') and (Length(Stem) <= 5) then
      raise EPdf.Create('Device paths are refused');
  end;
end;

constructor TPathLease.Create(const Root, Name: string; ForWrite, Directory: Boolean);
var
  RootPath, Candidate, Prefix, Parent: string;
  Attributes, ErrorCode: DWORD;
  I: Integer;
begin
  inherited Create;
  RootPath := ExcludeTrailingPathDelimiter(LocalPath(AbsolutePath(LocalPath(Root, True)), False));
  Prefix := IncludeTrailingPathDelimiter(RootPath);
  Candidate := LocalPath(Name, True);
  if (Length(Candidate) < 2) or (Candidate[2] <> ':') then Candidate := Prefix + Candidate;
  Path := AbsolutePath(Candidate);
  Path := ExcludeTrailingPathDelimiter(Path);
  if not SamePath(Path, RootPath) and not SamePath(Copy(Path, 1, Length(Prefix)), Prefix) then
    raise EPdf.Create('Automation path is outside the allowed directory');
  // Keep the configured spelling even on NTFS directories with case sensitivity enabled.
  if SamePath(Path, RootPath) then Path := RootPath
  else Path := Prefix + Copy(Path, Length(Prefix) + 1, MaxInt);
  if Directory then Parent := Path else Parent := ExtractFileDir(Path);
  if (Length(Parent) < 3) or (Parent[3] <> '\') then Parent := Parent + '\';
  PinDirectory(Copy(Parent, 1, 3));
  for I := 4 to Length(Parent) do
    if Parent[I] = '\' then PinDirectory(Copy(Parent, 1, I - 1));
  if Length(Parent) > 3 then PinDirectory(Parent);
  if Directory then Exit;
  Attributes := GetFileAttributesW(PWideChar(UTF8Decode(Path)));
  if Attributes = INVALID_FILE_ATTRIBUTES then
  begin
    ErrorCode := GetLastError;
    if not (ForWrite and (ErrorCode = ERROR_FILE_NOT_FOUND)) then RaiseLastOSError(ErrorCode);
  end
  else if (Attributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT)) <> 0 then
    raise EPdf.Create('Automation requires a regular file');
end;

procedure TPathLease.PinDirectory(const Name: string);
var
  Handle: THandle;
  Info: TByHandleFileInformation;
  N: Integer;
begin
  Handle := CreateFileW(PWideChar(UTF8Decode(Name)), FILE_READ_ATTRIBUTES,
    FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING,
    FILE_FLAG_BACKUP_SEMANTICS or OpenReparsePoint, 0);
  if Handle = INVALID_HANDLE_VALUE then RaiseLastOSError;
  try
    if not GetFileInformationByHandle(Handle, Info) then RaiseLastOSError;
    if (Info.dwFileAttributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))
      <> FILE_ATTRIBUTE_DIRECTORY then
      raise EPdf.Create('Automation directories cannot contain junctions or symbolic links');
    N := Length(FHandles);
    SetLength(FHandles, N + 1);
    FHandles[N] := Handle;
  except
    CloseHandle(Handle);
    raise;
  end;
end;

destructor TPathLease.Destroy;
var
  I: Integer;
begin
  for I := High(FHandles) downto 0 do CloseHandle(FHandles[I]);
  inherited Destroy;
end;

initialization
  QueryPerformanceFrequency(PerformanceFrequency);
  InitPlatform;
end.
