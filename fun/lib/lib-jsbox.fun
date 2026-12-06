// Copyright (c) 2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// lib-jsbox: run machine-written JavaScript in a separate one-shot process.
//
//     use 'lib-jsbox.fun' as jsb;
//
//     var r = jsb.run(
//       "var s = 0; for (var i = 0; i < input.rows.length; i++) s += input.rows[i].n; return {sum: s};",
//       [rows: [[n: 1], [n: 2]]],
//       [timeout: 200, memory: 4 * 1024 * 1024, output: 256 * 1024]
//     );
//
//     if r.ok then ?. r.value; else ?. r.error.kind; end if;
//
// The worker is `fun-jsbox`, a standalone QuickJS-ng program built by
// `src/prj/fun/build-jsbox.sh`. It has no file, network, process, or module
// APIs. The JavaScript code is a pure function body: it receives `input` as a
// JSON value and must `return` a JSON-serializable value. `log(...)` appends a
// line to a bounded diagnostic buffer; the text comes back in `logs` and is
// never written to the worker's stdout.
//
// Resolution order for the worker path:
//   1. FUN_JSBOX environment variable
//   2. fun-jsbox next to the running interpreter (0.arg())
//   3. fun-jsbox on PATH, only when 0.arg() is unavailable
//
// This module needs an FFI-enabled interpreter because process.run and
// env.fun use getapi. A -safe build fails while loading env.fun/lib-host
// (getapi is denied), so the controller must be a trusted normal build.
//
// Options (all optional):
//   timeout  milliseconds, default 200, hard cap 10000
//   memory   bytes,        default 4 MiB, hard cap 64 MiB
//   output   bytes,        default 256 KiB, hard cap 4 MiB
//   logs     bytes,        default 8 KiB,  hard cap 1 MiB (0 disables)
//   seed     uint32,       default 1 (Math.random is seeded)
//   now      milliseconds, default 0 (Date.now is fixed)
//
// Return value:
//   [ok: true,  value: <json>, error: nil, logs: '...', logs_truncated: false,
//    usage: [...]]
//   [ok: false, value: nil,   error: [kind, name, message, line, column,
//                                     stack, retryable], logs: '...',
//    logs_truncated: false, usage: [...]]
//
// Error kinds: syntax, runtime, timeout, oom, output_limit, input_limit,
// worker, protocol, internal. Syntax/runtime errors carry 1-based line and
// column numbers so a model can repair the script.
//
// Large integers: JSON numbers are IEEE-754 doubles, so a Fun Int64 outside
// +/-(2^53-1) is sent to JavaScript as a decimal string, and a JavaScript
// BigInt result comes back as a decimal string. The value stays exact; only
// its type changes (number -> string). Use BigInt in the script when the
// arithmetic itself must exceed 2^53.

use 'process.fun';
use 'lib-path.fun';
use 'env.fun';
use 'fs.fun';

var _JB_TIMEOUT = 200;
var _JB_MEMORY = 4 * 1024 * 1024;
var _JB_OUTPUT = 256 * 1024;
var _JB_LOGS = 8 * 1024;
var _JB_MAX_TIMEOUT = 10000;
var _JB_MAX_MEMORY = 64 * 1024 * 1024;
var _JB_MAX_OUTPUT = 4 * 1024 * 1024;
var _JB_MAX_LOGS = 1024 * 1024;
var _JB_MAX_CODE = 4 * 1024 * 1024;
var _JB_SAFE_INT = 9007199254740991;   // 2^53 - 1
var _JB_SAFE_MIN = -9007199254740991;
var _JB_JSON_DEPTH = 200;

fun _jbOpt(opts, name, def)
  result = def;
  if opts = nil then return; end if;
  try
    if opts.@has(name) then
      var v = opts[name];
      if not v.eq(nil) then result = v; end if;
    end if;
  except
    raise 'jsbox: opts must be a set';
  end try;
end fun;

fun _jbClamp(v, def, lo, hi)
  if v.eq(nil) then result = def; return; end if;
  var t = v.type();
  if not (t.eq(3) or t.eq(5)) then result = def; return; end if;
  if v < lo then result = lo; return; end if;
  if v > hi then result = hi; return; end if;
  result = v;
end fun;

fun _jbIsColl(v)
  result = false;
  try
    result = not v.eq(v);
  except
    result = true;
  end try;
end fun;

// JSON numbers are IEEE-754 doubles, so an Int64 outside +/-(2^53-1) would
// silently round on the JavaScript side. Send those as decimal strings
// instead: the value stays exact and only its JavaScript type changes.
// The depth cap keeps a cyclic collection finite; @toJson still prints its
// usual "(Object)" marker at the repeated node.
fun _jbJsonize(v, depth)
  if v.eq(nil) then result = nil; return; end if;
  if v.type() = 3 then
    if v > _JB_SAFE_INT or v < _JB_SAFE_MIN then result = '' & v; else result = v; end if;
    return;
  end if;
  if not _jbIsColl(v) then result = v; return; end if;
  if depth >= _JB_JSON_DEPTH then result = v; return; end if;

  var n = 0;
  try
    n = v.@count();
  except
    result = v;
    return;
  end try;

  var isMap = false;
  if n = 0 then
    if v.@toJson(json: true) = '{}' then isMap = true; end if;
  else
    v.@each((x, k){ if k <> '' then isMap = true; end if; });
  end if;

  if isMap then
    var m = '{}'.getJson(json: true);
    v.@each((x, k){ m[k] = _jbJsonize(x, depth + 1); });
    result = m;
  else
    var a = new [];
    v.@each((x, k){ a.@add(_jbJsonize(x, depth + 1)); });
    result = a;
  end if;
