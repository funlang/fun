// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// process: run a child process and capture its stdio.
//
//     use 'process.fun';
//
//     var r = process.run('git', ['status', '--short'], [timeout: 5000]);
//     r.ok; r.exitCode; r.stdout; r.stderr;
//
// The command is executed directly (no shell). Use 'sh' / 'cmd' explicitly
// when shell syntax is needed. Input and output are raw bytes.

var _P_CHUNK = 65536;
var _P_POLL_MS = 50;
var _P_POLLIN = 1;

var _pState = new [
  hostKnown: false,
  bound: false,
  isWindows: false,
  isMac: false,
  isLinux: false,
  isUnicode: false,
  ptrBytes: 4,
  pipe: nil,
  fork: nil,
  dup2: nil,
  closeFd: nil,
  execvp: nil,
  waitpid: nil,
  kill: nil,
  exitNow: nil,
  fcntl: nil,
  poll: nil,
  chdir: nil,
  signal: nil,
  read: nil,
  write: nil,
  errno: nil,
  strerror: nil,
  memcpy: nil,
  getTime: nil,
  createPipe: nil,
  setHandleInfo: nil,
  createProcess: nil,
  peek: nil,
  readFile: nil,
  writeFile: nil,
  waitSingle: nil,
  getExitCode: nil,
  terminate: nil,
  closeHandle: nil,
  getLastError: nil,
  getTick: nil,
  getTempPath: nil,
  getTempName: nil,
  createFile: nil,
  setFilePointer: nil,
  deleteFile: nil,
  setpgid: nil,
  createJob: nil,
  setJobInfo: nil,
  assignJob: nil,
  terminateJob: nil,
  resumeThread: nil,
  connectNamedPipe: nil,
  getOverlapped: nil,
  getProcessId: nil,
  getCurrentPid: nil,
  sleepMs: nil
];

var _pPipeSeq = 0;

fun _pHost()
  if _pState.hostKnown then result = true; return; end if;
  var host = 'host'.arg().getJson(fd: true);
  _pState.isWindows = host.os = 'windows';
  _pState.isMac = host.os = 'macos';
  _pState.isLinux = host.os = 'linux';
  _pState.isUnicode = 0x1234.toChar().toByte() > 0xff;
  _pState.ptrBytes = host.bits div 8;
  if not _pState.isWindows and not _pState.isMac and not _pState.isLinux then
    raise 'process: unsupported host ' & host.os;
  end if;
  _pState.hostKnown = true;
  result = true;
end fun;

fun _pBind()
  if _pState.bound then result = true; return; end if;
  _pHost();
  try
    if _pState.isWindows then
      _pState.createPipe = 'kernel32'.getapi('CreatePipe', 'iiii:i');
      _pState.setHandleInfo = 'kernel32'.getapi('SetHandleInformation', 'iii:i');
      _pState.createProcess = 'kernel32'.getapi('CreateProcessW', 'iiiiiiiiii:i');
      _pState.peek = 'kernel32'.getapi('PeekNamedPipe', 'iiiiii:i');
      _pState.readFile = 'kernel32'.getapi('ReadFile', 'iiiiv:i');
      _pState.writeFile = 'kernel32'.getapi('WriteFile', 'iiiiv:i');
      _pState.waitSingle = 'kernel32'.getapi('WaitForSingleObject', 'ii:i');
      _pState.getExitCode = 'kernel32'.getapi('GetExitCodeProcess', 'iii:i');
      _pState.terminate = 'kernel32'.getapi('TerminateProcess', 'ii:i');
      _pState.closeHandle = 'kernel32'.getapi('CloseHandle', 'i:i');
      _pState.getLastError = 'kernel32'.getapi('GetLastError', ':i');
      _pState.getTick = 'kernel32'.getapi('GetTickCount', ':i');
      _pState.getTempPath = 'kernel32'.getapi('GetTempPathW', 'ii:i');
      _pState.getTempName = 'kernel32'.getapi('GetTempFileNameW', 'iiii:i');
      _pState.createFile = 'kernel32'.getapi('CreateFileW', 'iiiiiii:p');
      _pState.setFilePointer = 'kernel32'.getapi('SetFilePointer', 'iiii:i');
      _pState.deleteFile = 'kernel32'.getapi('DeleteFileW', 'i:i');
      _pState.createJob = 'kernel32'.getapi('CreateJobObjectA', 'ii:p');
      _pState.setJobInfo = 'kernel32'.getapi('SetInformationJobObject', 'iiii:i');
      _pState.assignJob = 'kernel32'.getapi('AssignProcessToJobObject', 'ii:i');
      _pState.terminateJob = 'kernel32'.getapi('TerminateJobObject', 'ii:i');
      _pState.resumeThread = 'kernel32'.getapi('ResumeThread', 'ii:i');
      _pState.connectNamedPipe = 'kernel32'.getapi('ConnectNamedPipe', 'ii:i');
      _pState.createNamedPipe = 'kernel32'.getapi('CreateNamedPipeW', 'iiiiiiii:p');
      _pState.getOverlapped = 'kernel32'.getapi('GetOverlappedResult', 'iiii:i');
      _pState.getCurrentPid = 'kernel32'.getapi('GetCurrentProcessId', ':i');
      // GetProcessId is NT 5.1+; legacy Windows still runs process.run.
      try
        _pState.getProcessId = 'kernel32'.getapi('GetProcessId', 'i:i');
      except
        _pState.getProcessId = nil;
      end try;
      _pState.sleepMs = 'kernel32'.getapi('Sleep', 'i:');
    else
      var lib = 'libc.so.6';
      if _pState.isMac then lib = 'libSystem.B.dylib'; end if;
      _pState.pipe = lib.getapi('pipe', 'p:i');
      _pState.fork = lib.getapi('fork', ':i');
      _pState.dup2 = lib.getapi('dup2', 'ii:i');
      _pState.closeFd = lib.getapi('close', 'i:i');
      _pState.execvp = lib.getapi('execvp', 'pp:i');
      _pState.waitpid = lib.getapi('waitpid', 'ipi:i');
      _pState.kill = lib.getapi('kill', 'ii:i');
      _pState.setpgid = lib.getapi('setpgid', 'iii:i');
      _pState.exitNow = lib.getapi('_exit', 'i:');
      _pState.fcntl = lib.getapi('fcntl', 'iii:i', variadic: 2);
      _pState.poll = lib.getapi('poll', 'iii:i');
      _pState.chdir = lib.getapi('chdir', 's:i');
      _pState.signal = lib.getapi('signal', 'ii:i');
      _pState.read = lib.getapi('read', 'ipi:i');
      _pState.write = lib.getapi('write', 'ipi:i');
      _pState.memcpy = lib.getapi('memcpy', 'ppn:p');
      _pState.getTime = lib.getapi('gettimeofday', 'ipi:i');
      if _pState.isMac then
        _pState.errno = lib.getapi('__error', ':p');
      else
        _pState.errno = lib.getapi('__errno_location', ':p');
      end if;
      try
        _pState.strerror = lib.getapi('strerror', 'i:s');
      except
        _pState.strerror = nil;
      end try;
    end if;
    _pState.bound = true;
    result = true;
  except
    var why = '' & @;
    if why.subpos('safe mode') >= 0 then
      raise 'process.run: native process execution is disabled in safe mode (' & why & ')';
    end if;
    raise 'process.run: an FFI-enabled build is required (' & why & ')';
  end try;
end fun;

fun _pByteAt(s, i)
  result = s[i * 0.5 + 0.1];
end fun;

fun _pBytesToString(buf, k)
  if k = 0 then result = ''; return; end if;
  if _pState.isUnicode then
    result = '';
    for i = 0 to k - 1 do result &= _pByteAt(buf, i).toChar(); end do;
  else
    result = buf.substr(0, k);
  end if;
end fun;

fun _pByteData(s)
  if not _pState.isUnicode then result = s; return; end if;
  var n = s.length();
  var b = 0.toChar().x(n);
  for i = 0 to n - 1 do b.fromByte(i, s.toByte(i)); end do;
  result = b;
end fun;

fun _pDwordAt(s, at)
  if _pState.isUnicode then
    result = (_pByteAt(s, at + 3) << 24) + (_pByteAt(s, at + 2) << 16) +
             (_pByteAt(s, at + 1) << 8) + _pByteAt(s, at);
  else
    result = (s.toByte(at + 3) << 24) + (s.toByte(at + 2) << 16) +
             (s.toByte(at + 1) << 8) + s.toByte(at);
  end if;
