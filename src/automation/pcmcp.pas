unit pcmcp;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, fpjson, pcbase, pccommands;

procedure ServeMcp(Commands: TPdfCommands; Compact: Boolean);

implementation

function ErrorResult(Code: Integer; const MessageText: string): TJSONObject;
begin
  Result := TJSONObject.Create(['code', Code, 'message', MessageText]);
end;

function JsonObject(Data: TJSONData; const Name: string): TJSONObject;
begin
  if (Data = nil) or (Data.JSONType <> jtObject) then raise EPdf.Create(Name + ' must be a JSON object');
  Result := TJSONObject(Data);
end;

function ToolReply(Data: TJSONData; IsError: Boolean = False): TJSONObject;
var
  Content: TJSONArray;
  Image: TJSONObject;
  S: string;
begin
  Content := TJSONArray.Create;
  Result := TJSONObject.Create(['content', Content, 'isError', IsError]);
  try
    if (Data.JSONType = jtObject) and (TJSONObject(Data).Get('image', '') = 'png') and
      (TJSONObject(Data).Find('data') <> nil) then
    begin
      Image := TJSONObject(Data);
      Content.Add(TJSONObject.Create(['type', 'image', 'mimeType', 'image/png', 'data',
        Image.Strings['data']]));
    end
    else
    begin
      if IsError then S := Data.AsString else S := Data.AsJSON;
      Content.Add(TJSONObject.Create(['type', 'text', 'text', S]));
    end;
  finally
    Data.Free;
  end;
end;

procedure SendReply(Id, Payload: TJSONData; Failed: Boolean);
var
  Response: TJSONObject;
begin
  Response := TJSONObject.Create(['jsonrpc', '2.0']);
  try
    if Id = nil then Response.Add('id', TJSONNull.Create) else Response.Add('id', Id.Clone);
    if Failed then Response.Add('error', Payload) else Response.Add('result', Payload);
    WriteStdout(Response.AsJSON + #10);
  finally
    Response.Free;
  end;
end;

procedure ServeMcp(Commands: TPdfCommands; Compact: Boolean);
var
  Line: RawByteString;
  RequestData, Id, ParamData, Response, V: TJSONData;
  Request, Params, Args: TJSONObject;
  Method, Protocol, Tool, Resource: string;
  Failed, Initialized: Boolean;
  DocNo: Integer;
begin
  Initialized := False;
  while ReadProtocolLine(Line) do
  begin
    if Trim(Line) = '' then Continue;
    RequestData := nil;
    Id := nil;
    Response := nil;
    Failed := False;
    try
      try
        RequestData := ParseJson(Line);
      except
        SendReply(nil, ErrorResult(-32700, 'Invalid JSON'), True);
        Continue;
      end;
      try
        if RequestData.JSONType <> jtObject then
        begin
          SendReply(nil, ErrorResult(-32600, 'A JSON-RPC object is required'), True);
          Continue;
        end;
        Request := TJSONObject(RequestData);
        Id := Request.Find('id');
        if (Id <> nil) and not (Id.JSONType in [jtString, jtNumber, jtNull]) then
        begin
          SendReply(nil, ErrorResult(-32600, 'Invalid request id'), True);
          Continue;
        end;
        V := Request.Find('method');
        if (Request.Get('jsonrpc', '') <> '2.0') or (V = nil) or (V.JSONType <> jtString) then
        begin
          SendReply(Id, ErrorResult(-32600, 'Invalid JSON-RPC request'), True);
          Continue;
        end;
        if Id = nil then Continue;
        Method := V.AsString;
        ParamData := Request.Find('params');
        Params := nil;
        if ParamData <> nil then Params := JsonObject(ParamData, 'params');
        if (Method <> 'initialize') and (Method <> 'ping') and not Initialized then
        begin
          Response := ErrorResult(-32002, 'Initialize the MCP session first');
          Failed := True;
        end
        else
          case Method of
            'initialize':
              begin
                Protocol := '2025-06-18';
                if Params <> nil then Protocol := Params.Get('protocolVersion', Protocol);
                if (Protocol <> '2024-11-05') and (Protocol <> '2025-03-26') and
                  (Protocol <> '2025-06-18') and (Protocol <> '2025-11-25') then
                  Protocol := '2025-06-18';
                Response := TJSONObject.Create(['protocolVersion', Protocol,
                  'capabilities', TJSONObject.Create(['tools', TJSONObject.Create,
                    'resources', TJSONObject.Create]),
                  'serverInfo', TJSONObject.Create(['name', 'pdfcraft-pas', 'version', '0.1.0'])]);
                Initialized := True;
              end;
            'ping': Response := TJSONObject.Create;
            'tools/list': Response := TJSONObject.Create(['tools', ToolList(Compact)]);
            'tools/call':
              begin
                if Params = nil then raise EPdf.Create('Tool parameters are required');
                V := Params.Find('name');
                if (V = nil) or (V.JSONType <> jtString) then raise EPdf.Create('A tool name is required');
                Tool := V.AsString;
                Args := nil;
                if Params.Find('arguments') <> nil then
                  Args := JsonObject(Params.Find('arguments'), 'arguments');
                try
                  Response := ToolReply(Commands.Execute(Tool, Args));
                except
                  on E: Exception do Response := ToolReply(TJSONString.Create(E.Message), True);
                end;
              end;
            'resources/list':
              begin
                Response := TJSONObject.Create(['resources', TJSONArray.Create]);
                with TJSONObject(Response).Arrays['resources'] do
                  for DocNo := 0 to Commands.Workspace.Count - 1 do
                    Add(TJSONObject.Create(['uri', 'pdfcraft://document/' +
                      IntToStr(Commands.Workspace[DocNo].Number), 'name', Commands.Workspace[DocNo].Title,
                      'mimeType', 'application/json']));
              end;
            'resources/templates/list':
              Response := TJSONObject.Create(['resourceTemplates', TJSONArray.Create]);
            'resources/read':
              begin
                if Params = nil then raise EPdf.Create('A resource URI is required');
                Resource := Params.Get('uri', '');
                if Copy(Resource, 1, 20) <> 'pdfcraft://document/' then
                  raise EPdf.Create('Unknown document resource');
                DocNo := RequireInt(Copy(Resource, 21, MaxInt), 'document number', 1, MaxInt);
                Args := TJSONObject.Create(['doc', DocNo]);
                try
                  V := Commands.Execute('doc_info', Args);
                  try
                    Response := TJSONObject.Create(['contents', TJSONArray.Create([
                      TJSONObject.Create(['uri', Resource, 'mimeType', 'application/json',
                        'text', V.AsJSON])])]);
                  finally
                    V.Free;
                  end;
                finally
                  Args.Free;
                end;
              end;
            else
            begin
              Response := ErrorResult(-32601, 'Unknown method ' + Method);
              Failed := True;
            end;
          end;
      except
        on E: Exception do
        begin
          FreeAndNil(Response);
          Response := ErrorResult(-32602, E.Message);
          Failed := True;
        end;
      end;
      if Response <> nil then
      begin
        V := Response;
        Response := nil;
        SendReply(Id, V, Failed);
      end;
    finally
      Response.Free;
      RequestData.Free;
    end;
  end;
end;

end.
