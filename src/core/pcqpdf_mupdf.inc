type
  TObjectBridge = class
    Store: TPdfObjectStore;
    Scratch, Warning: RawByteString;
    Output: PByte;
    OutputSize: SizeUInt;
    KeyObject: TQObj;
    KeyIndex, KeyCount: Integer;
    destructor Destroy; override;
    function Borrow(const Value: RawByteString): PAnsiChar;
  end;

destructor TObjectBridge.Destroy;
begin
  Store.Free;
  FreePdfObjectBuffer(Output);
  inherited Destroy;
end;

function TObjectBridge.Borrow(const Value: RawByteString): PAnsiChar;
begin
  Scratch := Value;
  Result := PAnsiChar(Scratch);
end;

function Native(Data: Pointer): TPdfObjectStore; inline;
begin
  Result := TObjectBridge(Data).Store;
end;

function ObjectCommand(Obj: TQObj = 0; Value: TQObj = 0;
  Index: LongInt = 0): TPdfObjectCommand; inline;
begin
  Result := Default(TPdfObjectCommand);
  Result.Obj := Obj;
  Result.Value := Value;
  Result.Index := Index;
end;

procedure ApplyObjectCommand(Data: Pointer; Op: TPdfObjectOperation;
  Obj: TQObj = 0; Value: TQObj = 0; Index: LongInt = 0);
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Obj, Value, Index);
  Native(Data).Execute(Op, Command);
end;

function CompatInit: Pointer; cdecl;
begin
  Result := TObjectBridge.Create;
end;

procedure CompatCleanup(Data: PPointer); cdecl;
begin
  TObjectBridge(Data^).Free;
  Data^ := nil;
end;

function CompatOpen(Data: Pointer; Description, Buffer: PAnsiChar; Size: QWord;
  Password: PAnsiChar): LongInt; cdecl;
begin
  TObjectBridge(Data).Store := TPdfObjectStore.OpenBorrowed(Buffer, Size, Password);
  Result := 0;
end;

function CompatEmpty(Data: Pointer): LongInt; cdecl;
begin
  TObjectBridge(Data).Store := TPdfObjectStore.OpenBorrowed(nil, 0, nil);
  Result := 0;
end;

function CompatCheck(Data: Pointer): LongInt; cdecl;
begin
  ApplyObjectCommand(Data, moValidate);
  Result := 0;
end;

function CompatWarnings(Data: Pointer): LongInt; cdecl;
begin
  Result := Native(Data).IntegerResult(moWarning);
end;

function CompatNextWarning(Data: Pointer): Pointer; cdecl;
begin
  TObjectBridge(Data).Warning := Native(Data).ReadString(moWarning, 0, 0, 1);
  Result := Pointer(TObjectBridge(Data).Warning);
end;

function CompatDiagnostic(Data, Error: Pointer): PAnsiChar; cdecl;
begin
  Result := PAnsiChar(Error);
end;

function CompatVersion(Data: Pointer): PAnsiChar; cdecl;
var
  V: Int64;
begin
  V := Native(Data).IntegerResult(moVersion);
  Result := TObjectBridge(Data).Borrow(IntToStr(V div 10) + '.' + IntToStr(V mod 10));
end;

function CompatEncrypted(Data: Pointer): LongInt; cdecl;
begin
  Result := Native(Data).IntegerResult(moIsEncrypted);
end;

function CompatLinearized(Data: Pointer): LongInt; cdecl;
begin
  Result := Native(Data).IntegerResult(moIsLinearized);
end;

function CompatResetWrite(Data: Pointer): LongInt; cdecl;
begin
  ApplyObjectCommand(Data, moResetWrite);
  Result := 0;
end;

procedure Encryption(Data: Pointer; Algorithm: LongInt; Permissions: LongWord;
  UserPass, OwnerPass: PAnsiChar);
var
  Command: TPdfObjectCommand;
begin
  Command := Default(TPdfObjectCommand);
  Command.Option := Algorithm;
  Command.IntegerValue := Permissions;
  Command.Data := UserPass;
  Command.Name := OwnerPass;
  Native(Data).Execute(moSetEncryption, Command);
