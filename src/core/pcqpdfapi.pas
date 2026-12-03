unit pcqpdfapi;
{$mode objfpc}{$H+}{$packrecords c}
interface
uses Windows;

type
  TQObj = LongWord;
  PSizeUInt = ^SizeUInt;
  PPByte = ^PByte;
  TQJsonWriter = function(Data: Pointer; Size: SizeUInt; State: Pointer): LongInt; cdecl;

var
  qpdf_init: function: Pointer; cdecl;
  qpdf_cleanup: procedure(Data: PPointer); cdecl;
  qpdf_get_qpdf_version: function: PAnsiChar; cdecl;
  qpdf_has_error: function(Data: Pointer): LongInt; cdecl;
  qpdf_get_error: function(Data: Pointer): Pointer; cdecl;
  qpdf_more_warnings: function(Data: Pointer): LongInt; cdecl;
  qpdf_next_warning: function(Data: Pointer): Pointer; cdecl;
  qpdf_get_error_full_text: function(Data, Error: Pointer): PAnsiChar; cdecl;
  qpdf_get_error_code: function(Data, Error: Pointer): LongInt; cdecl;
  qpdf_set_suppress_warnings: procedure(Data: Pointer; Value: LongInt); cdecl;
  qpdf_read_memory: function(Data: Pointer; Description, Buffer: PAnsiChar; Size: QWord; Password: PAnsiChar): LongInt; cdecl;
  qpdf_empty_pdf: function(Data: Pointer): LongInt; cdecl;
  qpdf_check_pdf: function(Data: Pointer): LongInt; cdecl;
  qpdf_get_pdf_version: function(Data: Pointer): PAnsiChar; cdecl;
  qpdf_write_json: function(Data: Pointer; Version: LongInt; Callback: TQJsonWriter;
    State: Pointer; Decode, Streams: LongInt; Prefix: PAnsiChar; Wanted: PPAnsiChar): LongInt; cdecl;
  qpdf_is_encrypted: function(Data: Pointer): LongInt; cdecl;
  qpdf_is_linearized: function(Data: Pointer): LongInt; cdecl;
  qpdf_init_write_memory: function(Data: Pointer): LongInt; cdecl;
  qpdf_get_buffer_length: function(Data: Pointer): SizeUInt; cdecl;
  qpdf_get_buffer: function(Data: Pointer): PByte; cdecl;
  qpdf_write: function(Data: Pointer): LongInt; cdecl;
  qpdf_set_preserve_encryption: procedure(Data: Pointer; Value: LongInt); cdecl;
  qpdf_set_r6_encryption_parameters2: procedure(Data: Pointer; UserPass, OwnerPass: PAnsiChar; Accessibility, ExtractContent, Assemble, Annotate, FillForms, EditOther, Print, EncryptMetadata: LongInt); cdecl;
  qpdf_set_r2_encryption_parameters_insecure: procedure(Data: Pointer; UserPass, OwnerPass: PAnsiChar;
    AllowPrint, AllowModify, AllowExtract, AllowAnnotate: LongInt); cdecl;
  qpdf_set_r4_encryption_parameters_insecure: procedure(Data: Pointer; UserPass, OwnerPass: PAnsiChar;
    Accessibility, ExtractContent, Assemble, Annotate, FillForms, EditOther, Print, EncryptMetadata,
    UseAes: LongInt); cdecl;
  qpdf_set_object_stream_mode: procedure(Data: Pointer; Mode: LongInt); cdecl;
  qpdf_set_minimum_pdf_version: procedure(Data: Pointer; Version: PAnsiChar); cdecl;
  qpdf_get_trailer: function(Data: Pointer): TQObj; cdecl;
  qpdf_get_root: function(Data: Pointer): TQObj; cdecl;
  qpdf_get_object_by_id: function(Data: Pointer; ObjId, Generation: LongInt): TQObj; cdecl;
  qpdf_make_indirect_object: function(Data: Pointer; Obj: TQObj): TQObj; cdecl;
  qpdf_oh_release: procedure(Data: Pointer; Obj: TQObj); cdecl;
  qpdf_oh_release_all: procedure(Data: Pointer); cdecl;
  qpdf_oh_is_dictionary: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_array: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_string: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_stream: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_indirect: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_null: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_name: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_number: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_bool: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_get_bool_value: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_integer: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_get_numeric_value: function(Data: Pointer; Obj: TQObj): Double; cdecl;
  qpdf_oh_get_int_value: function(Data: Pointer; Obj: TQObj): Int64; cdecl;
  qpdf_oh_get_name: function(Data: Pointer; Obj: TQObj): PAnsiChar; cdecl;
  qpdf_oh_get_binary_utf8_value: function(Data: Pointer; Obj: TQObj; Size: PSizeUInt): PAnsiChar; cdecl;
  qpdf_oh_get_binary_string_value: function(Data: Pointer; Obj: TQObj; Size: PSizeUInt): PAnsiChar; cdecl;
  qpdf_oh_has_key: function(Data: Pointer; Obj: TQObj; Key: PAnsiChar): LongInt; cdecl;
  qpdf_oh_get_key: function(Data: Pointer; Obj: TQObj; Key: PAnsiChar): TQObj; cdecl;
  qpdf_oh_begin_dict_key_iter: procedure(Data: Pointer; Obj: TQObj); cdecl;
  qpdf_oh_dict_more_keys: function(Data: Pointer): LongInt; cdecl;
  qpdf_oh_dict_next_key: function(Data: Pointer): PAnsiChar; cdecl;
  qpdf_oh_get_array_n_items: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_get_array_item: function(Data: Pointer; Obj: TQObj; Index: LongInt): TQObj; cdecl;
  qpdf_oh_new_null: function(Data: Pointer): TQObj; cdecl;
  qpdf_oh_new_array: function(Data: Pointer): TQObj; cdecl;
  qpdf_oh_new_dictionary: function(Data: Pointer): TQObj; cdecl;
  qpdf_oh_new_name: function(Data: Pointer; Value: PAnsiChar): TQObj; cdecl;
  qpdf_oh_new_bool: function(Data: Pointer; Value: LongInt): TQObj; cdecl;
  qpdf_oh_new_integer: function(Data: Pointer; Value: Int64): TQObj; cdecl;
  qpdf_oh_new_real_from_double: function(Data: Pointer; Value: Double; Decimals: LongInt): TQObj; cdecl;
  qpdf_oh_new_binary_unicode_string: function(Data: Pointer; Value: PAnsiChar; Size: SizeUInt): TQObj; cdecl;
  qpdf_oh_new_binary_string: function(Data: Pointer; Value: PAnsiChar; Size: SizeUInt): TQObj; cdecl;
  qpdf_oh_new_stream: function(Data: Pointer): TQObj; cdecl;
  qpdf_oh_replace_stream_data: procedure(Data: Pointer; Obj: TQObj; Buffer: PByte; Size: SizeUInt; Filter, DecodeParams: TQObj); cdecl;
  qpdf_oh_get_stream_data: function(Data: Pointer; Obj: TQObj; Decode: LongInt; Filtered: PLongInt; Buffer: PPByte; Size: PSizeUInt): LongInt; cdecl;
  qpdf_oh_get_page_content_data: function(Data: Pointer; Page: TQObj; Buffer: PPByte; Size: PSizeUInt): LongInt; cdecl;
  qpdf_oh_free_buffer: procedure(Buffer: PPByte); cdecl;
  qpdf_oh_replace_key: procedure(Data: Pointer; Obj: TQObj; Key: PAnsiChar; Value: TQObj); cdecl;
  qpdf_oh_remove_key: procedure(Data: Pointer; Obj: TQObj; Key: PAnsiChar); cdecl;
  qpdf_oh_append_item: procedure(Data: Pointer; Obj, Value: TQObj); cdecl;
  qpdf_oh_erase_item: procedure(Data: Pointer; Obj: TQObj; Index: LongInt); cdecl;
  qpdf_oh_set_array_item: procedure(Data: Pointer; Obj: TQObj; Index: LongInt; Value: TQObj); cdecl;
  qpdf_oh_get_dict: function(Data: Pointer; Stream: TQObj): TQObj; cdecl;
  qpdf_oh_get_object_id: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_get_generation: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_unparse: function(Data: Pointer; Obj: TQObj): PAnsiChar; cdecl;
  qpdf_oh_unparse_resolved: function(Data: Pointer; Obj: TQObj): PAnsiChar; cdecl;
  qpdf_oh_copy_foreign_object: function(Data, Other: Pointer; Obj: TQObj): TQObj; cdecl;
  qpdf_get_num_pages: function(Data: Pointer): LongInt; cdecl;
  qpdf_get_page_n: function(Data: Pointer; Index: SizeUInt): TQObj; cdecl;
  qpdf_update_all_pages_cache: function(Data: Pointer): LongInt; cdecl;
  qpdf_push_inherited_attributes_to_page: function(Data: Pointer): LongInt; cdecl;
  qpdf_add_page: function(Data, Source: Pointer; Page: TQObj; First: LongInt): LongInt; cdecl;
  qpdf_add_page_at: function(Data, Source: Pointer; Page: TQObj; BeforePage: LongInt; Ref: TQObj): LongInt; cdecl;
  qpdf_remove_page: function(Data: Pointer; Page: TQObj): LongInt; cdecl;

