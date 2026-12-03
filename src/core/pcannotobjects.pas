unit pcannotobjects;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses pcbase, pcqpdf, pcqpdfapi;

type
  TAnnotationObjectBudget = record
    Values: Integer;
    Bytes: SizeInt;
  end;

function AnnotationObjectBudget: TAnnotationObjectBudget;
function CopyAnnotationObject(Source, Target: TQPdf; Value: TQObj; var Budget: TAnnotationObjectBudget): TQObj;
function EncodeAnnotationAppearance(Q: TQPdf; Annot: TQObj; Limit: SizeInt): RawByteString;
function DecodeAnnotationAppearance(Q: TQPdf; const Encoded: RawByteString;
  var Budget: TAnnotationObjectBudget): TQObj;

implementation

uses Classes, SysUtils, Math, DOM, Base64, pcxml;

function AnnotationObjectBudget: TAnnotationObjectBudget;
begin
  Result.Values := 100000;
  Result.Bytes := MaxProtocolBytes;
end;

procedure Charge(var Budget: TAnnotationObjectBudget; Bytes, Depth: Integer);
begin
  Dec(Budget.Values);
  Dec(Budget.Bytes, Bytes);
  if (Budget.Values < 0) or (Budget.Bytes < 0) or (Depth > 64) then
    raise EPdf.Create('Annotation data exceeds its size or nesting limit');
end;

procedure CheckDictionary(Q: TQPdf; Dict: TQObj; IsStream: Boolean);
var
  Kind: string;
begin
  Kind := Q.NameValue(Q.Key(Dict, '/Type'));
  if (Kind = '/Page') or (Kind = '/Pages') or (Kind = '/Catalog') or (Kind = '/Annot') or
    (Kind = '/Action') or (Kind = '/Filespec') or (Kind = '/EmbeddedFile') or
    Q.Has(Dict, '/JS') or Q.Has(Dict, '/AA') or Q.Has(Dict, '/Launch') or
    (IsStream and (Q.Has(Dict, '/F') or Q.Has(Dict, '/FFilter') or Q.Has(Dict, '/FDecodeParms'))) then
    raise EPdf.Create('Annotation data refers to another document object, action or external stream');
end;

function RawString(Q: TQPdf; Value: TQObj): RawByteString;
var
  P: PAnsiChar;
  N: SizeUInt;
begin
  P := qpdf_oh_get_binary_string_value(Q.Handle, Value, @N);
  if (P = nil) or (N > MaxProtocolBytes) then raise EPdf.Create('Annotation string exceeds its limit');
  SetString(Result, P, N);
end;

function ReadAppearanceStream(Q: TQPdf; Value: TQObj; Limit: SizeInt): RawByteString;
var
  Dict, LengthRef: TQObj;
begin
  Dict := qpdf_oh_get_dict(Q.Handle, Value);
  LengthRef := Q.Key(Dict, '/Length');
  if (Limit < 0) or (Q.IsNumber(LengthRef) and (Q.IntegerValue(LengthRef) > Limit)) then
    raise EPdf.Create('Annotation stream exceeds its limit');
  Result := Q.RawStream(Value);
  if Length(Result) > Limit then raise EPdf.Create('Annotation stream exceeds its limit');
end;

procedure SetStream(Q: TQPdf; Stream, Dict: TQObj; const Data: RawByteString);
var
  Filter, Params: TQObj;
begin
  Filter := Q.Key(Dict, '/Filter');
  Params := Q.Key(Dict, '/DecodeParms');
  if Filter = 0 then Filter := qpdf_oh_new_null(Q.Handle);
  if Params = 0 then Params := qpdf_oh_new_null(Q.Handle);
  qpdf_oh_replace_stream_data(Q.Handle, Stream, PByte(Pointer(Data)), Length(Data), Filter, Params);
  Q.Check('Write annotation appearance stream');
end;

