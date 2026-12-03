unit pcpassword;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses pcqpdf, pcqpdfapi, SysUtils;

type
  TCipher = (ccIdentity, ccRC4, ccAes128, ccAes256);
  TPdfCrypt = class
  private
    FKey: RawByteString;
    FStringCipher, FStreamCipher, FFileCipher: TCipher;
    FEncryptMetadata: Boolean;
    function Apply(const Bytes: RawByteString; Cipher: TCipher; Number, Generation: Integer): RawByteString;
  public
    constructor Create(Q: TQPdf; const Password: UTF8String);
    function CipherString(const Bytes: RawByteString; Number, Generation: Integer): RawByteString;
    function CipherStream(Q: TQPdf; Dict: TQObj; const Bytes: RawByteString;
      Number, Generation: Integer): RawByteString;
  end;

function OwnerPasswordMatches(Q: TQPdf; const Password: UTF8String): Boolean;
function LegacyPassword(const Value: UTF8String): UTF8String;

implementation

uses Windows, StrUtils, Math, pcbase;

const
  PasswordPadding: array[0..31] of Byte = ($28,$BF,$4E,$5E,$4E,$75,$8A,$41,$64,$00,$4E,$56,$FF,$FA,$01,$08,
    $2E,$2E,$00,$B6,$D0,$68,$3E,$80,$2F,$0C,$A9,$FE,$64,$53,$69,$7A);

function OpenAlgorithm(out Handle: THandle; Name, Provider: PWideChar; Flags: DWORD): LongInt;
  stdcall; external 'bcrypt.dll' name 'BCryptOpenAlgorithmProvider';
function CloseAlgorithm(Handle: THandle; Flags: DWORD): LongInt;
  stdcall; external 'bcrypt.dll' name 'BCryptCloseAlgorithmProvider';
function HashBytes(Algorithm: THandle; Secret: PByte; SecretLength: ULONG;
  Data: PByte; DataLength: ULONG; Digest: PByte; DigestLength: ULONG): LongInt;
  stdcall; external 'bcrypt.dll' name 'BCryptHash';
function SetProperty(Handle: THandle; Name: PWideChar; Value: PByte; Size, Flags: ULONG): LongInt;
  stdcall; external 'bcrypt.dll' name 'BCryptSetProperty';
function SymmetricKey(Algorithm: THandle; out Key: THandle; KeyObject: Pointer;
  KeyObjectSize: ULONG; Secret: PByte; SecretSize, Flags: ULONG): LongInt;
  stdcall; external 'bcrypt.dll' name 'BCryptGenerateSymmetricKey';
function DestroyKey(Key: THandle): LongInt; stdcall; external 'bcrypt.dll' name 'BCryptDestroyKey';
function EncryptBytes(Key: THandle; Source: PByte; SourceSize: ULONG; Parameter: Pointer;
  IV: PByte; IVSize: ULONG; Target: PByte; TargetSize: ULONG; out Written: ULONG;
  Flags: ULONG): LongInt; stdcall; external 'bcrypt.dll' name 'BCryptEncrypt';
function DecryptBytes(Key: THandle; Source: PByte; SourceSize: ULONG; Parameter: Pointer;
  IV: PByte; IVSize: ULONG; Target: PByte; TargetSize: ULONG; out Written: ULONG;
  Flags: ULONG): LongInt; stdcall; external 'bcrypt.dll' name 'BCryptDecrypt';
function RandomBytes(Algorithm: THandle; Buffer: PByte; Size, Flags: ULONG): LongInt;
  stdcall; external 'bcrypt.dll' name 'BCryptGenRandom';

function Digest(const Algorithm: UnicodeString; Bytes: Integer; const Data: RawByteString): RawByteString;
var
  Handle: THandle;
begin
  if OpenAlgorithm(Handle, PWideChar(Algorithm), nil, 0) <> 0 then
    raise EPdf.Create('Windows could not initialize the PDF password digest');
  try
    SetLength(Result, Bytes);
    if HashBytes(Handle, nil, 0, PByte(Pointer(Data)), Length(Data), @Result[1], Length(Result)) <> 0 then
      raise EPdf.Create('Windows could not calculate the PDF password digest');
  finally
    CloseAlgorithm(Handle, 0);
  end;
end;

