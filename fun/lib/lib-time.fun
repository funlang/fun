// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT

use 'lib-host.fun';

########################################
# lib-time
########################################
#   built-in (2)
#     a.time  () # 0.time(), a.time()
#     a.format([pattern]) # FormatDateTime; the default pattern is host-dependent
########################################
#   datetime object
#     datetime.now()                       # Unix milliseconds, UTC
#     datetime.parse(s, [zone: ..., disambiguation: ..., offset: ...])
#                                          # RFC 3339 / RFC 9557 -> Unix ms
#     datetime.format(ms, pattern, [zone: '+08:00' | 'local' | 'utc' | 'Asia/Shanghai'])
#     datetime.iso(ms, [zone: ...])        # RFC 3339 / ISO 8601 string
#     datetime.fromParts(y, mo, d, h, mi, s, ms, [zone: ..., disambiguation: ...])
#     datetime.add(ms, [days: 1, hours: 2, months: 1, ...])
#     datetime.diff(a, b, 'days' | 'hours' | 'minutes' | 'seconds' | 'ms')
#     datetime.unix(ms) / datetime.fromUnix(sec, ms)
#     datetime.zoneOffset('Asia/Shanghai' | '+08:00' | 'local', ms)  # minutes east
#     datetime.zoneOffsetSeconds(...)                                # seconds east
#
# parse accepts an RFC 9557 suffix such as 2026-07-01T12:00:00+08:00[Asia/Shanghai].
# A wall time without an offset is resolved in `zone` with the RFC 5545 / Temporal
# `compatible` default: an overlap picks the earlier instant, a gap shifts forward.
# Pass disambiguation: 'earlier' | 'later' | 'reject' to override that choice.
# If the string has both a numeric offset and a zone, offset: 'reject' (default)
# requires them to agree, 'prefer' falls back to the zone, 'ignore' uses the zone
# and 'use' keeps the numeric offset.
#
# The canonical value is Unix milliseconds in UTC. Named IANA zones are read
# from the host's tzdata (TZif) on POSIX. Windows and safe builds support only
# UTC, local and fixed offsets; TZ and /etc/localtime are honoured on POSIX.
########################################

var date() = 1.time(); # return date & time
var time() = 0.time(); # return time
var qpf    = 1000/-1.time(); # -1: qpf, -2: qpc
var ms     = 24 * 60 * 60 * 1000;

class tick(qpc)
  qpc = qpc or 0;
  var t    = qpc.time();
  var get  = {
    if qpc < 0 then
      result = (qpc.time() - t) * qpf;
    else
      result = (qpc.time() - t) * ms div 1;
    end if;
    t      = qpc.time();
  };
  var getStr = {
    result = get();
    if result    < 100                   then
      result = result div 1              & ' milliseconds';
    elsif result < 1000 * 60             then
      result = result div 100       / 10 & ' seconds';
    elsif result < 1000 * 60 * 60        then
      result = result /  1000 div 6 / 10 & ' minutes';
    else
      result = result / 60000 div 6 / 10 & ' hours';
    end if;
  };
  var show = (s, ms){
    if ms = 0 then ms = 1; end if;
    result = s & ': ' & get() / ms;
  };
end class;

fun diffDate(y, m, d, default, diff, now)
  now = now or 1.time();
  result = default;
  try
    var mm = 'mm';
    var dd = 'dd';
    if diff in ['m', 'y'] then
      dd = 15;
      d  = 15;
    end if;
    if diff = 'y' then
      mm = 7;
      m  = 7;
    end if;
    result = now.format('yyyy-$mm-$dd'.eval()).toTime() - '$y-$m-$d'.eval().replace(/[^\d\-]++/g, '').toTime();
    if diff = 'm' then
      result = result / 30.436875 div 1;
    elsif diff = 'y' then
      result = result / 365.2425 div 1;
    end if;
  except
  end try;
end fun;

//==============================================================
// datetime: UTC and offset-aware helpers
//==============================================================
var _dtDayMs = 86400000;

fun _dtTrim(s)
  var b = 0;
  var e = s.length();
  var go = true;
  while b < e and go do
    var c = s.substr(b, 1);
    if c = ' ' or c = 9.toChar() or c = 10.toChar() or c = 13.toChar() then
      b += 1;
    else
      go = false;
    end if;
  end do;
  go = true;
  while e > b and go do
    var c = s.substr(e - 1, 1);
    if c = ' ' or c = 9.toChar() or c = 10.toChar() or c = 13.toChar() then
      e -= 1;
    else
      go = false;
    end if;
  end do;
  result = s.substr(b, e - b);
end fun;

fun _dtPad(n, w)
  var s = '' & n;
  while s.length() < w do s = '0' & s; end do;
  result = s;
end fun;

fun _dtFloorDiv(a, b)
  var q = a div b;
  if (a mod b <> 0) and ((a < 0) <> (b < 0)) then q -= 1; end if;
  result = q;
end fun;

// Howard Hinnant's civil-date algorithms. Input years are 1970..9999, so
// the values stay well inside Int64 and floor division is only needed for
// dates before the Unix epoch.
fun _dtDaysFromCivil(y, m, d)
  var yy = y;
  if m <= 2 then yy -= 1; end if;
  var era = _dtFloorDiv(yy, 400);
  var yoe = yy - era * 400;
  var mp = m;
  if mp > 2 then mp -= 3; else mp += 9; end if;
  var doy = (153 * mp + 2) div 5 + d - 1;
  var doe = yoe * 365 + yoe div 4 - yoe div 100 + doy;
  result = era * 146097 + doe - 719468;
end fun;

fun _dtCivilFromDays(z)
  var zz = z + 719468;
  var era = _dtFloorDiv(zz, 146097);
  var doe = zz - era * 146097;
  var yoe = (doe - doe div 1460 + doe div 36524 - doe div 146096) div 365;
  var y = yoe + era * 400;
  var doy = doe - (365 * yoe + yoe div 4 - yoe div 100);
  var mp = (5 * doy + 2) div 153;
  var d = doy - (153 * mp + 2) div 5 + 1;
  var m = mp;
  if mp < 10 then m = mp + 3; else m = mp - 9; end if;
  if m <= 2 then y += 1; end if;
  var c = new [];
  c.y = y; c.m = m; c.d = d;
  result = c;
