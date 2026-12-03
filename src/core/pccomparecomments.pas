unit pccomparecomments;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fpjson, pcdocument;

function MarkComparisonDifferences(Doc: TPdfDocument; Report: TJSONObject;
  out Count, FirstPage: Integer; CancelEvent: THandle = 0): TBytes;

implementation

uses Windows, Math, pcbase, pcqpdf, pcqpdfapi, pcedits;

procedure CheckCancelled(Event: THandle);
begin
  if (Event <> 0) and (WaitForSingleObject(Event, 0) = WAIT_OBJECT_0) then
    raise EPdfRenderCancelled.Create('Marking differences cancelled');
end;

function ReadRect(const Coordinates: TJSONArray): TPdfRect;
begin
  Result.Left := Coordinates.Floats[0];
  Result.Bottom := Coordinates.Floats[1];
  Result.Right := Coordinates.Floats[2];
  Result.Top := Coordinates.Floats[3];
end;

function NoteBounds(Doc: TPdfDocument; Page: Integer; const Near: TPdfRect): TPdfRect;
const
  Size = 18;
var
  Bounds: TPdfRect;
begin
  Bounds := Doc.PageBounds(Page);
  Result.Left := EnsureRange(Near.Left, Bounds.Left, Max(Bounds.Left, Bounds.Right - Size));
  Result.Bottom := EnsureRange(Near.Top - Size, Bounds.Bottom, Max(Bounds.Bottom, Bounds.Top - Size));
  Result.Right := Min(Bounds.Right, Result.Left + Size);
  Result.Top := Min(Bounds.Top, Result.Bottom + Size);
end;

function ChangeText(Side: TJSONObject): string;
begin
  Result := Side.Get('text', '');
  if Side.Get('text_truncated', False) then Result := Result + UTF8String('…');
  Result := '"' + Result + '"';
end;

function MarkComparisonDifferences(Doc: TPdfDocument; Report: TJSONObject;
  out Count, FirstPage: Integer; CancelEvent: THandle): TBytes;
var
  Changes, Near, Locations, Rectangles: TJSONArray;
  Change, NewSide, OnPage: TJSONObject;
  Q: TQPdf;
  Style: TCommentStyle;
  Kind, Content: string;
  Quads: TPdfRects;
  Bounds: TPdfRect;
  I, J, R, Page, Added, First: Integer;
  Annotation, Container: TQObj;
begin
  Count := 0;
  FirstPage := 0;
  Doc.Require(pcComment);
  Doc.Require(pcCopy);
  if not Report.Get('complete', False) or Report.Get('text_changes_truncated', False) then
    raise EPdf.Create('Complete the text comparison before marking its differences');
  Changes := Report.Arrays['changes'];
  if (Changes = nil) or (Changes.Count = 0) then Exit(Doc.Bytes);
  Style.Opacity := 0.35;
  Style.Stroke := 1.5;
  Added := 0;
  First := 0;
  Q := Doc.OpenObjects;
  try
    for I := 0 to Changes.Count - 1 do
    begin
      CheckCancelled(CancelEvent);
      Change := Changes.Objects[I];
      NewSide := Change.Objects['new'];
      Kind := Change.Get('kind', '');
      case Kind of
        'inserted':
          begin
            Style.Color := $33BF4D;
            Content := 'Inserted ' + ChangeText(NewSide);
          end;
        'replaced':
          begin
            Style.Color := $3373F2;
            Content := 'Replaced ' + ChangeText(Change.Objects['old']) + ' with ' + ChangeText(NewSide);
          end;
        'deleted':
          begin
            Near := NewSide.Arrays['near'];
            if (Near = nil) or (Near.Count = 0) then Continue;
            Style.Color := $E64040;
            Page := NewSide.Get('page', 0);
            Bounds := NoteBounds(Doc, Page, ReadRect(Near.Arrays[0]));
            AppendComment(Q, Page, 'note', 'Deleted ' + ChangeText(Change.Objects['old']), 'Compare',
              '', Bounds, nil, nil, Style, Annotation, Container);
            if First = 0 then First := Page;
            Inc(Added);
            Continue;
          end;
        else raise EPdf.Create('Unrecognized text comparison result');
      end;
      Locations := NewSide.Arrays['locations'];
      for J := 0 to Locations.Count - 1 do
      begin
        CheckCancelled(CancelEvent);
        OnPage := Locations.Objects[J];
        Page := OnPage.Get('page', 0);
        Rectangles := OnPage.Arrays['rects'];
        if Rectangles.Count = 0 then Continue;
        SetLength(Quads, Rectangles.Count);
        for R := 0 to High(Quads) do Quads[R] := ReadRect(Rectangles.Arrays[R]);
        AppendComment(Q, Page, 'highlight', Content, 'Compare', '', Quads[0], Quads, nil,
          Style, Annotation, Container);
        if First = 0 then First := Page;
        Inc(Added);
      end;
    end;
    if Added = 0 then Exit(Doc.Bytes);
    CheckCancelled(CancelEvent);
    Result := Q.Edited;
    CheckCancelled(CancelEvent);
    Count := Added;
    FirstPage := First;
  finally
    Q.Free;
  end;
end;

end.
