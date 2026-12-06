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

// ---- tool argument validation / annotations
fun needQ(a)
  result = 'q=' & a.q;
end fun;

fun anyArgs(a)
  result = 'ran';
end fun;

var vs = McpServer();
vs.addTool('need', 'needs q',
  new [type: 'object',
       properties: new [q: new [type: 'string']],
       required: ['q'],
       additionalProperties: false],
  needQ,
  new [annotations: new [readOnlyHint: true, title: 'Need']]);

// Build requests through the JSON parser: a Fun `{}` nested in new[...] turns
// into an empty list, while a wire message keeps the object.
var vreq = '{"jsonrpc":"2.0","id":30,"method":"tools/call","params":{"name":"need","arguments":{}}}'.getJson(json: true);
var vr = vs.handle(vreq);
?. vr.result.isError = true;
?. vr.result.structuredContent.error = 'invalid_arguments';
?. vr.result.structuredContent.tool = 'need';
?. vr.result.structuredContent.errors[0].keyword = 'required';
?. vr.result.content[0].text.subpos('required') >= 0;

vreq = '{"jsonrpc":"2.0","id":31,"method":"tools/call","params":{"name":"need","arguments":{"q":5}}}'.getJson(json: true);
vr = vs.handle(vreq);
?. vr.result.isError = true;
?. vr.result.structuredContent.errors[0].keyword = 'type';
?. vr.result.structuredContent.errors[0].path = '/q';

vreq = '{"jsonrpc":"2.0","id":32,"method":"tools/call","params":{"name":"need","arguments":{"q":"x","extra":1}}}'.getJson(json: true);
vr = vs.handle(vreq);
?. vr.result.isError = true;
?. vr.result.structuredContent.errors[0].keyword = 'additionalProperties';

vreq = '{"jsonrpc":"2.0","id":33,"method":"tools/call","params":{"name":"need","arguments":{"q":"x"}}}'.getJson(json: true);
vr = vs.handle(vreq);
?. vr.result.content[0].text = 'q=x';
?. vr.result.@has('structuredContent') = false;

var vlist = vs.handle(new [jsonrpc: '2.0', id: 34, method: 'tools/list']);
?. vlist.result.tools[0].annotations.readOnlyHint = true;
?. vlist.result.tools[0].annotations.title = 'Need';

// validation can be turned off per server
vs.addTool('any', 'no schema enforcement when disabled', new [type: 'object', required: ['x']], anyArgs);
vreq = '{"jsonrpc":"2.0","id":35,"method":"tools/call","params":{"name":"any","arguments":{}}}'.getJson(json: true);
vr = vs.handle(vreq);
?. vr.result.isError = true;
vs.validateArgs = false;
vr = vs.handle(vreq);
?. vr.result.content[0].text = 'ran';

// a text schema is parsed once at registration
var ts = McpServer();
ts.addTool('text', 'schema text', '{"type":"object","required":["a"]}', anyArgs);
var tlist = ts.handle(new [jsonrpc: '2.0', id: 36, method: 'tools/list']);
?. tlist.result.tools[0].inputSchema.type = 'object';
?. tlist.result.tools[0].inputSchema.required[0] = 'a';

// ---- structured output
fun sumArgs(a)
  result = new [sum: a.x + a.y];
end fun;

fun badOut(a)
  result = new [sum: 'nope'];
end fun;

fun nilOut(a)
  result = nil;
end fun;

var ostr = new [type: 'object', properties: new [sum: new [type: 'integer']], required: ['sum']];
var oserv = McpServer();
oserv.addTool('sum', 'sum two', new [type: 'object', required: ['x', 'y']], sumArgs, new [outputSchema: ostr]);
oserv.addTool('badout', 'bad output', new [type: 'object'], badOut, new [outputSchema: ostr]);
oserv.addTool('nilout', 'nil output', new [type: 'object'], nilOut, new [outputSchema: new [type: ['object', 'null']]]);

// input validation still runs first
var oreq = '{"jsonrpc":"2.0","id":40,"method":"tools/call","params":{"name":"sum","arguments":{"x":1}}}'.getJson(json: true);
var ovr = oserv.handle(oreq);
?. ovr.result.isError = true;
?. ovr.result.structuredContent.error = 'invalid_arguments';

oreq = '{"jsonrpc":"2.0","id":41,"method":"tools/call","params":{"name":"sum","arguments":{"x":1,"y":2}}}'.getJson(json: true);
ovr = oserv.handle(oreq);
?. ovr.result.structuredContent.sum = 3;
?. ovr.result.content[0].text = '{"sum":3}';

oreq = '{"jsonrpc":"2.0","id":42,"method":"tools/call","params":{"name":"badout","arguments":{}}}'.getJson(json: true);
ovr = oserv.handle(oreq);
?. ovr.result.isError = true;
?. ovr.result.structuredContent.error = 'invalid_output';
?. ovr.result.content[0].text.subpos('/sum') >= 0;

