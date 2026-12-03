unit pcmupdfobjects;

{$mode objfpc}{$H+}{$codepage utf8}{$packrecords c}

interface

uses SysUtils, Windows, pcbase;

type
  TPdfObjectRef = LongWord;
  TPdfObjectOperation = (moReserved, moTrailer, moRoot, moVersion, moIsEncrypted,
    moIsLinearized, moPageCount, moPage, moFlattenInheritance, moResetPageTree,
    moInsertPage, moDeletePage, moImport, moXrefLength, moReference, moKind,
    moObjectNumber, moGeneration, moDictCount, moDictKey, moDictGet, moDictPut,
    moDictDelete, moArrayCount, moArrayGet, moArraySet, moArrayAdd, moArrayDelete,
    moInteger, moNumber, moBool, moName, moString, moText, moNewDict, moNewArray,
    moNewInt, moNewReal, moNewBool, moNewName, moNewString, moNewText,
    moIndirect, moNewStream, moStreamRead, moStreamReplace, moPageContent,
    moStreamDict, moSerializeObject, moResetWrite, moSetEncryption,
    moSetObjectStreams, moSetMinVersion, moWrite, moValidate, moWarning, moClearObjects,
    moTextShow, moFontEncode, moInlineImageEnd);

  TPdfObjectCommand = record
    Obj, Value: TPdfObjectRef;
    Index, Option: LongInt;
    IntegerValue: Int64;
    Number: Double;
    Data: Pointer;
    Size: SizeUInt;
    Name: PAnsiChar;
    Source: Pointer;
    ResultRef: TPdfObjectRef;
    Flags: LongWord;
    OutInteger: Int64;
    OutNumber: Double;
    OutData: PByte;
    OutSize: SizeUInt;
  end;

  TPdfObjectStore = class
  private
    FNative: Pointer;
    FBytes: TBytes;
  public
    constructor Create(const Bytes: TBytes; const Password: UTF8String);
    constructor OpenBorrowed(Bytes: Pointer; Count: SizeUInt; Password: PAnsiChar);
    destructor Destroy; override;
    procedure Execute(Op: TPdfObjectOperation; var Command: TPdfObjectCommand);
    function Refer(Op: TPdfObjectOperation; Obj: TPdfObjectRef = 0;
      Index: Integer = 0): TPdfObjectRef;
    function IntegerResult(Op: TPdfObjectOperation; Obj: TPdfObjectRef = 0): Int64;
    function ReadString(Op: TPdfObjectOperation; Obj: TPdfObjectRef = 0;
      Index: Integer = 0; Option: Integer = 0): RawByteString;
    property Native: Pointer read FNative;
  end;

const
  PdfObjectNull = 1;
  PdfObjectDictionary = 2;
  PdfObjectArray = 4;
  PdfObjectString = 8;
  PdfObjectName = 16;
  PdfObjectNumber = 32;
  PdfObjectInteger = 64;
  PdfObjectBoolean = 128;
  PdfObjectStream = 256;
  PdfObjectIndirect = 512;
  PdfEncryptionKeep = 0;
  PdfEncryptionRemove = 1;
  PdfEncryptionRC4_40 = 2;
  PdfEncryptionRC4_128 = 3;
  PdfEncryptionAES128 = 4;
  PdfEncryptionAES256 = 5;
  PdfValidatedJbig2FileHeader = 1;

procedure LoadPdfObjectStore;
procedure FreePdfObjectBuffer(Buffer: Pointer);

implementation

type
  TPdfBridgeError = record
    Message: array[0..511] of AnsiChar;
  end;

var
  Bridge: HMODULE;
  LoadLock: TRTLCriticalSection;
  AbiVersion: function: LongWord; cdecl;
  OpenDocument: function(Bytes: Pointer; Count: SizeUInt; Password: PAnsiChar;
    out Document: Pointer; Error: Pointer): LongInt; cdecl;
  CloseDocument: procedure(Document: Pointer); cdecl;
  ExecuteCommand: function(Document: Pointer; Operation: LongInt;
    var Command: TPdfObjectCommand; Error: Pointer): LongInt; cdecl;
  FreeBuffer: procedure(Buffer: Pointer); cdecl;

