function TMainWindow.PickAny(const Filter: string; out Target: string): Boolean;
var
  Dialog: TOpenDialog;
begin
  Target := '';
  Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := Filter;
    Dialog.Options := [ofFileMustExist, ofPathMustExist, ofEnableSizing];
    Result := Dialog.Execute;
    if Result then Target := Dialog.FileName;
  finally
    Dialog.Free;
  end;
end;

function NumberField(const Value, LabelText: string): Double;
begin
  if not TryStrToFloat(Value, Result) or IsNan(Result) or IsInfinite(Result) then
    raise EPdf.Create(LabelText + ' must be a finite number');
end;

procedure TMainWindow.RedactionAction(CommandAction: TDesktopAction);
const
  KeepText = 'Preserve unmarked text';
  ImageOnly = 'Image-only copy';
var
  Session: TPdfSession;
  Response: TJSONData;
  Inputs: TDialogFields;
  Path, Resolution, Suggestion, Mode, Notice: string;
  Count, Dpi: Integer;
  Raster: Boolean;
begin
  Session := ActiveSession;
  case CommandAction of
    daRedactArea:
      begin
        FOrganizing := False;
        ChangeVisibility;
        FViewer.Mode := 'redact';
        if FViewer.CanFocus then FViewer.SetFocus;
        UpdateStatus('Drag a rectangle over the area to redact');
      end;
    daRedactSearch:
      begin
        Inputs := TDialogFields.Create(Field('Text to redact', ''), Field('Pages', 'all'));
        if not EditFields(Self, 'Find text to redact', Inputs, 'Mark matches') then Exit;
        Response := Command('redact_mark', TJSONObject.Create(['find', Inputs[0].Value,
          'pages', Inputs[1].Value]));
        try
          Count := TJSONObject(Response).Integers['marked'];
        finally
          Response.Free;
        end;
        SyncView;
        UpdateStatus(Format('Marked areas: %d', [Count]));
      end;
    daRedactClear: Apply('redact_clear');
    daRedactExport:
      begin
        Response := Command('redact_list', nil);
        try
          Count := TJSONObject(Response).Integers['count'];
        finally
          Response.Free;
        end;
        if Count = 0 then raise EPdf.Create('Mark at least one area to redact first');
        if not ChooseValue(Self, 'Export redacted copy', 'Output', KeepText,
          TStringArray.Create(KeepText, ImageOnly), False, Mode) then Exit;
        Raster := Mode = ImageOnly;
        Dpi := 0;
        if Raster then
          Notice := 'The copy turns every page into an image. Searchable text, links, editable forms, and attachments are removed.'
        else
          Notice := 'The copy removes the marked page content. Unrelated bookmarks, comments, and attachments can still carry sensitive information.';
        if ConfirmPdfAction(Self, 'Export redacted copy', Notice, 'Export copy', 'Cancel',
          False, FTheme) <> mrYes then Exit;
        if Raster then
        begin
          if not ChooseValue(Self, 'Export redacted copy', 'Output resolution (DPI)', '150',
            TStringArray.Create('96', '150', '200', '300'), False, Resolution) then Exit;
          Dpi := RequireInt(Resolution, 'Resolution', 72, 300);
        end;
        Suggestion := ChangeFileExt(Session.Title, '');
        if not EndsText('_Redacted', Suggestion) then Suggestion := Suggestion + '_Redacted';
        if not PickSave(Suggestion + '.pdf', 'PDF files|*.pdf', 'pdf', Path) then Exit;
        if FWorkspace.FindPath(AbsolutePath(Path)) <> nil then
          raise EPdf.Create('Choose a different name for the redacted copy');
        if ExportRedactedCopy(Self, Session, Path, Raster, Dpi, FTheme) then
        begin
          FViewer.Mode := 'select';
          OpenPath(Path, FDefaultLayout, False);
          UpdateStatus('Opened the redacted copy');
        end;
      end;
  end;
end;

procedure TMainWindow.ChooseArtwork;
var
  Session: TPdfSession;
  Art: TArtwork;
  Items: TArtworkList;
  Choices: TStringArray;
  Choice: string;
  Page, I, N: Integer;
begin
  Session := ActiveSession;
  if Session = nil then Exit;
  Page := FViewer.Page;
  Items := Session.Doc.Artwork(Page);
  if Length(Items) = 0 then raise EPdf.Create('This page has no images or grouped artwork');
  N := Min(Length(Items), 10000);
  SetLength(Choices, N);
  for I := 0 to N - 1 do
  begin
    Art := Items[I];
    if Art.IsForm then Choice := 'Grouped figure'
    else Choice := Format('Image (%d × %d pixels)', [Art.PixelWidth, Art.PixelHeight]);
    if not HasArea(Art.Visible) then Choice := Choice + ' (outside the visible area)';
    Choices[I] := IntToStr(I + 1) + '  ' + Choice;
  end;
  if not ChooseValue(Self, 'Choose artwork', 'Artwork on this page', Choices[0], Choices, False, Choice) then Exit;
  I := RequireInt(Copy(Choice, 1, Pos(' ', Choice) - 1), 'Artwork number', 1, N);
  FOrganizing := False;
  ChangeVisibility;
  FViewer.Mode := 'edit content';
  FViewer.SelectArtwork(Page, Items[I - 1]);
  UpdateStatus(Format('Artwork %d selected. Shift+F10 opens the menu.', [I]));
end;

procedure TMainWindow.EnhanceScan;
var
  Session: TPdfSession;
  Number, Version: Integer;
  Data: TBytes;
  Report: TScanCleanReport;
begin
  Session := ActiveSession;
  if Session = nil then Exit;
  Number := Session.Number;
  Version := Session.Version;
  if not RunScanCleanDialog(Self, FTheme, FDark, Session.Doc, FViewer.Page, Data, Report) then Exit;
  Session := FWorkspace.Find(IntToStr(Number));
  if Session.Version <> Version then
    raise EPdf.Create('The PDF changed during scan cleanup. Start the enhancement again.');
  if Length(Data) > 0 then
  begin
    Session.Change('Enhance scanned file', Data);
    SyncView;
  end;
  UpdateStatus(ScanCleanSummary(Report));
end;

procedure TMainWindow.EnhanceCamera;
var
  Session: TPdfSession;
  Id: string;
  Version: Integer;
  Data: TBytes;
begin
  Session := ActiveSession;
  if Session = nil then Exit;
  Id := Session.Id;
  Version := Session.Version;
  if not RunCameraDialog(Self, FTheme, Session.Doc, FViewer.Page, Data) then Exit;
  Session := FWorkspace.Find(Id);
  if Session.Version <> Version then
    raise EPdf.Create('The PDF changed during camera enhancement. Start the enhancement again.');
  Session.Change('Enhance camera image', Data);
  SyncView;
  UpdateStatus('Camera image enhanced');