end;

procedure CompatPreserveEncryption(Data: Pointer; Value: LongInt); cdecl;
begin
  if Value = 0 then Encryption(Data, PdfEncryptionRemove, 0, nil, nil)
  else Encryption(Data, PdfEncryptionKeep, 0, nil, nil);
end;

procedure CompatProtect(Data: Pointer; UserPass, OwnerPass: PAnsiChar;
  Accessibility, ExtractContent, Assemble, Annotate, FillForms, EditOther, Print,
  EncryptMetadata: LongInt); cdecl;
var
  Permissions: LongWord;
begin
  Permissions := $FFFFF0C0;
  if Print > 0 then Permissions := Permissions or 4;
  if Print > 1 then Permissions := Permissions or 2048;
  if EditOther <> 0 then Permissions := Permissions or 8;
  if ExtractContent <> 0 then Permissions := Permissions or 16;
  if Annotate <> 0 then Permissions := Permissions or 32;
  if FillForms <> 0 then Permissions := Permissions or 256;
  if Accessibility <> 0 then Permissions := Permissions or 512;
  if Assemble <> 0 then Permissions := Permissions or 1024;
  if EncryptMetadata = 0 then raise EPdf.Create('Leaving PDF metadata unencrypted is unavailable');
  Encryption(Data, PdfEncryptionAES256, Permissions, UserPass, OwnerPass);
end;

procedure CompatObjectStreams(Data: Pointer; Mode: LongInt); cdecl;
var
  Command: TPdfObjectCommand;
begin
  Command := Default(TPdfObjectCommand);
  Command.Option := Ord(Mode = 2);
  Native(Data).Execute(moSetObjectStreams, Command);
end;

procedure CompatMinVersion(Data: Pointer; Version: PAnsiChar); cdecl;
var
  S: string;
  Dot: Integer;
begin
  S := string(Version);
  Dot := Pos('.', S);
  if Dot = 0 then raise EPdf.Create('Invalid PDF version');
  ApplyObjectCommand(Data, moSetMinVersion, 0, 0,
    StrToInt(Copy(S, 1, Dot - 1)) * 10 + StrToInt(Copy(S, Dot + 1, MaxInt)));
end;

procedure WriteObjects(Data: Pointer; Incremental: Boolean);
var
  Bridge: TObjectBridge;
  Command: TPdfObjectCommand;
begin
  Bridge := TObjectBridge(Data);
  Command := Default(TPdfObjectCommand);
  Command.Option := Ord(Incremental);
  Bridge.Store.Execute(moWrite, Command);
  FreePdfObjectBuffer(Bridge.Output);
  Bridge.Output := Command.OutData;
  Bridge.OutputSize := Command.OutSize;
end;

function CompatWritePdf(Data: Pointer): LongInt; cdecl;
begin
  WriteObjects(Data, False);
  Result := 0;
end;

function CompatBufferLength(Data: Pointer): SizeUInt; cdecl;
begin
  Result := TObjectBridge(Data).OutputSize;
end;

function CompatBuffer(Data: Pointer): PByte; cdecl;
begin
  Result := TObjectBridge(Data).Output;
end;

function CompatTrailer(Data: Pointer): TQObj; cdecl;
begin
  Result := Native(Data).Refer(moTrailer);
end;

function CompatRoot(Data: Pointer): TQObj; cdecl;
begin
  Result := Native(Data).Refer(moRoot);
end;

function CompatObjectReference(Data: Pointer; ObjId, Generation: LongInt): TQObj; cdecl;
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(0, 0, ObjId);
  Command.Option := Generation;
  Native(Data).Execute(moReference, Command);
  Result := Command.ResultRef;
end;

function CompatIndirect(Data: Pointer; Obj: TQObj): TQObj; cdecl;
begin
  Result := Native(Data).Refer(moIndirect, Obj);
end;

procedure CompatReleaseAll(Data: Pointer); cdecl;
begin
  ApplyObjectCommand(Data, moClearObjects);
end;

