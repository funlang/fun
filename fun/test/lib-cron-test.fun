// cron: expression parsing, matching, intervals, lifecycle, run/stop. Booleans only.
use 'fun/lib/cron.fun';

fun raises(fn)
  var bad = false;
  try
    fn();
  except
    bad = true;
  end try;
  result = bad;
end fun;

fun errorText(fn)
  var msg = '';
  try
    fn();
  except
    var e = runtime.lastError();
    if e <> nil then msg = e['message']; end if;
  end try;
  result = msg;
end fun;

fun at(y, m, d, h, mi, s)
  var n = new [];
  n['year'] = y;
  n['month'] = m;
  n['day'] = d;
  n['hour'] = h;
  n['minute'] = mi;
  n['second'] = s;
  n['dow'] = _cronDow(y, m, d);
  result = n;
end fun;

fun whenText(n)
  if n = nil then result = 'nil'; return; end if;
  result = n['year'] & '-' & n['month'] & '-' & n['day'] & ' ' &
           n['hour'] & ':' & n['minute'] & ':' & n['second'];
end fun;

fun makeDue(s, id, n, nowMs)
  for j in s._jobs do
    if j['id'] = id then
      if j['kind'] = 'cron' then
        j['nextWall'] = n;
        j['nextAt'] = _cronInstantFromWall(n, j['timezone'], 'compatible');
      end if;
      j['nextMs'] = nowMs;
      s._heapify();
      return;
    end if;
  end do;
end fun;

fun makeWait(s, id, n, nextMs)
  for j in s._jobs do
    if j['id'] = id then
      if j['kind'] = 'cron' then
        j['nextWall'] = n;
        j['nextAt'] = _cronInstantFromWall(n, j['timezone'], 'compatible');
      end if;
      j['nextMs'] = nextMs;
      s._heapify();
      return;
    end if;
  end do;
end fun;

// sleep advances mono/time only; wall-mutating tests override it.
fun fakeClock(st)
  var c = new [];
  c['wall'] = () { result = st['wall']; };
  c['mono'] = () { result = st['mono']; };
  c['instant'] = () {
    if st['instant'] <> nil then result = st['instant'];
    else result = _cronInstantFromWall(st['wall'], nil, 'compatible'); end if;
  };
  c['time'] = () { result = st['time']; };
  c['sleep'] = (ms) {
    st['mono'] += ms;
    st['time'] += ms / 86400000;
    if st['instant'] <> nil then st['instant'] += ms; end if;
  };
  result = c;
end fun;

// --- fields, macros and matching -----------------------------------------
var every5 = _cronParseExpr('*/5 * * * *', false);
?. every5['minute'][0];
?. every5['minute'][5];
?. every5['minute'][6] = nil;
?. _cronMatch(every5, at(2026, 11, 12, 3, 5, 0));
?. not _cronMatch(every5, at(2026, 11, 12, 3, 6, 0));
?. not _cronMatch(every5, at(2026, 11, 12, 3, 5, 1));

var ranged = _cronParseExpr('0 9 * JAN-MAR MON-FRI', false);
?. ranged['month'][1];
?. ranged['month'][3];
?. ranged['month'][4] = nil;
?. ranged['dow'][1];
?. ranged['dow'][5];
?. ranged['dow'][6] = nil;
?. _cronParseExpr('0 9 * * SUN', false)['dow'][0];

var macro = _cronParseExpr('@daily', false);
?. macro['minute'][0];
?. macro['hour'][0];
?. macro['domWild'];
?. macro['dowWild'];
var macroSec = _cronParseExpr('@daily', true);
?. macroSec['withSeconds'];
?. _cronMatch(macroSec, at(2026, 11, 12, 0, 0, 0));
?. not _cronMatch(macroSec, at(2026, 11, 12, 0, 0, 1));

var withSec = _cronParseExpr('0-30 * * * * *', true);
?. _cronMatch(withSec, at(2026, 11, 12, 3, 5, 30));
?. not _cronMatch(withSec, at(2026, 11, 12, 3, 5, 31));

// 2026-11-02 is Monday: DOM=1 OR DOW=Monday.
var domOrDow = _cronParseExpr('0 0 1 * 1', false);
?. _cronMatch(domOrDow, at(2026, 11, 2, 0, 0, 0));
?. _cronMatch(domOrDow, at(2026, 11, 1, 0, 0, 0));
?. not _cronMatch(domOrDow, at(2026, 11, 3, 0, 0, 0));

// --- invalid input -------------------------------------------------------
?. raises(((){ _cronParseExpr('0 0 * * * *', false); }));
?. raises(((){ _cronParseExpr('0 0 * * *', true); }));
?. raises(((){ _cronParseExpr('0 0 ? * *', false); }));
?. raises(((){ _cronParseExpr('*/0 * * * *', false); }));
?. raises(((){ _cronParseExpr('@reboot', false); }));
?. raises(((){ _cronDurationMs('0s'); }));
?. raises(((){ _cronDurationMs('1x'); }));
?. raises(((){ _cronDurationMs('5'); }));
?. _cronDurationMs('1s') = 1000;
?. _cronDurationMs('500ms') = 500;
?. _cronDurationMs('1m30s') = 90000;
?. _cronDurationMs(250) = 250;

// --- tick and next -------------------------------------------------------
var s = CronScheduler();
var fired = 0;
var sId = s.addJob('*/5 * * * *', () { fired += 1; });
var n5 = at(2026, 11, 12, 3, 5, 0);
makeDue(s, sId, n5, 0);
?. s._tick(n5, 0) = 1;
?. fired = 1;
?. s._tick(n5, 0) = 0;
?. fired = 1;

var seconds = CronScheduler();
fired = 0;
var secId = seconds.addJob('0-30 * * * * *', () { fired += 1; }, [withSeconds: true]);
var ns = at(2026, 11, 12, 3, 5, 10);
makeDue(seconds, secId, ns, 0);
?. seconds._tick(ns, 0) = 1;
?. fired = 1;
?. seconds._tick(ns, 0) = 0;

// --- independent instances -----------------------------------------------
var a = CronScheduler();
var b = CronScheduler();
var ah = 0;
var bh = 0;
var aId = a.addJob('*/5 * * * *', () { ah += 1; });
var bId = b.addJob('*/5 * * * *', () { bh += 1; });
makeDue(a, aId, n5, 0);
makeDue(b, bId, n5, 0);
?. a._tick(n5, 0) = 1;
?. ah = 1;
?. bh = 0;
?. b._tick(n5, 0) = 1;
?. bh = 1;
?. ah = 1;

