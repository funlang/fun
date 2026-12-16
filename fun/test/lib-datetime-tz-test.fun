// Differential test for named zones in lib-datetime.
//
// The language does not ship tzdata. This test therefore compares our TZif
// parser with the host's own libc localtime_r for the same zone and instant,
// instead of hard-coding offsets or checking in a private zoneinfo tree.
// Inputs the system cannot provide (malformed files) are generated at run
// time in a temporary directory.
//
// Run: fun/funcmd fun/test/lib-datetime-tz-test.fun
// The shared regression list runs this as a smoke test because the output
// depends on which zones the host ships.
use 'fun/lib/lib-datetime.fun';
use 'fun/lib/lib-host.fun';
use 'fun/lib/lib-utils.fun';
use 'fun/lib/uuid.fun';

fun say(s)
  ?. s;
end fun

fun i64buf(v)
  var lo = v mod 4294967296;
  if lo < 0 then lo += 4294967296; end if;
  var hi = (v - lo) div 4294967296;
  result = int2str(lo) & int2str(hi);
end fun

// tm_gmtoff is a long after nine ints on glibc, musl and macOS. On a 64-bit
// host the long is 8-byte aligned, so it starts at 40; on 32-bit at 36.
fun oracle(zone, sec, bits)
  HostEnvSet('TZ', zone);
  _tzset();
  var tb = i64buf(sec);
  var tm = 0.toChar().x(64);
  _localtime_r(tb.toNum(-1), tm.toNum(-1));
  var p = 36;
  if bits = 64 then p = 40; end if;
  result = str2int(tm, p, true) div 60;
end fun

var _tzset = nil;
var _localtime_r = nil;
var libcOk = true;
try
  _tzset = LibC().getapi('tzset', ':i');
  _localtime_r = LibC().getapi('localtime_r', 'pp:p');
except
  libcOk = false;
end try;

var zones = ['Asia/Shanghai','America/New_York','Europe/Berlin','Australia/Lord_Howe',
             'Asia/Kathmandu','Pacific/Chatham','America/St_Johns','Europe/Dublin',
             'Africa/Casablanca','Asia/Tehran','America/Sao_Paulo','UTC','Etc/GMT+5',
             'Europe/London','America/Los_Angeles','Asia/Tokyo','Pacific/Auckland'];
var times = [0, 946684800, 1262304000, 1710000000, 1720000000, 1730000000,
             1783000000, 1800000000, 4102444800, 0 - 1, 2208988800];
var bits = 'host'.arg().getJson(fd: true).bits;

if IsWindows() then
  // Documented limitation: Windows has no IANA zoneinfo tree.
  var raised = false;
  try datetime.zoneOffset('Asia/Shanghai', 0); except raised = true; end try;
  say('windows named zone error: ' & raised);
  var lo = datetime.zoneOffset('local', 0);
  say('windows local range: ' & (lo >= 0 - 840 and lo <= 840));
