use 'test.fun';
use '../../lib/uuid.fun';

fun isHexChar(c)
  result = '0123456789abcdef'.subpos(c) >= 0;
end fun;

// The 48-bit timestamp encoded in the first 12 hex characters of a UUID.
fun tsOf(u)
  var p = u.substr(0, 8) & u.substr(9, 4);
  result = 0;
  var hex = '0123456789abcdef';
  for i = 0 to p.length() - 1 do
    result = result * 16 + hex.subpos(p.substr(i, 1));
  end do;
end fun;

// The 12-bit rand_a field (counter for clock-generated UUIDv7 values), from
// hex characters 15..17.
fun randAOf(u)
  var s = u.substr(15, 3);
  var hex = '0123456789abcdef';
  result = 0;
  for i = 0 to 2 do
    result = result * 16 + hex.subpos(s.substr(i, 1));
  end do;
end fun;

test('format', {
  var u = UUID();
  assert.equal(u.length(), 36, 'length');
  var i = 0;
  while i < 36 do
    var c = u.substr(i, 1);
    if i = 8 or i = 13 or i = 18 or i = 23 then
      assert.equal(c, '-', 'dash at ' & i);
    else
      assert.is_true(isHexChar(c), 'hex at ' & i);
    end if;
    i += 1;
  end do;
});

test('version and variant', {
  var u = UUID();
  assert.equal(u.substr(14, 1), '4');
  assert.is_true('89ab'.subpos(u.substr(19, 1)) >= 0);
  assert.equal(u, u.lower());
});

test('unique', {
  var seen = new [];
  var i = 0;
  while i < 1000 do
    seen[UUID()] = true;
    i += 1;
  end do;
  assert.equal(seen.@count(), 1000);
});

test('v7 format', {
  var u = UUID7();
  assert.equal(u.length(), 36, 'length');
  assert.equal(u.substr(14, 1), '7', 'version');
  assert.is_true('89ab'.subpos(u.substr(19, 1)) >= 0, 'variant');
  assert.equal(u, u.lower(), 'lowercase');
  var i = 0;
  while i < 36 do
    var c = u.substr(i, 1);
    if i = 8 or i = 13 or i = 18 or i = 23 then
      assert.equal(c, '-', 'dash at ' & i);
    else
      assert.is_true(isHexChar(c), 'hex at ' & i);
    end if;
    i += 1;
  end do;
});

test('v7 pinned timestamp', {
  var ms = 1700000000123;
  var u = UUID7(ms);
  assert.equal(tsOf(u), ms, 'timestamp matches the argument');
  // the timestamp lives in the leading 48 bits and leaves the rest random.
  assert.not_equal(u, UUID7(ms), 'random part differs between calls');
});

test('v7 clock', {
  var before = HostUnixMs();
  var u = UUID7();
  var after = HostUnixMs();
  var ts = tsOf(u);
  // the clock is read inside the call, so the stamp sits between the two
  // samples (allowing one millisecond for the reads to land either side).
  assert.is_true(ts >= before - 1 and ts <= after + 1,
                 'timestamp ' & ts & ' is between ' & before & ' and ' & after);
});

test('v7 unique in the same millisecond', {
  var seen = new [];
  var i = 0;
  var ts = HostUnixMs();
  while i < 1000 do
    seen[UUID7(ts)] = true;
    i += 1;
  end do;
  assert.equal(seen.@count(), 1000);
});

// RFC 9562 Section 6.2, Method 1: clock-generated values are strictly
// increasing, and values sharing a timestamp differ in rand_a by exactly one.
test('v7 monotonic in the same millisecond', {
  var prev = UUID7();
  var i = 0;
  while i < 2000 do
    var u = UUID7();
    assert.is_true(prev < u, 'value ' & i & ' sorts after its predecessor');
    if tsOf(prev) = tsOf(u) then
      assert.equal(randAOf(u), (randAOf(prev) + 1) mod 4096,
                   'rand_a increments by one at ' & i);
    else
      assert.is_true(tsOf(u) > tsOf(prev), 'timestamp advances at ' & i);
    end if;
    prev = u;
    i += 1;
  end do;
});

// Internal state machine: a fresh tick reseeds, a rollover advances the
// timestamp, and a clock that goes backwards reuses the previous timestamp.
test('v7 counter rollover', {
  var st = [ts: 1000, count: 4095];
  _uuid7Tick(st, 1000, 7);
  assert.equal(st['ts'], 1001, 'rollover advances the timestamp');
  assert.equal(st['count'], 7, 'rollover reseeds the counter');
});

// The top counter bit stays clear, so a fresh millisecond can always produce
// at least 2048 values before the timestamp has to move ahead.
test('v7 counter seed guard', {
  var b = 0.toChar().x(16);
  b[6] = 255.toChar();
  b[7] = 255.toChar();
  assert.equal(_uuid7Seed(b), 2047);
});

test('v7 clock rollback', {
  var st = [ts: 2000, count: 5];
  _uuid7Tick(st, 1000, 9);
  assert.equal(st['ts'], 2000, 'rollback keeps the previous timestamp');
  assert.equal(st['count'], 6, 'rollback increments the counter');
});

test('v7 new tick', {
  var st = [ts: 100, count: 5];
  _uuid7Tick(st, 200, 11);
  assert.equal(st['ts'], 200, 'new timestamp is adopted');
  assert.equal(st['count'], 11, 'new timestamp reseeds the counter');
});

test('v7 exhausted timestamp', {
  var st = [ts: 281474976710655, count: 4095];
  assert.raises({ _uuid7Tick(st, 281474976710655, 3); }, 'exhausted');
});

test('v7 bounds', {
  assert.equal(tsOf(UUID7(0)), 0);
  var max = 281474976710655;
  assert.equal(tsOf(UUID7(max)), max);
});

test('v7 bad args', {
  assert.raises({ UUID7(-1); }, 'must be an integer', 'negative');
  assert.raises({ UUID7(281474976710656); }, 'must be an integer', 'overflow');
  assert.raises({ UUID7('1700000000123'); }, 'must be an integer', 'string');
  assert.raises({ UUID7(1.5); }, 'must be an integer', 'float');
});
