// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT

// http-server: an HTTP server framework with a platform-neutral import
// path. The `use` below resolves 'lib-winsock.fun' to the host's backend
// (Linux/macOS poll loop; Windows drives from the user32 message pump).
// Routing with path parameters and wildcards, middleware (global /
// per-group / per-route), route groups, a request/response pair, static
// files and a built-in access logger.
//
//     use 'fun/lib/http-server.fun';
//
//     fun hello(req, res) res.html('<h1>Hello from Fun!</h1>'); end fun;
//
//     var s = HttpServer(8080);   // or an address string: '0.0.0.0:8080'
//     s.Use(HttpLogger());
//     s.get('/', hello);
//
// Handlers and middleware are plain named functions (this Fun version has no
// anonymous functions with parameters):
//
//     fun user(req, res)
//       res.json([id: req.param('id')]);
//     end fun;
//     s.get('/users/:id', user);
//
//     fun auth(req, res, nx)          // nx: call to continue the chain
//       if req.header('token') <> 'secret' then
//         res.status(401).text('unauthorized');
//       else
//         nx();                       // before: pre-phase; after: post-phase
//       end if;
//     end fun;
//
//     var api = s.group('/api');      // route group: shared prefix
//     api.Use(auth);                  // and shared middleware
//     api.get('/orders', orders);
//
//     s.static('/assets', './public');
//     s.run();                        // bind + listen + blocking poll loop
//     // or: var port = s.listen(); ... s.runOnce(200) to drive yourself
//
// Notes:
//   * middleware is a function (req, res, nx) or a stateful object with a
//     run(req, res, nx) method; Use accepts either form.
//   * HttpServer.Use runs before route matching (all requests, including
//     404/405); HttpGroup.Use runs after a route matches. Put request-wide
//     middleware such as CORS on the server, before authentication.
//   * res.beforeSend(fn) runs fn(res, body) just before headers are written;
//     session/cookie middleware uses it to add or clear cookies.
//   * the middleware continuation parameter is named `nx` because `next`
//     (like `step`) is reserved by the language.
//   * routing rules: literal segments beat `:name` parameters, which beat the
//     `*` wildcard tail; a path that matches under another method answers 405
//     with Allow; no match answers 404. (`*` captures the remaining path in
//     req.param('*').)
//   * HEAD reuses the GET handler unless an explicit HEAD route exists. The
//     response keeps GET's Content-Length but sends no body. 204/304/1xx send
//     neither a body nor Content-Length; 205 sends Content-Length: 0.
//   * single-threaded poll loop: handlers must not block. The base keeps the
//     HTTP framing and keep-alive (lib-winsock-base).
//   * Windows: the winsock backend has no RunOnce/Run and its Start takes
//     (hwnd, message), so listen()/runOnce()/run() here run on Linux and
//     macOS today; wiring the Windows message-pump driver is a follow-up.
//
// Request/response API:
//   * req.query(k) and req.form() are URL-decoded; req.form() parses
//     application/x-www-form-urlencoded bodies on demand.
//   * req.multipart() parses multipart/form-data bodies on demand.
//   * req.cookies / req.cookie(k) read the Cookie header.
//   * res.cookie(name, value, opts) / res.clearCookie(name, opts) write
//     Set-Cookie; res.addHeader(k, v) appends multi-value headers.
//   * res.reply(name, value, opts) selects a representation from the format
//     table; res.json/xml/fd/form/binary are thin wrappers. res.file serves a
//     file with ETag, conditional GET and single-range support, and res.sse()
//     returns a server-sent-events writer.
//   * req.accepts(names) and res.negotiate(req, offers) use the same media
//     types for Accept negotiation; a miss answers 406.

use 'lib-winsock.fun';
use 'lib-regex.fun';
use 'lib-url.fun';
use 'lib-path.fun';
use 'fs.fun';
use 'http-multipart.fun';
use 'auth/util.fun';

var _HTTP_APP = nil;

//--------------------------------------------------------------
// helpers
//--------------------------------------------------------------
fun _isWs(c)
  result = c = 32 or c = 9 or c = 13 or c = 10;
end fun;

fun _trim(s)
  var n = s.length();
  var b = 0;
  while b < n and _isWs(s[b + 0.5]) do b += 1; end do;
  var e = n;
  while e > b and _isWs(s[e - 0.5]) do e -= 1; end do;
  result = s.substr(b, e - b);
end fun;

fun _segments(p)
  result = new [];
  var cur = '';
  for i = 0 to p.length() - 1 do
    var c = p.substr(i, 1);
    if c = '/' then
      if cur <> '' then result.@add(cur); end if;
      cur = '';
    else
      cur &= c;
    end if;
  end do;
  if cur <> '' then result.@add(cur); end if;
end fun;

fun _hexVal(c)
  result = '0123456789abcdef'.subpos(c.lower());
end fun;

// %XX and '+' (form/query encoding); invalid escapes stay literal
fun _urlDecode(s)
  var out = '';
  var i = 0;
  while i < s.length() do
    var c = s.substr(i, 1);
    if c = '+' then
      out &= ' ';
      i += 1;
    elsif c = '%' and i + 2 < s.length() then
      var hi = _hexVal(s.substr(i + 1, 1));
      var lo = _hexVal(s.substr(i + 2, 1));
      if hi >= 0 and lo >= 0 then
        out &= (hi * 16 + lo).toChar();
        i += 3;
      else
        out &= c;
        i += 1;
      end if;
    else
      out &= c;
      i += 1;
    end if;
  end do;
  result = out;
end fun;

fun _querySet(q)
  result = new [];
  for pair in split(/&/, q) do
    if pair <> '' then
      var i = pair.subpos('=');
      if i < 0 then
        result[_urlDecode(pair)] = '';
      else
        result[_urlDecode(pair.substr(0, i))] = _urlDecode(pair.substr(i + 1));
      end if;
    end if;
  end do;
end fun;

// Cookie: a=1; b=2 (values may be quoted)
fun _cookieSet(h)
  result = new [];
  if h = nil or h = '' then return; end if;
  for part in split(/;/, h) do
    var p = _trim(part);
    if p <> '' then
      var i = p.subpos('=');
      if i > 0 then
        var k = _trim(p.substr(0, i));
        var v = _trim(p.substr(i + 1));
        if v.length() >= 2 and v.substr(0, 1) = '"' and v.substr(v.length() - 1, 1) = '"' then
          v = v.substr(1, v.length() - 2);
        end if;
        result[k] = v;
      end if;
    end if;
  end do;
end fun;

fun _hasCtl(s)
  result = s.subpos(13.toChar()) >= 0 or s.subpos(10.toChar()) >= 0;
end fun;

// RFC 7230 token characters for header field names.
var _HTTP_TCHARS = "!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";

fun _isTChar(b)
  result = _HTTP_TCHARS.subpos(b.toChar()) >= 0;
end fun;

fun _checkHeader(k, v)
  var ks = '' & k;
  var vs = '' & v;
  if ks = '' or ks.length() > 256 then
    raise 'http-server: invalid header name or value';
  end if;
  for i = 0 to ks.length() - 1 do
    if not _isTChar(ks.toByte(i)) then
      raise 'http-server: invalid header name or value';
    end if;
  end do;
  for i = 0 to vs.length() - 1 do
    var b = vs.toByte(i);
    // HTAB is the only control character allowed in a field value.
    if (b < 32 and b <> 9) or b = 127 then
      raise 'http-server: invalid header name or value';
    end if;
  end do;
end fun;