// --- real run/stop for an interval --------------------------------------
var rt = CronScheduler();
var hits = 0;
rt.every(20, () {
  hits += 1;
  if hits >= 3 then rt.stop(); end if;
});
rt.run();
?. hits >= 3;

// --- job identity and lifecycle -----------------------------------------
var life = CronScheduler();
var id1 = life.addJob('*/5 * * * *', () {});
var id2 = life.every('1s', () {});
?. id1 = 1;
?. id2 = 2;
?. (id1.type() = 3) or (id1.type() = 5);
?. (id2.type() = 3) or (id2.type() = 5);
?. life.removeJob(id1);
?. not life.removeJob(id1);
?. not life.removeJob(999);
?. not life.removeJob(nil);
?. not life.removeJob('2');
var id3 = life.addJob('*/5 * * * *', () {});
?. id3 = 3;

var other = CronScheduler();
?. other.addJob('*/5 * * * *', () {}) = 1;

// --- jobs() snapshot ----------------------------------------------------
var js = life.jobs();
?. js.@count() = 2;
?. js[0]['id'] = 2;
?. js[0]['kind'] = 'every';
?. js[0]['intervalMs'] = 1000;
?. (js[0]['intervalMs'].type() = 3) or (js[0]['intervalMs'].type() = 5);
?. js[1]['id'] = 3;
?. js[1]['kind'] = 'cron';
?. js[1]['expr'] = '*/5 * * * *';
?. js[1]['withSeconds'] = false;
?. js[1]['withSeconds'].type() = 11;
js[1]['id'] = 99;
?. life.jobs()[1]['id'] = 3;

var batch = CronScheduler();
batch.addJob('*/5 * * * *', () {});
batch.addJob('*/5 * * * *', () {});
for j in batch.jobs() do batch.removeJob(j['id']); end do;
?. batch.jobs().@count() = 0;

// --- removal and tick snapshot ------------------------------------------
var rem = CronScheduler();
var remHits = 0;
var rid = rem.addJob('*/5 * * * *', () { remHits += 1; });
rem.removeJob(rid);
?. rem._tick(n5, 0) = 0;
?. remHits = 0;

var del = CronScheduler();
var order = new [];
var delB = 0;
var delA = del.addJob('*/5 * * * *', () {
  order.@add('A');
  del.removeJob(delB);
});
delB = del.addJob('*/5 * * * *', () {
  order.@add('B');
});
makeDue(del, delA, n5, 0);
makeDue(del, delB, n5, 0);
?. del._tick(n5, 0) = 1;
?. order.@count() = 1;
?. order[0] = 'A';

var add = CronScheduler();
var addOrder = new [];
var addOnce = false;
var addCId = 0;
var addAId = add.addJob('*/5 * * * *', () {
  addOrder.@add('A');
  if not addOnce then
    addOnce = true;
    addCId = add.addJob('*/5 * * * *', () { addOrder.@add('C'); });
  end if;
});
makeDue(add, addAId, n5, 0);
?. add._tick(n5, 0) = 1;
?. addOrder.@count() = 1;
makeDue(add, addCId, n5, 0);
?. add._tick(n5, 0) = 1;
?. addOrder.@count() = 2;
?. addOrder[1] = 'C';

var all = CronScheduler();
var allOrder = new [];
var allA = all.addJob('*/5 * * * *', () {
  allOrder.@add('A');
  for j in all.jobs() do all.removeJob(j['id']); end do;
});
var allB = all.addJob('*/5 * * * *', () { allOrder.@add('B'); });
makeDue(all, allA, n5, 0);
makeDue(all, allB, n5, 0);
?. all._tick(n5, 0) = 1;
?. allOrder.@count() = 1;
?. all.jobs().@count() = 0;

var self = CronScheduler();
var selfHits = 0;
var sid = 0;
sid = self.addJob('*/5 * * * *', () {
  selfHits += 1;
  self.removeJob(sid);
});
makeDue(self, sid, n5, 0);
?. self._tick(n5, 0) = 1;
?. self._tick(n5, 0) = 0;
?. selfHits = 1;
?. self.jobs().@count() = 0;

var ever = CronScheduler();
var everHits = 0;
var eid = ever.every('1s', () { everHits += 1; });
?. ever.removeJob(eid);
?. ever.jobs().@count() = 0;
?. ever._tick(n5, _cronNowMs() + 2000) = 0;
?. everHits = 0;

var ord = CronScheduler();
var oa = ord.addJob('* * * * *', () {});
var ob = ord.addJob('* * * * *', () {});
var oc = ord.addJob('* * * * *', () {});
ord.removeJob(ob);
var oj = ord.jobs();
?. oj.@count() = 2;
?. oj[0]['id'] = oa;
?. oj[1]['id'] = oc;

// --- invalid add does not consume an id ---------------------------------
var bad = CronScheduler();
?. raises(((){ bad.addJob('bad', () {}); }));
?. bad.addJob('* * * * *', () {}) = 1;

var imp = CronScheduler();
?. raises(((){ imp.addJob('0 0 31 2 *', () {}); }));
?. imp.addJob('* * * * *', () {}) = 1;

// --- onError ------------------------------------------------------------
var ehCount = 0;
var ehJob = nil;
var ehErr = nil;
var eh = CronScheduler([onError: (job, err) {
  ehCount += 1;
  ehJob = job;
  ehErr = err;
}]);
var ehId = eh.addJob('*/5 * * * *', () { raise 'boom'; });
makeDue(eh, ehId, n5, 0);
?. eh._tick(n5, 0) = 1;
?. ehCount = 1;
?. ehJob['id'] = 1;
?. (ehJob['id'].type() = 3) or (ehJob['id'].type() = 5);
?. ehJob['kind'] = 'cron';
?. ehJob['expr'] = '*/5 * * * *';
?. ehJob['withSeconds'] = false;
?. ehJob['withSeconds'].type() = 11;
?. ehJob['fn'] = nil;
?. ehErr <> nil;
?. ehErr['message'].subpos('boom') >= 0;
ehJob['id'] = 99;
?. eh.jobs()[0]['id'] = 1;

