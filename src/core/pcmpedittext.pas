unit pcmpedittext;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase, pcdocument;

function PageTextObjects(Doc: TPdfDocument; Page: Integer): TTextObjects;
function ReplacePageText(Doc: TPdfDocument; Page, Number: Integer; const Value: string): TBytes;

implementation

uses Classes, Math, pcgeometry, pcqpdf, pcqpdfapi, pcpdfsyntax;

type
  TTextState = record
    Ctm: TPdfAffine;
    Font: TQObj;
    Size, Scale, Leading, LetterSpace, WordSpace, Rise: Double;
    Mode: Integer;
  end;

  TTextShow = record
    Content: string;
    Bounds: TPdfRect;
    FontState: TTextState;
    Matrix, Line: TPdfAffine;
    First, After: SizeInt;
    Advance, FromLine: Double;
    Prefix: RawByteString;
  end;
  TTextShows = array of TTextShow;

function MeasureAdvance(const Font: TTextState; const Metrics: TPdfTextMetrics): Double;
begin
  Result := (Font.Size * Metrics.Units / 1000 + Font.LetterSpace * Metrics.Glyphs +
    Font.WordSpace * Metrics.Spaces) * Font.Scale;
end;

function Translation(X, Y: Double): TPdfAffine; inline;
begin
  Result := Affine(1, 0, 0, 1, X, Y);
end;

function TextBounds(const Font: TTextState; const Matrix: TPdfAffine; Advance: Double): TPdfRect;
var
  TextSpace: TPdfRect;
begin
  TextSpace.Left := Min(0.0, Advance);
  TextSpace.Right := Max(0.0, Advance);
  TextSpace.Bottom := Font.Rise - Font.Size * 0.23;
  TextSpace.Top := Font.Rise + Font.Size * 0.88;
  Result := MapBox(Compose(Font.Ctm, Matrix), TextSpace);
end;

function ReadPageShows(Q: TQPdf; Page: TQObj; const ProgramData: RawByteString): TTextShows;
var
  Reader: TPdfProgramReader;
  Op: TPdfOperation;
  State, Saved: TTextState;
  Stack: array of TTextState;
  Matrix, Line: TPdfAffine;
  Fonts: TQObj;
  Prefix: RawByteString;
  At, Used, Capacity: Integer;
  Metrics: TPdfTextMetrics;
  Content: UTF8String;
  Horizon, Followed, Advance: Double;
  InText: Boolean;

  procedure MoveLine(X, Y: Double);
  begin
    Line := Compose(Line, Translation(X, Y));
    Matrix := Line;
    Followed := 0;
  end;

