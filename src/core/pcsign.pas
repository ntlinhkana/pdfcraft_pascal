unit pcsign;

{$mode objfpc}{$H+}{$codepage utf8}{$packrecords c}

interface

uses SysUtils, fpjson, pcbase, pcdocument;

type
  TSignatureOptions = record
    Page: Integer;
    Field, Reason: string;
    HasRectangle: Boolean;
    Rectangle: TPdfRect;
  end;

function VerifySignatures(Doc: TPdfDocument): TJSONArray;
function SignWithPfx(Doc: TPdfDocument; const Pfx: TBytes; const Password, Reason: string;
  Page: Integer): TBytes; overload;
function SignWithPfx(Doc: TPdfDocument; const Pfx: TBytes; const Password: string;
  const Options: TSignatureOptions): TBytes; overload;
function WindowsSigningIds: TJSONObject;
function SignWithWindowsId(Doc: TPdfDocument; const Id: string; const Options: TSignatureOptions): TBytes;

implementation

uses Windows, Math, StrUtils, pcqpdf, pcqpdfapi, pcsession, pcgeometry, pcedits, pcforms;

const
  EncodingFlags = $00010001; // X509_ASN_ENCODING or PKCS_7_ASN_ENCODING
  SignatureReserve = 16384;
  Sha256Oid: PAnsiChar = '2.16.840.1.101.3.4.2.1';
  Sentinel1 = '88888888001';
  Sentinel2 = '88888888002';
  Sentinel3 = '88888888003';

type
  TBlob = record
    Size: DWORD;
    Data: PByte;
  end;
  PCert = ^TCert;
  TCert = record
    Encoding: DWORD;
    Encoded: PByte;
    Count: DWORD;
    Info, Store: Pointer;
  end;
  TAlgorithm = record
    Oid: PAnsiChar;
    Params: TBlob;
  end;
  TSignParams = record
    Size, Encoding: DWORD;
    Certificate: PCert;
    Digest: TAlgorithm;
    HashAux: Pointer;
    CertCount: DWORD;
    Certificates: ^PCert;
    CrlCount: DWORD;
    Crls: Pointer;
    AuthCount: DWORD;
    Auth: Pointer;
    OtherCount: DWORD;
    Other: Pointer;
    Flags, InnerType: DWORD;
  end;
  TVerifyParams = record
    Size, Encoding: DWORD;
    Provider: PtrUInt;
    GetSignerCert, Argument: Pointer;
  end;
  TExtendedUsage = record
    Count: DWORD;
    Identifiers: Pointer;
  end;
  TUsage = record
    Kind: DWORD;
    Values: TExtendedUsage;
  end;
  TChainParams = record
    Size: DWORD;
    Usage, IssuancePolicy: TUsage;
    RetrievalTimeout: DWORD;
    CheckFreshness: LongBool;
    Freshness: DWORD;
    CacheSince, StrongPolicy: Pointer;
    StrongFlags: DWORD;
  end;
  PChain = ^TChain;
  TChain = record
    Size, ErrorStatus, InfoStatus: DWORD;
  end;

function VerifyDetached(const Params: TVerifyParams; SignerIndex: DWORD; Signature: PByte;
  SignatureSize, PartCount: DWORD; Parts: PPByte; PartSizes: PDWORD;
  out Certificate: PCert): LongBool; stdcall;
  external 'crypt32.dll' name 'CryptVerifyDetachedMessageSignature';
function MakeSignature(const Params: TSignParams; Detached: LongBool; PartCount: DWORD;
  Parts: PPByte; PartSizes: PDWORD; ResultBytes: PByte; var ResultSize: DWORD): LongBool;
  stdcall; external 'crypt32.dll' name 'CryptSignMessage';
function ChainFor(Engine: Pointer; Cert: PCert; Time: Pointer; Store: Pointer; const Params: TChainParams;
  Flags: DWORD; Reserved: Pointer; out Chain: PChain): LongBool; stdcall;
  external 'crypt32.dll' name 'CertGetCertificateChain';
procedure FreeChain(Chain: PChain); stdcall;
  external 'crypt32.dll' name 'CertFreeCertificateChain';
function FreeCert(Cert: PCert): LongBool; stdcall;
  external 'crypt32.dll' name 'CertFreeCertificateContext';
