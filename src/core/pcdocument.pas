unit pcdocument;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Types, pcbase, pcgeometry, pcpdfiumapi, pcqpdf;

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

  TBookmark = record
    Title: string;
    Page, Parent: Integer;
  end;
  TBookmarks = array of TBookmark;

  TTextMatch = record
    Page, Start, Count: Integer;
    Rects: TPdfRects;
  end;
  TTextMatches = array of TTextMatch;

  TFormField = record
    Name, Value, ExportValue, Tooltip: string;
    Kind, Flags: Integer;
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
    FBytes, FRepairedBytes: TBytes;
    FRepairs: TStringArray;
    FPassword: UTF8String;
    FHandle, FPageHandle, FTextHandle, FForm: Pointer;
    FFormInfo: TFPDFFormInfo;
    FPageIndex, FCount, FFormType: Integer;
    FAccess: TPdfAccess;
    procedure DropPage;
    function RequirePage(Index: Integer): Pointer;
    function RequireText(Index: Integer): Pointer;
    function GetAccess: TPdfAccess;
    function LoadNative(const BytesToOpen: TBytes): LongWord;
    function TryRepair: Boolean;
    function CopyText(Handle: Pointer; Start, Count: Integer): string;
    function RangeRects(Handle: Pointer; Start, Count: Integer): TPdfRects;
    function SaveNative(Incremental: Boolean = False): TBytes;
    function RequireArtwork(Page: Pointer; Number: Integer; out ObjectIndex: Integer): Pointer;
    function ReadArtworkBitmap(Page, Obj: Pointer): TPixels;
  public
    constructor Create(const Bytes: TBytes; const Password: UTF8String);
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
    function SelectText(Index, A, B: Integer; out Rects: TPdfRects): string;
    function TextPosition(Index: Integer; X, Y, Tolerance: Double): Integer;
    function SearchPage(Index: Integer; const Value: string; Limit: Integer;
      CaseSensitive: Boolean = False; WholeWord: Boolean = False): TTextMatches;
    function Bookmarks: TBookmarks;
    function AttachmentNames: TStringArray;
    function Attachment(Index: Integer): TBytes;
    function FormFields(Index: Integer): TFormFields;
    function HasFillCandidate(Index: Integer; X, Y: Double): Boolean;
    function LinkPage(Index: Integer; X, Y: Double): Integer;
    function LinkUrl(Index: Integer; X, Y: Double): string;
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
    property RepairedBytes: TBytes read FRepairedBytes;
    property Repairs: TStringArray read FRepairs;
    property Password: UTF8String read FPassword;
    property PageCount: Integer read FCount;
    property FormType: Integer read FFormType;
    property Access: TPdfAccess read FAccess;
  end;

implementation

uses Classes, Math, Windows, pcpassword, pcqpdfapi;

const
  PdfiumInvalidPageCount = 100;
  MaxTextChars = 2000000;
  MaxOutlineEntries = 20000;
  MaxAnnotations = 10000;
  MaxBitmapPixels = 32 * 1024 * 1024;

type
  TWideGetter = function(Handle, Buffer: Pointer; Size: LongWord): LongWord; stdcall;
  TFieldGetter = function(Form, Annot, Buffer: Pointer; Size: LongWord): LongWord; stdcall;
  PNativeWriter = ^TNativeWriter;
  TNativeWriter = record
    Base: TFPDFWriter;
    Destination: TMemoryStream;
  end;

var
  PdfiumLock: TRTLCriticalSection;

function WideBuffer(var Buffer: UnicodeString; Size: LongWord): Pointer;
begin
  Result := nil;
  if (Size < 2) or (Size > MaxProtocolBytes) or Odd(Size) then Exit;
  SetLength(Buffer, Size div 2);
  Result := PWideChar(Buffer);
end;

function WideResult(var Buffer: UnicodeString; Actual: LongWord): string;
begin
  Result := '';
  if (Actual < 2) or (Actual > LongWord(Length(Buffer)) * 2) or Odd(Actual) then Exit;
  SetLength(Buffer, Actual div 2 - 1);
  Result := UTF8Encode(Buffer);
end;

function ReadWide(Handle: Pointer; Getter: TWideGetter): string;
var
  N: LongWord;
  Buffer: UnicodeString;
begin
  Result := '';
  N := Getter(Handle, nil, 0);
  if WideBuffer(Buffer, N) <> nil then
    Result := WideResult(Buffer, Getter(Handle, PWideChar(Buffer), N));
end;

function ReadField(Form, Annot: Pointer; Getter: TFieldGetter): string;
var
  N: LongWord;
  Buffer: UnicodeString;
begin
  Result := '';
  N := Getter(Form, Annot, nil, 0);
  if WideBuffer(Buffer, N) <> nil then
    Result := WideResult(Buffer, Getter(Form, Annot, PWideChar(Buffer), N));
end;

function ReadAscii(Handle: Pointer; Getter: TWideGetter): string;
var
  N: LongWord;
begin
  Result := '';
  N := Getter(Handle, nil, 0);
  if (N <= 1) or (N > 4096) then Exit;
  SetLength(Result, N);
  if Getter(Handle, PAnsiChar(Result), N) <> N then Exit('');
  SetLength(Result, N - 1);
end;

function ToRect(const R: TFPDFRect): TPdfRect;
begin
  Result.Left := R.Left;
  Result.Bottom := R.Bottom;
  Result.Right := R.Right;
  Result.Top := R.Top;
end;

function TPdfDocument.LoadNative(const BytesToOpen: TBytes): LongWord;
begin
  EnterCriticalSection(PdfiumLock);
  try
    LoadPdfium;
    FHandle := FPDF_LoadMemDocument64(Pointer(BytesToOpen), Length(BytesToOpen), PAnsiChar(FPassword));
    if FHandle = nil then
    begin
      Result := FPDF_GetLastError();
      if Result = 0 then Result := 1;
      Exit;
    end;
    FCount := FPDF_GetPageCount(FHandle);
    if (FCount < 1) or (FCount > MaxPages) then
    begin
      FPDF_CloseDocument(FHandle);
      FHandle := nil;
      Exit(PdfiumInvalidPageCount);
    end;
    Result := 0;
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.TryRepair: Boolean;
var
  Q: TQPdf;
begin
  Result := False;
  Q := nil;
  try
    try
      Q := TQPdf.Create(FBytes, FPassword);
      if (Q.PageCount < 1) or (Q.PageCount > MaxPages) then Exit;
      FRepairedBytes := Q.Rewrite;
      Result := LoadNative(FRepairedBytes) = 0;
      if Result then
      begin
        FRepairs := Q.ReadWarnings;
        if Length(FRepairs) = 0 then
          FRepairs := TStringArray.Create('Reconstructed the PDF structure before opening');
      end;
    except
      on E: EPdfPassword do raise;
      on E: EPdf do Result := False;
    end;
  finally
    if not Result then FRepairedBytes := nil;
    Q.Free;
  end;
end;

constructor TPdfDocument.Create(const Bytes: TBytes; const Password: UTF8String);
var
  Tried: UTF8String;
  Code: LongWord;
