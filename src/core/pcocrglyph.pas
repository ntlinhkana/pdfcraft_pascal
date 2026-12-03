unit pcocrglyph;

{$mode objfpc}{$H+}{$codepage utf8}{$packrecords c}

interface

uses Windows, pcbase;

type
  TOcrOutline = record
    Left, Bottom, Right, Top, Advance: Single;
    Commands: RawByteString;
  end;

  TOcrGlyphOutlines = class
  private type
    TNativeError = record
      Message: array[0..511] of AnsiChar;
    end;
    TNativeBuffer = record
      Data: PAnsiChar;
      Length: SizeUInt;
      Owner: Pointer;
    end;
    TNativeGlyph = record
      Left, Bottom, Right, Top, Advance: Single;
      Commands: TNativeBuffer;
    end;
  private
    FModule: HMODULE;
    FContext: Pointer;
    FOpen: function(out Context: Pointer; out Error: TNativeError): LongInt; cdecl;
    FRead: function(Context: Pointer; CodePoint: Cardinal; out Glyph: TNativeGlyph;
      out Error: TNativeError): LongInt; cdecl;
    FRelease: procedure(Context: Pointer; var Glyph: TNativeGlyph); cdecl;
    FDrop: procedure(Context: Pointer); cdecl;
  public
    constructor Create;
    destructor Destroy; override;
    function Read(CodePoint: Cardinal): TOcrOutline;
  end;

implementation

constructor TOcrGlyphOutlines.Create;
var
  Error: TNativeError;

  procedure Bind(var Target; Name: PAnsiChar);
  begin
    Pointer(Target) := GetProcAddress(FModule, Name);
    if Pointer(Target) = nil then
      raise EPdf.Create('MuPDF bridge is missing export ' + string(Name));
  end;

begin
  inherited Create;
  FModule := SecureLibrary('pdfcraft_mupdf.dll');
  Bind(FOpen, 'pcm_ocr_glyphs_open_v1');
  Bind(FRead, 'pcm_ocr_glyph_read');
  Bind(FRelease, 'pcm_ocr_glyph_release');
  Bind(FDrop, 'pcm_ocr_glyphs_drop');
  if FOpen(FContext, Error) <> 0 then
    raise EPdf.Create(string(PAnsiChar(@Error.Message[0])));
end;

destructor TOcrGlyphOutlines.Destroy;
begin
  if FContext <> nil then FDrop(FContext);
  if FModule <> 0 then FreeLibrary(FModule);
  inherited Destroy;
end;

function TOcrGlyphOutlines.Read(CodePoint: Cardinal): TOcrOutline;
var
  Glyph: TNativeGlyph;
  Error: TNativeError;
begin
  Result := Default(TOcrOutline);
  if FRead(FContext, CodePoint, Glyph, Error) <> 0 then
    raise EPdf.Create(string(PAnsiChar(@Error.Message[0])));
  try
    Result.Left := Glyph.Left;
    Result.Bottom := Glyph.Bottom;
    Result.Right := Glyph.Right;
    Result.Top := Glyph.Top;
    Result.Advance := Glyph.Advance;
    SetString(Result.Commands, Glyph.Commands.Data, Glyph.Commands.Length);
  finally
    FRelease(FContext, Glyph);
  end;
end;

end.
