program pdfcraft_pas_cli;

{$mode objfpc}{$H+}{$codepage utf8}
{$apptype console}
{$ifdef PAS_PORT_RESOURCES}
{$L ../../build/windows/pdfcraft-cli-manifest.obj}
{$endif}

uses Classes, SysUtils, fpjson, Base64, pcbase, pcsession, pccommands, pcmcp, pccontrol,
  pcrenderpipe;

type
  TCliArgs = class
  private
    FTokens: TStringArray;
    FUsed: array of Boolean;
    function Locate(const Flag: string; out Inline: string; out HasInline: Boolean): Integer;
  public
    constructor Create(const Tokens: TStringArray);
    function Option(const Flag: string; const Default: string = ''): string;
    function Has(const Flag: string): Boolean;
    function Positionals: TStringArray;
  end;

const
  MetadataOptions: array[0..3] of string = ('title', 'author', 'subject', 'keywords');

  Help =
    'PdfCraft-Pas CLI' + LineEnding +
    '  info PDF [--fonts] [--password VALUE]' + LineEnding +
    '  text PDF [--page N | --pages RANGE] [--password VALUE]' + LineEnding +
    '  render PDF --out PNG [--page N] [--dpi N] [--password VALUE]' + LineEnding +
    '  edit PDF [--rotate RANGE:DEGREES] [--delete RANGE] [--title TITLE] --out PDF' + LineEnding +
    '  combine PDF PDF... --out PDF' + LineEnding +
    '  extract PDF --pages RANGE --out PDF' + LineEnding +
    '  split PDF (--every N | --before RANGE) --out-dir DIR' + LineEnding +
    '  tools [--compact]' + LineEnding +
    '  run TOOL KEY=VALUE... [--root DIR]' + LineEnding +
    '  run --script FILE [--root DIR] [--report]' + LineEnding +
    '  ui --control PORT --control-token-file FILE METHOD [KEY=VALUE...] [--out PNG]' + LineEnding +
    '  mcp --automation-read-root DIR --automation-write-root DIR [--root DIR] [--compact]' + LineEnding;

constructor TCliArgs.Create(const Tokens: TStringArray);
var
  I: Integer;
begin
  inherited Create;
  FTokens := Tokens;
  SetLength(FUsed, Length(FTokens));
  FUsed[0] := True;
  for I := 1 to High(FTokens) do
    if FTokens[I] = '--' then
    begin
      FUsed[I] := True;
      Break;
    end;
end;

function TCliArgs.Locate(const Flag: string; out Inline: string; out HasInline: Boolean): Integer;
var
  I: Integer;
begin
  Result := -1;
  Inline := '';
  HasInline := False;
  for I := 1 to High(FTokens) do
  begin
    if FTokens[I] = '--' then Break;
    if FUsed[I] then Continue;
    if (FTokens[I] = Flag) or (Copy(FTokens[I], 1, Length(Flag) + 1) = Flag + '=') then
    begin
      if Result >= 0 then raise EPdf.Create('Duplicate option ' + Flag);
      Result := I;
      HasInline := FTokens[I] <> Flag;
      if HasInline then Inline := Copy(FTokens[I], Length(Flag) + 2, MaxInt);
    end;
  end;
end;

function TCliArgs.Option(const Flag: string; const Default: string): string;
var
  Index: Integer;
  Inline: Boolean;
begin
  Index := Locate(Flag, Result, Inline);
  if Index < 0 then Exit(Default);
  FUsed[Index] := True;
  if Inline then Exit;
  if (Index >= High(FTokens)) or FUsed[Index + 1] or (Copy(FTokens[Index + 1], 1, 2) = '--') then
    raise EPdf.Create('Missing value for ' + Flag);
  Result := FTokens[Index + 1];
  FUsed[Index + 1] := True;
end;

function TCliArgs.Has(const Flag: string): Boolean;
var
  Index: Integer;
  Inline: Boolean;
  Extra: string;
