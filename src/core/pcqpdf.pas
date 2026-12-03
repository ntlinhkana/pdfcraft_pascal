unit pcqpdf;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Classes, pcbase, pcqpdfapi;

type
  TQObjects = array of TQObj;
  TQPdf = class
  private
    FHandle: Pointer;
    FBytes: TBytes;
    FPassword: UTF8String;
    procedure Initialize;
    function AppendTo(Base: TQPdf; const Changed: TQObjects; out Data: TBytes): Boolean;
  public
    constructor Create(const Data: TBytes; const Password: UTF8String); overload;
    constructor Create; overload;
    destructor Destroy; override;
    procedure Check(const Operation: string; Status: Integer = 0; Strict: Boolean = False);
    procedure Verify(Strict: Boolean = True);
    function ReadWarnings: TStringArray;
    procedure BeginWrite;
    function EndWrite: TBytes;
    function Rewrite: TBytes;
    function Edited: TBytes;
    function TryDifference(const BaseBytes: TBytes; out Data: TBytes): Boolean;
    function TryAppend(const Changed: TQObjects; out Data: TBytes): Boolean;
    function Encrypted: Boolean;
    function Root: TQObj;
    function Trailer: TQObj;
    function Page(Index: Integer): TQObj;
    function PageCount: Integer;
    function Key(Obj: TQObj; const Name: AnsiString): TQObj;
    function Item(Obj: TQObj; Index: Integer): TQObj;
    function Count(Obj: TQObj): Integer;
    function Keys(Obj: TQObj): TStringArray;
    function Has(Obj: TQObj; const Name: AnsiString): Boolean;
    function IsDict(Obj: TQObj): Boolean;
    function IsArray(Obj: TQObj): Boolean;
    function IsStream(Obj: TQObj): Boolean;
    function IsName(Obj: TQObj): Boolean;
    function IsString(Obj: TQObj): Boolean;
    function IsNull(Obj: TQObj): Boolean;
    function IsNumber(Obj: TQObj): Boolean;
    function IntegerValue(Obj: TQObj): Int64;
    function NumberValue(Obj: TQObj): Double;
    function NameValue(Obj: TQObj): string;
    function TextValue(Obj: TQObj): string;
    function NewText(const Value: UTF8String): TQObj;
    function NewName(const Value: AnsiString): TQObj;
    function NewInt(Value: Int64): TQObj;
    function NewNumber(Value: Double): TQObj;
    function NewDict: TQObj;
    function NewArray: TQObj;
    function NewStream(const Value: RawByteString): TQObj;
    function Indirect(Obj: TQObj): TQObj;
    function ObjId(Obj: TQObj): Integer;
    function ObjGen(Obj: TQObj): Integer;
    function SameObject(A, B: TQObj): Boolean;
    procedure Put(Obj: TQObj; const Name: AnsiString; Value: TQObj);
    procedure Remove(Obj: TQObj; const Name: AnsiString);
    procedure Add(Obj, Value: TQObj);
    procedure Erase(Obj: TQObj; Index: Integer);
    function Foreign(Source: TQPdf; Obj: TQObj): TQObj;
    procedure AddPage(Source: TQPdf; Obj: TQObj; BeforePage: Integer = 0);
    procedure RemovePage(Obj: TQObj);
    function InheritedKey(Obj: TQObj; const Name: AnsiString): TQObj;
    function RawStream(Obj: TQObj): RawByteString;
    function DecodedStream(Obj: TQObj; Limit: SizeInt): RawByteString;
    function PageProgram(PageObject: TQObj): RawByteString;
    property Handle: Pointer read FHandle;
  end;

implementation

uses Math, StrUtils, fpjson, jsonparser, pcpassword;

procedure TQPdf.Initialize;
begin
  LoadQpdf;
  FHandle := qpdf_init();
  if FHandle = nil then raise EPdf.Create('qpdf initialization failed');
  qpdf_set_suppress_warnings(FHandle, 1);
end;

