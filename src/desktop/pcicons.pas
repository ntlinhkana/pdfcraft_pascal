unit pcicons;

{$mode objfpc}{$H+}

interface

uses Windows, Types, Graphics;

function DrawAtlasIcon(DC: HDC; const Bounds: TRect; Index, Side: Integer; Color: TColor): Boolean;
function WorkbenchFontName: string;

implementation

uses Classes, SysUtils, FPImage, FPReadPNG;

const
  AtlasColumns = 8;
  CellSize = 72;
  AtlasWidth = AtlasColumns * CellSize;

type
  TBlend = packed record
    Operation, Flags, Opacity, Format: Byte;
  end;

var
  Mask: TBytes;
  Loaded: Boolean;
  PrivateFonts: array[0..2] of THandle;

function BlendBitmap(Destination: HDC; X, Y, Width, Height: Integer; Source: HDC;
  SourceX, SourceY, SourceWidth, SourceHeight: Integer; Blend: TBlend): LongBool; stdcall;
  external 'msimg32.dll' name 'AlphaBlend';
function RegisterMemoryFont(Data: Pointer; Length: DWORD; Reserved: Pointer;
  var Count: DWORD): THandle; stdcall; external 'gdi32.dll' name 'AddFontMemResourceEx';
function RemoveMemoryFont(Font: THandle): LongBool; stdcall;
  external 'gdi32.dll' name 'RemoveFontMemResourceEx';

function WorkbenchFontName: string;
const
  FontResources: array[0..2] of PChar = ('INTER_REGULAR', 'INTER_MEDIUM', 'INTER_SEMIBOLD');
var
  I: Integer;
  Stream: TResourceStream;
  Faces: DWORD;
begin
  Result := 'Segoe UI';
  if PrivateFonts[0] = 0 then
    for I := 0 to High(PrivateFonts) do
      if (PrivateFonts[I] = 0) and (FindResource(HInstance, FontResources[I], Windows.RT_RCDATA) <> 0) then
      begin
        Stream := TResourceStream.Create(HInstance, FontResources[I], Windows.RT_RCDATA);
        try
          PrivateFonts[I] := RegisterMemoryFont(Stream.Memory, Stream.Size, nil, Faces);
        finally
          Stream.Free;
        end;
      end;
  if PrivateFonts[0] <> 0 then Result := 'Inter';
end;

procedure ReleaseFonts;
var
  Font: THandle;
begin
  for Font in PrivateFonts do if Font <> 0 then RemoveMemoryFont(Font);
end;

procedure LoadMask;
var
  Stream: TResourceStream;
  Reader: TFPReaderPNG;
  Bitmap: TFPMemoryImage;
  X, Y: Integer;
begin
  Loaded := True;
  if FindResource(HInstance, 'PDFCRAFT_ICON_ATLAS', Windows.RT_RCDATA) = 0 then Exit;
  Stream := TResourceStream.Create(HInstance, 'PDFCRAFT_ICON_ATLAS', Windows.RT_RCDATA);
  Reader := TFPReaderPNG.Create;
  Bitmap := TFPMemoryImage.Create(0, 0);
  try
    Bitmap.LoadFromStream(Stream, Reader);
    if (Bitmap.Width <> AtlasWidth) or (Bitmap.Height > 720) then Exit;
    SetLength(Mask, Bitmap.Width * Bitmap.Height);
    for Y := 0 to Bitmap.Height - 1 do
      for X := 0 to Bitmap.Width - 1 do Mask[Y * AtlasWidth + X] := Bitmap.Colors[X, Y].Alpha shr 8;
  finally
    Bitmap.Free;
    Reader.Free;
    Stream.Free;
  end;
end;

function DrawAtlasIcon(DC: HDC; const Bounds: TRect; Index, Side: Integer; Color: TColor): Boolean;
var
  Source: HDC;
  Bitmap, Previous: HGDIOBJ;
  Bits: PByte;
  Info: Windows.TBitmapInfo;
  Pixel: TColorRef;
  Blend: TBlend;
  X, Y, U, V, BaseX, BaseY, Left, Top, Right, Bottom, Sum, Alpha: Integer;
begin
  Result := False;
  if not Loaded then LoadMask;
  Dec(Index);
  if (Index < 0) or (Side < 1) or (Side > CellSize) then Exit;
  BaseX := Index mod AtlasColumns * CellSize;
  BaseY := Index div AtlasColumns * CellSize;
  if (BaseY + CellSize) * AtlasWidth > Length(Mask) then Exit;
  Info := Default(Windows.TBitmapInfo);
  Info.bmiHeader.biSize := SizeOf(Info.bmiHeader);
  Info.bmiHeader.biWidth := Side;
  Info.bmiHeader.biHeight := -Side;
  Info.bmiHeader.biBitCount := 32;
  Info.bmiHeader.biPlanes := 1;
  Info.bmiHeader.biCompression := BI_RGB;
  Source := CreateCompatibleDC(DC);
  if Source = 0 then Exit;
  Bitmap := 0;
  try
    Bitmap := CreateDIBSection(Source, Info, DIB_RGB_COLORS, Pointer(Bits), 0, 0);
    if Bitmap = 0 then Exit;
    Pixel := ColorToRGB(Color);
    for Y := 0 to Side - 1 do
      for X := 0 to Side - 1 do
      begin
        Left := X * CellSize div Side;
        Right := (X + 1) * CellSize div Side;
        Top := Y * CellSize div Side;
        Bottom := (Y + 1) * CellSize div Side;
        Sum := 0;
        for V := Top to Bottom - 1 do
          for U := Left to Right - 1 do Inc(Sum, Mask[(BaseY + V) * AtlasWidth + BaseX + U]);
        Alpha := Sum div ((Right - Left) * (Bottom - Top));
        Bits[0] := (Pixel shr 16 and $FF) * Alpha div 255;
        Bits[1] := (Pixel shr 8 and $FF) * Alpha div 255;
        Bits[2] := (Pixel and $FF) * Alpha div 255;
        Bits[3] := Alpha;
        Inc(Bits, 4);
      end;
    Previous := SelectObject(Source, Bitmap);
    try
      Blend := Default(TBlend);
      Blend.Opacity := 255;
      Blend.Format := 1;
      Result := BlendBitmap(DC, Bounds.Left + (Bounds.Width - Side) div 2,
        Bounds.Top + (Bounds.Height - Side) div 2, Side, Side, Source, 0, 0, Side, Side, Blend);
    finally
      SelectObject(Source, Previous);
    end;
  finally
    if Bitmap <> 0 then DeleteObject(Bitmap);
    DeleteDC(Source);
  end;
end;

finalization
  ReleaseFonts;
end.
