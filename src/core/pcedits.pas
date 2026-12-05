unit pcedits;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, fpjson, pcbase, pcdocument, pcqpdf, pcqpdfapi, pcsession;

type
  TPdfLayer = record
    Name: string;
    Visible, Locked: Boolean;
  end;
  TPdfLayers = array of TPdfLayer;
  TPdfComment = record
    Id, Parent, Kind, Intent, Color, Contents, Author, Modified, Subject: string;
    State, StateModel, ReviewState, ReviewAuthor: string;
    Index, Page, Flags: Integer;
    Marked: Boolean;
    Box: TPdfRect;
  end;
  TPdfComments = array of TPdfComment;
  TPdfPoint = record
    X, Y: Double;
  end;
  TPdfPoints = array of TPdfPoint;
  TPdfStrokes = array of TPdfPoints;
  TCommentStyle = record
    Color: LongWord;
    Opacity, Stroke: Double;
  end;

const
  InfoKeys: array[0..7] of string = ('Title', 'Author', 'Subject', 'Keywords',
    'Creator', 'Producer', 'CreationDate', 'ModDate');

function RotatePdf(Doc: TPdfDocument; const Pages: TIntArray; Degrees: Integer): TBytes;
function DeletePdf(Doc: TPdfDocument; const Pages: TIntArray): TBytes;
function DisplaysDocumentTitle(Q: TQPdf): Boolean;
function MetadataPdf(Doc: TPdfDocument; Fields: TStrings; DisplayTitle: Boolean = False): TBytes;
function SetPageLabelPdf(Doc: TPdfDocument; Page: Integer; const LabelText: string): TBytes;
function ProtectPdf(Doc: TPdfDocument; const UserPass, OwnerPass: UTF8String;
  Allowed: TPdfCapabilities): TBytes;
function UnprotectPdf(Doc: TPdfDocument): TBytes;
function PdfLayers(Doc: TPdfDocument): TPdfLayers;
function SetLayerPdf(Doc: TPdfDocument; Index: Integer; Visible: Boolean): TBytes;
function AddCommentPdf(Doc: TPdfDocument; Page: Integer; const Kind, Content, Author,
  ReplyTo: string; const Box: TPdfRect; const Quads: TPdfRects; const Ink: TPdfStrokes;
  const Style: TCommentStyle): TBytes;
procedure AppendComment(Q: TQPdf; Page: Integer; const Kind, Content, Author,
  ReplyTo: string; const Box: TPdfRect; const Quads: TPdfRects; const Ink: TPdfStrokes;
  const Style: TCommentStyle; out Annotation, Container: TQObj);
function RemoveCommentPdf(Doc: TPdfDocument; Page: Integer; const Id: string): TBytes;
function EditCommentPdf(Doc: TPdfDocument; Page: Integer; const Id, Content: string): TBytes;
function SetCommentReviewState(Doc: TPdfDocument; Page: Integer; const Id, Author, State: string;
  IsCheckmark: Boolean): TBytes;
function SetCommentLock(Doc: TPdfDocument; Page: Integer; const Id: string; Locked: Boolean): TBytes;
function PdfComments(Doc: TPdfDocument; Page: Integer; IncludeHistory: Boolean = False): TPdfComments;
function ReadDocumentComments(const Bytes: TBytes; const Password: string;
  Cancelled: TThreadMethod = nil; IncludeHistory: Boolean = False): TPdfComments;
function SetFormPdf(Doc: TPdfDocument; const Field, Value: string; ResetAll: Boolean): TBytes;
function SetFormValuesPdf(Doc: TPdfDocument; Values: TJSONObject; ResetAll: Boolean): TBytes;
function ResetFormFieldsPdf(Doc: TPdfDocument; Fields: TJSONArray): TBytes;
function InspectPdf(Doc: TPdfDocument; IncludeFonts: Boolean = False): TJSONObject;
function SaveObjects(Doc: TPdfDocument; Q: TQPdf; const Changed: TQObjects): TBytes;
function WinAnsiHex(const S: string): RawByteString;

implementation

uses Windows, Math, DateUtils, pcpages, pcpagelabels, pcformappearance, pcformcalc;

function SaveObjects(Doc: TPdfDocument; Q: TQPdf; const Changed: TQObjects): TBytes;
begin
  if (Length(Changed) <= 1024) and Q.TryAppend(Changed, Result) then
  begin
    try
      VerifyPdf(Result, Doc.Password);
      Exit;
    except
      on E: EPdf do Result := nil;
    end;
  end;
  Result := Q.Rewrite;
end;

function RotatePdf(Doc: TPdfDocument; const Pages: TIntArray; Degrees: Integer): TBytes;
var
  Q: TQPdf;
  Changed: TQObjects;
  Page: TQObj;
  I, Angle: Integer;
  Seen: array of Boolean;
begin
  Doc.Require(pcAssemble);
  if Degrees mod 90 <> 0 then raise EPdf.Create('Rotation must be a multiple of 90 degrees');
  Angle := (Degrees mod 360 + 360) mod 360;
  if Angle = 0 then Exit(Doc.Bytes);
  if Length(Pages) = 0 then raise EPdf.Create('Select at least one page');
  SetLength(Seen, Doc.PageCount + 1);
  SetLength(Changed, Length(Pages));
  Q := Doc.OpenObjects;
  try
    for I := 0 to High(Pages) do
    begin
      Page := Q.Page(Pages[I]);
      if Seen[Pages[I]] then raise EPdf.Create('A page can only be rotated once in an edit');
      Seen[Pages[I]] := True;
      Q.Put(Page, '/Rotate', Q.NewInt((Q.IntegerValue(Q.InheritedKey(Page, '/Rotate')) mod 360 +
        Angle + 360) mod 360));
      Changed[I] := Page;
    end;
    Result := SaveObjects(Doc, Q, Changed);
  finally
    Q.Free;
  end;
end;

function DeletePdf(Doc: TPdfDocument; const Pages: TIntArray): TBytes;
var
  Deleted: array of Boolean;
  Keep: TIntArray;
  I, N: Integer;
begin
  SetLength(Deleted, Doc.PageCount + 1);
  for I in Pages do
  begin
    if (I < 1) or (I > Doc.PageCount) then raise EPdf.Create('Page number is out of range');
    Deleted[I] := True;
  end;
  SetLength(Keep, Doc.PageCount);
  N := 0;
  for I := 1 to Doc.PageCount do
    if not Deleted[I] then
    begin
      Keep[N] := I;
      Inc(N);
    end;
  if N = 0 then raise EPdf.Create('A document must contain at least one page');
  SetLength(Keep, N);
  Result := ReorderPdf(Doc, Keep);
end;

function DisplaysDocumentTitle(Q: TQPdf): Boolean;
var
  Flag: TQObj;
begin
  Flag := Q.Key(Q.Key(Q.Root, '/ViewerPreferences'), '/DisplayDocTitle');
  Result := (Flag <> 0) and (qpdf_oh_is_bool(Q.Handle, Flag) <> 0) and
    (qpdf_oh_get_bool_value(Q.Handle, Flag) <> 0);
end;

function MetadataPdf(Doc: TPdfDocument; Fields: TStrings; DisplayTitle: Boolean): TBytes;
var
  Q: TQPdf;
  Info, Trailer, Prefs: TQObj;
  Key, Value: string;
  Changed: Boolean;
  I, N: Integer;
begin
  Doc.Require(pcModify);
  Q := Doc.OpenObjects;
  try
    Trailer := Q.Trailer;
    Info := Q.Key(Trailer, '/Info');
    if not Q.IsDict(Info) then
    begin
      Info := Q.Indirect(Q.NewDict);
      Q.Put(Trailer, '/Info', Info);
    end;
    Changed := False;
    for I := 0 to Fields.Count - 1 do
    begin
      Key := Fields.Names[I];
      Value := Fields.ValueFromIndex[I];
      N := Low(InfoKeys);
      while (N <= High(InfoKeys)) and (InfoKeys[N] <> Key) do Inc(N);
      if N > High(InfoKeys) then raise EPdf.Create('Unknown metadata property ' + Key);
      if Length(Value) > 1024 * 1024 then raise EPdf.Create('Metadata value exceeds the size limit');
      if Value = Q.TextValue(Q.Key(Info, '/' + Key)) then Continue;
      Changed := True;
      if Value = '' then Q.Remove(Info, '/' + Key)
      else Q.Put(Info, '/' + Key, Q.NewText(Value));
    end;
    if DisplayTitle and not DisplaysDocumentTitle(Q) then
    begin
      Prefs := Q.Key(Q.Root, '/ViewerPreferences');
      if not Q.IsDict(Prefs) then
      begin
        Prefs := Q.NewDict;
        Q.Put(Q.Root, '/ViewerPreferences', Prefs);
      end;
      Q.Put(Prefs, '/DisplayDocTitle', qpdf_oh_new_bool(Q.Handle, 1));
      Changed := True;
    end;
    if not Changed then Exit(Doc.Bytes);
    if DisplayTitle then Result := Q.Edited
    else Result := SaveObjects(Doc, Q, TQObjects.Create(Info));
  finally
    Q.Free;
  end;