constructor TQPdf.Create(const Data: TBytes; const Password: UTF8String);
begin
  inherited Create;
  Initialize;
  if Length(Data) = 0 then raise EPdf.Create('The PDF is empty');
  FBytes := Data;
  FPassword := Password;
  Check('Open PDF', qpdf_read_memory(FHandle, 'PDF', PAnsiChar(Pointer(FBytes)),
    Length(FBytes), PAnsiChar(Password)));
end;

constructor TQPdf.Create;
begin
  inherited Create;
  Initialize;
  Check('Create PDF', qpdf_empty_pdf(FHandle));
end;

destructor TQPdf.Destroy;
begin
  if FHandle <> nil then qpdf_cleanup(@FHandle);
  inherited Destroy;
end;

procedure TQPdf.Check(const Operation: string; Status: Integer; Strict: Boolean);
var
  Problem: Pointer;
  Detail: string;
begin
  if ((Status and 2) <> 0) or (qpdf_has_error(FHandle) <> 0) then
  begin
    Problem := qpdf_get_error(FHandle);
    if Problem = nil then raise EPdf.Create(Operation + ' failed');
    if qpdf_get_error_code(FHandle, Problem) = 4 then
      raise EPdfPassword.Create('The PDF requires a correct user or owner password');
    Detail := string(qpdf_get_error_full_text(FHandle, Problem));
    raise EPdf.Create(Operation + ' failed. ' + Detail);
  end;
  if Strict and (qpdf_more_warnings(FHandle) <> 0) then
  begin
    Problem := qpdf_next_warning(FHandle);
    if Problem = nil then raise EPdf.Create(Operation + ' reported a warning');
    Detail := string(qpdf_get_error_full_text(FHandle, Problem));
    raise EPdf.Create(Operation + ' reported a warning. ' + Detail);
  end;
end;

procedure TQPdf.Verify(Strict: Boolean);
begin
  Check('PDF validation', qpdf_check_pdf(FHandle), Strict);
end;

function TQPdf.ReadWarnings: TStringArray;
var
  Warning: Pointer;
  I: Integer;
begin
  Result := nil;
  while (Length(Result) < 100) and (qpdf_more_warnings(FHandle) <> 0) do
  begin
    Warning := qpdf_next_warning(FHandle);
    if Warning = nil then Break;
    I := Length(Result);
    SetLength(Result, I + 1);
    Result[I] := string(qpdf_get_error_full_text(FHandle, Warning));
  end;
end;

function TQPdf.Encrypted: Boolean;
begin
  Result := qpdf_is_encrypted(FHandle) <> 0;
  Check('Read PDF encryption');
end;

procedure TQPdf.BeginWrite;
begin
  Check('Prepare PDF output', qpdf_init_write_memory(FHandle));
  qpdf_set_preserve_encryption(FHandle, 1);
end;

function TQPdf.EndWrite: TBytes;
var
  Size: SizeUInt;
  Buffer: PByte;
begin
  Result := nil;
  Check('Serialize PDF', qpdf_write(FHandle));
  Size := qpdf_get_buffer_length(FHandle);
  Buffer := qpdf_get_buffer(FHandle);
  if (Size = 0) or (Size > MaxPdfBytes) or (Buffer = nil) then
    raise EPdf.Create('PDF output is empty or exceeds the file size limit');
  SetLength(Result, Size);
  Move(Buffer^, Result[0], Size);
end;

function TQPdf.Rewrite: TBytes;
begin
  BeginWrite;
  Result := EndWrite;
end;

function TQPdf.TryAppend(const Changed: TQObjects; out Data: TBytes): Boolean;
begin
  try
    Result := AppendTo(Self, Changed, Data);
  except
    on E: EPdf do
    begin
      Data := nil;
      Result := False;
    end;
  end;
end;

function TQPdf.AppendTo(Base: TQPdf; const Changed: TQObjects; out Data: TBytes): Boolean;
const
  TrailerKeys: array[0..3] of string = ('/Root', '/Info', '/ID', '/Encrypt');
