unit pccomparetext;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fpjson, pcdocument;

procedure CompareDocumentWords(OldDoc, NewDoc: TPdfDocument; MaxPages: Integer; SameBytes: Boolean;
  CancelEvent: THandle; Report: TJSONObject; out ChangedPages: TBytes;
  const SelectedNewPages: TBytes = nil);

implementation

uses Classes, Math, Windows, pcbase;

const
  DirectWords = 3000;
  WordLimit = 500000;
  TextLimit = 20 * 1024 * 1024;
  ChangeLimit = 500;
  ChangeTextLimit = 16000;

type
  TWord = record
    Text: UTF8String;
    Page, FirstChar, LastChar: Integer;
  end;
  TWords = array of TWord;
  TAnchor = record
    OldIndex, NewIndex: Integer;
  end;
  TAnchors = array of TAnchor;
  TChangeKind = (ckInserted, ckDeleted, ckReplaced);

procedure CheckCancelled(Event: THandle);
begin
  if (Event <> 0) and (WaitForSingleObject(Event, 0) = WAIT_OBJECT_0) then
    raise EPdfRenderCancelled.Create('Comparison cancelled');
end;

function ReadWords(Doc: TPdfDocument; MaxPages: Integer; CancelEvent: THandle): TWords;
var
  Page, At, First, Used, Characters: Integer;
  Positions: TIntArray;
  Text: UnicodeString;
  Underline: Boolean;
begin
  Result := nil;
  Used := 0;
  Characters := 0;
  for Page := 1 to Min(Doc.PageCount, MaxPages) do
  begin
    CheckCancelled(CancelEvent);
    Text := Doc.PatternText(Page, Positions);
    Inc(Characters, Length(Text));
    if Characters > TextLimit then raise EPdf.Create('The document has too much text to compare');
    At := 1;
    while At <= Length(Text) do
    begin
      if Text[At] = ' ' then
      begin
        Inc(At);
        Continue;
      end;
      if Used mod 256 = 0 then CheckCancelled(CancelEvent);
      First := At;
      Underline := Text[At] = '_';
      Inc(At);
      while (At <= Length(Text)) and (Text[At] <> ' ') and ((Text[At] = '_') = Underline) do Inc(At);
      if Used >= WordLimit then raise EPdf.Create('The document has too many words to compare');
      if Used = Length(Result) then SetLength(Result, Min(WordLimit, Max(256, Used * 2)));
      Result[Used].Text := UTF8Encode(Copy(Text, First, At - First));
      Result[Used].Page := Page;
      Result[Used].FirstChar := Positions[First - 1];
      Result[Used].LastChar := Positions[At - 2];
      Inc(Used);
    end;
  end;
  SetLength(Result, Used);
end;

function LexicalOrder(List: TStringList; Left, Right: Integer): Integer;
var
  A, B: RawByteString;
begin
  A := List[Left];
  B := List[Right];
  if A < B then Exit(-1);
  if A > B then Exit(1);
  Result := 0;
end;

function SharedAnchors(const OldWords, NewWords: TWords; OldFirst, OldEnd,
  NewFirst, NewEnd: Integer; CancelEvent: THandle): TAnchors;
var
  Words: TStringList;
  Offsets, Previous, Tails: TIntArray;
  I, J, A, B, LowIndex, HighIndex, Middle, Used: Integer;