end;

function SetPageLabelPdf(Doc: TPdfDocument; Page: Integer; const LabelText: string): TBytes;
begin
  Doc.Require(pcAssemble);
  if (Page < 1) or (Page > Doc.PageCount) then raise EPdf.Create('Page number is out of range');
  if (LabelText = '') or (Length(LabelText) > 1024) then raise EPdf.Create('A page label is required');
  if LabelText = Doc.PageLabel(Page) then Exit(Doc.Bytes);
  Result := NumberPagesPdf(Doc, Page, Page, 'none', LabelText, 1);
end;

function ProtectPdf(Doc: TPdfDocument; const UserPass, OwnerPass: UTF8String;
  Allowed: TPdfCapabilities): TBytes;
var
  Q: TQPdf;
  U, O: UTF8String;
  Print: Integer;
begin
  Doc.Require(pcModify);
  if Doc.Access.Encrypted and not Doc.Access.Owner then
    raise EPdfPermission.Create('Open with the owner password to change protection');
  U := SecretPrep(UserPass);
  O := SecretPrep(OwnerPass);
  if (O = '') or (O = U) or (Length(U) > 127) or (Length(O) > 127) then
    raise EPdf.Create('Use distinct user and owner passwords of at most 127 UTF-8 bytes');
  Print := 2;
  if pcPrint in Allowed then Print := 1;
  if pcPrintHigh in Allowed then Print := 0;
  Q := Doc.OpenObjects;
  try
    Q.BeginWrite;
    qpdf_set_r6_encryption_parameters2(Q.Handle, PAnsiChar(U), PAnsiChar(O), 1,
      Ord(pcCopy in Allowed), Ord(pcAssemble in Allowed), Ord(pcComment in Allowed),
      Ord(pcForm in Allowed), Ord(pcModify in Allowed), Print, 1);
    Q.Check('Set AES-256 protection');
    Result := Q.EndWrite;
  finally
    Q.Free;
  end;
end;

function UnprotectPdf(Doc: TPdfDocument): TBytes;
var
  Q: TQPdf;
begin
  if not Doc.Access.Encrypted then Exit(Doc.Bytes);
  if not Doc.Access.Owner then raise EPdfPermission.Create('Open with the owner password to remove protection');
  Q := Doc.OpenObjects;
  try
    Q.BeginWrite;
    qpdf_set_preserve_encryption(Q.Handle, 0);
    Result := Q.EndWrite;
  finally
    Q.Free;
  end;
end;

function RefIndex(Q: TQPdf; Arr, Obj: TQObj): Integer;
var
  I: Integer;
begin
  for I := 0 to Q.Count(Arr) - 1 do
    if Q.SameObject(Q.Item(Arr, I), Obj) then Exit(I);
  Result := -1;
end;

function LayerVisible(Q: TQPdf; Config, Layer: TQObj): Boolean;
begin
  Result := (RefIndex(Q, Q.Key(Config, '/OFF'), Layer) < 0) and
    ((Q.NameValue(Q.Key(Config, '/BaseState')) <> '/OFF') or
    (RefIndex(Q, Q.Key(Config, '/ON'), Layer) >= 0));
end;

function PdfLayers(Doc: TPdfDocument): TPdfLayers;
var
  Q: TQPdf;
  Props, Config, Groups, Layer: TQObj;
  I, N: Integer;
begin
  Result := nil;
  Q := Doc.OpenObjects;
  try
    Props := Q.Key(Q.Root, '/OCProperties');
    Groups := Q.Key(Props, '/OCGs');
    Config := Q.Key(Props, '/D');
    N := Q.Count(Groups);
    if N > 10000 then raise EPdf.Create('Layer count exceeds the limit');
    SetLength(Result, N);
    for I := 0 to N - 1 do
    begin
      Layer := Q.Item(Groups, I);
      Result[I].Name := Q.TextValue(Q.Key(Layer, '/Name'));
      Result[I].Visible := LayerVisible(Q, Config, Layer);
      Result[I].Locked := RefIndex(Q, Q.Key(Config, '/Locked'), Layer) >= 0;
    end;
  finally
    Q.Free;
  end;
end;

function SetLayerPdf(Doc: TPdfDocument; Index: Integer; Visible: Boolean): TBytes;
var
  Q: TQPdf;
  Root, Props, Config, Groups, Layer, OnList, OffList, Members, Other: TQObj;
  I, J, P: Integer;

  procedure SetVisibility(Item: TQObj; Show: Boolean);
  var
    P: Integer;
  begin
    P := RefIndex(Q, OnList, Item);
    if P >= 0 then Q.Erase(OnList, P);
    P := RefIndex(Q, OffList, Item);
    if P >= 0 then Q.Erase(OffList, P);
    if Show then Q.Add(OnList, Item) else Q.Add(OffList, Item);
  end;

begin
  Doc.Require(pcModify);
  Q := Doc.OpenObjects;
  try
    Root := Q.Root;
    Props := Q.Key(Root, '/OCProperties');
    Groups := Q.Key(Props, '/OCGs');
    if (Index < 1) or (Index > Q.Count(Groups)) then raise EPdf.Create('Layer number is out of range');
    Layer := Q.Item(Groups, Index - 1);
    Config := Q.Key(Props, '/D');
    if RefIndex(Q, Q.Key(Config, '/Locked'), Layer) >= 0 then
      raise EPdfPermission.Create('This layer is locked');
    if LayerVisible(Q, Config, Layer) = Visible then Exit(Doc.Bytes);
    if not Q.IsDict(Config) then
    begin
      Config := Q.NewDict;
      Q.Put(Props, '/D', Config);
    end;
    OnList := Q.Key(Config, '/ON');
    if not Q.IsArray(OnList) then
    begin
      OnList := Q.NewArray;
      Q.Put(Config, '/ON', OnList);
    end;
    OffList := Q.Key(Config, '/OFF');
    if not Q.IsArray(OffList) then
    begin
      OffList := Q.NewArray;
      Q.Put(Config, '/OFF', OffList);
    end;
    if Visible then
    begin
      Members := Q.Key(Config, '/RBGroups');
      for I := 0 to Q.Count(Members) - 1 do
      begin
        Other := Q.Item(Members, I);
        P := RefIndex(Q, Other, Layer);
        if P >= 0 then
          for J := 0 to Q.Count(Other) - 1 do
            if J <> P then
            begin
              if RefIndex(Q, Q.Key(Config, '/Locked'), Q.Item(Other, J)) >= 0 then
                raise EPdfPermission.Create('A mutually exclusive layer is locked');
              SetVisibility(Q.Item(Other, J), False);
            end;
      end;
    end;
    SetVisibility(Layer, Visible);
    Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function CommentId(Q: TQPdf; Obj: TQObj; Index: Integer): string;
begin
  Result := Q.TextValue(Q.Key(Obj, '/NM'));
  if Result = '' then
  begin
    if Q.ObjId(Obj) > 0 then Result := 'object-' + IntToStr(Q.ObjId(Obj))
    else Result := 'item-' + IntToStr(Index);
  end;
end;

function IsComment(const Kind: string): Boolean;
begin
  Result := (Kind = '/Text') or (Kind = '/FreeText') or (Kind = '/Highlight') or
    (Kind = '/Underline') or (Kind = '/StrikeOut') or (Kind = '/Squiggly') or
    (Kind = '/Square') or (Kind = '/Circle') or (Kind = '/Line') or (Kind = '/Ink') or
    (Kind = '/Stamp') or (Kind = '/Polygon') or (Kind = '/PolyLine') or
    (Kind = '/Caret') or (Kind = '/FileAttachment');
end;

function GetBox(Q: TQPdf; Obj: TQObj): TPdfRect;
begin
  Result.Left := Q.NumberValue(Q.Item(Obj, 0));
  Result.Bottom := Q.NumberValue(Q.Item(Obj, 1));
  Result.Right := Q.NumberValue(Q.Item(Obj, 2));
  Result.Top := Q.NumberValue(Q.Item(Obj, 3));
end;

function GetReviewState(Q: TQPdf; Annot: TQObj; out Model, State: string): Boolean;
begin
  Model := Q.TextValue(Q.Key(Annot, '/StateModel'));
  State := Q.TextValue(Q.Key(Annot, '/State'));
  if State = '' then
    case Model of
      'Marked': State := 'Unmarked';
      'Review': State := 'None';
    end;
  Result := (State <> '') and Q.IsDict(Q.Key(Annot, '/IRT'));
end;

function ReviewedComment(Q: TQPdf; Annot: TQObj): TQObj;
var
  Level: Integer;
  Model, State: string;
begin
  Result := Q.Key(Annot, '/IRT');
  for Level := 1 to 64 do
  begin
    if not Q.IsDict(Result) then Break;
    if not GetReviewState(Q, Result, Model, State) then Exit;
    Result := Q.Key(Result, '/IRT');
  end;
  Result := 0;
end;