var
  Tail, TrailerText, Patch, ObjText, Value, StreamData: RawByteString;
  OldXRef, Xref, ObjSize: Int64;
  TrailerObj, Obj, Dict, EncryptObj: TQObj;
  I, J, Marker, Last, ObjNum, Gen: Integer;
  Seen: array of Integer;
  Offsets: array of Int64;
  Generations: array of Word;
  KeyName: string;
  Crypt: TPdfCrypt;
  Budget: Integer;

  function EncodedObject(Value: TQObj; Depth: Integer; RootValue: Boolean): RawByteString;
  var
    K: string;
    S: RawByteString;
    P: PAnsiChar;
    Bytes: SizeUInt;
    C, V: Integer;
  begin
    Dec(Budget);
    if (Depth > 64) or (Budget < 0) then raise EPdf.Create('Encrypted PDF object exceeds its depth or size limit');
    if (not RootValue and (ObjId(Value) > 0)) or (Crypt = nil) then
    begin
      if RootValue then Exit(qpdf_oh_unparse_resolved(FHandle, Value));
      Exit(qpdf_oh_unparse(FHandle, Value));
    end;
    if IsString(Value) then
    begin
      P := qpdf_oh_get_binary_string_value(FHandle, Value, @Bytes);
      if (P = nil) or (Bytes > 16 * 1024 * 1024) then raise EPdf.Create('Invalid encrypted PDF string');
      SetString(S, P, Bytes);
      S := Crypt.CipherString(S, ObjNum, Gen);
      SetLength(Result, Length(S) * 2 + 2);
      Result[1] := '<';
      Result[Length(Result)] := '>';
      for C := 1 to Length(S) do
      begin
        V := Ord(S[C]);
        Result[C * 2] := '0123456789ABCDEF'[(V shr 4) + 1];
        Result[C * 2 + 1] := '0123456789ABCDEF'[(V and 15) + 1];
      end;
    end
    else if IsArray(Value) then
    begin
      Result := '[';
      for C := 0 to Count(Value) - 1 do Result := Result + ' ' + EncodedObject(Item(Value, C), Depth + 1, False);
      Result := Result + ' ]';
    end
    else if IsDict(Value) then
    begin
      if NameValue(Key(Value, '/Type')) = '/Sig' then
        raise EPdf.Create('An encrypted signature object requires a full rewrite');
      Result := '<<';
      for K in Keys(Value) do
        Result := Result + ' ' + qpdf_oh_unparse(FHandle, NewName(K)) + ' ' +
          EncodedObject(Key(Value, K), Depth + 1, False);
      Result := Result + ' >>';
    end
    else Result := qpdf_oh_unparse_resolved(FHandle, Value);
  end;

