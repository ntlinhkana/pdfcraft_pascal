unit pcinitialview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fpjson, pcbase, pcdocument;

function ReadInitialView(Doc: TPdfDocument): TJSONObject;
function UpdateInitialView(Doc: TPdfDocument; Values: TJSONObject): TBytes;

implementation

uses Math, pcqpdf, pcqpdfapi, pcpages;

const
  LayoutNames: array[0..6] of string = ('default', 'single', 'continuous', 'two_up',
    'two_up_continuous', 'two_up_cover', 'two_up_continuous_cover');
  LayoutPdf: array[0..6] of string = ('', '/SinglePage', '/OneColumn', '/TwoPageLeft',
    '/TwoColumnLeft', '/TwoPageRight', '/TwoColumnRight');
  NavigationNames: array[0..4] of string = ('page', 'bookmarks', 'pages', 'attachments', 'layers');
  NavigationPdf: array[0..4] of string = ('/UseNone', '/UseOutlines', '/UseThumbs', '/UseAttachments', '/UseOC');
  FlagNames: array[0..5] of string = ('fit_window', 'center_window', 'display_title',
    'hide_menubar', 'hide_toolbar', 'hide_window_ui');
  FlagPdf: array[0..5] of string = ('/FitWindow', '/CenterWindow', '/DisplayDocTitle',
    '/HideMenubar', '/HideToolbar', '/HideWindowUI');

function Lookup(const Values: array of string; const Name: string): Integer;
var
  I: Integer;
begin
  for I := Low(Values) to High(Values) do if Values[I] = Name then Exit(I);
  Result := -1;
end;

function ReadView(Q: TQPdf; HasPages: Boolean): TJSONObject;
var
  Root, Prefs, Dest, Zoom, Flag: TQObj;
  Mode, Kind: string;
  FullScreen: Boolean;
  I, Page: Integer;
  D: Double;
begin
  Result := TJSONObject.Create;
  try
    Root := Q.Root;
    Prefs := Q.Key(Root, '/ViewerPreferences');
    Mode := Q.NameValue(Q.Key(Root, '/PageMode'));
    FullScreen := Mode = '/FullScreen';
    if FullScreen then Mode := Q.NameValue(Q.Key(Prefs, '/NonFullScreenPageMode'));
    I := Max(0, Lookup(NavigationPdf, Mode));
    Result.Add('navigation', NavigationNames[I]);
    I := Max(0, Lookup(LayoutPdf, Q.NameValue(Q.Key(Root, '/PageLayout'))));
    Result.Add('layout', LayoutNames[I]);
    Result.Add('full_screen', FullScreen);
    for I := Low(FlagNames) to High(FlagNames) do
    begin
      Flag := Q.Key(Prefs, FlagPdf[I]);
      Result.Add(FlagNames[I], (Flag <> 0) and (qpdf_oh_is_bool(Q.Handle, Flag) <> 0) and
        (qpdf_oh_get_bool_value(Q.Handle, Flag) <> 0));
    end;
    Mode := Q.NameValue(Q.Key(Prefs, '/Direction'));
    if Mode = '/R2L' then Result.Add('binding', 'right') else Result.Add('binding', 'left');
    Result.Add('language', Q.TextValue(Q.Key(Root, '/Lang')));
    Dest := OpeningDestination(Q);
    Page := 1;
    if HasPages then Page := Max(1, PhysicalDestinationPage(Q, Dest));
    Result.Add('page', Page);
    Mode := 'default';
    Kind := Q.NameValue(Q.Item(Dest, 1));
    case Kind of
      '/Fit': Mode := 'fit_page';
      '/FitH': Mode := 'fit_width';
      '/FitV': Mode := 'fit_height';
      '/FitB', '/FitBH', '/FitBV': Mode := 'fit_visible';
      '/XYZ':
        begin
          Zoom := Q.Item(Dest, 4);
          D := Q.NumberValue(Zoom);
          if not IsNan(D) and not IsInfinite(D) and (D > 0) and (D <= 64) then
          begin
            if SameValue(D, 1) then Result.Add('magnification', 'actual')
            else Result.Add('magnification', D * 100.0);
            Exit;
          end;
        end;
    end;
    Result.Add('magnification', Mode);
  except
    Result.Free;
    raise;
  end;
end;

function ReadInitialView(Doc: TPdfDocument): TJSONObject;
var
  Q: TQPdf;
begin
  Q := Doc.OpenObjects;
  try
    Result := ReadView(Q, Doc.PageCount > 0);
  finally
    Q.Free;
  end;
end;