end fun;

fun _dtDaysInMonth(y, m)
  var dim = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  var d = dim[m - 1];
  if m = 2 and ((y mod 4 = 0 and y mod 100 <> 0) or y mod 400 = 0) then d = 29; end if;
  result = d;
end fun;

fun _dtValidDate(y, m, d)
  if y < 1970 or y > 9999 or m < 1 or m > 12 or d < 1 then result = false; return; end if;
  result = d <= _dtDaysInMonth(y, m);
end fun;

fun _dtParseOffset(s)
  var t = _dtTrim(s);
  if t = '' then result = 0; return; end if;
  var sign = t.substr(0, 1);
  if sign = 'Z' or sign = 'z' then result = 0; return; end if;
  if sign <> '+' and sign <> '-' then
    raise 'datetime: invalid zone offset "' & s & '"';
  end if;
  var body = t.substr(1);
  var hh = 0;
  var mm = 0;
  var ss = 0;
  var cp = body.subpos(':');
  if cp >= 0 then
    hh = body.substr(0, cp).toNum();
    var rest = body.substr(cp + 1);
    var cp2 = rest.subpos(':');
    if cp2 >= 0 then
      mm = rest.substr(0, cp2).toNum();
      ss = rest.substr(cp2 + 1).toNum();
    else
      mm = rest.toNum();
    end if;
  elsif body.length() >= 6 then
    hh = body.substr(0, 2).toNum();
    mm = body.substr(2, 2).toNum();
    ss = body.substr(4, 2).toNum();
  elsif body.length() >= 4 then
    hh = body.substr(0, 2).toNum();
    mm = body.substr(2, 2).toNum();
  else
    hh = body.toNum();
  end if;
  if hh > 23 or mm > 59 or ss > 59 then
    raise 'datetime: invalid zone offset "' & s & '"';
  end if;
  var off = hh * 3600 + mm * 60 + ss;
  if sign = '-' then off = 0 - off; end if;
  result = off;
end fun;

fun _dtOffsetText(seconds)
  var a = seconds;
  var sign = '+';
  if a < 0 then sign = '-'; a = 0 - a; end if;
  var hh = a div 3600;
  var mm = (a mod 3600) div 60;
  var ss = a mod 60;
  result = sign & _dtPad(hh, 2) & ':' & _dtPad(mm, 2);
  // RFC 3339 stops at minutes; sub-minute historical offsets use the ISO 8601
  // seconds form so a wall time and its offset stay self-consistent.
  if ss <> 0 then result = result & ':' & _dtPad(ss, 2); end if;
end fun;

//==============================================================
// system tzdata (TZif v1/v2/v3/v4, RFC 9636)
//==============================================================
// Named zones read the host's timezone database. Fun does not ship tzdata;
// updating it is the OS or container's job. Windows has no IANA tree, so only
// utc/local/fixed offsets work there. A safe build also falls back because
// getapi is denied, leaving _dtFOpen nil.

var _dtFOpen  = nil;
var _dtFRead  = nil;
var _dtFClose = nil;
if not IsWindows() then
  try
    _dtFOpen  = LibC().getapi('fopen',  'ss:p');
    _dtFRead  = LibC().getapi('fread',  'pnnp:n');
    _dtFClose = LibC().getapi('fclose', 'p:i');
  except
  end try;
end if;

fun _dtReadAll(path)
  if _dtFOpen = nil then result = nil; return; end if;
  var h = _dtFOpen(path, 'rb');
  if h = nil then result = nil; return; end if;
  var out = '';
  var go = true;
  var tooBig = false;
  while go do
    var raw = 0.toChar().x(65536);
    var got = _dtFRead(raw.toNum(-1), 1, 65536, h);
    if got <= 0 then
      go = false;
    else
      out &= raw.substr(0, got);
      if out.length() > 8 * 1024 * 1024 then tooBig = true; go = false; end if;
    end if;
  end do;
  _dtFClose(h);
  if tooBig then raise 'datetime: tzdata file is too large: ' & path; end if;
  result = out;
end fun;

fun _dtTzBE32(s, p)
  result = (s.toByte(p) << 24) + (s.toByte(p+1) << 16) + (s.toByte(p+2) << 8) + s.toByte(p+3);
end fun;

fun _dtTzBE32s(s, p)
  var v = _dtTzBE32(s, p);
  if v >= 2147483648 then v -= 4294967296; end if;
  result = v;
end fun;

fun _dtTzBE64s(s, p)
  result = _dtTzBE32s(s, p) * 4294967296 + _dtTzBE32(s, p + 4);
end fun;

fun _dtTzCounts(s, p)
  var r = new [];
  r.isutcnt  = _dtTzBE32(s, p + 20);
  r.isstdcnt = _dtTzBE32(s, p + 24);
  r.leapcnt  = _dtTzBE32(s, p + 28);
  r.timecnt  = _dtTzBE32(s, p + 32);
  r.typecnt  = _dtTzBE32(s, p + 36);
  r.charcnt  = _dtTzBE32(s, p + 40);
  result = r;
end fun;

