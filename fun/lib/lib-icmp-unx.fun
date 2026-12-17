// Copyright (c) 2010-2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// lib-icmp-unx: the Unix (Linux/macOS) backend of lib-icmp -- ICMP echo
// ("ping") over BSD sockets.
//
// The Windows implementation keeps the plain name (lib-icmp.fun); `use`
// probes the platform variants on Unix and picks this file for lib-icmp.fun,
// so callers write the same thing everywhere:
//
//   use 'fun/lib/lib-icmp.fun';
//   var r = ping('127.0.0.1', 1000);   // r.Status = 0, r.Time ms, r.Size, r.Data
//
// Two socket kinds are tried, in order:
//   * SOCK_DGRAM + IPPROTO_ICMP: the unprivileged "ping socket". Linux allows
//     it only to groups inside net.ipv4.ping_group_range; macOS allows it to
//     every user. The kernel filters replies for the socket, and on Linux
//     rewrites the ICMP identifier to the bound port, so the received
//     identifier may differ from the one sent.
//   * SOCK_RAW + IPPROTO_ICMP: needs root or CAP_NET_RAW. Works everywhere
//     else, and unlike the ping socket also sees our own outgoing request on
//     Linux loopback, which the receive loop skips because it wants type 0.
//
// On the wire, a reply may or may not carry the IPv4 header (ping sockets on
// Linux do not, a Darwin ping socket and a Linux raw socket do), so the
// receive loop strips it when the first nibble is 4. The result has the same
// shape as the Windows ping(): IP, Status, Time (ms), Size (payload bytes),
// Data (payload string). Status is 0 on success, the Windows IP_STATUS code
// IP_REQ_TIMED_OUT (11010) when the deadline passes, or -1 when the request
// could not be sent at all. An empty result means no socket could be opened
// (no permission).

use 'lib-utils.fun';
use 'lib-winsock-unx.fun';

var IPPROTO_ICMP   = 1;
var SOCK_RAW       = 3;
var IP_REQ_TIMED_OUT = 11010;
var _icmpPayload   = '[Hello, ICMP from Fun! @funlang.org]';
var _icmpSeq       = 0;

var _icmpSocket = LibC().getapi('socket', 'iii:i');
var _icmpClose  = LibC().getapi('close',  'i:i');
var _icmpSend   = LibC().getapi('sendto', 'iiiiii:l');
var _icmpGetPid = LibC().getapi('getpid', ':i');

// one 16-bit value, big-endian, as two string bytes
fun _icmpBe16(v)
  result = ((v >> 8) mod 256).toChar() & (v mod 256).toChar();
end fun;

// RFC 1071 one's-complement checksum of a byte string
fun _icmpChecksum(s)
  var sum = 0;
  var i = 0;
  var n = s.length();
  while i < n do
    var hi = s.toByte(i);
    var lo = 0;
    if i + 1 < n then lo = s.toByte(i + 1); end if;
    sum += hi * 256 + lo;
    i += 2;
  end do;
  while sum > 65535 do
    sum = (sum >> 16) + (sum mod 65536);
  end do;
  result = 65535 - sum;
end fun;

// ICMP Echo Request: type 8, code 0, checksum, identifier, sequence, payload
fun _icmpPacket(id, seq, payload)
  var p = 8.toChar() & 0.toChar() & 0.toChar() & 0.toChar()
        & _icmpBe16(id) & _icmpBe16(seq) & payload;
  result = p.substr(0, 2) & _icmpBe16(_icmpChecksum(p)) & p.substr(4);
end fun;

// 16-byte sockaddr_in with port 0 (echo requests go to the host itself).
// Same layout as Addr16() in lib-winsock-unx: Darwin leads with sin_len and
// sin_family at offset 1, Linux starts with the 16-bit sin_family.
fun _icmpAddr(ip)
  var p = ip2int(ip);
  if IsMac() then
    result = int2str(16 + (AF_INET << 8)) & int2str(p) & 0.toChar().x(8);
  else
    result = int2str(AF_INET) & int2str(p) & 0.toChar().x(8);
  end if;
end fun;

fun ping(ip, timeout)
  result = new [];
  var t = timeout or 1000;
  if t < 0 then t = 0; end if;
  var h = _icmpSocket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP);
  var dgram = h >= 0;
  if not dgram then
    h = _icmpSocket(AF_INET, SOCK_RAW, IPPROTO_ICMP);
  end if;
  if h < 0 then
    result = new [];
    return;
  end if;

  // The identifier follows the process id, as ping(8) does; the per-call
  // sequence number keeps a late reply to an earlier ping from being taken
  // for this one.
  _icmpSeq += 1;
  var id = _icmpGetPid() mod 65536;
  var seq = _icmpSeq mod 65536;
  var pkt = _icmpPacket(id, seq, _icmpPayload);
  var addr = _icmpAddr(ip);
  var start = NowMs();
  var deadline = start + t;
  var sent = _icmpSend(h, pkt.toNum(-1), pkt.length(), 0, addr.toNum(-1), 16);

  if sent <= 0 then
    result.IP = ip;
    result.Status = -1;
    result.Time = 0;
    result.Size = 0;
    result.Data = '';
  else
    var found = false;
    var waiting = true;
    while waiting do
      var rem = deadline - NowMs();
      if rem <= 0 then
        waiting = false;
      else
        var r = RecvFrom(h, rem);
        if r <> nil then
          var d = r.data;
          var off = 0;
          // a raw IPv4 socket (or a Darwin ping socket) prepends the IP header
          if d.length() > 0 and (d.toByte(0) >> 4) = 4 then
            off = (d.toByte(0) mod 16) * 4;
          end if;
          if d.length() >= off + 8 then
            var typ = d.toByte(off);
            var rid = d.toByte(off + 4) * 256 + d.toByte(off + 5);
            var rseq = d.toByte(off + 6) * 256 + d.toByte(off + 7);
            // A ping socket is already filtered by the kernel to its own
            // replies (and on Linux its identifier is rewritten to the bound
            // port), so it is matched on the sequence number only. A raw
            // socket also sees our own outgoing request on Linux loopback and
            // any unrelated echo reply, so it must match both fields.
            var mine = rseq = seq;
            if not dgram then mine = mine and (rid = id); end if;
            if typ = 0 and mine then
              found = true;
              waiting = false;
              result.IP = r.ip;
              result.Status = 0;
              result.Time = NowMs() - start;
              result.Size = d.length() - off - 8;
              result.Data = d.substr(off + 8);
            end if;
          end if;
        end if;
      end if;
    end do;
    if not found then
      result.IP = ip;
      result.Status = IP_REQ_TIMED_OUT;
      result.Time = 0;
      result.Size = 0;
      result.Data = '';
    end if;
  end if;
  _icmpClose(h);
end fun;
