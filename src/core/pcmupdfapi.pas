unit pcmupdfapi;

{$mode objfpc}{$H+}{$codepage utf8}{$packrecords c}{$pointermath on}

interface

uses Windows;

const
  PCMABIVersion = 2;
  PCM_OK = 0;
  PCM_INVALID = 1;
  PCM_ERROR = 2;
  PCM_PASSWORD = 3;
  PCM_CANCELLED = 4;
  PCM_RANGE = 5;

  PCM_RENDER_ANNOTATIONS = 1;
  PCM_RENDER_PRINT = 2;
  PCM_RENDER_HIGHLIGHT_FIELDS = 4;

  PCM_CHAR_BOLD = 1;
  PCM_CHAR_ITALIC = 2;
  PCM_CHAR_LINE_BREAK = 4;
  PCM_CHAR_VERTICAL = 8;
  PCM_CHAR_RTL = 16;

  PCM_VIEW_FIT = 1;
  PCM_VIEW_WIDTH = 2;
  PCM_VIEW_HEIGHT = 3;
  PCM_VIEW_RECT = 4;

type
  TPCMError = record
    Message: array[0..511] of AnsiChar;
  end;

  TPCMDocInfo = record
    PageCount, Revision, Owner, Repaired, FormType: LongInt;
    Permissions: LongWord;
  end;

  TPCMRect = record
    Left, Bottom, Right, Top: Single;
  end;

  TPCMMatrix = record
    A, B, C, D, E, F: Single;
  end;

  TPCMPageInfo = record
    Crop: TPCMRect;
    PDFToDisplay: TPCMMatrix;
    Width, Height: Single;
    QuarterTurns: LongInt;
  end;

  TPCMChar = record
    Codepoint, Line, Flags: LongWord;
    Size, OriginX, OriginY: Single;
    Bounds: TPCMRect;
  end;
  PPCMChar = ^TPCMChar;

  TPCMTile = record
    Left, Top, Right, Bottom: LongInt;
  end;

  TPCMDestination = record
    Page, Kind: LongInt;
    Coordinates: LongWord;
    X, Y, Width, Height, Zoom: Single;
  end;

  TPCMBookmark = record
    Title: PAnsiChar;
    Parent: LongInt;
    Destination: TPCMDestination;
  end;
  PPCMBookmark = ^TPCMBookmark;

  TPCMFieldOption = record
    Title: PAnsiChar;
    Selected: LongInt;
  end;
  PPCMFieldOption = ^TPCMFieldOption;

  TPCMField = record
    Name, Value, Tooltip, ExportValue: PAnsiChar;
    Options: PPCMFieldOption;
    Bounds: TPCMRect;
    Kind, Flags, OptionCount: LongInt;
  end;
  PPCMField = ^TPCMField;

  TPCMBuffer = record
    Data: PByte;
    Length: SizeUInt;
    Owner: Pointer;
  end;

  TPCMSignature = record
    SubFilter, Reason, Time: PAnsiChar;
    Contents: PByte;
    ContentLength: SizeUInt;
    ByteRange: array[0..15] of LongInt;
    RangeCount, Certification: LongInt;
  end;
  PPCMSignature = ^TPCMSignature;

  TPCMRedaction = record
    Box: TPCMRect;
    Page: LongInt;
    RGB: LongWord;
  end;
  PPCMRedaction = ^TPCMRedaction;
  TPCMCancel = function(User: Pointer): LongInt; cdecl;

