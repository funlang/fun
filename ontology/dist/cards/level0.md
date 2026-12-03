# Fun language card

Fun 9.5.8, ontology v0.1.0.

## Quick start

Save a script with a `.fun` suffix and run it with `fun file.fun`. Whole-file helpers are built in: `'path'.save(text)` writes and `'path'.load()` reads. This example writes to a temporary directory and removes it again.

```fun
use 'fs.fun';
var d = fs.tempDir('fun-quick-');
var f = d & '/out.txt';
f.save('hello');
?. f.load();
fs.removeAll(d);

```

## Syntax

- `?. 'Hello, Fun!';` (syntax.hello): A Fun script is a sequence of statements; `?.` prints a value and a newline.
- `stmt; block ... end block` (syntax.statement): Statements end with `;`. The `;` after a block closer (`end if`, `end fun`, `end class`, `end do`, `end loop`, `end try`) is optional, and the last statement before `}` may omit it. Newlines are not statement boundaries.
- `# line / // line / #* block #` (syntax.comment): Both `#` and `//` start a line comment. `#* ... #` is a block comment; the next `#` closes it.
- `var x = expr;` (syntax.var): Declare with `var name = expr;` or `var name;` (nil). There is no `let` or `const`; identifiers are case-insensitive.
- `x = value; if a = b then ...` (syntax.assignment): A statement `x = expr;` assigns; the same `=` inside an expression compares. `<>` and `!=` both mean not-equal. Compound assignment uses `+= -= *= &=`.
- `? value; ?. value;` (syntax.print): Bare `?` prints with no separator, `?.` with a newline, `?,` with a space, and `?:` with a tab. All four accept any value.
- `fun f(a, b) result = a + b; end fun;` (syntax.function): A `fun name(params) ... end fun;` returns the value assigned to `result`; `return expr;` exits early. A one-expression function can also be written `var name(a, b) = expr;`. `result` is not reset on entry, so initialize it explicitly.
- `f = a -> a * 2;` (syntax.lambda): The arrow forms `a -> expr` and `(a, b) -> expr` return an expression. For a block body use `fun (a, b) { ... }` with `return` or `result`; a bare `{ ... }` is a zero-argument block function.
- `if c then ... end if; / if c { ... }` (syntax.if): The form `if c then ... elsif c2 then ... else ... end if;` supports branches. The shorthand `if c { ... }` is a single branch only and takes no `elsif` or `else`.
- `case x is when 1 do ... else ... end case;` (syntax.case): The form `case expr is when v do ... else ... end case;` matches values.
- `for i = 1 to 3 do ... end do;` (syntax.loop): Forms: `for i = a to b do ... end do;`, `for k: v in set do ... end do;`, `while c do ... end do;`, and `loop ... exit when c; ... end loop;`. `while c loop ... end loop;` and `for ... loop ... end loop;` are accepted equivalents; `while c { ... }` and `for ... { ... }` are single-block shorthands. `next when c;` skips.
- `for v, i in xs / for k: v, i in map` (syntax.for-in): Four forms: `for v in xs` gives the value, `for v, i in xs` gives value and index, `for k: v in map` gives key and value, and `for k: v, i in map` adds the index. Numeric `for` accepts `step`.
- `exit when c; next when c;` (syntax.loop-control): The commands `exit` and `next` leave the innermost loop or skip to the next iteration. Add `when c` to make either conditional.
- `^ div mod in bit and/or/xor << >>` (syntax.operators): Arithmetic `+ - * / ^ div mod`; comparison `= <> != < <= > >=`; logic `and or not`; string `&`; membership `in`; bitwise `bit and/or/xor`, `bit not`, `<< >>`; regex `=~ !~`. `^` is power, and `div`/`mod` are integer division and remainder.
- `try ... except ... end try;` (syntax.try): The form `try ... except ... finally ... end try;` catches `raise` and runtime errors. `runtime.lastError()` exposes message, file, line and stack.
- `class C(x) var x = x; fun get() result = x; end fun; end class;` (syntax.class): A `class Name(params) ... end class;` body runs as the constructor; `var` fields become members, `fun` declarations become methods, `this` is the instance and `base` the parent. Inherit with `class Child = Parent()`.
- `use 'lib-set.fun';` (syntax.use): The statement `use 'lib-set.fun';` links a module by file name; `use 'x.fun' as ns;` namespaces it. Paths resolve relative to the script and the runtime `lib/` directory.
- `var xs = [1,2]; var m = new [a: 1];` (syntax.collection): A list literal `[1, 2, 3]` is a list. `new [k: v]` is a string-keyed map (called a set in Fun); `new []` is an empty map, while `new [1, 2]` builds a fresh list. Both support `@count`, `@has`, `@add`, and JSON conversion.
- `obj.key / obj['key'] / a?.k?` (syntax.member): Forms `obj.key`, `obj['key']` and `obj.['1']` read members; a missing member compares equal to nil. Postfix `?` makes a member or its base optional: `x?.k?`.
- `value.@builtin(); obj.userMethod();` (syntax.method): Engine-provided methods use `@`: `x.@toJson()`, `s.@count()`, `m.@('group')`. Methods you write in a class are called without `@`.
- `xs | map(f) | filter(p)` (syntax.pipe): The pipe `value | f` passes the value as the last argument of `f`. `map(f)` takes the list last, so it composes; `filter(list, f)` takes the list first, so call it directly.
- `'a\nb'.escape() / backtick multiline` (syntax.string): Single, double and backtick quotes all delimit strings. Literals do not decode backslash escapes; call `.escape()` to decode `\n`, `\t`, etc., use `10.toChar()`, or use a multiline backtick string. `$name` interpolation is done by `.eval()`.
- `s.match(/\d+/g); s.replace(/\d+/g, fn); s =~ /^a/` (syntax.regex): Regex literals are `/pattern/flags`, `%pattern%flags` or `$'pattern'flags`. Use `=~` / `!~` to test, `.match()` to extract, `.replace()` to rewrite.
- `s.getJson(json: true); v.@toJson(json: true);` (syntax.json): The built-in `value.@toJson()` emits JSON; `value.@toJson(json: true)` quotes keys. Parse with `text.getJson(json: true)`. `text.getJson(fd: true)` parses FD.
- `s.getJson(fd: true); v.@toJson(fd: true);` (syntax.fd): FD is Fun's indentation data notation: `key value` lines, `- item` lists, no braces. `text.getJson(fd: true)` parses it and `value.@toJson(fd: true)` emits it.

