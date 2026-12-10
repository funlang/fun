// fun/lib/http-server: self-driven checks. Raw requests go out over
// ConnectSocket and the server is pumped with runOnce (single-threaded), so
// every assertion prints a boolean -- a stable snapshot with no external
// client.
use 'fun/lib/http-server.fun';
use 'fun/lib/http-auth.fun';
use 'fun/lib/lib-base64.fun';

fun hasRe(s, re)
  result = false;
  if s =~ re then result = true; end if;
end fun;

fun pump(s, n)
  for i = 1 to n loop
    exit when s.runOnce(300) = 0;
  end loop;
end fun;

fun rq(port, raw)
  var c = ConnectSocket('127.0.0.1', port);
  SendAll(c, raw.escape());
  result = c;
end fun;

fun getReq(port, path)
  result = rq(port, 'GET ' & path & ' HTTP/1.1\r\nHost: t\r\n\r\n');
end fun;

// Client-to-server WebSocket frame: FIN+opcode, masked payload.
fun wsFrame(op, s)
  var m = new [0x12, 0x34, 0x56, 0x78];
  var mask = 0x12.toChar() & 0x34.toChar() & 0x56.toChar() & 0x78.toChar();
  var n = s.length();
  var h = op.toChar();
  if n <= 125 then
    h &= (0x80 bit or n).toChar();
  elsif n <= 65535 then
    h &= (0x80 bit or 126).toChar() & ((n >> 8) bit and 0xff).toChar() & (n bit and 0xff).toChar();
  else
    h &= (0x80 bit or 127).toChar();
    for i = 0 to 7 do
      h &= ((n >> (56 - i * 8)) bit and 0xff).toChar();
    end do;
  end if;
  var out = '';
  for i = 0 to n - 1 do
    out &= (s.toByte(i) bit xor m[i mod 4]).toChar();
  end do;
  result = h & mask & out;
end fun;

fun wsHandshake(port, path)
  result = rq(port, 'GET ' & path & ' HTTP/1.1\r\nHost: t\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n');
end fun;

//--------------------------------------------------------------
// handlers and middleware
//--------------------------------------------------------------
var order = '';

fun mwA(req, res, nx)
  order &= 'A>';
  nx();
  order &= '<A';
end fun;

fun authMw(req, res, nx)
  order &= 'a>';
  if req.header('token') <> 'secret' then
    res.status(401).text('unauthorized');
  else
    nx();
    order &= '<a';
  end if;
end fun;

fun hello(req, res)
  res.text('hello');
end fun;

fun ordersH(req, res)
  res.text('orders');
end fun;

fun userH(req, res)
  res.json([id: req.param('id')]);
end fun;

fun echoH(req, res)
  res.text('echo:' & req.body);
end fun;

fun queryH(req, res)
  res.text('q=' & req.query('q') & ';z=' & req.query('z'));
end fun;

fun formH(req, res)
  var f = req.form();
  res.text('a=' & f['a'] & ';b=' & f['b']);
end fun;

fun cookiesH(req, res)
  res.text(req.cookie('a') & ':' & req.cookie('b'));
end fun;

fun setCookiesH(req, res)
  res.cookie('sid', 'abc', [path: '/', httpOnly: true, sameSite: 'Lax']);
  res.cookie('theme', 'dark', [path: '/']);
  res.text('cookies');
end fun;

fun clearCookieH(req, res)
  res.clearCookie('sid', [path: '/']);
  res.text('cleared');
end fun;

fun multiH(req, res)
  res.addHeader('X-Multi', 'one').addHeader('X-Multi', 'two').text('multi');
end fun;

fun badHeaderH(req, res)
  res.header('X-Bad', 'a' & 13.toChar() & 10.toChar() & 'X-Injected: b');
  res.text('bad');
end fun;

fun noContentH(req, res)
  res.status(204).header('X-Test', 'yes').send('ignored');
end fun;

fun notModifiedH(req, res)
  res.status(304).header('X-Test', 'yes').send('ignored');
end fun;

fun dupContentTypeH(req, res)
  res.header('content-type', 'application/vnd.api+json');
  res.json([ok: true]);
end fun;

fun dupContentLengthH(req, res)
  res.header('Content-Length', '999');
  res.text('hello');
end fun;

fun nulHeaderH(req, res)
  res.header('X-Bad', 'a' & 0.toChar() & 'b');
  res.text('bad');
end fun;

fun acceptH(req, res)
  res.text(req.header('accept') or '');
end fun;

fun fmtJsonH(req, res)
  res.json([ok: true, n: 2], [pretty: 1]);
end fun;

fun fmtScalarH(req, res)
  res.json('hello');
end fun;

fun fmtXmlH(req, res)
  res.xml('<ok>1</ok>');
end fun;

fun fmtFdH(req, res)
  res.fd([a: 1, b: 'x']);
end fun;

fun fmtRawH(req, res)
  res.json('{"x":1}', [raw: true]);
end fun;

fun fmtAcceptsH(req, res)
  var a = req.accepts(['json', 'xml']);
  if a = nil then res.text('none'); else res.text(a); end if;