fun _dtTzParse(s, path)
  if s = nil or s.length() < 44 then raise 'datetime: invalid tzdata file ' & path; end if;
  if s.substr(0, 4) <> 'TZif' then raise 'datetime: invalid tzdata file ' & path; end if;
  var ver = s.toByte(4);
  // RFC 9636 defines versions 1 through 4. Version 4 only changes how the
  // leap-second table may be truncated, and Unix time ignores leap seconds,
  // so it uses the same 64-bit block and POSIX footer as versions 2 and 3.
  if ver <> 49 and ver <> 50 and ver <> 51 and ver <> 52 then
    raise 'datetime: unsupported tzdata version in ' & path;
  end if;
  var wide = ver >= 50;
  var c = _dtTzCounts(s, 0);
  var p = 44;
  if wide then
    var sz = c.timecnt*4 + c.timecnt + c.typecnt*6 + c.charcnt +
             c.leapcnt*8 + c.isstdcnt + c.isutcnt;
    p = 44 + sz;
    if p + 44 > s.length() then raise 'datetime: truncated tzdata file ' & path; end if;
    c = _dtTzCounts(s, p);
    p += 44;
  end if;
  var ts = 4;
  if wide then ts = 8; end if;
  var need = c.timecnt*ts + c.timecnt + c.typecnt*6 + c.charcnt +
             c.leapcnt*(ts + 4) + c.isstdcnt + c.isutcnt;
  if c.typecnt < 1 or p + need > s.length() then
    raise 'datetime: truncated tzdata file ' & path;
  end if;

  var types = new [];
  var tp = p + c.timecnt*ts + c.timecnt;
  for i = 0 to c.typecnt - 1 do
    var t = new [];
    t.offset = _dtTzBE32s(s, tp + i*6);
    t.isdst  = s.toByte(tp + i*6 + 4);
    types.@add(t);
  end do;

  var times = new [];
  var offs  = new [];
  for i = 0 to c.timecnt - 1 do
    var t;
    if wide then t = _dtTzBE64s(s, p + i*8); else t = _dtTzBE32s(s, p + i*4); end if;
    var idx = s.toByte(p + c.timecnt*ts + i);
    if idx >= c.typecnt then raise 'datetime: bad tzdata type index in ' & path; end if;
    times.@add(t);
    offs.@add(types[idx].offset);
  end do;

  var footer = '';
  if wide then
    var dend = p + need;
    if dend < s.length() then
      footer = s.substr(dend).replace(10.toChar(), '').replace(13.toChar(), '').replace(0.toChar(), '');
      footer = _dtTrim(footer);
    end if;
  end if;

  var r = new [];
  r.times  = times;
  r.offs   = offs;
  r.first  = types[0].offset;
  r.footer = footer;
  result = r;
end fun;

// POSIX TZ strings, used by TZif v2+ footers and by TZ="CST-8" style values.
fun _dtPosixName(s, i)
  if i >= s.length() then result = nil; return; end if;
  var r = new [];
  if s.substr(i, 1) = '<' then
    var j = s.substr(i + 1).subpos('>');
    if j < 0 then result = nil; return; end if;
    r.name = s.substr(i + 1, j);
    r.pos  = i + 1 + j + 1;
    result = r;
    return;
  end if;
  var j = i;
  while j < s.length() and
        ((s.toByte(j) >= 65 and s.toByte(j) <= 90) or
         (s.toByte(j) >= 97 and s.toByte(j) <= 122)) do
    j += 1;
  end do;
  if j - i < 3 then result = nil; return; end if;
  r.name = s.substr(i, j - i);
  r.pos  = j;
  result = r;
end fun;

fun _dtPosixOff(s, i)
  var r = new [];
  var j = i;
  var sign = 1;
  if j < s.length() then
    var c = s.substr(j, 1);
    if c = '+' then j += 1; elsif c = '-' then sign = 0 - 1; j += 1; end if;
  end if;
  var a = j;
  while j < s.length() and s.toByte(j) >= 48 and s.toByte(j) <= 57 do j += 1; end do;
  if j = a then result = nil; return; end if;
  var hh = s.substr(a, j - a).toNum();
  var mm = 0;
  var ss = 0;
  if j < s.length() and s.substr(j, 1) = ':' then
    j += 1; a = j;
    while j < s.length() and s.toByte(j) >= 48 and s.toByte(j) <= 57 do j += 1; end do;
    if j = a then result = nil; return; end if;
    mm = s.substr(a, j - a).toNum();
    if j < s.length() and s.substr(j, 1) = ':' then
      j += 1; a = j;
      while j < s.length() and s.toByte(j) >= 48 and s.toByte(j) <= 57 do j += 1; end do;
      if j = a then result = nil; return; end if;
      ss = s.substr(a, j - a).toNum();
    end if;
  end if;
  // POSIX offsets are positive west of UTC; callers want east-positive.
  r.off = 0 - sign * (hh*3600 + mm*60 + ss);
  r.pos = j;
  result = r;
end fun;

fun _dtPosixTime(s, i)
  var r = new [];
  var j = i;
  var sign = 1;
  if j < s.length() then
    var c = s.substr(j, 1);
    if c = '+' then j += 1; elsif c = '-' then sign = 0 - 1; j += 1; end if;
  end if;
  var a = j;
  while j < s.length() and s.toByte(j) >= 48 and s.toByte(j) <= 57 do j += 1; end do;
  if j = a then result = nil; return; end if;
  var hh = s.substr(a, j - a).toNum();
  var mm = 0;
  var ss = 0;
  if j < s.length() and s.substr(j, 1) = ':' then
    j += 1; a = j;
    while j < s.length() and s.toByte(j) >= 48 and s.toByte(j) <= 57 do j += 1; end do;
    mm = s.substr(a, j - a).toNum();
    if j < s.length() and s.substr(j, 1) = ':' then
      j += 1; a = j;
      while j < s.length() and s.toByte(j) >= 48 and s.toByte(j) <= 57 do j += 1; end do;
      ss = s.substr(a, j - a).toNum();
    end if;
  end if;
  r.at  = sign * (hh*3600 + mm*60 + ss);
  r.pos = j;
  result = r;
end fun;

