unit pcformappearance;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses pcqpdf, pcqpdfapi;

procedure UpdateFieldAppearance(Q: TQPdf; Form, Field, Widget: TQObj; var PixelBudget: Int64);

implementation

uses SysUtils, Types, Windows, Math, pcbase, pccontent, pcpdfsyntax;

type
  TFieldPaint = record
    Typeface: UnicodeString;
    Size: Double;
    Ink: LongWord;
    Bold, Italic: Boolean;
  end;

function Channel(Value: Double): LongWord;
begin
  if IsNan(Value) or IsInfinite(Value) then Exit(0);
  Result := Round(EnsureRange(Value, Double(0), Double(1)) * 255);
end;

function Rgb(R, G, B: Double): LongWord;
begin
  Result := (Channel(R) shl 16) or (Channel(G) shl 8) or Channel(B);
end;

function PaintColor(Components: array of Double): LongWord;
var
  K: Double;
begin
  case Length(Components) of
    1: Result := Rgb(Components[0], Components[0], Components[0]);
    3: Result := Rgb(Components[0], Components[1], Components[2]);
    4:
      begin
        K := Components[3];
        Result := Rgb((1 - Components[0]) * (1 - K), (1 - Components[1]) * (1 - K), (1 - Components[2]) * (1 - K));
      end;
    else Result := 0;
  end;
end;

function ColorArray(Q: TQPdf; Colors: TQObj; out Color: LongWord): Boolean;
var
  V: array[0..3] of Double;
  I, Count: Integer;
begin
  Count := Q.Count(Colors);
  Result := Count in [1, 3, 4];
  Color := 0;
  if not Result then Exit;
  for I := 0 to Count - 1 do V[I] := Q.NumberValue(Q.Item(Colors, I));
  Color := PaintColor(Slice(V, Count));
end;

function FindPaint(Q: TQPdf; Form, Field: TQObj): TFieldPaint;
var
  Script, FontName: string;
  Reader: TPdfProgramReader;
  Op: TPdfOperation;
  Fonts, Font: TQObj;
  V: array[0..3] of Double;
  I: Integer;
begin
  Result := Default(TFieldPaint);
  Result.Typeface := 'Arial';
  Result.Size := 0;
  Script := Q.TextValue(Q.InheritedKey(Field, '/DA'));
  if Script = '' then Script := Q.TextValue(Q.Key(Form, '/DA'));
  if (Script = '') or (Length(Script) > 65536) then Exit;
  Fonts := Q.Key(Q.Key(Form, '/DR'), '/Font');
  Reader := TPdfProgramReader.Create(Script);
  try
    try
      while Reader.Next(Op) do
      begin
        if (Op.Name = 'Tf') and (Length(Op.Args) = 2) and (Op.Args[0].Kind = ptName) and (Op.Args[1].Kind = ptNumber) then
        begin
          Font := Q.Key(Fonts, Op.Args[0].Value);
          FontName := LowerCase(Q.NameValue(Q.Key(Font, '/BaseFont')));
          if (Pos('times', FontName) > 0) or (Pos('serif', FontName) > 0) then Result.Typeface := 'Times New Roman'
          else if Pos('courier', FontName) > 0 then Result.Typeface := 'Courier New'
          else Result.Typeface := 'Arial';
          Result.Bold := Pos('bold', FontName) > 0;
          Result.Italic := (Pos('italic', FontName) > 0) or (Pos('oblique', FontName) > 0);
          if (Op.Args[1].Number >= 0) and (Op.Args[1].Number <= 500) then Result.Size := Op.Args[1].Number;
        end
        else if ((Op.Name = 'g') and (Length(Op.Args) = 1)) or
          ((Op.Name = 'rg') and (Length(Op.Args) = 3)) or
          ((Op.Name = 'k') and (Length(Op.Args) = 4)) then
        begin
          for I := 0 to High(Op.Args) do V[I] := Op.Args[I].Number;
          Result.Ink := PaintColor(Slice(V, Length(Op.Args)));
        end;
      end;
    except
      on E: EPdf do ; // Retain safe defaults for a malformed default appearance string.
    end;
  finally
    Reader.Free;
  end;
end;

function BuildInk(Width, Height: Integer; Scale, Border: Double; const Paint: TFieldPaint;
  const Text: UnicodeString; Align: Integer; Multiline: Boolean): TPixels;
var
  DC: HDC;
  Bitmap, Font: HGDIOBJ;
  SavedBitmap, SavedFont: HGDIOBJ;
  Info: Windows.TBitmapInfo;
  Bits: Pointer;
  R: TRect;
  I, P, FontPx, Inset, Weight, TrySize: Integer;
  Mask: PByte;
  Flags: DWORD;
  S: TSize;
