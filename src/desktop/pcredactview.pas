unit pcredactview;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, Forms, fpjson, pcsession, pcchrome;

function ExportRedactedCopy(Owner: TForm; Session: TPdfSession; const Path: string;
  Raster: Boolean; DPI: Integer; const Theme: TChromeTheme): Boolean;
function ExportWithProgress(Owner: TForm; Session: TPdfSession; const Title, Notice, Tool: string;
  Args: TJSONObject; const Theme: TChromeTheme): TJSONData;
function OpenWithProgress(Owner: TForm; const Title, Notice, Tool: string; Args: TJSONObject;
  const Theme: TChromeTheme; out Bytes: TBytes; out DocumentTitle: string;
  const Inputs: TPdfSessions = nil): Boolean;
function ExportDocumentFile(Owner: TForm; Session: TPdfSession; const Path, HtmlMode: string;
  const Theme: TChromeTheme): TJSONData;

implementation

uses Classes, Controls, StdCtrls, ExtCtrls, Graphics, Windows, pcbase, pccommands;

type
  TInputSnapshot = record
    Data: TBytes;
    Password, Title: string;
  end;

  TExportWorker = class(TThread)
  private
    FSnapshot: TBytes;
    FPassword, FSource, FTool, FProblem: string;
    FArguments: TJSONObject;
    FResult: TJSONData;
    FNewDocument: TBytes;
    FNewTitle: string;
    FInputs: array of TInputSnapshot;
    function WasCancelled: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(Session: TPdfSession; const Tool: string; Args: TJSONObject; const Inputs: TPdfSessions);
    destructor Destroy; override;
  end;

  TExportRedactionForm = class(TForm)
  private
    FWorker: TExportWorker;
    FTimer: TTimer;
    FLabel: TLabel;
    FCancel: TChromeButton;
    procedure Poll(Sender: TObject);
    procedure Cancel(Sender: TObject);
    procedure RequestClose(Sender: TObject; var Allowed: Boolean);
  public
    constructor CreateExport(AOwner: TForm; Session: TPdfSession; const Title, Notice, Tool: string;
      Args: TJSONObject; const Theme: TChromeTheme; const Inputs: TPdfSessions = nil);
    destructor Destroy; override;
  end;

constructor TExportWorker.Create(Session: TPdfSession; const Tool: string; Args: TJSONObject; const Inputs: TPdfSessions);
var
  I: Integer;
begin
  inherited Create(True);
  if Session <> nil then
  begin
    FSnapshot := Session.Doc.Bytes;
    FPassword := Session.Doc.Password;
    FSource := Session.Path;
  end;
  FTool := Tool;
  FArguments := TJSONObject(Args.Clone);
  SetLength(FInputs, Length(Inputs));
  for I := 0 to High(Inputs) do
  begin
    FInputs[I].Data := Inputs[I].Doc.Bytes;
    FInputs[I].Password := Inputs[I].Doc.Password;
    FInputs[I].Title := Inputs[I].Title;
  end;
end;

destructor TExportWorker.Destroy;
begin
  inherited Destroy;
  FResult.Free;
  FArguments.Free;
end;

function TExportWorker.WasCancelled: Boolean;
begin
  Result := Terminated;
end;

procedure TExportWorker.Execute;
var
  Workspace: TPdfWorkspace;
  Commands: TPdfCommands;
  Input: TInputSnapshot;
begin
  InitWorker;
  Workspace := nil;
  Commands := nil;
  try
    try
      Workspace := TPdfWorkspace.Create;
      for Input in FInputs do Workspace.Add(Input.Data, Input.Password, '', Input.Title);
      if Length(FSnapshot) > 0 then Workspace.Add(FSnapshot, FPassword, FSource);
      Commands := TPdfCommands.Create(Workspace);
      Commands.Cancelled := @WasCancelled;
      FResult := Commands.Execute(FTool, FArguments);
      if (Length(FSnapshot) = 0) and (Workspace.Count > Length(FInputs)) then
      begin
        FNewDocument := Workspace.Active.Doc.Bytes;
        FNewTitle := Workspace.Active.Title;
      end;
    except
      on E: Exception do FProblem := E.Message;
    end;
  finally
    Commands.Free;
    Workspace.Free;
    FPassword := '';
    FSnapshot := nil;
    FInputs := nil;
  end;
end;

constructor TExportRedactionForm.CreateExport(AOwner: TForm; Session: TPdfSession;
  const Title, Notice, Tool: string; Args: TJSONObject; const Theme: TChromeTheme; const Inputs: TPdfSessions);