## Semantics

- `missing = nil -> True` (sem.missing-is-nil): Reading a missing member, key or index yields a value that compares equal to nil. This makes `if x = nil then x = init; end if` safe.
- `nil + 1 -> 1; x += 1 works on a fresh key` (sem.nil-arithmetic): A nil operand in `+ - * / div mod` is treated as 0, and as '' for strings. `x += 1` therefore works on a fresh key. The flip side is that a missing value also compares equal to 0.
- `x = x or default;` (sem.or-value): Operators `or` and `and` return one of their operands, Lua style: `nil or 5` is 5, `7 or 5` is 7. This powers default values.
- `fun f() result = 0; ... end fun;` (sem.result): Each function has one `result` slot. It is not cleared on entry, so a call at the same stack depth can see the previous value. Always initialize `result`.
- `Foo = foo; o.NAME = o.name;` (sem.case-insensitive): Variables, functions, members and built-in method names all fold case. Avoid local names that differ from another symbol only by case.
- `f(b: 2, a: 1)` (sem.named-args): Call sites may name arguments: `f(b: 2, a: 1)`. Missing arguments are nil, so defaults are written as `if p = nil then p = default; end if`.
- `x.type() -> 0/3/5/6/7/8/11/-1` (sem.type): The method `.type()` returns 0 nil, 3 int, 5 real, 6 currency, 7 time, 8 string, 11 bool, -1 other. Integers are 32-bit unless explicitly 64-bit.
- `var b = a; b.k = 1; # a.k is 1; use a.@clone()` (sem.reference): Assigning a map or list copies the reference. Mutating one alias is visible through the other; use `@clone()` for an independent copy.

## Built-ins

- `value.@toJson(json: true);` (builtin.tojson): The built-in serializer. Default output is JSON-like with bare keys; `json: true` quotes keys, and `fd: true` emits FD.
- `'a\nb'.escape()` (builtin.escape): Decodes backslash escapes in a string: `'\n'.escape()` is a newline, `'\t'.escape()` a tab. Literals keep the backslash until `.escape()` is called.

## Modules

