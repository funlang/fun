// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// cron: a small, single-threaded scheduler for cron expressions and fixed
// intervals. Each CronScheduler owns its jobs and run/stop state.
//
//     use 'cron.fun';
//
//     var s = CronScheduler();
//     s.addJob('0 3 * * *', cleanup);
//     s.addJob('0-30 * * * * *', cleanup, [withSeconds: true]);
//     s.every('1s', refresh);
//
//     s.run();   // blocking
//     s.stop();  // stop the run() loop after the current callback
//
//     // or drive one pass without sleeping from your own loop:
//     s.tick();
//     var wait = s.nextWaitMs(200);
//
// addJob and every return a per-instance id; removeJob(id) removes one job
// and jobs() returns a snapshot. Ids start at 1 and are never reused.
//
// CronScheduler([onError: (job, err) { ... }]) reports callback exceptions with
// a job snapshot and runtime.lastError(); without it, they stay silent in the
// callback but jobs() still records the failure statistics.
//
// Jobs are scheduled by next occurrence: nextRun(id) returns the next time and
// run() sleeps until the nearest one (capped at 1s); missed runs fire once.
//
// Time zones
// ----------
// A scheduler can set a default zone and each job can override it. Named zones
// need the host's tzdata on POSIX; Windows supports UTC, local and fixed offsets
// only. The value follows lib-datetime: 'Asia/Shanghai', 'UTC', 'local',
// '+08:00' or '-0530'.
//
//     var s = CronScheduler([timezone: 'Asia/Shanghai']);
//     s.addJob('0 3 * * *', cleanup);                       // Asia/Shanghai
//     s.addJob('0 9 * * *', report, [timezone: '+08:00']);  // per-job override
//
// Precedence is: addJob timezone option, then the scheduler default, then the
// process-local zone. An empty option inherits the next level.
//
// Cron fields match the wall clock in the job's zone. A wall time is resolved
// with the RFC 5545 / Temporal "compatible" rule: across a spring-forward gap
// it shifts forward by the gap, and across a fall-back overlap it uses the
// earlier instant. Scheduling always picks the next instant strictly after
// "now", so a scheduler started inside a repeated hour still fires the
// remaining occurrence, and one wall occurrence never fires twice.
//
// `every` is a fixed elapsed interval on the monotonic clock and ignores zones.
//
// Create one scheduler per daemon or test; there is no process-global
// instance. The cron expression is Vixie/POSIX-compatible: 5 fields, names,
// ranges, lists and steps, plus the usual @hourly/@daily descriptors.
// withSeconds:true means a 6-field expression whose first field is seconds.
// Quartz/AWS extensions (? L W #, year) are deliberately rejected rather than
// guessed.
use 'lib-os.fun';
use 'runtime.fun';
use 'lib-datetime.fun';

fun _cronTrim(s)
  if s = nil then result = ''; return; end if;
  var a = 0;
  var b = s.length();
  while a < b and _cronSpace(s.substr(a, 1)) do a += 1; end do;
  while b > a and _cronSpace(s.substr(b - 1, 1)) do b -= 1; end do;
  result = s.substr(a, b - a);
end fun;

fun _cronSpace(c)
  result = c = ' ' or c = 9.toChar() or c = 13.toChar() or c = 10.toChar();
end fun;

// A zone value of nil or '' means "inherit the scheduler default".
fun _cronZoneName(zone)
  var z = _cronTrim('' & (zone or ''));
  if z = '' then result = nil; else result = z; end if;
end fun

// Fail with a cron-specific message instead of the lower-level tzdata error.
fun _cronZoneCheck(zone, whenMs)
  if zone = nil then result = true; return; end if;
  try
    datetime.zoneOffsetSeconds(zone, whenMs);
    result = true;
  except
    var msg = '';
    var e = runtime.lastError();
    if e <> nil and e['message'] <> nil then msg = '' & e['message']; end if;
    if msg <> '' then msg = ': ' & msg; end if;
    raise 'cron: unknown time zone "' & zone & '"' & msg;
  end try;
end fun

fun _cronSplit(s)
  result = new [];
  var cur = '';
  var i = 0;
  while i <= s.length() do
    var ch = '';
    if i < s.length() then ch = s.substr(i, 1); end if;
    if i = s.length() or _cronSpace(ch) then
      if cur <> '' then result.@add(cur); cur = ''; end if;
    else
      cur &= ch;
    end if;
    i += 1;
  end do;
end fun;

