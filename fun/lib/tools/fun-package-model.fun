// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// fun-package-model: the shared read-only half of the package tools.
//
// It knows how to scan a manifest's dependencies set (Fun source, so strings
// and comments are skipped), how to name a source and where its cache entry
// lives. Editing commands and the run/pack launchers all use these helpers so
// they agree on names, cache paths and manifest syntax.
use '../lib-host.fun';
use 'fun-tool-util.fun';

fun trimDir(p)
  var t = p;
  if IsWindows() then t = t.replace(92.toChar(), '/'); end if;
  result = UtilTrimEnd(t);
end fun;

fun baseName(p)
  result = trimDir(p).replace(/^.*[\x2f]/, '');
end fun;

fun isTrim(c)
  result = c = ' ' or c = 9.toChar() or c = 10.toChar() or c = 13.toChar();
end fun;

fun isAlpha(c)
  result = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_'.subpos(c) >= 0;
end fun;

fun isIdent(c)
  result = isAlpha(c) or '0123456789'.subpos(c) >= 0;
end fun;

fun skipString(t, i, q)
  i += 1;
  while i < t.length() do
    if t.substr(i, 1) = q then
      if t.substr(i + 1, 1) = q then
        i += 2;   // '' inside a string is an escaped quote
      else
        result = i + 1;
        return;
      end if;
    else
      i += 1;
    end if;
  end do;
  result = i;
end fun;

fun skipLine(t, i)
  var n = t.substr(i).subpos(10.toChar());
  if n < 0 then result = t.length(); else result = i + n + 1; end if;
end fun;

// '#' to end of line, or '#* ... #' across lines. The closing delimiter is a
// bare '#', not '*#' (see the Fun lexer rule #\*[^#]*#).
fun skipComment(t, i)
  if t.substr(i + 1, 1) = '*' then
    var e = t.substr(i + 2).subpos('#');
    if e < 0 then result = t.length(); else result = i + e + 3; end if;
  else
    result = skipLine(t, i);
  end if;
end fun;

// Fun's opAny token starts with '.' and may contain '#', '/', etc., so `.#`
// is an operator, not a comment. Scan past such a token before interpreting
// its characters. -1 means "not an opAny token here".
fun opChar(c)
  result = '~!#%^&*-+=\\|<>/?'.subpos(c) >= 0;
end fun;

fun opEnd(t, i)
  if t.substr(i, 1) <> '.' or not opChar(t.substr(i + 1, 1)) then
    result = -1;
    return;
  end if;
  var j = i + 1;
  while j < t.length() and opChar(t.substr(j, 1)) do j += 1; end do;
  result = j;
end fun;

fun isLower(c)
  result = 'abcdefghijklmnopqrstuvwxyz'.subpos(c) >= 0;
end fun;

// /regex/flags or %regex%flags; -1 when this is division or an unterminated
// literal. Regex bodies cannot contain whitespace or their delimiter.
fun skipRegex(t, i)
  var q = t.substr(i, 1);
  var c1 = t.substr(i + 1, 1);
  if c1 = '' or c1 = q or isTrim(c1) then result = -1; return; end if;
  var j = i + 1;
  while j < t.length() do
    var c = t.substr(j, 1);
    if c = q then
      j += 1;
      while j < t.length() and isLower(t.substr(j, 1)) do j += 1; end do;
      result = j;
      return;
    elsif isTrim(c) then
      result = -1;
      return;
    end if;
    j += 1;
  end do;
  result = -1;
end fun;

fun trimText(s)
  var a = 0;
  var b = s.length();
  while a < b and isTrim(s.substr(a, 1)) do a += 1; end do;
  while b > a and isTrim(s.substr(b - 1, 1)) do b -= 1; end do;
  result = s.substr(a, b - a);
end fun;

