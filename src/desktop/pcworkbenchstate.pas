unit pcworkbenchstate;

{$mode objfpc}{$H+}

interface

uses pcbase;

function ToolbarGroupCommand(Root, Previous, Active: Integer;
  const Alternatives: TIntArray): Integer;
procedure FitWorkbenchPanels(Available, PreferredTools, PreferredInspector,
  MinimumTools, MinimumInspector, DocumentWidth: Integer;
  ToolsVisible, InspectorVisible: Boolean; out ToolsWidth, InspectorWidth: Integer);

implementation

uses Math;

function ToolbarGroupCommand(Root, Previous, Active: Integer;
  const Alternatives: TIntArray): Integer;
var
  Command: Integer;
begin
  Result := Previous;
  if Active = Root then Exit(Root);
  for Command in Alternatives do
    if Command = Active then Exit(Active);
end;

procedure FitWorkbenchPanels(Available, PreferredTools, PreferredInspector,
  MinimumTools, MinimumInspector, DocumentWidth: Integer;
  ToolsVisible, InspectorVisible: Boolean; out ToolsWidth, InspectorWidth: Integer);
var
  Budget, Excess, Reduced: Integer;
begin
  ToolsWidth := Max(MinimumTools, PreferredTools);
  InspectorWidth := Max(MinimumInspector, PreferredInspector);
  Budget := Max(0, Available - DocumentWidth);
  if ToolsVisible and InspectorVisible then
  begin
    Excess := Max(0, ToolsWidth + InspectorWidth - Budget);
    Reduced := Min(Excess, ToolsWidth - MinimumTools);
    Dec(ToolsWidth, Reduced);
    Dec(Excess, Reduced);
    Dec(InspectorWidth, Min(Excess, InspectorWidth - MinimumInspector));
  end
  else if ToolsVisible then ToolsWidth := Max(MinimumTools, Min(ToolsWidth, Budget))
  else if InspectorVisible then InspectorWidth := Max(MinimumInspector, Min(InspectorWidth, Budget));
end;

end.
