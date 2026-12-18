// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// uuid: RFC 9562 version-4 and version-7 UUIDs from the OS CSPRNG.
//
//     use 'uuid.fun';
//     ?. UUID();   // 4f3c2b1a-9d8e-4f7a-8b6c-0123456789ab
//     ?. UUID7();  // 0192a3b4-c5d6-7e8f-9a0b-1c2d3e4f5a6b
//
// Random bytes come from getentropy() on Unix and RtlGenRandom
// (advapi32.SystemFunction036) on Windows. On a Unix whose libc predates
// getentropy() (glibc < 2.25, macOS < 10.12) the bytes are read from
// /dev/urandom instead. There is no seeding and no userspace pseudo-random
// fallback: both UUID() and UUID7() raise when the OS source is unavailable.
//
// UUID7() keeps the RFC 9562 Section 6.2 Method 1 state: a 12-bit rand_a
// counter, seeded from the CSPRNG on each new millisecond and incremented
// within it, so values generated in the same millisecond sort in creation
// order. The state is per interpreter (workers and processes do not share it)
// and is only used when the timestamp comes from the clock; an explicit
// UUID7(unixMs) argument is stamped as given, with random rand_a, so imported
// or pinned values are never rewritten.
use 'lib-host.fun';

var _isWin = IsWindows();
var _rand = nil;
var _randWin = false;
var _randFile = false;
var _open = nil;
var _read = nil;
var _close = nil;

if _isWin then
  _randWin = true;
  try
    _rand = 'advapi32'.getapi('SystemFunction036', 'pi:i');
  except
    _rand = nil;
  end try;
else
  try
    _rand = LibC().getapi('getentropy', 'pi:i');
  except
    _rand = nil;
  end try;
  if _rand = nil then
    // glibc < 2.25 has no getentropy(); read the kernel CSPRNG directly.
    try
      _open  = LibC().getapi('open',  'sii:i');
      _read  = LibC().getapi('read',  'ipl:l');
      _close = LibC().getapi('close', 'i:i');
      _randFile = true;
    except
      _randFile = false;
    end try;
  end if;
end if;

var _hex = '0123456789abcdef';

fun _rand16()
  result = '';
  if _rand = nil and not _randFile then
    raise 'uuid: OS random source is not available';
  end if;
  var b = 0.toChar().x(16);
  if _randWin then
    if _rand(b.toNum(-1), 16) = 0 then
      raise 'uuid: RtlGenRandom failed';
    end if;
  elsif _rand <> nil then
    if _rand(b.toNum(-1), 16) <> 0 then
      raise 'uuid: getentropy failed';
    end if;
  else
    var fd = _open('/dev/urandom', 0, 0);
    if fd < 0 then
      raise 'uuid: /dev/urandom is not available';
    end if;
    var got = 0;
    while got < 16 do
      var n = _read(fd, b.toNum(-1) + got, 16 - got);
      if n <= 0 then
        _close(fd);
        raise 'uuid: /dev/urandom read failed';
      end if;
      got += n;
    end do;
    _close(fd);
  end if;
  result = b;
end fun;

fun _byteHex(v)
  result = _hex.substr(v >> 4, 1) & _hex.substr(v bit and 15, 1);
end fun;

// The largest timestamp that fits into the 48-bit UUIDv7 field.
var _uuidMaxMs = 281474976710655;   // 2^48 - 1

// unixMs is valid only as an integer inside the 48-bit field.
fun _uuidMsOk(unixMs)
  if unixMs.type() <> 3 then result = false; return; end if;
  if unixMs < 0 or unixMs > _uuidMaxMs then result = false; return; end if;
  result = true;
end fun;

// The 48-bit timestamp as 12 hex characters, big-endian.
// Shifts only see the low 32 bits in Fun, so the top two bytes come from
// division instead.
fun _uuidTimeHex(ts)
  result = _byteHex(ts div 1099511627776) &        // 2^40
           _byteHex((ts div 4294967296) mod 256) & // 2^32
           _byteHex((ts div 16777216) mod 256) &   // 2^24
           _byteHex((ts div 65536) mod 256) &      // 2^16
           _byteHex((ts div 256) mod 256) &
           _byteHex(ts mod 256);
end fun;

