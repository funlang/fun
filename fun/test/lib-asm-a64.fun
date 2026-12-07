// lib-asm-a64 on Linux: pure text -> machine-code encodings of the aarch64
// backend, plus (on an aarch64 host) one live JIT call to prove the mmap path
// and the icache flush work.
//
// The encoder is host-independent string/number work, so the snapshot is
// generated on any host (the CI host is x86_64); only the final "exec" line
// depends on the cpu and reads "skip" off aarch64. Host-dependent: needs the
// FFI/mmaps that lib-asm itself needs.
//
// AArch64 byte encodings here were cross-checked against the keystone/gas
// assembler for the same instructions (fun/test/tools/asm-a64-diff.sh re-runs
// the differential with Apple as/otool on macOS or a gcc-aarch64-linux-gnu
// toolchain on Linux).
use 'fun/lib/lib-asm-a64.fun';

var cpu = 'host'.arg().getJson(fd: true).cpu;

// Compile one `#!asm` body and print its hex. A direct AssemblyA64 instance is
// used so this runs on any host: Load() (the only arch-gated entry) is never
// called here.
var enc = AssemblyA64('i:i', '', nil);
fun show(name, body)
  ?. name & ': ' & enc.Compile(body);
end fun;

show('addsub_imm', `#!asm
add x0, x1, #1
add x2, x3, #4096
sub x4, x5, #8
subs x6, x7, #16
cmp x8, #7
`);

show('addsub_boundary', `#!asm
add x0, x1, #4095
sub x2, x3, #4095
adds x4, x5, #4095
subs x6, x7, #4095
`);

show('addsub_reg', `#!asm
add x0, x1, x2
add x3, x4, x5, lsl #3
subs x6, x7, x8
neg x9, x10
cmp x11, x12
`);

show('cmn', `#!asm
cmn x0, #1
cmn w3, #7
`);

show('logic_reg', `#!asm
and x0, x1, x2
orr x3, x4, x5
eor x6, x7, x8
ands x9, x10, x11
tst x12, x13
mvn x14, x15
`);

show('logic_imm', `#!asm
and x0, x0, #0xff
orr x1, x1, #0xf
eor x2, x2, #0xff00
ands x3, x3, #0xffff
orr w4, w4, #0xf0
and w7, w7, #1
and x5, x5, #0xffff0000
orr x6, xzr, #0xffffffff
`);

show('movwide', `#!asm
movz x0, #0x1234
movz x1, #0x1234, lsl #16
movk x2, #0xabcd, lsl #48
movn x3, #0xff
movk w4, #0x1234, lsl #16
`);

show('mov_reg', `#!asm
mov x0, x1
mov w2, w3
mov x4, sp
mov sp, x5
mov w6, wsp
mov wsp, w0
`);

show('mov_imm', `#!asm
mov x0, #0
mov x1, #0xffff
mov x2, #0x10000
mov x3, #0xff00ff00
mov x4, #0x12345678
mov x5, #0xffffffff
mov x8, #0xdeadbeefcafeba
mov w6, #0xffffff00
`);

show('csel', `#!asm
csel x0, x1, x2, eq
csel x3, x4, x5, gt
csel w6, w7, w8, lt
csel x0, x1, x2, ne
csel x0, x1, x2, hi
`);

show('loadstore', `#!asm
ldr x0, [x1]
ldr x0, [x1, #8]
str w0, [x1, #4]
ldrb w0, [x1, #3]
strb w0, [x1, #2]!
ldr x1, [x1], #8
ldr x2, [x3, x4, lsl #3]
ldr x5, [x1, x2]
ldr w6, [x1, x2, lsl #2]
ldrb w7, [x1, x2, lsl #0]
`);

show('sp_loadstore', `#!asm
ldr x0, [sp, #16]
str w2, [sp, #12]
ldrb w1, [sp]
strh w3, [sp, #6]
`);

show('pair', `#!asm
stp x29, x30, [sp, #-16]!
ldp x29, x30, [sp], #16
stp x0, x1, [x2, #16]
ldp w0, w1, [sp]
`);

show('branch', `#!asm
mov x1, x0
mov x0, #0
loop:
add x0, x0, x1
subs x1, x1, #1
b.ne loop
ret
`);

show('branch0', `#!asm
loop:
add x0, x0, #1
cmp x0, #3
b.ne loop
ret
`);

show('branch_num', `#!asm
b #8
bl #-4
b.ne #-8
`);

show('call_sub', `#!asm
bl inc
ret
inc:
add x0, x0, #1
ret
`);

show('shift_ext', `#!asm
add w13, w14, w15, lsl #2
and x16, x17, x18, lsl #4
orr w19, w20, w21, lsl #3
eor x22, x23, x24, lsl #40
ands w25, w26, w27, lsl #5
tst x28, x29, lsl #1
mvn x30, x0, lsl #2
neg w1, w2, lsl #1
cmp w3, w4, lsl #6
ldrh w8, [x1]
strh w9, [sp], #4
ldrh w11, [x1, x2, lsl #1]
strb w12, [x1]
`);