end fun;

fun _pDword(s)
  result = _pDwordAt(s, 0);
end fun;

fun _pPtrAt(s, at)
  result = 0;
  var m = 1;
  for i = 0 to _pState.ptrBytes - 1 do
    if _pState.isUnicode then
      result += _pByteAt(s, at + i) * m;
    else
      result += s.toByte(at + i) * m;
    end if;
    if i < _pState.ptrBytes - 1 then m *= 256; end if;
  end do;
end fun;

fun _pWrite32(buf, at, v)
  buf.fromByte(at, v bit and 0xff);
  buf.fromByte(at + 1, (v >> 8) bit and 0xff);
  buf.fromByte(at + 2, (v >> 16) bit and 0xff);
  buf.fromByte(at + 3, (v >> 24) bit and 0xff);
end fun;

fun _pWrite16(buf, at, v)
  buf.fromByte(at, v bit and 0xff);
  buf.fromByte(at + 1, (v >> 8) bit and 0xff);
end fun;

// Windows wide APIs take UTF-16LE with a terminating NUL. On an Ansi Fun
// build the source string is UTF-8, so decode it; on a Unicode build the
// string already holds UTF-16 code units and can be copied directly.
// Invalid or truncated sequences become U+FFFD instead of raising: a command
// name that cannot be encoded should fail in CreateProcessW, not in a helper.
fun _pUtf16(s)
  var n = s.length();
  var cap = n * 4 + 8;                 // bytes needed at most (ASCII: 2n + NUL)
  var buf = 0.toChar().x(cap);
  var o = 0;
  if _pState.isUnicode then
    for i = 0 to n - 1 do
      _pWrite16(buf, o, s.toByte(i));
      o += 2;
    end do;
  else
    var i = 0;
    while i < n do
      var b = s.toByte(i);
      var cp = 0;
      var need = 0;
      if b < 0x80 then
        cp = b; i += 1;
      elsif b >= 0xC2 and b <= 0xDF then
        cp = b bit and 0x1F; need = 1; i += 1;
      elsif b >= 0xE0 and b <= 0xEF then
        cp = b bit and 0x0F; need = 2; i += 1;
      elsif b >= 0xF0 and b <= 0xF4 then
        cp = b bit and 0x07; need = 3; i += 1;
      else
        cp = 0xFFFD; i += 1;
      end if;
      var ok = need > 0;
      var k = 0;
      while ok and k < need do
        if i >= n then
          ok = false;
        else
          var b2 = s.toByte(i);
          if b2 < 0x80 or b2 > 0xBF then
            ok = false;
          else
            cp = (cp << 6) bit or (b2 bit and 0x3F);
            i += 1; k += 1;
          end if;
        end if;
      end do;
      if (need > 0 and not ok) or cp > 0x10FFFF or
         (cp >= 0xD800 and cp <= 0xDFFF) then
        cp = 0xFFFD;
      end if;
      if cp < 0x10000 then
        _pWrite16(buf, o, cp);
        o += 2;
      else
        cp -= 0x10000;
        _pWrite16(buf, o, 0xD800 bit or (cp >> 10));
        _pWrite16(buf, o + 2, 0xDC00 bit or (cp bit and 0x3FF));
        o += 4;
      end if;
    end do;
  end if;
  _pWrite16(buf, o, 0);
  o += 2;
  result = _pBytesToString(buf, o);
end fun;

fun _pWritePtr(buf, at, v)
  var lo = v mod 4294967296;
  var hi = (v div 4294967296) mod 4294967296;
  _pWrite32(buf, at, lo);
  if _pState.ptrBytes = 8 then _pWrite32(buf, at + 4, hi); end if;
end fun;

fun _pErrnoValue()
  var errno = _pState.errno;
  var memcpy = _pState.memcpy;
  if errno = nil or memcpy = nil then result = -1; return; end if;
  var p = errno();
  if p = nil then result = -1; return; end if;
  var buf = 0.toChar().x(4);
  memcpy(buf.toNum(-1), p, 4);
  result = _pDword(buf);
end fun;

fun _pErrnoText(e)
  if e < 0 then result = ''; return; end if;
  var strerror = _pState.strerror;
  var s = '';
  if strerror <> nil then s = strerror(e); end if;
  if s = nil or s = '' then result = 'errno ' & e;
  else result = s & ' (' & e & ')'; end if;
end fun;

fun _pIsAgain(e)
  result = e = 4 or e = 11 or e = 35;
end fun;

fun _pStr(v, what)
  if v.type() = 0 then raise 'process: ' & what & ' is required'; end if;
  if v.type() <> 8 then raise 'process: ' & what & ' must be a string'; end if;
  if v.subpos(0.toChar()) >= 0 then raise 'process: ' & what & ' must not contain NUL'; end if;
  result = v;
end fun;

fun _pArgs(args)
  result = new [];
  if args = nil then return; end if;
  var n = 0;
  try
    n = args.@count();
  except
    raise 'process: args must be a list of strings';
  end try;
  for i = 0 to n - 1 do
    result.@add(_pStr(args[i], 'args[' & i & ']'));
  end do;
end fun;

fun _pOpt(opts, name)
  result = nil;
  if opts = nil then return; end if;
  try
    if opts.@has(name) then result = opts[name]; end if;
  except
    raise 'process: opts must be a set';
  end try;
end fun;

fun _pCheckOpts(opts)
  if opts = nil then return; end if;
  var bad = '';
  var listish = false;
  try
    opts.@each((v, k){
      if k = nil or k = '' then
        listish = true;
      elsif k <> 'stdin' and k <> 'cwd' and k <> 'timeout' and k <> 'output' and k <> 'tree' then
        bad = k;
      end if;
    });
  except
    raise 'process: opts must be a set';
  end try;
  if listish then raise 'process: opts must be a set'; end if;
  if bad <> '' then raise 'process: unknown option: ' & bad; end if;
  result = true;
end fun;

fun _pCheckStartOpts(opts)
  if opts = nil then return; end if;
  var bad = '';
  var listish = false;
  try
    opts.@each((v, k){
      if k = nil or k = '' then
        listish = true;
      elsif k <> 'stdin' and k <> 'cwd' and k <> 'tree' then
        bad = k;
      end if;
    });
  except
    raise 'process: opts must be a set';
  end try;
  if listish then raise 'process: opts must be a set'; end if;
  if bad <> '' then raise 'process: unknown option: ' & bad; end if;
  result = true;
end fun;

fun _pUnixPipe()
  var buf = 0.toChar().x(8);
  if _pState.pipe(buf.toNum(-1)) <> 0 then
    var e = _pErrnoValue();
    raise 'process: create pipe failed (' & _pErrnoText(e) & ')';
  end if;
  var fds = new [];
  fds.@add(_pDwordAt(buf, 0));
  fds.@add(_pDwordAt(buf, 4));
  result = fds;
end fun;

fun _pUnixClose(fd)
  if fd <> nil and fd >= 0 then _pState.closeFd(fd); end if;
  result = true;
end fun;

fun _pUnixCloseAll(fds)
  for fd in fds do _pUnixClose(fd); end do;
  result = true;
end fun;

fun _pUnixClosePair(pair)
  if pair <> nil then _pUnixClose(pair[0]); _pUnixClose(pair[1]); end if;
  result = true;
end fun;

fun _pUnixPipes()
  var a = new [];
  try
    a.@add(_pUnixPipe());
    a.@add(_pUnixPipe());
    a.@add(_pUnixPipe());
    a.@add(_pUnixPipe());
  except
    for p in a do _pUnixClosePair(p); end do;
    raise @;
  end try;
  result = a;
end fun;

fun _pUnixCloexec(fd)
  _pState.fcntl(fd, 2, 1);
  result = true;
end fun;

fun _pUnixNonblock(fd)
  var flags = 2048;
  if _pState.isMac then flags = 4; end if;
  _pState.fcntl(fd, 4, flags);
  result = true;
end fun;

fun _pUnixWriteErr(fd, e)
  var b = 0.toChar().x(4);
  _pWrite32(b, 0, e);
  _pState.write(fd, b.toNum(-1), 4);
  result = true;
end fun;

fun _pUnixArgv(name, args)
  var n = args.@count() + 1;
  var buf = 0.toChar().x((n + 1) * _pState.ptrBytes);
  _pWritePtr(buf, 0, name.toNum(-1));
  for i = 0 to args.@count() - 1 do
    _pWritePtr(buf, (i + 1) * _pState.ptrBytes, args[i].toNum(-1));
  end do;
  _pWritePtr(buf, n * _pState.ptrBytes, 0);
  result = buf;
