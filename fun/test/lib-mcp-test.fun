// lib-mcp / lib-mcp-stdio / lib-mcp-http: protocol core, the stdio transport
// over child processes and the HTTP session logic through fake req/res. The
// snapshot contains booleans only.
use 'fun/lib/lib-mcp.fun';
use 'fun/lib/lib-mcp-stdio.fun';
use 'fun/lib/lib-mcp-http.fun';
use 'fun/lib/process.fun';
use 'fun/lib/io.fun';

var nl = 10.toChar();

// ---- protocol core
?. McpNegotiateVersion('2025-06-18') = '2025-06-18';
?. McpNegotiateVersion('2024-11-05') = '2024-11-05';
?. McpNegotiateVersion('1999-01-01') = '2025-06-18';
?. McpNegotiateVersion(nil) = '2025-06-18';

var j = McpRequest(1, 'ping', nil).@toJson(json: true);
?. j = '{"jsonrpc":"2.0","id":1,"method":"ping"}';
j = McpNotification('notifications/initialized', nil).@toJson(json: true);
?. j = '{"jsonrpc":"2.0","method":"notifications/initialized"}';
j = McpText('hi').@toJson(json: true);
?. j = '{"content":[{"type":"text","text":"hi"}]}';
j = McpErrorResult('bad').@toJson(json: true);
?. j = '{"isError":true,"content":[{"type":"text","text":"bad"}]}';

var s = McpServer();
s.info = new [name: 't', version: '1'];

fun greet(a)
  result = 'hi ' & (a.who or 'u');
end fun;

fun fail(a)
  raise 'boom';
end fun;

var schema = new [type: 'object'];
s.addTool('greet', 'greets', schema, greet);
s.addTool('fail', 'always raises', schema, fail);

var r = s.handle(new [jsonrpc: '2.0', id: 1, method: 'initialize', params: new [protocolVersion: '2025-06-18']]);
?. r.result.protocolVersion = '2025-06-18';
?. r.result.serverInfo.name = 't';
?. r.result.capabilities.tools.listChanged = false;
r = s.handle(new [jsonrpc: '2.0', id: 2, method: 'initialize', params: new [protocolVersion: '2024-11-05']]);
?. r.result.protocolVersion = '2024-11-05';
r = s.handle(new [jsonrpc: '2.0', id: 3, method: 'initialize']);
?. r.result.protocolVersion = '2025-06-18';

?. s.handle(new [jsonrpc: '2.0', method: 'notifications/initialized']) = nil;
?. s.handle(new [jsonrpc: '2.0', method: 'notifications/x']) = nil;

r = s.handle(new [jsonrpc: '2.0', id: 4, method: 'ping']);
?. r.result.@toJson(json: true) = '{}';

r = s.handle(new [jsonrpc: '2.0', id: 5, method: 'tools/list']);
?. r.result.tools.@count() = 2;

r = s.handle(new [jsonrpc: '2.0', id: 6, method: 'tools/call', params: new [name: 'greet', arguments: new [who: 'x']]]);
?. r.result.content[0].text = 'hi x';
r = s.handle(new [jsonrpc: '2.0', id: 7, method: 'tools/call', params: new [name: 'fail']]);
?. r.result.isError = true;
?. r.result.content[0].text = 'boom';
r = s.handle(new [jsonrpc: '2.0', id: 8, method: 'tools/call', params: new [name: 'nope']]);
?. r.error.code = -32602;

r = s.handle(new [jsonrpc: '2.0', id: 9, method: 'x/y']);
?. r.error.code = -32601;
r = s.handle(new [jsonrpc: '2.0', id: 10]);
?. r.error.code = -32600;
r = s.handle([1, 2]);
?. r.error.code = -32600;

r = s.handle(new [jsonrpc: '2.0', id: 11, method: 'resources/list']);
?. r.result.resources.@count() = 0;
r = s.handle(new [jsonrpc: '2.0', id: 12, method: 'prompts/list']);
?. r.result.prompts.@count() = 0;

// ---- stdio transport over child processes
var serverPath = 'fun/test/mcp-echo-server.fun';