fun _cronSplitComma(s)
  result = new [];
  var cur = '';
  var i = 0;
  while i <= s.length() do
    var ch = '';
    if i < s.length() then ch = s.substr(i, 1); end if;
    if i = s.length() or ch = ',' then
      result.@add(cur);
      cur = '';
    else
      cur &= ch;
    end if;
    i += 1;
  end do;
end fun;

fun _cronDigits(s)
  if s = '' then result = false; return; end if;
  for i = 0 to s.length() - 1 do
    var c = s.substr(i, 1);
    if c < '0' or c > '9' then result = false; return; end if;
  end do;
  result = true;
end fun;

fun _cronName(text, names)
  if names = nil then result = nil; return; end if;
  var key = text.lower();
  if names.@has(key) then result = names[key]; else result = nil; end if;
end fun;

fun _cronValue(text, names, label, lo, hi)
  var v = _cronName(text, names);
  if v.type() = 0 then
    if not _cronDigits(text) then
      raise 'cron: ' & label & ': invalid value "' & text & '"';
    end if;
    v = text.toNum();
  end if;
  if v < lo or v > hi then
    raise 'cron: ' & label & ': value out of range: ' & ('' & v);
  end if;
  result = v;
end fun;

fun _cronPut(vals, v, dow)
  if dow and v = 7 then v = 0; end if;
  vals[v] = true;
end fun;

fun _cronAdd(vals, lo, hi, stepv, minv, maxv, label, dow)
  if lo < minv or hi > maxv or lo > hi or stepv <= 0 then
    raise 'cron: ' & label & ': invalid range';
  end if;
  var v = lo;
  while v <= hi do
    _cronPut(vals, v, dow);
    v += stepv;
  end do;
end fun;

// Parse one field into [vals: set, wild: bool].
fun _cronField(text, minv, maxv, names, label, dow)
  var vals = new [];
  var wild = false;
  var parts = _cronSplitComma(text);
  if parts.@count() = 0 then raise 'cron: ' & label & ': empty field'; end if;

  for i = 0 to parts.@count() - 1 do
    var p = _cronTrim(parts[i]);
    if p = '' then raise 'cron: ' & label & ': empty list item'; end if;
    if p = '*' then wild = true; end if;

    var stepv = 1;
    var base = p;
    var slash = p.subpos('/');
    if slash >= 0 then
      var stepText = p.substr(slash + 1);
      if not _cronDigits(stepText) then
        raise 'cron: ' & label & ': invalid step "' & stepText & '"';
      end if;
      stepv = stepText.toNum();
      if stepv <= 0 then raise 'cron: ' & label & ': step must be > 0'; end if;
      base = p.substr(0, slash);
    end if;

    if base = '*' then
      _cronAdd(vals, minv, maxv, stepv, minv, maxv, label, dow);
    else
      var dash = base.subpos('-');
      if dash >= 0 then
        var lo = _cronValue(_cronTrim(base.substr(0, dash)), names, label, minv, maxv);
        var hi = _cronValue(_cronTrim(base.substr(dash + 1)), names, label, minv, maxv);
        _cronAdd(vals, lo, hi, stepv, minv, maxv, label, dow);
      else
        if slash >= 0 then
          raise 'cron: ' & label & ': step requires * or a range';
        end if;
        _cronPut(vals, _cronValue(base, names, label, minv, maxv), dow);
      end if;
    end if;
  end do;

  result = new [];
  result['vals'] = vals;
  result['wild'] = wild;
end fun;

fun _cronMonthNames()
  result = [jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6,
            jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12];
end fun;

fun _cronDowNames()
  result = [sun: 0, mon: 1, tue: 2, wed: 3, thu: 4, fri: 5, sat: 6];
end fun;

