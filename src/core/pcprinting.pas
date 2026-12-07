unit pcprinting;

{$mode objfpc}{$H+}{$codepage utf8}{$packrecords c}

interface

uses Windows, SysUtils, pcbase, pcdocument, pcrenderpipe;

type
  TPrintScale = (psFit, psActual, psShrink, psCustom);
  TPrintMode = (pmSingle, pmTwoUp, pmFourUp, pmBooklet, pmMultiple);
  TBookletSide = (bsBoth, bsFront, bsBack);
  TPrintConfig = record
    Pages: TIntArray;
    Scale: TPrintScale;
    Mode: TPrintMode;
    BookletSide: TBookletSide;
    Copies, Columns, Rows, DPI: Integer;
    CustomPercent, Margin: Double;
    Area: TPdfRect;
    HasArea, Borders, RightBinding: Boolean;
    Collate, Reverse, OddOnly, EvenOnly, Gray, Marks: Boolean;
  end;
  TPrintCell = record
    Page: Integer;
    Clip, Area, Bounds: TPdfRect;
    SourceSize: TPageSize;
  end;
  TPrintCells = array of TPrintCell;

function DefaultPrint(const Pages: TIntArray): TPrintConfig;
function PrintPlan(const Config: TPrintConfig): TIntArray;
function PrintScale(const Value: string): TPrintScale;
function PrintMode(const Value: string): TPrintMode;
function BookletSide(const Value: string): TBookletSide;
function PrintPaper(Doc: TPdfDocument; Page: Integer; const Name, Orientation: string): TPageSize;
function PrintSheetCount(const Plan: TIntArray; const Config: TPrintConfig): Integer;
function PrintSheet(Doc: TPdfDocument; const Config: TPrintConfig; const Plan: TIntArray;
  Sheet: Integer; const Paper: TPageSize): TPrintCells;
function RenderPrintSheet(Doc: TPdfDocument; Renderer: TPdfRenderClient; const Config: TPrintConfig;
  const Plan: TIntArray; Sheet: Integer; const Paper: TPageSize; DPI: Integer): TPixels;
function ExportPrintPdf(Doc: TPdfDocument; Renderer: TPdfRenderClient; const Config: TPrintConfig;
  const Paper: TPageSize; AsImage: Boolean): TBytes;
procedure PrintDocument(Doc: TPdfDocument; const Title, PrinterName: string;
  const Config: TPrintConfig);
procedure PrintToDevice(Doc: TPdfDocument; const Title: string; DC: HDC;
  const Config: TPrintConfig);
function PickPrintDevice(Owner: HWND; out Device: HDC; out Copies: Integer; out Collate: Boolean): Boolean;
function AvailablePrinters: TStringArray;

implementation

uses Classes, Types, Math, StrUtils, WinSpool, pcgeometry, pcqpdf, pcqpdfapi, pccontent, pcpages, pcpdfsyntax, pcsession;

const
  NoPrintToFileFlag = $00080000;
  DisableCurrentPageFlag = $00800000;
  PrintTile = 900;

type
  TPrintDialogData = record
    Size: DWORD;
    Owner: HWND;
    DeviceMode, DeviceNames: HGLOBAL;
    Device: HDC;
    Flags: DWORD;
    FromPage, ToPage, MinPage, MaxPage, Copies: Word;
    Instance: HINST;
    CustomData: LPARAM;
    PrintHook, SetupHook, PrintTemplate, SetupTemplate, PrintHandle, SetupHandle: Pointer;
  end;
  TPrintStart = record
    Size: LongInt;
    Name, Output, DataType: PWideChar;
    Flags: DWORD;
  end;

function DialogPrint(var State: TPrintDialogData): LongBool; stdcall; external 'comdlg32.dll' name 'PrintDlgW';
function DialogError: DWORD; stdcall; external 'comdlg32.dll' name 'CommDlgExtendedError';
function StartPrint(DC: HDC; const Job: TPrintStart): LongInt; stdcall; external 'gdi32.dll' name 'StartDocW';
function DefaultPrinter(Name: PWideChar; var Size: DWORD): LongBool; stdcall;
  external 'winspool.drv' name 'GetDefaultPrinterW';

procedure NoAvailablePrinter;
begin
  raise EPdf.Create('Windows has no available printer. Choose Save as PDF to create a print-ready file.');
end;

function DefaultPrint(const Pages: TIntArray): TPrintConfig;
begin
  Result := Default(TPrintConfig);
  Result.Pages := Pages;
  Result.Scale := psFit;
  Result.Copies := 1;
  Result.Columns := 2;
  Result.Rows := 2;
  Result.DPI := 300;
  Result.CustomPercent := 100;
  Result.Marks := True;
  Result.Collate := True;
end;

function PrintScale(const Value: string): TPrintScale;
begin
  case LowerCase(Value) of
    'fit': Result := psFit;
    'actual': Result := psActual;
    'shrink': Result := psShrink;
    'custom': Result := psCustom;
    else raise EPdf.Create('Print scale must be fit, actual, shrink, or custom');
  end;
end;

function PrintMode(const Value: string): TPrintMode;
begin
  case LowerCase(Value) of
    'single': Result := pmSingle;
    'two-up': Result := pmTwoUp;
    'four-up': Result := pmFourUp;
    'booklet': Result := pmBooklet;
    'multiple': Result := pmMultiple;
    else raise EPdf.Create('Choose single, two-up, four-up, booklet, or multiple for the print layout');
  end;
end;

function BookletSide(const Value: string): TBookletSide;
begin
  case LowerCase(Value) of
    'both': Result := bsBoth;
    'front': Result := bsFront;
    'back': Result := bsBack;
    else raise EPdf.Create('Choose both sides, front, or back for the booklet');
  end;
end;

function PrintPlan(const Config: TPrintConfig): TIntArray;
var
  Selection: TIntArray;
  P, N, I, J: Integer;

  procedure AddPair(A, B: Integer);
  begin
    if Config.RightBinding then
    begin
      Result[N] := B;
      Result[N + 1] := A;
    end
    else
    begin
      Result[N] := A;
      Result[N + 1] := B;
    end;
    Inc(N, 2);
  end;

