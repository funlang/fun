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

fun echoIndex(uri)
  result = 'echo index';
end fun;

fun echoConcept(a)
  result = 'echo ' & a.id;
end fun;

fun echoPrompt(a)
  result = 'task: ' & (a.task or '');
end fun;

var schema = new [type: 'object'];
var promptArgs = new [];
promptArgs.@add(new [name: 'task', description: 'task', required: true]);
var s = McpServer();
s.info = new [name: 'echo', version: '1'];
s.addTool('greet', 'greets', schema, greet);
s.addTool('fail', 'always raises', schema, fail);
s.addResource('index', 'echo://index', 'echo index', 'application/json', echoIndex);
s.addResourceTemplate('concept', 'echo://concepts/{id}', 'echo concept', 'application/json', echoConcept);
s.addPrompt('echo-task', 'echo prompt', promptArgs, echoPrompt);
McpStdioServer(s).run();