// Parse an expression into an internal job schedule. Kept internal so tests can
// exercise field matching without running a real minute clock.
fun _cronParseExpr(expr, withSeconds)
  if expr = nil or ('' & expr) = '' then raise 'cron: empty expression'; end if;
  var text = _cronTrim('' & expr);
  var raw = text;
  var low = text.lower();
  var mac = false;
  if low = '@hourly' then text = '0 * * * *'; mac = true;
  elsif low = '@daily' or low = '@midnight' then text = '0 0 * * *'; mac = true;
  elsif low = '@weekly' then text = '0 0 * * 0'; mac = true;
  elsif low = '@monthly' then text = '0 0 1 * *'; mac = true;
  elsif low = '@yearly' or low = '@annually' then text = '0 0 1 1 *'; mac = true;
  elsif low.substr(0, 1) = '@' then
    raise 'cron: unsupported descriptor "' & text & '"';
  end if;
  if withSeconds and mac then text = '0 ' & text; end if;

  var fs = _cronSplit(text);
  var want = 5;
  if withSeconds then want = 6; end if;
  if fs.@count() <> want then
    raise 'cron: expected ' & want & ' fields, got ' & fs.@count();
  end if;

  var j = new [];
  j['withSeconds'] = withSeconds;
  j['expr'] = raw;
  var off = 0;
  if withSeconds then
    var sec = _cronField(fs[0], 0, 59, nil, 'second', false);
    j['second'] = sec['vals'];
    off = 1;
  end if;

  var mon = _cronField(fs[off + 3], 1, 12, _cronMonthNames(), 'month', false);
  var dom = _cronField(fs[off + 2], 1, 31, nil, 'day-of-month', false);
  var dow = _cronField(fs[off + 4], 0, 7, _cronDowNames(), 'day-of-week', true);
  j['minute'] = _cronField(fs[off + 0], 0, 59, nil, 'minute', false)['vals'];
  j['hour']   = _cronField(fs[off + 1], 0, 23, nil, 'hour', false)['vals'];
  j['dom']    = dom['vals'];
  j['month']  = mon['vals'];
  j['dow']    = dow['vals'];
  j['domWild'] = dom['wild'];
  j['dowWild'] = dow['wild'];
  result = j;
end fun;

fun _cronDow(y, m, d)
  var t = new [];
  t.@add(0); t.@add(3); t.@add(2); t.@add(5); t.@add(0);
  t.@add(3); t.@add(5); t.@add(1); t.@add(4); t.@add(6);
  t.@add(2); t.@add(4);
  var yy = y;
  if m < 3 then yy -= 1; end if;
  result = (yy + yy div 4 - yy div 100 + yy div 400 + t[m - 1] + d) mod 7;
end fun;

fun _cronNow()
  var s = 1.time().format('yyyy-mm-dd hh:nn:ss');
  var n = new [];
  n['year']   = s.substr(0, 4).toNum();
  n['month']  = s.substr(5, 2).toNum();
  n['day']    = s.substr(8, 2).toNum();
  n['hour']   = s.substr(11, 2).toNum();
  n['minute'] = s.substr(14, 2).toNum();
  n['second'] = s.substr(17, 2).toNum();
  n['dow']    = _cronDow(n['year'], n['month'], n['day']);
  result = n;
end fun;

fun _cronNowMs()
  var p = -2;
  var f = -1;
  result = p.time() div (f.time() div 1000);
end fun;

// Convert an absolute instant to cron's civil fields in a zone. Localtime is
// used when zone is nil, matching the pre-zone behavior of _cronNow().
fun _cronWallFromMs(ms, zone)
  var z = zone;
  if z = nil or z = '' then z = 'local'; end if;
  var o = new [];
  o['timezone'] = z;
  var s = datetime.format(ms, 'yyyy-mm-dd hh:nn:ss', o);
  var n = new [];
  n['year']   = s.substr(0, 4).toNum();
  n['month']  = s.substr(5, 2).toNum();
  n['day']    = s.substr(8, 2).toNum();
  n['hour']   = s.substr(11, 2).toNum();
  n['minute'] = s.substr(14, 2).toNum();
  n['second'] = s.substr(17, 2).toNum();
  n['dow']    = _cronDow(n['year'], n['month'], n['day']);
  result = n;
end fun;

fun _cronInstantFromWall(n, zone, dis)
  var z = zone;
  if z = nil or z = '' then z = 'local'; end if;
  var d = dis;
  if d = nil or d = '' then d = 'compatible'; end if;
  var o = new [];
  o['timezone'] = z;
  o['disambiguation'] = d;
  result = datetime.fromParts(n['year'], n['month'], n['day'],
                              n['hour'], n['minute'], n['second'], 0, o);
end fun;

// Resolve the first instant for a wall occurrence that is strictly after the
// reference instant. "compatible" handles a spring gap by shifting forward.
// If the earlier side of a fall-back overlap has already passed, "later" picks
// the remaining occurrence. Returning nil means the whole wall time is past.
fun _cronResolveAfter(n, zone, afterMs)
  var at = _cronInstantFromWall(n, zone, 'compatible');
  if at > afterMs then result = at; return; end if;
  at = _cronInstantFromWall(n, zone, 'later');
  if at > afterMs then result = at; return; end if;
  result = nil;
end fun;

