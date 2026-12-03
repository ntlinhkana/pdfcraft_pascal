unit pcartwork;

{$mode objfpc}{$H+}

interface

uses SysUtils, pcbase, pcdocument;

function EditPageArtwork(Doc: TPdfDocument; Page, Number: Integer; const Edit: TArtworkEdit): TBytes;
function ArtworkResourceNames(Doc: TPdfDocument; Page, Expected: Integer): TStringArray;

implementation

uses Classes, Math, pcgeometry, pcpdfsyntax, pcqpdf, pcqpdfapi, pccontent;

type
  TPlacement = record
    First, After, DrawFirst, DrawAfter: SizeInt;
    Matrix, BodyMatrix, DrawMatrix: TPdfAffine;
    Resource: RawByteString;
    ObjectRef: TQObj;
    Crop: TPdfRect;
    HasCrop, IsForm: Boolean;
  end;
  TPlacements = array of TPlacement;

const
  Identity: TPdfAffine = (A: 1; B: 0; C: 0; D: 1; E: 0; F: 0);

function XObjectKind(Q: TQPdf; Obj: TQObj): string;
begin
  Result := '';
  if Q.IsStream(Obj) then Result := Q.NameValue(Q.Key(qpdf_oh_get_dict(Q.Handle, Obj), '/Subtype'));
end;

function MatrixIsIdentity(const M: TPdfAffine): Boolean;
begin
  Result := SameValue(M.A, 1) and SameValue(M.D, 1) and SameValue(M.B, 0) and
    SameValue(M.C, 0) and SameValue(M.E, 0) and SameValue(M.F, 0);
end;

procedure CheckEditMatrix(const M: TPdfAffine);
  function Valid(Value: Double): Boolean;
  begin
    Result := not IsNan(Value) and not IsInfinite(Value) and (Abs(Value) <= 100000000);
  end;
begin
  if not (Valid(M.A) and Valid(M.B) and Valid(M.C) and Valid(M.D) and Valid(M.E) and Valid(M.F)) then
    raise EPdf.Create('The artwork transform exceeds the coordinate limit');
  if Abs(M.A * M.D - M.B * M.C) < 1e-14 then raise EPdf.Create('The artwork transform is singular');
end;

function ReadCropRect(const Op: TPdfOperation): TPdfRect;
var
  V: TPdfToken;
begin
  if Length(Op.Args) <> 4 then raise EPdf.Create('The saved artwork crop has invalid bounds');
  for V in Op.Args do
    if (V.Kind <> ptNumber) or (Abs(V.Number) > 100000000) then
      raise EPdf.Create('The saved artwork crop has invalid coordinates');
  Result.Left := Op.Args[0].Number;
  Result.Bottom := Op.Args[1].Number;
  Result.Right := Result.Left + Op.Args[2].Number;
  Result.Top := Result.Bottom + Op.Args[3].Number;
  if not HasArea(Result) then raise EPdf.Create('The saved artwork crop has an empty rectangle');
end;

function EnumerateArtwork(Q: TQPdf; Page: TQObj; const ProgramData: RawByteString): TPlacements;
type
  TState = record
    Outer, Local, DrawMatrix: TPdfAffine;
    First: SizeInt;
    PaintCount, CropIndex: Integer;
    Step: Integer;
    Crop: TPdfRect;
  end;
var
  M: TPdfAffine;
  Reader: TPdfProgramReader;
  Op: TPdfOperation;
  XObjects, Obj: TQObj;
  Stack: array of TState;
  Depth, Used, I: Integer;
  Kind: string;
  CustomMark: Boolean;