end fun;

fun _jbError(kind, name, message, retryable)
  result = new [
    protocol: 1,
    ok: false,
    value: nil,
    logs: '',
    logs_truncated: false,
    error: new [
      kind: kind,
      name: name,
      message: message,
      line: 0,
      column: 0,
      stack: '',
      retryable: retryable
    ],
    usage: new [
      wall_ms: 0,
      timeout_ms: 0,
      memory_bytes: 0,
      output_bytes: 0
    ]
  ];
end fun;

fun _jbWorker()
  var p = env.get('FUN_JSBOX');
  if not p.eq(nil) and not p.eq('') then result = p; return; end if;
  var exe = 0.arg();
  if not exe.eq(nil) and not exe.eq('') then
    var base = PathJoin([PathDir(exe), 'fun-jsbox']);
    if fs.exists(base) then result = base; return; end if;
    if fs.exists(base & '.exe') then result = base & '.exe'; return; end if;
    result = base;
  else
    result = 'fun-jsbox';
  end if;
end fun;

fun _jbRunProcess(text, timeout, output)
  var p = _jbWorker();
  try
    // The worker caps its own JSON result. This parent-side cap also bounds
    // stdout from a compromised worker before it exits.
    result = process.run(p, [], [stdin: text, timeout: timeout, output: output]);
  except
    raise 'jsbox: cannot start ' & p & ' (' & ('' & @) & ')';
  end try;
end fun;

fun run(code, input, opts)
  if not code.type().eq(8) then
    raise 'jsbox: code must be a string';
  end if;
  // JSON has no cycle representation. Fun collections that contain a cycle
  // are serialized with `"(Object)"` at the repeated node; the clone fix keeps
  // that from overflowing the native stack, but the cycle itself is not
  // reconstructed on the JavaScript side.
  if code.length() > _JB_MAX_CODE then
    result = _jbError('input_limit', 'RangeError', 'code exceeds the size limit', false);
    return;
  end if;

  var timeout = _jbClamp(_jbOpt(opts, 'timeout', _JB_TIMEOUT), _JB_TIMEOUT, 1, _JB_MAX_TIMEOUT);
  var memory = _jbClamp(_jbOpt(opts, 'memory', _JB_MEMORY), _JB_MEMORY, 256 * 1024, _JB_MAX_MEMORY);
  var output = _jbClamp(_jbOpt(opts, 'output', _JB_OUTPUT), _JB_OUTPUT, 1024, _JB_MAX_OUTPUT);
  var logs = _jbClamp(_jbOpt(opts, 'logs', _JB_LOGS), _JB_LOGS, 0, _JB_MAX_LOGS);
  var seed = _jbOpt(opts, 'seed', 1);
  var now = _jbOpt(opts, 'now', 0);

  var req = new [
    protocol: 1,
    op: 'eval',
    code: code,
    input: _jbJsonize(input, 0),
    limits: new [
      timeout_ms: timeout,
      memory_bytes: memory,
      output_bytes: output,
      logs_bytes: logs
    ],
    seed: seed,
    now_ms: now
  ];

  var text = nil;
  try
    text = req.@toJson(0, json: true);
  except
    result = _jbError('protocol', 'TypeError', 'input is not JSON-serializable: ' & ('' & @), false);
    return;
  end try;

  var r = nil;
  try
    r = _jbRunProcess(text, timeout + 1000, output + logs + 64 * 1024);
  except
    result = _jbError('worker', 'WorkerError', '' & @, false);
    return;
  end try;

  if r.timedOut then
    result = _jbError('timeout', 'TimeoutError', 'worker exceeded the hard timeout', true);
    return;
  end if;
  if r.outputExceeded then
    result = _jbError('output_limit', 'RangeError', 'worker output exceeded the limit', true);
    return;
  end if;
  if not r.ok then
    var why = r.stderr;
    if r.exitCode.eq(159) then
      why = 'worker was killed by the seccomp filter (forbidden system call)';
    end if;
    if why.eq(nil) or why.eq('') then why = 'worker exited with code ' & ('' & r.exitCode); end if;
    result = _jbError('worker', 'WorkerError', why, false);
    return;
  end if;

  var resp = nil;
  try
    resp = r.stdout.getJson(json: true);
  except
    result = _jbError('protocol', 'ProtocolError', 'invalid worker response: ' & ('' & @), false);
    return;
  end try;
  if resp.eq(nil) then
    result = _jbError('protocol', 'ProtocolError', 'worker response is not an object', false);
    return;
  end if;
  if resp.ok.eq(nil) then
    result = _jbError('protocol', 'ProtocolError', 'worker response has no ok field', false);
    return;
  end if;
  result = resp;
end fun;