// Current time as Unix milliseconds. Tests can override the clock map's
// 'instant' entry; otherwise it is derived from the clock's wall fields, which
// keeps the existing wall+mono test seam coherent.
fun _cronNowInstant(c, wall)
  if c <> nil and c['instant'] <> nil then result = c['instant'](); return; end if;
  if wall = nil then
    if c <> nil then wall = c['wall'](); else wall = _cronNow(); end if;
  end if;
  result = _cronInstantFromWall(wall, nil, 'compatible');
end fun;

fun _cronMatch(j, n)
  if not j['month'][n['month']] then result = false; return; end if;
  if not j['hour'][n['hour']] then result = false; return; end if;
  if not j['minute'][n['minute']] then result = false; return; end if;
  if j['withSeconds'] then
    if not j['second'][n['second']] then result = false; return; end if;
  elsif n['second'] <> 0 then
    result = false;
    return;
  end if;

  var dm = j['dom'][n['day']] <> nil;
  var dw = j['dow'][n['dow']] <> nil;
  if j['domWild'] then
    if j['dowWild'] then result = true; else result = dw; end if;
  elsif j['dowWild'] then
    result = dm;
  else
    result = dm or dw;
  end if;
end fun;

fun _cronDurationMs(v)
  if v.type() = 0 then raise 'cron: interval is required'; end if;
  if v.type() = 3 or v.type() = 5 then
    var n = v div 1;
    if n <= 0 then raise 'cron: interval must be > 0'; end if;
    result = n;
    return;
  end if;
  if v.type() <> 8 then raise 'cron: interval must be a number of milliseconds or a duration string'; end if;

  var s = _cronTrim('' & v).lower();
  if s = '' then raise 'cron: interval is empty'; end if;
  var total = 0;
  var num = '';
  var i = 0;
  while i < s.length() do
    var c = s.substr(i, 1);
    if c >= '0' and c <= '9' then
      num &= c;
    else
      if num = '' then raise 'cron: invalid interval "' & ('' & v) & '"'; end if;
      var unit = c;
      var mult = 0;
      if c = 'm' then
        if i + 1 < s.length() and s.substr(i + 1, 1) = 's' then
          unit = 'ms';
          i += 1;
        end if;
      end if;
      if unit = 'ms' then mult = 1;
      elsif unit = 's' then mult = 1000;
      elsif unit = 'm' then mult = 60 * 1000;
      elsif unit = 'h' then mult = 60 * 60 * 1000;
      elsif unit = 'd' then mult = 24 * 60 * 60 * 1000;
      else raise 'cron: unknown duration unit "' & unit & '"'; end if;
      total += num.toNum() * mult;
      num = '';
    end if;
    i += 1;
  end do;
  if num <> '' then raise 'cron: duration is missing a unit: "' & ('' & v) & '"'; end if;
  if total <= 0 then raise 'cron: interval must be > 0'; end if;
  result = total;
end fun;

fun _cronLeap(y)
  result = (y mod 4 = 0) and (y mod 100 <> 0 or y mod 400 = 0);
end fun;

fun _cronDaysInMonth(y, m)
  if m = 2 then
    if _cronLeap(y) then result = 29; else result = 28; end if;
  elsif m = 4 or m = 6 or m = 9 or m = 11 then
    result = 30;
  else
    result = 31;
  end if;
end fun;

fun _cronAt(y, mo, d, h, mi, s, dow)
  var n = new [];
  n['year'] = y;
  n['month'] = mo;
  n['day'] = d;
  n['hour'] = h;
  n['minute'] = mi;
  n['second'] = s;
  n['dow'] = dow;
  result = n;
end fun;

fun _cronDayNumber(y, m, d)
  var yy = y;
  var mm = m;
  if mm <= 2 then yy -= 1; mm += 12; end if;
  result = 365 * yy + yy div 4 - yy div 100 + yy div 400
         + (153 * (mm - 3) + 2) div 5 + d - 719469;
end fun;

fun _cronDiffSec(a, b)
  var days = _cronDayNumber(b['year'], b['month'], b['day'])
           - _cronDayNumber(a['year'], a['month'], a['day']);
  result = days * 86400
         + (b['hour'] - a['hour']) * 3600
         + (b['minute'] - a['minute']) * 60
         + (b['second'] - a['second']);
end fun;