show('misc', `#!asm
nop
br x9
blr x9
ret
`);

show('sum1ton', `#!asm
@sum1ton
`);

show('bcond_all', `#!asm
b.eq #0
b.ne #0
b.cs #0
b.cc #0
b.mi #0
b.pl #0
b.vs #0
b.vc #0
b.hi #0
b.ls #0
b.ge #0
b.lt #0
b.gt #0
b.le #0
b.al #0
`);

show('mul_div', `#!asm
mul x0, x1, x2
mul w3, w4, w5
madd x6, x7, x8, x9
msub w10, w11, w12, w13
mneg x14, x15, x16
smulh x17, x18, x19
umulh x20, x21, x22
sdiv x23, x24, x25
udiv w26, w27, w28
`);

show('shift_reg', `#!asm
lsl x0, x1, x2
lsr w3, w4, w5
asr x6, x7, x8
ror w9, w10, w11
`);

show('shift_imm', `#!asm
lsl x0, x1, #0
lsr x2, x3, #63
asr w4, w5, #31
ror x6, x7, #63
ror w8, w9, #0
`);

show('cbz_cbnz', `#!asm
loop:
cbz x0, loop
cbnz w1, loop
cbz w2, loop
cbnz x3, loop
`);

show('cbz_fwd', `#!asm
cbz x0, done
mov x0, #1
ret
done:
mov x0, #0
ret
`);

show('logic_n', `#!asm
bic x0, x1, x2
bic w3, w4, w5, lsl #3
orn x6, x7, x8, lsl #4
eon w9, w10, w11
`);

show('extends', `#!asm
sxtb w0, w1
sxth x2, w3
sxtw x4, w5
uxtb w6, w7
uxth x8, w9
`);

show('bitfield', `#!asm
ubfx x0, x1, #4, #8
ubfx w2, w3, #0, #32
sbfx x4, x5, #8, #16
bfi x6, x7, #4, #8
bfi w8, w9, #0, #1
bfxil x10, x11, #8, #16
ubfiz x12, x13, #4, #8
sbfiz w14, w15, #3, #5
`);

show('testbit', `#!asm
tbz x0, #3, #8
tbnz w1, #31, #-4
tbz x2, #63, #-4
tbnz x3, #32, #8
`);

show('unscaled', `#!asm
ldur x0, [x1, #-8]
ldur w2, [x3, #255]
stur x4, [x5, #-256]
stur w6, [x7, #7]
ldurb w8, [x9, #-1]
ldurh w10, [x11, #2]
sturb w12, [x13, #3]
sturh w14, [x15, #4]
ldursb x16, [x17, #-5]
ldursh w18, [x19, #6]
ldursw x20, [x21, #-4]
`);

show('exclusive', `#!asm
ldxr w0, [x1]
ldxr x2, [x3]
ldaxr w4, [x5]
ldaxr x6, [x7]
stxr w8, w9, [x10]
stxr w11, x12, [x13]
stlxr w14, w15, [x16]
stlxr w17, x18, [x19]
ldar w20, [x21]
stlr x22, [x23]
`);

show('onesource', `#!asm
clz w0, w1
clz x2, x3
rbit w4, w5
rbit x6, x7
rev w8, w9
rev x10, x11
rev16 w12, w13
rev16 x14, x15
rev32 x16, x17
`);

show('csel_alias', `#!asm
cset w0, eq
cset x1, ne
csetm w2, lt
csetm x3, ge
cinc w4, w5, eq
cinc x6, x7, ne
cinv w8, w9, lt
cinv x10, x11, ge
cneg w12, w13, eq
cneg x14, x15, ne
csinc w16, w17, w18, hi
csinc x19, x20, x21, ls
csinv w22, w23, w24, mi
csinv x25, x26, x27, pl
csneg w28, w29, w30, vs
csneg x0, x1, x2, vc
`);

show('ccmp', `#!asm
ccmp w0, w1, #0, eq
ccmp x2, x3, #15, ne
ccmn w4, w5, #3, lt
ccmn x6, x7, #12, ge
ccmp w8, #5, #0, eq
ccmp x9, #31, #15, ne
ccmn w10, #0, #3, lt
ccmn x11, #1, #12, ge
`);

show('batch3', `#!asm
smaddl x0, w1, w2, x3
umaddl x4, w5, w6, x7
smsubl x8, w9, w10, x11
umsubl x12, w13, w14, x15
smull x16, w17, w18
umull x19, w20, w21
smnegl x22, w23, w24
umnegl x25, w26, w27
bfc x0, #4, #8
bfc w1, #2, #5
brk #0x1234
hlt #5
svc #0x80
ldpsw x0, x1, [x2, #16]
ldpsw x2, x3, [x4], #-16
ldpsw x4, x5, [x6, #16]!
ldpsw x6, x7, [x8]
ldxp w0, w1, [x2]
ldxp x3, x4, [x5]
ldaxp w6, w7, [x8]
ldaxp x9, x10, [x11]
stxp w0, w1, w2, [x3]
stxp w4, x5, x6, [x7]
stlxp w8, w9, w10, [x11]
stlxp w12, x13, x14, [x15]
`);

