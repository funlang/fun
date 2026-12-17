// lib-icmp: loopback echo through the Unix ICMP backend.
//
// Smoke mode: the round-trip time is nondeterministic. A host without an
// ICMP socket (no unprivileged ping group and no CAP_NET_RAW) cannot run the
// check at all; it prints SKIP and exits normally.
use 'fun/lib/lib-icmp.fun';

var payload = '[Hello, ICMP from Fun! @funlang.org]';
var r = ping('127.0.0.1', 1000);
if r.@count() = 0 then
  ?. 'SKIP: no ICMP socket available on this host';
else
  var ok = r.Status = 0 and r.IP = '127.0.0.1' and r.Time >= 0 and
           r.Size = payload.length() and r.Data = payload;
  ?. 'loopback echo: ' & ok;
  ?. 'status=' & r.Status & ' ip=' & r.IP & ' time=' & r.Time &
     ' size=' & r.Size;
  if r.Status <> 0 then raise 'no echo reply: status ' & r.Status; end if;
  if r.IP <> '127.0.0.1' then raise 'unexpected source ' & r.IP; end if;
  if r.Time < 0 then raise 'negative round-trip time'; end if;
  if r.Size <> payload.length() then raise 'unexpected size ' & r.Size; end if;
  if r.Data <> payload then raise 'payload mismatch: ' & r.Data; end if;
end if;