begin
  Result := nil;
  if (OldFirst = OldEnd) or (NewFirst = NewEnd) then Exit;
  SetLength(Offsets, OldEnd - OldFirst);
  FillDWord(Offsets[0], Length(Offsets), High(DWord));
  Words := TStringList.Create;
  try
    Words.Capacity := (OldEnd - OldFirst) + (NewEnd - NewFirst);
    for I := OldFirst to OldEnd - 1 do Words.AddObject(OldWords[I].Text, TObject(PtrInt(I + 1)));
    for I := NewFirst to NewEnd - 1 do Words.AddObject(NewWords[I].Text, TObject(-PtrInt(I + 1)));
    CheckCancelled(CancelEvent);
    Words.CustomSort(@LexicalOrder);
    CheckCancelled(CancelEvent);
    I := 0;
    while I < Words.Count do
    begin
      J := I + 1;
      while (J < Words.Count) and (Words[I] = Words[J]) do Inc(J);
      if J = I + 2 then
      begin
        A := PtrInt(Words.Objects[I]);
        B := PtrInt(Words.Objects[I + 1]);
        if (Min(A, B) < 0) and (Max(A, B) > 0) then
          Offsets[Max(A, B) - 1 - OldFirst] := -Min(A, B) - 1;
      end;
      I := J;
    end;
  finally
    Words.Free;
  end;

  // Find the increasing sequence of shared, unique words.
  SetLength(Previous, Length(Offsets));
  SetLength(Tails, Length(Offsets));
  Used := 0;
  for I := 0 to High(Offsets) do
  begin
    if I mod 256 = 0 then CheckCancelled(CancelEvent);
    if Offsets[I] < 0 then Continue;
    LowIndex := 0;
    HighIndex := Used;
    while LowIndex < HighIndex do
    begin
      Middle := (LowIndex + HighIndex) div 2;
      if Offsets[Tails[Middle]] < Offsets[I] then LowIndex := Middle + 1
      else HighIndex := Middle;
    end;
    Previous[I] := -1;
    if LowIndex > 0 then Previous[I] := Tails[LowIndex - 1];
    Tails[LowIndex] := I;
    if LowIndex = Used then Inc(Used);
  end;
  SetLength(Result, Used);
  if Used = 0 then Exit;
  I := Tails[Used - 1];
  for J := Used - 1 downto 0 do
  begin
    Result[J].OldIndex := OldFirst + I;
    Result[J].NewIndex := Offsets[I];
    I := Previous[I];
  end;
end;

function TextRectangles(Doc: TPdfDocument; const First, Last: TWord): TJSONArray;
var
  R: TPdfRect;
begin
  Result := TJSONArray.Create;
  try
    for R in Doc.TextRectangles(First.Page, First.FirstChar, Last.LastChar - First.FirstChar + 1) do
      Result.Add(TJSONArray.Create([R.Left, R.Bottom, R.Right, R.Top]));
  except
    Result.Free;
    raise;
  end;
end;

procedure WordPages(const Words: TWords; First, Limit: Integer; out FirstPage, LastPage: Integer);
begin
  FirstPage := 1;
  if Length(Words) > 0 then FirstPage := Words[Min(First, High(Words))].Page;
  LastPage := FirstPage;
  if First < Limit then LastPage := Words[Limit - 1].Page;
end;

function DescribeWords(Doc: TPdfDocument; const Words: TWords; First, Limit: Integer;
  CancelEvent: THandle): TJSONObject;
var
  Text: TStringBuilder;
  Locations, Rects: TJSONArray;
  I, Last, NearIndex, Page, LastPage: Integer;