fun findDepOpen(t)
  var i = 0;
  while i < t.length() do
    var c = t.substr(i, 1);
    var re = -1;
    if c = '/' or c = '%' then re = skipRegex(t, i); end if;
    var oe = opEnd(t, i);
    if re >= 0 then
      i = re;
    elsif oe >= 0 then
      i = oe;
    elsif c = '/' and t.substr(i + 1, 1) = '/' then
      i = skipLine(t, i);
    elsif c = '#' then
      i = skipComment(t, i);
    elsif c = "'" or c = '"' or c = '`' then
      i = skipString(t, i, c);
    elsif isAlpha(c) then
      var j = i;
      while j < t.length() do
        exit when not isIdent(t.substr(j, 1));
        j += 1;
      end do;
      if t.substr(i, j - i).lower() = 'dependencies' then
        var k = j;
        while k < t.length() and isTrim(t.substr(k, 1)) do k += 1; end do;
        if t.substr(k, 1) = ':' then
          k += 1;
          while k < t.length() and isTrim(t.substr(k, 1)) do k += 1; end do;
          if t.substr(k, 1) = '[' then result = k; return; end if;
          raise 'package: dependencies must be a set literal';
        end if;
      end if;
      i = j;
    else
      i += 1;
    end if;
  end do;
  result = -1;
end fun;

fun findBracketEnd(t, setAt)
  var depth = 0;
  var i = setAt;
  while i < t.length() do
    var c = t.substr(i, 1);
    var re = -1;
    if c = '/' or c = '%' then re = skipRegex(t, i); end if;
    var oe = opEnd(t, i);
    if re >= 0 then
      i = re;
    elsif oe >= 0 then
      i = oe;
    elsif c = '/' and t.substr(i + 1, 1) = '/' then
      i = skipLine(t, i);
    elsif c = '#' then
      i = skipComment(t, i);
    elsif c = "'" or c = '"' or c = '`' then
      i = skipString(t, i, c);
    else
      if c = '[' then depth += 1;
      elsif c = ']' then
        depth -= 1;
        if depth = 0 then result = i + 1; return; end if;
      end if;
      i += 1;
    end if;
  end do;
  result = -1;
end fun;

fun segKey(seg)
  var i = 0;
  while i < seg.length() do
    var c = seg.substr(i, 1);
    var re = -1;
    if c = '/' or c = '%' then re = skipRegex(seg, i); end if;
    var oe = opEnd(seg, i);
    if re >= 0 then
      i = re;
    elsif oe >= 0 then
      i = oe;
    elsif c = '/' and seg.substr(i + 1, 1) = '/' then
      i = skipLine(seg, i);
    elsif c = '#' then
      i = skipComment(seg, i);
    elsif c = "'" or c = '"' or c = '`' then
      var e = skipString(seg, i, c);
      var key = seg.substr(i + 1, e - i - 2);
      var j = e;
      while j < seg.length() and isTrim(seg.substr(j, 1)) do j += 1; end do;
      if seg.substr(j, 1) = ':' then result = key; return; end if;
      i = e;
    else
      i += 1;
    end if;
  end do;
  result = '';
end fun;

fun parseEntries(inner)
  result = new [];
  var n = inner.length();
  var i = 0;
  var start = 0;
  var depth = 0;
  while i <= n do
    var c = '';
    if i < n then c = inner.substr(i, 1); end if;
    var re = -1;
    if c = '/' or c = '%' then re = skipRegex(inner, i); end if;
    var oe = opEnd(inner, i);
    if re >= 0 then
      i = re;
    elsif oe >= 0 then
      i = oe;
    elsif (i = n) or ((c = ',') and (depth = 0)) then
      var seg = trimText(inner.substr(start, i - start));
      if seg <> '' then
        var key = segKey(seg);
        if key <> '' then result.@add(key & 31.toChar() & seg); end if;
      end if;
      start = i + 1;
      i += 1;
    elsif c = '/' and inner.substr(i + 1, 1) = '/' then
      i = skipLine(inner, i);
    elsif c = '#' then
      i = skipComment(inner, i);
    elsif c = "'" or c = '"' or c = '`' then
      i = skipString(inner, i, c);
    else
      if c = '[' or c = '(' or c = '{' then depth += 1;
      elsif c = ']' or c = ')' or c = '}' then depth -= 1; end if;
      i += 1;
    end if;
  end do;
