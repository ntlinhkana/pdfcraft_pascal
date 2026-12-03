unit pcreviewpanel;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, Graphics, Controls, StdCtrls, LCLType, pcbase, pcedits, pcchrome;

type
  TCommentScan = class(TThread)
  private
    FBytes: TBytes;
    FPassword: UTF8String;
    procedure CheckCancelled;
  protected
    procedure Execute; override;
  public
    Revision: string;
    Rows: TPdfComments;
    Error: string;
    constructor Create(const Bytes: TBytes; const Password, Stamp: string);
  end;

  TReviewList = class(TListBox)
  private
    FComments: TPdfComments;
    FTheme: TChromeTheme;
    FThreadCount, FVisibleCount: Integer;
    FQuery: UnicodeString;
    procedure DrawRow(Control: TWinControl; Index: Integer; Bounds: TRect; State: TOwnerDrawState);
    procedure MeasureRow(Control: TWinControl; Index: Integer; var Measured: Integer);
    procedure UpdateRowHeights;
  protected
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure UseTheme(const Theme: TChromeTheme);
    procedure SetReview(const Comments: TPdfComments);
    procedure Filter(const Query: string);
    procedure ShowMessage(const Message: string);
    function SelectedComment(out Comment: TPdfComment): Boolean;
    function SelectedComments: TPdfComments;
    property ThreadCount: Integer read FThreadCount;
    property VisibleCount: Integer read FVisibleCount;
  end;

implementation

uses Math, Windows;

constructor TCommentScan.Create(const Bytes: TBytes; const Password, Stamp: string);
begin
  inherited Create(True);
  FBytes := Bytes;
  FPassword := Password;
  Revision := Stamp;
  Start;
end;

procedure TCommentScan.CheckCancelled;
begin
  if Terminated then Abort;
end;

procedure TCommentScan.Execute;
begin
  InitWorker;
  try
    Rows := ReadDocumentComments(FBytes, FPassword, @CheckCancelled);
  except
    on E: Exception do if not Terminated then Error := E.Message;
  end;
  FBytes := nil;
  FPassword := '';
end;

function KindLabel(const Kind: string): string;
begin
  case Kind of
    'Text': Result := 'Note';
    'FreeText': Result := 'Text box';
    'StrikeOut': Result := 'Strikethrough';
    'Square': Result := 'Rectangle';
    'Circle': Result := 'Oval';
    'Ink': Result := 'Drawing';
    'FileAttachment': Result := 'Attachment';
    else Result := Kind;
  end;
end;

function DateLabel(const Date: string): string;
var
  S: string;
begin
  S := Date;
  if Copy(S, 1, 2) = 'D:' then Delete(S, 1, 2);
  if Length(S) < 8 then Exit('');
  Result := Copy(S, 1, 4) + '-' + Copy(S, 5, 2) + '-' + Copy(S, 7, 2);
  if Length(S) >= 12 then Result := Result + ' ' + Copy(S, 9, 2) + ':' + Copy(S, 11, 2);
end;

constructor TReviewList.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FTheme := WorkbenchTheme(False);
  BorderStyle := bsNone;
  Style := lbOwnerDrawVariable;
  MultiSelect := True;
  ExtendedSelect := True;
  AccessibleName := 'Document comment threads';
  AccessibleDescription := 'Select a comment to go to its page.';
  OnDrawItem := @DrawRow;
  OnMeasureItem := @MeasureRow;
end;

procedure TReviewList.UseTheme(const Theme: TChromeTheme);
begin
  FTheme := Theme;
  Color := Theme.Surface;
  Font.Color := Theme.Text;
  Invalidate;
end;

procedure TReviewList.ShowMessage(const Message: string);
begin
  FComments := nil;
  FThreadCount := 0;
  FVisibleCount := 0;
  Clear;
  Items.Add(Message);
  UpdateRowHeights;
end;

procedure TReviewList.SetReview(const Comments: TPdfComments);
var
  I, Index, Depth, Page, At, PreviouslySelected: Integer;
  Current, Previous: TPdfComment;
  Description: string;
  KeepSelection: Boolean;
  Matches: array of Boolean;
  ByIdentity: TStringList;

  function Identity(const Comment: TPdfComment; const Id: string): string;
  begin
    Result := IntToStr(Comment.Page) + ':' + Id;
  end;

  function Match(const Value: string): Boolean;
  begin
    Result := Pos(FQuery, UnicodeLowerCase(UTF8Decode(Value))) > 0;
  end;