oreq = '{"jsonrpc":"2.0","id":44,"method":"tools/call","params":{"name":"nilout","arguments":{}}}'.getJson(json: true);
ovr = oserv.handle(oreq);
?. ovr.result.isError = true;
?. ovr.result.structuredContent.error = 'invalid_output';
?. ovr.result.content[0].text.subpos('must be an object') >= 0;

var olist = oserv.handle(new [jsonrpc: '2.0', id: 43, method: 'tools/list']);
?. olist.result.tools[0].outputSchema.type = 'object';
?. olist.result.tools[0].outputSchema.required[0] = 'sum';

// ---- resources / prompts
fun resIndex(uri)
  result = 'index ' & uri;
end fun;

fun resConcept(a)
  result = 'concept ' & a.id;
end fun;

fun resFail(uri)
  raise 'res boom';
end fun;

fun promptTask(a)
  result = 'task ' & (a.task or '');
end fun;

var pargs = new [];
pargs.@add(new [name: 'task', description: 'task', required: true]);
s.addResource('index', 'echo://index', 'index', 'application/json', resIndex);
s.addResource('bad', 'echo://bad', nil, nil, resFail);
s.addResourceTemplate('concept', 'echo://concepts/{id}', 'concept', 'application/json', resConcept);
s.addPrompt('task', 'prompt', pargs, promptTask);

r = s.handle(new [jsonrpc: '2.0', id: 20, method: 'initialize']);
?. r.result.capabilities.resources.subscribe = false;
?. r.result.capabilities.resources.listChanged = false;
?. r.result.capabilities.prompts.listChanged = false;

r = s.handle(new [jsonrpc: '2.0', id: 21, method: 'resources/list']);
?. r.result.resources.@count() = 2;
?. r.result.resources[0].uri = 'echo://index';
?. r.result.resources[0].mimeType = 'application/json';

r = s.handle(new [jsonrpc: '2.0', id: 22, method: 'resources/templates/list']);
?. r.result.resourceTemplates.@count() = 1;
?. r.result.resourceTemplates[0].uriTemplate = 'echo://concepts/{id}';

r = s.handle(new [jsonrpc: '2.0', id: 23, method: 'resources/read', params: new [uri: 'echo://index']]);
?. r.result.contents[0].uri = 'echo://index';
?. r.result.contents[0].mimeType = 'application/json';
?. r.result.contents[0].text = 'index echo://index';

r = s.handle(new [jsonrpc: '2.0', id: 24, method: 'resources/read', params: new [uri: 'echo://concepts/syntax.json']]);
?. r.result.contents[0].uri = 'echo://concepts/syntax.json';
?. r.result.contents[0].text = 'concept syntax.json';

r = s.handle(new [jsonrpc: '2.0', id: 25, method: 'resources/read', params: new [uri: 'echo://nope']]);
?. r.error.code = -32602;

r = s.handle(new [jsonrpc: '2.0', id: 26, method: 'resources/read', params: new [uri: 'echo://bad']]);
?. r.error.code = -32603;

r = s.handle(new [jsonrpc: '2.0', id: 27, method: 'prompts/list']);
?. r.result.prompts.@count() = 1;
?. r.result.prompts[0].name = 'task';
?. r.result.prompts[0].arguments[0].required = true;

r = s.handle(new [jsonrpc: '2.0', id: 28, method: 'prompts/get', params: new [name: 'task', arguments: new [task: 'x']]]);
?. r.result.messages[0].role = 'user';
?. r.result.messages[0].content.type = 'text';
?. r.result.messages[0].content.text = 'task x';

r = s.handle(new [jsonrpc: '2.0', id: 29, method: 'prompts/get', params: new [name: 'task']]);
?. r.error.code = -32602;

r = s.handle(new [jsonrpc: '2.0', id: 30, method: 'prompts/get', params: new [name: 'nope']]);
?. r.error.code = -32602;

r = s.handle(new [jsonrpc: '2.0', id: 31, method: 'resources/subscribe', params: new [uri: 'echo://index']]);
?. r.error.code = -32601;

// ---- stdio transport over child processes
var serverPath = 'fun/test/mcp-echo-server.fun';

var c = McpStdioClient(0.arg(), [serverPath], [timeout: 20000]);
c.initialize('t', '1');
c.listTools();
c.callTool('greet', new [who: 'mcp']);
c.callTool('fail', new [x: 1]);
c.listResources();
c.readResource('echo://index');
c.readResource('echo://concepts/syntax.json');
c.listPrompts();
c.getPrompt('echo-task', new [task: 'x']);
var cr = c.run();
?. cr.protocolVersion = '2025-06-18';
?. cr.serverInfo.name = 'echo';
?. cr.tools.@count() = 2;
?. cr.calls[0].content[0].text = 'hi mcp';
?. cr.calls[1].isError = true;
?. cr.calls[1].content[0].text = 'boom';
?. cr.resources.@count() = 1;
?. cr.resources[0].uri = 'echo://index';
?. cr.contents.@count() = 2;
?. cr.contents[0].text = 'echo index';
?. cr.contents[1].uri = 'echo://concepts/syntax.json';
?. cr.contents[1].text = 'echo syntax.json';
?. cr.prompts.@count() = 1;
?. cr.prompts[0].name = 'echo-task';
?. cr.messages.@count() = 1;
?. cr.messages[0].content.text = 'task: x';