end fun;

fun entryName(e)
  result = e.substr(0, e.subpos(31.toChar()));
end fun;

fun parentOf(p)
  var t = trimDir(p);
  var i = t.length() - 1;
  while i >= 0 do
    if t.substr(i, 1) = '/' then result = t.substr(0, i); return; end if;
    i -= 1;
  end do;
  result = '';
end fun;

fun sourceIsGit(s)
  if s.subpos('://') >= 0 then result = true; return; end if;
  if s.substr(0, 4) = 'git@' then result = true; return; end if;
  result = not not s.match(/^[A-Za-z0-9][A-Za-z0-9._-]*\.[A-Za-z0-9._-]+\x2f[^\x2f]+\x2f[^\x2f]+$/);
end fun;

fun sourceKey(s)
  var t = s;
  t = t.replace('https://', '').replace('http://', '').replace('ssh://', '').replace('git://', '');
  if t.substr(0, 4) = 'git@' then t = t.substr(4).replace(':', '/'); end if;
  if t.substr(0, 7) = 'file://' then t = 'file/' & t.substr(7); end if;
  if IsWindows() then t = t.replace(92.toChar(), '/'); end if;
  if t.length() > 4 and t.substr(t.length() - 4) = '.git' then t = t.substr(0, t.length() - 4); end if;
  var out = '';
  var i = 0;
  while i < t.length() do
    var c = t.substr(i, 1);
    if 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-/'.subpos(c) >= 0 then
      out &= c;
    else
      out &= '-';
    end if;
    i += 1;
  end do;
  while out.substr(0, 1) = '/' do out = out.substr(1); end do;

  while out.length() > 0 and out.substr(out.length() - 1, 1) = '/' do out = out.substr(0, out.length() - 1); end do;
  while out.subpos('//') >= 0 do out = out.replace('//', '/'); end do;
  if out = '' or out.subpos('..') >= 0 then
    raise 'package: cannot derive a cache path from source ' & s;
  end if;
  result = out;
end fun;

fun cacheDirFor(src, commit)
  result = UtilFunHome() & 'packages/' & sourceKey(src) & '@' & commit;
end fun;

fun readPkg(dir)
  var mp = trimDir(dir) & '/package.fun';
  if not UtilExists(mp) then raise 'package: package.fun not found in ' & trimDir(dir); end if;
  result = mp.compile().package();
end fun;

fun depNamesOf(dir)
  result = new [];
  var mp = trimDir(dir) & '/package.fun';
  if not UtilExists(mp) then return; end if;
  var text = mp.load();
  var at = findDepOpen(text);
  if at < 0 then return; end if;
  var en = findBracketEnd(text, at);
  if en < 0 then return; end if;
  var entries = parseEntries(text.substr(at + 1, en - at - 2));
  var i = 0;
  while i < entries.@count() do
    result.@add(entryName(entries[i]));
    i += 1;
  end do;
end fun;

fun readLib(dir, name)
  var m = readPkg(dir);
  var l = m.lib or '';
  if l = '' then raise "package: dependency '" & name & "' has no lib entry"; end if;
  if l.subpos('..') >= 0 or l.substr(0, 1) = '/' then
    raise "package: dependency '" & name & "' has an unsafe lib path: " & l;
  end if;
  var lp = trimDir(dir) & '/' & l;
  if not UtilExists(lp) then raise "package: dependency '" & name & "' lib not found: " & l; end if;
  result = l;
end fun;

// --- version constraints -------------------------------------------------
// A dependency version is either an exact git ref (tag, branch or commit) or
// a minimum constraint written '>=x.y.z'. Bare versions stay exact so old
// manifests keep their meaning. Tidy resolves a minimum to the highest
// matching tag and pins the commit in the resolved block.

fun verIsMin(v)
  result = v.substr(0, 2) = '>=';
end fun;

fun verNeed(v)
  if verIsMin(v) then result = trimText(v.substr(2)); else result = v; end if;