begin
  Result := nil;
  if (Length(Config.Pages) = 0) or (Config.OddOnly and Config.EvenOnly) then
    raise EPdf.Create('Choose printable pages');
  SetLength(Selection, Length(Config.Pages));
  N := 0;
  for P in Config.Pages do
  begin
    if (P < 1) or (P > MaxPages) then raise EPdf.Create('Print page is out of range');
    if (Config.OddOnly and not Odd(P)) or (Config.EvenOnly and Odd(P)) then Continue;
    Selection[N] := P;
    Inc(N);
  end;
  if N = 0 then raise EPdf.Create('The page filter leaves nothing to print');
  SetLength(Selection, N);
  if Config.Reverse then
    for I := 0 to N div 2 - 1 do
    begin
      P := Selection[I];
      Selection[I] := Selection[N - I - 1];
      Selection[N - I - 1] := P;
    end;
  if Config.Mode <> pmBooklet then Exit(Selection);
  N := (N + 3) and not 3;
  SetLength(Selection, N);
  SetLength(Result, N);
  I := 0;
  J := N - 1;
  N := 0;
  while I < J do
  begin
    if Config.BookletSide <> bsBack then AddPair(Selection[J], Selection[I]);
    if Config.BookletSide <> bsFront then AddPair(Selection[I + 1], Selection[J - 1]);
    Inc(I, 2);
    Dec(J, 2);
  end;
  SetLength(Result, N);
end;

procedure PrintGrid(const Config: TPrintConfig; out Columns, Rows: Integer);
begin
  Columns := 1;
  Rows := 1;
  case Config.Mode of
    pmTwoUp, pmBooklet: Columns := 2;
    pmFourUp: begin Columns := 2; Rows := 2; end;
    pmMultiple:
      begin
        Columns := Config.Columns;
        Rows := Config.Rows;
        if (Columns < 1) or (Rows < 1) or (Columns > 99) or (Rows > 99) or (Columns * Rows > 256) then
          raise EPdf.Create('Choose a print grid with at most 256 cells');
      end;
  end;
end;

function PrintPaper(Doc: TPdfDocument; Page: Integer; const Name, Orientation: string): TPageSize;
const
  IsoWidth: array[0..6] of Integer = (841, 594, 420, 297, 210, 148, 105);
  IsoHeight: array[0..6] of Integer = (1189, 841, 594, 420, 297, 210, 148);
var
  Swap: Double;
  Index: Integer;
  Parts: TStringArray;
  Units: string;
  Ratio: Double;
  Settings: TFormatSettings;
begin
  case LowerCase(Name) of
    'page', 'match': Result := Doc.PageSize(Page);
    'letter': begin Result.Width := 612; Result.Height := 792; end;
    'legal': begin Result.Width := 612; Result.Height := 1008; end;
    'tabloid', 'ansi b': begin Result.Width := 792; Result.Height := 1224; end;
    'ansi c': begin Result.Width := 1224; Result.Height := 1584; end;
    'ansi d': begin Result.Width := 1584; Result.Height := 2448; end;
    'ansi e': begin Result.Width := 2448; Result.Height := 3168; end;
    'a0', 'a1', 'a2', 'a3', 'a4', 'a5', 'a6':
      begin
        Index := Ord(Name[2]) - Ord('0');
        Result.Width := IsoWidth[Index] * 72 / 25.4;
        Result.Height := IsoHeight[Index] * 72 / 25.4;
      end;
    else
      begin
        Units := LowerCase(RightStr(Name, 2));
        if Units = 'mm' then Ratio := 72 / 25.4
        else if Units = 'in' then Ratio := 72
        else if Units = 'pt' then Ratio := 1
        else raise EPdf.Create('Choose a paper size or enter dimensions such as 210x297mm');
        Parts := LowerCase(Copy(Name, 1, Length(Name) - 2)).Split(['x']);
        Settings := DefaultFormatSettings;
        Settings.DecimalSeparator := '.';
        if (Length(Parts) <> 2) or not TryStrToFloat(Parts[0], Result.Width, Settings) or
          not TryStrToFloat(Parts[1], Result.Height, Settings) then raise EPdf.Create('Invalid paper dimensions');
        Result.Width := Result.Width * Ratio;
        Result.Height := Result.Height * Ratio;
      end;
  end;
  if IsNan(Result.Width) or IsNan(Result.Height) or IsInfinite(Result.Width) or IsInfinite(Result.Height) or
    (Result.Width < 1) or (Result.Height < 1) or (Result.Width > 14400) or (Result.Height > 14400) then
    raise EPdf.Create('Paper dimensions exceed the supported range');
  case LowerCase(Orientation) of
    'auto': ;
    'portrait', 'landscape':
      if (Result.Width > Result.Height) <> SameText(Orientation, 'landscape') then
      begin
        Swap := Result.Width;
        Result.Width := Result.Height;
        Result.Height := Swap;
      end;
    else raise EPdf.Create('Choose auto, portrait, or landscape');
  end;
end;

function PrintSheetCount(const Plan: TIntArray; const Config: TPrintConfig): Integer;
var
  Columns, Rows: Integer;
begin
  PrintGrid(Config, Columns, Rows);
  Result := (Length(Plan) + Columns * Rows - 1) div (Columns * Rows);
end;

function PrintSheet(Doc: TPdfDocument; const Config: TPrintConfig; const Plan: TIntArray;
  Sheet: Integer; const Paper: TPageSize): TPrintCells;
var
  Columns, Rows, I, J, Column, Row: Integer;
  Width, Height, Stretch, OutputW, OutputH, PrintableW, PrintableH: Double;
  Cell: TPrintCell;
