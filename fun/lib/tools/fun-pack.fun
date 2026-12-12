// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// fun-pack: bundle a project into ONE executable -- the runtime (funcmd) with
// a zip payload and a 16-byte trailer ('FUNBUNDL' + payload size) appended.
// funcmd's UnpackBundle() extracts it to a temp directory at startup, chdirs
// there and runs the entry script, so the packaged app is a single file.
//
//     fun pack [entry.fun] -o <out>
//
// With package.fun in the cwd the entry defaults to the manifest bin, paths
// are project-relative, and dependencies come from the manifest's resolved
// block (written by `fun package tidy`): they are bundled under
// '.funpack/packages/<name>/' and exposed through root-level shims.
//
// `fun pack` runs this tool through the interpreter; invoking it directly
// (funcmd <path-to>/fun-pack.fun ...) works too, from any working directory.
//
// The payload always holds the entry and its transitive `use` dependencies
// (located by scanning the sources). Resources and other data files are added
// explicitly with -a, which takes one file or a whole directory:
//
//     fun pack main.fun -o dist/app -a public -a assets/logo.png
//
// An added path must sit inside the project root (the entry's directory, or
// the package directory when package.fun is present) and keeps its
// root-relative path, so `-a public` serves the same 'public/...'
// paths the script uses at development time. Dependencies outside the root
// (e.g. use 'fun/lib/lib-json.fun') keep their repository-relative path, and
// bare stdlib names (use 'lib-x.fun') are also placed at the payload root.
// Files embedded with `use ':file' as id` (parse-time embedding: templates,
// tables, syntax files) are bundled automatically, stdlib ones included.
// '.funpack/entry' records the entry path.
//
// At run time the process working directory is the extracted payload root, so
// relative reads behave as in development; relative *writes* land in the temp
// directory and are removed with it on exit. On Windows the output name gets an
// '.exe' suffix when missing, and the runtime support DLLs that ship next to
// funcmd (pcre3.dll is a static import; ffi.dll for getapi, ...) are copied
// into the output directory, so a Windows result is the exe plus those DLLs.
//
// Files that already carry a bundle trailer are skipped, so re-packing in the
// same directory does not swallow earlier builds.
//
// Each entry records its CRC32, so standard unzip tools can verify the
// payload and the bundled runtime rejects a damaged archive. v0 still writes
// STORE (uncompressed) entries only; bundles made before this change carry a
// zero CRC and remain readable (a zero CRC is treated as "not recorded").
// `use` names must be plain string literals (computed/conditional uses are
// not scanned); '.git', '.DS_Store' and 'Thumbs.db' are not packed.
//
// The package-model import is resolved against this file's location, so the
// tool still runs from any working directory.
use 'fun-package-model.fun';

var _bs = 92.toChar();   // a single backslash: '\\' is TWO characters in Fun
var _facts = 'host'.arg().getJson(fd: true);
var _isWin = _facts.os = 'windows';
var _isMac = _facts.os = 'macos';

// --- dependency graph (resolved by `fun package tidy`) --------------------
var _depUse = new [];

// --- arguments -----------------------------------------------------------
// 1.arg() is this script, the first user argument is 2.arg()
var selfPath = 1.arg();

// A package.fun in the cwd supplies the default entry and the project root.
// Dependencies are not bundled yet; refusing is better than a broken bundle.
var pkg = nil;
var hasPkg = false;
try
  var probe = 'package.fun'.load();
  hasPkg = probe <> '';
except
  hasPkg = false;
end try;
if hasPkg then
  pkg = 'package.fun'.compile().package();
  if pkg.dependencies <> nil and pkg.dependencies.@count() > 0 then
    pkgResGraph(pkg, HostCurrPath(), 'pack', false);
    var ri = 0;
    while ri < PkgResNames.@count() do
      _depUse[PkgResNames[ri] & '.fun'] = PkgResLibs[ri];
      ri += 1;
    end do;
  end if;
