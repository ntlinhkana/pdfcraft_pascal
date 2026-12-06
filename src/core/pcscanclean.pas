unit pcscanclean;

{$mode objfpc}{$H+}

interface

uses SysUtils, pcbase, pcdocument;

type
  TScanCleanOptions = record
    Level: Integer;
    EdgeShadows, Despeckle: Boolean;
  end;
  TScanSkipped = record
    Pages: TIntArray;
    Name, Reason: string;
  end;
  TScanCleanReport = record
    Pages, NotScanned: TIntArray;
    Images: Integer;
    Skipped: array of TScanSkipped;
  end;
  TScanCleanCancelled = function: Boolean of object;
  EPdfScanCancelled = class(EPdf);
  TCameraImageOperation = (cioDetect, cioStraighten);
  TSignatureImageOperation = (sioPrepare, sioFramed, sioAutomatic);

function DefaultScanCleanOptions: TScanCleanOptions;
function CleanScannedPages(Doc: TPdfDocument; const Pages: TIntArray;
  const Options: TScanCleanOptions; Cancel: TScanCleanCancelled; out Report: TScanCleanReport): TBytes;
function ScanCleanSummary(const Report: TScanCleanReport): string;
function ProcessCameraImage(const Image: TPixels; Operation: TCameraImageOperation;
  Level, Mode: Integer; const Parameters: RawByteString; Cancel: TScanCleanCancelled): RawByteString;
function ProcessSignatureImage(const Samples: TBytes; Width, Height, Sensitivity: Integer;
  Operation: TSignatureImageOperation; const Parameters: RawByteString; Cancel: TScanCleanCancelled): RawByteString;

implementation

uses Classes, FGL, Math, Process, JwaWinBase, JwaWinNT, Windows, pcartwork, pcgeometry, pcqpdf, pcqpdfapi;

const
  MaxPixels = 32000000;
  MaxWorkerBytes = 128 * 1024 * 1024;
  MaxJobPixels = 320000000;
  MaxTargets = 100000;
  MaxWorkerError = 1024;
  WorkerTimeout = 45000;
  GraySamples = 1;
  RGBSamples = 2;
  BitonalSamples = 3;
  GrayJPEG = 4;
  RGBJPEG = 5;
  DetectCameraCorners = 6;
  StraightenCameraPhoto = 7;
  PreviewSignature = 8;
  ScanSignatureFrame = 9;
  ScanSignatureAuto = 10;
  NoChange = 0;
  ImageChanged = 1;
  ImageInvalid = 2;
  MinScanShare = 0.5;
  MinImageShare = 0.1;

type
  EScanImage = class(EPdf);
  TScanObject = record
    ObjectRef: TQObj;
    Pages: TIntArray;
    Name: string;
    IsForm: Boolean;
  end;
  TScanObjects = array of TScanObject;
  TScanIndex = specialize TFPGMap<QWord, Integer>;
  TScanRequest = packed record
    Mapping: QWord;
    Capacity, Length, Width, Height, Kind, Level, Flags: LongWord;
  end;
  TScanReply = packed record
    Status, Length: LongWord;
  end;
  TScanWorker = class
  private
    FProcess: TProcess;
    FJob: THandle;
    FCancelled: TScanCleanCancelled;
    FMap: THandle;
    FView: Pointer;
    FCapacity: LongWord;
    FBusy: Boolean;
    procedure DropMapping;
    procedure EnsureMapping(Bytes: LongWord);
    procedure ReadReply(var Buffer; Size: LongWord; Deadline: QWord);
    function Transform(Samples: Pointer; SampleBytes: LongWord; Width, Height,
      Kind, Level, Flags: Integer; const Parameters: RawByteString; MinReplyBytes: LongWord = 0): RawByteString;
  public
    constructor Create(Cancelled: TScanCleanCancelled);
    destructor Destroy; override;
    function Clean(const Input: RawByteString; Width, Height, Kind: Integer;
      const Options: TScanCleanOptions): RawByteString;
  end;

var
  IdleWorker: TScanWorker;
  WorkerLock: System.TRTLCriticalSection;

procedure CheckCancelled(Cancel: TScanCleanCancelled);
begin
  if Assigned(Cancel) and Cancel() then raise EPdfScanCancelled.Create('Scan cleanup cancelled');