end fun;

fun _pUnixStatus(status)
  result = new [exitCode: 0, signal: nil];
  if (status bit and 0x7f) = 0 then
    result.exitCode = ((status >> 8) bit and 0xff);
  else
    var sig = (status bit and 0x7f);
    result.exitCode = 0 - sig;
    result.signal = sig;
  end if;
end fun;

class _PUnix()
  var pid = 0;
  var inFd = -1;
  var outFd = -1;
  var errFd = -1;
  var inData = '';
  var inPos = 0;
  var outText = '';
  var errText = '';
  var outOpen = true;
  var errOpen = true;
  var exited = false;
  var status = 0;
  var timedOut = false;
  var waitErr = -1;
  var startMs = 0;
  var maxOut = 0;
  var outBytes = 0;
  var outputExceeded = false;
  var tree = false;
  var closeIn = false;

  fun appendCapped(s, isErr)
    if this.maxOut <= 0 then
      if isErr then this.errText &= s; else this.outText &= s; end if;
      return;
    end if;
    var n = _pByteData(s).length();
    if this.outBytes + n > this.maxOut then
      this.outputExceeded = true;
      return;
    end if;
    if isErr then this.errText &= s; else this.outText &= s; end if;
    this.outBytes += n;
  end fun;

  fun close()
    if this.inFd >= 0 then _pUnixClose(this.inFd); this.inFd = -1; end if;
    if this.outFd >= 0 then _pUnixClose(this.outFd); this.outFd = -1; end if;
    if this.errFd >= 0 then _pUnixClose(this.errFd); this.errFd = -1; end if;
    this.outOpen = false;
    this.errOpen = false;
  end fun;

  fun readChunk(fd)
    var read = _pState.read;
    var buf = 0.toChar().x(_P_CHUNK);
    loop
      var n = read(fd, buf.toNum(-1), _P_CHUNK);
      if n.type() = 0 then raise 'process: read failed'; end if;
      if n < 0 then
        var e = _pErrnoValue();
        if _pIsAgain(e) then return ''; end if;
        raise 'process: read failed (' & _pErrnoText(e) & ')';
      end if;
      if n = 0 then return nil; end if;
      result = _pBytesToString(buf, n);
      return;
    end loop;
  end fun;

  fun writeStdin(closeAtEnd)
    if this.inFd < 0 then return; end if;
    var write = _pState.write;
    while this.inPos < this.inData.length() do
      var part = _pByteData(this.inData.substr(this.inPos));
      var n = write(this.inFd, part.toNum(-1), part.length());
      if n.type() = 0 then raise 'process: write failed'; end if;
      if n < 0 then
        var e = _pErrnoValue();
        if _pIsAgain(e) then return; end if;
        if e = 32 then _pUnixClose(this.inFd); this.inFd = -1; return; end if;
        raise 'process: write failed (' & _pErrnoText(e) & ')';
      end if;
      if n = 0 then raise 'process: write failed'; end if;
      this.inPos += n;
    end do;
    if this.inPos >= this.inData.length() then
      this.inData = ''; this.inPos = 0;
    end if;
    if (closeAtEnd or this.closeIn) and this.inFd >= 0 then
      _pUnixClose(this.inFd);
      this.inFd = -1;
    end if;
  end fun;

  fun take(isErr, n)
    var s = this.outText;
    if isErr then s = this.errText; end if;
    var k = n;
    if k > s.length() then k = s.length(); end if;
    if k < 0 then k = 0; end if;
    result = s.substr(0, k);
    if isErr then this.errText = s.substr(k); else this.outText = s.substr(k); end if;
  end fun;

  fun readOut(n)
    if n.eq(nil) then n = _P_CHUNK; end if;
    if n < 0 then raise 'process: read size must be non-negative'; end if;
    if this.outText.length() = 0 and this.outOpen then this.pumpOnce(0); end if;
    result = this.take(false, n);
  end fun;

  fun readErr(n)
    if n.eq(nil) then n = _P_CHUNK; end if;
    if n < 0 then raise 'process: read size must be non-negative'; end if;
    if this.errText.length() = 0 and this.errOpen then this.pumpOnce(0); end if;
    result = this.take(true, n);
  end fun;

  fun pollFds()
    var buf = 0.toChar().x(24);
    for i = 0 to 2 do _pWrite32(buf, i * 8, -1); _pWrite32(buf, i * 8 + 4, 0); end do;
    if this.outOpen and this.outFd >= 0 then
      _pWrite32(buf, 0, this.outFd);
      _pWrite32(buf, 4, _P_POLLIN);
    end if;
    if this.errOpen and this.errFd >= 0 then
      _pWrite32(buf, 8, this.errFd);
      _pWrite32(buf, 12, _P_POLLIN);
    end if;
    result = buf;
  end fun;

  fun revents(buf, i)
    result = (_pDwordAt(buf, i * 8 + 4) >> 16) bit and 0xffff;
  end fun;

  // One non-blocking pump iteration for a streaming handle: flush pending
  // stdin, wait for readable stdout/stderr, read what is ready, and reap the
  // child if it has exited. Unlike pump(), this never closes stdin unless the
  // caller asked for it.
  fun pumpOnce(ms)
    this.writeStdin(false);
    var fds = this.pollFds();
    var n = _pState.poll(fds.toNum(-1), 3, ms);
    if n < 0 then
      var e = _pErrnoValue();
      if e <> 4 then raise 'process: poll failed (' & _pErrnoText(e) & ')'; end if;
    elsif n > 0 then
      if this.revents(fds, 0) <> 0 and this.outOpen then
        var so = this.readChunk(this.outFd);
        if so.type() = 0 then
          _pUnixClose(this.outFd); this.outFd = -1; this.outOpen = false;
        else
          this.appendCapped(so, false);
        end if;
      end if;
      if this.revents(fds, 1) <> 0 and this.errOpen then
        var se = this.readChunk(this.errFd);
        if se.type() = 0 then
          _pUnixClose(this.errFd); this.errFd = -1; this.errOpen = false;
        else
          this.appendCapped(se, true);
        end if;
      end if;
    end if;
    if not this.exited then
      var st = 0.toChar().x(4);
      var w = _pState.waitpid(this.pid, st.toNum(-1), 1);
      if w = this.pid then
        this.exited = true;
        this.status = _pDword(st);
      elsif w < 0 then
        var we = _pErrnoValue();
        if we <> 4 then this.waitErr = we; end if;
      end if;
    end if;
    result = n;
  end fun;

  fun terminate()
    if not this.exited then
      _pUnixKill(this.pid, this.tree);
      var st = 0.toChar().x(4);
      loop
        var w = _pState.waitpid(this.pid, st.toNum(-1), 0);
        if w = this.pid then
          this.status = _pDword(st); this.exited = true; exit;
        end if;
        var e = _pErrnoValue();
        if e <> 4 then this.waitErr = e; exit; end if;
      end loop;
    end if;
    this.close();
    result = true;
  end fun;

  fun pump(timeout)
    this.startMs = _pUnixNow();
    var idle = 0;
    try
      loop
        this.writeStdin(true);

        var left = _P_POLL_MS;
        if timeout <> nil and timeout > 0 then
          var used = _pUnixNow() - this.startMs;
          left = timeout - used;
          if left < 0 then left = 0; end if;
          if left > _P_POLL_MS then left = _P_POLL_MS; end if;
        end if;

        var fds = this.pollFds();
        var n = _pState.poll(fds.toNum(-1), 3, left);
        if n < 0 then
          var pe = _pErrnoValue();
          if pe <> 4 then raise 'process: poll failed (' & _pErrnoText(pe) & ')'; end if;
        elsif n > 0 then
          if this.revents(fds, 0) <> 0 and this.outOpen then
            var s = this.readChunk(this.outFd);
            if s.type() = 0 then
              _pUnixClose(this.outFd); this.outFd = -1; this.outOpen = false;
            else
              this.appendCapped(s, false);
            end if;
          end if;
          if this.revents(fds, 1) <> 0 and this.errOpen then
            var s = this.readChunk(this.errFd);
            if s.type() = 0 then
              _pUnixClose(this.errFd); this.errFd = -1; this.errOpen = false;
            else
              this.appendCapped(s, true);
            end if;
          end if;
        end if;

        if this.outputExceeded and not this.exited then
          // The cap is a hard stop, not just a buffer limit: kill the child so
          // it cannot keep producing output while we drain.
          _pUnixKill(this.pid, this.tree);
        end if;

        if not this.exited then
          var st = 0.toChar().x(4);
          var w = _pState.waitpid(this.pid, st.toNum(-1), 1);
          if w = this.pid then
            this.exited = true;
            this.status = _pDword(st);
          elsif w < 0 then
            var e = _pErrnoValue();
            if e <> 4 then this.waitErr = e; exit; end if;
          end if;
        end if;

        if timeout <> nil and timeout > 0 and not this.exited then
          if _pUnixNow() - this.startMs >= timeout then
            _pUnixKill(this.pid, this.tree);
            this.timedOut = true;
            exit;
          end if;
        end if;

        if this.exited and not this.outOpen and not this.errOpen then exit; end if;
        if this.exited then
          idle += 1;
          if idle > 3 and n <= 0 then exit; end if;
        else
          idle = 0;
        end if;
      end loop;

      if this.waitErr >= 0 then
        raise 'process: wait failed (' & _pErrnoText(this.waitErr) & ')';
      end if;

      if this.timedOut then
        var st = 0.toChar().x(4);
        loop
          var w = _pState.waitpid(this.pid, st.toNum(-1), 0);
          if w = this.pid then this.status = _pDword(st); this.exited = true; exit; end if;
          var e = _pErrnoValue();
          if e <> 4 then this.waitErr = e; exit; end if;
        end loop;
        if this.waitErr >= 0 then
          raise 'process: wait failed (' & _pErrnoText(this.waitErr) & ')';
        end if;
        var grace = 0;
        while grace < 100 and (this.outOpen or this.errOpen) do
          if this.outOpen then
            var so = this.readChunk(this.outFd);
            if so.type() = 0 then _pUnixClose(this.outFd); this.outFd = -1; this.outOpen = false;
            else this.appendCapped(so, false); end if;
          end if;
          if this.errOpen then
            var se = this.readChunk(this.errFd);
            if se.type() = 0 then _pUnixClose(this.errFd); this.errFd = -1; this.errOpen = false;
            else this.appendCapped(se, true); end if;
          end if;
          grace += 1;
        end do;
      end if;
    finally
      if not this.exited and this.waitErr < 0 then
        _pUnixKill(this.pid, this.tree);
        var st = 0.toChar().x(4);
        loop
          var w = _pState.waitpid(this.pid, st.toNum(-1), 0);
          if w = this.pid then exit; end if;
          var e = _pErrnoValue();
          if e <> 4 then exit; end if;
        end loop;
      end if;
      this.close();
    end try;
  end fun;

  fun result()
    var r = _pUnixStatus(this.status);
    result = new [
      ok: r.exitCode = 0 and not this.timedOut and not this.outputExceeded,
      exitCode: r.exitCode,
      signal: r.signal,
      timedOut: this.timedOut,
      outputExceeded: this.outputExceeded,
      tree: this.tree,
      stdout: this.outText,
      stderr: this.errText
    ];
  end fun;
