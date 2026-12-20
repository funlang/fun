// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// lib-tar: tar container reading, extraction and writing.
//
// The container layer only. `gzip`/`gunzip` live in lib-zlib, so a .tar.gz is
// simply `gunzip(data)` followed by `TarOpen`, and `gzip(tarBytes)` for the
// other direction.
//
//     use 'lib-tar.fun';
//
//     var t = TarOpenFile('dist.tar');
//     for i = 0 to t.entries().@count() - 1 do ?. t.entries()[i].name; end do;
//     var text = t.read('readme.txt');
//     t.extract('out', [overwrite: true]);
//
//     var w = TarWriter();
//     w.add('readme.txt', 'hello');
//     w.addDir('logs');
//     w.addSymlink('latest', 'readme.txt');
//     w.save('bundle.tar');
//
// The writer emits POSIX ustar headers, GNU long-name ('L') and long-link
// ('K') records for names over 100/155 bytes, and does not write a global pax
// header. The reader accepts ustar, GNU long names and pax 'path'/'linkpath'
// records. Encrypted or compressed tar variants are not handled here; use
// lib-zlib's gunzip for .tar.gz.
//
// Extraction treats the archive as untrusted: absolute paths, drive letters,
// backslashes, empty/'.'/'..' segments and escaping symlink targets are
// rejected. Overwriting is off by default. Symbolic and hard links are created
// with libc on Unix; on Windows they raise instead of silently degrading.
use 'lib-zlib.fun';
use 'lib-path.fun';
use 'lib-host.fun';
use 'fs.fun';

var _tarBlock = 512;

//--------------------------------------------------------------
// options
//--------------------------------------------------------------
fun _tarOpt(opts, k)
  if opts = nil then result = nil; return; end if;
  result = opts[k];
end fun;

fun _tarBool(opts, k, d)
  var v = _tarOpt(opts, k);
  if v.type() = 0 then result = d; return; end if;
  if v.type() = 11 then result = v; else result = not not v; end if;
end fun;

fun _tarIntOpt(opts, k, d)
  var v = _tarOpt(opts, k);
  if v = nil then result = d; return; end if;
  if v.type() <> 3 then raise 'tar: ' & k & ' must be an integer'; end if;
  result = v;
end fun;

// Copy opts and force one key, so addDir/addSymlink keep caller options.
fun _tarMerge(opts, k, v)
  var o = new [];
  if opts <> nil then
    for a: b in opts do o[a] = b; end do;
  end if;
  o[k] = v;
  result = o;
end fun;

//--------------------------------------------------------------
// header fields
//--------------------------------------------------------------
// n - 1 octal digits followed by NUL.
fun _tarOct(v, n)
  var u = v;
  if u < 0 then u = 0; end if;
  var s = '';
  for i = 1 to n - 1 do
    s = (48 + u mod 8).toChar() & s;
    u = u div 8;
  end do;
  if u > 0 then raise 'tar: numeric field overflow'; end if;
  result = s & 0.toChar();
end fun;

// Checksum is conventionally six octal digits, NUL, space.
fun _tarOctSum(v)
  var u = v;
  var s = '';
  for i = 1 to 6 do
    s = (48 + u mod 8).toChar() & s;
    u = u div 8;
  end do;
  if u > 0 then raise 'tar: checksum overflow'; end if;
  result = s & 0.toChar() & ' ';
end fun;

fun _tarStr(s, n)
  var t = s or '';
  if t.length() > n then t = t.substr(0, n); end if;
  result = t & 0.toChar().x(n - t.length());
end fun;

fun _tarField(s, off, n)
  var t = s.substr(off, n);
  var k = t.subpos(0.toChar());
  if k >= 0 then t = t.substr(0, k); end if;
  while t.length() > 0 and t.substr(t.length() - 1, 1) = ' ' do
    t = t.substr(0, t.length() - 1);
  end do;
  result = t;
end fun;

fun _tarCStr(s)
  var k = s.subpos(0.toChar());
  if k >= 0 then result = s.substr(0, k); else result = s; end if;
end fun;

fun _tarIsZero(h)
  result = true;
  var i = 0;
  while i < _tarBlock do
    if h.toByte(i) <> 0 then result = false; return; end if;
    i += 1;
  end do;
end fun;

fun _tarChecksum(h)
  var sum = 0;
  var i = 0;
  while i < _tarBlock do
    if i >= 148 and i < 156 then
      sum += 32;
    else
      sum += h.toByte(i);
    end if;
    i += 1;
  end do;
  result = sum;
end fun;