end;

constructor TScanWorker.Create(Cancelled: TScanCleanCancelled);
var
  Folder: string;
  Ready: packed array[0..3] of AnsiChar;
  Limits: TJobObjectExtendedLimitInformation;
begin
  inherited Create;
  FCancelled := Cancelled;
  CheckCancelled(FCancelled);
  Folder := AppFolder + 'scan-runtime\';
  if not FileExists(Folder + 'python.exe') or not FileExists(Folder + 'scan_worker.py') then
    raise EPdf.Create('Scan cleanup needs the scan-runtime directory from the portable package');
  FJob := CreateJobObjectW(nil, nil);
  if FJob = 0 then RaiseLastOSError;
  Limits := Default(TJobObjectExtendedLimitInformation);
  Limits.BasicLimitInformation.LimitFlags := JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE or
    JOB_OBJECT_LIMIT_PROCESS_MEMORY;
  Limits.ProcessMemoryLimit := SizeUInt(1024) * 1024 * 1024;
  if not SetInformationJobObject(FJob, JobObjectExtendedLimitInformation, @Limits, SizeOf(Limits)) then
    RaiseLastOSError;
  FProcess := TProcess.Create(nil);
  FProcess.Executable := Folder + 'python.exe';
  FProcess.CurrentDirectory := Folder;
  FProcess.Parameters.Add('-I');
  FProcess.Parameters.Add('-B');
  FProcess.Parameters.Add('-u');
  FProcess.Parameters.Add(Folder + 'scan_worker.py');
  FProcess.Options := [poUsePipes, poNoConsole];
  FProcess.Execute;
  FBusy := True;
  if not AssignProcessToJobObject(FJob, FProcess.ProcessHandle) then RaiseLastOSError;
  ReadReply(Ready, SizeOf(Ready), GetTickCount64 + 10000);
  FBusy := False;
  if (Ready[0] <> 'P') or (Ready[1] <> 'C') or (Ready[2] <> 'S') or (Ready[3] <> '3') then
    raise EPdf.Create('The scan image worker has an incompatible protocol version');
end;

destructor TScanWorker.Destroy;
begin
  if FProcess <> nil then
  begin
    FProcess.CloseInput;
    if FProcess.Running and (FBusy or not FProcess.WaitOnExit(120)) then
    begin
      FProcess.Terminate(1);
      FProcess.WaitOnExit(400);
    end;
    FProcess.Free;
  end;
  DropMapping;
  if FJob <> 0 then CloseHandle(FJob);
  inherited Destroy;
end;

procedure TScanWorker.DropMapping;
begin
  if FView <> nil then UnmapViewOfFile(FView);
  if FMap <> 0 then CloseHandle(FMap);
  FView := nil;
  FMap := 0;
  FCapacity := 0;
end;

procedure TScanWorker.EnsureMapping(Bytes: LongWord);
begin
  if Bytes <= FCapacity then Exit;
  DropMapping;
  FMap := CreateFileMappingW(INVALID_HANDLE_VALUE, nil, PAGE_READWRITE, 0, Bytes, nil);
  if FMap = 0 then RaiseLastOSError;
  FView := MapViewOfFile(FMap, FILE_MAP_WRITE, 0, 0, Bytes);
  if FView = nil then RaiseLastOSError;
  FCapacity := Bytes;
end;

procedure TScanWorker.ReadReply(var Buffer; Size: LongWord; Deadline: QWord);
var
  At: PByte;
  Count: LongInt;
begin
  At := @Buffer;
  while Size <> 0 do
  begin
    CheckCancelled(FCancelled);
    if GetTickCount64 >= Deadline then raise EPdf.Create('The scan cleanup worker timed out');
    Count := FProcess.Output.NumBytesAvailable;
    if Count > 0 then
    begin
      Count := FProcess.Output.Read(At^, Min(LongWord(Count), Size));
      if Count <= 0 then raise EPdf.Create('The scan cleanup worker sent an incomplete response');
      Inc(At, Count);
      Dec(Size, Count);
    end
    else
    begin
      if not FProcess.Running then
        raise EPdf.Create('The scan cleanup worker stopped. Check the bundled scan runtime.');
      Sleep(4);
    end;
  end;
end;