begin
  KeepSelection := SelectedComment(Previous);
  FComments := Comments;
  FThreadCount := 0;
  FVisibleCount := 0;
  PreviouslySelected := -1;
  Page := 0;
  Matches := nil;
  if FQuery <> '' then
  begin
    SetLength(Matches, Length(Comments));
    ByIdentity := TStringList.Create;
    try
      ByIdentity.CaseSensitive := True;
      ByIdentity.Sorted := True;
      ByIdentity.Duplicates := dupIgnore;
      for I := 0 to High(Comments) do ByIdentity.AddObject(Identity(Comments[I], Comments[I].Id), TObject(PtrInt(I + 1)));
      for I := 0 to High(Comments) do
        if Match(Comments[I].Contents) or Match(Comments[I].Author) or Match(Comments[I].Subject) or
          Match(Comments[I].ReviewState) then
        begin
          Index := I;
          for Depth := 0 to 63 do
          begin
            if Matches[Index] then Break;
            Matches[Index] := True;
            if Comments[Index].Parent = '' then Break;
            Index := ByIdentity.IndexOf(Identity(Comments[Index], Comments[Index].Parent));
            if Index < 0 then Break;
            Index := PtrInt(ByIdentity.Objects[Index]) - 1;
          end;
        end;
    finally
      ByIdentity.Free;
    end;
  end;
  Items.BeginUpdate;
  try
    Clear;
    for I := 0 to High(Comments) do
    begin
      Current := Comments[I];
      if Current.Parent = '' then Inc(FThreadCount);
      if (FQuery <> '') and not Matches[I] then Continue;
      Inc(FVisibleCount);
      if Current.Page <> Page then
      begin
        Page := Current.Page;
        Items.Add('Page ' + IntToStr(Page));
      end;
      Description := KindLabel(Current.Kind);
      if Current.Author <> '' then Description := Current.Author + ', ' + Description;
      if Current.Contents <> '' then Description := Description + ', ' + Current.Contents;
      if (Current.ReviewState <> '') and (Current.ReviewState <> 'None') then Description := Description + ', ' + Current.ReviewState;
      if Current.Marked then Description := Description + ', checked';
      if (Current.Flags and 128) <> 0 then Description := Description + ', locked';
      At := Items.AddObject(Description, TObject(PtrInt(I + 1)));
      if KeepSelection and (Current.Page = Previous.Page) and (Current.Id = Previous.Id) then
        PreviouslySelected := At;
    end;
    if Items.Count = 0 then
      if FQuery = '' then Items.Add('No comments') else Items.Add('No matching comments');
    ItemIndex := PreviouslySelected;
    if PreviouslySelected >= 0 then Selected[PreviouslySelected] := True;
  finally
    Items.EndUpdate;
  end;
  UpdateRowHeights;
end;

procedure TReviewList.Filter(const Query: string);
begin
  FQuery := UnicodeLowerCase(UTF8Decode(Trim(Query)));
  SetReview(FComments);
end;

procedure TReviewList.UpdateRowHeights;
var
  I, Measured: Integer;
begin
  if not HandleAllocated then Exit;
  for I := 0 to Count - 1 do
  begin
    MeasureRow(Self, I, Measured);
    Windows.SendMessage(Handle, $01A0, I, Measured); // LB_SETITEMHEIGHT
  end;
  Invalidate;
end;

procedure TReviewList.Resize;
begin
  inherited Resize;
  UpdateRowHeights;
end;

function TReviewList.SelectedComment(out Comment: TPdfComment): Boolean;
var
  Index: Integer;
begin
  if ItemIndex < 0 then Exit(False);
  Index := PtrInt(Items.Objects[ItemIndex]) - 1;
  Result := (Index >= 0) and (Index < Length(FComments));
  if Result then Comment := FComments[Index];
end;

function TReviewList.SelectedComments: TPdfComments;
var
  I, Index, Used: Integer;
  Comment: TPdfComment;
begin
  Result := nil;
  SetLength(Result, SelCount);
  Used := 0;
  for I := 0 to Items.Count - 1 do
    if Selected[I] then
    begin
      Index := PtrInt(Items.Objects[I]) - 1;
      if (Index < 0) or (Index >= Length(FComments)) then Continue;
      Result[Used] := FComments[Index];
      Inc(Used);
    end;
  SetLength(Result, Used);
  if (Used = 0) and SelectedComment(Comment) then Result := TPdfComments.Create(Comment);
end;

procedure TReviewList.MeasureRow(Control: TWinControl; Index: Integer; var Measured: Integer);
var
  I, CharsPerLine, Lines: Integer;
begin
  Measured := 32;
  if (Index < 0) or (Index >= Count) then Exit;
  I := PtrInt(Items.Objects[Index]) - 1;
  if I < 0 then Exit;
  CharsPerLine := Max(15, (ClientWidth - 85) div 8);
  Lines := EnsureRange((Length(UTF8Decode(FComments[I].Contents)) + CharsPerLine - 1) div CharsPerLine, 1, 5);
  if FComments[I].Parent <> '' then Measured := 43 + 18 * Lines
  else Measured := 57 + 18 * Lines;
  if ((FComments[I].ReviewState <> '') and (FComments[I].ReviewState <> 'None')) or
    FComments[I].Marked or ((FComments[I].Flags and 128) <> 0) then Inc(Measured, 18);