- `use 'lib-set.fun';` (module.lib-set): Collection helpers in pure Fun: `map`, `filter`, `find`, `sort`, `compose`, `range`, `@clone`, and more.
- `use 'lib-json.fun';` (module.lib-json): JSON and FD parse/stringify helpers. The underlying built-ins are `.getJson()` and `.@toJson()`, documented in `lib-json.fun`.

## Idioms

- `name = name or 'anonymous';` (idiom.default): Use `or` to supply a default for nil or false. `x = x or default;`.
- `m.k = (m.k or 0) + 1;` (idiom.accumulator): Seed a counter explicitly when you want the intent to be obvious across builds: `m.k = (m.k or 0) + 1;`. On 9.5.7, `m.k += 1` also yields 1.
- `xs | map(f)` (idiom.pipeline): The pipeline `xs | map(f)` reads left to right. Add `use 'lib-set.fun';` first. `map` takes the list last and composes; `filter` takes the list first.
- `var m = s.getJson(json: true); ...; m.@toJson(json: true)` (idiom.json-roundtrip): Parse with `.getJson(json: true)`, inspect with member access, emit with `.@toJson(json: true)`.
- `var s = 'in.txt'.load(); 'out.txt'.save(s);` (idiom.file-io): The built-in `'path'.load()` reads a whole file; `'path'.save(text)` writes one. For directories, atomic writes and walking use `use 'fs.fun';`.

## Pitfalls

- `if a = b then ...; if a <> b then ...;` (pit.double-equals): Use `=` for equality inside an expression, and `<>` or `!=` for inequality. `==` is not Fun.
- `a = 1; b = 2;` (pit.newline-is-not-a-statement): A newline is whitespace. Put `;` between statements; a continuation line can silently join the previous expression.
- `'a\nb'.escape()` (pit.backslash-escape): The literal `'\n'` is a backslash followed by `n`, not a newline. Call `.escape()` to decode it, or use `10.toChar()` or a multiline backtick string.
- `a?.k? only` (pit.optional-chain): The form `x?.k?` makes the base and the member optional. It does not make a following call optional, and `f()?.x` is not the JS form; assign to a variable first.
- `m.@has('k')` (pit.missing-key-accumulate): A missing value compares equal to nil and to 0, so `if x = 0` cannot tell "absent" from "zero". Use `.@has(key)` when presence matters.
- `[1,2,3] / new [k: v]` (pit.array-vs-map): A list literal `[1, 2]` is ordered; `new [a: 1]` is a string-keyed map and `new []` is an empty map, but `new [1, 2]` is a list. Do not use `{}` for either.
- `result = expr; or return expr;` (pit.return-keyword): Inside `fun`, assigning `result` sets the return value; `return expr;` returns immediately. A bare `return;` returns the current `result`, which may be stale.

## Tooling

- `fun hello.fun / fun test / fun pack` (tool.funcmd): The command `fun file.fun` runs a script; `fun test` runs a package's tests; `fun pack` builds one executable; `fun package init` creates a manifest.

## Tasks

- `parse -> mutate -> stringify` (task.json-transform): Parse a JSON document, update a nested value, and emit JSON again.

```fun
var doc = '{"items": [{"n": 1}, {"n": 2}]}'.getJson(json: true);
for i = 0 to doc.items.@count() - 1 do
  doc.items[i].n *= 10;
end do;
?. doc.@toJson(json: true);

```
- `if i mod 3 = 0 then ...` (task.fizzbuzz): Print 1 to 15, replacing multiples of 3 with Fizz, of 5 with Buzz, and of both with FizzBuzz. Use `mod` for the remainder and `&` to join strings.

```fun
for i = 1 to 15 do
  var out = '';
  if i mod 3 = 0 then out &= 'Fizz'; end if;
  if i mod 5 = 0 then out &= 'Buzz'; end if;
  if out = '' then out = i; end if;
  ?. out;
end do;

```
- `for k: v in map do ?. k & v; end do;` (task.word-count): Split text into words, accumulate counts in a map, then print key and value with `for k: v in map`. Use `x = (x or 0) + 1` so a new key starts at zero.

```fun
use 'lib-regex.fun';
var text = 'a b a c b a';
var words = split(/\s+/, text);
var counts = new [];
for w in words do
  counts[w] = (counts[w] or 0) + 1;
end do;
for k: v in counts do
  ?. k & ': ' & v;
end do;

```

