unit pcpdfsyntax;

{$mode objfpc}{$H+}

interface

uses SysUtils, pcbase, pcqpdf, pcqpdfapi, pcgeometry;

const
  MaxPageProgram = 64 * 1024 * 1024;

type
  TPdfTokenKind = (ptName, ptNumber, ptOperand, ptOperator);
  TPdfToken = record
    Kind: TPdfTokenKind;
    First, After: SizeInt;
    Value: RawByteString;
    Number: Double;
  end;
  TPdfOperands = array of TPdfToken;
  TPdfOperation = record
    Name: RawByteString;
    First, After: SizeInt;
    Args: TPdfOperands;
  end;

  // PDF content token boundaries and operand syntax, ISO 32000-2 sections 7.2,
  // 7.3 and 7.8.2. Offsets are one-based and ranges exclude the final offset.
  TPdfProgramReader = class
  private
    FData: RawByteString;
    FAt, FLength, FOperations: SizeInt;
    procedure SkipSpace;
    procedure SkipString;
    procedure SkipComposite(Depth: Integer; Dict: Boolean);
    function ReadToken(out Token: TPdfToken; Depth: Integer): Boolean;
  public
    constructor Create(const Data: RawByteString);
    function Next(out Op: TPdfOperation): Boolean;
    function TextShowOperand(const Token: TPdfToken; out BeforeText, AfterText: Double;
      out SingleString: Boolean): RawByteString;
    procedure SkipInlineImage(Q: TQPdf; Page: TQObj; var Op: TPdfOperation);
    procedure SkipObjectStream(const Op: TPdfOperation);
  end;

  TContentStream = record
    ObjectRef: TQObj;
    First, After: SizeInt;
  end;

  TPdfPageProgram = class
  private
    FDoc: TQPdf;
    FPage: TQObj;
    FData: RawByteString;
    FStreams: array of TContentStream;
  public
    constructor Create(Q: TQPdf; Page: TQObj);
    procedure Replace(First, After: SizeInt; const Text: RawByteString);
    property Data: RawByteString read FData;
  end;

function PdfNameToken(const Name: RawByteString): RawByteString;
function PdfMatrixOperands(const Matrix: TPdfAffine): RawByteString;
function ReadMatrix(const Op: TPdfOperation): TPdfAffine;

implementation

uses Classes, Math;

