// lib-mcp-http: real-socket e2e. The server is pumped with runOnce and raw
// requests go out over ConnectSocket, so every assertion prints a stable
// boolean -- no external client. host-dependent: http-server listen/runOnce
// is POSIX-only today (the Windows runner skips this file).
use 'fun/lib/lib-mcp.fun';
use 'fun/lib/lib-mcp-http.fun';
use 'fun/lib/http-server.fun';
use 'fun/lib/lib-winsock.fun';

var CR = 13.toChar();
var CRLF = CR & 10.toChar();

fun pump(h, n)
  for i = 1 to n loop
    exit when h.runOnce(300) = 0;
  end loop;
end fun;

fun rq(port, raw)
  var c = ConnectSocket('127.0.0.1', port);
  SendAll(c, raw);
  result = c;
end fun;

fun postRaw(body, sid, accept, origin)
  var raw = 'POST /mcp HTTP/1.1' & CRLF;
  raw &= 'Host: t' & CRLF;
  raw &= 'Connection: close' & CRLF;
  raw &= 'Content-Type: application/json' & CRLF;
  raw &= 'Content-Length: ' & body.length() & CRLF;
  if sid <> nil then raw &= 'Mcp-Session-Id: ' & sid & CRLF; end if;
  if accept <> nil then raw &= 'Accept: ' & accept & CRLF; end if;
  if origin <> nil then raw &= 'Origin: ' & origin & CRLF; end if;
  raw &= CRLF & body;
  result = raw;
end fun;

fun getRaw(path, origin)
  var raw = 'GET ' & path & ' HTTP/1.1' & CRLF & 'Host: t' & CRLF & 'Connection: close' & CRLF;
  if origin <> nil then raw &= 'Origin: ' & origin & CRLF; end if;
  raw &= CRLF;
  result = raw;
end fun;

fun headerVal(s, name)
  var i = s.subpos(name & ': ');
  if i < 0 then result = ''; return; end if;
  var rest = s.substr(i + name.length() + 2);
  var e = rest.subpos(CR);
  if e < 0 then e = rest.length(); end if;
  result = rest.substr(0, e);
end fun;

fun greet(a)
  result = 'hi ' & (a.who or 'u');
end fun;

var s = McpServer();
s.addTool('greet', 'greets', new [type: 'object'], greet);
var h = McpHttpBind(s, '127.0.0.1:0');
var p = h.listen();
?. 'port > 0: ' & (p > 0);

// 1. initialize over SSE: session header, event frame, no Content-Length
var initBody = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"t","version":"0"}}}';
var c1 = rq(p, postRaw(initBody, nil, 'text/event-stream, application/json', 'http://t'));
pump(h, 5);
var r1 = RecvAll(c1);
CloseSocket(c1);
?. 'init sse 200: ' & (r1.subpos('HTTP/1.1 200') = 0);
?. 'init sse type: ' & (r1.subpos('Content-Type: text/event-stream') >= 0);
?. 'init sse event: ' & (r1.subpos('event: message') >= 0);
?. 'init sse data: ' & (r1.subpos('data: {"jsonrpc":"2.0","id":1') >= 0);
?. 'init sse no length: ' & (r1.subpos('Content-Length') < 0);
var sid = headerVal(r1, 'Mcp-Session-Id');
?. 'session id: ' & (sid <> '');

// 2. tools/list over SSE
var c2 = rq(p, postRaw('{"jsonrpc":"2.0","id":2,"method":"tools/list"}', sid, 'text/event-stream', nil));
pump(h, 5);
var r2 = RecvAll(c2);
CloseSocket(c2);
?. 'list sse event: ' & (r2.subpos('event: message') >= 0);
?. 'list sse tools: ' & (r2.subpos('"tools"') >= 0 and r2.subpos('greet') >= 0);

// 3. tools/list stays JSON without SSE Accept
var c3 = rq(p, postRaw('{"jsonrpc":"2.0","id":3,"method":"tools/list"}', sid, 'application/json', nil));
pump(h, 5);
var r3 = RecvSome(c3, 8192);
CloseSocket(c3);
?. 'list json 200: ' & (r3.subpos('HTTP/1.1 200') = 0);
?. 'list json type: ' & (r3.subpos('Content-Type: application/json') >= 0);
?. 'list json tools: ' & (r3.subpos('"tools"') >= 0 and r3.subpos('event: message') < 0);

// 4. cross-origin rejected before protocol work
var c4 = rq(p, postRaw('{"jsonrpc":"2.0","id":4,"method":"tools/list"}', sid, 'text/event-stream', 'http://evil'));
pump(h, 5);
var r4 = RecvSome(c4, 8192);
CloseSocket(c4);
?. 'origin 403: ' & (r4.subpos('HTTP/1.1 403') = 0 and r4.subpos('invalid origin') >= 0);
?. 'origin no sse: ' & (r4.subpos('event: message') < 0);

// 5. no Origin is allowed
var c5 = rq(p, postRaw('{"jsonrpc":"2.0","id":5,"method":"tools/list"}', sid, 'application/json', nil));
pump(h, 5);
var r5 = RecvSome(c5, 8192);
CloseSocket(c5);
?. 'no origin ok: ' & (r5.subpos('HTTP/1.1 200') = 0 and r5.subpos('greet') >= 0);

// 6. notification over SSE Accept still answers 202 without a stream
var c6 = rq(p, postRaw('{"jsonrpc":"2.0","method":"notifications/initialized"}', sid, 'text/event-stream', nil));
pump(h, 5);
var r6 = RecvSome(c6, 8192);
CloseSocket(c6);
?. 'notify 202: ' & (r6.subpos('HTTP/1.1 202') = 0 and r6.subpos('event: message') < 0);

// 7. HTTP error with SSE Accept stays text
var c7 = rq(p, postRaw('{"jsonrpc":"2.0","id":7,"method":"tools/list"}', nil, 'text/event-stream', nil));
pump(h, 5);
var r7 = RecvSome(c7, 8192);
CloseSocket(c7);
?. 'no session 400: ' & (r7.subpos('HTTP/1.1 400') = 0 and r7.subpos('event: message') < 0);

// 8. GET: same-origin 405, cross-origin 403
var c8 = rq(p, getRaw('/mcp', 'http://t'));
pump(h, 5);
var r8 = RecvSome(c8, 8192);
CloseSocket(c8);
?. 'get 405: ' & (r8.subpos('HTTP/1.1 405') = 0 and r8.subpos('Allow: POST') >= 0);

var c9 = rq(p, getRaw('/mcp', 'http://evil'));
pump(h, 5);
var r9 = RecvSome(c9, 8192);
CloseSocket(c9);
?. 'get 403: ' & (r9.subpos('HTTP/1.1 403') = 0);

h.stop();
