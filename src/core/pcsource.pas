unit pcsource;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase, pcrenderpipe;

const
  OfficeFilePatterns = '*.doc;*.docx;*.docm;*.dot;*.dotx;*.dotm;*.odt;*.ott;*.rtf;*.fodt;' +
    '*.xls;*.xlsx;*.xlsm;*.xlt;*.xltx;*.xltm;*.ods;*.ots;*.fods;' +
    '*.ppt;*.pptx;*.pptm;*.pot;*.potx;*.potm;*.pps;*.ppsx;*.ppsm;*.odp;*.otp;*.fodp';
  SourceImages = '*.png;*.jpg;*.jpeg;*.bmp;*.tif;*.tiff';
  SourceFileFilter = 'Supported documents|*.pdf;' + OfficeFilePatterns + ';' + SourceImages + ';*.txt|' +
    'PDF files|*.pdf|Office documents|' + OfficeFilePatterns + '|Images|' + SourceImages + '|Text files|*.txt|All files|*.*';

function IsConvertibleSource(const Name: string): Boolean;
function ReadPdfSource(const Name: string; Restricted, RootedAutomation: Boolean; Cancelled: TRenderCancelled): TBytes;

implementation

uses Classes, pccontent, pcraster, pcofficeimport;

type
  TSourceKind = (skPdf, skText, skImage, skOffice);

function SourceKind(const Name: string): TSourceKind;
begin
  if IsOfficeFile(Name) then Exit(skOffice);
  case LowerCase(ExtractFileExt(Name)) of
    '.txt': Result := skText;
    '.png', '.jpg', '.jpeg', '.bmp', '.tif', '.tiff': Result := skImage;
    else Result := skPdf;
  end;
end;

function IsConvertibleSource(const Name: string): Boolean;
begin
  Result := SourceKind(Name) <> skPdf;
end;

function DecodeTextFile(const Data: TBytes): string;
var
  Encoding: TEncoding;
  Offset: Integer;
begin
  Encoding := TEncoding.UTF8;
  Offset := TEncoding.GetBufferEncoding(Data, Encoding, TEncoding.UTF8);
  Result := UTF8Encode(Encoding.GetString(Data, Offset, Length(Data) - Offset));
end;

function ReadPdfSource(const Name: string; Restricted, RootedAutomation: Boolean; Cancelled: TRenderCancelled): TBytes;
begin
  case SourceKind(Name) of
    skText:
      Result := TextPdf(DecodeTextFile(ReadBytes(Name, MaxProtocolBytes, Restricted)), 612, 792, DefaultTextStyle);
    skImage:
      Result := ImagePdf(DecodeFrames(ReadBytes(Name, 128 * 1024 * 1024, Restricted)), 144);
    skOffice:
      begin
        if RootedAutomation then
          raise EPdfPermission.Create('Office conversion needs the local desktop or CLI. The converter cannot enforce MCP file roots.');
        Result := OfficeToPdf(Name, ReadBytes(Name, 150 * 1024 * 1024, Restricted), Cancelled);
      end;
    else Result := ReadBytes(Name, MaxPdfBytes, Restricted);
  end;
end;

end.
