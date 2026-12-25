// process: child execution, stdio capture, exit status and timeout.
use 'fun/lib/process.fun';

var host = 'host'.arg().getJson(fd: true);
var win = host.os = 'windows';

fun check(r)
  result = r.ok = true and r.exitCode = 0 and r.signal = nil and r.timedOut = false;
end fun;

// basic stdout
var r;
if win then
  r = process.run('cmd.exe', ['/d', '/c', 'echo hello']);
else
  r = process.run('/bin/sh', ['-c', 'echo hello']);
end if;
?. check(r);
?. r.stdout.subpos('hello') >= 0;
?. r.stderr = '';

// arguments containing spaces
if win then
  r = process.run('cmd.exe', ['/d', '/c', 'echo a b']);
else
  r = process.run('/bin/sh', ['-c', 'printf "%s" "a b"']);
end if;
?. r.ok;
?. r.stdout.subpos('a b') >= 0;

// cwd
if win then
  r = process.run('cmd.exe', ['/d', '/c', 'cd'], [cwd: 'C:\']);
  ?. r.ok;
  ?. r.stdout.subpos('C:') >= 0;
else
  r = process.run('/bin/pwd', [], [cwd: '/tmp']);
  ?. r.ok;
  ?. r.stdout.subpos('/tmp') >= 0;
end if;

// non-zero exit
if win then
  r = process.run('cmd.exe', ['/d', '/c', 'exit 7']);
else
  r = process.run('/bin/sh', ['-c', 'exit 7']);
end if;
?. r.ok = false;
?. r.exitCode = 7;
?. r.timedOut = false;

// stderr
if win then
  r = process.run('cmd.exe', ['/d', '/c', 'echo out & echo err 1>&2']);
else
  r = process.run('/bin/sh', ['-c', 'echo out; echo err >&2']);
end if;
?. r.ok = true;
?. r.stdout.subpos('out') >= 0;
?. r.stderr.subpos('err') >= 0;
?. r.stdout.subpos('err') < 0;

// stdin
if win then
  r = process.run('findstr.exe', ['.'], [stdin: 'abc' + 13.toChar() + 10.toChar()]);
else
  r = process.run('/bin/sh', ['-c', 'cat'], [stdin: 'abc']);
end if;
?. r.ok = true;
?. r.stdout.subpos('abc') >= 0;

// large stdin
if win then
  var line = 'x'.x(50) & 13.toChar() & 10.toChar();
  var big = line.x(2000);
  r = process.run('findstr.exe', ['.'], [stdin: big, timeout: 5000]);
  ?. r.ok;
  ?. r.stdout.length() > 90000;
else
  var big = 'x'.x(200000);
  r = process.run('/bin/cat', [], [stdin: big, timeout: 5000]);
  ?. r.ok;
  ?. r.stdout.length() = 200000;
end if;

// empty stdin
if not win then
  r = process.run('/bin/sh', ['-c', 'cat'], [stdin: '']);
  ?. r.ok;
  ?. r.stdout = '';
else
  ?. true;
  ?. true;
end if;

// binary bytes
if not win then
  r = process.run('/bin/sh', ['-c', 'printf "A\\001B"']);
  ?. r.ok;
  ?. r.stdout.length() = 3;
  ?. r.stdout.toByte(1) = 1;
else
  ?. true;
  ?. true;
  ?. true;
end if;

// missing command raises a start error
var bad = false;
try
  process.run('__fun_no_such_command__', []);
except
  bad = ('' & @).subpos('process: start failed') >= 0;
end try;
?. bad;

// streaming stdio (both backends; Windows writes through an overlapped
// named pipe and echoes the first stdin line with an explicit flush)
if win then
  var echoCmd = ['-NoProfile', '-NonInteractive', '-Command',
                 '[Console]::Out.WriteLine([Console]::In.ReadLine()); [Console]::Out.Flush()'];
  var h = process.start('powershell.exe', echoCmd, [tree: true]);
  ?. h.pid() > 0;
  ?. h.write('hi' & 13.toChar() & 10.toChar()) = 4;
  var got = '';
  var n = 0;
  while n < 100 and got.subpos('hi') < 0 do
    var ev = h.poll(100);
    if ev.stdout then got &= h.read(16); end if;
    n += 1;
  end do;
  ?. got.subpos('hi') >= 0;
  ?. h.closeStdin();
  var sr = h.wait(3000);
  ?. sr.ok;
  ?. sr.exitCode = 0;
  ?. sr.timedOut = false;
  ?. h.close();

  var h2 = process.start('powershell.exe', echoCmd, [stdin: 'abc' & 13.toChar() & 10.toChar()]);
  ?. h2.wait(5000).stdout.subpos('abc') >= 0;
  var h3 = process.start('powershell.exe', echoCmd);
  ?. h3.read(4) = '';
  ?. h3.closeStdin();
  ?. h3.poll(5000).exited;
  ?. h3.wait(2000).ok;
  bad = false;
  try
    h3.write('x');
  except
    bad = ('' & @).subpos('stdin is closed') >= 0;
  end try;
  ?. bad;
  ?. h3.close();

  var h4 = process.start('cmd.exe', ['/d', '/c', 'ping -n 30 127.0.0.1']);
  ?. h4.kill();
  var kr = h4.wait(2000);
  ?. kr.ok = false;
  ?. kr.signal = nil;
  ?. kr.timedOut = false;
  ?. h4.close();

  bad = false;
  try
    process.start('__fun_no_such_command__', []);
  except
    bad = ('' & @).subpos('start failed') >= 0;
  end try;
  ?. bad;
  bad = false;
  try
    process.start('cmd.exe', [], [timeout: 1]);
  except
    bad = ('' & @).subpos('unknown option') >= 0;
  end try;
  ?. bad;

  var h5 = process.start('cmd.exe', ['/d', '/c', 'echo e 1>&2 & echo o']);
  h5.closeStdin();
  var er = h5.wait(2000);
  ?. er.stderr.subpos('e') >= 0;
  ?. er.stdout.subpos('o') >= 0;
  ?. h5.close();
else
  var h = process.start('/bin/cat', [], [tree: true]);
  ?. h.pid() > 0;
  ?. h.write('hi' & 10.toChar()) = 3;
  var got = '';
  var n = 0;
  while n < 20 and got.length() < 3 do
    var ev = h.poll(100);
    if ev.stdout then got &= h.read(16); end if;
    n += 1;
  end do;
  ?. got = 'hi' & 10.toChar();
  ?. h.closeStdin();
  var sr = h.wait(2000);
  ?. sr.ok;
  ?. sr.exitCode = 0;
  ?. sr.timedOut = false;
  ?. h.close();

  var h2 = process.start('/bin/cat', [], [stdin: 'abc']);
  ?. h2.wait(2000).stdout = 'abc';
  var h3 = process.start('/bin/cat', []);
  ?. h3.read(4) = '';
  ?. h3.closeStdin();
  ?. h3.poll(2000).exited;
  ?. h3.wait(1000).ok;
  bad = false;
  try
    h3.write('x');
  except
    bad = ('' & @).subpos('stdin is closed') >= 0;
  end try;
  ?. bad;
  ?. h3.close();

  var h4 = process.start('/bin/sleep', ['10']);
  ?. h4.kill();
  var kr = h4.wait(2000);
  ?. kr.ok = false;
  ?. kr.signal = 9;
  ?. kr.timedOut = false;
  ?. h4.close();

  bad = false;
  try
    process.start('__fun_no_such_command__', []);
  except
    bad = ('' & @).subpos('start failed') >= 0;
  end try;
  ?. bad;
  bad = false;
  try
    process.start('/bin/echo', [], [timeout: 1]);
  except
    bad = ('' & @).subpos('unknown option') >= 0;
  end try;
  ?. bad;

  var h5 = process.start('/bin/sh', ['-c', 'echo e 1>&2; echo o']);
  h5.closeStdin();
  var er = h5.wait(2000);
  ?. er.stderr.subpos('e') >= 0;
  ?. er.stdout.subpos('o') >= 0;
  ?. h5.close();
end if;

// Windows wide command lines: UTF-8 input becomes UTF-16LE plus NUL.
_pHost();
if not _pState.isUnicode then
  var w = _pUtf16('a');
  ?. w.length() = 4;
  ?. w.toByte(0) = 0x61;
  ?. w.toByte(1) = 0;
  ?. w.toByte(2) = 0;
  ?. w.toByte(3) = 0;

  w = _pUtf16('中');                  // U+4E2D
  ?. w.length() = 4;
  ?. w.toByte(0) = 0x2D;
  ?. w.toByte(1) = 0x4E;

  w = _pUtf16('\xF0\x9F\x98\x80'.escape());   // U+1F600 -> D83D DE00
  ?. w.length() = 6;
  ?. w.toByte(0) = 0x3D;
  ?. w.toByte(1) = 0xD8;
  ?. w.toByte(2) = 0x00;
  ?. w.toByte(3) = 0xDE;

  var raw = 0.toChar().x(3);                 // invalid byte -> U+FFFD
  raw.fromByte(0, 0x61);
  raw.fromByte(1, 0xFF);
  raw.fromByte(2, 0x62);
  w = _pUtf16(raw);
  ?. w.length() = 8;
  ?. w.toByte(2) = 0xFD;
  ?. w.toByte(3) = 0xFF;
else
  ?. true; ?. true; ?. true; ?. true;
  ?. true; ?. true; ?. true; ?. true;
  ?. true; ?. true; ?. true; ?. true;
  ?. true; ?. true; ?. true; ?. true;
end if;

// a failed start does not break the next run
if win then
  r = process.run('cmd.exe', ['/d', '/c', 'echo ok']);
else
  r = process.run('/bin/echo', ['ok']);
end if;
?. r.ok;

// timeout
if win then
  r = process.run('ping.exe', ['-n', '6', '127.0.0.1'], [timeout: 300]);
else
  r = process.run('/bin/sh', ['-c', 'sleep 5'], [timeout: 300]);
end if;
?. r.ok = false;
?. r.timedOut = true;

// partial output survives a timeout
if win then
  ?. true;
  ?. true;
else
  r = process.run('/bin/sh', ['-c', 'printf before; sleep 5'], [timeout: 300]);
  ?. r.timedOut;
  ?. r.stdout = 'before';
end if;

// tree:true terminates descendants on timeout
if win then
  r = process.run('cmd.exe', ['/d', '/c', 'echo tree'], [tree: true]);
  ?. r.ok;
  ?. r.stdout.subpos('tree') >= 0;
  ?. r.timedOut = false;
  ?. true;
else
  var treeFile = '/tmp/fun-tree-test.txt';
  process.run('/bin/sh', ['-c', 'rm -f ' & treeFile]);
  r = process.run('/bin/sh',
                  ['-c', '(sleep 1; echo late > ' & treeFile & ') & wait'],
                  [timeout: 300, tree: true]);
  ?. r.ok = false;
  ?. r.timedOut;
  process.run('/bin/sleep', ['1.4']);
  var late = false;
  try treeFile.load(); late = true; except end try;
  ?. late = false;
  ?. r.tree;
  process.run('/bin/sh', ['-c', 'rm -f ' & treeFile]);
end if;

// large output crosses the pipe buffer
if win then
  r = process.run('cmd.exe', ['/d', '/c', 'for /L %i in (1,1,20000) do @echo x']);
  ?. r.ok;
  ?. r.stdout.length() > 10000;
else
  r = process.run('/bin/dd', ['if=/dev/zero', 'bs=1024', 'count=200']);
  ?. r.ok;
  ?. r.stdout.length() = 204800;
end if;

// signal exit on Unix
if not win then
  r = process.run('/bin/sh', ['-c', 'kill -TERM $$']);
  ?. r.ok = false;
  ?. r.exitCode = -15;
  ?. r.signal = 15;
else
  ?. true;
  ?. true;
  ?. true;
end if;

// nil args are accepted
if win then
  ?. true;
else
  r = process.run('/usr/bin/true', nil);
  ?. r.ok;
end if;

// unknown options are rejected
bad = false;
try
  process.run('x', [], [timout: 1]);
except
  bad = ('' & @).subpos('unknown option') >= 0;
end try;
?. bad;

// output cap stops a runaway producer
if win then
  r = process.run('cmd.exe', ['/d', '/c', 'for /L %i in (1,1,20000) do @echo x'],
                  [output: 1024]);
else
  r = process.run('/bin/dd', ['if=/dev/zero', 'bs=1024', 'count=200'],
                  [output: 1024]);
end if;
?. r.ok = false;
?. r.outputExceeded;
?. r.stdout.length() <= 1024;

// output cap does not affect results below the limit
if win then
  r = process.run('cmd.exe', ['/d', '/c', 'echo ok'], [output: 1024]);
else
  r = process.run('/bin/echo', ['ok'], [output: 1024]);
end if;
?. r.ok;
?. r.outputExceeded = false;
?. r.stdout.length() < 1024;

// invalid output option
bad = false;
try
  process.run('x', [], [output: -1]);
except
  bad = ('' & @).subpos('output must be') >= 0;
end try;
?. bad;