end fun;

fun fmtNegotiateH(req, res)
  var f = res.negotiate(req, [json: true, xml: true]);
  if f = nil then return; end if;
  if f = 'json' then
    res.json([fmt: 'json']);
  elsif f = 'xml' then
    res.xml('<fmt>xml</fmt>');
  end if;
end fun;

fun fmtFileH(req, res)
  res.file('/tmp/fun-http-format-file.txt');
end fun;

fun fmtFileDownloadH(req, res)
  res.file('/tmp/fun-http-format-file.txt', [download: 'x.txt', maxAge: 60]);
end fun;

fun fmtSseH(req, res)
  var e = res.sse();
  e.send('hello');
  e.send('two', [event: 'tick', id: '7']);
  e.json([ok: true]);
  e.comment('done');
  e.close();
end fun;

var users = new [];
var ua = new [];
ua['pass'] = 'secret';
ua['name'] = 'alice';
ua['roles'] = new [];
ua['roles']['admin'] = true;
users['alice'] = ua;

var ub = new [];
ub['pass'] = 'p:a';
ub['name'] = 'bob';
ub['roles'] = new [];
users['bob'] = ub;

fun verifyBasic(req, c)
  var u = users[c['user']];
  if u = nil or u['pass'] <> c['pass'] then
    result = false;
    return;
  end if;
  var p = new [];
  p['ok'] = true;
  p['user'] = u['name'];
  p['roles'] = u['roles'];
  result = p;
end fun;

fun verifyBlocked(req, c)
  if c['user'] = 'blocked' then
    var r = new [];
    r['status'] = 403;
    r['message'] = 'blocked by policy';
    var hs = new [];
    hs['X-Reason'] = 'policy';
    r['headers'] = hs;
    result = r;
  else
    result = verifyBasic(req, c);
  end if;
end fun;

fun verifyTrue(req, c)
  result = true;
end fun;

fun verifyCustom(req, c)
  var r = new [];
  r['status'] = 401;
  r['message'] = 'custom unauthorized';
  var hs = new [];
  hs['WWW-Authenticate'] = 'Basic realm="custom"';
  r['headers'] = hs;
  result = r;
end fun;

fun defaultWho(req, res)
  res.json([user: req.auth['user'], scheme: req.auth['scheme']]);
end fun;

fun secureMe(req, res)
  res.json([user: req.auth['user'], admin: req.auth['roles']['admin']]);
end fun;

fun optionalWho(req, res)
  if req.auth = nil then
    res.text('anonymous');
  else
    res.text('user:' & req.auth['user']);
  end if;
end fun;

fun rawWho(req, res)
  if req.credentials = nil then
    res.text('no-cred');
  else
    res.text('user:' & req.credentials['user']);
  end if;
end fun;

fun boom(req, res)
  raise 'kaboom';
end fun;

var fixture = '/tmp/fun-http-fixture.txt';
fixture.save('static file');
var fmtFile = '/tmp/fun-http-format-file.txt';
fmtFile.save('0123456789');

var s = HttpServer(0);
s.Use(mwA);
s.get('/', hello);
s.get('/users/:id', userH);
s.post('/echo', echoH);
s.get('/query', queryH);
s.post('/form', formH);
s.get('/cookies', cookiesH);
s.get('/setcookies', setCookiesH);
s.get('/clearcookie', clearCookieH);
s.get('/multi', multiH);
s.get('/badheader', badHeaderH);
s.get('/boom', boom);
s.get('/204', noContentH);
s.get('/304', notModifiedH);
s.get('/dupct', dupContentTypeH);
s.get('/dupcl', dupContentLengthH);
s.get('/nulheader', nulHeaderH);
s.get('/accept', acceptH);
s.get('/fmt/json', fmtJsonH);
s.get('/fmt/scalar', fmtScalarH);
s.get('/fmt/xml', fmtXmlH);
s.get('/fmt/fd', fmtFdH);
s.get('/fmt/raw', fmtRawH);
s.get('/fmt/accepts', fmtAcceptsH);
s.get('/fmt/negotiate', fmtNegotiateH);
s.get('/fmt/file', fmtFileH);
s.get('/fmt/file-download', fmtFileDownloadH);
s.get('/fmt/sse', fmtSseH);
var wsOpen = 0;
var wsClosed = 0;
var wsRoom = '';
s.ws('/ws/echo', (c) {
  c.onOpen((x) { wsOpen += 1; });
  c.onText((m) { c.send('echo:' & m); });
  c.onBinary((b) { c.sendBinary('bin:' & b); });
  c.onClose((code) { wsClosed = code; });
});
s.ws('/ws/:room', (c) {
  wsRoom = c.param('room') & '?' & (c.query('x') or '');
  c.onOpen((x) { c.send('open:' & c.param('room')); });
});
s.ws('/ws/small', [maxPayload: 4], (c) {
  c.onText((m) { c.send(m); });
});
var secure = s.group('/secure');
secure.Use(HttpBasicAuth(verifyBasic, [realm: 'api']));
secure.get('/me', secureMe);
var opt = s.group('/opt');
opt.Use(HttpBasicAuth(verifyBasic, [realm: 'opt', optional: true]));
opt.get('/who', optionalWho);
var raw = s.group('/raw');
raw.Use(HttpBasicAuth());
raw.get('/who', rawWho);
var blocked = s.group('/blocked');
blocked.Use(HttpBasicAuth(verifyBlocked, [realm: 'blocked']));
blocked.get('/me', secureMe);
var dflt = s.group('/default');
dflt.Use(HttpBasicAuth(verifyTrue, [realm: 'def']));
dflt.get('/who', defaultWho);
var cust = s.group('/custom');
cust.Use(HttpBasicAuth(verifyCustom, [realm: 'ignored']));
cust.get('/me', hello);
var api = s.group('/api');
api.Use(authMw);
api.get('/orders', ordersH);
s.static('/assets', '/tmp');