function ReadPageComments(Q: TQPdf; Page: Integer; IncludeHistory: Boolean): TPdfComments;
var
  Arr, Ann, Parent: TQObj;
  I, J, N, MarkIndex, ReviewIndex: Integer;
  Kind, Model, State, Key: string;
  Visible: TStringList;
  History: TQObjects;
  IsState: Boolean;
  Color: TQObj;
begin
  Result := nil;
  Arr := Q.Key(Q.Page(Page), '/Annots');
  N := Q.Count(Arr);
  if N > 10000 then raise EPdf.Create('Annotation count exceeds the limit');
  SetLength(Result, N);
  History := nil;
  SetLength(History, N);
  N := 0;
  MarkIndex := 0;
  Visible := TStringList.Create;
  try
    Visible.Sorted := True;
    Visible.CaseSensitive := True;
    Visible.Duplicates := dupIgnore;
    for I := 0 to High(Result) do
    begin
      Ann := Q.Item(Arr, I);
      Kind := Q.NameValue(Q.Key(Ann, '/Subtype'));
      if not IsComment(Kind) then Continue;
      IsState := GetReviewState(Q, Ann, Model, State);
      if IsState then
      begin
        History[MarkIndex] := Ann;
        Inc(MarkIndex);
        if not IncludeHistory then Continue;
      end;
      Result[N].Id := CommentId(Q, Ann, I + 1);
      Parent := Q.Key(Ann, '/IRT');
      if Q.IsDict(Parent) then Result[N].Parent := CommentId(Q, Parent, 0);
      Result[N].Kind := Copy(Kind, 2, MaxInt);
      Result[N].Intent := Copy(Q.NameValue(Q.Key(Ann, '/IT')), 2, MaxInt);
      Color := Q.Key(Ann, '/C');
      if Q.Count(Color) = 3 then
        Result[N].Color := '#' + IntToHex(Round(EnsureRange(Q.NumberValue(Q.Item(Color, 0)), 0, 1) * 255), 2) +
          IntToHex(Round(EnsureRange(Q.NumberValue(Q.Item(Color, 1)), 0, 1) * 255), 2) +
          IntToHex(Round(EnsureRange(Q.NumberValue(Q.Item(Color, 2)), 0, 1) * 255), 2);
      Result[N].Contents := Q.TextValue(Q.Key(Ann, '/Contents'));
      Result[N].Author := Q.TextValue(Q.Key(Ann, '/T'));
      Result[N].Modified := Q.TextValue(Q.Key(Ann, '/M'));
      Result[N].Subject := Q.TextValue(Q.Key(Ann, '/Subj'));
      Result[N].Flags := Q.IntegerValue(Q.Key(Ann, '/F')) and $3FF;
      Result[N].Box := GetBox(Q, Q.Key(Ann, '/Rect'));
      Result[N].Index := I + 1;
      Result[N].Page := Page;
      if IsState then
      begin
        Result[N].State := State;
        Result[N].StateModel := Model;
      end
      else if Q.ObjId(Ann) > 0 then
      begin
        Key := IntToStr(Q.ObjId(Ann)) + ':' + IntToStr(Q.ObjGen(Ann));
        Visible.AddObject(Key, TObject(PtrInt(N + 1)));
      end;
      Inc(N);
    end;
    for I := 0 to MarkIndex - 1 do
    begin
      Ann := History[I];
      Parent := ReviewedComment(Q, Ann);
      if not Q.IsDict(Parent) then Continue;
      Key := IntToStr(Q.ObjId(Parent)) + ':' + IntToStr(Q.ObjGen(Parent));
      J := Visible.IndexOf(Key);
      if J < 0 then Continue;
      ReviewIndex := PtrInt(Visible.Objects[J]) - 1;
      if GetReviewState(Q, Ann, Model, State) then
        if Model = 'Marked' then Result[ReviewIndex].Marked := State = 'Marked'
        else if Model = 'Review' then
        begin
          Result[ReviewIndex].ReviewState := State;
          Result[ReviewIndex].ReviewAuthor := Q.TextValue(Q.Key(Ann, '/T'));
        end;
    end;
  finally
    Visible.Free;
  end;
  SetLength(Result, N);
end;

function PdfComments(Doc: TPdfDocument; Page: Integer; IncludeHistory: Boolean): TPdfComments;
var
  Q: TQPdf;
begin
  Q := Doc.OpenObjects;
  try
    Result := ReadPageComments(Q, Page, IncludeHistory);
  finally
    Q.Free;
  end;
end;

function ReadDocumentComments(const Bytes: TBytes; const Password: string;
  Cancelled: TThreadMethod; IncludeHistory: Boolean): TPdfComments;
var
  Q: TQPdf;
  Page, N: Integer;
  Items: TPdfComments;
  Item: TPdfComment;
begin
  Result := nil;
  Q := TQPdf.Create(Bytes, Password);
  try
    N := 0;
    for Page := 1 to Q.PageCount do
    begin
      if Assigned(Cancelled) then Cancelled();
      Items := ReadPageComments(Q, Page, IncludeHistory);
      if N + Length(Items) > 30000 then raise EPdf.Create('The document has too many comments to list');
      if N + Length(Items) > Length(Result) then
        SetLength(Result, Max(N + Length(Items), Max(64, Length(Result) * 2)));
      for Item in Items do
      begin
        Result[N] := Item;
        Inc(N);
      end;
      qpdf_oh_release_all(Q.Handle);
    end;
    SetLength(Result, N);
  finally
    Q.Free;
  end;
end;

function NumericArray(Q: TQPdf; const V: array of Double): TQObj;
var
  X: Double;
begin
  Result := Q.NewArray;
  for X in V do Q.Add(Result, Q.NewNumber(X));
end;

function FindComment(Q: TQPdf; Arr: TQObj; const Id: string): TQObj;
var
  I: Integer;
  Model, State: string;
begin
  for I := 0 to Q.Count(Arr) - 1 do
  begin
    Result := Q.Item(Arr, I);
    if (CommentId(Q, Result, I + 1) = Id) and
      IsComment(Q.NameValue(Q.Key(Result, '/Subtype'))) and
      not GetReviewState(Q, Result, Model, State) then Exit;
  end;
  raise EPdf.Create('Comment was not found on the page');
end;

function ReviewDate: string;
begin
  Result := 'D:' + FormatDateTime('yyyymmddhhnnss', LocalTimeToUniversal(Now)) + 'Z';
end;

function SetCommentReviewState(Doc: TPdfDocument; Page: Integer; const Id, Author, State: string;
  IsCheckmark: Boolean): TBytes;
var
  Q: TQPdf;
  P, Arr, Target, Parent, Candidate, Annotation: TQObj;
  I: Integer;
  Model, Value, Name, FoundModel, FoundState, Date: string;
begin
  Doc.Require(pcComment);
  Name := Trim(Author);
  if Length(Name) > 1024 then raise EPdf.Create('Review author exceeds the name limit');
  if IsCheckmark then
  begin
    Model := 'Marked';
    case LowerCase(State) of
      'marked': Value := 'Marked';
      'unmarked': Value := 'Unmarked';
      else raise EPdf.Create('Choose marked or unmarked');
    end;
  end
  else
  begin
    Model := 'Review';
    case LowerCase(State) of
      'accepted': Value := 'Accepted';
      'rejected': Value := 'Rejected';
      'cancelled': Value := 'Cancelled';
      'completed': Value := 'Completed';
      'none': Value := 'None';
      else raise EPdf.Create('Choose none, accepted, rejected, cancelled, or completed');
    end;
  end;
  Q := Doc.OpenObjects;
  try
    P := Q.Page(Page);
    Arr := Q.Key(P, '/Annots');
    if Q.Count(Arr) >= 10000 then raise EPdf.Create('The page has too many annotations');
    Target := FindComment(Q, Arr, Id);
    if Q.ObjId(Target) <= 0 then raise EPdf.Create('This comment lacks the indirect reference needed for a review reply');
    Parent := Target;
    for I := Q.Count(Arr) - 1 downto 0 do
    begin
      Candidate := Q.Item(Arr, I);
      if (Trim(Q.TextValue(Q.Key(Candidate, '/T'))) = Name) and
        GetReviewState(Q, Candidate, FoundModel, FoundState) and (FoundModel = Model) and
        Q.SameObject(ReviewedComment(Q, Candidate), Target) then
      begin
        if FoundState = Value then Exit(Doc.Bytes);
        Parent := Candidate;
        Break;
      end;
    end;
    Annotation := Q.Indirect(Q.NewDict);
    Q.Put(Annotation, '/Type', Q.NewName('/Annot'));
    Q.Put(Annotation, '/Subtype', Q.NewName('/Text'));
    Q.Put(Annotation, '/Rect', Q.Key(Target, '/Rect'));
    Q.Put(Annotation, '/F', Q.NewInt(2));
    Q.Put(Annotation, '/NM', Q.NewText(NewId));
    Q.Put(Annotation, '/IRT', Parent);
    Q.Put(Annotation, '/RT', Q.NewName('/R'));
    Q.Put(Annotation, '/P', P);
    Q.Put(Annotation, '/StateModel', Q.NewText(Model));
    Q.Put(Annotation, '/State', Q.NewText(Value));
    Q.Put(Annotation, '/T', Q.NewText(Name));
    Date := ReviewDate;
    Q.Put(Annotation, '/M', Q.NewText(Date));
    Q.Put(Annotation, '/CreationDate', Q.NewText(Date));
    Q.Add(Arr, Annotation);
    if Q.ObjId(Arr) > 0 then Result := SaveObjects(Doc, Q, TQObjects.Create(Arr, Annotation))
    else Result := SaveObjects(Doc, Q, TQObjects.Create(P, Annotation));
  finally
    Q.Free;
  end;