function CompatHasKind(Data: Pointer; Obj: TQObj; Kind: LongWord): LongInt;
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Obj);
  Native(Data).Execute(moKind, Command);
  Result := Ord((Command.Flags and Kind) <> 0);
end;

function CompatNumericValue(Data: Pointer; Obj: TQObj): Double; cdecl;
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Obj);
  Native(Data).Execute(moNumber, Command);
  Result := Command.OutNumber;
end;

function CompatName(Data: Pointer; Obj: TQObj): PAnsiChar; cdecl;
begin
  Result := TObjectBridge(Data).Borrow(Native(Data).ReadString(moName, Obj));
end;

function CompatStringValue(Data: Pointer; Obj: TQObj; Size: PSizeUInt;
  Op: TPdfObjectOperation): PAnsiChar;
var
  Value: RawByteString;
begin
  Value := Native(Data).ReadString(Op, Obj);
  Size^ := Length(Value);
  Result := TObjectBridge(Data).Borrow(Value);
end;

function CompatBinary(Data: Pointer; Obj: TQObj; Size: PSizeUInt): PAnsiChar; cdecl;
begin
  Result := CompatStringValue(Data, Obj, Size, moString);
end;

function CompatText(Data: Pointer; Obj: TQObj; Size: PSizeUInt): PAnsiChar; cdecl;
begin
  Result := CompatStringValue(Data, Obj, Size, moText);
end;

function CompatKey(Data: Pointer; Obj: TQObj; Key: PAnsiChar): TQObj; cdecl;
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Obj);
  Command.Name := Key;
  Native(Data).Execute(moDictGet, Command);
  Result := Command.ResultRef;
end;

function CompatHasKey(Data: Pointer; Obj: TQObj; Key: PAnsiChar): LongInt; cdecl;
begin
  Result := Ord(CompatKey(Data, Obj, Key) <> 0);
end;

procedure CompatStartKeys(Data: Pointer; Obj: TQObj); cdecl;
begin
  TObjectBridge(Data).KeyObject := Obj;
  TObjectBridge(Data).KeyIndex := 0;
  TObjectBridge(Data).KeyCount := Native(Data).IntegerResult(moDictCount, Obj);
end;

function CompatMoreKeys(Data: Pointer): LongInt; cdecl;
begin
  Result := Ord(TObjectBridge(Data).KeyIndex < TObjectBridge(Data).KeyCount);
end;

function CompatNextKey(Data: Pointer): PAnsiChar; cdecl;
var
  Bridge: TObjectBridge;
begin
  Bridge := TObjectBridge(Data);
  Result := Bridge.Borrow(Bridge.Store.ReadString(moDictKey, Bridge.KeyObject, Bridge.KeyIndex));
  Inc(Bridge.KeyIndex);
end;

function CompatArrayItem(Data: Pointer; Obj: TQObj; Index: LongInt): TQObj; cdecl;
begin
  Result := Native(Data).Refer(moArrayGet, Obj, Index);
end;

function CompatNull(Data: Pointer): TQObj; cdecl;
begin
  Result := 0;
end;

function CompatNewName(Data: Pointer; Value: PAnsiChar): TQObj; cdecl;
var
  Command: TPdfObjectCommand;
begin
  Command := Default(TPdfObjectCommand);
  Command.Name := Value;
  Native(Data).Execute(moNewName, Command);
  Result := Command.ResultRef;
end;

function CompatNewIntegral(Data: Pointer; Value: Int64; Op: TPdfObjectOperation): TQObj;
var
  Command: TPdfObjectCommand;
begin
  Command := Default(TPdfObjectCommand);
  Command.IntegerValue := Value;
  Native(Data).Execute(Op, Command);
  Result := Command.ResultRef;
end;

function CompatNewBool(Data: Pointer; Value: LongInt): TQObj; cdecl;
begin
  Result := CompatNewIntegral(Data, Value, moNewBool);
end;

function CompatNewInt(Data: Pointer; Value: Int64): TQObj; cdecl;
begin
  Result := CompatNewIntegral(Data, Value, moNewInt);
end;

function CompatNewReal(Data: Pointer; Value: Double; Decimals: LongInt): TQObj; cdecl;
var
  Command: TPdfObjectCommand;