var p = s.listen();
?. 'port > 0: ' & (p > 0);

//--------------------------------------------------------------
// 1. plain GET + middleware order
//--------------------------------------------------------------
var c1 = getReq(p, '/');
pump(s, 5);
var r1 = RecvSome(c1, 4096);
?. 'get 200: ' & hasRe(r1, %^HTTP/1\.1\x20200%);
?. 'get body: ' & hasRe(r1, %\r\n\r\nhello$%);
?. 'order1: ' & order;
CloseSocket(c1);

//--------------------------------------------------------------
// 2. path parameter
//--------------------------------------------------------------
var c2 = getReq(p, '/users/42');
pump(s, 5);
var r2 = RecvSome(c2, 4096);
?. 'param 200: ' & hasRe(r2, %^HTTP/1\.1\x20200%);
?. 'param json: ' & hasRe(r2, %"id":"42"%);
CloseSocket(c2);

//--------------------------------------------------------------
// 3. no route -> 404, extra segment -> 404, HEAD -> 405 (no fallback)
//--------------------------------------------------------------
var c3 = getReq(p, '/missing');
pump(s, 5);
var r3 = RecvSome(c3, 4096);
?. 'missing 404: ' & hasRe(r3, %^HTTP/1\.1\x20404%);
CloseSocket(c3);

var c4 = getReq(p, '/users/42/extra');
pump(s, 5);
var r4 = RecvSome(c4, 4096);
?. 'extra-seg 404: ' & hasRe(r4, %^HTTP/1\.1\x20404%);
CloseSocket(c4);

var c5 = rq(p, 'HEAD / HTTP/1.1\r\nHost: t\r\n\r\n');
pump(s, 5);
var r5 = RecvSome(c5, 4096);
?. 'head 200: ' & hasRe(r5, %^HTTP/1\.1\x20200%);
?. 'head cl: ' & hasRe(r5, %Content-Length:\x205%);
?. 'head no body: ' & (r5.subpos('hello') < 0);
CloseSocket(c5);

var c5m = rq(p, 'HEAD /missing HTTP/1.1\r\nHost: t\r\n\r\n');
pump(s, 5);
var r5m = RecvSome(c5m, 4096);
?. 'head missing 404: ' & hasRe(r5m, %^HTTP/1\.1\x20404%);
?. 'head missing no body: ' & (r5m.subpos('not found') < 0);
CloseSocket(c5m);

//--------------------------------------------------------------
// 3b. body-less statuses and case-insensitive header handling
//--------------------------------------------------------------
var c204 = getReq(p, '/204');
pump(s, 5);
var r204 = RecvSome(c204, 4096);
?. '204 status: ' & hasRe(r204, %^HTTP/1\.1\x20204%);
?. '204 no cl: ' & (r204.subpos('Content-Length') < 0);
?. '204 no body: ' & (r204.subpos('ignored') < 0);
CloseSocket(c204);

var c304 = getReq(p, '/304');
pump(s, 5);
var r304 = RecvSome(c304, 4096);
?. '304 status: ' & hasRe(r304, %^HTTP/1\.1\x20304%);
?. '304 no cl: ' & (r304.subpos('Content-Length') < 0);
?. '304 no body: ' & (r304.subpos('ignored') < 0);
CloseSocket(c304);

var cDct = getReq(p, '/dupct');
pump(s, 5);
var rDct = RecvSome(cDct, 4096);
?. 'dup ct custom: ' & hasRe(rDct, %application/vnd\.api\+json%);
?. 'dup ct no default: ' & (rDct.subpos('application/json') < 0);
CloseSocket(cDct);

var cDcl = getReq(p, '/dupcl');
pump(s, 5);
var rDcl = RecvSome(cDcl, 4096);
?. 'dup cl ignored: ' & (rDcl.subpos('999') < 0);
?. 'dup cl actual: ' & hasRe(rDcl, %Content-Length:\x205%);
CloseSocket(cDcl);

var cNul = getReq(p, '/nulheader');
pump(s, 5);
var rNul = RecvSome(cNul, 4096);
?. 'nul header 500: ' & hasRe(rNul, %^HTTP/1\.1\x20500%);
CloseSocket(cNul);