show('barriers', `#!asm
dmb sy
dmb st
dmb ld
dmb ish
dmb ishst
dmb ishld
dmb nsh
dmb nshst
dmb nshld
dmb osh
dmb oshst
dmb oshld
dmb #4
dsb sy
dsb ish
dsb ishst
dsb nsh
isb
isb sy
`);

// `<name>` callback: address is host-specific, so only assert it encoded.
fun cb(a)
  result = a + 1;
end fun;
var named = AssemblyA64('i:i', '', [cb: cb.@toCallback(nil, 'i:i', true)]);
var ch = named.Compile(`#!asm
mov x9, <cb>
blr x9
ret
`);
?. 'callback: ' & ((ch.length() > 0) and 'encoded' or 'EMPTY');

if cpu = 'arch64' then
  var namedRun = AssemblyA64('i:i', `#!asm i:i
mov x9, <cb>
br x9
`, [cb: cb.@toCallback(nil, 'i:i', true)]);
  namedRun.Load();
  if namedRun.Run(41) <> 42 then raise 'lib-asm-a64: callback failed'; end if;
  namedRun.Delete();
end if;

// Out-of-range / misaligned operands must raise (gas rejects these too; the
// keystone oracle is lenient here, so this is asserted directly).
var rejected = 0;
for bad in ['ldr x0, [x1, #0x8000]', 'movz x0, #0x10000', 'stp x0, x1, [sp, #520]',
            'ldrb w0, [x1, #4096]', 'ldr x0, [x1, #7]', 'add x0, x1, #12345',
            'add x0, x1, #0x1000000', 'ldr x0, [x1, x2, lsl #2]',
            'ldr x0, [x1, w2]', 'ldr x0, [x1, x2, sxtw]',
            'orr w0, w1, w2, lsl #40', 'add w0, w1, w2, lsl #32',
            'lsl x0, x1, #64', 'ror w0, w1, #32', 'lsl x0, w1, #3',
            'cbz x0, #0x100000', 'ubfx x0, x1, #60, #8',
            'bfi w2, w3, #32, #1', 'tbz x0, #64, #0',
            'tbz w1, #32, #0',
            'bfc x0, #60, #8', 'bfc w0, #0, #0',
            'dmb #16', 'dmb bogus', 'brk #0x10000',
            'dmb', 'dsb', 'dmb ish, foo',
            'ldpsw x0, x1, [x2, #18]', 'ldpsw x0, x1, [x2, #512]',
            'stxp w0, w1, x2, [x3]'] do
  try
    enc.Compile('#!asm' & 10.toChar() & bad);
  except
    rejected += 1;
  end try;
end do;
?. 'range checks rejected: ' & rejected & '/31';

// Live execution only where the backend can run.
if cpu = 'arch64' then
  // Opt in with the class itself (lib-asm-pro does the same): an instance is
  // not callable as a constructor, so Assembly(...) below must see the class.
  Assembly = AssemblyA64;
  var dbl = Assembly('i:i', `#!asm
add x0, x0, x0
ret
`);
  dbl.Load();
  ?. 'exec: ' & dbl.Run(21);
  dbl.Delete();
else
  ?. 'exec: skip (cpu=' & cpu & ')';
end if;

// New arithmetic/shift/branch forms, executed end to end on aarch64.
if cpu = 'arch64' then
  var ops = Assembly('i:i', `#!asm
cbz x0, zero
lsl x0, x0, #1
mov x1, #3
mul x0, x0, x1
ret
zero:
mov x0, #7
ret
`);
  ops.Load();
  var a = ops.Run(3);
  var b = ops.Run(0);
  ops.Delete();
  if a <> 18 or b <> 7 then raise 'lib-asm-a64: new instruction exec failed'; end if;
  ?. 'exec ops: ' & a & '/' & b;
  var b2 = Assembly('i:i', `#!asm
mov x1, x0
bfi x1, x0, #8, #8
ubfx x0, x1, #8, #8
lsl x1, x1, #0
clz x2, x1
tbz x2, #5, zero
mov x0, x2
ret
zero:
mov x0, #0
ret
`);
  b2.Load();
  var c = b2.Run(0xAB);
  b2.Delete();
  if c <> 48 then raise 'lib-asm-a64: batch 2 exec failed'; end if;
  ?. 'exec b2: ' & c;
  var b3 = Assembly('i:i', `#!asm
smull x1, w0, w0
mov x2, x0
bfc x2, #0, #8
add x0, x1, x2
ret
`);
  b3.Load();
  var d = b3.Run(7);
  b3.Delete();
  if d <> 49 then raise 'lib-asm-a64: batch 3 exec failed'; end if;
  ?. 'exec b3: ' & d;
else
  ?. 'exec ops: skip (cpu=' & cpu & ')';
  ?. 'exec b2: skip (cpu=' & cpu & ')';
  ?. 'exec b3: skip (cpu=' & cpu & ')';
end if;

?. 'ok';