var
  PCMVersion: function: PAnsiChar; cdecl;
  PCMDocOpen: function(Bytes: Pointer; Length: SizeUInt; Password: PAnsiChar;
    out Doc: Pointer; out Info: TPCMDocInfo; out Error: TPCMError): LongInt; cdecl;
  PCMDocDrop: procedure(Doc: Pointer); cdecl;
  PCMDocPageInfo: function(Doc: Pointer; Index: LongInt; out Info: TPCMPageInfo;
    out Error: TPCMError): LongInt; cdecl;
  PCMPageOpen: function(Doc: Pointer; Index: LongInt; out Page: Pointer;
    out Info: TPCMPageInfo; out Error: TPCMError): LongInt; cdecl;
  PCMPageDrop: procedure(Page: Pointer); cdecl;
  PCMPageText: function(Page: Pointer; out Characters: PPCMChar; out Count: SizeUInt;
    out Error: TPCMError): LongInt; cdecl;
  PCMPageRender: function(Page: Pointer; Width, Height, QuarterTurns: LongInt;
    constref Tile: TPCMTile; Flags: LongWord; BGRA: Pointer; Length: SizeUInt;
    CancelEvent: THandle; out Error: TPCMError): LongInt; cdecl;
  PCMDocLabel: function(Doc: Pointer; Index: LongInt; Text: PAnsiChar; Capacity: SizeUInt;
    out Needed: SizeUInt; out Error: TPCMError): LongInt; cdecl;
  PCMDocMetadata: function(Doc: Pointer; Key, Text: PAnsiChar; Capacity: SizeUInt;
    out Needed: SizeUInt; out Error: TPCMError): LongInt; cdecl;
  PCMDocBookmarks: function(Doc: Pointer; out Items: PPCMBookmark; out Count: SizeUInt;
    out Error: TPCMError): LongInt; cdecl;
  PCMDocNamedPage: function(Doc: Pointer; Name: PAnsiChar; out Target: LongInt;
    out Error: TPCMError): LongInt; cdecl;
  PCMPageLink: function(Page: Pointer; X, Y: Double; out Destination: TPCMDestination; out URI: PAnsiChar;
    out Error: TPCMError): LongInt; cdecl;
  PCMPageFields: function(Page: Pointer; out Items: PPCMField; out Count: SizeUInt;
    out Error: TPCMError): LongInt; cdecl;
  PCMPageFieldsWithFlags: function(Page: Pointer; out Items: PPCMField; out AnnotationFlags: PLongInt; out Count: SizeUInt;
    out Error: TPCMError): LongInt; cdecl;
  PCMPageFillCandidate: function(Page: Pointer; X, Y: Double; out Found: LongInt;
    out Error: TPCMError): LongInt; cdecl;
  PCMDocAttachmentCount: function(Doc: Pointer; out Count: SizeUInt;
    out Error: TPCMError): LongInt; cdecl;
  PCMDocAttachmentName: function(Doc: Pointer; Index: LongInt; out Name: PAnsiChar;
    out Error: TPCMError): LongInt; cdecl;
  PCMDocAttachment: function(Doc: Pointer; Index: LongInt; out Buffer: TPCMBuffer;
    out Error: TPCMError): LongInt; cdecl;
  PCMDocBufferDrop: procedure(Doc: Pointer; var Buffer: TPCMBuffer); cdecl;
  PCMDocSignatures: function(Doc: Pointer; out Items: PPCMSignature; out Count: SizeUInt;
    out Error: TPCMError): LongInt; cdecl;
  PCMDocImage: function(Doc: Pointer; Number, Generation: LongInt; out Buffer: TPCMBuffer;
    out Width, Height: LongInt; out Error: TPCMError): LongInt; cdecl;
  PCMDocFlatten: function(Doc: Pointer; Pages: PLongInt; Count: SizeUInt; ForPrint: LongInt;
    out Buffer: TPCMBuffer; out Error: TPCMError): LongInt; cdecl;
  PCMDocRedact: function(Doc: Pointer; Redactions: PPCMRedaction; Count: SizeUInt;
    Cancel: TPCMCancel; User: Pointer; out Buffer: TPCMBuffer; out Error: TPCMError): LongInt; cdecl;

procedure PCMLoad;
procedure PCMBind(var Target; const Symbol: PAnsiChar);
procedure PCMCheck(Status: LongInt; const Error: TPCMError; const Operation: string);

implementation

uses SysUtils, pcbase;