begin
  Result := nil;
  PrintGrid(Config, Columns, Rows);
  if (Sheet < 1) or (Sheet > PrintSheetCount(Plan, Config)) then raise EPdf.Create('Print sheet is out of range');
  if IsNan(Config.Margin) or (Config.Margin < 0) or (Config.Margin * 2 >= Min(Paper.Width, Paper.Height)) then
    raise EPdf.Create('The sheet margin leaves no printable area');
  if Config.HasArea and ((Length(Plan) <> 1) or (Config.Mode <> pmSingle)) then
    raise EPdf.Create('A selected print area requires one page and single-page layout');
  PrintableW := Paper.Width - 2 * Config.Margin;
  PrintableH := Paper.Height - 2 * Config.Margin;
  SetLength(Result, Columns * Rows);
  for I := 0 to High(Result) do
  begin
    J := (Sheet - 1) * Columns * Rows + I;
    if J > High(Plan) then Break;
    Cell := Default(TPrintCell);
    Cell.Page := Plan[J];
    Column := I mod Columns;
    Row := I div Columns;
    Cell.Clip.Left := Config.Margin + Column * PrintableW / Columns;
    Cell.Clip.Right := Config.Margin + (Column + 1) * PrintableW / Columns;
    Cell.Clip.Bottom := Config.Margin + Row * PrintableH / Rows;
    Cell.Clip.Top := Config.Margin + (Row + 1) * PrintableH / Rows;
    if Cell.Page > 0 then
    begin
      Cell.SourceSize := Doc.PageSize(Cell.Page);
      Cell.Area.Right := Cell.SourceSize.Width;
      Cell.Area.Top := Cell.SourceSize.Height;
      if Config.HasArea then
      begin
        if not HasArea(Config.Area) then raise EPdf.Create('Invalid selected print area');
        if (Config.Area.Left < -0.001) or (Config.Area.Bottom < -0.001) or
          (Config.Area.Right > Cell.Area.Right + 0.001) or (Config.Area.Top > Cell.Area.Top + 0.001) then
          raise EPdf.Create('The selected print area is outside the page');
        Cell.Area := IntersectBox(Cell.Area, Config.Area);
        if not HasArea(Cell.Area) then raise EPdf.Create('The selected print area is outside the page');
      end;
      Width := Cell.Area.Right - Cell.Area.Left;
      Height := Cell.Area.Top - Cell.Area.Bottom;
      Stretch := Min((Cell.Clip.Right - Cell.Clip.Left) / Width, (Cell.Clip.Top - Cell.Clip.Bottom) / Height);
      case Config.Scale of
        psActual: Stretch := 1;
        psShrink: Stretch := Min(1.0, Stretch);
        psCustom:
          begin
            if IsNan(Config.CustomPercent) or (Config.CustomPercent < 1) or (Config.CustomPercent > 1000) then
              raise EPdf.Create('Custom print scale must be 1 to 1000 percent');
            Stretch := Config.CustomPercent / 100;
          end;
      end;
      OutputW := Width * Stretch;
      OutputH := Height * Stretch;
      Cell.Bounds.Left := (Cell.Clip.Left + Cell.Clip.Right - OutputW) / 2;
      Cell.Bounds.Bottom := (Cell.Clip.Bottom + Cell.Clip.Top - OutputH) / 2;
      Cell.Bounds.Right := Cell.Bounds.Left + OutputW;
      Cell.Bounds.Top := Cell.Bounds.Bottom + OutputH;
    end;
    Result[I] := Cell;
  end;
end;

type
  TPlacedPixels = record
    Source, Target: TRect;
    Width, Height: Integer;
  end;

function ToPixels(const Box: TPdfRect; DPI: Integer): TRect;
begin
  Result := Types.Rect(Round(Box.Left * DPI / 72), Round(Box.Bottom * DPI / 72),
    Round(Box.Right * DPI / 72), Round(Box.Top * DPI / 72));
end;

function PixelPlacement(const Cell: TPrintCell; DPI: Integer; out Placed: TPlacedPixels): Boolean;
var
  Visible: TPdfRect;
  X, Y: Double;
begin
  if Cell.Page = 0 then Exit(False);
  Visible := IntersectBox(Cell.Clip, Cell.Bounds);
  if not HasArea(Visible) then Exit(False);
  Placed.Target := ToPixels(Visible, DPI);
  if (Placed.Target.Width < 1) or (Placed.Target.Height < 1) then Exit(False);
  X := (Cell.Bounds.Right - Cell.Bounds.Left) * DPI / 72 / (Cell.Area.Right - Cell.Area.Left);
  Y := (Cell.Bounds.Top - Cell.Bounds.Bottom) * DPI / 72 / (Cell.Area.Top - Cell.Area.Bottom);
  if (Cell.SourceSize.Width * X > 1000000) or (Cell.SourceSize.Height * Y > 1000000) then
    raise EPdf.Create('The page would exceed the print resolution limit');
  Placed.Width := Max(1, Round(Cell.SourceSize.Width * X));
  Placed.Height := Max(1, Round(Cell.SourceSize.Height * Y));
  Placed.Source.Left := EnsureRange(Round(Cell.Area.Left * X +
    Placed.Target.Left - Cell.Bounds.Left * DPI / 72), 0, Placed.Width - 1);
  Placed.Source.Top := EnsureRange(Round(Cell.Area.Bottom * Y +
    Placed.Target.Top - Cell.Bounds.Bottom * DPI / 72), 0, Placed.Height - 1);
  Placed.Source.Right := Min(Placed.Width, Placed.Source.Left + Placed.Target.Width);
  Placed.Source.Bottom := Min(Placed.Height, Placed.Source.Top + Placed.Target.Height);
  Placed.Target.Right := Placed.Target.Left + Placed.Source.Width;
  Placed.Target.Bottom := Placed.Target.Top + Placed.Source.Height;
  Result := True;
end;

procedure Grayscale(var Pixels: TPixels);
var
  I, Level: Integer;
begin
  I := 0;
  while I < Length(Pixels.BGRA) do
  begin
    Level := (29 * Pixels.BGRA[I] + 150 * Pixels.BGRA[I + 1] + 77 * Pixels.BGRA[I + 2]) shr 8;
    Pixels.BGRA[I] := Level;
    Pixels.BGRA[I + 1] := Level;
    Pixels.BGRA[I + 2] := Level;
    Inc(I, 4);
  end;
end;

function RenderPrintSheet(Doc: TPdfDocument; Renderer: TPdfRenderClient; const Config: TPrintConfig;
  const Plan: TIntArray; Sheet: Integer; const Paper: TPageSize; DPI: Integer): TPixels;