begin
  Result := nil;
  SetLength(Stack, 512);
  Used := 0;
  Depth := -1;
  M := Identity;
  XObjects := Q.Key(Q.InheritedKey(Page, '/Resources'), '/XObject');
  Reader := TPdfProgramReader.Create(ProgramData);
  try
    while Reader.Next(Op) do
    begin
      if Op.Name = 'BI' then raise EPdf.Create('Inline images prevent source-level artwork edits on this page');
      if Op.Name = 'q' then
      begin
        if Depth + 1 = Length(Stack) then raise EPdf.Create('Page graphics nesting exceeds the editing limit');
        if Depth >= 0 then Stack[Depth].Step := -1;
        Inc(Depth);
        Stack[Depth] := Default(TState);
        Stack[Depth].Outer := M;
        Stack[Depth].Local := Identity;
        Stack[Depth].First := Op.First;
        Stack[Depth].CropIndex := -1;
        Continue;
      end;
      if Op.Name = 'Q' then
      begin
        if Depth < 0 then raise EPdf.Create('Page content restores a missing graphics state');
        if (Stack[Depth].Step in [9, 11]) and (Stack[Depth].CropIndex >= 0) and (Stack[Depth].PaintCount = 1) then
        begin
          I := Stack[Depth].CropIndex;
          Result[I].First := Stack[Depth].First;
          Result[I].After := Op.After;
          Result[I].Matrix := Stack[Depth].Outer;
          Result[I].BodyMatrix := Stack[Depth].Local;
          if Stack[Depth].Step = 9 then
          begin
            Result[I].DrawMatrix := Stack[Depth].DrawMatrix;
            Result[I].Crop := Stack[Depth].Crop;
            Result[I].HasCrop := True;
          end;
        end;
        M := Stack[Depth].Outer;
        Dec(Depth);
        Continue;
      end;
      if Op.Name = 'cm' then M := Compose(M, ReadMatrix(Op));
      if Depth >= 0 then
        with Stack[Depth] do
        begin
          CustomMark := (Op.Name = 'BMC') and (Length(Op.Args) = 1) and
            (Op.Args[0].Value = '/' + ArtworkCropTag);
          case Step of
            0: if CustomMark then Step := 1
               else if Op.Name = 'cm' then
               begin
                 Local := ReadMatrix(Op);
                 Step := 10;
               end
               else Step := -1;
            1: if Op.Name = 'cm' then
               begin
                 Local := ReadMatrix(Op);
                 Step := 2;
               end
               else Step := -1;
            2: if Op.Name = 're' then
               begin
                 Crop := ReadCropRect(Op);
                 Step := 3;
               end
               else Step := -1;
            3: if Op.Name = 'W' then Step := 4 else Step := -1;
            4: if Op.Name = 'n' then Step := 5 else Step := -1;
            5: if Op.Name = 'cm' then
               begin
                 DrawMatrix := ReadMatrix(Op);
                 Step := 6;
               end
               else Step := -1;
            6: if Op.Name = 'Do' then Step := 8 else Step := -1;
            8: if Op.Name = 'EMC' then Step := 9 else Step := -1;
            10: if Op.Name = 'Do' then Step := 11 else Step := -1;
            else Step := -1;
          end;
        end;
      if Op.Name <> 'Do' then Continue;
      if (Length(Op.Args) <> 1) or (Op.Args[0].Kind <> ptName) then
        raise EPdf.Create('An artwork placement has an invalid resource name');
      Obj := Q.Key(XObjects, Op.Args[0].Value);
      Kind := XObjectKind(Q, Obj);
      if Kind = '/PS' then Continue;
      if (Kind <> '/Image') and (Kind <> '/Form') then
        raise EPdf.Create('An artwork placement refers to a missing or unsupported resource');
      if Used >= 100000 then raise EPdf.Create('Page artwork exceeds the object limit');
      if Used = Length(Result) then SetLength(Result, Max(16, 2 * Used));
      Result[Used].First := Op.First;
      Result[Used].After := Op.After;
      Result[Used].DrawFirst := Op.First;
      Result[Used].DrawAfter := Op.After;
      Result[Used].Matrix := M;
      Result[Used].BodyMatrix := Identity;
      Result[Used].DrawMatrix := Identity;
      Result[Used].Resource := Op.Args[0].Value;
      Result[Used].ObjectRef := Obj;
      Result[Used].IsForm := Kind = '/Form';
      if Depth >= 0 then
      begin
        Inc(Stack[Depth].PaintCount);
        if Stack[Depth].Step in [8, 11] then Stack[Depth].CropIndex := Used;
      end;
      Inc(Used);
    end;
    if Depth >= 0 then raise EPdf.Create('Page content leaves an unclosed graphics state');
  finally
    Reader.Free;
  end;
  SetLength(Result, Used);
end;

function ArtworkResourceNames(Doc: TPdfDocument; Page, Expected: Integer): TStringArray;
var
  Q: TQPdf;
  Contents: TPdfPageProgram;
  Items: TPlacements;
  P: TQObj;
  I: Integer;