end if;

var entry = 2.arg();
var ai = 2;
if entry <> '' and entry.substr(0, 1) <> '-' then
  ai = 3;
elsif hasPkg then
  entry = pkg.bin;
  if entry = nil or entry = '' then
    raise "pack: package '" & (pkg.name or '?') & "' has no bin entry";
  end if;
else
  raise 'usage: fun pack <entry.fun> [-o <out>] [-a <file-or-dir>]';
end if;
if _isWin then entry = entry.replace(_bs, '/'); end if;
if hasPkg and (entry.subpos('..') >= 0 or entry.match(/^([a-zA-Z]:|\x2f)/)) then
  raise 'pack: the entry must be relative to the package directory';
end if;

var outFile = '';
var adds = new [];   // -a paths, in command-line order
while ai.arg() <> '' do
  if ai.arg() = '-o' then
    outFile = (ai + 1).arg();
    if outFile = '' then raise '-o needs a value'; end if;
    if _isWin then outFile = outFile.replace(_bs, '/'); end if;
    ai += 2;
  elsif ai.arg() = '-a' then
    var av = (ai + 1).arg();
    if av = '' then raise '-a needs a value'; end if;
    if _isWin then av = av.replace(_bs, '/'); end if;
    adds.@add(av);
    ai += 2;
  else
    raise 'unknown argument: ' & ai.arg();
  end if;
end do;
if outFile = '' then
  outFile = baseName(entry).replace(/\.\w+$/, '');
end if;
if _isWin then
  var ob = baseName(outFile);
  if ob.length() < 4 or ob.substr(ob.length() - 4).lower() <> '.exe' then
    outFile &= '.exe';
  end if;
end if;

fun dirname(p)
  result = p.replace(/[^\x2f]*+$/, '');
end fun;

// d ends with '/': 'R/fun/lib/tools/' -> 'R/fun/lib/'
fun parentDir(d)
  result = dirname(d.substr(0, d.length() - 1));
end fun;

// fun-pack.fun lives in <repo>/fun/lib/tools: the repo dirs follow from it
if _isWin then selfPath = selfPath.replace(_bs, '/'); end if;
var toolsDir = dirname(selfPath);
var libDir   = parentDir(toolsDir);
var repoRoot = parentDir(parentDir(libDir));
var root     = '';
if not hasPkg then root = dirname(entry); end if;   // manifest: paths are already project-relative

// --- files ---------------------------------------------------------------
var seen  = new [];   // zip path -> true
var files = new [];   // [src: host path, zip: payload path]
var warns = new [];

fun depPayload(src)
  var s = src;
  if _isWin then s = s.replace(_bs, '/'); end if;
  var i = 0;
  while i < PkgResDirs.@count() do
    var d = trimDir(PkgResDirs[i]);
    if s.substr(0, d.length() + 1) = d & '/' then
      result = '.funpack/packages/' & PkgResNames[i] & '/' & s.substr(d.length() + 1);
      return;
    end if;
    i += 1;
  end do;
  result = '';
end fun;

fun addFile(src, zipPath)
  var zp = zipPath;
  var dp = depPayload(src);
  if dp <> '' then zp = dp; end if;
  if seen[zp] <> nil then return; end if;
  seen[zp] = true;
  // new [] + field assignment, not a [src: ..] literal: object literals in a
  // function body are one shared instance, mutated on every call.
  var e = new [];
  e.src = src;
  e.zip = zp;
  files.@add(e);
end fun;

fun relFor(p)
  result = '';
  if root = '' then
    // entry was a bare name: walked paths come as './x', deps as absolute
    // (repo-relative) or as-is
    if p.substr(0, 2) = './' then
      result = p.substr(2);
    elsif repoRoot <> '' and p.substr(0, repoRoot.length()) = repoRoot then
      result = p.substr(repoRoot.length());
    else
      result = p;
    end if;
  elsif p.substr(0, root.length()) = root then
    result = p.substr(root.length());
  elsif repoRoot <> '' and p.substr(0, repoRoot.length()) = repoRoot then
    result = p.substr(repoRoot.length());
  elsif repoRoot = '' then
    result = p;
  else
    result = baseName(p);
  end if;
  if result.substr(0, 2) = './' then result = result.substr(2); end if;