function TScanWorker.Transform(Samples: Pointer; SampleBytes: LongWord;
  Width, Height, Kind, Level, Flags: Integer; const Parameters: RawByteString; MinReplyBytes: LongWord): RawByteString;
var
  Request: TScanRequest;
  Reply: TScanReply;
  Handle: THandle;
  Deadline: QWord;
  Capacity, InputSize: Int64;
  Reason: RawByteString;
begin
  Result := '';
  CheckCancelled(FCancelled);
  InputSize := Int64(SampleBytes) + Length(Parameters);
  Capacity := Max(Int64(MinReplyBytes), Max(InputSize, Int64(Width) * Height * 3 + 131072));
  if (SampleBytes = 0) or (Capacity > MaxWorkerBytes) then
    raise EScanImage.Create('the image exceeds the cleanup buffer limit');
  EnsureMapping(Capacity);
  if Parameters <> '' then Move(Parameters[1], FView^, Length(Parameters));
  Move(Samples^, (PByte(FView) + Length(Parameters))^, SampleBytes);
  if not DuplicateHandle(GetCurrentProcess, FMap, FProcess.ProcessHandle, @Handle, 0, False,
    DUPLICATE_SAME_ACCESS) then RaiseLastOSError;
  Request.Mapping := Handle;
  Request.Capacity := FCapacity;
  Request.Length := InputSize;
  Request.Width := Width;
  Request.Height := Height;
  Request.Kind := Kind;
  Request.Level := Level;
  Request.Flags := Flags;
  Deadline := GetTickCount64 + WorkerTimeout;
  FBusy := True;
  FProcess.Input.WriteBuffer(Request, SizeOf(Request));
  ReadReply(Reply, SizeOf(Reply), Deadline);
  if (Reply.Status = NoChange) and (Reply.Length = 0) then
    FBusy := False
  else if (Reply.Status = ImageChanged) and (Reply.Length > 0) and (Reply.Length <= FCapacity) then
  begin
    SetString(Result, PAnsiChar(FView), Reply.Length);
    FBusy := False;
  end
  else if (Reply.Status = ImageInvalid) and (Reply.Length <= MaxWorkerError) then
  begin
    SetLength(Reason, Reply.Length);
    if Reply.Length <> 0 then ReadReply(Reason[1], Reply.Length, Deadline);
    FBusy := False;
    raise EScanImage.Create(Reason);
  end
  else raise EPdf.Create('The scan image worker returned an invalid result');
end;

function TScanWorker.Clean(const Input: RawByteString; Width, Height, Kind: Integer;
  const Options: TScanCleanOptions): RawByteString;
begin
  Result := Transform(Pointer(Input), Length(Input), Width, Height, Kind, Options.Level,
    Ord(Options.EdgeShadows) or (Ord(Options.Despeckle) shl 1), '');
end;

function AcquireWorker(Cancel: TScanCleanCancelled): TScanWorker;
begin
  CheckCancelled(Cancel);
  System.EnterCriticalSection(WorkerLock);
  try
    Result := IdleWorker;
    IdleWorker := nil;
  finally
    System.LeaveCriticalSection(WorkerLock);
  end;
  if (Result <> nil) and not Result.FProcess.Running then FreeAndNil(Result);
  if Result = nil then Result := TScanWorker.Create(Cancel)
  else Result.FCancelled := Cancel;
end;

procedure ReleaseWorker(Worker: TScanWorker; Reusable: Boolean);
begin
  if Worker = nil then Exit;
  if Reusable then
  begin
    Worker.FCancelled := nil;
    Worker.DropMapping;
    System.EnterCriticalSection(WorkerLock);
    try
      if IdleWorker = nil then
      begin
        IdleWorker := Worker;
        Worker := nil;
      end;
    finally
      System.LeaveCriticalSection(WorkerLock);
    end;
  end;
  Worker.Free;
end;

function ProcessCameraImage(const Image: TPixels; Operation: TCameraImageOperation;
  Level, Mode: Integer; const Parameters: RawByteString; Cancel: TScanCleanCancelled): RawByteString;
const
  CameraCommands: array[TCameraImageOperation] of Integer = (DetectCameraCorners, StraightenCameraPhoto);
var
  Worker: TScanWorker;