function EncryptCbc(Algorithm: THandle; const Data, KeyIv: RawByteString): RawByteString;
var
  Key: THandle;
  IV: array[0..15] of Byte;
  Bytes: ULONG;
begin
  Move(KeyIv[17], IV[0], SizeOf(IV));
  if SymmetricKey(Algorithm, Key, nil, 0, @KeyIv[1], 16, 0) <> 0 then
    raise EPdf.Create('Windows could not initialize PDF password verification');
  try
    SetLength(Result, Length(Data));
    if EncryptBytes(Key, PByte(Pointer(Data)), Length(Data), nil, @IV[0], SizeOf(IV),
      @Result[1], Length(Result), Bytes, 0) <> 0 then
      raise EPdf.Create('Windows could not verify the encrypted PDF password');
    if Bytes <> ULONG(Length(Data)) then raise EPdf.Create('Invalid PDF password verification output');
  finally
    DestroyKey(Key);
  end;
end;

function RawString(Q: TQPdf; Obj: TQObj): RawByteString;
var
  Bytes: SizeUInt;
  Data: PAnsiChar;
begin
  Result := '';
  if not Q.IsString(Obj) then Exit;
  Data := qpdf_oh_get_binary_string_value(Q.Handle, Obj, @Bytes);
  if (Data = nil) or (Bytes > 65536) then Exit;
  SetString(Result, Data, Bytes);
end;

function Matches(const A, B: RawByteString; Count: Integer): Boolean;
var
  I, Differences: Integer;
begin
  if (Length(A) < Count) or (Length(B) < Count) then Exit(False);
  Differences := 0;
  for I := 1 to Count do Differences := Differences or (Ord(A[I]) xor Ord(B[I]));
  Result := Differences = 0;
end;

function StartCbc: THandle;
var
  Rule: UnicodeString;
begin
  if OpenAlgorithm(Result, 'AES', nil, 0) <> 0 then
    raise EPdf.Create('Windows could not initialize AES');
  Rule := 'ChainingModeCBC';
  if SetProperty(Result, 'ChainingMode', PByte(PWideChar(Rule)), (Length(Rule) + 1) * 2, 0) <> 0 then
  begin
    CloseAlgorithm(Result, 0);
    raise EPdf.Create('Windows could not initialize AES-CBC');
  end;
end;

function ModernHash(const P, Salt, Seed: RawByteString; Revision: Integer): RawByteString;
var
  Cycle, H, E: RawByteString;
  Aes: THandle;
  RoundNo, Sum, I: Integer;
begin
  H := Digest('SHA256', 32, P + Salt + Seed);
  if Revision = 5 then Exit(H);
  Aes := StartCbc;
  try
    RoundNo := 0;
    repeat
      Cycle := P + H + Seed;
      E := EncryptCbc(Aes, DupeString(Cycle, 64), H);
      Sum := 0;
      for I := 1 to 16 do Inc(Sum, Ord(E[I]));
      case Sum mod 3 of
        0: H := Digest('SHA256', 32, E);
        1: H := Digest('SHA384', 48, E);
        2: H := Digest('SHA512', 64, E);
      end;
      Inc(RoundNo);
    until (RoundNo >= 64) and (Ord(E[Length(E)]) <= RoundNo - 32);
  finally
    CloseAlgorithm(Aes, 0);
  end;
  Result := Copy(H, 1, 32);
end;

function ModernOwner(const Password, O, U: RawByteString; Revision: Integer): Boolean;
begin
  if (Length(O) < 48) or (Length(U) < 48) then Exit(False);
  Result := Matches(ModernHash(Copy(Password, 1, 127), Copy(O, 33, 8), Copy(U, 1, 48), Revision), O, 32);
end;

function RC4(const Data, Key: RawByteString; XorKey: Byte): RawByteString;
var
  State: array[0..255] of Byte;
  I, J, Step, Temp: Integer;
begin
  for I := 0 to 255 do State[I] := I;
  J := 0;
  for I := 0 to 255 do
  begin
    J := (J + State[I] + (Ord(Key[1 + I mod Length(Key)]) xor XorKey)) and 255;
    Temp := State[I];
    State[I] := State[J];
    State[J] := Temp;
  end;
  SetLength(Result, Length(Data));
  I := 0;
  J := 0;
  for Step := 1 to Length(Data) do
  begin
    I := (I + 1) and 255;
    J := (J + State[I]) and 255;
    Temp := State[I];
    State[I] := State[J];
    State[J] := Temp;
    Result[Step] := Char(Ord(Data[Step]) xor State[(State[I] + State[J]) and 255]);
  end;