begin
  Locations := TJSONArray.Create;
  Result := TJSONObject.Create(['locations', Locations]);
  try
    WordPages(Words, First, Limit, Page, LastPage);
    Result.Add('page', Page);
    Result.Add('last_page', LastPage);
    if First = Limit then
    begin
      NearIndex := Min(First, High(Words));
      if NearIndex >= 0 then
        Result.Add('near', TextRectangles(Doc, Words[NearIndex], Words[NearIndex]));
      Result.Add('text', '');
      Result.Add('rects', TJSONArray.Create);
      Exit;
    end;

    Text := TStringBuilder.Create;
    try
      for I := First to Limit - 1 do
      begin
        if I mod 256 = 0 then CheckCancelled(CancelEvent);
        if Text.Length + Length(Words[I].Text) + 1 > ChangeTextLimit then
        begin
          Result.Add('text_truncated', True);
          Break;
        end;
        if I > First then Text.Append(' ');
        Text.Append(Words[I].Text);
      end;
      Result.Add('text', Text.ToString);
    finally
      Text.Free;
    end;
    I := First;
    while I < Limit do
    begin
      CheckCancelled(CancelEvent);
      Last := I;
      Page := Words[I].Page;
      while (Last + 1 < Limit) and (Words[Last + 1].Page = Page) do Inc(Last);
      Rects := TextRectangles(Doc, Words[I], Words[Last]);
      Locations.Add(TJSONObject.Create(['page', Page, 'rects', Rects]));
      if I = First then Result.Add('rects', Rects.Clone);
      I := Last + 1;
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure CompareDocumentWords(OldDoc, NewDoc: TPdfDocument; MaxPages: Integer; SameBytes: Boolean;
  CancelEvent: THandle; Report: TJSONObject; out ChangedPages: TBytes;
  const SelectedNewPages: TBytes);
const
  ChangeNames: array[TChangeKind] of string = ('inserted', 'deleted', 'replaced');