var
  LibraryHandle: HMODULE;
  LoadLock: TRTLCriticalSection;

procedure Bind(Handle: HMODULE; var Target; const Symbol: PAnsiChar);
begin
  Pointer(Target) := GetProcAddress(Handle, Symbol);
  if Pointer(Target) = nil then raise EPdf.Create('MuPDF bridge is missing export ' + string(Symbol));
end;

procedure PCMLoad;
var
  Pending: HMODULE;
  Version: function: LongWord; cdecl;
begin
  EnterCriticalSection(LoadLock);
  try
    if LibraryHandle <> 0 then Exit;
    Pending := SecureLibrary('pdfcraft_mupdf.dll');
    try
      Bind(Pending, Version, 'pcm_abi_version');
      if Version() <> PCMABIVersion then raise EPdf.Create('Incompatible MuPDF bridge version');
      Bind(Pending, PCMVersion, 'pcm_mupdf_version');
      Bind(Pending, PCMDocOpen, 'pcm_doc_open');
      Bind(Pending, PCMDocDrop, 'pcm_doc_drop');
      Bind(Pending, PCMDocPageInfo, 'pcm_doc_page_info');
      Bind(Pending, PCMPageOpen, 'pcm_page_open');
      Bind(Pending, PCMPageDrop, 'pcm_page_drop');
      Bind(Pending, PCMPageText, 'pcm_page_text');
      Bind(Pending, PCMPageRender, 'pcm_page_render');
      Bind(Pending, PCMDocLabel, 'pcm_doc_label');
      Bind(Pending, PCMDocMetadata, 'pcm_doc_metadata');
      Bind(Pending, PCMDocBookmarks, 'pcm_doc_bookmarks');
      Bind(Pending, PCMDocNamedPage, 'pcm_doc_named_page');
      Bind(Pending, PCMPageLink, 'pcm_page_link');
      Bind(Pending, PCMPageFields, 'pcm_page_fields');
      Bind(Pending, PCMPageFieldsWithFlags, 'pcm_page_fields_with_flags');
      Bind(Pending, PCMPageFillCandidate, 'pcm_page_fill_candidate');
      Bind(Pending, PCMDocAttachmentCount, 'pcm_doc_attachment_count');
      Bind(Pending, PCMDocAttachmentName, 'pcm_doc_attachment_name');
      Bind(Pending, PCMDocAttachment, 'pcm_doc_attachment');
      Bind(Pending, PCMDocBufferDrop, 'pcm_doc_buffer_drop');
      Bind(Pending, PCMDocSignatures, 'pcm_doc_signatures');
      Bind(Pending, PCMDocImage, 'pcm_doc_image');
      Bind(Pending, PCMDocFlatten, 'pcm_doc_flatten');
      Bind(Pending, PCMDocRedact, 'pcm_doc_redact');
      LibraryHandle := Pending;
    except
      FreeLibrary(Pending);
      raise;
    end;
  finally
    LeaveCriticalSection(LoadLock);
  end;
end;

procedure PCMBind(var Target; const Symbol: PAnsiChar);
begin
  PCMLoad;
  Bind(LibraryHandle, Target, Symbol);
end;

procedure PCMCheck(Status: LongInt; const Error: TPCMError; const Operation: string);
var
  MessageText: string;
begin
  if Status = PCM_OK then Exit;
  MessageText := string(PAnsiChar(@Error.Message[0]));
  if MessageText = '' then MessageText := 'MuPDF returned error ' + IntToStr(Status);
  if Operation <> '' then MessageText := Operation + ' failed. ' + MessageText;
  case Status of
    PCM_PASSWORD: raise EPdfPassword.Create(MessageText);
    PCM_CANCELLED: raise EPdfRenderCancelled.Create(MessageText);
    else raise EPdf.Create(MessageText);
  end;
end;

initialization
  InitCriticalSection(LoadLock);
finalization
  if LibraryHandle <> 0 then FreeLibrary(LibraryHandle);
  DoneCriticalSection(LoadLock);
end.