var missing = false;
try
  var c3 = McpStdioClient(0.arg(), [serverPath], [timeout: 20000]);
  c3.readResource('echo://nope');
  c3.run();
except
  missing = true;
end try;
?. missing;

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
  var heads = new [];
  fun header(k)
    var n = k.lower();
    if n = 'mcp-session-id' then result = this.sid; else result = this.heads[n]; end if;
  end fun;
end class;

class _FakeRes()
  var code = 0;
  var headers = new [];
  var hdrs = new [];
  var bodyText = '';
  var sent = false;
  var server = nil;
  var sock = nil;
  fun status(c)
    code = c;
    result = this;
  end fun;
  fun header(k, v)
    headers.@add(k & ': ' & v);
    hdrs[k] = v;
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

class _FakeHttp()
  var raw = '';
  var closed = false;
  fun HttpCode(c)
    result = 'HTTP/1.1 200 OK' & 13.toChar() & 10.toChar();
  end fun;
  fun HttpHeaders(h)
    var s = '';
    for k: v in h do s &= k & ': ' & v & 13.toChar() & 10.toChar(); end do;
    result = s;
  end fun;
  fun Send(s, sock)
    raw &= s;
  end fun;
  fun close(sock)
    closed = true;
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

// ---- HTTP SSE / Origin through fake req/res
var q1 = _FakeReq('{"jsonrpc":"2.0","id":20,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"t","version":"0"}}}', nil);
q1.heads['accept'] = 'application/json, text/event-stream';
q1.heads['host'] = 't';
q1.heads['origin'] = 'http://t';
var s1 = _FakeRes();
s1.server = _FakeHttp();
s1.sock = 21;
_mcpPost(q1, s1);
?. s1.code = 200;
?. s1.sent;
?. s1.server.closed;
?. s1.server.raw.subpos('Content-Type: text/event-stream') >= 0;
?. s1.server.raw.subpos('Mcp-Session-Id: ') >= 0;
?. s1.server.raw.subpos('event: message') >= 0;
?. s1.server.raw.subpos('data: {"jsonrpc":"2.0","id":20') >= 0;
?. s1.server.raw.subpos('Content-Length') < 0;
var sid2 = s1.hdrs['Mcp-Session-Id'];

var q2 = _FakeReq('{"jsonrpc":"2.0","id":21,"method":"tools/list"}', sid2);
q2.heads['accept'] = 'application/json';
q2.heads['host'] = 't';
var s2 = _FakeRes();
_mcpPost(q2, s2);
?. s2.code = 200;
?. s2.sent = false;
?. s2.bodyText.subpos('greet') >= 0;

var q3 = _FakeReq('{"jsonrpc":"2.0","id":22,"method":"tools/list"}', sid2);
q3.heads['accept'] = 'text/event-stream';
q3.heads['host'] = 't';
var s3 = _FakeRes();
s3.server = _FakeHttp();
s3.sock = 22;
_mcpPost(q3, s3);
?. s3.sent;
?. s3.server.closed;
?. s3.server.raw.subpos('event: message') >= 0;
?. s3.server.raw.subpos('greet') >= 0;

var q4 = _FakeReq('{"jsonrpc":"2.0","id":23,"method":"tools/list"}', sid2);
q4.heads['host'] = 't';
q4.heads['origin'] = 'http://evil';
var s4 = _FakeRes();
s4.server = _FakeHttp();
s4.sock = 23;
_mcpPost(q4, s4);
?. s4.code = 403;
?. s4.sent = false;
?. s4.bodyText.subpos('invalid origin') >= 0;
?. s4.server.raw = '';

var q5 = _FakeReq('{"jsonrpc":"2.0","method":"notifications/initialized"}', sid2);
q5.heads['accept'] = 'text/event-stream';
q5.heads['host'] = 't';
var s5 = _FakeRes();
_mcpPost(q5, s5);
?. s5.code = 202;
?. s5.sent = false;

var g1 = _FakeReq('', nil);
g1.heads['host'] = 't';
g1.heads['origin'] = 'http://t';
var gr1 = _FakeRes();
_mcpGet(g1, gr1);
?. gr1.code = 405;

var g2 = _FakeReq('', nil);
g2.heads['host'] = 't';
g2.heads['origin'] = 'http://evil';
var gr2 = _FakeRes();
_mcpGet(g2, gr2);
?. gr2.code = 403;