begin
  Command := Default(TPdfObjectCommand);
  Command.Number := Value;
  Native(Data).Execute(moNewReal, Command);
  Result := Command.ResultRef;
end;

function CompatStringObject(Data: Pointer; Value: PAnsiChar; Size: SizeUInt;
  Op: TPdfObjectOperation): TQObj;
var
  Command: TPdfObjectCommand;
  Text: UTF8String;
  Wide: UnicodeString;
  Bytes: RawByteString;
  I, J: Integer;
begin
  Command := Default(TPdfObjectCommand);
  Command.Data := Value;
  Command.Size := Size;
  if (Op = moNewText) and (Size <> 0) then
  begin
    SetString(Text, Value, Size);
    if Pos(#0, Text) > 0 then
    begin
      Wide := UTF8Decode(Text);
      SetLength(Bytes, 2 + Length(Wide) * 2);
      Bytes[1] := #$FE;
      Bytes[2] := #$FF;
      for I := 1 to Length(Wide) do
      begin
        J := I * 2 + 1;
        Bytes[J] := AnsiChar(Ord(Wide[I]) shr 8);
        Bytes[J + 1] := AnsiChar(Ord(Wide[I]) and $FF);
      end;
      Command.Data := Pointer(Bytes);
      Command.Size := Length(Bytes);
      Op := moNewString;
    end
    else Command.Data := PAnsiChar(Text);
  end;
  Native(Data).Execute(Op, Command);
  Result := Command.ResultRef;
end;

function CompatNewString(Data: Pointer; Value: PAnsiChar; Size: SizeUInt): TQObj; cdecl;
begin
  Result := CompatStringObject(Data, Value, Size, moNewString);
end;

function CompatNewText(Data: Pointer; Value: PAnsiChar; Size: SizeUInt): TQObj; cdecl;
begin
  Result := CompatStringObject(Data, Value, Size, moNewText);
end;

procedure CompatReplaceStream(Data: Pointer; Obj: TQObj; Buffer: PByte; Size: SizeUInt;
  Filter, DecodeParams: TQObj); cdecl;
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Obj, Filter, DecodeParams);
  Command.Data := Buffer;
  Command.Size := Size;
  Native(Data).Execute(moStreamReplace, Command);
end;

function CompatReadStream(Data: Pointer; Obj: TQObj; Decode: LongInt;
  Filtered: PLongInt; Buffer: PPByte; Size: PSizeUInt): LongInt; cdecl;
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Obj);
  Command.Option := Decode;
  Command.Size := MaxPdfBytes;
  Native(Data).Execute(moStreamRead, Command);
  if Filtered <> nil then Filtered^ := Ord(Decode <> 0);
  Buffer^ := Command.OutData;
  Size^ := Command.OutSize;
  Result := 0;
end;

function CompatPageContent(Data: Pointer; Page: TQObj; Buffer: PPByte; Size: PSizeUInt): LongInt; cdecl;
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Page);
  Native(Data).Execute(moPageContent, Command);
  Buffer^ := Command.OutData;
  Size^ := Command.OutSize;
  Result := 0;
end;

procedure CompatFreeBuffer(Buffer: PPByte); cdecl;
begin
  FreePdfObjectBuffer(Buffer^);
  Buffer^ := nil;
end;

procedure CompatUpdateKey(Data: Pointer; Obj: TQObj; Key: PAnsiChar; Value: TQObj;
  Op: TPdfObjectOperation);
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Obj, Value);
  Command.Name := Key;
  Native(Data).Execute(Op, Command);
end;

procedure CompatPut(Data: Pointer; Obj: TQObj; Key: PAnsiChar; Value: TQObj); cdecl;
begin
  CompatUpdateKey(Data, Obj, Key, Value, moDictPut);
end;

procedure CompatRemove(Data: Pointer; Obj: TQObj; Key: PAnsiChar); cdecl;
begin
  CompatUpdateKey(Data, Obj, Key, 0, moDictDelete);
end;