function CertLabel(Cert: PCert; Kind, Flags: DWORD; Param: Pointer; Name: PWideChar; Count: DWORD): DWORD;
  stdcall; external 'crypt32.dll' name 'CertGetNameStringW';
function ReadPfx(const Data: TBlob; Password: PWideChar; Flags: DWORD): Pointer; stdcall;
  external 'crypt32.dll' name 'PFXImportCertStore';
function ReadCertificate(Store: Pointer; Prev: PCert): PCert; stdcall;
  external 'crypt32.dll' name 'CertEnumCertificatesInStore';
function OpenCertStore(Provider: Pointer; Encoding: DWORD; Legacy: PtrUInt; Flags: DWORD;
  Parameter: Pointer): Pointer; stdcall; external 'crypt32.dll' name 'CertOpenStore';
function DuplicateCert(Cert: PCert): PCert; stdcall; external 'crypt32.dll' name 'CertDuplicateCertificateContext';
function HashCertificate(Algorithm: PWideChar; Options: DWORD; Reserved: Pointer;
  Encoded: PByte; EncodedCount: DWORD; Hash: PByte; var HashCount: DWORD): LongBool; stdcall;
  external 'crypt32.dll' name 'CryptHashCertificate2';
function CloseStore(Store: Pointer; Flags: DWORD): LongBool; stdcall;
  external 'crypt32.dll' name 'CertCloseStore';
function GetPrivateKey(Cert: PCert; Flags: DWORD; Params: Pointer; out Key: PtrUInt;
  out Spec: DWORD; out ReleaseKey: LongBool): LongBool; stdcall;
  external 'crypt32.dll' name 'CryptAcquireCertificatePrivateKey';
function FreeCKey(Key: PtrUInt): LongInt; stdcall; external 'ncrypt.dll' name 'NCryptFreeObject';
function FreeLegacyKey(Key: PtrUInt; Flags: DWORD): LongBool;
  stdcall; external 'advapi32.dll' name 'CryptReleaseContext';

function GetCertLabel(Cert: PCert; Issuer: Boolean): string;
var
  W: UnicodeString;
  N: DWORD;
begin
  Result := '';
  N := CertLabel(Cert, 4, Ord(Issuer), nil, nil, 0);
  if (N < 2) or (N > 16384) then Exit;
  SetLength(W, N);
  if CertLabel(Cert, 4, Ord(Issuer), nil, PWideChar(W), N) <> N then Exit;
  SetLength(W, N - 1);
  Result := UTF8Encode(W);
end;

function HexValue(Value: Byte): Integer;
begin
  case Value of
    48..57: Result := Value - 48;
    65..70: Result := Value - 65 + 10;
    97..102: Result := Value - 97 + 10;
    else Result := -1;
  end;
end;

function DerLength(const Data: TBytes): DWORD;
var
  I, LengthBytes, Header: Integer;
  N: Int64;
begin
  Result := 0;
  if (Length(Data) < 4) or (Data[0] <> $30) then Exit;
  N := Data[1];
  Header := 2;
  if (N and $80) <> 0 then
  begin
    LengthBytes := N and $7F;
    if (LengthBytes < 1) or (LengthBytes > 4) or (Length(Data) < 2 + LengthBytes) then Exit;
    N := 0;
    for I := 0 to LengthBytes - 1 do N := N * 256 + Data[2 + I];
    Inc(Header, LengthBytes);
  end;
  if (N < 1) or (N + Header > Length(Data)) then Exit;
  for I := N + Header to High(Data) do
    if Data[I] <> 0 then Exit;
  Result := N + Header;
end;

function ValidRange(const Bytes, Signature: TBytes; const ByteRange: TIntArray;
  out Complete: Boolean): Boolean;
var
  First, Second, I, N, HighNibble, Value: Integer;