// Octal, or GNU base-256 when the high bit of the first byte is set.
fun _tarNum(s, off, n)
  var first = s.toByte(off);
  if (first bit and 0x80) <> 0 then
    var v = first bit and 0x7F;
    for i = 1 to n - 1 do v = v * 256 + s.toByte(off + i); end do;
    result = v;
    return;
  end if;
  var v = 0;
  for i = 0 to n - 1 do
    var c = s.toByte(off + i);
    if c >= 48 and c <= 55 then v = v * 8 + (c - 48); end if;
  end do;
  result = v;
end fun;

// Return [prefix, name] for ustar's split fields, or nil when the name needs
// a GNU long-name record.
fun _tarSplit(name)
  result = nil;
  if name.length() <= 100 then
    result = new [prefix: '', name: name];
    return;
  end if;
  var i = name.length() - 100;
  if i < 1 then i = 1; end if;
  while i < name.length() do
    if name.substr(i, 1) = '/' then
      var pre = name.substr(0, i);
      var rest = name.substr(i + 1);
      if pre.length() <= 155 and rest.length() > 0 and rest.length() <= 100 then
        result = new [prefix: pre, name: rest];
        return;
      end if;
    end if;
    i += 1;
  end do;
end fun;

fun _tarHeader(name, prefix, size, mtime, mode, type, linkname, uname, gname, uid, gid)
  var h = _tarStr(name, 100) & _tarOct(mode, 8) & _tarOct(uid, 8) & _tarOct(gid, 8) &
          _tarOct(size, 12) & _tarOct(mtime, 12) & '        ' & type &
          _tarStr(linkname, 100) & 'ustar' & 0.toChar() & '00' &
          _tarStr(uname, 32) & _tarStr(gname, 32) &
          _tarOct(0, 8) & _tarOct(0, 8) & _tarStr(prefix, 155) & 0.toChar().x(12);
  if h.length() <> _tarBlock then raise 'tar: internal header size ' & h.length(); end if;
  var sum = 0;
  var i = 0;
  while i < _tarBlock do
    sum += h.toByte(i);
    i += 1;
  end do;
  result = h.substr(0, 148) & _tarOctSum(sum) & h.substr(156);
end fun;

fun _tarPad(n)
  result = ((n + _tarBlock - 1) div _tarBlock) * _tarBlock;
end fun;

fun _tarLongRecord(kind, value, mtime)
  var data = value & 0.toChar();
  result = _tarHeader('././@LongLink', '', data.length(), mtime, 420, kind, '', '', '', 0, 0) &
           data & 0.toChar().x(_tarPad(data.length()) - data.length());
end fun;

//--------------------------------------------------------------
// path safety
//--------------------------------------------------------------
fun _tarSafeRel(name)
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
    if seg = '..' then return; end if;
    if seg <> '' and seg <> '.' then
      if out = '' then out = seg; else out = out & '/' & seg; end if;
    end if;
  end do;
  result = out;
end fun;

// A symlink target may be relative and contain '..' as long as it cannot
// escape the extraction root.
fun _tarLinkSafe(rel, link)
  if link = nil or link = '' then result = false; return; end if;
  if link.substr(0, 1) = '/' or link.subpos(':') >= 0 or link.subpos(92.toChar()) >= 0 then
    result = false;
    return;
  end if;
  if link = '..' or link.substr(0, 3) = '../' then result = false; return; end if;
  var base = PathDir(rel);
  var full;
  if base = '' or base = '.' then
    full = PathClean(link);
  else
    full = PathClean(PathJoin([base, link]));
  end if;
  result = not (PathIsAbs(full) or full = '..' or full.substr(0, 3) = '../');
end fun;

//--------------------------------------------------------------
// pax records: "<len> key=value\n"
//--------------------------------------------------------------
fun _tarPaxValue(pax, key)
  result = nil;
  var i = 0;
  while i < pax.length() do
    var rest = pax.substr(i);
    var sp = rest.subpos(' ');
    if sp < 0 then return; end if;
    var recLen = rest.substr(0, sp).toNum();
    if recLen <= 0 or i + recLen > pax.length() then return; end if;
    var rec = rest.substr(sp + 1, recLen - sp - 2);
    var eq = rec.subpos('=');
    if eq >= 0 and rec.substr(0, eq) = key then
      result = rec.substr(eq + 1);
      return;
    end if;
    i += recLen;
  end do;
end fun;