end fun;

// --- collect project tree + dependency graph -----------------------------
// the output file is skipped when it sits inside the project root (re-packing
// a previous build must not swallow it)
var outRel = '';
if outFile.substr(0, root.length()) = root then
  outRel = outFile.substr(root.length());
  if outRel.substr(0, 2) = './' then outRel = outRel.substr(2); end if;
end if;

fun walk(dir)
  var names = UtilListDir(dir);
  var ni = 0;
  while ni < names.@count() do
    var nm = names[ni];
    ni += 1;
    if nm <> '.git' and nm <> '.DS_Store' and nm <> 'Thumbs.db' then
      var p = dir & nm;
      if UtilIsDir(p) then
        walk(p & '/');
      elsif relFor(p) <> outRel then
        addFile(p, relFor(p));
      end if;
    end if;
  end do;
end fun;

// Resolve one `use` name the way parse.pas does: on macOS/Linux try the host
// variants first ('-darwin'/'-lnx', then '-unx'), keeping the literal when no
// variant file exists.
// NOTE: plain statements on purpose - expressions inside an array literal are
// evaluated on the first call only, so a candidate array would go stale.
fun tryPaths(nm, importer)
  result = '';
  var t = dirname(importer) & nm;
  if result = '' and UtilExists(t) then result = t; end if;
  t = root & nm;
  if result = '' and UtilExists(t) then result = t; end if;
  t = repoRoot & nm;
  if result = '' and UtilExists(t) then result = t; end if;
  t = libDir & nm;
  if result = '' and UtilExists(t) then result = t; end if;
  if result = '' and UtilExists(nm) then result = nm; end if;
  if result = '' and nm.subpos('/') < 0 and _depUse[nm] <> nil then result = _depUse[nm]; end if;
end fun;

fun endsWith(s, tail)
  result = s.length() >= tail.length() and s.substr(s.length() - tail.length()) = tail;
end fun;

fun resolveUse(name, importer)
  result = '';
  if not _isWin and endsWith(name, '.fun') then
    var stem = name.replace(/\.fun$/, '');
    if _isMac then
      result = tryPaths(stem & '-darwin.fun', importer);
    else
      result = tryPaths(stem & '-lnx.fun', importer);
    end if;
    if result = '' then result = tryPaths(stem & '-unx.fun', importer); end if;
  end if;
  if result = '' then result = tryPaths(name, importer); end if;
end fun;

var noScan = new [];   // embedded data files must not be scanned as modules

// `use ':file' as id` embeds a file at parse time (templates, tables, syntax
// files). Bundle it where the parser will look it up: project-relative, or
// repo-relative for stdlib data; bare names also get a payload-root copy.
fun addEmbed(name, importer)
  if name.substr(0, 1) = '/' or name.substr(1, 1) = ':' then
    warns.@add('cannot bundle absolute path :' & name & ' (from ' & importer & ')');
    return;
  end if;
  var resolved = tryPaths(name, importer);
  if resolved = '' then
    warns.@add('cannot resolve :' & name & ' (from ' & importer & ')');
    return;
  end if;
  var zp = depPayload(resolved);
  if zp = '' then
    zp = relFor(resolved);
    if zp = '' or zp.substr(0, 1) = '/' or zp.substr(0, 3) = '../' or zp.substr(1, 1) = ':' then
      warns.@add('cannot place :' & name & ' (' & resolved & ')');
      return;
    end if;
  end if;
  noScan[resolved] = true;
  addFile(resolved, zp);
  if name.subpos('/') < 0 and depPayload(resolved) = '' then
    addFile(resolved, baseName(resolved));
  end if;