const
  Whitespace = [#0, #9, #10, #12, #13, ' '];
  Delimiters = ['(', ')', '<', '>', '[', ']', '{', '}', '/', '%'];
  Digits = ['0'..'9'];
  HexDigits = ['0'..'9', 'a'..'f', 'A'..'F'];

function DecodeName(const Value: RawByteString): RawByteString;
var
  I, Used, Code: SizeInt;
  C: Byte;
begin
  Result := Value;
  if Pos('#', Result) = 0 then Exit;
  UniqueString(Result);
  I := 2;
  Used := 1;
  while I <= Length(Value) do
  begin
    Inc(Used);
    if (Value[I] = '#') and (I + 2 <= Length(Value)) and
      (Value[I + 1] in HexDigits) and (Value[I + 2] in HexDigits) then
    begin
      Val('$' + Copy(Value, I + 1, 2), C, Code);
      if (Code <> 0) or (C = 0) then raise EPdf.Create('Invalid escape in a PDF resource name');
      Result[Used] := AnsiChar(C);
      Inc(I, 3);
    end
    else
    begin
      Result[Used] := Value[I];
      Inc(I);
    end;
  end;
  SetLength(Result, Used);
end;

function PdfNameToken(const Name: RawByteString): RawByteString;
var
  I: SizeInt;
  C: AnsiChar;
begin
  Result := '/';
  for I := 2 to Length(Name) do
  begin
    C := Name[I];
    if (C in ['!'..'~']) and not (C in Delimiters + ['#']) then Result := Result + C
    else Result := Result + '#' + IntToHex(Ord(C), 2);
  end;
end;

constructor TPdfProgramReader.Create(const Data: RawByteString);
begin
  inherited Create;
  if Length(Data) > MaxPageProgram then raise EPdf.Create('Page content exceeds the editing limit');
  FData := Data;
  FLength := Length(Data);
  FAt := 1;
end;

procedure TPdfProgramReader.SkipSpace;
begin
  while FAt <= FLength do
    if FData[FAt] in Whitespace then Inc(FAt)
    else if FData[FAt] = '%' then
      repeat Inc(FAt) until (FAt > FLength) or (FData[FAt] in [#10, #13])
    else Break;
end;

procedure TPdfProgramReader.SkipString;
var
  Depth: SizeInt;
begin
  Depth := 1;
  Inc(FAt);
  while FAt <= FLength do
  begin
    case FData[FAt] of
      '(' : Inc(Depth);
      ')' : Dec(Depth);
      #92 : Inc(FAt);
    end;
    Inc(FAt);
    if Depth = 0 then Exit;
  end;
  raise EPdf.Create('Unterminated string in page content');
end;

procedure TPdfProgramReader.SkipComposite(Depth: Integer; Dict: Boolean);
var
  Token: TPdfToken;
begin
  if Depth > 64 then raise EPdf.Create('PDF content nesting exceeds the editing limit');
  while True do
  begin
    SkipSpace;
    if not Dict and (FAt <= FLength) and (FData[FAt] = ']') then
    begin
      Inc(FAt);
      Exit;
    end;
    if Dict and (FAt < FLength) and (FData[FAt] = '>') and (FData[FAt + 1] = '>') then
    begin
      Inc(FAt, 2);
      Exit;
    end;
    if not ReadToken(Token, Depth) then raise EPdf.Create('Unterminated array or dictionary in page content');
  end;
end;

function TPdfProgramReader.ReadToken(out Token: TPdfToken; Depth: Integer): Boolean;
var
  I, Code, RealPoints, NumberStart: SizeInt;
begin
  Token := Default(TPdfToken);
  SkipSpace;
  Result := FAt <= FLength;
  if not Result then Exit;
  Token.First := FAt;
  Token.Kind := ptOperand;
  case FData[FAt] of
    '/':
      begin
        Inc(FAt);
        while (FAt <= FLength) and not (FData[FAt] in Whitespace + Delimiters) do Inc(FAt);
        if FAt - Token.First > 4096 then raise EPdf.Create('PDF resource name exceeds the editing limit');
        Token.Value := DecodeName(Copy(FData, Token.First, FAt - Token.First));
        Token.Kind := ptName;
      end;
    '(': SkipString;
    '[':
      begin
        Inc(FAt);
        SkipComposite(Depth + 1, False);
      end;
    '<':
      begin
        Inc(FAt);
        if (FAt <= FLength) and (FData[FAt] = '<') then
        begin
          Inc(FAt);
          SkipComposite(Depth + 1, True);
        end
        else
        begin
          while (FAt <= FLength) and (FData[FAt] in Whitespace + HexDigits) do Inc(FAt);
          if (FAt > FLength) or (FData[FAt] <> '>') then
            raise EPdf.Create('Invalid hex string in page content');
          Inc(FAt);
        end;
      end;
    ')', '>', ']', '{', '}': raise EPdf.Create('Unmatched delimiter in page content');
    else
      begin
        while (FAt <= FLength) and not (FData[FAt] in Whitespace + Delimiters) do Inc(FAt);
        if FAt - Token.First > 4096 then raise EPdf.Create('PDF token exceeds the editing limit');
        Token.Value := Copy(FData, Token.First, FAt - Token.First);
        if (Token.Value <> 'true') and (Token.Value <> 'false') and (Token.Value <> 'null') then
        begin
          Token.Kind := ptOperator;
          RealPoints := 0;
          NumberStart := 1;
          if Token.Value[1] in ['-', '+'] then Inc(NumberStart);
          I := NumberStart;
          while (I <= Length(Token.Value)) and (Token.Value[I] in Digits + ['.']) do
          begin
            if Token.Value[I] = '.' then Inc(RealPoints);
            Inc(I);
          end;
          if (I > Length(Token.Value)) and (I - NumberStart > RealPoints) and (RealPoints <= 1) then
          begin
            Val(Token.Value, Token.Number, Code);
            if (Code <> 0) or IsNan(Token.Number) or IsInfinite(Token.Number) then
              raise EPdf.Create('Invalid number in page content');
            Token.Kind := ptNumber;
          end;
        end;
      end;
  end;
  Token.After := FAt;
end;

function TPdfProgramReader.Next(out Op: TPdfOperation): Boolean;
var
  Token: TPdfToken;
  Count: Integer;
begin
  Op := Default(TPdfOperation);
  Count := 0;
  while ReadToken(Token, 0) do
  begin
    if Op.First = 0 then Op.First := Token.First;
    if Token.Kind = ptOperator then
    begin
      Inc(FOperations);
      if FOperations > 2000000 then raise EPdf.Create('Page exceeds the operation limit');
      Op.Name := Token.Value;
      Op.After := Token.After;
      SetLength(Op.Args, Count);
      Exit(True);
    end;
    if Count >= 1024 then raise EPdf.Create('Too many operands in a page content operation');
    if Count = Length(Op.Args) then SetLength(Op.Args, Max(4, Count * 2));
    Op.Args[Count] := Token;
    Inc(Count);
  end;
  if Count <> 0 then raise EPdf.Create('Page content ends without an operator');
  Result := False;
end;

function TPdfProgramReader.TextShowOperand(const Token: TPdfToken; out BeforeText, AfterText: Double;
  out SingleString: Boolean): RawByteString;
var
  SavedAt, First, After: SizeInt;
  Item: TPdfToken;
begin
  BeforeText := 0;
  AfterText := 0;
  SingleString := FData[Token.First] in ['(', '<'];
  if FData[Token.First] = '[' then
  begin
    SavedAt := FAt;
    FAt := Token.First + 1;
    First := 0;
    After := 0;
    try
      while FAt < Token.After do
      begin
        SkipSpace;
        if (FAt >= Token.After - 1) or not ReadToken(Item, 1) then Break;
        if Item.Kind = ptNumber then
        begin
          if First = 0 then BeforeText := BeforeText - Item.Number
          else AfterText := AfterText - Item.Number;
        end
        else if FData[Item.First] in ['(', '<'] then
        begin
          SingleString := First = 0;
          if First = 0 then First := Item.First;
          After := Item.After;
          AfterText := 0;
        end
        else raise EPdf.Create('Unexpected item in a PDF text array');
      end;
      if (First <> 0) and ((BeforeText <> 0) or (AfterText <> 0)) then
        Exit('[' + Copy(FData, First, After - First) + ']');
      BeforeText := 0;
      AfterText := 0;
    finally
      FAt := SavedAt;
    end;
  end;
  Result := Copy(FData, Token.First, Token.After - Token.First);
end;

procedure TPdfProgramReader.SkipInlineImage(Q: TQPdf; Page: TQObj; var Op: TPdfOperation);
begin
  if (Op.Name <> 'BI') or (Op.After <> FAt) then
    raise EPdf.Create('The page content is not positioned at an inline image');
  if FAt > FLength then raise EPdf.Create('The page ends inside an inline image');
  Inc(FAt, PdfInlineImageSpan(Q.Handle, Page, @FData[FAt], FLength - FAt + 1));
  Op.After := FAt;
end;

procedure TPdfProgramReader.SkipObjectStream(const Op: TPdfOperation);
var
  Reader: TPdfProgramReader;
  Key, Value, Generation, Reference, EndToken: TPdfToken;
  StreamLength, Saved: SizeInt;
  Referenced: Boolean;
begin
  if (Op.Name <> 'stream') or (Length(Op.Args) <> 1) or
    (Copy(FData, Op.Args[0].First, 2) <> '<<') then
    raise EPdf.Create('The PDF stream is missing its dictionary');
  StreamLength := -1;
  Reader := TPdfProgramReader.Create(Copy(FData, Op.Args[0].First + 2,
    Op.Args[0].After - Op.Args[0].First - 4));
  try
    while Reader.ReadToken(Key, 0) do
    begin
      if (Key.Kind <> ptName) or not Reader.ReadToken(Value, 0) then
        raise EPdf.Create('The PDF stream has an invalid dictionary');
      Referenced := False;
      if Value.Kind = ptNumber then
      begin
        Saved := Reader.FAt;
        Referenced := Reader.ReadToken(Generation, 0) and (Generation.Kind = ptNumber) and
          Reader.ReadToken(Reference, 0) and (Reference.Kind = ptOperator) and (Reference.Value = 'R');
        if not Referenced then Reader.FAt := Saved;
      end;
      if Key.Value <> '/Length' then Continue;
      if (StreamLength >= 0) or Referenced or (Value.Kind <> ptNumber) or
        (Value.Number < 0) or (Value.Number > FLength) or (Frac(Value.Number) <> 0) then
        raise EPdf.Create('An FDF stream needs a direct byte length');
      StreamLength := Trunc(Value.Number);
    end;
  finally
    Reader.Free;
  end;
  if StreamLength < 0 then raise EPdf.Create('The PDF stream has no byte length');
  while (FAt <= FLength) and (FData[FAt] in [' ', #9]) do Inc(FAt);
  if (FAt > FLength) or not (FData[FAt] in [#10, #13]) then
    raise EPdf.Create('The PDF stream is missing its line break');
  if FData[FAt] = #13 then
  begin
    Inc(FAt);
    if (FAt <= FLength) and (FData[FAt] = #10) then Inc(FAt);
  end
  else Inc(FAt);
  if StreamLength > FLength - FAt + 1 then raise EPdf.Create('The PDF stream is truncated');
  Inc(FAt, StreamLength);
  if not ReadToken(EndToken, 0) or (EndToken.Kind <> ptOperator) or (EndToken.Value <> 'endstream') then
    raise EPdf.Create('The PDF stream length does not match its contents');
end;

constructor TPdfPageProgram.Create(Q: TQPdf; Page: TQObj);
var
  Content, Item: TQObj;
  Input: TMemoryStream;
  I: Integer;
  Part: RawByteString;
begin
  inherited Create;
  FDoc := Q;
  FPage := Page;
  Content := Q.Key(Page, '/Contents');
  if Q.IsNull(Content) then Exit;
  if Q.IsArray(Content) then SetLength(FStreams, Q.Count(Content))
  else SetLength(FStreams, 1);
  if Length(FStreams) > 4096 then raise EPdf.Create('Page has too many content streams to edit');
  Input := TMemoryStream.Create;
  try
    for I := 0 to High(FStreams) do
    begin
      Item := Content;
      if Q.IsArray(Content) then Item := Q.Item(Content, I);
      if not Q.IsStream(Item) then raise EPdf.Create('Page content has an invalid stream');
      Part := Q.DecodedStream(Item, MaxPageProgram - Input.Size - 1);
      FStreams[I].ObjectRef := Item;
      FStreams[I].First := Input.Size + 1;
      if Part <> '' then Input.WriteBuffer(Part[1], Length(Part));
      FStreams[I].After := Input.Size + 1;
      Input.WriteByte(10);
    end;
    SetString(FData, PAnsiChar(Input.Memory), Input.Size);
  finally
    Input.Free;
  end;
end;

procedure TPdfPageProgram.Replace(First, After: SizeInt; const Text: RawByteString);
var
  Part: TContentStream;
  Output, Stream, Old, New: TQObj;
  Key: string;
  NewData: RawByteString;
  Inserted: Boolean;
begin
  if (First < 1) or (After > Length(FData) + 1) or (After <= First) or
    (Length(FData) - (After - First) + Length(Text) > MaxPageProgram) then
    raise EPdf.Create('Page edit exceeds the content limit');
  Inserted := False;
  Output := FDoc.NewArray;
  for Part in FStreams do
  begin
    Stream := Part.ObjectRef;
    if (Part.First < After) and (Part.After > First) then
    begin
      NewData := Copy(FData, Part.First, Max(0, First - Part.First));
      if not Inserted then
      begin
        NewData := NewData + Text;
        Inserted := True;
      end;
      if Part.After > After then NewData := NewData + Copy(FData, After, Part.After - After);
      Old := qpdf_oh_get_dict(FDoc.Handle, Stream);
      Stream := FDoc.NewStream(NewData);
      New := qpdf_oh_get_dict(FDoc.Handle, Stream);
      for Key in FDoc.Keys(Old) do
        if (Key <> '/Length') and (Key <> '/Filter') and (Key <> '/DecodeParms') then
          FDoc.Put(New, Key, FDoc.Key(Old, Key));
    end;
    FDoc.Add(Output, Stream);
  end;
  if not Inserted then raise EPdf.Create('The replacement could not be placed in the page content');
  if FDoc.Count(Output) = 1 then Output := FDoc.Item(Output, 0);
  FDoc.Put(FPage, '/Contents', Output);
end;

function PdfMatrixOperands(const Matrix: TPdfAffine): RawByteString;
begin
  Result := PdfNumber(Matrix.A) + ' ' + PdfNumber(Matrix.B) + ' ' + PdfNumber(Matrix.C) + ' ' +
    PdfNumber(Matrix.D) + ' ' + PdfNumber(Matrix.E) + ' ' + PdfNumber(Matrix.F);
end;

function ReadMatrix(const Op: TPdfOperation): TPdfAffine;
var
  Arg: TPdfToken;
begin
  if Length(Op.Args) <> 6 then raise EPdf.Create('A PDF matrix must contain six numbers');
  for Arg in Op.Args do
    if (Arg.Kind <> ptNumber) or (Abs(Arg.Number) > 1000000000) then
      raise EPdf.Create('A PDF matrix has an out-of-range operand');
  Result := Affine(Op.Args[0].Number, Op.Args[1].Number, Op.Args[2].Number,
    Op.Args[3].Number, Op.Args[4].Number, Op.Args[5].Number);
end;

end.
