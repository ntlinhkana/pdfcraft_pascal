unit pcfieldnotation;

{$mode objfpc}{$H+}{$codepage utf8}{$modeswitch nestedprocvars}

interface

uses SysUtils;

type
  TNotationValue = function(const Field: string): Double is nested;

function CalculateNotation(const Script: string; const Lookup: TNotationValue;
  const Format: TFormatSettings; out Value: Double): Boolean;

implementation

uses Math, StrUtils;

function NotationComment(const Script: string): string;
var
  I, Last, Marker, Stop: Integer;
begin
  Result := '';
  I := 1;
  // A stored notation precedes the executable translation. A quoted marker
  // inside an unrelated custom action has no bearing on that action.
  while I <= Length(Script) do
  begin
    while (I <= Length(Script)) and (Script[I] in [#9,#10,#13,' ']) do Inc(I);
    if Copy(Script,I,2) = '//' then
    begin
      Inc(I,2);
      while (I <= Length(Script)) and not (Script[I] in [#10,#13]) do Inc(I);
      Continue;
    end;
    if Copy(Script,I,2) <> '/*' then Exit;
    Last := PosEx('*/', Script, I + 2);
    if Last = 0 then Exit;
    Marker := PosEx('BVCALC', Script, I + 2);
    if (Marker > 0) and (Marker < Last) then
    begin
      Stop := PosEx('EVCALC', Script, Marker + 6);
      if (Stop > Marker) and (Stop < Last) then Exit(Copy(Script, Marker + 6, Stop - Marker - 6));
    end;
    I := Last + 2;
  end;
end;

function CalculateNotation(const Script: string; const Lookup: TNotationValue;
  const Format: TFormatSettings; out Value: Double): Boolean;
const
  Operators = ['+', '-', '*', '/', '(', ')'];
  Space = [#9,#10,#13,' '];
var
  Expr: string;
  Posn: Integer;
  Valid: Boolean;

  function Peek: Char;
  begin
    while (Posn <= Length(Expr)) and (Expr[Posn] in Space) do Inc(Posn);
    if Posn <= Length(Expr) then Result := Expr[Posn] else Result := #0;
  end;

  function Expression(Depth: Integer): Double; forward;

  function Operand(Depth: Integer): Double;
  var
    C: Char;
    Field: string;
    Start, N: Integer;
  begin
    Result := 0;
    if Depth > 64 then begin Valid := False; Exit; end;
    C := Peek;
    if C in ['+', '-'] then
    begin
      Inc(Posn);
      Result := Operand(Depth + 1);
      if C = '-' then Result := -Result;
    end
    else if C = '(' then
    begin
      Inc(Posn);
      Result := Expression(Depth + 1);
      if Peek <> ')' then Valid := False else Inc(Posn);
    end
    else if C in ['.', '0'..'9'] then
    begin
      Start := Posn;
      while (Posn <= Length(Expr)) and (Expr[Posn] in ['.','0'..'9']) do Inc(Posn);
      if not TryStrToFloat(Copy(Expr, Start, Posn - Start), Result, Format) then Valid := False;
    end
    else if (C <> #0) and not (C in Operators) then
    begin
      Start := Posn;
      while (Posn <= Length(Expr)) and not (Expr[Posn] in Space + Operators) do
      begin
        if (Expr[Posn] = '\') and (Posn < Length(Expr)) then Inc(Posn);
        Inc(Posn);
      end;
      SetLength(Field, Posn - Start);
      N := 0;
      while Start < Posn do
      begin
        if (Expr[Start] = '\') and (Start + 1 < Posn) then Inc(Start);
        Inc(N);
        Field[N] := Expr[Start];
        Inc(Start);
      end;
      SetLength(Field, N);
      Result := Lookup(Field);
    end
    else Valid := False;
  end;

  function Term(Depth: Integer): Double;
  var
    Op: Char;
    Right: Double;
  begin
    Result := Operand(Depth);
    Op := Peek;
    while Valid and (Op in ['*','/']) do
    begin
      Inc(Posn);
      Right := Operand(Depth);
      if Op = '*' then Result := Result * Right
      else if Right = 0 then Valid := False else Result := Result / Right;
      Op := Peek;
    end;
  end;

  function Expression(Depth: Integer): Double;
  var
    Op: Char;
    Right: Double;
  begin
    Result := Term(Depth);
    Op := Peek;
    while Valid and (Op in ['+','-']) do
    begin
      Inc(Posn);
      Right := Term(Depth);
      if Op = '+' then Result := Result + Right else Result := Result - Right;
      Op := Peek;
    end;
  end;

begin
  Result := False;
  Expr := NotationComment(Script);
  if Expr = '' then Exit;
  Valid := True;
  Posn := 1;
  Value := Expression(0);
  Result := Valid and (Peek = #0) and (Posn > Length(Expr)) and not IsNan(Value) and not IsInfinite(Value);
end;

end.
