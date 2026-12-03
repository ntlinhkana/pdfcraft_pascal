unit pcofficeimport;

{$mode objfpc}{$H+}{$codepage utf8}{$packrecords c}

interface

uses SysUtils, pcrenderpipe;

function IsOfficeFile(const Name: string): Boolean;
function OfficeToPdf(const Name: string; const Data: TBytes; Cancelled: TRenderCancelled): TBytes;

implementation

uses Windows, Classes, Process, Math, pcbase, pcsession;

const
  JobKillOnClose = $2000;
  JobLimitActiveProcess = $0008;
  JobLimitProcessMemory = $0100;
  JobExtendedLimitInformation = 9;
  ConvertTimeout = 120000;
  MaxOfficeBytes = 150 * 1024 * 1024;
  ProfileSettings =
    '<?xml version="1.0" encoding="UTF-8"?>'#10 +
    '<oor:items xmlns:oor="http://openoffice.org/2001/registry">' +
    '<item oor:path="/org.openoffice.Office.Common/Security/Scripting">' +
    '<prop oor:name="MacroSecurityLevel" oor:op="fuse"><value>3</value></prop>' +
    '<prop oor:name="DisableMacrosExecution" oor:op="fuse"><value>true</value></prop>' +
    '<prop oor:name="BlockUntrustedRefererLinks" oor:op="fuse"><value>true</value></prop></item>' +
    '<item oor:path="/org.openoffice.Office.Writer/Content/Update">' +
    '<prop oor:name="Link" oor:op="fuse"><value>2</value></prop></item>' +
    '<item oor:path="/org.openoffice.Office.Calc/Content/Update">' +
    '<prop oor:name="Link" oor:op="fuse"><value>1</value></prop></item>' +
    '<item oor:path="/org.openoffice.Office.Common/Misc">' +
    '<prop oor:name="FirstRun" oor:op="fuse"><value>false</value></prop></item>' +
    '</oor:items>'#10;

type
  TJobBasic = record
    ProcessTime, JobTime: Int64;
    Flags: DWORD;
    MinWorkingSet, MaxWorkingSet: SizeUInt;
    ActiveProcesses: DWORD;
    Affinity: PtrUInt;
    PriorityClass, SchedulingClass: DWORD;
  end;
  TJobLimits = record
    Basic: TJobBasic;
    Counters: array[0..5] of QWord;
    ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory: SizeUInt;
  end;

function CreateJob(Attributes: Pointer; Name: PWideChar): THandle; stdcall;
  external 'kernel32.dll' name 'CreateJobObjectW';
function SetJob(Job: THandle; InfoKind: DWORD; Buffer: Pointer; Size: DWORD): LongBool; stdcall;
  external 'kernel32.dll' name 'SetInformationJobObject';
function AttachJob(Job, ProcessHandle: THandle): LongBool; stdcall;
  external 'kernel32.dll' name 'AssignProcessToJobObject';

function OfficeFilter(const Name: string): string;
begin
  case LowerCase(ExtractFileExt(Name)) of
    '.doc', '.docx', '.docm', '.dot', '.dotx', '.dotm', '.odt', '.ott', '.rtf', '.fodt':
      Result := 'writer_pdf_Export';
    '.xls', '.xlsx', '.xlsm', '.xlt', '.xltx', '.xltm', '.ods', '.ots', '.fods':
      Result := 'calc_pdf_Export';
    '.ppt', '.pptx', '.pptm', '.pot', '.potx', '.potm', '.pps', '.ppsx', '.ppsm', '.odp', '.otp', '.fodp':
      Result := 'impress_pdf_Export';
    else Result := '';
  end;
end;

function IsOfficeFile(const Name: string): Boolean;
begin
  Result := OfficeFilter(Name) <> '';
end;

function ConverterPath: string;
var
  Explicit, ProgramFiles, FileName, Location: string;
