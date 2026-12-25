# Standard library guide

The standard library in [`fun/lib`](../fun/lib) is written in pure Fun: about
90 public modules. The directory has 137 `.fun` files in total, including
platform variants and internal helpers; six modules need Windows, raw sockets,
or a macOS-only backend.

This guide is the detailed companion to the summary in the README. It covers
the module map, the larger runtime libraries, and the edge cases that are easy
to get wrong. For syntax and language semantics, see the
[manual](https://funlang.org/man.htm); for a guided introduction, see the
[tutorial](tutorial.md).

## Contents

- [Module map](#module-map)
- [Workers and the `fun-mt` build](#workers-and-the-fun-mt-build)
- [Logging](#logging)
- [Runtime diagnostics](#runtime-diagnostics)
- [UUIDs](#uuids)
- [Date and time](#date-and-time)
- [Cron scheduling](#cron-scheduling)
- [HTTP helpers](#http-helpers)
- [MCP](#mcp)
- [Environment variables](#environment-variables)
- [Command-line programs](#command-line-programs)
- [Filesystem](#filesystem)
- [Byte streams and process stdio](#byte-streams-and-process-stdio)
- [Pipes](#pipes)
- [Child processes](#child-processes)
- [TOML](#toml)
- [CSV](#csv)
- [Archives (lib-zip / lib-tar)](#archives-lib-zip--lib-tar)
- [JSON Schema](#json-schema)
- [C declarations and structures](#c-declarations-and-structures)
- [JIT and machine code](#jit-and-machine-code)
- [Platform-split convention](#platform-split-convention)

---

## Module map

- **Data**: `lib-json`, `lib-fd`, `csv`, `toml`, `jsonschema`, `lib-yaml`, `lib-xml`, `lib-base64`, `lib-cstruct`, `lib-md5`, `lib-crypt`, `lib-hmac`, `lib-url`
- **Utility**: `uuid`, `lib-utils`, `lib-param`
- **Collections / algorithms**: `lib-set`, `lib-tree`, `lib-stack`, `lib-dyns`, `lib-math`, `lib-bnf`
- **Text**: `lib-string`, `lib-regex`, `lib-match`, `lib-unicode`
- **System / IO**: `lib-file`, `lib-os`, `lib-host`, `lib-path`, `lib-stream`, `lib-input`, `lib-zlib`, `lib-zip`, `lib-tar`, `lib-sse-compress`, `env`, `cli`, `fs`, `io`, `process`, `logging`, `runtime`, `cron`, `lib-time`, `lib-datetime`, `lib-cmdline`, `lib-proc`
- **Network**: `lib-winsock`, `lib-netif`, `lib-icmp`, `lib-ajax`, `lib-jsonrpc`, `http-server`, `http-client`, `http-auth`, `http-bearer`, `http-cors`, `http-multipart`, `http-session`, `jwt`, `lib-mcp`
- **Databases**: `lib-orm`, `lib-orm-pro`, `lib-orm-gen`, `lib-orm-rpc`, `lib-orm-cte`, `lib-ado`, `lib-ado-schema`
- **Native / low-level**: `lib-winapi`, `lib-winole`, `lib-registry`, `lib-cwinapi`, `lib-cstruct`, `lib-tcc` (C compile), `lib-jit`, `lib-asm`, `lib-asm-pro`, `lib-asm-a64`, `lib-eval`
- **UI**: `lib-ui`, `lib-ui-base`, `lib-dialog`, `lib-trayicon`
- **Concurrency / async**: `lib-async`, `lib-jsasync`, `lib-bind`, `lib-message`, `lib-worker`
- **Sandbox**: `lib-jsbox`
- **Testing**: `test` (registration, assertions and benchmarks for `fun test`)

## Workers and the `fun-mt` build

`lib-worker` needs the opt-in `funcmd-mt` build. Release archives on the five
stable platforms ship it as `fun/fun-mt`; the LoongArch64/riscv64 nightly
prerelease stages include it too. From source use
`src/prj/fun/make-linux-x86_64-mt.sh`, `FUN_THREADS=1 make-macos.sh`, or
`make-win64-mt.bat`; for the prerelease Linux targets pass
`FUN_THREADS=1 FULL=1` to their `make-linux-*.sh` script. The default `funcmd`
stays single-threaded and reports a clear error on first use.

A worker parses its own module and owns its AST and heap, so nothing Fun-visible
is shared between threads. Results are strings; `Shared` and `Channel` copy
values in and out:

```fun
use 'lib-worker.fun';
var w = WorkerFile('job.fun', 'sum', (new [1000]).@toJson(fd: true));
var total = w.join(-1);
if w.error() <> nil then raise w.error(); end if;

Shared('counter').add('done', 1);          // named, process-wide store
Channel('log').send('job finished');       // named FIFO
```

Use `onDone` + `workerTick()` for completions on the main thread. A resident
pool (`WorkerPool(file, size)`) and cooperative `cancel()` are also available.
See [`worker-model.md`](../fun/lib/worker-model.md) for the isolation model,
idioms, and limits.

## Logging

Logging is configured once and then used through named loggers:

```fun
use 'logging.fun';

logging.config([level: 'debug']);   // per-name: [levels: ['http': 'debug']]
var logger = logging.getLogger('http');
logger.info('request', [path: '/users']);
```

The default is stderr + info + text with the call-site source;
`logging.config` replaces handlers/formatters, `newLogger` creates an
independent sink, and a formatter's `sourcePath` selects short/full/base paths.

## Runtime diagnostics

Runtime errors include the failing statement and a call-site traceback. Scripts
can inspect the same information directly:

```fun
use 'runtime.fun';

var s = runtime.source();   // [file, path, line, function, className]
var st = runtime.stack();   // innermost-first frames
runtime.root('/app');       // root for the short path, default is startup cwd

try
  risky();
except
  var e = runtime.lastError(); // message, file, path, line, function, stack
end try;
```

## UUIDs

`uuid` generates RFC 9562 UUIDs from the operating system's CSPRNG. There is no
seeding and no userspace fallback: a failed read raises instead of silently
degrading to a weaker source.

```fun
use 'uuid.fun';

UUID();                      // 4f3c2b1a-9d8e-4f7a-8b6c-0123456789ab (version 4)
UUID7();                     // 0192a3b4-c5d6-7e8f-9a0b-1c2d3e4f5a6b (version 7)
UUID7(1700000000123);        // version 7, stamped with a specific millisecond
```

- `UUID()` is version 4: all 122 non-fixed bits come from `getentropy()` on
  Unix and `RtlGenRandom` on Windows, falling back to `/dev/urandom` only on a
  libc old enough not to export `getentropy()`.
- `UUID7([unixMs])` is version 7: the leading 48 bits hold the Unix timestamp
  in milliseconds, big-endian. When the timestamp comes from the clock, the
  12-bit `rand_a` field is a counter following RFC 9562 Section 6.2 (Method
  1): it is seeded from the CSPRNG at each new millisecond and incremented
  within it, so values created in the same millisecond sort in creation
  order. The state belongs to the interpreter, so workers and processes keep
  separate counters. A counter holds 4096 values per millisecond; on rollover
  the timestamp moves one millisecond ahead and the counter reseeds, one of
  the rollover strategies the RFC allows. If the wall clock moves backwards,
  the previous timestamp is reused and the counter increments, so later values
  still sort after earlier ones. The clock is consulted only when `unixMs` is
  omitted, by way of `HostUnixMs()` in `lib-host`; the OS CSPRNG is still
  required, exactly as for `UUID()`.
- `unixMs` must be an integer in `0 .. 2^48 - 1`; anything else raises. Passing
  `0` stamps the UUID with the epoch. An omitted argument is `nil` at runtime
  and cannot be told apart from one, so `UUID7(nil)` is the same call as
  `UUID7()`.
- An explicit `unixMs` is stamped exactly as given, with a random `rand_a`,
  and does not touch the monotonic state. Replaying or importing timestamps
  therefore never moves the generator clock, but explicit values carry no
  same-millisecond ordering guarantee.

## Date and time

`lib-time` keeps the historical built-ins (`0.time()` for the time of day,
`1.time()` for date and time, `.format()` with Delphi tokens, and `.toTime()`
for `YYYY-MM-DD[ HH:MM:SS]`). The separate `lib-datetime` module adds an
offset-aware `datetime` object. Its canonical value is Unix milliseconds in
UTC, which avoids the ambiguity of a local `TDateTime`.

```fun
use 'lib-datetime.fun';

var t = datetime.parse('2026-12-13T10:00:00+08:00');  // 1797127200000
datetime.iso(t);                                       // 2026-12-13T02:00:00.000Z
datetime.format(t, 'yyyy-MM-dd hh:nn:ss', [timezone: '+08:00']);
                                                       // 2026-12-13 10:00:00
datetime.parse('2026-07-01T12:00:00+08:00[Asia/Shanghai]');
datetime.parse('2026-03-08T02:30:00[America/New_York]');
                                                       // 2026-03-08T07:30:00.000Z
datetime.add(t, [days: 1, hours: 2]);
datetime.diff(t, 0, 'days');
```

- `datetime.parse(s, [timezone: ..., disambiguation: ..., offset: ...])` accepts
  RFC 3339 and RFC 9557 (IXDTF) dates and times, optional fractional seconds,
  `Z` / `+08:00` / `-0530` offsets, and a zone suffix such as
  `2026-07-01T12:00:00+08:00[Asia/Shanghai]`. Unknown elective suffix tags are
  ignored; unknown critical tags are rejected.
- A wall time without an offset is interpreted in `timezone` (or `local: true`).
  Without either it is UTC. `disambiguation` is `compatible` by default:
  an overlap picks the earlier instant and a gap shifts forward, matching
  RFC 5545 section 3.3.5 and Temporal. `earlier`, `later` and `reject` are
  also accepted.
- When a string has both a numeric offset and a zone, `offset: 'reject'`
  (the default) requires them to agree, `prefer` falls back to the zone,
  `ignore` uses the zone, and `use` keeps the numeric offset. `Z[zone]`
  always fixes the instant, as RFC 9557 specifies.
- `datetime.format(ms, pattern, [timezone: ...])` supports `yyyy`, `yy`, `mm`,
  `dd`, `hh`, `nn`, `ss`, `zzz` (milliseconds) and `ooo` (offset like
  `+08:00`). Zones are `utc`, `local`, a fixed offset, or an IANA name such as
  `Asia/Shanghai`.
- `datetime.iso(ms, [timezone: ...])` emits RFC 3339 for minute-precision
  offsets, using `Z` for UTC. Historical sub-minute offsets use the ISO 8601
  seconds form, for example `-00:44:30`.
- `datetime.fromParts(y, mo, d, h, mi, s, ms, [timezone: ..., disambiguation: ...])`
  resolves fields directly without building a string.
- `datetime.add` accepts `years`, `months`, `weeks`, `days`, `hours`,
  `minutes` and `seconds`; month and year additions clamp to the last day of
  the target month. Calendar units are applied to the wall time and resolved
  in `timezone`, while hours, minutes and seconds are exact durations added after
  that resolution. This matches `java.time` and Temporal.
  `datetime.diff` accepts `ms`, `seconds`, `minutes`, `hours` and `days`.
- `datetime.now()` returns Unix milliseconds from the host wall clock.
- `datetime.zoneOffset` returns minutes east of UTC;
  `datetime.zoneOffsetSeconds` returns seconds, which preserves historical
  offsets such as `-00:44:30`.
- Named IANA zones read the host's timezone database (TZif) on POSIX. Fun does
  not ship tzdata; updating it is the OS or container's job. The search order
  is `FUN_TZDIR`, `ZONEINFO`, then `/usr/share/zoneinfo`, `/usr/lib/zoneinfo`,
  `/usr/share/lib/zoneinfo` and `/etc/zoneinfo`. Minimal images need a
  tzdata package or a mounted zoneinfo tree. RFC 9636 TZif versions 1 through
  4 are accepted; leap-second records are ignored because Unix time does not
  count leap seconds.
- Windows has no IANA tree, so named zones raise there; `utc`, `local` and
  fixed offsets still work. A safe build falls back the same way because
  native file access is denied.
- On POSIX, `local` calls the host's `localtime` for the requested instant, so
  `TZ`, `/etc/localtime` and DST rules outside the current period are handled
  correctly. Windows `local` uses the host's current offset.

## Cron scheduling

`cron` provides cron expressions and fixed intervals on the same blocking,
single-threaded model:

```fun
use 'cron.fun';
var s = CronScheduler([timezone: 'Asia/Shanghai', onError: (job, err) {
  logger.error('cron job failed', [job: job['id'], error: err]);
}]);
var daily = s.addJob('0 3 * * *', cleanup);          // 03:00 Asia/Shanghai
var weekday = s.addJob('0 9 * * 1-5', report,
                       [timezone: 'America/New_York']); // per-job override
var every30s = s.addJob('0-30 * * * * *', cleanup, [withSeconds: true]);
s.every('1s', refresh);                              // elapsed, ignores zones
s.removeJob(daily);
s.run();                                             // or s.tick() in a loop
```

- One scheduler per daemon; ids start at 1 and are never reused. `addJob`
  accepts ranges, lists, steps and `@hourly`/`@daily`; Quartz/AWS extensions
  (`?`, `L`, `W`, `#`, year) are rejected.
- Time zones: `CronScheduler([timezone: ...])` sets the default for new jobs and
  `addJob(..., [timezone: ...])` overrides it. Precedence is the job option, the
  scheduler default, then the process-local zone. Values are IANA names, `UTC`,
  `local`, or fixed offsets such as `+08:00`. `jobs()` reports the resolved
  `timezone` for each cron job, with `local` for the process zone.
- Cron fields match wall time in the job's zone. A wall time is resolved with
  the RFC 5545 / Temporal `compatible` rule: a spring-forward gap shifts
  forward by the gap, and a fall-back overlap uses the earlier instant, so the
  repeated hour runs once. Scheduling always picks the next instant strictly
  after "now", so a scheduler started inside a repeated hour still fires the
  remaining occurrence. Named zones read the host's tzdata on POSIX; Windows
  supports `UTC`, `local` and fixed offsets only, and its `local` uses the
  host's current offset.
- In a container, set `TZ` (and install the tzdata package) to choose the
  process-local zone. A job without `timezone` follows it, so
  `TZ=Asia/Shanghai fun app.fun` schedules in Shanghai without per-job options.
  A Kubernetes CronJob is different: its schedule is evaluated by the
  controller, so use `.spec.timeZone` there.
- `run()` sleeps until the nearest job (capped at 1 s) and fires a missed
  occurrence once. Cron deadlines are absolute instants checked against a
  monotonic clock, so DST changes no longer shift a job by an hour. `every`
  intervals remain monotonic elapsed time and ignore the zone.
- For an `HttpServer` or another poll loop, drive one pass with `tick()` and
  `nextWaitMs(maxMs)` instead of `run()`. Callbacks run synchronously, so a
  slow handler delays the loop; `tick()` is rejected while `run()` is active.
- `jobs()` items carry a `stats` sub-map: `lastRunAt`, `lastSuccessAt`,
  `errors` and `lastErrorMessage`. `lastRunAt` updates when a callback starts;
  success clears `lastErrorMessage` and updates `lastSuccessAt`, while `errors`
  stays cumulative. Statistics update even without `onError`, and `onError`
  sees the updated snapshot.
- Callback errors are not actively reported without `onError`, but the failure
  statistics remain visible in `jobs()`.

## URL parsing

`lib-url` splits and rebuilds URLs without decoding components:

```fun
use 'lib-url.fun';

var u = UrlParse('https://user:pass@example.com:8080/a/b?x=1#frag');
u['scheme'];    // https
u['host'];      // example.com
u['port'];      // 8080
u['path'];      // /a/b
u['query'];     // x=1
u['fragment'];  // frag
UrlBuild(u);    // the same URL
```

Query and fragment are raw strings; use `PercentEncode`/`UrlEncode` when building
components. `UrlBuild` accepts the same fields and preserves empty `?`/`#`.

## HTTP helpers

On the response side, `res.send` writes the body as-is. `res.text`, `res.html`
and `res.json` set a default `Content-Type` only when the caller has not set
one, so a custom media type is preserved. `res.json` emits `application/json`
without a charset parameter. `HEAD` reuses the matching `GET` route and returns
the same `Content-Length` without a body; `204`, `304` and `1xx` send neither a
body nor `Content-Length`. Response header names are case-insensitive, control
characters in values are rejected, and caller-supplied
`Content-Length`/`Transfer-Encoding` are ignored. A request with conflicting
`Content-Length` values or an unsupported `Transfer-Encoding` gets 400 and the
connection is closed.

`res.reply(name, value, opts)` selects a representation from one internal
format table. The short names are `json`, `xml`, `fd`, `text`, `html`, `csv`,
`form`, `binary` and `sse`; a literal media type is also accepted. `opts` may
carry `status`, `headers`, and for JSON `pretty` and `raw`.

| helper | media type | body |
|---|---|---|
| `res.json(v, opts)` | `application/json` | JSON-encoded value; `pretty` sets indentation, `raw` skips encoding |
| `res.xml(s, opts)` | `application/xml; charset=utf-8` | XML text |
| `res.fd(v, opts)` | `text/fd; charset=utf-8` | FD-encoded value |
| `res.form(m, opts)` | `application/x-www-form-urlencoded; charset=utf-8` | URL-encoded map |
| `res.binary(data, type)` | `application/octet-stream` or `type` | raw bytes |

`req.accepts(['json', 'xml'])` returns the best offered name for the request's
`Accept` header, or `nil`. `res.negotiate(req, [json: true, xml: true])`
returns the chosen key and adds `Vary: Accept`; when nothing matches it sends
406 and returns `nil`. The caller dispatches on the returned key.

`res.file(path, opts)` serves a file with an ETag, conditional `GET`
(`If-None-Match`), single-range `Range` requests (206/416) and optional
`download`, `type`, `maxAge` and `etag: false` options. The body is read whole;
use a streaming server for very large media.

`res.sse()` writes the `text/event-stream` headers immediately and returns a
writer. The connection is delimited by close because the stream length is
unknown:

```fun
fun events(req, res)
  var e = res.sse();
  e.send('hello');
  e.send('two', [event: 'tick', id: '7']);
  e.json([ok: true]);
  e.comment('done');
  e.close();
end fun;
```

`app.ws(path, handler)` registers a WebSocket route. The core performs the
RFC 6455 handshake; the handler receives the connection after the 101 and
registers callbacks:

```fun
app.ws('/ws/echo', (c) {
  c.onOpen((x) { c.send('ready'); });
  c.onText((m) { c.send('echo:' & m); });
  c.onBinary((b) { c.sendBinary(b); });
  c.onClose((code) { });
});
```

`c.send` and `c.sendBinary` write text or binary frames; `c.ping`, `c.pong`
and `c.close(code, reason)` send control frames. `c.path`, `c.header(k)`,
`c.query(k)` and `c.param(k)` describe the handshake request. `onPing` and
`onPong` observe control frames, and an incoming ping is answered
automatically. Fragmented messages are reassembled before `onText`/`onBinary`.
`app.ws(path, [maxPayload: n], handler)` caps each message (default 1 MiB) and
closes with 1009 when exceeded. Unknown paths get 404 before the upgrade.

Uploaded forms are available directly; `HttpMultipartWriter` builds the same
bodies for client uploads:

```fun
var m = req.multipart();
var name = m.fields['name'][0];
var file = m.files['avatar'][0];
```

Cookies can be signed, and `jwt` signs/verifies tokens with the same helpers:

```fun
res.signedCookie('uid', 'u1', secret, [path: '/', httpOnly: true]);
var r = req.signedCookie('uid', secret);

use 'jwt.fun';
var token = jwt.sign([sub: 'u1', exp: jwt.now() + 3600], secret);
var v = jwt.verify(token, secret, [issuer: 'app']);
```

## TLS streams

`tls` adds TLS to any TCP conversation. Certificate chain and hostname checks
are on by default (the CA store is the system's); the stream satisfies the
`io.Reader`/`io.Writer` contract:

```fun
use 'tls.fun';

var cr = 13.toChar();
var nl = 10.toChar();
var s = tls.connect('example.com', 443, [timeout: 10000]);
s.write('GET / HTTP/1.0' & cr & nl & 'Host: example.com' & cr & nl & cr & nl);
var response = s.read(16384);
s.close();
```

`tls.wrap` upgrades a socket that has already been talking plain text — the
STARTTLS shape. The connection must have no unread data:

```fun
use 'lib-winsock.fun';
var fd = ConnectSocket('smtp.example.com', 587);
SendAll(fd, 'EHLO me\r\n');
... read the greeting, send STARTTLS ...
var s = tls.wrap(fd, [host: 'smtp.example.com']);
```

`verify: false` skips certificate checks. `opts.timeout` (ms) covers TCP
connect and the handshake; reads and writes block. TLS itself always comes
from the host system (libssl on Linux/macOS) — fun ships no crypto library.
`close()` sends TLS `close_notify`. On POSIX the first call ignores `SIGPIPE`
for the process, so a peer that disappears mid-write surfaces as a normal
error instead of terminating the interpreter. (The Windows SChannel backend
is still to come; calls raise there.)

## Sending mail

`smtp` is an RFC 5321 client for sending mail — the protocol state machine
and the MIME builder are written in Fun on top of the `tls` module, the same
split Python's smtplib or Go's net/smtp use. Port 465 uses implicit TLS;
587/25 connect plain and upgrade with STARTTLS when the server advertises it
(`opts.tls: 'auto'` is the default, `'implicit'` and `'none'` override).
AUTH PLAIN/LOGIN is chosen from the server's EHLO advertisement:

```fun
use 'smtp.fun';

var s = smtp.open('smtp.example.com', 587,
                  [user: 'me@example.com', pass: 'secret', timeout: 10000]);
var msg = smtp.message([from: 'me@example.com',
                        'to': ['you@example.com'],
                        subject: 'report',
                        body: 'numbers attached',
                        attachments: [[name: 'data.csv', data: csvText]]]);
s.send('me@example.com', ['you@example.com'], msg);  // envelope; Bcc here only
s.close();
```

`smtp.message` builds the RFC 5322/MIME message as a pure function: CRLF
lines, RFC 2047 encoded words for non-ASCII subjects, base64 bodies for
non-ASCII content, `multipart/mixed` with base64 attachments. Envelope
addresses (the `send` arguments) are separate from the headers — Bcc
recipients go into the envelope only. Every failure raises
`smtp: <stage>: <reply code> <text>` with the stage named (connect, greet,
ehlo, starttls, auth, mail, rcpt, data, quit); `opts.timeout` covers the TCP
connect and every command's reply. Header lines are not folded. (The Windows
backend is still to come; the module loads there and calls raise.)

## MCP

`lib-mcp` implements the Model Context Protocol (the initialize/tools
handshake over JSON-RPC 2.0), so any Fun program can expose or consume an MCP
server through library calls. The protocol core does no IO; transports live in
`lib-mcp-stdio` (stdio) and `lib-mcp-http` (a Streamable HTTP v1 subset).

```fun
use 'lib-mcp.fun';
use 'lib-mcp-stdio.fun';

fun search(a)
  result = McpText('hits for ' & a.query);
end fun;

var s = McpServer();
s.info = new [name: 'my-server', version: '1.0'];
s.addTool('search', 'Search the catalog', schema, search);
McpStdioServer(s).run();                 // serve on stdin/stdout
```

- `McpServer.handle(msg)` takes a decoded request map and returns the response
  map, or nil for notifications. Tool handlers receive the arguments map and
  return a string (wrapped as text content), a result map with
  `content`/`isError`, or nil (empty text); a raising handler becomes an
  `isError` result instead of a broken connection. Unknown tools answer
  -32602.
- When a tool declares an `inputSchema`, its arguments are validated with
  `jsonschema.fun` before the handler runs. A violation is an `isError` result
  whose text names the first problem and whose `structuredContent` carries
  `{error: 'invalid_arguments', tool, errors: [...]}` with the usual
  path/keyword/message entries, so the model can retry instead of the client
  treating it as a protocol failure. Set `s.validateArgs = false` to pass
  arguments through unchecked. A schema given as JSON/FD text is parsed once
  at `addTool`, so `tools/list` always advertises an object.
- `addTool(name, description, inputSchema, handler, opts)` accepts an optional
  fifth argument; `opts.annotations` (`title`, `readOnlyHint`,
  `idempotentHint`, `destructiveHint`, `openWorldHint`) is passed through to
  `tools/list`. `opts.outputSchema` advertises an object schema and switches
  the handler to structured output: its return value is validated, then sent
  as `structuredContent` plus a JSON text content block, with a mismatch
  reported as an `isError` result carrying `error: 'invalid_output'`.
- initialize negotiates the protocol version per spec: `McpVersions` lists the
  supported versions, newest first; a requested version from the list is
  echoed, anything else gets the newest one. Capabilities always advertise
  tools, resources (`subscribe: false, listChanged: false`) and prompts.
- `addResource(name, uri, description, mimeType, handler)` registers a static
  resource; `addResourceTemplate(name, uriTemplate, description, mimeType,
  handler)` registers a URI template with whole-segment `{var}` captures.
  `resources/read` tries the static table first, then templates in
  registration order; handlers receive the URI string (static) or the
  captured variable map (template) and return text or a `contents` map.
- `addPrompt(name, description, arguments, handler)` registers a prompt;
  `prompts/get` enforces `required` arguments, then passes the argument map
  to the handler, wrapping a string as one user text message (a `messages`
  map is returned as-is).
- Unknown resources/prompts and missing required prompt arguments answer
  -32602; a raising resource/prompt handler answers -32603 (unlike tools,
  which surface a business error as an `isError` result).
- The stdio transport is newline-delimited JSON-RPC (one UTF-8 message per
  line): stdout carries protocol messages only, diagnostics go to stderr;
  empty lines are skipped, a bad JSON line answers -32700 and the loop
  continues, EOF exits cleanly.
- `McpStdioClient` drives a server child process in batch mode:
  `initialize`/`listTools`/`callTool`/`listResources`/`readResource`/
  `listPrompts`/`getPrompt` queue requests and `run()` sends them all in one
  process, matching responses by id (Fun has no interactive subprocess stdio
  yet). Results land in `protocolVersion`/`serverInfo`/`tools`/`calls`,
  `resources`, flattened `contents`, `prompts`, and flattened `messages`
  (plus `description` for a prompt). Timeouts, non-zero exits, missing
  responses and bad response lines raise; tool-level errors surface as
  `isError` results in `calls`.
- The HTTP transport (`lib-mcp-http`) implements a Streamable HTTP v1 subset:
  `POST /mcp` answers one request per POST. When `Accept` contains
  `text/event-stream` the response is a single-message SSE stream
  (`event: message`, `data: <response>`, `Connection: close`, no
  `Content-Length`); otherwise it is `application/json`. The initialize
  response carries `Mcp-Session-Id` and later requests must echo it (400 when
  missing, 404 for unknown sessions); notifications answer 202 and HTTP-level
  errors stay JSON/text. A present `Origin` must match `Host` (403 otherwise);
  no `Origin` is allowed for curl/SDK clients. GET answers 405 (no
  server-initiated stream).
- `resources/subscribe`, server-initiated SSE, pagination (`nextCursor`),
  OAuth, sampling/roots and similar capabilities are not supported yet.

## Environment variables

Environment variables need no platform-specific FFI:

```fun
use 'env.fun';
var home = env.get('HOME');
var port = env.get('PORT', '8080');
```

## Command-line programs

`cli` is a small command framework. A root command owns global flags and
subcommands, and every subcommand is the same `cli.command` object. Help,
version, aliases, env fallback, required flags, hooks and exit codes are built
in.

```fun
use 'cli.fun';

fun hello(ctx)
  var times = ctx.int('times');
  for i = 1 to times do
    ?. 'hello ' & ctx.string('name');
  end do;
end fun;

fun serve(ctx)
  ?. 'serving on port ' & ctx.int('port');
end fun;

var root = cli.command('demo', [
  usage: 'demo command-line tool',
  version: '1.0.0'
]);
root.flag(cli.string('name', [aliases: ['n'], value: 'world', usage: 'who to greet']));
root.flag(cli.int('times', [aliases: ['t'], value: 1, usage: 'repeat count']));
root.action(hello);
root.command(cli.command('serve', [
  usage: 'start the server',
  flags: [cli.int('port', [aliases: ['p'], value: 8080, usage: 'listen port'])],
  action: serve
]));

var code = root.run();          // nil: process arguments
if code <> 0 then cli.quit(code); end if;
```

```text
$ demo --name bob -t 2
hello bob
hello bob
$ demo serve -p 9000
serving on port 9000
$ demo --help
$ demo --version
```

`cli.command(name, opts)` accepts `usage` (a one-line summary in the parent's
command list, also shown in its own help when `description` is empty),
`usageText` (replace the generated usage line), `argsUsage`, `version`,
`description`, `aliases`, `flags`, `commands`, `action`, `before`, `after`,
`hidden`, `out`, `err` and `input`.

Flags come from `cli.string`, `cli.bool`, `cli.int`, `cli.float` and
`cli.strings`; options are `aliases`, `value` (default), `usage`, `env`
(a name or list of names), `required`, `hidden` and `placeholder`. `strings`
may be repeated. Its default list is used only when the flag is absent; the
first explicit value replaces the default. Help shows default values and env
names. A `required` flag must appear on the command line or come from env; a
default does not satisfy it, while an empty `--flag=` still counts as supplied
(validate non-empty values in the action). Flag and command names are
case-sensitive, so `-V` and `-v` are different flags. Hidden flags and commands
still parse but are omitted from help. Duplicate flag/command names and
aliases raise at construction.

Short and long forms may be mixed: `--name=value`, `--name value`, `-n value`,
`-n=value`, combined bools such as `-ab` when both are bool flags, and `--` to
stop option parsing. Boolean values accept `true/false`, `1/0`, `yes/no` and
`on/off`; bool flags do not consume the next token, so use `--flag=false`.
Integers are decimal; floats accept decimals and exponents. A non-bool option
takes the next token as its value; when that value starts with
`-`, use the attached form `--name=-x`/`-n=-x` (negative int/float values such
as `--times -1` are still accepted). Global flags belong before the subcommand;
tokens after it are parsed by the subcommand. When a command has subcommands,
its first positional token is treated as a command name, so use `--` before
positional arguments of the root action.

The action receives a context: `ctx.string/bool/int/float/strings(name)`,
`ctx.has(name)` (true only when set on the command line or by env),
`ctx.args()`, `ctx.arg(n)`, `ctx.narg()`, `ctx.command()`, and the configured
streams `ctx.out()`, `ctx.err()` and `ctx.stdin()`. Typed accessors validate the
declared flag: unknown names or a wrong type raise instead of silently returning
a zero value.
Parent flags inherited by a child stay accessible. Use canonical flag names,
not aliases, with these accessors. Env values are converted by flag type;
`strings` values are split on commas. The first present name from `env` wins.

Help and version are automatic: `--help`/`-h`, `help [command...]`, and, on a
command with `version` set, `-v`/`--version`. The `help` command exists at the
root and on commands with subcommands; a leaf command can still use `help` as a
positional value. `help`/`h` are reserved flag names, and `version`/`v` are
reserved on a command that has a version; registration raises if a flag tries
to use them. Subcommand help lists its own options; global options are listed by
the parent/root help.

Hooks run without process-level setup: `before(ctx)` may return nil/true/0 to
continue, false to stop with code 1, or a nonzero integer to stop with that
code. A parent `before` runs before the child action, and a parent `after` runs
after the child action, including when the action raises. Help, version and
parse errors do not run parent hooks. `after(ctx)` runs after its action returns
or raises, once `before` has succeeded; its return value is ignored.

`run(args)` never exits the process; it returns an exit code. Pass a list for
exact control, or call `run()` to read process arguments (a leading
`.fun`/`.foo`/`.fxx` script path is dropped; an empty process argument ends the
scan). Use `cli.quit(code)` after the command has finished when the process
should exit. Mixing `?.` with redirected `out`/`err` can reorder output: `?.`
always writes to the process console, while `ctx.out()`/`ctx.err()` use the
selected writers.

Exit codes: parse errors, unknown flags/commands, bad values and missing
required flags return 2; a false hook or an exception returns 1; an integer
returned by an action becomes the exit code. Actions must return nil, a boolean
or an integer; other return types raise and return 1. `before` accepts nil, a
boolean or an integer.

Help goes to stdout and errors go to stderr by default. The default console
writer uses the process handles directly; pass `out`/`err` for captured,
redirected or non-ASCII output. Any object with `write(s)` works; actions reach
them through `ctx.out()` and `ctx.err()`, and a child's own writers override the
root's. Writers are not closed or flushed by the framework.

The optional `input` is any object with `read(n)`, using the same reader contract
as `io.fun`. It defaults lazily to `io.stdin()`, so a command that reads
`ctx.stdin()` accepts piped input without extra setup. A child's own `input`
overrides the root's; otherwise it inherits. When a child inherits, a parent hook
and the child action share the same input stream, so a hook that reads consumes
input before the action. The framework never reads, buffers or closes the
reader, and help/version do not consume it. Tests use `io.buffer` for both
output and input:

```fun
use 'io.fun';
var out = io.buffer();
var app = cli.command('demo', [out: out, err: out]);
app.flag(cli.string('name', [value: 'world']));
app.flag(cli.int('times', [value: 1]));
app.action(hello);

?. app.run(['--help']) = 0;
?. out.text().subpos('usage: demo') >= 0;
```

Input works the same way:

```fun
var source = io.buffer('hello');
var copied = io.buffer();
fun copy(ctx)
  ctx.out().write(io.readAll(ctx.stdin()));
end fun;
var cat = cli.command('cat', [input: source, out: copied]);
cat.action(copy);
?. cat.run([]) = 0;
?. copied.text() = 'hello';
```

## Filesystem

Filesystem helpers cover directories, walking and temporary entries:

```fun
use 'fs.fun';
fs.mkdirAll('build/out');
fs.walk('src', (p, isDir) { ... });
fs.atomicWrite('build/out/config.json', data);
```

`walk` and `removeAll` do not follow symbolic links (`removeAll` deletes the
link itself, including broken links); `exists/isDir/isFile` follow them.
Whole-file create/read/append stays on the built-ins — `save(data)`,
`save(data, append: true)` and `load()`.

Lexical path helpers live in `lib-path`; `PathMatch` does case-sensitive,
whole-string glob matching without touching the filesystem:

```fun
use 'lib-path.fun';
PathMatch('src/*/test.fun', 'src/a/test.fun');  // true
PathMatch('*.json', 'a.txt');                   // false
```

`*`/`?` do not cross separators; `**` is just repeated `*` (not recursive).
Character classes support `[a-z]` and `[!...]`/`[^...]`; POSIX `\` escapes,
while Windows treats `/` and `\` as separators and does not escape with `\`.
Invalid patterns return false. Matching is lexical (no `PathClean`), and the
matching unit follows the Fun string unit, so non-ASCII `?`/classes are
byte-oriented on UTF-8 builds; prefer `*` for non-ASCII names.

For segmented or binary I/O, `fs.open` returns a byte-oriented file handle:

```fun
var f = fs.open('data.bin', 'r+');
f.seek(16, 0);
var head = f.read(4);
f.write(bytes);
f.close();
```

Modes are `r`, `w`, `a`, `r+`, `w+`, `a+` (an optional `b` is accepted);
mode defaults to `r`, and `a`/`a+` append writes. Methods are `read(n)`,
`write(data)`, `seek(offset, whence)`, `tell()`, `eof()`, `flush()` and
`close()`; `whence` defaults to 0 (start) and may be 1 (current) or 2 (end).
`read` returns a byte string
(characters 0..255) and `write` writes each character's low byte. Open/I/O
failures raise; `read` at EOF returns `''`. Call `close()` explicitly.
Read/write switching follows C stdio: `seek` before writing after reading;
`seek` or `flush` before reading after writing. Offsets are 64-bit on 64-bit
hosts; large literals need arithmetic construction (e.g. `0xFFFFFFFF + 1`).
On Windows `fs.open` requires a 64-bit build; 64-bit narrow-character builds
use the active ANSI code page for paths.

## Byte streams and process stdio

Generic stream helpers accept any reader/writer, do not close the handle, and
treat `''` as EOF:

```fun
use 'io.fun';
var b = io.buffer('hello');
var text = io.readAll(b);        // small data only
var out = io.buffer();
var f = fs.open('copy.bin', 'r');
var n = io.copy(out, f);         // 8192-char chunks
f.close();
io.writeString(out, 'done');
```

`io.buffer` is the in-memory reader/writer (`read/write/text/length/reset`);
`io.readAll` is a convenience for small data, while `io.copy` streams. Pass
`io.buffer` where a format or helper expects a stream; `fs.open` handles work
directly. Format readers/writers never close or flush the underlying IO.

`io.scanner` walks any reader token by token, by default one line at a time
(`\n` or `\r\n`; the final line may omit the newline). `scan()` returns false
at EOF or on error; `text()` is the current token and `err()` reports
`token too long` or a reader error. `maxToken` defaults to 64 KB, and
`delimiter` replaces the newline:

```fun
use 'io.fun';
var sc = io.scanner(io.stdin());
while sc.scan() do ?. sc.text(); end do;
if sc.err() <> nil then raise sc.err(); end if;
```

Use `io.scanner(r, [delimiter: ','])` for a custom separator; the scanner never
closes the reader and may read ahead, so do not mix it with direct `read()`.

Process stdio uses the same contract:

```fun
use 'io.fun';
var input = io.stdin();
var output = io.stdout();
var errors = io.stderr();

var chunk = input.read(4096);     // may be short; '' means EOF
output.write('received ' & chunk.length() & 10.toChar());
errors.write('warning' & 10.toChar());
```

`io.stdin` is a Reader and `io.stdout`/`io.stderr` are Writers. They do not
close, flush or translate line endings, and they do not create pipes; `io.pipe`
creates pipes separately, and CLI stdin remains a later layer. Process stdio
treats strings as byte strings: on UTF-16 Windows builds each character is
written as one byte, so
ASCII and binary data round-trip unchanged; non-ASCII text must be encoded by
the caller first. Windows console code pages and UTF-16 are not translated.
Process stdio uses `getapi`, so an FFI-enabled build is required: `io.buffer`
still works in safe or FFI-less builds, but reading or writing process stdio
raises an error there. A closed pipe can terminate the process through SIGPIPE
on Unix, as usual. Do not mix `io.stdin()` with the built-in `line`/`char`/`all`
input helpers on the same stdin, and do not mix `io.stdout()` with `?.` when
output order matters: they use independent buffering/FFI paths.

## Pipes

Process pipes use the same reader/writer contract:

```fun
use 'io.fun';
var p = io.pipe();
p.writer.write('hello');
p.writer.close();                  // reader sees EOF after buffered data
var text = io.readAll(p.reader);   // 'hello'
p.close();
```

`io.pipe()` creates a blocking OS pipe; `p.reader` and `p.writer` are Reader and
Writer plus an explicit `close()`, and `p.close()` closes both ends. Closing the
writer lets the reader drain buffered data and then return `''`; closing the
reader makes later reads raise; a later write may terminate the process with
SIGPIPE on Unix (not a catchable error).
`p.close()` closes both ends and discards unread data.
Pipes own their handles and must be closed explicitly; `io.readAll`/`io.copy`
never close them. Pipe buffers are finite: writing more than the OS buffer
before reading deadlocks a single-threaded script. v1 is for small payloads
only; there is no supported thread/process hand-off yet, and larger transfers
need a future streaming/process-handoff layer. Reads (including `readAll` and `copy`)
block while the pipe is empty and the writer is open; there is no timeout or
cancel. Close the writer to make an empty read finish with EOF. The pair is not
thread-safe: do not read, write or close it concurrently. `io.pipe` needs an
FFI-enabled build and uses the same byte rules as process stdio.

## Child processes

Run a child process with `process.run`:

```fun
use 'process.fun';

var r = process.run('git', ['status', '--short'], [timeout: 5000]);
if r.ok then
  ?. r.stdout;
else
  ?. r.stderr;
  ?. r.exitCode;
end if;
```

`process.run(name[, args[, opts]])` executes the command directly, without a
shell. Trailing arguments are optional; pass `nil` or an empty list for no
arguments. Options are `stdin` (a string; default `''`), `cwd` (empty
inherits the current directory), and `timeout` in milliseconds (`nil`/`0`
means no timeout), and `output` in bytes (`nil`/`0` means unlimited), and
`tree` (boolean, default `false`; see below).
The returned object has `ok`, `exitCode`, `signal`, `timedOut`, `outputExceeded`,
`tree` (whether tree termination is armed), `stdout`, and `stderr`. A non-zero exit is a normal result; a command that
cannot start raises.
On Unix a signal exit reports a negative `exitCode` (for example `-15`) and the
signal number; Windows reports the process exit code and `signal` is `nil`.
stdout and stderr are captured separately as raw bytes; input/output are not
encoded or line-ending translated.

The call blocks until the child exits or the timeout expires. On timeout the
child is terminated and waited for, and the result has `timedOut = true`
and `ok = false`. The implementation uses a single-threaded stdio pump, so
stdout and stderr cannot deadlock each other; it does not create language
threads. For interactive use see `process.start` below. Set
`tree: true` to terminate descendants too: Unix puts the child in its own
process group and signals that group, and Windows creates the process
suspended, assigns it to a Job Object with `KILL_ON_JOB_CLOSE`, then resumes
it. The default (`false`) signals only the direct child, so terminal Ctrl-C
delivery is unchanged. If the host forbids nested job assignment, `tree` is
`false` and only the direct child is terminated. When `output` is set, stdout and
stderr share one byte budget; exceeding it terminates the direct child and
sets `outputExceeded = true` and `ok = false`. Use `sh -c` / `cmd /c` explicitly
when shell syntax is required. `process.run` needs an FFI-enabled build. On
Windows `process.run` backs stdin with a temporary file (Unix uses a pipe);
`process.start` uses a named pipe. Commands, arguments,
`cwd`, and temporary paths go through the wide `CreateProcessW`/`CreateFileW`
APIs after UTF-8 to UTF-16 conversion, so non-ASCII values are preserved; the
32-bit Unicode/Delphi path remains manual. If a descendant keeps
stdout/stderr open after the direct child exits, v1 may stop reading after a
short grace period, so late descendant output can be lost.

For interactive children, `process.start(name[, args[, opts]])`
returns a streaming handle without waiting for exit. `opts` accepts only
`stdin` (initial data), `cwd`, and `tree`. Handle methods: `pid()`,
`write(s)`, `closeStdin()`, `read(n)`, `readErr(n)`, `poll(ms)`,
`wait(timeout)`, `kill([tree])`, and `close()`. `write` queues bytes and
writes what the pipe accepts; `poll(ms)` flushes stdin, waits up to `ms`, and
returns `[stdout, stderr, exited]` booleans for data that is now buffered.
`read`/`readErr` are non-blocking and return `''` when nothing is buffered or
EOF was reached; use `poll().exited` to tell them apart. `wait(timeout)`
closes stdin, drains until exit or timeout, and returns the same object as
`process.run` (including leftover `stdout`/`stderr`). `close()` kills a child
that is still running, reaps it, and is idempotent. A handle is not
thread-safe. On Windows, stdin is an overlapped named pipe so `write` never
blocks the single-threaded pump; stdout and stderr remain anonymous pipes.

## TOML

TOML documents use the same reader/writer contract:

```fun
use 'toml.fun';
var f = fs.open('config.toml', 'r');
var doc = toml.reader(f).read();   // nil after the first read
f.close();

var out = io.buffer();
toml.writer(out).write(doc);
```

Tables are sets, arrays are lists, and values keep TOML scalars. Date/time,
`inf` and `nan` values are `TomlLiteral` objects (`.kind` / `.text`) so the
writer can reproduce their TOML syntax. The reader returns one document and
then `nil`; the writer writes one document. Neither closes the handle.

## CSV

CSV files stream row by row. The reader and writer wrap a file handle and do
not close it:

```fun
use 'csv.fun';
var f = fs.open('users.csv', 'r');
var r = csv.reader(f);
var row = r.read();          // nil at EOF
while row <> nil do
  ...
  row = r.read();
end do;
f.close();

var g = fs.open('out.csv', 'w');
var w = csv.writer(g);
w.write(['name', 'age']);
g.close();
```

Fields are strings and columns are strict. A blank line is a one-empty-field
record by default, so it fails the column check in a multi-column file; pass
`[skipEmptyLines: true]` to ignore completely empty lines. The writer quotes
fields when needed and uses `\n`; pass `[crlf: true]` for CRLF. The reader
accepts any object with `read(n)`, the writer any object with `write(s)`.

## Archives (lib-zip / lib-tar)

`lib-zip` owns the zip container and `lib-tar` owns tar. Compression stays in
`lib-zlib`: DEFLATE and gzip are not reimplemented here.

```fun
use 'lib-zip.fun';
var z = ZipOpenFile('assets.zip');
?. z.names();
var text = z.read('readme.txt');
z.extract('out', [overwrite: true]);

var w = ZipWriter([level: 6]);   // 0 (default) = STORE
w.add('readme.txt', 'hello');
w.addFile('data.bin', 'data.bin');
w.addDir('logs');
w.save('bundle.zip');

use 'lib-tar.fun';
use 'lib-zlib.fun';
var t = TarOpenFile('dist.tar');
t.extract('out', [links: false]);
var tw = TarWriter();
tw.add('readme.txt', 'hello');
tw.addDir('logs');
tw.addSymlink('latest', 'readme.txt');
tw.save('bundle.tar');

var tgz = TarOpenGz(gzip(tw.close()));
```

`ZipWriter` defaults to STORE, which is also what `fun-pack` uses, so packaged
payloads stay byte-identical. Extraction treats an archive as untrusted input:
absolute paths, drive letters, backslashes, `..` segments and existing targets
are rejected unless `overwrite: true`. `lib-zip` also refuses empty and `.`
segments, while `lib-tar` folds them away instead, because GNU tar routinely
stores a leading `./`. Zip reading covers ZIP64; writing stays below 4 GiB and
65535 entries. Zip encryption, 7z and rar are not supported. Tar reading
accepts ustar, GNU long names and pax `path`/`linkpath`. Symbolic and hard
links are created only on Unix; Windows raises rather than silently writing a
regular file.

## JSON Schema

Data can be validated against a JSON Schema. Schemas are written in FD by
default, and JSON text or an already parsed value works too:

```fun
use 'jsonschema.fun';

var schema = 'user.schema.fd'.load();
var r = JsonSchema.check(data, schema);
if not r.ok then
  ?. r.first.path & ': ' & r.first.message;
end if;
```

Errors carry a JSON Pointer path (`/user/name`, `/tags/0`). Text input can be
parsed first with `JsonSchema.checkJson(text, schema)` or
`JsonSchema.checkFd(text, schema)`; `validJson` / `validFd` are the boolean
shortcuts, and a parse failure is reported as a normal result with keyword
`parse`.

The v0.x subset covers `type` (including lists), `properties` / `required` /
`additionalProperties`, `items` (single schema or tuple) / `additionalItems` /
`minItems` / `maxItems` / `uniqueItems`, numeric bounds, `minLength` /
`maxLength` (counted in Unicode code points), `pattern` /
`patternProperties` / `propertyNames`, `enum`, `const`, `allOf` / `anyOf` /
`oneOf` / `not`, same-document `$ref` with `$defs` / `definitions`, and
`format` for `email`, `date`, `time`, `date-time`, `uri`, `uri-reference`,
`uuid`, `ipv4`, `hostname` and `regex`. External `$ref`, `dependencies`,
`if` / `then` / `else` and `contains` are not supported yet.

## C declarations and structures

`lib-cwinapi` and `lib-cstruct` turn C declarations into Fun objects.

`CWin32API(dll, prototype, defaults)` parses a function prototype and exposes
named arguments:

```fun
use 'lib-cwinapi.fun';

var msgBox = CWin32API('user32.dll',
  'int MessageBoxA(HWND hWnd, LPCSTR lpText, LPCSTR lpCaption, UINT uType);');
msgBox.args.lpText = 'Hello';
msgBox.call([lpCaption: 'Fun', uType: 0]);
```

`CStruct(decl, init)` parses a `struct Name { ... }` declaration, computes
field offsets and padding, and returns a layout-compatible buffer:

```fun
use 'lib-cstruct.fun';

var point = CStruct('struct Point { int x; int y; };', [x: 3, y: 4]);
?. point.@totalSize;    // 8
?. point.@toPtr() != 0; // true
```

Supported fields include integer and char types, arrays, string pointers and
fixed strings, struct pointers, and callback fields. The parser is deliberately
small: it handles direct `struct Name { ... }` declarations, not the C
preprocessor or multi-file headers. Pointer-sized fields follow the 32-bit
Win32 layout used by `lib-cwinapi`; for pointer-heavy 64-bit APIs prefer an
explicit `getapi` signature with `p`.

## JIT and machine code

`NewJit(code, args, names, name)` compiles `#!C`/`#!c` with the bundled Tiny C
Compiler (`name` selects the C symbol) and sends everything else to the host
assembly backend: `AssemblyPro` on x86_64/i386, `AssemblyA64` on aarch64
(macOS/Linux). The `#!asm` path executes only on the matching CPU; other hosts
raise instead of falling back. `ccompile` works on Windows x64, Linux
x64/aarch64 and macOS x64/arm64 when libtcc is next to the executable; a
missing library raises on first use. See `fun/lib/lib-jit.fun`,
`lib-asm-pro.fun` and `lib-asm-a64.fun` for the assembly syntax and ABI.

## Platform-split convention

> The Windows implementation keeps the plain module name, and the Unix backend
> is `<name>-unx.fun` (Linux + macOS); the older `<name>-lnx.fun` name is kept
> as a thin wrapper on top of it. Logic shared by both lives in
> `<name>-base.fun` (not counted above). Backends that only work on Linux
> (e.g. `lib-proc`, which reads `/proc`) stay `<name>-lnx`.
> E.g. `lib-os` / `lib-os-unx` (+ `lib-os-lnx`), and `lib-unicode-base` +
> `lib-unicode` / `lib-unicode-unx`. A neutral name works as well: `use` probes
> the platform variants (macOS `-darwin`→`-unx`, Linux `-lnx`→`-unx`) and picks
> one when it exists.