var
  OldWords, NewWords: TWords;
  Changes: TJSONArray;
  Changed: TBytes;
  Counts: array[TChangeKind] of Integer;
  NextOld, NextNew: Integer;
  Kind: TChangeKind;

  function MarkSelectedPages(First, Limit: Integer): Boolean;
  var
    Page, FirstPage, LastPage: Integer;
  begin
    if Length(SelectedNewPages) = 0 then Exit(True);
    WordPages(NewWords, First, Limit, FirstPage, LastPage);
    Result := False;
    for Page := FirstPage to Min(LastPage, Min(Length(Changed), Length(SelectedNewPages))) do
      if SelectedNewPages[Page - 1] <> 0 then
      begin
        Changed[Page - 1] := 1;
        Result := True;
      end;
  end;

  procedure Matching(OldIndex, NewIndex: Integer);
  var
    Hunk: TJSONObject;
    Change: TChangeKind;
    I: Integer;
  begin
    if ((OldIndex > NextOld) or (NewIndex > NextNew)) and MarkSelectedPages(NextNew, NewIndex) then
    begin
      if OldIndex = NextOld then Change := ckInserted
      else if NewIndex = NextNew then Change := ckDeleted
      else Change := ckReplaced;
      Inc(Counts[Change]);
      if Length(SelectedNewPages) = 0 then
      begin
        for I := NextOld to OldIndex - 1 do Changed[OldWords[I].Page - 1] := 1;
        for I := NextNew to NewIndex - 1 do Changed[NewWords[I].Page - 1] := 1;
      end;
      if Changes.Count < ChangeLimit then
      begin
        Hunk := TJSONObject.Create(['kind', ChangeNames[Change]]);
        Changes.Add(Hunk);
        Hunk.Add('old', DescribeWords(OldDoc, OldWords, NextOld, OldIndex, CancelEvent));
        Hunk.Add('new', DescribeWords(NewDoc, NewWords, NextNew, NewIndex, CancelEvent));
      end;
    end;
    NextOld := OldIndex + 1;
    NextNew := NewIndex + 1;
  end;

  procedure MatchShort(OldFirst, OldEnd, NewFirst, NewEnd: Integer);
  var
    Scores: array of Word;
    I, J, Rows, Columns, Cell: Integer;
  begin
    Rows := OldEnd - OldFirst + 1;
    Columns := NewEnd - NewFirst + 1;
    SetLength(Scores, Rows * Columns);
    for I := Rows - 2 downto 0 do
    begin
      if I mod 32 = 0 then CheckCancelled(CancelEvent);
      for J := Columns - 2 downto 0 do
      begin
        Cell := I * Columns + J;
        if OldWords[OldFirst + I].Text = NewWords[NewFirst + J].Text then
          Scores[Cell] := Scores[Cell + Columns + 1] + 1
        else Scores[Cell] := Max(Scores[Cell + Columns], Scores[Cell + 1]);
      end;
    end;
    I := 0;
    J := 0;
    while (I + 1 < Rows) and (J + 1 < Columns) do
      if OldWords[OldFirst + I].Text = NewWords[NewFirst + J].Text then
      begin
        Matching(OldFirst + I, NewFirst + J);
        Inc(I);
        Inc(J);
      end
      else if Scores[(I + 1) * Columns + J] >= Scores[I * Columns + J + 1] then Inc(I)
      else Inc(J);
  end;

  procedure MatchRange(OldFirst, OldEnd, NewFirst, NewEnd, Depth: Integer);
  var
    Anchor: TAnchor;
    Anchors: TAnchors;
    Suffix, I: Integer;
  begin
    CheckCancelled(CancelEvent);
    while (OldFirst < OldEnd) and (NewFirst < NewEnd) and
      (OldWords[OldFirst].Text = NewWords[NewFirst].Text) do
    begin
      Matching(OldFirst, NewFirst);
      Inc(OldFirst);
      Inc(NewFirst);
      if OldFirst mod 256 = 0 then CheckCancelled(CancelEvent);
    end;
    Suffix := 0;
    while (OldFirst < OldEnd) and (NewFirst < NewEnd) and
      (OldWords[OldEnd - 1].Text = NewWords[NewEnd - 1].Text) do
    begin
      Inc(Suffix);
      Dec(OldEnd);
      Dec(NewEnd);
      if Suffix mod 256 = 0 then CheckCancelled(CancelEvent);
    end;
    if (OldFirst < OldEnd) and (NewFirst < NewEnd) then
    begin
      if OldEnd - OldFirst + NewEnd - NewFirst <= DirectWords then
        MatchShort(OldFirst, OldEnd, NewFirst, NewEnd)
      else if Depth <= 8 then
      begin
        Anchors := SharedAnchors(OldWords, NewWords, OldFirst, OldEnd, NewFirst, NewEnd, CancelEvent);
        for Anchor in Anchors do
        begin
          MatchRange(OldFirst, Anchor.OldIndex, NewFirst, Anchor.NewIndex, Depth + 1);
          Matching(Anchor.OldIndex, Anchor.NewIndex);
          OldFirst := Anchor.OldIndex + 1;
          NewFirst := Anchor.NewIndex + 1;
        end;
        if Length(Anchors) > 0 then
          MatchRange(OldFirst, OldEnd, NewFirst, NewEnd, Depth + 1);
      end;
    end;
    for I := 0 to Suffix - 1 do Matching(OldEnd + I, NewEnd + I);
  end;

begin
  OldWords := ReadWords(OldDoc, MaxPages, CancelEvent);
  if SameBytes then NewWords := OldWords
  else NewWords := ReadWords(NewDoc, MaxPages, CancelEvent);
  SetLength(Changed, Min(MaxPages, Max(OldDoc.PageCount, NewDoc.PageCount)));
  FillChar(Counts, SizeOf(Counts), 0);
  Changes := TJSONArray.Create;
  Report.Add('changes', Changes);
  NextOld := 0;
  NextNew := 0;
  MatchRange(0, Length(OldWords), 0, Length(NewWords), 0);
  Matching(Length(OldWords), Length(NewWords));
  Report.Add('old_words', Length(OldWords));
  Report.Add('new_words', Length(NewWords));
  Report.Add('identical', SameBytes or ((Changes.Count = 0) and
    (MaxPages >= Max(OldDoc.PageCount, NewDoc.PageCount))));
  Report.Add('text_changes_truncated', Changes.Count < Counts[ckInserted] + Counts[ckDeleted] + Counts[ckReplaced]);
  for Kind := Low(Kind) to High(Kind) do Report.Add(ChangeNames[Kind], Counts[Kind]);
  ChangedPages := Changed;
end;

end.