begin
  if (Image.Width <= 1) or (Image.Height <= 1) or (Int64(Image.Width) * Image.Height > MaxPixels) or
    (Int64(Image.Width) * Image.Height * 4 <> Length(Image.BGRA)) then
    raise EPdf.Create('Invalid camera image samples');
  Worker := AcquireWorker(Cancel);
  try
    Result := Worker.Transform(Pointer(Image.BGRA), Length(Image.BGRA), Image.Width, Image.Height,
      CameraCommands[Operation], Level, Mode, Parameters);
  finally
    ReleaseWorker(Worker, not Worker.FBusy);
  end;
end;

function ProcessSignatureImage(const Samples: TBytes; Width, Height, Sensitivity: Integer;
  Operation: TSignatureImageOperation; const Parameters: RawByteString; Cancel: TScanCleanCancelled): RawByteString;
const
  SignatureCommands: array[TSignatureImageOperation] of Integer = (PreviewSignature, ScanSignatureFrame, ScanSignatureAuto);
  ReplyBytes: array[TSignatureImageOperation] of LongWord = (16 * 1024 * 1024 + 24, 4 * 1024 * 1024, 4 * 1024 * 1024);
var
  Worker: TScanWorker;
begin
  Worker := AcquireWorker(Cancel);
  try
    Result := Worker.Transform(Pointer(Samples), Length(Samples), Width, Height,
      SignatureCommands[Operation], Sensitivity, 0, Parameters, ReplyBytes[Operation]);
  finally
    ReleaseWorker(Worker, not Worker.FBusy);
  end;
end;

function DefaultScanCleanOptions: TScanCleanOptions;
begin
  Result.Level := 50;
  Result.EdgeShadows := True;
  Result.Despeckle := False;
end;

procedure AddPageNumber(var Pages: TIntArray; Page: Integer);
var
  Count: Integer;
begin
  Count := Length(Pages);
  if (Count > 0) and (Pages[Count - 1] = Page) then Exit;
  SetLength(Pages, Count + 1);
  Pages[Count] := Page;
end;

procedure AddSkip(var Report: TScanCleanReport; const Pages: TIntArray; const Name, Reason: string);
var
  Count: Integer;
begin
  Count := Length(Report.Skipped);
  SetLength(Report.Skipped, Count + 1);
  Report.Skipped[Count].Pages := Pages;
  Report.Skipped[Count].Name := Name;
  Report.Skipped[Count].Reason := Reason;
end;

function Coverage(const Outer, Image: TPdfRect): Double;
var
  Visible: TPdfRect;
begin
  Result := 0;
  Visible := IntersectBox(Outer, Image);
  if HasArea(Visible) then
    Result := (Visible.Right - Visible.Left) * (Visible.Top - Visible.Bottom) /
      ((Outer.Right - Outer.Left) * (Outer.Top - Outer.Bottom));
end;

function FormContainsScan(Q: TQPdf; Dict: TQObj; Points: Double; Depth: Integer;
  var Budget: Integer): Boolean;
var
  XObjects, Item, NewDict: TQObj;
  Name, Kind: string;
  W, H: Double;
begin
  Result := False;
  if (Depth > 8) or (Budget <= 0) then Exit;
  XObjects := Q.Key(Q.Key(Dict, '/Resources'), '/XObject');
  for Name in Q.Keys(XObjects) do
  begin
    Dec(Budget);
    if Budget < 0 then Exit;
    Item := Q.Key(XObjects, Name);
    if not Q.IsStream(Item) then Continue;
    NewDict := qpdf_oh_get_dict(Q.Handle, Item);
    Kind := Q.NameValue(Q.Key(NewDict, '/Subtype'));
    if Kind = '/Image' then
    begin
      W := Q.IntegerValue(Q.Key(NewDict, '/Width'));
      H := Q.IntegerValue(Q.Key(NewDict, '/Height'));
      if (W > 1) and (H > 1) and (W * H >= Points / 4) then Exit(True);
    end
    else if (Kind = '/Form') and FormContainsScan(Q, NewDict, Points, Depth + 1, Budget) then
      Exit(True);
  end;
end;

procedure CollectPage(Doc: TPdfDocument; Q: TQPdf; Page: Integer; Index: TScanIndex;
  var Objects: TScanObjects; var Used: Integer; var Report: TScanCleanReport);