end;

function Pad(const Password: RawByteString): RawByteString;
var
  Padding: RawByteString;
begin
  SetString(Padding, PAnsiChar(@PasswordPadding[0]), SizeOf(PasswordPadding));
  Result := Copy(Password + Padding, 1, 32);
end;

function LegacyKeyLength(Q: TQPdf; Encrypt: TQObj; Revision: Integer): Integer;
var
  V: TQObj;
begin
  Result := 5;
  if Revision <= 2 then Exit;
  V := Q.Key(Encrypt, '/Length');
  if not Q.IsNull(V) then Result := Q.IntegerValue(V) div 8;
  if (Result < 5) or (Result > 16) then raise EPdf.Create('Invalid legacy PDF key length');
end;

function OwnerAsUser(const Password, O: RawByteString; Revision, Bytes: Integer): RawByteString;
var
  Key: RawByteString;
  I: Integer;
begin
  Key := Digest('MD5', 16, Pad(Password));
  if Revision > 2 then for I := 1 to 50 do Key := Digest('MD5', 16, Key);
  SetLength(Key, Bytes);
  Result := O;
  if Revision = 2 then Result := RC4(Result, Key, 0)
  else for I := 19 downto 0 do Result := RC4(Result, Key, I);
end;

function LegacyFileKey(Q: TQPdf; Encrypt: TQObj; const PaddedUser, O, Id: RawByteString;
  Revision, Bytes: Integer): RawByteString;
var
  Material: RawByteString;
  P: LongWord;
  I: Integer;
  V: TQObj;
begin
  P := LongWord(Q.IntegerValue(Q.Key(Encrypt, '/P')));
  Material := PaddedUser + O + Char(P and 255) + Char((P shr 8) and 255) +
    Char((P shr 16) and 255) + Char((P shr 24) and 255) + Id;
  V := Q.Key(Encrypt, '/EncryptMetadata');
  if (Revision >= 4) and not Q.IsNull(V) and (qpdf_oh_unparse(Q.Handle, V) = 'false') then
    Material := Material + #$FF#$FF#$FF#$FF;
  Result := Digest('MD5', 16, Material);
  if Revision >= 3 then
    for I := 1 to 50 do Result := Digest('MD5', 16, Copy(Result, 1, Bytes));
  SetLength(Result, Bytes);
end;

function TestLegacyKey(const Key, U, Id: RawByteString; Revision: Integer): Boolean;
var
  Test, Padding: RawByteString;
  I: Integer;
begin
  Padding := Pad('');
  if Revision = 2 then Exit(Matches(U, RC4(Padding, Key, 0), 32));
  Test := Digest('MD5', 16, Padding + Id);
  for I := 0 to 19 do Test := RC4(Test, Key, I);
  Result := Matches(U, Test, 16);
end;

function LegacyOwner(Q: TQPdf; Encrypt: TQObj; const Password, O, U: RawByteString;
  Revision: Integer): Boolean;
var
  Id, Key, Candidate: RawByteString;
  Bytes: Integer;
begin
  if (Length(O) <> 32) or (Length(U) <> 32) then Exit(False);
  Bytes := LegacyKeyLength(Q, Encrypt, Revision);
  Candidate := OwnerAsUser(Password, O, Revision, Bytes);
  Id := RawString(Q, Q.Item(Q.Key(Q.Trailer, '/ID'), 0));
  Key := LegacyFileKey(Q, Encrypt, Candidate, O, Id, Revision, Bytes);
  Result := TestLegacyKey(Key, U, Id, Revision);
end;

function CryptAes(const Data, Secret: RawByteString; Encrypting: Boolean): RawByteString;
var
  Algorithm, Key: THandle;
  IV, SavedIV: array[0..15] of Byte;
  N: ULONG;
  Output: RawByteString;