end;

procedure TMainWindow.ViewerEditText(Sender: TObject; Page, Number: Integer);
begin
  BeginInlineText(Page, Number);
end;

procedure TMainWindow.BeginInlineText(Page, Number: Integer);
var
  Items: TTextObjects;
  Context: TTextEditContext;
  I: Integer;
begin
  if ActiveSession = nil then Exit;
  Items := PageTextObjects(ActiveSession.Doc, Page, True);
  for I := High(Items) downto 0 do
    if Items[I].Number <= Number then
    begin
      Context.SessionId := ActiveSession.Id;
      Context.Version := ActiveSession.Version;
      Context.Page := Page;
      Context.ObjectNumber := Items[I].Number;
      FInlineTextSessionId := Context.SessionId;
      FInlineText.StartEdit(Context, Items[I].Content);
      FViewer.Mode := 'edit content';
      FInlineText.BringToFront;
      UpdateStatus('Editing page text. Ctrl+Enter applies; Escape cancels.');
      Exit;
    end;
end;

procedure TMainWindow.InlineTextCommit(Sender: TObject; const Context: TTextEditContext; const Value: string);
begin
  if (ActiveSession = nil) or (ActiveSession.Id <> Context.SessionId) then
    raise EPdf.Create('The document changed while text was being edited');
  Apply('text_edit', TJSONObject.Create(['doc', ActiveSession.Number, 'page', Context.Page,
    'object', Context.ObjectNumber, 'text', Value, 'paragraph', True, 'generation', Context.Version]));
  FViewer.Mode := 'select';
  UpdateStatus('Page text updated. Undo is available.');
end;

procedure TMainWindow.InlineTextEnded(Sender: TObject);
begin
  FInlineTextSessionId := '';
  if FViewer.Mode = 'edit content' then FViewer.Mode := 'select';
  UpdateCommands;
end;

procedure TMainWindow.EditExistingText(Page: Integer; const Item: TTextObject);
var
  View: TDocumentView;
  Value, Problem: string;
  SaveAfter: Boolean;
begin
  View := FView;
  if View = nil then Exit;
  Value := Item.Content;
  Problem := '';
  while EditPdfTextDialog(Self, FTheme, Problem, Value, SaveAfter) do
  begin
    try
      Apply('text_edit', TJSONObject.Create(['doc', View.Session.Number, 'page', Page,
        'object', Item.Number, 'text', Value, 'paragraph', True, 'generation', View.Session.Version]));
    except
      on E: EPdf do
      begin
        Problem := E.Message;
        Continue;
      end;
    end;
    if SaveAfter then SaveView(View, False);
    Break;
  end;
end;

procedure TMainWindow.ViewerArtwork(Sender: TObject; const Operation: string; const Bounds: TPdfRect);
var
  Page: Integer;
  Art, NewArt: TArtwork;
  Params: TJSONObject;
  Session: TPdfSession;
  Id: string;
  Mark: TPlacedFillMark;
begin
  Session := ActiveSession;
  if Session = nil then Exit;
  if (Operation = 'move fill mark') or (Operation = 'delete fill mark') then
  begin
    if not FViewer.SelectedFillMark(Page, Id) then Exit;
    if Operation = 'delete fill mark' then
    begin
      Apply('fill_sign_delete', TJSONObject.Create(['page', Page, 'id', Id]));
      Exit;
    end;
    Apply('fill_sign_move', TJSONObject.Create(['page', Page, 'id', Id,
      'rect', JsonRect(MapBox(Session.Doc.DisplayMatrix(Page), Bounds))]));
    for Mark in FillMarksOnPage(Session.Doc, Page) do
      if Mark.Id = Id then
      begin
        FViewer.SelectFillMark(Page, Id, Mark.Box);
        Break;
      end;
    Exit;
  end;
  if not FViewer.SelectedArtwork(Page, Art) then Exit;
  Params := TJSONObject.Create(['page', Page, 'image', Art.Number, 'action', Operation,
    'generation', Session.Version]);
  try
    if Operation = 'move' then
      Params.Add('rect', JsonRect(MapBox(Session.Doc.DisplayMatrix(Page), Bounds)));
    FCommands.Execute('image_edit', Params).Free;
  finally
    Params.Free;
  end;
  SyncView;
  if Operation = 'move' then
    for NewArt in Session.Doc.Artwork(Page) do
      if NewArt.Number = Art.Number then
      begin
        FViewer.SelectArtwork(Page, NewArt);
        Break;
      end;
end;

procedure TMainWindow.RefreshFillPanel;
var
  S: TPdfSession;
  Id: string;
  Page: Integer;
begin
  if (FFillPanel = nil) or not FFillPanel.Visible then Exit;
  S := ActiveSession;
  if ((S = nil) and (FFillSessionId <> '')) or
    ((S <> nil) and ((S.Id <> FFillSessionId) or (S.Version <> FFillVersion) or (FViewer.Page <> FFillPage))) then
  begin
    if (S = nil) or (S.Id <> FFillSessionId) then FFillPanel.SelectItem('');
    FFillSessionId := '';
    if S <> nil then FFillSessionId := S.Id;
    FFillSelection := '';
    if S = nil then
    begin
      FFillVersion := -1;
      FFillPanel.SetItems(1, nil, False, False);
    end
    else
    begin
      FFillVersion := S.Version;
      FFillPage := FViewer.Page;
      FFillPanel.SetItems(FFillPage, FillMarksOnPage(S.Doc, FFillPage),
        pcComment in S.Doc.Access.Allowed, pcModify in S.Doc.Access.Allowed, S.Id, S.Version);
    end;
  end;
  if FViewer.SelectedFillMark(Page, Id) and (Id <> FFillSelection) then
  begin
    FFillSelection := Id;
    FFillPanel.SelectItem(Id);
  end;
  if (FFillDraft <> nil) and (FViewer.Mode = 'fill-sign') then FFillPanel.SetTool(FFillDraft.Strings['type'])
  else FFillPanel.SetTool('');
end;

procedure TMainWindow.EditPanelCommand(Sender: TObject; const Command: string);
var
  CommandAction: TDesktopAction;
begin
  try
    if Command = 'edit_mode' then CommandAction := daEditContent
    else if Command = 'edit_text' then CommandAction := daEditText
    else if Command = 'add_text' then CommandAction := daAddText
    else if Command = 'add_image' then CommandAction := daAddImage
    else if Command = 'choose_artwork' then CommandAction := daChooseArtwork
    else if Command = 'crop' then CommandAction := daCrop
    else if Command = 'add_link' then CommandAction := daAddLink
    else if Command = 'decorate' then CommandAction := daDecorate
    else if Command = 'organize' then CommandAction := daOrganize
    else raise EPdf.Create('Unknown Edit PDF panel command');
    DispatchAction(CommandAction);
  except
    on E: Exception do ShowError(E.Message);
  end;