var cAcc = rq(p, 'GET /accept HTTP/1.1\r\nHost: t\r\nAccept: application/json\r\nAccept: text/html\r\n\r\n');
pump(s, 5);
var rAcc = RecvSome(cAcc, 4096);
?. 'accept joined: ' & (rAcc.subpos('application/json, text/html') >= 0);
CloseSocket(cAcc);

var cCl = rq(p, 'POST /echo HTTP/1.1\r\nHost: t\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\nx');
pump(s, 5);
var rCl = RecvSome(cCl, 4096);
?. 'dup request cl 400: ' & hasRe(rCl, %^HTTP/1\.1\x20400%);
CloseSocket(cCl);

var cTe = rq(p, 'POST /echo HTTP/1.1\r\nHost: t\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n');
pump(s, 5);
var rTe = RecvSome(cTe, 4096);
?. 'te request 400: ' & hasRe(rTe, %^HTTP/1\.1\x20400%);
CloseSocket(cTe);

//--------------------------------------------------------------
// 4. POST body
//--------------------------------------------------------------
var c6 = rq(p, 'POST /echo HTTP/1.1\r\nHost: t\r\nContent-Length: 4\r\n\r\nping');
pump(s, 5);
var r6 = RecvSome(c6, 4096);
?. 'post echo: ' & hasRe(r6, %echo:ping%);
CloseSocket(c6);

//--------------------------------------------------------------
// 5. method not allowed (only GET on /)
//--------------------------------------------------------------
var c7 = rq(p, 'DELETE / HTTP/1.1\r\nHost: t\r\n\r\n');
pump(s, 5);
var r7 = RecvSome(c7, 4096);
?. 'del 405: ' & hasRe(r7, %^HTTP/1\.1\x20405%);
?. 'order after 405: ' & order;
CloseSocket(c7);

//--------------------------------------------------------------
// 6. group: prefix + group middleware, short-circuit and pass-through
//--------------------------------------------------------------
var c8 = getReq(p, '/api/orders');
pump(s, 5);
var r8 = RecvSome(c8, 4096);
?. 'api no-token 401: ' & hasRe(r8, %^HTTP/1\.1\x20401%);
?. 'order after 401: ' & order;
CloseSocket(c8);

var c9 = rq(p, 'GET /api/orders HTTP/1.1\r\nHost: t\r\ntoken: secret\r\n\r\n');
pump(s, 5);
var r9 = RecvSome(c9, 4096);
?. 'api token 200: ' & hasRe(r9, %^HTTP/1\.1\x20200%);
?. 'api body: ' & hasRe(r9, %\r\n\r\norders$%);
?. 'order after 200: ' & order;
CloseSocket(c9);

//--------------------------------------------------------------
// 7. static files: hit, content-type, miss, traversal
//--------------------------------------------------------------
var c10 = getReq(p, '/assets/fun-http-fixture.txt');
pump(s, 5);
var r10 = RecvSome(c10, 4096);
?. 'static 200: ' & hasRe(r10, %^HTTP/1\.1\x20200%);
?. 'static ctype: ' & hasRe(r10, %Content-Type:\x20text/plain%);
?. 'static body: ' & hasRe(r10, %\r\n\r\nstatic\x20file$%);
CloseSocket(c10);

var c11 = getReq(p, '/assets/nope.txt');
pump(s, 5);
var r11 = RecvSome(c11, 4096);
?. 'static miss 404: ' & hasRe(r11, %^HTTP/1\.1\x20404%);
CloseSocket(c11);

var c12 = getReq(p, '/assets/../etc/hosts');
pump(s, 5);
var r12 = RecvSome(c12, 4096);
?. 'traversal 404: ' & hasRe(r12, %^HTTP/1\.1\x20404%);
CloseSocket(c12);

//--------------------------------------------------------------
// 8. handler error -> 500
//--------------------------------------------------------------
var c13 = getReq(p, '/boom');
pump(s, 5);
var r13 = RecvSome(c13, 4096);
?. 'boom 500: ' & hasRe(r13, %^HTTP/1\.1\x20500%);
?. 'boom no leak: ' & (r13.subpos('kaboom') < 0);
?. 'boom generic: ' & hasRe(r13, %Internal\x20Server\x20Error%);
CloseSocket(c13);

//--------------------------------------------------------------
// 9. URL/form decoding, cookies and multi-value headers
//--------------------------------------------------------------
var c14 = getReq(p, '/query?q=hello%20world&z=a+b');
pump(s, 5);
var r14 = RecvSome(c14, 4096);
?. 'query decoded: ' & hasRe(r14, %\r\n\r\nq=hello\x20world;z=a\x20b$%);
CloseSocket(c14);

// A second request must parse its own query table, not the previous one.
var c14b = getReq(p, '/query?q=second&z=b');
pump(s, 5);
var r14b = RecvSome(c14b, 4096);
?. 'query fresh: ' & hasRe(r14b, %\r\n\r\nq=second;z=b$%);
CloseSocket(c14b);