end;

procedure TReviewList.DrawRow(Control: TWinControl; Index: Integer; Bounds: TRect;
  State: LCLType.TOwnerDrawState);
var
  I, TextX, TextY: Integer;
  C: TPdfComment;
  R: TRect;
  Glyph: Word;
  Tone, Shade: TColor;
  Title, Details, Date, Status: string;
begin
  Canvas.Font.Assign(Font);
  Canvas.Brush.Color := FTheme.Surface;
  Canvas.FillRect(Bounds);
  if (Index < 0) or (Index >= Count) then Exit;
  I := PtrInt(Items.Objects[Index]) - 1;
  if I < 0 then
  begin
    Canvas.Font.Height := -14;
    Canvas.Font.Style := [fsBold];
    Inc(Bounds.Left, 12);
    DrawChromeText(Canvas, Bounds, Items[Index], FTheme.Muted);
    Exit;
  end;
  C := FComments[I];
  if LCLType.odSelected in State then
  begin
    R := Bounds;
    InflateRect(R, -4, -2);
    ChromeCard(Canvas, R, FTheme.Selected, FTheme.Selected, 9);
  end;
  TextY := Bounds.Top + 6;
  if C.Parent = '' then
  begin
    TextX := Bounds.Left + 54;
    case C.Kind of
      'Highlight', 'Underline', 'StrikeOut': begin Glyph := IconHighlight; Tone := RGBToColor(153, 104, 10); end;
      'FreeText', 'Ink': begin Glyph := IconPen; Tone := FTheme.Accent; end;
      'FileAttachment': begin Glyph := IconAttachment; Tone := FTheme.Accent; end;
      else begin Glyph := IconComment; Tone := RGBToColor(171, 100, 17); end;
    end;
    if FTheme.Surface = clWhite then Shade := RGBToColor(250, 235, 195)
    else
    begin
      Shade := RGBToColor(97, 75, 30);
      Tone := RGBToColor(253, 216, 128);
    end;
    R := Types.Rect(Bounds.Left + 14, TextY, Bounds.Left + 44, TextY + 30);
    Canvas.Brush.Color := Shade;
    Canvas.Pen.Color := Shade;
    Canvas.Ellipse(R);
    DrawChromeIcon(Canvas, R, Glyph, Tone, 15);
  end
  else
  begin
    TextX := Bounds.Left + 66;
    Canvas.Brush.Color := FTheme.Border;
    Canvas.FillRect(Types.Rect(TextX - 10, TextY, TextX - 8, Bounds.Bottom - 8));
  end;
  Title := C.Author;
  if Title = '' then Title := KindLabel(C.Kind);
  Canvas.Font.Style := [fsBold];
  DrawChromeText(Canvas, Types.Rect(TextX, TextY, Bounds.Right - 13, TextY + 20), Title, FTheme.Text);
  Inc(TextY, 20);
  Canvas.Font.Style := [];
  if C.Parent = '' then
  begin
    Canvas.Font.Height := -12;
    Details := KindLabel(C.Kind);
    Date := DateLabel(C.Modified);
    if Date <> '' then Details := Details + UTF8String(' · ') + Date;
    DrawChromeText(Canvas, Types.Rect(TextX, TextY, Bounds.Right - 13, TextY + 16), Details, FTheme.Muted);
    Inc(TextY, 19);
  end;
  Status := '';
  if (C.ReviewState <> '') and (C.ReviewState <> 'None') then Status := C.ReviewState;
  if C.Marked then
    if Status = '' then Status := 'Checked' else Status := Status + UTF8String(' · Checked');
  if (C.Flags and 128) <> 0 then
    if Status = '' then Status := 'Locked' else Status := Status + UTF8String(' · Locked');
  if Status <> '' then
  begin
    Canvas.Font.Height := -12;
    DrawChromeText(Canvas, Types.Rect(TextX, TextY, Bounds.Right - 13, TextY + 16), Status, FTheme.Accent);
    Inc(TextY, 18);
  end;
  Canvas.Font.Height := -14;
  DrawChromeParagraph(Canvas, Types.Rect(TextX, TextY, Bounds.Right - 14, Bounds.Bottom - 7),
    C.Contents, FTheme.Text);
  Canvas.Brush.Color := FTheme.Border;
  if C.Parent = '' then
    Canvas.FillRect(Types.Rect(Bounds.Left + 14, Bounds.Bottom - 1, Bounds.Right - 14, Bounds.Bottom));
end;

end.