var c = McpStdioClient(0.arg(), [serverPath], [timeout: 20000]);
c.initialize('t', '1');
c.listTools();
c.callTool('greet', new [who: 'mcp']);
c.callTool('fail', new [x: 1]);
var cr = c.run();
?. cr.protocolVersion = '2025-06-18';
?. cr.serverInfo.name = 'echo';
?. cr.tools.@count() = 2;
?. cr.calls[0].content[0].text = 'hi mcp';
?. cr.calls[1].isError = true;
?. cr.calls[1].content[0].text = 'boom';

var ping = '{"jsonrpc":"2.0","id":9,"method":"ping"}';
var rr = process.run(0.arg(), [serverPath], [timeout: 20000, stdin: 'not json' & nl & ping & nl]);
?. rr.exitCode = 0;
?. rr.stdout.subpos('-32700') >= 0;
?. rr.stdout.subpos('"id":9') >= 0;
?. rr.stderr.subpos('invalid JSON line') >= 0;

var raised = false;
try
  var c2 = McpStdioClient(0.arg(), [serverPath & '.missing'], [timeout: 5000]);
  c2.initialize('t', '1');
  c2.run();
except
  raised = true;
end try;
?. raised;

// ---- HTTP transport through fake req/res
class _FakeReq(body, sid)
  var body = body;
  var sid = sid;
  fun header(k)
    if k.lower() = 'mcp-session-id' then result = this.sid; else result = nil; end if;
  end fun;
end class;

class _FakeRes()
  var code = 0;
  var headers = new [];
  var bodyText = '';
  fun status(c)
    code = c;
    result = this;
  end fun;
  fun header(k, v)
    headers.@add(k & ': ' & v);
    result = this;
  end fun;
  fun text(s)
    if code <= 0 then code = 200; end if;
    bodyText = s;
    result = this;
  end fun;
  fun json(v)
    if code <= 0 then code = 200; end if;
    bodyText = v.@toJson(json: true);
    result = this;
  end fun;
end class;

var hs = McpServer();
hs.info = new [name: 'hs', version: '1'];
hs.addTool('greet', 'greets', schema, greet);
McpHttpBind(hs, 0);

var h1 = _FakeRes();
_mcpPost(_FakeReq('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"t","version":"0"}}}', nil), h1);
?. h1.code = 200;
?. h1.headers.@count() = 1 and h1.headers[0].subpos('Mcp-Session-Id') = 0;
?. h1.bodyText.subpos('"protocolVersion":"2025-06-18"') >= 0;
var hsid = h1.headers[0].substr(h1.headers[0].subpos(':') + 2, h1.headers[0].length());

var h2 = _FakeRes();
_mcpPost(_FakeReq('{"jsonrpc":"2.0","id":2,"method":"tools/list"}', hsid), h2);
?. h2.code = 200 and h2.bodyText.subpos('greet') >= 0;

var h3 = _FakeRes();
_mcpPost(_FakeReq('{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"greet","arguments":{"who":"http"}}}', hsid), h3);
?. h3.code = 200 and h3.bodyText.subpos('hi http') >= 0;

var h4 = _FakeRes();
_mcpPost(_FakeReq('{"jsonrpc":"2.0","id":4,"method":"ping"}', hsid), h4);
?. h4.code = 200 and h4.bodyText.subpos('"result":{}') >= 0;

var h5 = _FakeRes();
_mcpPost(_FakeReq('{"jsonrpc":"2.0","method":"notifications/initialized"}', hsid), h5);
?. h5.code = 202;

var h6 = _FakeRes();
_mcpPost(_FakeReq('{"jsonrpc":"2.0","id":5,"method":"tools/list"}', nil), h6);
?. h6.code = 400;

var h7 = _FakeRes();
_mcpPost(_FakeReq('{"jsonrpc":"2.0","id":6,"method":"tools/list"}', 'bogus'), h7);
?. h7.code = 404;

var h8 = _FakeRes();
_mcpPost(_FakeReq('garbage', hsid), h8);
?. h8.code = 400;
