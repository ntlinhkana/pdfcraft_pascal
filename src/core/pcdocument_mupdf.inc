function TPdfDocument.MuPageInfo(Index: Integer): TPCMPageInfo;
var
  Failure: TPCMError;
begin
  if (Index < 1) or (Index > FCount) then raise EPdf.Create('Page number is out of range');
  EnterCriticalSection(FMuLock);
  try
    if FMuIndex = Index then Exit(FMuPageInfo);
    PCMCheck(PCMDocPageInfo(FMuDoc, Index - 1, Result, Failure), Failure, 'Read PDF page geometry');
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.RequireMuPage(Index: Integer): Pointer;
var
  Failure: TPCMError;
begin
  if (Index < 1) or (Index > FCount) then raise EPdf.Create('Page number is out of range');
  if FMuIndex <> Index then
  begin
    if FMuPage <> nil then PCMPageDrop(FMuPage);
    FMuPage := nil;
    FMuIndex := -1;
    PCMCheck(PCMPageOpen(FMuDoc, Index - 1, FMuPage, FMuPageInfo, Failure), Failure, 'Read PDF page');
    FMuIndex := Index;
  end;
  Result := FMuPage;
end;

function TPdfDocument.MuText(Index: Integer; out Count: Integer): PPCMChar;
var
  Failure: TPCMError;
  Size: SizeUInt;
begin
  PCMCheck(PCMPageText(RequireMuPage(Index), Result, Size, Failure), Failure, 'Read PDF page text');
  if Size > MaxTextChars then raise EPdf.Create('Page text exceeds the supported character limit');
  Count := Size;
end;

function TPdfDocument.PageSize(Index: Integer): TPageSize;
var
  Info: TPCMPageInfo;
begin
  Info := MuPageInfo(Index);
  Result.Width := Info.Width;
  Result.Height := Info.Height;
end;

function TPdfDocument.PageBounds(Index: Integer): TPdfRect;
begin
  Result := PCMRect(MuPageInfo(Index).Crop);
end;

function TPdfDocument.DisplayMatrix(Index: Integer): TPdfAffine;
var
  M: TPCMMatrix;
begin
  M := MuPageInfo(Index).PDFToDisplay;
  Result := Affine(M.A, M.B, M.C, M.D, M.E, M.F);
end;

function TPdfDocument.PageLabel(Index: Integer): string;
var
  Failure: TPCMError;
  LabelText: array[0..4095] of AnsiChar;
  Needed: SizeUInt;
begin
  if (Index < 1) or (Index > FCount) then raise EPdf.Create('Page number is out of range');
  EnterCriticalSection(FMuLock);
  try
    PCMCheck(PCMDocLabel(FMuDoc, Index - 1, @LabelText[0], SizeOf(LabelText), Needed, Failure),
      Failure, 'Read PDF page label');
    SetString(Result, PAnsiChar(@LabelText[0]), Needed - 1);
  finally
    LeaveCriticalSection(FMuLock);
  end;
  if Result = '' then Result := IntToStr(Index);
end;

function TPdfDocument.Metadata(const Key: AnsiString): string;
var
  Failure: TPCMError;
  Local: array[0..511] of AnsiChar;
  Needed, Capacity: SizeUInt;
  Status: LongInt;
begin
  EnterCriticalSection(FMuLock);
  try
    Status := PCMDocMetadata(FMuDoc, PAnsiChar(Key), @Local[0], SizeOf(Local), Needed, Failure);
    if Status = PCM_OK then
    begin
      SetString(Result, PAnsiChar(@Local[0]), Needed - 1);
      Exit;
    end;
    if (Status <> PCM_RANGE) or (Needed > MaxProtocolBytes) then
      PCMCheck(Status, Failure, 'Read PDF metadata');
    Capacity := Needed;
    SetLength(Result, Capacity);
    PCMCheck(PCMDocMetadata(FMuDoc, PAnsiChar(Key), PAnsiChar(Result), Capacity, Needed, Failure),
      Failure, 'Read PDF metadata');
    SetLength(Result, Needed - 1);
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.Text(Index: Integer; Start: Integer; Count: Integer): string;
var
  Chars: PPCMChar;
  Available: Integer;