function CopyAnnotationObject(Source, Target: TQPdf; Value: TQObj; var Budget: TAnnotationObjectBudget): TQObj;
var
  Path: array[0..64] of TQObj;

  function CopyValue(Obj: TQObj; Depth: Integer): TQObj;
  var
    Dict, TargetDict: TQObj;
    Key: string;
    Bytes: RawByteString;
    I: Integer;
    IsStream: Boolean;
  begin
    Charge(Budget, 16, Depth);
    if Source.ObjId(Obj) > 0 then
      for I := 0 to Depth - 1 do
        if Source.SameObject(Path[I], Obj) then Exit(qpdf_oh_new_null(Target.Handle));
    Path[Depth] := Obj;
    if Source.IsString(Obj) then
    begin
      Bytes := RawString(Source, Obj);
      Charge(Budget, Length(Bytes), Depth);
      Exit(qpdf_oh_new_binary_string(Target.Handle, PAnsiChar(Bytes), Length(Bytes)));
    end;
    if Source.IsName(Obj) then Exit(Target.NewName(Source.NameValue(Obj)));
    if Source.IsNumber(Obj) then
    begin
      if qpdf_oh_is_integer(Source.Handle, Obj) <> 0 then Exit(Target.NewInt(Source.IntegerValue(Obj)));
      Exit(Target.NewNumber(Source.NumberValue(Obj)));
    end;
    if (Obj <> 0) and (qpdf_oh_is_bool(Source.Handle, Obj) <> 0) then
      Exit(qpdf_oh_new_bool(Target.Handle, qpdf_oh_get_bool_value(Source.Handle, Obj)));
    if Source.IsArray(Obj) then
    begin
      if Source.Count(Obj) > Budget.Values then raise EPdf.Create('Annotation array exceeds its size limit');
      Result := Target.NewArray;
      for I := 0 to Source.Count(Obj) - 1 do Target.Add(Result, CopyValue(Source.Item(Obj, I), Depth + 1));
      Exit;
    end;
    IsStream := Source.IsStream(Obj);
    if not IsStream and not Source.IsDict(Obj) then Exit(qpdf_oh_new_null(Target.Handle));
    Dict := Obj;
    if IsStream then Dict := qpdf_oh_get_dict(Source.Handle, Obj);
    CheckDictionary(Source, Dict, IsStream);
    if IsStream then
    begin
      Bytes := ReadAppearanceStream(Source, Obj, Budget.Bytes);
      Charge(Budget, Length(Bytes), Depth);
      Result := Target.NewStream('');
      TargetDict := qpdf_oh_get_dict(Target.Handle, Result);
    end
    else
    begin
      Result := Target.NewDict;
      TargetDict := Result;
    end;
    for Key in Source.Keys(Dict) do
      if not (IsStream and (Key = '/Length')) then
      begin
        Charge(Budget, Length(Key), Depth);
        Target.Put(TargetDict, Key, CopyValue(Source.Key(Dict, Key), Depth + 1));
      end;
    if IsStream then SetStream(Target, Result, TargetDict, Bytes);
  end;

begin
  Result := CopyValue(Value, 0);
end;

function ToHex(const Data: RawByteString): RawByteString;
const
  Digits = '0123456789ABCDEF';
var
  I: Integer;
begin
  SetLength(Result, 2 * Length(Data));
  for I := 1 to Length(Data) do
  begin
    Result[I * 2 - 1] := Digits[(Ord(Data[I]) shr 4) + 1];
    Result[I * 2] := Digits[(Ord(Data[I]) and 15) + 1];
  end;
end;

function RemoveSpace(const Data: RawByteString): RawByteString;
var
  C: Char;
  Used: Integer;