fun _dtPosixRule(s)
  var t = s;
  var at = 7200; // POSIX default is 02:00:00 local time
  var sl = t.subpos('/');
  if sl >= 0 then
    var q = _dtPosixTime(t.substr(sl + 1), 0);
    if q = nil then result = nil; return; end if;
    at = q.at;
    t = t.substr(0, sl);
  end if;
  if t = '' then result = nil; return; end if;
  var r = new [];
  var k = t.substr(0, 1);
  if k = 'J' then
    r.kind = 'J'; r.n = t.substr(1).toNum(); r.at = at;
  elsif k = 'M' then
    var a = t.substr(1);
    var p1 = a.subpos('.');
    if p1 < 0 then result = nil; return; end if;
    var p2 = a.substr(p1 + 1).subpos('.');
    if p2 < 0 then result = nil; return; end if;
    r.kind = 'M';
    r.m    = a.substr(0, p1).toNum();
    r.w    = a.substr(p1 + 1, p2).toNum();
    r.d    = a.substr(p1 + 1 + p2 + 1).toNum();
    r.at   = at;
  else
    r.kind = 'n'; r.n = t.toNum(); r.at = at;
  end if;
  result = r;
end fun;

fun _dtPosixRuleDay(rule, y)
  if rule.kind = 'n' then
    result = _dtDaysFromCivil(y, 1, 1) + rule.n;
  elsif rule.kind = 'J' then
    var n = rule.n - 1;
    if ((y mod 4 = 0 and y mod 100 <> 0) or y mod 400 = 0) and rule.n >= 60 then n += 1; end if;
    result = _dtDaysFromCivil(y, 1, 1) + n;
  else
    var first = _dtDaysFromCivil(y, rule.m, 1);
    var fdow = (first + 4) mod 7;
    if fdow < 0 then fdow += 7; end if;
    var day = 1 + ((rule.d - fdow + 7) mod 7) + (rule.w - 1)*7;
    var n = _dtDaysInMonth(y, rule.m);
    while day > n do day -= 7; end do;
    result = _dtDaysFromCivil(y, rule.m, day);
  end if;
end fun;

var _dtPosixCache = new [];
fun _dtPosixParse(s)
  if _dtPosixCache[s] <> nil then result = _dtPosixCache[s]; return; end if;
  var z = _dtPosixParseUncached(s);
  if z <> nil then _dtPosixCache[s] = z; end if;
  result = z;
end fun;

fun _dtPosixParseUncached(s)
  var n1 = _dtPosixName(s, 0);
  if n1 = nil then result = nil; return; end if;
  var o1 = _dtPosixOff(s, n1.pos);
  if o1 = nil then result = nil; return; end if;
  var std = o1.off;
  var i = o1.pos;
  if i >= s.length() then
    var r0 = new []; r0.std = std; r0.dst = nil;
    result = r0; return;
  end if;
  var n2 = _dtPosixName(s, i);
  if n2 = nil then
    var r1 = new []; r1.std = std; r1.dst = nil;
    result = r1; return;
  end if;
  i = n2.pos;
  var dst = std + 3600;
  var o2 = _dtPosixOff(s, i);
  if o2 <> nil then dst = o2.off; i = o2.pos; end if;

  // POSIX says an omitted rule is implementation-defined; use the US rules.
  var st = new [];
  st.kind = 'M'; st.m = 3; st.w = 2; st.d = 0; st.at = 7200;
  var en = new [];
  en.kind = 'M'; en.m = 11; en.w = 1; en.d = 0; en.at = 7200;

  if i < s.length() and s.substr(i, 1) = ',' then
    var rest = s.substr(i + 1);
    var c1 = rest.subpos(',');
    if c1 >= 0 then
      var r1 = _dtPosixRule(rest.substr(0, c1));
      var r2 = _dtPosixRule(rest.substr(c1 + 1));
      if r1 <> nil and r2 <> nil then st = r1; en = r2; end if;
    end if;
  end if;

  var r = new [];
  r.std   = std;
  r.dst   = dst;
  r.start = st;
  r.endr  = en;
  result = r;
end fun;

fun _dtPosixZoneOffset(s, sec, fallback)
  var z = _dtPosixParse(s);
  if z = nil then result = fallback; return; end if;
  if z.dst = nil then result = z.std; return; end if;
  var year = _dtCivilFromDays(_dtFloorDiv(sec + z.std, 86400)).y;
  var st = z.start;
  var en = z.endr;
  var s1 = _dtPosixRuleDay(st, year)*86400 + st.at - z.std;
  var e1 = _dtPosixRuleDay(en, year)*86400 + en.at - z.dst;
  var isdst = false;
  if s1 < e1 then
    if sec >= s1 and sec < e1 then isdst = true; end if;
  else
    if sec >= s1 or sec < e1 then isdst = true; end if;
  end if;
  if isdst then result = z.dst; else result = z.std; end if;
end fun;

fun _dtTzNameOk(n)
  if n = nil or n = '' or n.length() > 255 then result = false; return; end if;
  if n.substr(0, 1) = '/' or n.substr(n.length() - 1, 1) = '/' then result = false; return; end if;
  if n = '.' or n = '..' or n.subpos('//') >= 0 or n.subpos('/./') >= 0 or
     n.subpos('/../') >= 0 or n.substr(0, 2) = './' or n.substr(0, 3) = '../' or
     n.substr(n.length() - 2, 2) = '/.' or n.substr(n.length() - 3, 3) = '/..' then
    result = false; return;
  end if;
  for i = 0 to n.length() - 1 do
    var c = n.toByte(i);
    if not ((c >= 65 and c <= 90) or (c >= 97 and c <= 122) or
            (c >= 48 and c <= 57) or c = 43 or c = 45 or c = 46 or c = 47 or c = 95) then
      result = false; return;
    end if;
  end do;
  result = true;
end fun;

fun _dtTzRoots()
  var r = new [];
  var e = HostEnvGet('FUN_TZDIR');
  if e <> nil and e <> '' then r.@add(e); end if;
  e = HostEnvGet('ZONEINFO');
  if e <> nil and e <> '' then r.@add(e); end if;
  if not IsWindows() then
    r.@add('/usr/share/zoneinfo');
    r.@add('/usr/lib/zoneinfo');
    r.@add('/usr/share/lib/zoneinfo');
    r.@add('/etc/zoneinfo');
    if IsMac() then r.@add('/var/db/timezone/zoneinfo'); end if;
  end if;
  result = r;
end fun;