function UpdateInitialView(Doc: TPdfDocument; Values: TJSONObject): TBytes;
var
  Q: TQPdf;
  Root, Prefs, Arr: TQObj;
  Current: TJSONObject;
  I, Page, Nav: Integer;
  S, Mode: string;
  FullScreen, HasValue: Boolean;
  Zoom: Double;
  V: TJSONData;
  C: Char;

  function Value(const Key: string): TJSONData;
  begin
    Result := Values.Find(Key);
    if Result = nil then Result := Current.Find(Key);
  end;

  function Changed(const Key: string): Boolean;
  var
    Prior, Updated: TJSONData;
  begin
    Updated := Values.Find(Key);
    if Updated = nil then Exit(False);
    Prior := Current.Find(Key);
    if Prior = nil then Exit(True);
    if (Prior.JSONType = jtNumber) and (Updated.JSONType = jtNumber) then
      Exit(not SameValue(Prior.AsFloat, Updated.AsFloat));
    Result := Prior.AsJSON <> Updated.AsJSON;
  end;

  procedure Named(Obj: TQObj; const Key, Name: string);
  begin
    if Name = '' then Q.Remove(Obj, Key) else Q.Put(Obj, Key, Q.NewName(Name));
  end;

  procedure AddNull;
  begin
    Q.Add(Arr, qpdf_oh_new_null(Q.Handle));
  end;

begin
  Doc.Require(pcModify);
  Q := Doc.OpenObjects;
  Current := nil;
  try
    Root := Q.Root;
    Current := ReadView(Q, True);
    HasValue := False;
    for I := 0 to Values.Count - 1 do
    begin
      if Values.Names[I] = 'doc' then Continue;
      if Changed(Values.Names[I]) then
      begin
        HasValue := True;
        Break;
      end;
    end;
    if not HasValue then Exit(Doc.Bytes);
    Prefs := Q.Key(Root, '/ViewerPreferences');
    if not Q.IsDict(Prefs) then
    begin
      Prefs := Q.NewDict;
      Q.Put(Root, '/ViewerPreferences', Prefs);
    end;
    if Values.Find('layout') <> nil then
    begin
      I := Lookup(LayoutNames, Values.Strings['layout']);
      if I < 0 then raise EPdf.Create('Choose a supported initial page layout');
      Named(Root, '/PageLayout', LayoutPdf[I]);
    end;
    if (Values.Find('navigation') <> nil) or (Values.Find('full_screen') <> nil) then
    begin
      Nav := Lookup(NavigationNames, Value('navigation').AsString);
      if Nav < 0 then raise EPdf.Create('Choose a supported initial navigation panel');
      FullScreen := Value('full_screen').AsBoolean;
      if FullScreen then
      begin
        Named(Root, '/PageMode', '/FullScreen');
        Named(Prefs, '/NonFullScreenPageMode', NavigationPdf[Nav]);
      end
      else
      begin
        Named(Root, '/PageMode', NavigationPdf[Nav]);
        Q.Remove(Prefs, '/NonFullScreenPageMode');
      end;
    end;
    for I := Low(FlagNames) to High(FlagNames) do
      if Values.Find(FlagNames[I]) <> nil then
        Q.Put(Prefs, FlagPdf[I], qpdf_oh_new_bool(Q.Handle, Ord(Values.Booleans[FlagNames[I]])));
    if Values.Find('binding') <> nil then
    begin
      S := Values.Strings['binding'];
      if S = 'left' then Named(Prefs, '/Direction', '/L2R')
      else if S = 'right' then Named(Prefs, '/Direction', '/R2L')
      else raise EPdf.Create('Binding must be left or right');
    end;
    if Values.Find('language') <> nil then
    begin
      S := Trim(Values.Strings['language']);
      if Length(S) > 128 then raise EPdf.Create('The language tag is too long');
      for C in S do
        if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '-']) then raise EPdf.Create('Enter a BCP 47 language tag');
      if S = '' then Q.Remove(Root, '/Lang') else Q.Put(Root, '/Lang', Q.NewText(S));
    end;
    if Changed('page') or Changed('magnification') then
    begin
      Page := RequireInt(Value('page').AsString, 'Opening page', 1, Doc.PageCount);
      V := Value('magnification');
      Zoom := 0;
      HasValue := False;
      if V.JSONType = jtNumber then
      begin
        Zoom := V.AsFloat;
        if IsNan(Zoom) or IsInfinite(Zoom) or (Zoom < 1) or (Zoom > 6400) then
          raise EPdf.Create('Magnification must be 1–6400 percent');
        Mode := '/XYZ';
        HasValue := True;
        Zoom := Zoom / 100;
      end
      else
        case V.AsString of
          'default': Mode := '/XYZ';
          'actual': begin Mode := '/XYZ'; HasValue := True; Zoom := 1; end;
          'fit_page': Mode := '/Fit';
          'fit_width': Mode := '/FitH';
          'fit_height': Mode := '/FitV';
          'fit_visible': Mode := '/FitB';
          else raise EPdf.Create('Choose a supported initial magnification');
        end;
      Arr := Q.NewArray;
      Q.Add(Arr, Q.Page(Page));
      Q.Add(Arr, Q.NewName(Mode));
      if Mode = '/XYZ' then
      begin
        AddNull;
        AddNull;
        if HasValue then Q.Add(Arr, Q.NewNumber(Zoom)) else AddNull;
      end
      else if (Mode = '/FitH') or (Mode = '/FitV') then AddNull;
      if (Page = 1) and (V.JSONType = jtString) and (V.AsString = 'default') then
        Q.Remove(Root, '/OpenAction')
      else Q.Put(Root, '/OpenAction', Arr);
    end;
    Result := Q.Edited;
  finally
    Current.Free;
    Q.Free;
  end;
end;

end.