var eh2Count = 0;
var eh2Kind = '';
var eh2 = CronScheduler([onError: (job, err) {
  eh2Count += 1;
  eh2Kind = job['kind'];
}]);
var eh2Id = eh2.every('1s', () { raise 'boom'; });
var eh2Now = _cronNowMs() + 1000000;
makeDue(eh2, eh2Id, n5, eh2Now);
?. eh2._tick(n5, eh2Now) = 1;
?. eh2Count = 1;
?. eh2Kind = 'every';

var silent = CronScheduler();
var silentHits = 0;
var silentA = silent.addJob('*/5 * * * *', () { raise 'boom'; });
var silentB = silent.addJob('*/5 * * * *', () { silentHits += 1; });
makeDue(silent, silentA, n5, 0);
makeDue(silent, silentB, n5, 0);
?. silent._tick(n5, 0) = 2;
?. silentHits = 1;

var badHandler = CronScheduler([onError: (job, err) { raise 'handler boom'; }]);
var afterHits = 0;
var badA = badHandler.addJob('*/5 * * * *', () { raise 'job boom'; });
var badB = badHandler.addJob('*/5 * * * *', () { afterHits += 1; });
makeDue(badHandler, badA, n5, 0);
makeDue(badHandler, badB, n5, 0);
?. badHandler._tick(n5, 0) = 2;
?. afterHits = 1;

// --- engine wait and missed runs ----------------------------------------
var w = CronScheduler();
var wId = w.addJob('0 3 * * *', () {});
makeWait(w, wId, at(2026, 11, 12, 3, 0, 0), 1000);
?. w._nextWait(0) = 1000;

var we = CronScheduler();
var weId = we.every('1s', () {});
makeWait(we, weId, n5, 1000);
?. we._nextWait(900) = 100;

var hp = CronScheduler();
var h1 = hp.addJob('* * * * *', () {});
var h2 = hp.addJob('* * * * *', () {});
var h3 = hp.addJob('* * * * *', () {});
makeWait(hp, h1, at(2026, 11, 12, 0, 0, 0), 3000);
makeWait(hp, h2, at(2026, 11, 12, 0, 0, 0), 1000);
makeWait(hp, h3, at(2026, 11, 12, 0, 0, 0), 2000);
?. hp._heapPeek()['id'] = h2;
?. hp._heapPop()['id'] = h2;
?. hp._heapPeek()['id'] = h3;
?. hp._heapPop()['id'] = h3;
?. hp._heapPeek()['id'] = h1;

var lazy = CronScheduler();
var l1 = lazy.addJob('* * * * *', () {});
var l2 = lazy.addJob('* * * * *', () {});
makeWait(lazy, l1, at(2026, 11, 12, 0, 0, 0), 1000);
makeWait(lazy, l2, at(2026, 11, 12, 0, 0, 0), 2000);
lazy.removeJob(l1);
?. lazy._nextWait(0) = 1000;
?. lazy.jobs().@count() = 1;

var rb = CronScheduler([timezone: 'UTC']);
var rbId = rb.addJob('0 3 * * *', () {});
makeWait(rb, rbId, at(2026, 11, 12, 3, 0, 0), 999999);
rb._rebaseCron(_cronInstantFromWall(at(2026, 11, 12, 2, 0, 0), 'UTC', 'compatible'), 1000);
?. rb._heapPeek()['nextMs'] = 1000 + 3600 * 1000;

var miss = CronScheduler();
var missHits = 0;
var missId = miss.addJob('* * * * *', () { missHits += 1; });
makeDue(miss, missId, at(2026, 11, 12, 0, 0, 0), 0);
?. miss._tick(at(2026, 11, 12, 10, 0, 0), 0) = 1;
?. missHits = 1;
?. miss._tick(at(2026, 11, 12, 10, 0, 0), 0) = 0;
?. missHits = 1;

// --- index regressions ---------------------------------------------------
var alias = CronScheduler();
var al1 = alias.addJob('* * * * *', () {});
var al2 = alias.addJob('* * * * *', () {});
?. not alias.removeJob(-1);
?. not alias.removeJob(1.5);
?. not alias.removeJob(4294967297);
?. not alias.removeJob(0);
?. alias.nextRun(-1) = nil;
?. alias.nextRun(1.5) = nil;
?. alias.nextRun(4294967297) = nil;
?. alias.jobs().@count() = 2;
?. alias.removeJob(al2);
?. alias.jobs().@count() = 1;
?. alias.removeJob(al1);
?. alias.jobs().@count() = 0;

var bulk = CronScheduler();
for i = 1 to 300 do bulk.addJob('* * * * *', () {}); end do;
for j in bulk.jobs() do bulk.removeJob(j['id']); end do;
?. bulk.jobs().@count() = 0;
?. bulk._heapN <= 256;

var nm = CronScheduler();
var nmId = nm.addJob('0 0 29 2 *', () {});
var nmJob = nm._byId['id:' & nmId];
var nmNow = _cronNowInstant(nm._clk());
var nmD = nmJob['nextMs'] - _cronNowMs();
var nmW = nmJob['nextAt'] - nmNow;
?. nmD >= nmW - 2000 and nmD <= nmW + 2000;

var cb = CronScheduler();
var cbHits = 0;
var cbId = cb.addJob('* * * * *', () { cbHits += 1; });
makeWait(cb, cbId, at(2026, 11, 12, 10, 0, 0), 0);
?. cb._tick(at(2026, 11, 12, 9, 0, 0), 0) = 0;
?. cbHits = 0;
?. cb._tick(at(2026, 11, 12, 10, 0, 0), 3600 * 1000) = 1;
?. cbHits = 1;

var deep = CronScheduler();
var deepIds = new [];
for i = 1 to 16 do deepIds.@add(deep.addJob('* * * * *', () {})); end do;
for i = 0 to 15 do makeWait(deep, deepIds[i], at(2026, 11, 12, 0, 0, 0), (16 - i) * 1000); end do;
var deepOk = true;
var deepPrev = -1;
for i = 1 to 16 do
  var dj = deep._heapPop();
  if dj['nextMs'] < deepPrev then deepOk = false; end if;
  deepPrev = dj['nextMs'];
end do;
?. deepOk;

var lz = CronScheduler();
var lz1 = lz.addJob('* * * * *', () {});
var lz2 = lz.addJob('* * * * *', () {});
makeWait(lz, lz1, at(2026, 11, 12, 0, 0, 0), 100);
makeWait(lz, lz2, at(2026, 11, 12, 0, 0, 0), 500);
lz.removeJob(lz1);
?. lz._nextWait(0) = 500;

