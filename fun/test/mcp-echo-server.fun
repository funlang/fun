// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT

// Fixture for lib-mcp-test: a tiny MCP stdio server with a working tool and
// one that always raises.
use 'fun/lib/lib-mcp.fun';
use 'fun/lib/lib-mcp-stdio.fun';

fun greet(a)
  result = 'hi ' & (a.who or 'u');
end fun;

fun fail(a)
  raise 'boom';
end fun;

var schema = new [type: 'object'];
var s = McpServer();
s.info = new [name: 'echo', version: '1'];
s.addTool('greet', 'greets', schema, greet);
s.addTool('fail', 'always raises', schema, fail);
McpStdioServer(s).run();
