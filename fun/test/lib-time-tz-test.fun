// Differential test for named zones in lib-time.
//
// The language does not ship tzdata. This test therefore compares our TZif
// parser with the host's own libc localtime_r for the same zone and instant,
// instead of hard-coding offsets or checking in a private zoneinfo tree.
// Inputs the system cannot provide (malformed files) are generated at run
// time in a temporary directory.
//
// Run: fun/funcmd fun/test/lib-time-tz-test.fun
// The shared regression list runs this as a smoke test because the output
// depends on which zones the host ships.
use 'fun/lib/lib-time.fun';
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
    say('shanghai summer: ' & (datetime.format(t, 'ooo', [zone: 'Asia/Shanghai']) = '+08:00'));
    say('newyork summer: ' & (datetime.format(t, 'ooo', [zone: 'America/New_York']) = '-04:00'));
    var w = datetime.parse('2026-01-15T00:00:00Z');
    say('newyork winter: ' & (datetime.format(w, 'ooo', [zone: 'America/New_York']) = '-05:00'));
    var iso = datetime.iso(t, [zone: 'Asia/Shanghai']);
    say('iso roundtrip: ' & (datetime.parse(iso) = t));
    var addNy = datetime.add(t, [months: 6, zone: 'America/New_York']);
    say('add across dst: ' & (datetime.iso(addNy) = '2026-12-31T01:00:00.000Z'));

    // local wall time survives parse -> format outside DST transitions
    var oldTz2 = HostEnvGet('TZ');
    var hadTz2 = HostEnvHas('TZ');
    HostEnvSet('TZ', 'America/New_York');
    var wall = datetime.parse('2026-07-01 12:00:00', [local: true]);
    say('local roundtrip: ' & (datetime.format(wall, 'yyyy-MM-dd hh:nn:ss', [zone: 'local']) = '2026-07-01 12:00:00'));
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
  end if;
end if;
