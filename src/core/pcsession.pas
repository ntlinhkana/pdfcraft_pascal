unit pcsession;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, pcbase, pcdocument, pcqpdf;

type
  EPdfSaveCancelled = class(EPdf);
  TValidationPoll = function: Boolean of object;
  TValidationWait = function(Poll: TValidationPoll): Boolean of object;

  TRevision = record
    Bytes: TBytes;
    Password: UTF8String;
    Step: string;
  end;
  TRevisionHistory = array of TRevision;

  TSaveTiming = record
    PrepareMs, VerifyMs, ConflictCheckMs, TemporaryFileMs, ValidationMs, TotalMs: Double;
  end;

  TPdfSession = class
  private
    FDocument: TPdfDocument;
    FHistory: TRevisionHistory;
    FSaved: TBytes;
    FSavedPassword: UTF8String;
    FPath, FTitle, FId, FSaveMethod: string;
    FSaveWarning: Boolean;
    FIndex, FVersion, FNumber, FOpenPage: Integer;
    FFileStamp: Int64;
    FSaveTiming: TSaveTiming;
    function GetDirty: Boolean;
    function UndoName: string;
    function RedoName: string;
    procedure OpenHistory(Index: Integer);
    procedure TrimHistory;
  public
    constructor Create(const Data: TBytes; const Password: UTF8String;
      const Path: string = ''; const Title: string = '');
    destructor Destroy; override;
    procedure Change(const Name: string; const Data: TBytes); overload;
    procedure Change(const Name: string; const Data: TBytes; const Password: UTF8String); overload;
    procedure Undo;
    procedure Redo;
    procedure Save(const Target: string = ''; Restricted: Boolean = False; Full: Boolean = False;
      const EditName: string = ''; const EditData: TBytes = nil; WaitForValidation: TValidationWait = nil);
    procedure RestoreBaseline(const Data: TBytes);
    procedure Unlock(const Password: UTF8String);
    procedure RenameTo(const Destination: string; Restricted: Boolean = False);
    procedure Reload(Discard: Boolean; const Password: UTF8String; Restricted: Boolean = False);
    function DiskChanged: Boolean;
    property Doc: TPdfDocument read FDocument;
    property Dirty: Boolean read GetDirty;
    property UndoStep: string read UndoName;
    property RedoStep: string read RedoName;
    property Path: string read FPath;
    property Title: string read FTitle;
    property Id: string read FId;
    property Version: Integer read FVersion;
    property Number: Integer read FNumber;
    property SaveMethod: string read FSaveMethod;
    property SaveWarning: Boolean read FSaveWarning;
    property SaveTiming: TSaveTiming read FSaveTiming;
    property SavedBytes: TBytes read FSaved;
    property SavedPassword: UTF8String read FSavedPassword;
    property OpenPage: Integer read FOpenPage;
  end;

  TPdfSessions = array of TPdfSession;

  TPdfWorkspace = class
  private
    FSessions: TList;
    FActive: TPdfSession;
    FLastNumber: Integer;
    function GetCount: Integer;
    function GetItem(Index: Integer): TPdfSession;
  public
    constructor Create;
    destructor Destroy; override;
    function Add(const Data: TBytes; const Password: UTF8String;
      const FileName: string = ''; const Caption: string = ''): TPdfSession;
    function Open(const FileName: string; const Password: UTF8String;
      Restricted: Boolean = False; const Fragment: string = ''): TPdfSession;
    procedure Close(Session: TPdfSession; Discard: Boolean);
    function Find(const Id: string): TPdfSession;
    function FindPath(const FileName: string): TPdfSession;
    property Count: Integer read GetCount;
    property Items[Index: Integer]: TPdfSession read GetItem; default;
    property Active: TPdfSession read FActive write FActive;
  end;

procedure VerifyPdf(const Data: TBytes; const Password: UTF8String; Strict: Boolean = True);

procedure RunValidationWorker(const Path: string);
const ValidationWorkerArgument = '--validate-pdf-worker';

function HasPdfPrefix(const Prefix, Data: TBytes): Boolean;

implementation

uses Math, Windows, Process;