// names: RFC token-ish; values: no control/separator characters
fun _cookieOk(s, isName)
  result = false;
  if _hasCtl(s) then return; end if;
  if isName and s = '' then return; end if;
  if isName then
    if s.subpos('=') >= 0 or s.subpos(';') >= 0 or s.subpos(',') >= 0 or
       s.subpos(' ') >= 0 or s.subpos(9.toChar()) >= 0 then return; end if;
  else
    if s.subpos(';') >= 0 or s.subpos(',') >= 0 or s.subpos(' ') >= 0 or
       s.subpos(9.toChar()) >= 0 or s.subpos('"') >= 0 then return; end if;
  end if;
  result = true;
end fun;

fun _checkAttr(v)
  var s = '' & v;
  if _hasCtl(s) or s.subpos(';') >= 0 then
    raise 'http-server: invalid cookie attribute';
  end if;
end fun;

fun _signedCookieKey(key)
  if key = nil or key.type() <> 8 or key.length() = 0 then
    raise 'http-server: signedCookie key must be a non-empty string';
  end if;
  result = true;
end fun;

fun _cookieSign(value, key)
  var v = AuthB64UrlEncode(value);
  result = v & '.' & AuthB64UrlEncode(AuthHmacSha256Raw(key, v));
end fun;

fun _cookieVerify(token, key)
  var r = new [];
  r.ok = false;
  r.error = 'invalid signed cookie';
  r.value = nil;
  if token = nil or token = '' then
    r.error = 'missing cookie';
    result = r;
    return;
  end if;
  var dot = token.subpos('.');
  if dot < 0 or dot + 1 >= token.length() then
    result = r;
    return;
  end if;
  if token.substr(dot + 1).subpos('.') >= 0 then
    result = r;
    return;
  end if;
  var v = token.substr(0, dot);
  var sig = token.substr(dot + 1);
  try
    if not AuthBytesEqual(AuthHmacSha256Raw(key, v), AuthB64UrlDecode(sig)) then
      r.error = 'invalid signature';
      result = r;
      return;
    end if;
    r.value = AuthB64UrlDecode(v);
    r.ok = true;
    r.error = nil;
  except
    r.ok = false;
    r.error = 'invalid signed cookie';
    r.value = nil;
  end try;
  result = r;
end fun;

fun _cookieLine(name, value, opts, clear)
  var n = '' & name;
  var v = '' & value;
  if not _cookieOk(n, true) or not _cookieOk(v, false) then
    raise 'http-server: invalid cookie name or value';
  end if;
  var o = opts;
  if o = nil then o = new []; end if;
  var line = n & '=' & v;
  var path = o['path'];
  if path <> nil and path <> '' then
    _checkAttr(path);
    line &= '; Path=' & path;
  end if;
  var domain = o['domain'];
  if domain <> nil and domain <> '' then
    _checkAttr(domain);
    line &= '; Domain=' & domain;
  end if;
  if clear then
    line &= '; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT';
  else
    var ma = o['maxAge'];
    if ma <> nil then
      _checkAttr(ma);
      line &= '; Max-Age=' & ma;
    end if;
    var ex = o['expires'];
    if ex <> nil and ex <> '' then
      _checkAttr(ex);
      line &= '; Expires=' & ex;
    end if;
    if o['httpOnly'] then line &= '; HttpOnly'; end if;
    if o['secure'] then line &= '; Secure'; end if;
    var ss = o['sameSite'];
    if ss <> nil and ss <> '' then
      var sl = ss.lower();
      if sl = 'lax' then
        line &= '; SameSite=Lax';
      elsif sl = 'strict' then
        line &= '; SameSite=Strict';
      elsif sl = 'none' then
        line &= '; SameSite=None';
      else
        raise 'http-server: invalid SameSite value';
      end if;
    end if;
  end if;
  result = line;
end fun;

fun _joinList(a, b)
  var all = new [];
  if a <> nil then
    for m in a do all.@add(m); end do;
  end if;
  if b <> nil then
    for m in b do all.@add(m); end do;
  end if;
  result = all;
end fun;

//--------------------------------------------------------------
// representation formats and content negotiation
//
// The format table is the single source of media types and encoders used by
// the response helpers and by Accept negotiation. `res.send` stays the raw
// escape hatch.
//--------------------------------------------------------------
fun _httpMediaType(s)
  var x = _trim('' & s);
  var i = x.subpos(';');
  if i >= 0 then x = x.substr(0, i); end if;
  result = _trim(x).lower();
end fun;

// JSON scalars do not expose @toJson; wrap them in a one-entry set and take
// the encoded value back out. Objects and lists encode directly.
fun _httpJsonValue(v, level)
  var t = v.type();
  if t = 0 or t = 8 or t = 11 or t = 3 or t = 5 then
    var s = [v: v].@toJson(json: true);
    result = s.substr(5, s.length() - 6);
  else
    result = v.@toJson(level, json: true);
  end if;
end fun;

fun _httpEncJson(v, opts)
  var level = 0;
  if opts <> nil and opts['pretty'] <> nil then
    var p = opts['pretty'];
    if p.type() = 3 then
      level = p;
    elsif p then
      level = 1;
    end if;
  end if;
  result = _httpJsonValue(v, level);
end fun;

fun _httpEncFd(v, opts)
  var t = v.type();
  if t = 0 or t = 8 or t = 11 or t = 3 or t = 5 then
    var s = [v: v].@toJson(-1, fd: true);
    result = s.substr(2, s.length() - 3);
  else
    result = v.@toJson(-1, fd: true);
  end if;
end fun;

fun _httpScalarString(v)
  if v = nil then result = ''; return; end if;
  if v.type() = 8 or v.type() = 3 or v.type() = 5 or v.type() = 11 then
    result = '' & v;
    return;
  end if;
  raise 'http-server: value must be a scalar';
end fun;

fun _httpEncForm(m, opts)
  var out = '';
  if m = nil then result = ''; return; end if;
  for k: v in m do
    if out <> '' then out &= '&'; end if;
    out &= UrlEncode('' & k) & '=' & UrlEncode(_httpScalarString(v));
  end do;
  result = out;
end fun;

var _HTTP_FORMATS = [
  [name: 'json',   type: 'application/json',                           encode: _httpEncJson],
  [name: 'xml',    type: 'application/xml; charset=utf-8',             encode: nil],
  [name: 'fd',     type: 'text/fd; charset=utf-8',                     encode: _httpEncFd],
  [name: 'text',   type: 'text/plain; charset=utf-8',                  encode: nil],
  [name: 'html',   type: 'text/html; charset=utf-8',                   encode: nil],
  [name: 'csv',    type: 'text/csv; charset=utf-8',                    encode: nil],
  [name: 'form',   type: 'application/x-www-form-urlencoded; charset=utf-8', encode: _httpEncForm],
  [name: 'binary', type: 'application/octet-stream',                   encode: nil],
  [name: 'sse',    type: 'text/event-stream',                          encode: nil]
];

// Look a format up by short name or media type. Parameters are ignored.
fun _httpFormat(name)
  var key = _trim('' & name).lower();
  for f in _HTTP_FORMATS do
    if f['name'] = key then result = f; return; end if;
  end do;
  var mt = _httpMediaType(key);
  for f in _HTTP_FORMATS do
    if _httpMediaType(f['type']) = mt then result = f; return; end if;
  end do;
  result = nil;
end fun;

fun _httpMediaFor(name)
  var f = _httpFormat(name);
  if f <> nil then result = _httpMediaType(f['type']);
  else result = _httpMediaType('' & name); end if;
end fun;