begin
  Result := False;
  Complete := False;
  if (Length(ByteRange) <> 4) or (ByteRange[0] <> 0) or (Length(Signature) = 0) then Exit;
  First := ByteRange[1];
  Second := ByteRange[2];
  if (First < 1) or (Second <= First + 2) or (Second > Length(Bytes)) or
    (ByteRange[3] < 1) or (Int64(Second) + ByteRange[3] > Length(Bytes)) or
    (Second - First > 2 * 1024 * 1024 + 32) then Exit;
  if (Bytes[First] <> Ord('<')) or (Bytes[Second - 1] <> Ord('>')) then Exit;
  N := 0;
  HighNibble := -1;
  for I := First + 1 to Second - 2 do
  begin
    if Bytes[I] in [0, 9, 10, 12, 13, 32] then Continue;
    Value := HexValue(Bytes[I]);
    if Value < 0 then Exit;
    if HighNibble < 0 then HighNibble := Value
    else
    begin
      if (N >= Length(Signature)) or (Signature[N] <> ((HighNibble shl 4) or Value)) then Exit;
      HighNibble := -1;
      Inc(N);
    end;
  end;
  Result := (HighNibble < 0) and (N = Length(Signature));
  Complete := Result and (Int64(Second) + ByteRange[3] = Length(Bytes));
end;

function VerifySignatures(Doc: TPdfDocument): TJSONArray;
var
  Range: TIntArray;
  Bytes: TBytes;
  Sig: TSignature;
  Row: TJSONObject;
  Cert: PCert;
  Chain: PChain;
  Verify: TVerifyParams;
  Params: TChainParams;
  Parts: array[0..1] of PByte;
  Sizes: array[0..1] of DWORD;
  DerSize: DWORD;
  I: Integer;
  Complete, Trusted: Boolean;
begin
  Result := TJSONArray.Create;
  Bytes := Doc.Bytes;
  Verify := Default(TVerifyParams);
  Verify.Size := SizeOf(Verify);
  Verify.Encoding := EncodingFlags;
  I := 0;
  try
    for Sig in Doc.Signatures do
    begin
      Inc(I);
      Row := TJSONObject.Create(['index', I, 'subfilter', Sig.SubFilter, 'reason', Sig.Reason,
        'pdf_signing_time', Sig.Time, 'certification_permission', Sig.Certification]);
      Result.Add(Row);
      Range := Sig.ByteRange;
      if not ValidRange(Bytes, Sig.Contents, Range, Complete) then
      begin
        Row.Add('status', 'invalid_byte_range');
        Continue;
      end;
      Row.Add('covers_current_revision', Complete);
      if (Sig.SubFilter <> 'adbe.pkcs7.detached') and (Sig.SubFilter <> 'ETSI.CAdES.detached') then
      begin
        Row.Add('status', 'unsupported_signature_format');
        Continue;
      end;
      DerSize := DerLength(Sig.Contents);
      if DerSize = 0 then
      begin
        Row.Add('status', 'invalid_signature_encoding');
        Continue;
      end;
      Parts[0] := Pointer(Bytes);
      Parts[1] := @Bytes[Range[2]];
      Sizes[0] := Range[1];
      Sizes[1] := Range[3];
      Cert := nil;
      if not VerifyDetached(Verify, 0, Pointer(Sig.Contents), DerSize, 2, @Parts[0], @Sizes[0], Cert) then
      begin
        Row.Add('status', 'invalid_signature');
        Row.Add('windows_error', Int64(GetLastError));
        if Cert <> nil then FreeCert(Cert);
        Continue;
      end;
      try
        Row.Add('status', 'valid_signature');
        Row.Add('signer', GetCertLabel(Cert, False));
        Row.Add('issuer', GetCertLabel(Cert, True));
        Params := Default(TChainParams);
        Params.Size := SizeOf(Params);
        Chain := nil;
        Trusted := False;
        // A local chain evaluation must never fetch issuer certificates or revocation lists.
        if ChainFor(nil, Cert, nil, Cert^.Store, Params, $00000004, nil, Chain) then
        begin
          Trusted := Chain^.ErrorStatus = 0;
          Row.Add('chain_errors', Int64(Chain^.ErrorStatus));
          FreeChain(Chain);
        end;
        Row.Add('trusted_by_windows', Trusted);
      finally
        FreeCert(Cert);
      end;
    end;
  except
    Result.Free;
    raise;
  end;
end;

function CanSign(Cert: PCert; Flags: DWORD; out Failure: DWORD): Boolean;
var
  Key: PtrUInt;
  Spec: DWORD;
  ReleaseKey: LongBool;
