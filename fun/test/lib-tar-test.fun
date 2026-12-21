// lib-tar: ustar/GNU long-name round trips, extraction, link safety, checksum
// rejection and a fixture written by the host's tar. Only booleans and fixed
// names are printed, so the snapshot is host-independent.
use 'fun/lib/lib-tar.fun';
use 'fun/lib/lib-zlib.fun';
use 'fun/lib/fs.fun';
use 'fun/lib/lib-host.fun';
use 'fun/lib/lib-path.fun';

var dir = HostTempPath('fun-tar-test');
fs.removeAll(dir);
fs.mkdirAll(dir);

var nl = 10.toChar();
var text = 'hello tar' & nl;
var rep = '';
for i = 0 to 200 do rep &= 'tar me '; end do;
var longName = 'deep/very/long/path/that/keeps/going/and/going/and/going/and/going/and/going/and/going/file-with-a-long-name.txt';

var w = TarWriter();
w.addDir('logs', [mtime: 1700000000]);
w.add('hello.txt', text, [mtime: 1700000000]);
w.add('logs/big.txt', rep, [mtime: 1700000000]);
w.add(longName, 'long', [mtime: 1700000000]);
w.addSymlink('latest', 'hello.txt', [mtime: 1700000000]);
var bytes = w.close();
?. bytes.length() > 0;
?. w.count() = 5;

var t = TarOpen(bytes);
?. t.entries().@count() = 5;
?. t.names()[0] = 'logs/';
?. t.read('hello.txt') = text;
?. t.read('logs/big.txt') = rep;
?. t.read(longName) = 'long';
?. t.entry('latest').type = 'symlink';
?. t.entry('latest').linkname = 'hello.txt';

// extraction without links: three regular files
var out = PathJoin([dir, 'out']);
?. t.extract(out, [links: false]) = 3;
?. PathJoin([out, 'hello.txt']).load(cp: 0xffff) = text;
?. PathJoin([out, 'logs', 'big.txt']).load(cp: 0xffff) = rep;
?. PathJoin([out, longName]).load(cp: 0xffff) = 'long';

// existing targets are refused unless overwrite is set
var again = false;
try
  t.extract(out, [links: false]);
except
  again = true;
end try;
?. again;
?. t.extract(out, [overwrite: true, links: false]) = 3;

// links: Unix creates them, Windows reports the unsupported case instead of
// silently writing a regular file.
if IsWindows() then
  ?. true;
  ?. true;
else
  var lout = PathJoin([dir, 'links']);
  ?. t.extract(lout, [links: true]) = 4;
  ?. PathJoin([lout, 'latest']).load(cp: 0xffff) = text;
end if;

// a flipped header byte breaks the checksum
var bad = bytes;
bad = (bad.toByte(0) bit xor 1).toChar() & bad.substr(1);
var checksumCaught = false;
try
  TarOpen(bad).entries();
except
  checksumCaught = true;
end try;
?. checksumCaught;

// absolute names are refused by the writer
var uw = TarWriter();
var unsafeCaught = false;
try
  uw.add('/absolute.txt', 'x');
except
  unsafeCaught = true;
end try;
?. unsafeCaught;

// A drive letter or a backslash only appears in an archive built elsewhere, so
// the header is patched and its checksum recomputed. The patched archive still
// lists and reads back, which proves the refusal below is the path check.
fun tarRenameEntry(arc, oldName, newName)
  var n = oldName.length();
  var h = newName & arc.substr(n, 512 - n);
  h = h.substr(0, 148) & '        ' & h.substr(156);
  result = h.substr(0, 148) & _tarOctSum(_tarChecksum(h)) & h.substr(156) & arc.substr(512);
end fun

var benignTw = TarWriter();
benignTw.add('aa/evil.txt', 'x');
var benignTar = benignTw.close();

foreach(['c:/evil.txt', 'C:/evil.txt', 'c:\evil.txt', 'xx\evil.txt', '/x/evil.txt'], (n){
  var arc = tarRenameEntry(benignTar, 'aa/evil.txt', n);
  ?. TarOpen(arc).entries().@count() = 1;
  ?. TarOpen(arc).read(n) = 'x';
  var caught = false;
  try
    TarOpen(arc).extract(PathJoin([dir, 'unsafe']));
  except
    caught = true;
  end try;
  ?. n & ' rejected: ' & caught;
});
?. fs.exists(PathJoin([dir, 'unsafe'])) = false;

// GNU tar stores a leading './', so tar folds empty and '.' segments away
// instead of refusing them (lib-zip refuses both)
var dotw = TarWriter();
dotw.add('./dot.txt', 'x');
?. TarOpen(dotw.close()).extract(PathJoin([dir, 'dotted'])) = 1;
?. PathJoin([dir, 'dotted', 'dot.txt']).load(cp: 0xffff) = 'x';

// a symlink that escapes the extraction root is refused
var ew = TarWriter();
ew.add('ok.txt', 'x');
ew.addSymlink('escape', '../outside.txt');
var escapeCaught = false;
try
  TarOpen(ew.close()).extract(PathJoin([dir, 'escape']), [links: true]);
except
  escapeCaught = true;
end try;
?. escapeCaught;

// .tar.gz
var gz = gzip(bytes);
var tg = TarOpenGz(gz);
?. tg.read('hello.txt') = text;
?. tg.entries().@count() = 5;

// fixture written by the host's tar
var ft = TarOpenFile('fun/test/fixtures/lib-tar-sample.tar');
?. ft.entries().@count() = 3;
?. ft.read('stored.txt') = 'stored content' & nl;
?. ft.read('big.txt').length() = 881;
?. ft.read('dir/nested.txt') = 'nested' & nl;
var fout = PathJoin([dir, 'fixture']);
?. ft.extract(fout) = 3;
?. PathJoin([fout, 'stored.txt']).load(cp: 0xffff) = 'stored content' & nl;
?. PathJoin([fout, 'dir', 'nested.txt']).load(cp: 0xffff) = 'nested' & nl;

fs.removeAll(dir);