begin
  Algorithm := StartCbc;
  try
    if SymmetricKey(Algorithm, Key, nil, 0, PByte(Pointer(Secret)), Length(Secret), 0) <> 0 then
      raise EPdf.Create('Windows could not initialize PDF object encryption');
    try
      if Encrypting then
      begin
        if RandomBytes(0, @IV[0], SizeOf(IV), 2) <> 0 then raise EPdf.Create('Could not generate an encryption IV');
        SavedIV := IV;
        SetLength(Output, Length(Data) + 16);
        if EncryptBytes(Key, PByte(Pointer(Data)), Length(Data), nil, @IV[0], SizeOf(IV),
          @Output[1], Length(Output), N, 1) <> 0 then
          raise EPdf.Create('Windows could not encrypt a PDF object');
        SetLength(Output, N);
        SetString(Result, PAnsiChar(@SavedIV[0]), SizeOf(SavedIV));
        Result := Result + Output;
      end
      else
      begin
        FillChar(IV, SizeOf(IV), 0);
        SetLength(Result, Length(Data));
        if DecryptBytes(Key, PByte(Pointer(Data)), Length(Data), nil, @IV[0], SizeOf(IV),
          PByte(Pointer(Result)), Length(Result), N, 0) <> 0 then
          raise EPdf.Create('Windows could not read the PDF file encryption key');
        SetLength(Result, N);
      end;
    finally
      DestroyKey(Key);
    end;
  finally
    CloseAlgorithm(Algorithm, 0);
  end;
end;

constructor TPdfCrypt.Create(Q: TQPdf; const Password: UTF8String);
var
  E, V: TQObj;
  O, U, P, Id, User, Candidate, Wrapped, Seed: RawByteString;
  Revision, Version, Len: Integer;

  function Cipher(const Key: string; Fallback: TCipher): TCipher;
  var
    Name, Method: string;
    Filter: TQObj;
  begin
    Name := Q.NameValue(Q.Key(E, Key));
    if Name = '' then Exit(Fallback);
    if Name = '/Identity' then Exit(ccIdentity);
    Filter := Q.Key(Q.Key(E, '/CF'), Name);
    Method := Q.NameValue(Q.Key(Filter, '/CFM'));
    case Method of
      '/None': Result := ccIdentity;
      '/V2': Result := ccRC4;
      '/AESV2': Result := ccAes128;
      '/AESV3': Result := ccAes256;
      else raise EPdf.Create('Unsupported PDF crypt filter for incremental output');
    end;
  end;

begin
  inherited Create;
  E := Q.Key(Q.Trailer, '/Encrypt');
  if Q.NameValue(Q.Key(E, '/Filter')) <> '/Standard' then
    raise EPdf.Create('Unsupported security handler for incremental output');
  Revision := Q.IntegerValue(Q.Key(E, '/R'));
  Version := Q.IntegerValue(Q.Key(E, '/V'));
  O := RawString(Q, Q.Key(E, '/O'));
  U := RawString(Q, Q.Key(E, '/U'));
  FStringCipher := ccRC4;
  FStreamCipher := ccRC4;
  FFileCipher := ccRC4;
  if Version >= 4 then
  begin
    FStringCipher := Cipher('/StrF', ccIdentity);
    FStreamCipher := Cipher('/StmF', ccIdentity);
    FFileCipher := Cipher('/EFF', FStreamCipher);
  end;
  V := Q.Key(E, '/EncryptMetadata');
  FEncryptMetadata := Q.IsNull(V) or (qpdf_oh_unparse(Q.Handle, V) <> 'false');
  case Revision of
    2..4:
      begin
        if (Length(O) <> 32) or (Length(U) <> 32) then raise EPdf.Create('Invalid legacy password entries');
        Len := LegacyKeyLength(Q, E, Revision);
        Id := RawString(Q, Q.Item(Q.Key(Q.Trailer, '/ID'), 0));
        Candidate := OwnerAsUser(Password, O, Revision, Len);
        FKey := LegacyFileKey(Q, E, Candidate, O, Id, Revision, Len);
        if not TestLegacyKey(FKey, U, Id, Revision) then
        begin
          User := Pad(Password);
          FKey := LegacyFileKey(Q, E, User, O, Id, Revision, Len);
          if not TestLegacyKey(FKey, U, Id, Revision) then
            raise EPdfPassword.Create('Could not confirm the legacy PDF encryption key');
        end;
      end;
    5, 6:
      begin
        if (Length(O) <> 48) or (Length(U) <> 48) then raise EPdf.Create('Invalid AES-256 password entries');
        P := Copy(Password, 1, 127);
        if ModernOwner(P, O, U, Revision) then
        begin
          Seed := U;
          Wrapped := RawString(Q, Q.Key(E, '/OE'));
          Candidate := ModernHash(P, Copy(O, 41, 8), Seed, Revision);
        end
        else
        begin
          Wrapped := RawString(Q, Q.Key(E, '/UE'));
          if not Matches(ModernHash(P, Copy(U, 33, 8), '', Revision), U, 32) then
            raise EPdfPassword.Create('Could not confirm the AES-256 PDF encryption key');
          Candidate := ModernHash(P, Copy(U, 41, 8), '', Revision);
        end;
        if Length(Wrapped) <> 32 then raise EPdf.Create('Invalid wrapped PDF encryption key');
        FKey := CryptAes(Wrapped, Candidate, False);
        if Length(FKey) <> 32 then raise EPdf.Create('Invalid PDF encryption key');
      end;
    else raise EPdf.Create('Unsupported PDF encryption revision for incremental output');
  end;