begin
  inherited CreateNew(AOwner);
  Caption := Title;
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 400;
  ClientHeight := 108;
  Color := Theme.Surface;
  Font.Assign(AOwner.Font);
  Font.Color := Theme.Text;
  SetTitleTheme(Self, GetRValue(ColorToRGB(Theme.Surface)) < 128);
  FLabel := TLabel.Create(Self);
  FLabel.Parent := Self;
  FLabel.SetBounds(16, 20, 368, 24);
  FLabel.Caption := Notice;
  FCancel := TChromeButton.Create(Self);
  FCancel.Parent := Self;
  FCancel.SetBounds(270, 56, 112, 32);
  FCancel.Caption := 'Cancel';
  FCancel.Style := cbOutline;
  FCancel.UseTheme(Theme);
  FCancel.OnClick := @Cancel;
  ActiveControl := FCancel;
  FWorker := TExportWorker.Create(Session, Tool, Args, Inputs);
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 75;
  FTimer.OnTimer := @Poll;
  OnCloseQuery := @RequestClose;
  FWorker.Start;
end;

destructor TExportRedactionForm.Destroy;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  if FWorker <> nil then
  begin
    FWorker.Terminate;
    FWorker.WaitFor;
    FWorker.Free;
  end;
  inherited Destroy;
end;

procedure TExportRedactionForm.Poll(Sender: TObject);
begin
  if not FWorker.Finished then Exit;
  FTimer.Enabled := False;
  if not FWorker.WasCancelled and (FWorker.FProblem = '') then ModalResult := mrOk else ModalResult := mrCancel;
end;

procedure TExportRedactionForm.Cancel(Sender: TObject);
begin
  FWorker.Terminate;
  FLabel.Caption := 'Cancelling…';
  FCancel.Enabled := False;
end;

function OpenWithProgress(Owner: TForm; const Title, Notice, Tool: string; Args: TJSONObject;
  const Theme: TChromeTheme; out Bytes: TBytes; out DocumentTitle: string; const Inputs: TPdfSessions): Boolean;
var
  Dialog: TExportRedactionForm;
begin
  Dialog := nil;
  Bytes := nil;
  DocumentTitle := '';
  try
    Dialog := TExportRedactionForm.CreateExport(Owner, nil, Title, Notice, Tool, Args, Theme, Inputs);
    Result := Dialog.ShowModal = mrOk;
    if Result then
    begin
      Bytes := Dialog.FWorker.FNewDocument;
      DocumentTitle := Dialog.FWorker.FNewTitle;
      if Length(Bytes) = 0 then raise EPdf.Create('The operation did not produce a PDF');
    end
    else if not Dialog.FWorker.WasCancelled and (Dialog.FWorker.FProblem <> '') then
      raise EPdf.Create(Dialog.FWorker.FProblem);
  finally
    Dialog.Free;
    Args.Free;
  end;
end;

procedure TExportRedactionForm.RequestClose(Sender: TObject; var Allowed: Boolean);
begin
  Allowed := FWorker.Finished;
  if not Allowed then Cancel(Sender);
end;

function ExportWithProgress(Owner: TForm; Session: TPdfSession; const Title, Notice, Tool: string;
  Args: TJSONObject; const Theme: TChromeTheme): TJSONData;
var
  Dialog: TExportRedactionForm;
begin
  Dialog := nil;
  Result := nil;
  try
    Dialog := TExportRedactionForm.CreateExport(Owner, Session, Title, Notice, Tool, Args, Theme);
    if Dialog.ShowModal = mrOk then
    begin
      Result := Dialog.FWorker.FResult;
      Dialog.FWorker.FResult := nil;
    end
    else if not Dialog.FWorker.WasCancelled and (Dialog.FWorker.FProblem <> '') then
      raise EPdf.Create(Dialog.FWorker.FProblem);
  finally
    Dialog.Free;
    Args.Free;
  end;
end;

function ExportRedactedCopy(Owner: TForm; Session: TPdfSession; const Path: string;
  Raster: Boolean; DPI: Integer; const Theme: TChromeTheme): Boolean;
var
  Data: TJSONData;
  Args: TJSONObject;
begin
  Args := TJSONObject.Create(['path', Path, 'raster', Raster]);
  if Raster then Args.Add('dpi', DPI);
  Data := ExportWithProgress(Owner, Session, 'Export redacted copy', 'Applying redactions…',
    'redact_apply', Args, Theme);
  Result := Data <> nil;
  Data.Free;
end;

function ExportDocumentFile(Owner: TForm; Session: TPdfSession; const Path, HtmlMode: string;
  const Theme: TChromeTheme): TJSONData;
begin
  Result := ExportWithProgress(Owner, Session, 'Export document', 'Exporting pages…', 'doc_export_office',
    TJSONObject.Create(['path', Path, 'html_mode', HtmlMode]), Theme);
end;

end.