procedure CompatAdd(Data: Pointer; Obj, Value: TQObj); cdecl;
begin
  ApplyObjectCommand(Data, moArrayAdd, Obj, Value);
end;

procedure CompatErase(Data: Pointer; Obj: TQObj; Index: LongInt); cdecl;
begin
  ApplyObjectCommand(Data, moArrayDelete, Obj, 0, Index);
end;

procedure CompatSetItem(Data: Pointer; Obj: TQObj; Index: LongInt; Value: TQObj); cdecl;
begin
  ApplyObjectCommand(Data, moArraySet, Obj, Value, Index);
end;

function CompatUnparse(Data: Pointer; Obj: TQObj): PAnsiChar; cdecl;
begin
  Result := TObjectBridge(Data).Borrow(Native(Data).ReadString(moSerializeObject, Obj));
end;

function CompatUnparseResolved(Data: Pointer; Obj: TQObj): PAnsiChar; cdecl;
begin
  Result := TObjectBridge(Data).Borrow(Native(Data).ReadString(moSerializeObject, Obj, 0, 1));
end;

function CompatCopyForeign(Data, Other: Pointer; Obj: TQObj): TQObj; cdecl;
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Obj);
  Command.Source := Native(Other).Native;
  Native(Data).Execute(moImport, Command);
  Result := Command.ResultRef;
end;

function CompatPage(Data: Pointer; Index: SizeUInt): TQObj; cdecl;
begin
  Result := Native(Data).Refer(moPage, 0, Index);
end;

function CompatResetPages(Data: Pointer): LongInt; cdecl;
begin
  ApplyObjectCommand(Data, moResetPageTree);
  Result := 0;
end;

function CompatFlattenPages(Data: Pointer): LongInt; cdecl;
begin
  ApplyObjectCommand(Data, moFlattenInheritance);
  Result := 0;
end;

procedure InsertPage(Data, Source: Pointer; Page: TQObj; Index: Integer);
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Page, 0, Index);
  Command.Source := Native(Source).Native;
  Native(Data).Execute(moInsertPage, Command);
end;

function CompatAddPage(Data, Source: Pointer; Page: TQObj; First: LongInt): LongInt; cdecl;
begin
  InsertPage(Data, Source, Page, Ord(First = 0) * -1);
  Result := 0;
end;

function CompatAddPageAt(Data, Source: Pointer; Page: TQObj; BeforePage: LongInt;
  Ref: TQObj): LongInt; cdecl;
var
  Index, Count, Number: Integer;
begin
  Count := Native(Data).IntegerResult(moPageCount);
  Number := Native(Data).IntegerResult(moObjectNumber, Ref);
  for Index := 0 to Count - 1 do
    if Native(Data).IntegerResult(moObjectNumber, CompatPage(Data, Index)) = Number then
    begin
      InsertPage(Data, Source, Page, Index + Ord(BeforePage = 0));
      Exit(0);
    end;
  raise EPdf.Create('The insertion point is no longer a page of this PDF');
end;

function CompatRemovePage(Data: Pointer; Page: TQObj): LongInt; cdecl;
begin
  ApplyObjectCommand(Data, moDeletePage, Page);
  Result := 0;
end;

function PdfXrefLength(Data: Pointer): LongInt;
begin
  Result := Native(Data).IntegerResult(moXrefLength);
end;

procedure WriteIncrementalObjects(Data: Pointer);
begin
  WriteObjects(Data, True);
end;

function ValidatePdfContent(Data: Pointer): Boolean;
var
  Command: TPdfObjectCommand;
begin
  Command := Default(TPdfObjectCommand);
  Command.Option := 2;
  Native(Data).Execute(moValidate, Command);
  Result := (Command.Flags and PdfValidatedJbig2FileHeader) <> 0;
end;

function ConvertPdfFontText(Data: Pointer; Font: TQObj; const Input: RawByteString;
  Encode: Boolean; out Metrics: TPdfTextMetrics): RawByteString;
var
  Command: TPdfObjectCommand;
  Operation: TPdfObjectOperation;
