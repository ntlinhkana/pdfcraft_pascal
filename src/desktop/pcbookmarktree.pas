unit pcbookmarktree;

{$mode objfpc}{$H+}{$codepage utf8}
interface

uses Classes, Types, Controls, Graphics, ComCtrls, pcchrome;

type
  TBookmarkNode = class(TTreeNode)
  public
    PageLabel: string;
  end;

  TBookmarkTree = class(TTreeView)
  private
    FTheme: TChromeTheme;
    FHover: TTreeNode;
    FOnActivate: TNotifyEvent;
    procedure DrawRow(Sender: TCustomTreeView; Node: TTreeNode;
      State: TCustomDrawState; var DefaultDraw: Boolean);
  protected
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure Delete(Node: TTreeNode); override;
    procedure DoCreateNodeClass(var NewNodeClass: TTreeNodeClass); override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure UseTheme(const Value: TChromeTheme);
    property OnActivateRow: TNotifyEvent read FOnActivate write FOnActivate;
  end;

implementation

uses Math, StdCtrls, Forms;

constructor TBookmarkTree.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ShowLines := False;
  RowSelect := True;
  ReadOnly := True;
  HideSelection := False;
  ScrollBars := ssAutoVertical;
  Options := Options - [tvoAutoItemHeight];
  DefaultItemHeight := 30;
  Indent := 16;
  BorderStyle := bsNone;
  BorderSpacing.Left := 10;
  BorderSpacing.Right := 10;
  ShowHint := True;
  OnCustomDrawItem := @DrawRow;
end;

procedure TBookmarkTree.UseTheme(const Value: TChromeTheme);
begin
  FTheme := Value;
  Color := Value.Surface;
  Font.Color := Value.Text;
  Invalidate;
end;

procedure TBookmarkTree.DoCreateNodeClass(var NewNodeClass: TTreeNodeClass);
begin
  NewNodeClass := TBookmarkNode;
end;

procedure TBookmarkTree.Delete(Node: TTreeNode);
begin
  if Node = FHover then FHover := nil;
  inherited Delete(Node);
end;

procedure TBookmarkTree.DrawRow(Sender: TCustomTreeView; Node: TTreeNode;
  State: TCustomDrawState; var DefaultDraw: Boolean);
var
  R, Title, LabelBox, Arrow: TRect;
  Page: string;
  Back: TColor;
begin
  DefaultDraw := False;
  R := Node.DisplayRect(False);
  Canvas.Font.Assign(Font);
  Back := FTheme.Surface;
  if cdsSelected in State then Back := FTheme.Selected
  else if Node = FHover then Back := FTheme.Hover;
  Canvas.Brush.Color := Back;
  Canvas.FillRect(R);
  Title := R;
  Title.Left := Node.DisplayExpandSignRight + Scale96ToForm(2);
  if (Node.Level = 0) and not Node.HasChildren then Title.Left := Scale96ToForm(6);
  if Node.HasChildren then
  begin
    Arrow := R;
    Arrow.Left := Node.DisplayExpandSignLeft;
    Arrow.Right := Node.DisplayExpandSignRight;
    if Node.Expanded then DrawChromeText(Canvas, Arrow, '▾', FTheme.Text, taCenter)
    else DrawChromeText(Canvas, Arrow, '▸', FTheme.Text, taCenter);
  end;
  Page := TBookmarkNode(Node).PageLabel;
  LabelBox := R;
  Dec(LabelBox.Right, Scale96ToForm(6));
  Canvas.Font.Height := -Scale96ToForm(12);
  LabelBox.Left := Max(Title.Left + Scale96ToForm(16), LabelBox.Right -
    Max(Scale96ToForm(36), Min(Canvas.TextWidth(Page), R.Width div 3)));
  DrawChromeText(Canvas, LabelBox, Page, FTheme.Muted, taRightJustify);
  Title.Right := LabelBox.Left - Scale96ToForm(6);
  Canvas.Font.Assign(Font);
  if Node.Level = 0 then Canvas.Font.Style := [fsBold];
  DrawChromeText(Canvas, Title, Node.Text, FTheme.Text);
  if Focused and (cdsSelected in State) then Canvas.DrawFocusRect(R);
end;

procedure TBookmarkTree.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  Node: TTreeNode;
begin
  inherited MouseMove(Shift, X, Y);
  Node := GetNodeAt(X,Y);
  if FHover = Node then Exit;
  FHover := Node;
  if Node = nil then Hint := '' else Hint := Node.Text;
  Invalidate;
end;

procedure TBookmarkTree.MouseLeave;
begin
  inherited MouseLeave;
  FHover := nil;
  Invalidate;
end;

procedure TBookmarkTree.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Node: TTreeNode;
begin
  inherited MouseUp(Button, Shift, X, Y);
  Node := GetNodeAt(X,Y);
  if (Button <> mbLeft) or (Node = nil) or (Node <> Selected) then Exit;
  if Node.HasChildren and (X >= Node.DisplayExpandSignLeft) and
    (X < Node.DisplayExpandSignRight) then Exit;
  if Assigned(FOnActivate) then FOnActivate(Self);
end;

end.

