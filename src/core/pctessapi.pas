unit pctessapi;

{$mode objfpc}{$H+}

interface

type
  TTessCancel = function(State: Pointer; Words: LongInt): LongBool; cdecl;

procedure LoadTesseract;

var
  TessBaseAPICreate: function: Pointer; cdecl;
  TessBaseAPIDelete: procedure(Api: Pointer); cdecl;
  TessBaseAPIInit3: function(Api: Pointer; Path, Language: PAnsiChar): LongInt; cdecl;
  TessBaseAPIGetLoadedLanguagesAsVector: function(Api: Pointer): PPAnsiChar; cdecl;
  TessBaseAPISetPageSegMode: procedure(Api: Pointer; Mode: LongInt); cdecl;
  TessBaseAPISetImage: procedure(Api, Pixels: Pointer; Width, Height, BytesPerPixel, Stride: LongInt); cdecl;
  TessBaseAPISetSourceResolution: procedure(Api: Pointer; Dpi: LongInt); cdecl;
  TessBaseAPIRecognize: function(Api, Monitor: Pointer): LongInt; cdecl;
  TessBaseAPIGetIterator: function(Api: Pointer): Pointer; cdecl;
  TessBaseAPIDetectOrientationScript: function(Api: Pointer; Rotation: PLongInt; OrientationConfidence: PSingle; Script: PPAnsiChar; ScriptConfidence: PSingle): LongInt; cdecl;
  TessResultIteratorGetPageIteratorConst: function(Iter: Pointer): Pointer; cdecl;
  TessResultIteratorGetUTF8Text: function(Iter: Pointer; Level: LongInt): PAnsiChar; cdecl;
  TessResultIteratorConfidence: function(Iter: Pointer; Level: LongInt): Single; cdecl;
  TessResultIteratorNext: function(Iter: Pointer; Level: LongInt): LongInt; cdecl;
  TessResultIteratorDelete: procedure(Iter: Pointer); cdecl;
  TessPageIteratorBoundingBox: function(Iter: Pointer; Level: LongInt; L, T, R, B: PLongInt): LongInt; cdecl;
  TessPageIteratorIsAtBeginningOf: function(Iter: Pointer; Level: LongInt): LongInt; cdecl;
  TessDeleteText: procedure(Value: PAnsiChar); cdecl;
  TessDeleteTextArray: procedure(Value: PPAnsiChar); cdecl;
  TessMonitorCreate: function: Pointer; cdecl;
  TessMonitorDelete: procedure(Monitor: Pointer); cdecl;
  TessMonitorSetDeadlineMSecs: procedure(Monitor: Pointer; Milliseconds: LongInt); cdecl;
  TessMonitorSetCancelFunc: procedure(Monitor: Pointer; Cancel: TTessCancel); cdecl;
  TessMonitorSetCancelThis: procedure(Monitor, State: Pointer); cdecl;

implementation

uses Windows, pcbase;

var
  TessLibrary: HMODULE;
  TessLock: TRTLCriticalSection;

procedure Bind(var Proc; const Symbol: PAnsiChar);
begin
  Pointer(Proc) := GetProcAddress(TessLibrary, Symbol);
  if Pointer(Proc) = nil then raise EPdf.Create('OCR runtime is missing export ' + string(Symbol));
end;

procedure LoadTesseract;
begin
  EnterCriticalSection(TessLock);
  try
    if TessLibrary <> 0 then Exit;
    TessLibrary := SecureLibrary('tesseract50.dll');
    try
      Bind(TessBaseAPICreate, 'TessBaseAPICreate');
      Bind(TessBaseAPIDelete, 'TessBaseAPIDelete');
      Bind(TessBaseAPIInit3, 'TessBaseAPIInit3');
      Bind(TessBaseAPIGetLoadedLanguagesAsVector, 'TessBaseAPIGetLoadedLanguagesAsVector');
      Bind(TessBaseAPISetPageSegMode, 'TessBaseAPISetPageSegMode');
      Bind(TessBaseAPISetImage, 'TessBaseAPISetImage');
      Bind(TessBaseAPISetSourceResolution, 'TessBaseAPISetSourceResolution');
      Bind(TessBaseAPIRecognize, 'TessBaseAPIRecognize');
      Bind(TessBaseAPIGetIterator, 'TessBaseAPIGetIterator');
      Bind(TessBaseAPIDetectOrientationScript, 'TessBaseAPIDetectOrientationScript');
      Bind(TessResultIteratorGetPageIteratorConst, 'TessResultIteratorGetPageIteratorConst');
      Bind(TessResultIteratorGetUTF8Text, 'TessResultIteratorGetUTF8Text');
      Bind(TessResultIteratorConfidence, 'TessResultIteratorConfidence');
      Bind(TessResultIteratorNext, 'TessResultIteratorNext');
      Bind(TessResultIteratorDelete, 'TessResultIteratorDelete');
      Bind(TessPageIteratorBoundingBox, 'TessPageIteratorBoundingBox');
      Bind(TessPageIteratorIsAtBeginningOf, 'TessPageIteratorIsAtBeginningOf');
      Bind(TessDeleteText, 'TessDeleteText');
      Bind(TessDeleteTextArray, 'TessDeleteTextArray');
      Bind(TessMonitorCreate, 'TessMonitorCreate');
      Bind(TessMonitorDelete, 'TessMonitorDelete');
      Bind(TessMonitorSetDeadlineMSecs, 'TessMonitorSetDeadlineMSecs');
      Bind(TessMonitorSetCancelFunc, 'TessMonitorSetCancelFunc');
      Bind(TessMonitorSetCancelThis, 'TessMonitorSetCancelThis');
    except
      FreeLibrary(TessLibrary);
      TessLibrary := 0;
      raise;
    end;
  finally
    LeaveCriticalSection(TessLock);
  end;
end;

initialization
  InitCriticalSection(TessLock);
finalization
  if TessLibrary <> 0 then FreeLibrary(TessLibrary);
  DoneCriticalSection(TessLock);
end.