end;

function TPdfCrypt.Apply(const Bytes: RawByteString; Cipher: TCipher; Number, Generation: Integer): RawByteString;
var
  Key, Material: RawByteString;
begin
  if Cipher = ccIdentity then Exit(Bytes);
  Key := FKey;
  if Cipher <> ccAes256 then
  begin
    Material := Key + Char(Number and 255) + Char((Number shr 8) and 255) +
      Char((Number shr 16) and 255) + Char(Generation and 255) + Char((Generation shr 8) and 255);
    if Cipher = ccAes128 then Material := Material + 'sAlT';
    Key := Copy(Digest('MD5', 16, Material), 1, Min(Length(FKey) + 5, 16));
  end;
  if Cipher = ccRC4 then Result := RC4(Bytes, Key, 0)
  else Result := CryptAes(Bytes, Key, True);
end;

function TPdfCrypt.CipherString(const Bytes: RawByteString; Number, Generation: Integer): RawByteString;
begin
  Result := Apply(Bytes, FStringCipher, Number, Generation);
end;

function TPdfCrypt.CipherStream(Q: TQPdf; Dict: TQObj; const Bytes: RawByteString;
  Number, Generation: Integer): RawByteString;
var
  Filter: TQObj;
  Cipher: TCipher;
  StreamType: string;
  I: Integer;
begin
  Filter := Q.Key(Dict, '/Filter');
  if Q.NameValue(Filter) = '/Crypt' then raise EPdf.Create('Explicit stream crypt filters require a full rewrite');
  for I := 0 to Q.Count(Filter) - 1 do
    if Q.NameValue(Q.Item(Filter, I)) = '/Crypt' then raise EPdf.Create('Explicit stream crypt filters require a full rewrite');
  StreamType := Q.NameValue(Q.Key(Dict, '/Type'));
  if (StreamType = '/Metadata') and not FEncryptMetadata then Exit(Bytes);
  Cipher := FStreamCipher;
  if StreamType = '/EmbeddedFile' then Cipher := FFileCipher;
  Result := Apply(Bytes, Cipher, Number, Generation);
end;

function OwnerPasswordMatches(Q: TQPdf; const Password: UTF8String): Boolean;
var
  E: TQObj;
  Revision: Integer;
  O, U: RawByteString;
begin
  Result := False;
  E := Q.Key(Q.Trailer, '/Encrypt');
  if Q.NameValue(Q.Key(E, '/Filter')) <> '/Standard' then Exit;
  Revision := Q.IntegerValue(Q.Key(E, '/R'));
  O := RawString(Q, Q.Key(E, '/O'));
  U := RawString(Q, Q.Key(E, '/U'));
  case Revision of
    2..4: Result := LegacyOwner(Q, E, Password, O, U, Revision);
    5, 6: Result := ModernOwner(Password, O, U, Revision);
  end;
end;

function LegacyPassword(const Value: UTF8String): UTF8String;
var
  Wide: UnicodeString;
  N: Integer;
  Lost: BOOL;
begin
  Result := Value;
  if Value = '' then Exit;
  Wide := UTF8Decode(Value);
  SetLength(Result, Length(Wide));
  Lost := False;
  N := WideCharToMultiByte(1252, $400, PWideChar(Wide), Length(Wide), PAnsiChar(Result),
    Length(Result), nil, @Lost);
  if (N < 1) or Lost then Result := Value
  else SetLength(Result, N);
end;

end.