begin
  Data := nil;
  Result := False;
  if (Length(Base.FBytes) = 0) or (Encrypted <> Base.Encrypted) or
    (qpdf_is_linearized(Base.Handle) <> 0) or (qpdf_more_warnings(FHandle) <> 0) or
    (qpdf_more_warnings(Base.Handle) <> 0) then Exit;
  Last := Min(Length(Base.FBytes), 65536);
  SetString(Tail, PAnsiChar(@Base.FBytes[Length(Base.FBytes) - Last]), Last);
  Marker := RPos('%%EOF', Tail);
  if (Marker = 0) or (Trim(Copy(Tail, Marker + 5, MaxInt)) <> '') then Exit;
  SetLength(Tail, Marker - 1);
  Marker := RPos('startxref', Tail);
  if Marker = 0 then Exit;
  Value := Trim(Copy(Tail, Marker + 9, MaxInt));
  if not TryStrToInt64(Value, OldXRef) or (OldXRef < 0) or (OldXRef >= Length(Base.FBytes)) then Exit;
  TrailerObj := Trailer;
  ObjSize := Max(IntegerValue(Key(TrailerObj, '/Size')), Base.IntegerValue(Base.Key(Base.Trailer, '/Size')));
  if (ObjSize <= 0) or IsNull(Key(TrailerObj, '/Root')) then Exit;
  TrailerText := '';
  for KeyName in TrailerKeys do
  begin
    Obj := Key(TrailerObj, KeyName);
    if not IsNull(Obj) then
      TrailerText := TrailerText + ' ' + KeyName + ' ' + qpdf_oh_unparse(FHandle, Obj)
    else if (Base <> Self) and not Base.IsNull(Base.Key(Base.Trailer, KeyName)) then
      TrailerText := TrailerText + ' ' + KeyName + ' null';
  end;
  Patch := #10;
  SetLength(Seen, Length(Changed));
  SetLength(Offsets, Length(Changed));
  SetLength(Generations, Length(Changed));
  Crypt := nil;
  EncryptObj := Key(TrailerObj, '/Encrypt');
  try
    if Encrypted then
    begin
      if Pointer(Base.FBytes) <> Pointer(FBytes) then Exit;
      Crypt := TPdfCrypt.Create(Self, FPassword);
    end
    else EncryptObj := 0;
    Budget := 200000;
    for I := 0 to High(Changed) do
    begin
      Obj := Changed[I];
      if (Crypt <> nil) and SameObject(Obj, EncryptObj) then Exit;
      ObjNum := ObjId(Obj);
      Gen := ObjGen(Obj);
      if (ObjNum < 1) or (Gen < 0) or (Gen >= 65535) then Exit;
      for J := 0 to I - 1 do
        if Seen[J] = ObjNum then Exit;
      Seen[I] := ObjNum;
      Generations[I] := Gen;
      Offsets[I] := Int64(Length(Base.FBytes)) + Length(Patch);
      ObjSize := Max(ObjSize, Int64(ObjNum) + 1);
      if IsStream(Obj) then
      begin
        StreamData := RawStream(Obj);
        if Int64(Length(Base.FBytes)) + Length(Patch) + Length(StreamData) > MaxPdfBytes then Exit;
        Dict := qpdf_oh_get_dict(FHandle, Obj);
        if Crypt <> nil then
          StreamData := Crypt.CipherStream(Self, Dict, StreamData, ObjNum, Gen);
        // Use a new direct dictionary so the writer's source object stays unchanged on fallback.
        Obj := NewDict;
        for KeyName in Keys(Dict) do Put(Obj, KeyName, Key(Dict, KeyName));
        Put(Obj, '/Length', NewInt(Length(StreamData)));
        ObjText := EncodedObject(Obj, 0, True) + #10'stream'#10 + StreamData + #10'endstream';
      end
      else
        ObjText := EncodedObject(Obj, 0, True);
      Patch := Patch + IntToStr(ObjNum) + ' ' + IntToStr(Gen) + ' obj' + #10 + ObjText +
        #10'endobj'#10;
    end;
  finally
    Crypt.Free;
  end;
  Check('Build incremental PDF update');
  Xref := Int64(Length(Base.FBytes)) + Length(Patch);
  Patch := Patch + 'xref'#10;
  if Length(Seen) = 0 then Patch := Patch + '0 1'#10'0000000000 65535 f '#10;
  for I := 0 to High(Seen) do
    Patch := Patch + IntToStr(Seen[I]) + ' 1'#10 +
      Format('%.10d %.5d n ', [Offsets[I], Generations[I]]) + #10;
  Patch := Patch + 'trailer'#10'<< /Size ' + IntToStr(ObjSize) + ' /Prev ' +
    IntToStr(OldXRef) + TrailerText + ' >>'#10'startxref'#10 +
    IntToStr(Xref) + #10'%%EOF'#10;
  if Int64(Length(Base.FBytes)) + Length(Patch) > MaxPdfBytes then Exit;
  SetLength(Data, Length(Base.FBytes) + Length(Patch));
  Move(Base.FBytes[0], Data[0], Length(Base.FBytes));
  Move(Patch[1], Data[Length(Base.FBytes)], Length(Patch));
  Result := True;
end;

function CollectJson(Buffer: Pointer; Size: SizeUInt; State: Pointer): LongInt; cdecl;
var
  Stream: TMemoryStream;
begin
  Result := 1;
  Stream := TMemoryStream(State);
  if (Size > 32 * 1024 * 1024) or (Stream.Size + Size > 32 * 1024 * 1024) then Exit;
  try
    if Size > 0 then Stream.WriteBuffer(Buffer^, Size);
    Result := 0;
  except
    Result := 1;
  end;