var
  Cells: TPrintCells;
  Cell: TPrintCell;
  Placed: TPlacedPixels;
  Pixels: TPixels;
  Border: TRect;
  X, Y: Integer;

  procedure Outline(const Box: TRect);
  var
    C, R: Integer;
  begin
    if (Box.Width < 2) or (Box.Height < 2) then Exit;
    for C := Box.Left to Box.Right - 1 do
    begin
      PLongWord(@Result.BGRA[(Box.Top * Result.Width + C) * 4])^ := $FF555555;
      PLongWord(@Result.BGRA[((Box.Bottom - 1) * Result.Width + C) * 4])^ := $FF555555;
    end;
    for R := Box.Top to Box.Bottom - 1 do
    begin
      PLongWord(@Result.BGRA[(R * Result.Width + Box.Left) * 4])^ := $FF555555;
      PLongWord(@Result.BGRA[(R * Result.Width + Box.Right - 1) * 4])^ := $FF555555;
    end;
  end;

begin
  Doc.Require(pcPrint);
  if (DPI < 12) or (DPI > 600) then raise EPdf.Create('Print resolution is outside its supported range');
  if not (pcPrintHigh in Doc.Access.Allowed) and (DPI > 150) then
    raise EPdfPermission.Create('The PDF allows printing at up to 150 DPI');
  Result := Default(TPixels);
  Result.Width := Max(1, Round(Paper.Width * DPI / 72));
  Result.Height := Max(1, Round(Paper.Height * DPI / 72));
  if Int64(Result.Width) * Result.Height > 32000000 then raise EPdf.Create('Choose a lower print resolution for this paper size');
  SetLength(Result.BGRA, Result.Width * Result.Height * 4);
  FillChar(Result.BGRA[0], Length(Result.BGRA), 255);
  Cells := PrintSheet(Doc, Config, Plan, Sheet, Paper);
  for Cell in Cells do
  begin
    if not PixelPlacement(Cell, DPI, Placed) then Continue;
    if Renderer <> nil then
      Pixels := Renderer.Render(Doc.Bytes, Doc.Password, Cell.Page, Placed.Width, Placed.Height,
        0, Placed.Source, Config.Marks, True)
    else Pixels := Doc.Render(Cell.Page, Placed.Width, Placed.Height, 0, Placed.Source, Config.Marks, True);
    if Config.Gray then Grayscale(Pixels);
    for Y := 0 to Pixels.Height - 1 do
    begin
      X := ((Placed.Target.Top + Y) * Result.Width + Placed.Target.Left) * 4;
      Move(Pixels.BGRA[Y * Pixels.Width * 4], Result.BGRA[X], Pixels.Width * 4);
    end;
    if Config.Borders then
    begin
      Border := ToPixels(Cell.Clip, DPI);
      Outline(Border);
    end;
  end;
end;

function NumberArray(Q: TQPdf; const Values: array of Double): TQObj;
var
  V: Double;
begin
  Result := Q.NewArray;
  for V in Values do Q.Add(Result, Q.NewNumber(V));
end;

function NativeBox(Q: TQPdf; Value: TQObj; out Box: TPdfRect): Boolean;
var
  I: Integer;
  Values: array[0..3] of Double;
begin
  if Q.Count(Value) <> 4 then Exit(False);
  for I := 0 to 3 do
  begin
    if not Q.IsNumber(Q.Item(Value, I)) then Exit(False);
    Values[I] := Q.NumberValue(Q.Item(Value, I));
    if IsNan(Values[I]) or IsInfinite(Values[I]) or (Abs(Values[I]) > 1000000) then Exit(False);
  end;
  Box.Left := Min(Values[0], Values[2]);
  Box.Right := Max(Values[0], Values[2]);
  Box.Bottom := Min(Values[1], Values[3]);
  Box.Top := Max(Values[1], Values[3]);
  Result := HasArea(Box);
end;

function UprightAppearance(const Placement: TPdfAffine; const Rect: TPdfRect; Turns: Integer): TPdfAffine;
var
  X, Y: Double;
  Rotation: TPdfAffine;
begin
  // ISO 32000-1 12.5.3 anchors NoRotate at the annotation's upper left.
  X := Rect.Left;
  Y := Rect.Top;
  case Turns of
    1: Rotation := Affine(0, 1, -1, 0, X + Y, Y - X);
    2: Rotation := Affine(-1, 0, 0, -1, 2 * X, 2 * Y);
    3: Rotation := Affine(0, -1, 1, 0, X - Y, Y + X);
    else Exit(Placement);
  end;
  Result := Compose(Rotation, Placement);
end;

function PrintedForm(Doc: TPdfDocument; Source, Target: TQPdf; Page: Integer; Marks: Boolean): TQObj;
var
  PageRef, ObjectRef, Dict, Resource, XObjects, PropertyList, Layer, Group, Annotations, Annot, Normal, M: TQObj;
  Box, Rect, Extent: TPdfRect;
  Transform: TPdfAffine;
  ProgramText, LabelText, LayerName: RawByteString;
  I, Count, Flags, Turns: Integer;
  SX, SY: Double;