fun _httpString(v)
  if v = nil then result = ''; return; end if;
  if v.type() <> 8 then raise 'http-server: body must be a string'; end if;
  result = v;
end fun;

fun _httpEncodeBody(f, v, opts)
  if opts <> nil and opts['raw'] then
    result = _httpString(v);
    return;
  end if;
  var enc = f['encode'];
  if enc <> nil then
    result = enc(v, opts);
  else
    result = _httpString(v);
  end if;
end fun;

// Parse an Accept header into media ranges. q is kept as an integer in
// thousandths so comparisons need no floats.
fun _httpAcceptRanges(h)
  result = new [];
  if h = nil or _trim(h) = '' then
    result.@add([type: '*', sub: '*', q: 1000, spec: 0, pos: 0]);
    return;
  end if;
  var pos = 0;
  for part in split(/,/, h) do
    var p = _trim(part);
    if p <> '' then
      var segs = split(/;/, p);
      var media = _trim(segs[0]).lower();
      var q = 1000;
      for i = 1 to segs.@count() - 1 do
        var a = _trim(segs[i]);
        if a.lower().subpos('q=') = 0 then
          var qv = _trim(a.substr(2)).toNum();
          if qv < 0 then
            q = 0;
          elsif qv > 1 then
            q = 1000;
          else
            q = qv * 1000;
          end if;
        end if;
      end do;
      var slash = media.subpos('/');
      if slash > 0 then
        var ty = media.substr(0, slash);
        var su = media.substr(slash + 1);
        var spec = -1;
        if ty = '*' and su = '*' then
          spec = 0;
        elsif ty <> '*' and su = '*' then
          spec = 1;
        elsif ty <> '*' and su <> '*' then
          spec = 2;
        end if;
        if spec >= 0 then
          result.@add([type: ty, sub: su, q: q, spec: spec, pos: pos]);
          pos += 1;
        end if;
      end if;
    end if;
  end do;
end fun;

// Most specific matching range wins, so `text/html;q=0` beats `text/*;q=1`.
fun _httpAcceptMatch(ranges, media)
  var mt = _httpMediaType(media);
  var slash = mt.subpos('/');
  if slash <= 0 then result = nil; return; end if;
  var ty = mt.substr(0, slash);
  var su = mt.substr(slash + 1);
  var best = nil;
  var bestSpec = -1;
  var bestQ = -1;
  for r in ranges do
    var spec = -1;
    if r['type'] = '*' and r['sub'] = '*' then
      spec = 0;
    elsif r['type'] = ty and r['sub'] = '*' then
      spec = 1;
    elsif r['type'] = ty and r['sub'] = su then
      spec = 2;
    end if;
    if spec >= 0 and (spec > bestSpec or (spec = bestSpec and r['q'] > bestQ)) then
      best = r;
      bestSpec = spec;
      bestQ = r['q'];
    end if;
  end do;
  result = best;
end fun;

// Pick one offered name (format name or media type) for an Accept header.
fun _httpChoose(ranges, names)
  var best = nil;
  var bestQ = -1;
  var bestSpec = -1;
  for n in names do
    var r = _httpAcceptMatch(ranges, _httpMediaFor(n));
    if r <> nil and r['q'] > 0 then
      if r['q'] > bestQ or (r['q'] = bestQ and r['spec'] > bestSpec) then
        best = n;
        bestQ = r['q'];
        bestSpec = r['spec'];
      end if;
    end if;
  end do;
  result = best;
end fun;

//--------------------------------------------------------------
// files (metadata helpers)
//--------------------------------------------------------------
fun _httpFnv1a(s)
  var h = 2166136261;
  for i = 0 to s.length() - 1 do
    h = (h bit xor s.toByte(i)) * 16777619;
    h = h bit and 0xFFFFFFFF;
  end do;
  result = h;
end fun;

fun _httpEtag(s)
  result = 'W/"' & s.length() & '-' & _httpFnv1a(s) & '"';
end fun;

fun _httpWeakTag(t)
  var s = _trim('' & t);
  if s.length() >= 2 and s.substr(0, 2).lower() = 'w/' then
    s = _trim(s.substr(2));
  end if;
  result = s;
end fun;

fun _httpEtagMatch(h, tag)
  if h = nil then result = false; return; end if;
  var want = _httpWeakTag(tag);
  for part in split(/,/, h) do
    var t = _trim(part);
    if t = '*' or _httpWeakTag(t) = want then
      result = true;
      return;
    end if;
  end do;
  result = false;
end fun;

fun _httpEtagStrongMatch(h, tag)
  if h = nil then result = false; return; end if;
  var want = _trim(tag);
  for part in split(/,/, h) do
    if _trim(part) = want then result = true; return; end if;
  end do;
  result = false;
end fun;

fun _httpParseRange(h, size)
  var r = [ok: false, bad: false, start: 0, stop: 0];
  if h = nil or _trim(h) = '' then result = r; return; end if;
  var s = _trim(h);
  if s.length() < 6 or s.substr(0, 6).lower() <> 'bytes=' then
    result = r;
    return;
  end if;
  if size <= 0 then r.bad = true; result = r; return; end if;
  var spec = _trim(s.substr(6));
  // Multiple ranges would need multipart/byteranges; serve the full body.
  if spec.subpos(',') >= 0 then result = r; return; end if;
  var dash = spec.subpos('-');
  if dash < 0 then r.bad = true; result = r; return; end if;
  var a = _trim(spec.substr(0, dash));
  var b = _trim(spec.substr(dash + 1));
  if a = '' then
    if b = '' or not (b =~ /^\d+$/) then r.bad = true; result = r; return; end if;
    var n = b.toNum();
    if n <= 0 then r.bad = true; result = r; return; end if;
    if n > size then n = size; end if;
    r.start = size - n;
    r.stop = size - 1;
  else
    if not (a =~ /^\d+$/) then r.bad = true; result = r; return; end if;
    r.start = a.toNum();
    if r.start >= size then r.bad = true; result = r; return; end if;
    if b = '' then
      r.stop = size - 1;
    else
      if not (b =~ /^\d+$/) then r.bad = true; result = r; return; end if;
      r.stop = b.toNum();
      if r.stop < r.start then r.bad = true; result = r; return; end if;
      if r.stop >= size then r.stop = size - 1; end if;
    end if;
  end if;
  r.ok = true;
  result = r;
end fun;

fun _httpQuotedName(s)
  var out = '';
  for i = 0 to s.length() - 1 do
    var c = s.substr(i, 1);
    if c = '"' or c = 92.toChar() then out &= 92.toChar() & c;
    else out &= c; end if;
  end do;
  result = out;
end fun;

//--------------------------------------------------------------
// routing
//--------------------------------------------------------------
class HttpRoute()
  var method = '';
  var segs   = nil;    // pattern segments; ':name' parameter, '*' wildcard tail
  var handler = nil;
  var mws    = nil;    // group middleware captured at registration
  var arg    = nil;    // per-route configuration (static files use it)
end class;

// pattern vs request segments: a params set on match (possibly empty), nil on no match
fun _matchPath(segs, pat)
  var n = pat.@count();
  var wild = n > 0 and pat[n - 1] = '*';
  if wild then n -= 1; end if;
  if segs.@count() < n or (not wild and segs.@count() > n) then
    result = nil;
    return;
  end if;
  var ps = new [];
  for i = 0 to n - 1 do
    var p = pat[i];
    if p.substr(0, 1) = ':' then
      ps[p.substr(1)] = segs[i];
    elsif p <> segs[i] then
      result = nil;
      return;
    end if;
  end do;
  if wild then
    var rest = '';
    for i = n to segs.@count() - 1 do
      if i > n then rest &= '/'; end if;
      rest &= segs[i];
    end do;
    ps['*'] = rest;
  end if;
  result = ps;
