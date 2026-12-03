unit pczip;

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils;

type
  TZipPart = record
    Name: RawByteString;
    Offset, Size, CRC: LongWord;
  end;

  // Stored ZIP entries for generated Open Packaging Convention documents.
  TDocumentPackage = class
  private
    FBody: TMemoryStream;
    FParts: array of TZipPart;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add(const Name, Content: RawByteString);
    function Finish: TBytes;
  end;

implementation

uses pcbase;

type
  TLocalHeader = packed record
    Signature: LongWord;
    Version, Flags, Method, FileTime, FileDate: Word;
    CRC, PackedSize, RawSize: LongWord;
    NameSize, ExtraSize: Word;
  end;
  TDirectoryHeader = packed record
    Signature: LongWord;
    Creator, Version, Flags, Method, FileTime, FileDate: Word;
    CRC, PackedSize, RawSize: LongWord;
    NameSize, ExtraSize, CommentSize, Disk, InternalAttrs: Word;
    ExternalAttrs, Offset: LongWord;
  end;
  TDirectoryEnd = packed record
    Signature: LongWord;
    Disk, StartDisk, LocalCount, Count: Word;
    Size, Offset: LongWord;
    CommentSize: Word;
  end;

const
  ZipEpoch = $21;
  UTF8Flag = $0800;
  MaxPackage = 192 * 1024 * 1024;

var
  CRCTable: array[0..255] of LongWord;

function Crc32(const Data: RawByteString): LongWord;
var
  I: SizeInt;
begin
  Result := $FFFFFFFF;
  for I := 1 to Length(Data) do
    Result := CRCTable[(Result xor Ord(Data[I])) and $FF] xor (Result shr 8);
  Result := Result xor $FFFFFFFF;
end;

constructor TDocumentPackage.Create;
begin
  inherited Create;
  FBody := TMemoryStream.Create;
end;

destructor TDocumentPackage.Destroy;
begin
  FBody.Free;
  inherited Destroy;
end;

procedure TDocumentPackage.Add(const Name, Content: RawByteString);
var
  H: TLocalHeader;
  Part: TZipPart;
  N: Integer;
begin
  if (Length(Name) < 1) or (Length(Name) > 2048) or (Length(FParts) >= 8192) or
    (FBody.Position + Length(Name) + Length(Content) + SizeOf(H) > MaxPackage) then
    raise EPdf.Create('The Office document exceeds the package limit');
  Part.Name := Name;
  Part.Offset := FBody.Position;
  Part.Size := Length(Content);
  Part.CRC := Crc32(Content);
  H := Default(TLocalHeader);
  H.Signature := $04034B50;
  H.Version := 20;
  H.FileDate := ZipEpoch;
  H.Flags := UTF8Flag;
  H.CRC := Part.CRC;
  H.PackedSize := Part.Size;
  H.RawSize := Part.Size;
  H.NameSize := Length(Name);
  FBody.WriteBuffer(H, SizeOf(H));
  FBody.WriteBuffer(Name[1], Length(Name));
  if Part.Size > 0 then FBody.WriteBuffer(Content[1], Part.Size);
  N := Length(FParts);
  SetLength(FParts, N + 1);
  FParts[N] := Part;
end;

function TDocumentPackage.Finish: TBytes;
var
  H: TDirectoryHeader;
  Last: TDirectoryEnd;
  Part: TZipPart;
begin
  Result := nil;
  Last := Default(TDirectoryEnd);
  Last.Signature := $06054B50;
  Last.Offset := FBody.Position;
  Last.Count := Length(FParts);
  Last.LocalCount := Last.Count;
  for Part in FParts do
  begin
    H := Default(TDirectoryHeader);
    H.Signature := $02014B50;
    H.Creator := 20;
    H.Version := 20;
    H.Flags := UTF8Flag;
    H.FileDate := ZipEpoch;
    H.CRC := Part.CRC;
    H.PackedSize := Part.Size;
    H.RawSize := Part.Size;
    H.NameSize := Length(Part.Name);
    H.Offset := Part.Offset;
    FBody.WriteBuffer(H, SizeOf(H));
    FBody.WriteBuffer(Part.Name[1], H.NameSize);
  end;
  Last.Size := FBody.Position - Last.Offset;
  FBody.WriteBuffer(Last, SizeOf(Last));
  SetLength(Result, FBody.Size);
  Move(FBody.Memory^, Result[0], Length(Result));
end;

procedure InitializeCRC;
var
  I, BitNo: Integer;
  C: LongWord;
begin
  for I := 0 to 255 do
  begin
    C := I;
    for BitNo := 1 to 8 do
      if (C and 1) <> 0 then C := (C shr 1) xor $EDB88320 else C := C shr 1;
    CRCTable[I] := C;
  end;
end;

initialization
  InitializeCRC;

end.