end;

function SetCommentLock(Doc: TPdfDocument; Page: Integer; const Id: string; Locked: Boolean): TBytes;
var
  Q: TQPdf;
  P, Annotation: TQObj;
  Flags, NewFlags: Int64;
begin
  Doc.Require(pcComment);
  Q := Doc.OpenObjects;
  try
    P := Q.Page(Page);
    Annotation := FindComment(Q, Q.Key(P, '/Annots'), Id);
    Flags := Q.IntegerValue(Q.Key(Annotation, '/F'));
    if Locked then NewFlags := Flags or 128 else NewFlags := Flags and not Int64(128);
    if NewFlags = Flags then Exit(Doc.Bytes);
    Q.Put(Annotation, '/F', Q.NewInt(NewFlags));
    if Q.ObjId(Annotation) > 0 then Result := SaveObjects(Doc, Q, TQObjects.Create(Annotation))
    else Result := SaveObjects(Doc, Q, TQObjects.Create(P));
  finally
    Q.Free;
  end;
end;

function WinAnsiHex(const S: string): RawByteString;
var
  W: UnicodeString;
  A: RawByteString;
  I, N: Integer;
  Lost: BOOL;
begin
  Result := '';
  W := UTF8Decode(S);
  if W = '' then Exit;
  SetLength(A, Length(W));
  Lost := False;
  N := WideCharToMultiByte(1252, $400, PWideChar(W), Length(W), PAnsiChar(A),
    Length(A), nil, @Lost);
  if (N <= 0) or Lost then raise EPdf.Create('This annotation font cannot display those characters');
  SetLength(Result, N * 2);
  for I := 1 to N do
  begin
    Result[I * 2 - 1] := '0123456789ABCDEF'[1 + (Ord(A[I]) shr 4)];
    Result[I * 2] := '0123456789ABCDEF'[1 + (Ord(A[I]) and 15)];
  end;
end;

// Catmull-Rom to cubic Bezier. Repeating end points gives a smooth tip
// without extending the first or last segment by an extra sample.
procedure InkControls(const Path: TPdfPoints; I: Integer; out First, Second: TPdfPoint);
var
  Previous, Start, Finish, Following: TPdfPoint;
begin
  Previous := Path[Max(I - 1, 0)];
  Start := Path[I];
  Finish := Path[I + 1];
  Following := Path[Min(I + 2, High(Path))];
  First.X := Start.X + (Finish.X - Previous.X) / 6;
  First.Y := Start.Y + (Finish.Y - Previous.Y) / 6;
  Second.X := Finish.X - (Following.X - Start.X) / 6;
  Second.Y := Finish.Y - (Following.Y - Start.Y) / 6;
end;

function InkBounds(const Ink: TPdfStrokes; Smooth: Boolean; Width: Double): TPdfRect;
var
  Path: TPdfPoints;
  Pt, A, B: TPdfPoint;
  I, Count: Integer;
  Pad: Double;

  procedure IncludePoint(const P: TPdfPoint);
  begin
    Result.Left := Min(Result.Left, P.X);
    Result.Right := Max(Result.Right, P.X);
    Result.Bottom := Min(Result.Bottom, P.Y);
    Result.Top := Max(Result.Top, P.Y);
  end;

begin
  Result.Left := Infinity;
  Result.Right := -Infinity;
  Result.Bottom := Infinity;
  Result.Top := -Infinity;
  Count := 0;
  for Path in Ink do
  begin
    Inc(Count, Length(Path));
    if Count > 50000 then raise EPdf.Create('Ink stroke has too many points');
    for Pt in Path do IncludePoint(Pt);
    if Smooth and (Length(Path) > 2) then
      for I := 0 to High(Path) - 1 do
      begin
        InkControls(Path, I, A, B);
        IncludePoint(A);
        IncludePoint(B);
      end;
  end;
  if Count = 0 then raise EPdf.Create('Ink requires at least one point');
  if Smooth then Pad := Width / 2 + 1 else Pad := Width;
  Result.Left := Result.Left - Pad;
  Result.Right := Result.Right + Pad;
  Result.Bottom := Result.Bottom - Pad;
  Result.Top := Result.Top + Pad;
end;

procedure SetAppearance(Q: TQPdf; Annot: TQObj; const Kind, Content: string; const Box: TPdfRect;
  const Quads: TPdfRects; const Ink: TPdfStrokes; const Style: TCommentStyle);
var
  W, H, R, G, B, Stroke, SX, SY, K, Y: Double;
  ContentStream, Color: RawByteString;
  Ap, Form, Dict, Res, Gs, State, FontMap, Font: TQObj;
  Item: TPdfRect;
  Lines: TStringArray;
  I: Integer;
  Path: TPdfPoints;
  First, Second: TPdfPoint;
  Marker: Boolean;

  function XY(X, YY: Double): string;
  begin
    Result := PdfNumber(X) + ' ' + PdfNumber(YY);
  end;