begin
  Result := nil;
  if Expected = 0 then Exit;
  try
    Q := Doc.OpenObjects;
    try
      P := Q.Page(Page);
      Contents := TPdfPageProgram.Create(Q, P);
      try
        Items := EnumerateArtwork(Q, P, Contents.Data);
        if Length(Items) <> Expected then Exit;
        SetLength(Result, Expected);
        for I := 0 to High(Items) do Result[I] := Copy(Items[I].Resource, 2, MaxInt);
      finally
        Contents.Free;
      end;
    finally
      Q.Free;
    end;
  except
    on E: EPdf do Result := nil;
  end;
end;

function ReadArrayNumber(Q: TQPdf; Arr: TQObj; Index: Integer): Double;
var
  Obj: TQObj;
begin
  Obj := Q.Item(Arr, Index);
  if not Q.IsNumber(Obj) then raise EPdf.Create('The grouped artwork contains invalid geometry');
  Result := Q.NumberValue(Obj);
  if IsNan(Result) or IsInfinite(Result) or (Abs(Result) > 100000000) then
    raise EPdf.Create('The grouped artwork has out-of-range geometry');
end;

function BoxOperands(const Box: TPdfRect): RawByteString;
begin
  if not HasArea(Box) then raise EPdf.Create('Enter a rectangle with positive width and height');
  Result := PdfNumber(Box.Left) + ' ' + PdfNumber(Box.Bottom) + ' ' +
    PdfNumber(Box.Right - Box.Left) + ' ' + PdfNumber(Box.Top - Box.Bottom);
end;

function UngroupForm(Q: TQPdf; Page: TQObj; const P: TPlacement): RawByteString;
var
  Form, Resources, PageResources, Group, SourceGroup, TargetGroup, Shared, Own, M, R: TQObj;
  Key, Name, Category, Reference: string;
  Changes: array of record First, After: SizeInt; Text: RawByteString; end;
  Names: TStringList;
  Data, Output: RawByteString;
  Reader: TPdfProgramReader;
  Op: TPdfOperation;
  Box: TPdfRect;
  Matrix: TPdfAffine;
  I, At, Count: Integer;

  procedure RenameOperand(Index: Integer; const GroupName: string);
  var
    Old, New: string;
    Entry: Integer;
    Token: TPdfToken;
  begin
    if (Index < 0) or (Index >= Length(Op.Args)) then Exit;
    Token := Op.Args[Index];
    if Token.Kind <> ptName then Exit;
    Old := GroupName + ':' + Token.Value;
    Entry := Names.IndexOfName(Old);
    if Entry < 0 then Exit;
    New := Names.ValueFromIndex[Entry];
    if Count = Length(Changes) then SetLength(Changes, Max(16, Count * 2));
    if Count >= 100000 then raise EPdf.Create('Grouped artwork uses too many resource references');
    Changes[Count].First := Token.First;
    Changes[Count].After := Token.After;
    Changes[Count].Text := PdfNameToken(New);
    Inc(Count);
  end;

