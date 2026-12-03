unit pcqpdfapi;
{$mode objfpc}{$H+}{$packrecords c}
interface
uses Windows;

type
  TQObj = LongWord;
  PSizeUInt = ^SizeUInt;
  PPByte = ^PByte;

var
  qpdf_init: function: Pointer; cdecl;
  qpdf_cleanup: procedure(Data: PPointer); cdecl;
  qpdf_more_warnings: function(Data: Pointer): LongInt; cdecl;
  qpdf_next_warning: function(Data: Pointer): Pointer; cdecl;
  qpdf_get_error_full_text: function(Data, Error: Pointer): PAnsiChar; cdecl;
  qpdf_read_memory: function(Data: Pointer; Description, Buffer: PAnsiChar; Size: QWord; Password: PAnsiChar): LongInt; cdecl;
  qpdf_empty_pdf: function(Data: Pointer): LongInt; cdecl;
  qpdf_check_pdf: function(Data: Pointer): LongInt; cdecl;
  qpdf_get_pdf_version: function(Data: Pointer): PAnsiChar; cdecl;
  qpdf_is_encrypted: function(Data: Pointer): LongInt; cdecl;
  qpdf_is_linearized: function(Data: Pointer): LongInt; cdecl;
  qpdf_init_write_memory: function(Data: Pointer): LongInt; cdecl;
  qpdf_get_buffer_length: function(Data: Pointer): SizeUInt; cdecl;
  qpdf_get_buffer: function(Data: Pointer): PByte; cdecl;
  qpdf_write: function(Data: Pointer): LongInt; cdecl;
  qpdf_set_preserve_encryption: procedure(Data: Pointer; Value: LongInt); cdecl;
  qpdf_set_r6_encryption_parameters2: procedure(Data: Pointer; UserPass, OwnerPass: PAnsiChar; Accessibility, ExtractContent, Assemble, Annotate, FillForms, EditOther, Print, EncryptMetadata: LongInt); cdecl;
  qpdf_set_object_stream_mode: procedure(Data: Pointer; Mode: LongInt); cdecl;
  qpdf_set_minimum_pdf_version: procedure(Data: Pointer; Version: PAnsiChar); cdecl;
  qpdf_get_trailer: function(Data: Pointer): TQObj; cdecl;
  qpdf_get_root: function(Data: Pointer): TQObj; cdecl;
  qpdf_get_object_by_id: function(Data: Pointer; ObjId, Generation: LongInt): TQObj; cdecl;
  qpdf_make_indirect_object: function(Data: Pointer; Obj: TQObj): TQObj; cdecl;
  qpdf_oh_release_all: procedure(Data: Pointer); cdecl;
  qpdf_oh_is_dictionary: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_array: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_string: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
  qpdf_oh_is_stream: function(Data: Pointer; Obj: TQObj): LongInt; cdecl;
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

type
  TPdfTextMetrics = record
    Units: Double;
    Glyphs, Spaces: Integer;
  end;

function PdfXrefLength(Data: Pointer): LongInt;
procedure WriteIncrementalObjects(Data: Pointer);
function ValidatePdfContent(Data: Pointer): Boolean;
function ConvertPdfFontText(Data: Pointer; Font: TQObj; const Input: RawByteString;
  Encode: Boolean; out Metrics: TPdfTextMetrics): RawByteString;
function PdfInlineImageSpan(Data: Pointer; Page: TQObj; Input: Pointer; Count: SizeUInt): SizeInt;

implementation
uses SysUtils, pcbase, pcmupdfobjects;

{$I pcqpdf_mupdf.inc}

procedure LoadQpdf;
begin
  LoadPdfObjectStore;
end;

initialization
  BindLibrary;
end.