var fbody = 'a=1&b=hello%20world';
var c15 = rq(p, 'POST /form HTTP/1.1\r\nHost: t\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: ' & fbody.length() & '\r\n\r\n' & fbody);
pump(s, 5);
var r15 = RecvSome(c15, 4096);
?. 'form decoded: ' & hasRe(r15, %\r\n\r\na=1;b=hello\x20world$%);
CloseSocket(c15);

var c16 = rq(p, 'GET /cookies HTTP/1.1\r\nHost: t\r\nCookie: a=1; b=two\r\n\r\n');
pump(s, 5);
var r16 = RecvSome(c16, 4096);
?. 'cookies parsed: ' & hasRe(r16, %\r\n\r\n1:two$%);
CloseSocket(c16);

var c17 = getReq(p, '/setcookies');
pump(s, 5);
var r17 = RecvSome(c17, 4096);
?. 'cookie set sid: ' & hasRe(r17, %Set-Cookie:\x20sid=abc;\x20Path=/;\x20HttpOnly;\x20SameSite=Lax%);
?. 'cookie set theme: ' & hasRe(r17, %Set-Cookie:\x20theme=dark;\x20Path=/%);
CloseSocket(c17);

var c18 = getReq(p, '/clearcookie');
pump(s, 5);
var r18 = RecvSome(c18, 4096);
?. 'cookie cleared: ' & hasRe(r18, %Set-Cookie:\x20sid=;\x20Path=/;\x20Max-Age=0%);
CloseSocket(c18);

var c19 = getReq(p, '/multi');
pump(s, 5);
var r19 = RecvSome(c19, 4096);
?. 'multi header: ' & hasRe(r19, %X-Multi:\x20one\r\nX-Multi:\x20two%);
CloseSocket(c19);

var c20 = getReq(p, '/badheader');
pump(s, 5);
var r20 = RecvSome(c20, 4096);
?. 'bad header 500: ' & hasRe(r20, %^HTTP/1\.1\x20500%);
?. 'bad header no leak: ' & (r20.subpos('invalid header') < 0);
CloseSocket(c20);

//--------------------------------------------------------------
// 10. Basic auth middleware
//--------------------------------------------------------------
var goodB64 = Str2Base64('alice:secret');
var c21 = rq(p, 'GET /secure/me HTTP/1.1\r\nHost: t\r\nAuthorization: Basic ' & goodB64 & '\r\n\r\n');
pump(s, 5);
var r21 = RecvSome(c21, 4096);
?. 'auth ok 200: ' & hasRe(r21, %^HTTP/1\.1\x20200%);
?. 'auth user: ' & hasRe(r21, %"user":"alice"%);
?. 'auth role: ' & hasRe(r21, %"admin":true%);
CloseSocket(c21);

var c22 = getReq(p, '/secure/me');
pump(s, 5);
var r22 = RecvSome(c22, 4096);
?. 'auth missing 401: ' & hasRe(r22, %^HTTP/1\.1\x20401%);
?. 'auth challenge: ' & hasRe(r22, %WWW-Authenticate:\x20Basic\x20realm="api"%);
CloseSocket(c22);

var badB64 = Str2Base64('alice:wrong');
var c23 = rq(p, 'GET /secure/me HTTP/1.1\r\nHost: t\r\nAuthorization: Basic ' & badB64 & '\r\n\r\n');
pump(s, 5);
var r23 = RecvSome(c23, 4096);
?. 'auth wrong 401: ' & hasRe(r23, %^HTTP/1\.1\x20401%);
CloseSocket(c23);

var blockB64 = Str2Base64('blocked:x');
var c24 = rq(p, 'GET /blocked/me HTTP/1.1\r\nHost: t\r\nAuthorization: Basic ' & blockB64 & '\r\n\r\n');
pump(s, 5);
var r24 = RecvSome(c24, 4096);
?. 'auth blocked 403: ' & hasRe(r24, %^HTTP/1\.1\x20403%);
?. 'auth blocked header: ' & hasRe(r24, %X-Reason:\x20policy%);
?. 'auth blocked body: ' & hasRe(r24, %blocked\x20by\x20policy%);
CloseSocket(c24);

var c25 = getReq(p, '/opt/who');
pump(s, 5);
var r25 = RecvSome(c25, 4096);
?. 'auth optional anonymous: ' & hasRe(r25, %\r\n\r\nanonymous$%);
CloseSocket(c25);

var c26 = rq(p, 'GET /opt/who HTTP/1.1\r\nHost: t\r\nAuthorization: Basic ' & goodB64 & '\r\n\r\n');
pump(s, 5);
var r26 = RecvSome(c26, 4096);
?. 'auth optional user: ' & hasRe(r26, %\r\n\r\nuser:alice$%);
CloseSocket(c26);

var c26b = rq(p, 'GET /opt/who HTTP/1.1\r\nHost: t\r\nAuthorization: Basic !!!\r\n\r\n');
pump(s, 5);
var r26b = RecvSome(c26b, 4096);
?. 'auth optional bad 401: ' & hasRe(r26b, %^HTTP/1\.1\x20401%);
CloseSocket(c26b);