var
  Bounds: TPdfRect;
  Sources: TPageArtworkSources;
  Shares: array of Double;
  CropArea, Covered, OwnImages: Double;
  Dict: TQObj;
  I, Item, Budget, ObjId: Integer;
  Key: QWord;
  HasScanForm: Boolean;
begin
  try
    Bounds := Doc.PageBounds(Page);
    Sources := PageArtworkSources(Q, Q.Page(Page));
  except
    on E: EPdf do
    begin
      AddSkip(Report, TIntArray.Create(Page), '', E.Message);
      Exit;
    end;
  end;
  if not HasArea(Bounds) then
  begin
    AddPageNumber(Report.NotScanned, Page);
    Exit;
  end;
  SetLength(Shares, Length(Sources));
  CropArea := (Bounds.Right - Bounds.Left) * (Bounds.Top - Bounds.Bottom);
  Covered := 0;
  OwnImages := 0;
  HasScanForm := False;
  for I := 0 to High(Sources) do
  begin
    Shares[I] := Coverage(Bounds, Sources[I].Bounds);
    if Shares[I] <= 0 then Continue;
    Dict := qpdf_oh_get_dict(Q.Handle, Sources[I].ObjectRef);
    if Sources[I].IsForm then
    begin
      Budget := 256;
      if not FormContainsScan(Q, Dict, Shares[I] * CropArea, 1, Budget) then Shares[I] := 0;
      HasScanForm := HasScanForm or (Shares[I] >= MinImageShare);
    end
    else if (Q.IntegerValue(Q.Key(Dict, '/Width')) <= 1) or
      (Q.IntegerValue(Q.Key(Dict, '/Height')) <= 1) then Shares[I] := 0
    else OwnImages := OwnImages + Shares[I];
    Covered := Covered + Shares[I];
  end;
  if (Covered < MinScanShare) or ((OwnImages < MinScanShare) and not HasScanForm) then
  begin
    AddPageNumber(Report.NotScanned, Page);
    Exit;
  end;
  for I := 0 to High(Sources) do
  begin
    if Shares[I] < MinImageShare then Continue;
    ObjId := Q.ObjId(Sources[I].ObjectRef);
    if ObjId < 1 then
    begin
      AddSkip(Report, TIntArray.Create(Page), Sources[I].Name, 'it is not an independent image object');
      Continue;
    end;
    Key := (QWord(ObjId) shl 32) or QWord(Q.ObjGen(Sources[I].ObjectRef));
    Item := Index.IndexOf(Key);
    if Item >= 0 then Item := Index.Data[Item]
    else
    begin
      if Used >= MaxTargets then raise EPdf.Create('This cleanup exceeds the image object limit');
      if Used = Length(Objects) then SetLength(Objects, Max(32, Used * 2));
      Item := Used;
      Inc(Used);
      Index.Add(Key, Item);
      Objects[Item].ObjectRef := Sources[I].ObjectRef;
      Objects[Item].Name := Sources[I].Name;
      Objects[Item].IsForm := Sources[I].IsForm;
    end;
    AddPageNumber(Objects[Item].Pages, Page);
  end;
end;

function IdentityDecode(Q: TQPdf; Obj: TQObj; Components: Integer): Boolean;
var
  I: Integer;
  V: TQObj;
begin
  if Q.IsNull(Obj) then Exit(True);
  if Q.Count(Obj) <> Components * 2 then Exit(False);
  for I := 0 to Components * 2 - 1 do
  begin
    V := Q.Item(Obj, I);
    if not Q.IsNumber(V) or (Q.NumberValue(V) <> Ord(Odd(I))) then Exit(False);
  end;
  Result := True;
end;

function FilterName(Q: TQPdf; Filter: TQObj): string;
begin
  if Q.Count(Filter) = 1 then Filter := Q.Item(Filter, 0);
  Result := Q.NameValue(Filter);
end;

function SafeLosslessFilter(Q: TQPdf; Filter: TQObj): Boolean;
var
  I, N: Integer;

  function Supported(Value: TQObj): Boolean;
  var
    Name: string;
  begin
    Name := Q.NameValue(Value);
    Result := (Name = '/FlateDecode') or (Name = '/LZWDecode') or (Name = '/ASCII85Decode') or
      (Name = '/ASCIIHexDecode') or (Name = '/RunLengthDecode');
  end;

