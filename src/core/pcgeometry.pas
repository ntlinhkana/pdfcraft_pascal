unit pcgeometry;

{$mode objfpc}{$H+}

interface

uses pcbase;

type
  TPdfAffine = record
    A, B, C, D, E, F: Double;
  end;

function Affine(A, B, C, D, E, F: Double): TPdfAffine;
function Compose(const Outer, Inner: TPdfAffine): TPdfAffine;
function Invert(const M: TPdfAffine): TPdfAffine;
procedure MapPoint(const M: TPdfAffine; X, Y: Double; out PX, PY: Double);
function MapBox(const M: TPdfAffine; const R: TPdfRect): TPdfRect;
function HasArea(const R: TPdfRect): Boolean;
function IntersectBox(const A, B: TPdfRect): TPdfRect;
function InBox(const R: TPdfRect; X, Y: Double): Boolean;

implementation

uses Math;

function Affine(A, B, C, D, E, F: Double): TPdfAffine;
begin
  Result.A := A;
  Result.B := B;
  Result.C := C;
  Result.D := D;
  Result.E := E;
  Result.F := F;
end;

function Compose(const Outer, Inner: TPdfAffine): TPdfAffine;
begin
  Result := Affine(
    Outer.A * Inner.A + Outer.C * Inner.B,
    Outer.B * Inner.A + Outer.D * Inner.B,
    Outer.A * Inner.C + Outer.C * Inner.D,
    Outer.B * Inner.C + Outer.D * Inner.D,
    Outer.A * Inner.E + Outer.C * Inner.F + Outer.E,
    Outer.B * Inner.E + Outer.D * Inner.F + Outer.F);
end;

function Invert(const M: TPdfAffine): TPdfAffine;
var
  Det: Double;
begin
  Det := M.A * M.D - M.B * M.C;
  if IsNan(Det) or IsInfinite(Det) or (Abs(Det) < 1E-14) then
    raise EPdf.Create('The transform is singular');
  Result := Affine(M.D / Det, -M.B / Det, -M.C / Det, M.A / Det,
    (M.C * M.F - M.D * M.E) / Det, (M.B * M.E - M.A * M.F) / Det);
end;

procedure MapPoint(const M: TPdfAffine; X, Y: Double; out PX, PY: Double);
begin
  PX := M.A * X + M.C * Y + M.E;
  PY := M.B * X + M.D * Y + M.F;
end;

function MapBox(const M: TPdfAffine; const R: TPdfRect): TPdfRect;
var
  I: Integer;
  X, Y, PX, PY: Double;
begin
  Result := Default(TPdfRect);
  for I := 0 to 3 do
  begin
    if Odd(I) then X := R.Right else X := R.Left;
    if I >= 2 then Y := R.Top else Y := R.Bottom;
    MapPoint(M, X, Y, PX, PY);
    if I = 0 then
    begin
      Result.Left := PX;
      Result.Bottom := PY;
      Result.Right := PX;
      Result.Top := PY;
    end
    else
    begin
      Result.Left := Min(Result.Left, PX);
      Result.Bottom := Min(Result.Bottom, PY);
      Result.Right := Max(Result.Right, PX);
      Result.Top := Max(Result.Top, PY);
    end;
  end;
end;

function HasArea(const R: TPdfRect): Boolean;
begin
  Result := (R.Left < R.Right) and (R.Bottom < R.Top);
end;

function IntersectBox(const A, B: TPdfRect): TPdfRect;
begin
  Result.Left := Max(A.Left, B.Left);
  Result.Bottom := Max(A.Bottom, B.Bottom);
  Result.Right := Min(A.Right, B.Right);
  Result.Top := Min(A.Top, B.Top);
end;

function InBox(const R: TPdfRect; X, Y: Double): Boolean;
begin
  Result := HasArea(R) and (X >= R.Left) and (X <= R.Right) and (Y >= R.Bottom) and (Y <= R.Top);
end;

end.
