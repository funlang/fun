// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT

// lib-mcp: Model Context Protocol core — message model, initialize handshake,
// protocol-version negotiation and the tool/resource/prompt registries.
// Transport-free: stdio and HTTP transports (lib-mcp-stdio / lib-mcp-http)
// feed decoded JSON-RPC maps to McpServer.handle and write the response maps
// back.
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
//
// When a tool has an inputSchema, arguments are validated against it before the
// handler runs (McpServer.validateArgs = false disables this). A violation is
// reported as an isError result whose structuredContent carries the
// path/keyword/message list: the request itself is well-formed, so the model
// should see the message and retry rather than the client treating it as a
// protocol failure. A text schema is parsed once at registration, so
// tools/list always advertises an object.
//
// addTool also accepts an outputSchema. When one is declared, the handler's
// return value is the structured result: it is validated, then wrapped as
// {content: [json text], structuredContent: value}. This is the 2025-06-18
// structured-output shape; the schema must describe an object.

use 'jsonschema.fun';

var McpVersion  = '2025-06-18';
var McpVersions = ['2025-06-18', '2025-03-26', '2024-11-05'];

var McpParseError     = -32700;
var McpInvalidRequest = -32600;
var McpMethodNotFound = -32601;
var McpInvalidParams  = -32602;
var McpInternalError  = -32603;

// empty JSON object; a {} literal is not allowed to sit inside new[...]
// (it turns into a list there), so callers assign it after construction
fun McpEmptyMap()
  result = '{}'.getJson(json: true);
end fun;

// URI template segments keep empty parts: 'a//b' is ['a', '', 'b']
fun _mcpSegments(s)
  var out = new [];
  var cur = '';
  var i = 0;
  while i <= s.length() do
    var ch = '';
    if i < s.length() then ch = s.substr(i, 1); end if;
    if i = s.length() or ch = '/' then
      out.@add(cur);
      cur = '';
    else
      cur &= ch;
    end if;
    i += 1;
  end do;
  result = out;
end fun;

// whole-segment {var} only; literal segments must match exactly
fun _mcpUriVars(template, uri)
  var ts = _mcpSegments(template);
  var us = _mcpSegments(uri);
  if ts.@count() <> us.@count() then result = nil; return; end if;
  var vars = McpEmptyMap();
  var i = 0;
  while i < ts.@count() do
    var t = ts[i];
    var u = us[i];
    if t.length() >= 3 and t.substr(0, 1) = '{' and t.substr(t.length() - 1, 1) = '}' then
      if u = '' then result = nil; return; end if;
      vars[t.substr(1, t.length() - 2)] = u;
    elsif t <> u then
      result = nil; return;
    end if;
    i += 1;
  end do;
  result = vars;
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

// tool argument failure: isError plus machine-readable detail for the agent
fun _mcpInvalidArgs(name, vr)
  var e = vr['first'];
  var msg = 'invalid arguments for ' & name;
  if e <> nil then
    if (e['path'] or '') <> '' then msg &= ' at ' & e['path']; end if;
    msg &= ': ' & (e['message'] or '');
  end if;
  result = McpErrorResult(msg);
  result['structuredContent'] = new [
    error: 'invalid_arguments',
    tool: name,
    errors: vr['errors']
  ];
end fun;