begin
  if Q.IsNull(Filter) then Exit(True);
  if Q.IsArray(Filter) then
  begin
    N := Q.Count(Filter);
    if N > 32 then Exit(False);
    for I := 0 to N - 1 do
      if not Supported(Q.Item(Filter, I)) then Exit(False);
    Exit(True);
  end;
  Result := Supported(Filter);
end;

function ReadImage(Q: TQPdf; Obj: TQObj; const Options: TScanCleanOptions;
  out Width, Height, Kind: Integer; var Budget: Int64): RawByteString;
var
  Dict, Filter, ImageMask: TQObj;
  W, H, Bits, Size: Int64;
  Components: Integer;
  Space, Codec: string;
begin
  Dict := qpdf_oh_get_dict(Q.Handle, Obj);
  ImageMask := Q.Key(Dict, '/ImageMask');
  if not Q.IsNull(ImageMask) and (qpdf_oh_is_bool(Q.Handle, ImageMask) <> 0) and
    (qpdf_oh_get_bool_value(Q.Handle, ImageMask) <> 0) then
    raise EScanImage.Create('it is a stencil mask');
  if Q.IsArray(Q.Key(Dict, '/Mask')) then raise EScanImage.Create('it uses a color-key mask');
  Space := Q.NameValue(Q.Key(Dict, '/ColorSpace'));
  if Space = '/DeviceGray' then Components := 1
  else if Space = '/DeviceRGB' then Components := 3
  else raise EScanImage.Create('the image is outside the supported grayscale and RGB color spaces');
  if not IdentityDecode(Q, Q.Key(Dict, '/Decode'), Components) then
    raise EScanImage.Create('the image uses a remapping decode array');
  W := Q.IntegerValue(Q.Key(Dict, '/Width'));
  H := Q.IntegerValue(Q.Key(Dict, '/Height'));
  Bits := Q.IntegerValue(Q.Key(Dict, '/BitsPerComponent'));
  if (W < 2) or (H < 2) or (W > 32768) or (H > 32768) or (W * H > MaxPixels) then
    raise EScanImage.Create('it exceeds the cleanup image dimensions');
  Width := W;
  Height := H;
  if Bits = 8 then
  begin
    if Components = 3 then Kind := RGBSamples else Kind := GraySamples;
    Size := W * H * Components;
  end
  else if (Bits = 1) and (Components = 1) then
  begin
    if not Options.Despeckle then
      raise EScanImage.Create('turn on Despeckle to clean a black and white image');
    Kind := BitonalSamples;
    Size := ((W + 7) div 8) * H;
  end
  else raise EScanImage.Create('its bit depth is outside the supported scan formats');
  Filter := Q.Key(Dict, '/Filter');
  Codec := FilterName(Q, Filter);
  if Codec = '/DCTDecode' then
  begin
    if (Bits <> 8) or not Q.IsNull(Q.Key(Dict, '/DecodeParms')) then
      raise EScanImage.Create('JPEG parameters require special color decoding');
    if Components = 3 then Kind := RGBJPEG else Kind := GrayJPEG;
  end
  else if not SafeLosslessFilter(Q, Filter) then
    raise EScanImage.Create('the scan uses an unsupported image filter');
  if W * H > Budget then raise EScanImage.Create('the job reached its image sample limit');
  Dec(Budget, W * H);
  try
    if Kind in [GrayJPEG, RGBJPEG] then Result := Q.RawStream(Obj)
    else
    begin
      Result := Q.DecodedStream(Obj, Size);
      if Length(Result) <> Size then raise EPdf.Create('its samples do not match the declared image size');
    end;
  except
    on E: EPdf do raise EScanImage.Create(E.Message);
  end;
end;

function CleanScannedPages(Doc: TPdfDocument; const Pages: TIntArray;
  const Options: TScanCleanOptions; Cancel: TScanCleanCancelled; out Report: TScanCleanReport): TBytes;
var
  Q: TQPdf;
  Index: TScanIndex;
  Worker: TScanWorker;
  Selected, Cleaned: array of Boolean;
  Objects: TScanObjects;
  Changed: TQObjects;
  Page, I, Total, W, H, Kind: Integer;
  Budget: Int64;
  Obj: TScanObject;
  Null, Filter: TQObj;
  Input, Output: RawByteString;
  Reusable: Boolean;
