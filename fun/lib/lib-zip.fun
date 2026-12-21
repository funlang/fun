// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// lib-zip: zip container reading, extraction and writing.
//
// This is the container layer only. Compression comes from lib-zlib: STORE
// entries are copied as-is and DEFLATE entries use lib-zlib's raw inflate and
// deflate (windowBits = -15). There is no encryption, no 7z/rar and no split
// archive support; ZIP64 is read for archives that need it, but writing stays
// below 4 GiB and 65535 entries.
//
//     use 'lib-zip.fun';
//
//     var z = ZipOpenFile('assets.zip');
//     for i = 0 to z.entries().@count() - 1 do ?. z.entries()[i].name; end do;
//     var text = z.read('readme.txt');
//     z.extract('out', [overwrite: true]);
//
//     var w = ZipWriter([level: 6]);       // level 0 (default) = STORE
//     w.add('readme.txt', 'hello');
//     w.addFile('data.bin', 'data.bin');
//     w.addDir('logs/');
//     w.save('bundle.zip');
//
// `fun-pack` writes STORE entries only, because the bundled runtime's
// UnpackBundle reads STORE only. A ZipWriter with the default options keeps
// that output byte-identical. Entry names are stored as given and use '/' as
// the separator; `add` does not rewrite backslashes. Non-ASCII names can be
// flagged UTF-8 with `utf8: true` (fun-pack leaves the flag clear so its
// payload stays unchanged).
//
// Extraction treats the archive as untrusted: absolute paths, drive letters,
// backslashes and empty/'.'/'..' segments are rejected before anything is
// written, and an existing target is an error unless overwrite is true.
//
// The DOS timestamp stored in a zip is local wall-clock time with two-second
// granularity. This module stores and exposes it as UTC for determinism. Use
// `entry.mtime` (Unix seconds) when you need a portable value.
use 'lib-zlib.fun';
use 'lib-path.fun';
use 'lib-host.fun';
use 'fs.fun';

//--------------------------------------------------------------
// CRC32 (IEEE, the zip polynomial) and little-endian helpers
//--------------------------------------------------------------
var _zipCrcTab = new [];

fun _zipCrcInit()
  if _zipCrcTab.@count() > 0 then return; end if;
  for n = 0 to 255 do
    var c = n;
    for k = 0 to 7 do
      if (c bit and 1) <> 0 then
        c = 0xEDB88320 bit xor (c >> 1);
      else
        c = c >> 1;
      end if;
      c = c bit and 0xFFFFFFFF;
    end do;
    _zipCrcTab.@add(c);
  end do;
end fun;

fun ZipCrc32(s)
  _zipCrcInit();
  var c = 0xFFFFFFFF;
  var i = 0;
  var n = s.length();
  while i < n do
    c = (c >> 8) bit xor _zipCrcTab[(c bit xor s.toByte(i)) bit and 255];
    c = c bit and 0xFFFFFFFF;
    i += 1;
  end do;
  result = (c bit xor 0xFFFFFFFF) bit and 0xFFFFFFFF;
end fun;

fun _zipR16(s, off)
  result = s.toByte(off) + s.toByte(off + 1) * 256;
end fun;

fun _zipR32(s, off)
  result = s.toByte(off) +
           s.toByte(off + 1) * 256 +
           s.toByte(off + 2) * 65536 +
           s.toByte(off + 3) * 16777216;
end fun;

fun _zipR64(s, off)
  result = _zipR32(s, off) + _zipR32(s, off + 4) * 4294967296;
end fun;

fun _zipW16(v)
  v = v bit and 0xFFFF;
  result = (v bit and 255).toChar() & ((v >> 8) bit and 255).toChar();
end fun;

fun _zipW32(v)
  v = v bit and 0xFFFFFFFF;
  result = (v bit and 255).toChar() &
           ((v >> 8) bit and 255).toChar() &
           ((v >> 16) bit and 255).toChar() &
           ((v >> 24) bit and 255).toChar();
end fun;

//--------------------------------------------------------------
// options
//--------------------------------------------------------------
fun _zipOpt(opts, k)
  if opts = nil then result = nil; return; end if;
  result = opts[k];
end fun;

fun _zipBool(opts, k, d)
  var v = _zipOpt(opts, k);
  if v.type() = 0 then result = d; return; end if;
  if v.type() = 11 then result = v; else result = not not v; end if;
end fun;