begin
  PageRef := Source.Page(Page);
  Box := Doc.PageBounds(Page);
  if not HasArea(Box) then raise EPdf.Create('A printed page has invalid bounds');
  ProgramText := 'q'#10 + Source.PageProgram(PageRef) + #10'Q'#10;
  Resource := Source.InheritedKey(PageRef, '/Resources');
  if Source.IsDict(Resource) then Resource := Target.Foreign(Source, Resource)
  else Resource := Target.NewDict;
  Resource := CopyDictionary(Target, Resource);
  if Marks then
  begin
    Turns := Source.IntegerValue(Source.InheritedKey(PageRef, '/Rotate')) mod 360;
    Turns := (((Turns + 360) mod 360 + 45) div 90) mod 4;
    XObjects := CopyDictionary(Target, Target.Key(Resource, '/XObject'));
    PropertyList := CopyDictionary(Target, Target.Key(Resource, '/Properties'));
    Annotations := Source.Key(PageRef, '/Annots');
    Count := Source.Count(Annotations);
    if Count > 10000 then raise EPdf.Create('Page exceeds the print annotation limit');
    for I := 0 to Count - 1 do
    begin
      Annot := Source.Item(Annotations, I);
      Flags := Source.IntegerValue(Source.Key(Annot, '/F')) and $3FF;
      if (Flags and 4 = 0) or (Flags and 3 <> 0) or not NativeBox(Source, Source.Key(Annot, '/Rect'), Rect) then Continue;
      Normal := Source.Key(Source.Key(Annot, '/AP'), '/N');
      if Source.IsDict(Normal) then
      begin
        LabelText := Source.NameValue(Source.Key(Annot, '/AS'));
        if LabelText = '' then Continue;
        Normal := Source.Key(Normal, LabelText);
      end;
      if not Source.IsStream(Normal) then Continue;
      Dict := qpdf_oh_get_dict(Source.Handle, Normal);
      if not NativeBox(Source, Source.Key(Dict, '/BBox'), Extent) then Continue;
      M := Source.Key(Dict, '/Matrix');
      if Source.Count(M) = 6 then
      begin
        Transform := Affine(Source.NumberValue(Source.Item(M, 0)), Source.NumberValue(Source.Item(M, 1)),
          Source.NumberValue(Source.Item(M, 2)), Source.NumberValue(Source.Item(M, 3)),
          Source.NumberValue(Source.Item(M, 4)), Source.NumberValue(Source.Item(M, 5)));
        Extent := MapBox(Transform, Extent);
      end;
      if not HasArea(Extent) then Continue;
      SX := (Rect.Right - Rect.Left) / (Extent.Right - Extent.Left);
      SY := (Rect.Top - Rect.Bottom) / (Extent.Top - Extent.Bottom);
      Transform := Affine(SX, 0, 0, SY, Rect.Left - SX * Extent.Left, Rect.Bottom - SY * Extent.Bottom);
      // Text annotations have implicit NoRotate even when the flag is clear.
      if (Flags and 16 <> 0) or (Source.NameValue(Source.Key(Annot, '/Subtype')) = '/Text') then
        Transform := UprightAppearance(Transform, Rect, Turns);
      LabelText := '/PCprintAnnot' + IntToStr(I);
      while Target.Has(XObjects, LabelText) do LabelText := LabelText + 'a';
      Target.Put(XObjects, LabelText, Target.Foreign(Source, Normal));
      Layer := Source.Key(Annot, '/OC');
      if Source.IsDict(Layer) then
      begin
        LayerName := '/PCprintLayer' + IntToStr(I);
        while Target.Has(PropertyList, LayerName) do LayerName := LayerName + 'a';
        Target.Put(PropertyList, LayerName, Target.Foreign(Source, Layer));
        ProgramText := ProgramText + '/OC ' + LayerName + ' BDC'#10;
      end;
      ProgramText := ProgramText + 'q ' + PdfMatrixOperands(Transform) + ' cm ' + LabelText + ' Do Q'#10;
      if Source.IsDict(Layer) then ProgramText := ProgramText + 'EMC'#10;
    end;
    Target.Put(Resource, '/XObject', XObjects);
    if Length(Target.Keys(PropertyList)) > 0 then Target.Put(Resource, '/Properties', PropertyList);
  end;
  ObjectRef := Target.NewStream(ProgramText);
  Dict := qpdf_oh_get_dict(Target.Handle, ObjectRef);
  Target.Put(Dict, '/Type', Target.NewName('/XObject'));
  Target.Put(Dict, '/Subtype', Target.NewName('/Form'));
  Target.Put(Dict, '/BBox', NumberArray(Target, [Box.Left, Box.Bottom, Box.Right, Box.Top]));
  Target.Put(Dict, '/Resources', Resource);
  Group := Source.Key(PageRef, '/Group');
  if Source.IsDict(Group) then Target.Put(Dict, '/Group', Target.Foreign(Source, Group));
  Result := ObjectRef;
end;

procedure FreezePrintLayers(Q: TQPdf; Props: TQObj);
var
  Groups, Setting, UsageRules, Rule, Categories, Members, Layer, LayerUse, Value, OnList, OffList: TQObj;
  State: array of Boolean;
  Count, I, J, M: Integer;
  Category, Preference: string;
  Identifiers: TStringList;

  function IndexOf(Obj: TQObj): Integer;
  var
    At: Integer;
  begin
    At := Identifiers.IndexOf(IntToStr(Q.ObjId(Obj)));
    if At < 0 then Exit(-1);
    Result := PtrInt(Identifiers.Objects[At]) - 1;
  end;

  procedure ExplicitState(List: TQObj; Shown: Boolean);
  var
    K, Index: Integer;
  begin
    if Q.Count(List) > 10000 then raise EPdf.Create('The layers exceed the print limit');
    for K := 0 to Q.Count(List) - 1 do
    begin
      Index := IndexOf(Q.Item(List, K));
      if Index >= 0 then State[Index] := Shown;
    end;
  end;

  procedure ApplyRule(Index: Integer);
  var
    K: Integer;
    OnState, OffState: Boolean;
  begin
    if Index < 0 then Exit;
    Layer := Q.Item(Groups, Index);
    LayerUse := Q.Key(Layer, '/Usage');
    OnState := False;
    OffState := False;
    for K := 0 to Q.Count(Categories) - 1 do
    begin
      Category := Q.NameValue(Q.Item(Categories, K));
      if (Category <> '/View') and (Category <> '/Print') and (Category <> '/Export') then Continue;
      Value := Q.Key(Q.Key(LayerUse, Category), Category + 'State');
      Preference := Q.NameValue(Value);
      OnState := OnState or (Preference = '/ON');
      OffState := OffState or (Preference = '/OFF');
    end;
    if OffState or OnState then State[Index] := not OffState;
  end;