//--------------------------------------------------------------
// reader
//--------------------------------------------------------------
class _TarArchive()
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
    var pos = 0;
    var pendingName = nil;
    var pendingLink = nil;
    var paxPath = nil;
    var paxLink = nil;
    while pos + _tarBlock <= n do
      var h = this.src.substr(pos, _tarBlock);
      if _tarIsZero(h) then exit; end if;
      var stored = _tarNum(h, 148, 8);
      var sum = _tarChecksum(h);
      if stored <> sum then raise 'tar: header checksum mismatch at offset ' & pos; end if;
      var name = _tarField(h, 0, 100);
      var prefix = _tarField(h, 345, 155);
      if prefix <> '' then name = prefix & '/' & name; end if;
      var linkname = _tarField(h, 157, 100);
      var size = _tarNum(h, 124, 12);
      var mtime = _tarNum(h, 136, 12);
      var mode = _tarNum(h, 100, 8);
      var uid = _tarNum(h, 108, 8);
      var gid = _tarNum(h, 116, 8);
      var uname = _tarField(h, 265, 32);
      var gname = _tarField(h, 297, 32);
      var kind = h.substr(156, 1);
      var dataStart = pos + _tarBlock;
      if size < 0 or dataStart + size > n then raise 'tar: truncated entry data'; end if;
      var padded = _tarPad(size);
      if kind = 'L' then
        pendingName = _tarCStr(this.src.substr(dataStart, size));
      elsif kind = 'K' then
        pendingLink = _tarCStr(this.src.substr(dataStart, size));
      elsif kind = 'x' then
        var pax = this.src.substr(dataStart, size);
        var v = _tarPaxValue(pax, 'path');
        if v <> nil then paxPath = v; end if;
        v = _tarPaxValue(pax, 'linkpath');
        if v <> nil then paxLink = v; end if;
      elsif kind = 'g' then
        // global pax header: accepted and ignored
      else
        if pendingName <> nil then name = pendingName; pendingName = nil; end if;
        if paxPath <> nil then name = paxPath; paxPath = nil; end if;
        if pendingLink <> nil then linkname = pendingLink; pendingLink = nil; end if;
        if paxLink <> nil then linkname = paxLink; paxLink = nil; end if;
        var t = 'file';
        if kind = '5' or (name.length() > 0 and name.substr(name.length() - 1, 1) = '/') then
          t = 'dir';
        elsif kind = '2' then
          t = 'symlink';
        elsif kind = '1' then
          t = 'hardlink';
        elsif kind <> '0' and kind <> 0.toChar() and kind <> '7' then
          t = 'other';
        end if;
        this.items.@add(new [
          name: name, size: size, mtime: mtime, mode: mode, uid: uid, gid: gid,
          uname: uname, gname: gname, type: t, linkname: linkname, offset: dataStart
        ]);
      end if;
      pos = dataStart + padded;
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

  fun read(x)
    this._ensure();
    var e = x;
    if x.type() = 8 then e = this.entry(x); end if;
    if e = nil then raise 'tar: entry not found: ' & ('' & x); end if;
    if e.type <> 'file' then raise 'tar: not a regular file: ' & e.name; end if;
    result = this.src.substr(e.offset, e.size);
  end fun;

  fun extract(dir, opts)
    this._ensure();
    if dir = nil or dir = '' then raise 'tar: extract directory required'; end if;
    var overwrite = _tarBool(opts, 'overwrite', false);
    var links = _tarBool(opts, 'links', true);
    var count = 0;
    for i = 0 to this.items.@count() - 1 do
      var e = this.items[i];
      var name = e.name;
      if e.type = 'dir' then
        while name.length() > 0 and name.substr(name.length() - 1, 1) = '/' do
          name = name.substr(0, name.length() - 1);
        end do;
      end if;
      var rel = _tarSafeRel(name);
      if rel = '' then
        if e.type = 'dir' then
          // the archive root ("." or "./") has nothing to create
        else
          raise 'tar: unsafe entry path: ' & e.name;
        end if;
      else
      var relNative = PathFromSlash(rel);
      var target = PathJoin([dir, relNative]);
      if e.type = 'dir' then
        if not fs.mkdirAll(target) then raise 'tar: cannot create directory ' & target; end if;
      elsif e.type = 'other' then
        // device nodes and other special entries are not materialised
      else
        if fs.exists(target) then
          if not overwrite then raise 'tar: target exists: ' & target; end if;
          if not fs.removeAll(target) then raise 'tar: cannot replace ' & target; end if;
        end if;
        var parent = PathDir(target);
        if parent <> '' and parent <> '.' and not fs.mkdirAll(parent) then
          raise 'tar: cannot create directory ' & parent;
        end if;
        if e.type = 'file' then
          target.save(this.src.substr(e.offset, e.size), cp: 0xffff);
          count += 1;
        elsif e.type = 'symlink' then
          if not links then
            // caller asked to skip links
          elsif _isWin then
            raise 'tar: symlink extraction is not supported on Windows';
          elsif not _tarLinkSafe(rel, e.linkname) then
            raise 'tar: unsafe symlink target: ' & e.linkname;
          else
            var symlink = LibC().getapi('symlink', 'ss:i');
            if symlink(e.linkname, target) <> 0 then raise 'tar: cannot create symlink ' & target; end if;
            count += 1;
          end if;
        elsif e.type = 'hardlink' then
          if not links then
            // caller asked to skip links
          elsif _isWin then
            raise 'tar: hardlink extraction is not supported on Windows';
          else
            var linkRel = _tarSafeRel(e.linkname);
            if linkRel = '' then raise 'tar: unsafe hardlink target: ' & e.linkname; end if;
            var linkNative = PathFromSlash(linkRel);
            var source = PathJoin([dir, linkNative]);
            var link = LibC().getapi('link', 'ss:i');
            if link(source, target) <> 0 then raise 'tar: cannot create hardlink ' & target; end if;
            count += 1;
          end if;
        end if;
      end if;
      end if;
    end do;
    result = count;
  end fun;