var nv = CronScheduler();
var nvId = nv.addJob('0 0 29 2 *', () {});
var nvNow = _cronNowInstant(nv._clk());
var nvExp = 1.time() + (nv._byId['id:' & nvId]['nextAt'] - nvNow) / 86400000;
var nvDiff = (nv.nextRun(nvId) * 1 - nvExp * 1) * 86400;
?. nvDiff > -3 and nvDiff < 3;

var nve = CronScheduler();
var nveId = nve.every('1h', () {});
makeWait(nve, nveId, n5, 0);
var nveSec = (nve.nextRun(nveId) * 1 - 1.time() * 1) * 86400;
?. nveSec > 0 and nveSec <= 3600;

var mb = CronScheduler();
var mbOrder = new [];
var mbA = mb.addJob('* * * * *', () { mbOrder.@add('A'); mb.stop(); });
var mbB = mb.addJob('* * * * *', () { mbOrder.@add('B'); });
makeDue(mb, mbA, n5, 0);
makeDue(mb, mbB, n5, 0);
?. mb._tick(n5, 0) = 1;
?. mbOrder.@count() = 1;
mb._stopped = false;
?. mb._tick(n5, 0) = 1;
?. mbOrder.@count() = 2;
?. mbOrder[1] = 'B';

// --- next occurrence and nextRun ----------------------------------------
var every5n = _cronParseExpr('*/5 * * * *', false);
?. whenText(_cronNext(every5n, at(2026, 11, 12, 3, 5, 0))) = '2026-11-12 3:10:0';
?. whenText(_cronNext(every5n, at(2026, 11, 12, 3, 5, 1))) = '2026-11-12 3:10:0';

var secn = _cronParseExpr('0-30 * * * * *', true);
?. whenText(_cronNext(secn, at(2026, 11, 12, 3, 5, 10))) = '2026-11-12 3:5:11';
?. whenText(_cronNext(secn, at(2026, 11, 12, 3, 5, 30))) = '2026-11-12 3:6:0';

var hourn = _cronParseExpr('0 9 * * *', false);
?. whenText(_cronNext(hourn, at(2026, 11, 12, 10, 0, 0))) = '2026-11-13 9:0:0';

var carryn = _cronParseExpr('*/15 * * * *', false);
?. whenText(_cronNext(carryn, at(2026, 11, 12, 3, 59, 0))) = '2026-11-12 4:0:0';

var monthn = _cronParseExpr('0 0 1 * *', false);
?. whenText(_cronNext(monthn, at(2026, 11, 12, 0, 0, 0))) = '2026-12-1 0:0:0';

var yearn = _cronParseExpr('0 0 1 1 *', false);
?. whenText(_cronNext(yearn, at(2026, 11, 12, 0, 0, 0))) = '2027-1-1 0:0:0';

var leapn = _cronParseExpr('0 0 29 2 *', false);
?. whenText(_cronNext(leapn, at(2026, 11, 12, 0, 0, 0))) = '2028-2-29 0:0:0';
?. whenText(_cronNext(leapn, at(2096, 3, 1, 0, 0, 0))) = '2104-2-29 0:0:0';

var orn = _cronParseExpr('0 0 1 * 1', false);
?. whenText(_cronNext(orn, at(2026, 11, 3, 0, 0, 0))) = '2026-11-9 0:0:0';

var strictn = _cronParseExpr('0 0 * * *', false);
?. whenText(_cronNext(strictn, at(2026, 11, 12, 0, 0, 0))) = '2026-11-13 0:0:0';

var secondsn = _cronParseExpr('0 0 0 * * *', true);
?. whenText(_cronNext(secondsn, at(2026, 11, 12, 0, 0, 0))) = '2026-11-13 0:0:0';

var impossiblen = _cronParseExpr('0 0 31 2 *', false);
?. whenText(_cronNext(impossiblen, at(2026, 11, 12, 0, 0, 0))) = 'nil';

?. _cronDiffSec(at(2026, 11, 12, 0, 0, 0), at(2026, 11, 13, 0, 0, 0)) = 86400;
?. _cronDiffSec(at(2026, 11, 12, 23, 59, 59), at(2026, 11, 13, 0, 0, 0)) = 1;
?. _cronDiffSec(at(2028, 2, 28, 0, 0, 0), at(2028, 2, 29, 0, 0, 0)) = 86400;
?. _cronDiffSec(at(2026, 11, 12, 0, 0, 0), at(2026, 11, 12, 1, 2, 3)) = 3723;

var nr = CronScheduler();
var nrid = nr.addJob('0 0 1 1 *', () {});
?. nr.nextRun(nrid) <> nil;
?. nr.nextRun(nrid) * 1 > 1.time() * 1;
?. nr.nextRun(999) = nil;
?. nr.nextRun(nil) = nil;
var nre = CronScheduler();
var nreid = nre.every('1s', () {});
?. nre.nextRun(nreid) <> nil;

// --- clock port and deterministic time semantics ------------------------
var dc = CronScheduler();
var dclk = dc._clk();
?. dclk['wall'] <> nil;
?. dclk['mono'] <> nil;
?. dclk['time'] <> nil;
?. dclk['sleep'] <> nil;

var addSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 1000, time: 5000.0];
var addS = CronScheduler();
addS._clock = fakeClock(addSt);
var addId = addS.addJob('* * * * *', () {});
var addJob = addS._byId['id:' & addId];
?. addJob['nextMs'] = 61000;

var everySt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 1000, time: 5000.0];
var everyS = CronScheduler();
everyS._clock = fakeClock(everySt);
var everyId = everyS.every('1s', () {});
var everyJob = everyS._byId['id:' & everyId];
?. everyJob['nextMs'] = 2000;

var bdSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var bdHits = 0;
var bd = CronScheduler();
bd._clock = fakeClock(bdSt);
bd.every('1s', () { bdHits += 1; });
?. bd._tick(at(2026, 11, 12, 0, 0, 0), 999) = 0;
?. bdHits = 0;
?. bd._tick(at(2026, 11, 12, 0, 0, 0), 1000) = 1;
?. bdHits = 1;