begin
  Index := Locate(Flag, Extra, Inline);
  Result := Index >= 0;
  if not Result then Exit;
  if Inline then raise EPdf.Create(Flag + ' does not take a value');
  FUsed[Index] := True;
end;

function TCliArgs.Positionals: TStringArray;
var
  I, N: Integer;
  EndOfOpts: Boolean;
begin
  Result := nil;
  SetLength(Result, Length(FTokens));
  N := 0;
  EndOfOpts := False;
  for I := 1 to High(FTokens) do
  begin
    if FTokens[I] = '--' then EndOfOpts := True;
    if FUsed[I] then Continue;
    if not EndOfOpts and (Copy(FTokens[I], 1, 1) = '-') then
      raise EPdf.Create('Unknown option ' + FTokens[I]);
    Result[N] := FTokens[I];
    Inc(N);
  end;
  SetLength(Result, N);
end;

procedure Emit(Value: TJSONData);
begin
  try
    WriteStdout(Value.AsJSON + #10);
  finally
    Value.Free;
  end;
end;

function Call(Commands: TPdfCommands; const Name: string; Args: TJSONObject): TJSONData;
begin
  try
    Result := Commands.Execute(Name, Args);
  finally
    Args.Free;
  end;
end;

procedure Apply(Commands: TPdfCommands; const Name: string; Args: TJSONObject);
begin
  Call(Commands, Name, Args).Free;
end;

function TextArg(const Text: string): TJSONData;
begin
  try
    Result := ParseJson(Text);
  except
    Result := TJSONString.Create(Text);
  end;
end;

procedure RunScript(Commands: TPdfCommands; const FileName: string; Report: Boolean);
var
  Source, Val, Data, Entry: TJSONData;
  Input, Steps, Content: TJSONArray;
  Step, Row, Summary: TJSONObject;
  Tool, Detail, Output: string;
  I: Integer;
  Failed: Boolean;
begin
  Source := ParseJson(BytesString(ReadBytes(AbsolutePath(FileName), MaxProtocolBytes)));
  Summary := nil;
  try
    if Source.JSONType <> jtArray then raise EPdf.Create('A script must contain a JSON array');
    Input := TJSONArray(Source);
    if Input.Count > 10000 then raise EPdf.Create('Script contains too many steps');
    Steps := TJSONArray.Create;
    Summary := TJSONObject.Create(['steps', Steps]);
    Failed := False;
    for I := 0 to Input.Count - 1 do
    begin
      Row := TJSONObject.Create(['step', I + 1]);
      Steps.Add(Row);
      Entry := Input[I];
      Step := nil;
      Val := nil;
      if Entry.JSONType = jtObject then
      begin
        Step := TJSONObject(Entry);
        Val := Step.Find('tool');
      end;
      Tool := '';
      if (Val <> nil) and (Val.JSONType = jtString) then Tool := Val.AsString;
      if Tool = '' then Row.Add('tool', TJSONNull.Create) else Row.Add('tool', Tool);
      if Failed then
      begin
        Row.Add('status', 'skipped');
        Continue;
      end;
      try
        if Tool = '' then raise EPdf.Create('A tool name is required');
        Val := Step.Find('args');
        if (Val <> nil) and (Val.JSONType <> jtObject) then raise EPdf.Create('args must be an object');
        Output := Step.Get('out', '');
        if Output <> '' then
        begin
          if Tool <> 'page_render' then raise EPdf.Create('Specify output in the tool arguments');
          if Val = nil then
          begin
            Val := TJSONObject.Create;
            Step.Add('args', Val);
          end;
          if TJSONObject(Val).Find('out') <> nil then raise EPdf.Create('Output is already specified');
          TJSONObject(Val).Add('out', Output);
        end;
        Data := Commands.Execute(Tool, TJSONObject(Val));
        if Report then
        begin
          if (Data.JSONType = jtObject) and (TJSONObject(Data).Get('image', '') = 'png') then
            TJSONObject(Data).Delete('data');
          Content := TJSONArray.Create;
          Content.Add(Data);
          Row.Add('result', Content);
        end
        else Emit(Data);
        Row.Add('status', 'ok');
      except
        on E: Exception do
        begin
          Failed := True;
          Detail := Format('step %d (%s): %s', [I + 1, Tool, E.Message]);
          WriteStderr(Detail + LineEnding);
          Row.Add('status', 'error');
          Row.Add('error', Detail);
          ExitCode := 1;
        end;
      end;
    end;
    if Report then
    begin
      Summary.Add('ok', not Failed);
      WriteStdout(Summary.AsJSON + #10);
    end;
  finally
    Summary.Free;
    Source.Free;
  end;
end;

procedure Run;
var
  Tokens, Positional: TStringArray;
  Parser: TCliArgs;
  Workspace: TPdfWorkspace;
  Commands: TPdfCommands;
  Action, Root, ReadRoot, WriteRoot, Script, Password, Output, Range, Rot, Deletions,
    Before, Degrees, Key, Pair, Value, S: string;
  Compact, Report, Fonts, InPlace: Boolean;
  Obj, Metadata: TJSONObject;
  Data, Argument: TJSONData;
  Arr, Texts: TJSONArray;
  I, P, Port: Integer;
begin
  Tokens := Arguments;

  if (Length(Tokens) = 2) and (Tokens[0] = ValidationWorkerArgument) then
  begin
    InitWorker;
    RunValidationWorker(Tokens[1]);
    Exit;
  end;

  if (Length(Tokens) = 1) and (Tokens[0] = RenderWorkerArgument) then
  begin
    RunRenderWorker;
    Exit;
  end;
  if (Length(Tokens) = 0) or (Tokens[0] = 'help') or (Tokens[0] = '--help') then
  begin
    WriteStdout(Help);
    Exit;
  end;
  Action := Tokens[0];
  if (Action = '--version') or (Action = 'version') then
  begin
    WriteStdout('PdfCraft-Pas 0.1.0' + LineEnding);
    Exit;
  end;
  Parser := TCliArgs.Create(Tokens);
  Workspace := TPdfWorkspace.Create;
  Commands := nil;
  try
    if Parser.Has('--help') then
    begin
      WriteStdout(Help);
      Exit;
    end;
    Root := '';
    ReadRoot := '';
    WriteRoot := '';
    if (Action = 'mcp') or (Action = 'run') then
    begin
      Root := Parser.Option('--root');
      ReadRoot := Parser.Option('--automation-read-root');
      WriteRoot := Parser.Option('--automation-write-root');
    end;
    if (Action = 'mcp') and ((ReadRoot = '') or (WriteRoot = '')) then
      raise EPdf.Create('MCP requires --automation-read-root and --automation-write-root');
    Commands := TPdfCommands.Create(Workspace, Root, ReadRoot, WriteRoot);
    if (Action = 'mcp') or (Action = 'tools') then
    begin
      Compact := Parser.Has('--compact');
      if Length(Parser.Positionals) <> 0 then raise EPdf.Create('Unexpected command argument');
      if Action = 'mcp' then ServeMcp(Commands, Compact) else Emit(ToolList(Compact));
      Exit;
    end;
    if Action = 'ui' then
    begin
      Port := RequireInt(Parser.Option('--control'), 'Control port', 1, 65535);
      Root := Parser.Option('--control-token-file');
      if Root = '' then raise EPdf.Create('--control-token-file is required');
      Output := Parser.Option('--out');
      Positional := Parser.Positionals;
      if Length(Positional) < 1 then raise EPdf.Create('A desktop control method is required');
      Action := Positional[0];
      if Copy(Action, 1, 3) <> 'ui.' then Action := 'ui.' + Action;
      Obj := TJSONObject.Create;
      Data := nil;
      try
        for I := 1 to High(Positional) do
        begin
          P := Pos('=', Positional[I]);
          if P < 2 then raise EPdf.Create('Control arguments use key=value syntax');
          Key := Copy(Positional[I], 1, P - 1);
          if Obj.Find(Key) <> nil then raise EPdf.Create('Repeated control argument ' + Key);
          Value := Copy(Positional[I], P + 1, MaxInt);
          Argument := TextArg(Value);
          if (Action = 'ui.type') and (Key = 'text') and (Argument.JSONType <> jtString) then
          begin
            Argument.Free;
            Argument := TJSONString.Create(Value);
          end;
          Obj.Add(Key, Argument);
        end;
        Data := CallControl(Port, Root, Action, Obj);
        if Output <> '' then
        begin
          if (Data.JSONType <> jtObject) or (TJSONObject(Data).Find('base64') = nil) then
            raise EPdf.Create('This control method returned no PNG image');
          WriteAtomic(AbsolutePath(Output), StringBytes(DecodeStringBase64(
            TJSONObject(Data).Strings['base64'], True)));
          TJSONObject(Data).Delete('base64');
          TJSONObject(Data).Add('out', Output);
        end;
        WriteStdout(Data.AsJSON + #10);
      finally
        Data.Free;
        Obj.Free;
      end;
      Exit;
    end;
    if Action = 'run' then
    begin
      Script := Parser.Option('--script');
      Report := Parser.Has('--report');
      Positional := Parser.Positionals;
      if Script <> '' then
      begin
        if Length(Positional) <> 0 then raise EPdf.Create('Run takes a script or a single tool');
        RunScript(Commands, Script, Report);
        Exit;
      end;
      if Report then raise EPdf.Create('--report needs --script');
      if Length(Positional) = 0 then raise EPdf.Create('Supply a tool name or --script');
      Obj := TJSONObject.Create;
      try
        for I := 1 to High(Positional) do
        begin
          P := Pos('=', Positional[I]);
          if P < 2 then raise EPdf.Create('Tool arguments use key=value syntax');
          Key := Copy(Positional[I], 1, P - 1);
          if Obj.Find(Key) <> nil then raise EPdf.Create('Repeated tool argument ' + Key);
          Obj.Add(Key, TextArg(Copy(Positional[I], P + 1, MaxInt)));
        end;
        Emit(Commands.Execute(Positional[0], Obj));
      finally
        Obj.Free;
      end;
      Exit;
    end;
    if Action = 'combine' then
    begin
      Output := Parser.Option('--out');
      Positional := Parser.Positionals;
      if Output = '' then raise EPdf.Create('An output path is required');
      Arr := TJSONArray.Create;
      for S in Positional do Arr.Add(S);
      Emit(Call(Commands, 'doc_combine', TJSONObject.Create(['paths', Arr, 'out', Output])));
      Exit;
    end;
    Password := Parser.Option('--password');
    InPlace := False;
    Output := '';
    Range := '';
    Rot := '';
    Deletions := '';
    Before := '';
    Value := '';
    Fonts := False;
    Metadata := nil;
    try
      case Action of
        'info', 'check': Fonts := Parser.Has('--fonts');
        'text', 'render':
          begin
            Range := Parser.Option('--page');
            if Action = 'text' then
            begin
              Value := Parser.Option('--pages');
              if (Range <> '') and (Value <> '') then raise EPdf.Create('Supply --page or --pages');
            end
            else
            begin
              Output := Parser.Option('--out');
              Value := Parser.Option('--dpi');
              if Output = '' then raise EPdf.Create('A PNG output path is required');
            end;
          end;
        'edit':
          begin
            Output := Parser.Option('--out');
            InPlace := Parser.Has('--in-place');
            if InPlace = (Output <> '') then raise EPdf.Create('Supply --out or --in-place');
            Rot := Parser.Option('--rotate');
            Deletions := Parser.Option('--delete');
            Range := Parser.Option('--reorder');
            Before := Parser.Option('--insert-blank');
            Metadata := TJSONObject.Create;
            for Key in MetadataOptions do
            begin
              Pair := Parser.Option('--' + Key, #0);
              if Pair <> #0 then Metadata.Add(Key, Pair);
            end;
          end;
        'extract':
          begin
            Range := Parser.Option('--pages');
            Output := Parser.Option('--out');
            if (Range = '') or (Output = '') then raise EPdf.Create('--pages and --out are required');
          end;
        'split':
          begin
            Range := Parser.Option('--breaks');
            Before := Parser.Option('--before');
            if Before <> '' then
            begin
              if Range <> '' then raise EPdf.Create('Supply one of --before and --breaks');
              Range := Before;
            end;
            Value := Parser.Option('--every');
            Output := Parser.Option('--out-dir');
            if (Range = '') = (Value = '') then raise EPdf.Create('Supply --every or --before');
            if Output = '' then raise EPdf.Create('--out-dir is required');
          end;
        else raise EPdf.Create('Unknown command ' + Action);
      end;
      Positional := Parser.Positionals;
      if Length(Positional) <> 1 then raise EPdf.Create('Exactly one input PDF is required');
      Apply(Commands, 'doc_open', TJSONObject.Create(['path', Positional[0], 'password', Password]));
      case Action of
        'info': Emit(Call(Commands, 'doc_info', TJSONObject.Create(['fonts', Fonts])));
        'check':
          begin
            VerifyPdf(Workspace.Active.Doc.Bytes, Workspace.Active.Doc.Password);
            Emit(TJSONObject.Create(['ok', True, 'pages', Workspace.Active.Doc.PageCount]));
          end;
        'text':
          begin
            Obj := TJSONObject.Create;
            if Range <> '' then Obj.Add('page', RequireInt(Range, 'Page', 1, MaxPages));
            if Value <> '' then Obj.Add('pages', Value);
            Data := Call(Commands, 'text_extract', Obj);
            try
              Texts := TJSONArray(Data);
              for I := 0 to Texts.Count - 1 do
              begin
                if I > 0 then WriteStdout(#12 + #10);
                WriteStdout(Texts.Objects[I].Strings['text'] + #10);
              end;
            finally
              Data.Free;
            end;
          end;
        'render':
          begin
            Obj := TJSONObject.Create(['out', Output]);
            try
              if Range <> '' then Obj.Add('page', RequireInt(Range, 'Page', 1, MaxPages));
              if Value <> '' then Obj.Add('dpi', RequireInt(Value, 'DPI', 1, 1200));
              Emit(Commands.Execute('page_render', Obj));
            finally
              Obj.Free;
            end;
          end;
        'edit':
          begin
            if Rot <> '' then
            begin
              P := Pos(':', Rot);
              if P = 0 then raise EPdf.Create('--rotate takes RANGE:DEGREES');
              Degrees := Copy(Rot, P + 1, MaxInt);
              Apply(Commands, 'page_rotate', TJSONObject.Create(['pages', Copy(Rot, 1, P - 1),
                'degrees', RequireInt(Degrees, 'Rotation', Low(Integer), High(Integer))]));
            end;
            if Deletions <> '' then Apply(Commands, 'page_delete', TJSONObject.Create(['pages', Deletions]));
            if Range <> '' then Apply(Commands, 'page_reorder', TJSONObject.Create(['pages', Range]));
            if Before <> '' then Apply(Commands, 'page_insert_blank', TJSONObject.Create(['before',
              RequireInt(Before, 'Insertion position', 1, MaxPages)]));
            if Metadata.Count > 0 then Commands.Execute('doc_set_metadata', Metadata).Free;
            if InPlace then Output := '';
            Emit(Call(Commands, 'doc_save', TJSONObject.Create(['path', Output])));
          end;
        'extract':
          Emit(Call(Commands, 'page_extract', TJSONObject.Create(['pages', Range, 'out', Output])));
        'split':
          begin
            Obj := TJSONObject.Create(['out_dir', Output]);
            try
              if Value <> '' then Obj.Add('every', RequireInt(Value, 'Interval', 1, MaxPages))
              else Obj.Add('before', Range);
              Emit(Commands.Execute('doc_split', Obj));
            finally
              Obj.Free;
            end;
          end;
      end;
    finally
      Metadata.Free;
    end;
  finally
    Commands.Free;
    Workspace.Free;
    Parser.Free;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteStderr(E.Message + LineEnding);
      ExitCode := 1;
    end;
  end;
end.
