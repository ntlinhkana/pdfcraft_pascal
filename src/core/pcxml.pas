unit pcxml;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses DOM, pcbase;

function XmlEscape(const Value: string; Attribute: Boolean = False): RawByteString;
function XmlLocalName(Node: TDOMNode): DOMString;
function XmlAttribute(Node: TDOMNode; const Name: DOMString): string;
function ReadBoundedXml(const Data: RawByteString; ByteLimit: SizeInt = MaxProtocolBytes): TXMLDocument;
function SerializeXml(Node: TDOMNode; ByteLimit: SizeInt): RawByteString;
function ImportXmlElement(Document: TXMLDocument; Node: TDOMElement): TDOMElement;

implementation

uses SysUtils, Classes, XMLRead, XMLWrite;

function XmlEscape(const Value: string; Attribute: Boolean): RawByteString;
var
  C: AnsiChar;
begin
  Result := '';
  for C in Value do
    case C of
      '&': Result := Result + '&amp;';
      '<': Result := Result + '&lt;';
      '>': Result := Result + '&gt;';
      '"': Result := Result + '&quot;';
      #13: Result := Result + '&#13;';
      #10, #9:
        if Attribute then Result := Result + '&#' + IntToStr(Ord(C)) + ';'
        else Result := Result + C;
      #0..#8, #11, #12, #14..#31: raise EPdf.Create('This text contains a character XML cannot represent');
      else Result := Result + C;
    end;
end;

function XmlLocalName(Node: TDOMNode): DOMString;
var
  I: Integer;
begin
  Result := Node.LocalName;
  if Result <> '' then Exit;
  Result := Node.NodeName;
  I := Pos(':', Result);
  if I > 0 then Delete(Result, 1, I);
end;

function XmlAttribute(Node: TDOMNode; const Name: DOMString): string;
begin
  Result := UTF8Encode(TDOMElement(Node).GetAttribute(Name));
end;

function NormalizeXml(const Data: RawByteString): RawByteString;
var
  Text: UnicodeString;
  BigEndian, LittleEndian: Boolean;
  Start, I, EndDeclaration: Integer;
  First, Second: Char;