end fun;

// specificity: literal segments beat parameters, parameters beat wildcards;
// earlier segments weigh more.
fun _scorePath(pat)
  var sc = 0;
  for i = 0 to pat.@count() - 1 do
    var p = pat[i];
    sc *= 3;
    if p = '*' then
      sc += 0;
    elsif p.substr(0, 1) = ':' then
      sc += 1;
    else
      sc += 2;
    end if;
  end do;
  result = sc;
end fun;

// run the middleware chain, then the handler; nx is a zero-argument thunk.
// A middleware is a function (req, res, nx) or an object with a run method
// (stateful middleware such as auth options).
fun _runChain(mws, i, req, res, h)
  if mws = nil or i >= mws.@count() then
    h(req, res);
  else
    var m = mws[i];
    if m.run <> nil then
      m.run(req, res, -> _runChain(mws, i + 1, req, res, h));
    else
      m(req, res, -> _runChain(mws, i + 1, req, res, h));
    end if;
  end if;
end fun;

// route dispatch after the global middleware chain
fun _dispatchFinal(req, res)
  _dispatch(_HTTP_APP, req, res);
end fun;

fun _dispatch(app, req, res)
  var segs = _segments(req.path);
  var best = nil;
  var bestSc = -1;
  var allow = new [];
  for rt in app.routes do
    var ps = _matchPath(segs, rt.segs);
    if ps <> nil then
      if rt.method = req.method then
        var sc = _scorePath(rt.segs);
        if sc > bestSc then
          best   = rt;
          bestSc = sc;
          req.params = ps;
        end if;
      else
        allow.@add(rt.method);
      end if;
    end if;
  end do;

  // HEAD is GET without the body. Prefer an explicit HEAD route (handled
  // above), otherwise reuse the GET handler.
  if best = nil and req.method = 'HEAD' then
    for rt in app.routes do
      if rt.method = 'GET' then
        var gps = _matchPath(segs, rt.segs);
        if gps <> nil then
          var gsc = _scorePath(rt.segs);
          if gsc > bestSc then
            best   = rt;
            bestSc = gsc;
            req.params = gps;
          end if;
        end if;
      end if;
    end do;
  end if;

  if best = nil then
    if allow.@count() > 0 then
      var av = '';
      var seen = new [];
      for m in allow do
        if seen[m] = nil then
          if av <> '' then av &= ', '; end if;
          av &= m;
          seen[m] = true;
        end if;
      end do;
      if seen['GET'] <> nil and seen['HEAD'] = nil then
        av &= ', HEAD';
      end if;
      res.status(405).header('Allow', av).text('method not allowed');
    else
      res.status(404).text('not found');
    end if;
    return;
  end if;

  req.route = best;
  _runChain(best.mws, 0, req, res, best.handler);
end fun;

//--------------------------------------------------------------
// request / response
//--------------------------------------------------------------
class HttpReq()
  var method = 'GET';
  var path   = '/';      // target path, without the query string
  var raw    = '';       // the request target as sent (with query)
  var body   = '';
  var sock   = nil;
  var route  = nil;      // the HttpRoute that matched
  var params = nil;      // :name matches (filled by the router)
  var queryS = nil;      // set: query parameters
  var headS  = nil;      // set: lowercased header names
  var cookies = nil;     // set: request cookies
  var formS  = nil;      // set: urlencoded form, parsed on demand
  var multipartS = nil;  // set: multipart/form-data, parsed on demand

  fun header(k)
    result = headS[k.lower()];
  end fun;

  fun query(k)
    // Always read the table installed by onGet for this request. Reading it
    // through `this` keeps the lookup explicit and cannot pick up a stale
    // module-level binding.
    result = this.queryS[k];
  end fun;

  fun cookie(k)
    result = cookies[k];
  end fun;

  fun signedCookie(name, key)
    _signedCookieKey(key);
    result = _cookieVerify(cookie(name), key);
  end fun;

  fun form()
    if formS = nil then
      formS = new [];
      var ct = header('content-type') or '';
      if ct.lower().subpos('application/x-www-form-urlencoded') = 0 then
        formS = _querySet(body);
      end if;
    end if;
    result = formS;
  end fun;

  fun multipart()
    if multipartS = nil then
      multipartS = HttpMultipartParse(body, header('content-type'));
    end if;
    result = multipartS;
  end fun;

  fun param(k)
    result = params[k];
  end fun;

  fun json()
    result = body.getJson(json: true);
  end fun;

  // Pick one of the offered names (format names or media types) from Accept.
  // A single name is accepted as shorthand for a one-item list.
  fun accepts(names)
    if names = nil then result = nil; return; end if;
    var list = names;
    if names.type() = 8 then list = [names]; end if;
    result = _httpChoose(_httpAcceptRanges(header('accept')), list);
  end fun;
end class;