end class;

fun _pUnixNow()
  var tv = 0.toChar().x(_pState.ptrBytes * 2);
  _pState.getTime(tv.toNum(-1), 0);
  result = _pPtrAt(tv, 0) * 1000 + _pPtrAt(tv, _pState.ptrBytes) div 1000;
end fun;

// With `tree`, the child leads its own process group and a negative pid
// signals the whole group. Without it, only the direct child is signalled.
fun _pUnixKill(pid, tree)
  if tree then _pState.kill(0 - pid, 9); else _pState.kill(pid, 9); end if;
end fun;

fun _pUnixSpawn(name, args, opts, timeout)
  var input = _pOpt(opts, 'stdin');
  if input = nil then input = ''; elsif input.type() <> 8 then raise 'process: stdin must be a string'; end if;
  var cwd = _pOpt(opts, 'cwd');
  if cwd <> nil and cwd.type() <> 8 then raise 'process: cwd must be a string'; end if;
  if cwd <> nil and cwd <> '' and cwd.subpos(0.toChar()) >= 0 then raise 'process: cwd must not contain NUL'; end if;
  var tree = _pOpt(opts, 'tree') = true;

  var ps = _pUnixPipes();
  var pin = ps[0];
  var pout = ps[1];
  var perr = ps[2];
  var perr2 = ps[3];
  // Child ends must stay inheritable and may legitimately be fd 0/1/2;
  // only the parent ends and the exec-error pipe need CLOEXEC.
  _pUnixCloexec(pin[1]); _pUnixCloexec(pout[0]); _pUnixCloexec(perr[0]);
  _pUnixCloexec(perr2[0]); _pUnixCloexec(perr2[1]);
  var argv = _pUnixArgv(name, args);
  var pid = _pState.fork();
  if pid < 0 then
    var e = _pErrnoValue();
    _pUnixCloseAll([pin[0], pin[1], pout[0], pout[1], perr[0], perr[1], perr2[0], perr2[1]]);
    raise 'process: fork failed (' & _pErrnoText(e) & ')';
  end if;

  if tree then _pState.setpgid(pid, pid); end if;

  if pid = 0 then
    _pUnixClose(pin[1]); _pUnixClose(pout[0]); _pUnixClose(perr[0]); _pUnixClose(perr2[0]);
    if tree then _pState.setpgid(0, 0); end if;
    var e = 0;
    if _pState.dup2(pin[0], 0) < 0 then e = _pErrnoValue(); _pUnixWriteErr(perr2[1], e); _pState.exitNow(127); end if;
    if _pState.dup2(pout[1], 1) < 0 then e = _pErrnoValue(); _pUnixWriteErr(perr2[1], e); _pState.exitNow(127); end if;
    if _pState.dup2(perr[1], 2) < 0 then e = _pErrnoValue(); _pUnixWriteErr(perr2[1], e); _pState.exitNow(127); end if;
    // Keep fds 0/1/2: a source fd may have been reused as a dup2 target.
    if pin[0] > 2 then _pUnixClose(pin[0]); end if;
    if pout[1] > 2 then _pUnixClose(pout[1]); end if;
    if perr[1] > 2 then _pUnixClose(perr[1]); end if;
    if cwd <> nil and cwd <> '' then
      if _pState.chdir(cwd) <> 0 then
        e = _pErrnoValue(); _pUnixWriteErr(perr2[1], e); _pState.exitNow(127);
      end if;
    end if;
    _pState.execvp(name, argv.toNum(-1));
    e = _pErrnoValue();
    _pUnixWriteErr(perr2[1], e);
    _pState.exitNow(127);
  end if;

  _pUnixClose(pin[0]); _pUnixClose(pout[1]); _pUnixClose(perr[1]); _pUnixClose(perr2[1]);
  var ebuf = 0.toChar().x(4);
  var en = -1;
  var start0 = _pUnixNow();
  var pfd = 0.toChar().x(8);
  _pWrite32(pfd, 0, perr2[0]);
  _pWrite32(pfd, 4, _P_POLLIN);
  loop
    var pt = -1;
    if timeout <> nil and timeout > 0 then
      pt = timeout - (_pUnixNow() - start0);
      if pt < 0 then pt = 0; end if;
    end if;
    var pr = _pState.poll(pfd.toNum(-1), 1, pt);
    if pr < 0 then
      var pe = _pErrnoValue();
      if pe = 4 then next; end if;
      _pUnixKill(pid, tree);
      _pUnixClose(perr2[0]); _pUnixClose(pin[1]); _pUnixClose(pout[0]); _pUnixClose(perr[0]);
      var st0 = 0.toChar().x(4);
      _pState.waitpid(pid, st0.toNum(-1), 0);
      raise 'process: start failed (' & name & '): ' & _pErrnoText(pe);
    elsif pr = 0 then
      _pUnixKill(pid, tree);
      var st1 = 0.toChar().x(4);
      _pState.waitpid(pid, st1.toNum(-1), 0);
      _pUnixClose(perr2[0]); _pUnixClose(pin[1]); _pUnixClose(pout[0]); _pUnixClose(perr[0]);
      raise 'process: start failed (' & name & '): timeout';
    end if;
    en = _pState.read(perr2[0], ebuf.toNum(-1), 4);
    if en >= 0 then exit; end if;
    var re = _pErrnoValue();
    if re = 4 or re = 11 or re = 35 then next; end if;
    _pUnixKill(pid, tree);
    _pUnixClose(perr2[0]); _pUnixClose(pin[1]); _pUnixClose(pout[0]); _pUnixClose(perr[0]);
    var st2 = 0.toChar().x(4);
    _pState.waitpid(pid, st2.toNum(-1), 0);
    raise 'process: start failed (' & name & '): ' & _pErrnoText(re);
  end loop;
  _pUnixClose(perr2[0]);
  if en > 0 then
    var e = _pDword(ebuf);
    _pUnixClose(pin[1]); _pUnixClose(pout[0]); _pUnixClose(perr[0]);
    var st = 0.toChar().x(4);
    _pState.waitpid(pid, st.toNum(-1), 0);
    raise 'process: start failed (' & name & '): ' & _pErrnoText(e);
  end if;

  _pUnixNonblock(pin[1]); _pUnixNonblock(pout[0]); _pUnixNonblock(perr[0]);
  var p = _PUnix();
  p.pid = pid;
  p.inFd = pin[1];
  p.outFd = pout[0];
  p.errFd = perr[0];
  p.inData = input;
  p.tree = tree;
  result = p;