end;

function ObjectIndex(Q: TQPdf): TJSONObject;
var
  Stream: TMemoryStream;
  Bytes: UTF8String;
  Value: TJSONData;
  Objects: TJSONArray;
  UnusedPrefix: AnsiChar;
begin
  Result := nil;
  Stream := TMemoryStream.Create;
  try
    UnusedPrefix := #0;
    if (qpdf_write_json(Q.Handle, 2, @CollectJson, Stream, 0, 0, @UnusedPrefix, nil) and 2) <> 0 then Exit;
    if (Stream.Size < 1) or (Stream.Size > 32 * 1024 * 1024) then Exit;
    SetString(Bytes, PAnsiChar(Stream.Memory), Stream.Size);
    Value := GetJSON(Bytes, True);
    try
      if Value.JSONType <> jtObject then Exit;
      Objects := TJSONObject(Value).Arrays['qpdf'];
      if (Objects = nil) or (Objects.Count <> 2) or (Objects[1].JSONType <> jtObject) then Exit;
      Result := TJSONObject(Objects[1].Clone);
    finally
      Value.Free;
    end;
  finally
    Stream.Free;
  end;
end;

function TQPdf.TryDifference(const BaseBytes: TBytes; out Data: TBytes): Boolean;
var
  Base, CheckPdf: TQPdf;
  Before, After: TJSONObject;
  Indices: TStringList;
  Changed: TQObjects;
  Id, Gen, I, P, N: Integer;
  Name, Tail: string;
  Obj, BaseObj: TQObj;
  RawNow, RawBefore: RawByteString;
begin
  Result := False;
  Data := nil;
  if (Length(BaseBytes) = 0) or (Length(BaseBytes) > 128 * 1024 * 1024) then Exit;
  Base := nil;
  Before := nil;
  After := nil;
  Indices := nil;
  try
    try
      Base := TQPdf.Create(BaseBytes, FPassword);
      if (Base.Encrypted <> Encrypted) or (qpdf_is_linearized(Base.Handle) <> 0) then Exit;
      Before := ObjectIndex(Base);
      After := ObjectIndex(Self);
      if (Before = nil) or (After = nil) or (After.Count > 200000) then Exit;
      if (qpdf_more_warnings(Base.Handle) <> 0) or (qpdf_more_warnings(FHandle) <> 0) then Exit;
      Indices := TStringList.Create;
      Indices.Sorted := True;
      Indices.CaseSensitive := True;
      for I := 0 to Before.Count - 1 do
        Indices.AddObject(Before.Names[I], TObject(Before.Items[I]));
      SetLength(Changed, Min(4096, After.Count));
      N := 0;
      for I := 0 to After.Count - 1 do
      begin
        Name := After.Names[I];
        if Copy(Name, 1, 4) <> 'obj:' then Continue;
        P := Indices.IndexOf(Name);
        if (P >= 0) and (TJSONData(Indices.Objects[P]).AsJSON = After.Items[I].AsJSON) then
        begin
          // Streams in the same in-memory file have immutable data except for new stream handles.
          if (Pointer(BaseBytes) = Pointer(FBytes)) or
            (TJSONObject(After.Items[I]).Find('stream') = nil) then Continue;
        end;
        Tail := Copy(Name, 5, MaxInt);
        if not TryStrToInt(Copy(Tail, 1, Pos(' ', Tail) - 1), Id) then Exit;
        Tail := Copy(Tail, Pos(' ', Tail) + 1, MaxInt);
        if not TryStrToInt(Copy(Tail, 1, Pos(' ', Tail) - 1), Gen) then Exit;
        Obj := qpdf_get_object_by_id(FHandle, Id, Gen);
        if (P >= 0) and (Pointer(BaseBytes) <> Pointer(FBytes)) and IsStream(Obj) and
          (TJSONData(Indices.Objects[P]).AsJSON = After.Items[I].AsJSON) then
        begin
          BaseObj := qpdf_get_object_by_id(Base.Handle, Id, Gen);
          RawNow := RawStream(Obj);
          RawBefore := Base.RawStream(BaseObj);
          if RawNow = RawBefore then Continue;
        end;
        if N >= Length(Changed) then Exit;
        Changed[N] := Obj;
        Inc(N);
      end;
      SetLength(Changed, N);
      if (N = 0) and (Before.Find('trailer').AsJSON = After.Find('trailer').AsJSON) then
      begin
        Data := BaseBytes;
        Exit(True);
      end;
      if not AppendTo(Base, Changed, Data) then Exit;
      CheckPdf := TQPdf.Create(Data, FPassword);
      try
        CheckPdf.Verify;
        if CheckPdf.Encrypted <> Encrypted then Exit;
      finally
        CheckPdf.Free;
      end;
      Result := True;
    except
      on E: Exception do Data := nil;
    end;
  finally
    Indices.Free;
    After.Free;
    Before.Free;
    Base.Free;
  end;