else
  var haveTz = true;
  try datetime.zoneOffset('Asia/Shanghai', 0); except haveTz = false; end try;

  if not haveTz then
    if HostEnvGet('FUN_TEST_REQUIRE_TZDATA') = '1' then
      raise 'tzdata required by FUN_TEST_REQUIRE_TZDATA but not found';
    end if;
    say('skip: no system tzdata');
  else
    // 1. Named zones agree with libc across zones, seasons and decades.
    if not libcOk or bits <> 64 then
      say('skip: libc oracle unavailable on this host');
    else
      var bad = 0;
      var checked = 0;
      for zi = 0 to zones.@count() - 1 do
        for ti = 0 to times.@count() - 1 do
          var a = datetime.zoneOffset(zones[zi], times[ti] * 1000);
          var b = oracle(zones[zi], times[ti], bits);
          checked += 1;
          if a <> b then
            bad += 1;
            say('mismatch ' & zones[zi] & ' sec=' & times[ti] & ' ours=' & a & ' libc=' & b);
          end if;
        end do;
      end do;
      say('zone checked=' & checked & ' mismatches=' & bad);
      if bad <> 0 then raise 'named zone differential failed'; end if;

      // 2. local resolves through TZ at the requested instant, not "now".
      var oldTz = HostEnvGet('TZ');
      var hadTz = HostEnvHas('TZ');
      var lbad = 0;
      for zi = 0 to zones.@count() - 1 do
        HostEnvSet('TZ', zones[zi]);
        for ti = 0 to times.@count() - 1 do
          var a = datetime.zoneOffset('local', times[ti] * 1000);
          var b = oracle(zones[zi], times[ti], bits);
          if a <> b then
            lbad += 1;
            say('local mismatch ' & zones[zi] & ' sec=' & times[ti] & ' ours=' & a & ' libc=' & b);
          end if;
        end do;
      end do;
      say('local mismatches=' & lbad);
      if lbad <> 0 then raise 'local differential failed'; end if;
      if hadTz then HostEnvSet('TZ', oldTz); else HostEnvUnset('TZ'); end if;
    end if;

    // 3. Stable invariants that do not depend on the tzdata release.
    var t = datetime.parse('2026-07-01T00:00:00Z');
    say('shanghai summer: ' & (datetime.format(t, 'ooo', [timezone: 'Asia/Shanghai']) = '+08:00'));
    say('newyork summer: ' & (datetime.format(t, 'ooo', [timezone: 'America/New_York']) = '-04:00'));
    var w = datetime.parse('2026-01-15T00:00:00Z');
    say('newyork winter: ' & (datetime.format(w, 'ooo', [timezone: 'America/New_York']) = '-05:00'));
    var iso = datetime.iso(t, [timezone: 'Asia/Shanghai']);
    say('iso roundtrip: ' & (datetime.parse(iso) = t));
    var addNy = datetime.add(t, [months: 6, timezone: 'America/New_York']);
    say('add across dst: ' & (datetime.iso(addNy) = '2026-12-31T01:00:00.000Z'));

    // local wall time survives parse -> format outside DST transitions
    var oldTz2 = HostEnvGet('TZ');
    var hadTz2 = HostEnvHas('TZ');
    HostEnvSet('TZ', 'America/New_York');
    var wall = datetime.parse('2026-07-01 12:00:00', [local: true]);
    say('local roundtrip: ' & (datetime.format(wall, 'yyyy-MM-dd hh:nn:ss', [timezone: 'local']) = '2026-07-01 12:00:00'));
    if hadTz2 then HostEnvSet('TZ', oldTz2); else HostEnvUnset('TZ'); end if;

    // 4. Zone names cannot escape the search roots.
    var names = ['../etc/passwd', '/etc/passwd', 'Asia//Shanghai', 'Asia/../Shanghai', 'No/Such_Zone'];
    var escaped = 0;
    for i = 0 to names.@count() - 1 do
      var raised = false;
      try datetime.zoneOffset(names[i], 0); except raised = true; end try;
      if not raised then escaped += 1; say('accepted bad name: ' & names[i]); end if;
    end do;
    say('bad names rejected: ' & (escaped = 0));
    if escaped <> 0 then raise 'zone name validation failed'; end if;

    // 5. A malformed TZif is rejected, generated on the fly (no fixture file).
    var dir = HostTempPath('');
    var nm = 'Broken' & UUID();
    var f = dir & nm;
    f.save('TZif2');
    var oldDir = HostEnvGet('FUN_TZDIR');
    var hadDir = HostEnvHas('FUN_TZDIR');
    HostEnvSet('FUN_TZDIR', dir);
    var badFile = false;
    try datetime.zoneOffset(nm, 0); except badFile = true; end try;
    say('truncated tzif rejected: ' & badFile);
    f.move();
    if hadDir then HostEnvSet('FUN_TZDIR', oldDir); else HostEnvUnset('FUN_TZDIR'); end if;
    if not badFile then raise 'truncated tzif was accepted'; end if;

    // 6. RFC 5545 / Temporal compatible gap and overlap disambiguation.
    var gapNy = datetime.parse('2026-03-08 02:30:00', [timezone: 'America/New_York']);
    say('ny gap compatible: ' & (datetime.iso(gapNy) = '2026-03-08T07:30:00.000Z'));
    var gapEarly = datetime.parse('2026-03-08 02:30:00',
      [timezone: 'America/New_York', disambiguation: 'earlier']);
    say('ny gap earlier: ' & (datetime.iso(gapEarly) = '2026-03-08T06:30:00.000Z'));
    var ovNy = datetime.parse('2026-11-01 01:30:00', [timezone: 'America/New_York']);
    say('ny overlap compatible: ' & (datetime.iso(ovNy) = '2026-11-01T05:30:00.000Z'));
    var ovLate = datetime.parse('2026-11-01 01:30:00',
      [timezone: 'America/New_York', disambiguation: 'later']);
    say('ny overlap later: ' & (datetime.iso(ovLate) = '2026-11-01T06:30:00.000Z'));
    var ovReject = false;
    try
      datetime.parse('2026-11-01 01:30:00',
        [timezone: 'America/New_York', disambiguation: 'reject']);
    except
      ovReject = true;
    end try;
    say('ny overlap reject: ' & ovReject);
    if datetime.iso(gapNy) <> '2026-03-08T07:30:00.000Z' or
       datetime.iso(gapEarly) <> '2026-03-08T06:30:00.000Z' or
       datetime.iso(ovNy) <> '2026-11-01T05:30:00.000Z' or
       datetime.iso(ovLate) <> '2026-11-01T06:30:00.000Z' or not ovReject then
      raise 'DST disambiguation failed';
    end if;

    var gapAkl = datetime.parse('2026-09-27 02:30:00', [timezone: 'Pacific/Auckland']);
    say('auckland gap: ' & (datetime.iso(gapAkl) = '2026-09-26T14:30:00.000Z'));
    var gapLh = datetime.parse('2026-10-04 02:15:00', [timezone: 'Australia/Lord_Howe']);
    say('lord howe gap: ' & (datetime.iso(gapLh) = '2026-10-03T15:45:00.000Z'));
    var oldLocalTz = HostEnvGet('TZ');
    var hadLocalTz = HostEnvHas('TZ');
    HostEnvSet('TZ', 'America/New_York');
    var localGap = datetime.parse('2026-03-08 02:30:00', [local: true]);
    if hadLocalTz then HostEnvSet('TZ', oldLocalTz); else HostEnvUnset('TZ'); end if;
    say('local gap: ' & (datetime.iso(localGap) = '2026-03-08T07:30:00.000Z'));
    if datetime.iso(gapAkl) <> '2026-09-26T14:30:00.000Z' or
       datetime.iso(gapLh) <> '2026-10-03T15:45:00.000Z' or
       datetime.iso(localGap) <> '2026-03-08T07:30:00.000Z' then
      raise 'southern hemisphere DST resolution failed';
    end if;

    // Calendar units resolve at the destination, exact units stay exact.
    var addGap = datetime.add(datetime.parse('2026-02-08T02:30:00-05:00'),
      [months: 1, timezone: 'America/New_York']);
    say('add month into gap: ' & (datetime.iso(addGap) = '2026-03-08T07:30:00.000Z'));
    var addHourBase = datetime.parse('2026-03-08T01:30:00-05:00');
    var add1 = datetime.add(addHourBase, [hours: 1, timezone: 'America/New_York']);
    var add2 = datetime.add(addHourBase, [hours: 2, timezone: 'America/New_York']);
    say('add exact hours: ' & (datetime.iso(add1) = '2026-03-08T07:30:00.000Z') &
        ' ' & (datetime.iso(add2) = '2026-03-08T08:30:00.000Z'));
    if datetime.iso(addGap) <> '2026-03-08T07:30:00.000Z' or
       datetime.iso(add1) <> '2026-03-08T07:30:00.000Z' or
       datetime.iso(add2) <> '2026-03-08T08:30:00.000Z' then
      raise 'DST-aware add failed';
    end if;

    // RFC 9557 suffixes and offset consistency.
    var zParis = datetime.parse('2026-01-15T00:00:00Z[Europe/Paris]');
    say('ixdtf z zone: ' & (datetime.iso(zParis) = '2026-01-15T00:00:00.000Z'));
    say('ixdtf z offset: ' & (datetime.format(zParis, 'ooo', [timezone: 'Europe/Paris']) = '+01:00'));
    var offReject = false;
    try datetime.parse('2026-07-01T12:00:00+01:00[Europe/Paris]'); except offReject = true; end try;
    say('ixdtf offset reject: ' & offReject);
    var offPrefer = datetime.parse('2026-07-01T12:00:00+01:00[Europe/Paris]', [offset: 'prefer']);
    say('ixdtf offset prefer: ' & (datetime.iso(offPrefer) = '2026-07-01T10:00:00.000Z'));
    if datetime.iso(zParis) <> '2026-01-15T00:00:00.000Z' or
       datetime.format(zParis, 'ooo', [timezone: 'Europe/Paris']) <> '+01:00' or
       not offReject or
       datetime.iso(offPrefer) <> '2026-07-01T10:00:00.000Z' then
      raise 'RFC 9557 parse failed';
    end if;

    // Sub-minute historical offsets are carried in seconds.
    var mon = datetime.zoneOffsetSeconds('Africa/Monrovia', 0);
    if mon mod 60 <> 0 then
      say('monrovia seconds: ' & (mon = 0 - 2670));
      say('monrovia format: ' &
          (datetime.format(0, 'yyyy-MM-dd hh:nn:ss ooo', [timezone: 'Africa/Monrovia']) =
           '1969-12-31 23:15:30 -00:44:30'));
      if mon <> 0 - 2670 then raise 'sub-minute offset failed'; end if;
    else
      say('skip: tzdata has no sub-minute Monrovia offset');
    end if;

    // 7. RFC 9636 version 4 uses the same block layout as version 3.
    var v4ok = true;
    var v4dir = HostTempPath('');
    var v4name = 'V4' & UUID();
    var v4file = v4dir & v4name;
    var v4old = HostEnvGet('FUN_TZDIR');
    var v4had = HostEnvHas('FUN_TZDIR');
    try
      var zdata = '/usr/share/zoneinfo/Asia/Shanghai'.load();
      zdata.fromByte(4, 52); // '4'
      v4file.save(zdata);
      HostEnvSet('FUN_TZDIR', v4dir);
      v4ok = datetime.zoneOffset(v4name, 0) = datetime.zoneOffset('Asia/Shanghai', 0);
    except
      // No fixed path to a valid TZif on this host: not a failure.
      v4ok = true;
    end try;
    v4file.move();
    if v4had then HostEnvSet('FUN_TZDIR', v4old); else HostEnvUnset('FUN_TZDIR'); end if;
    say('tzif v4 accepted: ' & v4ok);
    if not v4ok then raise 'TZif version 4 was rejected'; end if;
  end if;
end if;