end fun;

fun _pRunUnix(name, args, opts)
  var timeout = _pOpt(opts, 'timeout');
  if timeout = nil then timeout = 0; elsif timeout.type() <> 3 or timeout < 0 then raise 'process: timeout must be a non-negative integer'; end if;
  var output = _pOpt(opts, 'output');
  if output = nil then output = 0; elsif output.type() <> 3 or output < 0 then raise 'process: output must be a non-negative integer'; end if;
  var p = _pUnixSpawn(name, args, opts, timeout);
  p.maxOut = output;
  var oldSig = _pState.signal(13, 1);
  try
    p.pump(timeout);
    result = p.result();
  finally
    if oldSig >= 0 then _pState.signal(13, oldSig); end if;
  end try;
end fun;

fun _pWinErrText(e)
  result = 'error ' & e;
end fun;

fun _pWinSA()
  var n = 12;
  if _pState.ptrBytes = 8 then n = 24; end if;
  var b = 0.toChar().x(n);
  _pWrite32(b, 0, n);
  if _pState.ptrBytes = 8 then
    _pWrite32(b, 16, 1);
  else
    _pWrite32(b, 8, 1);
  end if;
  result = b;
end fun;

fun _pWinPipe()
  var sa = _pWinSA();
  var rb = 0.toChar().x(_pState.ptrBytes);
  var wb = 0.toChar().x(_pState.ptrBytes);
  var ok = _pState.createPipe(rb.toNum(-1), wb.toNum(-1), sa.toNum(-1), 0);
  if ok = 0 then
    raise 'process: create pipe failed (' & _pWinErrText(_pState.getLastError()) & ')';
  end if;
  var a = new [];
  a.@add(_pPtrAt(rb, 0));
  a.@add(_pPtrAt(wb, 0));
  result = a;
end fun;

fun _pWinClose(h)
  if h <> 0 and h <> -1 then _pState.closeHandle(h); end if;
  result = true;
end fun;

fun _pWinClosePair(pair)
  if pair <> nil then _pWinClose(pair[0]); _pWinClose(pair[1]); end if;
  result = true;
end fun;

fun _pWinPipes()
  var a = new [];
  try
    a.@add(_pWinPipe());
    a.@add(_pWinPipe());
  except
    for p in a do _pWinClosePair(p); end do;
    raise @;
  end try;
  result = a;
end fun;

fun _pOvSize()
  result = 20;                          // OVERLAPPED on 32-bit Windows
  if _pState.ptrBytes = 8 then result = 32; end if;
end fun;

// Windows anonymous pipes cannot be written without blocking, so streaming
// stdin uses an overlapped named pipe: the server end stays in the parent
// for writes, and the client end is inherited by the child as stdin.
fun _pWinPipeName()
  _pPipeSeq += 1;
  result = '\\.\pipe\fun-' & _pState.getCurrentPid() & '-' &
           _pState.getTick() & '-' & _pPipeSeq;
end fun;

fun _pWinNamedStdin()
  var nm = _pUtf16(_pWinPipeName());
  // PIPE_ACCESS_OUTBOUND | FILE_FLAG_OVERLAPPED, byte stream, one instance.
  var h = _pState.createNamedPipe(nm.toNum(-1), 0x40000002, 0, 1,
                                  65536, 65536, 0, 0);
  if h = nil or h = 0 or h < 0 then
    raise 'process: create pipe failed (' & _pWinErrText(_pState.getLastError()) & ')';
  end if;
  var sa = _pWinSA();
  var c = _pState.createFile(nm.toNum(-1), 0x80000000, 0, sa.toNum(-1), 3, 0, 0);
  if c = nil or c < 0 or c = 0xffffffff or c = 0 then
    var ce = _pState.getLastError();
    _pWinClose(h);
    raise 'process: create pipe failed (' & _pWinErrText(ce) & ')';
  end if;
  // The client end is already open, so the connect either succeeds at once
  // or completes as a pending overlapped operation.
  var ov = 0.toChar().x(_pOvSize());
  var got = 0.toChar().x(4);
  if _pState.connectNamedPipe(h, ov.toNum(-1)) = 0 then
    var e = _pState.getLastError();
    if e = 997 then
      if _pState.getOverlapped(h, ov.toNum(-1), got.toNum(-1), 1) = 0 then
        e = _pState.getLastError();
        _pWinClose(h); _pWinClose(c);
        raise 'process: connect pipe failed (' & _pWinErrText(e) & ')';
      end if;
    elsif e <> 535 then
      _pWinClose(h); _pWinClose(c);
      raise 'process: connect pipe failed (' & _pWinErrText(e) & ')';
    end if;
  end if;
  result = [h, c];
end fun;

fun _pWinGone(e)
  result = e = 109 or e = 232 or e = 233;
end fun;

fun _pWinNoInherit(h)
  if _pState.setHandleInfo(h, 1, 0) = 0 then
    raise 'process: set handle failed (' & _pWinErrText(_pState.getLastError()) & ')';
  end if;
  result = true;
end fun;

fun _pWinStartup(inH, outH, errH)
  var n = 68;
  if _pState.ptrBytes = 8 then n = 104; end if;
  var si = 0.toChar().x(n);
  _pWrite32(si, 0, n);
  var flagsAt = 44;
  var inAt = 56;
  var outAt = 60;
  var errAt = 64;
  if _pState.ptrBytes = 8 then
    flagsAt = 60;
    inAt = 80;
    outAt = 88;
    errAt = 96;
  end if;
  _pWrite32(si, flagsAt, 0x100);
  _pWritePtr(si, inAt, inH);
  _pWritePtr(si, outAt, outH);
  _pWritePtr(si, errAt, errH);
  result = si;
end fun;

fun _pWinProcInfo()
  var n = 16;
  if _pState.ptrBytes = 8 then n = 24; end if;
  result = 0.toChar().x(n);
end fun;

fun _pWinQuote(s)
  var need = false;
  if s = '' then need = true; end if;
  for i = 0 to s.length() - 1 do
    var c = s.substr(i, 1);
    if c = ' ' or c = 9.toChar() or c = '"' then need = true; end if;
  end do;
  if not need then result = s; return; end if;
  var out = '"';
  var bs = 0;
  for i = 0 to s.length() - 1 do
    var c = s.substr(i, 1);
    if c = 92.toChar() then
      bs += 1;
    elsif c = '"' then
      out &= 92.toChar().x(bs * 2 + 1) & c;
      bs = 0;
    else
      out &= 92.toChar().x(bs) & c;
      bs = 0;
    end if;
  end do;
  out &= 92.toChar().x(bs * 2) & '"';
  result = out;
end fun;

fun _pWinCmd(name, args)
  var c = _pWinQuote(name);
  for a in args do c &= ' ' & _pWinQuote(a); end do;
  result = c;
end fun;