end;

function TQPdf.Edited: TBytes;
begin
  if not TryDifference(FBytes, Result) then Result := Rewrite;
end;

function TQPdf.Root: TQObj;
begin
  Result := qpdf_get_root(FHandle);
end;

function TQPdf.Trailer: TQObj;
begin
  Result := qpdf_get_trailer(FHandle);
end;

function TQPdf.Page(Index: Integer): TQObj;
begin
  if (Index < 1) or (Index > PageCount) then raise EPdf.Create('Page number is out of range');
  Result := qpdf_get_page_n(FHandle, Index - 1);
  Check('Load page object');
end;

function TQPdf.PageCount: Integer;
begin
  Result := qpdf_get_num_pages(FHandle);
  Check('Read page tree');
  if (Result < 0) or (Result > MaxPages) then raise EPdf.Create('Invalid page count');
end;

function TQPdf.Key(Obj: TQObj; const Name: AnsiString): TQObj;
begin
  Result := 0;
  if IsDict(Obj) then Result := qpdf_oh_get_key(FHandle, Obj, PAnsiChar(Name));
end;

function TQPdf.Item(Obj: TQObj; Index: Integer): TQObj;
begin
  Result := 0;
  if (Index >= 0) and (Index < Count(Obj)) then
    Result := qpdf_oh_get_array_item(FHandle, Obj, Index);
end;

function TQPdf.Count(Obj: TQObj): Integer;
begin
  Result := 0;
  if IsArray(Obj) then Result := qpdf_oh_get_array_n_items(FHandle, Obj);
end;

function TQPdf.Keys(Obj: TQObj): TStringArray;
var
  List: TStringList;
  I: Integer;
begin
  Result := nil;
  if not IsDict(Obj) then Exit;
  List := TStringList.Create;
  try
    qpdf_oh_begin_dict_key_iter(FHandle, Obj);
    while qpdf_oh_dict_more_keys(FHandle) <> 0 do
      List.Add(string(qpdf_oh_dict_next_key(FHandle)));
    SetLength(Result, List.Count);
    for I := 0 to List.Count - 1 do Result[I] := List[I];
  finally
    List.Free;
  end;
end;

function TQPdf.Has(Obj: TQObj; const Name: AnsiString): Boolean;
begin
  Result := IsDict(Obj) and (qpdf_oh_has_key(FHandle, Obj, PAnsiChar(Name)) <> 0);
end;

function TQPdf.IsDict(Obj: TQObj): Boolean;
begin
  Result := (Obj <> 0) and (qpdf_oh_is_dictionary(FHandle, Obj) <> 0);
end;

function TQPdf.IsArray(Obj: TQObj): Boolean;
begin
  Result := (Obj <> 0) and (qpdf_oh_is_array(FHandle, Obj) <> 0);
end;

function TQPdf.IsStream(Obj: TQObj): Boolean;
begin
  Result := (Obj <> 0) and (qpdf_oh_is_stream(FHandle, Obj) <> 0);
end;

function TQPdf.IsName(Obj: TQObj): Boolean;
begin
  Result := (Obj <> 0) and (qpdf_oh_is_name(FHandle, Obj) <> 0);
end;