var c27 = getReq(p, '/raw/who');
pump(s, 5);
var r27 = RecvSome(c27, 4096);
?. 'auth parse-only empty: ' & hasRe(r27, %\r\n\r\nno-cred$%);
CloseSocket(c27);

var c28 = rq(p, 'GET /raw/who HTTP/1.1\r\nHost: t\r\nAuthorization: Basic ' & goodB64 & '\r\n\r\n');
pump(s, 5);
var r28 = RecvSome(c28, 4096);
?. 'auth parse-only user: ' & hasRe(r28, %\r\n\r\nuser:alice$%);
CloseSocket(c28);

var c29 = rq(p, 'GET /secure/me HTTP/1.1\r\nHost: t\r\nAuthorization: Basic !!!\r\n\r\n');
pump(s, 5);
var r29 = RecvSome(c29, 4096);
?. 'auth malformed 401: ' & hasRe(r29, %^HTTP/1\.1\x20401%);
CloseSocket(c29);

var c30 = rq(p, 'GET /secure/me HTTP/1.1\r\nHost: t\r\nAuthorization: basic ' & goodB64 & '\r\n\r\n');
pump(s, 5);
var r30 = RecvSome(c30, 4096);
?. 'auth lower scheme 200: ' & hasRe(r30, %^HTTP/1\.1\x20200%);
CloseSocket(c30);

var bobB64 = Str2Base64('bob:p:a');
var c31 = rq(p, 'GET /secure/me HTTP/1.1\r\nHost: t\r\nAuthorization: Basic ' & bobB64 & '\r\n\r\n');
pump(s, 5);
var r31 = RecvSome(c31, 4096);
?. 'auth colon pass 200: ' & hasRe(r31, %^HTTP/1\.1\x20200%);
?. 'auth colon user: ' & hasRe(r31, %"user":"bob"%);
CloseSocket(c31);

var c32 = rq(p, 'GET /default/who HTTP/1.1\r\nHost: t\r\nAuthorization: Basic ' & goodB64 & '\r\n\r\n');
pump(s, 5);
var r32 = RecvSome(c32, 4096);
?. 'auth default true 200: ' & hasRe(r32, %^HTTP/1\.1\x20200%);
?. 'auth default user: ' & hasRe(r32, %"user":"alice"%);
?. 'auth default scheme: ' & hasRe(r32, %"scheme":"basic"%);
CloseSocket(c32);

var customB64 = Str2Base64('custom:x');
var c33 = rq(p, 'GET /custom/me HTTP/1.1\r\nHost: t\r\nAuthorization: Basic ' & customB64 & '\r\n\r\n');
pump(s, 5);
var r33 = RecvSome(c33, 4096);
?. 'auth custom 401: ' & hasRe(r33, %^HTTP/1\.1\x20401%);
?. 'auth custom challenge: ' & hasRe(r33, %WWW-Authenticate:\x20Basic\x20realm="custom"%);
?. 'auth custom body: ' & hasRe(r33, %custom\x20unauthorized%);
CloseSocket(c33);

//--------------------------------------------------------------
// 10b. representation formats, negotiation, files, SSE
//--------------------------------------------------------------
var cFj = getReq(p, '/fmt/json');
pump(s, 5);
var rFj = RecvSome(cFj, 4096);
?. 'fmt json ct: ' & hasRe(rFj, %Content-Type:\x20application/json%);
?. 'fmt json body: ' & hasRe(rFj, %"ok":\x20*true%);
CloseSocket(cFj);

var cFs = getReq(p, '/fmt/scalar');
pump(s, 5);
var rFs = RecvSome(cFs, 4096);
?. 'fmt scalar json: ' & hasRe(rFs, %\r\n\r\n"hello"$%);
CloseSocket(cFs);

var cFx = getReq(p, '/fmt/xml');
pump(s, 5);
var rFx = RecvSome(cFx, 4096);
?. 'fmt xml ct: ' & hasRe(rFx, %Content-Type:\x20application/xml;\x20charset=utf-8%);
?. 'fmt xml body: ' & hasRe(rFx, %<ok>1</ok>%);
CloseSocket(cFx);

var cFd = getReq(p, '/fmt/fd');
pump(s, 5);
var rFd = RecvSome(cFd, 4096);
?. 'fmt fd ct: ' & hasRe(rFd, %Content-Type:\x20text/fd;\x20charset=utf-8%);
?. 'fmt fd body: ' & (rFd.subpos('a 1') >= 0 and rFd.subpos('b x') >= 0);
CloseSocket(cFd);

var cFraw = getReq(p, '/fmt/raw');
pump(s, 5);
var rFraw = RecvSome(cFraw, 4096);
?. 'fmt raw json: ' & hasRe(rFraw, %\r\n\r\n\{"x":1\}$%);
CloseSocket(cFraw);

