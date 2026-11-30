// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT

// lib-mcp-http: Streamable HTTP transport for lib-mcp on top of http-server.
// POST /mcp carries one JSON-RPC message and answers one application/json
// response; the initialize response carries Mcp-Session-Id and every later
// request must echo it (400 without the header, 404 for unknown sessions).
// Notifications answer 202. GET /mcp answers 405 — no server-initiated SSE
// stream in v1 — and other methods 405 via http-server routing.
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

fun _mcpPost(req, res)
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
    res.json(resp);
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
  res.json(resp);
end fun;

fun _mcpGet(req, res)
  res.status(405).header('Allow', 'POST').text('mcp: SSE streaming not supported');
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
