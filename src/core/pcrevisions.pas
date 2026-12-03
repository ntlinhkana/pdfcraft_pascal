unit pcrevisions;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase;

type
  TPdfRevisionPoint = record
    XRef, EndOffset: Integer;
  end;
  TPdfRevisionPoints = array of TPdfRevisionPoint;

function SavedRevisions(const Bytes: TBytes; const Password: string): TPdfRevisionPoints;

implementation

uses pcqpdf, pcpassword;

function White(C: Byte): Boolean;
begin
  Result := C in [0, 9, 10, 12, 13, 32];
end;

function MatchToken(const Bytes: TBytes; Index: Integer; const Token: RawByteString): Boolean;
var
  I: Integer;
begin
  if (Index < 0) or (Index + Length(Token) > Length(Bytes)) then Exit(False);
  for I := 1 to Length(Token) do
    if Bytes[Index + I - 1] <> Ord(Token[I]) then Exit(False);
  Result := True;
end;

function TailAt(const Bytes: TBytes; At: Integer; out Entry: TPdfRevisionPoint): Boolean;
var
  StartNumber, AfterNumber, I: Integer;
  Offset: Int64;
begin
  Result := False;
  if not MatchToken(Bytes, At, '%%EOF') then Exit;
  if (At > 0) and not White(Bytes[At - 1]) then Exit;
  Entry.EndOffset := At + 5;
  while (Entry.EndOffset < Length(Bytes)) and (Bytes[Entry.EndOffset] in [9, 32]) do Inc(Entry.EndOffset);
  if (Entry.EndOffset < Length(Bytes)) and (Bytes[Entry.EndOffset] = 13) then Inc(Entry.EndOffset);
  if (Entry.EndOffset < Length(Bytes)) and (Bytes[Entry.EndOffset] = 10) then Inc(Entry.EndOffset);
  AfterNumber := At;
  while (AfterNumber > 0) and White(Bytes[AfterNumber - 1]) do Dec(AfterNumber);
  StartNumber := AfterNumber;
  while (StartNumber > 0) and (Bytes[StartNumber - 1] in [Ord('0')..Ord('9')]) do Dec(StartNumber);
  if (StartNumber = AfterNumber) or (AfterNumber - StartNumber > 10) then Exit;
  Offset := 0;
  for I := StartNumber to AfterNumber - 1 do Offset := Offset * 10 + Bytes[I] - Ord('0');
  I := StartNumber;
  while (I > 0) and White(Bytes[I - 1]) do Dec(I);
  if (I = StartNumber) or not MatchToken(Bytes, I - 9, 'startxref') or (Offset < 1) or (Offset >= I) then Exit;
  Entry.XRef := Integer(Offset);
  Result := True;
end;

function PreviousXref(const Prefix: TBytes; const Password: string): Int64;
var
  Q: TQPdf;
begin
  try
    Q := TQPdf.Create(Prefix, Password);
  except
    on E: EPdfPassword do
    begin
      if LegacyPassword(Password) = Password then raise;
      Q := TQPdf.Create(Prefix, LegacyPassword(Password));
    end;
  end;
  try
    Result := Q.IntegerValue(Q.Key(Q.Trailer, '/Prev'));
  finally
    Q.Free;
  end;
end;

function SavedRevisions(const Bytes: TBytes; const Password: string): TPdfRevisionPoints;
const
  TailBudget = 16384;
  RevisionBudget = 512;
var
  Tails: TPdfRevisionPoints;
  Entry: TPdfRevisionPoint;
  At, Found, I, N, J: Integer;
  Prior: Int64;
begin
  Result := nil;
  if Length(Bytes) = 0 then Exit;
  SetLength(Tails, 64);
  Found := 0;
  for At := Length(Bytes) - 5 downto 0 do
    if (Bytes[At] = Ord('%')) and TailAt(Bytes, At, Entry) then
    begin
      if Found >= TailBudget then raise EPdf.Create('Too many PDF revision trailers');
      if Found = Length(Tails) then SetLength(Tails, Found * 2);
      Tails[Found] := Entry;
      Inc(Found);
    end;
  if Found = 0 then
  begin
    SetLength(Result, 1);
    Result[0].EndOffset := Length(Bytes);
    Exit;
  end;
  SetLength(Result, RevisionBudget);
  N := 0;
  I := 0;
  while I < Found do
  begin
    if N >= RevisionBudget then raise EPdf.Create('Too many linked PDF revisions');
    Entry := Tails[I];
    Result[N] := Entry;
    if N = 0 then Result[N].EndOffset := Length(Bytes);
    Inc(N);
    Prior := PreviousXref(Copy(Bytes, 0, Entry.EndOffset), Password);
    if (Prior < 1) or (Prior >= Entry.XRef) then Break;
    repeat Inc(I) until (I >= Found) or (Tails[I].XRef = Prior);
  end;
  SetLength(Result, N);
  for I := 0 to N div 2 - 1 do
  begin
    J := N - I - 1;
    Entry := Result[I];
    Result[I] := Result[J];
    Result[J] := Entry;
  end;
end;

end.
