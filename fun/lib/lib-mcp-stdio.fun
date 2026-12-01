// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT

// lib-mcp-stdio: stdio transport for lib-mcp — newline-delimited JSON-RPC on
// stdin/stdout, diagnostics on stderr. McpStdioServer runs the read loop for
// a McpServer; McpStdioClient drives a server child process in batch mode:
// Fun has no interactive subprocess stdio yet (roadmap S-09), so requests are
// queued first and sent in one process.run, then responses are matched by id.
//
//     use 'lib-mcp.fun';
//     use 'lib-mcp-stdio.fun';
//
//     var s = McpServer();
//     s.addTool(...);
//     McpStdioServer(s).run();
//
//     var c = McpStdioClient('fun', ['server.fun'], [cwd: '.', timeout: 10000]);
//     c.initialize('my-client', '1.0');
//     c.listTools();
//     c.callTool('search', new [query: 'x']);
//     c.listResources();
//     c.readResource('docs://index');
//     c.listPrompts();
//     c.getPrompt('task', new [task: 'x']);
//     var r = c.run();   // r.tools / r.calls / r.resources / r.contents /
//                        // r.prompts / r.messages (plus r.description)
//
// run() raises when the server times out, exits non-zero, dies before answering
// every queued request, or writes a non-JSON line to stdout. A tool-level error
// response is surfaced as an isError result in r.calls, not raised.

use 'lib-mcp.fun';
use 'io.fun';
use 'process.fun';

fun _stderrLine(text)
  // diagnostics must never break the protocol loop
  try
    io.stderr().write(text & 10.toChar());
  except
  end try;
end fun;

fun _emit(msg)
  ?. msg.@toJson(json: true);
end fun;

class McpStdioServer(srv)
  var srv = srv;

  // FFI builds read the std handle directly: the RTL line reader binds to
  // the console on Windows and never sees a redirected stdin, where it
  // would block forever. No-FFI (POSIX safe) builds fall back to it.
  fun run()
    var rdr = nil;
    try
      rdr = io.stdin();
    except
      rdr = nil;
    end try;
    if rdr <> nil then
      var sc = io.scanner(rdr);
      while sc.scan() do
        handleLine(sc.text());
      end do;
      if sc.err() <> nil then _stderrLine('mcp: stdin read error: ' & sc.err()); end if;
    else
      var ok = true;
      var line = 'line'.input(ok: ok);
      while ok do
        handleLine(line);
        line = 'line'.input(ok: ok);
      end do;
    end if;
  end fun;

  fun handleLine(line)
    if line = '' then return; end if;
    var msg = nil;
    var bad = '';
    try
      // strict mode: lenient getJson silently FD-parses garbage
      msg = line.getJson(json: 2);
    except
      bad = _lastErrorText();
    end try;
    if bad <> '' then
      _emit(srv.replyError(nil, McpParseError, 'Parse error'));
      _stderrLine('mcp: invalid JSON line: ' & bad);
    else
      try
        var resp = srv.handle(msg);
        if resp <> nil then _emit(resp); end if;
      except
        _emit(srv.replyError(nil, McpInvalidRequest, 'Invalid request'));
        _stderrLine('mcp: invalid request: ' & _lastErrorText());
      end try;
    end if;
  end fun;
end class;

// response result or a raised error describing what went wrong
fun _respResult(resp, what)
  if resp = nil then raise 'mcp client: no ' & what & ' response'; end if;
  if resp.error <> nil then raise 'mcp client: ' & what & ' failed: ' & resp.error.message; end if;
  if resp.result = nil then raise 'mcp client: ' & what & ' returned no result'; end if;
  result = resp.result;
end fun;