type
  TPdfOutputCheck = class
  private
    FJob: TProcess;
    FOriginal: THandle;
    FDeadline: QWord;
    FDiagnostic: RawByteString;
    procedure ReleaseOriginal;
    function Poll: Boolean;
  public
    Password: UTF8String;
    HasWarnings: Boolean;
    ElapsedMs: Double;
    WaitForValidation: TValidationWait;
    destructor Destroy; override;
    procedure HoldOriginal(const Path: string; const Expected: TBytes; Restricted: Boolean);
    procedure Check(const Path: string);
  end;

var
  SaveCounterFrequency: Int64;

function SaveCounter: Int64;
begin
  QueryPerformanceCounter(Result);
end;

function SaveMilliseconds(Started: Int64): Double;
begin
  if SaveCounterFrequency > 0 then Result := (SaveCounter - Started) * 1000.0 / SaveCounterFrequency
  else Result := 0.0;
end;

procedure TPdfOutputCheck.ReleaseOriginal;
begin
  if FOriginal = 0 then Exit;
  CloseHandle(FOriginal);
  FOriginal := 0;
end;

destructor TPdfOutputCheck.Destroy;
begin
  ReleaseOriginal;
  inherited Destroy;
end;

procedure TPdfOutputCheck.HoldOriginal(const Path: string; const Expected: TBytes; Restricted: Boolean);
const
  ReadChunkSize = 1024 * 1024;
var
  Buffer: TBytes;
  Size, Offset, Received, Wanted: DWORD;

  procedure Changed;
  begin
    raise EPdfSaveConflict.Create('The PDF changed on disk. Choose a different name to keep your work.');
  end;

begin
  try
    FOriginal := OpenRegularFileRead(Path, MaxPdfBytes, Restricted, Size);
    if Size <> Length(Expected) then Changed;
    SetLength(Buffer, Min(DWORD(ReadChunkSize), Size));
    Offset := 0;
    while Offset < Size do
    begin
      Wanted := Min(DWORD(Length(Buffer)), Size - Offset);
      if not ReadFile(FOriginal, Buffer[0], Wanted, Received, nil) then RaiseLastOSError;
      if (Received = 0) or not CompareMem(@Buffer[0], @Expected[Offset], Received) then Changed;
      Inc(Offset, Received);
    end;
  except
    on E: EOSError do
      raise EPdfSaveConflict.Create('Could not read the original PDF before saving. ' + E.Message);
  end;
end;

function TPdfOutputCheck.Poll: Boolean;
const
  DiagnosticLimit = 512;
var
  PipeData: array[0..4095] of Byte;
  Count, Saved: Integer;
begin
  Result := not FJob.Running;
  if not Result and (GetTickCount64 >= FDeadline) then
    raise EPdf.Create('Checking the PDF before saving took too long. Try again.');
  Count := Min(SizeOf(PipeData), FJob.Output.NumBytesAvailable);
  if Count <= 0 then Exit;
  Count := FJob.Output.Read(PipeData[0], Count);
  Saved := Length(FDiagnostic);
  Count := Min(Count, DiagnosticLimit - Saved);
  if Count > 0 then
  begin
    SetLength(FDiagnostic, Saved + Count);
    Move(PipeData[0], FDiagnostic[Saved + 1], Count);
  end;
end;

procedure TPdfOutputCheck.Check(const Path: string);
const
  PasswordDigits: string = '0123456789abcdef';
  CheckTimeout = 30000;
  ShowProgressAfter = 125;
var
  Secret, Detail: RawByteString;
  I: Integer;
  ShowAfter: QWord;
  Started: Int64;