end fun;

var scanned = new [];
fun scanFile(src)
  if scanned[src] <> nil or noScan[src] <> nil then return; end if;
  scanned[src] = true;
  if not endsWith(src, '.fun') then return; end if;
  var text = src.load();
  var i = 0;
  while i < text.length() do
    var k = text.substr(i).subpos("use '");
    if k < 0 then exit; end if;
    var st = i + k + 5;
    var en = text.substr(st).subpos("'");
    if en < 0 then exit; end if;
    var name = text.substr(st, en);
    i = st + en + 1;
    if name <> '' then
      if name.substr(0, 1) = ':' then
        addEmbed(name.substr(1), src);
      else
        var resolved = resolveUse(name, src);
        if resolved = '' then
          warns.@add('cannot resolve ' & name & ' (from ' & src & ')');
        else
          addFile(resolved, relFor(resolved));
          if name.subpos('/') < 0 and _depUse[name] = nil then
            addFile(resolved, baseName(resolved));
          end if;
          scanFile(resolved);
        end if;
      end if;
    end if;
  end do;
end fun;

addFile(entry, entry.substr(root.length()));
var ai2 = 0;
while ai2 < adds.@count() do
  var ap = adds[ai2];
  ai2 += 1;
  if ap.substr(0, 2) = './' then ap = ap.substr(2); end if;
  if ap = '.' then
    var wd = root;
    if wd = '' then wd = './'; end if;
    walk(wd);
  else
    if hasPkg and (ap.match(/^([a-zA-Z]:|\x2f)/) or ap.subpos('..') >= 0) then
      raise '-a path must be inside the project directory: ' & ap;
    end if;
    if ap.substr(0, root.length()) <> root then
      raise '-a path must be inside the project root (' & root & '): ' & ap;
    end if;
    var ad = ap;
    if ad.substr(ad.length() - 1) <> '/' then ad &= '/'; end if;
    if UtilIsDir(ad) then walk(ad); else addFile(ap, relFor(ap)); end if;
  end if;
end do;
var fi = 0;
var pi = 0;
while pi < PkgResNames.@count() do
  var plib = PkgResLibs[pi];
  var prel = plib.substr(trimDir(PkgResDirs[pi]).length() + 1);
  addFile(plib, '.funpack/packages/' & PkgResNames[pi] & '/' & prel);
  pi += 1;
end do;

while fi < files.@count() do
  scanFile(files[fi].src);
  fi += 1;
end do;

// --- zip (STORE entries with CRC32, little-endian fields) ------------------
var _crcTab = new [];
var _crcAt = 0;
while _crcAt < 256 do
  var c = _crcAt;
  var k = 0;
  while k < 8 do
    if (c bit and 1) <> 0 then
      c = 0xEDB88320 bit xor (c >> 1);
    else
      c = c >> 1;
    end if;
    c = c bit and 0xFFFFFFFF;
    k += 1;
  end do;
  _crcTab.@add(c);
  _crcAt += 1;
end do;

fun crc32(s)
  var c = 0xFFFFFFFF;
  var i = 0;
  var n = s.length();
  while i < n do
    c = (c >> 8) bit xor _crcTab[(c bit xor s.toByte(i)) bit and 255];
    c = c bit and 0xFFFFFFFF;
    i += 1;
  end do;
  result = (c bit xor 0xFFFFFFFF) bit and 0xFFFFFFFF;
end fun;

fun le32(v)
  v = v bit and 0xFFFFFFFF;
  result = (v bit and 255).toChar() &
           ((v >> 8) bit and 255).toChar() &
           ((v >> 16) bit and 255).toChar() &
           ((v >> 24) bit and 255).toChar();
end fun;

fun le16(v)
  result = le32(v).substr(0, 2);
end fun;

fun le64(v)
  result = le32(v) & 0.toChar().x(4);   // payloads stay below 4 GiB
