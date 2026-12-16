// Deterministic tests for the datetime helpers in lib-datetime.fun.
// Only UTC and fixed offsets are asserted; the host's local offset is checked
// as a range so the snapshot stays stable across time zones.
use 'fun/lib/lib-datetime.fun';

fun ok(name, v)
  ?. name & ': ' & v;
end fun;

ok('epoch', datetime.parse('1970-01-01T00:00:00Z') = 0);
ok('offset east', datetime.parse('2026-12-13T10:00:00+08:00') = 1797127200000);
ok('offset west', datetime.parse('2026-12-13T10:00:00-05:30') = 1797175800000);
ok('offset compact', datetime.parse('2026-12-13T10:00:00+0800') = 1797127200000);
ok('utc default', datetime.parse('2026-12-13 10:00:00') = 1797156000000);
ok('minutes only', datetime.parse('2026-12-13T10:00') = 1797156000000);
ok('date only', datetime.parse('2026-12-13') = 1797120000000);
ok('leap day', datetime.parse('2024-02-29T00:00:00Z') = 1709164800000);
ok('fraction', datetime.parse('1970-01-01T00:00:01.234567Z') = 1234);
ok('fraction short', datetime.parse('2026-12-13T10:00:00.5Z') = 1797156000500);

ok('format utc', datetime.format(0, 'yyyy-MM-dd hh:nn:ss') = '1970-01-01 00:00:00');
ok('format east', datetime.format(0, 'yyyy-MM-dd hh:nn:ss', [timezone: '+08:00']) = '1970-01-01 08:00:00');
ok('format west', datetime.format(0, 'yy-mm-dd hh:nn:ss.zzz ooo', [timezone: '-05:30']) = '69-12-31 18:30:00.000 -05:30');
ok('iso utc', datetime.iso(0) = '1970-01-01T00:00:00.000Z');
ok('iso east', datetime.iso(0, [timezone: '+08:00']) = '1970-01-01T08:00:00.000+08:00');
ok('iso west', datetime.iso(0, [timezone: '-05:30']) = '1969-12-31T18:30:00.000-05:30');

ok('add day', datetime.add(0, [days: 1]) = 86400000);
ok('add week', datetime.add(0, [weeks: 1]) = 604800000);
ok('add hour back', datetime.add(0, [hours: 0 - 1]) = 0 - 3600000);
ok('add month clamp', datetime.iso(datetime.add(datetime.parse('2026-01-31T00:00:00Z'), [months: 1])) = '2026-02-28T00:00:00.000Z');
ok('add year clamp', datetime.iso(datetime.add(datetime.parse('2024-02-29T00:00:00Z'), [years: 1])) = '2025-02-28T00:00:00.000Z');

ok('diff hours', datetime.diff(86400000, 0, 'hours') = 24);
ok('diff negative', datetime.diff(0, 86400000, 'days') = 0 - 1);
ok('unix floor', datetime.unix(1999) = 1);
ok('from unix', datetime.fromUnix(1, 999) = 1999);

ok('zone east', datetime.zoneOffset('+08:00', 0) = 480);
ok('zone west', datetime.zoneOffset('-05:30', 0) = 0 - 330);
ok('zone utc', datetime.zoneOffset('UTC', 0) = 0);
ok('zone seconds east', datetime.zoneOffsetSeconds('+08:00', 0) = 28800);
ok('zone seconds west', datetime.zoneOffsetSeconds('-05:30', 0) = 0 - 19800);

ok('offset seconds parse', datetime.parse('1970-01-01T00:00:00-00:44:30') = 2670000);
ok('format offset seconds', datetime.format(0, 'ooo', [timezone: '-00:44:30']) = '-00:44:30');
ok('iso offset seconds', datetime.iso(0, [timezone: '-00:44:30']) = '1969-12-31T23:15:30.000-00:44:30');