var cFa = getReq(p, '/fmt/accepts');
pump(s, 5);
var rFa = RecvSome(cFa, 4096);
?. 'accepts default: ' & hasRe(rFa, %\r\n\r\njson$%);
CloseSocket(cFa);

var cFa2 = rq(p, 'GET /fmt/accepts HTTP/1.1\r\nHost: t\r\nAccept: application/xml\r\n\r\n');
pump(s, 5);
var rFa2 = RecvSome(cFa2, 4096);
?. 'accepts xml: ' & hasRe(rFa2, %\r\n\r\nxml$%);
CloseSocket(cFa2);

var cFa3 = rq(p, 'GET /fmt/accepts HTTP/1.1\r\nHost: t\r\nAccept: text/plain\r\n\r\n');
pump(s, 5);
var rFa3 = RecvSome(cFa3, 4096);
?. 'accepts none: ' & hasRe(rFa3, %\r\n\r\nnone$%);
CloseSocket(cFa3);

var cFn = rq(p, 'GET /fmt/negotiate HTTP/1.1\r\nHost: t\r\nAccept: application/xml\r\n\r\n');
pump(s, 5);
var rFn = RecvSome(cFn, 4096);
?. 'negotiate xml: ' & hasRe(rFn, %^HTTP/1\.1\x20200%);
?. 'negotiate xml ct: ' & hasRe(rFn, %Content-Type:\x20application/xml%);
?. 'negotiate vary: ' & hasRe(rFn, %Vary:\x20Accept%);
?. 'negotiate xml body: ' & hasRe(rFn, %<fmt>xml</fmt>%);
CloseSocket(cFn);

var cFn2 = rq(p, 'GET /fmt/negotiate HTTP/1.1\r\nHost: t\r\nAccept: text/plain\r\n\r\n');
pump(s, 5);
var rFn2 = RecvSome(cFn2, 4096);
?. 'negotiate 406: ' & hasRe(rFn2, %^HTTP/1\.1\x20406%);
CloseSocket(cFn2);

