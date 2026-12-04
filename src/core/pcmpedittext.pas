unit pcmpedittext;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase, pcdocument;

type
  TTextReplaceSkip = (trsSpansParagraphs, trsScannedText, trsMissingGlyphs, trsRefused, trsNotEditable);
  TTextReplaceOptions = record
    FindText, Replacement: string;
    MatchCase, WholeWords, All: Boolean;
    Page, Start: Integer;
  end;
  TTextReplaceReport = record
    Replaced: Integer;
    Pages: TIntArray;
    Skipped: array[TTextReplaceSkip] of Integer;
    Refusals: TStringArray;
  end;

const
  TextReplaceSkipNames: array[TTextReplaceSkip] of string = ('spans_paragraphs', 'scanned_text',
    'missing_glyphs', 'refused', 'not_editable');

function PageTextObjects(Doc: TPdfDocument; Page: Integer; Paragraphs: Boolean = False): TTextObjects;
function ReplacePageText(Doc: TPdfDocument; Page, Number: Integer; const Value: string;
  Paragraphs: Boolean = False): TBytes;
function ReplaceTextMatches(Doc: TPdfDocument; const Pages: TIntArray;
  const Options: TTextReplaceOptions; out Report: TTextReplaceReport; CancelEvent: THandle = 0): TBytes;

implementation

uses Windows, Classes, Math, pcgeometry, pcqpdf, pcqpdfapi, pcpdfsyntax, pcmptext;

type
  TTextState = record
    Ctm: TPdfAffine;
    Font: TQObj;
    FontName: RawByteString;
    Size, Scale, Leading, LetterSpace, WordSpace, Rise: Double;
    Mode: Integer;
    Clipped: Boolean;
  end;

  TTextShow = record
    Content: string;
    Bounds: TPdfRect;
    FontState: TTextState;
    Matrix, Line: TPdfAffine;
    First, After: SizeInt;
    Advance, PaintedAdvance, FromLine: Double;
    Prefix: RawByteString;
    JoinsPrevious, InterveningOps, SeparateRuns: Boolean;
    StyledRunEnd: Integer;
    RowGap: Double;
    ParagraphFirst, ParagraphLast: Integer;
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

function SamePlacement(const A, B: TPdfAffine): Boolean;
const
  Epsilon = 0.0001;
begin
  Result := (Abs(A.A - B.A) < Epsilon) and (Abs(A.B - B.B) < Epsilon) and
    (Abs(A.C - B.C) < Epsilon) and (Abs(A.D - B.D) < Epsilon) and
    (Abs(A.E - B.E) < Epsilon) and (Abs(A.F - B.F) < Epsilon);
end;

function AdvanceOnly(Advance: Double; const Style: TTextState): RawByteString;
begin
  Result := '[' + PdfNumber(-Advance * 1000 / (Style.Size * Style.Scale)) + '] TJ';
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

function AlignedRowGap(const Upper, Lower: TTextShow): Double;
var
  A, B: TPdfAffine;
  Gap, Limit: Double;
  S: string;