ok('ixdtf fixed', datetime.parse('2026-12-13T10:00:00+08:00[+08:00]') = 1797127200000);
ok('ixdtf utc', datetime.parse('2026-12-13T10:00:00[UTC]') = 1797156000000);
ok('ixdtf z utc', datetime.parse('2026-12-13T10:00:00Z[UTC]') = 1797156000000);
ok('ixdtf elective tag', datetime.parse('2026-12-13T10:00:00Z[knort=blargel]') = 1797156000000);
ok('ixdtf critical calendar', datetime.parse('2026-12-13T10:00:00Z[!u-ca=iso8601]') = 1797156000000);
ok('zone option', datetime.parse('2026-12-13 10:00:00', [timezone: '+08:00']) = 1797127200000);

ok('from parts', datetime.fromParts(1970, 1, 1, 0, 0, 0, 0) = 0);
ok('from parts zone', datetime.fromParts(1970, 1, 1, 0, 0, 0, 0, [timezone: '+08:00']) = 0 - 28800000);

var addBase = datetime.parse('2026-01-01T00:00:00+08:00');
ok('add exact hour', datetime.add(addBase, [hours: 1, timezone: '+08:00']) - addBase = 3600000);
ok('add exact day', datetime.add(addBase, [days: 1, timezone: '+08:00']) - addBase = 86400000);

var offMix = '2026-12-13T10:00:00+08:00[+09:00]';
ok('offset use', datetime.parse(offMix, [offset: 'use']) = 1797127200000);
ok('offset ignore', datetime.parse(offMix, [offset: 'ignore']) = 1797123600000);
ok('offset prefer', datetime.parse(offMix, [offset: 'prefer']) = 1797123600000);
ok('offset match', datetime.parse('2026-12-13T10:00:00+08:00[+08:00]') = 1797127200000);

var badSuffix = false;
try datetime.parse('2026-12-13T10:00:00Z[!knort=blargel]'); except badSuffix = true; end try;
ok('critical suffix rejected', badSuffix);

var badCalendar = false;
try datetime.parse('2026-12-13T10:00:00Z[!u-ca=chinese]'); except badCalendar = true; end try;
ok('critical calendar rejected', badCalendar);

var offMismatch = false;
try datetime.parse(offMix); except offMismatch = true; end try;
ok('offset mismatch rejected', offMismatch);

var badMode = false;
try datetime.parse(offMix, [offset: 'nope']); except badMode = true; end try;
ok('bad offset mode rejected', badMode);

var twoZones = false;
try datetime.parse('2026-12-13T10:00:00[UTC][+08:00]'); except twoZones = true; end try;
ok('two zones rejected', twoZones);

var zoneConflict = false;
try datetime.parse('2026-12-13T10:00:00[UTC]', [timezone: '+08:00']); except zoneConflict = true; end try;
ok('zone conflict rejected', zoneConflict);

var localOff = datetime.zoneOffset('local', 0);
ok('local range', localOff >= 0 - 840 and localOff <= 840);
ok('now positive', datetime.now() > 0);

var localParsed = datetime.parse('2026-12-13 10:00:00', [local: true]);
var utcParsed = datetime.parse('2026-12-13 10:00:00');
ok('local parse', (utcParsed - localParsed) mod 60000 = 0 and
                  (utcParsed - localParsed) >= 0 - 14 * 3600000 and
                  (utcParsed - localParsed) <= 14 * 3600000);

var badDay = false;
try datetime.parse('2026-02-29'); except badDay = true; end try;
ok('invalid day', badDay);

var badText = false;
try datetime.parse('not-a-date'); except badText = true; end try;
ok('invalid text', badText);

var namedOk = true;
try
  var o = datetime.zoneOffset('Asia/Shanghai', 0);
  namedOk = o >= 0 - 840 and o <= 840;
except
  // Windows and safe builds without system tzdata reject named zones.
  namedOk = true;
end try;
ok('named zone or clear error', namedOk);

var badZone = false;
try datetime.format(0, 'yyyy', [timezone: '../bad']); except badZone = true; end try;
ok('invalid zone rejected', badZone);