end class;

var _isWin = IsWindows();

fun TarOpen(data)
  if data = nil or data.type() <> 8 then raise 'tar: data must be a string'; end if;
  var t = _TarArchive();
  t.src = data;
  result = t;
end fun;

fun TarOpenFile(path)
  result = TarOpen(path.load(cp: 0xffff));
end fun;

fun TarOpenGz(data)
  result = TarOpen(gunzip(data));
end fun;

//--------------------------------------------------------------
// writer
//--------------------------------------------------------------
class _TarWriter()
  var parts = new [];
  var items = new [];
  var closed = false;
  var out = '';

  fun count()
    result = this.items.@count();
  end fun;

  fun _addRaw(kind, name, data, opts)
    var mt = _tarOpt(opts, 'mtime');
    if mt = nil then mt = HostUnixMs() div 1000; end if;
    var uname = _tarOpt(opts, 'uname') or '';
    var gname = _tarOpt(opts, 'gname') or '';
    var uid = _tarIntOpt(opts, 'uid', 0);
    var gid = _tarIntOpt(opts, 'gid', 0);
    var linkname = _tarOpt(opts, 'link') or '';
    var mode = _tarIntOpt(opts, 'mode', 0);
    var type = '0';
    var size = data.length();
    if kind = 'dir' then
      if name.substr(name.length() - 1, 1) <> '/' then name = name & '/'; end if;
      type = '5';
      size = 0;
      if mode = 0 then mode = 493; end if;   // 0755
    elsif kind = 'symlink' then
      if linkname = '' then raise 'tar: symlink target required for ' & name; end if;
      type = '2';
      size = 0;
      if mode = 0 then mode = 511; end if;   // 0777
    else
      if mode = 0 then mode = 420; end if;   // 0644
    end if;
    var split = _tarSplit(name);
    var fieldName = name;
    var prefix = '';
    if split = nil then
      this.parts.@add(_tarLongRecord('L', name, mt));
      fieldName = name.substr(0, 100);
    else
      fieldName = split['name'];
      prefix = split['prefix'];
    end if;
    var fieldLink = linkname;
    if linkname.length() > 100 then
      this.parts.@add(_tarLongRecord('K', linkname, mt));
      fieldLink = linkname.substr(0, 100);
    end if;
    this.parts.@add(_tarHeader(fieldName, prefix, size, mt, mode, type, fieldLink, uname, gname, uid, gid));
    if size > 0 then
      this.parts.@add(data & 0.toChar().x(_tarPad(size) - size));
    end if;
    var e = new [
      name: name, size: size, mtime: mt, mode: mode, uid: uid, gid: gid,
      uname: uname, gname: gname, type: kind, linkname: linkname, offset: 0
    ];
    this.items.@add(e);
    result = e;
  end fun;

  fun add(name, data, opts)
    if this.closed then raise 'tar: writer is closed'; end if;
    if name = nil or name = '' then raise 'tar: entry name required'; end if;
    if name.substr(0, 1) = '/' or name.subpos(':') >= 0 or name.subpos(92.toChar()) >= 0 then
      raise 'tar: unsafe entry name: ' & name;
    end if;
    var kind = _tarOpt(opts, 'type') or 'file';
    result = this._addRaw(kind, name, data or '', opts);
  end fun;

  fun addFile(name, src, opts)
    result = this.add(name, src.load(cp: 0xffff), opts);
  end fun;

  fun addDir(name, opts)
    result = this.add(name, '', _tarMerge(opts, 'type', 'dir'));
  end fun;

  fun addSymlink(name, target, opts)
    var o = _tarMerge(opts, 'type', 'symlink');
    o['link'] = target;
    result = this.add(name, '', o);
  end fun;

  fun close()
    if this.closed then result = this.out; return; end if;
    this.closed = true;
    var body = '';
    for i = 0 to this.parts.@count() - 1 do body &= this.parts[i]; end do;
    this.out = body & 0.toChar().x(_tarBlock * 2);
    result = this.out;
  end fun;

  fun save(path)
    path.save(this.close(), cp: 0xffff);
    result = true;
  end fun;
end class;

fun TarWriter(opts)
  var w = _TarWriter();
  result = w;
end fun;
