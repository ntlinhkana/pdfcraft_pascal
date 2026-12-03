unit pcocrreview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses pcbase, pcocr, pcsession;

type
  TOcrCorrection = record
    Page, WordIndex: Integer;
    Text: string;
  end;
  TOcrCorrections = array of TOcrCorrection;

  TOcrReviewStore = class
  private type
    TReview = record
      Handle: Int64;
      SessionId: string;
      Revision: Integer;
      Pages: TOcrPages;
    end;
  private
    FWorkspace: TPdfWorkspace;
    FNextHandle: Int64;
    FReviews: array[0..7] of TReview;
    function FindSlot(Session: TPdfSession; AllowEmpty: Boolean): Integer;
    function RequireHandle(Session: TPdfSession; Handle: Int64): Integer;
  public
    constructor Create(Workspace: TPdfWorkspace);
    procedure CheckCapacity(Session: TPdfSession);
    function Retain(Session: TPdfSession; Revision: Integer; const Pages: TOcrPages): Int64;
    procedure Discard(Session: TPdfSession; Handle: Int64);
    function Correct(Session: TPdfSession; Handle: Int64; const Corrections: TOcrCorrections;
      out WordCount: Integer): TOcrPages;
  end;

const
  MaxOcrReviewWords = 65536;
  MaxOcrCorrectionBytes = 4 * 1024 * 1024;
  MaxOcrCorrectionWordBytes = 4096;

implementation

uses SysUtils;

constructor TOcrReviewStore.Create(Workspace: TPdfWorkspace);
begin
  inherited Create;
  FWorkspace := Workspace;
end;

function TOcrReviewStore.FindSlot(Session: TPdfSession; AllowEmpty: Boolean): Integer;
var
  I: Integer;

  function IsOpen(const SessionId: string): Boolean;
  var
    J: Integer;
  begin
    for J := 0 to FWorkspace.Count - 1 do
      if FWorkspace[J].Id = SessionId then Exit(True);
    Result := False;
  end;

begin
  Result := -1;
  for I := Low(FReviews) to High(FReviews) do
  begin
    if FReviews[I].SessionId = Session.Id then Exit(I);
    if (FReviews[I].Handle <> 0) and not IsOpen(FReviews[I].SessionId) then
      FReviews[I] := Default(TReview);
    if AllowEmpty and (Result = -1) and (FReviews[I].Handle = 0) then Result := I;
  end;
end;

function TOcrReviewStore.RequireHandle(Session: TPdfSession; Handle: Int64): Integer;
begin
  Result := FindSlot(Session, False);
  if (Result < 0) or (FReviews[Result].Handle <> Handle) then
    raise EPdf.Create('Unknown OCR review for this document. Call ocr_words with retain_review.');
end;

procedure TOcrReviewStore.CheckCapacity(Session: TPdfSession);
begin
  if FindSlot(Session, True) < 0 then raise EPdf.Create('At most eight OCR reviews may be retained. Discard one first.');
end;

function TOcrReviewStore.Retain(Session: TPdfSession; Revision: Integer; const Pages: TOcrPages): Int64;
var
  Slot: Integer;
begin
  Slot := FindSlot(Session, True);
  if Slot < 0 then raise EPdf.Create('At most eight OCR reviews may be retained. Discard one first.');
  if FNextHandle = High(Int64) then raise EPdf.Create('OCR review handles exhausted');
  Inc(FNextHandle);
  FReviews[Slot].SessionId := Session.Id;
  FReviews[Slot].Revision := Revision;
  FReviews[Slot].Pages := Pages;
  FReviews[Slot].Handle := FNextHandle;
  Result := FNextHandle;
end;

procedure TOcrReviewStore.Discard(Session: TPdfSession; Handle: Int64);
begin
  FReviews[RequireHandle(Session, Handle)] := Default(TReview);
end;

function TOcrReviewStore.Correct(Session: TPdfSession; Handle: Int64;
  const Corrections: TOcrCorrections; out WordCount: Integer): TOcrPages;
var
  Slot, I, J, PageIndex, Bytes: Integer;
  Pages: TOcrPages;
  Position: TIntArray;
  Corrected: array of array of Boolean;
  Correction: TOcrCorrection;
begin
  Result := nil;
  WordCount := 0;
  Slot := RequireHandle(Session, Handle);
  if FReviews[Slot].Revision <> Session.Version then
    raise EPdf.Create('The document changed since recognition started. Run OCR again.');
  if Length(Corrections) > MaxOcrReviewWords then raise EPdf.Create('At most 65,536 OCR corrections are allowed');
  Pages := FReviews[Slot].Pages;
  SetLength(Result, Length(Pages));
  SetLength(Position, Session.Doc.PageCount + 1);
  SetLength(Corrected, Length(Pages));
  for I := 0 to High(Pages) do
  begin
    Result[I].Page := Pages[I].Page;
    Result[I].Words := Copy(Pages[I].Words);
    Position[Pages[I].Page] := I + 1;
  end;
  Bytes := 0;
  for Correction in Corrections do
  begin
    if (Correction.Page < 1) or (Correction.Page >= Length(Position)) then
      raise EPdf.Create('Page is not in this OCR review');
    PageIndex := Position[Correction.Page] - 1;
    if PageIndex < 0 then raise EPdf.Create('Page is not in this OCR review');
    J := Correction.WordIndex - 1;
    if (J < 0) or (J >= Length(Result[PageIndex].Words)) then
      raise EPdf.Create('Word is not in this OCR review');
    if Corrected[PageIndex] = nil then SetLength(Corrected[PageIndex], Length(Result[PageIndex].Words));
    if Corrected[PageIndex][J] then raise EPdf.Create('Duplicate OCR word correction');
    Corrected[PageIndex][J] := True;
    if (Length(Correction.Text) > MaxOcrCorrectionWordBytes) or (Pos(#0, Correction.Text) <> 0) then
      raise EPdf.Create('An OCR correction can contain up to 4,096 UTF-8 bytes and cannot contain a null byte');
    Inc(Bytes, Length(Correction.Text));
    if Bytes > MaxOcrCorrectionBytes then raise EPdf.Create('OCR corrections exceed 4 MiB');
    Result[PageIndex].Words[J].Value := Correction.Text;
  end;
  for I := 0 to High(Result) do
    for J := 0 to High(Result[I].Words) do
      if Trim(Result[I].Words[J].Value) <> '' then Inc(WordCount)
      else Result[I].Words[J].Value := '';
  if WordCount = 0 then raise EPdf.Create('The OCR review has no words to apply');
end;

end.