begin
  Result := GetPrivateKey(Cert, Flags, nil, Key, Spec, ReleaseKey);
  if Result then
  begin
    Failure := 0;
    if ReleaseKey then
    begin
      if Spec = $FFFFFFFF then FreeCKey(Key) else FreeLegacyKey(Key, 0);
    end;
  end
  else Failure := GetLastError;
end;

function ReadSigningCert(Store: Pointer): PCert;
var
  Failure: DWORD;
begin
  Result := nil;
  Failure := 0;
  repeat
    Result := ReadCertificate(Store, Result);
    if Result = nil then raise EPdf.CreateFmt('PKCS #12 contains no usable signing key (%x)', [Failure]);
    if CanSign(Result, $00010041, Failure) then Exit;
  until False;
end;

function OpenPersonalStore: Pointer;
begin
  Result := OpenCertStore(Pointer(10), 0, 0, $00010000 or $00004000 or $00008000, PWideChar(UnicodeString('MY')));
  if Result = nil then raise EPdf.Create('Windows could not open the current user’s Personal certificate store');
end;

function Fingerprint(Cert: PCert): string;
var
  Hash: array[0..31] of Byte;
  Size: DWORD;
  I: Integer;
begin
  Size := SizeOf(Hash);
  if not HashCertificate('SHA256', 0, nil, Cert^.Encoded, Cert^.Count, @Hash[0], Size) or
    (Size <> SizeOf(Hash)) then raise EPdf.Create('Windows could not read a certificate fingerprint');
  Result := '';
  for I := 0 to High(Hash) do Result := Result + IntToHex(Hash[I], 2);
end;

function WindowsSigningIds: TJSONObject;
var
  Store: Pointer;
  Cert: PCert;
  Usable, Unusable: TJSONArray;
  Entry: TJSONObject;
  Hash: string;
  Failure: DWORD;
begin
  Store := OpenPersonalStore;
  Cert := nil;
  Result := TJSONObject.Create;
  try
    try
      Usable := TJSONArray.Create;
      Result.Add('identities', Usable);
      Unusable := TJSONArray.Create;
      Result.Add('unusable', Unusable);
      repeat
        Cert := ReadCertificate(Store, Cert);
        if Cert = nil then Break;
        if Usable.Count + Unusable.Count >= 2048 then raise EPdf.Create('The Personal store exceeds the certificate listing limit');
        Hash := Fingerprint(Cert);
        Entry := TJSONObject.Create(['name', GetCertLabel(Cert, False), 'issuer', GetCertLabel(Cert, True),
          'fingerprint', Hash, 'id', 'windows:' + Hash]);
        if CanSign(Cert, $00020044, Failure) then Usable.Add(Entry)
        else
        begin
          Unusable.Add(Entry);
          Entry.Add('reason', Format('Signing key unavailable (%x)', [Failure]));
        end;
      until False;
    finally
      if Cert <> nil then FreeCert(Cert);
      CloseStore(Store, 0);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function PdfDate: string;
var
  UTC: TSystemTime;
begin
  GetSystemTime(UTC);
  Result := Format('D:%.4d%.2d%.2d%.2d%.2d%.2dZ', [UTC.wYear, UTC.wMonth, UTC.wDay,
    UTC.wHour, UTC.wMinute, UTC.wSecond]);
end;

function CopyArray(Q: TQPdf; Source: TQObj): TQObj;
var
  I: Integer;
begin
  Result := Q.NewArray;
  for I := 0 to Q.Count(Source) - 1 do Q.Add(Result, Q.Item(Source, I));
end;