begin
  Command := ObjectCommand(Font);
  Command.Data := Pointer(Input);
  Command.Size := Length(Input);
  if Encode then Operation := moFontEncode else Operation := moTextShow;
  Native(Data).Execute(Operation, Command);
  try
    SetString(Result, PAnsiChar(Command.OutData), Command.OutSize);
    Metrics.Units := Command.OutNumber;
    Metrics.Glyphs := Command.OutInteger;
    Metrics.Spaces := Command.Flags;
  finally
    FreePdfObjectBuffer(Command.OutData);
  end;
end;

function PdfInlineImageSpan(Data: Pointer; Page: TQObj; Input: Pointer; Count: SizeUInt): SizeInt;
var
  Command: TPdfObjectCommand;
begin
  Command := ObjectCommand(Page);
  Command.Data := Input;
  Command.Size := Count;
  Native(Data).Execute(moInlineImageEnd, Command);
  if (Command.OutInteger < 1) or (QWord(Command.OutInteger) > Count) then
    raise EPdf.Create('The inline image boundary is outside the page content');
  Result := Command.OutInteger;
end;

function CompatIsDictionary(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := CompatHasKind(Data, Obj, PdfObjectDictionary);
end;

function CompatIsArray(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := CompatHasKind(Data, Obj, PdfObjectArray);
end;

function CompatIsString(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := CompatHasKind(Data, Obj, PdfObjectString);
end;

function CompatIsStream(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := CompatHasKind(Data, Obj, PdfObjectStream);
end;

function CompatIsNull(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := CompatHasKind(Data, Obj, PdfObjectNull);
end;

function CompatIsName(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := CompatHasKind(Data, Obj, PdfObjectName);
end;

function CompatIsNumber(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := CompatHasKind(Data, Obj, PdfObjectNumber);
end;

function CompatIsBoolean(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := CompatHasKind(Data, Obj, PdfObjectBoolean);
end;

function CompatIsInteger(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := CompatHasKind(Data, Obj, PdfObjectInteger);
end;

function CompatBooleanValue(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := Native(Data).IntegerResult(moBool, Obj);
end;

function CompatIntegerValue(Data: Pointer; Obj: TQObj): Int64; cdecl;
begin
  Result := Native(Data).IntegerResult(moInteger, Obj);
end;

function CompatArrayCount(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := Native(Data).IntegerResult(moArrayCount, Obj);
end;

function CompatObjectNumber(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := Native(Data).IntegerResult(moObjectNumber, Obj);
end;

function CompatGeneration(Data: Pointer; Obj: TQObj): LongInt; cdecl;
begin
  Result := Native(Data).IntegerResult(moGeneration, Obj);
end;

function CompatPageCount(Data: Pointer): LongInt; cdecl;
begin
  Result := Native(Data).IntegerResult(moPageCount);
end;

function CompatNewArray(Data: Pointer): TQObj; cdecl;
begin
  Result := Native(Data).Refer(moNewArray);
end;

function CompatNewDict(Data: Pointer): TQObj; cdecl;
begin
  Result := Native(Data).Refer(moNewDict);
end;

function CompatNewStream(Data: Pointer): TQObj; cdecl;
begin
  Result := Native(Data).Refer(moNewStream);
end;

function CompatStreamDict(Data: Pointer; Obj: TQObj): TQObj; cdecl;
begin
  Result := Native(Data).Refer(moStreamDict, Obj);
end;

procedure BindLibrary;
begin
  qpdf_init := @CompatInit;
  qpdf_cleanup := @CompatCleanup;
  qpdf_more_warnings := @CompatWarnings;
  qpdf_next_warning := @CompatNextWarning;
  qpdf_get_error_full_text := @CompatDiagnostic;
  qpdf_read_memory := @CompatOpen;
  qpdf_empty_pdf := @CompatEmpty;
  qpdf_check_pdf := @CompatCheck;
  qpdf_get_pdf_version := @CompatVersion;
  qpdf_is_encrypted := @CompatEncrypted;
  qpdf_is_linearized := @CompatLinearized;
  qpdf_init_write_memory := @CompatResetWrite;
  qpdf_get_buffer_length := @CompatBufferLength;
  qpdf_get_buffer := @CompatBuffer;
  qpdf_write := @CompatWritePdf;
  qpdf_set_preserve_encryption := @CompatPreserveEncryption;
  qpdf_set_r6_encryption_parameters2 := @CompatProtect;
  qpdf_set_object_stream_mode := @CompatObjectStreams;
  qpdf_set_minimum_pdf_version := @CompatMinVersion;
  qpdf_get_trailer := @CompatTrailer;
  qpdf_get_root := @CompatRoot;
  qpdf_get_object_by_id := @CompatObjectReference;
  qpdf_make_indirect_object := @CompatIndirect;
  qpdf_oh_release_all := @CompatReleaseAll;
  qpdf_oh_get_numeric_value := @CompatNumericValue;
  qpdf_oh_get_name := @CompatName;
  qpdf_oh_get_binary_utf8_value := @CompatText;
  qpdf_oh_get_binary_string_value := @CompatBinary;
  qpdf_oh_has_key := @CompatHasKey;
  qpdf_oh_get_key := @CompatKey;
  qpdf_oh_begin_dict_key_iter := @CompatStartKeys;
  qpdf_oh_dict_more_keys := @CompatMoreKeys;
  qpdf_oh_dict_next_key := @CompatNextKey;
  qpdf_oh_get_array_item := @CompatArrayItem;
  qpdf_oh_new_null := @CompatNull;
  qpdf_oh_new_name := @CompatNewName;
  qpdf_oh_new_bool := @CompatNewBool;
  qpdf_oh_new_integer := @CompatNewInt;
  qpdf_oh_new_real_from_double := @CompatNewReal;
  qpdf_oh_new_binary_unicode_string := @CompatNewText;
  qpdf_oh_new_binary_string := @CompatNewString;
  qpdf_oh_replace_stream_data := @CompatReplaceStream;
  qpdf_oh_get_stream_data := @CompatReadStream;
  qpdf_oh_get_page_content_data := @CompatPageContent;
  qpdf_oh_free_buffer := @CompatFreeBuffer;
  qpdf_oh_replace_key := @CompatPut;
  qpdf_oh_remove_key := @CompatRemove;
  qpdf_oh_append_item := @CompatAdd;
  qpdf_oh_erase_item := @CompatErase;
  qpdf_oh_set_array_item := @CompatSetItem;
  qpdf_oh_unparse := @CompatUnparse;
  qpdf_oh_unparse_resolved := @CompatUnparseResolved;
  qpdf_oh_copy_foreign_object := @CompatCopyForeign;
  qpdf_get_page_n := @CompatPage;
  qpdf_update_all_pages_cache := @CompatResetPages;
  qpdf_push_inherited_attributes_to_page := @CompatFlattenPages;
  qpdf_add_page := @CompatAddPage;
  qpdf_add_page_at := @CompatAddPageAt;
  qpdf_remove_page := @CompatRemovePage;
  qpdf_oh_is_dictionary := @CompatIsDictionary;
  qpdf_oh_is_array := @CompatIsArray;
  qpdf_oh_is_string := @CompatIsString;
  qpdf_oh_is_stream := @CompatIsStream;
  qpdf_oh_is_null := @CompatIsNull;
  qpdf_oh_is_name := @CompatIsName;
  qpdf_oh_is_number := @CompatIsNumber;
  qpdf_oh_is_bool := @CompatIsBoolean;
  qpdf_oh_is_integer := @CompatIsInteger;
  qpdf_oh_get_bool_value := @CompatBooleanValue;
  qpdf_oh_get_int_value := @CompatIntegerValue;
  qpdf_oh_get_array_n_items := @CompatArrayCount;
  qpdf_oh_get_object_id := @CompatObjectNumber;
  qpdf_oh_get_generation := @CompatGeneration;
  qpdf_get_num_pages := @CompatPageCount;
  qpdf_oh_new_array := @CompatNewArray;
  qpdf_oh_new_dictionary := @CompatNewDict;
  qpdf_oh_new_stream := @CompatNewStream;
  qpdf_oh_get_dict := @CompatStreamDict;
end;