begin
  Require(pcCopy);
  EnterCriticalSection(FMuLock);
  try
    Chars := MuText(Index, Available);
    if (Start < 0) or (Start > Available) then raise EPdf.Create('Text position is out of range');
    if Count < 0 then Count := Available - Start else Count := Min(Count, Available - Start);
    Result := PCMReadText(Chars, Start, Count);
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.PatternText(Index: Integer; out CharPositions: TIntArray): UnicodeString;
var
  Chars: PPCMChar;
  Count: Integer;
begin
  Require(pcCopy);
  EnterCriticalSection(FMuLock);
  try
    Chars := MuText(Index, Count);
    Result := PCMPatternText(Chars, Count, CharPositions);
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.TextRectangles(Index, Start, Count: Integer): TPdfRects;
var
  Chars: PPCMChar;
  Available: Integer;
begin
  Require(pcCopy);
  EnterCriticalSection(FMuLock);
  try
    Chars := MuText(Index, Available);
    if (Start < 0) or (Count < 1) or (Int64(Start) + Count > Available) then
      raise EPdf.Create('Text rectangle range is outside the page text');
    Result := PCMTextRects(Chars, Start, Count);
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.OcrTextCoverage(Index: Integer; IncludeRectangles: Boolean; out HasText: Boolean): TPdfRects;
var
  Chars: PPCMChar;
  Count: Integer;
begin
  if not (pcCopy in FAccess.Allowed) then Require(pcModify);
  EnterCriticalSection(FMuLock);
  try
    Chars := MuText(Index, Count);
    HasText := PCMHasText(Chars, Count);
    Result := nil;
    if IncludeRectangles and HasText then Result := PCMGlyphRects(Chars, Count);
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.SelectText(Index, A, B: Integer; out Rects: TPdfRects): string;
var
  Chars: PPCMChar;
  Available, Start, Count: Integer;
begin
  Require(pcCopy);
  EnterCriticalSection(FMuLock);
  try
    Chars := MuText(Index, Available);
    Start := Min(A, B);
    if (Start < 0) or (Max(A, B) >= Available) then
      raise EPdf.Create('Selection is outside the page text');
    Count := Max(A, B) - Start + 1;
    Result := PCMReadText(Chars, Start, Count);
    Rects := PCMTextRects(Chars, Start, Count);
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.TextPosition(Index: Integer; X, Y, Tolerance: Double): Integer;
var
  Chars: PPCMChar;
  Count: Integer;
begin
  Require(pcCopy);
  EnterCriticalSection(FMuLock);
  try
    Chars := MuText(Index, Count);
    Result := PCMTextPosition(Chars, Count, X, Y, Tolerance);
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.SearchPage(Index: Integer; const Value: string; Limit: Integer;
  CaseSensitive, WholeWord: Boolean): TTextMatches;
var
  Chars: PPCMChar;
  Count, I: Integer;
  Hits: TPCMTextRanges;
