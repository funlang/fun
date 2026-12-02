// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT

// lib-jit: NewJit picks TCC for #!c and the host's assembly backend otherwise.
use 'lib-asm-pro.fun';
use 'lib-asm-a64.fun';
use 'lib-tcc.fun';

fun NewJit(code, args, names, name)
  if code =~ /^#!c\b/i then
    result = ccompile(code, flag: args, name: name);
  elsif _asm_cpu = 'arch64' and (_asm_linux or _asm_macos) then
    result = AssemblyA64(code: code, args: args, names: names).Load();
  elsif _asm_cpu = 'x86_64' or _asm_cpu = 'i386' then
    result = AssemblyPro(code: code, args: args, names: names).Load();
  elsif Assembly <> AssemblyPro then
    // keep the documented global Assembly opt-in for other arch backends
    result = Assembly(code: code, args: args, names: names).Load();
  else
    raise 'lib-jit: no assembly backend for cpu ' & _asm_cpu;
  end if;
end fun;
