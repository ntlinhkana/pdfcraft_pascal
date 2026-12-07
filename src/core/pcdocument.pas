unit pcdocument;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Types, pcbase, pcgeometry, pcqpdf, pcmupdfapi, pcmptext;

const
  ArtworkCropTag = 'PdfCraftPasCrop';

type
  TPdfCapability = (pcCopy, pcAssemble, pcModify, pcComment, pcForm, pcPrint, pcPrintHigh);
  TPdfCapabilities = set of TPdfCapability;
  TPdfAccess = record
    Encrypted, Owner: Boolean;
    Revision: Integer;
    Flags: LongWord;
    Allowed: TPdfCapabilities;
  end;

  TPageSize = record
    Width, Height: Double;
  end;

  TPdfDestination = record
    Page, Kind: Integer;
    HasX, HasY: Boolean;
    X, Y, Width, Height, Zoom: Double;
  end;

  TBookmark = record
    Title: string;
    Page, Parent: Integer;
    Destination: TPdfDestination;
  end;
  TBookmarks = array of TBookmark;

  TTextMatch = record
    Page, Start, Count: Integer;
    Rects: TPdfRects;
  end;
  TTextMatches = array of TTextMatch;

  TPdfSearchPage = class
  private
    FPage: Integer;
    FChars: TPCMCharArray;
    FIndex: TPCMSearchIndex;
  public
    function Search(const Needle: TPCMSearchIndex; Limit: Integer; WholeWord: Boolean): TTextMatches;
    function MemoryBytes: SizeUInt;
  end;

  TFormField = record
    Name, Value, ExportValue, Tooltip: string;
    Kind, Flags, AnnotationFlags: Integer;
    Bounds: TPdfRect;
    Options: TStringArray;
    Selected: TIntArray;
  end;
  TFormFields = array of TFormField;
  TTextObject = record
    Number: Integer;
    Content: string;
    Bounds: TPdfRect;
  end;
  TTextObjects = array of TTextObject;
  TStyledTextRun = record
    Text: string;
    Size: Double;
    Bold, Italic, LineBreak: Boolean;
  end;
  TStyledTextRuns = array of TStyledTextRun;
  TArtwork = record
    Number, PixelWidth, PixelHeight: Integer;
    IsForm, Cropped: Boolean;
    Bounds, Visible: TPdfRect;
  end;
  TArtworkList = array of TArtwork;
  TArtworkEdit = record
    Action: string;
    Placement: TPdfRect;
    Matrix: TPdfAffine;
    Image: TPixels;
  end;
  TSignature = record
    SubFilter, Reason, Time: string;
    ByteRange: TIntArray;
    Contents: TBytes;
    Certification: Integer;
  end;
  TSignatures = array of TSignature;

  TPdfDocument = class
  private
    FBytes: TBytes;
    FReconstructed: Boolean;
    FRepairs: TStringArray;
    FPassword: UTF8String;
    FCount, FFormType: Integer;
    FAccess: TPdfAccess;
    FMappedBytes: Pointer;
    FMuDoc, FMuPage: Pointer;
    FMuIndex: Integer;
    FMuInfo: TPCMDocInfo;
    FMuPageInfo: TPCMPageInfo;
    FMuLock: TRTLCriticalSection;
    function MuPageInfo(Index: Integer): TPCMPageInfo;
    function RequireMuPage(Index: Integer): Pointer;
    function MuText(Index: Integer; out Count: Integer): PPCMChar;
    function PixelMatrix(Index, Width, Height, Rotation: Integer): TPdfAffine;
    function GetAccess: TPdfAccess;
    procedure OpenNative(Data: Pointer; Count: SizeUInt; const Password: UTF8String);
  public
    constructor Create(const Bytes: TBytes; const Password: UTF8String);
    constructor CreateRenderSnapshot(Mapping: THandle; ByteCount: SizeUInt; const Password: UTF8String);
    destructor Destroy; override;
    procedure Require(Capability: TPdfCapability);
    function OpenObjects: TQPdf;
    function PageSize(Index: Integer): TPageSize;
    function PageBounds(Index: Integer): TPdfRect;
    function DisplayMatrix(Index: Integer): TPdfAffine;
    function PageLabel(Index: Integer): string;
    function OpenPage(const Fragment: string): Integer;
    function Metadata(const Key: AnsiString): string;
    function Text(Index: Integer; Start: Integer = 0; Count: Integer = -1): string;
    function PatternText(Index: Integer; out CharPositions: TIntArray): UnicodeString;
    function TextRectangles(Index, Start, Count: Integer): TPdfRects;
    function OcrTextCoverage(Index: Integer; IncludeRectangles: Boolean; out HasText: Boolean): TPdfRects;
    function SelectText(Index, A, B: Integer; out Rects: TPdfRects): string;
    function TextPosition(Index: Integer; X, Y, Tolerance: Double): Integer;
    function SearchPage(Index: Integer; const Value: string; Limit: Integer;
      CaseSensitive: Boolean = False; WholeWord: Boolean = False): TTextMatches;
    function IndexSearchPage(Index: Integer; CaseSensitive: Boolean): TPdfSearchPage;
    function Bookmarks: TBookmarks;
    function AttachmentNames: TStringArray;
    function Attachment(Index: Integer): TBytes;
    function FormFields(Index: Integer): TFormFields;
    function HasFillCandidate(Index: Integer; X, Y: Double): Boolean;
    function LinkDestination(Index: Integer; X, Y: Double; out Url: string): TPdfDestination;
    function TextObjects(Index: Integer): TTextObjects;
    function StyledText(Index: Integer): TStyledTextRuns;
    function EditTextObject(Index, Number: Integer; const Value: string): TBytes;
    function Artwork(Index: Integer): TArtworkList;
    function ArtworkPixels(Index, Number: Integer): TPixels;
    function ArtworkJpeg(Index, Number: Integer): TBytes;
    function EditArtwork(Index, Number: Integer; const Edit: TArtworkEdit): TBytes;
    function FlattenAnnotations(const Pages: TIntArray; ForPrint: Boolean): TBytes;
    function Signatures: TSignatures;
    function PageToPixel(Index, Width, Height, Rotation: Integer; X, Y: Double): TPoint;
    procedure PixelToPage(Index, Width, Height, Rotation, X, Y: Integer; out PX, PY: Double);
    function Render(Index, Width, Height, Rotation: Integer; const Tile: TRect;
      WithAnnotations: Boolean = True; ForPrint: Boolean = False; HighlightFields: Boolean = False): TPixels;
    procedure RenderInto(Index, Width, Height, Rotation: Integer; const Tile: TRect;
      Buffer: Pointer; BufferLength: SizeUInt; WithAnnotations, ForPrint, HighlightFields: Boolean;
      CancelEvent: THandle = 0);
    property Bytes: TBytes read FBytes;
    property Reconstructed: Boolean read FReconstructed;
    property Repairs: TStringArray read FRepairs;
    property Password: UTF8String read FPassword;
    property PageCount: Integer read FCount;
    property FormType: Integer read FFormType;
    property Access: TPdfAccess read FAccess;
  end;