fun _cronNext(j, from)
  var y  = from['year'];
  var mo = from['month'];
  var d  = from['day'];
  var h  = from['hour'];
  var mi = from['minute'];
  var s  = from['second'];
  var dow = from['dow'];

  if j['withSeconds'] then
    s += 1;
  else
    mi += 1;
    s = 0;
  end if;
  if s > 59 then s = 0; mi += 1; end if;
  if mi > 59 then mi = 0; h += 1; end if;
  if h > 23 then h = 0; d += 1; dow = (dow + 1) mod 7; end if;
  if d > _cronDaysInMonth(y, mo) then
    d = 1;
    mo += 1;
    if mo > 12 then mo = 1; y += 1; end if;
  end if;

  var guard = 0;
  while guard < 366 * 8 do
    if j['month'][mo] then
      var dm = j['dom'][d] <> nil;
      var dw = j['dow'][dow] <> nil;
      var dayOk = false;
      if j['domWild'] then
        if j['dowWild'] then dayOk = true; else dayOk = dw; end if;
      elsif j['dowWild'] then
        dayOk = dm;
      else
        dayOk = dm or dw;
      end if;
      if dayOk then
        var hh = h;
        while hh <= 23 do
          if j['hour'][hh] then
            var mstart = 0;
            if hh = h then mstart = mi; end if;
            var mm = mstart;
            while mm <= 59 do
              if j['minute'][mm] then
                var sstart = 0;
                if hh = h and mm = mi then sstart = s; end if;
                if j['withSeconds'] then
                  var ss = sstart;
                  while ss <= 59 do
                    if j['second'][ss] then
                      result = _cronAt(y, mo, d, hh, mm, ss, dow);
                      return;
                    end if;
                    ss += 1;
                  end do;
                elsif sstart = 0 then
                  result = _cronAt(y, mo, d, hh, mm, 0, dow);
                  return;
                end if;
              end if;
              mm += 1;
            end do;
          end if;
          hh += 1;
        end do;
      end if;
    end if;

    d += 1;
    dow = (dow + 1) mod 7;
    h = 0; mi = 0; s = 0;
    if d > _cronDaysInMonth(y, mo) then
      d = 1;
      mo += 1;
      if mo > 12 then mo = 1; y += 1; end if;
    end if;
    guard += 1;
  end do;
  result = nil;
end fun;

fun _cronJobView(j)
  var item = new [];
  item['id'] = j['id'];
  item['kind'] = j['kind'];
  if j['kind'] = 'cron' then
    item['expr'] = j['expr'];
    item['withSeconds'] = j['withSeconds'];
    if j['timezone'] = nil then item['timezone'] = 'local'; else item['timezone'] = j['timezone']; end if;
  else
    item['intervalMs'] = j['intervalMs'];
  end if;
  var st = new [];
  st['lastRunAt'] = j['lastRunAt'];
  st['lastSuccessAt'] = j['lastSuccessAt'];
  st['errors'] = j['errors'];
  st['lastErrorMessage'] = j['lastErrorMessage'];
  item['stats'] = st;
  result = item;
end fun;