var _dtTzCache = new [];
fun _dtTzFind(name)
  if not _dtTzNameOk(name) then raise 'datetime: invalid zone name "' & name & '"'; end if;
  if _dtTzCache[name] <> nil then result = _dtTzCache[name]; return; end if;
  if _dtFOpen = nil then
    if IsWindows() then
      raise 'datetime: named zones need a system tzdata tree; Windows has none ' &
            '(use utc, local, or +hh:mm)';
    end if;
    raise 'datetime: system file access is unavailable; named zones need OS tzdata';
  end if;
  var roots = _dtTzRoots();
  var found = '';
  var body = nil;
  for i = 0 to roots.@count() - 1 do
    var p = roots[i] & '/' & name;
    var s = _dtReadAll(p);
    if s <> nil then found = p; body = s; exit; end if;
  end do;
  if found = '' then
    raise 'datetime: zone "' & name & '" not found; install the OS tzdata package or set FUN_TZDIR';
  end if;
  var z = _dtTzParse(body, found);
  _dtTzCache[name] = z;
  result = z;
end fun;

fun _dtTzOffsetAt(z, sec)
  var n = z.times.@count();
  var off = z.first;
  if n > 0 then
    if sec >= z.times[n - 1] then
      off = z.offs[n - 1];
      if z.footer <> '' then off = _dtPosixZoneOffset(z.footer, sec, off); end if;
    elsif sec >= z.times[0] then
      var lo = 0;
      var hi = n - 1;
      while lo < hi do
        var mid = (lo + hi + 1) div 2;
        if z.times[mid] <= sec then lo = mid; else hi = mid - 1; end if;
      end do;
      off = z.offs[lo];
    end if;
  elsif z.footer <> '' then
    off = _dtPosixZoneOffset(z.footer, sec, off);
  end if;
  result = off;
end fun;

// On POSIX, local time comes from the host's own localtime_r, so TZ,
// /etc/localtime, POSIX TZ strings and the host's invalid-TZ fallback all
// behave exactly as the OS does. Named zones use the TZif path above.
var _dtBits = 'host'.arg().getJson(fd: true).bits;
var _dtTzSet = nil;
var _dtLocalTimeR = nil;
if not IsWindows() then
  try
    _dtTzSet = LibC().getapi('tzset', ':i');
    _dtLocalTimeR = LibC().getapi('localtime_r', 'pp:p');
  except
  end try;
end if;

fun _dtPut32(buf, pos, v)
  var u = v;
  if u < 0 then u += 4294967296; end if;
  buf.fromByte(pos,     u mod 256);
  buf.fromByte(pos + 1, (u div 256) mod 256);
  buf.fromByte(pos + 2, (u div 65536) mod 256);
  buf.fromByte(pos + 3, (u div 16777216) mod 256);
end fun;

fun _dtGet32(buf, pos)
  result = buf.toByte(pos) + buf.toByte(pos + 1)*256 +
           buf.toByte(pos + 2)*65536 + buf.toByte(pos + 3)*16777216;
end fun;

fun _dtTimeBuf(sec)
  var n = 8;
  if _dtBits = 32 then n = 4; end if;
  var b = 0.toChar().x(n);
  var lo = sec mod 4294967296;
  if lo < 0 then lo += 4294967296; end if;
  _dtPut32(b, 0, lo);
  if n = 8 then _dtPut32(b, 4, (sec - lo) div 4294967296); end if;
  result = b;
end fun;

fun _dtLocalOffsetSecAt(sec)
  if _dtLocalTimeR = nil then result = nil; return; end if;
  _dtTzSet();
  var tb = _dtTimeBuf(sec);
  var tm = 0.toChar().x(64);
  _dtLocalTimeR(tb.toNum(-1), tm.toNum(-1));
  var p = 36;
  if _dtBits = 64 then p = 40; end if;
  var v = _dtGet32(tm, p);
  if v >= 2147483648 then v -= 4294967296; end if;
  result = v;
end fun;

fun _dtLocalOffsetMs(ms)
  if not IsWindows() then
    var off = _dtLocalOffsetSecAt(_dtFloorDiv(ms, 1000));
    if off.type() = 0 then
      // localtime_r is unavailable; fall through to the current-offset guess.
    else
      result = off * 1000;
      return;
    end if;
  end if;
  // Fallback: the host's current offset, correct for "now" but not historical.
  var epoch = '1970-01-01 00:00:00'.toTime();
  var localMs = (1.time() - epoch) * _dtDayMs;
  var utcMs = HostUnixMs();
  result = _dtFloorDiv(localMs - utcMs + 30000, 60000) * 60000;
end fun;

fun _dtZoneInfo(zone)
  var raw = _dtTrim('' & (zone or 'utc'));
  var zi = new [];
  zi.name = raw;
  var z = raw.lower();
  if z = '' or z = 'utc' or z = 'z' or z = 'gmt' then
    zi.kind = 'fixed'; zi.fixed = 0; result = zi; return;
  end if;
  if z = 'local' then
    zi.kind = 'local'; result = zi; return;
  end if;
  if raw.substr(0, 1) = '+' or raw.substr(0, 1) = '-' then
    zi.kind = 'fixed'; zi.fixed = _dtParseOffset(raw); result = zi; return;
  end if;
  zi.kind = 'named'; zi.zone = _dtTzFind(raw);
  result = zi;
end fun;

fun _dtOffsetSecAt(zi, sec)
  if zi.kind = 'fixed' then result = zi.fixed; return; end if;
  if zi.kind = 'local' then
    var off = _dtLocalOffsetSecAt(sec);
    if off <> nil then result = off; return; end if;
    result = _dtLocalOffsetMs(sec * 1000) div 1000;
    return;
  end if;
  result = _dtTzOffsetAt(zi.zone, sec);
end fun;