begin
  Started := SaveCounter;
  FDiagnostic := '';
  FJob := TProcess.Create(nil);
  try
    FJob.CurrentDirectory := AppFolder;
    FJob.Options := [poNoConsole, poUsePipes, poStderrToOutput];

    FJob.Executable := AppFolder + 'pdfcraft-pas-cli.exe';
    if not FileExists(FJob.Executable) then
      raise EPdf.Create('Put pdfcraft-pas-cli.exe beside PdfCraft-Pas so the PDF can be checked before saving.');
    FJob.Parameters.Add(ValidationWorkerArgument);
    FJob.Parameters.Add(Path);

    FJob.Execute;

    begin
      SetLength(Secret, Length(Password) * 2 + 1);
      for I := 1 to Length(Password) do
      begin
        Secret[I * 2 - 1] := PasswordDigits[(Ord(Password[I]) shr 4) + 1];
        Secret[I * 2] := PasswordDigits[(Ord(Password[I]) and 15) + 1];
      end;
      Secret[Length(Secret)] := #10;
      try
        FJob.Input.WriteBuffer(Pointer(Secret)^, Length(Secret));
      finally
        FillChar(Pointer(Secret)^, Length(Secret), 0);
      end;
    end;
    FJob.CloseInput;
    ShowAfter := GetTickCount64;
    FDeadline := ShowAfter + CheckTimeout;
    Inc(ShowAfter, ShowProgressAfter);
    while not Poll do
    begin
      if Assigned(WaitForValidation) and (GetTickCount64 >= ShowAfter) then
      begin
        if not WaitForValidation(@Poll) then
          raise EPdfSaveCancelled.Create('Save cancelled before replacing the file.');
        if not Poll then raise EPdf.Create('The validation process has not finished.');
        Break;
      end;
      FJob.WaitOnExit(20);
    end;
    case FJob.ExitStatus of
      0: HasWarnings := False;
      3: HasWarnings := True;
      else
      begin
        Detail := '';
        if Copy(FDiagnostic, 1, 7) = 'MuPDF: ' then
        begin
          I := Pos(#10, FDiagnostic);
          if I = 0 then I := Length(FDiagnostic) + 1;
          Detail := Trim(Copy(FDiagnostic, 8, I - 8));
          for I := 1 to Length(Detail) do
            if Detail[I] < #32 then Detail[I] := ' ';
          if Detail <> '' then Detail := ' ' + Detail;
        end;
        raise EPdf.Create('MuPDF could not validate the PDF content. The file was not saved.' + string(Detail));
      end;
    end;
  finally
    if FJob.Running then
    begin
      FJob.Terminate(1);
      FJob.WaitOnExit(1000);
    end;
    FreeAndNil(FJob);
    // Allow our own replacement only after validation has finished.
    ReleaseOriginal;
    ElapsedMs := SaveMilliseconds(Started);
  end;
end;

procedure RunValidationWorker(const Path: string);
var
  Line: RawByteString;
  Password: UTF8String;
  I, HighNibble, LowNibble: Integer;
  PDF: TQPdf;
begin
  if not ReadProtocolLine(Line) or Odd(Length(Line)) or (Length(Line) > 16384) then
    raise EPdf.Create('Invalid PDF validation request');
  SetLength(Password, Length(Line) div 2);
  try
    for I := 1 to Length(Password) do
    begin
      HighNibble := Pos(Line[I * 2 - 1], '0123456789abcdef');
      LowNibble := Pos(Line[I * 2], '0123456789abcdef');
      if (HighNibble = 0) or (LowNibble = 0) then raise EPdf.Create('Invalid PDF validation password');
      Password[I] := AnsiChar((HighNibble - 1) * 16 + LowNibble - 1);
    end;
    PDF := TQPdf.Create(ReadBytes(Path), Password);
    try
      if PDF.VerifyContent then
      begin
        WriteStderr('MuPDF accepted the complete JBIG2 image with a standalone file header.' + LineEnding);
        ExitCode := 3;
      end;
    finally
      PDF.Free;
    end;
  finally
    if Length(Line) > 0 then FillChar(Pointer(Line)^, Length(Line), 0);
    if Length(Password) > 0 then FillChar(Pointer(Password)^, Length(Password), 0);
  end;
end;

const
  HistoryLimit = 128;
  HistoryByteLimit = 384 * 1024 * 1024;
  WorkspaceLimit = 128;

function PathHash(Input: PByte; InputSize: DWORD; Output: PByte; OutputSize: DWORD): HResult;
  stdcall; external 'shlwapi.dll' name 'HashData';

function LockSave(const Path: string): THandle;
var
  Key: UnicodeString;
  Hash: array[0..15] of Byte;
  MutexName: string;
  I: Integer;
  Wait: DWORD;
begin
  Key := UnicodeUpperCase(UTF8Decode(Path));
  if PathHash(PByte(PWideChar(Key)), Length(Key) * 2, @Hash[0], SizeOf(Hash)) <> 0 then
    raise EPdf.Create('Could not identify the output path');
  MutexName := 'Local\PdfCraft-Pas-save-';
  for I := 0 to High(Hash) do MutexName := MutexName + IntToHex(Hash[I], 2);
  Result := CreateMutexW(nil, False, PWideChar(UTF8Decode(MutexName)));
  if Result = 0 then RaiseLastOSError;
  Wait := WaitForSingleObject(Result, 3000);
  if (Wait = WAIT_OBJECT_0) or (Wait = WAIT_ABANDONED) then Exit;
  CloseHandle(Result);
  raise EPdf.Create('The output file is busy');
end;

function FileStamp(const Path: string): Int64;
var
  Attr: TWin32FileAttributeData;
begin
  Result := 0;
  if (Path <> '') and GetFileAttributesExW(PWideChar(UTF8Decode(Path)), GetFileExInfoStandard, @Attr) then
    Result := (Int64(Attr.ftLastWriteTime.dwHighDateTime) shl 32) or Attr.ftLastWriteTime.dwLowDateTime;
end;

procedure VerifyPdf(const Data: TBytes; const Password: UTF8String; Strict: Boolean);
var
  Q: TQPdf;
begin
  Q := TQPdf.Create(Data, Password);
  try
    Q.Verify(Strict);
  finally
    Q.Free;
  end;
end;

function HasPdfPrefix(const Prefix, Data: TBytes): Boolean;
begin
  Result := (Length(Prefix) > 0) and (Length(Data) >= Length(Prefix)) and
    CompareMem(Pointer(Prefix), Pointer(Data), Length(Prefix));
end;

constructor TPdfSession.Create(const Data: TBytes; const Password: UTF8String;
  const Path: string; const Title: string);
begin
  inherited Create;
  FDocument := TPdfDocument.Create(Data, Password);
  FId := NewId;
  FTitle := Title;
  if Path <> '' then
  begin
    FPath := AbsolutePath(Path);
    FSaved := Data;
    FSavedPassword := FDocument.Password;
    FFileStamp := FileStamp(FPath);
    FTitle := ExtractFileName(FPath);
  end;
  if FTitle = '' then FTitle := 'Untitled.pdf';
  SetLength(FHistory, 1);
  FHistory[0].Bytes := Data;
  FHistory[0].Password := FDocument.Password;
end;

destructor TPdfSession.Destroy;
begin
  FDocument.Free;
  inherited Destroy;
end;

function TPdfSession.GetDirty: Boolean;
begin
  Result := not BytesEqual(FSaved, FHistory[FIndex].Bytes);
end;

function TPdfSession.UndoName: string;
begin
  Result := '';
  if FIndex > 0 then Result := FHistory[FIndex].Step;
end;

function TPdfSession.RedoName: string;
begin
  Result := '';
  if FIndex < High(FHistory) then Result := FHistory[FIndex + 1].Step;
end;

procedure TPdfSession.OpenHistory(Index: Integer);
var
  Candidate: TPdfDocument;
begin
  if (Index < 0) or (Index >= Length(FHistory)) then raise EPdf.Create('No such history step');
  Candidate := TPdfDocument.Create(FHistory[Index].Bytes, FHistory[Index].Password);
  FDocument.Free;
  FDocument := Candidate;
  FIndex := Index;
  Inc(FVersion);
end;

procedure TPdfSession.TrimHistory;
var
  I, First: Integer;
  Total: Int64;
begin
  Total := Length(FHistory[FIndex].Bytes);
  First := FIndex;
  while (First > 0) and (FIndex - First + 1 < HistoryLimit) do
  begin
    Inc(Total, Length(FHistory[First - 1].Bytes));
    if (Total > HistoryByteLimit) and (First < FIndex) then Break;
    Dec(First);
  end;
  if First = 0 then Exit;
  for I := First to FIndex do FHistory[I - First] := FHistory[I];
  Dec(FIndex, First);
  SetLength(FHistory, FIndex + 1);
  FHistory[0].Step := '';
end;

procedure TPdfSession.Change(const Name: string; const Data: TBytes);
begin
  Change(Name, Data, FDocument.Password);
end;

procedure TPdfSession.Change(const Name: string; const Data: TBytes; const Password: UTF8String);
var
  Candidate: TPdfDocument;
  NewIndex: Integer;
  Signature: TSignature;
begin
  if BytesEqual(FDocument.Bytes, Data) then Exit;
  for Signature in FDocument.Signatures do
  begin
    if Signature.Certification > 0 then
      raise EPdfPermission.Create('A certification signature restricts changes to this PDF');
    if not HasPdfPrefix(FDocument.Bytes, Data) then
      raise EPdfPermission.Create('This operation would invalidate the existing digital signature');
  end;
  Candidate := TPdfDocument.Create(Data, Password);
  try
    VerifyPdf(Data, Candidate.Password);
    NewIndex := FIndex + 1;
    SetLength(FHistory, NewIndex + 1);
    FHistory[NewIndex].Bytes := Data;
    FHistory[NewIndex].Password := Candidate.Password;
    FHistory[NewIndex].Step := Name;
    FDocument.Free;
    FDocument := Candidate;
    Candidate := nil;
    FIndex := NewIndex;
    Inc(FVersion);
    TrimHistory;
  finally
    Candidate.Free;
  end;
end;

procedure TPdfSession.Undo;
begin
  if FIndex < 1 then raise EPdf.Create('There is no edit to undo');
  OpenHistory(FIndex - 1);
end;

procedure TPdfSession.Redo;
begin
  if FIndex >= High(FHistory) then raise EPdf.Create('There is no edit to redo');
  OpenHistory(FIndex + 1);
end;

procedure TPdfSession.Save(const Target: string; Restricted: Boolean; Full: Boolean;
  const EditName: string; const EditData: TBytes; WaitForValidation: TValidationWait);
var
  Destination, Caption: string;
  InPlace, Signed, NeedsEdit: Boolean;
  Bytes, Rebased: TBytes;
  Q: TQPdf;
  Method: string;
  SaveLock: THandle;
  Working, Pending, Replacement: TPdfDocument;
  History: TRevisionHistory;
  Verifier: TPdfOutputCheck;
  Started, Stage: Int64;
begin
  FSaveTiming := Default(TSaveTiming);
  Started := SaveCounter;
  if Target = '' then Destination := FPath else Destination := AbsolutePath(Target);
  if Destination = '' then raise EPdf.Create('An output path is required for a new PDF');
  InPlace := (FPath <> '') and SamePath(FPath, Destination);
  Signed := Length(FDocument.Signatures) > 0;
  NeedsEdit := (EditName <> '') and not BytesEqual(FDocument.Bytes, EditData);
  if InPlace and not Full and not Dirty and not NeedsEdit and
    (not FDocument.Reconstructed or Signed) then
  begin
    if not FileExists(Destination) then
      raise EPdfSaveConflict.Create('The original PDF is no longer at its saved location. Choose another location to save it.');
    FSaveMethod := 'unchanged';
    FSaveWarning := False;
    FSaveTiming.TotalMs := SaveMilliseconds(Started);
    Exit;
  end;
  if Full and Signed then raise EPdfPermission.Create('A full rewrite would invalidate the existing signatures');
  if NeedsEdit and Signed then raise EPdfPermission.Create('Save cannot apply an edit to a digitally signed PDF');
  Working := FDocument;
  Pending := nil;
  Replacement := nil;
  Verifier := nil;
  try
    if NeedsEdit then
    begin
      Pending := TPdfDocument.Create(EditData, FDocument.Password);
      Working := Pending;
    end;
    Bytes := Working.Bytes;
    if not Signed and (Full or not InPlace or Working.Reconstructed) then
    begin
      Q := Working.OpenObjects;
      try
        Bytes := Q.Rewrite;
      finally
        Q.Free;
      end;
    end;
    if not Full and InPlace and HasPdfPrefix(Bytes, FSaved) and not BytesEqual(Bytes, FSaved) and
      not Working.Access.Encrypted then
    begin
      Q := Working.OpenObjects;
      try
        if Q.TryDifference(FSaved, Rebased) then Bytes := Rebased;
      finally
        Q.Free;
      end;
    end;
    FSaveTiming.PrepareMs := SaveMilliseconds(Started);
    Stage := SaveCounter;
    try
      VerifyPdf(Bytes, Working.Password, not Signed);
    except
      on E: EPdfPassword do raise;
      on E: EPdf do
      begin
        if Signed then raise;
        Q := Working.OpenObjects;
        try
          Bytes := Q.Rewrite;
          VerifyPdf(Bytes, Working.Password);
        finally
          Q.Free;
        end;
      end;
    end;
    FSaveTiming.VerifyMs := SaveMilliseconds(Stage);
    if not BytesEqual(Bytes, Working.Bytes) then Replacement := TPdfDocument.Create(Bytes, Working.Password)
    else if Pending <> nil then
    begin
      Replacement := Pending;
      Pending := nil;
    end;
    if NeedsEdit then
    begin
      History := Copy(FHistory, 0, FIndex + 1);
      SetLength(History, FIndex + 2);
      History[FIndex + 1].Bytes := Bytes;
      History[FIndex + 1].Password := Replacement.Password;
      History[FIndex + 1].Step := EditName;
    end;
    Caption := ExtractFileName(Destination);
    Method := 'full';
    if InPlace and HasPdfPrefix(FSaved, Bytes) then Method := 'incremental';
    Verifier := TPdfOutputCheck.Create;
    Verifier.Password := Working.Password;
    Verifier.WaitForValidation := WaitForValidation;
    Stage := SaveCounter;
    SaveLock := LockSave(Destination);
    try
      if InPlace then Verifier.HoldOriginal(Destination, FSaved, Restricted);
      FSaveTiming.ConflictCheckMs := SaveMilliseconds(Stage);
      Stage := SaveCounter;
      try
        WriteAtomic(Destination, Bytes, True, @Verifier.Check);
      except
        on E: EOSError do
          if InPlace then raise EPdfSaveConflict.Create('Windows could not replace the original PDF. ' + E.Message)
          else raise EPdf.Create('Windows could not save to the chosen location. ' + E.Message);
      end;
      FSaveTiming.TemporaryFileMs := SaveMilliseconds(Stage) - Verifier.ElapsedMs;
    finally
      ReleaseMutex(SaveLock);
      CloseHandle(SaveLock);
    end;
    if Replacement <> nil then
    begin
      if NeedsEdit then
      begin
        FHistory := History;
        History := nil;
        Inc(FIndex);
        TrimHistory;
      end
      else
      begin
        FHistory[FIndex].Bytes := Bytes;
        FHistory[FIndex].Password := Replacement.Password;
      end;
      FDocument.Free;
      FDocument := Replacement;
      Replacement := nil;
      Inc(FVersion);
    end;
    FSaved := Bytes;
    FSavedPassword := FDocument.Password;
    FPath := Destination;
    FFileStamp := FileStamp(FPath);
    FTitle := Caption;
    FSaveMethod := Method;
    FSaveWarning := Verifier.HasWarnings;
  finally
    if Verifier <> nil then FSaveTiming.ValidationMs := Verifier.ElapsedMs;
    FSaveTiming.TotalMs := SaveMilliseconds(Started);
    Verifier.Free;
    Replacement.Free;
    Pending.Free;
  end;
end;

procedure TPdfSession.RestoreBaseline(const Data: TBytes);
begin
  FSaved := Data;
  FSavedPassword := FDocument.Password;
end;

procedure TPdfSession.Unlock(const Password: UTF8String);
var
  Candidate: TPdfDocument;
  I: Integer;
begin
  Candidate := TPdfDocument.Create(FDocument.Bytes, Password);
  if Candidate.Access.Encrypted and not Candidate.Access.Owner then
  begin
    Candidate.Free;
    raise EPdfPassword.Create('The password did not unlock owner permissions');
  end;
  for I := 0 to High(FHistory) do
    if FHistory[I].Password = FDocument.Password then
      FHistory[I].Password := Candidate.Password;
  if FSavedPassword = FDocument.Password then FSavedPassword := Candidate.Password;
  FDocument.Free;
  FDocument := Candidate;
  Inc(FVersion);
end;

function TPdfSession.DiskChanged: Boolean;
var
  Stamp: Int64;
begin
  Stamp := FileStamp(FPath);
  Result := (Stamp <> 0) and (Stamp <> FFileStamp);
end;

procedure TPdfSession.RenameTo(const Destination: string; Restricted: Boolean);
var
  Lock: THandle;
begin
  if FPath = '' then raise EPdf.Create('Save the PDF before renaming it');
  if Dirty then raise EPdf.Create('Save the document changes before renaming it');
  if FPath = Destination then Exit;
  Lock := LockSave(FPath);
  try
    if not BytesEqual(ReadBytes(FPath, MaxPdfBytes, Restricted), FSaved) then
      raise EPdf.Create('The PDF changed on disk. Reload it before renaming.');
    if not MoveFileExW(PWideChar(UTF8Decode(FPath)), PWideChar(UTF8Decode(Destination)), MoveWriteThrough) then
      RaiseLastOSError;
    FPath := Destination;
    FTitle := ExtractFileName(FPath);
    FFileStamp := FileStamp(FPath);
  finally
    ReleaseMutex(Lock);
    CloseHandle(Lock);
  end;
end;

procedure TPdfSession.Reload(Discard: Boolean; const Password: UTF8String; Restricted: Boolean);
var
  Data: TBytes;
  NewDoc: TPdfDocument;
  History: array of TRevision;
begin
  if FPath = '' then raise EPdf.Create('Save the PDF before reloading it');
  if Dirty and not Discard then raise EPdf.Create('Save or discard your changes before reloading this PDF');
  Data := ReadBytes(FPath, MaxPdfBytes, Restricted);
  NewDoc := TPdfDocument.Create(Data, Password);
  try
    SetLength(History, 1);
    History[0].Bytes := Data;
    History[0].Password := NewDoc.Password;
    FHistory := History;
    FIndex := 0;
    FSaved := Data;
    FSavedPassword := NewDoc.Password;
    FFileStamp := FileStamp(FPath);
    FDocument.Free;
    FDocument := NewDoc;
    NewDoc := nil;
    Inc(FVersion);
  finally
    NewDoc.Free;
  end;
end;

constructor TPdfWorkspace.Create;
begin
  inherited Create;
  FSessions := TList.Create;
end;

destructor TPdfWorkspace.Destroy;
var
  I: Integer;
begin
  if FSessions <> nil then
  begin
    for I := 0 to FSessions.Count - 1 do TObject(FSessions[I]).Free;
    FSessions.Free;
  end;
  inherited Destroy;
end;

function TPdfWorkspace.GetCount: Integer;
begin
  Result := FSessions.Count;
end;

function TPdfWorkspace.GetItem(Index: Integer): TPdfSession;
begin
  Result := TPdfSession(FSessions[Index]);
end;

function TPdfWorkspace.Add(const Data: TBytes; const Password: UTF8String;
  const FileName: string; const Caption: string): TPdfSession;
begin
  if Count >= WorkspaceLimit then raise EPdf.Create('Too many open documents');
  Result := TPdfSession.Create(Data, Password, FileName, Caption);
  try
    Inc(FLastNumber);
    Result.FNumber := FLastNumber;
    FSessions.Add(Result);
  except
    Result.Free;
    raise;
  end;
  FActive := Result;
end;

function TPdfWorkspace.FindPath(const FileName: string): TPdfSession;
var
  I: Integer;
begin
  Result := nil;
  if FileName = '' then Exit;
  for I := 0 to Count - 1 do
    if SamePath(Items[I].Path, FileName) then Exit(Items[I]);
end;

function TPdfWorkspace.Open(const FileName: string; const Password: UTF8String;
  Restricted: Boolean; const Fragment: string): TPdfSession;
var
  Name, NamePart, Parameters: string;
begin
  if not Restricted and not FileExists(FileName) then SplitOpenPath(FileName, NamePart, Parameters)
  else
  begin
    NamePart := FileName;
    Parameters := '';
  end;
  if Fragment <> '' then Parameters := Fragment;
  Name := AbsolutePath(NamePart);
  Result := FindPath(Name);
  if Result = nil then Result := Add(ReadBytes(Name, MaxPdfBytes, Restricted), Password, Name);
  Result.FOpenPage := Result.Doc.OpenPage(Parameters);
  FActive := Result;
end;

procedure TPdfWorkspace.Close(Session: TPdfSession; Discard: Boolean);
var
  Index: Integer;
begin
  Index := FSessions.IndexOf(Session);
  if Index < 0 then raise EPdf.Create('Document is already closed');
  if Session.Dirty and not Discard then raise EPdf.Create('Document has unsaved changes');
  FSessions.Delete(Index);
  if Session = FActive then
  begin
    FActive := nil;
    if Count > 0 then FActive := Items[Min(Index, Count - 1)];
  end;
  Session.Free;
end;

function TPdfWorkspace.Find(const Id: string): TPdfSession;
var
  I: Integer;
begin
  if Id = '' then
  begin
    if FActive = nil then raise EPdf.Create('No document is active');
    Exit(FActive);
  end;
  for I := 0 to Count - 1 do
    if (Items[I].Id = Id) or (IntToStr(Items[I].Number) = Id) then Exit(Items[I]);
  raise EPdf.Create('No such open document');
end;

initialization
  QueryPerformanceFrequency(SaveCounterFrequency);
end.