class HttpRes()
  var sock   = nil;
  var server = nil;      // the Server.HTTP instance
  var req    = nil;      // the HttpReq that produced this response
  var reqMethod = 'GET'; // request method, for HEAD/body rules
  var code   = 0;
  var hdrs   = nil;
  var sent   = false;
  var sending = false;
  var closeAfter = false;
  var preSend = nil;

  fun status(c)
    code = c;
    result = this;
  end fun;

  fun header(k, v)
    _checkHeader(k, v);
    // HTTP field names are case-insensitive. Replace any existing spelling
    // instead of emitting a second line (Content-Type, Content-Length, ...).
    var nh = new [];
    for kk: vv in hdrs do
      if kk.lower() <> k.lower() then
        nh[kk] = vv;
      end if;
    end do;
    nh[k] = v;
    hdrs = nh;
    result = this;
  end fun;

  // Append another line for the same header name (Set-Cookie, Vary, ...).
  // Values are validated, so the embedded CRLF cannot come from input.
  fun addHeader(k, v)
    _checkHeader(k, v);
    var ek = nil;
    for kk: vv in hdrs do
      if kk.lower() = k.lower() then ek = kk; end if;
    end do;
    if ek = nil then
      hdrs[k] = v;
    else
      hdrs[ek] = hdrs[ek] & 13.toChar() & 10.toChar() & k & ': ' & v;
    end if;
    result = this;
  end fun;

  fun cookie(name, value, opts)
    addHeader('Set-Cookie', _cookieLine(name, value, opts, false));
    result = this;
  end fun;

  fun signedCookie(name, value, key, opts)
    _signedCookieKey(key);
    if value = nil then value = ''; end if;
    if value.type() <> 8 then
      raise 'http-server: signedCookie value must be a string';
    end if;
    result = this.cookie(name, _cookieSign(value, key), opts);
  end fun;

  fun clearCookie(name, opts)
    addHeader('Set-Cookie', _cookieLine(name, '', opts, true));
    result = this;
  end fun;

  // Run before the response headers are written; used by session/cookie
  // middleware to add or clear cookies after the handler has run.
  fun beforeSend(fx)
    if preSend = nil then preSend = new []; end if;
    preSend.@add(fx);
    result = this;
  end fun;

  fun send(s)
    if sent or sending then
      raise 'http-server: response already sent';
    end if;
    sending = true;
    try
      if preSend <> nil then
        var ps = preSend;
        preSend = nil;
        for i = 0 to ps.@count() - 1 do
          var f = ps[i];
          f(this, s);
        end do;
      end if;
      if code <= 0 then
        code = 200;
      end if;
      if closeAfter and server <> nil and sock <> nil then
        var cc = server.clients['@' & sock];
        if cc <> nil then cc.close = true; end if;
      end if;
      server.ReplyWithCode(s, code, sock, hdrs, reqMethod);
      sent = true;
      sending = false;
    except
      // The outer request handler may still send a 500 if nothing went out.
      sending = false;
      raise @;
    end try;
    result = true;
  end fun;

  // Merge per-call options: headers never override an explicit res.header,
  // and a descriptor default never overrides either.
  fun _applyOpts(opts)
    if opts = nil then return; end if;
    if opts['status'] <> nil then code = opts['status']; end if;
    var hs = opts['headers'];
    if hs <> nil then
      for k: v in hs do
        if HttpHeaderGet(hdrs, k) = nil then
          this.header(k, v);
        end if;
      end do;
    end if;
  end fun;

  fun _varyAccept()
    var v = HttpHeaderGet(hdrs, 'Vary');
    if v = nil then
      this.header('Vary', 'Accept');
    elsif v.lower().subpos('accept') < 0 then
      this.addHeader('Vary', 'Accept');
    end if;
  end fun;

  // Apply a representation from the format table. `name` may be a short name
  // (json, xml, fd, ...) or a literal media type.
  fun reply(name, v, opts)
    var f = _httpFormat(name);
    if f = nil then
      if ('' & name).subpos('/') > 0 then
        f = [name: '' & name, type: '' & name, encode: nil];
      else
        raise 'http-server: unknown format ' & ('' & name);
      end if;
    end if;
    this._applyOpts(opts);
    if HttpHeaderGet(hdrs, 'Content-Type') = nil then
      this.header('Content-Type', f['type']);
    end if;
    result = this.send(_httpEncodeBody(f, v, opts));
  end fun;

  fun type(t)
    var f = _httpFormat(t);
    if f <> nil then
      this.header('Content-Type', f['type']);
    else
      this.header('Content-Type', '' & t);
    end if;
    result = this;
  end fun;

  fun text(s)
    result = this.reply('text', s, nil);
  end fun;

  fun html(s)
    result = this.reply('html', s, nil);
  end fun;

  fun json(v, opts)
    result = this.reply('json', v, opts);
  end fun;

  fun xml(s, opts)
    result = this.reply('xml', s, opts);
  end fun;

  fun fd(v, opts)
    result = this.reply('fd', v, opts);
  end fun;

  fun form(m, opts)
    result = this.reply('form', m, opts);
  end fun;

  fun binary(data, mtype, opts)
    if mtype <> nil and mtype <> '' and HttpHeaderGet(hdrs, 'Content-Type') = nil then
      var has = false;
      if opts <> nil and opts['headers'] <> nil then
        has = HttpHeaderGet(opts['headers'], 'Content-Type') <> nil;
      end if;
      if not has then this.header('Content-Type', '' & mtype); end if;
    end if;
    result = this.reply('binary', data, opts);
  end fun;

  // Negotiate one of the offered formats against the request's Accept header.
  // Returns the chosen key, or nil after sending 406. The caller dispatches;
  // values in `offers` are not invoked.
  fun negotiate(req, offers)
    var names = new [];
    if offers <> nil then
      for k: v in offers do names.@add(k); end do;
    end if;
    var chosen = nil;
    if req <> nil then
      chosen = _httpChoose(_httpAcceptRanges(req.header('accept')), names);
    elsif names.@count() > 0 then
      chosen = names[0];
    end if;
    this._varyAccept();
    if chosen = nil then
      result = nil;
      this.status(406).header('Content-Type', 'text/plain; charset=utf-8').send('not acceptable');
      return;
    end if;
    result = chosen;
  end fun;

  // Send a file with an ETag, conditional GET, single-range support and an
  // optional download name. The body is read whole; large media should use a
  // streaming server instead.
  fun file(path, opts)
    var p = '' & path;
    if not fs.isFile(p) then
      result = this.status(404).text('not found');
      return;
    end if;
    var body = nil;
    try
      body = p.load();
    except
      body = nil;
    end try;
    if body = nil then
      result = this.status(404).text('not found');
      return;
    end if;
    if opts = nil then opts = new []; end if;
    var size = body.length();
    var etag = nil;
    var ev = opts['etag'];
    if ev = nil or ev then
      etag = _httpEtag(body);
      if ev <> nil and ev.type() = 8 and ev <> '' then etag = ev; end if;
    end if;
    this._applyOpts(opts);
    if HttpHeaderGet(hdrs, 'Content-Type') = nil then
      var mtype = opts['type'];
      if mtype = nil or mtype = '' then mtype = _mimeOf(p); end if;
      this.header('Content-Type', '' & mtype);
    end if;
    if etag <> nil and HttpHeaderGet(hdrs, 'ETag') = nil then
      this.header('ETag', etag);
    end if;
    if HttpHeaderGet(hdrs, 'Accept-Ranges') = nil then
      this.header('Accept-Ranges', 'bytes');
    end if;
    if HttpHeaderGet(hdrs, 'Cache-Control') = nil then
      var cv = opts['cache'];
      if cv <> nil and not cv then
        this.header('Cache-Control', 'no-store');
      elsif opts['maxAge'] <> nil then
        this.header('Cache-Control', 'public, max-age=' & opts['maxAge']);
      end if;
    end if;
    var dl = opts['download'];
    if dl <> nil and dl <> false and HttpHeaderGet(hdrs, 'Content-Disposition') = nil then
      var name = '';
      if dl.type() = 8 then name = dl; else name = PathBase(p); end if;
      this.header('Content-Disposition', 'attachment; filename="' & _httpQuotedName(name) & '"');
    end if;
    if etag <> nil and this.req <> nil then
      if _httpEtagMatch(this.req.header('if-none-match'), etag) then
        result = this.status(304).send('');
        return;
      end if;
    end if;
    var rg = [ok: false, bad: false, start: 0, stop: 0];
    if this.req <> nil and (this.reqMethod = 'GET' or this.reqMethod = 'HEAD') then
      var useRange = true;
      var ir = this.req.header('if-range');
      if ir <> nil and etag <> nil then
        useRange = _httpEtagStrongMatch(ir, etag);
      end if;
      if useRange then rg = _httpParseRange(this.req.header('range'), size); end if;
    end if;
    if rg['bad'] then
      this.header('Content-Range', 'bytes */' & size);
      result = this.status(416).text('range not satisfiable');
      return;
    end if;
    if rg['ok'] then
      this.header('Content-Range', 'bytes ' & rg['start'] & '-' & rg['stop'] & '/' & size);
      result = this.status(206).send(body.substr(rg['start'], rg['stop'] - rg['start'] + 1));
    else
      result = this.status(200).send(body);
    end if;
  end fun;

  // Open a server-sent-events stream. Headers are written immediately; the
  // returned object writes events and closes the connection when done. The
  // response is delimited by connection close because its length is unknown.
  fun sse(opts)
    if sent or sending then
      raise 'http-server: response already sent';
    end if;
    sending = true;
    try
      if preSend <> nil then
        var ps = preSend;
        preSend = nil;
        for i = 0 to ps.@count() - 1 do ps[i](this, ''); end do;
      end if;
      if code <= 0 then code = 200; end if;
      this._applyOpts(opts);
      var nh = new [];
      for k: v in hdrs do
        var kl = k.lower();
        if kl <> 'content-length' and kl <> 'transfer-encoding' then nh[k] = v; end if;
      end do;
      hdrs = nh;
      if HttpHeaderGet(hdrs, 'Content-Type') = nil then
        this.header('Content-Type', 'text/event-stream');
      end if;
      if HttpHeaderGet(hdrs, 'Cache-Control') = nil then
        this.header('Cache-Control', 'no-cache');
      end if;
      if HttpHeaderGet(hdrs, 'Connection') = nil then
        this.header('Connection', 'close');
      end if;
      if HttpHeaderGet(hdrs, 'X-Accel-Buffering') = nil then
        this.header('X-Accel-Buffering', 'no');
      end if;
      var lf = 10.toChar();
      var raw = server.HttpCode(code) & server.HttpHeaders(hdrs) & 13.toChar() & lf;
      server.Send(raw, sock);
      sent = true;
      sending = false;
      result = HttpSse(this);
    except
      sending = false;
      raise @;
    end try;
  end fun;

  fun redirect(url, c)
    code = c or 302;
    header('Location', url);
    result = this.send('');
  end fun;