fun _dtOffsetList(zi, wallSec)
  var list = new [];
  if zi.kind = 'fixed' then
    list.@add(zi.fixed); result = list; return;
  end if;
  if zi.kind = 'named' then
    if zi.zone.unique = nil then
      var u = new [];
      u.@add(zi.zone.first);
      for o in zi.zone.offs do
        var seen = false;
        for x in u do
          if x = o then seen = true; end if;
        end do;
        if not seen then u.@add(o); end if;
      end do;
      zi.zone.unique = u;
    end if;
    result = zi.zone.unique;
    return;
  end if;
  // Local time has no offset list, so sample both sides of the wall time. Two
  // days either side covers every real DST and political transition.
  var probes = [0 - 172800, 0 - 86400, 0 - 43200, 0 - 3600, 0,
                3600, 43200, 86400, 172800];
  for d in probes do
    var o = _dtOffsetSecAt(zi, wallSec + d);
    if o <> nil then
      var seen = false;
      for x in list do
        if x = o then seen = true; end if;
      end do;
      if not seen then list.@add(o); end if;
    end if;
  end do;
  if list.@count() = 0 then
    list.@add(_dtLocalOffsetMs(wallSec * 1000) div 1000);
  end if;
  result = list;
end fun;

fun _dtSortByUtc(list)
  var i = 1;
  while i < list.@count() do
    var x = list[i];
    var j = i - 1;
    while j >= 0 and list[j]['utc'] > x['utc'] do
      list[j + 1] = list[j];
      j -= 1;
    end do;
    list[j + 1] = x;
    i += 1;
  end do;
end fun;

// Resolve a local wall time to an instant. This is the single implementation
// used by parse, fromParts and add. It follows RFC 5545 section 3.3.5 and the
// Temporal/Jiff `compatible` default: an overlap chooses the earlier instant,
// and a gap chooses the later instant (the wall time shifted forward by the gap).
fun _dtResolveWallMs(wallMs, zone, disambiguation)
  var zi = _dtZoneInfo(zone);
  var d = ('' & (disambiguation or 'compatible')).lower();
  if d <> 'compatible' and d <> 'earlier' and d <> 'later' and d <> 'reject' then
    raise 'datetime: invalid disambiguation "' & d & '"';
  end if;
  var wallSec = _dtFloorDiv(wallMs, 1000);
  var rem = wallMs - wallSec * 1000;
  var offs = _dtOffsetList(zi, wallSec);
  var valid = new [];
  for off in offs do
    var u = wallSec - off;
    var actual = _dtOffsetSecAt(zi, u);
    if actual <> nil and actual = off then
      var dup = false;
      for v in valid do
        if v['utc'] = u then dup = true; end if;
      end do;
      if not dup then
        var rec = new [];
        rec['utc'] = u;
        rec['off'] = off;
        valid.@add(rec);
      end if;
    end if;
  end do;
  _dtSortByUtc(valid);

  var r = new [];
  r.zone = zi.name;
  r.disambiguation = d;
  var n = valid.@count();
  if n = 0 then
    // The wall time does not exist in this zone: a forward transition. The
    // pre-gap offset produces the later instant, the post-gap offset the earlier.
    var ob = _dtOffsetSecAt(zi, wallSec - 172800);
    var oa = _dtOffsetSecAt(zi, wallSec + 172800);
    if ob = nil then ob = 0; end if;
    if oa = nil then oa = ob; end if;
    var uPre = wallSec - ob;
    var uPost = wallSec - oa;
    var early = uPre;
    var late = uPost;
    if uPost < uPre then early = uPost; late = uPre; end if;
    r.kind = 'gap';
    r.offBefore = ob;
    r.offAfter = oa;
    r.earlier = early * 1000 + rem;
    r.later = late * 1000 + rem;
    if d = 'reject' then
      raise 'datetime: local time does not exist in zone "' & zi.name & '"';
    elsif d = 'earlier' then
      r.ms = r.earlier;
    else
      // compatible and later both choose the later instant in a gap.
      r.ms = r.later;
    end if;
  elsif n = 1 then
    r.kind = 'unique';
    r.offBefore = valid[0]['off'];
    r.offAfter = valid[0]['off'];
    r.earlier = valid[0]['utc'] * 1000 + rem;
    r.later = r.earlier;
    r.ms = r.earlier;
  else
    r.kind = 'overlap';
    r.offBefore = valid[0]['off'];
    r.offAfter = valid[n - 1]['off'];
    r.earlier = valid[0]['utc'] * 1000 + rem;
    r.later = valid[n - 1]['utc'] * 1000 + rem;
    if d = 'reject' then
      raise 'datetime: local time is ambiguous in zone "' & zi.name & '"';
    elsif d = 'later' then
      r.ms = r.later;
    else
      r.ms = r.earlier;
    end if;
  end if;
  result = r;
end fun;

fun _dtZoneOffsetSec(zone, ms)
  var zi = _dtZoneInfo(zone);
  result = _dtOffsetSecAt(zi, _dtFloorDiv(ms, 1000));
end fun;

fun _dtZoneOffset(zone, ms)
  result = _dtZoneOffsetSec(zone, ms) div 60;
end fun;

// Parse the optional RFC 9557 suffix after an RFC 3339 timestamp. The first
// bracketed item without '=' is the time zone annotation; the rest are suffix
// tags. Unknown elective tags are ignored, unknown critical tags are rejected.
fun _dtSuffix(s)
  var r = new [];
  r.base = s;
  r.zone = nil;
  var at = s.subpos('[');
  if at < 0 then result = r; return; end if;
  r.base = _dtTrim(s.substr(0, at));
  var rest = s.substr(at);
  var pos = 0;
  while pos < rest.length() do
    if rest.substr(pos, 1) <> '[' then
      raise 'datetime.parse: invalid suffix in "' & s & '"';
    end if;
    var close = rest.substr(pos + 1).subpos(']');
    if close < 0 then
      raise 'datetime.parse: unterminated suffix in "' & s & '"';
    end if;
    var inner = rest.substr(pos + 1, close);
    pos = pos + close + 2;
    if inner = '' then raise 'datetime.parse: empty suffix in "' & s & '"'; end if;
    var crit = false;
    if inner.substr(0, 1) = '!' then
      crit = true;
      inner = inner.substr(1);
    end if;
    if inner = '' then raise 'datetime.parse: empty suffix in "' & s & '"'; end if;
    var eq = inner.subpos('=');
    if eq >= 0 then
      var key = inner.substr(0, eq);
      var val = inner.substr(eq + 1);
      if key = 'u-ca' then
        // Fun uses the Gregorian/ISO calendar only. An elective u-ca tag can
        // be ignored, but a critical one must be understood.
        if crit and val <> 'iso8601' and val <> 'gregory' then
          raise 'datetime.parse: unsupported critical calendar "' & val & '"';
        end if;
      elsif crit then
        raise 'datetime.parse: unsupported critical suffix "' & inner & '"';
      end if;
    else
      if r.zone <> nil then
        raise 'datetime.parse: multiple time zone annotations';
      end if;
      r.zone = inner;
    end if;
  end do;
  result = r;