function SignWithCertificate(Doc: TPdfDocument; Cert: PCert; const Options: TSignatureOptions): TBytes;
var
  Q: TQPdf;
  Root, Acro, PageObj, Fields, Annots, Widget, Sig, Range, Box, Field, Item, Parent, AP, Stream, Resources,
    Fonts, Font, Dict: TQObj;
  Placeholders: TQObjects;
  Zeros, Suffix, RangeData, Commands: RawByteString;
  BaseSize, SignatureStart, StartToken, GapEnd, I, A, B, C: Integer;
  SigBuffer: TBytes;
  Size: DWORD;
  Parts: array[0..1] of PByte;
  Sizes: array[0..1] of DWORD;
  Params: TSignParams;
  CheckDoc: TPdfDocument;
  Audit: TJSONArray;
  Existing: TSignature;
  Bounds: TPdfRect;
  W, H, TextSize: Double;
  Name: string;

  procedure AddChanged(Obj: TQObj);
  var
    Other: TQObj;
  begin
    if Q.ObjId(Obj) < 1 then Exit;
    for Other in Placeholders do if Q.SameObject(Obj, Other) then Exit;
    SetLength(Placeholders, Length(Placeholders) + 1);
    Placeholders[High(Placeholders)] := Obj;
  end;

  function Coordinates(const Values: array of Double): TQObj;
  var
    N: Double;
  begin
    Result := Q.NewArray;
    for N in Values do Q.Add(Result, Q.NewNumber(N));
  end;

  procedure FindField;
  var
    Index, P, FirstPage, LastPage: Integer;
  begin
    Widget := 0;
    if Options.Page = 0 then
    begin
      FirstPage := 1;
      LastPage := Doc.PageCount;
    end
    else
    begin
      FirstPage := Options.Page;
      LastPage := Options.Page;
    end;
    for P := FirstPage to LastPage do
    begin
      Item := Q.Page(P);
      Annots := Q.Key(Item, '/Annots');
      if Q.Count(Annots) > 10000 then raise EPdf.Create('The page exceeds the annotation limit');
      for Index := 0 to Q.Count(Annots) - 1 do
      begin
        Parent := Q.Item(Annots, Index);
        if (Q.NameValue(Q.Key(Parent, '/Subtype')) <> '/Widget') or
          (Q.NameValue(Q.InheritedKey(Parent, '/FT')) <> '/Sig') or
          (FullFieldName(Q, Parent) <> Options.Field) then Continue;
        if Widget <> 0 then raise EPdf.Create('Choose the page containing the signature widget');
        Widget := Parent;
        PageObj := Item;
      end;
    end;
    if Widget = 0 then raise EPdf.Create('That signature field was not found');
    Field := Widget;
    Parent := Q.Key(Widget, '/Parent');
    if Q.IsDict(Parent) and (Q.NameValue(Q.Key(Widget, '/FT')) <> '/Sig') then Field := Parent;
    if (Q.ObjId(Field) < 1) or (Q.ObjId(Widget) < 1) then raise EPdf.Create('The signature field requires an indirect PDF object');
    if not Q.IsNull(Q.InheritedKey(Widget, '/V')) then raise EPdf.Create('The signature field already contains a signature');
    if (Q.IntegerValue(Q.InheritedKey(Widget, '/Ff')) and 1) <> 0 then
      raise EPdfPermission.Create('The signature field is read-only');
    if Q.Count(Q.Key(Field, '/Kids')) > 1 then raise EPdf.Create('This signature field has multiple widgets');
    Box := Q.Key(Widget, '/Rect');
    if Q.Count(Box) = 4 then
    begin
      Bounds.Left := Q.NumberValue(Q.Item(Box, 0));
      Bounds.Bottom := Q.NumberValue(Q.Item(Box, 1));
      Bounds.Right := Q.NumberValue(Q.Item(Box, 2));
      Bounds.Top := Q.NumberValue(Q.Item(Box, 3));
    end;
  end;

  procedure ReplaceSentinel(const Token: string; Number: Integer);
  var
    Start: Integer;
    Formatted: string;
  begin
    Start := PosEx(Token, RangeData, SignatureStart);
    if Start < 1 then raise EPdf.Create('Could not locate the PDF signature range');
    Formatted := Format('%.11d', [Number]);
    Move(Formatted[1], Result[BaseSize + Start - 1], Length(Formatted));
  end;

