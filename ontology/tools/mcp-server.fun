// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// mcp-server: a Model Context Protocol server over stdio (newline-delimited
// JSON-RPC 2.0), built on lib-mcp. It exposes the ontology to any
// MCP-capable agent.
//
//   fun ontology/tools/mcp-server.fun
//
// Add to an MCP client, for example:
//   { "command": "fun", "args": ["ontology/tools/mcp-server.fun"] }
//
// Tools:
//   ontology_search  {query, limit}          ranked concepts
//   ontology_get     {id}                    one full concept
//   fun_context      {task, budget, detail}  task-specific prompt pack
//   fun_run          {code, stdin, timeoutMs} run a script in a child process
//   fun_check        {code}                  parse without executing top level
//   stdlib_search    {query, limit}          standard library index search
//
// Resources:
//   ontology://index                         all concepts as id/name/level/summary JSON
//   ontology://concepts/{id}                 one full concept as JSON
//
// Prompts:
//   fun-task {task}                          task-specific prompt pack
//
// This server never writes to stdout except JSON-RPC responses. Keep stderr
// for diagnostics.

use 'ontology.fun';
use 'stdlib.fun';
use 'lib-path.fun';
use 'lib-set.fun';
use 'process.fun';
use 'fs.fun';
use 'lib-mcp.fun';
use 'lib-mcp-stdio.fun';

var TOOL_DIR = PathDir(1.arg());
var ROOT     = PathDir(TOOL_DIR);
var REPO     = PathDir(ROOT);
var DATA     = PathJoin([ROOT, 'data', 'fun.ontology.fd']);
var O        = load(DATA);
var STD      = stdlibIndex(PathJoin([REPO, 'fun', 'lib']), O.meta.funVersion);

fun cardOf(c)
  result = c.card or c.syntax or c.name;
end fun;

fun doSearch(a)
  var hits = search(O, a.query or '', a.limit or 10);
  var arr = [];
  for c in hits do
    var n = new [id: c.id, name: c.name, level: c.level, card: cardOf(c), summary: c.summary];
    if c.tags <> nil then n.tags = c.tags; end if;
    arr.@add(n);
  end do;
  result = McpText(arr.@toJson(json: true));
end fun;

fun conceptJson(id)
  var c = index(O)[id];
  if c = nil then result = nil; else result = c.@toJson(json: true); end if;
end fun;

fun doGet(a)
  var text = conceptJson(a.id);
  if text = nil then
    result = McpErrorResult('Unknown concept: ' & (a.id or ''));
  else
    result = McpText(text);
  end if;
end fun;

fun doIndexResource(uri)
  var out = new [];
  for c in O.concepts do
    out.@add(new [id: c.id, name: c.name, level: c.level, summary: c.summary]);
  end do;
  result = out.@toJson(json: true);
end fun;

fun doConceptResource(a)
  var text = conceptJson(a.id);
  if text = nil then raise 'Unknown concept: ' & (a.id or ''); end if;
  result = text;
end fun;

fun doTaskPrompt(a)
  result = context(O, a.task or '', 4000, 1);
end fun;

fun doContext(a)
  var detail = a.detail;
  if detail.type() = 0 then detail = 1; end if;
  result = McpText(context(O, a.task or '', a.budget or 4000, detail));
end fun;

fun runSource(code, stdin, timeoutMs, wrap)
  var d = fs.tempDir('fun-mcp-');
  var f = PathJoin([d, 'case.fun']);
  var src = code;
  if wrap then
    src = 'fun __mcp_check__()' & 10.toChar() & code & 10.toChar() & 'end fun;' & 10.toChar();
  end if;
  f.save(src);
  var r = process.run(0.arg(), [f], [timeout: timeoutMs or 8000, cwd: REPO, stdin: stdin or '', tree: true]);
  fs.removeAll(d);
  result = r;
end fun;

fun doRun(a)
  var r = runSource(a.code or '', a.stdin, a.timeoutMs, false);
  var out = 'exitCode: ' & r.exitCode & 10.toChar() & 10.toChar() & 'stdout:' & 10.toChar() & r.stdout;
  if r.stderr <> '' then out &= 10.toChar() & 'stderr:' & 10.toChar() & r.stderr; end if;
  if r.exitCode = 0 then
    result = McpText(out);
  else
    result = McpErrorResult(out);
  end if;
end fun;

fun doCheck(a)
  var r = runSource(a.code or '', '', 8000, true);
  if r.exitCode = 0 then
    result = McpText('ok');
  else
    result = McpErrorResult(r.stderr or 'syntax error');
  end if;
end fun;