end fun;

fun _dtParse(s, opts)
  opts = opts or [];
  var t = _dtTrim('' & s);
  if t = '' then raise 'datetime.parse: empty input'; end if;

  var sfx = _dtSuffix(t);
  t = sfx.base;
  if t = '' then raise 'datetime.parse: empty timestamp'; end if;

  var optZone = opts.zone;
  if optZone = '' then optZone = nil; end if;
  if optZone = nil and opts.local = true then optZone = 'local'; end if;
  var zone = nil;
  if sfx.zone <> nil then
    if optZone <> nil then
      raise 'datetime.parse: zone option conflicts with the time zone suffix';
    end if;
    zone = sfx.zone;
  else
    zone = optZone;
  end if;
  // Validate the annotation even when an explicit offset fixes the instant.
  if zone <> nil then _dtZoneInfo(zone); end if;

  var hasOffset = false;
  var zulu = false;
  var offSec = 0;

  var last = t.substr(t.length() - 1, 1);
  if last = 'Z' or last = 'z' then
    hasOffset = true;
    zulu = true;
    t = t.substr(0, t.length() - 1);
  else
    var i = t.length() - 1;
    var at = -1;
    var go = true;
    while i >= 10 and go do
      var c = t.substr(i, 1);
      if c = '+' or c = '-' then
        at = i;
        go = false;
      else
        i -= 1;
      end if;
    end do;
    if at >= 0 then
      offSec = _dtParseOffset(t.substr(at));
      hasOffset = true;
      t = t.substr(0, at);
    end if;
  end if;
  t = _dtTrim(t);

  t = t.replace('T', ' ').replace('t', ' ');
  var sp = t.subpos(' ');
  var ds = t;
  var ts = '';
  if sp >= 0 then
    ds = t.substr(0, sp);
    ts = _dtTrim(t.substr(sp + 1));
  end if;

  var p1 = ds.subpos('-');
  if p1 < 0 then raise 'datetime.parse: expected YYYY-MM-DD in "' & s & '"'; end if;
  var y = ds.substr(0, p1).toNum();
  var rest = ds.substr(p1 + 1);
  var p2 = rest.subpos('-');
  if p2 < 0 then raise 'datetime.parse: expected YYYY-MM-DD in "' & s & '"'; end if;
  var m = rest.substr(0, p2).toNum();
  var d = rest.substr(p2 + 1).toNum();

  var hh = 0;
  var nn = 0;
  var ss = 0;
  var ff = 0;
  if ts <> '' then
    var dot = ts.subpos('.');
    if dot >= 0 then
      var f = ts.substr(dot + 1);
      ts = ts.substr(0, dot);
      if f.length() > 3 then f = f.substr(0, 3); end if;
      while f.length() < 3 do f &= '0'; end do;
      ff = f.toNum();
    end if;
    var q1 = ts.subpos(':');
    if q1 < 0 then
      hh = ts.toNum();
    else
      hh = ts.substr(0, q1).toNum();
      var tr = ts.substr(q1 + 1);
      var q2 = tr.subpos(':');
      if q2 < 0 then
        nn = tr.toNum();
      else
        nn = tr.substr(0, q2).toNum();
        ss = tr.substr(q2 + 1).toNum();
      end if;
    end if;
  end if;

  if not _dtValidDate(y, m, d) or hh > 23 or nn > 59 or ss > 59 then
    raise 'datetime.parse: invalid date/time "' & s & '"';
  end if;

  var days = _dtDaysFromCivil(y, m, d);
  var wallMs = (days * 86400 + hh * 3600 + nn * 60 + ss) * 1000 + ff;

  if zone <> nil then
    var zi = _dtZoneInfo(zone);
    if not hasOffset then
      result = _dtResolveWallMs(wallMs, zone, opts.disambiguation).ms;
      return;
    end if;
    var candidate = wallMs - offSec * 1000;
    if zulu then
      // RFC 9557: Z fixes the instant and does not claim a local offset.
      result = candidate;
      return;
    end if;
    var mode = ('' & (opts.offset or 'reject')).lower();
    if mode <> 'use' and mode <> 'ignore' and mode <> 'prefer' and mode <> 'reject' then
      raise 'datetime.parse: invalid offset mode "' & mode & '"';
    end if;
    if mode = 'use' then
      result = candidate;
      return;
    elsif mode = 'ignore' then
      result = _dtResolveWallMs(wallMs, zone, opts.disambiguation).ms;
      return;
    end if;
    var expected = _dtOffsetSecAt(zi, _dtFloorDiv(candidate, 1000));
    if expected = offSec then
      result = candidate;
    elsif mode = 'prefer' then
      result = _dtResolveWallMs(wallMs, zone, opts.disambiguation).ms;
    else
      raise 'datetime.parse: offset ' & _dtOffsetText(offSec) &
            ' does not match zone "' & zi.name & '" at that instant';
    end if;
    return;
  end if;

  if hasOffset then
    result = wallMs - offSec * 1000;
  else
    // Unqualified input is UTC, matching the documented prior behaviour.
    result = wallMs;
  end if;
end fun;