begin
  Result := nil;
  Report := Default(TScanCleanReport);
  Doc.Require(pcModify);
  CheckCancelled(Cancel);
  if (Options.Level < 0) or (Options.Level > 100) then
    raise EPdf.Create('Background removal must be between 0 and 100');
  SetLength(Selected, Doc.PageCount + 1);
  SetLength(Cleaned, Length(Selected));
  for Page in Pages do
  begin
    if (Page < 1) or (Page > Doc.PageCount) then raise EPdf.Create('Page number is out of range');
    Selected[Page] := True;
  end;
  Q := Doc.OpenObjects;
  Worker := nil;
  Reusable := False;
  Index := nil;
  try
    Index := TScanIndex.Create;
    Index.Sorted := True;
    Total := 0;
    for Page := 1 to Doc.PageCount do
      if (Length(Pages) = 0) or Selected[Page] then
      begin
        CheckCancelled(Cancel);
        CollectPage(Doc, Q, Page, Index, Objects, Total, Report);
      end;
    SetLength(Changed, Total);
    Budget := MaxJobPixels;
    for I := 0 to Total - 1 do
    begin
      CheckCancelled(Cancel);
      Obj := Objects[I];
      if Obj.IsForm then
      begin
        AddSkip(Report, Obj.Pages, Obj.Name, 'it is drawn inside grouped artwork');
        Continue;
      end;
      if (Options.Level = 0) and not Options.EdgeShadows and not Options.Despeckle then
      begin
        AddSkip(Report, Obj.Pages, Obj.Name, 'all cleanup filters are off');
        Continue;
      end;
      try
        Input := ReadImage(Q, Obj.ObjectRef, Options, W, H, Kind, Budget);
        if Worker = nil then Worker := AcquireWorker(Cancel);
        Output := Worker.Clean(Input, W, H, Kind, Options);
      except
        on E: EScanImage do
        begin
          AddSkip(Report, Obj.Pages, Obj.Name, E.Message);
          Continue;
        end;
      end;
      if Output = '' then
      begin
        AddSkip(Report, Obj.Pages, Obj.Name, 'the current filters leave its samples unchanged');
        Continue;
      end;
      if Kind in [GrayJPEG, RGBJPEG] then Filter := Q.NewName('/DCTDecode')
      else Filter := Q.NewName('/FlateDecode');
      Null := qpdf_oh_new_null(Q.Handle);
      qpdf_oh_replace_stream_data(Q.Handle, Obj.ObjectRef, Pointer(Output), Length(Output), Filter, Null);
      Q.Check('Write cleaned image');
      Changed[Report.Images] := Obj.ObjectRef;
      Inc(Report.Images);
      for Page in Obj.Pages do Cleaned[Page] := True;
    end;
    CheckCancelled(Cancel);
    Reusable := True;
    if Report.Images = 0 then Exit;
    for Page := 1 to Doc.PageCount do
      if Cleaned[Page] then AddPageNumber(Report.Pages, Page);
    SetLength(Changed, Report.Images);
    if not Q.TryAppend(Changed, Result) then Result := Q.Rewrite;
    CheckCancelled(Cancel);
  finally
    ReleaseWorker(Worker, Reusable);
    Index.Free;
    Q.Free;
  end;
end;

function ScanCleanSummary(const Report: TScanCleanReport): string;
var
  Pages, Other, Skipped: Integer;
begin
  Pages := Length(Report.Pages);
  Other := Length(Report.NotScanned);
  Skipped := Length(Report.Skipped);
  case Pages of
    0: Result := 'No scanned pages were cleaned.';
    1: Result := 'Cleaned the scan on one page.';
    else Result := Format('Cleaned the scans on %d pages.', [Pages]);
  end;
  if Other = 1 then Result := Result + ' One selected page has no scan.'
  else if Other > 1 then Result := Result + Format(' %d selected pages have no scan.', [Other]);
  if Skipped > 0 then Result := Result + Format(' Skipped %d on page %d (%s).',
    [Skipped, Report.Skipped[0].Pages[0], Report.Skipped[0].Reason]);
end;

initialization
  System.InitCriticalSection(WorkerLock);
finalization
  IdleWorker.Free;
  System.DoneCriticalSection(WorkerLock);
end.