begin
  Result := nil;
  State := Default(TTextState);
  State.Ctm := Translation(0, 0);
  State.Scale := 1;
  Stack := nil;
  InText := False;
  Followed := 0;
  Line := Translation(0, 0);
  Matrix := Line;
  Capacity := 0;
  Used := 0;
  Fonts := Q.Key(Q.InheritedKey(Page, '/Resources'), '/Font');
  Reader := TPdfProgramReader.Create(ProgramData);
  try
    while Reader.Next(Op) do
      case Op.Name of
        'q':
          begin
            if Length(Stack) >= 128 then raise EPdf.Create('Page graphics state is nested too deeply');
            SetLength(Stack, Length(Stack) + 1);
            Stack[High(Stack)] := State;
          end;
        'Q':
          if Length(Stack) > 0 then
          begin
            Saved := Stack[High(Stack)];
            SetLength(Stack, Length(Stack) - 1);
            State := Saved;
          end;
        'cm':
          if Length(Op.Args) = 6 then State.Ctm := Compose(State.Ctm, ReadMatrix(Op));
        'BI':
          try
            Reader.SkipInlineImage(Q, Page, Op);
          except
            // Only the preceding text has reliable offsets if the image is malformed.
            on E: EPdf do Break;
          end;
        'BT':
          begin
            InText := True;
            Line := Translation(0, 0);
            Matrix := Line;
            Followed := 0;
          end;
        'ET': InText := False;
        'Tf':
          if (Length(Op.Args) = 2) and (Op.Args[0].Kind = ptName) and (Op.Args[1].Kind = ptNumber) then
          begin
            State.Font := Q.Key(Fonts, Op.Args[0].Value);
            State.Size := Op.Args[1].Number;
          end;
        'Tc', 'Tw', 'Tz', 'TL', 'Ts', 'Tr':
          if (Length(Op.Args) = 1) and (Op.Args[0].Kind = ptNumber) then
            case Op.Name of
              'Tc': State.LetterSpace := Op.Args[0].Number;
              'Tw': State.WordSpace := Op.Args[0].Number;
              'Tz': State.Scale := Op.Args[0].Number / 100;
              'TL': State.Leading := Op.Args[0].Number;
              'Ts': State.Rise := Op.Args[0].Number;
              'Tr': if Abs(Op.Args[0].Number) <= High(Integer) then State.Mode := Trunc(Op.Args[0].Number);
            end;
        'Tm':
          if InText and (Length(Op.Args) = 6) then
          begin
            Line := ReadMatrix(Op);
            Matrix := Line;
            Followed := 0;
          end;
        'Td', 'TD':
          if InText and (Length(Op.Args) = 2) and (Op.Args[0].Kind = ptNumber) and
            (Op.Args[1].Kind = ptNumber) then
          begin
            if Op.Name = 'TD' then State.Leading := -Op.Args[1].Number;
            MoveLine(Op.Args[0].Number, Op.Args[1].Number);
          end;
        'T*': if InText then MoveLine(0, -State.Leading);
        'Tj', 'TJ', '''', '"':
          if InText and (State.Font <> 0) and (State.Size > 0.0001) and (State.Scale > 0.0001) and
            (Length(Op.Args) > 0) then
          begin
            Prefix := '';
            At := 0;
            if Op.Name = '"' then
            begin
              if (Length(Op.Args) <> 3) or (Op.Args[0].Kind <> ptNumber) or
                 (Op.Args[1].Kind <> ptNumber) then Continue;
              State.WordSpace := Op.Args[0].Number;
              State.LetterSpace := Op.Args[1].Number;
              Prefix := PdfNumber(State.WordSpace) + ' Tw ' + PdfNumber(State.LetterSpace) + ' Tc ';
              At := 2;
            end;
            if Op.Name = '''' then
            begin
              if Length(Op.Args) <> 1 then Continue;
            end;
            if (Op.Name = '''') or (Op.Name = '"') then
            begin
              MoveLine(0, -State.Leading);
              Prefix := Prefix + 'T* ';
            end;
            try
              Content := ConvertPdfFontText(Q.Handle, State.Font,
                Copy(ProgramData, Op.Args[At].First, Op.Args[At].After - Op.Args[At].First), False, Metrics);
            except
              on E: EPdf do
              begin
                // Later relative positions in this text object depend on the missing advance.
                InText := False;
                Continue;
              end;
            end;
            Advance := MeasureAdvance(State, Metrics);
            if (Content <> '') and (Trim(Content) <> '') and (State.Mode in [0..2]) then
            begin
              if Used = Capacity then
              begin
                Capacity := Max(16, Capacity * 2);
                SetLength(Result, Capacity);
              end;
              Result[Used].Content := Content;
              Result[Used].Bounds := TextBounds(State, Matrix, Advance);
              Result[Used].FontState := State;
              Result[Used].Matrix := Matrix;
              Result[Used].Line := Line;
              Result[Used].First := Op.First;
              Result[Used].After := Op.After;
              Result[Used].Advance := Advance;
              Result[Used].FromLine := Followed;
              Result[Used].Prefix := Prefix;
              Inc(Used);
            end;
            Horizon := Followed + Advance;
            Matrix := Compose(Line, Translation(Horizon, 0));
            Followed := Horizon;
          end;
      end;
    SetLength(Result, Used);
  finally
    Reader.Free;
  end;
end;

function PageTextObjects(Doc: TPdfDocument; Page: Integer): TTextObjects;
var
  Q: TQPdf;
  PageProgram: TPdfPageProgram;
  Shows: TTextShows;
  I: Integer;
begin
  Result := nil;
  Doc.Require(pcCopy);
  Q := Doc.OpenObjects;
  PageProgram := nil;
  try
    PageProgram := TPdfPageProgram.Create(Q, Q.Page(Page));
    Shows := ReadPageShows(Q, Q.Page(Page), PageProgram.Data);
    SetLength(Result, Length(Shows));
    for I := 0 to High(Shows) do
    begin
      Result[I].Number := I + 1;
      Result[I].Content := Shows[I].Content;
      Result[I].Bounds := Shows[I].Bounds;
    end;
  finally
    PageProgram.Free;
    Q.Free;
  end;
end;

function HexText(const Data: RawByteString): RawByteString;
const
  Digits = '0123456789ABCDEF';
var
  I, V: Integer;
begin
  SetLength(Result, 2 + 2 * Length(Data));
  Result[1] := '<';
  for I := 1 to Length(Data) do
  begin
    V := Ord(Data[I]);
    Result[I * 2] := Digits[(V shr 4) + 1];
    Result[I * 2 + 1] := Digits[(V and $F) + 1];
  end;
  Result[Length(Result)] := '>';
end;

function ReplacePageText(Doc: TPdfDocument; Page, Number: Integer; const Value: string): TBytes;
var
  Q: TQPdf;
  PageProgram: TPdfPageProgram;
  PageRef: TQObj;
  Shows: TTextShows;
  Show: TTextShow;
  Style: TTextState;
  NewPdf: TPdfDocument;
  Crop, Bounds: TPdfRect;
  Actual, RowMatrix: TPdfAffine;
  Draft, Text, Encoded, Line, WordText, Trial: RawByteString;
  Rows: TStringList;
  Width, Leading, Available: Double;
  I, Start, Next: Integer;
  NeedWrap: Boolean;

  function Encode(const Input: UTF8String; out Extent: Double): RawByteString;
  var
    Metrics: TPdfTextMetrics;
  begin
    Result := ConvertPdfFontText(Q.Handle, Style.Font, Input, True, Metrics);
    Extent := MeasureAdvance(Style, Metrics);
  end;

  function ShiftArgument(Desired: Double): string;
  begin
    Result := PdfNumber(Desired * 1000 / (Style.Size * Style.Scale));
  end;

  function Fits(const R: TPdfRect): Boolean;
  begin
    Result := (R.Left >= Min(Crop.Left, Show.Bounds.Left) - 0.1) and
      (R.Right <= Max(Crop.Right, Show.Bounds.Right) + 0.1) and
      (R.Bottom >= Min(Crop.Bottom, Show.Bounds.Bottom) - 0.1) and
      (R.Top <= Max(Crop.Top, Show.Bounds.Top) + 0.1);
  end;

  procedure WrapRows;
  begin
    Line := '';
    Start := 1;
    while Start <= Length(Text) do
    begin
      if Text[Start] = ' ' then
      begin
        Inc(Start);
        Continue;
      end;
      if Text[Start] = #10 then
      begin
        Rows.Add(Line);
        Line := '';
        Inc(Start);
        Continue;
      end;
      Next := Start;
      while (Next <= Length(Text)) and not (Text[Next] in [' ', #10]) do Inc(Next);
      WordText := Copy(Text, Start, Next - Start);
      Trial := WordText;
      if Line <> '' then Trial := Line + ' ' + WordText;
      Encode(Trial, Width);
      if Width > Available then
      begin
        if Line = '' then raise EPdf.Create('A replacement word exceeds the line width at the original font size');
        Rows.Add(Line);
        Trial := WordText;
        Encode(Trial, Width);
        if Width > Available then raise EPdf.Create('A replacement word exceeds the line width at the original font size');
      end;
      Line := Trial;
      Start := Next;
    end;
    if Line <> '' then Rows.Add(Line);
  end;

begin
  Doc.Require(pcModify);
  Doc.Require(pcCopy);
  if (Length(Value) > 65536) or (Pos(#0, Value) <> 0) or ((Value <> '') and (Trim(Value) = '')) then
    raise EPdf.Create('Enter up to 64 KiB of text, or clear the text to remove it');
  Q := Doc.OpenObjects;
  PageProgram := nil;
  Rows := nil;
  NewPdf := nil;
  try
    PageRef := Q.Page(Page);
    PageProgram := TPdfPageProgram.Create(Q, PageRef);
    Shows := ReadPageShows(Q, PageRef, PageProgram.Data);
    if (Number < 1) or (Number > Length(Shows)) then raise EPdf.Create('The selected object is no longer editable text');
    Show := Shows[Number - 1];
    if Show.Content = Value then Exit(Doc.Bytes);
    Style := Show.FontState;
    Crop := Doc.PageBounds(Page);
    Text := StringReplace(Value, #13#10, #10, [rfReplaceAll]);
    Text := StringReplace(Text, #13, #10, [rfReplaceAll]);
    Text := StringReplace(Text, #9, ' ', [rfReplaceAll]);
    Draft := Show.Prefix;
    NeedWrap := Pos(#10, Text) <> 0;
    if not NeedWrap then
    begin
      Encoded := Encode(Text, Width);
      Bounds := TextBounds(Style, Show.Matrix, Width);
      NeedWrap := (Text <> '') and not Fits(Bounds);
    end;
    if not NeedWrap then
      Draft := Draft + '[' + HexText(Encoded) + ' ' + ShiftArgument(Width - Show.Advance) + '] TJ'
    else
    begin
      Actual := Compose(Style.Ctm, Show.Matrix);
      if (Abs(Actual.B) > 0.0001) or (Abs(Actual.C) > 0.0001) or
        (Actual.A <= 0) or (Actual.D <= 0) then
        raise EPdf.Create('Use a shorter replacement for turned or transformed text');
      Available := (Max(Show.Bounds.Right, Crop.Right - 24) - Actual.E) / Actual.A;
      Leading := Max(Style.Size * 1.2, Style.Leading);
      Rows := TStringList.Create;
      WrapRows;
      for I := 0 to Rows.Count - 1 do
      begin
        if Rows[I] = '' then Continue;
        RowMatrix := Compose(Show.Matrix, Translation(0, -I * Leading));
        Encoded := Encode(Rows[I], Width);
        Bounds := TextBounds(Style, RowMatrix, Width);
        if not Fits(Bounds) then raise EPdf.Create('The replacement rows do not fit on the page');
        Draft := Draft + PdfMatrixOperands(RowMatrix) + ' Tm ' + HexText(Encoded) + ' Tj' + #10;
      end;
      Draft := Draft + PdfMatrixOperands(Show.Line) + ' Tm [' +
        ShiftArgument(-Show.FromLine - Show.Advance) + '] TJ';
    end;
    PageProgram.Replace(Show.First, Show.After, Draft);
    Result := Q.Edited;
    NewPdf := TPdfDocument.Create(Result, Doc.Password);
    if NewPdf.PageCount <> Doc.PageCount then raise EPdf.Create('Changing text unexpectedly changed the page count');
    if (Rows <> nil) and (Rows.Count > 0) then
    begin
      Text := NewPdf.Text(Page);
      for I := 0 to Rows.Count - 1 do
        if (Rows[I] <> '') and (Pos(Rows[I], Text) = 0) then
          raise EPdf.Create('A replacement row did not round-trip through the source font');
    end
    else if (Text <> '') and (Pos(Text, NewPdf.Text(Page)) = 0) then
      raise EPdf.Create('The replacement did not round-trip through the source font');
  finally
    NewPdf.Free;
    Rows.Free;
    PageProgram.Free;
    Q.Free;
  end;
end;

end.
