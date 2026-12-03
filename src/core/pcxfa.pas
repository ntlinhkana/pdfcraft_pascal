unit pcxfa;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase, pcdocument;

const
  MaxXfaData = 16 * 1024 * 1024;

function ExportXfaData(Doc: TPdfDocument; AsPackage: Boolean; const PdfName: string; out Recovered: Boolean): TBytes;
function TryImportXfaData(Doc: TPdfDocument; const Data: TBytes; out Changed: TBytes;
  out Elements: Integer): Boolean;

implementation

uses Classes, DOM, XMLRead, pcxml, pcqpdf, pcqpdfapi;

const
  XfaDataNamespace = 'http://www.xfa.org/schema/xfa-data/1.0/';
  XdpNamespace = 'http://ns.adobe.com/xdp/';
  XdpPdfNamespace = 'http://ns.adobe.com/xdp/pdf/';
  XmlHeading = '<?xml version="1.0" encoding="UTF-8"?>'#10;
  MaxXdp = 64 * 1024 * 1024;

type
  TXfaPackets = class
  private
    FObjects: TQPdf;
    FForm, FXfa: TQObj;
    FDataPosition, FPostamble: Integer;
    FXml: TXMLDocument;
    FDatasets: TDOMElement;
    FRecovered: Boolean;
    procedure ReadPackets;
  public
    constructor Create(Doc: TPdfDocument);
    destructor Destroy; override;
    function Datasets: TDOMElement;
    function ReplaceData(Source: TDOMElement; UseChildren: Boolean; out Count: Integer): TBytes;
  end;

function Child(Node: TDOMNode; const Local: DOMString): TDOMElement;
var
  Item: TDOMNode;
begin
  Item := Node.FirstChild;
  while Item <> nil do
  begin
    if (Item.NodeType = ELEMENT_NODE) and ((Local = '') or (XmlLocalName(Item) = Local)) then Exit(TDOMElement(Item));
    Item := Item.NextSibling;
  end;
  Result := nil;
end;

function UniqueChild(Node: TDOMNode; const Local: DOMString): TDOMElement;
var
  Item: TDOMNode;
begin
  Result := nil;
  Item := Node.FirstChild;
  while Item <> nil do
  begin
    if (Item.NodeType = ELEMENT_NODE) and (XmlLocalName(Item) = Local) then
    begin
      if Result <> nil then raise EPdf.Create('XFA XML contains more than one ' + UTF8Encode(Local) + ' element');
      Result := TDOMElement(Item);
    end;
    Item := Item.NextSibling;
  end;
end;

function FindDatasets(Root: TDOMElement): TDOMElement;
begin
  Result := nil;
  case XmlLocalName(Root) of
    'datasets': Result := Root;
    'xdp': Result := UniqueChild(Root, 'datasets');
  end;
end;

function Standalone(Node: TDOMElement; ByteLimit: SizeInt): RawByteString;
var
  Doc: TXMLDocument;
begin
  Doc := TXMLDocument.Create;
  try
    Doc.AppendChild(ImportXmlElement(Doc, Node));
    Result := SerializeXml(Doc, ByteLimit);
  finally
    Doc.Free;
  end;
end;

function EscapeBareAmpersands(const Text: RawByteString; Limit: SizeInt): RawByteString;
var
  Buffer: TMemoryStream;
  I, Next, Start, RefEnd: SizeInt;
  Ref: RawByteString;
  ValidRef: Boolean;

  procedure CopyThrough(Last: SizeInt);
  begin
    if Last < Start then Exit;
    if Buffer.Size + Last - Start + 1 > Limit then raise EPdf.Create('Recovered XFA packet exceeds its byte limit');
    Buffer.WriteBuffer(Text[Start], Last - Start + 1);
    Start := Last + 1;
  end;