fun _zipIntOpt(opts, k, d)
  var v = _zipOpt(opts, k);
  if v = nil then result = d; return; end if;
  if v.type() <> 3 then raise 'zip: ' & k & ' must be an integer'; end if;
  result = v;
end fun;

//--------------------------------------------------------------
// DOS date/time (UTC)
//--------------------------------------------------------------
fun _zipDaysFromCivil(y, m, d)
  if m <= 2 then y -= 1; end if;
  var era;
  if y >= 0 then era = y div 400; else era = (y - 399) div 400; end if;
  var yoe = y - era * 400;
  var mp;
  if m > 2 then mp = m - 3; else mp = m + 9; end if;
  var doy = (153 * mp + 2) div 5 + d - 1;
  var doe = yoe * 365 + yoe div 4 - yoe div 100 + doy;
  result = era * 146097 + doe - 719468;
end fun;

fun _zipCivil(days)
  var z = days + 719468;
  var era;
  if z >= 0 then era = z div 146097; else era = (z - 146096) div 146097; end if;
  var doe = z - era * 146097;
  var yoe = (doe - doe div 1460 + doe div 36524 - doe div 146096) div 365;
  var y = yoe + era * 400;
  var doy = doe - (365 * yoe + yoe div 4 - yoe div 100);
  var mp = (5 * doy + 2) div 153;
  var d = doy - (153 * mp + 2) div 5 + 1;
  var m;
  if mp < 10 then m = mp + 3; else m = mp - 9; end if;
  if m <= 2 then y += 1; end if;
  result = new [y: y, m: m, d: d];
end fun;

// nil means "no timestamp" (DOS zero), which is what fun-pack has always
// written and what keeps its payload byte-identical.
fun _zipDos(unix)
  if unix = nil then
    result = new [date: 0, time: 0];
    return;
  end if;
  var days = unix div 86400;
  var rem = unix mod 86400;
  if rem < 0 then rem += 86400; days -= 1; end if;
  var civil = _zipCivil(days);
  var y = civil['y'];
  var mo = civil['m'];
  var d = civil['d'];
  if y < 1980 then
    result = new [date: 0, time: 0];
    return;
  end if;
  if y > 2107 then
    result = new [date: (((2107 - 1980) << 9) bit or (12 << 5) bit or 31), time: ((23 << 11) bit or (59 << 5) bit or 29)];
    return;
  end if;
  var h = rem div 3600;
  var mi = (rem mod 3600) div 60;
  var s = rem mod 60;
  result = new [
    date: (((y - 1980) << 9) bit or (mo << 5) bit or d),
    time: ((h << 11) bit or (mi << 5) bit or (s div 2))
  ];
end fun;

fun _zipUnixFromDos(dosDate, dosTime)
  var y = 1980 + ((dosDate >> 9) bit and 0x7F);
  var mo = (dosDate >> 5) bit and 0x0F;
  var d = dosDate bit and 0x1F;
  var h = (dosTime >> 11) bit and 0x1F;
  var mi = (dosTime >> 5) bit and 0x3F;
  var s = (dosTime bit and 0x1F) * 2;
  if mo < 1 then mo = 1; end if;
  if d < 1 then d = 1; end if;
  result = _zipDaysFromCivil(y, mo, d) * 86400 + h * 3600 + mi * 60 + s;
end fun;

//--------------------------------------------------------------
// path safety
//--------------------------------------------------------------
// '' when name is not a safe relative path. Mirrors the runtime's bundle
// unpacker: no absolute path, no drive letter, no backslash, no empty, '.' or
// '..' segment. A trailing slash is caller-stripped.
fun _zipSafeRel(name)
  result = '';
  if name = nil or name = '' then return; end if;
  if name.subpos(':') >= 0 or name.subpos(92.toChar()) >= 0 then return; end if;
  if name.substr(0, 1) = '/' then return; end if;
  var rest = name;
  var out = '';
  while rest <> '' do
    var k = rest.subpos('/');
    var seg;
    if k >= 0 then
      seg = rest.substr(0, k);
      rest = rest.substr(k + 1);
    else
      seg = rest;
      rest = '';
    end if;
    if seg = '' or seg = '.' or seg = '..' then return; end if;
    if out = '' then out = seg; else out = out & '/' & seg; end if;
  end do;
  result = out;
end fun;