end fun;

var z = '';
var centrals = '';
var zipN = 0;
fun zipAdd(zipPath, data)
  var nl = zipPath.length();
  var sz = data.length();
  var crc = crc32(data);
  var off = z.length();
  zipN += 1;
  z &= le32(0x04034B50) & le16(20) & le16(0) & le16(0) & le16(0) & le16(0) &
       le32(crc) & le32(sz) & le32(sz) & le16(nl) & le16(0) & zipPath & data;
  centrals &= le32(0x02014B50) & le16(20) & le16(20) & le16(0) & le16(0) &
              le16(0) & le16(0) & le32(crc) & le32(sz) & le32(sz) &
              le16(nl) & le16(0) & le16(0) & le16(0) & le16(0) &
              le32(0) & le32(off) & zipPath;
end fun;

var si = 0;
while si < PkgResNames.@count() do
  var srel = PkgResLibs[si].substr(trimDir(PkgResDirs[si]).length() + 1);
  var sname = PkgResNames[si] & '.fun';
  if seen[sname] <> nil then
    warns.@add("dependency '" & PkgResNames[si] & "' shadows project file " & sname);
  else
    zipAdd(sname, "use '.funpack/packages/" & PkgResNames[si] & '/' & srel & "';" & 10.toChar());
  end if;
  si += 1;
end do;
zipAdd('.funpack/entry', entry.substr(root.length()));
var zf = 0;
while zf < files.@count() do
  var data = files[zf].src.load(cp: 0xffff);
  var n = data.length();
  // an earlier build in the same tree: skip, do not nest bundles
  if n < 16 or data.substr(n - 16, 8) <> 'FUNBUNDL' then
    zipAdd(files[zf].zip, data);
  end if;
  zf += 1;
end do;
var cdOff = z.length();
var cdLen = centrals.length();
z &= centrals;
z &= le32(0x06054B50) & le16(0) & le16(0) &
     le16(zipN) & le16(zipN) &
     le32(cdLen) & le32(cdOff) & le16(0);

// --- one file out: runtime + payload + trailer ---------------------------
outFile.save(0.arg().load(cp: 0xffff), cp: 0xffff);
outFile.save(z, cp: 0xffff, append: true);
outFile.save('FUNBUNDL' & le64(z.length()), cp: 0xffff, append: true);
if not _isWin then
  try
    LibC().getapi('chmod', 'si:i')(outFile, 0x1ED);   // 0755
  except
  end try;
end if;

// Windows: the runtime links against support DLLs that must sit next to the
// executable (pcre3.dll is a static import, so the loader needs it at start),
// so copy the ones shipped next to funcmd into the output directory.
if _isWin then
  var exePath = 0.arg();
  exePath = exePath.replace(_bs, '/');
  var rtDir  = dirname(exePath);
  var outDir = dirname(outFile);
  var di = 0;
  var dlls = new [];
  dlls.@add('pcre3.dll');
  dlls.@add('ffi.dll');
  dlls.@add('libffi-8.dll');
  dlls.@add('zlib1.dll');
  dlls.@add('libtcc.dll');
  dlls.@add('tcc.dll');
  var copied = '';
  while di < dlls.@count() do
    var dsrc = rtDir & dlls[di];
    var data = '';
    try
      data = dsrc.load(cp: 0xffff);   // a present file; no exists()/find() here
    except
      data = '';
    end try;
    if data <> '' then
      (outDir & dlls[di]).save(data, cp: 0xffff);
      copied &= ' ' & dlls[di];
    end if;
    di += 1;
  end do;
  if copied <> '' then ?. 'runtime dlls:' & copied; end if;
end if;

var wi = 0;
while wi < warns.@count() do
  ?. 'warning: ' & warns[wi];
  wi += 1;
end do;
?. 'packed ' & zipN & ' files into ' & outFile &
   ' (' & z.length() & ' bytes payload)';