begin
  W := Box.Right - Box.Left;
  H := Box.Top - Box.Bottom;
  R := ((Style.Color shr 16) and 255) / 255;
  G := ((Style.Color shr 8) and 255) / 255;
  B := (Style.Color and 255) / 255;
  Stroke := Max(0.25, Min(Style.Stroke, Min(W, H) / 2));
  Marker := (Kind = '/Ink') and (Q.NameValue(Q.Key(Annot, '/IT')) = '/FreehandHighlight');
  if Marker then Stroke := Style.Stroke;
  Color := XY(R, G) + ' ' + PdfNumber(B);
  ContentStream := 'q /PCgs gs ' + Color + ' RG ' + Color + ' rg ' +
    PdfNumber(Stroke) + ' w 1 J 1 j ';
  Res := Q.NewDict;
  State := Q.NewDict;
  Gs := Q.NewDict;
  Q.Put(Gs, '/CA', Q.NewNumber(Style.Opacity));
  Q.Put(Gs, '/ca', Q.NewNumber(Style.Opacity));
  if (Kind = '/Highlight') or Marker then Q.Put(Gs, '/BM', Q.NewName('/Multiply'));
  Q.Put(State, '/PCgs', Gs);
  Q.Put(Res, '/ExtGState', State);
  if Kind = '/Square' then
    ContentStream := ContentStream + XY(Stroke / 2, Stroke / 2) + ' ' +
      XY(W - Stroke, H - Stroke) + ' re S '
  else if Kind = '/Circle' then
  begin
    SX := (W - Stroke) / 2;
    SY := (H - Stroke) / 2;
    K := 0.5522847498;
    ContentStream := ContentStream + XY(W / 2 + SX, H / 2) + ' m ' +
      XY(W / 2 + SX, H / 2 + SY * K) + ' ' + XY(W / 2 + SX * K, H / 2 + SY) + ' ' +
      XY(W / 2, H / 2 + SY) + ' c ' +
      XY(W / 2 - SX * K, H / 2 + SY) + ' ' + XY(W / 2 - SX, H / 2 + SY * K) + ' ' +
      XY(W / 2 - SX, H / 2) + ' c ' +
      XY(W / 2 - SX, H / 2 - SY * K) + ' ' + XY(W / 2 - SX * K, H / 2 - SY) + ' ' +
      XY(W / 2, H / 2 - SY) + ' c ' +
      XY(W / 2 + SX * K, H / 2 - SY) + ' ' + XY(W / 2 + SX, H / 2 - SY * K) + ' ' +
      XY(W / 2 + SX, H / 2) + ' c S ';
  end
  else if Kind = '/Line' then
    ContentStream := ContentStream + XY(Stroke / 2, Stroke / 2) + ' m ' +
      XY(W - Stroke / 2, H - Stroke / 2) + ' l S '
  else if Kind = '/Ink' then
  begin
    for Path in Ink do
    begin
      if Length(Path) = 0 then Continue;
      ContentStream := ContentStream + XY(Path[0].X - Box.Left, Path[0].Y - Box.Bottom) + ' m ';
      if Length(Path) = 1 then
        ContentStream := ContentStream + XY(Path[0].X + 0.01 - Box.Left, Path[0].Y - Box.Bottom) + ' l ';
      for I := 1 to High(Path) do
      begin
        if Marker and (Length(Path) > 2) then
        begin
          InkControls(Path, I - 1, First, Second);
          ContentStream := ContentStream + XY(First.X - Box.Left, First.Y - Box.Bottom) + ' ' +
            XY(Second.X - Box.Left, Second.Y - Box.Bottom) + ' ' +
            XY(Path[I].X - Box.Left, Path[I].Y - Box.Bottom) + ' c ';
        end
        else ContentStream := ContentStream + XY(Path[I].X - Box.Left, Path[I].Y - Box.Bottom) + ' l ';
      end;
      ContentStream := ContentStream + 'S ';
    end;
  end
  else if Kind = '/FreeText' then
  begin
    Font := Q.NewDict;
    Q.Put(Font, '/Type', Q.NewName('/Font'));
    Q.Put(Font, '/Subtype', Q.NewName('/Type1'));
    Q.Put(Font, '/BaseFont', Q.NewName('/Helvetica'));
    Q.Put(Font, '/Encoding', Q.NewName('/WinAnsiEncoding'));
    FontMap := Q.NewDict;
    Q.Put(FontMap, '/Helv', Font);
    Q.Put(Res, '/Font', FontMap);
    Lines := StringReplace(Content, #13, '', [rfReplaceAll]).Split([#10]);
    Y := H - 14;
    ContentStream := ContentStream + 'BT /Helv 11 Tf 14 TL 4 ' + PdfNumber(Y) + ' Td ';
    for I := 0 to High(Lines) do
    begin
      if Length(UTF8Decode(Lines[I])) * 11 > W - 8 then
        raise EPdf.Create('Make the annotation wider or add line breaks to fit the text');
      if Y < 0 then raise EPdf.Create('Make the annotation taller to fit its text');
      ContentStream := ContentStream + '<' + WinAnsiHex(Lines[I]) + '> Tj T* ';
      Y := Y - 14;
    end;
    ContentStream := ContentStream + 'ET ';
  end
  else
    for Item in Quads do
    begin
      SX := Item.Left - Box.Left;
      SY := Item.Bottom - Box.Bottom;
      if Kind = '/Highlight' then
        ContentStream := ContentStream + XY(SX, SY) + ' ' +
          XY(Item.Right - Item.Left, Item.Top - Item.Bottom) + ' re f '
      else
      begin
        Y := SY + Stroke / 2;
        if Kind = '/StrikeOut' then Y := SY + (Item.Top - Item.Bottom) / 2;
        ContentStream := ContentStream + XY(SX, Y) + ' m ' + XY(Item.Right - Box.Left, Y) + ' l S ';
      end;
    end;
  Form := Q.NewStream(ContentStream + 'Q');
  Dict := qpdf_oh_get_dict(Q.Handle, Form);
  Q.Put(Dict, '/Type', Q.NewName('/XObject'));
  Q.Put(Dict, '/Subtype', Q.NewName('/Form'));
  Q.Put(Dict, '/BBox', NumericArray(Q, [0, 0, W, H]));
  Q.Put(Dict, '/Resources', Res);
  Ap := Q.NewDict;
  Q.Put(Ap, '/N', Form);
  Q.Put(Annot, '/AP', Ap);
end;

procedure AppendComment(Q: TQPdf; Page: Integer; const Kind, Content, Author,
  ReplyTo: string; const Box: TPdfRect; const Quads: TPdfRects; const Ink: TPdfStrokes;
  const Style: TCommentStyle; out Annotation, Container: TQObj);
var
  P, Arr, A, Parent, Points, Path, Border: TQObj;
  Subtype, Date: string;
  Rect, Item: TPdfRect;
  Markup: TPdfRects;
  Pt: TPdfPoint;
  StrokePoints: TPdfPoints;
  Marker: Boolean;
  I: Integer;
begin
  Marker := SameText(Kind, 'freehand_highlight');
  case LowerCase(Kind) of
    'note', 'text': Subtype := '/Text';
    'text box', 'freetext': Subtype := '/FreeText';
    'highlight': Subtype := '/Highlight';
    'underline': Subtype := '/Underline';
    'strikeout': Subtype := '/StrikeOut';
    'square', 'rectangle': Subtype := '/Square';
    'circle', 'ellipse': Subtype := '/Circle';
    'line': Subtype := '/Line';
    'ink', 'freehand_highlight': Subtype := '/Ink';
    else raise EPdf.Create('Unknown comment type');
  end;
  if (Length(Content) > 65536) or (Length(Author) > 1024) or
    (Length(Quads) > 4096) or (Length(Ink) > 50000) or
    IsNan(Style.Opacity) or (Style.Opacity < 0) or (Style.Opacity > 1) or
    IsNan(Style.Stroke) or (Style.Stroke < 0.25) or (Style.Stroke > 100) or
    ((Style.Stroke > 20) and not Marker) then
    raise EPdf.Create('Comment content or appearance is out of range');
  Rect := Box;
  Markup := Quads;
  if (Subtype = '/Highlight') or (Subtype = '/Underline') or (Subtype = '/StrikeOut') then
  begin
    if Length(Markup) = 0 then Markup := TPdfRects.Create(Box);
    Rect := Markup[0];
    for Item in Markup do
    begin
      Rect.Left := Min(Rect.Left, Item.Left);
      Rect.Bottom := Min(Rect.Bottom, Item.Bottom);
      Rect.Right := Max(Rect.Right, Item.Right);
      Rect.Top := Max(Rect.Top, Item.Top);
    end;
  end;
  if Subtype = '/Ink' then Rect := InkBounds(Ink, Marker, Style.Stroke);
  P := Q.Page(Page);
  Arr := Q.Key(P, '/Annots');
  if not Q.IsArray(Arr) then
  begin
    Arr := Q.NewArray;
    Q.Put(P, '/Annots', Arr);
  end;
  A := Q.Indirect(Q.NewDict);
  if ReplyTo <> '' then
  begin
    Parent := FindComment(Q, Arr, ReplyTo);
    Rect := GetBox(Q, Q.Key(Parent, '/Rect'));
    Subtype := '/Text';
    Q.Put(A, '/IRT', Parent);
    Q.Put(A, '/RT', Q.NewName('/R'));
  end;
  for I := 0 to 3 do
  begin
    case I of
      0: Item.Left := Rect.Left;
      1: Item.Left := Rect.Right;
      2: Item.Left := Rect.Bottom;
      3: Item.Left := Rect.Top;
    end;
    if IsNan(Item.Left) or (Abs(Item.Left) > 1000000) then
      raise EPdf.Create('Comment coordinates are out of range');
  end;
  if (Rect.Right <= Rect.Left) or (Rect.Top <= Rect.Bottom) then raise EPdf.Create('Comment bounds are empty');
  Q.Put(A, '/Type', Q.NewName('/Annot'));
  Q.Put(A, '/Subtype', Q.NewName(Subtype));
  Q.Put(A, '/NM', Q.NewText(NewId));
  Q.Put(A, '/Contents', Q.NewText(Content));
  Q.Put(A, '/T', Q.NewText(Author));
  Date := ReviewDate;
  Q.Put(A, '/M', Q.NewText(Date));
  Q.Put(A, '/CreationDate', Q.NewText(Date));
  Q.Put(A, '/P', P);
  Q.Put(A, '/F', Q.NewInt(4));
  Q.Put(A, '/CA', Q.NewNumber(Style.Opacity));
  Q.Put(A, '/Rect', NumericArray(Q, [Rect.Left, Rect.Bottom, Rect.Right, Rect.Top]));
  Q.Put(A, '/C', NumericArray(Q, [((Style.Color shr 16) and 255) / 255,
    ((Style.Color shr 8) and 255) / 255, (Style.Color and 255) / 255]));
  if Subtype = '/Text' then Q.Put(A, '/Name', Q.NewName('/Comment'))
  else
  begin
    if Length(Markup) > 0 then
    begin
      Points := Q.NewArray;
      for Item in Markup do
      begin
        Q.Add(Points, Q.NewNumber(Item.Left)); Q.Add(Points, Q.NewNumber(Item.Top));
        Q.Add(Points, Q.NewNumber(Item.Right)); Q.Add(Points, Q.NewNumber(Item.Top));
        Q.Add(Points, Q.NewNumber(Item.Left)); Q.Add(Points, Q.NewNumber(Item.Bottom));
        Q.Add(Points, Q.NewNumber(Item.Right)); Q.Add(Points, Q.NewNumber(Item.Bottom));
      end;
      Q.Put(A, '/QuadPoints', Points);
    end;
    if Subtype = '/Line' then
      Q.Put(A, '/L', NumericArray(Q, [Rect.Left, Rect.Bottom, Rect.Right, Rect.Top]));
    if Subtype = '/Ink' then
    begin
      Points := Q.NewArray;
      for StrokePoints in Ink do
      begin
        if Length(StrokePoints) = 0 then Continue;
        Path := Q.NewArray;
        for Pt in StrokePoints do
        begin
          Q.Add(Path, Q.NewNumber(Pt.X));
          Q.Add(Path, Q.NewNumber(Pt.Y));
        end;
        Q.Add(Points, Path);
      end;
      if Marker then
      begin
        Q.Put(A, '/IT', Q.NewName('/FreehandHighlight'));
        Q.Put(A, '/Subj', Q.NewText('Freehand Highlight'));
        Border := Q.NewDict;
        Q.Put(Border, '/S', Q.NewName('/S'));
        Q.Put(Border, '/W', Q.NewNumber(Style.Stroke));
        Q.Put(A, '/BS', Border);
      end;
      Q.Put(A, '/InkList', Points);
    end;
    if Subtype = '/FreeText' then Q.Put(A, '/DA', Q.NewText('/Helv 11 Tf 0 g'));
    SetAppearance(Q, A, Subtype, Content, Rect, Markup, Ink, Style);
  end;
  Q.Add(Arr, A);
  Annotation := A;
  if Q.ObjId(Arr) > 0 then Container := Arr else Container := P;
end;

function AddCommentPdf(Doc: TPdfDocument; Page: Integer; const Kind, Content, Author,
  ReplyTo: string; const Box: TPdfRect; const Quads: TPdfRects; const Ink: TPdfStrokes;
  const Style: TCommentStyle): TBytes;
var
  Q: TQPdf;
  Annotation, Container: TQObj;
begin
  Doc.Require(pcComment);
  Q := Doc.OpenObjects;
  try
    AppendComment(Q, Page, Kind, Content, Author, ReplyTo, Box, Quads, Ink, Style, Annotation, Container);
    if Q.NameValue(Q.Key(Annotation, '/Subtype')) = '/Text' then
      Result := SaveObjects(Doc, Q, TQObjects.Create(Container, Annotation))
    else Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function RemoveCommentPdf(Doc: TPdfDocument; Page: Integer; const Id: string): TBytes;
var
  Q: TQPdf;
  A, P, Arr, Candidate, Parent: TQObj;
  I, J, N: Integer;
  RemoveItem: array of Boolean;
begin
  Doc.Require(pcComment);
  Q := Doc.OpenObjects;
  try
    P := Q.Page(Page);
    Arr := Q.Key(P, '/Annots');
    A := FindComment(Q, Arr, Id);
    N := Q.Count(Arr);
    if N > 10000 then raise EPdf.Create('Too many annotations on this page');
    SetLength(RemoveItem, N);
    for I := 0 to N - 1 do
    begin
      Candidate := Q.Item(Arr, I);
      if Q.SameObject(Candidate, A) or (CommentId(Q, Candidate, I + 1) = Id) then
      begin
        RemoveItem[I] := True;
        Continue;
      end;
      for J := 1 to 64 do
      begin
        Parent := Q.Key(Candidate, '/IRT');
        if Q.IsNull(Parent) then Parent := Q.Key(Candidate, '/Parent');
        if not Q.IsDict(Parent) then Break;
        if Q.SameObject(Parent, A) then
        begin
          RemoveItem[I] := True;
          Break;
        end;
        Candidate := Parent;
      end;
    end;
    for I := N - 1 downto 0 do
      if RemoveItem[I] then
      begin
        if (Q.IntegerValue(Q.Key(Q.Item(Arr, I), '/F')) and 128) <> 0 then
          raise EPdfPermission.Create('Unlock the comment before deleting it');
        Q.Erase(Arr, I);
      end;
    if Q.ObjId(Arr) > 0 then Result := SaveObjects(Doc, Q, TQObjects.Create(Arr))
    else Result := SaveObjects(Doc, Q, TQObjects.Create(P));
  finally
    Q.Free;
  end;
end;

function EditCommentPdf(Doc: TPdfDocument; Page: Integer; const Id, Content: string): TBytes;
var
  Q: TQPdf;
  P, Arr, A, Color: TQObj;
  Box: TPdfRect;
  Style: TCommentStyle;
begin
  Doc.Require(pcComment);
  if Length(Content) > 65536 then raise EPdf.Create('Comment exceeds the text limit');
  Q := Doc.OpenObjects;
  try
    P := Q.Page(Page);
    Arr := Q.Key(P, '/Annots');
    A := FindComment(Q, Arr, Id);
    if Content = Q.TextValue(Q.Key(A, '/Contents')) then Exit(Doc.Bytes);
    if (Q.IntegerValue(Q.Key(A, '/F')) and 512) <> 0 then
      raise EPdfPermission.Create('This comment’s contents are locked');
    Q.Put(A, '/Contents', Q.NewText(Content));
    Q.Put(A, '/M', Q.NewText(ReviewDate));
    if Q.NameValue(Q.Key(A, '/Subtype')) = '/FreeText' then
    begin
      Box := GetBox(Q, Q.Key(A, '/Rect'));
      Color := Q.Key(A, '/C');
      Style.Color := (LongWord(Round(EnsureRange(Q.NumberValue(Q.Item(Color, 0)), 0, 1) * 255)) shl 16) or
        (LongWord(Round(EnsureRange(Q.NumberValue(Q.Item(Color, 1)), 0, 1) * 255)) shl 8) or
        LongWord(Round(EnsureRange(Q.NumberValue(Q.Item(Color, 2)), 0, 1) * 255));
      Style.Opacity := 1;
      Style.Stroke := 1;
      SetAppearance(Q, A, '/FreeText', Content, Box, nil, nil, Style);
      Exit(Q.Edited);
    end;
    if Q.ObjId(A) > 0 then Result := SaveObjects(Doc, Q, TQObjects.Create(A))
    else Result := Q.Edited;
  finally
    Q.Free;
  end;
end;

function WriteFormValues(Doc: TPdfDocument; Values: TJSONObject; ResetAll: Boolean; ResetNames: TJSONArray): TBytes;
var
  Q: TQPdf;
  Calculations: TFormCalculations;
  Form, Fields: TQObj;
  Requested: TStringList;
  Seen: array of Boolean;
  Budget, ValueBytesLeft, I: Integer;
  PixelBudget: Int64;
  Changed: Boolean;
  ResetName: string;

  function ChoiceValue(Field: TQObj; Input: TJSONData; DefaultValue: TQObj;
    Flags: Int64): TQObj;
  var
    Options, Option, ValuesArray, IndexArray: TQObj;
    Entries: TStringArray;
    Selected: array of Boolean;
    Name, Export, LabelText: string;
    Count, K, Position: Integer;
    IsMulti, Exact: Boolean;
  begin
    IsMulti := (Flags and $200000) <> 0;
    Options := Q.InheritedKey(Field, '/Opt');
    Count := Q.Count(Options);
    if Count > 50000 then raise EPdf.Create('The field has too many choices');
    Entries := nil;
    if ResetAll then
    begin
      if Q.IsArray(DefaultValue) then
      begin
        if Q.Count(DefaultValue) > 1000 then raise EPdf.Create('The default has too many choices');
        SetLength(Entries, Q.Count(DefaultValue));
        for K := 0 to High(Entries) do Entries[K] := Q.TextValue(Q.Item(DefaultValue, K));
      end
      else if not Q.IsNull(DefaultValue) then Entries := TStringArray.Create(Q.TextValue(DefaultValue));
    end
    else if Input.JSONType = jtArray then
    begin
      if not IsMulti then raise EPdf.Create('This field accepts only one choice');
      if Input.Count > 1000 then raise EPdf.Create('Too many selected choices');
      SetLength(Entries, Input.Count);
      for K := 0 to High(Entries) do
      begin
        if Input.Items[K].JSONType <> jtString then raise EPdf.Create('Choice entries must be text');
        Entries[K] := Input.Items[K].AsString;
      end;
    end
    else if Input.JSONType = jtString then Entries := TStringArray.Create(Input.AsString)
    else if Input.JSONType <> jtNull then raise EPdf.Create('Choose a value from the field options');
    if IsMulti and (Length(Entries) = 1) and (Pos(', ', Entries[0]) > 0) then
    begin
      Exact := False;
      for K := 0 to Count - 1 do
      begin
        Option := Q.Item(Options, K);
        if Q.IsArray(Option) then Option := Q.Item(Option, 0);
        if Q.TextValue(Option) = Entries[0] then
        begin
          Exact := True;
          Break;
        end;
      end;
      if not Exact then
      begin
        Name := Entries[0];
        Entries := Name.Split([', ']);
      end;
    end;
    SetLength(Selected, Count);
    Result := Q.NewText('');
    for Name in Entries do
    begin
      Position := -1;
      Export := '';
      for K := 0 to Count - 1 do
      begin
        Option := Q.Item(Options, K);
        if Q.IsArray(Option) then
        begin
          Export := Q.TextValue(Q.Item(Option, 0));
          LabelText := Q.TextValue(Q.Item(Option, 1));
        end
        else
        begin
          Export := Q.TextValue(Option);
          LabelText := Export;
        end;
        if Export = Name then
        begin
          Position := K;
          Break;
        end;
        if (Position < 0) and (LabelText = Name) then Position := K;
      end;
      if Position >= 0 then Selected[Position] := True
      else if (Name <> '') and ((Flags and $40000) = 0) then raise EPdf.Create('That value is not an option for the field')
      else Result := Q.NewText(Name);
    end;
    ValuesArray := Q.NewArray;
    IndexArray := Q.NewArray;
    for K := 0 to High(Selected) do
      if Selected[K] then
      begin
        Option := Q.Item(Options, K);
        if Q.IsArray(Option) then Option := Q.Item(Option, 0);
        Result := Q.NewText(Q.TextValue(Option));
        Q.Add(ValuesArray, Result);
        Q.Add(IndexArray, Q.NewInt(K));
      end;
    Q.Remove(Field, '/I');
    if Q.Count(IndexArray) > 0 then Q.Put(Field, '/I', IndexArray);
    if IsMulti then Result := ValuesArray;
  end;

  function ButtonValue(Field, Kids, DefaultValue: TQObj; Input: TJSONData; Flags: Int64): TQObj;
  var
    Widgets: TQObjects;
    States, ExportNames: TStringArray;
    Options, Normal, WidgetValue: TQObj;
    Key, Name, State: string;
    K, OnWidget, Count: Integer;
    Radio, WantsOn, SameOption: Boolean;
    N: Double;
  begin
    Radio := (Flags and $8000) <> 0;
    Count := Max(1, Q.Count(Kids));
    if Count > 10000 then raise EPdf.Create('The button group contains too many widgets');
    SetLength(Widgets, Count);
    SetLength(States, Count);
    SetLength(ExportNames, Count);
    Options := Q.InheritedKey(Field, '/Opt');
    for K := 0 to Count - 1 do
    begin
      if Q.Count(Kids) = 0 then Widgets[K] := Field else Widgets[K] := Q.Item(Kids, K);
      Normal := Q.Key(Q.Key(Widgets[K], '/AP'), '/N');
      for Key in Q.Keys(Normal) do
        if Key <> '/Off' then
        begin
          States[K] := Copy(Key, 2, MaxInt);
          Break;
        end;
      ExportNames[K] := Q.TextValue(Q.Item(Options, K));
    end;
    Name := '';
    WantsOn := False;
    OnWidget := -1;
    if ResetAll then Name := Q.TextValue(DefaultValue)
    else
      case Input.JSONType of
        jtNull: ;
        jtString: Name := Input.AsString;
        jtBoolean:
          begin
            if Radio then raise EPdf.Create('Select a radio option or use null');
            WantsOn := Input.AsBoolean;
          end;
        jtNumber:
          begin
            if not Radio then raise EPdf.Create('A checkbox needs a boolean or an option');
            N := Input.AsFloat;
            if (Abs(N) < 9007199254740992.0) and (Frac(N) = 0) then Name := IntToStr(Trunc(N))
            else Name := Input.AsString;
          end;
        jtObject:
          begin
            if (Input.Count <> 1) or (TJSONObject(Input).Find('widget') = nil) or
              (TJSONObject(Input).Find('widget').JSONType <> jtNumber) then
              raise EPdf.Create('Choose a button with a one-based widget number');
            OnWidget := RequireInt(TJSONObject(Input).Find('widget').AsString, 'Widget', 1, Count) - 1;
            if States[OnWidget] = '' then raise EPdf.Create('That widget has no on-state appearance');
          end;
        else raise EPdf.Create('Invalid value for a button field');
      end;
    if (Name = 'false') and not Radio then Name := 'Off';
    if (Name = 'true') and not Radio then
    begin
      Name := '';
      WantsOn := True;
    end;
    if (OnWidget < 0) and (Name <> '') and (Name <> 'Off') then
    begin
      if not ResetAll then
        for K := 0 to High(ExportNames) do
          if (ExportNames[K] = Name) and (States[K] <> '') then
          begin
            OnWidget := K;
            Break;
          end;
      if OnWidget < 0 then
        for K := 0 to High(States) do
          if States[K] = Name then
          begin
            OnWidget := K;
            Break;
          end;
      if OnWidget < 0 then raise EPdf.Create('Unknown checkbox or radio option');
    end;
    if WantsOn then
    begin
      for K := 0 to High(States) do
        if States[K] <> '' then
        begin
          OnWidget := K;
          Break;
        end;
      if OnWidget < 0 then raise EPdf.Create('The checkbox has no on-state appearance');
    end;
    if (OnWidget < 0) and Radio and not ResetAll and ((Flags and $4000) <> 0) then
      raise EPdf.Create('This radio group requires a selection');
    State := 'Off';
    if OnWidget >= 0 then State := States[OnWidget];
    for K := 0 to High(Widgets) do
    begin
      SameOption := False;
      if (OnWidget >= 0) and Radio and ((Flags and $2000000) <> 0) then
      begin
        if ExportNames[OnWidget] = '' then SameOption := States[K] = State
        else SameOption := ExportNames[K] = ExportNames[OnWidget];
      end;
      if (OnWidget = K) or (SameOption and (States[K] <> '')) then
        WidgetValue := Q.NewName('/' + States[K])
      else WidgetValue := Q.NewName('/Off');
      Q.Put(Widgets[K], '/AS', WidgetValue);
    end;
    Result := Q.NewName('/' + State);
  end;

  function ReadDefault(var Value: TQObj): Boolean;
  var
    Raw: RawByteString;
  begin
    if not Q.IsStream(Value) then Exit(True);
    // A stream that could not be decoded is an unknown default. Retaining the
    // old field value is preferable to clearing it as though the default were empty.
    try Raw := Q.DecodedStream(Value, ValueBytesLeft); except on E: EPdf do Exit(False); end;
    Dec(ValueBytesLeft, Length(Raw));
    Value := qpdf_oh_new_binary_string(Q.Handle, PAnsiChar(Raw), Length(Raw));
    Result := True;
  end;

  procedure Visit(Item: TQObj; const Prefix: string; Depth: Integer);
  var
    Kids, FieldValue, DefaultValue: TQObj;
    Name, Kind, InputText: string;
    Input: TJSONData;
    Flags, MaxLen: Int64;
    K, ChildFields, Request: Integer;
  begin
    if not Q.IsDict(Item) then Exit;
    Dec(Budget);
    if (Depth > 64) or (Budget < 0) then raise EPdf.Create('The form field tree exceeds its limits');
    Name := Q.TextValue(Q.Key(Item, '/T'));
    if Name = '' then Name := Prefix
    else if Prefix <> '' then Name := Prefix + '.' + Name;
    Kids := Q.Key(Item, '/Kids');
    ChildFields := 0;
    for K := 0 to Q.Count(Kids) - 1 do
      if Q.Has(Q.Item(Kids, K), '/T') then
      begin
        Visit(Q.Item(Kids, K), Name, Depth + 1);
        Inc(ChildFields);
      end;
    if ChildFields > 0 then Exit;
    Calculations.RegisterField(Q, Item, Kids, Name);
    Input := nil;
    if not ResetAll or Assigned(ResetNames) then
    begin
      Request := Requested.IndexOf(Name);
      if Request < 0 then Exit;
      if Seen[Request] and not ResetAll then raise EPdf.Create('The field name is ambiguous: ' + Name);
      Seen[Request] := True;
      if not ResetAll then Input := Values.Items[PtrInt(Requested.Objects[Request]) - 1];
    end;
    Kind := Q.NameValue(Q.InheritedKey(Item, '/FT'));
    Flags := Q.IntegerValue(Q.InheritedKey(Item, '/Ff'));
    if (Kind = '/Sig') or ((Kind = '/Btn') and ((Flags and $10000) <> 0)) or
      ((Flags and 1) <> 0) then
    begin
      if not ResetAll then raise EPdfPermission.Create('This field cannot be edited: ' + Name);
      Exit;
    end;
    DefaultValue := Q.InheritedKey(Item, '/DV');
    if ResetAll and not ReadDefault(DefaultValue) then Exit;
    if Kind = '/Tx' then
    begin
      if ResetAll then InputText := Q.TextValue(DefaultValue)
      else if Input.JSONType = jtString then InputText := Input.AsString
      else if Input.JSONType = jtNull then InputText := ''
      else raise EPdf.Create('Enter text for ' + Name);
      if Length(InputText) > 65536 then raise EPdf.Create('The form value exceeds its size limit');
      MaxLen := Q.IntegerValue(Q.InheritedKey(Item, '/MaxLen'));
      if (MaxLen > 0) and (FormTextLength(InputText) > MaxLen) then
        raise EPdf.Create('The text exceeds the field length limit');
      ValidateTextField(Q, Item, Kids, Name, InputText);
      FieldValue := Q.InheritedKey(Item, '/V');
      if not Q.IsStream(FieldValue) and (InputText = Q.TextValue(FieldValue)) and
        (ResetAll or not Q.Has(Item, '/RV')) then Exit;
      if Q.Has(Item, '/RV') then Q.Remove(Item, '/RV');
      FieldValue := Q.NewText(InputText);
    end
    else if Kind = '/Ch' then FieldValue := ChoiceValue(Item, Input, DefaultValue, Flags)
    else if Kind = '/Btn' then FieldValue := ButtonValue(Item, Kids, DefaultValue, Input, Flags)
    else if ResetAll then Exit
    else raise EPdf.Create('This form field type cannot be edited');
    if (Kind = '/Tx') and (InputText = '') and Q.IsNull(Q.InheritedKey(Q.Key(Item, '/Parent'), '/V')) then
      Q.Remove(Item, '/V')
    else Q.Put(Item, '/V', FieldValue);
    if (Kind = '/Tx') or (Kind = '/Ch') then
      UpdateFilledAppearances(Q, Form, Item, PixelBudget);
    Changed := True;
  end;

begin
  Doc.Require(pcForm);
  if not ResetAll and ((Values = nil) or (Values.Count = 0)) then Exit(Doc.Bytes);
  Requested := TStringList.Create;
  Calculations := nil;
  Q := nil;
  try
    Calculations := TFormCalculations.Create;
    Requested.CaseSensitive := True;
    Requested.Sorted := True;
    if not ResetAll then
    begin
      if Values.Count > 1000 then raise EPdf.Create('Set at most 1000 fields in one operation');
      for I := 0 to Values.Count - 1 do
      begin
        if (Values.Names[I] = '') or (Length(Values.Names[I]) > 65536) then
          raise EPdf.Create('A form field name is missing or exceeds its limit');
        if Requested.IndexOf(Values.Names[I]) >= 0 then raise EPdf.Create('A form field is specified twice');
        Requested.AddObject(Values.Names[I], TObject(PtrInt(I + 1)));
      end;
    end
    else if Assigned(ResetNames) then
      for I := 0 to ResetNames.Count - 1 do
      begin
        if ResetNames.Items[I].JSONType <> jtString then raise EPdf.Create('Field names must be text');
        ResetName := ResetNames.Strings[I];
        if Requested.IndexOf(ResetName) < 0 then Requested.Add(ResetName);
      end;
    SetLength(Seen, Requested.Count);
    Q := Doc.OpenObjects;
    Form := Q.Key(Q.Root, '/AcroForm');
    if Q.Has(Form, '/XFA') then raise EPdf.Create('XFA form editing requires a dynamic form engine');
    Fields := Q.Key(Form, '/Fields');
    if ResetAll and (Q.Count(Fields) = 0) then raise EPdf.Create('This document has no form fields');
    Budget := 50000;
    ValueBytesLeft := 64 * 1024 * 1024;
    PixelBudget := 32000000;
    Changed := False;
    for I := 0 to Q.Count(Fields) - 1 do Visit(Q.Item(Fields, I), '', 0);
    for I := 0 to High(Seen) do
      if not Seen[I] then raise EPdf.Create('No form field has the name ' + Requested[I]);
    if Changed or ResetAll then Calculations.Apply(Q, Form, PixelBudget, Changed);
    if Changed then Result := Q.Edited
    else Result := Doc.Bytes;
  finally
    Calculations.Free;
    Q.Free;
    Requested.Free;
  end;
end;

function ResetFormFieldsPdf(Doc: TPdfDocument; Fields: TJSONArray): TBytes;
begin
  Result := WriteFormValues(Doc, nil, True, Fields);
end;

function SetFormValuesPdf(Doc: TPdfDocument; Values: TJSONObject; ResetAll: Boolean): TBytes;
begin
  Result := WriteFormValues(Doc, Values, ResetAll, nil);
end;

function SetFormPdf(Doc: TPdfDocument; const Field, Value: string; ResetAll: Boolean): TBytes;
var
  Values: TJSONObject;
begin
  if ResetAll then Exit(SetFormValuesPdf(Doc, nil, True));
  Values := TJSONObject.Create([Field, Value]);
  try
    Result := SetFormValuesPdf(Doc, Values, False);
  finally
    Values.Free;
  end;
end;

function InspectPdf(Doc: TPdfDocument; IncludeFonts: Boolean): TJSONObject;
var
  Q: TQPdf;
  Info, Sec, Font: TJSONObject;
  Fonts, Repairs: TJSONArray;
  SeenFonts, SeenResources: TStringList;
  Size: TPageSize;
  Key, Version: string;
  Page: TQObj;
  I, Budget: Integer;

  procedure AddFont(Item: TQObj; const Resource: string);
  var
    Name, Kind, Id: string;
    Desc, Child: TQObj;
  begin
    Name := Q.TextValue(Q.Key(Item, '/BaseFont'));
    Kind := Q.TextValue(Q.Key(Item, '/Subtype'));
    if Name = '' then Name := Resource;
    Id := IntToStr(Q.ObjId(Item));
    if Id = '0' then Id := Name + '/' + Kind;
    if SeenFonts.IndexOf(Id) >= 0 then Exit;
    SeenFonts.Add(Id);
    Font := TJSONObject.Create;
    Fonts.Add(Font);
    Font.Add('name', Name);
    Font.Add('type', Kind);
    Child := Q.Item(Q.Key(Item, '/DescendantFonts'), 0);
    if Q.IsDict(Child) then Item := Child;
    Desc := Q.Key(Item, '/FontDescriptor');
    Font.Add('embedded', (Kind = 'Type3') or Q.Has(Desc, '/FontFile') or Q.Has(Desc, '/FontFile2')
      or Q.Has(Desc, '/FontFile3'));
  end;

  procedure ScanResources(Res: TQObj; Depth: Integer);
  var
    FontsDict, XObjects, X, D: TQObj;
    K, Id: string;
  begin
    if not Q.IsDict(Res) then Exit;
    Dec(Budget);
    if (Depth > 64) or (Budget < 0) then raise EPdf.Create('Font resource traversal exceeds its limits');
    Id := IntToStr(Q.ObjId(Res));
    if Id <> '0' then
    begin
      if SeenResources.IndexOf(Id) >= 0 then Exit;
      SeenResources.Add(Id);
    end;
    FontsDict := Q.Key(Res, '/Font');
    for K in Q.Keys(FontsDict) do AddFont(Q.Key(FontsDict, K), K);
    XObjects := Q.Key(Res, '/XObject');
    for K in Q.Keys(XObjects) do
    begin
      X := Q.Key(XObjects, K);
      if not Q.IsStream(X) then Continue;
      D := qpdf_oh_get_dict(Q.Handle, X);
      if Q.NameValue(Q.Key(D, '/Subtype')) = '/Form' then ScanResources(Q.Key(D, '/Resources'), Depth + 1);
    end;
  end;

begin
  Q := Doc.OpenObjects;
  Result := TJSONObject.Create;
  SeenFonts := nil;
  SeenResources := nil;
  try
    try
      Version := string(qpdf_get_pdf_version(Q.Handle));
      Result.Add('pdf_version', Version);
      Result.Add('pages', Doc.PageCount);
      Result.Add('linearized', qpdf_is_linearized(Q.Handle) <> 0);
      try
        Size := Doc.PageSize(1);
        Result.Add('first_page_width_pt', Size.Width);
        Result.Add('first_page_height_pt', Size.Height);
      except
        on E: EPdf do Result.Add('first_page_size_error', E.Message);
      end;
      Repairs := TJSONArray.Create;
      Result.Add('repairs', Repairs);
      if Length(Doc.Repairs) > 0 then
        for Key in Doc.Repairs do Repairs.Add(Key)
      else
        for Key in Q.ReadWarnings do Repairs.Add(Key);
      Result.Add('tagged', Q.Has(Q.Root, '/StructTreeRoot'));
      Result.Add('forms', Q.Has(Q.Root, '/AcroForm'));
      Result.Add('layers', Q.Count(Q.Key(Q.Key(Q.Root, '/OCProperties'), '/OCGs')));
      Result.Add('attachments', Length(Doc.AttachmentNames));
      Info := TJSONObject.Create;
      Result.Add('metadata', Info);
      for Key in InfoKeys do Info.Add(LowerCase(Key), Doc.Metadata(Key));
      Sec := TJSONObject.Create;
      Result.Add('security', Sec);
      Sec.Add('encrypted', Doc.Access.Encrypted);
      Sec.Add('revision', Doc.Access.Revision);
      Sec.Add('owner', Doc.Access.Owner);
      Sec.Add('copy', pcCopy in Doc.Access.Allowed);
      Sec.Add('assemble', pcAssemble in Doc.Access.Allowed);
      Sec.Add('modify', pcModify in Doc.Access.Allowed);
      Sec.Add('comment', pcComment in Doc.Access.Allowed);
      Sec.Add('fill_forms', pcForm in Doc.Access.Allowed);
      Sec.Add('print', pcPrint in Doc.Access.Allowed);
      Sec.Add('high_resolution_print', pcPrintHigh in Doc.Access.Allowed);
      if IncludeFonts then
      begin
        Fonts := TJSONArray.Create;
        Result.Add('fonts', Fonts);
        SeenFonts := TStringList.Create;
        SeenFonts.Sorted := True;
        SeenResources := TStringList.Create;
        SeenResources.Sorted := True;
        Budget := 200000;
        for I := 1 to Doc.PageCount do
        begin
          Page := Q.Page(I);
          ScanResources(Q.InheritedKey(Page, '/Resources'), 0);
        end;
        ScanResources(Q.Key(Q.Key(Q.Root, '/AcroForm'), '/DR'), 0);
      end;
    except
      Result.Free;
      raise;
    end;
  finally
    SeenResources.Free;
    SeenFonts.Free;
    Q.Free;
  end;
end;

end.