begin
  inherited Create;
  FPageIndex := -1;
  FBytes := Bytes;
  if (Length(FBytes) = 0) or (Length(FBytes) > MaxPdfBytes) then
    raise EPdf.Create('The PDF is empty or exceeds the file size limit');
  if Pos(#0, Password) > 0 then raise EPdf.Create('A PDF password cannot contain a NUL character');
  if Length(Password) > 4096 then raise EPdf.Create('PDF password is too long');
  FPassword := Password;
  Code := LoadNative(FBytes);
  if (Code = 4) and (Password <> '') then
  begin
    Tried := SecretPrep(Password);
    if Tried <> Password then
    begin
      FPassword := Tried;
      Code := LoadNative(FBytes);
    end;
  end;
  if (Code in [3, 6, PdfiumInvalidPageCount]) and TryRepair then Code := 0;
  case Code of
    0: ;
    3: raise EPdf.Create('Could not read or repair the PDF structure');
    4: raise EPdfPassword.Create('The PDF requires a correct user or owner password');
    5: raise EPdf.Create('This PDF uses an unsupported security handler');
    PdfiumInvalidPageCount: raise EPdf.Create('Invalid PDF page count');
    else raise EPdf.CreateFmt('PDFium could not open the document (error %d)', [Code]);
  end;
  EnterCriticalSection(PdfiumLock);
  try
    FAccess := GetAccess;
    FFormType := FPDF_GetFormType(FHandle);
    // Callbacks for JavaScript, URLs, file access and timers stay unregistered.
    FFormInfo.Version := 1;
    FForm := FPDFDOC_InitFormFillEnvironment(FHandle, @FFormInfo);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

destructor TPdfDocument.Destroy;
begin
  EnterCriticalSection(PdfiumLock);
  try
    DropPage;
    if FForm <> nil then FPDFDOC_ExitFormFillEnvironment(FForm);
    if FHandle <> nil then FPDF_CloseDocument(FHandle);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
  inherited Destroy;
end;

procedure TPdfDocument.DropPage;
begin
  if FTextHandle <> nil then
  begin
    FPDFText_ClosePage(FTextHandle);
    FTextHandle := nil;
  end;
  if FPageHandle <> nil then
  begin
    if FForm <> nil then FORM_OnBeforeClosePage(FPageHandle, FForm);
    FPDF_ClosePage(FPageHandle);
    FPageHandle := nil;
    FPageIndex := -1;
  end;
end;

function TPdfDocument.RequirePage(Index: Integer): Pointer;
begin
  if (Index < 1) or (Index > FCount) then raise EPdf.Create('Page number is out of range');
  if (FPageIndex <> Index) or (FPageHandle = nil) then
  begin
    DropPage;
    FPageHandle := FPDF_LoadPage(FHandle, Index - 1);
    if FPageHandle = nil then raise EPdf.CreateFmt('PDFium could not load page %d', [Index]);
    FPageIndex := Index;
    if FForm <> nil then FORM_OnAfterLoadPage(FPageHandle, FForm);
  end;
  Result := FPageHandle;
end;

function TPdfDocument.RequireText(Index: Integer): Pointer;
var
  Page: Pointer;
begin
  Page := RequirePage(Index);
  if FTextHandle = nil then FTextHandle := FPDFText_LoadPage(Page);
  if FTextHandle = nil then raise EPdf.CreateFmt('PDFium could not read text on page %d', [Index]);
  Result := FTextHandle;
end;

function TPdfDocument.GetAccess: TPdfAccess;
var
  Effective: LongWord;
  Relevant: LongWord;
  Security: TQPdf;
begin
  Result := Default(TPdfAccess);
  Result.Revision := FPDF_GetSecurityHandlerRevision(FHandle);
  Result.Encrypted := Result.Revision >= 0;
  Result.Flags := FPDF_GetDocUserPermissions(FHandle);
  Effective := FPDF_GetDocPermissions(FHandle);
  Relevant := $0F3C;
  if Result.Revision = 2 then Relevant := $003C;
  if Result.Encrypted and ((Effective and Relevant) = Relevant) then
  begin
    Result.Owner := (Result.Flags and Relevant) <> Relevant;
    if not Result.Owner then
    begin
      Security := nil;
      try
        try
          Security := TQPdf.Create(FBytes, FPassword);
          Result.Owner := OwnerPasswordMatches(Security, FPassword);
        except
          on E: EPdfPassword do
            if Result.Revision in [2..4] then
            begin
              Security := TQPdf.Create(FBytes, LegacyPassword(FPassword));
              Result.Owner := OwnerPasswordMatches(Security, LegacyPassword(FPassword));
            end;
          on E: EPdf do Result.Owner := False;
        end;
      finally
        Security.Free;
      end;
    end;
  end;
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
  Destination: Pointer;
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
            EnterCriticalSection(PdfiumLock);
            try
              Destination := FPDF_GetNamedDestByName(FHandle, PAnsiChar(Value));
              if Destination <> nil then Candidate := FPDFDest_GetDestPageIndex(FHandle, Destination) + 1;
            finally
              LeaveCriticalSection(PdfiumLock);
            end;
          end;
      end;
      if (Candidate >= 1) and (Candidate <= PageCount) then Result := Candidate;
    end;
  finally
    Params.Free;
  end;
end;

function TPdfDocument.PageSize(Index: Integer): TPageSize;
var
  Size: TFPDFSize;
begin
  EnterCriticalSection(PdfiumLock);
  try
    if (Index < 1) or (Index > FCount) then raise EPdf.Create('Page number is out of range');
    if FPDF_GetPageSizeByIndexF(FHandle, Index - 1, @Size) = 0 then
      raise EPdf.CreateFmt('PDFium could not read the size of page %d', [Index]);
    if IsNan(Size.Width) or IsNan(Size.Height) or IsInfinite(Size.Width) or
      IsInfinite(Size.Height) or (Size.Width <= 0) or (Size.Height <= 0) then
      raise EPdf.CreateFmt('Page %d has invalid dimensions', [Index]);
    Result.Width := Size.Width;
    Result.Height := Size.Height;
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.PageBounds(Index: Integer): TPdfRect;
var
  Rect: TFPDFRect;
begin
  EnterCriticalSection(PdfiumLock);
  try
    if FPDF_GetPageBoundingBox(RequirePage(Index), @Rect) = 0 then
      raise EPdf.Create('PDFium could not read the page boundaries');
    Result := ToRect(Rect);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.DisplayMatrix(Index: Integer): TPdfAffine;
var
  R: TPdfRect;
  Rotation: Integer;
begin
  EnterCriticalSection(PdfiumLock);
  try
    R := PageBounds(Index);
    Rotation := FPDFPage_GetRotation(RequirePage(Index));
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
  case Rotation of
    1: Result := Affine(0, 1, 1, 0, -R.Bottom, -R.Left);
    2: Result := Affine(-1, 0, 0, 1, R.Right, -R.Bottom);
    3: Result := Affine(0, -1, -1, 0, R.Top, R.Right);
    else Result := Affine(1, 0, 0, -1, -R.Left, R.Top);
  end;
end;

function TPdfDocument.PageLabel(Index: Integer): string;
var
  N: LongWord;
  Buffer: UnicodeString;
begin
  if (Index < 1) or (Index > FCount) then raise EPdf.Create('Page number is out of range');
  Result := '';
  EnterCriticalSection(PdfiumLock);
  try
    N := FPDF_GetPageLabel(FHandle, Index - 1, nil, 0);
    if WideBuffer(Buffer, N) <> nil then
      Result := WideResult(Buffer, FPDF_GetPageLabel(FHandle, Index - 1, PWideChar(Buffer), N));
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
  if Result = '' then Result := IntToStr(Index);
end;

function TPdfDocument.Metadata(const Key: AnsiString): string;
var
  N: LongWord;
  Buffer: UnicodeString;
begin
  Result := '';
  EnterCriticalSection(PdfiumLock);
  try
    N := FPDF_GetMetaText(FHandle, PAnsiChar(Key), nil, 0);
    if WideBuffer(Buffer, N) <> nil then
      Result := WideResult(Buffer, FPDF_GetMetaText(FHandle, PAnsiChar(Key), PWideChar(Buffer), N));
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.CopyText(Handle: Pointer; Start, Count: Integer): string;
var
  Available, N: Integer;
  Buffer: UnicodeString;
begin
  Result := '';
  Available := FPDFText_CountChars(Handle);
  if (Available < 0) or (Available > MaxTextChars) then
    raise EPdf.Create('Page text exceeds the supported character limit');
  if (Start < 0) or (Start > Available) then raise EPdf.Create('Text position is out of range');
  if Count < 0 then Count := Available - Start;
  Count := Min(Count, Available - Start);
  if Count = 0 then Exit;
  SetLength(Buffer, Count * 2 + 1);
  N := FPDFText_GetText(Handle, Start, Count, PWideChar(Buffer));
  if (N < 1) or (N > Length(Buffer)) then raise EPdf.Create('PDFium could not extract this text');
  SetLength(Buffer, N - 1);
  Result := UTF8Encode(Buffer);
end;

function TPdfDocument.Text(Index: Integer; Start: Integer; Count: Integer): string;
begin
  Require(pcCopy);
  EnterCriticalSection(PdfiumLock);
  try
    Result := CopyText(RequireText(Index), Start, Count);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.PatternText(Index: Integer; out CharPositions: TIntArray): UnicodeString;
var
  Handle: Pointer;
  Count, I, N: Integer;
  C: LongWord;
  Space: Boolean;
begin
  Require(pcCopy);
  EnterCriticalSection(PdfiumLock);
  try
    Handle := RequireText(Index);
    Count := FPDFText_CountChars(Handle);
    if (Count < 0) or (Count > MaxTextChars) then raise EPdf.Create('Page text exceeds the pattern search limit');
    SetLength(Result, 2 * Count);
    SetLength(CharPositions, 2 * Count);
    N := 0;
    Space := True;
    for I := 0 to Count - 1 do
    begin
      C := FPDFText_GetUnicode(Handle, I);
      if (C <= $20) or (C = $A0) or ((C >= $2000) and (C <= $200A)) or
        (C = $2028) or (C = $2029) or (C = $202F) or (C = $205F) or (C = $3000) then
      begin
        if Space then Continue;
        C := $20;
        Space := True;
      end
      else Space := False;
      CharPositions[N] := I;
      Inc(N);
      if (C >= $10000) and (C <= $10FFFF) then
      begin
        Dec(C, $10000);
        Result[N] := WideChar($D800 or (C shr 10));
        CharPositions[N] := I;
        Inc(N);
        Result[N] := WideChar($DC00 or (C and $3FF));
      end
      else if (C <= $FFFF) and ((C < $D800) or (C >= $E000)) then Result[N] := WideChar(C)
      else Result[N] := WideChar($FFFD);
    end;
    if Space and (N > 0) then Dec(N);
    SetLength(Result, N);
    SetLength(CharPositions, N);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.TextRectangles(Index, Start, Count: Integer): TPdfRects;
var
  Handle: Pointer;
  Available: Integer;
begin
  Require(pcCopy);
  EnterCriticalSection(PdfiumLock);
  try
    Handle := RequireText(Index);
    Available := FPDFText_CountChars(Handle);
    if (Start < 0) or (Count < 1) or (Int64(Start) + Count > Available) then
      raise EPdf.Create('Text rectangle range is outside the page text');
    Result := RangeRects(Handle, Start, Count);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.RangeRects(Handle: Pointer; Start, Count: Integer): TPdfRects;
var
  I, N: Integer;
  Box: TPdfRect;
begin
  Result := nil;
  N := FPDFText_CountRects(Handle, Start, Count);
  if (N < 0) or (N > 100000) then raise EPdf.Create('Too many rectangles for this text selection');
  SetLength(Result, N);
  N := 0;
  for I := 0 to High(Result) do
    if FPDFText_GetRect(Handle, I, @Box.Left, @Box.Top, @Box.Right, @Box.Bottom) <> 0 then
    begin
      Result[N] := Box;
      Inc(N);
    end;
  SetLength(Result, N);
end;

function TPdfDocument.SelectText(Index, A, B: Integer; out Rects: TPdfRects): string;
var
  Handle: Pointer;
  Start, Count: Integer;
begin
  Require(pcCopy);
  EnterCriticalSection(PdfiumLock);
  try
    Handle := RequireText(Index);
    Start := Min(A, B);
    Count := Max(A, B) - Start + 1;
    Result := CopyText(Handle, Start, Count);
    Rects := RangeRects(Handle, Start, Count);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.TextPosition(Index: Integer; X, Y, Tolerance: Double): Integer;
begin
  Require(pcCopy);
  EnterCriticalSection(PdfiumLock);
  try
    Result := FPDFText_GetCharIndexAtPos(RequireText(Index), X, Y, Tolerance, Tolerance);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.SearchPage(Index: Integer; const Value: string; Limit: Integer;
  CaseSensitive, WholeWord: Boolean): TTextMatches;
var
  Page, Search: Pointer;
  Query: UnicodeString;
  I: Integer;
  Flags: LongWord;
begin
  Result := nil;
  if Value = '' then Exit;
  if (Length(Value) > 4096) or (Pos(#0, Value) <> 0) or (Limit < 1) or (Limit > 10000) then
    raise EPdf.Create('Invalid text search query or result limit');
  Query := UTF8Decode(Value);
  Flags := Ord(CaseSensitive) or (Ord(WholeWord) shl 1);
  EnterCriticalSection(PdfiumLock);
  try
    Page := RequireText(Index);
    Search := FPDFText_FindStart(Page, PWideChar(Query), Flags, 0);
    if Search = nil then raise EPdf.Create('PDFium could not start the search');
    try
      I := 0;
      while (I < Limit) and (FPDFText_FindNext(Search) <> 0) do
      begin
        if I = Length(Result) then SetLength(Result, Min(Limit, Max(I * 2, 16)));
        Result[I].Page := Index;
        Result[I].Start := FPDFText_GetSchResultIndex(Search);
        Result[I].Count := FPDFText_GetSchCount(Search);
        Result[I].Rects := RangeRects(Page, Result[I].Start, Result[I].Count);
        Inc(I);
      end;
      SetLength(Result, I);
    finally
      FPDFText_FindClose(Search);
    end;
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.Bookmarks: TBookmarks;
var
  Items: TBookmarks;
  Used: Integer;
  procedure Visit(Bookmark: Pointer; Parent, Depth: Integer);
  var
    Dest, Action: Pointer;
    Position: Integer;
  begin
    if Depth > 64 then raise EPdf.Create('The bookmark tree exceeds the nesting limit');
    while Bookmark <> nil do
    begin
      if Used >= MaxOutlineEntries then raise EPdf.Create('The bookmark tree exceeds the item limit');
      if Used = Length(Items) then SetLength(Items, Max(Used * 2, 64));
      Position := Used;
      Inc(Used);
      Items[Position].Title := ReadWide(Bookmark, FPDFBookmark_GetTitle);
      Items[Position].Parent := Parent;
      Dest := FPDFBookmark_GetDest(FHandle, Bookmark);
      if Dest = nil then
      begin
        Action := FPDFBookmark_GetAction(Bookmark);
        if (Action <> nil) and (FPDFAction_GetType(Action) = 1) then
          Dest := FPDFAction_GetDest(FHandle, Action);
      end;
      if Dest <> nil then Items[Position].Page := FPDFDest_GetDestPageIndex(FHandle, Dest) + 1;
      Visit(FPDFBookmark_GetFirstChild(FHandle, Bookmark), Position, Depth + 1);
      Bookmark := FPDFBookmark_GetNextSibling(FHandle, Bookmark);
    end;
  end;
begin
  Items := nil;
  Used := 0;
  EnterCriticalSection(PdfiumLock);
  try
    Visit(FPDFBookmark_GetFirstChild(FHandle, nil), -1, 0);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
  SetLength(Items, Used);
  Result := Items;
end;

function TPdfDocument.AttachmentNames: TStringArray;
var
  Count, I: Integer;
  Item: Pointer;
begin
  Result := nil;
  EnterCriticalSection(PdfiumLock);
  try
    Count := FPDFDoc_GetAttachmentCount(FHandle);
    if (Count < 0) or (Count > 10000) then raise EPdf.Create('Invalid attachment count');
    SetLength(Result, Count);
    for I := 0 to Count - 1 do
    begin
      Item := FPDFDoc_GetAttachment(FHandle, I);
      if Item <> nil then Result[I] := ReadWide(Item, FPDFAttachment_GetName);
    end;
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.Attachment(Index: Integer): TBytes;
var
  Item: Pointer;
  N, Actual: LongWord;
begin
  Result := nil;
  Require(pcCopy);
  EnterCriticalSection(PdfiumLock);
  try
    if (Index < 1) or (Index > FPDFDoc_GetAttachmentCount(FHandle)) then
      raise EPdf.Create('Attachment number is out of range');
    Item := FPDFDoc_GetAttachment(FHandle, Index - 1);
    if (Item = nil) or (FPDFAttachment_GetFile(Item, nil, 0, @N) = 0) then
      raise EPdf.Create('Could not read the attachment');
    if N > MaxPdfBytes then raise EPdf.Create('Attachment exceeds the file size limit');
    SetLength(Result, N);
    if (N <> 0) and ((FPDFAttachment_GetFile(Item, Pointer(Result), N, @Actual) = 0) or
      (Actual <> N)) then raise EPdf.Create('Could not extract the attachment');
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.FormFields(Index: Integer): TFormFields;
var
  Page, Annot: Pointer;
  I, N, Kind, J, Options, Selected: Integer;
  Size: LongWord;
  Bounds: TFPDFRect;
  Buffer: UnicodeString;
begin
  Result := nil;
  EnterCriticalSection(PdfiumLock);
  try
    if FForm = nil then Exit;
    Page := RequirePage(Index);
    N := FPDFPage_GetAnnotCount(Page);
    if (N < 0) or (N > MaxAnnotations) then raise EPdf.Create('Invalid page annotation count');
    SetLength(Result, N);
    N := 0;
    for I := 0 to High(Result) do
    begin
      Annot := FPDFPage_GetAnnot(Page, I);
      if Annot = nil then Continue;
      try
        if FPDFAnnot_GetSubtype(Annot) <> 20 then Continue;
        Kind := FPDFAnnot_GetFormFieldType(FForm, Annot);
        if Kind < 0 then Continue;
        Result[N].Kind := Kind;
        Result[N].Flags := FPDFAnnot_GetFormFieldFlags(FForm, Annot);
        Result[N].Name := ReadField(FForm, Annot, FPDFAnnot_GetFormFieldName);
        Result[N].Tooltip := ReadField(FForm, Annot, FPDFAnnot_GetFormFieldAlternateName);
        Result[N].Value := ReadField(FForm, Annot, FPDFAnnot_GetFormFieldValue);
        Result[N].ExportValue := ReadField(FForm, Annot, FPDFAnnot_GetFormFieldExportValue);
        if FPDFAnnot_GetRect(Annot, @Bounds) <> 0 then Result[N].Bounds := ToRect(Bounds);
        if Kind in [4, 5] then
        begin
          Options := FPDFAnnot_GetOptionCount(FForm, Annot);
          if (Options < 0) or (Options > 10000) then
            raise EPdf.Create('Invalid form field option count');
          SetLength(Result[N].Options, Options);
          SetLength(Result[N].Selected, Options);
          Selected := 0;
          for J := 0 to Options - 1 do
          begin
            Size := FPDFAnnot_GetOptionLabel(FForm, Annot, J, nil, 0);
            if WideBuffer(Buffer, Size) <> nil then
              Result[N].Options[J] := WideResult(Buffer,
                FPDFAnnot_GetOptionLabel(FForm, Annot, J, PWideChar(Buffer), Size));
            if FPDFAnnot_IsOptionSelected(FForm, Annot, J) <> 0 then
            begin
              Result[N].Selected[Selected] := J + 1;
              Inc(Selected);
            end;
          end;
          SetLength(Result[N].Selected, Selected);
        end;
        Inc(N);
      finally
        FPDFPage_CloseAnnot(Annot);
      end;
    end;
    SetLength(Result, N);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.HasFillCandidate(Index: Integer; X, Y: Double): Boolean;
var
  Page, Annot: Pointer;
  I, Count: Integer;
  Bounds: TFPDFRect;
begin
  EnterCriticalSection(PdfiumLock);
  try
    Page := RequirePage(Index);
    Count := FPDFPage_GetAnnotCount(Page);
    if (Count < 0) or (Count > MaxAnnotations) then Exit(False);
    for I := Count - 1 downto 0 do
    begin
      Annot := FPDFPage_GetAnnot(Page, I);
      if Annot = nil then Continue;
      try
        if (FPDFAnnot_GetSubtype(Annot) in [3, 13, 15]) and
          (FPDFAnnot_GetRect(Annot, @Bounds) <> 0) and InBox(ToRect(Bounds), X, Y) then Exit(True);
      finally
        FPDFPage_CloseAnnot(Annot);
      end;
    end;
    Result := False;
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.LinkPage(Index: Integer; X, Y: Double): Integer;
var
  Link, Dest, Action: Pointer;
begin
  Result := 0;
  EnterCriticalSection(PdfiumLock);
  try
    Link := FPDFLink_GetLinkAtPoint(RequirePage(Index), X, Y);
    if Link = nil then Exit;
    Dest := FPDFLink_GetDest(FHandle, Link);
    if Dest = nil then
    begin
      Action := FPDFLink_GetAction(Link);
      if (Action <> nil) and (FPDFAction_GetType(Action) = 1) then
        Dest := FPDFAction_GetDest(FHandle, Action);
    end;
    if Dest <> nil then Result := FPDFDest_GetDestPageIndex(FHandle, Dest) + 1;
    if (Result < 0) or (Result > FCount) then Result := 0;
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.LinkUrl(Index: Integer; X, Y: Double): string;
var
  Link, Action: Pointer;
  N: LongWord;
  C: Char;
begin
  Result := '';
  EnterCriticalSection(PdfiumLock);
  try
    Link := FPDFLink_GetLinkAtPoint(RequirePage(Index), X, Y);
    if Link = nil then Exit;
    Action := FPDFLink_GetAction(Link);
    if (Action = nil) or (FPDFAction_GetType(Action) <> 3) then Exit;
    N := FPDFAction_GetURIPath(FHandle, Action, nil, 0);
    if (N < 2) or (N > 8192) then Exit;
    SetLength(Result, N);
    if FPDFAction_GetURIPath(FHandle, Action, PAnsiChar(Result), N) <> N then Exit('');
    SetLength(Result, N - 1);
    if (Copy(LowerCase(Result), 1, 7) <> 'http://') and
      (Copy(LowerCase(Result), 1, 8) <> 'https://') then Exit('');
    for C in Result do if Ord(C) <= 32 then Exit('');
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function WriteNative(Writer: PFPDFWriter; Buffer: Pointer; Size: LongWord): LongInt; cdecl;
var
  Stream: TMemoryStream;
begin
  Result := 0;
  Stream := PNativeWriter(Writer)^.Destination;
  if (Size > MaxPdfBytes) or (Stream.Size + Size > MaxPdfBytes) then Exit;
  try
    if Size > 0 then Stream.WriteBuffer(Buffer^, Size);
    Result := 1;
  except
    Result := 0;
  end;
end;

function TPdfDocument.SaveNative(Incremental: Boolean): TBytes;
var
  Writer: TNativeWriter;
  CheckDoc: TPdfDocument;
  SaveFlags: Integer;
begin
  Result := nil;
  Writer.Base.Version := 1;
  Writer.Base.WriteBlock := @WriteNative;
  Writer.Destination := TMemoryStream.Create;
  try
    SaveFlags := 2;
    if Incremental and (Length(FRepairedBytes) = 0) then SaveFlags := 1;
    if FPDF_SaveAsCopy(FHandle, @Writer.Base, SaveFlags) = 0 then
      raise EPdf.Create('PDFium could not serialize the edited PDF');
    SetLength(Result, Writer.Destination.Size);
    if Writer.Destination.Size > 0 then Move(Writer.Destination.Memory^, Result[0], Length(Result));
    CheckDoc := TPdfDocument.Create(Result, FPassword);
    try
      if CheckDoc.Access.Encrypted <> FAccess.Encrypted then
        raise EPdf.Create('The edit would change the document encryption');
    finally
      CheckDoc.Free;
    end;
  finally
    Writer.Destination.Free;
  end;
end;

function TPdfDocument.StyledText(Index: Integer): TStyledTextRuns;
var
  TextHandle, ObjectRef, Prev: Pointer;
  Count, I, Start, Used, Flags, Weight: Integer;
  Code: LongWord;
  Style: TStyledTextRun;
  NewLine: Boolean;
  FontName: string;
  Name: array[0..511] of AnsiChar;

  procedure AddRun(IsBreak: Boolean; EndExclusive: Integer);
  begin
    if not IsBreak then
    begin
      if EndExclusive <= Start then Exit;
      Style.Text := CopyText(TextHandle, Start, EndExclusive - Start);
      if Style.Text = '' then Exit;
    end;
    if Used >= 50000 then raise EPdf.Create('Page has too many styled text runs to export');
    if Length(Result) = Used then SetLength(Result, Max(32, Used * 2));
    if IsBreak then Result[Used].LineBreak := True else Result[Used] := Style;
    Inc(Used);
  end;

begin
  Result := nil;
  Require(pcCopy);
  EnterCriticalSection(PdfiumLock);
  try
    TextHandle := RequireText(Index);
    Count := FPDFText_CountChars(TextHandle);
    if (Count < 0) or (Count > MaxTextChars) then raise EPdf.Create('Page text exceeds the styled export limit');
    Style := Default(TStyledTextRun);
    Style.Size := 11;
    Used := 0;
    Start := 0;
    Prev := nil;
    NewLine := False;
    for I := 0 to Count - 1 do
    begin
      Code := FPDFText_GetUnicode(TextHandle, I);
      if Code in [10, 13] then
      begin
        AddRun(False, I);
        if not NewLine then AddRun(True, I);
        NewLine := True;
        Start := I + 1;
        Continue;
      end;
      NewLine := False;
      ObjectRef := FPDFText_GetTextObject(TextHandle, I);
      if (ObjectRef = nil) or (ObjectRef = Prev) then Continue;
      AddRun(False, I);
      Start := I;
      Prev := ObjectRef;
      Style.Size := FPDFText_GetFontSize(TextHandle, I);
      if IsNan(Style.Size) or IsInfinite(Style.Size) or (Style.Size < 1) or (Style.Size > 500) then Style.Size := 11;
      FillChar(Name, SizeOf(Name), 0);
      Flags := 0;
      if FPDFText_GetFontInfo(TextHandle, I, @Name[0], SizeOf(Name), @Flags) > SizeOf(Name) then Name[0] := #0;
      Name[High(Name)] := #0;
      FontName := LowerCase(StrPas(@Name[0]));
      Weight := FPDFText_GetFontWeight(TextHandle, I);
      Style.Bold := (Weight >= 600) or (Pos('bold', FontName) > 0);
      Style.Italic := ((Flags and $40) <> 0) or (Pos('italic', FontName) > 0) or (Pos('oblique', FontName) > 0);
    end;
    AddRun(False, Count);
    SetLength(Result, Used);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.TextObjects(Index: Integer): TTextObjects;
var
  Page, ParsedText, Obj: Pointer;
  Count, Used, I: Integer;
  N: LongWord;
  Buffer: UnicodeString;
  Box: TFPDFRect;
begin
  Result := nil;
  Require(pcCopy);
  EnterCriticalSection(PdfiumLock);
  try
    Page := RequirePage(Index);
    ParsedText := RequireText(Index);
    Count := FPDFPage_CountObjects(Page);
    if (Count < 0) or (Count > 100000) then raise EPdf.Create('Page object count exceeds its limit');
    SetLength(Result, Count);
    Used := 0;
    for I := 0 to Count - 1 do
    begin
      Obj := FPDFPage_GetObject(Page, I);
      if (Obj = nil) or (FPDFPageObj_GetType(Obj) <> 1) then Continue;
      N := FPDFTextObj_GetText(Obj, ParsedText, nil, 0);
      if WideBuffer(Buffer, N) = nil then Continue;
      if FPDFPageObj_GetBounds(Obj, @Box.Left, @Box.Bottom, @Box.Right, @Box.Top) = 0 then Continue;
      Result[Used].Content := WideResult(Buffer, FPDFTextObj_GetText(Obj, ParsedText, PWideChar(Buffer), N));
      if Result[Used].Content = '' then Continue;
      Result[Used].Number := I + 1;
      Result[Used].Bounds := ToRect(Box);
      Inc(Used);
    end;
    SetLength(Result, Used);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

procedure SetNativeText(Obj: Pointer; const Value: string);
var
  W: UnicodeString;
begin
  W := UTF8Decode(Value);
  if FPDFText_SetText(Obj, PWideChar(W)) = 0 then
    raise EPdf.Create('The source font cannot encode the replacement text');
end;

function NativeTextBounds(Obj: Pointer): TPdfRect;
var
  Box: TFPDFRect;
begin
  if FPDFPageObj_GetBounds(Obj, @Box.Left, @Box.Bottom, @Box.Right, @Box.Top) = 0 then
    raise EPdf.Create('Could not measure the replacement text');
  Result := ToRect(Box);
end;

procedure WrapNativeText(Obj: Pointer; const Value: string; Right, Bottom, Leading: Double; Rows: TStrings);
var
  Text, Line, WordText, Trial: string;
  I, First: Integer;
  Bounds: TPdfRect;

  procedure AddLine;
  begin
    Rows.Add(Line);
    Line := '';
  end;

begin
  Text := StringReplace(Value, #13#10, #10, [rfReplaceAll]);
  Text := StringReplace(Text, #13, #10, [rfReplaceAll]);
  Text := StringReplace(Text, #9, ' ', [rfReplaceAll]);
  Line := '';
  I := 1;
  while I <= Length(Text) do
  begin
    if Text[I] = #10 then
    begin
      AddLine;
      Inc(I);
      Continue;
    end;
    if Text[I] = ' ' then
    begin
      Inc(I);
      Continue;
    end;
    First := I;
    while (I <= Length(Text)) and not (Text[I] in [' ', #10]) do Inc(I);
    WordText := Copy(Text, First, I - First);
    Trial := WordText;
    if Line <> '' then Trial := Line + ' ' + WordText;
    SetNativeText(Obj, Trial);
    Bounds := NativeTextBounds(Obj);
    if Bounds.Right > Right + 0.1 then
    begin
      if Line <> '' then AddLine;
      SetNativeText(Obj, WordText);
      Bounds := NativeTextBounds(Obj);
      if Bounds.Right > Right + 0.1 then
        raise EPdf.Create('A word is too wide for the page at the original font size');
      Trial := WordText;
    end;
    if Bounds.Bottom - Rows.Count * Leading < Bottom - 0.1 then
      raise EPdf.Create('The replacement does not fit below this line on the page');
    Line := Trial;
  end;
  if Line <> '' then AddLine;
end;

function TPdfDocument.EditTextObject(Index, Number: Integer; const Value: string): TBytes;
var
  Candidate, Saved: TPdfDocument;
  Page, Obj, Font, NewObj, Clip: Pointer;
  Item: TTextObject;
  Original, Crop, Replaced: TPdfRect;
  Matrix, RowMatrix: TFPDFMatrix;
  FontSize: Single;
  Leading, Right: Double;
  Rows: TStringList;
  I, J, InsertAt, Mode: Integer;
  R, G, B, A: LongWord;
  Found, NeedsRows: Boolean;
begin
  Require(pcModify);
  Require(pcCopy);
  if (Length(Value) > 65536) or (Pos(#0, Value) <> 0) or ((Value <> '') and (Trim(Value) = '')) then
    raise EPdf.Create('Enter up to 64 KiB of text, or clear the text to remove it');
  Found := False;
  for Item in TextObjects(Index) do
    if Item.Number = Number then
    begin
      if Item.Content = Value then Exit(FBytes);
      Original := Item.Bounds;
      Found := True;
      Break;
    end;
  if not Found then raise EPdf.Create('The selected page object is not editable text');
  Crop := PageBounds(Index);
  Rows := TStringList.Create;
  Candidate := nil;
  Saved := nil;
  try
    Candidate := TPdfDocument.Create(FBytes, FPassword);
    EnterCriticalSection(PdfiumLock);
    try
      Page := Candidate.RequirePage(Index);
      Obj := FPDFPage_GetObject(Page, Number - 1);
      if (Obj = nil) or (FPDFPageObj_GetType(Obj) <> 1) then
        raise EPdf.Create('Text object could not be opened');
      Mode := FPDFTextObj_GetTextRenderMode(Obj);
      if not (Mode in [0..2]) then raise EPdf.Create('Hidden text and text used as a clip cannot be edited here');
      if Value = '' then
      begin
        if FPDFPage_RemoveObject(Page, Obj) = 0 then raise EPdf.Create('Could not remove the selected text');
        FPDFPageObj_Destroy(Obj);
      end
      else
      begin
        NeedsRows := (Pos(#10, Value) > 0) or (Pos(#13, Value) > 0);
        if not NeedsRows then
        begin
          SetNativeText(Obj, Value);
          Replaced := NativeTextBounds(Obj);
          // Preserve the original line when the replacement fits the visible page.
          NeedsRows := (Replaced.Right > Math.Max(Crop.Right, Original.Right) + 0.1) or
            (Replaced.Left < Math.Min(Crop.Left, Original.Left) - 0.1) or
            (Replaced.Top > Math.Max(Crop.Top, Original.Top) + 0.1) or
            (Replaced.Bottom < Math.Min(Crop.Bottom, Original.Bottom) - 0.1);
        end;
        if not NeedsRows then Rows.Add(Value)
        else
        begin
          Clip := FPDFPageObj_GetClipPath(Obj);
          if (Mode <> 0) or (FPDFPageObj_CountMarks(Obj) <> 0) or
            (FPDFPageObj_HasTransparency(Obj) <> 0) or
            ((Clip <> nil) and (FPDFClipPath_CountPaths(Clip) > 0)) then
            raise EPdf.Create('Use a shorter replacement for styled or clipped text');
          if (FPDFPageObj_GetMatrix(Obj, @Matrix) = 0) or
            (Abs(Matrix.B) > 0.0001) or (Abs(Matrix.C) > 0.0001) or
            (Matrix.A <= 0) or (Matrix.D <= 0) or (FPDFTextObj_GetFontSize(Obj, @FontSize) = 0) or
            IsNan(FontSize) or IsInfinite(FontSize) or (FontSize <= 0) then
            raise EPdf.Create('Use a shorter replacement for turned or transformed text');
          Font := FPDFTextObj_GetFont(Obj);
          if (Font = nil) or (FPDFPageObj_GetFillColor(Obj, @R, @G, @B, @A) = 0) then
            raise EPdf.Create('Could not retain the source font and text colour');
          Leading := FontSize * Matrix.D * 1.2;
          Right := Math.Min(Crop.Right, Math.Max(Original.Right, Crop.Right - 36));
          WrapNativeText(Obj, Value, Right, Crop.Bottom, Leading, Rows);
          InsertAt := Number;
          J := 0;
          for I := 0 to Rows.Count - 1 do
          begin
            if Rows[I] = '' then Continue;
            RowMatrix := Matrix;
            RowMatrix.F := RowMatrix.F - I * Leading;
            if J = 0 then
            begin
              SetNativeText(Obj, Rows[I]);
              if FPDFPageObj_SetMatrix(Obj, @RowMatrix) = 0 then
                raise EPdf.Create('Could not position the replacement text');
            end
            else
            begin
              NewObj := FPDFPageObj_CreateTextObj(Candidate.FHandle, Font, FontSize);
              if NewObj = nil then raise EPdf.Create('Could not add a wrapped text line');
              try
                SetNativeText(NewObj, Rows[I]);
                if (FPDFPageObj_SetMatrix(NewObj, @RowMatrix) = 0) or
                  (FPDFPageObj_SetFillColor(NewObj, R, G, B, A) = 0) then
                  raise EPdf.Create('Could not position the wrapped text line');
              except
                FPDFPageObj_Destroy(NewObj);
                raise;
              end;
              if FPDFPage_InsertObjectAtIndex(Page, NewObj, InsertAt) = 0 then
                raise EPdf.Create('Could not insert the wrapped text line');
              Inc(InsertAt);
            end;
            Inc(J);
          end;
        end;
      end;
      if FPDFPage_GenerateContent(Page) = 0 then raise EPdf.Create('Could not regenerate the edited page');
      Result := Candidate.SaveNative(True);
    finally
      LeaveCriticalSection(PdfiumLock);
    end;
    FreeAndNil(Candidate);
    if Rows.Count > 0 then
    begin
      Saved := TPdfDocument.Create(Result, FPassword);
      J := 0;
      for Item in Saved.TextObjects(Index) do
      begin
        if Item.Number < Number then Continue;
        while (J < Rows.Count) and (Rows[J] = '') do Inc(J);
        if J = Rows.Count then Break;
        if (Item.Content <> Rows[J]) and (Item.Content <> Rows[J] + ' ') then Break;
        Inc(J);
      end;
      while (J < Rows.Count) and (Rows[J] = '') do Inc(J);
      if J <> Rows.Count then raise EPdf.Create('The replacement text did not round-trip through the source font');
    end;
  finally
    Rows.Free;
    Candidate.Free;
    Saved.Free;
  end;
end;

function TPdfDocument.RequireArtwork(Page: Pointer; Number: Integer; out ObjectIndex: Integer): Pointer;
var
  I, N, Kind: Integer;
  Obj: Pointer;
begin
  N := FPDFPage_CountObjects(Page);
  if (N < 0) or (N > 100000) then raise EPdf.Create('Page artwork exceeds the object limit');
  for I := 0 to N - 1 do
  begin
    Obj := FPDFPage_GetObject(Page, I);
    if Obj = nil then Continue;
    Kind := FPDFPageObj_GetType(Obj);
    if Kind in [3, 5] then
    begin
      Dec(Number);
      if Number = 0 then
      begin
        ObjectIndex := I;
        Exit(Obj);
      end;
    end;
  end;
  raise EPdf.Create('That image or form artwork was not found on this page');
end;

function VisibleArtworkBounds(Obj: Pointer; const Bounds, PageBox: TPdfRect): TPdfRect;
var
  Clip, Segment: Pointer;
  Path, I, N, Budget: Integer;
  R: TPdfRect;
  X, Y: Single;
  HasPoint: Boolean;
begin
  Result := IntersectBox(Bounds, PageBox);
  Clip := FPDFPageObj_GetClipPath(Obj);
  if Clip = nil then Exit;
  Budget := 16384;
  for Path := 0 to FPDFClipPath_CountPaths(Clip) - 1 do
  begin
    N := FPDFClipPath_CountPathSegments(Clip, Path);
    if (N < 1) or (N > Budget) then Exit;
    Dec(Budget, N);
    R := Default(TPdfRect);
    HasPoint := False;
    for I := 0 to N - 1 do
    begin
      Segment := FPDFClipPath_GetPathSegment(Clip, Path, I);
      if (Segment = nil) or (FPDFPathSegment_GetPoint(Segment, @X, @Y) = 0) then Exit;
      if IsNan(X) or IsInfinite(X) or IsNan(Y) or IsInfinite(Y) then Exit;
      if not HasPoint then
      begin
        R.Left := X;
        R.Right := X;
        R.Bottom := Y;
        R.Top := Y;
        HasPoint := True;
      end
      else
      begin
        R.Left := Math.Min(R.Left, X);
        R.Right := Math.Max(R.Right, X);
        R.Bottom := Math.Min(R.Bottom, Y);
        R.Top := Math.Max(R.Top, Y);
      end;
    end;
    Result := IntersectBox(Result, R);
    if not HasArea(Result) then Exit;
  end;
end;

function TPdfDocument.Artwork(Index: Integer): TArtworkList;
var
  Page, Obj: Pointer;
  Count, Used, I, Kind: Integer;
  Box: TFPDFRect;
  PageBox: TPdfRect;
  W, H, Size: LongWord;
  Mark: Pointer;
  J: Integer;
  Tag: array[0..Length(ArtworkCropTag)] of WideChar;
begin
  Result := nil;
  EnterCriticalSection(PdfiumLock);
  try
    Page := RequirePage(Index);
    PageBox := PageBounds(Index);
    Count := FPDFPage_CountObjects(Page);
    if (Count < 0) or (Count > 100000) then raise EPdf.Create('Page artwork exceeds the object limit');
    SetLength(Result, Count);
    Used := 0;
    for I := 0 to Count - 1 do
    begin
      Obj := FPDFPage_GetObject(Page, I);
      if Obj = nil then Continue;
      Kind := FPDFPageObj_GetType(Obj);
      if not (Kind in [3, 5]) then Continue;
      Result[Used].Number := Used + 1;
      Result[Used].IsForm := Kind = 5;
      for J := 0 to Min(128, FPDFPageObj_CountMarks(Obj)) - 1 do
      begin
        Mark := FPDFPageObj_GetMark(Obj, J);
        if (Mark <> nil) and (FPDFPageObjMark_GetName(Mark, @Tag[0], SizeOf(Tag), @Size) <> 0) and
          (Size = SizeOf(Tag)) and (Tag[High(Tag)] = #0) and
          (UnicodeString(PWideChar(@Tag[0])) = ArtworkCropTag) then
        begin
          Result[Used].Cropped := True;
          Break;
        end;
      end;
      Box := Default(TFPDFRect);
      FPDFPageObj_GetBounds(Obj, @Box.Left, @Box.Bottom, @Box.Right, @Box.Top);
      Result[Used].Bounds := ToRect(Box);
      Result[Used].Visible := VisibleArtworkBounds(Obj, Result[Used].Bounds, PageBox);
      if (Kind = 3) and (FPDFImageObj_GetImagePixelSize(Obj, @W, @H) <> 0) then
      begin
        Result[Used].PixelWidth := Min(W, LongWord(MaxInt));
        Result[Used].PixelHeight := Min(H, LongWord(MaxInt));
      end;
      Inc(Used);
    end;
    SetLength(Result, Used);
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function ReadBitmapPixels(Bitmap: Pointer): TPixels;
var
  Stride, Kind, X, Y, Components, Alpha, C: Integer;
  Source, Scan, Target: PByte;
begin
  Result := Default(TPixels);
  Result.Width := FPDFBitmap_GetWidth(Bitmap);
  Result.Height := FPDFBitmap_GetHeight(Bitmap);
  if (Result.Width < 1) or (Result.Height < 1) or
    (Int64(Result.Width) * Result.Height > MaxBitmapPixels) then raise EPdf.Create('Image dimensions exceed the pixel limit');
  Kind := FPDFBitmap_GetFormat(Bitmap);
  case Kind of
    1: Components := 1;
    2: Components := 3;
    3..5: Components := 4;
    else raise EPdf.Create('Unsupported PDFium image format');
  end;
  Stride := FPDFBitmap_GetStride(Bitmap);
  Source := FPDFBitmap_GetBuffer(Bitmap);
  if (Stride < Result.Width * Components) or (Source = nil) then raise EPdf.Create('PDFium returned an incomplete image');
  SetLength(Result.BGRA, Result.Width * Result.Height * 4);
  Target := Pointer(Result.BGRA);
  for Y := 0 to Result.Height - 1 do
  begin
    Scan := Source + SizeInt(Y) * Stride;
    for X := 0 to Result.Width - 1 do
    begin
      Alpha := 255;
      if Kind in [4, 5] then Alpha := Scan[3];
      Target[3] := Alpha;
      for C := 0 to 2 do
      case Kind of
        1: Target[C] := Scan[0];
        5: if Alpha = 0 then Target[C] := 0 else Target[C] := Min(255, Scan[C] * 255 div Alpha);
        else Target[C] := Scan[C];
      end;
      Inc(Scan, Components);
      Inc(Target, 4);
    end;
  end;
end;

function TPdfDocument.ReadArtworkBitmap(Page, Obj: Pointer): TPixels;
var
  Original, NativeScale: TFPDFMatrix;
  W, H: LongWord;
  Bitmap: Pointer;
begin
  if FPDFPageObj_GetType(Obj) <> 3 then raise EPdf.Create('Select a raster image');
  if (FPDFImageObj_GetImagePixelSize(Obj, @W, @H) = 0) or (W = 0) or (H = 0) or
    (W > MaxBitmapPixels div H) then raise EPdf.Create('Image dimensions exceed the pixel limit');
  if FPDFPageObj_GetMatrix(Obj, @Original) = 0 then raise EPdf.Create('The image placement is unavailable');
  NativeScale := Default(TFPDFMatrix);
  NativeScale.A := W;
  NativeScale.D := H;
  if FPDFPageObj_SetMatrix(Obj, @NativeScale) = 0 then raise EPdf.Create('Could not read the image at native size');
  try
    Bitmap := FPDFImageObj_GetRenderedBitmap(FHandle, Page, Obj);
    if Bitmap = nil then raise EPdf.Create('PDFium could not decode this image');
    try
      Result := ReadBitmapPixels(Bitmap);
    finally
      FPDFBitmap_Destroy(Bitmap);
    end;
  finally
    FPDFPageObj_SetMatrix(Obj, @Original);
  end;
end;

function TPdfDocument.ArtworkPixels(Index, Number: Integer): TPixels;
var
  Snapshot: TPdfDocument;
  Page: Pointer;
  ObjectIndex: Integer;
begin
  Require(pcCopy);
  Snapshot := TPdfDocument.Create(FBytes, FPassword);
  try
    EnterCriticalSection(PdfiumLock);
    try
      Page := Snapshot.RequirePage(Index);
      Result := Snapshot.ReadArtworkBitmap(Page, Snapshot.RequireArtwork(Page, Number, ObjectIndex));
    finally
      LeaveCriticalSection(PdfiumLock);
    end;
  finally
    Snapshot.Free;
  end;
end;

function TPdfDocument.ArtworkJpeg(Index, Number: Integer): TBytes;
var
  Obj: Pointer;
  ObjectIndex: Integer;
  N: LongWord;
  Filter: array[0..31] of AnsiChar;
begin
  Result := nil;
  Require(pcCopy);
  EnterCriticalSection(PdfiumLock);
  try
    Obj := RequireArtwork(RequirePage(Index), Number, ObjectIndex);
    if FPDFPageObj_GetType(Obj) <> 3 then raise EPdf.Create('Select a raster image');
    if (FPDFPageObj_HasTransparency(Obj) <> 0) or (FPDFImageObj_GetImageFilterCount(Obj) <> 1) then Exit;
    FillChar(Filter, SizeOf(Filter), 0);
    if (FPDFImageObj_GetImageFilter(Obj, 0, @Filter[0], SizeOf(Filter)) <> 10) or
      (StrPas(@Filter[0]) <> 'DCTDecode') then Exit;
    N := FPDFImageObj_GetImageDataRaw(Obj, nil, 0);
    if (N < 4) or (N > 128 * 1024 * 1024) then Exit;
    SetLength(Result, N);
    if (FPDFImageObj_GetImageDataRaw(Obj, @Result[0], N) <> N) or
      (Result[0] <> $FF) or (Result[1] <> $D8) then Result := nil;
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

procedure ValidateMatrix(const M: TFPDFMatrix);
  function Valid(Value: Single): Boolean;
  begin
    Result := not IsNan(Value) and not IsInfinite(Value) and (Abs(Value) <= 10000000);
  end;
begin
  if not (Valid(M.A) and Valid(M.B) and Valid(M.C) and Valid(M.D) and Valid(M.E) and Valid(M.F)) then
    raise EPdf.Create('The placement transform is out of range');
  if Abs(Double(M.A) * M.D - Double(M.B) * M.C) < 0.0000001 then
    raise EPdf.Create('The artwork transform would collapse its area');
end;

function MultiplyMatrix(const T, M: TFPDFMatrix): TFPDFMatrix;
begin
  Result.A := T.A * M.A + T.C * M.B;
  Result.B := T.B * M.A + T.D * M.B;
  Result.C := T.A * M.C + T.C * M.D;
  Result.D := T.B * M.C + T.D * M.D;
  Result.E := T.A * M.E + T.C * M.F + T.E;
  Result.F := T.B * M.E + T.D * M.F + T.F;
end;

function ToNativeMatrix(const T: TPdfAffine): TFPDFMatrix;
begin
  Result.A := T.A;
  Result.B := T.B;
  Result.C := T.C;
  Result.D := T.D;
  Result.E := T.E;
  Result.F := T.F;
  ValidateMatrix(Result);
end;

function TPdfDocument.EditArtwork(Index, Number: Integer; const Edit: TArtworkEdit): TBytes;
var
  Candidate: TPdfDocument;
  Page, Obj: Pointer;
  M: TFPDFMatrix;
  Transform: TPdfAffine;
  Box: TFPDFRect;
  Origin, Target: TPdfRect;
  XScale, YScale: Double;
  ObjectIndex, Destination, Last: Integer;
  Source: TBytes;
  Q: TQPdf;
  PageObj, Contents, Stream: TQObj;
  I: Integer;
  Reorder: Boolean;

begin
  Require(pcModify);
  Reorder := (Edit.Action = 'bring_to_front') or (Edit.Action = 'send_to_back') or
    (Edit.Action = 'bring_forward') or (Edit.Action = 'send_backward');
  Source := FBytes;
  if Reorder then
  begin
    Q := OpenObjects;
    try
      PageObj := Q.Page(Index);
      Contents := Q.Key(PageObj, '/Contents');
      if Q.Count(Contents) > 1 then
      begin
        // PDFium generates each stream separately. Share one stream so the painting order
        // can change across the original stream boundaries.
        for I := 0 to Q.Count(Contents) - 1 do
        begin
          Stream := Q.Item(Contents, I);
          if Q.IsStream(Stream) and Q.Has(qpdf_oh_get_dict(Q.Handle, Stream), '/PCDecoration') then
            raise EPdf.Create('Remove the page decorations before reordering artwork across content streams');
        end;
        Q.Put(PageObj, '/Contents', Q.NewStream(Q.PageProgram(PageObj)));
        Source := Q.Edited;
      end;
    finally
      Q.Free;
    end;
  end;
  Candidate := TPdfDocument.Create(Source, FPassword);
  try
    EnterCriticalSection(PdfiumLock);
    try
      Page := Candidate.RequirePage(Index);
      Obj := Candidate.RequireArtwork(Page, Number, ObjectIndex);
      if Edit.Action = 'delete' then
      begin
        if FPDFPage_RemoveObject(Page, Obj) = 0 then raise EPdf.Create('Could not delete the artwork');
        FPDFPageObj_Destroy(Obj);
      end
      else if Reorder then
      begin
        Last := FPDFPage_CountObjects(Page) - 1;
        case Edit.Action of
          'bring_to_front': Destination := Last;
          'send_to_back': Destination := 0;
          'bring_forward': Destination := ObjectIndex + 1;
          else Destination := ObjectIndex - 1;
        end;
        if (Destination < 0) or (Destination > Last) or (Destination = ObjectIndex) then
          raise EPdf.Create('The artwork is already at that stacking limit');
        if FPDFPage_RemoveObject(Page, Obj) = 0 then raise EPdf.Create('Could not reorder the artwork');
        if FPDFPage_InsertObjectAtIndex(Page, Obj, Destination) = 0 then
          raise EPdf.Create('Could not restore the artwork in its new stacking position');
      end
      else
      begin
        if (FPDFPageObj_GetMatrix(Obj, @M) = 0) or
          (FPDFPageObj_GetBounds(Obj, @Box.Left, @Box.Bottom, @Box.Right, @Box.Top) = 0) then
          raise EPdf.Create('The artwork placement is unavailable');
        Transform := Affine(1, 0, 0, 1, 0, 0);
        case Edit.Action of
          'move':
            begin
              Origin := ToRect(Box);
              Target := Edit.Placement;
              if not HasArea(Origin) or not HasArea(Target) then
                raise EPdf.Create('The new artwork rectangle must have positive width and height');
              XScale := (Target.Right - Target.Left) / (Origin.Right - Origin.Left);
              YScale := (Target.Top - Target.Bottom) / (Origin.Top - Origin.Bottom);
              Transform := Affine(XScale, 0, 0, YScale,
                Target.Left - Origin.Left * XScale, Target.Bottom - Origin.Bottom * YScale);
            end;
          'transform': Transform := Edit.Matrix;
          else raise EPdf.Create('Unsupported artwork edit ' + Edit.Action);
        end;
        M := MultiplyMatrix(ToNativeMatrix(Transform), M);
        ValidateMatrix(M);
        if FPDFPageObj_SetMatrix(Obj, @M) = 0 then raise EPdf.Create('Could not update the artwork placement');
      end;
      if FPDFPage_GenerateContent(Page) = 0 then raise EPdf.Create('Could not regenerate the edited page');
      Result := Candidate.SaveNative;
    finally
      LeaveCriticalSection(PdfiumLock);
    end;
  finally
    Candidate.Free;
  end;
end;

function TPdfDocument.FlattenAnnotations(const Pages: TIntArray; ForPrint: Boolean): TBytes;
var
  Candidate: TPdfDocument;
  Page, Status: Integer;
  Changed: Boolean;
begin
  Require(pcModify);
  Require(pcComment);
  Require(pcForm);
  if Length(Pages) = 0 then raise EPdf.Create('Select pages to flatten');
  Candidate := TPdfDocument.Create(FBytes, FPassword);
  try
    EnterCriticalSection(PdfiumLock);
    try
      Changed := False;
      for Page in Pages do
      begin
        Status := FPDFPage_Flatten(Candidate.RequirePage(Page), Ord(ForPrint));
        if Status = 0 then raise EPdf.CreateFmt('Could not flatten annotations on page %d', [Page]);
        if Status = 1 then Changed := True;
      end;
      if Changed then Result := Candidate.SaveNative else Result := FBytes;
    finally
      LeaveCriticalSection(PdfiumLock);
    end;
  finally
    Candidate.Free;
  end;
end;

function TPdfDocument.Signatures: TSignatures;
var
  Count, I: Integer;
  Sig: Pointer;
  N: LongWord;
begin
  Result := nil;
  EnterCriticalSection(PdfiumLock);
  try
    Count := FPDF_GetSignatureCount(FHandle);
    if (Count < 0) or (Count > 1000) then raise EPdf.Create('PDF signature count exceeds its limit');
    SetLength(Result, Count);
    for I := 0 to Count - 1 do
    begin
      Sig := FPDF_GetSignatureObject(FHandle, I);
      if Sig = nil then Continue;
      Result[I].SubFilter := ReadAscii(Sig, FPDFSignatureObj_GetSubFilter);
      Result[I].Reason := ReadWide(Sig, FPDFSignatureObj_GetReason);
      Result[I].Time := ReadAscii(Sig, FPDFSignatureObj_GetTime);
      Result[I].Certification := FPDFSignatureObj_GetDocMDPPermission(Sig);
      N := FPDFSignatureObj_GetByteRange(Sig, nil, 0);
      if (N > 0) and (N <= 16) then
      begin
        SetLength(Result[I].ByteRange, N);
        if FPDFSignatureObj_GetByteRange(Sig, @Result[I].ByteRange[0], N) <> N then
          Result[I].ByteRange := nil;
      end;
      N := FPDFSignatureObj_GetContents(Sig, nil, 0);
      if (N > 0) and (N <= 1024 * 1024) then
      begin
        SetLength(Result[I].Contents, N);
        if FPDFSignatureObj_GetContents(Sig, Pointer(Result[I].Contents), N) <> N then
          Result[I].Contents := nil;
      end;
    end;
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

function TPdfDocument.PageToPixel(Index, Width, Height, Rotation: Integer; X, Y: Double): TPoint;
begin
  EnterCriticalSection(PdfiumLock);
  try
    if FPDF_PageToDevice(RequirePage(Index), 0, 0, Width, Height, Rotation,
      X, Y, @Result.X, @Result.Y) = 0 then raise EPdf.Create('Could not map the PDF coordinate');
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

procedure TPdfDocument.PixelToPage(Index, Width, Height, Rotation, X, Y: Integer; out PX, PY: Double);
begin
  EnterCriticalSection(PdfiumLock);
  try
    if FPDF_DeviceToPage(RequirePage(Index), 0, 0, Width, Height, Rotation,
      X, Y, @PX, @PY) = 0 then raise EPdf.Create('Could not map the page coordinate');
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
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

function PauseForEvent(Info: PFPDFPause): LongInt; cdecl;
begin
  Result := Ord(WaitForSingleObject(THandle(PtrUInt(Info^.UserData)), 0) = WAIT_OBJECT_0);
end;

procedure TPdfDocument.RenderInto(Index, Width, Height, Rotation: Integer; const Tile: TRect;
  Buffer: Pointer; BufferLength: SizeUInt; WithAnnotations, ForPrint, HighlightFields: Boolean;
  CancelEvent: THandle);
var
  Page, Bitmap: Pointer;
  Flags, Progress: Integer;
  Pause: TFPDFPause;
  ChangedWidgets: array of record
    Handle: Pointer;
    OriginalFlags: LongInt;
  end;
  ChangedCount: Integer;

  procedure CheckCancelled;
  begin
    if (CancelEvent <> 0) and (PauseForEvent(@Pause) <> 0) then
      raise EPdfRenderCancelled.Create('Page rendering was cancelled');
  end;

  function PreparePrintWidgets: Boolean;
  const
    WidgetSubtype = 20;
    Hidden = 2;
    Print = 4;
    NoView = 32;
  var
    I, Count, Original, Changed: Integer;
    Annot: Pointer;
  begin
    Result := False;
    Count := FPDFPage_GetAnnotCount(Page);
    if (Count < 0) or (Count > MaxAnnotations) then raise EPdf.Create('Invalid printable annotation count');
    SetLength(ChangedWidgets, Count);
    for I := 0 to Count - 1 do
    begin
      Annot := FPDFPage_GetAnnot(Page, I);
      if Annot = nil then Continue;
      try
        if FPDFAnnot_GetSubtype(Annot) <> WidgetSubtype then Continue;
        Original := FPDFAnnot_GetFlags(Annot);
        Changed := Original;
        if (Original and Print) = 0 then Changed := Original or Hidden
        else if (Original and Hidden) = 0 then
        begin
          Changed := Original and not NoView;
          Result := True;
        end;
        if Changed <> Original then
        begin
          if FPDFAnnot_SetFlags(Annot, Changed) = 0 then raise EPdf.Create('Could not set print-only form visibility');
          ChangedWidgets[ChangedCount].OriginalFlags := Original;
          ChangedWidgets[ChangedCount].Handle := Annot;
          Inc(ChangedCount);
          Annot := nil;
        end;
      finally
        if Annot <> nil then FPDFPage_CloseAnnot(Annot);
      end;
    end;
  end;

  procedure RestorePrintWidgets;
  var
    I: Integer;
  begin
    for I := 0 to ChangedCount - 1 do
    begin
      FPDFAnnot_SetFlags(ChangedWidgets[I].Handle, ChangedWidgets[I].OriginalFlags);
      FPDFPage_CloseAnnot(ChangedWidgets[I].Handle);
    end;
  end;

begin
  if (Buffer = nil) or (BufferLength < SizeUInt(RasterBytes(Width, Height, Rotation, Tile))) then
    raise EPdf.Create('Render buffer is too small');
  Pause := Default(TFPDFPause);
  Pause.Version := 1;
  Pause.ShouldPause := @PauseForEvent;
  Pause.UserData := Pointer(PtrUInt(CancelEvent));
  CheckCancelled;
  EnterCriticalSection(PdfiumLock);
  try
    Page := RequirePage(Index);
    Bitmap := FPDFBitmap_CreateEx(Tile.Width, Tile.Height, 4, Buffer, Tile.Width * 4);
    if Bitmap = nil then raise EPdf.Create('PDFium could not allocate a render bitmap');
    try
      if FPDFBitmap_FillRect(Bitmap, 0, 0, Tile.Width, Tile.Height, $FFFFFFFF) = 0 then
        raise EPdf.Create('PDFium could not initialize the render bitmap');
      Flags := Ord(WithAnnotations) or (Ord(ForPrint) shl 11);
      if CancelEvent = 0 then FPDF_RenderPageBitmap(Bitmap, Page, -Tile.Left, -Tile.Top, Width, Height, Rotation, Flags)
      else
      begin
        Progress := FPDF_RenderPageBitmap_Start(Bitmap, Page, -Tile.Left, -Tile.Top,
          Width, Height, Rotation, Flags, @Pause);
        try
          while Progress = 1 do
          begin
            CheckCancelled;
            Progress := FPDF_RenderPage_Continue(Page, @Pause);
          end;
          CheckCancelled;
          if Progress <> 2 then raise EPdf.Create('PDFium could not render the page');
        finally
          FPDF_RenderPage_Close(Page);
        end;
      end;
      if WithAnnotations and (FForm <> nil) then
      begin
        ChangedCount := 0;
        try
          if not ForPrint or PreparePrintWidgets then
          begin
            if HighlightFields and not ForPrint then
            begin
              FPDF_SetFormFieldHighlightColor(FForm, 0, Windows.RGB(96, 148, 232));
              FPDF_SetFormFieldHighlightAlpha(FForm, 75);
            end
            else FPDF_RemoveFormFieldHighlight(FForm);
            FPDF_FFLDraw(FForm, Bitmap, Page, -Tile.Left, -Tile.Top, Width, Height, Rotation, Flags);
          end;
        finally
          RestorePrintWidgets;
        end;
      end;
      CheckCancelled;
    finally
      FPDFBitmap_Destroy(Bitmap);
    end;
  finally
    LeaveCriticalSection(PdfiumLock);
  end;
end;

initialization
  InitCriticalSection(PdfiumLock);
finalization
  DoneCriticalSection(PdfiumLock);
end.