var cFf = getReq(p, '/fmt/file');
pump(s, 5);
var rFf = RecvSome(cFf, 4096);
?. 'file 200: ' & hasRe(rFf, %^HTTP/1\.1\x20200%);
?. 'file ct: ' & hasRe(rFf, %Content-Type:\x20text/plain;\x20charset=utf-8%);
?. 'file etag: ' & hasRe(rFf, %ETag:\x20W/"%);
?. 'file ranges: ' & hasRe(rFf, %Accept-Ranges:\x20bytes%);
?. 'file body: ' & hasRe(rFf, %\r\n\r\n0123456789$%);
var Fetag = rFf.match(%ETag:\x20([^\r\n]++)%).@(1);
CloseSocket(cFf);

var cFhead = rq(p, 'HEAD /fmt/file HTTP/1.1\r\nHost: t\r\n\r\n');
pump(s, 5);
var rFhead = RecvSome(cFhead, 4096);
?. 'file head cl: ' & hasRe(rFhead, %Content-Length:\x2010%);
?. 'file head no body: ' & (rFhead.subpos('0123456789') < 0);
CloseSocket(cFhead);

var cFrange = rq(p, 'GET /fmt/file HTTP/1.1\r\nHost: t\r\nRange: bytes=2-5\r\n\r\n');
pump(s, 5);
var rFrange = RecvSome(cFrange, 4096);
?. 'file range 206: ' & hasRe(rFrange, %^HTTP/1\.1\x20206%);
?. 'file range cr: ' & hasRe(rFrange, %Content-Range:\x20bytes\x202-5/10%);
?. 'file range body: ' & hasRe(rFrange, %\r\n\r\n2345$%);
CloseSocket(cFrange);

var cFbad = rq(p, 'GET /fmt/file HTTP/1.1\r\nHost: t\r\nRange: bytes=20-\r\n\r\n');
pump(s, 5);
var rFbad = RecvSome(cFbad, 4096);
?. 'file range 416: ' & hasRe(rFbad, %^HTTP/1\.1\x20416%);
?. 'file range 416 cr: ' & hasRe(rFbad, %Content-Range:\x20bytes\x20\*/10%);
CloseSocket(cFbad);

var cFinm = rq(p, 'GET /fmt/file HTTP/1.1\r\nHost: t\r\nIf-None-Match: ' & Fetag & '\r\n\r\n');
pump(s, 5);
var rFinm = RecvSome(cFinm, 4096);
?. 'file etag 304: ' & hasRe(rFinm, %^HTTP/1\.1\x20304%);
?. 'file etag 304 no body: ' & (rFinm.subpos('0123456789') < 0);
CloseSocket(cFinm);

var cFdl = getReq(p, '/fmt/file-download');
pump(s, 5);
var rFdl = RecvSome(cFdl, 4096);
?. 'file download: ' & hasRe(rFdl, %Content-Disposition:\x20attachment;\x20filename="x.txt"%);
?. 'file max-age: ' & hasRe(rFdl, %Cache-Control:\x20public,\x20max-age=60%);
CloseSocket(cFdl);

var cFss = getReq(p, '/fmt/sse');
pump(s, 5);
var rFss = RecvSome(cFss, 8192);
?. 'sse 200: ' & hasRe(rFss, %^HTTP/1\.1\x20200%);
?. 'sse ct: ' & hasRe(rFss, %Content-Type:\x20text/event-stream%);
?. 'sse no cl: ' & (rFss.subpos('Content-Length') < 0);
?. 'sse data: ' & hasRe(rFss, %data:\x20hello%);
?. 'sse event: ' & hasRe(rFss, %event:\x20tick%);
?. 'sse id: ' & hasRe(rFss, %id:\x207%);
?. 'sse json: ' & hasRe(rFss, %data:\x20\{"ok":true\}%);
?. 'sse comment: ' & hasRe(rFss, %:\x20done%);
CloseSocket(cFss);

//--------------------------------------------------------------
// 10b. WebSocket route: handshake, text, binary, ping, fragments, close
//--------------------------------------------------------------
var cws = wsHandshake(p, '/ws/echo');
pump(s, 5);
var rws = RecvSome(cws, 4096);
?. 'ws 101: ' & hasRe(rws, %^HTTP/1\.1\x20101%);
?. 'ws accept: ' & hasRe(rws, %Sec-WebSocket-Accept:\x20s3pPLMBiTxaQ9kYGzzhZRbK\+xOo=%);
?. 'ws open: ' & (wsOpen = 1);

?. 'ws text sent: ' & (SendAll(cws, wsFrame(0x81, 'hello')) = 11);
pump(s, 5);
var wText = RecvSome(cws, 4096);
?. 'ws text frame: ' & (wText.length() = 12 and wText.toByte(0) = 0x81 and wText.toByte(1) = 10 and wText.substr(2) = 'echo:hello');

?. 'ws bin sent: ' & (SendAll(cws, wsFrame(0x82, 'b1')) = 8);
pump(s, 5);
var wBin = RecvSome(cws, 4096);
?. 'ws bin frame: ' & (wBin.length() = 8 and wBin.toByte(0) = 0x82 and wBin.toByte(1) = 6 and wBin.substr(2) = 'bin:b1');

?. 'ws ping sent: ' & (SendAll(cws, wsFrame(0x89, 'hi')) = 8);
pump(s, 5);
var wPong = RecvSome(cws, 4096);
?. 'ws pong frame: ' & (wPong.length() = 4 and wPong.toByte(0) = 0x8a and wPong.toByte(1) = 2 and wPong.substr(2) = 'hi');

?. 'ws frag sent: ' & (SendAll(cws, wsFrame(0x01, 'he') & wsFrame(0x80, 'llo')) = 17);
pump(s, 5);
var wFrag = RecvSome(cws, 4096);
?. 'ws frag frame: ' & (wFrag.length() = 12 and wFrag.substr(2) = 'echo:hello');

var closePayload = ((1000 >> 8) bit and 0xff).toChar() & (1000 bit and 0xff).toChar();
?. 'ws close sent: ' & (SendAll(cws, wsFrame(0x88, closePayload)) = 8);
pump(s, 5);
var wClose = RecvSome(cws, 4096);
?. 'ws close frame: ' & (wClose.length() = 4 and wClose.toByte(0) = 0x88 and wClose.toByte(1) = 2);
?. 'ws close code: ' & (wsClosed = 1000);

// path parameters + query + a server-initiated frame on open
var croom = wsHandshake(p, '/ws/lobby?x=7');
pump(s, 5);
var rRoom = RecvSome(croom, 4096);
?. 'ws room 101: ' & hasRe(rRoom, %^HTTP/1\.1\x20101%);
?. 'ws room open frame: ' & (rRoom.subpos('open:lobby') >= 0);
?. 'ws room query: ' & (wsRoom = 'lobby?7');
CloseSocket(croom);

// maxPayload closes with 1009
var csmall = wsHandshake(p, '/ws/small');
pump(s, 5);
RecvSome(csmall, 4096);
SendAll(csmall, wsFrame(0x81, 'hello'));
pump(s, 5);
var wSmall = RecvSome(csmall, 4096);
?. 'ws max payload close: ' & (wSmall.length() >= 4 and wSmall.toByte(0) = 0x88 and wSmall.toByte(2) = 0x03 and wSmall.toByte(3) = 0xf1);

// unknown route is rejected before the upgrade
var cNo = wsHandshake(p, '/no-ws-route');
pump(s, 5);
var rNo = RecvSome(cNo, 4096);
?. 'ws unknown route 404: ' & hasRe(rNo, %^HTTP/1\.1\x20404%);
CloseSocket(cNo);

//--------------------------------------------------------------
// 11. address strings: 'ip:port' and ':port' (all interfaces)
//--------------------------------------------------------------
var s2 = HttpServer('127.0.0.1:0');
?. 'addr ip:port: ' & (s2.listen() > 0);
s2.stop();

var s3 = HttpServer(':0');
?. 'addr :port: ' & (s3.listen() > 0);
s3.stop();

s.stop();
?. 'ok';