begin
  Groups := Q.Key(Props, '/OCGs');
  Count := Q.Count(Groups);
  if Count = 0 then Exit;
  if Count > 10000 then raise EPdf.Create('The layers exceed the print limit');
  Identifiers := TStringList.Create;
  try
    Identifiers.Sorted := True;
    Identifiers.Duplicates := dupIgnore;
    Setting := Q.Key(Props, '/D');
    if not Q.IsDict(Setting) then
    begin
      Setting := Q.NewDict;
      Q.Put(Props, '/D', Setting);
    end;
    SetLength(State, Count);
    for I := 0 to Count - 1 do
    begin
      Layer := Q.Item(Groups, I);
      if Q.ObjId(Layer) > 0 then Identifiers.AddObject(IntToStr(Q.ObjId(Layer)), TObject(PtrInt(I + 1)));
      State[I] := Q.NameValue(Q.Key(Setting, '/BaseState')) <> '/OFF';
    end;
    ExplicitState(Q.Key(Setting, '/ON'), True);
    ExplicitState(Q.Key(Setting, '/OFF'), False);
    UsageRules := Q.Key(Setting, '/AS');
    if Q.Count(UsageRules) > 1000 then raise EPdf.Create('The layer rules exceed the print limit');
    for I := 0 to Q.Count(UsageRules) - 1 do
    begin
      Rule := Q.Item(UsageRules, I);
      if Q.NameValue(Q.Key(Rule, '/Event')) <> '/Print' then Continue;
      Categories := Q.Key(Rule, '/Category');
      Members := Q.Key(Rule, '/OCGs');
      if (Q.Count(Categories) > 32) or (Q.Count(Members) > 10000) then raise EPdf.Create('The layer rule exceeds the print limit');
      if Q.IsNull(Members) then
        for M := 0 to Count - 1 do ApplyRule(M)
      else
        for J := 0 to Q.Count(Members) - 1 do ApplyRule(IndexOf(Q.Item(Members, J)));
    end;
    OnList := Q.NewArray;
    OffList := Q.NewArray;
    for I := 0 to Count - 1 do
    begin
      Layer := Q.Item(Groups, I);
      Q.Remove(Layer, '/Usage');
      if State[I] then Q.Add(OnList, Layer) else Q.Add(OffList, Layer);
    end;
    Q.Put(Setting, '/ON', OnList);
    Q.Put(Setting, '/OFF', OffList);
    Q.Put(Setting, '/BaseState', Q.NewName('/ON'));
    Q.Remove(Setting, '/AS');
    Q.Remove(Props, '/Configs');
  finally
    Identifiers.Free;
  end;
end;

function ExportPrintPdf(Doc: TPdfDocument; Renderer: TPdfRenderClient; const Config: TPrintConfig;
  const Paper: TPageSize; AsImage: Boolean): TBytes;
var
  Q, Source: TQPdf;
  PageRef, XObjects, Res, Layers: TQObj;
  Plan: TIntArray;
  Drawings: TQObjects;
  Cells: TPrintCells;
  Cell: TPrintCell;
  Sheet, Sheets, Copies, N, DPI: Integer;
  Budget: Int64;
  Raster: TPixels;
  Visible, SourceDisplay: TPdfRect;
  Text, Resource: RawByteString;
  ScaleX, ScaleY: Double;
  Matrix: TPdfAffine;

  function ClipOperator(const Box: TPdfRect): RawByteString;
  begin
    Result := PdfNumber(Box.Left) + ' ' + PdfNumber(Paper.Height - Box.Top) + ' ' +
      PdfNumber(Box.Right - Box.Left) + ' ' + PdfNumber(Box.Top - Box.Bottom) + ' re ';
  end;