end class;

// Server-sent-events writer returned by res.sse().
class HttpSse(res)
  var closed = false;

  fun _check()
    if closed or res = nil or res.sock = nil then
      raise 'http-server: SSE stream is closed';
    end if;
  end fun;

  fun send(data, opts)
    this._check();
    var lf = 10.toChar();
    var out = '';
    if opts <> nil then
      var id = opts['id'];
      if id <> nil then
        _checkHeader('X-Sse-Id', id);
        out &= 'id: ' & id & lf;
      end if;
      var ev = opts['event'];
      if ev <> nil then
        _checkHeader('X-Sse-Event', ev);
        out &= 'event: ' & ev & lf;
      end if;
      var retry = opts['retry'];
      if retry <> nil then
        if not (('' & retry) =~ /^\d+$/) then
          raise 'http-server: SSE retry must be a non-negative integer';
        end if;
        out &= 'retry: ' & retry & lf;
      end if;
    end if;
    var s = _httpString(data);
    for line in split(/\r?\n/, s) do
      out &= 'data: ' & line & lf;
    end do;
    out &= lf;
    if res.reqMethod <> 'HEAD' then res.server.Send(out, res.sock); end if;
    result = true;
  end fun;

  fun json(v, opts)
    result = this.send(_httpJsonValue(v, 0), opts);
  end fun;

  fun comment(text)
    this._check();
    if res.reqMethod <> 'HEAD' then
      res.server.Send(': ' & _httpString(text) & 10.toChar() & 10.toChar(), res.sock);
    end if;
    result = true;
  end fun;

  fun close()
    if not closed then
      closed = true;
      if res <> nil and res.sock <> nil then
        if res.server.clients['@' & res.sock] <> nil then
          res.server.close(res.sock);
        end if;
        res.sock = nil;
      end if;
    end if;
    result = true;
  end fun;
end class;

//--------------------------------------------------------------
// WebSocket
//--------------------------------------------------------------

// One upgraded connection. The core handles the 101 handshake and frame
// decoding; this object owns the server-to-client framing, fragment
// reassembly and the user callbacks.
class HttpWs()
  var server = nil;
  var sock = nil;
  var raw = '';
  var path = '';
  var queryS = nil;
  var headS = nil;
  var params = nil;
  var route = nil;
  var maxPayload = 1048576;
  var closed = false;
  var closeSent = false;
  var closeCode = 1006;
  var closeFired = false;
  var fragOp = 0;
  var fragData = '';
  var fragLen = 0;
  var openFns = nil;
  var textFns = nil;
  var binFns = nil;
  var closeFns = nil;
  var pingFns = nil;
  var pongFns = nil;

  fun header(k)
    result = this.headS[k.lower()];
  end fun;

  fun query(k)
    result = this.queryS[k];
  end fun;

  fun param(k)
    result = this.params[k];
  end fun;

  fun onOpen(fx)
    if this.openFns = nil then this.openFns = new []; end if;
    this.openFns.@add(fx);
    result = this;
  end fun;

  fun onText(fx)
    if this.textFns = nil then this.textFns = new []; end if;
    this.textFns.@add(fx);
    result = this;
  end fun;

  fun onBinary(fx)
    if this.binFns = nil then this.binFns = new []; end if;
    this.binFns.@add(fx);
    result = this;
  end fun;

  fun onClose(fx)
    if this.closeFns = nil then this.closeFns = new []; end if;
    this.closeFns.@add(fx);
    result = this;
  end fun;

  fun onPing(fx)
    if this.pingFns = nil then this.pingFns = new []; end if;
    this.pingFns.@add(fx);
    result = this;
  end fun;

  fun onPong(fx)
    if this.pongFns = nil then this.pongFns = new []; end if;
    this.pongFns.@add(fx);
    result = this;
  end fun;

  fun _sendFrame(op, payload)
    if this.closed and op <> 0x88 then result = false; return; end if;
    var n = payload.length();
    var h = (0x80 bit or op).toChar();
    if n <= 125 then
      h &= n.toChar();
    elsif n <= 65535 then
      h &= 126.toChar() & ((n >> 8) bit and 0xff).toChar() & (n bit and 0xff).toChar();
    else
      h &= 127.toChar();
      for i = 0 to 7 do
        h &= ((n >> (56 - i * 8)) bit and 0xff).toChar();
      end do;
    end if;
    this.server.Send(h & payload, this.sock);
    result = true;
  end fun;

  fun send(s, opts)
    if this.closed then raise 'http-server: websocket is closed'; end if;
    var bin = false;
    if opts <> nil and opts['binary'] = true then bin = true; end if;
    var data = _httpString(s);
    if bin then this._sendFrame(2, data); else this._sendFrame(1, data); end if;
    result = this;
  end fun;

  fun sendBinary(b)
    result = this.send(b, [binary: true]);
  end fun;

  fun ping(data)
    if this.closed then result = false; return; end if;
    var d = '';
    if data <> nil then d = _httpString(data); end if;
    result = this._sendFrame(0x89, d);
  end fun;

  fun pong(data)
    if this.closed then result = false; return; end if;
    var d = '';
    if data <> nil then d = _httpString(data); end if;
    result = this._sendFrame(0x8a, d);
  end fun;

  fun close(code, reason)
    if this.closeSent then result = true; return; end if;
    var c = code;
    if c = nil then c = 1000; end if;
    if c < 1000 or c > 4999 then c = 1000; end if;
    var r = '';
    if reason <> nil then r = _httpString(reason); end if;
    this.closeCode = c;
    this.closeSent = true;
    this.closed = true;
    this._sendFrame(0x88, ((c >> 8) bit and 0xff).toChar() & (c bit and 0xff).toChar() & r);
    if this.server <> nil and this.sock <> nil then this.server.close(this.sock); end if;
    result = true;
  end fun;

  fun _fail(code, reason)
    this.close(code, reason);
    result = true;
  end fun;

  fun _fireOpen()
    if this.openFns <> nil then
      var fs = this.openFns;
      for f in fs do f(this); end do;
    end if;
    result = true;
  end fun;

  fun _fireClose()
    if this.closeFired then result = true; return; end if;
    this.closeFired = true;
    this.closed = true;
    if this.closeFns <> nil then
      var fs = this.closeFns;
      for f in fs do f(this.closeCode); end do;
    end if;
    result = true;
  end fun;

  fun _deliver(op, data)
    if op = 1 then
      if this.textFns <> nil then
        var fs = this.textFns;
        for f in fs do f(data); end do;
      end if;
    else
      if this.binFns <> nil then
        var fs = this.binFns;
        for f in fs do f(data); end do;
      end if;
    end if;
    result = true;
  end fun;