var cbnSt = new [wall: at(2026, 11, 12, 0, 0, 59), mono: 59999, time: 5000.0];
var cbnHits = 0;
var cbn = CronScheduler();
cbn._clock = fakeClock(cbnSt);
var cbnId = cbn.addJob('* * * * *', () { cbnHits += 1; });
makeWait(cbn, cbnId, at(2026, 11, 12, 0, 1, 0), 60000);
?. cbn._tick(at(2026, 11, 12, 0, 0, 59), 59999) = 0;
?. cbnHits = 0;
?. cbn._tick(at(2026, 11, 12, 0, 1, 0), 60000) = 1;
?. cbnHits = 1;

var iaSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 111, time: 5000.0];
var ibSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 222, time: 5000.0];
var ia = CronScheduler();
var ib = CronScheduler();
ia._clock = new [];
ia._clock['wall'] = () { result = iaSt['wall']; };
ia._clock['mono'] = () { result = iaSt['mono']; };
ia._clock['time'] = () { result = iaSt['time']; };
ia._clock['sleep'] = (ms) { iaSt['mono'] += ms; };
ib._clock = new [];
ib._clock['wall'] = () { result = ibSt['wall']; };
ib._clock['mono'] = () { result = ibSt['mono']; };
ib._clock['time'] = () { result = ibSt['time']; };
ib._clock['sleep'] = (ms) { ibSt['mono'] += ms; };
var iaId = ia.addJob('* * * * *', () {});
var ibId = ib.addJob('* * * * *', () {});
?. ia._byId['id:' & iaId]['nextMs'] = 60111;
?. ib._byId['id:' & ibId]['nextMs'] = 60222;

var nrSt = new [wall: at(2026, 11, 12, 3, 0, 0), mono: 0, time: 5000.0];
var nrS = CronScheduler();
nrS._clock = fakeClock(nrSt);
var nrSId = nrS.addJob('0 3 * * *', () {});
var nrSDiff = (nrS.nextRun(nrSId) * 1 - 5001) * 86400;
?. nrSDiff > -3 and nrSDiff < 3;

var neSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var neS = CronScheduler();
neS._clock = fakeClock(neSt);
var neSId = neS.every('1h', () {});
var neSDiff = (neS.nextRun(neSId) * 1 - 5000) * 86400;
?. neSDiff > 3599 and neSDiff < 3601;

var lcSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var lc = CronScheduler();
lc._clock = fakeClock(lcSt);
var lcHits = 0;
var lcId = lc.addJob('* * * * *', () {
  lcHits += 1;
  lcSt['wall'] = at(2026, 11, 12, 0, 7, 0);
  lcSt['mono'] = 420000;
});
makeDue(lc, lcId, at(2026, 11, 12, 0, 0, 0), 0);
?. lc._tick(at(2026, 11, 12, 0, 0, 0), 0) = 1;
?. lcHits = 1;
var lcJob = lc._byId['id:' & lcId];
?. whenText(lcJob['nextWall']) = '2026-11-12 0:8:0';
?. lcJob['nextMs'] = 480000;

var leSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var le = CronScheduler();
le._clock = fakeClock(leSt);
var leHits = 0;
var leId = le.every('1s', () {
  leHits += 1;
  leSt['mono'] = 5000;
});
makeDue(le, leId, at(2026, 11, 12, 0, 0, 0), 0);
?. le._tick(at(2026, 11, 12, 0, 0, 0), 0) = 1;
?. leHits = 1;
?. le._byId['id:' & leId]['nextMs'] = 6000;

var rjSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var rj = CronScheduler();
rj._clock = fakeClock(rjSt);
var rjHits = 0;
var rjId = rj.addJob('* * * * * *', () {
  rjHits += 1;
  rj.stop();
}, [withSeconds: true]);
rj._clock['sleep'] = (ms) {
  rjSt['wall'] = at(2026, 11, 12, 0, 2, 0);
  rjSt['mono'] = 2000;
  rjSt['time'] += ms / 86400000;
};
rj.run();
?. rjHits = 1;
var rjJob = rj._byId['id:' & rjId];
?. whenText(rjJob['nextWall']) = '2026-11-12 0:2:1';
?. rjJob['nextMs'] = 3000;
?. rj._tick(at(2026, 11, 12, 0, 2, 0), 2000) = 0;

var rsSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var rs = CronScheduler();
var rsHits = 0;
var rsSleeps = 0;
rs._clock = fakeClock(rsSt);
rs.addJob('* * * * *', () {
  rsHits += 1;
  rs.stop();
});
rs._clock['sleep'] = (ms) {
  rsSleeps += 1;
  rsSt['mono'] += ms;
  rsSt['time'] += ms / 86400000;
};
rsSt['wall'] = at(2026, 11, 12, 0, 2, 0);
rsSt['mono'] = 2000;
rs.run();
?. rsHits = 1;
?. rsSleeps = 0;

var rbkSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var rbkStep = 0;
var rbkHits = 0;
var rbkEarly = false;
var rbkGuard = false;
var rbk = CronScheduler();
rbk._clock = fakeClock(rbkSt);
rbk.addJob('* * * * *', () {
  rbkHits += 1;
  if rbkStep < 3 then rbkEarly = true; end if;
  rbk.stop();
});
rbk._clock['sleep'] = (ms) {
  rbkStep += 1;
  if rbkStep > 6 then
    rbkGuard = true;
    rbk.stop();
    return;
  end if;
  if rbkStep = 1 then
    rbkSt['wall'] = at(2026, 11, 12, 0, 0, 30);
    rbkSt['mono'] = 1000;
  elsif rbkStep = 2 then
    rbkSt['wall'] = at(2026, 11, 12, 0, 0, 10);
    rbkSt['mono'] = 2000;
  else
    rbkSt['wall'] = at(2026, 11, 12, 0, 1, 0);
    rbkSt['mono'] = 3000;
  end if;
  rbkSt['time'] += ms / 86400000;
};
rbk.run();
?. rbkHits = 1;
?. not rbkEarly;
?. not rbkGuard;

var feSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var fe = CronScheduler();
fe._clock = fakeClock(feSt);
var feHits = 0;
var feSleeps = new [];
fe.every('1s', () {
  feHits += 1;
  if feHits >= 3 then fe.stop(); end if;
});
fe._clock['sleep'] = (ms) {
  feSleeps.@add(ms);
  if feSleeps.@count() > 10 then fe.stop(); return; end if;
  feSt['mono'] += ms;
  feSt['time'] += ms / 86400000;
};
fe.run();
?. feHits = 3;
?. feSleeps.@count() = 3;
?. feSleeps[0] = 1000;

var rrSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var rr = CronScheduler();
var rrHits = 0;
var rrSleeps = 0;
rr._clock = fakeClock(rrSt);
rr.every('1s', () {
  rrHits += 1;
  if rrHits = 1 or rrHits = 2 then rr.stop(); end if;
});
rr._clock['sleep'] = (ms) {
  rrSleeps += 1;
  if rrSleeps > 10 then rr.stop(); return; end if;
  rrSt['mono'] += ms;
  rrSt['time'] += ms / 86400000;
};
rr.run();
?. rrHits = 1;
rr.run();
?. rrHits = 2;

var bwSt = new [wall: at(2026, 11, 12, 0, 5, 0), mono: 300000, time: 5000.0];
var bw = CronScheduler();
var bwOrder = new [];
bw._clock = fakeClock(bwSt);
var bwA = bw.addJob('* * * * *', () {
  bwOrder.@add('A');
  bwSt['wall'] = at(2026, 11, 12, 0, 0, 0);
});
var bwB = bw.addJob('* * * * *', () { bwOrder.@add('B'); });
makeDue(bw, bwA, at(2026, 11, 12, 0, 5, 0), 300000);
makeDue(bw, bwB, at(2026, 11, 12, 0, 5, 0), 300000);
?. bw._tick(at(2026, 11, 12, 0, 5, 0), 300000) = 2;
?. bwOrder.@count() = 2;

var w0 = dclk['wall']();
sleep(1100);
var w1 = dclk['wall']();
?. _cronDiffSec(w0, w1) <> 0;

// --- cooperative tick ---------------------------------------------------
var tkSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var tk = CronScheduler();
tk._clock = fakeClock(tkSt);
var tkHits = 0;
var tkId = tk.addJob('* * * * *', () { tkHits += 1; });
makeDue(tk, tkId, at(2026, 11, 12, 0, 0, 0), 0);
?. tk.tick() = 1;
?. tkHits = 1;
?. tk.tick() = 0;
?. tkHits = 1;

var mdSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var md = CronScheduler();
md._clock = fakeClock(mdSt);
var mdHits = 0;
var mdCron = md.addJob('* * * * *', () { mdHits += 1; });
var mdEvery = md.every('1s', () { mdHits += 1; });
makeDue(md, mdCron, at(2026, 11, 12, 0, 0, 0), 0);
makeDue(md, mdEvery, at(2026, 11, 12, 0, 0, 0), 0);
?. md.tick() = 2;
?. mdHits = 2;

var tsSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var ts = CronScheduler();
ts._clock = fakeClock(tsSt);
var tsHits = 0;
var tsA = ts.addJob('* * * * *', () { tsHits += 1; ts.stop(); });
var tsB = ts.addJob('* * * * *', () { tsHits += 1; });
makeDue(ts, tsA, at(2026, 11, 12, 0, 0, 0), 0);
makeDue(ts, tsB, at(2026, 11, 12, 0, 0, 0), 0);
?. ts.tick() = 1;
?. tsHits = 1;
?. ts.tick() = 0;

var ex = CronScheduler();
ex._running = true;
?. errorText(((){ ex.tick(); })) = 'cron: already running';
ex._running = false;
ex._inTick = true;
?. errorText(((){ ex.tick(); })) = 'cron: already ticking';
ex._inTick = false;

var re = CronScheduler();
var reErr = false;
var reMsg = '';
re.every(20, () {
  try
    re.tick();
  except
    reErr = true;
    reMsg = errorText(((){ re.tick(); }));
  end try;
  re.stop();
});
re.run();
?. reErr;
?. reMsg = 'cron: already running';

var nestedSched = CronScheduler();
var nestedSchedMsg = '';
var nestedSchedNext = -1;
var nestedSchedId = nestedSched.addJob('* * * * *', () {
  nestedSchedMsg = errorText(((){ nestedSched.run(); }));
  nestedSchedNext = nestedSched.nextWaitMs(10000);
});
makeDue(nestedSched, nestedSchedId, at(2026, 11, 12, 0, 0, 0), 0);
?. nestedSched.tick() = 1;
?. nestedSchedMsg = 'cron: already ticking';
?. nestedSchedNext = 0;
?. not nestedSched._inTick;
?. nestedSched.tick() = 0;

var reentrantSched = CronScheduler();
var reentrantSchedMsg = '';
var reentrantSchedId = reentrantSched.addJob('* * * * *', () {
  reentrantSchedMsg = errorText(((){ reentrantSched.tick(); }));
});
makeDue(reentrantSched, reentrantSchedId, at(2026, 11, 12, 0, 0, 0), 0);
?. reentrantSched.tick() = 1;
?. reentrantSchedMsg = 'cron: already ticking';
?. not reentrantSched._inTick;
?. reentrantSched.tick() = 0;

var nwSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 1000, time: 5000.0];
var nw = CronScheduler();
nw._clock = fakeClock(nwSt);
var nwId = nw.addJob('* * * * *', () {});
makeWait(nw, nwId, at(2026, 11, 12, 0, 1, 0), 5000);
?. nw.nextWaitMs(nil) = 1000;
?. nw.nextWaitMs() = 1000;
?. nw.nextWaitMs(200) = 200;
?. nw.nextWaitMs(10000) = 4000;
?. nw.nextWaitMs(-1) = 0;
?. nw.nextWaitMs(0) = 0;
makeWait(nw, nwId, at(2026, 11, 12, 0, 0, 0), 1000);
?. nw.nextWaitMs(200) = 0;

var emp = CronScheduler();
?. emp.nextWaitMs(nil) = 1000;
?. emp.nextWaitMs(250) = 250;

var rwSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 1000, time: 5000.0];
var rw = CronScheduler();
rw._clock = fakeClock(rwSt);
var rwA = rw.addJob('* * * * *', () {});
var rwB = rw.addJob('* * * * *', () {});
makeWait(rw, rwA, at(2026, 11, 12, 0, 1, 0), 2000);
makeWait(rw, rwB, at(2026, 11, 12, 0, 1, 0), 3000);
rw.removeJob(rwA);
?. rw.nextWaitMs(10000) = 2000;

var tjSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 5000.0];
var tj = CronScheduler();
tj._clock = fakeClock(tjSt);
var tjHits = 0;
var tjId = tj.addJob('* * * * *', () { tjHits += 1; });
makeWait(tj, tjId, at(2026, 11, 12, 0, 1, 0), 60000);
?. tj.tick() = 0;
tjSt['wall'] = at(2026, 11, 12, 0, 2, 0);
tjSt['mono'] = 2000;
?. tj.tick() = 1;
?. tjHits = 1;
var tjJob = tj._byId['id:' & tjId];
?. tjJob['nextMs'] = 62000;
?. tj.nextWaitMs(1000) = 1000;
?. tj.tick() = 0;

nw.stop();
?. nw.nextWaitMs(250) = 250;
?. nw.nextWaitMs(nil) = 1000;
?. nw.tick() = 0;

// --- per-job statistics --------------------------------------------------
var statASt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 1000, time: 6000.0];
var statA = CronScheduler();
statA._clock = fakeClock(statASt);
var statAHits = 0;
var statAMidRunAt = nil;
var statAMidSuccess = nil;
var statAMidErrors = -1;
var statAId = statA.addJob('* * * * *', () {
  statAHits += 1;
  var mid = statA.jobs()[0]['stats'];
  statAMidRunAt = mid['lastRunAt'];
  statAMidSuccess = mid['lastSuccessAt'];
  statAMidErrors = mid['errors'];
  statASt['mono'] += 123;
  statASt['time'] += 0.5;
});
makeDue(statA, statAId, at(2026, 11, 12, 0, 0, 0), 1000);
?. statA._tick(at(2026, 11, 12, 0, 0, 0), 1000) = 1;
?. statAHits = 1;
?. statAMidRunAt = 6000;
?. statAMidSuccess.type() = 0;
?. statAMidErrors = 0;
var statAView = statA.jobs()[0];
?. statAView['stats']['lastRunAt'] = 6000;
?. statAView['stats']['lastSuccessAt'] > 6000;
?. statAView['stats']['errors'] = 0;
?. statAView['stats']['lastErrorMessage'].type() = 0;
statAView['stats']['errors'] = 99;
statAView['stats']['lastErrorMessage'] = 'mutated';
?. statA.jobs()[0]['stats']['errors'] = 0;
?. statA.jobs()[0]['stats']['lastErrorMessage'].type() = 0;

var statFSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 7000.0];
var statFJob = nil;
var statFErr = nil;
var statF = CronScheduler([onError: (job, err) {
  statFJob = job;
  statFErr = err;
}]);
statF._clock = fakeClock(statFSt);
var statFId = statF.addJob('* * * * *', () { raise 'boom'; });
makeDue(statF, statFId, at(2026, 11, 12, 0, 0, 0), 0);
?. statF._tick(at(2026, 11, 12, 0, 0, 0), 0) = 1;
var statFView = statF.jobs()[0]['stats'];
?. statFView['lastRunAt'] <> nil;
?. statFView['lastSuccessAt'].type() = 0;
?. statFView['errors'] = 1;
?. statFView['lastErrorMessage'].subpos('boom') >= 0;
?. statFJob['stats']['errors'] = 1;
?. statFJob['stats']['lastErrorMessage'].subpos('boom') >= 0;
?. statFErr['message'].subpos('boom') >= 0;

var statCSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 7500.0];
var statC = CronScheduler();
statC._clock = fakeClock(statCSt);
var statCId = statC.addJob('* * * * *', () { raise 'boom'; });
makeDue(statC, statCId, at(2026, 11, 12, 0, 0, 0), 0);
?. statC._tick(at(2026, 11, 12, 0, 0, 0), 0) = 1;
makeDue(statC, statCId, at(2026, 11, 12, 0, 0, 0), 0);
?. statC._tick(at(2026, 11, 12, 0, 0, 0), 0) = 1;
?. statC.jobs()[0]['stats']['errors'] = 2;
?. statC.jobs()[0]['stats']['lastErrorMessage'].subpos('boom') >= 0;

var statRSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 8000.0];
var statRFail = true;
var statR = CronScheduler();
statR._clock = fakeClock(statRSt);
var statRId = statR.addJob('* * * * *', () {
  if statRFail then
    statRFail = false;
    raise 'boom';
  end if;
});
makeDue(statR, statRId, at(2026, 11, 12, 0, 0, 0), 0);
?. statR._tick(at(2026, 11, 12, 0, 0, 0), 0) = 1;
makeDue(statR, statRId, at(2026, 11, 12, 0, 0, 0), 0);
?. statR._tick(at(2026, 11, 12, 0, 0, 0), 0) = 1;
?. statR.jobs()[0]['stats']['errors'] = 1;
?. statR.jobs()[0]['stats']['lastErrorMessage'].type() = 0;
?. statR.jobs()[0]['stats']['lastSuccessAt'] <> nil;

var statESt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 9000.0];
var statE = CronScheduler();
statE._clock = fakeClock(statESt);
var statEId = statE.every('1s', () {});
makeDue(statE, statEId, at(2026, 11, 12, 0, 0, 0), 0);
?. statE._tick(at(2026, 11, 12, 0, 0, 0), 0) = 1;
?. statE.jobs()[0]['stats']['lastRunAt'] <> nil;
?. statE.jobs()[0]['stats']['lastSuccessAt'] <> nil;
?. statE.jobs()[0]['stats']['errors'] = 0;

var statEFSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 9500.0];
var statEF = CronScheduler();
statEF._clock = fakeClock(statEFSt);
var statEFId = statEF.every('1s', () { raise 'boom'; });
makeDue(statEF, statEFId, at(2026, 11, 12, 0, 0, 0), 0);
?. statEF._tick(at(2026, 11, 12, 0, 0, 0), 0) = 1;
?. statEF.jobs()[0]['stats']['errors'] = 1;
?. statEF.jobs()[0]['stats']['lastErrorMessage'].subpos('boom') >= 0;

var statU = CronScheduler();
var statUId = statU.addJob('* * * * *', () {});
var statUView = statU.jobs()[0]['stats'];
?. statUView['errors'] = 0;
?. statUView['lastRunAt'].type() = 0;
?. statUView['lastSuccessAt'].type() = 0;
?. statUView['lastErrorMessage'].type() = 0;