fun _dtFormat(ms, pattern, opts)
  opts = opts or [];
  var z = opts.zone or 'utc';
  var offSec = _dtZoneOffsetSec(z, ms);
  var t = ms + offSec * 1000;
  var days = _dtFloorDiv(t, _dtDayMs);
  var rem = t - days * _dtDayMs;
  var c = _dtCivilFromDays(days);
  var hh = rem div 3600000;
  rem = rem - hh * 3600000;
  var nn = rem div 60000;
  rem = rem - nn * 60000;
  var ss = rem div 1000;
  var ff = rem - ss * 1000;

  var p = pattern or 'yyyy-MM-dd hh:nn:ss';
  var out = '';
  var i = 0;
  while i < p.length() do
    var rest = p.substr(i);
    if rest.substr(0, 4) = 'yyyy' then
      out &= _dtPad(c.y, 4); i += 4;
    elsif rest.substr(0, 2) = 'yy' then
      out &= _dtPad(c.y mod 100, 2); i += 2;
    elsif rest.substr(0, 2) = 'mm' then
      out &= _dtPad(c.m, 2); i += 2;
    elsif rest.substr(0, 2) = 'dd' then
      out &= _dtPad(c.d, 2); i += 2;
    elsif rest.substr(0, 2) = 'hh' then
      out &= _dtPad(hh, 2); i += 2;
    elsif rest.substr(0, 2) = 'nn' then
      out &= _dtPad(nn, 2); i += 2;
    elsif rest.substr(0, 2) = 'ss' then
      out &= _dtPad(ss, 2); i += 2;
    elsif rest.substr(0, 3) = 'zzz' then
      out &= _dtPad(ff, 3); i += 3;
    elsif rest.substr(0, 3) = 'ooo' then
      out &= _dtOffsetText(offSec); i += 3;
    else
      out &= p.substr(i, 1); i += 1;
    end if;
  end do;
  result = out;
end fun;

fun _dtIso(ms, opts)
  opts = opts or [];
  var z = opts.zone or 'utc';
  var offSec = _dtZoneOffsetSec(z, ms);
  var body = _dtFormat(ms, 'yyyy-MM-ddThh:nn:ss.zzz', [zone: z]);
  if offSec = 0 then result = body & 'Z'; else result = body & _dtOffsetText(offSec); end if;
end fun;

fun _dtAdd(ms, opts)
  opts = opts or [];
  var z = opts.zone or 'utc';
  var offSec = _dtZoneOffsetSec(z, ms);
  var t = ms + offSec * 1000;
  var days = _dtFloorDiv(t, _dtDayMs);
  var rem = t - days * _dtDayMs;
  var c = _dtCivilFromDays(days);
  var y = c.y;
  var m = c.m;
  var d = c.d;
  var years = opts.years or 0;
  var months = opts.months or 0;
  if years <> 0 or months <> 0 then
    y += years;
    m += months;
    while m > 12 do m -= 12; y += 1; end do;
    while m < 1 do m += 12; y -= 1; end do;
    var maxd = _dtDaysInMonth(y, m);
    if d > maxd then d = maxd; end if;
  end if;
  var base = _dtDaysFromCivil(y, m, d) * _dtDayMs + rem;
  base += (opts.weeks or 0) * 7 * _dtDayMs;
  base += (opts.days or 0) * _dtDayMs;
  // Calendar units are applied to the wall time and resolved at the
  // destination. Hours, minutes and seconds are exact durations, so they are
  // added after the DST-aware resolution. This matches java.time and Temporal.
  var out = _dtResolveWallMs(base, z, opts.disambiguation).ms;
  out += (opts.hours or 0) * 3600000;
  out += (opts.minutes or 0) * 60000;
  out += (opts.seconds or 0) * 1000;
  result = out;
end fun;

fun _dtFromParts(y, mo, d, h, mi, s, ff, opts)
  opts = opts or [];
  if not _dtValidDate(y, mo, d) or h > 23 or mi > 59 or s > 59 or ff > 999 or ff < 0 then
    raise 'datetime.fromParts: invalid date/time';
  end if;
  var wallMs = (_dtDaysFromCivil(y, mo, d) * 86400 + h * 3600 + mi * 60 + s) * 1000 + ff;
  var zone = opts.zone;
  if zone = nil or zone = '' then
    result = wallMs;
    return;
  end if;
  result = _dtResolveWallMs(wallMs, zone, opts.disambiguation).ms;
end fun;

fun _dtDiff(a, b, unit)
  var d = a - b;
  var u = ('' & (unit or 'ms')).lower();
  if u = 'ms' then result = d;
  elsif u = 'seconds' or u = 's' then result = d div 1000;
  elsif u = 'minutes' or u = 'm' then result = d div 60000;
  elsif u = 'hours' or u = 'h' then result = d div 3600000;
  elsif u = 'days' or u = 'd' then result = d div _dtDayMs;
  else raise 'datetime.diff: unknown unit "' & unit & '"'; end if;
end fun;

class _DateTimeApi()
  fun now()
    result = HostUnixMs();
  end fun;

  fun parse(s, opts)
    result = _dtParse(s, opts);
  end fun;

  fun format(ms, pattern, opts)
    result = _dtFormat(ms, pattern, opts);
  end fun;

  fun iso(ms, opts)
    result = _dtIso(ms, opts);
  end fun;

  fun fromParts(y, mo, d, h, mi, s, ff, opts)
    result = _dtFromParts(y, mo, d, h, mi, s, ff, opts);
  end fun;

  fun add(ms, opts)
    result = _dtAdd(ms, opts);
  end fun;

  fun diff(a, b, unit)
    result = _dtDiff(a, b, unit);
  end fun;

  fun unix(ms)
    result = _dtFloorDiv(ms, 1000);
  end fun;

  fun fromUnix(sec, ms)
    result = sec * 1000 + (ms or 0);
  end fun;

  fun zoneOffset(zone, ms)
    result = _dtZoneOffset(zone, ms);
  end fun;

  fun zoneOffsetSeconds(zone, ms)
    result = _dtZoneOffsetSec(zone, ms);
  end fun;
end class;

var datetime = _DateTimeApi();