implementation

uses Classes, Math, Windows, pcpassword, pcqpdfapi, pcartwork, pcmpedittext;

const
  MaxTextChars = 2000000;
  MaxBitmapPixels = 32 * 1024 * 1024;

constructor TPdfDocument.Create(const Bytes: TBytes; const Password: UTF8String);
begin
  inherited Create;
  InitCriticalSection(FMuLock);
  FBytes := Bytes;
  OpenNative(Pointer(FBytes), Length(FBytes), Password);
end;

constructor TPdfDocument.CreateRenderSnapshot(Mapping: THandle; ByteCount: SizeUInt;
  const Password: UTF8String);
begin
  inherited Create;
  InitCriticalSection(FMuLock);
  if (ByteCount = 0) or (ByteCount > MaxPdfBytes) then
    raise EPdf.Create('The render snapshot is empty or exceeds the file size limit');
  FMappedBytes := MapViewOfFile(Mapping, FILE_MAP_READ, 0, 0, ByteCount);
  if FMappedBytes = nil then RaiseLastOSError;
  OpenNative(FMappedBytes, ByteCount, Password);
end;

procedure TPdfDocument.OpenNative(Data: Pointer; Count: SizeUInt; const Password: UTF8String);
var
  Tried: UTF8String;
  Status: LongInt;
  Failure: TPCMError;