begin
  SetLength(Result, Length(Data));
  Used := 0;
  for C in Data do
    if not (C in [' ', #9, #10, #13]) then
    begin
      Inc(Used);
      Result[Used] := C;
    end;
  SetLength(Result, Used);
end;

function FromHex(const Data: RawByteString): RawByteString;
var
  Digits: RawByteString;
  I: Integer;

  function Hex(C: Char): Byte;
  begin
    case C of
      '0'..'9': Result := Ord(C) - Ord('0');
      'a'..'f': Result := Ord(C) - Ord('a') + 10;
      'A'..'F': Result := Ord(C) - Ord('A') + 10;
      else raise EPdf.Create('Invalid hexadecimal annotation data');
    end;
  end;

begin
  Digits := RemoveSpace(Data);
  if Odd(Length(Digits)) then raise EPdf.Create('Hexadecimal annotation data needs two digits per byte');
  SetLength(Result, Length(Digits) div 2);
  for I := 1 to Length(Result) do Result[I] := Char((Hex(Digits[I * 2 - 1]) shl 4) or Hex(Digits[I * 2]));
end;

function EncodeAnnotationAppearance(Q: TQPdf; Annot: TQObj; Limit: SizeInt): RawByteString;
var
  Buffer: TMemoryStream;
  AP, Appearance, Value: TQObj;
  Key, State: string;
  Xml: RawByteString;
  Budget: TAnnotationObjectBudget;
  Path: array[0..64] of TQObj;

  procedure Write(const Text: RawByteString);
  begin
    if Buffer.Size + Length(Text) > Limit then raise EPdf.Create('Annotation appearance exceeds the export size limit');
    if Text <> '' then Buffer.WriteBuffer(Text[1], Length(Text));
  end;

  procedure Encode(Obj: TQObj; const Name: string; Depth: Integer);
  var
    Attr, Bytes, Tag: RawByteString;
    Dict: TQObj;
    K: string;
    I: Integer;
    IsStream: Boolean;
  begin
    Charge(Budget, 12, Depth);
    Attr := '';
    if Name <> '' then Attr := ' KEY="' + XmlEscape(Copy(Name, 2, MaxInt), True) + '"';
    if Q.ObjId(Obj) > 0 then
      for I := 0 to Depth - 1 do
        if Q.SameObject(Path[I], Obj) then
        begin
          Write('<NULL' + Attr + '/>');
          Exit;
        end;
    Path[Depth] := Obj;
    if Q.IsNumber(Obj) then
    begin
      if qpdf_oh_is_integer(Q.Handle, Obj) <> 0 then
        Write('<INT' + Attr + ' VAL="' + IntToStr(Q.IntegerValue(Obj)) + '"/>')
      else Write('<FIXED' + Attr + ' VAL="' + PdfNumber(Q.NumberValue(Obj)) + '"/>');
    end
    else if Q.IsName(Obj) then
      Write('<NAME' + Attr + ' VAL="' + XmlEscape(Q.TextValue(Obj), True) + '"/>')
    else if Q.IsString(Obj) then
      Write('<STRING' + Attr + ' ENCODING="HEX" VAL="' + ToHex(RawString(Q, Obj)) + '"/>')
    else if (Obj <> 0) and (qpdf_oh_is_bool(Q.Handle, Obj) <> 0) then
    begin
      if qpdf_oh_get_bool_value(Q.Handle, Obj) <> 0 then Bytes := 'true' else Bytes := 'false';
      Write('<BOOL' + Attr + ' VAL="' + Bytes + '"/>');
    end
    else if Q.IsArray(Obj) then
    begin
      if Q.Count(Obj) > Budget.Values then raise EPdf.Create('Annotation array exceeds its size limit');
      Write('<ARRAY' + Attr + '>');
      for I := 0 to Q.Count(Obj) - 1 do Encode(Q.Item(Obj, I), '', Depth + 1);
      Write('</ARRAY>');
    end
    else if Q.IsDict(Obj) or Q.IsStream(Obj) then
    begin
      IsStream := Q.IsStream(Obj);
      Dict := Obj;
      Tag := 'DICT';
      if IsStream then
      begin
        Dict := qpdf_oh_get_dict(Q.Handle, Obj);
        Tag := 'STREAM';
      end;
      CheckDictionary(Q, Dict, IsStream);
      Write('<' + Tag + Attr + '>');
      for K in Q.Keys(Dict) do
        if not (IsStream and (K = '/Length')) then Encode(Q.Key(Dict, K), K, Depth + 1);
      if IsStream then
      begin
        Bytes := ReadAppearanceStream(Q, Obj, (Limit - Buffer.Size) div 2);
        Write('<DATA MODE="RAW" ENCODING="HEX">' + ToHex(Bytes) + '</DATA>');
      end;
      Write('</' + Tag + '>');
    end
    else Write('<NULL' + Attr + '/>');
  end;

begin
  Result := '';
  AP := Q.Key(Annot, '/AP');
  if not Q.IsDict(AP) then Exit;
  Appearance := Q.NewDict;
  State := Q.NameValue(Q.Key(Annot, '/AS'));
  for Key in TStringArray.Create('/N', '/R', '/D') do
  begin
    Value := Q.Key(AP, Key);
    if Q.IsDict(Value) and (State <> '') then Value := Q.Key(Value, State);
    if not Q.IsStream(Value) then
    begin
      if Key = '/N' then raise EPdf.Create('The annotation appearance has no normal stream');
      Continue;
    end;
    Q.Put(Appearance, Key, Value);
  end;
  Budget := AnnotationObjectBudget;
  Buffer := TMemoryStream.Create;
  try
    Encode(Appearance, '/AP', 0);
    SetString(Xml, PAnsiChar(Buffer.Memory), Buffer.Size);
    Result := EncodeStringBase64(Xml);
  finally
    Buffer.Free;
  end;
end;

function DecodeAnnotationAppearance(Q: TQPdf; const Encoded: RawByteString;
  var Budget: TAnnotationObjectBudget): TQObj;
var
  Doc: TXMLDocument;
  Data: RawByteString;

  function ReadObject(Node: TDOMNode; Depth: Integer): TQObj;
  var
    Child: TDOMNode;
    Dict: TQObj;
    Tag, Value, Name, Bytes, Mode, Encoding: RawByteString;
    IntegerValue: Int64;
    Number: Double;
    Settings: TFormatSettings;
    IsStream, HasData: Boolean;
  begin
    Charge(Budget, 16, Depth);
    Tag := UpperCase(UTF8Encode(XmlLocalName(Node)));
    Value := XmlAttribute(Node, 'VAL');
    case Tag of
      'NULL': Result := qpdf_oh_new_null(Q.Handle);
      'BOOL':
        if SameText(Value, 'true') then Result := qpdf_oh_new_bool(Q.Handle, 1)
        else if SameText(Value, 'false') then Result := qpdf_oh_new_bool(Q.Handle, 0)
        else raise EPdf.Create('Invalid boolean in annotation appearance');
      'NAME': Result := Q.NewName('/' + Value);
      'INT':
        begin
          if not TryStrToInt64(Value, IntegerValue) then raise EPdf.Create('Invalid integer in annotation appearance');
          Result := Q.NewInt(IntegerValue);
        end;
      'FIXED':
        begin
          Settings := DefaultFormatSettings;
          Settings.DecimalSeparator := '.';
          if not TryStrToFloat(Value, Number, Settings) or IsNan(Number) or IsInfinite(Number) then
            raise EPdf.Create('Invalid number in annotation appearance');
          Result := Q.NewNumber(Number);
        end;
      'STRING':
        begin
          if SameText(XmlAttribute(Node, 'ENCODING'), 'HEX') then Value := FromHex(Value);
          Charge(Budget, Length(Value), Depth);
          Result := qpdf_oh_new_binary_string(Q.Handle, PAnsiChar(Value), Length(Value));
        end;
      'ARRAY', 'DICT', 'STREAM':
        begin
          IsStream := Tag = 'STREAM';
          HasData := False;
          if IsStream then
          begin
            Result := Q.NewStream('');
            Dict := qpdf_oh_get_dict(Q.Handle, Result);
          end
          else if Tag = 'ARRAY' then
          begin
            Result := Q.NewArray;
            Dict := 0;
          end
          else
          begin
            Result := Q.NewDict;
            Dict := Result;
          end;
          Child := Node.FirstChild;
          while Child <> nil do
          begin
            if Child.NodeType = ELEMENT_NODE then
            begin
              if IsStream and (XmlLocalName(Child) = 'DATA') then
              begin
                if HasData then raise EPdf.Create('Annotation stream has repeated contents');
                HasData := True;
                Mode := UpperCase(XmlAttribute(Child, 'MODE'));
                Encoding := UpperCase(XmlAttribute(Child, 'ENCODING'));
                Bytes := UTF8Encode(Child.TextContent);
                if (Mode = 'RAW') and (Encoding = 'HEX') then Bytes := FromHex(Bytes)
                else if (Mode <> 'FILTERED') or (Encoding <> 'ASCII') then
                  raise EPdf.Create('Unsupported annotation stream encoding');
                Charge(Budget, Length(Bytes), Depth);
              end
              else if Tag = 'ARRAY' then Q.Add(Result, ReadObject(Child, Depth + 1))
              else
              begin
                Name := '/' + XmlAttribute(Child, 'KEY');
                if (Name = '/') or Q.Has(Dict, Name) then raise EPdf.Create('Invalid key in annotation appearance');
                if not (IsStream and (Name = '/Length')) then
                  Q.Put(Dict, Name, ReadObject(Child, Depth + 1));
              end;
            end;
            Child := Child.NextSibling;
          end;
          if Dict <> 0 then CheckDictionary(Q, Dict, IsStream);
          if IsStream then
          begin
            if not HasData then raise EPdf.Create('Annotation appearance stream is missing its contents');
            SetStream(Q, Result, Dict, Bytes);
          end;
        end;
      else raise EPdf.Create('Unknown object in annotation appearance');
    end;
  end;

begin
  Data := DecodeStringBase64(RemoveSpace(Encoded), True);
  if Length(Data) > Budget.Bytes then raise EPdf.Create('Annotation appearance exceeds the import size limit');
  Doc := ReadBoundedXml(Data);
  try
    Result := ReadObject(Doc.DocumentElement, 0);
    if not Q.IsStream(Q.Key(Result, '/N')) then raise EPdf.Create('The annotation appearance has no normal stream');
  finally
    Doc.Free;
  end;
end;

end.