end;

procedure TMainWindow.ViewerFillSelection(Sender: TObject);
begin
  if not FChanging then RefreshFillPanel;
end;

procedure TMainWindow.FillToolChosen(Sender: TObject; const Kind: string);
begin
  if not AllowAction(daFillText) then raise EPdf.Create('This document does not allow Fill & Sign items');
  case Kind of
    'text': BeginFillAction(daFillText);
    'date': BeginFillAction(daFillDate);
    'check': BeginFillAction(daFillCheck);
    'cross': BeginFillAction(daFillCross);
    'dot': BeginFillAction(daFillDot);
    'line': BeginFillAction(daFillLine);
    'signature': BeginFillAction(daTypedSignature);
    'initials': BeginFillAction(daFillInitials);
  end;
end;

procedure TMainWindow.FillItemCommand(Sender: TObject; const Operation: string; Values: TJSONObject);
var
  Params: TJSONObject;
  Data: TJSONData;
  Count: Integer;
  Id: string;
  Mark: TPlacedFillMark;
begin
  if Operation = 'cancel' then
  begin
    FreeAndNil(FFillDraft);
    FViewer.Mode := 'select';
    FFillPanel.Status('Placement cancelled. No item was added.');
    UpdateCommands;
    Exit;
  end;
  if ActiveSession = nil then Exit;
  if (Values.Get('session', '') <> ActiveSession.Id) or
    (Values.Get('revision', -1) <> ActiveSession.Version) or (Values.Get('page', 0) <> FViewer.Page) then
  begin
    RefreshFillPanel;
    raise EPdf.Create('The document or page changed. Select the item again.');
  end;
  Id := Values.Get('id', '');
  if Operation = 'flatten' then
  begin
    Data := Command('fill_sign_flatten', nil);
    try Count := TJSONObject(Data).Integers['flattened']; finally Data.Free; end;
    SyncView;
    FView.PendingFillLock := False;
    if Count = 0 then FFillPanel.Status('No visible Fill & Sign items to flatten.')
    else FFillPanel.Status(Format('Flattened %d Fill & Sign items. Other comments and form fields remain editable. Undo is available.', [Count]));
    Exit;
  end;
  if Operation <> 'select' then
  begin
    Params := TJSONObject(Values.Clone);
    Params.Delete('session');
    Params.Delete('revision');
    Apply('fill_sign_' + Operation, Params);
    FFillPanel.Status('Item updated. Undo is available.');
  end;
  FFillPanel.SelectItem(Id);
  if (Operation = 'select') or (Operation = 'move') or (Operation = 'edit') then
  begin
    FreeAndNil(FFillDraft);
    FViewer.Mode := 'select';
    for Mark in FillMarksOnPage(ActiveSession.Doc, FViewer.Page) do
      if (Mark.Id = Id) and not Mark.Locked then
      begin
        FViewer.SelectFillMark(FViewer.Page, Id, Mark.Box);
        Break;
      end;
    UpdateCommands;
  end;
end;

procedure TMainWindow.BeginFillAction(CommandAction: TDesktopAction);
var
  Draft: TJSONObject;
  Kind, Slot: string;
  Outcome: Integer;
begin
  FToolsShown := True;
  FToolGroup := Ord(daTypedSignature);
  PopulateTools;
  ChangeVisibility;
  RefreshFillPanel;
  case CommandAction of
    daFillLock:
      begin
        Apply('fill_sign_flatten');
        FView.PendingFillLock := False;
        Exit;
      end;
    daFillPreferences, daFillMove:
      begin
        FFillPanel.FocusText;
        Exit;
      end;
  end;
  Draft := nil;
  try
    case CommandAction of
      daTypedSignature, daFillInitials:
        begin
          if CommandAction = daFillInitials then Kind := 'initials' else Kind := 'signature';
          Slot := 'fill_saved_' + Kind;
          Outcome := PrepareSignature(Self, CommandAction = daFillInitials, FSettings.Data.Find(Slot), FTheme, Draft);
          if Outcome = mrAbort then
          begin
            FSettings.Data.Delete(Slot);
            FSettings.Save;
          end;
          if Outcome <> mrOk then Exit;
          if Draft.Get('remember', False) then
          begin
            FSettings.Data.Objects[Slot] := TJSONObject(Draft.Clone);
            FSettings.Save;
          end;
          Draft.Delete('remember');
        end;
      daFillText: Kind := 'text';
      daFillDate: Kind := 'date';
      daFillCheck: Kind := 'check';
      daFillCross: Kind := 'cross';
      daFillDot: Kind := 'dot';
      daFillLine: Kind := 'line';
      else Exit;
    end;
    if Draft = nil then
      try
        Draft := FFillPanel.Draft(Kind);
      except
        on E: EPdf do
        begin
          FFillPanel.Status(E.Message);
          FFillPanel.FocusText;
          Exit;
        end;
      end;
    Draft.Add('type', Kind);
    Draft.Add('author', FSettings.Data.Get('comment_author', ''));
    FFillDraft.Free;
    FFillDraft := Draft;
    Draft := nil;
    FOrganizing := False;
    FViewer.Mode := 'fill-sign';
    ChangeVisibility;
    UpdateCommands;
    if FViewer.CanFocus then FViewer.SetFocus;
    FFillPanel.Status('Click the page or press Enter to place the item. Escape or Cancel placement stops placement.');
    UpdateStatus('Click the page or press Enter to place the item');
  finally
    Draft.Free;
  end;
end;

procedure TMainWindow.PlaceFill(Page: Integer; const Point: TPoint);
var
  Draft: TJSONObject;
  Data: TJSONData;
  Kind, Id: string;
  X, Y, DisplayX, DisplayY: Double;
  Mark: TPlacedFillMark;
  SaveOffer: Boolean;
