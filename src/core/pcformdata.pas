unit pcformdata;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fpjson, pcbase, pcqpdf, pcqpdfapi;

function ExportFormFile(Values: TJSONObject; const Format, DocumentName: string;
  Review: TQPdf; Annotations: TQObj; Repairs: TJSONArray): TBytes;
function ReadFormFile(const Data: TBytes; out Review: TQPdf; out Annotations: TQObj;
  Repairs: TJSONArray): TJSONObject;

implementation

uses Classes, Math, DOM, pcxml, pcpdfsyntax, pcannotdata;

const
  XfdfNS = 'http://ns.adobe.com/xfdf/';
  MaxFields = 1000;

function TabularCell(const Value: string; Sep: Char): string;
var
  Probe: string;
  N: Double;
  Settings: TFormatSettings;
begin
  Result := Value;
  Probe := TrimLeft(Result);
  Settings := DefaultFormatSettings;
  Settings.DecimalSeparator := '.';
  if (Probe <> '') and (Probe[1] in ['=', '@', '+', '-', '''']) and
    (not TryStrToFloat(Probe, N, Settings) or IsNan(N) or IsInfinite(N)) then Result := '''' + Result;
  if (Pos(Sep, Result) > 0) or (Pos(#9, Result) > 0) or (Pos(#10, Result) > 0) or
    (Pos(#13, Result) > 0) or (Pos('"', Result) > 0) then
    Result := '"' + StringReplace(Result, '"', '""', [rfReplaceAll]) + '"';
end;

function JoinValues(Value: TJSONData): string;
var
  I: Integer;
begin
  if Value.JSONType <> jtArray then Exit(Value.AsString);
  Result := '';
  for I := 0 to Value.Count - 1 do
  begin
    if I > 0 then Result := Result + ', ';
    Result := Result + Value.Items[I].AsString;
  end;
end;

function ExportFormFile(Values: TJSONObject; const Format, DocumentName: string;
  Review: TQPdf; Annotations: TQObj; Repairs: TJSONArray): TBytes;
var
  Buffer, Header, Line: RawByteString;
  OutStream: TMemoryStream;
  I, J: Integer;
  Value: TJSONData;
  Name, Tag: string;
  Sep: Char;
  Q: TQPdf;
  Root, Body, Fields, Field, FieldValue: TQObj;
  Count: Integer;

  procedure Write(const Text: RawByteString);
  begin
    if OutStream.Size + Length(Text) > MaxProtocolBytes then raise EPdf.Create('Form data exceeds the export size limit');
    if Text <> '' then OutStream.WriteBuffer(Text[1], Length(Text));
  end;

begin
  Result := nil;
  Count := 0;
  if Values <> nil then Count := Values.Count;
  if Format = 'fdf' then
  begin
    Q := Review;
    if Q = nil then Q := TQPdf.Create;
    try
      Root := Q.Root;
      Q.Remove(Root, '/Pages');
      Q.Remove(Root, '/Type');
      Body := Q.NewDict;
      Fields := Q.NewArray;
      for I := 0 to Count - 1 do
      begin
        Field := Q.NewDict;
        Q.Put(Field, '/T', Q.NewText(Values.Names[I]));
        Value := Values.Items[I];
        if Value.JSONType = jtArray then
        begin
          FieldValue := Q.NewArray;
          for J := 0 to Value.Count - 1 do Q.Add(FieldValue, Q.NewText(Value.Items[J].AsString));
        end
        else FieldValue := Q.NewText(Value.AsString);
        Q.Put(Field, '/V', FieldValue);
        Q.Add(Fields, Field);
      end;
      if Values <> nil then Q.Put(Body, '/Fields', Fields);
      if Annotations <> 0 then Q.Put(Body, '/Annots', Annotations);
      if DocumentName <> '' then Q.Put(Body, '/F', Q.NewText(DocumentName));
      Q.Put(Root, '/FDF', Body);
      Result := Q.Rewrite;
      if (Length(Result) < 8) or (Length(Result) > MaxProtocolBytes) then raise EPdf.Create('Form data exceeds the export size limit');
      Result[1] := Ord('F');
      Result[2] := Ord('D');
      Result[3] := Ord('F');
      Result[5] := Ord('1');
      Result[7] := Ord('2');
      Exit;
    finally
      if Q <> Review then Q.Free;
    end;
  end;
  OutStream := TMemoryStream.Create;
  try
    case Format of
      'xfdf', 'xml':
        begin
          Write('<?xml version="1.0" encoding="UTF-8"?>'#10);
          if Format = 'xfdf' then
          begin
            Write('<xfdf xmlns="' + XfdfNS + '" xml:space="preserve">'#10);
            if Annotations <> 0 then WriteXfdfAnnotations(Review, Annotations, OutStream, Repairs);
            if Values <> nil then Write('<fields>'#10);
          end
          else Write('<fields xmlns:xfdf="http://ns.adobe.com/xfdf-transition/">'#10);
          for I := 0 to Count - 1 do
          begin
            Name := Values.Names[I];
            Value := Values.Items[I];
            if Format = 'xfdf' then
            begin
              Write('<field name="' + XmlEscape(Name, True) + '">');
              if Value.JSONType = jtArray then
                for J := 0 to Value.Count - 1 do Write('<value>' + XmlEscape(Value.Items[J].AsString) + '</value>')
              else Write('<value>' + XmlEscape(Value.AsString) + '</value>');
              Write('</field>'#10);
            end
            else
            begin
              Tag := Name;
              for J := 1 to Length(Tag) do
                if not (Tag[J] in ['A'..'Z', 'a'..'z', '_', '.', '-', '0'..'9']) then Tag[J] := '_';
              if (Tag = '') or not (Tag[1] in ['A'..'Z', 'a'..'z', '_']) then Tag := '_' + Tag;
              if Tag = Name then Buffer := '<' + Tag + '>'
              else Buffer := '<' + Tag + ' xfdf:original="' + XmlEscape(Name, True) + '">';
              Write(Buffer + XmlEscape(JoinValues(Value)) + '</' + Tag + '>'#10);
            end;
          end;
          if (Values <> nil) or (Format <> 'xfdf') then Write('</fields>'#10);
          if Format = 'xfdf' then
          begin
            if DocumentName <> '' then Write('<f href="' + XmlEscape(DocumentName, True) + '"/>'#10);
            Write('</xfdf>'#10);
          end;
        end;
      'csv', 'txt', 'tsv', 'tab':
        begin
          if Format = 'csv' then Sep := ',' else Sep := #9;
          Header := '';
          Line := '';
          for I := 0 to Count - 1 do
          begin
            if I > 0 then
            begin
              Header := Header + Sep;
              Line := Line + Sep;
            end;
            Header := Header + TabularCell(Values.Names[I], Sep);
            Line := Line + TabularCell(JoinValues(Values.Items[I]), Sep);
            if Length(Header) + Length(Line) > MaxProtocolBytes then
              raise EPdf.Create('Form data exceeds the export size limit');
          end;
          Write(Header + #10 + Line + #10);
        end;
      else raise EPdf.Create('Use .xfdf, .fdf, .xml, .csv or .txt for form data');
    end;
    SetLength(Result, OutStream.Size);
    if Length(Result) > 0 then Move(OutStream.Memory^, Result[0], Length(Result));
  finally
    OutStream.Free;
  end;
end;

procedure PutValue(Values: TJSONObject; const Name: string; Value: TJSONData);
begin
  try
    if (Name = '') or (Length(Name) > 65536) then raise EPdf.Create('Invalid field name in imported data');
    if Values.Count >= MaxFields then raise EPdf.Create('Form data exceeds the import field limit');
    if Values.Find(Name) <> nil then raise EPdf.Create('Duplicate field in imported data: ' + Name);
    Values.Add(Name, Value);
  except
    Value.Free;
    raise;
  end;
end;

function FormDataText(const Data: TBytes): string;
var
  Wide: UnicodeString;
  I, First: Integer;
  BigEndian: Boolean;
begin
  if (Length(Data) >= 2) and (((Data[0] = $FF) and (Data[1] = $FE)) or ((Data[0] = $FE) and (Data[1] = $FF))) then
  begin
    if Odd(Length(Data)) then raise EPdf.Create('Invalid UTF-16 form data');
    BigEndian := Data[0] = $FE;
    SetLength(Wide, Length(Data) div 2 - 1);
    for I := 1 to Length(Wide) do
      if BigEndian then Wide[I] := WideChar((Word(Data[I * 2]) shl 8) or Data[I * 2 + 1])
      else Wide[I] := WideChar((Word(Data[I * 2 + 1]) shl 8) or Data[I * 2]);
    Result := UTF8Encode(Wide);
  end
  else
  begin
    First := 0;
    if (Length(Data) >= 3) and (Data[0] = $EF) and (Data[1] = $BB) and (Data[2] = $BF) then First := 3;
    SetString(Result, PAnsiChar(Pointer(Data)) + First, Length(Data) - First);
  end;
  if Pos(#0, Result) > 0 then raise EPdf.Create('Invalid text encoding for form data');
end;

procedure ReadXmlValues(const Text: string; Values: TJSONObject; var Review: TQPdf;
  var Annotations: TQObj; Repairs: TJSONArray);
var
  Doc: TXMLDocument;
  Node, Section: TDOMNode;
  Budget: Integer;
  Marker: RawByteString;

  procedure Visit(Element: TDOMNode; const Prefix: string; Level: Integer);
  var
    Child: TDOMNode;
    Name, Part: string;
    Items: TJSONArray;
  begin
    if (Level > 64) or (Budget < 1) then raise EPdf.Create('XFDF field nesting exceeds its limit');
    Dec(Budget);
    if (Element.NodeType <> ELEMENT_NODE) or (XmlLocalName(Element) <> 'field') then Exit;
    Part := XmlAttribute(Element, 'name');
    Name := Part;
    if Prefix <> '' then Name := Prefix + '.' + Part;
    Items := TJSONArray.Create;
    try
      Child := Element.FirstChild;
      while Child <> nil do
      begin
        if Child.NodeType = ELEMENT_NODE then
          if XmlLocalName(Child) = 'value' then Items.Add(UTF8Encode(Child.TextContent))
          else if XmlLocalName(Child) = 'field' then Visit(Child, Name, Level + 1);
        Child := Child.NextSibling;
      end;
      if Items.Count = 1 then PutValue(Values, Name, Items.Items[0].Clone)
      else if Items.Count > 1 then PutValue(Values, Name, Items.Clone);
    finally
      Items.Free;
    end;
  end;

begin
  Doc := ReadBoundedXml(Text);
  try
    Node := Doc.DocumentElement;
    Budget := 10000;
    if (Node <> nil) and (XmlLocalName(Node) = 'xfdf') then
    begin
      Section := Node.FirstChild;
      while Section <> nil do
      begin
        if Section.NodeType = ELEMENT_NODE then
          case XmlLocalName(Section) of
            'fields':
              begin
                Node := Section.FirstChild;
                while Node <> nil do
                begin
                  Visit(Node, '', 0);
                  Node := Node.NextSibling;
                end;
              end;
            'annots':
              begin
                if Review = nil then
                begin
                  Review := TQPdf.Create;
                  Annotations := Review.NewArray;
                end;
                ReadXfdfAnnotations(Review, Section, Annotations, Repairs);
              end;
          end;
        Section := Section.NextSibling;
      end;
    end
    else if (Node <> nil) and (XmlLocalName(Node) = 'fields') then
    begin
      Node := Node.FirstChild;
      while Node <> nil do
      begin
        if Node.NodeType = ELEMENT_NODE then
        begin
          Marker := UTF8Encode(TDOMElement(Node).GetAttribute('xfdf:original'));
          if Marker = '' then Marker := UTF8Encode(Node.NodeName);
          PutValue(Values, Marker, TJSONString.Create(UTF8Encode(Node.TextContent)));
        end;
        Node := Node.NextSibling;
      end;
    end
    else raise EPdf.Create('Use an XFDF or form fields XML file');
  finally
    Doc.Free;
  end;
end;

procedure ReadFdfValues(const Data: TBytes; Values: TJSONObject; var Review: TQPdf;
  var Annotations: TQObj);
type
  TFdfObject = record
    Number, Generation, Offset: Integer;
  end;
var
  Pdf: TBytes;
  Q: TQPdf;
  Body, Candidate: TQObj;
  Objects: array of TFdfObject;
  Entry: TFdfObject;
  Used, Budget, I, Highest, Previous, At, Xref: Integer;
  Text, IndexData: RawByteString;
  Reader: TPdfProgramReader;
  Op: TPdfOperation;
  InsideObject: Boolean;
  Names: TStringList;

  function SmallInteger(const Token: TPdfToken; Lower, Upper: Integer): Integer;
  begin
    if (Token.Kind <> ptNumber) or (Token.Number < Lower) or (Token.Number > Upper) or
      (Frac(Token.Number) <> 0) then raise EPdf.Create('FDF contains an invalid object number');
    Result := Trunc(Token.Number);
  end;

  procedure Visit(Items: TQObj; const Prefix: string; Depth: Integer);
  var
    Field, V: TQObj;
    I, J: Integer;
    Part, Name: string;
    Content: TJSONArray;
  begin
    if Depth > 64 then raise EPdf.Create('FDF field nesting exceeds its limit');
    for I := 0 to Q.Count(Items) - 1 do
    begin
      Dec(Budget);
      if Budget < 0 then raise EPdf.Create('FDF field data exceeds its size limit');
      Field := Q.Item(Items, I);
      Part := Q.TextValue(Q.Key(Field, '/T'));
      Name := Part;
      if Prefix <> '' then Name := Prefix + '.' + Part;
      V := Q.Key(Field, '/V');
      if Q.IsArray(V) then
      begin
        if Q.Count(V) > MaxFields then raise EPdf.Create('FDF selection exceeds its size limit');
        Content := TJSONArray.Create;
        try
          for J := 0 to Q.Count(V) - 1 do Content.Add(Q.TextValue(Q.Item(V, J)));
          PutValue(Values, Name, Content.Clone);
        finally
          Content.Free;
        end;
      end
      else if Q.IsString(V) or Q.IsName(V) then PutValue(Values, Name, TJSONString.Create(Q.TextValue(V)));
      Visit(Q.Key(Field, '/Kids'), Name, Depth + 1);
    end;
  end;

  procedure Finish;
  begin
    if not Q.IsDict(Body) then raise EPdf.Create('The file has no FDF data dictionary');
    Budget := 10000;
    Visit(Q.Key(Body, '/Fields'), '', 0);
    Annotations := Q.Key(Body, '/Annots');
    if Q.Count(Annotations) > 0 then
    begin
      Review := Q;
      Q := nil;
    end
    else Annotations := 0;
  end;

begin
  // FDF catalogues do not have page trees. Give qpdf a valid empty PDF catalogue
  // and cross-reference table, then resolve the original FDF dictionary through it.
  Text := BytesString(Data);
  Text[2] := 'P';
  Text[3] := 'D';
  Text[4] := 'F';
  Q := nil;
  Body := 0;
  try
    try
      Q := TQPdf.Create(StringBytes(Text), '');
      Body := Q.Key(Q.Root, '/FDF');
      if not Q.IsDict(Body) then Body := 0;
    except
      on E: EPdf do Body := 0;
    end;
    if Body <> 0 then
    begin
      Finish;
      Exit;
    end;
  finally
    Q.Free;
  end;
  Objects := nil;
  Used := 0;
  Highest := 0;
  Previous := 0;
  At := Length(Text);
  InsideObject := False;
  Reader := TPdfProgramReader.Create(Text);
  Names := TStringList.Create;
  try
    Names.Sorted := True;
    while Reader.Next(Op) do
    begin
      if not InsideObject and ((Op.Name = 'xref') or (Op.Name = 'trailer') or (Op.Name = 'startxref')) then
      begin
        At := Op.First - 1;
        Break;
      end;
      if Op.Name = 'stream' then
      begin
        if not InsideObject then raise EPdf.Create('An FDF stream is missing its object');
        Reader.SkipObjectStream(Op);
      end;
      if Op.Name = 'obj' then
      begin
        if InsideObject or (Used >= 10000) or (Length(Op.Args) <> 2) then
          raise EPdf.Create('FDF objects exceed the file structure limit');
        Entry.Number := SmallInteger(Op.Args[0], 1, 1000000);
        Entry.Generation := SmallInteger(Op.Args[1], 0, 65534);
        Entry.Offset := Op.First - 1;
        if Names.IndexOf(IntToStr(Entry.Number)) >= 0 then raise EPdf.Create('Duplicate FDF object');
        Names.Add(IntToStr(Entry.Number));
        if Used = Length(Objects) then SetLength(Objects, Max(32, 2 * Used));
        Objects[Used] := Entry;
        Inc(Used);
        Highest := Max(Highest, Entry.Number);
        InsideObject := True;
      end
      else if Op.Name = 'endobj' then
      begin
        if not InsideObject then raise EPdf.Create('FDF contains an unmatched object boundary');
        InsideObject := False;
        Previous := Op.After - 1;
      end;
    end;
    if InsideObject or (Used = 0) or (Previous > At) then raise EPdf.Create('FDF contains no complete objects');
  finally
    Reader.Free;
    Names.Free;
  end;
  Text := Copy(Text, 1, At) + #10;
  At := Length(Text);
  Text := Text + IntToStr(Highest + 1) + ' 0 obj << /Type /Pages /Count 0 /Kids [] >> endobj'#10;
  Xref := Length(Text);
  Text := Text + IntToStr(Highest + 2) + ' 0 obj << /Type /Catalog /Pages ' + IntToStr(Highest + 1) + ' 0 R >> endobj'#10;
  IndexData := 'xref'#10'0 1'#10'0000000000 65535 f '#10 + IntToStr(Highest + 1) + ' 2'#10 +
    Format('%.10d 00000 n ', [At]) + #10 + Format('%.10d 00000 n ', [Xref]) + #10;
  for I := 0 to Used - 1 do
  begin
    Entry := Objects[I];
    IndexData := IndexData + IntToStr(Entry.Number) + ' 1'#10 +
      Format('%.10d %.5d n ', [Entry.Offset, Entry.Generation]) + #10;
  end;
  Pdf := StringBytes(Text + IndexData + 'trailer'#10'<< /Size ' + IntToStr(Highest + 3) +
    ' /Root ' + IntToStr(Highest + 2) + ' 0 R >>'#10'startxref'#10 + IntToStr(Length(Text)) + #10'%%EOF'#10);
  Q := TQPdf.Create(Pdf, '');
  try
    Body := 0;
    for I := 0 to Used - 1 do
    begin
      Entry := Objects[I];
      Candidate := Q.Key(qpdf_get_object_by_id(Q.Handle, Entry.Number, Entry.Generation), '/FDF');
      if not Q.IsDict(Candidate) then Continue;
      if Body <> 0 then raise EPdf.Create('FDF has more than one data catalogue');
      Body := Candidate;
    end;
    Finish;
  finally
    Q.Free;
  end;
end;

procedure ReadTabular(const Text: string; Values: TJSONObject);
var
  Head, Row: TStringList;
  At, I: Integer;
  Sep: Char;
  Quoted: Boolean;

  function Cell: string;
  var
    First: Integer;
    Probe: string;
  begin
    Result := '';
    if (At <= Length(Text)) and (Text[At] = '"') then
    begin
      Inc(At);
      First := At;
      repeat
        At := System.Pos('"', Text, At);
        if At = 0 then raise EPdf.Create('Unterminated quoted value in form data');
        Result := Result + Copy(Text, First, At - First);
        Inc(At);
        if (At > Length(Text)) or (Text[At] <> '"') then Break;
        Result := Result + '"';
        Inc(At);
        First := At;
      until False;
      if (At <= Length(Text)) and not (Text[At] in [Sep, #13, #10]) then
        raise EPdf.Create('Unexpected text after a quoted form value');
    end
    else
    begin
      First := At;
      while (At <= Length(Text)) and not (Text[At] in [Sep, #13, #10]) do Inc(At);
      Result := Copy(Text, First, At - First);
    end;
    if (Length(Result) > 1) and (Result[1] = '''') then
    begin
      Probe := TrimLeft(Copy(Result, 2, MaxInt));
      if (Probe <> '') and (Probe[1] in ['=', '@', '+', '-', '''']) then Delete(Result, 1, 1);
    end;
  end;

  procedure Line(Dest: TStrings);
  begin
    repeat
      if Dest.Count >= MaxFields then raise EPdf.Create('Form data exceeds the field limit');
      Dest.Add(Cell);
      if (At > Length(Text)) or (Text[At] <> Sep) then Break;
      Inc(At);
    until False;
    if (At <= Length(Text)) and (Text[At] = #13) then Inc(At);
    if (At <= Length(Text)) and (Text[At] = #10) then Inc(At);
  end;

begin
  Quoted := False;
  Sep := ',';
  for I := 1 to Length(Text) do
  begin
    if Text[I] = '"' then Quoted := not Quoted;
    if Quoted then Continue;
    if Text[I] = #9 then
    begin
      Sep := #9;
      Break;
    end;
    if Text[I] in [#10, #13] then Break;
  end;
  Head := TStringList.Create;
  Row := TStringList.Create;
  try
    At := 1;
    Line(Head);
    if At > Length(Text) then raise EPdf.Create('Form data needs a header and one row of values');
    Line(Row);
    if (Head.Count <> Row.Count) or (Trim(Copy(Text, At, MaxInt)) <> '') then
      raise EPdf.Create('Form data needs one value per field and a single data row');
    for I := 0 to Head.Count - 1 do PutValue(Values, Head[I], TJSONString.Create(Row[I]));
  finally
    Row.Free;
    Head.Free;
  end;
end;

function ReadFormFile(const Data: TBytes; out Review: TQPdf; out Annotations: TQObj;
  Repairs: TJSONArray): TJSONObject;
var
  Text, Probe: string;
begin
  if (Length(Data) = 0) or (Length(Data) > MaxProtocolBytes) then
    raise EPdf.Create('Form data is empty or exceeds the size limit');
  Review := nil;
  Annotations := 0;
  Result := TJSONObject.Create;
  try
    if (Length(Data) > 8) and (Data[0] = Ord('%')) and (Data[1] = Ord('F')) and
      (Data[2] = Ord('D')) and (Data[3] = Ord('F')) then ReadFdfValues(Data, Result, Review, Annotations)
    else
    begin
      Text := FormDataText(Data);
      Probe := TrimLeft(Text);
      if (Probe <> '') and (Probe[1] = '<') then ReadXmlValues(Text, Result, Review, Annotations, Repairs)
      else ReadTabular(Text, Result);
    end;
  except
    Result.Free;
    FreeAndNil(Review);
    raise;
  end;
end;

end.