// Windows anonymous pipes have no non-blocking write. Use a temporary file
// for stdin so large input cannot block the single-threaded pump.
fun _pWinStdinFile(input)
  var tp = 0.toChar().x(520);          // 260 UTF-16 code units (520 bytes)
  var n = _pState.getTempPath(260, tp.toNum(-1));
  if n = 0 or n >= 260 then
    raise 'process: temp path failed (' & _pWinErrText(_pState.getLastError()) & ')';
  end if;
  var fn = 0.toChar().x(520);          // 260 UTF-16 code units (520 bytes)
  var pfx = _pUtf16('fun');
  if _pState.getTempName(tp.toNum(-1), pfx.toNum(-1), 0, fn.toNum(-1)) = 0 then
    raise 'process: temp file failed (' & _pWinErrText(_pState.getLastError()) & ')';
  end if;
  var sa = _pWinSA();
  var h = _pState.createFile(fn.toNum(-1), 0xC0010000, 7, sa.toNum(-1), 3, 0x04000100, 0);
  if h = nil or h < 0 or h = 0xffffffff then
    var ce = _pState.getLastError();
    _pState.deleteFile(fn.toNum(-1));
    raise 'process: create temp file failed (' & _pWinErrText(ce) & ')';
  end if;
  var writeFile = _pState.writeFile;
  var pos = 0;
  while pos < input.length() do
    var part = _pByteData(input.substr(pos));
    var got = 0.toChar().x(4);
    var ok = writeFile(h, part.toNum(-1), part.length(), got.toNum(-1), nil);
    if ok = 0 then
      _pWinClose(h);
      raise 'process: write stdin failed (' & _pWinErrText(_pState.getLastError()) & ')';
    end if;
    var k = _pDword(got);
    if k = 0 then _pWinClose(h); raise 'process: write stdin failed'; end if;
    pos += k;
  end do;
  var sp = _pState.setFilePointer(h, 0, 0, 0);
  if sp = -1 or sp = 0xffffffff then
    _pWinClose(h);
    raise 'process: seek stdin failed (' & _pWinErrText(_pState.getLastError()) & ')';
  end if;
  result = h;
end fun;

// Put the child in a job with KILL_ON_JOB_CLOSE. The process is created
// suspended, so it cannot spawn anything before assignment. A refusal (for
// example a restrictive outer job) returns 0 and the caller falls back to
// terminating the direct process.
fun _pWinJob(hProcess)
  var job = _pState.createJob(0, 0);
  if job = nil or job = 0 then result = 0; return; end if;
  var n = 112;                          // JOBOBJECT_EXTENDED_LIMIT_INFORMATION
  if _pState.ptrBytes = 8 then n = 144; end if;
  var info = 0.toChar().x(n);
  _pWrite32(info, 16, 0x2000);          // LimitFlags: KILL_ON_JOB_CLOSE
  if _pState.setJobInfo(job, 9, info.toNum(-1), n) = 0 then
    _pWinClose(job);
    result = 0;
    return;
  end if;
  if _pState.assignJob(job, hProcess) = 0 then
    _pWinClose(job);
    result = 0;
    return;
  end if;
  result = job;
end fun;