procedure LoadQpdf;

implementation
uses SysUtils, pcbase;

var
  LibraryHandle: HMODULE;
  LoadLock: TRTLCriticalSection;

procedure Bind(var Proc; const Symbol: PAnsiChar);
begin
  Pointer(Proc) := GetProcAddress(LibraryHandle, Symbol);
  if Pointer(Proc) = nil then raise EPdf.Create('Dependency is missing export ' + string(Symbol));
end;

procedure BindLibrary;
var
  Pending: HMODULE;
begin
  if LibraryHandle <> 0 then Exit;
  Pending := SecureLibrary('qpdf30.dll');
  LibraryHandle := Pending;
  try
    Bind(qpdf_init, 'qpdf_init');
    Bind(qpdf_cleanup, 'qpdf_cleanup');
    Bind(qpdf_get_qpdf_version, 'qpdf_get_qpdf_version');
    Bind(qpdf_has_error, 'qpdf_has_error');
    Bind(qpdf_get_error, 'qpdf_get_error');
    Bind(qpdf_more_warnings, 'qpdf_more_warnings');
    Bind(qpdf_next_warning, 'qpdf_next_warning');
    Bind(qpdf_get_error_full_text, 'qpdf_get_error_full_text');
    Bind(qpdf_get_error_code, 'qpdf_get_error_code');
    Bind(qpdf_set_suppress_warnings, 'qpdf_set_suppress_warnings');
    Bind(qpdf_read_memory, 'qpdf_read_memory');
    Bind(qpdf_empty_pdf, 'qpdf_empty_pdf');
    Bind(qpdf_check_pdf, 'qpdf_check_pdf');
    Bind(qpdf_get_pdf_version, 'qpdf_get_pdf_version');
    Bind(qpdf_write_json, 'qpdf_write_json');
    Bind(qpdf_is_encrypted, 'qpdf_is_encrypted');
    Bind(qpdf_is_linearized, 'qpdf_is_linearized');
    Bind(qpdf_init_write_memory, 'qpdf_init_write_memory');
    Bind(qpdf_get_buffer_length, 'qpdf_get_buffer_length');
    Bind(qpdf_get_buffer, 'qpdf_get_buffer');
    Bind(qpdf_write, 'qpdf_write');
    Bind(qpdf_set_preserve_encryption, 'qpdf_set_preserve_encryption');
    Bind(qpdf_set_r6_encryption_parameters2, 'qpdf_set_r6_encryption_parameters2');
    Bind(qpdf_set_r2_encryption_parameters_insecure, 'qpdf_set_r2_encryption_parameters_insecure');
    Bind(qpdf_set_r4_encryption_parameters_insecure, 'qpdf_set_r4_encryption_parameters_insecure');
    Bind(qpdf_set_object_stream_mode, 'qpdf_set_object_stream_mode');
    Bind(qpdf_set_minimum_pdf_version, 'qpdf_set_minimum_pdf_version');
    Bind(qpdf_get_trailer, 'qpdf_get_trailer');
    Bind(qpdf_get_root, 'qpdf_get_root');
    Bind(qpdf_get_object_by_id, 'qpdf_get_object_by_id');
    Bind(qpdf_make_indirect_object, 'qpdf_make_indirect_object');
    Bind(qpdf_oh_release, 'qpdf_oh_release');
    Bind(qpdf_oh_release_all, 'qpdf_oh_release_all');
    Bind(qpdf_oh_is_dictionary, 'qpdf_oh_is_dictionary');
    Bind(qpdf_oh_is_array, 'qpdf_oh_is_array');
    Bind(qpdf_oh_is_string, 'qpdf_oh_is_string');
    Bind(qpdf_oh_is_stream, 'qpdf_oh_is_stream');
    Bind(qpdf_oh_is_indirect, 'qpdf_oh_is_indirect');
    Bind(qpdf_oh_is_null, 'qpdf_oh_is_null');
    Bind(qpdf_oh_is_name, 'qpdf_oh_is_name');
    Bind(qpdf_oh_is_number, 'qpdf_oh_is_number');
    Bind(qpdf_oh_is_bool, 'qpdf_oh_is_bool');
    Bind(qpdf_oh_get_bool_value, 'qpdf_oh_get_bool_value');
    Bind(qpdf_oh_is_integer, 'qpdf_oh_is_integer');
    Bind(qpdf_oh_get_numeric_value, 'qpdf_oh_get_numeric_value');
    Bind(qpdf_oh_get_int_value, 'qpdf_oh_get_int_value');
    Bind(qpdf_oh_get_name, 'qpdf_oh_get_name');
    Bind(qpdf_oh_get_binary_utf8_value, 'qpdf_oh_get_binary_utf8_value');
    Bind(qpdf_oh_get_binary_string_value, 'qpdf_oh_get_binary_string_value');
    Bind(qpdf_oh_has_key, 'qpdf_oh_has_key');
    Bind(qpdf_oh_get_key, 'qpdf_oh_get_key');
    Bind(qpdf_oh_begin_dict_key_iter, 'qpdf_oh_begin_dict_key_iter');
    Bind(qpdf_oh_dict_more_keys, 'qpdf_oh_dict_more_keys');
    Bind(qpdf_oh_dict_next_key, 'qpdf_oh_dict_next_key');
    Bind(qpdf_oh_get_array_n_items, 'qpdf_oh_get_array_n_items');
    Bind(qpdf_oh_get_array_item, 'qpdf_oh_get_array_item');
    Bind(qpdf_oh_new_null, 'qpdf_oh_new_null');
    Bind(qpdf_oh_new_array, 'qpdf_oh_new_array');
    Bind(qpdf_oh_new_dictionary, 'qpdf_oh_new_dictionary');
    Bind(qpdf_oh_new_name, 'qpdf_oh_new_name');
    Bind(qpdf_oh_new_bool, 'qpdf_oh_new_bool');
    Bind(qpdf_oh_new_integer, 'qpdf_oh_new_integer');
    Bind(qpdf_oh_new_real_from_double, 'qpdf_oh_new_real_from_double');
    Bind(qpdf_oh_new_binary_unicode_string, 'qpdf_oh_new_binary_unicode_string');
    Bind(qpdf_oh_new_binary_string, 'qpdf_oh_new_binary_string');
    Bind(qpdf_oh_new_stream, 'qpdf_oh_new_stream');
    Bind(qpdf_oh_replace_stream_data, 'qpdf_oh_replace_stream_data');
    Bind(qpdf_oh_get_stream_data, 'qpdf_oh_get_stream_data');
    Bind(qpdf_oh_get_page_content_data, 'qpdf_oh_get_page_content_data');
    Bind(qpdf_oh_free_buffer, 'qpdf_oh_free_buffer');
    Bind(qpdf_oh_replace_key, 'qpdf_oh_replace_key');
    Bind(qpdf_oh_remove_key, 'qpdf_oh_remove_key');
    Bind(qpdf_oh_append_item, 'qpdf_oh_append_item');
    Bind(qpdf_oh_erase_item, 'qpdf_oh_erase_item');
    Bind(qpdf_oh_set_array_item, 'qpdf_oh_set_array_item');
    Bind(qpdf_oh_get_dict, 'qpdf_oh_get_dict');
    Bind(qpdf_oh_get_object_id, 'qpdf_oh_get_object_id');
    Bind(qpdf_oh_get_generation, 'qpdf_oh_get_generation');
    Bind(qpdf_oh_unparse, 'qpdf_oh_unparse');
    Bind(qpdf_oh_unparse_resolved, 'qpdf_oh_unparse_resolved');
    Bind(qpdf_oh_copy_foreign_object, 'qpdf_oh_copy_foreign_object');
    Bind(qpdf_get_num_pages, 'qpdf_get_num_pages');
    Bind(qpdf_get_page_n, 'qpdf_get_page_n');
    Bind(qpdf_update_all_pages_cache, 'qpdf_update_all_pages_cache');
    Bind(qpdf_push_inherited_attributes_to_page, 'qpdf_push_inherited_attributes_to_page');
    Bind(qpdf_add_page, 'qpdf_add_page');
    Bind(qpdf_add_page_at, 'qpdf_add_page_at');
    Bind(qpdf_remove_page, 'qpdf_remove_page');
  except
    LibraryHandle := 0;
    FreeLibrary(Pending);
    raise;
  end;
end;

procedure LoadQpdf;
begin
  EnterCriticalSection(LoadLock);
  try
    BindLibrary;
  finally
    LeaveCriticalSection(LoadLock);
  end;
end;

initialization
  InitCriticalSection(LoadLock);
finalization
  if LibraryHandle <> 0 then
  begin
    FreeLibrary(LibraryHandle);
  end;
  DoneCriticalSection(LoadLock);
end.