begin
  if (FFillDraft = nil) or (FView = nil) then Exit;
  Kind := FFillDraft.Strings['type'];
  FViewer.PointToPdf(Page, Point, X, Y);
  MapPoint(ActiveSession.Doc.DisplayMatrix(Page), X, Y, DisplayX, DisplayY);
  try
    if (Kind = 'text') or (Kind = 'date') then
    begin
      Draft := FFillPanel.Draft(Kind);
      Draft.Add('type', Kind);
      Draft.Add('author', FFillDraft.Get('author', ''));
    end
    else Draft := TJSONObject(FFillDraft.Clone);
    Draft.Add('page', Page);
    Draft.Add('at', TJSONArray.Create([DisplayX, DisplayY]));
    Data := Command('fill_sign_add', Draft);
  except
    on E: EPdf do
    begin
      FFillPanel.Status(E.Message);
      Exit;
    end;
  end;
  try
    Id := TJSONObject(Data).Strings['id'];
  finally
    Data.Free;
  end;
  SyncView;
  SaveOffer := (Kind = 'signature') or (Kind = 'initials');
  if SaveOffer then
  begin
    FView.PendingFillLock := True;
    FreeAndNil(FFillDraft);
    FViewer.Mode := 'select';
  end;
  for Mark in FillMarksOnPage(ActiveSession.Doc, Page) do
    if Mark.Id = Id then
    begin
      FViewer.SelectFillMark(Page, Id, Mark.Box);
      Break;
    end;
  UpdateCommands;
  FFillPanel.Status('Placed ' + Kind + '. Select the item below to edit, lock or delete it.');
  if SaveOffer then UpdateStatus('Placed ' + Kind + '. You can lock it into the page when you save.')
  else UpdateStatus('Placed ' + Kind + '. Click again to place another, or press Escape.');
end;

procedure TMainWindow.ViewerArtworkMenu(Sender: TObject; const Point: TPoint);
const
  Labels: array[TArtworkMenuAction] of string = ('Move or resize…', 'Rotate clockwise',
    'Rotate by angle…', 'Flip horizontally', 'Flip vertically', 'Replace image…', 'Crop artwork…',
    'Remove crop', 'Ungroup artwork',
    'Save image as…', 'Bring to front', 'Bring forward', 'Send backward', 'Send to back', 'Delete artwork');
var
  Page: Integer;
  Art: TArtwork;
  Choice: TArtworkMenuAction;
  Item: TMenuItem;
begin
  if not FViewer.SelectedArtwork(Page, Art) then Exit;
  FArtworkMenu.Items.Clear;
  for Choice := Low(TArtworkMenuAction) to High(TArtworkMenuAction) do
  begin
    if Choice in [amReplace, amTop, amDelete] then MakeMenuItem(FArtworkMenu, FArtworkMenu.Items, '-');
    Item := MakeMenuItem(FArtworkMenu, FArtworkMenu.Items, Labels[Choice]);
    Item.Tag := Ord(Choice);
    Item.Enabled := not (Art.IsForm and (Choice in [amReplace, amExport]));
    if Choice = amRemoveCrop then Item.Enabled := Art.Cropped;
    if Choice = amUngroup then Item.Enabled := Art.IsForm and not Art.Cropped;
    if Choice = amExport then
      Item.Enabled := Item.Enabled and (pcCopy in ActiveSession.Doc.Access.Allowed);
    Item.OnClick := @ArtworkMenuAction;
  end;
  FArtworkMenu.PopUp(Point.X, Point.Y);
end;

procedure TMainWindow.ArtworkMenuAction(Sender: TObject);
const
  Operations: array[TArtworkMenuAction] of string = ('move', 'rotate', 'rotate_by', 'flip_horizontal',
    'flip_vertical', 'replace', 'crop', 'remove_crop', 'ungroup', '', 'bring_to_front', 'bring_forward', 'send_backward',
    'send_to_back', 'delete');
  RasterFilter = 'Images|*.png;*.jpg;*.jpeg;*.tif;*.tiff;*.bmp|All files|*.*';
var
  Choice: TArtworkMenuAction;
  Page: Integer;
  Art, NewArt: TArtwork;
  P: TJSONObject;
  ResultData: TJSONData;
  R: TPdfRect;
  Inputs: TDialogFields;
  Operation, Path: string;
begin
  if not FViewer.SelectedArtwork(Page, Art) then Exit;
  Choice := TArtworkMenuAction(TComponent(Sender).Tag);
  Operation := Operations[Choice];
  try
    if Choice = amExport then
    begin
      if not PickSave('image-' + IntToStr(Art.Number), 'Raster images|*.png;*.jpg', '', Path) then Exit;
      ResultData := Command('image_save', TJSONObject.Create(['page', Page, 'image', Art.Number, 'path', Path]));
      try
        UpdateStatus('Saved ' + ExtractFileName(TJSONObject(ResultData).Strings['path']));
      finally
        ResultData.Free;
      end;
      Exit;
    end;
    P := TJSONObject.Create(['page', Page, 'image', Art.Number, 'action', Operation,
      'generation', ActiveSession.Version]);
    try
      case Choice of
        amMove, amCrop:
          begin
            R := Art.Bounds;
            if (Choice = amCrop) and HasArea(Art.Visible) then R := Art.Visible;
            R := MapBox(ActiveSession.Doc.DisplayMatrix(Page), R);
            Inputs := TDialogFields.Create(Field('Left', FloatToStr(R.Left)),
              Field('Top', FloatToStr(R.Bottom)), Field('Right', FloatToStr(R.Right)),
              Field('Bottom', FloatToStr(R.Top)));
            if not EditFields(Self, TMenuItem(Sender).Caption, Inputs, 'Apply') then Exit;
            P.Add('rect', TJSONArray.Create([NumberField(Inputs[0].Value, 'Left'), NumberField(Inputs[1].Value, 'Top'),
              NumberField(Inputs[2].Value, 'Right'), NumberField(Inputs[3].Value, 'Bottom')]));
          end;
        amRotateAngle:
          begin
            Inputs := TDialogFields.Create(Field('Clockwise angle in degrees', '90'));
            if not EditFields(Self, 'Rotate artwork', Inputs, 'Rotate') then Exit;
            P.Add('degrees', NumberField(Inputs[0].Value, 'Angle'));
          end;
        amReplace:
          begin
            if not PickAny(RasterFilter, Path) then Exit;
            P.Add('path', Path);
          end;
      end;
      FCommands.Execute('image_edit', P).Free;
    finally
      P.Free;
    end;
    SyncView;
    if not (Choice in [amTop, amUp, amDown, amBottom, amDelete, amUngroup]) then
      for NewArt in ActiveSession.Doc.Artwork(Page) do
        if NewArt.Number = Art.Number then
        begin
          FViewer.SelectArtwork(Page, NewArt);
          Break;
        end;
  except
    on E: Exception do ShowError(E.Message);
  end;
end;

function TMainWindow.EditBox(const Title: string; var Box: TPdfRect): Boolean;
var
  Fields: TDialogFields;
begin
  Fields := TDialogFields.Create(Field('Left, PDF points', FloatToStr(Box.Left)),
    Field('Bottom, PDF points', FloatToStr(Box.Bottom)), Field('Right, PDF points', FloatToStr(Box.Right)),
    Field('Top, PDF points', FloatToStr(Box.Top)));
  Result := EditFields(Self, Title, Fields, 'Apply');
  if not Result then Exit;
  Box.Left := NumberField(Fields[0].Value, 'Left');
  Box.Bottom := NumberField(Fields[1].Value, 'Bottom');
  Box.Right := NumberField(Fields[2].Value, 'Right');
  Box.Top := NumberField(Fields[3].Value, 'Top');