//--------------------------------------------------------------
// reader
//--------------------------------------------------------------
class _ZipArchive()
  var src = '';
  var parsed = false;
  var items = new [];

  fun _ensure()
    if this.parsed then return; end if;
    this.parsed = true;
    this._parse();
  end fun;

  fun _parse()
    var n = this.src.length();
    if n < 22 then raise 'zip: not a zip archive (too short)'; end if;
    var lo = n - 22 - 65535;
    if lo < 0 then lo = 0; end if;
    var eocd = -1;
    var i = n - 22;
    while i >= lo do
      if _zipR32(this.src, i) = 0x06054B50 then eocd = i; end if;
      exit when eocd >= 0;
      i -= 1;
    end do;
    if eocd < 0 then raise 'zip: end of central directory not found'; end if;
    var count = _zipR16(this.src, eocd + 10);
    var cdSize = _zipR32(this.src, eocd + 12);
    var cdOff = _zipR32(this.src, eocd + 16);
    if count = 0xFFFF or cdSize = 0xFFFFFFFF or cdOff = 0xFFFFFFFF then
      var loc = eocd - 20;
      if loc >= 0 and _zipR32(this.src, loc) = 0x07064B50 then
        var z64 = _zipR64(this.src, loc + 8);
        if z64 >= 0 and z64 + 56 <= n and _zipR32(this.src, z64) = 0x06064B50 then
          count = _zipR64(this.src, z64 + 32);
          cdSize = _zipR64(this.src, z64 + 40);
          cdOff = _zipR64(this.src, z64 + 48);
        end if;
      end if;
    end if;
    if cdOff < 0 or cdSize < 0 or cdOff + cdSize > n then
      raise 'zip: central directory out of range';
    end if;
    if count < 0 or count > 10000000 then raise 'zip: implausible entry count'; end if;
    var off = cdOff;
    var k = 0;
    while k < count do
      if off + 46 > n or _zipR32(this.src, off) <> 0x02014B50 then
        raise 'zip: bad central directory entry';
      end if;
      var flags = _zipR16(this.src, off + 8);
      var method = _zipR16(this.src, off + 10);
      var dosTime = _zipR16(this.src, off + 12);
      var dosDate = _zipR16(this.src, off + 14);
      var crc = _zipR32(this.src, off + 16);
      var compSize = _zipR32(this.src, off + 20);
      var size = _zipR32(this.src, off + 24);
      var nameLen = _zipR16(this.src, off + 28);
      var extraLen = _zipR16(this.src, off + 30);
      var commentLen = _zipR16(this.src, off + 32);
      var extAttr = _zipR32(this.src, off + 38);
      var localOff = _zipR32(this.src, off + 42);
      var stopAt = off + 46 + nameLen + extraLen + commentLen;
      if stopAt > n then raise 'zip: truncated central directory entry'; end if;
      var name = this.src.substr(off + 46, nameLen);
      var extra = this.src.substr(off + 46 + nameLen, extraLen);
      if size = 0xFFFFFFFF or compSize = 0xFFFFFFFF or localOff = 0xFFFFFFFF then
        var j = 0;
        while j + 4 <= extra.length() do
          var id = _zipR16(extra, j);
          var sz = _zipR16(extra, j + 2);
          if id = 1 then
            var p = j + 4;
            if size = 0xFFFFFFFF and p + 8 <= extra.length() then
              size = _zipR64(extra, p);
              p += 8;
            end if;
            if compSize = 0xFFFFFFFF and p + 8 <= extra.length() then
              compSize = _zipR64(extra, p);
              p += 8;
            end if;
            if localOff = 0xFFFFFFFF and p + 8 <= extra.length() then
              localOff = _zipR64(extra, p);
            end if;
          end if;
          j += 4 + sz;
        end do;
      end if;
      var isDir = false;
      if name.length() > 0 and name.substr(name.length() - 1, 1) = '/' then isDir = true; end if;
      var mtime = _zipUnixFromDos(dosDate, dosTime);
      this.items.@add(new [
        name: name,
        method: method,
        flags: flags,
        crc: crc,
        size: size,
        compSize: compSize,
        offset: localOff,
        mode: (extAttr >> 16) bit and 0xFFFF,
        extAttr: extAttr,
        dosTime: dosTime,
        dosDate: dosDate,
        mtime: mtime,
        isDir: isDir
      ]);
      off = stopAt;
      k += 1;
    end do;
  end fun;

  fun entries()
    this._ensure();
    result = this.items;
  end fun;

  fun names()
    this._ensure();
    result = new [];
    for i = 0 to this.items.@count() - 1 do result.@add(this.items[i].name); end do;
  end fun;

  fun entry(name)
    this._ensure();
    result = nil;
    for i = 0 to this.items.@count() - 1 do
      if this.items[i].name = name then result = this.items[i]; return; end if;
    end do;
  end fun;

  fun has(name)
    result = this.entry(name) <> nil;
  end fun;

  fun _readEntry(e)
    var n = this.src.length();
    var off = e.offset;
    if off < 0 or off + 30 > n then raise 'zip: local header out of range'; end if;
    if _zipR32(this.src, off) <> 0x04034B50 then raise 'zip: bad local header'; end if;
    var nameLen = _zipR16(this.src, off + 26);
    var extraLen = _zipR16(this.src, off + 28);
    var start = off + 30 + nameLen + extraLen;
    if start + e.compSize > n then raise 'zip: truncated entry data'; end if;
    var comp = this.src.substr(start, e.compSize);
    var data = comp;
    if e.method = 8 then
      data = inflate(comp);
    elsif e.method <> 0 then
      raise 'zip: unsupported compression method ' & e.method;
    end if;
    if data.length() <> e.size then
      raise 'zip: size mismatch for ' & e.name;
    end if;
    if ZipCrc32(data) <> e.crc then
      raise 'zip: CRC mismatch for ' & e.name;
    end if;
    result = data;
  end fun;

  fun read(x)
    this._ensure();
    var e = x;
    if x.type() = 8 then e = this.entry(x); end if;
    if e = nil then raise 'zip: entry not found: ' & ('' & x); end if;
    if (e.flags bit and 1) <> 0 then raise 'zip: encrypted entries are not supported'; end if;
    result = this._readEntry(e);
  end fun;

  fun verify()
    this._ensure();
    for i = 0 to this.items.@count() - 1 do
      var e = this.items[i];
      if (e.flags bit and 1) <> 0 then raise 'zip: encrypted entries are not supported'; end if;
      this._readEntry(e);
    end do;
    result = true;
  end fun;

  fun extract(dir, opts)
    this._ensure();
    if dir = nil or dir = '' then raise 'zip: extract directory required'; end if;
    var overwrite = _zipBool(opts, 'overwrite', false);
    var count = 0;
    for i = 0 to this.items.@count() - 1 do
      var e = this.items[i];
      if (e.flags bit and 1) <> 0 then raise 'zip: encrypted entries are not supported'; end if;
      var name = e.name;
      if e.isDir then
        while name.length() > 0 and name.substr(name.length() - 1, 1) = '/' do
          name = name.substr(0, name.length() - 1);
        end do;
      end if;
      var rel = _zipSafeRel(name);
      if rel = '' then raise 'zip: unsafe entry path: ' & e.name; end if;
      var relNative = PathFromSlash(rel);
      var target = PathJoin([dir, relNative]);
      if e.isDir then
        if not fs.mkdirAll(target) then raise 'zip: cannot create directory ' & target; end if;
      else
        if fs.exists(target) then
          if not overwrite then raise 'zip: target exists: ' & target; end if;
          if not fs.removeAll(target) then raise 'zip: cannot replace ' & target; end if;
        end if;
        var parent = PathDir(target);
        if parent <> '' and parent <> '.' and not fs.mkdirAll(parent) then
          raise 'zip: cannot create directory ' & parent;
        end if;
        var data = this._readEntry(e);
        target.save(data, cp: 0xffff);
        count += 1;
      end if;
    end do;
    result = count;
  end fun;