begin
  Result := 0;
  A := Compose(Upper.FontState.Ctm, Upper.Matrix);
  B := Compose(Lower.FontState.Ctm, Lower.Matrix);
  if (A.A <= 0) or (A.D <= 0) or (Abs(A.B) > 0.0001) or (Abs(A.C) > 0.0001) then Exit;
  Gap := (A.F - B.F) / A.D;
  B.F := A.F;
  if not SamePlacement(A, B) then Exit;
  Limit := Upper.FontState.Size * 2.05;
  if Upper.FontState.Leading > Upper.FontState.Size * 0.4 then Limit := Upper.FontState.Leading * 1.5;
  if (Gap <= Upper.FontState.Size * 0.8) or (Gap >= Limit) then Exit;
  S := TrimLeft(Lower.Content);
  if (S = '') or (S[1] in ['0'..'9','-','*']) or (Copy(S, 1, 3) = #$E2#$80#$A2) or
    ((Length(S) > 2) and (S[2] in ['.', ')']) and (S[3] = ' ')) then Exit;
  Result := Gap;
end;

function ReadPageShows(Q: TQPdf; Page: TQObj; const ProgramData: RawByteString;
  IncludeHidden: Boolean = False): TTextShows;
var
  Reader: TPdfProgramReader;
  Op: TPdfOperation;
  State, Saved: TTextState;
  Stack: array of TTextState;
  Marked: array of Boolean;
  Matrix, Line, PaintMatrix: TPdfAffine;
  Resources, Fonts, Graphics: TQObj;
  Prefix, Operand: RawByteString;
  At, Used, Capacity, Serial, LastSerial, StyleVersion, LastStyle, FirstRow, LastRow, I, Bytes: Integer;
  Metrics: TPdfTextMetrics;
  Content: UTF8String;
  Horizon, Followed, Advance, BeforeText, AfterText: Double;
  InText, PlainShow, PreviousPlain, ContinuesPlain, SingleString: Boolean;

  procedure MoveLine(X, Y: Double);
  begin
    Line := Compose(Line, Translation(X, Y));
    Matrix := Line;
    Followed := 0;
  end;

  function NumericArgs(Count: Integer): Boolean;
  var
    Arg: TPdfToken;
  begin
    if Length(Op.Args) <> Count then Exit(False);
    for Arg in Op.Args do if Arg.Kind <> ptNumber then Exit(False);
    Result := True;
  end;

begin
  Result := nil;
  State := Default(TTextState);
  State.Ctm := Translation(0, 0);
  State.Scale := 1;
  Stack := nil;
  Marked := nil;
  InText := False;
  PreviousPlain := False;
  Followed := 0;
  Line := Translation(0, 0);
  Matrix := Line;
  Capacity := 0;
  Used := 0;
  Serial := 0;
  LastSerial := 0;
  StyleVersion := 0;
  LastStyle := 0;
  Resources := Q.InheritedKey(Page, '/Resources');
  Fonts := Q.Key(Resources, '/Font');
  Graphics := Q.Key(Resources, '/ExtGState');
  Reader := TPdfProgramReader.Create(ProgramData);
  try
    while Reader.Next(Op) do
    begin
      Inc(Serial);
      ContinuesPlain := PreviousPlain;
      PreviousPlain := False;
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
        'W', 'W*': State.Clipped := True;
        'gs':
          if (Length(Op.Args) = 1) and (Op.Args[0].Kind = ptName) and
            Q.IsDict(Q.Key(Q.Key(Graphics, Op.Args[0].Value), '/SMask')) then State.Clipped := True;
        'BI':
          try
            Reader.SkipInlineImage(Q, Page, Op);
          except
            // Only the preceding text has reliable offsets if the image is malformed.
            on E: EPdf do Break;
          end;
        'BT':
          begin
            PreviousPlain := ContinuesPlain;
            InText := True;
            Line := Translation(0, 0);
            Matrix := Line;
            Followed := 0;
          end;
        'ET':
          begin
            InText := False;
            PreviousPlain := ContinuesPlain;
          end;
        'g', 'G', 'rg', 'RG', 'k', 'K':
          if (((Op.Name = 'g') or (Op.Name = 'G')) and NumericArgs(1)) or
            (((Op.Name = 'rg') or (Op.Name = 'RG')) and NumericArgs(3)) or
            (((Op.Name = 'k') or (Op.Name = 'K')) and NumericArgs(4)) then
          begin
            Inc(StyleVersion);
            PreviousPlain := ContinuesPlain;
          end;
        'BMC', 'BDC':
          begin
            if Length(Marked) >= 128 then raise EPdf.Create('Page marked content is nested too deeply');
            SetLength(Marked, Length(Marked) + 1);
            Marked[High(Marked)] := (Op.Name = 'BMC') and (Length(Op.Args) = 1) and
              (Op.Args[0].Kind = ptName) and (Op.Args[0].Value = '/Span');
            PreviousPlain := ContinuesPlain and Marked[High(Marked)];
            Inc(StyleVersion);
          end;
        'EMC': if Length(Marked) > 0 then
          begin
            PreviousPlain := ContinuesPlain and Marked[High(Marked)];
            SetLength(Marked, Length(Marked) - 1);
            Inc(StyleVersion);
          end;
        'Tf':
          if (Length(Op.Args) = 2) and (Op.Args[0].Kind = ptName) and (Op.Args[1].Kind = ptNumber) then
          begin
            if (Op.Args[0].Value <> State.FontName) or (Op.Args[1].Number <> State.Size) then Inc(StyleVersion);
            PreviousPlain := ContinuesPlain;
            State.FontName := Op.Args[0].Value;
            State.Font := Q.Key(Fonts, Op.Args[0].Value);
            State.Size := Op.Args[1].Number;
          end;
        'Tc', 'Tw', 'Tz', 'TL', 'Ts', 'Tr':
          if (Length(Op.Args) = 1) and (Op.Args[0].Kind = ptNumber) then
          begin
            Saved := State;
            case Op.Name of
              'Tc': State.LetterSpace := Op.Args[0].Number;
              'Tw': State.WordSpace := Op.Args[0].Number;
              'Tz': State.Scale := Op.Args[0].Number / 100;
              'TL': State.Leading := Op.Args[0].Number;
              'Ts': State.Rise := Op.Args[0].Number;
              'Tr': if Abs(Op.Args[0].Number) <= High(Integer) then State.Mode := Trunc(Op.Args[0].Number);
            end;
            // Leading takes effect at the next line move, which is checked by position.
            PreviousPlain := ContinuesPlain and (Saved.LetterSpace = State.LetterSpace) and
              (Saved.WordSpace = State.WordSpace) and (Saved.Scale = State.Scale) and
              (Saved.Rise = State.Rise) and (Saved.Mode = State.Mode);
          end;
        'Tm':
          if InText and (Length(Op.Args) = 6) then
          begin
            PreviousPlain := ContinuesPlain;
            Line := ReadMatrix(Op);
            Matrix := Line;
            Followed := 0;
          end;
        'Td', 'TD':
          if InText and (Length(Op.Args) = 2) and (Op.Args[0].Kind = ptNumber) and
            (Op.Args[1].Kind = ptNumber) then
          begin
            PreviousPlain := ContinuesPlain;
            if Op.Name = 'TD' then State.Leading := -Op.Args[1].Number;
            MoveLine(Op.Args[0].Number, Op.Args[1].Number);
          end;
        'T*': if InText then
          begin
            PreviousPlain := ContinuesPlain;
            MoveLine(0, -State.Leading);
          end;
        'Tj', 'TJ', '''', '"':
          begin
            if InText and (State.Mode in [4..7]) then State.Clipped := True;
            if not InText or (State.Font = 0) or (State.Size <= 0.0001) or
              (State.Scale <= 0.0001) or (Length(Op.Args) = 0) then Continue;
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
              Operand := Reader.TextShowOperand(Op.Args[At], BeforeText, AfterText, SingleString);
              Content := ConvertPdfFontText(Q.Handle, State.Font, Operand, False, Metrics);
            except
              on E: EPdf do
              begin
                // Later relative positions in this text object depend on the missing advance.
                InText := False;
                Continue;
              end;
            end;
            Advance := MeasureAdvance(State, Metrics);
            BeforeText := BeforeText * State.Size * State.Scale / 1000;
            AfterText := AfterText * State.Size * State.Scale / 1000;
            PaintMatrix := Compose(Matrix, Translation(BeforeText, 0));
            if BeforeText <> 0 then Prefix := Prefix + AdvanceOnly(BeforeText, State) + ' ';
            PlainShow := ((Op.Name = 'Tj') or (Op.Name = 'TJ')) and (Length(Op.Args) = 1) and
              SingleString and (Advance > 0) and
              not State.Clipped and (State.Mode in [0..2]);
            // A numeric-only TJ can print a word gap without a space glyph.
            if IncludeHidden and (Op.Name = 'TJ') and (Content = '') and (Metrics.Glyphs = 0) and
              not State.Clipped and (State.Mode in [0..2]) then
            begin
              PreviousPlain := ContinuesPlain;
              if (Used > 0) and (Advance >= State.Size * State.Scale * 0.25) and
                (Advance <= State.Size * State.Scale) and
                SameValue(Result[Used - 1].Advance, Result[Used - 1].PaintedAdvance, 0.0001) then
              begin
                PlainShow := True;
                Content := ' ';
              end;
            end;
            if (Content <> '') and ((Trim(Content) <> '') or (IncludeHidden and PlainShow)) and
              (IncludeHidden or (State.Mode in [0..2])) then
            begin
              if Used = Capacity then
              begin
                Capacity := Max(16, Capacity * 2);
                SetLength(Result, Capacity);
              end;
              Result[Used].Content := Content;
              Result[Used].Bounds := TextBounds(State, PaintMatrix, Advance);
              Result[Used].FontState := State;
              Result[Used].Matrix := PaintMatrix;
              Result[Used].Line := Line;
              Result[Used].First := Op.First;
              Result[Used].After := Op.After;
              Result[Used].PaintedAdvance := Advance;
              Result[Used].Advance := Advance + AfterText;
              Result[Used].FromLine := Followed + BeforeText;
              Result[Used].Prefix := Prefix;
              Result[Used].JoinsPrevious := ContinuesPlain and PlainShow and (Used > 0) and
                SamePlacement(PaintMatrix, Compose(Result[Used - 1].Matrix, Translation(Result[Used - 1].PaintedAdvance, 0)));
              Result[Used].InterveningOps := Result[Used].JoinsPrevious and (Serial <> LastSerial + 1);
              Result[Used].SeparateRuns := Result[Used].JoinsPrevious and ((StyleVersion <> LastStyle) or
                (BeforeText <> 0) or (AfterText <> 0) or (Result[Used - 1].Advance <> Result[Used - 1].PaintedAdvance));
              if ContinuesPlain and PlainShow and (Used > 0) and not Result[Used].JoinsPrevious and
                (StyleVersion = LastStyle) then Result[Used].RowGap := AlignedRowGap(Result[Used - 1], Result[Used]);
              LastSerial := Serial;
              LastStyle := StyleVersion;
              PreviousPlain := PlainShow;
              Inc(Used);
            end;
            Horizon := Followed + BeforeText + Advance + AfterText;
            Matrix := Compose(Line, Translation(Horizon, 0));
            Followed := Horizon;
          end;
      end;
    end;
    SetLength(Result, Used);
    FirstRow := 0;
    while FirstRow < Used do
    begin
      LastRow := FirstRow;
      Bytes := Length(Result[FirstRow].Content);
      while (LastRow + 1 < Used) and (Result[LastRow + 1].RowGap > 0) and
        not Result[LastRow].JoinsPrevious and ((LastRow + 2 = Used) or not Result[LastRow + 2].JoinsPrevious) do
      begin
        if (LastRow > FirstRow) and (Abs(Result[LastRow].RowGap - Result[LastRow + 1].RowGap) >
          0.5 + Result[LastRow].RowGap * 0.08) then Break;
        Inc(Bytes, 1 + Length(Result[LastRow + 1].Content));
        if Bytes > 65536 then Break;
        Inc(LastRow);
      end;
      Result[FirstRow].RowGap := 0;
      for I := FirstRow to LastRow do
      begin
        Result[I].ParagraphFirst := FirstRow;
        Result[I].ParagraphLast := LastRow;
      end;
      FirstRow := LastRow + 1;
    end;
  finally
    Reader.Free;
  end;
end;

function ShowText(const Shows: TTextShows; First, Last: Integer): UTF8String; forward;

function PageTextObjects(Doc: TPdfDocument; Page: Integer; Paragraphs: Boolean): TTextObjects;
var
  Q: TQPdf;
  PageProgram: TPdfPageProgram;
  Shows: TTextShows;
  I, J, Last, Used: Integer;
begin
  Result := nil;
  Doc.Require(pcCopy);
  Q := Doc.OpenObjects;
  PageProgram := nil;
  try
    PageProgram := TPdfPageProgram.Create(Q, Q.Page(Page));
    Shows := ReadPageShows(Q, Q.Page(Page), PageProgram.Data);
    SetLength(Result, Length(Shows));
    I := 0;
    Used := 0;
    while I < Length(Shows) do
    begin
      Last := I;
      if Paragraphs then Last := Shows[I].ParagraphLast;
      Result[Used].Number := I + 1;
      Result[Used].Content := ShowText(Shows, I, Last);
      Result[Used].Bounds := Shows[I].Bounds;
      for J := I + 1 to Last do
        with Result[Used].Bounds do
        begin
          Left := Min(Left, Shows[J].Bounds.Left);
          Right := Max(Right, Shows[J].Bounds.Right);
          Top := Max(Top, Shows[J].Bounds.Top);
          Bottom := Min(Bottom, Shows[J].Bounds.Bottom);
        end;
      Inc(Used);
      I := Last + 1;
    end;
    SetLength(Result, Used);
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

type
  EMissingReplacementGlyph = class(EPdf);

function BuildTextRewrite(Q: TQPdf; const Show: TTextShow; const Crop: TPdfRect;
  const Value: string; out WrittenRows: TStringArray; SingleLineWidth: PDouble = nil;
  ParagraphWidth: Double = 0; RowSpacing: Double = 0): RawByteString;
var
  Style: TTextState;
  Bounds: TPdfRect;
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
    try
      Result := ConvertPdfFontText(Q.Handle, Style.Font, Input, True, Metrics);
    except
      on E: EPdf do
      begin
        if Pos('The source font cannot encode U+', E.Message) > 0 then
          raise EMissingReplacementGlyph.Create(E.Message);
        raise;
      end;
    end;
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
      if (Width > Available + 0.0001) and ((Line <> '') or (ParagraphWidth = 0)) then
      begin
        if Line = '' then raise EPdf.Create('A replacement word exceeds the line width at the original font size');
        Rows.Add(Line);
        Trial := WordText;
        Encode(Trial, Width);
        if (Width > Available + 0.0001) and (ParagraphWidth = 0) then
          raise EPdf.Create('A replacement word exceeds the line width at the original font size');
      end;
      Line := Trial;
      Start := Next;
    end;
    if Line <> '' then Rows.Add(Line);
  end;

begin
  if (Length(Value) > 65536) or (Pos(#0, Value) <> 0) then raise EPdf.Create('The rewritten text exceeds 64 KiB');
  WrittenRows := nil;
  Rows := nil;
  try
    Style := Show.FontState;
    Text := StringReplace(Value, #13#10, #10, [rfReplaceAll]);
    Text := StringReplace(Text, #13, #10, [rfReplaceAll]);
    Text := StringReplace(Text, #9, ' ', [rfReplaceAll]);
    Draft := Show.Prefix;
    NeedWrap := Pos(#10, Text) <> 0;
    if not NeedWrap then
    begin
      Encoded := Encode(Text, Width);
      Bounds := TextBounds(Style, Show.Matrix, Width);
      NeedWrap := (Text <> '') and (not Fits(Bounds) or ((ParagraphWidth > 0) and (Width > ParagraphWidth + 0.0001)));
    end;
    if SingleLineWidth <> nil then
    begin
      if NeedWrap then raise EPdf.Create('The replacement needs more than one line across styled text');
      SingleLineWidth^ := Width;
    end;
    if not NeedWrap then
    begin
      Draft := Draft + '[' + HexText(Encoded) + ' ' + ShiftArgument(Width - Show.Advance) + '] TJ';
      if Trim(Text) <> '' then WrittenRows := TStringArray.Create(Trim(Text));
    end
    else
    begin
      Actual := Compose(Style.Ctm, Show.Matrix);
      if (Abs(Actual.B) > 0.0001) or (Abs(Actual.C) > 0.0001) or
        (Actual.A <= 0) or (Actual.D <= 0) then
        raise EPdf.Create('Use a shorter replacement for turned or transformed text');
      Available := (Max(Show.Bounds.Right, Crop.Right - 24) - Actual.E) / Actual.A;
      Leading := Max(Style.Size * 1.2, Style.Leading);
      if ParagraphWidth > 0 then
      begin
        Available := ParagraphWidth;
        Leading := RowSpacing;
      end;
      Rows := TStringList.Create;
      WrapRows;
      SetLength(WrittenRows, Rows.Count);
      for I := 0 to Rows.Count - 1 do
      begin
        if Rows[I] = '' then Continue;
        RowMatrix := Compose(Show.Matrix, Translation(0, -I * Leading));
        Encoded := Encode(Rows[I], Width);
        Bounds := TextBounds(Style, RowMatrix, Width);
        if not Fits(Bounds) then raise EPdf.Create('The replacement rows do not fit on the page');
        Draft := Draft + PdfMatrixOperands(RowMatrix) + ' Tm ' + HexText(Encoded) + ' Tj' + #10;
        WrittenRows[I] := Rows[I];
      end;
      Draft := Draft + PdfMatrixOperands(Show.Line) + ' Tm [' +
        ShiftArgument(-Show.FromLine - Show.Advance) + '] TJ';
    end;
    Result := Draft;
  finally
    Rows.Free;
  end;
end;

function BuildParagraphRewrite(Q: TQPdf; const Shows: TTextShows; First, Last: Integer;
  const Crop: TPdfRect; const Data, Value: RawByteString; out Rows: TStringArray): RawByteString;
var
  Width: Double;
  I, Offset: Integer;
  Output: TMemoryStream;
  Draft: RawByteString;
begin
  Width := Shows[First].PaintedAdvance;
  for I := First + 1 to Last do Width := Max(Width, Shows[I].PaintedAdvance);
  Draft := BuildTextRewrite(Q, Shows[First], Crop, Value, Rows, nil, Width, Shows[First + 1].RowGap);
  Output := TMemoryStream.Create;
  try
    Output.WriteBuffer(Draft[1], Length(Draft));
    // Replay each original row's positioning after drawing the paragraph.
    // Relative positioning or inherited leading after it must see the old cursor.
    for I := First + 1 to Last do
    begin
      Offset := Shows[I - 1].After;
      if Shows[I].First > Offset then Output.WriteBuffer(Data[Offset], Shows[I].First - Offset);
      Draft := ' ' + Shows[I].Prefix + AdvanceOnly(Shows[I].Advance, Shows[I].FontState) + ' ';
      Output.WriteBuffer(Draft[1], Length(Draft));
    end;
    SetString(Result, PAnsiChar(Output.Memory), Output.Size);
  finally
    Output.Free;
  end;
end;

procedure CheckWrittenRows(Doc: TPdfDocument; Page: Integer; const Rows: TStringArray);
var
  Text, Row: string;
begin
  if Length(Rows) = 0 then Exit;
  Text := Doc.Text(Page);
  for Row in Rows do
    if (Row <> '') and (Pos(Row, Text) = 0) then
      raise EPdf.Create('A replacement row did not round-trip through the source font');
end;

function ReplacePageText(Doc: TPdfDocument; Page, Number: Integer; const Value: string; Paragraphs: Boolean): TBytes;
var
  Q: TQPdf;
  PageProgram: TPdfPageProgram;
  PageRef: TQObj;
  Shows: TTextShows;
  Show: TTextShow;
  Rows: TStringArray;
  Draft: RawByteString;
  NewPdf: TPdfDocument;
  First, Last: Integer;
begin
  Doc.Require(pcModify);
  Doc.Require(pcCopy);
  if (Length(Value) > 65536) or (Pos(#0, Value) <> 0) or ((Value <> '') and (Trim(Value) = '')) then
    raise EPdf.Create('Enter up to 64 KiB of text, or clear the text to remove it');
  Q := Doc.OpenObjects;
  PageProgram := nil;
  NewPdf := nil;
  try
    PageRef := Q.Page(Page);
    PageProgram := TPdfPageProgram.Create(Q, PageRef);
    Shows := ReadPageShows(Q, PageRef, PageProgram.Data);
    if (Number < 1) or (Number > Length(Shows)) then raise EPdf.Create('The selected object is no longer editable text');
    First := Number - 1;
    Last := First;
    if Paragraphs then
    begin
      First := Shows[Number - 1].ParagraphFirst;
      Last := Shows[Number - 1].ParagraphLast;
    end;
    Show := Shows[First];
    if ShowText(Shows, First, Last) = Value then Exit(Doc.Bytes);
    if Last > First then
      Draft := BuildParagraphRewrite(Q, Shows, First, Last, Doc.PageBounds(Page), PageProgram.Data, Value, Rows)
    else Draft := BuildTextRewrite(Q, Show, Doc.PageBounds(Page), Value, Rows);
    PageProgram.Replace(Show.First, Shows[Last].After, Draft);
    Result := Q.Edited;
    NewPdf := TPdfDocument.Create(Result, Doc.Password);
    if NewPdf.PageCount <> Doc.PageCount then raise EPdf.Create('Changing text unexpectedly changed the page count');
    CheckWrittenRows(NewPdf, Page, Rows);
  finally
    NewPdf.Free;
    PageProgram.Free;
    Q.Free;
  end;
end;

type
  TReplacementRange = record
    First, After, Glyph, GlyphCount, LastShow: Integer;
    Assigned: Boolean;
  end;
  TReplacementRanges = array of TReplacementRange;
  TShowMatches = array of TReplacementRanges;
  TPageRows = array of TStringArray;
  TTextPoint = record
    X, Y: Double;
  end;

const
  MaxMatchesPerPage = 100000;

function FindRanges(const Text: string; const Needle: TPCMSearchIndex;
  MatchCase, WholeWords: Boolean): TReplacementRanges;
var
  Chars: TPCMCharArray;
  Positions: TIntArray;
  Wide: UnicodeString;
  Matches: TPCMTextRanges;
  I, N, BytePos: Integer;
  Code, LowCode: LongWord;
begin
  Result := nil;
  Wide := UTF8Decode(Text);
  SetLength(Chars, Length(Wide));
  SetLength(Positions, Length(Wide) + 1);
  I := 1;
  N := 0;
  BytePos := 1;
  while I <= Length(Wide) do
  begin
    Code := Ord(Wide[I]);
    if (Code >= $D800) and (Code <= $DBFF) and (I < Length(Wide)) then
    begin
      LowCode := Ord(Wide[I + 1]);
      if (LowCode >= $DC00) and (LowCode <= $DFFF) then
      begin
        Code := $10000 + ((Code - $D800) shl 10) + LowCode - $DC00;
        Inc(I);
      end;
    end;
    Chars[N].Codepoint := Code;
    Positions[N] := BytePos;
    Inc(N);
    Inc(I);
    if Code < $80 then Inc(BytePos)
    else if Code < $800 then Inc(BytePos, 2)
    else if Code < $10000 then Inc(BytePos, 3)
    else Inc(BytePos, 4);
  end;
  if BytePos <> Length(Text) + 1 then raise EPdf.Create('The page text did not decode as UTF-8');
  Positions[N] := BytePos;
  Matches := PCMSearchIndexed(PCMIndexText(Pointer(Chars), N, MatchCase), Needle,
    MaxMatchesPerPage + 1, WholeWords);
  if Length(Matches) > MaxMatchesPerPage then raise EPdf.Create('The page has too many matches to replace');
  SetLength(Result, Length(Matches));
  for I := 0 to High(Matches) do
  begin
    Result[I].First := Positions[Matches[I].Start];
    Result[I].After := Positions[Matches[I].Start + Matches[I].Count];
    Result[I].Glyph := Matches[I].Start;
    Result[I].GlyphCount := N;
  end;
end;

function ShowText(const Shows: TTextShows; First, Last: Integer): UTF8String;
var
  I, Position, Bytes: Integer;
begin
  if First = Last then Exit(Shows[First].Content);
  Bytes := 0;
  for I := First to Last do
  begin
    Inc(Bytes, Length(Shows[I].Content));
    if (I > First) and (Shows[I].RowGap > 0) then Inc(Bytes);
  end;
  SetLength(Result, Bytes);
  Position := 1;
  for I := First to Last do
  begin
    if (I > First) and (Shows[I].RowGap > 0) then
    begin
      Result[Position] := #10;
      Inc(Position);
    end;
    Bytes := Length(Shows[I].Content);
    Move(Shows[I].Content[1], Result[Position], Bytes);
    Inc(Position, Bytes);
  end;
end;

function FindShowMatches(var Shows: TTextShows; const Crop: TPdfRect;
  const Needle: TPCMSearchIndex; MatchCase, WholeWords: Boolean): TShowMatches;
var
  First, Last, Bytes, J: Integer;
  ContainsStyleChange: Boolean;

  function InsideCrop(const R: TPdfRect): Boolean;
  begin
    Result := (R.Left >= Crop.Left) and (R.Right <= Crop.Right) and
      (R.Bottom >= Crop.Bottom) and (R.Top <= Crop.Top);
  end;

  procedure IndexRun;
  var
    Ranges: TReplacementRanges;
    Ends: TIntArray;
    At, Next, Through, I, Before, GlyphBefore, Glyphs, B: Integer;
  begin
    Ranges := FindRanges(ShowText(Shows, First, Last), Needle, MatchCase, WholeWords);
    if Length(Ranges) = 0 then Exit;
    if First = Last then
    begin
      for I := 0 to High(Ranges) do Ranges[I].LastShow := First;
      Result[First] := Ranges;
      Exit;
    end;
    SetLength(Ends, Last - First + 2);
    for I := First to Last do
    begin
      Ends[I - First + 1] := Ends[I - First] + Length(Shows[I].Content);
      if (I < Last) and (Shows[I + 1].RowGap > 0) then Inc(Ends[I - First + 1]);
    end;
    At := 0;
    Through := First;
    GlyphBefore := 0;
    for I := First to Last do
    begin
      Before := Ends[I - First];
      Glyphs := 0;
      for B := 1 to Length(Shows[I].Content) do
        if (Ord(Shows[I].Content[B]) and $C0) <> $80 then Inc(Glyphs);
      Next := At;
      while (Next < Length(Ranges)) and (Ranges[Next].First <= Ends[I - First + 1]) do
      begin
        while Ranges[Next].After - 1 > Ends[Through - First + 1] do Inc(Through);
        Ranges[Next].LastShow := Through;
        Dec(Ranges[Next].First, Before);
        Dec(Ranges[Next].After, Before);
        Dec(Ranges[Next].Glyph, GlyphBefore);
        Ranges[Next].GlyphCount := Glyphs;
        Inc(Next);
      end;
      if Next > At then Result[I] := Copy(Ranges, At, Next - At);
      At := Next;
      Inc(GlyphBefore, Glyphs);
      if (I < Last) and (Shows[I + 1].RowGap > 0) then Inc(GlyphBefore);
    end;
  end;

begin
  Result := nil;
  SetLength(Result, Length(Shows));
  First := 0;
  while First < Length(Shows) do
  begin
    Last := First;
    Bytes := Length(Shows[First].Content);
    ContainsStyleChange := False;
    if InsideCrop(Shows[First].Bounds) then
      for J := First + 1 to High(Shows) do
      begin
        if (not Shows[J].JoinsPrevious and (Shows[J].RowGap = 0)) or not InsideCrop(Shows[J].Bounds) or
          (Bytes + Length(Shows[J].Content) + Ord(Shows[J].RowGap > 0) > 65536) then Break;
        Inc(Bytes, Length(Shows[J].Content) + Ord(Shows[J].RowGap > 0));
        ContainsStyleChange := ContainsStyleChange or Shows[J].SeparateRuns;
        Last := J;
      end;
    for J := First to Last do
      if ContainsStyleChange then Shows[J].StyledRunEnd := Last
      else Shows[J].StyledRunEnd := J;
    IndexRun;
    First := Last + 1;
  end;
end;

function ReplaceRanges(const Text, Value: string; const Ranges: TReplacementRanges): string;
var
  Output: TMemoryStream;
  Range: TReplacementRange;
  Cursor: Integer;
begin
  Cursor := 1;
  Output := TMemoryStream.Create;
  try
    for Range in Ranges do
    begin
      if Range.First < Cursor then raise EPdf.Create('The matches share a single glyph');
      if Range.First > Cursor then Output.WriteBuffer(Text[Cursor], Range.First - Cursor);
      if Value <> '' then Output.WriteBuffer(Value[1], Length(Value));
      if Output.Size > 65536 then raise EPdf.Create('The rewritten text exceeds 64 KiB');
      Cursor := Range.After;
    end;
    if Cursor <= Length(Text) then Output.WriteBuffer(Text[Cursor], Length(Text) - Cursor + 1);
    if Output.Size > 65536 then raise EPdf.Create('The rewritten text exceeds 64 KiB');
    SetString(Result, PAnsiChar(Output.Memory), Output.Size);
  finally
    Output.Free;
  end;
end;

function HoldsPoint(const Show: TTextShow; const Point: TTextPoint): Boolean;
var
  Pad: Double;
begin
  Pad := EnsureRange(Show.FontState.Size * 0.2, 1.0, 6.0);
  Result := (Point.X >= Show.Bounds.Left - Pad) and (Point.X <= Show.Bounds.Right + Pad) and
    (Point.Y >= Show.Bounds.Bottom - Pad) and (Point.Y <= Show.Bounds.Top + Pad);
end;

function MatchPoint(Doc: TPdfDocument; Page, Glyph: Integer; out Point: TTextPoint): Boolean;
var
  Boxes: TPdfRects;
begin
  Boxes := Doc.TextRectangles(Page, Glyph, 1);
  Result := Length(Boxes) > 0;
  if not Result then Exit;
  Point.X := (Boxes[0].Left + Boxes[0].Right) / 2;
  Point.Y := (Boxes[0].Bottom + Boxes[0].Top) / 2;
end;

function ChooseMatch(Doc: TPdfDocument; Page: Integer; const Hit: TTextMatch; const Shows: TTextShows;
  const Matches: TShowMatches; out Index, Match: Integer): TTextReplaceSkip;
var
  A, B, Estimate: TTextPoint;
  I, J: Integer;
  Distance, Best: Double;
  AtStart, AtEnd, SameShow, ContainsStart, ContainsEnd, Ambiguous: Boolean;
  Matrix: TPdfAffine;
begin
  Index := -1;
  Match := -1;
  Result := trsNotEditable;
  if not MatchPoint(Doc, Page, Hit.Start, A) or
    not MatchPoint(Doc, Page, Hit.Start + Hit.Count - 1, B) then Exit;
  AtStart := False;
  AtEnd := False;
  SameShow := False;
  Ambiguous := False;
  Best := MaxDouble;
  for I := 0 to High(Shows) do
  begin
    ContainsStart := HoldsPoint(Shows[I], A);
    ContainsEnd := HoldsPoint(Shows[I], B);
    AtStart := AtStart or ContainsStart;
    AtEnd := AtEnd or ContainsEnd;
    if not ContainsStart then Continue;
    SameShow := SameShow or ContainsEnd;
    Matrix := Compose(Shows[I].FontState.Ctm, Shows[I].Matrix);
    for J := 0 to High(Matches[I]) do
    begin
      if not HoldsPoint(Shows[Matches[I][J].LastShow], B) then Continue;
      MapPoint(Matrix, Shows[I].PaintedAdvance * (Matches[I][J].Glyph + 0.5) / Matches[I][J].GlyphCount,
        Shows[I].FontState.Rise + Shows[I].FontState.Size * 0.3, Estimate.X, Estimate.Y);
      Distance := Hypot(Estimate.X - A.X, Estimate.Y - A.Y);
      if Abs(Distance - Best) < 0.2 then Ambiguous := True;
      if Distance >= Best then Continue;
      if Best - Distance >= 0.2 then Ambiguous := False;
      Index := I;
      Match := J;
      Best := Distance;
    end;
  end;
  if Ambiguous then
  begin
    Index := -1;
    Exit(trsRefused);
  end;
  if (Index < 0) and AtStart and AtEnd and not SameShow then Result := trsSpansParagraphs;
end;

function ReplaceTextMatches(Doc: TPdfDocument; const Pages: TIntArray;
  const Options: TTextReplaceOptions; out Report: TTextReplaceReport; CancelEvent: THandle): TBytes;
var
  Q: TQPdf;
  NewPdf: TPdfDocument;
  Needle: TPCMSearchIndex;
  Selected: array of Boolean;
  Rows: TPageRows;
  Hits: TTextMatches;
  Indexed: TPdfSearchPage;
  Page, I, Changed, Limit: Integer;

  procedure CheckCancel;
  begin
    if (CancelEvent <> 0) and (WaitForSingleObject(CancelEvent, 0) = WAIT_OBJECT_0) then
      raise EPdfRenderCancelled.Create('Text replacement canceled');
  end;

  procedure Refuse(PageNumber, Count: Integer; const Reason: string);
  var
    N: Integer;
  begin
    Inc(Report.Skipped[trsRefused], Count);
    N := Length(Report.Refusals);
    if N < 10 then
    begin
      SetLength(Report.Refusals, N + 1);
      Report.Refusals[N] := Format('Page %d: %s', [PageNumber, Reason]);
    end;
  end;

  procedure RewritePage(PageNumber: Integer; const Found: TTextMatches; HitIndex: Integer);
  var
    ProgramData: TPdfPageProgram;
    PageRef: TQObj;
    Shows: TTextShows;
    Show: TTextShow;
    Matches: TShowMatches;
    Spans: TReplacementRanges;
    Written: TStringArray;
    Buffer: TMemoryStream;
    Data, Draft, Rewritten: RawByteString;
    Crop: TPdfRect;
    First, After, J, K, N, StartShow, LastWrapped: Integer;
    Replay, Styled: Boolean;

    procedure AssignHit(const Hit: TTextMatch);
    var
      Reason: TTextReplaceSkip;
      ShowIndex, RangeIndex: Integer;
    begin
      Reason := ChooseMatch(Doc, PageNumber, Hit, Shows, Matches, ShowIndex, RangeIndex);
      if ShowIndex < 0 then
      begin
        if Reason = trsRefused then Refuse(PageNumber, 1, 'The match overlaps more than one text location')
        else Inc(Report.Skipped[Reason]);
        Exit;
      end;
      if Matches[ShowIndex][RangeIndex].Assigned then
        Refuse(PageNumber, 1, 'More than one search hit points to the same text range')
      else Matches[ShowIndex][RangeIndex].Assigned := True;
    end;

    procedure CollectSpans(var NextShow: Integer; ThroughShow: Integer);
    var
      LastShow, I, Used, Offset: Integer;
      Range: TReplacementRange;
    begin
      LastShow := ThroughShow;
      I := NextShow;
      N := 0;
      while I <= LastShow do
      begin
        for Range in Matches[I] do
          if Range.Assigned then
          begin
            Inc(N);
            LastShow := Max(LastShow, Max(Range.LastShow, Shows[I].StyledRunEnd));
          end;
        Inc(I);
      end;
      SetLength(Spans, N);
      Used := 0;
      Offset := 0;
      for I := NextShow to LastShow do
      begin
        if (I > NextShow) and (Shows[I].RowGap > 0) then Inc(Offset);
        for Range in Matches[I] do
          if Range.Assigned then
          begin
            Spans[Used] := Range;
            Inc(Spans[Used].First, Offset);
            Inc(Spans[Used].After, Offset);
            Inc(Used);
          end;
        Inc(Offset, Length(Shows[I].Content));
      end;
      Show := Shows[NextShow];
      Replay := False;
      Styled := (N > 0) and (Shows[NextShow].StyledRunEnd > NextShow);
      if LastShow > NextShow then
      begin
        // Rewrite the shows used by the assigned hits. Preserve the advance
        // to the first untouched show and keep its original content bytes.
        Show.Content := ShowText(Shows, NextShow, LastShow);
        Show.After := Shows[LastShow].After;
        for I := NextShow + 1 to LastShow do
        begin
          Show.Advance := Show.Advance + Shows[I].Advance;
          Replay := Replay or Shows[I].InterveningOps;
          Styled := Styled or Shows[I].SeparateRuns;
        end;
        Show.Bounds := TextBounds(Show.FontState, Show.Matrix, Show.Advance);
        if Replay then Show.Advance := Shows[NextShow].Advance;
      end;
      NextShow := LastShow + 1;
    end;

    function RewriteRuns(FirstShow, StopShow: Integer): RawByteString;
    var
      Output, Part: TMemoryStream;
      Piece: TTextShow;
      Range: TReplacementRange;
      Text, PieceDraft: RawByteString;
      IgnoreRows: TStringArray;
      StartByte, StopByte, Cursor, RangeIndex, I, Last: Integer;
      Shift, Width: Double;
    begin
      // Each untouched fragment keeps its original font, colour and marked-
      // content scope. Only the run where a match begins paints its replacement.
      Output := TMemoryStream.Create;
      Part := nil;
      try
        Part := TMemoryStream.Create;
        StartByte := 1;
        RangeIndex := 0;
        Shift := 0;
        for I := FirstShow to StopShow - 1 do
        begin
          Piece := Shows[I];
          if I > FirstShow then
          begin
            Last := Shows[I - 1].After;
            if Piece.First > Last then Output.WriteBuffer(Data[Last], Piece.First - Last);
          end;
          StopByte := StartByte + Length(Piece.Content);
          Cursor := StartByte;
          Part.Size := 0;
          while RangeIndex < Length(Spans) do
          begin
            Range := Spans[RangeIndex];
            if Range.First >= StopByte then Break;
            if Range.First >= StartByte then
            begin
              if Range.First < Cursor then raise EPdf.Create('The matches share a single glyph');
              if Range.First > Cursor then Part.WriteBuffer(Piece.Content[Cursor - StartByte + 1], Range.First - Cursor);
              if Options.Replacement <> '' then Part.WriteBuffer(Options.Replacement[1], Length(Options.Replacement));
            end;
            Cursor := Min(Range.After, StopByte);
            if Range.After > StopByte then Break;
            Inc(RangeIndex);
          end;
          if Cursor < StopByte then Part.WriteBuffer(Piece.Content[Cursor - StartByte + 1], StopByte - Cursor);
          SetString(Text, PAnsiChar(Part.Memory), Part.Size);
          if Text = Piece.Content then
          begin
            // Move the surviving source bytes without recoding their glyphs.
            Width := Piece.PaintedAdvance;
            PieceDraft := Copy(Data, Piece.First, Piece.After - Piece.First);
            if Shift <> 0 then
              PieceDraft := AdvanceOnly(Shift, Piece.FontState) + ' ' + PieceDraft + ' ' +
                AdvanceOnly(-Shift, Piece.FontState);
          end
          else if Text = '' then
          begin
            Width := 0;
            PieceDraft := Piece.Prefix + AdvanceOnly(Piece.Advance, Piece.FontState);
          end
          else begin
            if Shift <> 0 then
            begin
              Piece.Prefix := Piece.Prefix + AdvanceOnly(Shift, Piece.FontState) + ' ';
              Piece.Matrix := Compose(Piece.Matrix, Translation(Shift, 0));
              Piece.FromLine := Piece.FromLine + Shift;
              Piece.Advance := Piece.Advance - Shift;
            end;
            PieceDraft := BuildTextRewrite(Q, Piece, Crop, Text, IgnoreRows, @Width);
          end;
          Output.WriteBuffer(PieceDraft[1], Length(PieceDraft));
          Shift := Shift + Width - Shows[I].PaintedAdvance;
          StartByte := StopByte;
        end;
        SetString(Result, PAnsiChar(Output.Memory), Output.Size);
      finally
        Part.Free;
        Output.Free;
      end;
    end;

  begin
    PageRef := Q.Page(PageNumber);
    ProgramData := nil;
    Buffer := nil;
    try
      try
        ProgramData := TPdfPageProgram.Create(Q, PageRef);
        Data := ProgramData.Data;
        Shows := ReadPageShows(Q, PageRef, Data, True);
        Crop := Doc.PageBounds(PageNumber);
        Matches := FindShowMatches(Shows, Crop, Needle, Options.MatchCase, Options.WholeWords);
      except
        on E: EPdf do
        begin
          if HitIndex >= 0 then Refuse(PageNumber, 1, E.Message)
          else Refuse(PageNumber, Length(Found), E.Message);
          Exit;
        end;
      end;

      // A content stream can contain text outside the display clip. Only a
      // range reached by a real Find hit is eligible for replacement.
      if HitIndex >= 0 then AssignHit(Found[HitIndex])
      else
        for J := 0 to High(Found) do
        begin
          CheckCancel;
          AssignHit(Found[J]);
        end;

      Buffer := TMemoryStream.Create;
      First := 0;
      After := 0;
      J := 0;
      while J < Length(Shows) do
      begin
        StartShow := J;
        LastWrapped := StartShow;
        if (Shows[J].ParagraphFirst = J) and (Shows[J].ParagraphLast > J) then
          for K := J to Shows[J].ParagraphLast do
            for N := 0 to High(Matches[K]) do
              if Matches[K][N].Assigned and (Matches[K][N].LastShow > K) then
                LastWrapped := Shows[J].ParagraphLast;
        if (LastWrapped = StartShow) and (Length(Matches[StartShow]) = 0) then
        begin
          Inc(J);
          Continue;
        end;
        CollectSpans(J, LastWrapped);
        if N = 0 then Continue;
        CheckCancel;
        if Show.FontState.Mode = 3 then
        begin
          Inc(Report.Skipped[trsScannedText], N);
          Continue;
        end;
        if not (Show.FontState.Mode in [0..2]) then
        begin
          Inc(Report.Skipped[trsNotEditable], N);
          Continue;
        end;
        try
          Rewritten := ReplaceRanges(Show.Content, Options.Replacement, Spans);
          if Rewritten = Show.Content then
          begin
            Inc(Report.Replaced, N);
            Continue;
          end;
          if LastWrapped > StartShow then
            Draft := BuildParagraphRewrite(Q, Shows, StartShow, LastWrapped, Crop, Data, Rewritten, Written)
          else if Styled then
          begin
            Draft := RewriteRuns(StartShow, J);
            if Trim(Rewritten) = '' then Written := nil
            else Written := TStringArray.Create(Trim(Rewritten));
          end
          else Draft := BuildTextRewrite(Q, Show, Crop, Rewritten, Written);
        except
          on E: EMissingReplacementGlyph do
          begin
            Inc(Report.Skipped[trsMissingGlyphs], N);
            Continue;
          end;
          on E: EPdf do
          begin
            Refuse(PageNumber, N, E.Message);
            Continue;
          end;
        end;
        if First = 0 then First := Show.First
        else if Show.First > After then Buffer.WriteBuffer(Data[After], Show.First - After);
        Buffer.WriteBuffer(Draft[1], Length(Draft));
        // Retain the original line matrix, text settings and cursor at each
        // repositioning operation. A later relative Td or T* depends on them.
        if Replay and not Styled and (LastWrapped = StartShow) then
          for K := StartShow + 1 to J - 1 do
          begin
            After := Shows[K - 1].After;
            if Shows[K].First > After then Buffer.WriteBuffer(Data[After], Shows[K].First - After);
            Draft := ' ' + AdvanceOnly(Shows[K].Advance, Shows[K].FontState) + ' ';
            Buffer.WriteBuffer(Draft[1], Length(Draft));
          end;
        After := Show.After;
        K := Length(Rows[PageNumber]);
        SetLength(Rows[PageNumber], K + Length(Written));
        for Draft in Written do
        begin
          Rows[PageNumber][K] := Draft;
          Inc(K);
        end;
        Inc(Report.Replaced, N);
      end;
      if First = 0 then Exit;
      CheckCancel;
      SetString(Draft, PAnsiChar(Buffer.Memory), Buffer.Size);
      ProgramData.Replace(First, After, Draft);
      Report.Pages[Changed] := PageNumber;
      Inc(Changed);
    finally
      Buffer.Free;
      ProgramData.Free;
    end;
  end;

begin
  Report := Default(TTextReplaceReport);
  Doc.Require(pcModify);
  Doc.Require(pcCopy);
  if (Length(Options.FindText) > 4096) or (Pos(#0, Options.FindText) <> 0) then
    raise EPdf.Create('Enter a find query up to 4,096 UTF-8 bytes');
  Needle := PCMIndexQuery(Options.FindText, Options.MatchCase);
  if Needle.Used = 0 then raise EPdf.Create('Enter text to find');
  if (Length(Options.Replacement) > 65536) or (Pos(#0, Options.Replacement) <> 0) then
    raise EPdf.Create('Enter replacement text up to 64 KiB without null bytes');
  if (Options.Page < 0) or (Options.Page > Doc.PageCount) or
    ((Options.Page > 0) and (Options.All or (Options.Start < 0))) then
    raise EPdf.Create('The selected text match is invalid');
  SetLength(Selected, Doc.PageCount + 1);
  if Length(Pages) = 0 then
    for I := 1 to Doc.PageCount do Selected[I] := True
  else
    for I in Pages do
    begin
      if (I < 1) or (I > Doc.PageCount) then raise EPdf.Create('Replacement page is out of range');
      Selected[I] := True;
    end;
  if (Options.Page > 0) and not Selected[Options.Page] then
    raise EPdf.Create('The selected match is outside the replacement pages');

  CheckCancel;
  SetLength(Rows, Doc.PageCount + 1);
  SetLength(Report.Pages, Doc.PageCount);
  Changed := 0;
  Q := Doc.OpenObjects;
  NewPdf := nil;
  try
    for Page := 1 to Doc.PageCount do
    begin
      if not Selected[Page] or ((Options.Page > 0) and (Options.Page <> Page)) then Continue;
      CheckCancel;
      try
        Indexed := Doc.IndexSearchPage(Page, Options.MatchCase);
        try
          if not Options.All and (Options.Page = 0) then Limit := 1 else Limit := MaxMatchesPerPage + 1;
          Hits := Indexed.Search(Needle, Limit, Options.WholeWords);
        finally
          Indexed.Free;
        end;
      except
        on E: EPdf do
        begin
          Refuse(Page, 1, E.Message);
          if not Options.All then Break;
          Continue;
        end;
      end;
      if Length(Hits) > MaxMatchesPerPage then raise EPdf.Create('The page has too many matches to replace');
      if Options.All then
      begin
        if Length(Hits) > 0 then RewritePage(Page, Hits, -1);
        Continue;
      end;
      if Options.Page > 0 then
      begin
        I := 0;
        while (I < Length(Hits)) and (Hits[I].Start <> Options.Start) do Inc(I);
        if I = Length(Hits) then raise EPdf.Create('The selected match is no longer on the page');
        RewritePage(Page, Hits, I);
        Break;
      end;
      if Length(Hits) = 0 then Continue;
      RewritePage(Page, Hits, 0);
      Break;
    end;
    SetLength(Report.Pages, Changed);
    CheckCancel;
    if Changed = 0 then Exit(Doc.Bytes);
    Result := Q.Edited;
    CheckCancel;
    NewPdf := TPdfDocument.Create(Result, Doc.Password);
    if NewPdf.PageCount <> Doc.PageCount then raise EPdf.Create('Changing text unexpectedly changed the page count');
    for Page in Report.Pages do
    begin
      CheckCancel;
      CheckWrittenRows(NewPdf, Page, Rows[Page]);
    end;
  finally
    NewPdf.Free;
    Q.Free;
  end;
end;

end.