begin
  if not P.IsForm then raise EPdf.Create('Select grouped artwork to ungroup');
  Form := qpdf_oh_get_dict(Q.Handle, P.ObjectRef);
  Group := Q.Key(Form, '/Group');
  if not Q.IsNull(Group) then raise EPdf.Create('This figure uses a transparency group and cannot be safely ungrouped');
  if Q.Has(Form, '/OC') or Q.Has(Form, '/StructParent') or Q.Has(Form, '/StructParents') or Q.Has(Form, '/Ref') then
    raise EPdf.Create('This figure keeps optional content, structural tags, or an external reference');
  R := Q.Key(Form, '/BBox');
  if Q.Count(R) <> 4 then raise EPdf.Create('The figure has no valid bounding box');
  Box.Left := ReadArrayNumber(Q, R, 0);
  Box.Bottom := ReadArrayNumber(Q, R, 1);
  Box.Right := ReadArrayNumber(Q, R, 2);
  Box.Top := ReadArrayNumber(Q, R, 3);
  Matrix := Identity;
  M := Q.Key(Form, '/Matrix');
  if not Q.IsNull(M) then
  begin
    if Q.Count(M) <> 6 then raise EPdf.Create('The figure has an invalid transformation matrix');
    Matrix := Affine(ReadArrayNumber(Q, M, 0), ReadArrayNumber(Q, M, 1),
      ReadArrayNumber(Q, M, 2), ReadArrayNumber(Q, M, 3), ReadArrayNumber(Q, M, 4), ReadArrayNumber(Q, M, 5));
    CheckEditMatrix(Matrix);
  end;
  Resources := Q.Key(Form, '/Resources');
  PageResources := CopyDictionary(Q, Q.InheritedKey(Page, '/Resources'));
  Names := TStringList.Create;
  try
    Names.CaseSensitive := True;
    Names.NameValueSeparator := #1;
    for Category in Q.Keys(Resources) do
    begin
      if Category = '/ProcSet' then Continue;
      SourceGroup := Q.Key(Resources, Category);
      if not Q.IsDict(SourceGroup) then raise EPdf.Create('Grouped artwork uses unsupported resources');
      TargetGroup := CopyDictionary(Q, Q.Key(PageResources, Category));
      for Key in Q.Keys(SourceGroup) do
      begin
        Own := Q.Key(SourceGroup, Key);
        if (Category = '/ColorSpace') and ((Key = '/DefaultGray') or (Key = '/DefaultRGB') or (Key = '/DefaultCMYK')) then
        begin
          Shared := Q.Key(TargetGroup, Key);
          if not Q.SameObject(Own, Shared) then raise EPdf.Create('The figure defines its own default colour space');
          Continue;
        end;
        I := Names.Count;
        repeat
          Inc(I);
          Name := '/PCUngroup' + IntToStr(I);
        until not Q.Has(TargetGroup, Name);
        Q.Put(TargetGroup, Name, Own);
        Names.Add(Category + ':' + Key + #1 + Name);
      end;
      Q.Put(PageResources, Category, TargetGroup);
    end;
    for Reference in TStringArray.Create('/DefaultGray', '/DefaultRGB', '/DefaultCMYK') do
      if not Q.IsNull(Resources) and Q.Has(Q.Key(PageResources, '/ColorSpace'), Reference) and
        not Q.Has(Q.Key(Resources, '/ColorSpace'), Reference) then
        raise EPdf.Create('The page and artwork use different default colour spaces');
    Data := Q.DecodedStream(P.ObjectRef, MaxPageProgram div 2);
    Reader := TPdfProgramReader.Create(Data);
    Count := 0;
    At := 1;
    try
      while Reader.Next(Op) do
      begin
        case Op.Name of
          'BI': raise EPdf.Create('Grouped artwork with inline images cannot be ungrouped');
          'Tf': RenameOperand(0, '/Font');
          'Do': RenameOperand(0, '/XObject');
          'gs': RenameOperand(0, '/ExtGState');
          'CS', 'cs': RenameOperand(0, '/ColorSpace');
          'SCN', 'scn': RenameOperand(High(Op.Args), '/Pattern');
          'sh': RenameOperand(0, '/Shading');
          'BDC', 'DP': RenameOperand(1, '/Properties');
        end;
      end;
    finally
      Reader.Free;
    end;
    Output := '';
    for I := 0 to Count - 1 do
    begin
      Output := Output + Copy(Data, At, Changes[I].First - At) + Changes[I].Text;
      At := Changes[I].After;
    end;
    Output := Output + Copy(Data, At, MaxInt);
    Q.Put(Page, '/Resources', PageResources);
    Result := 'q ' + PdfMatrixOperands(Matrix) + ' cm ' + BoxOperands(Box) + ' re W n'#10 + Output + #10'Q';
  finally
    Names.Free;
  end;
end;

function EditPageArtwork(Doc: TPdfDocument; Page, Number: Integer; const Edit: TArtworkEdit): TBytes;
var
  Q: TQPdf;
  PageObject: TQObj;
  ProgramData: TPdfPageProgram;
  Items: TPlacements;
  View: TArtworkList;
  P: TPlacement;
  M, Local, Delta: TPdfAffine;
  Bounds, Crop: TPdfRect;
  SX, SY: Double;
  Draw, Replacement, Prefix: RawByteString;
begin
  Doc.Require(pcModify);
  if (Edit.Action <> 'crop') and (Edit.Action <> 'remove_crop') and (Edit.Action <> 'ungroup') and
    (Edit.Action <> 'move') and (Edit.Action <> 'transform') and (Edit.Action <> 'replace') and
    (Edit.Action <> 'delete') then Exit(Doc.EditArtwork(Page, Number, Edit));
  View := Doc.Artwork(Page);
  if (Number < 1) or (Number > Length(View)) then raise EPdf.Create('That image or grouped figure was not found');
  Q := Doc.OpenObjects;
  try
    PageObject := Q.Page(Page);
    ProgramData := TPdfPageProgram.Create(Q, PageObject);
    try
      try
        Items := EnumerateArtwork(Q, PageObject, ProgramData.Data);
      except
        on E: EPdf do
        begin
          if not View[Number - 1].Cropped and ((Edit.Action = 'move') or (Edit.Action = 'transform') or
            (Edit.Action = 'delete')) then Exit(Doc.EditArtwork(Page, Number, Edit));
          raise;
        end;
      end;
      if (Length(Items) <> Length(View)) or (Items[Number - 1].IsForm <> View[Number - 1].IsForm) then
        raise EPdf.Create('The source artwork order differs from the rendered page');
      P := Items[Number - 1];
      if View[Number - 1].Cropped and not P.HasCrop then
        raise EPdf.Create('The artwork crop cannot be isolated safely');
      Draw := Copy(ProgramData.Data, P.DrawFirst, P.DrawAfter - P.DrawFirst);
      Replacement := '';
      case Edit.Action of
        'delete': ;
        'ungroup':
          begin
            if P.HasCrop then raise EPdf.Create('Remove the figure crop before ungrouping');
            Replacement := 'q ' + PdfMatrixOperands(P.BodyMatrix) + ' cm ' + UngroupForm(Q, PageObject, P) + ' Q';
          end;
        else
          begin
            Bounds := View[Number - 1].Bounds;
            Local := P.BodyMatrix;
            Crop := P.Crop;
            case Edit.Action of
              'move':
                begin
                  if not HasArea(Bounds) or not HasArea(Edit.Placement) then raise EPdf.Create('Empty artwork placement');
                  SX := (Edit.Placement.Right - Edit.Placement.Left) / (Bounds.Right - Bounds.Left);
                  SY := (Edit.Placement.Top - Edit.Placement.Bottom) / (Bounds.Top - Bounds.Bottom);
                  Delta := Affine(SX, 0, 0, SY, Edit.Placement.Left - Bounds.Left * SX,
                    Edit.Placement.Bottom - Bounds.Bottom * SY);
                  Local := Compose(Invert(P.Matrix), Compose(Delta, Compose(P.Matrix, Local)));
                end;
              'transform': Local := Compose(Invert(P.Matrix), Compose(Edit.Matrix, Compose(P.Matrix, Local)));
              'crop':
                begin
                  if not HasArea(IntersectBox(Bounds, Edit.Placement)) then
                    raise EPdf.Create('The crop does not intersect the artwork');
                  // A new crop lives in page axes even when the artwork has a rotated placement.
                  M := Compose(Local, P.DrawMatrix);
                  Local := Invert(P.Matrix);
                  P.DrawMatrix := Compose(P.Matrix, M);
                  Crop := Edit.Placement;
                  P.HasCrop := True;
                end;
              'remove_crop':
                begin
                  if not P.HasCrop then raise EPdf.Create('This artwork has no editor crop');
                  P.HasCrop := False;
                end;
              'replace':
                begin
                  if P.IsForm then raise EPdf.Create('Only raster images can be replaced');
                  Draw := PdfNameToken(AddResource(Q, PageObject, '/XObject', '/PCImage', CreateRasterImage(Q, Edit.Image))) + ' Do';
                end;
            end;
            M := Compose(Local, P.DrawMatrix);
            CheckEditMatrix(M);
            CheckEditMatrix(Compose(P.Matrix, M));
            if P.HasCrop then
            begin
              // Use a distinct mark and paired matrices so crop removal preserves the original Do.
              Prefix := '/' + ArtworkCropTag + ' BMC ' + PdfMatrixOperands(Local) + ' cm ' +
                BoxOperands(Crop) + ' re W n ' + PdfMatrixOperands(P.DrawMatrix) + ' cm ';
              Replacement := 'q ' + Prefix + Draw + ' EMC Q';
            end
            else if MatrixIsIdentity(M) then Replacement := Draw
            else Replacement := 'q ' + PdfMatrixOperands(M) + ' cm ' + Draw + ' Q';
          end;
      end;
      ProgramData.Replace(P.First, P.After, ' ' + Replacement + ' ');
      Result := Q.Edited;
    finally
      ProgramData.Free;
    end;
  finally
    Q.Free;
  end;
end;

end.