begin
  FMuIndex := -1;
  if (Data = nil) or (Count = 0) or (Count > MaxPdfBytes) then
    raise EPdf.Create('The PDF is empty or exceeds the file size limit');
  if Pos(#0, Password) > 0 then raise EPdf.Create('A PDF password cannot contain a NUL character');
  if Length(Password) > 4096 then raise EPdf.Create('PDF password is too long');
  FPassword := Password;

  PCMLoad;
  Status := PCMDocOpen(Data, Count, PAnsiChar(FPassword), FMuDoc, FMuInfo, Failure);
  if (Status = PCM_PASSWORD) and (Password <> '') then
  begin
    Tried := SecretPrep(Password);
    if Tried <> Password then
    begin
      FPassword := Tried;
      Status := PCMDocOpen(Data, Count, PAnsiChar(FPassword), FMuDoc, FMuInfo, Failure);
    end;
  end;
  PCMCheck(Status, Failure, 'Open PDF');
  FCount := FMuInfo.PageCount;
  FFormType := FMuInfo.FormType;
  FAccess := GetAccess;
  FReconstructed := FMuInfo.Repaired <> 0;
  if FReconstructed then
    FRepairs := TStringArray.Create('Reconstructed the PDF structure before opening');
end;

destructor TPdfDocument.Destroy;
begin
  if FMuPage <> nil then PCMPageDrop(FMuPage);
  if FMuDoc <> nil then PCMDocDrop(FMuDoc);
  if FMappedBytes <> nil then UnmapViewOfFile(FMappedBytes);
  DoneCriticalSection(FMuLock);
  inherited Destroy;
end;

function TPdfDocument.GetAccess: TPdfAccess;
begin
  Result := Default(TPdfAccess);
  Result.Revision := FMuInfo.Revision;
  Result.Encrypted := Result.Revision >= 0;
  Result.Owner := FMuInfo.Owner <> 0;
  Result.Flags := FMuInfo.Permissions;

  if not Result.Encrypted or Result.Owner then
    Result.Allowed := [Low(TPdfCapability)..High(TPdfCapability)]
  else
  begin
    if (Result.Flags and $10) <> 0 then Include(Result.Allowed, pcCopy);
    if (Result.Flags and $08) <> 0 then Include(Result.Allowed, pcModify);
    if (Result.Flags and $20) <> 0 then Include(Result.Allowed, pcComment);
    if (Result.Flags and $04) <> 0 then Include(Result.Allowed, pcPrint);
    if Result.Revision = 2 then
    begin
      if pcModify in Result.Allowed then Include(Result.Allowed, pcAssemble);
      if pcComment in Result.Allowed then Include(Result.Allowed, pcForm);
      if pcPrint in Result.Allowed then Include(Result.Allowed, pcPrintHigh);
    end
    else
    begin
      if (Result.Flags and $100) <> 0 then Include(Result.Allowed, pcForm);
      if pcComment in Result.Allowed then Include(Result.Allowed, pcForm);
      if (Result.Flags and $400) <> 0 then Include(Result.Allowed, pcAssemble);
      if (pcPrint in Result.Allowed) and ((Result.Flags and $800) <> 0) then
        Include(Result.Allowed, pcPrintHigh);
    end;
  end;
end;

procedure TPdfDocument.Require(Capability: TPdfCapability);
const
  Actions: array[TPdfCapability] of string = ('copying or exporting content', 'organizing pages',
    'editing document content', 'editing comments', 'filling forms', 'printing',
    'high-resolution printing');
begin
  if not (Capability in FAccess.Allowed) then
    raise EPdfPermission.Create('The PDF restricts ' + Actions[Capability] +
      '. Open it with the owner password to continue.');
end;

function TPdfDocument.OpenObjects: TQPdf;
begin
  try
    Result := TQPdf.Create(FBytes, FPassword);
  except
    on E: EPdfPassword do
      if FAccess.Revision in [2..4] then Result := TQPdf.Create(FBytes, LegacyPassword(FPassword))
      else raise;
  end;
end;

function TPdfDocument.OpenPage(const Fragment: string): Integer;
var
  Params: TStringList;
  Part, Key, Value: string;
  At, Candidate: Integer;

  Failure: TPCMError;
  Target: LongInt;

begin
  Result := 0;
  if Fragment = '' then Exit;
  Params := TStringList.Create;
  try
    Params.StrictDelimiter := True;
    Params.Delimiter := '&';
    Params.QuoteChar := #0;
    Params.DelimitedText := Fragment;
    for Part in Params do
    begin
      At := Pos('=', Part);
      if At = 0 then
      begin
        if Params.Count <> 1 then Continue;
        Key := 'nameddest';
        Value := DecodeOpenFragment(Part);
      end
      else
      begin
        Key := LowerCase(Copy(Part, 1, At - 1));
        Value := DecodeOpenFragment(Copy(Part, At + 1, MaxInt));
      end;
      Candidate := 0;
      case Key of
        'page': if not TryStrToInt(Value, Candidate) then Candidate := 0;
        'nameddest':
          begin

            EnterCriticalSection(FMuLock);
            try
              PCMCheck(PCMDocNamedPage(FMuDoc, PAnsiChar(Value), Target, Failure),
                Failure, 'Read the PDF destination');
              Candidate := Target + 1;
            finally
              LeaveCriticalSection(FMuLock);
            end;
          end;
      end;
      if (Candidate >= 1) and (Candidate <= PageCount) then Result := Candidate;
    end;
  finally
    Params.Free;
  end;
end;

{$I pcdocument_mupdf.inc}

function TPdfDocument.TextObjects(Index: Integer): TTextObjects;
begin
  Result := PageTextObjects(Self, Index);
end;

function TPdfDocument.EditTextObject(Index, Number: Integer; const Value: string): TBytes;
begin
  Result := ReplacePageText(Self, Index, Number, Value);
end;

function RasterBytes(Width, Height, Rotation: Integer; const Tile: TRect): Integer;
begin
  if (Width < 1) or (Height < 1) or (Width > 1000000) or (Height > 1000000) or
    (Tile.Left < 0) or (Tile.Top < 0) or (Tile.Right > Width) or (Tile.Bottom > Height) or
    (Tile.Right <= Tile.Left) or (Tile.Bottom <= Tile.Top) or
    (Int64(Tile.Width) * Tile.Height > MaxBitmapPixels) or (Rotation < 0) or (Rotation > 3) then
    raise EPdf.Create('Render dimensions or rotation are out of range');
  Result := Tile.Width * Tile.Height * 4;
end;

function TPdfDocument.Render(Index, Width, Height, Rotation: Integer; const Tile: TRect;
  WithAnnotations, ForPrint, HighlightFields: Boolean): TPixels;
begin
  Result := Default(TPixels);
  Result.Width := Tile.Width;
  Result.Height := Tile.Height;
  SetLength(Result.BGRA, RasterBytes(Width, Height, Rotation, Tile));
  RenderInto(Index, Width, Height, Rotation, Tile, Pointer(Result.BGRA), Length(Result.BGRA),
    WithAnnotations, ForPrint, HighlightFields);
end;

end.