end fun;

fun verStripV(s)
  var t = trimText(s);
  if t.substr(0, 1) = 'v' or t.substr(0, 1) = 'V' then t = t.substr(1); end if;
  result = t;
end fun;

// leading digits of one dotted segment: '12-rc1' -> 12
fun verNum(s)
  var i = 0;
  var n = 0;
  var go = true;
  while i < s.length() and go do
    var c = s.substr(i, 1);
    if c.match(/^[0-9]$/) then
      n = n * 10 + c.toNum();
      i += 1;
    else
      go = false;
    end if;
  end do;
  result = n;
end fun;

// the non-numeric tail of a segment: '12-rc1' -> '-rc1'
fun verTail(s)
  var i = 0;
  while i < s.length() and s.substr(i, 1).match(/^[0-9]$/) do i += 1; end do;
  result = s.substr(i);
end fun;

// true when s looks like a dotted numeric version (v1.2.3, 1.2, 1.2.3-rc1)
fun verParsable(s)
  var t = verStripV(s);
  if t = '' or not t.substr(0, 1).match(/^[0-9]$/) then result = false; return; end if;
  var i = 0;
  while i < t.length() do
    if not t.substr(i, 1).match(/^[0-9A-Za-z.+-]$/) then result = false; return; end if;
    i += 1;
  end do;
  result = true;
end fun;

// dotted numeric compare: -1, 0 or 1. A release sorts after its pre-release
// suffix, so v1.0.0 > v1.0.0-rc1.
fun verCmp(a, b)
  var x = verStripV(a);
  var y = verStripV(b);
  loop
    var xp = x.subpos('.');
    var xd = x;
    if xp >= 0 then xd = x.substr(0, xp); x = x.substr(xp + 1); else x = ''; end if;
    var yp = y.subpos('.');
    var yd = y;
    if yp >= 0 then yd = y.substr(0, yp); y = y.substr(yp + 1); else y = ''; end if;
    var xn = verNum(xd);
    var yn = verNum(yd);
    if xn < yn then result = -1; return; end if;
    if xn > yn then result = 1; return; end if;
    if x = '' and y = '' then
      var xs = verTail(xd);
      var ys = verTail(yd);
      if xs = ys then result = 0;
      elsif xs = '' then result = 1;
      elsif ys = '' then result = -1;
      elsif xs < ys then result = -1;
      else result = 1;
      end if;
      return;
    end if;
    if x = '' then result = -1; return; end if;
    if y = '' then result = 1; return; end if;
  end loop;
end fun;

// does the exact version/tag `have` satisfy the declaration `decl`?
fun verSatisfies(decl, have)
  if not verIsMin(decl) then result = (decl = have); return; end if;
  if have = '' then result = false; return; end if;
  var need = verNeed(decl);
  if not verParsable(need) or not verParsable(have) then result = false; return; end if;
  result = verCmp(have, need) >= 0;
end fun;

// merge two declarations for the same source; the stronger lower bound wins.
// '' means no single version can satisfy both.
fun verMerge(a, b)
  if a = b then result = a; return; end if;
  if verIsMin(a) and verIsMin(b) then
    if verCmp(verNeed(a), verNeed(b)) >= 0 then result = a; else result = b; end if;
    return;
  end if;
  if verIsMin(a) and verSatisfies(a, b) then result = b; return; end if;
  if verIsMin(b) and verSatisfies(b, a) then result = a; return; end if;
  result = '';
end fun;

// does a declaration match a resolved entry? r.version is the declared
// constraint; r.tag (new manifests) is the tag tidy actually chose.
fun pkgVerOK(decl, r)
  if r = nil then result = false; return; end if;
  var tag = r.tag or '';
  var ver = r.version or '';
  if verIsMin(decl) then
    if tag <> '' then result = verSatisfies(decl, tag);
    elsif verIsMin(ver) then result = verCmp(verNeed(ver), verNeed(decl)) >= 0;
    else result = verSatisfies(decl, ver);
    end if;
  else
    result = ver = decl;
  end if;