end;

procedure TMainWindow.EditContent(CommandAction: TDesktopAction);
const
  ImageFilter = 'Images|*.png;*.jpg;*.jpeg;*.tif;*.tiff;*.bmp|All files|*.*';
var
  Inputs: TDialogFields;
  S: TPdfSession;
  Path, Value, Mode: string;
  Bounds: TPdfRect;
  P, I, N, Index: Integer;
  Items: TTextObjects;
  Choices: TStringArray;
  Data: TJSONData;
  Params: TJSONObject;
begin
  S := ActiveSession;
  P := FViewer.Page;
  case CommandAction of
    daFromText:
      begin
        Inputs := TDialogFields.Create(Field('Text', ''));
        if EditFields(Self, 'Create PDF from text', Inputs, 'Create') then
          Apply('doc_create', TJSONObject.Create(['from', 'text', 'text', Inputs[0].Value]));
      end;
    daFromClipboard: Apply('doc_create', TJSONObject.Create(['from', 'text', 'text', Clipboard.AsText]));
    daFromImage:
      if PickAny(ImageFilter, Path) then
        Apply('doc_create', TJSONObject.Create(['from', 'image', 'path', Path]));
    daAddText:
      begin
        Bounds := S.Doc.PageBounds(P);
        Inputs := TDialogFields.Create(Field('Text', ''),
          Field('Left, PDF points', FloatToStr(Bounds.Left + 36)),
          Field('Baseline, PDF points', FloatToStr(Bounds.Bottom + 72)), Field('Font size', '14'));
        if EditFields(Self, ActionLabels[CommandAction], Inputs, 'Place') then
          Apply('page_add_text', TJSONObject.Create(['page', P, 'text', Inputs[0].Value,
            'x', NumberField(Inputs[1].Value, 'Left'), 'y', NumberField(Inputs[2].Value, 'Baseline'),
            'size', NumberField(Inputs[3].Value, 'Font size')]));
      end;
    daEditText:
      begin
        Items := PageTextObjects(S.Doc, P, True);
        if Length(Items) = 0 then raise EPdf.Create('This page has no editable text objects');
        N := Min(Length(Items), 10000);
        SetLength(Choices, N);
        for I := 0 to N - 1 do Choices[I] := IntToStr(I + 1) + '  ' +
          StringReplace(Copy(Items[I].Content, 1, 240), #10, ' ', [rfReplaceAll]);
        if not ChooseValue(Self, 'Edit existing text', 'Text object', Choices[0], Choices, False, Value) then Exit;
        Index := RequireInt(Copy(Value, 1, Pos(' ', Value) - 1), 'Text object', 1, N) - 1;
        BeginInlineText(P, Items[Index].Number);
      end;
    daCrop, daAddImage, daAddLink:
      begin
        Bounds := S.Doc.PageBounds(P);
        if CommandAction = daCrop then
        begin
          if not ChooseValue(Self, 'Crop pages', 'Crop action', 'Set crop box',
            TStringArray.Create('Set crop box', 'Reset to media box'), False, Mode) then Exit;
          if Mode = 'Reset to media box' then
          begin
            Apply('page_crop', TJSONObject.Create(['pages', PageJson(PagesToEdit), 'reset', True]));
            Exit;
          end;
        end;
        if (CommandAction = daAddImage) and not PickAny(ImageFilter, Path) then Exit;
        if not EditBox(ActionLabels[CommandAction], Bounds) then Exit;
        case CommandAction of
          daCrop:
            Apply('page_crop', TJSONObject.Create(['pages', PageJson(PagesToEdit), 'rect', JsonRect(Bounds)]));
          daAddImage:
            Apply('page_add_image', TJSONObject.Create(['page', P, 'path', Path, 'rect', JsonRect(Bounds)]));
          daAddLink:
            begin
              Inputs := TDialogFields.Create(Field('Destination page or HTTP(S) address', IntToStr(P)));
              if not EditFields(Self, 'Create link', Inputs, 'Add link') then Exit;
              Params := TJSONObject.Create(['page', P, 'rect', JsonRect(Bounds)]);
              if TryStrToInt(Inputs[0].Value, N) then Params.Add('to_page', N)
              else Params.Add('url', Inputs[0].Value);
              Apply('page_add_link', Params);
            end;
        end;
      end;
    daFlatten:
      if MessageDlg('Make the annotations and form widgets on the selected pages permanent?',
        mtConfirmation, [mbYes, mbNo], 0) = mrYes then
        Apply('page_flatten_annotations', TJSONObject.Create(['pages', PageJson(PagesToEdit)]));
    daDecorate:
      begin
        if not ChooseValue(Self, 'Page decorations', 'Decoration type', 'watermark',
          TStringArray.Create('header', 'footer', 'watermark', 'background', 'bates'), False, Mode) then Exit;
        Inputs := TDialogFields.Create(Field('Text or Bates prefix. Tokens are {page}, {pages}, and {date}.', ''),
          Field('Pages', 'all'), Field('Color, #RRGGBB', '#273B51'), Field('Opacity or remove', '0.45'),
          Field('Font size', '12'));
        if not EditFields(Self, 'Page decorations', Inputs, 'Apply') then Exit;
        if SameText(Inputs[3].Value, 'remove') then
          Apply('doc_decorate', TJSONObject.Create(['kind', Mode, 'pages', Inputs[1].Value, 'remove', True]))
        else
          Apply('doc_decorate', TJSONObject.Create(['kind', Mode, 'text', Inputs[0].Value,
            'pages', Inputs[1].Value, 'color', Inputs[2].Value,
            'opacity', NumberField(Inputs[3].Value, 'Opacity'), 'size', NumberField(Inputs[4].Value, 'Size')]));
      end;
    daReduce:
      begin
        Data := Command('doc_reduce', nil);
        try
          SyncView;
          Params := TJSONObject(Data);
          if Params.Get('reduced', False) then UpdateStatus(Format('Reduced from %d to %d bytes',
            [Params.Get('original_size', 0), Params.Get('output_size', 0)]))
          else UpdateStatus('Lossless compression did not reduce this PDF');
        finally
          Data.Free;
        end;
      end;
  end;
end;

procedure TMainWindow.EditStructure(CommandAction: TDesktopAction);
var
  S: TPdfSession;
  Inputs: TDialogFields;
  Info: TJSONData;
  Choices: TStringArray;
  Figures: TJSONArray;
  Figure: TJSONObject;
  I, P: Integer;
  Decorative: Boolean;
  Path, BookmarkTitle, Options, Choice, Alt, Rule, Value: string;
begin
  S := ActiveSession;
  P := FViewer.Page;
  I := 0;
  if (FInspectorActive = FOutlineTab) and (FBookmarkTree.Selected <> nil) then
    I := Integer(PtrUInt(FBookmarkTree.Selected.Data));
  case CommandAction of
    daAddBookmark:
      begin
        Inputs := TDialogFields.Create(Field('Title', 'Page ' + S.Doc.PageLabel(P)),
          Field('Destination page', IntToStr(P)), Field('Parent bookmark index (0 for root)', IntToStr(I)));
        if EditFields(Self, 'Add bookmark', Inputs, 'Add') then
        begin
          Apply('bookmark_add', TJSONObject.Create(['title', Inputs[0].Value,
            'page', RequireInt(Inputs[1].Value, 'Page', 1, S.Doc.PageCount),
            'parent', RequireInt(Inputs[2].Value, 'Parent', 0, 30000)]));
          ShowInspector(isBookmarks);
        end;
      end;
    daEditBookmark, daDeleteBookmark:
      begin
        if (I < 1) or (I > Length(FBookmarks)) then raise EPdf.Create('Select a bookmark in the Inspector');
        BookmarkTitle := FBookmarks[I - 1].Title;
        if CommandAction = daEditBookmark then
        begin
          Inputs := TDialogFields.Create(Field('Title', BookmarkTitle),
            Field('Destination page', IntToStr(Max(1, FBookmarks[I - 1].Page))));
          if EditFields(Self, 'Edit bookmark', Inputs, 'Apply') then
            Apply('bookmark_edit', TJSONObject.Create(['index', I, 'title', Inputs[0].Value,
              'page', RequireInt(Inputs[1].Value, 'Page', 1, S.Doc.PageCount)]));
        end
        else if MessageDlg('Delete this bookmark and its children?', mtConfirmation, [mbYes, mbNo], 0) = mrYes then
          Apply('bookmark_delete', TJSONObject.Create(['index', I]));
      end;
    daAddAttachment:
      if PickAny('All files|*.*', Path) then
      begin
        Apply('attachment_add', TJSONObject.Create(['path', Path]));
        ShowInspector(isAttachments);
      end;
    daDeleteAttachment:
      begin
        I := FAttachments.ItemIndex;
        if (FInspectorActive <> FAttachmentTab) or (I < 0) or (I > High(FAttachmentItems)) then
          raise EPdf.Create('Select an attachment in the Inspector');
        if MessageDlg('Remove the selected attachment?', mtConfirmation, [mbYes, mbNo], 0) = mrYes then
          Apply('attachment_delete', TJSONObject.Create(['name', FAttachmentItems[I]]));
      end;
    daLanguage:
      begin
        Info := Command('accessibility_check', nil);
        try
          Inputs := TDialogFields.Create(Field('Language tag', TJSONObject(Info).Get('language', '')));
        finally
          Info.Free;
        end;
        if EditFields(Self, 'Set document language', Inputs, 'Apply') then
          Apply('doc_set_language', TJSONObject.Create(['language', Inputs[0].Value]));
      end;
    daA11y:
      repeat
        Info := Command('accessibility_check', TJSONObject.Create(['doc', S.Number]));
        try
          if not ChooseAccessibilityFix(Self, TJSONObject(Info), pcModify in S.Doc.Access.Allowed, Rule) then Exit;
          Value := '';
          case Rule of
            'primary-language':
              begin
                Inputs := TDialogFields.Create(Field('Language tag', TJSONObject(Info).Get('language', '')));
                if not EditFields(Self, 'Set document language', Inputs, 'Apply') then Continue;
                Value := Inputs[0].Value;
              end;
            'title':
              begin
                Value := TJSONObject(Info).Get('title', '');
                if Trim(Value) = '' then Value := ChangeFileExt(S.Title, '');
                Inputs := TDialogFields.Create(Field('Document title', Value));
                if not EditFields(Self, 'Set document title', Inputs, 'Apply') then Continue;
                Value := Inputs[0].Value;
              end;
          end;
          if Rule = 'form-tags' then Apply('accessibility_autotag_form_fields', TJSONObject.Create(['doc', S.Number]))
          else Apply('accessibility_fix', TJSONObject.Create(['doc', S.Number, 'rule', Rule, 'value', Value]));
        finally
          Info.Free;
        end;
      until False;
    daA11yAlt:
      begin
        Info := Command('accessibility_figures', nil);
        try
          Figures := TJSONObject(Info).Arrays['figures'];
          if Figures.Count = 0 then raise EPdf.Create('This document has no editable tagged figures');
          SetLength(Choices, Figures.Count);
          for I := 0 to High(Choices) do
          begin
            P := Figures.Objects[I].Get('page', 0);
            Choices[I] := Format('Figure %d', [I + 1]);
            if P > 0 then Choices[I] := Choices[I] + UTF8String(' · Page ') + S.Doc.PageLabel(P);
          end;
          if not ChooseValue(Self, 'Set alternate text', 'Tagged figure', Choices[0], Choices, False, Choice) then Exit;
          I := 0;
          while (I < Length(Choices)) and (Choices[I] <> Choice) do Inc(I);
          if I = Length(Choices) then raise EPdf.Create('Choose a tagged figure');
          Figure := Figures.Objects[I];
          Alt := '';
          if Figure.Find('alt').JSONType = jtString then Alt := Figure.Strings['alt'];
          P := Figure.Get('page', 0);
          if P > 0 then ViewerNavigate(Self, P);
          if EditLongText(Self, 'Set alternate text', 'Alternate text for ' + Choice, Alt, @Decorative) then
            Apply('accessibility_set_alt', TJSONObject.Create(['doc', S.Number, 'figure', Figure.Integers['figure'],
              'alt', Alt, 'decorative', Decorative]));
        finally
          Info.Free;
        end;
      end;
    daSanitize:
      begin
        Inputs := TDialogFields.Create(Field('Remove categories', 'metadata, attachments, actions'));
        if not EditFields(Self, 'Remove metadata and actions', Inputs, 'Remove') then Exit;
        Options := ',' + StringReplace(LowerCase(Inputs[0].Value), ' ', '', [rfReplaceAll]) + ',';
        Apply('doc_sanitize', TJSONObject.Create(['metadata', Pos(',metadata,', Options) > 0,
          'attachments', Pos(',attachments,', Options) > 0, 'actions', Pos(',actions,', Options) > 0]));
      end;
  end;
end;

procedure TMainWindow.CompareFiles;
var
  PriorSession, Older, Newer, Target: TPdfSession;
  OlderDetached, NewerDetached: Boolean;
  OlderSource, NewerSource: TComparisonSource;
  Pages: string;
  OutputPdf: TBytes;
  CommentCount, FirstMarkedPage: Integer;

  function OpenComparisonSource(const Source: TComparisonSource; out Session: TPdfSession;
    out Detached: Boolean): Boolean;
  var
    Password: string;
    Data: TBytes;
  begin
    Result := False;
    Session := Source.Session;
    Detached := False;
    if Session = nil then Session := FWorkspace.FindPath(Source.Path);
    Detached := Session = nil;
    if Detached then
    begin
      Data := ReadBytes(Source.Path);
      Password := '';
      repeat
        try
          Session := TPdfSession.Create(Data, Password, Source.Path);
        except
          on E: EPdfPassword do
            if not PasswordDialog(Self, 'Unlock comparison PDF', Password) then Exit;
        end;
      until Session <> nil;
    end;
    Result := True;
  end;

begin
  PriorSession := ActiveSession;
  if not ChooseComparisonSources(Self, FWorkspace, FTheme, OlderSource, NewerSource, Pages) then Exit;
  Older := nil;
  Newer := nil;
  OlderDetached := False;
  NewerDetached := False;
  try
    if not OpenComparisonSource(OlderSource, Older, OlderDetached) then Exit;
    Older.Doc.Require(pcCopy);
    if not OpenComparisonSource(NewerSource, Newer, NewerDetached) then Exit;
    Newer.Doc.Require(pcCopy);
    case CompareDocuments(Self, Older, Newer, Pages, OutputPdf, CommentCount, FirstMarkedPage) of
      coClosed: Exit;
      coPdfReport:
        begin
          Target := FWorkspace.Add(OutputPdf, '', '', 'Compare Report.pdf');
          AddView(Target, FDefaultLayout);
          SyncView;
          Exit;
        end;
    end;
    Target := Newer;
    if NewerDetached then Target := FWorkspace.Add(Newer.SavedBytes, Newer.Doc.Password, Newer.Path);
    try
      Target.Change('Mark differences', OutputPdf);
    except
      if NewerDetached then
      begin
        FWorkspace.Close(Target, True);
        FWorkspace.Active := PriorSession;
      end;
      raise;
    end;
    AddView(Target, FDefaultLayout).Page := FirstMarkedPage;
    FWorkspace.Active := Target;
    RecordRecent(Target.Path);
    SyncView;
    FViewer.Page := FirstMarkedPage;
    ShowInspector(isComments);
    UpdateStatus(Format('Marked %d differences', [CommentCount]));
  finally
    if NewerDetached then Newer.Free;
    if OlderDetached then Older.Free;
  end;
end;

procedure TMainWindow.PrintActive(Page: Integer; const Area: TPdfRect);
var
  S: TPdfSession;
  Selection: TIntArray;
  Config: TPrintConfig;
  Destination: TPrintDestination;
  Device, PrintDevice: HDC;
  AsImage: Boolean;
  Path, Paper, Orientation: string;
  Params: TJSONObject;
  Report: TJSONData;
begin
  S := ActiveSession;
  S.Doc.Require(pcPrint);
  if Page > 0 then Selection := TIntArray.Create(Page)
  else
  begin
    Page := FViewer.Page;
    if FOrganizing then Selection := FGrid.SelectedPages
    else if FInspectorShown and (FInspectorActive = FPageTab) then Selection := FThumbs.SelectedPages;
    if not FOrganizing and (Length(Selection) = 1) then Selection := nil;
  end;
  Destination := ConfigurePrint(Self, S, Page, Selection, FSettings.Data, FTheme, Area,
    Config, Paper, Orientation, AsImage, Device);
  try
    SaveSettings;
    if Destination = pdCancel then Exit;
    if Destination = pdPdf then
    begin
      if not PickSave(ChangeFileExt(S.Title, '') + '_Print.pdf', 'PDF documents|*.pdf', 'pdf', Path) then Exit;
      Params := PrintArguments(Config, Paper, Orientation, AsImage);
      Params.Add('out', Path);
      Report := ExportWithProgress(Self, S, 'Save print-ready PDF', 'Preparing print sheets…',
        'doc_print', Params, FTheme);
      try
        if Report <> nil then UpdateStatus('Saved ' + ExtractFileName(Path));
      finally
        Report.Free;
      end;
      Exit;
    end;
    PrintDevice := Device;
    Device := 0;
    SendToPrinter(Self, S, PrintDevice, Config);
    UpdateStatus('Print job submitted');
  finally
    if Device <> 0 then DeleteDC(Device);
  end;
end;

procedure TMainWindow.PrintAreaDialog;
var
  Page: Integer;
  Area: TPdfRect;
  Size: TPageSize;
  Fields: TDialogFields;
begin
  Page := FViewer.Page;
  Size := ActiveSession.Doc.PageSize(Page);
  Fields := TDialogFields.Create(Field('Left, points from left', '0'),
    Field('Top, points from top', '0'), Field('Width, points', FloatToStr(Size.Width)),
    Field('Height, points', FloatToStr(Size.Height)));
  if not EditFields(Self, 'Print selected area', Fields, 'Preview') then Exit;
  Area.Left := NumberField(Fields[0].Value, 'Left');
  Area.Bottom := NumberField(Fields[1].Value, 'Top');
  Area.Right := Area.Left + NumberField(Fields[2].Value, 'Width');
  Area.Top := Area.Bottom + NumberField(Fields[3].Value, 'Height');
  if not HasArea(Area) or (Area.Left < 0) or (Area.Bottom < 0) or
    (Area.Right > Size.Width + 0.001) or (Area.Top > Size.Height + 0.001) then
    raise EPdf.Create('The print area must fit inside the page');
  Area.Right := Min(Area.Right, Size.Width);
  Area.Top := Min(Area.Top, Size.Height);
  FViewer.Mode := 'select';
  ChangeVisibility;
  PrintActive(Page, Area);
end;

procedure TMainWindow.EditSignature(CommandAction: TDesktopAction; const FieldName: string);
var
  Path, Id, Source, Selection, Reason, Password, Output: string;
  Fields: TDialogFields;
  Report: TJSONData;
  Identities: TJSONArray;
  Labels: TStringArray;
  I: Integer;
  Args: TJSONObject;
begin
  if CommandAction = daVerifySignatures then
  begin
    Report := Command('sign_validate', nil);
    try
      if Report.Count = 0 then UpdateStatus('This PDF has no digital signatures')
      else ShowReport(Self, 'Digital signatures', Report);
    finally
      Report.Free;
    end;
    Exit;
  end;
  if not ChooseValue(Self, 'Sign with certificate', 'Digital ID source', 'Certificate file',
    TStringArray.Create('Certificate file', 'Windows Personal certificate store'), False, Source) then Exit;
  Password := '';
  if Source = 'Certificate file' then
  begin
    if not PickAny('PKCS #12 certificate|*.pfx;*.p12', Path) then Exit;
    Id := Path;
    Fields := TDialogFields.Create(Field('Certificate password', '', True), Field('Signing reason', ''));
    if not EditFields(Self, 'Sign with certificate', Fields, 'Continue') then Exit;
    Password := Fields[0].Value;
    Reason := Fields[1].Value;
  end
  else
  begin
    Report := Command('sign_windows_ids', nil);
    try
      Identities := TJSONObject(Report).Arrays['identities'];
      if Identities.Count = 0 then raise EPdf.Create('The Personal certificate store has no usable signing identities');
      SetLength(Labels, Identities.Count);
      for I := 0 to Identities.Count - 1 do
        Labels[I] := Format('%s (%s)', [Identities.Objects[I].Strings['name'],
          Copy(Identities.Objects[I].Strings['fingerprint'], 1, 16)]);
      if not ChooseValue(Self, 'Sign with certificate', 'Windows signing identity', Labels[0], Labels, False, Selection) then Exit;
      I := 0;
      while (I < Length(Labels)) and (Labels[I] <> Selection) do Inc(I);
      if I = Length(Labels) then raise EPdf.Create('Select a Windows signing identity');
      Id := Identities.Objects[I].Strings['id'];
    finally
      Report.Free;
    end;
    Fields := TDialogFields.Create(Field('Signing reason', ''));
    if not EditFields(Self, 'Sign with certificate', Fields, 'Continue') then Exit;
    Reason := Fields[0].Value;
  end;
  if not PickSave(ChangeFileExt(ActiveSession.Title, '_signed.pdf'), 'PDF files|*.pdf', 'pdf', Output) then Exit;
  Args := TJSONObject.Create(['id', Id, 'reason', Reason, 'page', FViewer.Page, 'out', Output]);
  if Password <> '' then Args.Add('password', Password);
  if FieldName <> '' then Args.Add('field', FieldName);
  Apply('sign_document', Args);
  UpdateStatus('Saved a signed revision');
end;

procedure TMainWindow.EditFormDefinition(CommandAction: TDesktopAction);
const
  DataFilter = 'Form data|*.xfdf;*.fdf;*.xml;*.xdp;*.csv;*.txt;*.tsv;*.json|All files|*.*';
var
  Path, Kind, OptionText, S: string;
  Fields: TDialogFields;
  A: TJSONArray;
  R: TPdfRect;
  P, I: Integer;
  Selected: TFormField;
  Args: TJSONObject;
  Info: TJSONData;
  Formats: TStringArray;

begin
  case CommandAction of
    daFormProperties, daFormDelete:
      begin
        I := FFields.ItemIndex;
        if (FInspectorActive <> FFormTab) or (I < 0) or (I > High(FFormItems)) then
          raise EPdf.Create('Select a field in the Fields panel');
        Selected := FFormItems[I];
        if CommandAction = daFormDelete then
        begin
          if MessageDlg('Delete the field ' + Selected.Name + ' and its widgets?', mtConfirmation,
            [mbYes, mbNo], 0) = mrYes then Apply('form_delete_field', TJSONObject.Create(['field', Selected.Name]));
          Exit;
        end;
        Info := Command('form_properties', TJSONObject.Create(['field', Selected.Name]));
        try
          if not FormFieldPropertiesDialog(Self, Selected, TJSONObject(Info), Args) then Exit;
        finally
          Info.Free;
        end;
        try
          if Args.Count = 0 then Exit;
          Args.Add('field', Selected.Name);
          FCommands.Execute('form_set_props', Args).Free;
          SyncView;
        finally
          Args.Free;
        end;
      end;
    daFormTabOrder:
      if ChooseValue(Self, 'Field tab order', 'Order for selected pages', 'row',
        TStringArray.Create('row', 'column', 'structure', 'annotations'), False, Kind) then
        Apply('form_tab_order', TJSONObject.Create(['pages', PageJson(PagesToEdit), 'order', Kind]));
    daFormImport:
      if PickAny(DataFilter, Path) then
      begin
        if SameText(ExtractFileExt(Path), '.json') then Apply('form_import_data', TJSONObject.Create(['path', Path]))
        else
        begin
          Info := Command('doc_import_data', TJSONObject.Create(['path', Path]));
          try
            SyncView;
            if TJSONObject(Info).Get('xfa_data', False) then
              UpdateStatus('XFA data updated. Open the saved PDF in an XFA viewer to see the new layout.');
          finally
            Info.Free;
          end;
        end;
      end;
    daFormExport:
      begin
        if ActiveSession.Doc.FormType in [2, 3] then Formats := TStringArray.Create('xml', 'xdp')
        else Formats := TStringArray.Create('xfdf', 'fdf', 'xml', 'csv', 'txt', 'json');
        if ChooseValue(Self, 'Export form data', 'File format', Formats[0], Formats, False, Kind) and
          PickSave(ChangeFileExt(ActiveSession.Title, '.' + Kind), UpperCase(Kind) + ' files|*.' + Kind, Kind, Path) then
        begin
          if Kind = 'json' then Apply('form_export_data', TJSONObject.Create(['out', Path]))
          else
          begin
            Info := Command('doc_export_data', TJSONObject.Create(['path', Path, 'what', 'fields']));
            try
              if TJSONObject(Info).Arrays['export_repairs'].Count > 0 then ShowReport(Self, 'Data export details', Info);
            finally
              Info.Free;
            end;
          end;
        end;
      end;
    daFormCreate:
      begin
        if not ChooseValue(Self, 'Create form field', 'Field type', 'text',
          TStringArray.Create('text', 'checkbox', 'radio', 'combo', 'list', 'reset-button', 'signature'),
          False, Kind) then Exit;
        Fields := TDialogFields.Create(Field('Field name', ''), Field('Label', ''), Field('Initial value', ''));
        if (Kind = 'radio') or (Kind = 'combo') or (Kind = 'list') then
        begin
          SetLength(Fields, 4);
          Fields[3] := Field('Options, separated by commas', '');
        end;
        if not EditFields(Self, 'Create form field', Fields, 'Place') then Exit;
        P := FViewer.Page;
        R := ActiveSession.Doc.PageBounds(P);
        R.Left := R.Left + 36;
        R.Top := R.Top - 36;
        R.Right := Min(R.Right, R.Left + 180);
        R.Bottom := Max(R.Bottom, R.Top - 23);
        if not EditBox('Field rectangle', R) then Exit;
        A := TJSONArray.Create;
        if Length(Fields) > 3 then
        begin
          OptionText := Fields[3].Value;
          for S in OptionText.Split([',']) do A.Add(Trim(S));
        end;
        Apply('form_create', TJSONObject.Create(['type', Kind, 'name', Fields[0].Value,
          'label', Fields[1].Value, 'value', Fields[2].Value, 'page', P,
          'rect', JsonRect(R), 'options', A]));
        ShowInspector(isFields);
      end;
  end;
end;