begin
  Result := Default(TPixels);
  Result.Width := Width;
  Result.Height := Height;
  SetLength(Result.BGRA, Width * Height * 4);
  if Text = '' then Exit;
  DC := CreateCompatibleDC(0);
  if DC = 0 then RaiseLastOSError;
  Bitmap := 0;
  SavedBitmap := 0;
  Font := 0;
  SavedFont := 0;
  try
    Info := Default(Windows.TBitmapInfo);
    Info.bmiHeader.biSize := SizeOf(Info.bmiHeader);
    Info.bmiHeader.biWidth := Width;
    Info.bmiHeader.biHeight := -Height;
    Info.bmiHeader.biPlanes := 1;
    Info.bmiHeader.biBitCount := 32;
    Info.bmiHeader.biCompression := BI_RGB;
    Bitmap := Windows.CreateDIBSection(DC, Info, DIB_RGB_COLORS, Bits, 0, 0);
    if (Bitmap = 0) or (Bits = nil) then RaiseLastOSError;
    SavedBitmap := SelectObject(DC, Bitmap);
    FillChar(Bits^, Width * Height * 4, 0);
    Inset := Min(Max(1, Round((Border + 2) * Scale)), Min(Width, Height) div 4);
    R := Types.Rect(Inset, Inset, Width - Inset, Height - Inset);
    FontPx := Round(Paint.Size * Scale);
    if FontPx <= 0 then
    begin
      if Multiline then FontPx := Round(11 * Scale)
      else FontPx := Min(Round(14 * Scale), Max(4, Height - 2 * Inset));
    end;
    FontPx := EnsureRange(FontPx, 4, Max(4, Height - 2 * Inset));
    Weight := FW_NORMAL;
    if Paint.Bold then Weight := FW_BOLD;
    Font := CreateFontW(-FontPx, 0, 0, 0, Weight, Ord(Paint.Italic), 0, 0, DEFAULT_CHARSET,
      OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH, PWideChar(Paint.Typeface));
    if Font = 0 then RaiseLastOSError;
    SavedFont := SelectObject(DC, Font);
    if (Paint.Size = 0) and not Multiline and GetTextExtentPoint32W(DC, PWideChar(Text), Length(Text), S) and
      (S.cx > R.Right - R.Left) and (R.Right > R.Left) then
    begin
      TrySize := Max(4, (Int64(FontPx) * (R.Right - R.Left)) div S.cx);
      SelectObject(DC, SavedFont);
      DeleteObject(Font);
      Font := CreateFontW(-TrySize, 0, 0, 0, Weight, Ord(Paint.Italic), 0, 0, DEFAULT_CHARSET,
        OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH, PWideChar(Paint.Typeface));
      if Font = 0 then RaiseLastOSError;
      SavedFont := SelectObject(DC, Font);
    end;
    SetTextColor(DC, $FFFFFF);
    SetBkMode(DC, TRANSPARENT);
    Flags := DT_NOPREFIX;
    if Multiline then Flags := Flags or DT_WORDBREAK or DT_EDITCONTROL
    else Flags := Flags or DT_SINGLELINE or DT_VCENTER;
    if Align = 1 then Flags := Flags or DT_CENTER else if Align = 2 then Flags := Flags or DT_RIGHT;
    Windows.DrawTextW(DC, PWideChar(Text), Length(Text), R, Flags);
    GdiFlush;
    Mask := PByte(Bits);
    for I := 0 to Width * Height - 1 do
    begin
      P := I * 4;
      Result.BGRA[P + 3] := Mask[P];
      Result.BGRA[P] := Paint.Ink and $FF;
      Result.BGRA[P + 1] := (Paint.Ink shr 8) and $FF;
      Result.BGRA[P + 2] := (Paint.Ink shr 16) and $FF;
    end;
  finally
    if SavedFont <> 0 then SelectObject(DC, SavedFont);
    if Font <> 0 then DeleteObject(Font);
    if SavedBitmap <> 0 then SelectObject(DC, SavedBitmap);
    if Bitmap <> 0 then DeleteObject(Bitmap);
    DeleteDC(DC);
  end;
end;