begin
  Doc.Require(pcPrint);
  if not AsImage then
  begin
    Doc.Require(pcCopy);
    Doc.Require(pcPrintHigh);
    if Config.Gray then raise EPdf.Create('Choose image output for a grayscale PDF');
    if Config.HasArea then raise EPdf.Create('Choose image output to export only the selected area');
  end;
  Plan := PrintPlan(Config);
  Sheets := PrintSheetCount(Plan, Config);
  Copies := Config.Copies;
  if (Copies < 1) or (Copies > 999) or (Int64(Sheets) * Copies > 5000) then
    raise EPdf.Create('The print output would exceed 5000 sheets');
  DPI := Config.DPI;
  if AsImage then
  begin
    if (DPI < 72) or (DPI > 600) then raise EPdf.Create('Print resolution must be 72 to 600 DPI');
    Budget := Int64(Round(Paper.Width * DPI / 72)) * Round(Paper.Height * DPI / 72) * Sheets;
    if Budget > 90000000 then raise EPdf.Create('Choose a lower resolution or split the image print job');
  end;
  Q := TQPdf.Create;
  Source := nil;
  try
    if AsImage then SetLength(Drawings, Sheets)
    else
    begin
      Source := Doc.OpenObjects;
      SetLength(Drawings, Doc.PageCount);
      Layers := Source.Key(Source.Root, '/OCProperties');
      if Source.IsDict(Layers) then
      begin
        Layers := Q.Foreign(Source, Layers);
        FreezePrintLayers(Q, Layers);
        Q.Put(Q.Root, '/OCProperties', Layers);
      end;
      Q.Put(Q.Root, '/Version', Q.NewName('/1.7'));
    end;
    for N := 0 to Sheets * Copies - 1 do
    begin
      if Config.Collate then Sheet := N mod Sheets + 1 else Sheet := N div Copies + 1;
      AddBlank(Q, 0, Paper.Width, Paper.Height);
      PageRef := Q.Page(Q.PageCount);
      if AsImage then
      begin
        if Drawings[Sheet - 1] = 0 then
        begin
          Raster := RenderPrintSheet(Doc, Renderer, Config, Plan, Sheet, Paper, DPI);
          Drawings[Sheet - 1] := CreateRasterImage(Q, Raster);
        end;
        Resource := AddResource(Q, PageRef, '/XObject', '/PCprint', Drawings[Sheet - 1]);
        Q.Put(PageRef, '/Contents', Q.NewStream('q ' + PdfNumber(Paper.Width) + ' 0 0 ' +
          PdfNumber(Paper.Height) + ' 0 0 cm ' + Resource + ' Do Q'#10));
      end
      else
      begin
        Cells := PrintSheet(Doc, Config, Plan, Sheet, Paper);
        Res := CopyDictionary(Q, Q.Key(PageRef, '/Resources'));
        XObjects := Q.NewDict;
        Text := '';
        for Cell in Cells do
        begin
          if Cell.Page = 0 then Continue;
          Visible := IntersectBox(Cell.Clip, Cell.Bounds);
          if not HasArea(Visible) then Continue;
          if Drawings[Cell.Page - 1] = 0 then Drawings[Cell.Page - 1] := PrintedForm(Doc, Source, Q, Cell.Page, Config.Marks);
          Resource := '/PCprintPage' + IntToStr(Cell.Page);
          Q.Put(XObjects, Resource, Drawings[Cell.Page - 1]);
          Matrix := Doc.DisplayMatrix(Cell.Page);
          SourceDisplay := MapBox(Matrix, Doc.PageBounds(Cell.Page));
          ScaleX := (Cell.Bounds.Right - Cell.Bounds.Left) / (Cell.Area.Right - Cell.Area.Left);
          ScaleY := (Cell.Bounds.Top - Cell.Bounds.Bottom) / (Cell.Area.Top - Cell.Area.Bottom);
          Matrix := Compose(Affine(ScaleX * Cell.SourceSize.Width / SourceDisplay.Right, 0, 0,
            -ScaleY * Cell.SourceSize.Height / SourceDisplay.Top, Cell.Bounds.Left - Cell.Area.Left * ScaleX,
            Paper.Height - Cell.Bounds.Bottom + Cell.Area.Bottom * ScaleY), Matrix);
          Text := Text + 'q ' + ClipOperator(Visible) + 'W n ' + PdfMatrixOperands(Matrix) + ' cm ' + Resource + ' Do Q'#10;
          if Config.Borders then Text := Text + 'q 0.33 G 0.5 w ' + ClipOperator(Cell.Clip) + 'S Q'#10;
        end;
        Q.Put(Res, '/XObject', XObjects);
        Q.Put(PageRef, '/Resources', Res);
        Q.Put(PageRef, '/Contents', Q.NewStream(Text));
      end;
    end;
    Result := Q.Rewrite;
    VerifyPdf(Result, '');
  finally
    Source.Free;
    Q.Free;
  end;
end;

function AvailablePrinters: TStringArray;
type
  PPrinterInfo4Pas = ^TPrinterInfo4Pas;
  TPrinterInfo4Pas = packed record
    PrinterName, ServerName: PWideChar;
  end;
var
  Required, Returned: DWORD;
  Buffer: TBytes;
  Info: PPrinterInfo4Pas;
  I: Integer;
  Name: string;
begin
  Result := nil;
  Required := 0;
  Returned := 0;
  EnumPrintersW(PRINTER_ENUM_LOCAL or PRINTER_ENUM_CONNECTIONS, nil, 4, nil, 0, @Required, @Returned);
  if Required = 0 then Exit;
  SetLength(Buffer, Required);
  if not EnumPrintersW(PRINTER_ENUM_LOCAL or PRINTER_ENUM_CONNECTIONS, nil, 4,
    @Buffer[0], Required, @Required, @Returned) then Exit;
  Info := PPrinterInfo4Pas(@Buffer[0]);
  for I := 0 to Integer(Returned) - 1 do
  begin
    Name := UTF8Encode(UnicodeString(Info^.PrinterName));
    if Name <> '' then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Name;
    end;
    Inc(Info);
  end;
end;

function PickPrintDevice(Owner: HWND; out Device: HDC; out Copies: Integer; out Collate: Boolean): Boolean;
var
  State: TPrintDialogData;
  Code, Required, Returned: DWORD;
begin
  // Level 4 checks locally known queues without contacting network printers.
  Required := 0;
  Returned := 0;
  if EnumPrintersW(PRINTER_ENUM_LOCAL or PRINTER_ENUM_CONNECTIONS, nil, 4, nil, 0, @Required, @Returned) then
  begin
    if Returned = 0 then NoAvailablePrinter;
  end
  else if GetLastError = RPC_S_SERVER_UNAVAILABLE then NoAvailablePrinter;

  State := Default(TPrintDialogData);
  State.Size := SizeOf(State);
  State.Owner := Owner;
  // The app's layout owns the source range, including imposition.
  State.Flags := PD_RETURNDC or PD_NOSELECTION or PD_NOPAGENUMS or DisableCurrentPageFlag or
    NoPrintToFileFlag or PD_HIDEPRINTTOFILE;
  State.MinPage := 1;
  State.MaxPage := 1;
  State.FromPage := 1;
  State.ToPage := 1;
  State.Copies := 1;
  Device := 0;
  try
    Result := DialogPrint(State);
    if not Result then
    begin
      Code := DialogError();
      case Code of
        0: ;
        PDERR_NODEVICES, PDERR_NODEFAULTPRN, PDERR_PRINTERNOTFOUND: NoAvailablePrinter;
        else raise EPdf.CreateFmt('Windows could not open print setup (%x)', [Code]);
      end;
      Exit;
    end;
    if State.Device = 0 then raise EPdf.Create('Windows did not return a printer device');
    Device := State.Device;
    Copies := Max(1, State.Copies);
    Collate := (State.Flags and PD_COLLATE) <> 0;
  finally
    if State.DeviceMode <> 0 then GlobalFree(State.DeviceMode);
    if State.DeviceNames <> 0 then GlobalFree(State.DeviceNames);
    if (Device = 0) and (State.Device <> 0) then DeleteDC(State.Device);
  end;
end;

procedure DrawPrintPage(Doc: TPdfDocument; DC: HDC; const Cell: TPrintCell;
  const Config: TPrintConfig; DpiX, DpiY: Integer);
var
  Pixels: TPixels;
  Info: Windows.TBitmapInfo;
  Placed: TPlacedPixels;
  Area, Target, Clip: TRect;
  DPI, X, Y, Restore: Integer;

  function DeviceRect(const Box: TRect): TRect;
  begin
    Result := Types.Rect(MulDiv(Box.Left, DpiX, DPI), MulDiv(Box.Top, DpiY, DPI),
      MulDiv(Box.Right, DpiX, DPI), MulDiv(Box.Bottom, DpiY, DPI));
  end;

begin
  DPI := Min(Config.DPI, Min(DpiX, DpiY));
  if not (pcPrintHigh in Doc.Access.Allowed) then DPI := Min(DPI, 150);
  if not PixelPlacement(Cell, DPI, Placed) then Exit;
  Info := Default(Windows.TBitmapInfo);
  Info.bmiHeader.biSize := SizeOf(TBitmapInfoHeader);
  Info.bmiHeader.biPlanes := 1;
  Info.bmiHeader.biBitCount := 32;
  Info.bmiHeader.biCompression := BI_RGB;
  Restore := SaveDC(DC);
  if Restore = 0 then RaiseLastOSError;
  try
    Clip := DeviceRect(ToPixels(Cell.Clip, DPI));
    IntersectClipRect(DC, Clip.Left, Clip.Top, Clip.Right, Clip.Bottom);
    SetStretchBltMode(DC, HALFTONE);
    Y := Placed.Source.Top;
    while Y < Placed.Source.Bottom do
    begin
      X := Placed.Source.Left;
      while X < Placed.Source.Right do
      begin
        Area := Types.Rect(X, Y, Min(Placed.Source.Right, X + PrintTile), Min(Placed.Source.Bottom, Y + PrintTile));
        Pixels := Doc.Render(Cell.Page, Placed.Width, Placed.Height, 0, Area, Config.Marks, True);
        if Config.Gray then Grayscale(Pixels);
        Target := Area;
        OffsetRect(Target, Placed.Target.Left - Placed.Source.Left, Placed.Target.Top - Placed.Source.Top);
        Target := DeviceRect(Target);
        Info.bmiHeader.biWidth := Pixels.Width;
        Info.bmiHeader.biHeight := -Pixels.Height;
        if Windows.StretchDIBits(DC, Target.Left, Target.Top, Target.Width, Target.Height, 0, 0,
          Pixels.Width, Pixels.Height, Pointer(Pixels.BGRA), Info, DIB_RGB_COLORS, SRCCOPY) = -1 then
          raise EPdf.Create('Printer could not draw the PDF raster');
        Inc(X, PrintTile);
      end;
      Inc(Y, PrintTile);
    end;
    if Config.Borders then FrameRect(DC, Clip, GetStockObject(GRAY_BRUSH));
  finally
    RestoreDC(DC, Restore);
  end;
end;

procedure PrintToDevice(Doc: TPdfDocument; const Title: string; DC: HDC;
  const Config: TPrintConfig);
var
  PagePlan: TIntArray;
  Sheets, W, H, DpiX, DpiY, CopyIndex, SheetIndex, P: Integer;
  DocumentTitle: UnicodeString;
  Job: TPrintStart;
  Started: Boolean;
  Paper: TPageSize;

  procedure Sheet(Index: Integer);
  var
    Cells: TPrintCells;
    Cell: TPrintCell;
  begin
    Cells := PrintSheet(Doc, Config, PagePlan, Index, Paper);
    if StartPage(DC) <= 0 then raise EPdf.Create('Printer could not start the next page');
    for Cell in Cells do DrawPrintPage(Doc, DC, Cell, Config, DpiX, DpiY);
    if EndPage(DC) <= 0 then raise EPdf.Create('Printer could not finish the page');
  end;

begin
  Doc.Require(pcPrint);
  if (DC = 0) or (Config.Copies < 1) or (Config.Copies > 999) then
    raise EPdf.Create('Select a printer and one to 999 copies');
  if (Config.DPI < 72) or (Config.DPI > 600) then raise EPdf.Create('Print resolution must be 72 to 600 DPI');
  PagePlan := PrintPlan(Config);
  for P in PagePlan do
    if P > Doc.PageCount then raise EPdf.Create('Print page is out of range');
  Sheets := PrintSheetCount(PagePlan, Config);
  if Int64(Sheets) * Config.Copies > 5000 then raise EPdf.Create('Print job exceeds 5000 sheets');
  W := GetDeviceCaps(DC, HORZRES);
  H := GetDeviceCaps(DC, VERTRES);
  DpiX := GetDeviceCaps(DC, LOGPIXELSX);
  DpiY := GetDeviceCaps(DC, LOGPIXELSY);
  if (W < 1) or (H < 1) or (DpiX < 1) or (DpiY < 1) then raise EPdf.Create('Printer returned invalid paper dimensions');
  Paper.Width := W * 72.0 / DpiX;
  Paper.Height := H * 72.0 / DpiY;
  DocumentTitle := UTF8Decode(Title);
  Job := Default(TPrintStart);
  Job.Size := SizeOf(Job);
  Job.Name := PWideChar(DocumentTitle);
  if StartPrint(DC, Job) <= 0 then raise EPdf.Create('Printer rejected the print job');
  Started := True;
  try
    if Config.Collate then
      for CopyIndex := 1 to Config.Copies do
        for SheetIndex := 1 to Sheets do Sheet(SheetIndex)
    else
      for SheetIndex := 1 to Sheets do
        for CopyIndex := 1 to Config.Copies do Sheet(SheetIndex);
    if EndDoc(DC) <= 0 then raise EPdf.Create('Printer could not finish the job');
    Started := False;
  finally
    if Started then AbortDoc(DC);
  end;
end;

procedure PrintDocument(Doc: TPdfDocument; const Title, PrinterName: string;
  const Config: TPrintConfig);
var
  WName: UnicodeString;
  Size: DWORD;
  DC: HDC;
begin
  Doc.Require(pcPrint);
  WName := UTF8Decode(PrinterName);
  if WName = '' then
  begin
    Size := 0;
    DefaultPrinter(nil, Size);
    if (Size < 2) or (Size > 32768) then raise EPdf.Create('Windows has no default printer');
    SetLength(WName, Size);
    if not DefaultPrinter(PWideChar(WName), Size) then RaiseLastOSError;
    SetLength(WName, Length(PWideChar(WName)));
  end;
  DC := CreateDCW('WINSPOOL', PWideChar(WName), nil, nil);
  if DC = 0 then RaiseLastOSError;
  try
    PrintToDevice(Doc, Title, DC, Config);
  finally
    DeleteDC(DC);
  end;
end;

end.