// RFC 9562 Section 6.2 (Method 1): the 12-bit rand_a field counts UUIDs
// created in the same millisecond. It is seeded from random bytes for every
// new millisecond, which is what the RFC recommends for a fixed-length
// counter. Within one millisecond it increments by one. A counter rollover
// moves the timestamp one millisecond ahead and reseeds, one of the two
// rollover strategies the RFC allows, so ordering is never broken.
//
// `seed` is 11 random bits: the most significant counter bit stays zero as a
// rollover guard (RFC 9562 Section 6.2), so a fresh millisecond always has at
// least 2048 values before the timestamp has to move ahead. The caller always
// passes a new seed, so both a new millisecond and a rollover re-seed from
// fresh entropy.
//
// `state` is a set [ts: lastMs, count: counter] mutated in place; an empty set
// starts the sequence. If the clock goes backwards, the previous timestamp is
// reused and the counter increments (RFC 9562 Section 6.2, Monotonic Error
// Checking), so successive values still compare greater.
fun _uuid7Tick(state, ts, seed)
  var last = state['ts'];
  if last = nil then
    state['ts'] = ts;
    state['count'] = seed;
  elsif ts > last then
    state['ts'] = ts;
    state['count'] = seed;
  elsif state['count'] < 0x0fff then
    state['count'] = state['count'] + 1;
  elsif state['ts'] < _uuidMaxMs then
    state['ts'] = state['ts'] + 1;
    state['count'] = seed;
  else
    raise 'uuid7: 48-bit timestamp counter exhausted';
  end if;
  result = state;
end fun;

// The 11-bit random seed used for rand_a, taken from the same 16-byte CSPRNG
// read as rand_b so each UUID costs one entropy call. Bit 11 is left clear as
// the rollover guard described above.
fun _uuid7Seed(b)
  result = ((b.toByte(6) bit and 0x07) << 8) bit or b.toByte(7);
end fun;

// Render a UUIDv7 from its timestamp, rand_a counter and the random bytes that
// fill rand_b (bytes 8..15).
fun _uuid7String(ts, count, b)
  var h = _uuidTimeHex(ts);
  h &= _byteHex(0x70 bit or (count >> 8)) & _byteHex(count bit and 0xff);
  for i = 8 to 15 do
    var v = b.toByte(i);
    if i = 8 then
      v = (v bit and 0x3f) bit or 0x80;   // variant 10xx
    end if;
    h &= _byteHex(v);
  end do;
  result = h.substr(0, 8) & '-' & h.substr(8, 4) & '-' & h.substr(12, 4) &
           '-' & h.substr(16, 4) & '-' & h.substr(20, 12);
end fun;

// Clock-driven UUIDv7 state. Per interpreter: workers and processes each keep
// their own counter, exactly like the RFC's per-node generator state.
var _uuid7State = new [];

fun UUID()
  var b = _rand16();
  var h = '';
  for i = 0 to 15 do
    var v = b.toByte(i);
    if i = 6 then
      v = (v bit and 0x0f) bit or 0x40;   // version 4
    elsif i = 8 then
      v = (v bit and 0x3f) bit or 0x80;   // variant 10xx
    end if;
    h &= _byteHex(v);
  end do;
  result = h.substr(0, 8) & '-' & h.substr(8, 4) & '-' & h.substr(12, 4) &
           '-' & h.substr(16, 4) & '-' & h.substr(20, 12);
end fun;

// RFC 9562 version-7 UUID: the leading 48 bits hold a Unix millisecond
// timestamp (big-endian). The 12 rand_a bits are a monotonic counter (Method
// 1, Section 6.2) when the timestamp is read from the clock, and the remaining
// 62 rand_b bits are random, from the same OS source as UUID().
//
//   UUID7();              // clock-based, strictly increasing per interpreter
//   UUID7(1700000000123); // pinned timestamp, for tests or imported data
//
// unixMs must be an integer in 0 .. 2^48 - 1. Omitting the argument consults
// HostUnixMs(); there is no fallback to UUID(), pseudo-random or a stale local
// time when the host clock is unavailable. An explicit unixMs is used exactly
// as given and does not touch the monotonic state, so replaying old timestamps
// never moves the generator clock.
fun UUID7(unixMs)
  var b = _rand16();
  var seed = _uuid7Seed(b);
  // 0 is a valid timestamp, so the missing argument is detected by type: an
  // omitted argument is nil (type 0) while 0 is an integer (type 3).
  if unixMs.type() = 0 then
    _uuid7Tick(_uuid7State, HostUnixMs(), seed);
    result = _uuid7String(_uuid7State['ts'], _uuid7State['count'], b);
  else
    if not _uuidMsOk(unixMs) then
      raise 'uuid7: unixMs must be an integer in 0 .. 2^48 - 1';
    end if;
    result = _uuid7String(unixMs, seed, b);
  end if;
end fun;
