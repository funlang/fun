// lib-jit: NewJit dispatch (#!c -> TCC, #!asm -> host assembly backend).
// The C path needs libtcc.* next to funcmd; the asm path runs only on
// x86_64/i386 and aarch64 hosts.
use 'fun/lib/lib-jit.fun';

var jit = NewJit(`#!C ii:i
  int sum(int n) { long long s = 0; for (int i = 1; i <= n; i++) s += i; return (int)s; }
`);
?. jit.call(100);
?. jit.call(1000);
jit.del();

var jit2 = NewJit(`#!C ic:i
  int sum2(int n, int (*t)(int, int)) { long long s = 0; for (int i = 1; i <= n; i++) s += t(i, 2); return (int)s; }
`);
fun dbl(x, y)
  result = x * y;
end fun;
?. jit2.call(5, dbl.@toCallback(nil, 'ii:C', true));
jit2.del();

fun inc1(a)
  result = a + 1;
end fun;

// Host assembly dispatch: Run and call must forward arguments.
if 'host'.arg().getJson(fd: true).cpu = 'arch64' and (_asm_linux or _asm_macos) then
  var jit3 = NewJit(`#!asm i:i
add x0, x0, x0
ret
`);
  if jit3.Run(21) <> 42 then raise 'lib-jit: a64 asm Run failed'; end if;
  if jit3.call(21) <> 42 then raise 'lib-jit: a64 asm call failed'; end if;
  jit3.Delete();

  var jit4 = NewJit(`#!asm i:i
mov x9, <cb>
br x9
`, 'i:i', [cb: inc1.@toCallback(nil, 'i:i', true)]);
  if jit4.Run(41) <> 42 then raise 'lib-jit: a64 callback failed'; end if;
  jit4.Delete();

  var jit5 = NewJit(`#!hex i:i
0000008B
`);
  if jit5.Run(21) <> 42 then raise 'lib-jit: a64 hex failed'; end if;
  jit5.Delete();
elsif 'host'.arg().getJson(fd: true).cpu = 'x86_64' and _asm_linux then
  var jit3 = NewJit(`#!asm i:i
mov rax, rdi
add rax, rax
ret
`);
  if jit3.Run(21) <> 42 then raise 'lib-jit: x86 asm Run failed'; end if;
  if jit3.call(21) <> 42 then raise 'lib-jit: x86 asm call failed'; end if;
  jit3.Delete();
end if;

? 'ok';
