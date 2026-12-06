unit pcsignaturephoto;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Types, pcbase, pcscanclean;

const
  SignatureInkSensitivity = 50;
  SignaturePhotoBytes = 4 * 1024 * 1024;

function PrepareSignaturePhoto(const Encoded: TBytes; out Frame: TRect;
  Cancel: TScanCleanCancelled = nil): TPixels;
function ScanSignaturePhoto(const Encoded: TBytes; Sensitivity: Integer;
  Cancel: TScanCleanCancelled = nil): TBytes;
function ScanSignatureFrame(const Photo: TPixels; const Frame: TRect; Sensitivity: Integer;
  Cancel: TScanCleanCancelled = nil): TBytes;
procedure RotateSignaturePhoto(var Photo: TPixels; var Frame: TRect; Clockwise: Boolean);

implementation

const
  MaxPhotoSide = 4096;
  MaxPhotoPixels = 4 * 1024 * 1024;

type
  TPhotoReply = packed record
    Width, Height: LongInt;
    Frame: TRect;
  end;

procedure ValidatePhotoBytes(const Encoded: TBytes);
begin
  if (Length(Encoded) < 4) or (Length(Encoded) > SignaturePhotoBytes) then
    raise EPdf.Create('Choose a PNG or JPEG photo up to 4 MiB');
end;

procedure ValidateSensitivity(Value: Integer);
begin
  if (Value < 0) or (Value > 100) then raise EPdf.Create('Ink sensitivity must be from 0 to 100');
end;

function ValidPhotoSize(W, H: Integer): Boolean;
begin
  Result := (W > 0) and (H > 0) and (W <= MaxPhotoSide) and (H <= MaxPhotoSide) and
    (Int64(W) * H <= MaxPhotoPixels);
end;

function ValidFrame(const Frame: TRect; W, H: Integer): Boolean;
begin
  Result := (Frame.Left >= 0) and (Frame.Top >= 0) and (Frame.Right <= W) and (Frame.Bottom <= H) and
    (Frame.Left < Frame.Right) and (Frame.Top < Frame.Bottom);
end;

function SignaturePng(const Encoded: RawByteString): TBytes;
begin
  if (Length(Encoded) < 32) or (Length(Encoded) > SignaturePhotoBytes) or
    (Copy(Encoded, 1, 8) <> #$89'PNG'#13#10#26#10) then
    raise EPdf.Create('The scan worker returned an invalid signature image');
  Result := StringBytes(Encoded);
end;

function PrepareSignaturePhoto(const Encoded: TBytes; out Frame: TRect; Cancel: TScanCleanCancelled): TPixels;
var
  Data: RawByteString;
  Reply: TPhotoReply;
  Size: Integer;
begin
  ValidatePhotoBytes(Encoded);
  Data := ProcessSignatureImage(Encoded, 0, 0, SignatureInkSensitivity, sioPrepare, '', Cancel);
  if Length(Data) < SizeOf(Reply) then raise EPdf.Create('The scan worker returned no signature photo');
  Move(Data[1], Reply, SizeOf(Reply));
  if not ValidPhotoSize(Reply.Width, Reply.Height) or not ValidFrame(Reply.Frame, Reply.Width, Reply.Height) then
    raise EPdf.Create('The scan worker returned an invalid signature frame');
  Size := Reply.Width * Reply.Height * 4;
  if Length(Data) <> Size + SizeOf(Reply) then raise EPdf.Create('The signature photo pixels are incomplete');
  Result := Default(TPixels);
  Result.Width := Reply.Width;
  Result.Height := Reply.Height;
  SetLength(Result.BGRA, Size);
  Move(Data[SizeOf(Reply) + 1], Result.BGRA[0], Size);
  Frame := Reply.Frame;
end;

function ScanSignaturePhoto(const Encoded: TBytes; Sensitivity: Integer; Cancel: TScanCleanCancelled): TBytes;
begin
  ValidatePhotoBytes(Encoded);
  ValidateSensitivity(Sensitivity);
  Result := SignaturePng(ProcessSignatureImage(Encoded, 0, 0, Sensitivity, sioAutomatic, '', Cancel));
end;

function ScanSignatureFrame(const Photo: TPixels; const Frame: TRect; Sensitivity: Integer;
  Cancel: TScanCleanCancelled): TBytes;
var
  Parameters: RawByteString;
begin
  ValidateSensitivity(Sensitivity);
  if not ValidPhotoSize(Photo.Width, Photo.Height) or not ValidFrame(Frame, Photo.Width, Photo.Height) or
    (Length(Photo.BGRA) <> Photo.Width * Photo.Height * 4) then
    raise EPdf.Create('Select a valid signature frame');
  SetString(Parameters, PAnsiChar(@Frame), SizeOf(Frame));
  Result := SignaturePng(ProcessSignatureImage(Photo.BGRA, Photo.Width, Photo.Height, Sensitivity,
    sioFramed, Parameters, Cancel));
end;

procedure RotateSignaturePhoto(var Photo: TPixels; var Frame: TRect; Clockwise: Boolean);
var
  Pixels: TBytes;
  X, Y, Target: Integer;
  Old: TRect;
begin
  if not ValidPhotoSize(Photo.Width, Photo.Height) or not ValidFrame(Frame, Photo.Width, Photo.Height) or
    (Length(Photo.BGRA) <> Photo.Width * Photo.Height * 4) then Exit;
  SetLength(Pixels, Length(Photo.BGRA));
  for Y := 0 to Photo.Height - 1 do
    for X := 0 to Photo.Width - 1 do
    begin
      if Clockwise then Target := X * Photo.Height + Photo.Height - 1 - Y
      else Target := (Photo.Width - 1 - X) * Photo.Height + Y;
      PLongWord(@Pixels[Target * 4])^ := PLongWord(@Photo.BGRA[(Y * Photo.Width + X) * 4])^;
    end;
  Photo.BGRA := Pixels;
  Old := Frame;
  if Clockwise then Frame := Types.Rect(Photo.Height - Old.Bottom, Old.Left, Photo.Height - Old.Top, Old.Right)
  else Frame := Types.Rect(Old.Top, Photo.Width - Old.Right, Old.Bottom, Photo.Width - Old.Left);
  X := Photo.Width;
  Photo.Width := Photo.Height;
  Photo.Height := X;
end;

end.