begin
  Result := nil;
  if Value = '' then Exit;
  if (Length(Value) > 4096) or (Pos(#0, Value) <> 0) or (Limit < 1) or (Limit > 10000) then
    raise EPdf.Create('Invalid text search query or result limit');
  EnterCriticalSection(FMuLock);
  try
    Chars := MuText(Index, Count);
    Hits := PCMSearchText(Chars, Count, Value, Limit, CaseSensitive, WholeWord);
    SetLength(Result, Length(Hits));
    for I := 0 to High(Hits) do
    begin
      Result[I].Page := Index;
      Result[I].Start := Hits[I].Start;
      Result[I].Count := Hits[I].Count;
      Result[I].Rects := PCMTextRects(Chars, Hits[I].Start, Hits[I].Count);
    end;
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfSearchPage.Search(const Needle: TPCMSearchIndex; Limit: Integer; WholeWord: Boolean): TTextMatches;
var
  Hits: TPCMTextRanges;
  I: Integer;
begin
  Result := nil;
  Hits := PCMSearchIndexed(FIndex, Needle, Limit, WholeWord);
  SetLength(Result, Length(Hits));
  for I := 0 to High(Hits) do
  begin
    Result[I].Page := FPage;
    Result[I].Start := Hits[I].Start;
    Result[I].Count := Hits[I].Count;
    Result[I].Rects := PCMTextRects(PPCMChar(Pointer(FChars)), Hits[I].Start, Hits[I].Count);
  end;
end;

function TPdfSearchPage.MemoryBytes: SizeUInt;
begin
  Result := SizeUInt(Length(FChars)) * SizeOf(TPCMChar) +
    SizeUInt(Length(FIndex.Values)) * (SizeOf(LongWord) + SizeOf(Integer) + SizeOf(Boolean));
end;

function TPdfDocument.IndexSearchPage(Index: Integer; CaseSensitive: Boolean): TPdfSearchPage;
var
  Chars: PPCMChar;
  Count: Integer;
begin
  // The reader's index returns match locations only. Copy, export and text
  // replacement check their respective permissions before retrieving content.
  Result := TPdfSearchPage.Create;
  try
    EnterCriticalSection(FMuLock);
    try
      Chars := MuText(Index, Count);
      Result.FPage := Index;
      SetLength(Result.FChars, Count);
      if Count > 0 then Move(Chars^, Result.FChars[0], Count * SizeOf(TPCMChar));
    finally
      LeaveCriticalSection(FMuLock);
    end;
    Result.FIndex := PCMIndexText(PPCMChar(Pointer(Result.FChars)), Count, CaseSensitive);
  except
    Result.Free;
    raise;
  end;
end;

function TPdfDocument.StyledText(Index: Integer): TStyledTextRuns;
var
  Chars: PPCMChar;
  Count, At, First, Used: Integer;
  StyleFlags: LongWord;
  FontSize: Single;
  procedure Add(const Run: TStyledTextRun);
  begin
    if Used >= 50000 then raise EPdf.Create('Page has too many styled text runs to export');
    if Used = Length(Result) then SetLength(Result, Max(16, Used * 2));
    Result[Used] := Run;
    Inc(Used);
  end;
var
  Run: TStyledTextRun;
begin
  Require(pcCopy);
  Result := nil;
  Used := 0;
  EnterCriticalSection(FMuLock);
  try
    Chars := MuText(Index, Count);
    At := 0;
    while At < Count do
    begin
      Run := Default(TStyledTextRun);
      if (Chars[At].Flags and PCM_CHAR_LINE_BREAK) <> 0 then
      begin
        Run.LineBreak := True;
        Inc(At);
      end
      else
      begin
        First := At;
        FontSize := Chars[At].Size;
        StyleFlags := Chars[At].Flags and (PCM_CHAR_BOLD or PCM_CHAR_ITALIC);
        Inc(At);
        while (At < Count) and ((Chars[At].Flags and PCM_CHAR_LINE_BREAK) = 0) and
          ((Chars[At].Flags and (PCM_CHAR_BOLD or PCM_CHAR_ITALIC)) = StyleFlags) and
          SameValue(Chars[At].Size, FontSize, 0.01) do Inc(At);
        Run.Text := PCMReadText(Chars, First, At - First);
        Run.Size := FontSize;
        if IsNan(Run.Size) or IsInfinite(Run.Size) or (Run.Size < 1) or (Run.Size > 500) then Run.Size := 11;
        Run.Bold := (StyleFlags and PCM_CHAR_BOLD) <> 0;
        Run.Italic := (StyleFlags and PCM_CHAR_ITALIC) <> 0;
      end;
      Add(Run);
    end;
    SetLength(Result, Used);
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function PDFDestination(const Native: TPCMDestination): TPdfDestination;
begin
  Result.Page := Native.Page + 1;
  Result.Kind := Native.Kind;
  Result.HasX := (Native.Coordinates and 1) <> 0;
  Result.HasY := (Native.Coordinates and 2) <> 0;
  Result.X := Native.X;
  Result.Y := Native.Y;
  Result.Width := Native.Width;
  Result.Height := Native.Height;
  Result.Zoom := Native.Zoom;
end;

function TPdfDocument.Bookmarks: TBookmarks;
var
  Items: PPCMBookmark;
  Count: SizeUInt;
  I: Integer;
  Failure: TPCMError;
begin
  Result := nil;
  EnterCriticalSection(FMuLock);
  try
    PCMCheck(PCMDocBookmarks(FMuDoc, Items, Count, Failure), Failure, 'Read PDF bookmarks');
    SetLength(Result, Count);
    for I := 0 to High(Result) do
    begin
      Result[I].Title := string(Items[I].Title);
      Result[I].Destination := PDFDestination(Items[I].Destination);
      Result[I].Page := Result[I].Destination.Page;
      Result[I].Parent := Items[I].Parent;
    end;
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.AttachmentNames: TStringArray;
var
  Count: SizeUInt;
  I: Integer;
  Name: PAnsiChar;
  Failure: TPCMError;
begin
  Result := nil;
  EnterCriticalSection(FMuLock);
  try
    PCMCheck(PCMDocAttachmentCount(FMuDoc, Count, Failure), Failure, 'List attachments');
    SetLength(Result, Count);
    for I := 0 to High(Result) do
    begin
      PCMCheck(PCMDocAttachmentName(FMuDoc, I, Name, Failure), Failure, 'Read attachment name');
      Result[I] := string(Name);
    end;
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.Attachment(Index: Integer): TBytes;
var
  Buffer: TPCMBuffer;
  Failure: TPCMError;
begin
  Result := nil;
  Require(pcCopy);
  if Index < 1 then raise EPdf.Create('Attachment number is out of range');
  EnterCriticalSection(FMuLock);
  try
    PCMCheck(PCMDocAttachment(FMuDoc, Index - 1, Buffer, Failure), Failure, 'Read attachment');
    try
      SetLength(Result, Buffer.Length);
      if Buffer.Length > 0 then Move(Buffer.Data^, Result[0], Buffer.Length);
    finally
      PCMDocBufferDrop(FMuDoc, Buffer);
    end;
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.FormFields(Index: Integer): TFormFields;
var
  Count: SizeUInt;
  Items: PPCMField;
  AnnotationFlags: PLongInt;
  I, J, Selected: Integer;
  Source: PPCMField;
  Failure: TPCMError;
begin
  Result := nil;
  EnterCriticalSection(FMuLock);
  try
    PCMCheck(PCMPageFieldsWithFlags(RequireMuPage(Index), Items, AnnotationFlags, Count, Failure),
      Failure, 'Read page form fields');
    SetLength(Result, Count);
    for I := 0 to High(Result) do
    begin
      Source := @Items[I];
      Result[I].Name := string(Source^.Name);
      Result[I].Value := string(Source^.Value);
      Result[I].Tooltip := string(Source^.Tooltip);
      Result[I].ExportValue := string(Source^.ExportValue);
      Result[I].Bounds := PCMRect(Source^.Bounds);
      Result[I].Kind := Source^.Kind;
      Result[I].Flags := Source^.Flags;
      Result[I].AnnotationFlags := AnnotationFlags[I];
      SetLength(Result[I].Options, Source^.OptionCount);
      SetLength(Result[I].Selected, Source^.OptionCount);
      Selected := 0;
      for J := 0 to Source^.OptionCount - 1 do
      begin
        Result[I].Options[J] := string(Source^.Options[J].Title);
        if Source^.Options[J].Selected = 0 then Continue;
        Result[I].Selected[Selected] := J + 1;
        Inc(Selected);
      end;
      SetLength(Result[I].Selected, Selected);
    end;
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.HasFillCandidate(Index: Integer; X, Y: Double): Boolean;
var
  Found: LongInt;
  Failure: TPCMError;
begin
  EnterCriticalSection(FMuLock);
  try
    PCMCheck(PCMPageFillCandidate(RequireMuPage(Index), X, Y, Found, Failure),
      Failure, 'Read page annotation');
    Result := Found <> 0;
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.LinkDestination(Index: Integer; X, Y: Double; out Url: string): TPdfDestination;
var
  Target: TPCMDestination;
  URI: PAnsiChar;
  Failure: TPCMError;
  Address, LowerAddress: string;
  C: Char;
begin
  Url := '';
  EnterCriticalSection(FMuLock);
  try
    PCMCheck(PCMPageLink(RequireMuPage(Index), X, Y, Target, URI, Failure), Failure, 'Read page link');
    Result := PDFDestination(Target);
    if (URI = nil) or (StrLen(URI) > 8192) then Exit;
    Address := string(URI);
    LowerAddress := LowerCase(Address);
    if (Copy(LowerAddress, 1, 7) <> 'http://') and (Copy(LowerAddress, 1, 8) <> 'https://') then Exit;
    for C in Address do if Ord(C) <= 32 then Exit;
    Url := Address;
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.Artwork(Index: Integer): TArtworkList;
var
  Objects: TQPdf;
  Items: TPageArtworkSources;
  PageBox: TPdfRect;
  I: Integer;
begin
  PageBox := PageBounds(Index);
  Objects := OpenObjects;
  try
    Items := PageArtworkSources(Objects, Objects.Page(Index));
    Result := nil;
    SetLength(Result, Length(Items));
    for I := 0 to High(Items) do
    begin
      Result[I].Number := I + 1;
      Result[I].IsForm := Items[I].IsForm;
      Result[I].Cropped := Items[I].Cropped;
      Result[I].Bounds := Items[I].UnclippedBounds;
      Result[I].Visible := IntersectBox(Items[I].Bounds, PageBox);
      Result[I].PixelWidth := Items[I].PixelWidth;
      Result[I].PixelHeight := Items[I].PixelHeight;
    end;
  finally
    Objects.Free;
  end;
end;

function ArtworkImageObject(Objects: TQPdf; Index, Number: Integer): TQObj;
var
  Items: TPageArtworkSources;
begin
  Items := PageArtworkSources(Objects, Objects.Page(Index));
  if (Number < 1) or (Number > Length(Items)) or Items[Number - 1].IsForm then
    raise EPdf.Create('Select a raster image');
  Result := Items[Number - 1].ObjectRef;
end;

function TPdfDocument.ArtworkPixels(Index, Number: Integer): TPixels;
var
  Objects: TQPdf;
  Image: TQObj;
  ID, Generation: Integer;
  Buffer: TPCMBuffer;
  Failure: TPCMError;
begin
  Require(pcCopy);
  Result := Default(TPixels);
  Objects := OpenObjects;
  try
    Image := ArtworkImageObject(Objects, Index, Number);
    ID := Objects.ObjId(Image);
    Generation := Objects.ObjGen(Image);
  finally
    Objects.Free;
  end;
  EnterCriticalSection(FMuLock);
  try
    PCMCheck(PCMDocImage(FMuDoc, ID, Generation, Buffer, Result.Width, Result.Height, Failure),
      Failure, 'Decode PDF image');
    try
      SetLength(Result.BGRA, Buffer.Length);
      if Buffer.Length > 0 then Move(Buffer.Data^, Result.BGRA[0], Buffer.Length);
    finally
      PCMDocBufferDrop(FMuDoc, Buffer);
    end;
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.ArtworkJpeg(Index, Number: Integer): TBytes;
var
  Objects: TQPdf;
  Image, Dict, Filter: TQObj;
  Data: RawByteString;
begin
  Require(pcCopy);
  Result := nil;
  Objects := OpenObjects;
  try
    Image := ArtworkImageObject(Objects, Index, Number);
    Dict := qpdf_oh_get_dict(Objects.Handle, Image);
    Filter := Objects.Key(Dict, '/Filter');
    if Objects.IsArray(Filter) then
    begin
      if Objects.Count(Filter) <> 1 then Exit;
      Filter := Objects.Item(Filter, 0);
    end;
    if (Objects.NameValue(Filter) <> '/DCTDecode') or Objects.Has(Dict, '/Mask') or
      Objects.Has(Dict, '/SMask') or Objects.Has(Dict, '/ImageMask') or
      Objects.Has(Dict, '/Decode') then Exit;
    Data := Objects.RawStream(Image);
    if (Length(Data) < 4) or (Length(Data) > 128 * 1024 * 1024) or
      (Data[1] <> #$FF) or (Data[2] <> #$D8) then Exit;
    SetLength(Result, Length(Data));
    Move(Data[1], Result[0], Length(Data));
  finally
    Objects.Free;
  end;
end;

function TPdfDocument.EditArtwork(Index, Number: Integer; const Edit: TArtworkEdit): TBytes;
begin
  Result := EditPageArtwork(Self, Index, Number, Edit);
end;

function TPdfDocument.FlattenAnnotations(const Pages: TIntArray; ForPrint: Boolean): TBytes;
var
  Snapshot: Pointer;
  Info: TPCMDocInfo;
  Indices: TIntArray;
  Buffer: TPCMBuffer;
  Failure: TPCMError;
  I: Integer;
begin
  Require(pcModify);
  Require(pcComment);
  Require(pcForm);
  if Length(Pages) = 0 then raise EPdf.Create('Select pages to flatten');
  SetLength(Indices, Length(Pages));
  for I := 0 to High(Pages) do
  begin
    if (Pages[I] < 1) or (Pages[I] > FCount) then raise EPdf.Create('Page number is out of range');
    Indices[I] := Pages[I] - 1;
  end;
  PCMCheck(PCMDocOpen(Pointer(FBytes), Length(FBytes), PAnsiChar(FPassword), Snapshot, Info,
    Failure), Failure, 'Open PDF for annotation flattening');
  try
    PCMCheck(PCMDocFlatten(Snapshot, @Indices[0], Length(Indices), Ord(ForPrint), Buffer, Failure),
      Failure, 'Flatten annotations');
    try
      if Buffer.Length = 0 then Exit(FBytes);
      Result := nil;
      SetLength(Result, Buffer.Length);
      Move(Buffer.Data^, Result[0], Buffer.Length);
    finally
      PCMDocBufferDrop(Snapshot, Buffer);
    end;
  finally
    PCMDocDrop(Snapshot);
  end;
end;

function TPdfDocument.Signatures: TSignatures;
var
  Items: PPCMSignature;
  Count: SizeUInt;
  I: Integer;
  Source: PPCMSignature;
  Failure: TPCMError;
begin
  Result := nil;
  EnterCriticalSection(FMuLock);
  try
    PCMCheck(PCMDocSignatures(FMuDoc, Items, Count, Failure), Failure, 'Read PDF signatures');
    SetLength(Result, Count);
    for I := 0 to High(Result) do
    begin
      Source := @Items[I];
      Result[I].SubFilter := string(Source^.SubFilter);
      Result[I].Reason := string(Source^.Reason);
      Result[I].Time := string(Source^.Time);
      Result[I].Certification := Source^.Certification;
      SetLength(Result[I].ByteRange, Source^.RangeCount);
      if Source^.RangeCount > 0 then
        Move(Source^.ByteRange[0], Result[I].ByteRange[0], Source^.RangeCount * SizeOf(LongInt));
      SetLength(Result[I].Contents, Source^.ContentLength);
      if Source^.ContentLength > 0 then
        Move(Source^.Contents^, Result[I].Contents[0], Source^.ContentLength);
    end;
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;

function TPdfDocument.PixelMatrix(Index, Width, Height, Rotation: Integer): TPdfAffine;
var
  Info: TPCMPageInfo;
  M: TPCMMatrix;
  View: TPdfAffine;
begin
  if (Width < 1) or (Height < 1) or (Rotation < 0) or (Rotation > 3) then
    raise EPdf.Create('Render dimensions or rotation are out of range');
  Info := MuPageInfo(Index);
  M := Info.PDFToDisplay;
  case Rotation of
    1: View := Affine(0, Height / Info.Width, -Width / Info.Height, 0, Width, 0);
    2: View := Affine(-Width / Info.Width, 0, 0, -Height / Info.Height, Width, Height);
    3: View := Affine(0, -Height / Info.Width, Width / Info.Height, 0, 0, Height);
    else View := Affine(Width / Info.Width, 0, 0, Height / Info.Height, 0, 0);
  end;
  Result := Compose(View, Affine(M.A, M.B, M.C, M.D, M.E, M.F));
end;

function TPdfDocument.PageToPixel(Index, Width, Height, Rotation: Integer; X, Y: Double): TPoint;
var
  PX, PY: Double;
begin
  MapPoint(PixelMatrix(Index, Width, Height, Rotation), X, Y, PX, PY);
  Result.X := Round(PX);
  Result.Y := Round(PY);
end;

procedure TPdfDocument.PixelToPage(Index, Width, Height, Rotation, X, Y: Integer; out PX, PY: Double);
begin
  MapPoint(Invert(PixelMatrix(Index, Width, Height, Rotation)), X, Y, PX, PY);
end;

procedure TPdfDocument.RenderInto(Index, Width, Height, Rotation: Integer; const Tile: TRect;
  Buffer: Pointer; BufferLength: SizeUInt; WithAnnotations, ForPrint, HighlightFields: Boolean;
  CancelEvent: THandle);
var
  Failure: TPCMError;
  Area: TPCMTile;
  Flags: LongWord;
begin
  Area.Left := Tile.Left;
  Area.Top := Tile.Top;
  Area.Right := Tile.Right;
  Area.Bottom := Tile.Bottom;
  Flags := Ord(WithAnnotations) * PCM_RENDER_ANNOTATIONS or Ord(ForPrint) * PCM_RENDER_PRINT or
    Ord(HighlightFields) * PCM_RENDER_HIGHLIGHT_FIELDS;
  EnterCriticalSection(FMuLock);
  try
    PCMCheck(PCMPageRender(RequireMuPage(Index), Width, Height, Rotation, Area, Flags, Buffer,
      BufferLength, CancelEvent, Failure), Failure, 'Render PDF page');
  finally
    LeaveCriticalSection(FMuLock);
  end;
end;
