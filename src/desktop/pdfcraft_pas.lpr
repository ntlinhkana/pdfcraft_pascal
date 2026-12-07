program pdfcraft_pas;

{$mode objfpc}{$H+}{$codepage utf8}
{$apptype GUI}
{$ifdef PAS_PORT_RESOURCES}
{$R ../../build/windows/pdfcraft-pas.res}
{$endif}

uses Interfaces, Forms, Dialogs, SysUtils, pcbase, pcview, pcmain
  {$ifdef PAS_PORT_HEAP}, Windows{$endif};

var
  Main: TMainWindow;
  Args, Files: TStringArray;
  I, N, ControlPort: Integer;
  TwoPaged, LayoutGiven, DefaultGiven, EndOfOptions: Boolean;
  Layout, DefaultLayout: TViewLayout;
  Value, TokenFile, StartupPhase: string;
  CrashLog: TextFile;

function OptionValue(const Flag: string): string;
begin
  if Args[I] = Flag then
  begin
    Inc(I);
    if I > High(Args) then raise EPdf.Create('Missing value for ' + Flag);
    Result := Args[I];
  end
  else
    Result := Copy(Args[I], Length(Flag) + 2, MaxInt);
end;

begin
  {$ifdef PAS_PORT_HEAP}
  SetHeapTraceOutput(AppDataFolder + '\heap-' + IntToStr(GetCurrentProcessId) + '.log');
  {$endif}
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'PdfCraft-Pas';
  try
    StartupPhase := 'parsing command line';
    Args := Arguments;
    I := 0;
    N := 0;
    ControlPort := 0;
    TokenFile := '';
    TwoPaged := False;
    LayoutGiven := False;
    DefaultGiven := False;
    EndOfOptions := False;
    Layout := vlContinuous;
    DefaultLayout := vlContinuous;
    SetLength(Files, Length(Args));
    while I < Length(Args) do
    begin
      Value := Args[I];
      if not EndOfOptions and (Value = '--') then EndOfOptions := True
      else if not EndOfOptions and (Value = '--two-paged') then TwoPaged := True
      else if not EndOfOptions and ((Value = '--control') or (Copy(Value, 1, 10) = '--control=')) then
      begin
        if ControlPort <> 0 then raise EPdf.Create('Duplicate option --control');
        ControlPort := RequireInt(OptionValue('--control'), 'Control port', 1, 65535);
      end
      else if not EndOfOptions and ((Value = '--control-token-file') or
        (Copy(Value, 1, 21) = '--control-token-file=')) then
      begin
        if TokenFile <> '' then raise EPdf.Create('Duplicate option --control-token-file');
        TokenFile := OptionValue('--control-token-file');
      end
      else if not EndOfOptions and ((Value = '--layout') or (Copy(Value, 1, 9) = '--layout=')) then
      begin
        Layout := ParseLayout(OptionValue('--layout'));
        LayoutGiven := True;
      end
      else if not EndOfOptions and ((Value = '--default-layout') or
        (Copy(Value, 1, 17) = '--default-layout=')) then
      begin
        DefaultLayout := ParseLayout(OptionValue('--default-layout'));
        DefaultGiven := True;
      end
      else
      begin
        if not EndOfOptions and (Copy(Value, 1, 1) = '-') then raise EPdf.Create('Unknown option ' + Value);
        Files[N] := Value;
        Inc(N);
      end;
      Inc(I);
    end;
    SetLength(Files, N);
    if (ControlPort = 0) <> (TokenFile = '') then
      raise EPdf.Create('Supply --control and --control-token-file together');
    StartupPhase := 'creating the main window';
    Application.CreateForm(TMainWindow, Main);
    StartupPhase := 'starting the main window';
    if ControlPort <> 0 then Main.StartControl(ControlPort, TokenFile);
    Main.Start(Files, TwoPaged, LayoutGiven, DefaultGiven, Layout, DefaultLayout);
    StartupPhase := 'showing the main window';
    Main.Show;
    StartupPhase := 'running the application';
    Application.Run;
  except
    on E: Exception do
    begin
      try
        AssignFile(CrashLog, ExpandFileName(AppFolder + '..\\startup-crash.log'));
        Rewrite(CrashLog);
        DumpExceptionBackTrace(CrashLog);
        WriteLn(CrashLog, StartupPhase);
        WriteLn(CrashLog, E.ClassName + ': ' + E.Message);
        CloseFile(CrashLog);
      except
        on ELog: Exception do ;
      end;
      MessageDlg('PdfCraft-Pas', 'Startup failed while ' + StartupPhase + LineEnding +
        E.ClassName + ': ' + E.Message, mtError, [mbOK], 0);
      ExitCode := 1;
    end;
  end;
end.
