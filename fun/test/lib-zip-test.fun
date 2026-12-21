// lib-zip: writer/reader/extract round trips, CRC checks, path safety and a
// fixture written by the host's Info-ZIP. Only booleans and fixed entry names
// are printed, so the snapshot is host-independent.
use 'fun/lib/lib-zip.fun';
use 'fun/lib/fs.fun';
use 'fun/lib/lib-host.fun';
use 'fun/lib/lib-path.fun';

var dir = HostTempPath('fun-zip-test');
fs.removeAll(dir);
fs.mkdirAll(dir);

var nl = 10.toChar();
var text = 'hello zip' & nl;
var rep = '';
for i = 0 to 200 do rep &= 'compress me '; end do;
var out = PathJoin([dir, 'out']);

// CRC32 known vectors
?. ZipCrc32('123456789') = 3421780262;
?. ZipCrc32('') = 0;

// STORE writer (the fun-pack default)
var w = ZipWriter();
w.addDir('logs');
w.add('hello.txt', text);
w.add('empty.txt', '');
w.add('logs/big.txt', rep);
var store = w.close();
?. w.count() = 4;
?. store.length() > 0;

var z = ZipOpen(store);
?. z.entries().@count() = 4;
?. z.names()[0] = 'logs/';
?. z.names()[1] = 'hello.txt';
?. z.entry('hello.txt').method = 0;
?. z.read('hello.txt') = text;
?. z.read('empty.txt') = '';
?. z.read('logs/big.txt') = rep;
?. z.has('hello.txt');
?. z.has('missing.txt') = false;

// DEFLATE writer
var w2 = ZipWriter([level: 9]);
w2.add('hello.txt', text);
w2.add('logs/big.txt', rep);
var packed = w2.close();
?. packed.length() < store.length() - 100;
var z2 = ZipOpen(packed);
?. z2.entry('logs/big.txt').method = 8;
?. z2.read('hello.txt') = text;
?. z2.read('logs/big.txt') = rep;

// extraction: files, nested directories, content
?. z.extract(out) = 3;
?. PathJoin([out, 'hello.txt']).load(cp: 0xffff) = text;
?. PathJoin([out, 'logs', 'big.txt']).load(cp: 0xffff) = rep;
?. fs.isDir(PathJoin([out, 'logs']));

// existing targets are refused unless overwrite is set
var again = false;
try
  z.extract(out);
except
  again = true;
end try;
?. again;
?. z.extract(out, [overwrite: true]) = 3;

// a damaged data byte fails the central-directory CRC check
var bad = packed;
var at = z2.entry('hello.txt').offset + 30 + 'hello.txt'.length() + 3;
bad = bad.substr(0, at) & (bad.toByte(at) bit xor 1).toChar() & bad.substr(at + 1);
var crcCaught = false;
try
  ZipOpen(bad).read('hello.txt');
except
  crcCaught = true;
end try;
?. crcCaught;

// path traversal is rejected before anything is written
var uw = ZipWriter();
uw.add('../evil.txt', 'x');
var unsafeCaught = false;
try
  ZipOpen(uw.close()).extract(PathJoin([dir, 'unsafe']));
except
  unsafeCaught = true;
end try;
?. unsafeCaught;
?. fs.exists(PathJoin([dir, 'evil.txt'])) = false;

// fixture written by Info-ZIP: one STORE entry and two DEFLATE entries
var fz = ZipOpenFile('fun/test/fixtures/lib-zip-sample.zip');
?. fz.entries().@count() = 3;
?. fz.entry('stored.txt').method = 0;
?. fz.entry('big.txt').method = 8;
?. fz.read('stored.txt') = 'stored content' & nl;
?. fz.read('dir/nested.txt') = 'nested' & nl;
?. fz.read('big.txt').length() = 881;
?. fz.verify();

var fout = PathJoin([dir, 'fixture']);
?. fz.extract(fout) = 3;
?. PathJoin([fout, 'stored.txt']).load(cp: 0xffff) = 'stored content' & nl;
?. PathJoin([fout, 'dir', 'nested.txt']).load(cp: 0xffff) = 'nested' & nl;

fs.removeAll(dir);
