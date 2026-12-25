# Changelog

This project records notable changes in the style of [Keep a Changelog](https://keepachangelog.com/en/1.0.0/), and follows [Semantic Versioning](https://semver.org/).

**English** (this file) · [简体中文](CHANGELOG.zh.md)

## [Unreleased]

- `process.start` now works on Windows. stdin is an overlapped named pipe
  (`PIPE_ACCESS_OUTBOUND | FILE_FLAG_OVERLAPPED`): the child inherits the
  read end and the handle keeps the write end, so `write`/`closeStdin`
  queue bytes and complete pending writes through `GetOverlappedResult`
  without blocking the single-threaded pump. stdout/stderr remain anonymous
  pipes, and `poll`/`read`/`readErr`/`wait`/`kill` match the Unix handle
  semantics. `process.run` still backs stdin with a temporary file.

- `lib-zip` adds a public zip container layer: central-directory reading, STORE
  and DEFLATE entries, CRC32 verification, safe extraction, ZIP64 reading, and
  a writer for both stored and deflated entries. Extraction rejects absolute
  paths, drive letters, backslashes, `.`/`..` segments and existing targets
  unless `overwrite: true`. `fun-pack` now builds its payload through this
  writer with the same default options, so packaged output is byte-identical.

- `lib-tar` adds ustar reading and writing, GNU long-name/long-link records,
  pax `path`/`linkpath`, checksum validation, safe extraction and Unix
  symlink/hardlink creation. `.tar.gz` is `gzip(tarBytes)` plus `TarOpen`.

- `lib-zlib` gains `gzip(s)` and `gunzip(s)`: `gzip` writes an RFC 1952 wrapper
  (windowBits 31), while `gunzip` auto-detects gzip or zlib (windowBits 47).

## [9.5.10] - 2026-12-20

- `lib-icmp` now works on Linux and macOS through `lib-icmp-unx.fun`:
  `ping(ip, timeout)` prefers an unprivileged ICMP datagram socket and falls
  back to a raw socket when that is unavailable. Replies are matched by
  identifier and sequence and the IPv4 header is stripped, so `Status`, `IP`,
  `Time`, `Size` and `Data` have the same shape as on Windows. A timeout
  reports status 11010 (`IP_REQ_TIMED_OUT`); without socket permission the
  result is empty.

- `UUID7()` now generates monotonic values per RFC 9562 Section 6.2
  (Method 1): the 12-bit `rand_a` field is a counter seeded from the CSPRNG
  on each new millisecond and incremented within it, so UUIDs created in the
  same millisecond sort in creation order. A counter rollover advances the
  timestamp one millisecond and reseeds; a wall clock that moves backwards
  reuses the previous timestamp and increments the counter. The state is per
  interpreter, so workers and processes keep independent counters.
  `UUID7(unixMs)` still stamps the given timestamp exactly with a random
  `rand_a`, so pinned or imported values are not rewritten.

- `cron` now schedules in time zones. `CronScheduler([timezone: ...])` sets the
  default for new jobs and `addJob(..., [timezone: ...])` overrides it per job.
  Precedence is the job option, the scheduler default, then the process-local
  zone. Cron fields match wall time in the job's zone and resolve through
  lib-datetime: a spring-forward gap shifts forward, a fall-back overlap uses
  the earlier instant, and the repeated hour runs once. Scheduling always picks
  the next instant strictly after now, including when the scheduler starts
  inside a repeated hour. Deadlines are absolute instants checked against the
  monotonic clock, so DST no longer shifts a job by an hour. Named zones need
  host tzdata on POSIX; Windows supports `UTC`, `local` and fixed offsets.
  `jobs()` reports the resolved `timezone`, and `every` remains a monotonic elapsed
  interval.

- `datetime.parse` now accepts RFC 9557 (IXDTF) suffixes such as
  `2026-07-01T12:00:00+08:00[Asia/Shanghai]`, plus `timezone` and `offset`
  options. Wall times are resolved with the RFC 5545 / Temporal `compatible`
  rule: an overlap picks the earlier instant and a gap shifts forward, with
  `disambiguation: earlier | later | reject` available. `datetime.fromParts`
  constructs values from fields, `add` resolves calendar units at the
  destination while keeping hours/minutes/seconds exact, and
  `zoneOffsetSeconds` exposes TZif's second-precision offsets. TZif versions
  1 through 4 (RFC 9636) are accepted; leap-second records are ignored.

- `lib-datetime` gains a `datetime` object with UTC and offset-aware values.
  `lib-time` is unchanged and keeps only its original built-ins and helpers.
  `datetime.parse` accepts ISO 8601 / RFC 3339 dates, fractional seconds and
  `Z` / `+08:00` / `-0530` offsets; `datetime.format` supports the usual
  Delphi tokens plus `zzz` (milliseconds) and `ooo` (offset); `iso`, `add`,
  `diff`, `unix`, `fromUnix` and `zoneOffset` cover the common arithmetic and
  conversion paths. Fixed offsets, `local`, and named IANA zones are
  supported. Named zones read the host's TZif database, so Fun never ships
  or updates tzdata itself; Windows and safe builds keep the fixed-offset and
  `local` paths. On POSIX, `local` now calls the host's `localtime` for the
  requested instant, so DST outside the current period is handled correctly.

- `fun pack` now records a real CRC32 for every payload entry instead of the
  zero placeholder. The bundled runtime verifies each entry while unpacking
  and refuses a damaged archive, and standard zip tools can validate the
  payload without warnings. Bundles made by older versions still load because
  a zero CRC is treated as "not recorded".

- `http-server` gains WebSocket routes. `app.ws(path, handler)` registers a
  route with the same `:name` and `*` matching as ordinary routes; the handler
  runs after the core's RFC 6455 handshake and receives a connection with
  `send`, `sendBinary`, `ping`, `pong`, `close`, `header`, `query`, `param`
  and `onOpen`/`onText`/`onBinary`/`onPing`/`onPong`/`onClose`. Ping is
  answered automatically, close echoes its status code, fragments are
  reassembled before delivery, and `maxPayload` (default 1 MiB) closes with
  1009 when exceeded. Unknown paths get 404 before the upgrade. `HttpBase`
  adds optional `onWsUpgrade`/`onWsOpen`/`onWsClose` hooks; when unset, the
  existing `Server.HTTP` behavior is unchanged.

- `http-server` now follows the HTTP/1.1 framing rules for bodies and
  metadata. `HEAD` reuses the matching `GET` route and sends the same
  `Content-Length` without a body. `204`, `304` and `1xx` never carry a body
  or `Content-Length`; `205` sends `Content-Length: 0`. Caller-supplied
  `Content-Length`/`Transfer-Encoding` are dropped, so a response cannot end
  up with duplicate framing. Header names are case-insensitive and validated
  against RFC token characters, values reject control characters, and a
  handler failure returns a generic 500 instead of leaking exception text.
  Conflicting request `Content-Length` values and unsupported
  `Transfer-Encoding` requests are rejected with 400 and close the
  connection. The status table now includes the common 2xx/3xx/4xx/5xx codes,
  and `res.json` emits `application/json` without a charset parameter.

- `http-server` gains a representation format layer and content negotiation.
  `res.reply(name, value, opts)` and the wrappers `res.json`, `res.xml`,
  `res.fd`, `res.form` and `res.binary` share one media-type/encoder table.
  `req.accepts(names)` and `res.negotiate(req, offers)` resolve `Accept`
  ranges with q-values and wildcards, returning 406 with `Vary: Accept` on a
  miss. `res.file` serves a file with an ETag, conditional `GET`, single-range
  `Range` (206/416), `Content-Disposition` and cache options. `res.sse()`
  writes `text/event-stream` and returns a writer for events, JSON payloads,
  comments and close. The static-file MIME table is shared and covers common
  web, font, image and media extensions.

- `lib-asm-a64` gains a third instruction batch: 32x32-to-64 multiply long
  (`smaddl`, `umaddl`, `smsubl`, `umsubl`, `smull`, `umull`, `smnegl`,
  `umnegl`), exclusive pair accesses (`ldxp`, `ldaxp`, `stxp`, `stlxp` with
  the W status register), `dmb`/`dsb`/`isb` with symbolic or numeric options,
  `bfc`, sign-extending pair loads (`ldpsw`), and `brk`/`hlt`/`svc`. The
  table is regenerated and the Apple `as`/`otool` differential now covers 350
  cases with zero mismatches on Apple Silicon; the encoder snapshot and
  ontology statistics are updated. `uxtw x,w` stays deferred because Apple
  and GNU assemblers choose different but equivalent encodings.

## [9.5.9] - 2026-12-06

- `process.start` adds streaming stdio handles on Unix. The returned handle
  exposes `pid`, `write`, `closeStdin`, non-blocking `read`/`readErr`,
  `poll(ms)`, `wait(timeout)`, `kill` and `close`, so a Fun process can drive
  an interactive child instead of buffering all input and output through
  `process.run`. `wait` returns the same object shape as `process.run`;
  `close` reaps a still-running child. Handles are Unix-only for now because
  Windows stdin still uses a temporary file. ROADMAP S-09 keeps the Windows
  half open.

- Windows `process.run` now uses the wide-character process and file APIs.
  `CreateProcessW`, `CreateFileW`, `GetTempPathW`, `GetTempFileNameW` and
  `DeleteFileW` receive UTF-16LE built from the Fun string, and `cwd` plus
  temporary paths are converted the same way, so non-ASCII command lines and
  paths no longer depend on the active ANSI code page. Arguments keep the
  existing quoting rules. The stdin temporary file is unchanged. Windows CI
  remains the acceptance run for this change.

- `lib-jsbox` can run the worker inside bubblewrap on Linux. The new
  `isolation` option defaults to `auto`: the worker gets private network, PID,
  IPC, UTS and cgroup namespaces plus a read-only root (`--unshare-all
  --ro-bind / /`), and falls back to a plain process once per Fun process when
  bubblewrap or user namespaces are unavailable. Results report
  `sandbox.isolation` (`bwrap` or `none`) and `sandbox.isolation_error`.
  `isolation: 'bwrap'` fails closed, `none` disables the layer, and
  `FUN_JSBOX_BWRAP` / `FUN_JSBOX_ISOLATION` override discovery. This closes
  ROADMAP S-10 for bubblewrap; nsjail remains future work.

- CI now runs the aarch64 encoder differential on every PR. The
  `linux-x64-modern` job installs GNU `binutils-aarch64-linux-gnu` and
  assembles with `aarch64-linux-gnu-as`/`objdump`; the `macos-arm64` job uses
  Apple `as -arch arm64` and `otool -t`. Both force `A64_BACKEND`, so a
  missing toolchain fails instead of skipping, and any byte mismatch or
  unexpected assembler rejection fails the regression gate. The steps reuse
  each matrix entry's existing `funcmd`, so no job, checkout, or build is
  added.

- `process.run` accepts `tree: true` to terminate the whole process tree on
  timeout or output overflow. Unix puts the child in its own process group and
  signals that group. Windows creates the child suspended, assigns it to a
  `KILL_ON_JOB_CLOSE` Job Object, then resumes it, so descendants cannot escape
  assignment. The default (`false`) still signals only the direct child, which
  keeps terminal Ctrl-C delivery unchanged. The ontology `fun_run` tool opts in.

- `fun-jsbox` exposes a bounded `log(...)` diagnostic channel. Logged text is
  returned in the response `logs` field (never on the worker's stdout), capped
  by `limits.logs_bytes` (default 8 KiB, 0 disables) with `logs_truncated`.
  `lib-jsbox` accepts the `logs` option and returns both fields, so an agent
  can inspect intermediate values without packing them into the result.

- `lib-jsbox` no longer loses precision on large integers: a Fun `Int64`
  outside `+/-(2^53-1)` is passed to JavaScript as a decimal string, and a
  JavaScript `BigInt` result is returned as a decimal string. The value stays
  exact and only the type changes. This closes ROADMAP D-04 for the jsbox
  boundary; core JSON/FD still follows the host number type.

- `lib-mcp` validates tool arguments against `inputSchema` before calling the
  handler: a violation returns an `isError` result with the first
  path/keyword/message and a `structuredContent.errors` list, so an agent can
  retry. `McpServer.validateArgs = false` disables it, and a text schema is
  parsed once at `addTool`. `addTool` also takes an optional annotations map
  (`readOnlyHint` and friends) that `tools/list` passes through, and an
  optional `outputSchema` that turns the handler's return value into a
  validated `structuredContent` result.

- `package.fun` dependencies accept a minimum version: `version: '>=v1.2.3'`.
  `fun package tidy` resolves it to the highest matching git tag and records
  that tag plus the pinned commit in the `resolved` block, so `fun run` and
  `fun pack` stay reproducible and offline. Bare versions are still exact
  tags, branches, or commits. When two dependents declare different minimums,
  the stronger bound wins; an exact version must satisfy any minimum beside
  it. `fun package add` accepts the same syntax in `--version`. Cache keys
  also drop a trailing slash now, so those sources reuse the existing clone.

- `lib-jit` now selects the assembly backend from the host CPU: `#!asm` uses
  `AssemblyA64` on macOS/Linux aarch64 and `AssemblyPro` on x86_64/i386, while
  `#!C` still goes through TCC. The `lib-tcc` header now matches the existing
  macOS x64/arm64 support; `lib-jit-test` runs on macOS x64/arm64 and Linux
  arm64. AArch64 `<name>` callbacks encode the address in the right byte order,
  Linux uses the `__clear_cache(begin, end)` convention, and assembly results
  forward `.call` arguments.

- The aarch64 encoder has a native differential check:
  `fun/test/tools/asm-a64-diff.sh` now prefers Apple `as`/`otool` on macOS,
  keeps the GNU cross-toolchain path on Linux (the default names are fixed to
  `aarch64-linux-gnu-*`), and compares the whole instruction sequence after
  normalizing the encoder's memory-order bytes against the assembler's word
  order. Only the three documented multi-instruction `mov` pseudos may be
  assembler-rejected; unexpected rejections, empty output, and all-rejected
  runs fail. The current case file matches both Apple as and GNU binutils
  2.42.

- The aarch64 backend covers a first integer batch beyond the initial JIT
  subset: `mul`/`madd`/`msub`/`mneg`/`smulh`/`umulh`/`sdiv`/`udiv`, register
  and immediate `lsl`/`lsr`/`asr`/`ror`, `cbz`/`cbnz`, `bic`/`orn`/`eon`, and
  `sxtb`/`sxth`/`sxtw`/`uxtb`/`uxth`. Immediate shifts use the UBFM/SBFM/EXTR
  aliases, and `cbz`/`cbnz` reuse the label fixup pass. The new forms are
  byte-checked against both Apple as and GNU binutils 2.42.

- The aarch64 backend gains a second integer batch: bitfield aliases
  `ubfx`/`sbfx`/`bfi`/`bfxil`/`ubfiz`/`sbfiz`, test-bit branches
  `tbz`/`tbnz`, unaligned loads and stores (`ldur`/`stur` families),
  exclusive and ordered accesses (`ldxr`/`ldaxr`/`stxr`/`stlxr`/`ldar`/
  `stlr`), one-source operations (`clz`/`rbit`/`rev`/`rev16`/`rev32`),
  conditional select aliases and explicit forms, and `ccmp`/`ccmn`.
  Bitfield immediates are computed from the register width, and `tbz`/`tbnz`
  reuse the label fixup pass. All new forms are byte-checked against Apple as
  and GNU binutils 2.42.

## [9.5.8] - 2026-11-29

- `smtp` adds a mail-sending client: `smtp.open(host, port, opts)` builds a
  session (EHLO, STARTTLS via the `tls` module, AUTH PLAIN/LOGIN chosen from
  the server's advertisement), `session.send(from, tos, msg)` delivers the
  envelope and DATA, and `smtp.message(opts)` builds RFC 5322/MIME messages as
  a pure function — CRLF lines, RFC 2047 encoded words, base64 bodies and
  attachments. Port 465 implies implicit TLS; failures raise with the stage
  named. The protocol and MIME builder are written in Fun, the transport
  encryption comes from the host TLS library; Windows has no backend yet.

- `tls` adds TLS client streams over the host library: `tls.connect(host, port,
  opts)` and `tls.wrap(fd, opts)` for STARTTLS upgrades, with chain and
  hostname verification on by default, SNI for DNS names, and the
  `io.Reader`/`io.Writer` contract. fun still bundles no crypto: Linux/macOS use
  the system libssl, and Windows has no backend yet.

- `uuid` gains `UUID7([unixMs])`, an RFC 9562 version-7 UUID whose leading 48
  bits hold the big-endian Unix timestamp in milliseconds, so the values are
  roughly ordered by generation time. The remaining 74 bits come from the same
  OS CSPRNG as `UUID()`; `unixMs` is optional and defaults to the host wall
  clock, and must be an integer in `0 .. 2^48 - 1`. UUIDs generated within the
  same millisecond keep random, unordered entropy instead of a per-millisecond
  counter.

- `lib-path` gains `PathMatch()` for glob matching (`*`, `?`, character
  classes and POSIX escapes) without touching the filesystem or depending on
  the regex engine.

- `lib-url` gains `UrlParse()` and `UrlBuild()` for absolute and relative URLs,
  including userinfo, ports, IPv6 hosts, raw query/fragment preservation and
  empty-authority URLs such as `file:///`.

- `CronScheduler.jobs()` now includes a per-job `stats` sub-map with
  `lastRunAt`, `lastSuccessAt`, `errors` and `lastErrorMessage`. Statistics
  update even without `onError`; success clears `lastErrorMessage` and updates
  `lastSuccessAt`, and `onError` receives the updated snapshot.

- The linux-x64 release artifact is now built in a manylinux2014 container
  (CentOS 7, glibc 2.17) instead of on the Ubuntu 24.04 runner. The old build
  inherited a GLIBC_2.34 floor, which excluded Kylin V10 / UOS 20 and other
  domestic distributions on glibc 2.28-2.31; the container build lowers the
  floor to 2.17. The Ubuntu build is still produced as `linux-x64-modern`.

- PCRE and libffi are linked statically when their fetched sources are present
  and libtcc is rebuilt in the same container, so the linux-x64 artifact no
  longer requires `libpcre.so.1`, `libffi.so.8`, or a newer libtcc build at run
  time. `src/prj/fun/check-linux-floor.sh` reports the highest `GLIBC_*`
  symbol version and fails CI if it exceeds 2.17 or an unexpected shared
  library appears. The measured floor and `DT_NEEDED` list are also written
  into `capabilities.json` and the release notes.

- The manylinux build now installs FPC's `utils-fpcmkcfg` package and links the
  `ppc*` compiler into `bin/`, so a clean CentOS 7 container can generate
  `fpc.cfg` and run the compiler. Downloads probe for `--retry-all-errors`
  instead of assuming a modern curl, and `FPC_ARCH` selects the container's
  native compiler archive.

- linux-arm64 is now built in a glibc 2.28 (manylinux_2_28) container too, so
  Kylin V10 / UOS 20 ARM hosts can run the release artifact; the Ubuntu 24.04
  arm64 build remains available as `linux-arm64-modern`.

- `getapi` now works on musl: when a requested C-library name has no shared
  object on the host (musl ships no `libc.so.6`, only
  `libc.musl-<cpu>.so.1`), a known libc/libm/libdl/libpthread/librt alias is
  resolved from the process image instead. Bare library names also probe the
  versioned sonames runtime packages actually ship (`libz` finds `libz.so.1`),
  and a name that already ends in `.so`/`.so.N` is normalized before probing
  instead of producing `libz.so.so`. Unknown libraries still raise instead of
  silently borrowing a symbol, and only exact `.so`/`.so.N` suffixes count as
  libc aliases (`libc.something` no longer matches `libc.so`).
  This makes `io`, `process`, `lib-asm*`, `lib-proc` and the FFI suite work on
  the LoongArch64/riscv64 musl artifacts without compatibility symlinks.

- Unix `getapi`/`@toCallback` `'w'` is now a real wide-string type: Fun's UTF-8
  text is converted to a NUL-terminated UCS-4 buffer and back (`wchar_t` is
  4 bytes on Linux and macOS), instead of passing a `char*` that a wide C API
  would misinterpret. The `'r'` raw-string type now behaves like `'s'` on Unix
  as it already did on Windows.

- `lib-worker` gains a resident worker pool: `WorkerPool(file, size)`,
  per-job `submit(entry, payload)`, task handles with
  `join`/`result`/`error`/`alive`/`cancel`, and `poolMap`/`poolRun` helpers.
  Each slot parses the module once, keeps module globals between successful
  jobs, and rebuilds its environment after a failed or cancelled job. The pool
  size is the concurrency limit.

- Cooperative cancellation for workers and pool tasks: `Worker.cancel()` and
  `task.cancel()` stop at the next loop iteration, Fun call, or
  `Channel.recv`. The job finishes with `worker cancelled`; `ECancelled`
  bypasses script `try/except` (finally blocks still run). Cancellation is
  cooperative, so a blocking native call is not interrupted.

- `lib-worker-test` grows from 49 to 72 assertions, covering both cancel
  paths, catch-proof cancellation, resident globals, slot reuse after a cancel,
  and submission to a closed pool.

- `fun-mt` now builds for linux-loongarch64 and linux-riscv64:
  `FUN_THREADS=1 FULL=1` adds `-dFunThreads -dUseCThreads` and writes a
  `*-musl-mt` binary. Both run `lib-worker-test` 72/72 under qemu-user, and the
  prerelease CI stages build, test and package `fun/funcmd-mt`.

- The Linux build script now finds FPC's bundled libffi unit under
  `/usr/lib64` (Fedora/RHEL) as well as `/usr/lib`, so `getapi()` is enabled
  automatically instead of silently falling back to a no-FFI build.

## [9.5.7] - 2026-11-22

- The opt-in worker build (`funcmd-mt`, `FUN_THREADS=1`) now covers Linux
  x64/arm64, macOS x64/arm64 and Windows x64 instead of Linux x64 only.
  `make-macos.sh` and `make-darwin.sh` add the Unix `-dUseCThreads` path;
  `make-win64.bat` uses the native thread driver and system heap
  (`-dFunThreads` only). CI builds and runs `lib-worker-test` on every MT
  platform, and release archives package `fun-mt` (or `fun-mt.exe`) wherever
  the binary is present. `package.py` also fixes the Windows stage name so the
  worker binary is not silently dropped from win-x64 archives.

- Windows CI no longer reports a missing optional `zlib.dll` as a regression:
  `lib-zlib` stays silent when the DLL cannot be loaded, the portable runner
  probes zlib and skips the two asm-list tests that need it, and the win64
  runtime-DLL cache is keyed on the pinned third-party build scripts rather
  than every `src/` change, so a successful build is reused across source
  commits instead of re-downloading after each one.

- `funcmd-mt` now serializes the shared PCRE compiled-pattern cache, its
  reference counts and the JIT upgrade, so workers evaluating regexes
  concurrently no longer race. Direct `Worker(...)` construction now reports
  the `funcmd-mt` requirement instead of failing with `.start not found`, and
  the `lib-os-lnx` test accepts the `funcmd-mt` binary name.

- `lib-worker` now has named FIFO **channels** (`Channel(name)` with `send`,
  `recv(timeout)`, `tryRecv`, `close`, `closed`, `count`) and main-thread
  completion callbacks (`Worker.onDone`, `workerTick`, `workerPending`,
  `workerWaitAll`). Channels copy strings/FD in and out, so a producer and a
  consumer on different threads never share a Fun object. `Shared` also gained
  `del(key)`, `clear()` and `keyAt(i)` for key management, and `workerMapLimit`
  runs a map with a fixed number of concurrent workers. `workerAttach` wires
  completions into an event loop with an `onTick` hook; `Scheduler` in
  `lib-winsock-base` now has that hook. The linux-x64 release archive also
  ships the worker binary as `fun/fun-mt`. `funcmd-mt` only.

- Windows arm64 is **not a release target yet**. FPC 3.2.2 has no
  win64/aarch64 target; FPC 3.3.1 (trunk), which does, currently produces
  binaries that crash with `0xC0000005` on real ARM64 Windows, including its
  own compiler. A bare `writeln('hello')` at `-O-`, `-O1` and `-O2` reproduces
  it (upstream #42048/#42091), so the fault is in FPC, not in Fun. Added
  `src/prj/fun/make-win-arm64.sh` and `src/prj/fun/win-arm64/clang`, plus a
  manual `winarm64.yml` bring-up harness that cross-builds on Linux, tests on
  `windows-11-arm`, and publishes nothing. Nightly releases do not include a
  win-arm64 asset.

- Linux riscv64 is now a prerelease-only target. `riscv64.yml` cross-builds
  the full musl interpreter on pushes to main, `run-riscv64-qemu.sh` runs the
  Linux regression suite under qemu-user, and nightly prereleases attach the
  result as `fun-stage-linux-riscv64`. The build has regex, FFI, the `-lnx`
  backends and `lib-asm-riscv64`; TinyCC is not available for the target.

- New `lib-asm-riscv64.fun`: the hand-written `#!asm` backend for RISC-V 64.
  It encodes the RV64I base set plus M (mul/div), Zicsr and Zifencei from a
  table generated off the GNU binutils opcode list, resolves local labels
  through the B/J-type split layouts, and expands `li`/`mv`/`nop`/`ret`/
  `j`/`jr` and the zero-comparison branch aliases. Only C, F/D, vector and
  atomic extensions are missing. JIT calls work on riscv64 hosts and under
  qemu-user (`__clear_cache` supplies the `fence.i`).

- The qemu regression runners keep the target's `libffitest` instead of
  letting `run-linux-regression.sh` replace it with a host build; the FFI
  tests now exercise the cross build rather than failing to load it.

- `@toCallback` closures work on riscv64. libffi's riscv64 `ffi_cif` has two
  extra tail fields that FPC's bundled binding omits, so `ffi_prep_cif` wrote
  past the record and corrupted the closure's argument-type array; the FFI
  paths now pass libffi a full-size `ffi_cif` buffer.

- `CronScheduler` jobs now carry per-instance ids returned by `addJob` and
  `every`; `removeJob(id)` removes a job and `jobs()` returns a snapshot. Ids
  start at 1 and are never reused. Jobs added from a callback start on the
  next tick; jobs removed from a callback no longer run in the current tick.
  Batch removal is `for j in s.jobs() do s.removeJob(j['id']); end do`.

- `CronScheduler` accepts `[onError: (job, err) { ... }]` to report callback
  exceptions with a job snapshot and `runtime.lastError()`. Without it,
  exceptions remain contained and silent.

- Cron scheduling now follows the next occurrence instead of scanning every
  50 ms: `nextRun(id)` returns the next run time, and `run()` sleeps until the
  nearest job (capped at 1 s). Missed runs fire once and reschedule from the
  wake-up time.

- Cron jobs are now kept in a min-heap keyed by next run time plus an id map;
  an idle wake only inspects the earliest job instead of scanning all jobs.

- Cron scheduling now reads wall time, monotonic time and sleep through an
  internal per-instance clock port. The default behavior is unchanged; tests
  now cover wall-clock rebase, backward jumps, long callbacks and missed runs
  deterministically.

- `CronScheduler` gains `tick()` and `nextWaitMs(maxMs)` for cooperative
  driving in a single-threaded service. `tick()` runs one scheduling pass
  without sleeping and returns the fired count; `nextWaitMs()` returns the next
  poll timeout. This lets cron share an `HttpServer.runOnce()` or custom poll
  loop without giving cron its own blocking loop; callbacks still run
  synchronously and can block the shared thread. `run()` keeps its existing
  blocking behavior.

## [9.5.6] - 2026-11-15

- Runtime errors now carry a call-site traceback in the default build (the old
  `-dFunTraceback` opt-in is no longer needed). Each frame records the caller
  source line and the callee, with a fixed 32-frame ring. New
  `fun/lib/runtime.fun` exposes `source()`, `stack()`, `lastError()` and
  `root()`; logging fills `LogRecord.source` (text output shows a short path by
  default, `sourcePath` selects short/full/base), and `fun test` reports the
  user test line on assertion failures. `lib-path.fun` gains `PathRel()`.

- New `fun/lib/cron.fun`: Vixie/POSIX 5-field cron expressions, optional
  seconds-first 6-field expressions (`withSeconds: true`), fixed intervals,
  and a blocking single-threaded run/stop loop. Schedulers are explicit
  `CronScheduler` instances with independent jobs and run/stop state; there is
  no process-global scheduler. It rejects Quartz/AWS extensions (`?`, `L`,
  `W`, `#`, year) instead of guessing.

- LoongArch64 Linux builds are now published as a **nightly prerelease**
  asset. A separate `loongarch` workflow cross-builds the interpreter with an
  FPC main snapshot and an Alpine musl sysroot, runs the qemu regression, and
  stages the result; stable releases deliberately omit the target until FPC
  ships a stable loongarch64 backend. The build has regex, FFI and the native
  asm backend, but no TinyCC.
- The machine-code (asm) capability is now measured instead of assumed:
  `release/probe.sh` JITs a one-line leaf function on the target's own backend
  for every POSIX artifact. For LoongArch64 the Alpine sysroot now ships
  `libgcc_s` (`__clear_cache`), so the qemu regression exercises the live
  `lib-asm-loongarch64` call and `capabilities.json` reports `asm: true`;
  TinyCC remains unavailable. README/package notes and the capability matrix
  were corrected accordingly.
- `fun package tidy` now self-heals a dependency cache entry that exists but
  is not a usable git repository. If the cached checkout cannot report `HEAD`
  (seen on Windows when a clone move is disturbed), the entry is dropped and
  re-cloned instead of failing with `git cat-file -p HEAD failed`.

## [9.5.5] - 2026-11-08

- New `fun/lib/lib-hmac.fun` (`HmacSha1`, `HmacSha1Hex`) and
  `fun/lib/lib-url.fun` (`PercentEncode`, `UrlEncode`). HMAC-SHA1 is built on
  the interpreter's `str.sha1()` and the raw-digest conversion in `lib-utils`,
  so it needs no native crypto library; `PercentEncode` follows RFC 3986's
  unreserved set while `UrlEncode` reproduces PHP's `urlencode` (`+` for space,
  `~` escaped). Covered by `fun/test/lib-hmac-test.fun` (RFC 2202 vectors) and
  `fun/test/lib-url-test.fun`.

- Cyclic Fun collections no longer overflow the native stack when deep-copied
  by `new [...]` or `a.@clone()`. `CSet.clone` now owns the single cycle check
  for both sets and objects, using a per-`CEnv` ancestor stack populated by
  `CSet2.calc`/`@clone`; a cycle is kept inside the copy and shared acyclic
  references are still copied separately. `@toJson` continues to emit
  `"(Object)"` at a repeated node. `fun/test/clone-cycle-test.fun` covers
  self/nested/list/object cycles, `@clone`, and shared references. The
  clone/new benchmark (`fun/demos/benchmarks/clone-bench.md`) measures about
  3% overhead versus the previous acyclic path; the first hash-based attempt
  was about 2x slower and was replaced by the ancestor stack.

- New `fun-jsbox` sandbox worker and `fun/lib/lib-jsbox.fun` bridge for
  machine-written JavaScript. The worker is a separate one-shot process built
  on QuickJS-ng v0.18.0 with no `quickjs-libc`, so scripts get JSON `input` and
  a JSON return value but no file, network, process, module, or console APIs.
  `process.run` supplies the hard timeout; the worker enforces memory, stack,
  and output limits, and QuickJS is seeded with a fixed `Math.random` and
  `Date.now`. Errors carry
  stable `kind` / `line` / `column` fields. `src/prj/fun/build-jsbox.sh`
  fetches and SHA256-verifies the pinned engine; `fun/test/run-jsbox-test.sh`
  covers syntax/runtime errors, timeout, OOM, output limit, isolation, modern
  syntax, Unicode, and option handling. On Linux x86-64/arm64 the worker
  installs a seccomp-bpf allowlist before evaluation; denied syscalls kill it
  with `SIGSYS`, and the response reports `sandbox.seccomp`.
  `--selftest-seccomp` proves the denial, and installation failure fails
  closed. bubblewrap/nsjail isolation is still pending.

- `fun-jsbox` is now buildable on Windows with MSVC
  (`src/prj/fun/build-jsbox.ps1`, `.exe` output) and macOS
  (`build-jsbox.sh` links `-lsandbox`). The worker assigns itself to a Windows
  Job Object with a memory cap and one-process limit, and applies a macOS
  sandbox profile denying network and new processes (falling back to
  `RLIMIT_*` with `sandbox.kind = "limits"` when `sandbox_init` is
  unavailable). The response reports `sandbox.kind`; `--no-sandbox` /
  `FUN_JSBOX_SANDBOX=0` disable the layer for debugging. CI runs the jsbox
  suite on the POSIX matrix and on Windows x64.

- `process.run` gains an `output` option: stdout and stderr share a byte
  budget, and exceeding it terminates the direct child and returns
  `outputExceeded = true` with `ok = false`. The jsbox bridge uses it to bound
  worker stdout before exit, closing the gap where a compromised worker could
  write an unlimited stream. Small results are unchanged.

- `jsonschema` gains the v0.x keyword set. `checkJson` / `checkFd` (and the
  `validJson` / `validFd` shortcuts) parse text before validating; scalar JSON
  roots keep their type, malformed JSON returns a normal result with keyword
  `parse`, and schema text is parsed strictly. New keywords: same-document
  `$ref` with `$defs` / `definitions` (including escaped and recursive
  pointers), `allOf` / `anyOf` / `oneOf` / `not`, `uniqueItems`, tuple `items`
  with `additionalItems`, `patternProperties`, `propertyNames`, and `format`
  (`email`, `date`, `time`, `date-time`, `uri`, `uri-reference`, `uuid`,
  `ipv4`, `hostname`, `regex`). Unknown formats remain annotations. External
  `$ref`, `dependencies`, `if` / `then` / `else` and `contains` are still out of
  scope.

- Unix `lib-ado-unx` gains a unixODBC backend. Connection strings with an
  `odbc:`/`ODBC;` prefix, `DRIVER=`, `DSN=`, or `FILEDSN=` now go through `lib-ado-odbc-unx.fun`
  instead of embedded SQLite, so the existing ORM stack can reach MySQL,
  PostgreSQL, SQL Server and other drivers. Parameters are bound by ORM
  DataType, results are read typed (Int64 above 2^53 survives), and
  transactions plus the ODBC schema catalog functions are supported. Hosts
  without unixODBC keep the unchanged embedded-SQLite path; the new
  `run-ado-odbc.sh` regression skips when no driver is present.

- macOS x64 and arm64 gain runtime C compilation. `make-macos.sh` now builds
  `libtcc.dylib` from the vendored TCC through `build-tcc-darwin.sh`, installs
  it next to `funcmd`, and `lib-tcc.fun` resolves it there. Both macOS
  archives report `tcc: true` and run the `lib-tcc-test` regression. Apple
  Silicon applies `patches/tcc-darwin-arm64.patch` for the Darwin ucontext
  fields and MAP_JIT write-protect handling.

- Release archives now carry a platform installer. On macOS/Linux `install.sh`
  gains `--bin-dir` and an opt-in, idempotent `--add-path` that appends a
  marker block to the shell profile; `--local` installs the extracted tree
  offline; it is now included in Linux archives too.
  Windows `.7z` archives ship `install.cmd`/`install.ps1` and
  `uninstall.cmd`/`uninstall.ps1`: a per-user (or `-AllUsers`) install to
  `%LOCALAPPDATA%\Programs\Fun`, user PATH registration, `.fun`/`.foo`/`.fxx`
  file associations, a Win+R `App Paths` entry, and an Apps & Features
  uninstall entry. `-Portable`, `-NoPath`, `-NoAssoc` and `-Dir` cover the
  other layouts.

- win64 now ships the capability-restricted interpreter: the Windows CI builds
  `funcmd-safe.exe` with the same feature set as `funcmd.exe`, runs the focused
  safe capability test, and stages both binaries. `capabilities.json` reports
  `safe: true` when the probe passes.

- win64 gains runtime C and zlib. `build-win64-deps.sh` compiles the pinned TCC
  and zlib sources into x86-64 `libtcc.dll` and `zlib.dll` (the old bundled
  copies were 32-bit), and the Windows job probes both before publishing. The
  release notes and README now show regex, FFI, runtime C, asm and safe as one
  matrix.

- Release notes put direct download links first, shorten the change list, and
  drop the licensing paragraph; each archive still carries its LICENSE files.

- Release archives no longer ship the assembler table intermediates
  `asm-list.fd`/`asm-list.fd2` and their AArch64 counterparts. The runtime only
  embeds `asm-list*.fd2.gz`, so this removes about 1.6 MB of dead weight per
  platform (a Linux tar.gz is about 245 KB smaller). The repository keeps all
  four files for `make-asm-list.fun`.

## [9.5.4] - 2026-11-03

- Add brace-delimited blocks for `if` and conditional loops:
  `if exp { ... }`, `while exp { ... }` and `for ... { ... }`. The closing
  `}` follows the same block rules as an anonymous closure, so these forms do
  not need `end if` / `end loop` / `end do`.

- `cli` commands accept an optional `input` stream, and `ctx.stdin()` lazily
  wraps `io.stdin()` (PR #46).

- Fix bare `var` arguments being sent to COM as named arguments. `var x` reused
  the referenced variable's node, whose `.name` made `winole` pass it to
  `IDispatch` as a named argument (`DISP_E_UNKNOWNNAME`), so
  `db.Execute(sql, var i)` failed. Bare `var` arguments are now a dedicated
  `CRef` node with no argument name: they stay positional and by-reference,
  while explicitly named `param: var x` arguments still bind by name. This also
  fixes builtins that look arguments up by name, e.g.
  `'abcdef'.substr(var k)`.

- Add `process.run()` and `process.fun` (PR #45): run a child process without a
  shell, with optional arguments, stdin, cwd and timeout; capture stdout/stderr
  as raw bytes and report `exitCode`, `signal` and `timedOut`. This is the
  one-shot companion to `io.pipe`; streaming and interactive child stdio remain
  a follow-up.

## [9.5.3] - 2026-11-02

- Add `io.pipe()` and OS pipe pairs (PR #44): `p.reader`/`p.writer` follow the
  same Reader/Writer contract as process stdio, with explicit `close()`;
  `p.close()` closes both ends. Blocking pipes need an FFI-enabled build and are
  intended for small payloads in a single thread.

- Fix `lib-ado-schema.Filter` dropping every foreign key. The final FKey filter
  reused the primary-key map after its values had been replaced with `1`, and
  Fun's `in` tests values rather than keys, so no table name ever matched. Keep
  the surviving table names in a separate set and look the child/parent names up
  as keys. `ToSchema()` no longer needs its raw-FKeys workaround. An empty
  `PRAGMA foreign_key_list` result (SQLite 3.7 reports zero columns) no longer
  produces a bogus FK row.

- Move the ADO OpenSchema/DataType constants into `lib-ado-base.fun`, shared by
  `lib-ado.fun`, `lib-ado-unx.fun` and both schema files instead of being copied
  per platform.

- `lib-fd`: keep a key open when its value is empty. With `#!kvd:<char>`, a row
  like `a=` followed by indented children now builds `a` as their parent instead
  of attaching them to the grandparent. The lib-fd/getJson(fd:true)
  differential test gains nesting and kvd-empty-value cases.

- Windows build: `-dRegexx` was a placeholder, not a real define, so regex was
  never enabled. `make-win64.bat` now adds `-dRegex -dPCRE_WinDLL` when
  `pcre3.dll` sits next to `funcmd.exe`; the cross-target scripts drop the dead
  flag and document why they stay regex-free.

- Safe builds now cover more than Linux x86_64. `SAFE=...` is parsed once in
  `src/prj/fun/safe-flags.sh` and used by the Linux aarch64, native macOS,
  darwin cross and win64 scripts, producing a per-platform `*-safe` binary with
  a separate FPC unit directory.

## [9.5.2] - 2026-10-31

- Add `io.stdin`, `io.stdout` and `io.stderr` byte-stream adapters for process
  stdio. They follow the same reader/writer contract as `io.buffer` and
  `fs.open`, so `io.readAll`, `io.copy` and `io.writeString` work with them.
  Process stdio requires an FFI-enabled build; pipe creation and the CLI stdin
  layer remain future work. Includes stdin/stdout/stderr shell tests.

- Fix `SHA256()` on Linux/macOS: it imported `lib-crypt-lnx.fun` as a module
  alias, but the `-lnx` file is only a re-export wrapper, so `Cr.Crypt(...)`
  raised and every call silently used the pure-Fun fallback. Import
  `lib-crypt-unx.fun` directly. On a host with libcrypto, hashing 1 MB drops
  from about 9.6 s to about 3 ms; the pure-Fun fallback is unchanged for
  builds without a crypto library.

- Make `use '...' as Alias` expose names imported by a forwarding module.
  Qualified lookup now reuses the module's `UID` chain: its own definitions
  first, then its `use` chain in reverse order. Modules are independent roots
  (`parent = nil`), so this does not leak caller globals; `CModu.UID`'s
  `useLevel` guard handles cycles. This makes the `-lnx` compatibility wrappers
  transparent for both `use` and `use ... as`; `alias-re-export.fun` covers it.

- Document and pin `compile(inline: true)` as lexical insertion: the returned
  module's parent is the caller, so `m.name` reads and writes the caller's
  variables. `compile()` without inline stays isolated. Covered by
  `compile-inline-scope.fun`.

- Add `ROADMAP.md` as the single status source, with `src/prj/fun/check-roadmap.sh`
  and a `docs` CI workflow. The release checklist and contributor guide now
  point at it.

## [9.5.1] - 2026-10-30

- Add the `cli` module: a small command framework with root commands,
  subcommands, typed flags (aliases, defaults), generated help and hooks.
  Ships with `cli-demo` and CLI tests; the standard library is now 76 modules.

- Fix string index writes into binary buffers: the write bounds check used
  `Length(PChar)` (strlen), so a string holding `#0` bytes, such as the
  `0.toChar().x(n)` buffer built by lib-ui2 `_buildBlock`, looked empty and
  `block[0.1] = ...` raised `string index out of range: 0`. Bounds now use the
  Variant string length, so embedded NUL bytes no longer hide the real size.

- Document the `io` and `toml` modules, whose code shipped in 9.5.0 but was
  missing from that release note.

## [9.5.0] - 2026-10-29

- Fix integer parsing above 2^31: `StrToNum` used a 32-bit `TryStrToInt`
  first, and FPC reports success while wrapping the value
  (`9007199254740991` became `-1`). Numeric literals and JSON/FD numbers now
  keep their value and become `Int64` when they do not fit 32 bits.

- `getJson(json: 2)` now validates numbers against RFC 8259 instead of only
  requiring one digit: `.5`, `03`, `1.`, `1e`, `1e+`, `--1`, `1.2.3` and
  out-of-range integers or floats are rejected with a `strict:` message.
  Lenient `json: true` keeps its historical superset.

- Align the three FD readers (`libfd.inc`, `fd.js`/`fd2.js`, `lib-fd.fun`) and
  the writer: FD numbers now use the same RFC 8259 grammar as `json: 2`, so
  `03`/`01` are strings (previously numbers) and `.5`, `1.`, `+1`, `0x10`,
  `1e` are also strings. Values follow the host number type (Int64 in
  Fun/Pascal, IEEE-754 double in JS), so JS loses exactness beyond 2^53;
  quote large IDs if they must round-trip. `\xHH` is decoded,
  `#!kvd:`-style directives are honoured, empty documents parse as `[]`,
  and duplicate named keys are last-wins. `lib-fd.fun` also no longer
  crashes on an absent indentation match.

- FD now reuses `CParser.StrToNum` for number conversion instead of a
  separate `FdNumber`. The grammar (`IsJsonNumber`) and conversion are shared
  with strict JSON; FD only adds its lenient fallback, keeping values that do
  not fit Int64, or overflow a double, as source text.

- The JSON writer now encodes C0 control characters as `\u00XX`
  (previously they were replaced with `.`), matching `JSON.stringify`.

- JSON/FD writers keep the human-friendly 15-significant-digit output used
  by `toStr`, so `0.1 + 0.2` is written as `0.3`. Tiny floating-point
  round-trip differences are accepted for readability; integers stay exact.

## [9.4.9] - 2026-10-28

- Add the `csv` standard-library module: a streaming row-by-row reader and
  writer over any handle with `read`/`write` (such as `fs.open`). Options
  cover `delimiter`, `quote`, `skipEmptyLines` and, for the writer, `crlf`.
  Field counts are strict and blank lines are records unless skipped. The
  standard library is now 73 modules.

- The lexer now tracks whether a shifted `.` is member access, so every
  reserved word is accepted as a member name (`obj.fun`, `obj?.end`), and the
  `bit` prefix no longer leaks into later identifiers. The
  `FunNoSoftKeyword` build switch is gone; the behavior is unconditional.

- Fix an infinite parse loop when `bit` is followed by a reserved word other
  than `and`/`or`/`not`: the internal error token is no longer re-fed, so
  invalid input reports one syntax error and exits.

- `end if`, `end case`, `end loop`, `end do`, `end try`, `end fun` and
  `end class` no longer require a trailing `;`. This is a block-boundary
  exemption only: the `;` before `end` is still required, and an extra
  trailing `;` is still accepted.

## [9.4.8] - 2026-10-27

- Add the `jsonschema` standard-library module for validating JSON/FD data
  against a JSON Schema subset. A schema may be FD (the default authoring
  format), JSON text or an already parsed value. v0 supports `type` (including
  type lists), `properties` / `required` / `additionalProperties`, `items` /
  `minItems` / `maxItems`, numeric bounds, `minLength` / `maxLength` (counted
  in Unicode code points), `pattern` (PCRE), `enum` and `const`. Errors carry a
  JSON Pointer path; unknown keywords are ignored unless `opts.strict` is set.
  `$ref`, composition keywords, tuple `items` and `format` are not supported
  yet.

- Add the `env` module for portable environment variables: `env.get(name,
  default)`, `env.has`, `env.set` and `env.unset`, backed by new `HostEnv*`
  primitives in `lib-host` (case-sensitive on POSIX, case-insensitive on
  Windows).

- Add the `fs` module for directories, recursive listing and walking, temporary
  files and directories, symlink-safe removal and atomic writes. Whole-file
  read/write/append stays on the built-ins. Includes the `fs-demo` example and
  a host-neutral test.

- Document the `logging` module, whose code shipped in 9.4.7 but was missing
  from that release note.

## [9.4.7] - 2026-10-25

- Add a leveled compile-time safe build: `SAFE=strict|readonly|readwrite|custom
  ./make-linux-x86_64.sh` produces the separate `funcmd-safe` binary
  (`-dFunSafe` plus `-dFunSafeAllowRead/Write/Compile`). Strict removes native
  code (`getapi`, `@toCallback`, COM), arbitrary-address memory access, file
  access, and compile-from-file or `inline` loading; readonly allows file
  reads, readwrite also allows writes, and `custom` selects categories with
  `SAFE_ALLOW`. The default `funcmd` and its full regression suite are
  unchanged; a separate `linux-safe` CI job verifies strict and readonly on
  manual dispatch only.

- Add `HttpSession`, cookie-backed server-side sessions (RFC 6265). The cookie
  carries only a random SID; data stays in a store (in-memory by default, or a
  `get`/`set`/`destroy` backend). Options cover `ttl`, `maxAge`, `secure`,
  `sameSite`, `domain`, `path`, and `httpOnly`; `SessionRegenerate` rotates the
  SID after login and `req.session = nil` logs out. Add the
  `http-session-demo` example and tests.

- Add the `lib-path` standard-library module with cross-platform
  `PathClean`, `PathJoin`, `PathDir`, `PathBase`, `PathExt`, `PathIsAbs`,
  `PathToSlash`, and `PathFromSlash`, using `/` on Unix and `\` plus drive
  letters on Windows.

- `uuid` falls back to reading `/dev/urandom` when the Unix libc has no
  `getentropy` (glibc < 2.25), so `UUID()` also works on older Linux hosts;
  it still raises when no OS source is available.

- On Unix, file `size` now uses `stat` instead of opening and seeking the
  file, so it also works for unreadable files.

## [9.4.6] - 2026-10-22

- Add `fun test`, a package test runner. It finds every `*_test.fun` below the
  project root, runs each file in its own child interpreter with the manifest
  dependencies available, prints `PASS`/`FAIL` per file, and exits non-zero
  when any test fails. Tests register blocks with `test('name', { ... })` and
  use the new `test` standard-library module; assertions include `equal`,
  `not_equal`, `is_true`, `is_false`, `match`, `contains`, `greater`, `less`,
  `is_nil`, `not_nil`, `raises`, and `fail`, each with an optional message.
  A project needs `package.fun` but no `bin`; `dist/`, dot-directories, and
  path dependencies are skipped. Add the runnable `fun/demos/test-demo`.

- Add the `uuid` standard-library module. `UUID()` returns an RFC 9562
  version-4 UUID from the OS CSPRNG (`getentropy` on Unix, `RtlGenRandom` on
  Windows), with no seeding, global state, or pseudo-random fallback; it
  raises when the OS source is unavailable.

- Expand `http-server` with URL-decoded query and form access
  (`req.query(k)`, `req.form()`), cookie reading (`req.cookies`,
  `req.cookie(k)`) and writing (`res.cookie`, `res.clearCookie`), and
  multi-value response headers (`res.addHeader`).

- Add HTTP authentication and CORS middleware. `HttpBasicAuth` (RFC 7617)
  and `HttpBearerAuth` (RFC 6750) take a `verify(req, credentials)` hook that
  can return a principal or a custom failure, plus `realm` and `optional`
  options. `HttpCors` handles preflight, origin/method/header policy,
  credentials, exposed headers, max age, and a dynamic `originCheck`. Add the
  `http-cors-demo` and `http-bearer-demo` examples.

- The standard library is now 66 modules, and both READMEs document the
  testing workflow.

## [9.4.5] - 2026-10-20

- Add manifest-driven packages. A project is a directory with a `package.fun`
  manifest: `fun package init [dir] [--bin|--lib]` writes the manifest and a
  runnable template, `fun package add`/`remove` edit only the `dependencies`
  set, and `fun package tidy` installs the exact revisions into the shared
  `~/.fun` cache (`FUN_HOME` overrides it), verifies git tree hashes and
  rewrites the generated `resolved` block. Path dependencies are used in
  place; only git dependencies need `git`.

- Add `fun run [args...]`, which runs the manifest `bin` from the project
  root with its dependencies available. In a directory with `package.fun`, a
  plain `fun <script>` uses the same project-aware launcher, so scripts gain
  the dependency lookup without changing their import paths;
  `FUN_PACKAGE_READY=1` bypasses project mode. Runs are read-only: a missing
  or stale dependency stops with `run 'fun package tidy'` instead of fetching
  anything.

- `fun pack` now defaults to the manifest `bin` when `package.fun` is
  present, resolves paths against the project root, and embeds resolved
  dependencies under `.funpack/packages/<name>/` behind root-level shims, so
  a packed app runs without `~/.fun`.

- Fix bundled console apps dropping their output when stdout is redirected
  (no console detected); `-gui` still suppresses it.

- Document packages in both READMEs and add the runnable
  `fun/demos/package-demo` plus an end-to-end package test in the regression
  suite.

- Have GitHub classify `.fun` scripts as Ada. Linguist has no Fun entry and
  `*.fun` is one of Standard ML's suffixes there, so the repository was
  reported as "Standard ML" and every script was highlighted as SML. Fun's
  syntax is Ada-derived, so `.gitattributes` now sets
  `linguist-language=Ada` on `*.fun`; drop it once Fun is registered with
  linguist.

## [9.4.4] - 2026-10-19

- Add single-file packaging with `fun pack <entry.fun> [-o <out>] [-a <path>]`.
  The output is the interpreter with the project files and declared resources
  appended as a STORE-only zip trailer. On start it extracts them to a temp
  directory and runs the entry through the normal `use`/resource paths, with
  the script arguments shifted by one so `2.arg()` is the first real
  argument. The tool (`fun/lib/tools/fun-pack.fun`) resolves `use` imports,
  honours `-a` files/directories and copies the Windows runtime DLLs next to
  the output. Builds can opt out with `-dFunPack`/`-dFunPackUser`, and
  `FUNPACK=user` produces a consumer-only runtime without the `pack`
  subcommand.

- Add `Netif()`, IPv4 network-interface enumeration on Linux and macOS. It
  returns a set of `[name, ip, family, up, loopback]` entries backed by
  `getifaddrs(3)`; the Windows backend is a follow-up.

- Fix DNS resolution on macOS when a resolver pointer lives above 4 GB:
  `ReadU64` dropped the high bits, so name lookups could fail or return
  garbage.

- Add an opt-in startup profiler (`-dFunStartupTiming`) that reports phase
  timings to stderr. Normal builds are unchanged.

- Drop the RTL `Classes` unit from the interpreter (about 120 KiB smaller on
  the Linux x86_64 build) and rename the generated assembler tables from
  `.fd.2` to `.fd2`, so hosts no longer misclassify them as roff pages in
  language statistics.

## [9.4.3] - 2026-10-18

- Variable declarations with an initializer now use the same parse-time
  assignment specialization as plain assignments. A `var` inside a loop resolves
  its slot once and reuses it instead of repeating the generic assign and
  scope-push chain. On the bundled Linux x86_64 build `var d = i` drops from
  ~57 to ~38 ns/iter, matching a plain assignment in the same scope.

## [9.4.2] - 2026-10-18

- Regex matching no longer recompiles the same pattern on every call. The
  compiled PCRE code is shared through a small LRU cache keyed by pattern text
  and options, with reference counting so a lazy match object always keeps its
  code alive; each regex literal also holds its own reference, so the hot path
  skips the cache lookup. A pattern used a second time is upgraded to PCRE's JIT
  engine; the upgrade is deferred so a one-shot `toRegex()` pays no JIT cost.
  Global `match`/`replace` now write into one growable buffer instead of
  splicing the subject once per match, turning the former O(n^2) replacement
  loop into a single pass. On the bundled Linux x86_64 build, 200 global
  replacements over a ~100 KB subject drop from ~7.3 s to ~0.24 s, repeated
  literal matching improves by ~1.4-1.5x, and a global match by ~3x.
  Replacements without `$` or `\` references skip the per-match replacement
  scan, making literal global replacement another 25-40% faster.

- Global regex replacement now computes `$_` (and the other subject
  references) from the original subject. The old in-place loop rewrote the
  subject between matches, so `'abcabc'.replace(/b/g, '[$_]')` produced
  `a[abcabc]ca[a[abcabc]cabc]c`; it now yields `a[abcabc]ca[abcabc]c`.

- Plain variable assignments are specialized at parse time. The first run
  resolves the target slot once; later runs read simple `CId` sources and write
  the scalar slot directly instead of repeating the virtual assign and scope
  push. On the bundled Linux x86_64 build, `x = i` drops from ~56 to ~38
  ns/iter and a global `gx = i` from ~52 to ~33 ns/iter. Fields, indices,
  self-assignments and scope entries that still need a push keep the generic
  path.

## [9.4.1] - 2026-10-17

- Fix integer comparison of far-apart operands. `varComp` and the CalcOpt fast
  paths for `<`, `>`, `<=`, `>=`, `<>` and `=` computed `a - b` before testing
  the sign; that difference overflows int32 and reversed the result (for
  example `2147483647 > -1` returned false). They now compare the operands
  directly.

## [9.4] - 2026-10-17

- Scalar values stay out of the Variant RTL on the hot paths: comparison and
  logical operators write `varBoolean` results directly, scalar assignment
  fast-paths Boolean/Double as well as Integer, and `CCtwo` no longer builds a
  temporary `CValue` for its left operand. Integer `div`/`mod` gain guarded
  fast paths that still fall through to the RTL for a zero divisor and
  `Low(Integer) div -1`. On the shipped benchmark, `1>2` drops from ~193 to
  ~130 ns/iteration, `if 1>2` from ~166 to ~130 ns, `not 1>2` from ~343 to
  ~196 ns, and `7 div 3` roughly halves.

- The standard library gains an HTTP server and client.
  `fun/lib/http-server.fun` is a single-threaded, platform-neutral server
  (`HttpServer(port)` or `HttpServer('addr:port')`) with literal / `:name` /
  `*` routing (405 with `Allow` on a method mismatch, 404 otherwise), route
  groups and global / group / per-route middleware, parameters and query
  strings, static files, `json` / `text` / `html` responses and an access
  logger, driven by its own poll loop (`run`) or a step at a time
  (`runOnce`). `fun/lib/http-client.fun` is a one-call blocking client,
  `HttpClient(args) -> [rc, code, message, headers, body]`, that sits on the
  host's lib-ajax backend, so the same call works on every platform. The
  server keeps its HTTP framing and keep-alive in `lib-winsock-base.fun` and
  is Linux/macOS only for now: the Windows winsock backend still has no
  RunOnce/Run (its message-pump driver is a follow-up).

- `lib-ajax.fun` (Windows) carries the same `Http(args)` helper as the Unix
  backend, so `HttpClient` no longer falls back to `Ajax`: it forces the
  synchronous transfer, exposes the final response block as `Ajax.headers`
  (lowercased keys, like `lib-ajax-unx`) and returns the same
  `[rc, code, message, headers, body]` set. Together with the earlier
  `HttpServer` -> `HttpServerBase` rename (aliased back to `Server.HTTP` /
  `Server.HTP`, whose second assignment also fixes an `HTP` typo) this closes
  the Windows gaps the server/client work opened.

- `getapi` takes a `variadic: <n>` mark that tells the FFI how many leading
  arguments are fixed, so libffi prepares a variadic call (`ffi_prep_cif_var`,
  falling back to the fixed form if the loaded libffi refuses it). Darwin arm64
  needs this, since a variadic tail is passed on the stack there; the libcurl
  binding's `curl_easy_setopt` uses it, which is what lets the lib-ajax test
  run on macOS.

- `funcmd` says which file it could not find: a missing named script now
  prints `not found: <file>` (still a non-zero exit) instead of failing
  without a word.

- The Delphi build works again. The portability shim in `pcrd`'s dynamic branch
  (`-dPCRE_LINKDLL`) put FPC's `dynlibs` unit in the unit's `uses` clause
  unconditionally, so `dcc32` stopped at
  `pcrd.pas(542) Fatal: F1026 File not found: 'dynlibs.dcu'` even for the static
  build, which never reaches that code - Delphi ships no `dynlibs` unit, FPC
  does. The unit is now imported under `{$IFDEF FPC}` only, and the non-FPC
  side of the branch keeps the same behaviour through the Win32 calls (`HINST`
  handle, `GetProcAddress`, `SafeLoadLibrary`, `FreeLibrary`), so
  `-dPCRE_LINKDLL` remains available to both compilers.

- CI is green on all five platforms (Windows arm64 is disabled: FPC 3.2.2 has
  no win64/aarch64 target). Three Windows-only divergences are fixed, all in
  `{$IfDef FPC}` branches so the Delphi sources stay as they were.
  `ToFunTime` used `VarToDateTime` on every non-Unix build, but FPC's
  `VarToDateTime` goes through `TryStrToDateTime` with the host's
  `ShortDateFormat`/`DateSeparator`, so Fun's ISO time literal
  (`@'2010-04-09 15:35:15'`) raised `EVariantError` ("Invalid variant type
  cast") on a machine with a US locale and took `calc.fun`, `type.fun` and
  `lib-type-test.fun` down at parse time; the FPC build now parses the ISO form
  directly, as the Unix builds already did. Rendering a date back then still
  followed the host locale (`7/18/2010` vs the Unix `18-7-10`), so `funcmd`
  pins `DefaultFormatSettings` to the values FPC uses on Unix (it cannot read
  the locale there without `clocale`), making date and number output
  host-independent. And `Print` wrote through the RTL `Output` text file, which
  FPC tags with `GetConsoleOutputCP()`: every `?.` write was re-encoded from
  the string codepage (CP1252) to the console codepage (CP65001 on the runner),
  doubling every non-ASCII byte. Standard output now goes through a new
  `WriteOut` that writes the raw bytes to the stdout handle on Windows, like
  `WriteErr` already did for stderr, so `set-named.fun` matches again.

- The Windows regression runner probes for the regex engine and reports the
  regex-dependent tests as SKIP while PCRE is absent (a regex literal parses to
  a nil node without `-dRegex`), instead of diffing output that cannot match;
  they run by themselves once a Windows PCRE build exists. The tests that need
  `.getapi` stay skipped even now that the build carries it (`-dWinAPI` is off
  because `winapi.pas` getapi is 32-bit x86 asm, and the others are x86-64
  System V or want a Unix library name), as do the COM ones (`lib-orm-rows`,
  via `lib-xml`), and `lib-file-test`/`lib-dyns-test` (`find()` emits
  `\` on Windows and `/` elsewhere, and the shared snapshots use `/`). The
  workflow's `expected-win` copy is now byte-exact (`ReadAllBytes`); the old
  text-mode copy re-encoded the raw GBK bytes of the `set-named.fun` snapshot
  and made it unmatchable.

- The win64 FPC build has regex now, and links it dynamically. The bcc32 PCRE
  objects belong to the 32-bit build and the MinGW ones cannot be linked into
  funcmd (neither FPC linker resolves their CRT symbols), so the build compiles
  PCRE 8.45 with the runner's MinGW-w64 gcc into `pcre3.dll` beside funcmd.exe,
  and `-dPCRE_WinDLL` swaps the `{$LINK}`ed objects plus the CRT declarations
  for `external 'pcre3.dll'` imports (FPC writes the import table from the DLL
  name alone). Two Pascal-side fixes came with it: the `__llmul` stub is 32-bit
  only (win64 multiplies natively and has no `System.__llmul`), and PCRE memory
  must go back to PCRE's own free - the DLL allocates from its own CRT, so the
  static path's `FreeMem` corrupted the heap right after a match
  (`pcre_free_substring` is `(PUBL(free))(p)`, so the free path uses it). The
  32-bit Delphi build, the static Unix builds and the MinGW search order are
  untouched. The Windows runner's regex probe now finds the engine, so the 8
  regex tests and `portability-probe` run there instead of skipping:
  51/51 checks pass, 41 skipped.

- win64 has `getapi` as well. FPC's bundled `ffi` unit already has a WIN64
  target (`FFI_DEFAULT_ABI = FFI_WIN64`), so the only missing piece was the
  library: the job installs libffi from the runner's MSYS2 and copies it next
  to funcmd.exe as `ffi.dll`, and `-dWinFFI` - mapped onto the existing
  `UnixFFI` symbol, which is what the engine's `getapi`/`@toCallback`
  registration is keyed on - selects the libffi-backed `lffi` unit there.
  `lffi.pas` skips its Unix `{$LINKLIB ffi}` on Windows (FPC writes the import
  table from the `ffi` name in the unit's externals) and appends `.dll` when a
  bare library name does not resolve, so `'kernel32'.getapi(...)` works. If
  libffi or the DLL is missing the job falls back to the core interpreter
  rather than failing, and a new probe step reports regex and getapi
  availability as annotations (a `getapi()` result object is falsy in Fun, so
  the probe calls the function it resolved). Two build details came out of it:
  the unit path has to be passed as one argument - PowerShell's native
  argument passing split a bare `-Fu..\..\lib` into a path plus a stray `lib`
  source file - and `libase.pas` now maps `-dWinFFI` like `host.pas` does, so
  the two files cannot disagree about `UnixFFI` depending on compile order.
  `make-win64.bat` gained the same `-Fu..\..\lib`, so `-dWinFFI` can be used by
  hand once `ffi.dll` is next to funcmd.exe. The 32-bit (Delphi/bcc32) build
  and the Unix paths are untouched.

- The FFI suite runs on win64 too, and it immediately found one more Windows-only
  divergence. Four of its five cases (`ffi-int64`, `ffi-float`, `ffi-float-cb`,
  `ffi-callbacks`) are plain int/double/float/long-long/callback ABI whose output
  is host-independent, so they use the shared snapshots; the job builds the C
  helper with MinGW gcc (`-Wl,--export-all-symbols`, since libffitest.c has no
  `__declspec(dllexport)`), `DyLibWin()` in `lib-host.fun` names it per host, and
  the runner probes for both the DLL and a working `getapi`, adding the cases to
  its skip list when either is missing. `ffi-scalar` stays Unix-only (libc/libm,
  no `getpid` on Windows). The divergence: those cases load `lib-host.fun`, whose
  Windows branch calls `'kernel32'.getapi('GetCommandLine', ':s')` - but kernel32
  exports `GetCommandLineA`/`GetCommandLineW`, the unsuffixed spelling is a header
  macro, and `io.GetProc` (the Delphi path) already retries with the A/W suffix
  while the libffi path did not. Every unsuffixed Windows API name in Fun code was
  therefore unavailable on win64; `lffi.pas` now retries `name + 'A'` there, which
  is also the right variant for the narrow string convention (`nameW` still
  resolves directly). windows-x64 went from 51/51 (skipped 41) to 55/55 (skipped
  37).

- OpenSSL 3 in the crypto tests, and the remaining CI platform fixes.
  `lib-crypt-unx` probed `EVP_PKEY_size`, which OpenSSL 3.0 turned into a header
  macro for `EVP_PKEY_get_size` — the symbol is gone, so the whole probe failed
  on the OpenSSL 3 CI images and took `lib-crypt-lnx` and `lib-e2e-lnx` down with
  it; it now falls back to `EVP_PKEY_get_size`. macOS arm64 installs FPC from
  the Homebrew 3.2.2 bottle instead of the official dmg, whose PackageMaker
  `.mpkg` current macOS refuses with "This package is incompatible with this
  version of macOS" (and which `pkgutil --expand` cannot open); Intel keeps the
  dmg. The Windows build calls `ppcrossx64` directly, as `make-win64.bat` does,
  because the generic `fpc.exe` driver there is the i386 one and forwards
  `-Twin64` to `ppc386.exe`. `lib-asm-a64` is skipped on Linux arm64: its live
  JIT call aborts the interpreter there (`Load()` -> an EFAULT reported as
  `Open "<repo>/" failed`), and its snapshot is x86_64-specific anyway.

- `funcmd` on Windows produced no output when it was run with a script and its
  stdout redirected (a file, a pipe, a CI runner): the GUI/CLI decision used
  `AttachConsole`, which is false without a parent console, so the run was
  mistaken for a GUI launch and `isLog` stayed false even though a script was
  named. A named script now forces command-line mode. The Windows CI job also
  compares against a copy of the shared snapshots with the final newline
  restored: Fun writes CRLF on every platform and the POSIX runner captures with
  `$(...)`, which strips that newline, so a raw Windows redirect was one byte
  longer than every snapshot.

- CI caches the Free Pascal toolchain on every platform (only Linux did). Linux
  already skipped the install on a hit; the Windows job now caches `C:\FPC` and
  skips both installers the same way. macOS caches the artefacts, not the
  install: Intel caches the 274 MB dmg and arm64 the Homebrew downloads, so
  those two no longer re-download (they still run the package install, which
  writes to system paths such as `/usr/local` and cannot be cached directly).

- Fix the first CI build of a fresh checkout. A pristine PCRE tarball ships
  only `config.h.generic` / `pcre.h.generic` / `pcre_chartables.c.dist` (the
  upstream `./configure` output is byte-identical) and has no
  dftables-generated `pcre_default_tables.c`, so `make-linux-x86_64.sh` and
  `make-macos.sh` aborted immediately on the runners. Both now create the
  build-ready files from the shipped copies and skip the optional generated
  duplicate. Also drop the absolute repo path from `lib-loadcheck.sh`'s FAIL
  lines so its snapshot is host-independent.

- Portable regression harness and macOS CI. `fun/test/run-linux-regression.sh`
  now detects the host (linux / macos) and reads
  `fun/test/regression-skip-<platform>.txt` plus an optional
  `fun/test/expected/<platform>/` snapshot override, so tests that are
  Linux-only by design (libc.so.6 / `/proc` / x86-64 assembly / TCC / JIT) are
  reported as SKIP instead of failing on macOS, while the `ffi-*.fun` suite was
  made host-aware (`LibC()`/`DyLib()`, and `libffitest` built as `.dylib`) so
  getapi is exercised on macOS too. Added
  `fun/test/run-macos-regression.sh`, `regression-skip-macos.txt`, a native
  macOS build script `src/prj/fun/make-macos.sh`, a third-party source fetcher
  `src/prj/fun/fetch-3rd-party.sh`, `fun/test/ffi/build.sh` (builds the FFI
  helper on demand; it is not tracked), and `.github/workflows/regression.yml`
  (Linux, macOS and Windows, x64 + arm64; the Windows build was a bring-up
  first pass at the time - all jobs gate the build now, see the latest entry).
  Fixes from the Issue #2 macOS
  real-machine report: `find()` now emits directory entries in a stable byte
  order (ext4, APFS and NTFS enumerate differently, so the `lib-dyns-test` /
  `lib-file-test` snapshots were host-specific); `run-benchmarks.sh` no longer
  requires GNU `timeout` (absent from a stock macOS userland); `lib-loadcheck.sh`
  byte-orders its module glob; the `builtin-dispatch` and `lib-host-test`
  snapshots are now host-neutral; and the allocation-dependent "huge list index
  raises" assertion in `lib-bounds-test` was dropped (it raises `EOutOfMemory`
  on Linux but can succeed lazily on macOS; see `safety-bounds.md`). Linux
  regression stays 92/92.

- Linux aarch64 (arm64) cross build of the interpreter, kept alongside the
  x86_64 one. `bootstrap-linux-aarch64.sh` builds the aarch64-linux FPC
  RTL/rtl-objpas/hash units on an x86_64 host (reusing the darwin toolchain's
  `ppcrossa64`), and `make-linux-aarch64.sh` produces
  `fun/funcmd-linux-aarch64` (static, syscall-based, stripped). Assembly and
  linking go through `src/prj/fun/linux-aarch64/{as,ld}` (Zig clang/lld), so no
  aarch64 binutils or glibc is required. Not enabled yet: `-dRegex` (needs a
  libc) and `getapi`/`-dLinuxFFI` (needs an aarch64 libffi).
- Interpreter CLI: running with no script file now prints the usage and exits
  0. Previously it tried to run the executable itself as a script, which only
  reported `syntax error[ELF]` from the ELF/PE/Mach-O header and exited 1. A
  named-but-missing script is still a non-zero error, and the
  `<exe>.fun`-next-to-the-binary fallback still runs. The usage line now prints
  `fun` instead of `fun.exe` on non-Windows hosts.
- macOS cross-build binaries shrink ~67%. FPC's Darwin target asks ld64 to
  `-dead_strip` and to strip (`-x`, from `-Xs`), but the `darwin/ld` shim used to
  drop both, and Apple's separate `strip` step cannot run on Linux either - so
  the linked Mach-O kept a full symbol table (__LINKEDIT ~1.4 MB, 38k symbols).
  The shim now forwards them to lld (`-Wl,-dead_strip`, and `-Wl,-s` for the
  strip request), giving `funcmd-darwin-x86_64` 2.62 MB -> 858 KB and
  `funcmd-darwin-aarch64` 2.69 MB -> 939 KB, with the arm64 ad-hoc signature
  still valid.
- macOS Fun-level library port (engine FFI + `-unx` backends). `getapi` now works
  on Darwin: `-dLinuxFFI` is generalised to one `UnixFFI` symbol (macOS builds
  pass `-dDarwinFFI`), `bootstrap-darwin-cross.sh` builds FPC's bundled `ffi`
  unit for both darwin CPUs and seeds the `libffi.tbd` linker stub from
  `DARWIN_SDK`, so `make-darwin.sh` links `/usr/lib/libffi.dylib` (verified in
  both Mach-O binaries). On the Fun side, the backends that differed *only* by
  library name became `lib-*-unx.fun` (Linux + macOS) with `lib-*-lnx.fun` kept
  as thin `use` wrappers: os, cmdline, unicode, ado, ado-schema, xml, crypt,
  ajax, winsock, jsonrpc and orm-rpc. `lib-host.fun` gained `IsMac()`/`IsUnix()`
  and the library-name helpers `LibC()` (`libc.so.6` vs `libSystem.B.dylib`),
  `DyLib()` and `DyLibList()`. Darwin-specific fixes: `.dylib` library names,
  `proc_pidpath` for `GetProcName`, the 256-byte `struct utsname` layout, the
  Darwin `sockaddr_in` (8-bit `sin_len`/`sin_family`) and socket-option values,
  `__error` (not glibc's `__errno_location`) and the Darwin `addrinfo`
  `ai_addr` offset. `lib-zlib` and `lib-tcc` gained macOS library names. Still
  Linux-only: `lib-proc` (needs sysctl/libproc) and `lib-asm` (JIT / executable
  memory; needs `MAP_JIT` on Apple Silicon). Runtime correctness on macOS is
  unverified here (no macOS host); Linux regression stays 91/91.
- macOS (Darwin) cross build. `src/prj/fun/bootstrap-darwin-cross.sh` assembles an
  FPC 3.2.2 cross toolchain (x86_64-darwin and aarch64-darwin) on Linux, and
  `src/prj/fun/make-darwin.sh` produces `fun/funcmd-darwin-<cpu>`. Mach-O assembly
  and linking go through two shims (`src/prj/fun/darwin/{clang,ld}`) over the
  clang/lld bundled with Zig 0.13, so no macOS SDK is required. On the engine
  side the `{$IfDef Linux}` guards that only meant "not Windows" were generalised
  to FPC's built-in `UNIX` (identical on Linux, now also true on Darwin),
  `'host'.arg()` reports `os macos`, and the vendored PCRE externals take `cdecl`
  on Darwin so the Mach-O leading underscore is emitted. That step was a
  compile/link milestone only; the Fun-level backends and the `getapi` FFI were
  added in the entry above (see `art/notes/macos-port.md`).
- Hand-written assembly gains an AArch64 (ARM64) backend. `lib-asm-a64.fun`,
  with its own table `asm-list-a64.fd` built by the same
  `fun/lib/tools/make-asm-list.fun` chain, emits the fixed-width,
  bit-field-encoded aarch64 instruction set: add/sub (immediate and shifted
  register), logical (register and immediate, with a bitmask-immediate
  encoder), move wide, `mov` aliases, `csel`, loads/stores (unsigned offset,
  pre/post index, register offset, and `stp`/`ldp` pairs), branches and `ret`.
  Local labels and `B`/`BL`/`B.cond` offsets are resolved in two passes; `mov`
  immediates pick movz/movn/orr/movk like the assembler. The backend is
  opt-in (`Assembly = AssemblyA64();`) and refuses to run on a non-aarch64
  cpu.
- Instruction-cache coherency on aarch64: `lib-asm.fun` calls an optional
  `_asm_flush(ptr, len)` hook after copying code into executable memory, and
  `lib-asm-a64.fun` binds libc's `__clear_cache` (falling back to
  `cacheflush`, then libgcc) to it - without it the cpu may execute stale
  bytes, a fault that only shows up on aarch64.
- `lib-asm.fun` grew the hooks both backends share: an overridable `ret_hex`
  return tail (x86 `C3`, aarch64 `C0035FD6`), the moved-down
  `_ptr2hex`/`int2hex64`/`<name>` callback resolver, and a per-backend `arch`
  checked by `Load()`. A backend can no longer silently execute foreign
  machine code (previously aarch64 ran x86 bytes into SIGILL).
- `'host'.arg()` now reports `cpu arch64` on AArch64 (the `CPUARCH64` branch
  was misspelt, so it fell through to `cpu64`); the assembler cpu gate keys on
  this value.
- Tests: `fun/test/lib-asm-a64.fun` snapshots the encoder (its encodings were
  cross-checked byte-for-byte against the keystone/gas assembler), and
  `fun/test/tools/asm-a64-diff.sh` re-runs that differential against a
  `gcc-aarch64-linux-gnu` toolchain when one is installed. The Linux
  regression list includes the a64 case.
- Version probing: the runtime version now lives in a generated include,
  `src/core/version.inc` (`funVersion`, numeric YYYYMMDD; `funRelease`, the
  curated language version string), pulled into `fun.pas` with `{$I}`. It is
  regenerated by a pure-Fun script, `fun src/prj/fun/gen-version.fun [YYYYMMDD]
  ["release"]` - no shell and no git, so the same command works on Windows and
  Linux. The stamp defaults to the day you run it (pass an explicit date for a
  reproducible release). A script can probe the running interpreter two ways
  that read the same constant: `N.time()` (returns `funVersion` for N in
  2010..2099) and the new `version` field of `'host'.arg()`. Previously the
  number was a hardcoded literal inside `_time` and `'host'.arg()` exposed only
  the readable `fun` string. `lib-host-test.fun` asserts the two paths agree.
- First open-source release of the Fun core and standard library source.
- The command-line `funcmd` now writes diagnostics to stderr and exits non-zero
  (1) on a parse or runtime error, so `a.fun && b.fun`, CI jobs and cron alarms
  no longer mistake a failed script for success. Runtime errors are prefixed
  with `file:line:`. A function traceback (one `  in name() (file:line)` line per
  frame, innermost first, capped at 10) is appended only in builds that define
  `-dFunTraceback`; the default build reports the failing command alone, so it
  pays nothing per call. Normal script output (`?.`) stays on stdout. The
  embedded `fun.dll` `Run` return-code contract is unchanged, and
  `-gui`/non-console runs stay silent as before. Diagnostics go through the OS
  standard-error handle (not the RTL `StdErr`/`ErrOutput` text file, which
  Delphi 7 does not declare), so the driver builds unchanged on Delphi 7 and
  Free Pascal.
- Treat end of input as an implicit statement terminator: a final statement
  written without its trailing `;` is now parsed and executed instead of being
  silently dropped. The lexer previously emitted no token at end of input, so
  the pending statement never reduced and the script exited 0 with no output
  (for example, a program whose last line is `?. x` printed nothing). Only the
  end of input is affected; a missing `;` between statements is still a syntax
  error. The change lives in the lexer runtime (`src/parse/lib/lexlib.pas`) and
  touches no generated parse/lex tables.
- Added `README.md`, `CONTRIBUTING.md`, `.gitignore`, `.gitattributes`.
- Hardened string/list indexing and byte access against out-of-bounds memory
  access: out-of-range writes now raise, out-of-range reads yield a safe default
  (`s[i]`, `.toByte`, `.fromByte`, `.toNum(ptr:)`, `.movs`, `.x`, `.toStr`,
  list `@count`). String assignment keeps its reference semantics.
- Language version: 9.0.
- Bound JSON/FD nesting depth when parsing. The scanners are iterative, but the
  resulting tree is released, cloned and serialized recursively, so an
  attacker-supplied document with thousands of `[`/`{` levels could overflow the
  stack and crash the process (DoS). Nesting deeper than 512 levels now raises
  instead of building an unusable tree.
- Fix multi-row `DObject.Get`: the nested `Read` helper shadowed the `args`
  member, so fetching more than one row raised `@Fields not found`. The row loop
  now reads `this.args`.
- Added console input builtins in `libase.pas`: `'line'.input([prompt])`,
  `'char'.input([prompt])` (a single keypress in raw mode on a terminal) and
  `'all'.input([prompt])`. An optional second argument receives an `ok` flag
  that reports end of input; because Fun treats `''` and nil as equal, that flag
  is the only reliable way to stop a read loop that may see blank lines. Linux
  reads standard input byte by byte and supports all three modes; on Windows
  the builtin only reads lines, through the RTL `ReadLn`, so the text comes
  back in the build's string encoding (ANSI, or Unicode on Delphi 2009) and a
  multi-byte character is never split into bytes.
- Added strict comparison and a type id for basic values: `a.eq(b)` is true only
  when the type and the value both match (`nil`/`0`/`''`/`false` are distinct,
  `'1' <> 1`, `1 <> 1.0`, string compare is case-sensitive), and `a.type()`
  returns a portable logical type id. The ids are anchored to COM `VARENUM`
  (`VT_*`, the table behind Delphi's `VType` and ADO's `DataTypeEnum`) and
  normalize the runtime's platform-dependent tags: every integer width -> 3,
  every float width -> 5, every string form -> 8. Both live in `libase`, apply
  to basic (non-object) values, and leave the loose `=` unchanged; `100+` is
  reserved for Fun-only object kinds.
- Added key probing for collections: `s.@has(key)` is true when a list or set
  has that key, even when the stored value is nil. `m[key]` cannot tell a
  missing key from a nil value (both read as nil), and `key in m` scans values
  instead of keys, so this is the only way to ask whether a key is present. A
  numeric key (or an all-digit string, matching how `m[key]` resolves) addresses
  a list slot; any other key names a set member. It sits in `libset` beside the
  other native collection methods (`@count`, `@each`, `@add`).
- Filled in standard-library built-in method docs that had gone unlisted:
  `x.input(prompt, ok)` in `lib-file`, `a.eq(b)` / `a.type()` in `lib-type`
  (synced from the local tree where they had been added by hand), and `n.arg()`
  / `'host'.arg()` / `'defaultCodePage'.set(cp)` in `lib-host`. Comment-only,
  no behavior change.
- Fixed asymmetric Boolean vs number comparison under Free Pascal: the generic
  variant compare coerced its operands by order, so `true = 1` was false while
  `1 = true` was true (same for `<`/`>`, `<=`/`>=`, `<>`). `varComp` now coerces
  a Boolean and a number to a common numeric type with `true` = -1
  (`VARIANT_BOOL`, matching Delphi/COM `VarCmp`), so both operand orders agree.
  The branch is FPC-only (`{$IfDef FPC}`); Delphi's `VarCmp` was already
  symmetric. Covered by fun/test/bool-num-cmp.fun (local suite: 89/89).
- `str.getJson(json: 2)` now enforces RFC 8259 separator grammar, not just the
  unclosed / bracket-imbalance / trailing-value cases. One separator state
  machine replaces the old "after ':'" flag: trailing commas (`{"a":1,}`),
  leading or doubled commas (`[,1]`, `[1,,2]`), missing commas (`[1 2]`,
  `{"a":1 "b":2}`), a missing or doubled colon (`{"a" 1}`, `{"a"::1}`),
  `;`/`=` separators, single-quote / backtick strings, `@` date literals, hex
  numbers (`0xff`), `nil`, and non-string object keys (`{a:1}`, `{1:2}`,
  `{[1]:2}`) are all rejected. Closing brackets are matched against the open
  container (`[1,2}`, `{"a":1]`), a completed top-level value rejects any
  trailing input (`{"a":1} 2`, `[1,2] "x"`), and an empty or whitespace-only
  document raises `no JSON value`. A bare scalar is now a legal root (`20`,
  `"hi"`, `true`, `null`), which strict mode previously rejected by mistake.
  Strict strings reject raw control characters and validate escapes (`\uXXXX`
  needs four hex digits; surrogates need not pair). Numbers stay lenient by
  design - `.5`, `03` and `1.` are still accepted, because real-world JSON
  carries them (a number token with no digit at all, such as a lone `.` or `-`,
  is rejected) - while lenient `json:true` and FD parsing are byte-for-byte
  unchanged.

## [9.0] - 2026

- Data-centric scripting: built-in JSON and FD data formats, native list / set / tree collections, bundled PCRE regex.
- Interpreter core (value model / objects / control flow), built-in runtime library, and 58 standard-library modules.
- Dual build: command-line `funcmd` and embeddable runtime `fun.dll`.
- Delphi 2006/2009 and Free Pascal cross-platform builds (Windows / Linux / ARM / WinCE).
- Companion IDE (`funide`) and example applications (`notepad--`, `odbc-search`, benchmarks).
- Runtime C compilation (TCC), JIT, and inline assembly via the standard library.

> Note: this repository has a long pre-release history (back to 2010) that was not carried over into the open-source commits, so the changelog begins at the first open-source release.