var statBSt = new [wall: at(2026, 11, 12, 0, 0, 0), mono: 0, time: 10000.0];
var statB = CronScheduler();
statB._clock = fakeClock(statBSt);
var statBA = statB.addJob('* * * * *', () { statB.stop(); });
var statBB = statB.addJob('* * * * *', () {});
makeDue(statB, statBA, at(2026, 11, 12, 0, 0, 0), 0);
makeDue(statB, statBB, at(2026, 11, 12, 0, 0, 0), 0);
?. statB._tick(at(2026, 11, 12, 0, 0, 0), 0) = 1;
var statBViews = statB.jobs();
?. statBViews[0]['stats']['lastRunAt'] <> nil;
?. statBViews[1]['stats']['lastRunAt'].type() = 0;

// --- time zones ----------------------------------------------------------
var tzAvail = false;
if not IsWindows() then
  try
    datetime.zoneOffsetSeconds('America/New_York', 0);
    tzAvail = true;
  except
  end try;
end if;

// Fixed offsets need no tzdata and pin the wall-to-instant plumbing.
var tzSt = new [wall: at(2026, 1, 1, 0, 0, 0), mono: 0, time: 5000.0, instant: 1767225600000];
var tz = CronScheduler([timezone: '+08:00']);
tz._clock = fakeClock(tzSt);
var tzId = tz.addJob('0 9 * * *', () {});
var tzJob = tz._byId['id:' & tzId];
?. tzJob['timezone'] = '+08:00';
?. tzJob['nextAt'] = 1767229200000;
?. tzJob['nextMs'] = 3600000;
?. tz.jobs()[0]['timezone'] = '+08:00';
var tzDiff = (tz.nextRun(tzId) * 1 - 5000.0) * 86400;
?. tzDiff > 3599.9 and tzDiff < 3600.1;

// A per-job zone overrides the scheduler default.
var ovId = tz.addJob('0 9 * * *', () {}, [timezone: 'UTC']);
var ovJob = tz._byId['id:' & ovId];
?. ovJob['timezone'] = 'UTC';
?. ovJob['nextAt'] = 1767258000000;
?. ovJob['nextMs'] = 32400000;

// withSeconds composes with a zone.
var tzSecId = tz.addJob('30 0 9 * * *', () {}, [withSeconds: true]);
?. tz._byId['id:' & tzSecId]['nextAt'] = 1767229230000;

?. raises(((){ tz.addJob('0 9 * * *', () {}, [timezone: 'Nowhere/Zone']); }));
?. raises(((){ CronScheduler([timezone: 'Nowhere/Zone']); }));
?. errorText(((){ tz.addJob('0 9 * * *', () {}, [timezone: 'Nowhere/Zone']); })).subpos('unknown time zone') >= 0;

// A scheduler without a zone keeps the process-local default.
var tzPlain = CronScheduler();
tzPlain._clock = fakeClock(new [wall: at(2026, 1, 1, 0, 0, 0), mono: 0, time: 5000.0, instant: 1767225600000]);
tzPlain.addJob('0 9 * * *', () {});
?. tzPlain.jobs()[0]['timezone'] = 'local';

// Zones do not change every(): it remains a monotonic elapsed interval.
var evz = CronScheduler([timezone: '+08:00']);
evz._clock = fakeClock(new [wall: at(2026, 1, 1, 0, 0, 0), mono: 0, time: 5000.0, instant: 1767225600000]);
var evzId = evz.every('1h', () {});
?. evz._byId['id:' & evzId]['nextMs'] = 3600000;

// Named-zone DST behavior, guarded so Windows keeps the same snapshot.
var gapOk = true;
if tzAvail then
  var gapSt = new [wall: at(2026, 3, 8, 1, 0, 0), mono: 0, time: 5000.0, instant: 1772949600000];
  var gap = CronScheduler([timezone: 'America/New_York']);
  gap._clock = fakeClock(gapSt);
  var gapHits = 0;
  var gapId = gap.addJob('30 2 * * *', () { gapHits += 1; });
  var gapJob = gap._byId['id:' & gapId];
  // 02:30 does not exist; compatible shifts forward to 03:30 EDT (07:30Z).
  gapOk = gapOk and gapJob['nextAt'] = 1772955000000;
  makeDue(gap, gapId, gapJob['nextWall'], 0);
  gapSt['instant'] = 1772955000000;
  gapSt['mono'] = 5400000;
  gapOk = gapOk and gap._tick(gapSt['wall'], gapSt['mono'], gapSt['instant']) = 1;
  gapOk = gapOk and gapHits = 1;
  gapOk = gapOk and gapJob['nextAt'] = 1773037800000;
  // A scheduler started after the gap skips the past shifted occurrence.
  var gap2St = new [wall: at(2026, 3, 8, 4, 0, 0), mono: 0, time: 5000.0, instant: 1772956800000];
  var gap2 = CronScheduler([timezone: 'America/New_York']);
  gap2._clock = fakeClock(gap2St);
  var gap2Id = gap2.addJob('30 2 * * *', () {});
  gapOk = gapOk and gap2._byId['id:' & gap2Id]['nextAt'] = 1773037800000;
end if;
?. gapOk;

var ovOk = true;
if tzAvail then
  var ovSt = new [wall: at(2026, 11, 1, 1, 0, 0), mono: 0, time: 5000.0, instant: 1793509200000];
  var ov = CronScheduler([timezone: 'America/New_York']);
  ov._clock = fakeClock(ovSt);
  var ovHits = 0;
  var ovId2 = ov.addJob('30 1 * * *', () { ovHits += 1; });
  var ovJob2 = ov._byId['id:' & ovId2];
  // The earlier 01:30 EDT is chosen; the repeated hour does not fire twice.
  ovOk = ovOk and ovJob2['nextAt'] = 1793511000000;
  makeDue(ov, ovId2, ovJob2['nextWall'], 0);
  ovSt['instant'] = 1793511000000;
  ovSt['mono'] = 1800000;
  ovOk = ovOk and ov._tick(ovSt['wall'], ovSt['mono'], ovSt['instant']) = 1;
  ovOk = ovOk and ovHits = 1;
  ovOk = ovOk and ovJob2['nextAt'] = 1793601000000;
  // Started inside the repeated hour, it still fires the remaining 01:30 EST.
  var ov2St = new [wall: at(2026, 11, 1, 1, 10, 0), mono: 0, time: 5000.0, instant: 1793513400000];
  var ov2 = CronScheduler([timezone: 'America/New_York']);
  ov2._clock = fakeClock(ov2St);
  var ov2Id = ov2.addJob('30 1 * * *', () {});
  ovOk = ovOk and ov2._byId['id:' & ov2Id]['nextAt'] = 1793514600000;
end if;
?. ovOk;