procedure LoadPdfObjectStore;
var
  Pending: HMODULE;

  procedure Bind(var Target; Name: PAnsiChar);
  begin
    Pointer(Target) := GetProcAddress(Pending, Name);
    if Pointer(Target) = nil then
      raise EPdf.Create('MuPDF bridge is missing export ' + string(Name));
  end;

begin
  EnterCriticalSection(LoadLock);
  try
    if Bridge <> 0 then Exit;
    Pending := SecureLibrary('pdfcraft_mupdf.dll');
    try
      Bind(AbiVersion, 'pcmo_abi_version');
      Bind(OpenDocument, 'pcmo_open');
      Bind(CloseDocument, 'pcmo_close');
      Bind(ExecuteCommand, 'pcmo_call');
      Bind(FreeBuffer, 'pcmo_free');
      if AbiVersion() <> 2 then raise EPdf.Create('Unsupported MuPDF object API version');
    except
      FreeLibrary(Pending);
      raise;
    end;
    Bridge := Pending;
  finally
    LeaveCriticalSection(LoadLock);
  end;
end;

procedure CheckNative(Status: LongInt; const Error: TPdfBridgeError);
begin
  if Status = 0 then Exit;
  if Status = 3 then raise EPdfPassword.Create(string(PAnsiChar(@Error.Message[0])));
  raise EPdf.Create('MuPDF: ' + string(PAnsiChar(@Error.Message[0])));
end;

procedure FreePdfObjectBuffer(Buffer: Pointer);
begin
  if Buffer <> nil then FreeBuffer(Buffer);
end;

constructor TPdfObjectStore.Create(const Bytes: TBytes; const Password: UTF8String);
begin
  OpenBorrowed(Pointer(Bytes), Length(Bytes), PAnsiChar(Password));
  FBytes := Bytes;
end;

constructor TPdfObjectStore.OpenBorrowed(Bytes: Pointer; Count: SizeUInt; Password: PAnsiChar);
var
  Error: TPdfBridgeError;
begin
  inherited Create;
  LoadPdfObjectStore;
  CheckNative(OpenDocument(Bytes, Count, Password, FNative, @Error), Error);
end;

destructor TPdfObjectStore.Destroy;
begin
  if FNative <> nil then CloseDocument(FNative);
  inherited Destroy;
end;

procedure TPdfObjectStore.Execute(Op: TPdfObjectOperation; var Command: TPdfObjectCommand);
var
  Error: TPdfBridgeError;
begin
  CheckNative(ExecuteCommand(FNative, Ord(Op), Command, @Error), Error);
end;

function TPdfObjectStore.Refer(Op: TPdfObjectOperation; Obj: TPdfObjectRef;
  Index: Integer): TPdfObjectRef;
var
  Command: TPdfObjectCommand;
begin
  Command := Default(TPdfObjectCommand);
  Command.Obj := Obj;
  Command.Index := Index;
  Execute(Op, Command);
  Result := Command.ResultRef;
end;

function TPdfObjectStore.IntegerResult(Op: TPdfObjectOperation; Obj: TPdfObjectRef): Int64;
var
  Command: TPdfObjectCommand;
begin
  Command := Default(TPdfObjectCommand);
  Command.Obj := Obj;
  Execute(Op, Command);
  Result := Command.OutInteger;
end;

function TPdfObjectStore.ReadString(Op: TPdfObjectOperation; Obj: TPdfObjectRef;
  Index, Option: Integer): RawByteString;
var
  Command: TPdfObjectCommand;
begin
  Command := Default(TPdfObjectCommand);
  Command.Obj := Obj;
  Command.Index := Index;
  Command.Option := Option;
  Execute(Op, Command);
  try
    SetString(Result, PAnsiChar(Command.OutData), Command.OutSize);
  finally
    FreePdfObjectBuffer(Command.OutData);
  end;
end;

initialization
  InitCriticalSection(LoadLock);
finalization
  if Bridge <> 0 then FreeLibrary(Bridge);
  DoneCriticalSection(LoadLock);
end.