begin
  Result := Text;
  if (Pos('&', Text) = 0) or (Pos(#0, Text) > 0) then Exit;
  Buffer := TMemoryStream.Create;
  try
    I := 1;
    Start := I;
    while I <= Length(Text) do
    begin
      if Text[I] = '<' then
      begin
        if Copy(Text, I, 4) = '<!--' then Ref := '-->'
        else if Copy(Text, I, 9) = '<![CDATA[' then Ref := ']]>'
        else if Copy(Text, I, 2) = '<?' then Ref := '?>'
        else Ref := '';
        if Ref <> '' then
        begin
          Next := Pos(Ref, Text, I + 2);
          if Next = 0 then Break;
          I := Next + Length(Ref);
          Continue;
        end;
      end;
      if Text[I] = '&' then
      begin
        RefEnd := I + 1;
        while (RefEnd <= Length(Text)) and (RefEnd <= I + 16) and
          (Text[RefEnd] in ['0'..'9', 'A'..'Z', 'a'..'z', '#']) do Inc(RefEnd);
        ValidRef := (RefEnd <= Length(Text)) and (Text[RefEnd] = ';');
        if ValidRef then
        begin
          Ref := Copy(Text, I + 1, RefEnd - I - 1);
          ValidRef := (Ref = 'amp') or (Ref = 'apos') or (Ref = 'quot') or (Ref = 'lt') or (Ref = 'gt');
          if not ValidRef and (Length(Ref) >= 2) and (Ref[1] = '#') then
          begin
            Next := 2;
            if Ref[2] = 'x' then Inc(Next);
            ValidRef := Next <= Length(Ref);
            while ValidRef and (Next <= Length(Ref)) do
            begin
              if Ref[2] = 'x' then ValidRef := Ref[Next] in ['0'..'9', 'a'..'f', 'A'..'F']
              else ValidRef := Ref[Next] in ['0'..'9'];
              Inc(Next);
            end;
          end;
        end;
        if not ValidRef then
        begin
          CopyThrough(I);
          Buffer.WriteBuffer('amp;'[1], 4);
        end;
      end;
      Inc(I);
    end;
    if Buffer.Size = 0 then Exit;
    CopyThrough(Length(Text));
    SetString(Result, PAnsiChar(Buffer.Memory), Buffer.Size);
  finally
    Buffer.Free;
  end;
end;

procedure TXfaPackets.ReadPackets;
var
  I, Count: Integer;
  Packet: TQObj;
  Name: string;
  Raw: RawByteString;

  function ReadPacket(const Value: RawByteString; Limit: SizeInt): TXMLDocument;
  var
    Recovered: RawByteString;
  begin
    try
      Result := ReadBoundedXml(Value, Limit);
    except
      on E: EXMLReadError do
      begin
        Recovered := EscapeBareAmpersands(Value, Limit);
        if Recovered = Value then raise;
        Result := ReadBoundedXml(Recovered, Limit);
        FRecovered := True;
      end;
    end;
  end;

begin
  FForm := FObjects.Key(FObjects.Root, '/AcroForm');
  FXfa := FObjects.Key(FForm, '/XFA');
  if not FObjects.IsArray(FXfa) and not FObjects.IsStream(FXfa) then raise EPdf.Create('This document has no readable XFA packets');
  FDataPosition := -1;
  FPostamble := -1;
  if FObjects.IsStream(FXfa) then
  begin
    Raw := FObjects.DecodedStream(FXfa, MaxXdp);
    FXml := ReadPacket(Raw, MaxXdp);
    FDatasets := FindDatasets(FXml.DocumentElement);
    if (FDatasets = nil) and (XmlLocalName(FXml.DocumentElement) <> 'xdp') and
      (XmlLocalName(FXml.DocumentElement) <> 'template') then
      raise EPdf.Create('The XFA stream does not contain an XDP or template packet');
    Exit;
  end;
  Count := FObjects.Count(FXfa);
  if Odd(Count) or (Count > 8192) then raise EPdf.Create('XFA has an invalid packet list');
  I := 0;
  while I < Count do
  begin
    Packet := FObjects.Item(FXfa, I + 1);
    Name := FObjects.TextValue(FObjects.Item(FXfa, I));
    if (Name = '') or not FObjects.IsStream(Packet) then raise EPdf.Create('XFA has an invalid packet entry');
    if Name = 'datasets' then
    begin
      if FDataPosition >= 0 then raise EPdf.Create('XFA has more than one datasets packet');
      FDataPosition := I + 1;
      Raw := FObjects.DecodedStream(Packet, MaxXfaData);
      FXml := ReadPacket(Raw, MaxXfaData);
      FDatasets := FindDatasets(FXml.DocumentElement);
      if FDatasets = nil then raise EPdf.Create('The XFA datasets packet has no datasets element');
    end
    else if (Name = 'postamble') or (Copy(Name, 1, 2) = '</') then FPostamble := I;
    Inc(I, 2);
  end;
end;

constructor TXfaPackets.Create(Doc: TPdfDocument);
begin
  inherited Create;
  FObjects := Doc.OpenObjects;
  ReadPackets;
end;

destructor TXfaPackets.Destroy;
begin
  FXml.Free;
  FObjects.Free;
  inherited Destroy;
end;

function TXfaPackets.Datasets: TDOMElement;
var
  Envelope, Root, D: TDOMElement;
  Detached: TDOMNode;
begin
  if FDatasets <> nil then Exit(FDatasets);
  if FXml = nil then FXml := TXMLDocument.Create;
  Root := FXml.DocumentElement;
  if (Root <> nil) and (XmlLocalName(Root) = 'template') then
  begin
    Envelope := FXml.CreateElement('xdp:xdp');
    Envelope.SetAttribute('xmlns:xdp', XdpNamespace);
    Detached := FXml.RemoveChild(Root);
    Envelope.AppendChild(Detached);
    FXml.AppendChild(Envelope);
    Root := Envelope;
  end;
  FDatasets := FXml.CreateElement('xfa:datasets');
  FDatasets.SetAttribute('xmlns:xfa', XfaDataNamespace);
  if Root = nil then FXml.AppendChild(FDatasets) else Root.AppendChild(FDatasets);
  D := FXml.CreateElement('xfa:data');
  FDatasets.AppendChild(D);
  Result := FDatasets;
end;

function CountElements(Node: TDOMNode; Depth: Integer; var Budget: Integer): Integer;
var
  Item: TDOMNode;
begin
  if (Depth > 64) or (Budget < 1) then raise EPdf.Create('XFA data exceeds its element or nesting limit');
  Dec(Budget);
  Result := 1;
  Item := Node.FirstChild;
  while Item <> nil do
  begin
    if Item.NodeType = ELEMENT_NODE then Inc(Result, CountElements(Item, Depth + 1, Budget));
    Item := Item.NextSibling;
  end;
end;

function TXfaPackets.ReplaceData(Source: TDOMElement; UseChildren: Boolean; out Count: Integer): TBytes;
var
  Data, Dest, Expected: TDOMElement;
  Node: TDOMNode;
  Prefix: DOMString;
  I, Budget, At: Integer;
  Packet: RawByteString;
  Wrapped: TXMLDocument;
  Stream, Updated: TQObj;

  procedure AddData(Item: TDOMElement);
  begin
    Inc(Count, CountElements(Item, 1, Budget));
    Data.AppendChild(ImportXmlElement(FXml, Item));
  end;

begin
  Budget := 100000;
  Count := 0;
  Dest := Datasets;
  Data := UniqueChild(Dest, 'data');
  Expected := nil;
  if Data <> nil then Expected := Child(Data, '');
  if not UseChildren and (Expected <> nil) and (XmlLocalName(Source) <> XmlLocalName(Expected)) then
    raise EPdf.Create(UTF8String('XFA data must start with the form’s ') + UTF8Encode(XmlLocalName(Expected)) + ' element');
  if Data = nil then
  begin
    At := Pos(':', Dest.NodeName);
    Prefix := '';
    if At > 0 then Prefix := Copy(Dest.NodeName, 1, At);
    Data := FXml.CreateElement(Prefix + 'data');
    Dest.AppendChild(Data);
  end;
  while Data.FirstChild <> nil do Data.RemoveChild(Data.FirstChild).Free;
  if UseChildren then
  begin
    Node := Source.FirstChild;
    while Node <> nil do
    begin
      if Node.NodeType = ELEMENT_NODE then AddData(TDOMElement(Node));
      Node := Node.NextSibling;
    end;
  end
  else AddData(Source);
  if FObjects.IsArray(FXfa) then
  begin
    Packet := Standalone(Dest, MaxXfaData);
    Wrapped := ReadBoundedXml(Packet, MaxXfaData);
  end
  else
  begin
    Packet := SerializeXml(FXml, MaxXdp);
    Wrapped := ReadBoundedXml(Packet, MaxXdp);
  end;
  try
    if (FindDatasets(Wrapped.DocumentElement) = nil) or
      (UniqueChild(FindDatasets(Wrapped.DocumentElement), 'data') = nil) then
      raise EPdf.Create('XFA data could not be verified after writing');
  finally
    Wrapped.Free;
  end;
  Stream := FObjects.NewStream(Packet);
  if FObjects.IsStream(FXfa) then FObjects.Put(FForm, '/XFA', Stream)
  else if FDataPosition >= 0 then qpdf_oh_set_array_item(FObjects.Handle, FXfa, FDataPosition, Stream)
  else
  begin
    Updated := FObjects.NewArray;
    At := FPostamble;
    if At < 0 then At := FObjects.Count(FXfa);
    for I := 0 to FObjects.Count(FXfa) do
    begin
      if I = At then
      begin
        FObjects.Add(Updated, FObjects.NewText('datasets'));
        FObjects.Add(Updated, Stream);
      end;
      if I < FObjects.Count(FXfa) then FObjects.Add(Updated, FObjects.Item(FXfa, I));
    end;
    FObjects.Put(FForm, '/XFA', Updated);
  end;
  FObjects.Check('Write XFA datasets');
  Result := FObjects.Edited;
end;

function ExportXfaData(Doc: TPdfDocument; AsPackage: Boolean; const PdfName: string; out Recovered: Boolean): TBytes;
var
  Packets: TXfaPackets;
  Datasets, Data, Root: TDOMElement;
  Sibling: TDOMNode;
  Text, Raw: RawByteString;
begin
  Doc.Require(pcCopy);
  Packets := TXfaPackets.Create(Doc);
  try
    Recovered := Packets.FRecovered;
    Datasets := Packets.Datasets;
    if AsPackage then
    begin
      Raw := Standalone(Datasets, MaxXfaData);
      if Copy(Raw, 1, 5) = '<?xml' then Delete(Raw, 1, Pos('?>', Raw) + 1);
      Text := XmlHeading + '<xdp:xdp xmlns:xdp="' + XdpNamespace + '">'#10 + Raw + #10 +
        RawByteString('<pdf xmlns="' + XdpPdfNamespace + '" href="') + XmlEscape(PdfName, True) +
        '"/>'#10'</xdp:xdp>'#10;
    end
    else
    begin
      Data := UniqueChild(Datasets, 'data');
      Root := Datasets;
      if Data <> nil then
      begin
        Root := Data;
        Data := Child(Data, '');
        if Data <> nil then
        begin
          Sibling := Data.NextSibling;
          while (Sibling <> nil) and (Sibling.NodeType <> ELEMENT_NODE) do Sibling := Sibling.NextSibling;
          if Sibling = nil then Root := Data;
        end;
      end;
      Text := Standalone(Root, MaxXfaData);
    end;
    if Length(Text) > MaxXfaData then raise EPdf.Create('XFA data exceeds the export size limit');
    Result := StringBytes(Text);
  finally
    Packets.Free;
  end;
end;

function TryImportXfaData(Doc: TPdfDocument; const Data: TBytes; out Changed: TBytes;
  out Elements: Integer): Boolean;
var
  Packets: TXfaPackets;
  Xml: TXMLDocument;
  Source: TDOMElement;
  UseChildren: Boolean;
  Prefix: RawByteString;
begin
  Changed := nil;
  Elements := 0;
  Prefix := BytesString(Copy(Data, 0, 512));
  if Copy(Prefix, 1, 3) = #$EF#$BB#$BF then Delete(Prefix, 1, 3);
  if (Copy(Prefix, 1, 2) <> #$FF#$FE) and (Copy(Prefix, 1, 2) <> #$FE#$FF) and
    (Copy(Prefix, 1, 2) <> #0'<') and (Copy(TrimLeft(Prefix), 1, 1) <> '<') then Exit(False);
  Xml := ReadBoundedXml(BytesString(Data), MaxXfaData);
  try
    Source := Xml.DocumentElement;
    UseChildren := False;
    case XmlLocalName(Source) of
      'xdp', 'datasets':
        begin
          Source := FindDatasets(Source);
          if Source = nil then raise EPdf.Create('XDP contains no XFA datasets');
          Source := UniqueChild(Source, 'data');
          if Source = nil then raise EPdf.Create('XFA datasets contain no data element');
          UseChildren := True;
        end;
      'data': UseChildren := (Source.NodeName = 'xfa:data') or (Source.NamespaceURI = XfaDataNamespace) or
        (Source.LookupNamespaceURI(Source.Prefix) = XfaDataNamespace);
      'xfdf', 'fields': Exit(False);
      'template', 'config': raise EPdf.Create('Select an XFA data XML file or XDP package');
    end;
    Doc.Require(pcForm);
    Packets := TXfaPackets.Create(Doc);
    try
      Changed := Packets.ReplaceData(Source, UseChildren, Elements);
      Result := True;
    finally
      Packets.Free;
    end;
  finally
    Xml.Free;
  end;
end;

end.