fun doStdlib(a)
  var q = (a.query or '').lower();
  var limit = a.limit or 10;
  var scored = new [];
  for m in STD.modules do
    var score = 0;
    var hits = new [];
    if q = '' or m.name.lower().subpos(q) >= 0 then score += 10; end if;
    if q <> '' and m.summary.lower().subpos(q) >= 0 then score += 3; end if;
    for e in m.exports do
      if q <> '' and e.name.lower().subpos(q) >= 0 then
        score += 6;
        if hits.@count() < 8 then hits.@add(e.signature); end if;
      end if;
    end do;
    if score > 0 then
      scored.@add(new [score: score, name: m.name, platform: m.platform, summary: m.summary, matches: hits]);
    end if;
  end do;
  var out = new [];
  var used = new [];
  var n = 0;
  while n < limit and n < scored.@count() do
    var best = nil;
    var bestScore = -1;
    for x in scored do
      if used[x.name] = nil and x.score > bestScore then
        bestScore = x.score;
        best = x;
      end if;
    end do;
    if best = nil then exit; end if;
    used[best.name] = true;
    out.@add(best);
    n += 1;
  end do;
  result = McpText(out.@toJson(json: true));
end fun;

// --- registration --------------------------------------------------------

var searchSchema = new [
  type: 'object',
  properties: new [
    query: new [type: 'string', description: 'Natural language or identifier search terms'],
    limit: new [type: 'integer', description: 'Maximum results, default 10']
  ],
  required: ['query']
];
var getSchema = new [
  type: 'object',
  properties: new [id: new [type: 'string', description: 'Concept id, e.g. syntax.json']],
  required: ['id']
];
var contextSchema = new [
  type: 'object',
  properties: new [
    task: new [type: 'string', description: 'What the agent is trying to write'],
    budget: new [type: 'integer', description: 'Character budget, default 4000 (~1000 tokens)'],
    detail: new [type: 'integer', description: '0 card, 1 syntax, 2 examples']
  ],
  required: ['task']
];
var runSchema = new [
  type: 'object',
  properties: new [
    code: new [type: 'string', description: 'Fun source to execute'],
    stdin: new [type: 'string', description: 'Optional standard input'],
    timeoutMs: new [type: 'integer', description: 'Default 8000']
  ],
  required: ['code']
];
var checkSchema = new [
  type: 'object',
  properties: new [code: new [type: 'string', description: 'Fun source to parse']],
  required: ['code']
];
var stdlibSchema = new [
  type: 'object',
  properties: new [
    query: new [type: 'string', description: 'Module, function or class name fragment'],
    limit: new [type: 'integer', description: 'Maximum modules, default 10']
  ],
  required: ['query']
];

var S = McpServer();
S.info = new [name: 'fun-ontology', version: O.meta.version];
S.instructions = 'Fun is a small Pascal-family scripting language. Call fun_context before writing code, stdlib_search to find library entry points, then fun_check or fun_run.';
S.addTool('ontology_search', 'Search the Fun language ontology by intent, identifier or keyword.', searchSchema, doSearch,
  new [annotations: new [readOnlyHint: true, idempotentHint: true]]);
S.addTool('ontology_get', 'Return one concept with summary, syntax, transfer notes and runnable examples.', getSchema, doGet,
  new [annotations: new [readOnlyHint: true, idempotentHint: true]]);
S.addTool('fun_context', 'Compile a token-budgeted Fun context pack for a task.', contextSchema, doContext,
  new [annotations: new [readOnlyHint: true, idempotentHint: true]]);
S.addTool('fun_run', 'Run Fun code in a child process and return exitCode, stdout and stderr.', runSchema, doRun,
  new [annotations: new [openWorldHint: false, destructiveHint: false]]);
S.addTool('fun_check', 'Parse Fun code without running its top-level statements.', checkSchema, doCheck,
  new [annotations: new [readOnlyHint: true, idempotentHint: true]]);
S.addTool('stdlib_search', 'Search the pure-Fun standard library index by module, function or class name.', stdlibSchema, doStdlib,
  new [annotations: new [readOnlyHint: true, idempotentHint: true]]);

var taskArgs = new [];
taskArgs.@add(new [name: 'task', description: 'What the agent is trying to write', required: true]);
S.addResource('concept-index', 'ontology://index', 'All Fun concepts as id/name/level/summary JSON.', 'application/json', doIndexResource);
S.addResourceTemplate('concept', 'ontology://concepts/{id}', 'One full concept as JSON.', 'application/json', doConceptResource);
S.addPrompt('fun-task', 'Compile a token-budgeted Fun context pack for a task.', taskArgs, doTaskPrompt);

McpStdioServer(S).run();
