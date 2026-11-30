// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT

// lib-mcp: Model Context Protocol core — message model, initialize handshake,
// protocol-version negotiation and the tool registry. Transport-free: stdio
// and HTTP transports (lib-mcp-stdio / lib-mcp-http) feed decoded JSON-RPC
// maps to McpServer.handle and write the response maps back.
//
//     use 'lib-mcp.fun';
//
//     fun search(a) result = McpText('hits for ' & a.query); end fun;
//
//     var s = McpServer();
//     s.info = new [name: 'my-server', version: '1.0'];
//     s.addTool('search', 'Search the catalog', schema, search);
//     // per client line: var resp = s.handle(line.getJson(json: true));
//     // if resp <> nil then ?. resp.@toJson(json: true); end if;
//
// Tool handlers take the arguments map and return a string (wrapped as text
// content), a result map with content/isError, or nil (empty text). A handler
// that raises is reported as an isError result, never as a broken connection.
// Protocol versions follow the spec's date scheme; McpVersions lists what
// this build speaks, newest first.

var McpVersion  = '2025-06-18';
var McpVersions = ['2025-06-18', '2025-03-26', '2024-11-05'];

var McpParseError     = -32700;
var McpInvalidRequest = -32600;
var McpMethodNotFound = -32601;
var McpInvalidParams  = -32602;

// empty JSON object; a {} literal is not allowed to sit inside new[...]
// (it turns into a list there), so callers assign it after construction
fun McpEmptyMap()
  result = '{}'.getJson(json: true);
end fun;

fun McpRequest(id, method, params)
  var r = new [jsonrpc: '2.0', id: id, method: method];
  if params <> nil then r.params = params; end if;
  result = r;
end fun;

fun McpNotification(method, params)
  var r = new [jsonrpc: '2.0', method: method];
  if params <> nil then r.params = params; end if;
  result = r;
end fun;

fun McpText(text)
  result = new [content: [new [type: 'text', text: text or '']]];
end fun;

fun McpErrorResult(message)
  result = new [isError: true, content: [new [type: 'text', text: message or '']]];
end fun;

// the requested version when we speak it, else the newest one we do
fun McpNegotiateVersion(requested)
  if requested <> nil then
    for v in McpVersions do
      if v = requested then result = v; return; end if;
    end do;
  end if;
  result = McpVersion;
end fun;

fun _lastErrorText()
  var e = 'lastError'.reflect();
  if e = nil then result = ''; else result = e.message or ''; end if;
end fun;

class McpServer()
  var info         = new [name: 'fun-server', version: '0.0.0'];
  var instructions = nil;
  var tools        = new [];

  fun addTool(name, description, inputSchema, handler)
    var t = new [name: name, description: description, inputSchema: inputSchema];
    t.handler = handler;
    tools.@add(t);
    result = this;
  end fun;

  fun reply(id, res)
    var r = new [jsonrpc: '2.0', id: id];
    r.result = res;
    result = r;
  end fun;

  fun replyError(id, code, message)
    result = new [jsonrpc: '2.0', id: id, error: new [code: code, message: message]];
  end fun;

  fun toolList()
    var out = new [];
    for t in tools do
      out.@add(new [name: t.name, description: t.description, inputSchema: t.inputSchema]);
    end do;
    result = new [tools: out];
  end fun;

  fun callTool(id, name, args)
    var t = nil;
    for x in tools do
      if x.name = name then t = x; end if;
    end do;
    if t = nil then
      result = replyError(id, McpInvalidParams, 'Unknown tool: ' & name);
      return;
    end if;
    try
      var r = t.handler(args);
      if r.type() = 8 then r = McpText(r); end if;
      if r = nil then r = McpText(''); end if;
      result = reply(id, r);
    except
      result = reply(id, McpErrorResult(_lastErrorText()));
    end try;
  end fun;

  // one decoded JSON-RPC map in, one response map out; nil for notifications
  fun handle(msg)
    // JSON-RPC messages are objects; anything else answers -32600 (a strict
    // parse wraps scalars in lists, so lists cover those too)
    if msg.@has('method') <> true then
      result = replyError(msg.id, McpInvalidRequest, 'Invalid request');
      return;
    end if;
    var id = msg.id;
    // valid notifications never get a reply (JSON-RPC 2.0)
    if id = nil then result = nil; return; end if;
    var method = msg.method or '';
    if method = '' then
      result = replyError(id, McpInvalidRequest, 'Invalid request: missing method');
    elsif method = 'initialize' then
      var p = msg.params;
      if p = nil then p = McpEmptyMap(); end if;
      var r = new [
        protocolVersion: McpNegotiateVersion(p.protocolVersion),
        capabilities: new [tools: new [listChanged: false]],
        serverInfo: info
      ];
      if instructions <> nil then r.instructions = instructions; end if;
      result = reply(id, r);
    elsif method = 'ping' then
      result = reply(id, McpEmptyMap());
    elsif method = 'tools/list' then
      result = reply(id, toolList());
    elsif method = 'tools/call' then
      var p = msg.params;
      if p = nil then p = McpEmptyMap(); end if;
      var args = p.arguments;
      if args = nil then args = McpEmptyMap(); end if;
      result = callTool(id, p.name or '', args);
    elsif method = 'resources/list' then
      result = reply(id, new [resources: []]);
    elsif method = 'prompts/list' then
      result = reply(id, new [prompts: []]);
    else
      result = replyError(id, McpMethodNotFound, 'Method not found: ' & method);
    end if;
  end fun;
end class;