class _PWin()
  var pid = 0;
  var hProcess = 0;
  var hThread = 0;
  var job = 0;
  var inH = 0;
  var outH = 0;
  var errH = 0;
  var inData = '';                      // pending stdin, raw bytes
  var inPos = 0;
  var inBuf = '';                       // buffer held by an overlapped write
  var inBusy = false;
  var ov = '';
  var closeIn = false;
  var tree = false;
  var outText = '';
  var errText = '';
  var outOpen = true;
  var errOpen = true;
  var exited = false;
  var exitCode = 0;
  var timedOut = false;
  var startMs = 0;
  var maxOut = 0;
  var outBytes = 0;
  var outputExceeded = false;

  fun appendCapped(s, isErr)
    if this.maxOut <= 0 then
      if isErr then this.errText &= s; else this.outText &= s; end if;
      return;
    end if;
    var n = _pByteData(s).length();
    if this.outBytes + n > this.maxOut then
      this.outputExceeded = true;
      return;
    end if;
    if isErr then this.errText &= s; else this.outText &= s; end if;
    this.outBytes += n;
  end fun;

  fun close()
    if this.inH <> 0 then _pWinClose(this.inH); this.inH = 0; end if;
    if this.outH <> 0 then _pWinClose(this.outH); this.outH = 0; end if;
    if this.errH <> 0 then _pWinClose(this.errH); this.errH = 0; end if;
    if this.hProcess <> 0 then _pWinClose(this.hProcess); this.hProcess = 0; end if;
    // KILL_ON_JOB_CLOSE takes any remaining descendants with it.
    if this.job <> 0 then _pWinClose(this.job); this.job = 0; end if;
    this.outOpen = false;
    this.errOpen = false;
  end fun;

  fun kill()
    if this.job <> 0 then
      _pState.terminateJob(this.job, 1);
    elsif this.hProcess <> 0 then
      _pState.terminate(this.hProcess, 1);
    end if;
  end fun;

  fun killTree(whole)
    if whole then
      this.kill();
    elsif this.hProcess <> 0 then
      _pState.terminate(this.hProcess, 1);
    end if;
    result = true;
  end fun;

  fun terminate()
    if not this.exited and this.hProcess <> 0 then
      this.kill();
      _pState.waitSingle(this.hProcess, 5000);
      var cb = 0.toChar().x(4);
      if _pState.getExitCode(this.hProcess, cb.toNum(-1)) <> 0 then
        this.exitCode = _pDword(cb);
      end if;
      this.exited = true;
    end if;
    this.close();
    result = true;
  end fun;

  // Flush buffered stdin. An overlapped named pipe lets the parent write
  // without ever blocking the single-threaded pump: a pending write is
  // picked up by the next call and the buffer stays in inBuf until then.
  fun writeStdin(closeAtEnd)
    if this.inH = 0 then
      if closeAtEnd or this.closeIn then
        this.inData = ''; this.inPos = 0;
      end if;
      return;
    end if;
    loop
      if this.inBusy then
        var done = 0.toChar().x(4);
        var rok = _pState.getOverlapped(this.inH, this.ov.toNum(-1), done.toNum(-1), 0);
        if rok = 0 then
          var re = _pState.getLastError();
          if re = 996 then return; end if;
          if _pWinGone(re) then
            this.inBusy = false; this.inBuf = '';
            this.inData = ''; this.inPos = 0;
            _pWinClose(this.inH); this.inH = 0;
            return;
          end if;
          raise 'process: write failed (' & _pWinErrText(re) & ')';
        end if;
        var rk = _pDword(done);
        this.inBusy = false;
        this.inBuf = '';
        if rk > 0 then this.inPos += rk; end if;
        if rk = 0 then return; end if;
      end if;

      if this.inPos >= this.inData.length() then
        this.inData = ''; this.inPos = 0;
        if closeAtEnd or this.closeIn then
          _pWinClose(this.inH); this.inH = 0;
        end if;
        return;
      end if;

      var rest = this.inData.substr(this.inPos);
      if rest.length() > 65536 then rest = rest.substr(0, 65536); end if;
      this.inBuf = rest;
      this.ov = 0.toChar().x(_pOvSize());
      var written = 0.toChar().x(4);
      var wok = _pState.writeFile(this.inH, this.inBuf.toNum(-1),
                                  this.inBuf.length(), written.toNum(-1),
                                  this.ov.toNum(-1));
      if wok = 0 then
        var we = _pState.getLastError();
        if we = 997 then this.inBusy = true; return; end if;
        if _pWinGone(we) then
          this.inBuf = ''; this.inData = ''; this.inPos = 0;
          _pWinClose(this.inH); this.inH = 0;
          return;
        end if;
        raise 'process: write failed (' & _pWinErrText(we) & ')';
      end if;
      var wk = _pDword(written);
      this.inBuf = '';
      if wk <= 0 then return; end if;
      this.inPos += wk;
      if wk < rest.length() then return; end if;
    end loop;
  end fun;

  fun readChunk(h)
    var avail = 0.toChar().x(4);
    var ok = _pState.peek(h, 0, 0, 0, avail.toNum(-1), 0);
    if ok = 0 then
      var e = _pState.getLastError();
      if e = 109 or e = 38 or e = 232 then return nil; end if;
      raise 'process: read failed (' & _pWinErrText(e) & ')';
    end if;
    var n = _pDword(avail);
    if n = 0 then return ''; end if;
    if n > _P_CHUNK then n = _P_CHUNK; end if;
    var buf = 0.toChar().x(n);
    var got = 0.toChar().x(4);
    var readFile = _pState.readFile;
    var ok2 = readFile(h, buf.toNum(-1), n, got.toNum(-1), nil);
    if ok2 = 0 then
      var e = _pState.getLastError();
      if e = 109 or e = 38 or e = 232 then return nil; end if;
      raise 'process: read failed (' & _pWinErrText(e) & ')';
    end if;
    var k = _pDword(got);
    if k = 0 then return nil; end if;
    result = _pBytesToString(buf, k);
  end fun;

  fun take(isErr, n)
    var s = this.outText;
    if isErr then s = this.errText; end if;
    var k = n;
    if k > s.length() then k = s.length(); end if;
    if k < 0 then k = 0; end if;
    result = s.substr(0, k);
    if isErr then this.errText = s.substr(k); else this.outText = s.substr(k); end if;
  end fun;

  fun readOut(n)
    if n.eq(nil) then n = _P_CHUNK; end if;
    if n < 0 then raise 'process: read size must be non-negative'; end if;
    if this.outText.length() = 0 and this.outOpen then this.pollOnce(0); end if;
    result = this.take(false, n);
  end fun;

  fun readErr(n)
    if n.eq(nil) then n = _P_CHUNK; end if;
    if n < 0 then raise 'process: read size must be non-negative'; end if;
    if this.errText.length() = 0 and this.errOpen then this.pollOnce(0); end if;
    result = this.take(true, n);
  end fun;

  fun driveOnce()
    this.writeStdin(false);
    if this.outOpen then
      var so = this.readChunk(this.outH);
      if so.type() = 0 then
        _pWinClose(this.outH); this.outH = 0; this.outOpen = false;
      elsif so <> '' then
        this.appendCapped(so, false);
      end if;
    end if;
    if this.errOpen then
      var se = this.readChunk(this.errH);
      if se.type() = 0 then
        _pWinClose(this.errH); this.errH = 0; this.errOpen = false;
      elsif se <> '' then
        this.appendCapped(se, true);
      end if;
    end if;
    if not this.exited then
      var w = _pState.waitSingle(this.hProcess, 0);
      if w = 0 then
        var cb = 0.toChar().x(4);
        if _pState.getExitCode(this.hProcess, cb.toNum(-1)) = 0 then
          raise 'process: wait failed (' & _pWinErrText(_pState.getLastError()) & ')';
        end if;
        this.exitCode = _pDword(cb);
        this.exited = true;
      elsif w <> 258 then
        raise 'process: wait failed (' & _pWinErrText(_pState.getLastError()) & ')';
      end if;
    end if;
    result = true;
  end fun;

  fun pollOnce(ms)
    var deadline = (_pState.getTick() + ms) bit and 0xffffffff;
    var before = 0;
    var after = 0;
    var remain = 0;
    loop
      before = this.outText.length() + this.errText.length();
      this.driveOnce();
      after = this.outText.length() + this.errText.length();
      if after > before or this.exited or ms <= 0 then
        result = true;
        return;
      end if;
      remain = (deadline - _pState.getTick()) bit and 0xffffffff;
      if remain > 0x7fffffff then remain = 0; end if;
      if remain = 0 then result = true; return; end if;
      if remain > 10 then remain = 10; end if;
      _pState.sleepMs(remain);
    end loop;
  end fun;

  fun pump(timeout)
    this.startMs = _pState.getTick();
    var idle = 0;
    try
      loop
        var progress = false;
        this.writeStdin(true);
        if this.outOpen then
          var so = this.readChunk(this.outH);
          if so.type() = 0 then
            _pWinClose(this.outH); this.outH = 0; this.outOpen = false;
          elsif so <> '' then
            this.appendCapped(so, false);
            progress = true;
          end if;
        end if;
        if this.errOpen then
          var se = this.readChunk(this.errH);
          if se.type() = 0 then
            _pWinClose(this.errH); this.errH = 0; this.errOpen = false;
          elsif se <> '' then
            this.appendCapped(se, true);
            progress = true;
          end if;
        end if;

        if this.outputExceeded and not this.exited then
          this.kill();
        end if;

        var w = _pState.waitSingle(this.hProcess, 0);
        if w = 0 then
          if not this.exited then
            var cb = 0.toChar().x(4);
            if _pState.getExitCode(this.hProcess, cb.toNum(-1)) = 0 then
              raise 'process: wait failed (' & _pWinErrText(_pState.getLastError()) & ')';
            end if;
            this.exitCode = _pDword(cb);
            this.exited = true;
          end if;
        elsif w <> 258 then
          raise 'process: wait failed (' & _pWinErrText(_pState.getLastError()) & ')';
        end if;

        if timeout <> nil and timeout > 0 and not this.exited then
          var elapsed = (_pState.getTick() - this.startMs) bit and 0xffffffff;
          if elapsed >= timeout then
            this.kill();
            this.timedOut = true;
            exit;
          end if;
        end if;

        if this.exited and not this.outOpen and not this.errOpen then exit; end if;
        if this.exited then
          if progress then
            idle = 0;
          else
            idle += 1;
            if idle > 3 then exit; end if;
          end if;
        else
          idle = 0;
          if not progress then
            w = _pState.waitSingle(this.hProcess, 10);
            if w = 0 then
              var cb2 = 0.toChar().x(4);
              if _pState.getExitCode(this.hProcess, cb2.toNum(-1)) = 0 then
                raise 'process: wait failed (' & _pWinErrText(_pState.getLastError()) & ')';
              end if;
              this.exitCode = _pDword(cb2);
              this.exited = true;
            elsif w <> 258 then
              raise 'process: wait failed (' & _pWinErrText(_pState.getLastError()) & ')';
            end if;
          end if;
        end if;
      end loop;

      if this.timedOut then
        _pState.waitSingle(this.hProcess, 5000);
        var cb = 0.toChar().x(4);
        if _pState.getExitCode(this.hProcess, cb.toNum(-1)) = 0 then
          raise 'process: wait failed (' & _pWinErrText(_pState.getLastError()) & ')';
        end if;
        this.exitCode = _pDword(cb);
        this.exited = true;
        var grace = 0;
        while grace < 100 and (this.outOpen or this.errOpen) do
          if this.outOpen then
            var so = this.readChunk(this.outH);
            if so.type() = 0 then _pWinClose(this.outH); this.outH = 0; this.outOpen = false;
            else this.appendCapped(so, false); end if;
          end if;
          if this.errOpen then
            var se = this.readChunk(this.errH);
            if se.type() = 0 then _pWinClose(this.errH); this.errH = 0; this.errOpen = false;
            else this.appendCapped(se, true); end if;
          end if;
          grace += 1;
        end do;
      end if;
    finally
      if not this.exited then
        this.kill();
        _pState.waitSingle(this.hProcess, 5000);
      end if;
      this.close();
    end try;
  end fun;

  fun result()
    result = new [
      ok: this.exitCode = 0 and not this.timedOut and not this.outputExceeded,
      exitCode: this.exitCode,
      signal: nil,
      timedOut: this.timedOut,
      outputExceeded: this.outputExceeded,
      tree: this.tree,
      stdout: this.outText,
      stderr: this.errText
    ];
  end fun;
end class;

// Streaming spawn: stdin is an overlapped named pipe so the single-threaded
// pump can write without blocking; stdout/stderr stay anonymous pipes.
fun _pWinSpawn(name, args, opts)
  var input = _pOpt(opts, 'stdin');
  if input = nil then input = ''; elsif input.type() <> 8 then raise 'process: stdin must be a string'; end if;
  var cwd = _pOpt(opts, 'cwd');
  if cwd <> nil and cwd.type() <> 8 then raise 'process: cwd must be a string'; end if;
  if cwd <> nil and cwd <> '' and cwd.subpos(0.toChar()) >= 0 then raise 'process: cwd must not contain NUL'; end if;
  var tree = _pOpt(opts, 'tree') = true;

  var sin = nil;
  var ps = nil;
  try
    sin = _pWinNamedStdin();
    ps = _pWinPipes();
  except
    if sin <> nil then _pWinClosePair(sin); end if;
    if ps <> nil then for p in ps do _pWinClosePair(p); end do; end if;
    raise @;
  end try;
  var pout = ps[0];
  var perr = ps[1];
  try
    _pWinNoInherit(pout[0]);
    _pWinNoInherit(perr[0]);
  except
    _pWinClosePair(sin); _pWinClosePair(pout); _pWinClosePair(perr);
    raise @;
  end try;

  var si = _pWinStartup(sin[1], pout[1], perr[1]);
  var pi = _pWinProcInfo();
  var cmd = _pUtf16(_pWinCmd(name, args));
  var cd = 0;
  var cdbuf = '';
  if cwd <> nil and cwd <> '' then
    cdbuf = _pUtf16(cwd);
    cd = cdbuf.toNum(-1);
  end if;
  // Start suspended so the child cannot run before the job is assigned; the
  // handle resumes it as soon as the streams are wired up.
  var ok = _pState.createProcess(0, cmd.toNum(-1), 0, 0, 1, 4, 0, cd,
                                 si.toNum(-1), pi.toNum(-1));
  if ok = 0 then
    var e = _pState.getLastError();
    _pWinClosePair(sin); _pWinClosePair(pout); _pWinClosePair(perr);
    raise 'process: start failed (' & name & '): ' & _pWinErrText(e);
  end if;

  var p = _PWin();
  p.hProcess = _pPtrAt(pi, 0);
  p.hThread = _pPtrAt(pi, _pState.ptrBytes);
  if _pState.getProcessId <> nil then
    p.pid = _pState.getProcessId(p.hProcess);
  end if;
  p.tree = tree;
  if tree then
    p.job = _pWinJob(p.hProcess);
    if p.job = 0 then p.tree = false; end if;
  end if;
  _pState.resumeThread(p.hThread);
  _pWinClose(p.hThread);
  p.hThread = 0;
  p.inH = sin[0];
  p.outH = pout[0];
  p.errH = perr[0];
  p.inData = _pByteData(input);
  _pWinClose(sin[1]); _pWinClose(pout[1]); _pWinClose(perr[1]);
  result = p;