procedure UpdateFieldAppearance(Q: TQPdf; Form, Field, Widget: TQObj; var PixelBudget: Int64);
var
  R, Props, BorderStyle, FontBox, AP, N, Dict, Resources, Graphics, Selected, AllOptions, Opt, Value: TQObj;
  W, H, WidgetW, WidgetH, Resolution, Border: Double;
  X, Y, Color: LongWord;
  Code: RawByteString;
  Flags: Int64;
  Ink: TPixels;
  ValueText: UnicodeString;
  Paint: TFieldPaint;
  I, K, Chosen, First, Rows, Align, Rotation: Integer;
  ChoiceField, Combo, MultiLine: Boolean;

  function PdfRgb(Color: LongWord): string;
  begin
    Result := PdfNumber(((Color shr 16) and 255) / 255) + ' ' +
      PdfNumber(((Color shr 8) and 255) / 255) + ' ' + PdfNumber((Color and 255) / 255);
  end;

begin
  if Q.NameValue(Q.Key(Widget, '/Subtype')) <> '/Widget' then Exit;
  R := Q.Key(Widget, '/Rect');
  if Q.Count(R) <> 4 then Exit;
  W := Abs(Q.NumberValue(Q.Item(R, 2)) - Q.NumberValue(Q.Item(R, 0)));
  H := Abs(Q.NumberValue(Q.Item(R, 3)) - Q.NumberValue(Q.Item(R, 1)));
  if IsNan(W) or IsInfinite(W) or IsNan(H) or IsInfinite(H) or (W <= 0.1) or (H <= 0.1) or
    (W > 14400) or (H > 14400) then Exit;
  Flags := Q.IntegerValue(Q.InheritedKey(Field, '/Ff'));
  Props := Q.Key(Widget, '/MK');
  Rotation := Q.IntegerValue(Q.Key(Props, '/R')) mod 360;
  if Rotation < 0 then Inc(Rotation, 360);
  WidgetW := W;
  WidgetH := H;
  if (Rotation = 90) or (Rotation = 270) then
  begin
    W := WidgetH;
    H := WidgetW;
  end;
  BorderStyle := Q.Key(Widget, '/BS');
  Border := Q.NumberValue(Q.Key(BorderStyle, '/W'));
  if Q.IsNull(Q.Key(BorderStyle, '/W')) then Border := Q.NumberValue(Q.Item(Q.Key(Widget, '/Border'), 2));
  if IsNan(Border) or IsInfinite(Border) then Border := 0;
  Border := EnsureRange(Border, Double(0), Math.Min(W, H) * 0.25);
  Code := 'q 0 0 ' + PdfNumber(W) + ' ' + PdfNumber(H) + ' re W n ';
  if ColorArray(Q, Q.Key(Props, '/BG'), Color) then
    Code := Code + PdfRgb(Color) + ' rg 0 0 ' + PdfNumber(W) + ' ' + PdfNumber(H) + ' re f ';
  if Border > 0 then
  begin
    if not ColorArray(Q, Q.Key(Props, '/BC'), Color) then Color := $303030;
    Code := Code + PdfRgb(Color) + ' RG ' + PdfNumber(Border) + ' w ';
    if Q.NameValue(Q.Key(BorderStyle, '/S')) = '/D' then Code := Code + '[3 2] 0 d ';
    if Q.NameValue(Q.Key(BorderStyle, '/S')) = '/U' then
      Code := Code + '0 ' + PdfNumber(Border * 0.5) + ' m ' + PdfNumber(W) + ' ' + PdfNumber(Border * 0.5) + ' l S '
    else Code := Code + PdfNumber(Border * 0.5) + ' ' + PdfNumber(Border * 0.5) + ' ' +
      PdfNumber(W - Border) + ' ' + PdfNumber(H - Border) + ' re S ';
  end;
  Paint := FindPaint(Q, Form, Field);
  Align := EnsureRange(Q.IntegerValue(Q.InheritedKey(Field, '/Q')), Int64(0), Int64(2));
  ChoiceField := Q.NameValue(Q.InheritedKey(Field, '/FT')) = '/Ch';
  Combo := ChoiceField and ((Flags and $20000) <> 0);
  Value := Q.InheritedKey(Field, '/V');
  ValueText := UTF8Decode(Q.TextValue(Value));
  if (Q.NameValue(Q.InheritedKey(Field, '/FT')) = '/Btn') and ((Flags and $10000) <> 0) then
    ValueText := UTF8Decode(Q.TextValue(Q.Key(Props, '/CA')));
  MultiLine := (Flags and $1000) <> 0;
  if ChoiceField then
  begin
    AllOptions := Q.InheritedKey(Field, '/Opt');
    Selected := Q.Key(Field, '/I');
    if Combo then
    begin
      if Q.Count(Selected) > 0 then
      begin
        Opt := Q.Item(AllOptions, Q.IntegerValue(Q.Item(Selected, 0)));
        if Q.IsArray(Opt) then ValueText := UTF8Decode(Q.TextValue(Q.Item(Opt, 1)));
      end;
    end
    else
    begin
      MultiLine := True;
      ValueText := '';
      if Paint.Size <= 0 then Paint.Size := 11;
      Rows := Min(100, Max(1, Trunc(H / (Paint.Size * 1.45))));
      Chosen := EnsureRange(Q.IntegerValue(Q.Item(Selected, 0)), Int64(0), Int64(Max(0, Q.Count(AllOptions) - 1)));
      First := Max(0, Chosen - Rows + 1);
      for I := First to Min(First + Rows, Q.Count(AllOptions)) - 1 do
      begin
        Opt := Q.Item(AllOptions, I);
        if Q.IsArray(Opt) then Opt := Q.Item(Opt, 1);
        for K := 0 to Q.Count(Selected) - 1 do
          if (Q.IntegerValue(Q.Item(Selected, K)) = I) then
          begin
            Code := Code + '0.79 0.87 1 rg 1 ' + PdfNumber(H - (I - First + 1) * Paint.Size * 1.25) +
              ' ' + PdfNumber(W - 2) + ' ' + PdfNumber(Paint.Size * 1.25) + ' re f ';
            Break;
          end;
        if ValueText <> '' then ValueText := ValueText + #13#10;
        ValueText := ValueText + UTF8Decode(Q.TextValue(Opt));
      end;
    end;
  end
  else if (Flags and $2000) <> 0 then
    for I := 1 to Length(ValueText) do ValueText[I] := WideChar($2022);
  Resolution := Math.Min(2.0, 1024.0 / Math.Max(W, H));
  X := Max(1, Ceil(W * Resolution));
  Y := Max(1, Ceil(H * Resolution));
  Resources := Q.NewDict;
  if ValueText <> '' then
  begin
    Dec(PixelBudget, Int64(X) * Y);
    if PixelBudget < 0 then raise EPdf.Create('The changed field appearances exceed the bitmap budget');
    Ink := BuildInk(X, Y, Resolution, Border, Paint, ValueText, Align, MultiLine);
    Graphics := Q.NewDict;
    Q.Put(Graphics, '/PCInk', CreateRasterImage(Q, Ink));
    Q.Put(Resources, '/XObject', Graphics);
    Code := Code + PdfNumber(W) + ' 0 0 ' + PdfNumber(H) + ' 0 0 cm /PCInk Do ';
  end;
  N := Q.NewStream(Code + 'Q');
  Dict := qpdf_oh_get_dict(Q.Handle, N);
  Q.Put(Dict, '/Type', Q.NewName('/XObject'));
  Q.Put(Dict, '/Subtype', Q.NewName('/Form'));
  FontBox := Q.NewArray;
  Q.Add(FontBox, Q.NewInt(0)); Q.Add(FontBox, Q.NewInt(0));
  Q.Add(FontBox, Q.NewNumber(W)); Q.Add(FontBox, Q.NewNumber(H));
  Q.Put(Dict, '/BBox', FontBox);
  if (Rotation = 90) or (Rotation = 180) or (Rotation = 270) then
  begin
    FontBox := Q.NewArray;
    case Rotation of
      90: begin Q.Add(FontBox, Q.NewInt(0)); Q.Add(FontBox, Q.NewInt(1)); Q.Add(FontBox, Q.NewInt(-1));
        Q.Add(FontBox, Q.NewInt(0)); Q.Add(FontBox, Q.NewNumber(WidgetW)); Q.Add(FontBox, Q.NewInt(0)); end;
      180: begin Q.Add(FontBox, Q.NewInt(-1)); Q.Add(FontBox, Q.NewInt(0)); Q.Add(FontBox, Q.NewInt(0));
        Q.Add(FontBox, Q.NewInt(-1)); Q.Add(FontBox, Q.NewNumber(WidgetW)); Q.Add(FontBox, Q.NewNumber(WidgetH)); end;
      270: begin Q.Add(FontBox, Q.NewInt(0)); Q.Add(FontBox, Q.NewInt(-1)); Q.Add(FontBox, Q.NewInt(1));
        Q.Add(FontBox, Q.NewInt(0)); Q.Add(FontBox, Q.NewInt(0)); Q.Add(FontBox, Q.NewNumber(WidgetH)); end;
    end;
    Q.Put(Dict, '/Matrix', FontBox);
  end;
  Q.Put(Dict, '/Resources', Resources);
  AP := Q.Key(Widget, '/AP');
  if not Q.IsDict(AP) then AP := Q.NewDict else AP := CopyDictionary(Q, AP);
  Q.Put(AP, '/N', N);
  Q.Put(Widget, '/AP', AP);
end;

end.