end class;

fun ZipOpen(data)
  if data = nil or data.type() <> 8 then raise 'zip: data must be a string'; end if;
  var z = _ZipArchive();
  z.src = data;
  result = z;
end fun;

fun ZipOpenFile(path)
  result = ZipOpen(path.load(cp: 0xffff));
end fun;

//--------------------------------------------------------------
// writer
//--------------------------------------------------------------
class _ZipWriter()
  var level = 0;
  var utf8 = false;
  var mtime = nil;
  var parts = new [];
  var items = new [];
  var offset = 0;
  var closed = false;
  var out = '';

  fun count()
    result = this.items.@count();
  end fun;

  fun add(path, data, opts)
    if this.closed then raise 'zip: writer is closed'; end if;
    if path = nil or path = '' then raise 'zip: entry name required'; end if;
    if path.substr(0, 1) = '/' or path.subpos(':') >= 0 or path.subpos(92.toChar()) >= 0 then
      raise 'zip: unsafe entry name: ' & path;
    end if;
    if this.items.@count() >= 65535 then raise 'zip: too many entries (max 65535)'; end if;
    if data = nil then data = ''; end if;
    if data.type() <> 8 then data = '' & data; end if;
    var isDir = _zipBool(opts, 'dir', false);
    if path.substr(path.length() - 1, 1) = '/' then isDir = true; end if;
    var mt = _zipOpt(opts, 'mtime');
    if mt = nil then mt = this.mtime; end if;
    var dt = _zipDos(mt);
    var method = 0;
    var comp = data;
    if not isDir and this.level > 0 and data.length() > 0 then
      method = 8;
      comp = deflate(data, this.level);
      if comp = nil or comp.length() = 0 then method = 0; comp = data; end if;
    end if;
    var size = data.length();
    var compSize = comp.length();
    if size > 0xFFFFFFFE or compSize > 0xFFFFFFFE or this.offset > 0xFFFFFFFE then
      raise 'zip: archive exceeds the 4 GiB / 65535 entry writer limit';
    end if;
    var crc = ZipCrc32(data);
    var flags = 0;
    if this.utf8 or _zipBool(opts, 'utf8', false) then flags = 0x0800; end if;
    var mode = _zipIntOpt(opts, 'mode', 0);
    var extAttr = (mode bit and 0xFFFF) << 16;
    if isDir then extAttr = extAttr bit or 0x10; end if;
    var localOff = this.offset;
    var rec = _zipW32(0x04034B50) & _zipW16(20) & _zipW16(flags) & _zipW16(method) &
              _zipW16(dt['time']) & _zipW16(dt['date']) &
              _zipW32(crc) & _zipW32(compSize) & _zipW32(size) &
              _zipW16(path.length()) & _zipW16(0) & path & comp;
    this.parts.@add(rec);
    this.offset += rec.length();
    var mt2 = _zipUnixFromDos(dt['date'], dt['time']);
    var e = new [
      name: path, method: method, flags: flags, crc: crc, size: size,
      compSize: compSize, offset: localOff, mode: mode, extAttr: extAttr,
      dosTime: dt['time'], dosDate: dt['date'], mtime: mt2,
      isDir: isDir
    ];
    this.items.@add(e);
    result = e;
  end fun;

  fun addFile(path, src, opts)
    result = this.add(path, src.load(cp: 0xffff), opts);
  end fun;

  fun addDir(path, opts)
    if path = nil or path = '' then raise 'zip: entry name required'; end if;
    if path.substr(path.length() - 1, 1) <> '/' then path = path & '/'; end if;
    result = this.add(path, '', opts);
  end fun;

  fun close()
    if this.closed then result = this.out; return; end if;
    this.closed = true;
    var n = this.items.@count();
    var cd = '';
    for i = 0 to n - 1 do
      var e = this.items[i];
      cd &= _zipW32(0x02014B50) & _zipW16(20) & _zipW16(20) & _zipW16(e.flags) &
            _zipW16(e.method) & _zipW16(e.dosTime) & _zipW16(e.dosDate) &
            _zipW32(e.crc) & _zipW32(e.compSize) & _zipW32(e.size) &
            _zipW16(e.name.length()) & _zipW16(0) & _zipW16(0) & _zipW16(0) &
            _zipW16(0) & _zipW32(e.extAttr) & _zipW32(e.offset) & e.name;
    end do;
    var body = '';
    for i = 0 to this.parts.@count() - 1 do body &= this.parts[i]; end do;
    var cdOff = body.length();
    this.out = body & cd &
               _zipW32(0x06054B50) & _zipW16(0) & _zipW16(0) &
               _zipW16(n) & _zipW16(n) & _zipW32(cd.length()) & _zipW32(cdOff) & _zipW16(0);
    result = this.out;
  end fun;

  fun save(path)
    path.save(this.close(), cp: 0xffff);
    result = true;
  end fun;
end class;

fun ZipWriter(opts)
  var w = _ZipWriter();
  w.level = _zipIntOpt(opts, 'level', 0);
  if w.level < 0 then w.level = 0; end if;
  if w.level > 9 then w.level = 9; end if;
  w.utf8 = _zipBool(opts, 'utf8', false);
  w.mtime = _zipOpt(opts, 'mtime');
  result = w;
end fun;