begin
  Explicit := Trim(SysUtils.GetEnvironmentVariable('PDFCRAFT_SOFFICE'));
  if Explicit <> '' then
  begin
    if (Length(Explicit) < 4) or (Explicit[2] <> ':') or not (Explicit[3] in ['\', '/']) or
      not (SameText(ExtractFileName(Explicit), 'soffice.com') or SameText(ExtractFileName(Explicit), 'soffice.exe')) or
      not FileExists(Explicit) then raise EPdf.Create('PDFCRAFT_SOFFICE must name an installed soffice.com or soffice.exe by absolute path');
    Exit(AbsolutePath(Explicit));
  end;
  for ProgramFiles in TStringArray.Create(SysUtils.GetEnvironmentVariable('ProgramW6432'), SysUtils.GetEnvironmentVariable('ProgramFiles'),
    SysUtils.GetEnvironmentVariable('ProgramFiles(x86)')) do
  begin
    if ProgramFiles = '' then Continue;
    Location := IncludeTrailingPathDelimiter(ProgramFiles) + 'LibreOffice\program\';
    for FileName in TStringArray.Create('soffice.com', 'soffice.exe') do
      if FileExists(Location + FileName) then Exit(Location + FileName);
  end;
  raise EPdf.Create('LibreOffice is required to open Office files. Install it or set PDFCRAFT_SOFFICE to soffice.com.');
end;

function LocalFileUri(const Path: UTF8String): string;
var
  C: AnsiChar;
begin
  Result := 'file:///';
  for C in Path do
    case C of
      '\': Result := Result + '/';
      '/', ':', 'A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.': Result := Result + C;
      else Result := Result + '%' + IntToHex(Ord(C), 2);
    end;
end;

procedure RemoveConversionFiles(const Folder: string);
var
  Search: TSearchRec;
  Path: string;
  Wide: UnicodeString;
  Attributes: DWORD;
begin
  Wide := UTF8Decode(Folder);
  Attributes := GetFileAttributesW(PWideChar(Wide));
  if Attributes = INVALID_FILE_ATTRIBUTES then Exit;
  if (Attributes and FILE_ATTRIBUTE_REPARSE_POINT) <> 0 then
  begin
    RemoveDirectoryW(PWideChar(Wide));
    Exit;
  end;
  if FindFirst(IncludeTrailingPathDelimiter(Folder) + '*', faAnyFile, Search) = 0 then
  try
    repeat
      if (Search.Name = '.') or (Search.Name = '..') then Continue;
      Path := IncludeTrailingPathDelimiter(Folder) + Search.Name;
      Wide := UTF8Decode(Path);
      Attributes := GetFileAttributesW(PWideChar(Wide));
      if Attributes = INVALID_FILE_ATTRIBUTES then Continue;
      if (Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
      begin
        if (Attributes and FILE_ATTRIBUTE_REPARSE_POINT) <> 0 then RemoveDirectoryW(PWideChar(Wide))
        else RemoveConversionFiles(Path);
      end
      else DeleteFileW(PWideChar(Wide));
    until FindNext(Search) <> 0;
  finally
    SysUtils.FindClose(Search);
  end;
  RemoveDirectoryW(PWideChar(UTF8Decode(Folder)));
end;

function OfficeToPdf(const Name: string; const Data: TBytes; Cancelled: TRenderCancelled): TBytes;
var
  Temp: array[0..32767] of WideChar;
  Root, Folder, Input, Output, Profile, Filter, Converter, Parameter: string;
  P: TProcess;
  Job: THandle;
  Limits: TJobLimits;
  Deadline: QWord;
  Count: DWORD;
  PipeOutput: array[0..4095] of Byte;
  Header: RawByteString;
begin
  if (Length(Data) = 0) or (Length(Data) > MaxOfficeBytes) then
    raise EPdf.Create('The Office document is empty or exceeds 150 MiB');
  Filter := OfficeFilter(Name);
  if Filter = '' then raise EPdf.Create('This Office file format cannot be converted');
  Header := BytesString(Copy(Data, 0, 512));
  if (Copy(Header, 1, 4) <> 'PK'#3#4) and (Copy(Header, 1, 8) <> #$D0#$CF#$11#$E0#$A1#$B1#$1A#$E1) and
    (Copy(Header, 1, 5) <> '{\rtf') and
    ((Copy(LowerCase(ExtractFileExt(Name)), 1, 4) <> '.fod') or (Pos('<', Header) = 0)) then
    raise EPdf.Create('The file does not have a recognised Office document header');
  Converter := ConverterPath;
  Count := GetTempPathW(Length(Temp), @Temp[0]);
  if (Count = 0) or (Count >= Length(Temp)) then raise EPdf.Create('Windows has no usable temporary folder');
  Root := IncludeTrailingPathDelimiter(AbsolutePath(UTF8Encode(UnicodeString(PWideChar(@Temp[0])))));
  Folder := Root + 'pdfcraft-convert-' + NewId;
  if not CreateDirectoryW(PWideChar(UTF8Decode(Folder)), nil) then RaiseLastOSError;
  P := nil;
  Job := 0;
  try
    Profile := Folder + '\profile';
    if not ForceDirectories(Profile + '\user') then raise EPdf.Create('Could not initialise the conversion profile');
    WriteAtomic(Profile + '\user\registrymodifications.xcu', StringBytes(ProfileSettings), False);
    Input := Folder + '\source' + LowerCase(ExtractFileExt(Name));
    Output := Folder + '\source.pdf';
    WriteAtomic(Input, Data, False);
    Job := CreateJob(nil, nil);
    if Job = 0 then RaiseLastOSError;
    Limits := Default(TJobLimits);
    Limits.Basic.Flags := JobKillOnClose or JobLimitActiveProcess or JobLimitProcessMemory;
    Limits.Basic.ActiveProcesses := 5;
    Limits.ProcessMemory := SizeUInt(2048) * 1024 * 1024;
    if not SetJob(Job, JobExtendedLimitInformation, @Limits, SizeOf(Limits)) then RaiseLastOSError;
    P := TProcess.Create(nil);
    P.Executable := Converter;
    P.CurrentDirectory := Folder;
    P.Options := [poNoConsole, poUsePipes, poStderrToOutPut, poRunSuspended];
    for Parameter in TStringArray.Create('-env:UserInstallation=' + LocalFileUri(Profile), '--headless',
      '--invisible', '--nologo', '--nodefault', '--norestore', '--nofirststartwizard',
      '--convert-to', 'pdf:' + Filter, '--outdir', Folder, Input) do P.Parameters.Add(Parameter);
    P.Execute;
    if not AttachJob(Job, P.ProcessHandle) then
    begin
      P.Terminate(1);
      RaiseLastOSError;
    end;
    P.Resume;
    Deadline := GetTickCount64 + ConvertTimeout;
    while P.Running do
    begin
      if Assigned(Cancelled) and Cancelled() then raise EPdf.Create('Office conversion was cancelled');
      if GetTickCount64 >= Deadline then raise EPdf.Create('LibreOffice did not finish converting this file within two minutes');
      Count := Math.Min(SizeOf(PipeOutput), P.Output.NumBytesAvailable);
      if Count > 0 then P.Output.Read(PipeOutput[0], Count)
      else P.WaitOnExit(30);
    end;
    if (P.ExitStatus <> 0) or not FileExists(Output) then
      raise EPdf.Create('LibreOffice could not convert this Office document. Check that it opens and is free of password prompts.');
    Result := ReadBytes(Output, MaxPdfBytes, True);
    VerifyPdf(Result, '');
  finally
    if Job <> 0 then CloseHandle(Job);
    if P <> nil then
    begin
      if P.Running then P.WaitOnExit(750);
      P.Free;
    end;
    RemoveConversionFiles(Folder);
  end;
end;

end.
