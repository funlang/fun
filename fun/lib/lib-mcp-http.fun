// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT

// lib-mcp-http: Streamable HTTP transport for lib-mcp on top of http-server.
// POST /mcp carries one JSON-RPC message and answers application/json, or a
// single-message SSE stream when Accept contains text/event-stream. The
// initialize response carries Mcp-Session-Id and every later request must
// echo it (400 without the header, 404 for unknown sessions). Notifications
// answer 202. GET /mcp answers 405 (no server-initiated stream) and other
// methods 405 via http-server routing. Origin, when present, must match Host.
//
//     use 'lib-mcp.fun';
//     use 'lib-mcp-http.fun';
//
//     var s = McpServer();
//     s.addTool(...);
//     McpHttpServe(s, 8080);            // blocking
//     // or drive the HttpServer yourself:
//     var h = McpHttpBind(s, 8080);     // routes wired, not yet serving
//     h.runOnce(200);
//
// Fun route handlers are plain functions without closures, so the transport
// keeps its state in module-level bindings: one HTTP MCP server per process.

use 'lib-mcp.fun';
use 'http-server.fun';
use 'uuid.fun';

var _mcpSrv     = nil;
var _mcpSessions = McpEmptyMap();

// absent Origin (curl, SDK clients) is fine; present Origin must match Host
fun _mcpOriginOk(req)
  var o = req.header('origin');
  if o = nil or o = '' then result = true; return; end if;
  var h = req.header('host');
  if h = nil or h = '' then result = false; return; end if;
  var s = o.lower();
  var i = s.subpos('://');
  if i >= 0 then s = s.substr(i + 3); end if;
  var j = s.subpos('/');
  if j >= 0 then s = s.substr(0, j); end if;
  result = s = h.lower();
end fun;

fun _mcpWantsSse(req)
  var a = req.header('accept') or '';
  result = a.lower().subpos('text/event-stream') >= 0;
end fun;

// single-message stream: write the raw response and close the connection
fun _mcpSse(res, resp)
  var h = res.hdrs;
  if h = nil then h = new []; end if;
  h['Content-Type'] = 'text/event-stream';
  h['Cache-Control'] = 'no-cache';
  h['Connection'] = 'close';
  var lf = 10.toChar();
  var raw = res.server.HttpCode(200) & res.server.HttpHeaders(h) & 13.toChar() & lf;
  raw &= 'event: message' & lf;
  raw &= 'data: ' & resp.@toJson(json: true) & lf & lf;
  res.code = 200;
  res.sent = true;
  res.server.Send(raw, res.sock);
  res.server.close(res.sock);
end fun;

fun _mcpPost(req, res)
  if not _mcpOriginOk(req) then
    res.status(403).text('mcp: invalid origin');
    return;
  end if;
  var msg = nil;
  try
    // strict mode: lenient getJson silently FD-parses garbage
    msg = req.body.getJson(json: 2);
  except
    msg = nil;
  end try;
  var method = '';
  if msg <> nil then method = msg.method or ''; end if;
  if method = 'initialize' then
    var resp = _mcpSrv.handle(msg);
    if resp = nil then
      res.status(400).text('mcp: initialize must be a request');
      return;
    end if;
    var nid = UUID();
    _mcpSessions[nid] = true;
    res.header('Mcp-Session-Id', nid);
    if _mcpWantsSse(req) then _mcpSse(res, resp); else res.json(resp); end if;
    return;
  end if;
  // every other message needs a valid session
  var sid = req.header('mcp-session-id');
  if sid = nil then
    res.status(400).text('mcp: missing session id');
    return;
  end if;
  if _mcpSessions[sid] = nil then
    res.status(404).text('mcp: unknown session');
    return;
  end if;
  if msg = nil then
    res.status(400).text('mcp: invalid JSON body');
    return;
  end if;
  var resp = _mcpSrv.handle(msg);
  if resp = nil then
    res.status(202).text('');
    return;
  end if;
  if _mcpWantsSse(req) then _mcpSse(res, resp); else res.json(resp); end if;
end fun;

fun _mcpGet(req, res)
  if not _mcpOriginOk(req) then
    res.status(403).text('mcp: invalid origin');
    return;
  end if;
  res.status(405).header('Allow', 'POST').text('mcp: server-initiated SSE not supported');
end fun;

// wire routes and return the HttpServer; run() serves, runOnce() drives
fun McpHttpBind(srv, addr)
  _mcpSrv = srv;
  _mcpSessions = McpEmptyMap();
  var h = HttpServer(addr);
  h.post('/mcp', _mcpPost);
  h.get('/mcp', _mcpGet);
  result = h;
end fun;

fun McpHttpServe(srv, addr)
  McpHttpBind(srv, addr).run();
end fun;