// a handler declared outputSchema but returned data that does not match it
fun _mcpInvalidOutput(name, vr)
  var e = vr['first'];
  var msg = 'invalid result from ' & name;
  if e <> nil then
    if (e['path'] or '') <> '' then msg &= ' at ' & e['path']; end if;
    msg &= ': ' & (e['message'] or '');
  end if;
  result = McpErrorResult(msg);
  result['structuredContent'] = new [
    error: 'invalid_output',
    tool: name,
    errors: vr['errors']
  ];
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
  var validateArgs = true;
  var tools        = new [];
  var resources    = new [];
  var templates    = new [];
  var prompts      = new [];

  // opts is optional: annotations (readOnlyHint/idempotentHint/destructiveHint/
  // openWorldHint and title) and outputSchema are passed through to tools/list
  fun addTool(name, description, inputSchema, handler, opts)
    var t = new [name: name, description: description, inputSchema: inputSchema];
    if inputSchema <> nil and inputSchema.type() = 8 then
      t.inputSchema = JsonSchema.parse(inputSchema);
    end if;
    if opts <> nil then
      t.annotations = opts['annotations'];
      var osc = opts['outputSchema'];
      if osc <> nil and osc.type() = 8 then osc = JsonSchema.parse(osc); end if;
      t.outputSchema = osc;
    end if;
    t.handler = handler;
    tools.@add(t);
    result = this;
  end fun;

  fun addResource(name, uri, description, mimeType, handler)
    var x = new [name: name, uri: uri];
    if description <> nil then x.description = description; end if;
    if mimeType <> nil then x.mimeType = mimeType; end if;
    x.handler = handler;
    resources.@add(x);
    result = this;
  end fun;

  fun addResourceTemplate(name, uriTemplate, description, mimeType, handler)
    var x = new [name: name, uriTemplate: uriTemplate];
    if description <> nil then x.description = description; end if;
    if mimeType <> nil then x.mimeType = mimeType; end if;
    x.handler = handler;
    templates.@add(x);
    result = this;
  end fun;

  fun addPrompt(name, description, arguments, handler)
    var x = new [name: name];
    if description <> nil then x.description = description; end if;
    if arguments <> nil then x.arguments = arguments; end if;
    x.handler = handler;
    prompts.@add(x);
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
      var x = new [name: t.name, description: t.description, inputSchema: t.inputSchema];
      if t.annotations <> nil then x.annotations = t.annotations; end if;
      if t.outputSchema <> nil then x.outputSchema = t.outputSchema; end if;
      out.@add(x);
    end do;
    result = new [tools: out];
  end fun;

  fun resourceList()
    var out = new [];
    for x in resources do
      var r = new [uri: x.uri, name: x.name];
      if x.description <> nil then r.description = x.description; end if;
      if x.mimeType <> nil then r.mimeType = x.mimeType; end if;
      out.@add(r);
    end do;
    result = new [resources: out];
  end fun;

  fun templateList()
    var out = new [];
    for x in templates do
      var r = new [uriTemplate: x.uriTemplate, name: x.name];
      if x.description <> nil then r.description = x.description; end if;
      if x.mimeType <> nil then r.mimeType = x.mimeType; end if;
      out.@add(r);
    end do;
    result = new [resourceTemplates: out];
  end fun;

  fun promptList()
    var out = new [];
    for x in prompts do
      var r = new [name: x.name];
      if x.description <> nil then r.description = x.description; end if;
      if x.arguments <> nil then r.arguments = x.arguments; end if;
      out.@add(r);
    end do;
    result = new [prompts: out];
  end fun;

  fun readResource(id, uri)
    var x = nil;
    var byTemplate = false;
    for r in resources do
      if r.uri = uri then x = r; end if;
    end do;
    var vars = nil;
    if x = nil then
      for t in templates do
        if x = nil then
          vars = _mcpUriVars(t.uriTemplate, uri);
          if vars <> nil then x = t; byTemplate = true; end if;
        end if;
      end do;
    end if;
    if x = nil then
      result = replyError(id, McpInvalidParams, 'Unknown resource: ' & uri);
      return;
    end if;
    try
      var hr = nil;
      if byTemplate then hr = x.handler(vars); else hr = x.handler(uri); end if;
      if hr = nil then hr = ''; end if;
      if hr.type() = 8 then
        var c = new [uri: uri, text: hr];
        if x.mimeType <> nil then c.mimeType = x.mimeType; end if;
        var out = new [];
        out.@add(c);
        var res = new [];
        res.contents = out;
        result = reply(id, res);
      elsif hr.@has('contents') then
        result = reply(id, hr);
      else
        result = replyError(id, McpInternalError, 'Resource handler returned no contents');
      end if;
    except
      result = replyError(id, McpInternalError, _lastErrorText());
    end try;
  end fun;

  fun getPrompt(id, name, args)
    var x = nil;
    for p in prompts do
      if p.name = name then x = p; end if;
    end do;
    if x = nil then
      result = replyError(id, McpInvalidParams, 'Unknown prompt: ' & name);
      return;
    end if;
    if x.arguments <> nil then
      for a in x.arguments do
        if a.required = true and (args = nil or args[a.name] = nil) then
          result = replyError(id, McpInvalidParams, 'Missing prompt argument: ' & a.name);
          return;
        end if;
      end do;
    end if;
    if args = nil then args = McpEmptyMap(); end if;
    try
      var hr = x.handler(args);
      if hr = nil then hr = ''; end if;
      if hr.type() = 8 then
        var content = new [type: 'text'];
        content.text = hr;
        var msg = new [role: 'user'];
        msg.content = content;
        var msgs = new [];
        msgs.@add(msg);
        var res = new [];
        res.messages = msgs;
        result = reply(id, res);
      elsif hr.@has('messages') then
        result = reply(id, hr);
      else
        result = replyError(id, McpInternalError, 'Prompt handler returned no messages');
      end if;
    except
      result = replyError(id, McpInternalError, _lastErrorText());
    end try;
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
      if validateArgs and t.inputSchema <> nil then
        var vr = JsonSchema.check(args, t.inputSchema, new [maxErrors: 8]);
        if not vr['ok'] then
          result = reply(id, _mcpInvalidArgs(name, vr));
          return;
        end if;
      end if;
      var r = t.handler(args);
      if t.outputSchema <> nil then
        var okv = JsonSchema.check(r, t.outputSchema, new [maxErrors: 8]);
        if not okv['ok'] then
          result = reply(id, _mcpInvalidOutput(name, okv));
          return;
        end if;
        // structuredContent must be a JSON object; a nil or scalar result
        // (or a scalar-only schema) cannot be represented there
        var stext = '';
        try
          stext = r.@toJson(json: true);
        except
          stext = '';
        end try;
        if stext = '' or stext[0] <> '{' then
          var ir = McpErrorResult('invalid result from ' & name & ': structuredContent must be an object');
          ir['structuredContent'] = new [error: 'invalid_output', tool: name];
          result = reply(id, ir);
          return;
        end if;
        var sc = new [content: [new [type: 'text', text: stext]]];
        sc.structuredContent = r;
        result = reply(id, sc);
        return;
      end if;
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
      var caps = new [];
      caps.tools = new [listChanged: false];
      caps.resources = new [subscribe: false, listChanged: false];
      caps.prompts = new [listChanged: false];
      var r = new [
        protocolVersion: McpNegotiateVersion(p.protocolVersion),
        capabilities: caps,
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
      result = reply(id, resourceList());
    elsif method = 'resources/templates/list' then
      result = reply(id, templateList());
    elsif method = 'resources/read' then
      var p = msg.params;
      if p = nil then p = McpEmptyMap(); end if;
      result = readResource(id, p.uri or '');
    elsif method = 'prompts/list' then
      result = reply(id, promptList());
    elsif method = 'prompts/get' then
      var p = msg.params;
      if p = nil then p = McpEmptyMap(); end if;
      result = getPrompt(id, p.name or '', p.arguments);
    else
      result = replyError(id, McpMethodNotFound, 'Method not found: ' & method);
    end if;
  end fun;
end class;