end class;

fun _wsHeaderSet(header)
  var hs = new [];
  var lines = split(/\r?\n/, header);
  for i = 1 to lines.@count() - 1 do
    var ln = lines[i];
    if ln <> '' then
      var c = ln.subpos(':');
      if c > 0 then
        var k = _trim(ln.substr(0, c)).lower();
        var v = _trim(ln.substr(c + 1));
        if k <> '' then
          if hs[k] = nil then hs[k] = v; else hs[k] &= ', ' & v; end if;
        end if;
      end if;
    end if;
  end do;
  result = hs;
end fun;

// Route one decoded frame from the core. Control frames are handled here;
// text/binary frames are delivered after fragment reassembly.
fun _wsFrame(app, sock, args, body)
  var c = app.wsConns['@' & sock];
  if c = nil then result = true; return; end if;
  var first = args.op or 0;
  var op = first bit and 0x0f;
  var fin = (first bit and 0x80) <> 0;
  if op = 0 then
    if c.fragOp = 0 then c._fail(1002, 'unexpected continuation'); result = true; return; end if;
    c.fragData &= body;
    c.fragLen += body.length();
    if c.fragLen > c.maxPayload then c._fail(1009, 'message too big'); result = true; return; end if;
    if fin then
      var fo = c.fragOp;
      var fd = c.fragData;
      c.fragOp = 0;
      c.fragData = '';
      c.fragLen = 0;
      c._deliver(fo, fd);
    end if;
  elsif op = 1 or op = 2 then
    if c.fragOp <> 0 then c._fail(1002, 'expected continuation'); result = true; return; end if;
    if body.length() > c.maxPayload then c._fail(1009, 'message too big'); result = true; return; end if;
    if fin then
      c._deliver(op, body);
    else
      c.fragOp = op;
      c.fragData = body;
      c.fragLen = body.length();
    end if;
  elsif op = 8 then
    var code = 1005;
    if body.length() >= 2 then code = (body.toByte(0) << 8) bit or body.toByte(1); end if;
    c.closeCode = code;
    c.closeSent = true;
    c.closed = true;
    c._sendFrame(0x88, body);
    if c.server <> nil then c.server.close(c.sock); end if;
  elsif op = 9 then
    if c.pingFns <> nil then
      var fs = c.pingFns;
      for f in fs do f(body); end do;
    end if;
    c._sendFrame(0x8a, body);
  elsif op = 10 then
    if c.pongFns <> nil then
      var fs = c.pongFns;
      for f in fs do f(body); end do;
    end if;
  end if;
  result = true;
end fun;

//--------------------------------------------------------------
// built-in middleware
//--------------------------------------------------------------
fun _loggerMw(req, res, nx)
  var t0 = NowMs();
  nx();
  ?. req.method & ' ' & req.path & ' ' & (res.code or 0) & ' ' & int2str(NowMs() - t0) & 'ms';
end fun;

fun HttpLogger()
  result = _loggerMw;
end fun;

//--------------------------------------------------------------
// static files
//--------------------------------------------------------------
var _HTTP_MIME = [
  html:  'text/html; charset=utf-8',
  htm:   'text/html; charset=utf-8',
  css:   'text/css; charset=utf-8',
  js:    'application/javascript',
  mjs:   'application/javascript',
  json:  'application/json',
  xml:   'application/xml; charset=utf-8',
  txt:   'text/plain; charset=utf-8',
  log:   'text/plain; charset=utf-8',
  md:    'text/plain; charset=utf-8',
  csv:   'text/csv; charset=utf-8',
  svg:   'image/svg+xml',
  png:   'image/png',
  jpg:   'image/jpeg',
  jpeg:  'image/jpeg',
  gif:   'image/gif',
  webp:  'image/webp',
  avif:  'image/avif',
  ico:   'image/x-icon',
  pdf:   'application/pdf',
  zip:   'application/zip',
  gz:    'application/gzip',
  wasm:  'application/wasm',
  woff:  'font/woff',
  woff2: 'font/woff2',
  ttf:   'font/ttf',
  otf:   'font/otf',
  mp4:   'video/mp4',
  webm:  'video/webm',
  mp3:   'audio/mpeg',
  wav:   'audio/wav',
  ogg:   'audio/ogg',
  bin:   'application/octet-stream'
];

fun _mimeOf(fn)
  var ext = PathExt(fn).lower();
  if ext.length() > 0 then ext = ext.substr(1); end if;
  result = _HTTP_MIME[ext];
  if result = nil then result = 'application/octet-stream'; end if;
end fun;

fun _staticHandler(req, res)
  var dir = req.route.arg.dir;
  var rel = req.param('*');
  if rel.subpos('..') >= 0 then
    res.status(404).text('not found');
    return;
  end if;
  var fn = dir & '/' & rel;
  if rel = '' then
    fn = dir & '/index.html';
  end if;
  var s = nil;
  try
    s = fn.load();
  except
    s = nil;
  end try;
  if s = nil then
    res.status(404).text('not found');
    return;
  end if;
  res.header('Content-Type', _mimeOf(fn));
  res.send(s);
end fun;

//--------------------------------------------------------------
// route groups
//--------------------------------------------------------------
class HttpGroup(app, prefix, pmws)
  var mws = new [];

  fun Use(mw)
    mws.@add(mw);
    result = this;
  end fun;

  fun route(method, p, h)
    result = app.route(method, prefix & p, h, _joinList(pmws, mws));
  end fun;

  fun get(p, h)     result = this.route('GET', p, h);     end fun;
  fun post(p, h)    result = this.route('POST', p, h);    end fun;
  fun put(p, h)     result = this.route('PUT', p, h);     end fun;
  fun delete(p, h)  result = this.route('DELETE', p, h);  end fun;
  fun patch(p, h)   result = this.route('PATCH', p, h);   end fun;
  fun options(p, h) result = this.route('OPTIONS', p, h); end fun;

  fun group(p)
    result = HttpGroup(app, prefix & p, _joinList(pmws, mws));
  end fun;
end class;