end fun;

// --- resolved dependency graph (read-only) -------------------------------
// run and pack both consume the block `fun package tidy` wrote. This walks it
// once and keeps the result in parallel arrays, so the two launchers cannot
// drift on name validation, cache lookup or conflict detection.
var PkgResNames = new [];
var PkgResSrc = new [];
var PkgResVer = new [];
var PkgResDirs = new [];
var PkgResLibs = new [];
var PkgResSeen = new [];
var PkgResRoot = nil;

// validate one dependency declaration and resolve its effective location
fun pkgDecl(parentDir, m, name, tag)
  if not name.match(/^[a-z][a-z0-9_-]*$/) then
    raise tag & ": invalid dependency name '" & name & "'";
  end if;
  var d = nil;
  if m.dependencies <> nil then d = m.dependencies[name]; end if;
  if d = nil then
    raise tag & ": dependency '" & name & "' is not declared in " & trimDir(parentDir);
  end if;
  var src = d.source or '';
  var ver = d.version or '';
  if src = '' then raise tag & ": dependency '" & name & "' has no source"; end if;
  var git = sourceIsGit(src);
  var eff = src;
  if not git then
    if ver <> '' then
      raise tag & ": path dependency '" & name & "' cannot have a version";
    end if;
    eff = HostFullPath(trimDir(parentDir) & '/' & src);
    if IsWindows() then eff = eff.replace(92.toChar(), '/'); end if;
  end if;
  var r = new [];
  r.src = src;
  r.ver = ver;
  r.git = git;
  r.eff = eff;
  result = r;
end fun;

fun pkgResolve(parentDir, m, name, tag, rejectQuote)
  var decl = pkgDecl(parentDir, m, name, tag);
  var src = decl.src;
  var ver = decl.ver;
  var git = decl.git;
  var eff = decl.eff;
  var k = PkgResSeen[name];
  if k <> nil then
    var ki = k - 1;
    var seen = nil;
    if PkgResRoot <> nil then seen = PkgResRoot[name]; end if;
    if PkgResSrc[ki] <> eff or not pkgVerOK(ver, seen) then
      raise tag & ": version conflict for '" & name & "'";
    end if;
    return;
  end if;
  var r = nil;
  if PkgResRoot <> nil then r = PkgResRoot[name]; end if;
  if r = nil then
    raise tag & ": package '" & name & "' is not installed; run 'fun package tidy'";
  end if;
  if (r.source or '') <> eff or not pkgVerOK(ver, r) then
    raise tag & ": package '" & name & "' changed since tidy; run 'fun package tidy'";
  end if;
  var dir = eff;
  if git then
    var commit = r.commit or '';
    if commit = '' then raise tag & ": resolved commit for '" & name & "' is missing"; end if;
    dir = cacheDirFor(src, commit);
  end if;
  if not UtilIsDir(dir) then
    raise tag & ": cache for '" & name & "' is missing; run 'fun package tidy'";
  end if;
  var lib = readLib(dir, name);
  var lp = trimDir(dir) & '/' & lib;
  if rejectQuote and lp.subpos("'") >= 0 then
    raise tag & ": dependency path cannot contain a quote";
  end if;
  var idx = PkgResNames.@count();
  PkgResNames.@add(name);
  PkgResSrc.@add(eff);
  PkgResVer.@add(ver);
  PkgResDirs.@add(dir);
  PkgResLibs.@add(lp);
  PkgResSeen[name] = idx + 1;

  var m2 = readPkg(dir);
  var names = depNamesOf(dir);
  var i = 0;
  while i < names.@count() do
    pkgResolve(dir, m2, names[i], tag, rejectQuote);
    i += 1;
  end do;
end fun;

fun pkgResGraph(m, rootDir, tag, rejectQuote)
  PkgResRoot = m.resolved;
  var names = depNamesOf(rootDir);
  var i = 0;
  while i < names.@count() do
    pkgResolve(rootDir, m, names[i], tag, rejectQuote);
    i += 1;
  end do;
end fun;
