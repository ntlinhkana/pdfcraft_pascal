unit pccomparereport;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Windows, fpjson;

function CompareReportPdf(Report: TJSONObject; const Older, Newer: string; CancelEvent: THandle): TBytes;

implementation

uses Classes, pcbase, pcoutlinefonts, pcpages, pcqpdf, pcqpdfapi;

function OutlineReport(const Text: string; CancelEvent: THandle): TBytes;
const
  PageWidth = 612;
  PageHeight = 792;
  Margin = 36;
  FontSize = 11;
  LineSpacing = 14;
var
  PDF: TQPdf;
  Fonts: TPdfOutlineFonts;
  ProgramText: TStringBuilder;
  FontDictionary, Page: TQObj;
  Lines: TStringArray;
  Line: string;
  Unwritten: UnicodeString;
  Remaining, Wrapped, At: Integer;
  Baseline: Double;

  procedure AddPage;
  begin
    if (CancelEvent <> 0) and (WaitForSingleObject(CancelEvent, 0) = WAIT_OBJECT_0) then
      raise EPdfRenderCancelled.Create('Report creation was cancelled');
    AddBlank(PDF, 0, PageWidth, PageHeight);
    Page := PDF.Page(PDF.PageCount);
    PDF.Put(PDF.Key(Page, '/Resources'), '/Font', FontDictionary);
    PDF.Put(Page, '/Contents', PDF.NewStream(ProgramText.ToString));
    ProgramText.Clear;
    Baseline := PageHeight - Margin - FontSize;
  end;

  procedure AddLine(const Value: UnicodeString);
  var
    Run: TOutlineTextRun;
    Ink: TPdfRect;
    X: Double;
  begin
    if Baseline < Margin then AddPage;
    X := Margin;
    for Run in Fonts.Encode(Value, Ink) do
    begin
      ProgramText.Append('BT ').Append(Run.FontName).Append(' 11 Tf 1 0 0 1 ')
        .Append(PdfNumber(X)).Append(' ').Append(PdfNumber(Baseline)).Append(' Tm <')
        .Append(Run.Codes).Append('> Tj ET'#10);
      X := X + Run.Advance * FontSize / 1000;
    end;
    Baseline := Baseline - LineSpacing;
  end;

begin
  if Length(Text) > 4 * 1024 * 1024 then raise EPdf.Create('The comparison report exceeds 4 MiB');
  PDF := nil;
  Fonts := nil;
  ProgramText := nil;
  try
    PDF := TQPdf.Create;
    Fonts := TPdfOutlineFonts.Create;
    ProgramText := TStringBuilder.Create;
    FontDictionary := PDF.Indirect(PDF.NewDict);
    Baseline := PageHeight - Margin - FontSize;
    Lines := StringReplace(Text, #13, '', [rfReplaceAll]).Split([#10]);
    for Line in Lines do
    begin
      Unwritten := UTF8Decode(StringReplace(Line, #9, '    ', [rfReplaceAll]));
      repeat
        Remaining := Length(Unwritten);
        Wrapped := Fonts.FitText(Unwritten, (PageWidth - 2 * Margin) * 1000 / FontSize);
        if (Remaining > 0) and (Wrapped = 0) then raise EPdf.Create('The report contains invalid text');
        if Wrapped < Remaining then
        begin
          At := Wrapped;
          while (At > 1) and (Unwritten[At] <> ' ') do Dec(At);
          if (At > 1) and (Unwritten[At] = ' ') then Wrapped := At;
        end;
        AddLine(Copy(Unwritten, 1, Wrapped));
        Delete(Unwritten, 1, Wrapped);
        At := 1;
        while (At <= Length(Unwritten)) and (Unwritten[At] = ' ') do Inc(At);
        if At > 1 then Delete(Unwritten, 1, At - 1);
      until Unwritten = '';
    end;
    if ProgramText.Length > 0 then AddPage;
    Fonts.PutFonts(PDF, FontDictionary);
    Result := PDF.Rewrite;
  finally
    ProgramText.Free;
    Fonts.Free;
    PDF.Free;
  end;
end;

function CompareReportPdf(Report: TJSONObject; const Older, Newer: string; CancelEvent: THandle): TBytes;
var
  Body: TStringBuilder;
  Changes, Pages: TJSONArray;
  Change, LeftSide, RightSide, Page: TJSONObject;
  I, Inserted, Removed, Replaced, VisualChanges: Integer;
  Text: string;

  procedure AppendSide(Side: TJSONObject; const LabelText: string);
  var
    Value: string;
  begin
    Value := Side.Get('text', '');
    if Value = '' then Exit;
    Body.Append('    ').Append(LabelText).Append(Value);
    if Side.Get('text_truncated', False) then Body.Append('…');
    Body.AppendLine;
  end;

begin
  if Report = nil then raise EPdf.Create('Run a comparison before creating its report');
  Body := TStringBuilder.Create;
  try
    Body.AppendLine('Compare Report').AppendLine;
    Body.Append('Old file: ').AppendLine(Older);
    Body.Append('New file: ').AppendLine(Newer).AppendLine;
    if not Report.Get('complete', False) then Body.AppendLine('This report covers only the compared pages.');
    if Report.Get('text_changes_truncated', False) then
      Body.AppendLine('The report reached its text change limit.');
    Changes := Report.Arrays['changes'];
    if Changes <> nil then
    begin
      Replaced := Report.Get('replaced', 0);
      Inserted := Report.Get('inserted', 0);
      Removed := Report.Get('deleted', 0);
      Body.AppendLine(Format('%d text changes: %d replaced, %d inserted, %d deleted.',
        [Replaced + Inserted + Removed, Replaced, Inserted, Removed]));
      for I := 0 to Changes.Count - 1 do
      begin
        Change := Changes.Objects[I];
        LeftSide := Change.Objects['old'];
        RightSide := Change.Objects['new'];
        Text := Change.Get('kind', 'Change');
        if Text <> '' then Text[1] := UpCase(Text[1]);
        Body.AppendLine.AppendLine(Format('%d. %s (old page %d, new page %d)', [I + 1, Text,
          LeftSide.Get('page', 1), RightSide.Get('page', 1)]));
        AppendSide(LeftSide, 'Old: ');
        AppendSide(RightSide, 'New: ');
      end;
    end;
    Pages := Report.Arrays['pages'];
    if (Pages <> nil) and Report.Get('visual_compared', False) then
    begin
      Body.AppendLine.AppendLine('Visual differences');
      VisualChanges := 0;
      for I := 0 to Pages.Count - 1 do
      begin
        Page := Pages.Objects[I];
        Text := Page.Get('status', '');
        if (Text <> '') and (Text <> 'unchanged') then
        begin
          Inc(VisualChanges);
          Body.AppendLine(Format('Page %d: %s', [Page.Get('page', I + 1), Text]));
        end;
      end;
      if VisualChanges = 0 then Body.AppendLine('No visual differences found on the compared pages.');
    end;
    if Report.Get('identical', False) then Body.AppendLine.AppendLine('The documents have identical text.');
    Result := OutlineReport(Body.ToString, CancelEvent);
  finally
    Body.Free;
  end;
end;

end.