//--------------------------------------------------------------
// the app
//--------------------------------------------------------------
class HttpServer(addr)
  _HTTP_APP = this;
  var ip     = '127.0.0.1';
  var port   = addr;   // number, or 'ip:port' / ':port' (':' = all interfaces)
  var http   = nil;
  var routes = new [];
  var mws    = new [];
  var wsRoutes = new [];
  var wsConns  = new [];

  // address string? (numbers return -1 from subpos too, like a missing colon)
  var at = addr.subpos(':');
  if at >= 0 then
    if at > 0 then ip = addr.substr(0, at); else ip = '0.0.0.0'; end if;
    port = addr.substr(at + 1, addr.length()).toNum();
  end if;

  fun Use(mw)
    mws.@add(mw);
    result = this;
  end fun;

  fun route(method, path, h, gmws)
    var r = HttpRoute();
    r.method  = method.upper();
    r.segs    = _segments(path);
    r.handler = h;
    r.mws     = gmws;
    routes.@add(r);
    result = this;
  end fun;

  fun get(p, h)     result = this.route('GET', p, h, nil);     end fun;
  fun post(p, h)    result = this.route('POST', p, h, nil);    end fun;
  fun put(p, h)     result = this.route('PUT', p, h, nil);     end fun;
  fun delete(p, h)  result = this.route('DELETE', p, h, nil);  end fun;
  fun patch(p, h)   result = this.route('PATCH', p, h, nil);   end fun;
  fun options(p, h) result = this.route('OPTIONS', p, h, nil); end fun;

  // Register a WebSocket route. The handler runs after the 101 and receives
  // the HttpWs connection; callbacks registered there drive the connection.
  fun ws(path, opts, handler)
    if handler = nil then
      handler = opts;
      opts = nil;
    end if;
    if handler = nil then raise 'http-server: websocket handler is required'; end if;
    var r = new [segs: _segments(path), handler: handler, opts: opts];
    wsRoutes.@add(r);
    result = this;
  end fun;

  fun group(prefix)
    result = HttpGroup(this, prefix, nil);
  end fun;

  fun static(prefix, dir)
    var p = prefix;
    if p.length() > 0 and p.substr(-1) = '/' then
      p = p.substr(0, p.length() - 1);
    end if;
    var d = dir;
    if d.length() > 0 and d.substr(-1) = '/' then
      d = d.substr(0, d.length() - 1);
    end if;
    var r = HttpRoute();
    r.method  = 'GET';
    r.segs    = _segments(p & '/*');
    r.handler = _staticHandler;
    r.arg     = new [dir: d];
    routes.@add(r);
    result = this;
  end fun;

  // server lifecycle -------------------------------------------------
  fun listen()
    if http = nil then
      http = Server.HTTP(ip, port, onGet);
      http.onWsUpgrade = onWsUpgrade;
      http.onWsOpen    = onWsOpen;
      http.onWsClose   = onWsClose;
    end if;
    http.Start();
    result = http.LocalPort();
  end fun;

  fun runOnce(t)
    result = http.RunOnce(t or 200);
  end fun;

  fun run(t)
    this.listen();
    http.Run(t or 100);
  end fun;

  fun stop()
    if http <> nil then
      http.Stop();
    end if;
    wsConns = new [];
  end fun;

  // dispatch ---------------------------------------------------------
  fun onGet(req, header, body, sock, args)
    var app = _HTTP_APP;
    if args <> nil and args.webSocket then
      try
        _wsFrame(app, sock, args, body);
      except
        var wc = app.wsConns['@' & sock];
        if wc <> nil then wc._fail(1011, 'handler error'); end if;
      end try;
      result = true;
      return;
    end if;
    var r = HttpReq();
    r.sock   = sock;
    r.raw    = req;
    r.body   = body;
    r.headS  = new [];
    r.queryS = new [];
    r.params = new [];
    r.cookies = new [];
    var clVals = new [];
    var hasTE  = false;

    var lines = split(/\r?\n/, header);
    if lines.@count() > 0 then
      var rl = split(/\s+/, lines[0]);
      if rl.@count() >= 1 and rl[0] <> '' then
        r.method = rl[0].upper();
      end if;
    end if;
    for i = 1 to lines.@count() - 1 do
      var ln = lines[i];
      if ln <> '' then
        var c = ln.subpos(':');
        if c > 0 then
          var hn = _trim(ln.substr(0, c)).lower();
          var hv = _trim(ln.substr(c + 1));
          if hn <> '' then
            if hn = 'content-length' then clVals.@add(hv); end if;
            if hn = 'transfer-encoding' then hasTE = true; end if;
            if r.headS[hn] = nil then
              r.headS[hn] = hv;
            elsif hn = 'cookie' then
              r.headS[hn] &= '; ' & hv;
            else
              // Repeated list-valued fields (Accept, Vary, ...) are equivalent
              // to one comma-separated field.
              r.headS[hn] &= ', ' & hv;
            end if;
          end if;
        end if;
      end if;
    end do;
    r.cookies = _cookieSet(r.headS['cookie']);

    var qi = req.subpos('?');
    if qi >= 0 then
      r.path   = req.substr(0, qi);
      r.queryS = _querySet(req.substr(qi + 1));
    else
      r.path = req;
    end if;

    var res = HttpRes();
    res.sock   = sock;
    res.server = app.http;
    res.req    = r;
    res.reqMethod = r.method;
    res.hdrs   = new [];

    // Reject ambiguous request framing before dispatch. Chunked requests are
    // not implemented, and conflicting Content-Length values are a smuggling
    // risk behind proxies.
    if hasTE then
      res.closeAfter = true;
      res.status(400).text('bad request');
      return;
    end if;
    if clVals.@count() > 0 then
      var first = clVals[0];
      if first.match(/^\d++$/).@@() = '' then
        res.closeAfter = true;
        res.status(400).text('bad request');
        return;
      end if;
      for cv in clVals do
        if cv <> first then
          res.closeAfter = true;
          res.status(400).text('bad request');
          return;
        end if;
      end do;
    end if;

    try
      _runChain(app.mws, 0, r, res, _dispatchFinal);
    except
      if not res.sent and not res.sending then
        // Never put exception text on the wire. Hosts that need details can
        // wrap handlers or use the access logger's status column.
        res.status(500).header('Content-Type', 'text/plain; charset=utf-8').send('Internal Server Error');
      end if;
    end try;
  end fun;

  // Core hook: accept only known WebSocket routes, before the 101 is sent.
  fun onWsUpgrade(req, header, sock)
    var app = _HTTP_APP;
    var lines = split(/\r?\n/, header);
    var method = 'GET';
    if lines.@count() > 0 then
      var rl = split(/\s+/, lines[0]);
      if rl.@count() > 0 then method = rl[0].upper(); end if;
    end if;
    if method <> 'GET' then
      app.http.ReplyWithCode('method not allowed', 405, sock, nil, method);
      result = false;
      return;
    end if;
    var path = req;
    var qi = path.subpos('?');
    if qi >= 0 then path = path.substr(0, qi); end if;
    var segs = _segments(path);
    var best = nil;
    var bestSc = -1;
    var ps = nil;
    for rt in app.wsRoutes do
      var m = _matchPath(segs, rt.segs);
      if m <> nil then
        var sc = _scorePath(rt.segs);
        if sc > bestSc then
          best = rt;
          bestSc = sc;
          ps = m;
        end if;
      end if;
    end do;
    if best = nil then
      app.http.ReplyWithCode('not found', 404, sock, nil, 'GET');
      result = false;
      return;
    end if;
    var c = HttpWs();
    c.server = app.http;
    c.sock = sock;
    c.raw = req;
    c.path = path;
    c.queryS = new [];
    if qi >= 0 then c.queryS = _querySet(req.substr(qi + 1)); end if;
    c.headS = _wsHeaderSet(header);
    c.params = ps;
    c.route = best;
    if best.opts <> nil and best.opts['maxPayload'] <> nil then
      var mp = best.opts['maxPayload'];
      if mp.type() <> 3 or mp < 0 then
        raise 'http-server: maxPayload must be a non-negative integer';
      end if;
      c.maxPayload = mp;
    end if;
    app.wsConns['@' & sock] = c;
    result = true;
  end fun;

  // Core hook: the 101 is out; register user callbacks and fire open.
  fun onWsOpen(req, header, sock)
    var app = _HTTP_APP;
    var c = app.wsConns['@' & sock];
    if c = nil then result = true; return; end if;
    try
      if c.route <> nil then c.route.handler(c); end if;
      c._fireOpen();
    except
      c._fail(1011, 'handler error');
    end try;
    result = true;
  end fun;

  // Core hook: the socket is gone; fire onClose exactly once.
  fun onWsClose(sock)
    var app = _HTTP_APP;
    var c = app.wsConns['@' & sock];
    if c = nil then result = true; return; end if;
    app.wsConns['@' & sock] = nil;
    c._fireClose();
    result = true;
  end fun;
end class;