begin
  Result := Data;
  if Length(Data) < 2 then Exit;
  First := Data[1];
  Second := Data[2];
  BigEndian := ((First = #$FE) and (Second = #$FF)) or ((First = #0) and (Second = '<'));
  LittleEndian := ((First = #$FF) and (Second = #$FE)) or ((First = '<') and (Second = #0));
  if not BigEndian and not LittleEndian then Exit;
  if Odd(Length(Data)) then raise EPdf.Create('Invalid UTF-16 XML length');
  Start := 1;
  if First in [#$FE, #$FF] then Start := 3;
  SetLength(Text, (Length(Data) - Start + 1) div 2);
  for I := 1 to Length(Text) do
  begin
    if BigEndian then Text[I] := WideChar((Ord(Data[Start]) shl 8) or Ord(Data[Start + 1]))
    else Text[I] := WideChar((Ord(Data[Start + 1]) shl 8) or Ord(Data[Start]));
    Inc(Start, 2);
  end;
  I := 1;
  while I <= Length(Text) do
  begin
    if Text[I] >= WideChar($D800) then
      if Text[I] <= WideChar($DBFF) then
      begin
        Inc(I);
        if (I > Length(Text)) or (Text[I] < WideChar($DC00)) or (Text[I] > WideChar($DFFF)) then
          raise EPdf.Create('Invalid UTF-16 XML text');
      end
      else if Text[I] <= WideChar($DFFF) then raise EPdf.Create('Invalid UTF-16 XML text');
    Inc(I);
  end;
  Result := UTF8Encode(Text);
  if (Copy(Result, 1, 5) = '<?xml') and (Length(Result) > 5) and (Result[6] in [' ', #9, #10, #13]) then
  begin
    EndDeclaration := Pos('?>', Result);
    if EndDeclaration <= 0 then raise EPdf.Create('Invalid XML declaration');
    Delete(Result, 1, EndDeclaration + 1);
  end;
end;

function ReadBoundedXml(const Data: RawByteString; ByteLimit: SizeInt): TXMLDocument;
var
  Input: TStringStream;
  Source: TXMLInputSource;
  Parser: TDOMParser;
  At, EndAt, Depth, Elements: Integer;
  Quotation: Char;
  Marker, Text: RawByteString;
begin
  if (Length(Data) = 0) or (Length(Data) > ByteLimit) then
    raise EPdf.Create('XML data is empty or exceeds its byte limit');
  Text := NormalizeXml(Data);
  if (Text = '') or (Length(Text) > ByteLimit * 2) or (Pos(#0, Text) > 0) then
    raise EPdf.Create('XML data is empty, too large, or uses an unsupported encoding');
  Depth := 0;
  Elements := 0;
  At := 1;
  while At < Length(Text) do
  begin
    if Text[At] = '<' then
    begin
      Marker := Copy(Text, At + 1, 8);
      if Copy(Marker, 1, 3) = '!--' then
      begin
        At := System.Pos('-->', Text, At + 4);
        if At = 0 then raise EPdf.Create('Unterminated XML comment');
        Inc(At, 3);
        Continue;
      end;
      if Marker = '![CDATA[' then
      begin
        At := System.Pos(']]>', Text, At + 9);
        if At = 0 then raise EPdf.Create('Unterminated XML data section');
        Inc(At, 3);
        Continue;
      end;
      if Text[At + 1] = '!' then raise EPdf.Create('XML declarations and external entities are unavailable');
      if Text[At + 1] = '?' then
      begin
        At := System.Pos('?>', Text, At + 2);
        if At = 0 then raise EPdf.Create('Invalid XML processing instruction');
        Inc(At, 2);
        Continue;
      end;
      Quotation := #0;
      EndAt := At + 1;
      while EndAt <= Length(Text) do
      begin
        if Quotation <> #0 then
        begin
          if Text[EndAt] = Quotation then Quotation := #0;
        end
        else if Text[EndAt] in ['"', ''''] then Quotation := Text[EndAt]
        else if Text[EndAt] = '>' then Break;
        Inc(EndAt);
      end;
      if EndAt > Length(Text) then raise EPdf.Create('Unterminated XML element');
      if Text[At + 1] = '/' then Dec(Depth)
      else
      begin
        Inc(Elements);
        if Text[EndAt - 1] <> '/' then Inc(Depth);
      end;
      if (Depth < 0) or (Depth > 128) or (Elements > 100000) then
        raise EPdf.Create('XML data exceeds its element or nesting limit');
      At := EndAt;
    end;
    Inc(At);
  end;
  Input := TStringStream.Create(Text);
  Source := nil;
  Parser := nil;
  Result := nil;
  try
    Source := TXMLInputSource.Create(Input);
    Parser := TDOMParser.Create;
    Parser.Options.DisallowDoctype := True;
    Parser.Options.PreserveWhitespace := True;
    try
      Parser.Parse(Source, Result);
    except
      Result.Free;
      raise;
    end;
  finally
    Parser.Free;
    Source.Free;
    Input.Free;
  end;
end;

function SerializeXml(Node: TDOMNode; ByteLimit: SizeInt): RawByteString;
var
  Buffer: TMemoryStream;
  Writer: TDOMWriter;
begin
  Buffer := TMemoryStream.Create;
  try
    Writer := TDOMWriter.Create(Buffer, Node);
    try
      Writer.IndentSize := 0;
      Writer.LineBreak := '';
      Writer.WriteNode(Node);
    finally
      Writer.Free;
    end;
    if Buffer.Size > ByteLimit then raise EPdf.Create('XML output exceeds its byte limit');
    SetString(Result, PAnsiChar(Buffer.Memory), Buffer.Size);
  finally
    Buffer.Free;
  end;
end;

function ImportXmlElement(Document: TXMLDocument; Node: TDOMElement): TDOMElement;
var
  Parent, Attribute: TDOMNode;
  Name: DOMString;
  I: Integer;
begin
  Result := TDOMElement(Document.ImportNode(Node, True));
  try
    Parent := Node.ParentNode;
    while (Parent <> nil) and (Parent.NodeType = ELEMENT_NODE) do
    begin
      for I := 0 to Integer(Parent.Attributes.Length) - 1 do
      begin
        Attribute := Parent.Attributes[I];
        Name := Attribute.NodeName;
        if ((Name = 'xmlns') or (Copy(Name, 1, 6) = 'xmlns:')) and not Result.HasAttribute(Name) then
          Result.SetAttribute(Name, Attribute.NodeValue);
      end;
      Parent := Parent.ParentNode;
    end;
  except
    Result.Free;
    raise;
  end;
end;

end.