function TQPdf.IsString(Obj: TQObj): Boolean;
begin
  Result := (Obj <> 0) and (qpdf_oh_is_string(FHandle, Obj) <> 0);
end;

function TQPdf.IsNull(Obj: TQObj): Boolean;
begin
  Result := (Obj = 0) or (qpdf_oh_is_null(FHandle, Obj) <> 0);
end;

function TQPdf.IsNumber(Obj: TQObj): Boolean;
begin
  Result := (Obj <> 0) and (qpdf_oh_is_number(FHandle, Obj) <> 0);
end;

function TQPdf.IntegerValue(Obj: TQObj): Int64;
begin
  Result := 0;
  if (Obj <> 0) and (qpdf_oh_is_integer(FHandle, Obj) <> 0) then
    Result := qpdf_oh_get_int_value(FHandle, Obj);
end;

function TQPdf.NumberValue(Obj: TQObj): Double;
begin
  Result := 0;
  if IsNumber(Obj) then Result := qpdf_oh_get_numeric_value(FHandle, Obj);
end;

function TQPdf.NameValue(Obj: TQObj): string;
begin
  Result := '';
  if IsName(Obj) then Result := string(qpdf_oh_get_name(FHandle, Obj));
end;

function TQPdf.TextValue(Obj: TQObj): string;
var
  N: SizeUInt;
  P: PAnsiChar;
  S: UTF8String;
begin
  Result := '';
  if IsString(Obj) then
  begin
    P := qpdf_oh_get_binary_utf8_value(FHandle, Obj, @N);
    if (P = nil) or (N > MaxProtocolBytes) then Exit;
    SetString(S, P, N);
    Result := S;
  end
  else if IsName(Obj) then
    Result := Copy(NameValue(Obj), 2, MaxInt);
end;

function TQPdf.NewText(const Value: UTF8String): TQObj;
begin
  Result := qpdf_oh_new_binary_unicode_string(FHandle, PAnsiChar(Value), Length(Value));
end;

function TQPdf.NewName(const Value: AnsiString): TQObj;
begin
  Result := qpdf_oh_new_name(FHandle, PAnsiChar(Value));
end;

function TQPdf.NewInt(Value: Int64): TQObj;
begin
  Result := qpdf_oh_new_integer(FHandle, Value);
end;

function TQPdf.NewNumber(Value: Double): TQObj;
begin
  Result := qpdf_oh_new_real_from_double(FHandle, Value, 6);
end;

function TQPdf.NewDict: TQObj;
begin
  Result := qpdf_oh_new_dictionary(FHandle);
end;

function TQPdf.NewArray: TQObj;
begin
  Result := qpdf_oh_new_array(FHandle);
end;

function TQPdf.NewStream(const Value: RawByteString): TQObj;
var
  Null: TQObj;
begin
  Result := qpdf_oh_new_stream(FHandle);
  Null := qpdf_oh_new_null(FHandle);
  qpdf_oh_replace_stream_data(FHandle, Result, PByte(Pointer(Value)), Length(Value), Null, Null);
  Check('Create PDF stream');
end;

function TQPdf.Indirect(Obj: TQObj): TQObj;
begin
  if ObjId(Obj) > 0 then Exit(Obj);
  Result := qpdf_make_indirect_object(FHandle, Obj);
  Check('Create indirect PDF object');
end;

function TQPdf.ObjId(Obj: TQObj): Integer;
begin
  Result := 0;
  if Obj <> 0 then Result := qpdf_oh_get_object_id(FHandle, Obj);
end;

function TQPdf.ObjGen(Obj: TQObj): Integer;
begin
  Result := 0;
  if Obj <> 0 then Result := qpdf_oh_get_generation(FHandle, Obj);
end;

function TQPdf.SameObject(A, B: TQObj): Boolean;
begin
  Result := (A = B) or ((ObjId(A) > 0) and (ObjId(A) = ObjId(B)) and (ObjGen(A) = ObjGen(B)));
end;

procedure TQPdf.Put(Obj: TQObj; const Name: AnsiString; Value: TQObj);
begin
  qpdf_oh_replace_key(FHandle, Obj, PAnsiChar(Name), Value);
  Check('Update PDF dictionary');