class McpStdioClient(cmd, args, opts)
  var cmd     = cmd;
  var args    = args;
  var opts    = opts;
  var lines        = new [];
  var nextId       = 1;
  var initId       = nil;
  var listId       = nil;
  var callIds      = new [];
  var resListId    = nil;
  var readIds      = new [];
  var promptListId = nil;
  var promptIds    = new [];

  // queue the initialize handshake (request + initialized notification)
  fun initialize(name, version)
    var p = new [protocolVersion: McpVersion, clientInfo: new [name: name, version: version]];
    p.capabilities = McpEmptyMap();
    initId = nextId;
    lines.@add(McpRequest(nextId, 'initialize', p).@toJson(json: true));
    nextId += 1;
    lines.@add(McpNotification('notifications/initialized', nil).@toJson(json: true));
    result = this;
  end fun;

  fun listTools()
    listId = nextId;
    lines.@add(McpRequest(nextId, 'tools/list', McpEmptyMap()).@toJson(json: true));
    nextId += 1;
    result = this;
  end fun;

  fun callTool(name, arguments)
    var p = new [name: name];
    if arguments <> nil then p.arguments = arguments; end if;
    callIds.@add(nextId);
    lines.@add(McpRequest(nextId, 'tools/call', p).@toJson(json: true));
    nextId += 1;
    result = this;
  end fun;

  fun listResources()
    resListId = nextId;
    lines.@add(McpRequest(nextId, 'resources/list', McpEmptyMap()).@toJson(json: true));
    nextId += 1;
    result = this;
  end fun;

  // repeatable; r.contents collects every content item in queue order
  fun readResource(uri)
    var p = new [uri: uri];
    readIds.@add(nextId);
    lines.@add(McpRequest(nextId, 'resources/read', p).@toJson(json: true));
    nextId += 1;
    result = this;
  end fun;

  fun listPrompts()
    promptListId = nextId;
    lines.@add(McpRequest(nextId, 'prompts/list', McpEmptyMap()).@toJson(json: true));
    nextId += 1;
    result = this;
  end fun;

  // repeatable; r.messages collects messages, r.description keeps the first
  fun getPrompt(name, arguments)
    var p = new [name: name];
    if arguments <> nil then p.arguments = arguments; end if;
    promptIds.@add(nextId);
    lines.@add(McpRequest(nextId, 'prompts/get', p).@toJson(json: true));
    nextId += 1;
    result = this;
  end fun;

  // run the server once over the queued requests; responses matched by id
  fun run()
    var stdin = '';
    for ln in lines do stdin &= ln & 10.toChar(); end do;
    var o = new [stdin: stdin];
    if this.opts <> nil then
      if this.opts.timeout <> nil then o.timeout = this.opts.timeout; end if;
      if this.opts.cwd <> nil then o.cwd = this.opts.cwd; end if;
      if this.opts.output <> nil then o.output = this.opts.output; end if;
    end if;
    var r = process.run(this.cmd, this.args, o);
    if r.timedOut then raise 'mcp client: server timed out'; end if;
    if r.exitCode <> 0 then
      raise 'mcp client: server exited with ' & r.exitCode & ': ' & r.stderr;
    end if;
    var byId = McpEmptyMap();
    var sc = io.scanner(io.buffer(r.stdout));
    while sc.scan() do
      var ln = sc.text();
      if ln <> '' then
        var resp = nil;
        try
          resp = ln.getJson(json: 2);
        except
          raise 'mcp client: invalid response line: ' & ln;
        end try;
        var rid = nil;
        try
          rid = resp.id;
        except
          rid = nil;
        end try;
        if rid <> nil then byId[rid] = resp; end if;
      end if;
    end do;
    var out = new [ok: true, exitCode: r.exitCode];
    if initId <> nil then
      var ires = _respResult(byId[initId], 'initialize');
      out.protocolVersion = ires.protocolVersion;
      out.serverInfo = ires.serverInfo;
    end if;
    if listId <> nil then
      var lres = _respResult(byId[listId], 'tools/list');
      out.tools = lres.tools;
    end if;
    if resListId <> nil then
      var rres = _respResult(byId[resListId], 'resources/list');
      out.resources = rres.resources;
    end if;
    var contents = new [];
    for rid in readIds do
      var rr = _respResult(byId[rid], 'resources/read');
      var cs = rr.contents;
      if cs = nil then raise 'mcp client: resources/read returned no contents'; end if;
      for c in cs do contents.@add(c); end do;
    end do;
    out.contents = contents;
    if promptListId <> nil then
      var pres = _respResult(byId[promptListId], 'prompts/list');
      out.prompts = pres.prompts;
    end if;
    var messages = new [];
    var pdesc = nil;
    for pid in promptIds do
      var pr = _respResult(byId[pid], 'prompts/get');
      var ms = pr.messages;
      if ms = nil then raise 'mcp client: prompts/get returned no messages'; end if;
      for m in ms do messages.@add(m); end do;
      if pdesc = nil and pr.description <> nil then pdesc = pr.description; end if;
    end do;
    out.messages = messages;
    if pdesc <> nil then out.description = pdesc; end if;
    var calls = new [];
    for cid in callIds do
      var cr = byId[cid];
      if cr = nil then raise 'mcp client: no response for tools/call id ' & cid; end if;
      if cr.error <> nil then
        calls.@add(McpErrorResult(cr.error.message));
      else
        var res = cr.result;
        if res = nil then res = McpErrorResult('empty tool result'); end if;
        calls.@add(res);
      end if;
    end do;
    out.calls = calls;
    result = out;
  end fun;
end class;