begin
  Doc.Require(pcModify);
  Doc.Require(pcForm);
  if Doc.Access.Encrypted then raise EPdf.Create('Certificate signing requires an unencrypted PDF in this build');
  if Length(Options.Reason) > 16384 then raise EPdf.Create('Signature reason is too long');
  if Options.HasRectangle and (Options.Field <> '') then raise EPdf.Create('Choose a signature field or a new rectangle');
  for Existing in Doc.Signatures do
    if Existing.Certification > 0 then raise EPdf.Create('The signed PDF already contains a certification policy');
  Bounds := Default(TPdfRect);
  Placeholders := nil;
  Q := Doc.OpenObjects;
  try
    Root := Q.Root;
    Acro := Q.Key(Root, '/AcroForm');
    if not Q.IsDict(Acro) then
    begin
      Acro := Q.Indirect(Q.NewDict);
      Q.Put(Root, '/AcroForm', Acro);
    end;
    if Q.Has(Acro, '/XFA') then raise EPdf.Create('An XFA signature field requires a dynamic-form engine');
    Fields := CopyArray(Q, Q.Key(Acro, '/Fields'));
    Q.Put(Acro, '/Fields', Fields);
    Q.Put(Acro, '/SigFlags', Q.NewInt(3));
    if Options.Field <> '' then FindField
    else
    begin
      PageObj := Q.Page(Max(1, Options.Page));
      Annots := CopyArray(Q, Q.Key(PageObj, '/Annots'));
      Q.Put(PageObj, '/Annots', Annots);
      Widget := Q.Indirect(Q.NewDict);
      Field := Widget;
      Q.Put(Field, '/FT', Q.NewName('/Sig'));
      Q.Put(Field, '/T', Q.NewText('Signature ' + Copy(NewId, 1, 8)));
      Q.Put(Widget, '/Type', Q.NewName('/Annot'));
      Q.Put(Widget, '/Subtype', Q.NewName('/Widget'));
      Q.Put(Widget, '/F', Q.NewInt(132));
      Q.Put(Widget, '/P', PageObj);
      if Options.HasRectangle then Bounds := Options.Rectangle;
      if Options.HasRectangle and not HasArea(Bounds) then raise EPdf.Create('The signature rectangle is empty');
      Q.Put(Widget, '/Rect', Coordinates([Bounds.Left, Bounds.Bottom, Bounds.Right, Bounds.Top]));
      Q.Add(Fields, Widget);
      Q.Add(Annots, Widget);
    end;
    Sig := Q.Indirect(Q.NewDict);
    Q.Put(Sig, '/Type', Q.NewName('/Sig'));
    Q.Put(Sig, '/Filter', Q.NewName('/Adobe.PPKLite'));
    Q.Put(Sig, '/SubFilter', Q.NewName('/adbe.pkcs7.detached'));
    Q.Put(Sig, '/M', Q.NewText(PdfDate));
    Name := GetCertLabel(Cert, False);
    Q.Put(Sig, '/Name', Q.NewText(Name));
    if Options.Reason <> '' then Q.Put(Sig, '/Reason', Q.NewText(Options.Reason));
    Range := Q.NewArray;
    Q.Add(Range, Q.NewInt(0));
    Q.Add(Range, Q.NewInt(StrToInt64(Sentinel1)));
    Q.Add(Range, Q.NewInt(StrToInt64(Sentinel2)));
    Q.Add(Range, Q.NewInt(StrToInt64(Sentinel3)));
    Q.Put(Sig, '/ByteRange', Range);
    Zeros := StringOfChar(#0, SignatureReserve);
    Q.Put(Sig, '/Contents', qpdf_oh_new_binary_string(Q.Handle, PAnsiChar(Zeros), Length(Zeros)));
    Q.Put(Field, '/V', Sig);
    Placeholders := TQObjects.Create(Root, PageObj, Widget, Sig);
    AddChanged(Field);
    AddChanged(Acro);
    if HasArea(Bounds) then
    begin
      W := Bounds.Right - Bounds.Left;
      H := Bounds.Top - Bounds.Bottom;
      if (W < 12) or (H < 8) or (W > 14400) or (H > 14400) then
        raise EPdf.Create('The signature appearance does not fit this field');
      TextSize := Math.Min(12.0, Math.Min(H * 0.28, (W - 8) / Math.Max(8, Length(Name)) * 1.72));
      Commands := 'q 0 0 ' + PdfNumber(W) + ' ' + PdfNumber(H) + ' re W n ' +
        '0.92 0.95 1 rg 0.16 0.27 0.45 RG 1 w 0.5 0.5 ' + PdfNumber(W - 1) + ' ' + PdfNumber(H - 1) +
        ' re B 0.12 0.18 0.29 rg BT /PCSign ' + PdfNumber(TextSize) + ' Tf 4 ' +
        PdfNumber(H * 0.62) + ' Td <' + WinAnsiHex(Name) + '> Tj 0 ' + PdfNumber(-TextSize * 1.35) +
        ' Td <' + WinAnsiHex(PdfDate) + '> Tj ET Q';
      Stream := Q.NewStream(Commands);
      Dict := qpdf_oh_get_dict(Q.Handle, Stream);
      Q.Put(Dict, '/Type', Q.NewName('/XObject'));
      Q.Put(Dict, '/Subtype', Q.NewName('/Form'));
      Q.Put(Dict, '/BBox', Coordinates([0, 0, W, H]));
      Font := Q.NewDict;
      Q.Put(Font, '/Type', Q.NewName('/Font'));
      Q.Put(Font, '/Subtype', Q.NewName('/Type1'));
      Q.Put(Font, '/BaseFont', Q.NewName('/Helvetica'));
      Q.Put(Font, '/Encoding', Q.NewName('/WinAnsiEncoding'));
      Fonts := Q.NewDict;
      Q.Put(Fonts, '/PCSign', Font);
      Resources := Q.NewDict;
      Q.Put(Resources, '/Font', Fonts);
      Q.Put(Dict, '/Resources', Resources);
      AP := Q.NewDict;
      Q.Put(AP, '/N', Stream);
      Q.Put(Widget, '/AP', AP);
      AddChanged(Stream);
    end;
    if not Q.TryAppend(Placeholders, Result) then
      raise EPdf.Create('The PDF needs a verified full save before an incremental signature can be added');
    BaseSize := Length(Doc.Bytes);
    SetString(Suffix, PAnsiChar(@Result[BaseSize]), Length(Result) - BaseSize);
    RangeData := Suffix;
    SignatureStart := Pos(#10 + IntToStr(Q.ObjId(Sig)) + ' ' + IntToStr(Q.ObjGen(Sig)) + ' obj'#10, Suffix);
    if SignatureStart = 0 then raise EPdf.Create('Could not locate the new signature object');
    I := PosEx('/ByteRange', Suffix, SignatureStart);
    if I = 0 then raise EPdf.Create('Could not locate the signature byte range');
    Inc(I, Length('/ByteRange'));
    while (I <= Length(Suffix)) and (Suffix[I] in [#0, #9, #10, #12, #13, ' ']) do Inc(I);
    if (I > Length(Suffix)) or (Suffix[I] <> '[') then
      raise EPdf.Create('Invalid PDF signature byte range');
    StartToken := PosEx('/Contents', Suffix, I);
    if StartToken = 0 then raise EPdf.Create('Could not locate the signature placeholder');
    Inc(StartToken, Length('/Contents'));
    while (StartToken <= Length(Suffix)) and (Suffix[StartToken] in [#0, #9, #10, #12, #13, ' ']) do Inc(StartToken);
    A := BaseSize + StartToken - 1;
    GapEnd := A + SignatureReserve * 2 + 2;
    if (GapEnd > Length(Result)) or (Result[A] <> Ord('<')) or (Result[GapEnd - 1] <> Ord('>')) then
      raise EPdf.Create('Invalid PDF signature placeholder');
    for I := A + 1 to GapEnd - 2 do
      if Result[I] <> Ord('0') then raise EPdf.Create('Invalid PDF signature placeholder value');
    ReplaceSentinel(Sentinel1, A);
    ReplaceSentinel(Sentinel2, GapEnd);
    ReplaceSentinel(Sentinel3, Length(Result) - GapEnd);
    Params := Default(TSignParams);
    Params.Size := SizeOf(Params);
    Params.Encoding := EncodingFlags;
    Params.Certificate := Cert;
    Params.Digest.Oid := Sha256Oid;
    Params.CertCount := 1;
    Params.Certificates := @Cert;
    Parts[0] := Pointer(Result);
    Parts[1] := @Result[GapEnd];
    Sizes[0] := A;
    Sizes[1] := Length(Result) - GapEnd;
    Size := 0;
    if not MakeSignature(Params, LongBool(1), 2, @Parts[0], @Sizes[0], nil, Size) then
      raise EPdf.CreateFmt('Windows could not initialize the signature (%x)', [GetLastError]);
    if (Size = 0) or (Size > SignatureReserve) then raise EPdf.Create('Certificate signature exceeds the reserved size');
    SetLength(SigBuffer, Size);
    if not MakeSignature(Params, LongBool(1), 2, @Parts[0], @Sizes[0], Pointer(SigBuffer), Size) then
      raise EPdf.CreateFmt('Windows could not sign the PDF (%x)', [GetLastError]);
    B := A + 1;
    for I := 0 to Integer(Size) - 1 do
    begin
      C := SigBuffer[I];
      Result[B] := Ord('0123456789ABCDEF'[(C shr 4) + 1]);
      Result[B + 1] := Ord('0123456789ABCDEF'[(C and 15) + 1]);
      Inc(B, 2);
    end;
    VerifyPdf(Result, '');
    CheckDoc := TPdfDocument.Create(Result, '');
    try
      Audit := VerifySignatures(CheckDoc);
      try
        if (Audit.Count < 1) or (Audit.Objects[Audit.Count - 1].Get('status', '') <> 'valid_signature') or
          not Audit.Objects[Audit.Count - 1].Get('covers_current_revision', False) then
          raise EPdf.Create('The newly generated signature did not verify');
      finally
        Audit.Free;
      end;
    finally
      CheckDoc.Free;
    end;
  finally
    Q.Free;
  end;
end;

function SignWithPfx(Doc: TPdfDocument; const Pfx: TBytes; const Password: string;
  const Options: TSignatureOptions): TBytes;
var
  Store: Pointer;
  Blob: TBlob;
  Cert: PCert;
  WidePassword: UnicodeString;
begin
  if (Length(Pfx) = 0) or (Length(Pfx) > 16 * 1024 * 1024) or (Pos(#0, Password) <> 0) then
    raise EPdf.Create('Provide a PKCS #12 certificate file and password');
  WidePassword := UTF8Decode(Password);
  Blob.Size := Length(Pfx);
  Blob.Data := Pointer(Pfx);
  Store := ReadPfx(Blob, PWideChar(WidePassword), $00008200); // Keep imported keys ephemeral.
  if Store = nil then raise EPdf.Create('Windows could not open the PKCS #12 certificate');
  Cert := nil;
  try
    Cert := ReadSigningCert(Store);
    Result := SignWithCertificate(Doc, Cert, Options);
  finally
    if Cert <> nil then FreeCert(Cert);
    CloseStore(Store, 0);
  end;
end;

function SignWithPfx(Doc: TPdfDocument; const Pfx: TBytes; const Password, Reason: string;
  Page: Integer): TBytes;
var
  Options: TSignatureOptions;
begin
  Options := Default(TSignatureOptions);
  Options.Page := Page;
  Options.Reason := Reason;
  Result := SignWithPfx(Doc, Pfx, Password, Options);
end;

function SignWithWindowsId(Doc: TPdfDocument; const Id: string; const Options: TSignatureOptions): TBytes;
var
  Store: Pointer;
  Cert, Selected: PCert;
  Subject: string;
  Failure: DWORD;
  Count: Integer;
begin
  Subject := Trim(Copy(Id, Length('windows:') + 1, MaxInt));
  if (Subject = '') or (Length(Subject) > 4096) then raise EPdf.Create('Select a Windows digital ID by name or fingerprint');
  Store := OpenPersonalStore;
  Cert := nil;
  Selected := nil;
  Count := 0;
  try
    repeat
      Cert := ReadCertificate(Store, Cert);
      if Cert = nil then Break;
      Inc(Count);
      if Count > 2048 then raise EPdf.Create('The Personal store exceeds the certificate listing limit');
      if not SameText(Subject, Fingerprint(Cert)) and not SameText(Subject, GetCertLabel(Cert, False)) then Continue;
      if Selected <> nil then raise EPdf.Create('Multiple certificates match this name. Use the fingerprint.');
      Selected := DuplicateCert(Cert);
      if Selected = nil then RaiseLastOSError;
    until False;
    if Selected = nil then raise EPdf.Create('No matching digital ID in the Personal certificate store');
    if not CanSign(Selected, $00020004, Failure) then raise EPdf.CreateFmt('Windows could not use this signing key (%x)', [Failure]);
    Result := SignWithCertificate(Doc, Selected, Options);
  finally
    if Selected <> nil then FreeCert(Selected);
    if Cert <> nil then FreeCert(Cert);
    CloseStore(Store, 0);
  end;
end;

end.