class CronScheduler(opts)
  var _jobs = new [];
  var _running = false;
  var _stopped = false;
  var _nextId = 1;
  var _onError = nil;
  var _byId = new [];
  var _heap = new [];
  var _heapN = 0;
  var _deadHeap = 0;
  var _deadJobs = 0;
  var _inTick = false;
  var _lastInstant = nil;
  var _lastMono = 0;
  var _clock = nil;
  var _timezone = nil;

  if opts <> nil then
    if opts.@has('onError') then
      _onError = opts['onError'];
    end if;
    if opts.@has('timezone') then
      _timezone = _cronZoneName(opts['timezone']);
    end if;
  end if;
  if _timezone <> nil then _cronZoneCheck(_timezone, datetime.now()); end if;

  // Internal test seam: wall/mono/instant/time/sleep. Not a public constructor
  // option. 'instant' is Unix milliseconds and keeps zone tests deterministic.
  fun _clk()
    if _clock = nil then
      _clock = new [];
      _clock['wall'] = () { result = _cronNow(); };
      _clock['mono'] = () { result = _cronNowMs(); };
      _clock['instant'] = () { result = datetime.now(); };
      _clock['time'] = () { result = 1.time(); };
      _clock['sleep'] = (ms) { sleep(ms); };
    end if;
    result = _clock;
  end fun;

  fun _heapLess(a, b)
    if a['nextMs'] <> b['nextMs'] then
      result = a['nextMs'] < b['nextMs'];
    else
      result = a['id'] < b['id'];
    end if;
  end fun;

  fun _heapSwap(i, j)
    var t = _heap[i];
    _heap[i] = _heap[j];
    _heap[j] = t;
  end fun;

  fun _siftUp(i)
    var done = false;
    while i > 0 and not done do
      var p = (i - 1) div 2;
      if this._heapLess(_heap[i], _heap[p]) then
        this._heapSwap(i, p);
        i = p;
      else
        done = true;
      end if;
    end do;
  end fun;

  fun _siftDown(i)
    var done = false;
    while not done do
      var l = 2 * i + 1;
      if l >= _heapN then
        done = true;
      else
        var r = l + 1;
        var m = i;
        if this._heapLess(_heap[l], _heap[m]) then m = l; end if;
        if r < _heapN and this._heapLess(_heap[r], _heap[m]) then m = r; end if;
        if m = i then
          done = true;
        else
          this._heapSwap(i, m);
          i = m;
        end if;
      end if;
    end do;
  end fun;

  fun _heapPush(j)
    j['inHeap'] = true;
    _heap[_heapN] = j;
    _heapN += 1;
    this._siftUp(_heapN - 1);
  end fun;

  fun _heapPop()
    if _heapN <= 0 then result = nil; return; end if;
    var top = _heap[0];
    top['inHeap'] = false;
    _heapN -= 1;
    if _heapN > 0 then
      _heap[0] = _heap[_heapN];
      _heap[_heapN] = nil;
      this._siftDown(0);
    else
      _heap[0] = nil;
    end if;
    result = top;
  end fun;

  fun _heapPeek()
    if _heapN <= 0 then result = nil; else result = _heap[0]; end if;
  end fun;

  fun _heapify()
    var i = (_heapN div 2) - 1;
    while i >= 0 do
      this._siftDown(i);
      i -= 1;
    end do;
  end fun;

  fun _compact()
    var live = new [];
    var map = new [];
    for j in _jobs do
      if not j['removed'] then
        live.@add(j);
        map['id:' & j['id']] = j;
      end if;
    end do;
    _jobs = live;
    _byId = map;
    _heap = new [];
    _heapN = 0;
    for j in live do this._heapPush(j); end do;
    _deadHeap = 0;
    _deadJobs = 0;
  end fun;

  fun _maybeCompact()
    if _deadJobs > 0 and _deadJobs = _jobs.@count() then
      this._compact();
    elsif _deadJobs > 256 and _deadJobs * 2 > _jobs.@count() then
      this._compact();
    elsif _deadHeap > 256 and _deadHeap * 2 > _heapN then
      this._compact();
    end if;
  end fun;

  fun addJob(expr, fn, opts)
    var ws = false;
    if opts <> nil then
      if opts.type() = 11 then ws = opts;
      elsif opts.@has('withSeconds') then
        if opts['withSeconds'] then ws = true; end if;
      end if;
    end if;
    var j = _cronParseExpr(expr, ws);
    var c = this._clk();
    var nowInstant = _cronNowInstant(c);
    var z = _timezone;
    if opts <> nil and opts.type() <> 11 and opts.@has('timezone') then
      var oz = _cronZoneName(opts['timezone']);
      if oz <> nil then z = oz; end if;
    end if;
    if z <> nil then _cronZoneCheck(z, nowInstant); end if;
    var n = c['wall']();
    if z <> nil then n = _cronWallFromMs(nowInstant, z); end if;
    var nx = _cronNext(j, n);
    if nx = nil then raise 'cron: no occurrence in the next 8 years'; end if;
    var nxAt = _cronResolveAfter(nx, z, nowInstant);
    var guard = 0;
    var more = true;
    while more and nxAt = nil and guard < 1000 do
      nx = _cronNext(j, nx);
      if nx = nil then
        more = false;
      else
        nxAt = _cronResolveAfter(nx, z, nowInstant);
        guard += 1;
      end if;
    end do;
    if nxAt = nil then raise 'cron: no occurrence in the next 8 years'; end if;
    j['id'] = _nextId;
    _nextId += 1;
    j['kind'] = 'cron';
    j['timezone'] = z;
    j['fn'] = fn;
    j['nextWall'] = nx;
    j['nextAt'] = nxAt;
    j['nextMs'] = c['mono']() + (nxAt - nowInstant);
    j['removed'] = false;
    j['errors'] = 0;
    j['lastRunAt'] = nil;
    j['lastSuccessAt'] = nil;
    j['lastErrorMessage'] = nil;
    _jobs.@add(j);
    _byId['id:' & j['id']] = j;
    this._heapPush(j);
    result = j['id'];
  end fun;

  fun every(interval, fn)
    var ms = _cronDurationMs(interval);
    var c = this._clk();
    var j = new [];
    j['id'] = _nextId;
    _nextId += 1;
    j['kind'] = 'every';
    j['intervalMs'] = ms;
    j['nextMs'] = c['mono']() + ms;
    j['fn'] = fn;
    j['removed'] = false;
    j['errors'] = 0;
    j['lastRunAt'] = nil;
    j['lastSuccessAt'] = nil;
    j['lastErrorMessage'] = nil;
    _jobs.@add(j);
    _byId['id:' & j['id']] = j;
    this._heapPush(j);
    result = j['id'];
  end fun;

  fun run()
    if _running then raise 'cron: already running'; end if;
    if _inTick then raise 'cron: already ticking'; end if;
    _running = true;
    _stopped = false;
    var c = this._clk();
    _lastInstant = nil;
    _lastMono = 0;
    try
      while not _stopped do
        this._pass(c);
        if not _stopped then
          var wait = this._nextWait(c['mono']());
          if wait < 10 then wait = 10; end if;
          c['sleep'](wait);
        end if;
      end do;
    finally
      _running = false;
    end try;
  end fun;

  fun _pass(c)
    var n = c['wall']();
    var nowMs = c['mono']();
    var nowInstant = _cronNowInstant(c, n);
    if _lastInstant = nil then
      this._rebaseCron(nowInstant, nowMs);
    else
      var instD = nowInstant - _lastInstant;
      var monoD = nowMs - _lastMono;
      if instD - monoD > 2000 or monoD - instD > 2000 then
        this._rebaseCron(nowInstant, nowMs);
      end if;
    end if;
    _lastInstant = nowInstant;
    _lastMono = nowMs;
    result = this._tick(n, nowMs, nowInstant);
  end fun;

  fun tick()
    if _running then raise 'cron: already running'; end if;
    if _inTick then raise 'cron: already ticking'; end if;
    if _stopped then result = 0; return; end if;
    var c = this._clk();
    result = this._pass(c);
  end fun;

  fun nextWaitMs(maxMs)
    var cap = 1000;
    if maxMs.type() <> 0 then
      cap = maxMs;
      if cap < 0 then cap = 0; end if;
    end if;
    if _stopped then result = cap; return; end if;
    if _inTick then result = 0; return; end if;
    var c = this._clk();
    var nowMs = c['mono']();
    var done = false;
    while not done do
      var top = this._heapPeek();
      if top = nil then
        result = cap;
        return;
      elsif top['removed'] then
        this._heapPop();
        if _deadHeap > 0 then _deadHeap -= 1; end if;
      else
        var d = top['nextMs'] - nowMs;
        if d < 0 then d = 0; end if;
        if d > cap then d = cap; end if;
        result = d;
        return;
      end if;
    end do;
  end fun;

  fun _nextWait(nowMs)
    var done = false;
    while not done do
      var top = this._heapPeek();
      if top = nil then
        result = 1000;
        return;
      elsif top['removed'] then
        this._heapPop();
        if _deadHeap > 0 then _deadHeap -= 1; end if;
      else
        var d = top['nextMs'] - nowMs;
        if d < 0 then d = 0; end if;
        if d > 1000 then d = 1000; end if;
        result = d;
        return;
      end if;
    end do;
  end fun;

  fun _rebaseCron(nowInstant, nowMs)
    for j in _jobs do
      if j['kind'] = 'cron' and j['nextAt'] <> nil and not j['removed'] then
        var d = j['nextAt'] - nowInstant;
        if d < 0 then d = 0; end if;
        j['nextMs'] = nowMs + d;
      end if;
    end do;
    this._heapify();
  end fun;

  fun stop()
    _stopped = true;
  end fun;

  fun removeJob(id)
    if id = nil then result = false; return; end if;
    if id.type() <> 3 then result = false; return; end if;
    if id <= 0 then result = false; return; end if;
    var key = 'id:' & id;
    var j = _byId[key];
    if j = nil then result = false; return; end if;
    j['removed'] = true;
    _byId[key] = nil;
    _deadJobs += 1;
    if j['inHeap'] then _deadHeap += 1; end if;
    result = true;
    if not _inTick then this._maybeCompact(); end if;
  end fun;

  fun jobs()
    result = new [];
    for j in _jobs do
      if not j['removed'] then result.@add(_cronJobView(j)); end if;
    end do;
  end fun;

  fun nextRun(id)
    if id = nil then result = nil; return; end if;
    if id.type() <> 3 then result = nil; return; end if;
    if id <= 0 then result = nil; return; end if;
    var j = _byId['id:' & id];
    if j = nil then result = nil; return; end if;
    var c = this._clk();
    if j['kind'] = 'cron' then
      var nowInstant = _cronNowInstant(c);
      var n = c['wall']();
      if j['timezone'] <> nil then n = _cronWallFromMs(nowInstant, j['timezone']); end if;
      var nx = _cronNext(j, n);
      var nxAt = nil;
      var guard = 0;
      while nx <> nil and nxAt = nil and guard < 1000 do
        nxAt = _cronResolveAfter(nx, j['timezone'], nowInstant);
        if nxAt = nil then nx = _cronNext(j, nx); end if;
        guard += 1;
      end do;
      if nxAt = nil then result = nil; return; end if;
      result = c['time']() + (nxAt - nowInstant) / 86400000;
    else
      var nowMs = c['mono']();
      var nextAt = j['nextMs'];
      var interval = j['intervalMs'];
      if nextAt <= nowMs then
        var k = (nowMs - nextAt) div interval + 1;
        nextAt += k * interval;
      end if;
      result = c['time']() + (nextAt - nowMs) / 86400000;
    end if;
  end fun;

  fun _invoke(j)
    var c = this._clk();
    j['lastRunAt'] = c['time']();
    var failed = false;
    var e = nil;
    try
      j['fn']();
    except
      failed = true;
      try
        e = runtime.lastError();
      except
      end try;
    end try;
    if failed then
      j['errors'] += 1;
      if e <> nil and e['message'] <> nil then
        var msg = '' & e['message'];
        if msg.length() > 1024 then msg = msg.substr(0, 1024) & '...'; end if;
        j['lastErrorMessage'] = msg;
      else
        j['lastErrorMessage'] = nil;
      end if;
      this._reportError(j, e);
    else
      j['lastErrorMessage'] = nil;
      j['lastSuccessAt'] = c['time']();
    end if;
  end fun;

  fun _reportError(j, e)
    if _onError = nil then return; end if;
    try
      _onError(_cronJobView(j), e);
    except
    end try;
  end fun;

  fun _tick(n, nowMs, nowInstant)
    if _stopped then result = 0; return; end if;
    if nowInstant = nil then
      nowInstant = _cronInstantFromWall(n, nil, 'compatible');
    end if;
    _inTick = true;
    var c = this._clk();
    var fired = 0;
    var batch = new [];
    var done = false;
    while not done do
      var top = this._heapPeek();
      if top = nil then
        done = true;
      elsif top['removed'] then
        this._heapPop();
        if _deadHeap > 0 then _deadHeap -= 1; end if;
      elsif top['nextMs'] > nowMs then
        done = true;
      else
        batch.@add(this._heapPop());
      end if;
    end do;

    var i = 0;
    while i < batch.@count() and not _stopped do
      var j = batch[i];
      if not j['removed'] then
        if j['kind'] = 'cron' then
          if j['nextAt'] <> nil and j['nextAt'] <= nowInstant then
            fired += 1;
            this._invoke(j);
            if not j['removed'] then
              var afterInstant = _cronNowInstant(c);
              var afterWall = _cronWallFromMs(afterInstant, j['timezone']);
              var nx = _cronNext(j, afterWall);
              var nxAt = nil;
              var guard = 0;
              while nx <> nil and nxAt = nil and guard < 1000 do
                nxAt = _cronResolveAfter(nx, j['timezone'], afterInstant);
                if nxAt = nil then nx = _cronNext(j, nx); end if;
                guard += 1;
              end do;
              if nxAt = nil then
                this.removeJob(j['id']);
              else
                j['nextWall'] = nx;
                j['nextAt'] = nxAt;
                j['nextMs'] = c['mono']() + (nxAt - afterInstant);
                this._heapPush(j);
              end if;
            end if;
          else
            // Clock moved backward: the absolute trigger has not arrived yet.
            var d = 0;
            if j['nextAt'] <> nil then d = j['nextAt'] - nowInstant; end if;
            if d < 0 then d = 0; end if;
            j['nextMs'] = nowMs + d;
            this._heapPush(j);
          end if;
        else
          fired += 1;
          var interval = j['intervalMs'];
          var nextAt = nowMs + interval;
          this._invoke(j);
          if not j['removed'] then
            var afterMs = c['mono']();
            if nextAt <= afterMs then nextAt = afterMs + interval; end if;
            j['nextMs'] = nextAt;
            this._heapPush(j);
          end if;
        end if;
      end if;
      i += 1;
    end do;
    while i < batch.@count() do
      var j = batch[i];
      if not j['removed'] then this._heapPush(j); end if;
      i += 1;
    end do;
    _inTick = false;
    this._maybeCompact();
    result = fired;
  end fun;
end class;