end fun;

fun _pRunWin(name, args, opts)
  var input = _pOpt(opts, 'stdin');
  if input = nil then input = ''; elsif input.type() <> 8 then raise 'process: stdin must be a string'; end if;
  var cwd = _pOpt(opts, 'cwd');
  if cwd <> nil and cwd.type() <> 8 then raise 'process: cwd must be a string'; end if;
  if cwd <> nil and cwd <> '' and cwd.subpos(0.toChar()) >= 0 then raise 'process: cwd must not contain NUL'; end if;
  var timeout = _pOpt(opts, 'timeout');
  if timeout = nil then timeout = 0; elsif timeout.type() <> 3 or timeout < 0 then raise 'process: timeout must be a non-negative integer'; end if;
  var output = _pOpt(opts, 'output');
  if output = nil then output = 0; elsif output.type() <> 3 or output < 0 then raise 'process: output must be a non-negative integer'; end if;
  var tree = _pOpt(opts, 'tree') = true;

  var fin = _pWinStdinFile(input);
  var ps = nil;
  try
    ps = _pWinPipes();
  except
    _pWinClose(fin);
    raise @;
  end try;
  var pout = ps[0];
  var perr = ps[1];
  try
    _pWinNoInherit(pout[0]);
    _pWinNoInherit(perr[0]);
  except
    _pWinClose(fin);
    _pWinClosePair(pout);
    _pWinClosePair(perr);
    raise @;
  end try;

  var si = _pWinStartup(fin, pout[1], perr[1]);
  var pi = _pWinProcInfo();
  var cmd = _pUtf16(_pWinCmd(name, args));
  var cd = 0;
  var cdbuf = '';
  if cwd <> nil and cwd <> '' then
    cdbuf = _pUtf16(cwd);
    cd = cdbuf.toNum(-1);
  end if;
  // CREATE_SUSPENDED keeps the child from spawning before the job is assigned.
  var flags = 0;
  if tree then flags = 4; end if;
  var ok = _pState.createProcess(0, cmd.toNum(-1), 0, 0, 1, flags, 0, cd,
                                 si.toNum(-1), pi.toNum(-1));
  if ok = 0 then
    var e = _pState.getLastError();
    _pWinClose(fin);
    _pWinClose(pout[0]); _pWinClose(pout[1]);
    _pWinClose(perr[0]); _pWinClose(perr[1]);
    raise 'process: start failed (' & name & '): ' & _pWinErrText(e);
  end if;

  var p = _PWin();
  p.hProcess = _pPtrAt(pi, 0);
  p.hThread = _pPtrAt(pi, _pState.ptrBytes);
  p.tree = tree;
  if tree then
    p.job = _pWinJob(p.hProcess);
    if p.job = 0 then p.tree = false; end if;
  end if;
  if tree then _pState.resumeThread(p.hThread); end if;
  _pWinClose(p.hThread);
  p.hThread = 0;
  p.outH = pout[0];
  p.errH = perr[0];
  p.maxOut = output;
  _pWinClose(fin); _pWinClose(pout[1]); _pWinClose(perr[1]);
  p.pump(timeout);
  result = p.result();
end fun;

// Streaming handle returned by process.start. It owns the child's three
// pipes. Calls are not thread-safe; one Fun thread must drive the handle.
class _PHandle()
  var p = nil;
  var closed = false;

  fun pid()
    result = this.p.pid;
  end fun;

  fun write(s)
    if this.closed then raise 'process: handle is closed'; end if;
    if s.eq(nil) then s = ''; end if;
    if s.type() <> 8 then raise 'process: write must be a string'; end if;
    if _pState.isWindows then
      if this.p.inH = 0 or this.p.closeIn then raise 'process: stdin is closed'; end if;
      this.p.inData &= _pByteData(s);
      this.p.writeStdin(false);
      result = s.length();
      return;
    end if;
    if this.p.inFd < 0 or this.p.closeIn then raise 'process: stdin is closed'; end if;
    var old = _pState.signal(13, 1);
    try
      this.p.inData &= s;
      this.p.writeStdin(false);
    finally
      if old >= 0 then _pState.signal(13, old); end if;
    end try;
    result = s.length();
  end fun;

  fun closeStdin()
    if this.closed then return; end if;
    if this.p.closeIn then result = true; return; end if;
    this.p.closeIn = true;
    if _pState.isWindows then
      this.p.writeStdin(false);
      result = true;
      return;
    end if;
    var old = _pState.signal(13, 1);
    try
      this.p.writeStdin(false);
    finally
      if old >= 0 then _pState.signal(13, old); end if;
    end try;
    result = true;
  end fun;

  fun read(n)
    if this.closed then raise 'process: handle is closed'; end if;
    result = this.p.readOut(n);
  end fun;

  fun readErr(n)
    if this.closed then raise 'process: handle is closed'; end if;
    result = this.p.readErr(n);
  end fun;

  fun poll(ms)
    if this.closed then raise 'process: handle is closed'; end if;
    if ms.eq(nil) then ms = 0; end if;
    if ms.type() <> 3 or ms < 0 then
      raise 'process: poll timeout must be a non-negative integer';
    end if;
    var waitMs = ms;
    if this.p.outText.length() > 0 or this.p.errText.length() > 0 or this.p.exited then
      waitMs = 0;
    end if;
    this.p.pumpOnce(waitMs);
    result = new [
      stdout: this.p.outText.length() > 0,
      stderr: this.p.errText.length() > 0,
      exited: this.p.exited
    ];
  end fun;

  fun wait(timeout)
    if this.closed then raise 'process: handle is closed'; end if;
    if timeout.eq(nil) then timeout = 0; end if;
    if timeout.type() <> 3 or timeout < 0 then
      raise 'process: timeout must be a non-negative integer';
    end if;
    this.p.pump(timeout);
    result = this.p.result();
  end fun;

  fun kill(tree)
    if this.closed then return; end if;
    var whole = this.p.tree;
    if tree.eq(false) then whole = false; end if;
    if _pState.isWindows then
      if not this.p.exited then this.p.killTree(whole); end if;
    else
      if not this.p.exited then _pUnixKill(this.p.pid, whole); end if;
    end if;
    result = true;
  end fun;

  fun close()
    if this.closed then return; end if;
    this.p.terminate();
    this.closed = true;
    result = true;
  end fun;
end class;

class _ProcessApi()
  // Streaming stdio for interactive children. Unix uses non-blocking pipes;
  // Windows uses an overlapped named pipe for stdin so the single-threaded
  // handle can write without blocking.
  fun start(name, args, opts)
    name = _pStr(name, 'name');
    if name = '' then raise 'process: name is required'; end if;
    args = _pArgs(args);
    _pCheckStartOpts(opts);
    _pBind();
    if _pState.isWindows then
      var hw = _PHandle();
      hw.p = _pWinSpawn(name, args, opts);
      result = hw;
      return;
    end if;
    var h = _PHandle();
    h.p = _pUnixSpawn(name, args, opts, nil);
    result = h;
  end fun;

  fun run(name, args, opts)
    name = _pStr(name, 'name');
    if name = '' then raise 'process: name is required'; end if;
    args = _pArgs(args);
    _pCheckOpts(opts);
    _pBind();
    if _pState.isWindows then
      result = _pRunWin(name, args, opts);
    else
      result = _pRunUnix(name, args, opts);
    end if;
  end fun;
end class;

var process = _ProcessApi();