end;

procedure TQPdf.Remove(Obj: TQObj; const Name: AnsiString);
begin
  qpdf_oh_remove_key(FHandle, Obj, PAnsiChar(Name));
  Check('Update PDF dictionary');
end;

procedure TQPdf.Add(Obj, Value: TQObj);
begin
  qpdf_oh_append_item(FHandle, Obj, Value);
  Check('Append PDF array item');
end;

procedure TQPdf.Erase(Obj: TQObj; Index: Integer);
begin
  qpdf_oh_erase_item(FHandle, Obj, Index);
  Check('Remove PDF array item');
end;

function TQPdf.Foreign(Source: TQPdf; Obj: TQObj): TQObj;
begin
  if Source = Self then Exit(Obj);
  Obj := Source.Indirect(Obj);
  Result := qpdf_oh_copy_foreign_object(FHandle, Source.Handle, Obj);
  Check('Import PDF object');
end;

procedure TQPdf.AddPage(Source: TQPdf; Obj: TQObj; BeforePage: Integer);
begin
  if (BeforePage = 0) or (BeforePage = PageCount + 1) then
    Check('Append PDF page', qpdf_add_page(FHandle, Source.Handle, Obj, 0))
  else
    Check('Insert PDF page', qpdf_add_page_at(FHandle, Source.Handle, Obj, 1, Page(BeforePage)));
end;

procedure TQPdf.RemovePage(Obj: TQObj);
begin
  Check('Remove PDF page', qpdf_remove_page(FHandle, Obj));
end;

function TQPdf.InheritedKey(Obj: TQObj; const Name: AnsiString): TQObj;
var
  Depth: Integer;
begin
  Result := 0;
  for Depth := 0 to 63 do
  begin
    if not IsDict(Obj) then Exit;
    Result := Key(Obj, Name);
    if not IsNull(Result) then Exit;
    Obj := Key(Obj, '/Parent');
  end;
end;

function TQPdf.RawStream(Obj: TQObj): RawByteString;
var
  Data: PByte;
  Size: SizeUInt;
begin
  Data := nil;
  try
    Check('Read PDF stream', qpdf_oh_get_stream_data(FHandle, Obj, 0, nil, @Data, @Size));
    if Size > MaxPdfBytes then raise EPdf.Create('PDF stream exceeds the size limit');
    SetString(Result, PAnsiChar(Data), Size);
  finally
    if Data <> nil then qpdf_oh_free_buffer(@Data);
  end;
end;

function TQPdf.PageProgram(PageObject: TQObj): RawByteString;
var
  Data: PByte;
  Size: SizeUInt;
begin
  Data := nil;
  try
    Check('Read page content', qpdf_oh_get_page_content_data(FHandle, PageObject, @Data, @Size));
    if Size > 64 * 1024 * 1024 then raise EPdf.Create('Page content exceeds the editing limit');
    SetString(Result, PAnsiChar(Data), Size);
  finally
    if Data <> nil then qpdf_oh_free_buffer(@Data);
  end;
end;

function TQPdf.DecodedStream(Obj: TQObj; Limit: SizeInt): RawByteString;
var
  Data: PByte;
  Size: SizeUInt;
  Decoded: LongInt;
  Dict: TQObj;
begin
  if (Limit < 0) or not IsStream(Obj) then raise EPdf.Create('Invalid or oversized PDF content stream');
  Data := nil;
  try
    Decoded := 0;
    Check('Decode PDF stream', qpdf_oh_get_stream_data(FHandle, Obj, 1, @Decoded, @Data, @Size));
    if Size > SizeUInt(Limit) then raise EPdf.Create('PDF content stream exceeds the size limit');
    Dict := qpdf_oh_get_dict(FHandle, Obj);
    if (Decoded = 0) and not IsNull(Key(Dict, '/Filter')) then
      raise EPdf.Create('This PDF content stream uses unsupported filters');
    SetString(Result, PAnsiChar(Data), Size);
  finally
    if Data <> nil then qpdf_oh_free_buffer(@Data);
  end;
end;

end.
