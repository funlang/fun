# 标准库指南

标准库位于 [`fun/lib`](../fun/lib)，以纯 Fun 编写：约 90 个公开模块。
目录内共 135 个 `.fun` 文件（含平台变体与内部辅助模块）；其中 6 个需要
Windows、raw socket 或仅 macOS 的后端。

本文件是 README 中标准库概要的详细版，包含模块地图、较大的运行时库，以及
容易踩坑的边界行为。语法与语言语义见[手册](https://funlang.org/man-cn.htm)，
上手路径见[教程](tutorial.zh.md)。

## 目录

- [模块地图](#模块地图)
- [Worker 与 `fun-mt` 构建](#worker-与-fun-mt-构建)
- [日志](#日志)
- [运行时诊断](#运行时诊断)
- [UUID](#uuid)
- [日期与时间](#日期与时间)
- [Cron 调度](#cron-调度)
- [HTTP 辅助](#http-辅助)
- [MCP](#mcp)
- [环境变量](#环境变量)
- [命令行程序](#命令行程序)
- [文件系统](#文件系统)
- [字节流与进程标准流](#字节流与进程标准流)
- [管道](#管道)
- [子进程](#子进程)
- [TOML](#toml)
- [CSV](#csv)
- [归档 (lib-zip / lib-tar)](#归档-lib-zip--lib-tar)
- [JSON Schema](#json-schema)
- [C 声明与结构体](#c-声明与结构体)
- [JIT 与机器码](#jit-与机器码)
- [平台拆分惯例](#平台拆分惯例)

---

## 模块地图

- **数据**：`lib-json`、`lib-fd`、`csv`、`toml`、`jsonschema`、`lib-yaml`、`lib-xml`、`lib-base64`、`lib-cstruct`、`lib-md5`、`lib-crypt`、`lib-hmac`、`lib-url`
- **工具**：`uuid`、`lib-utils`、`lib-param`
- **集合 / 算法**：`lib-set`、`lib-tree`、`lib-stack`、`lib-dyns`、`lib-math`、`lib-bnf`
- **文本**：`lib-string`、`lib-regex`、`lib-match`、`lib-unicode`
- **系统 / IO**：`lib-file`、`lib-os`、`lib-host`、`lib-path`、`lib-stream`、`lib-input`、`lib-zlib`、`lib-zip`、`lib-tar`、`lib-sse-compress`、`env`、`cli`、`fs`、`io`、`process`、`logging`、`runtime`、`cron`、`lib-time`、`lib-datetime`、`lib-cmdline`、`lib-proc`
- **网络**：`lib-winsock`、`lib-netif`、`lib-icmp`、`lib-ajax`、`lib-jsonrpc`、`http-server`、`http-client`、`http-auth`、`http-bearer`、`http-cors`、`http-multipart`、`http-session`、`jwt`、`lib-mcp`
- **数据库**：`lib-orm`、`lib-orm-pro`、`lib-orm-gen`、`lib-orm-rpc`、`lib-orm-cte`、`lib-ado`、`lib-ado-schema`
- **原生 / 底层**：`lib-winapi`、`lib-winole`、`lib-registry`、`lib-cwinapi`、`lib-cstruct`、`lib-tcc`（C 编译）、`lib-jit`、`lib-asm`、`lib-asm-pro`、`lib-asm-a64`、`lib-eval`
- **UI**：`lib-ui`、`lib-ui-base`、`lib-dialog`、`lib-trayicon`
- **并发 / 异步**：`lib-async`、`lib-jsasync`、`lib-bind`、`lib-message`、`lib-worker`
- **沙箱**：`lib-jsbox`
- **测试**：`test`（`fun test` 的注册、断言与基准库）

## Worker 与 `fun-mt` 构建

`lib-worker` 需要 opt-in 的 `funcmd-mt` 构建。5 个稳定平台发布包把它作为
`fun/fun-mt` 附带；LoongArch64/riscv64 的 nightly 预发布 stage 也包含它。
从源码构建使用 `src/prj/fun/make-linux-x86_64-mt.sh`、
`FUN_THREADS=1 make-macos.sh` 或 `make-win64-mt.bat`；预发布 Linux 目标传
`FUN_THREADS=1 FULL=1` 给对应的 `make-linux-*.sh`。默认 `funcmd` 保持
单线程堆与性能，首次使用 worker 时会给出明确错误。

worker 解析自己的模块并拥有独立的 AST 与堆，因此线程之间不共享任何 Fun
对象。结果以字符串返回；`Shared` 与 `Channel` 在进出时复制值：

```fun
use 'lib-worker.fun';
var w = WorkerFile('job.fun', 'sum', (new [1000]).@toJson(fd: true));
var total = w.join(-1);
if w.error() <> nil then raise w.error(); end if;

Shared('counter').add('done', 1);          // 进程范围、按名字共享的存储
Channel('log').send('job finished');       // 按名字共享的 FIFO
```

主线程完成回调用 `onDone` + `workerTick()`；另有常驻池
`WorkerPool(file, size)` 与协作式 `cancel()`。隔离模型、惯用法与限制见
[`worker-model.md`](../fun/lib/worker-model.md)。

## 日志

日志在入口配置一次，之后通过命名 logger 使用：

```fun
use 'logging.fun';

logging.config([level: 'debug']);   // 按名字： [levels: ['http': 'debug']]
var logger = logging.getLogger('http');
logger.info('request', [path: '/users']);
```

默认是 stderr + info + 文本格式，文本行包含调用点 source；`logging.config`
可替换 handler/formatter，`newLogger` 用于测试或独立 sink，formatter 的
`sourcePath` 选择 short/full/base 路径。

## 运行时诊断

运行时错误会带上失败语句位置和调用点 traceback。脚本也可以直接读取这些信息：

```fun
use 'runtime.fun';

var s = runtime.source();   // [file, path, line, function, className]
var st = runtime.stack();   // 由内到外的调用帧
runtime.root('/app');       // short path 的根，默认是启动时 cwd

try
  risky();
except
  var e = runtime.lastError(); // message、file、path、line、function、stack
end try;
```

## UUID

`uuid` 按操作系统的 CSPRNG 生成 RFC 9562 UUID。不播种、无用户态备用源：
读取失败直接 raise，不会静默降级到更弱的随机源。

```fun
use 'uuid.fun';

UUID();                      // 4f3c2b1a-9d8e-4f7a-8b6c-0123456789ab（version 4）
UUID7();                     // 0192a3b4-c5d6-7e8f-9a0b-1c2d3e4f5a6b（version 7）
UUID7(1700000000123);        // version 7，用指定的毫秒打时间戳
```

- `UUID()` 是 version 4：122 个可变动位全部来自 Unix 的 `getentropy()` 和
  Windows 的 `RtlGenRandom`；只有在不提供 `getentropy()` 的老 libc 上才会
  fallback 到 `/dev/urandom`。
- `UUID7([unixMs])` 是 version 7：前 48 位是大端序的 Unix 毫秒时间戳，所以
  时间戳来自墙钟时，12 位的 `rand_a` 字段是按 RFC 9562 第 6.2 节 Method 1
  实现的计数器：每到新的毫秒就从 CSPRNG 重新播种，同一毫秒内逐次加一，所以
  同一毫秒生成的值按创建顺序排序。状态属于当前解释器，worker 和进程各自
  维护自己的计数器。每个毫秒可容纳 4096 个值；计数溢出时时间戳前移一毫秒
  并重新播种，这是 RFC 允许的溢出处理方式。墙钟回拨时沿用上一次的时间戳并
  继续递增计数，后续值仍然排在前面。省略 `unixMs` 时通过 `lib-host` 的
  `HostUnixMs()` 读宿主墙钟；随机源仍与 `UUID()` 一样要求 OS CSPRNG。
- `unixMs` 必须是 `0 .. 2^48 - 1` 范围内的整数，否则 raise。传入 `0` 会
  把 UUID 的时间戳打成纪元时刻。省略参数在运行时等于 `nil`，两者无法区
  分，所以 `UUID7(nil)` 与 `UUID7()` 是同一个调用。
- 显式传入的 `unixMs` 会原样写入时间戳，`rand_a` 保持随机，也不会改动
  计数器状态。因此回放或导入旧时间戳不会移动生成器的时钟，但显式值之间
  没有毫秒内顺序保证。

## 日期与时间

`lib-time` 保留原有的内建用法（`0.time()` 取当天时间，`1.time()` 取日期和
时间，`.format()` 用 Delphi 记号，`.toTime()` 解析 `YYYY-MM-DD[ HH:MM:SS]`）。
新增的带偏移 `datetime` 对象放在独立的 `lib-datetime` 模块中，它的标准值是
UTC 的 Unix 毫秒，避免本地 `TDateTime` 的歧义。

```fun
use 'lib-datetime.fun';

var t = datetime.parse('2026-12-13T10:00:00+08:00');  // 1797127200000
datetime.iso(t);                                       // 2026-12-13T02:00:00.000Z
datetime.format(t, 'yyyy-MM-dd hh:nn:ss', [timezone: '+08:00']);
                                                       // 2026-12-13 10:00:00
datetime.parse('2026-07-01T12:00:00+08:00[Asia/Shanghai]');
datetime.parse('2026-03-08T02:30:00[America/New_York]');
                                                       // 2026-03-08T07:30:00.000Z
datetime.add(t, [days: 1, hours: 2]);
datetime.diff(t, 0, 'days');
```

- `datetime.parse(s, [timezone: ..., disambiguation: ..., offset: ...])` 接受
  RFC 3339 和 RFC 9557（IXDTF）日期时间、可选小数秒、`Z` / `+08:00` /
  `-0530` 偏移，以及 `[Asia/Shanghai]` 这类时区后缀。未知且非 critical 的
  后缀标签会忽略，未知且 critical 的标签会报错。
- 没有偏移的墙钟时间按 `timezone` 解释（也可用 `local: true`）；两者都没有时
  仍按 UTC。`disambiguation` 默认是 `compatible`：overlap 取较早的瞬间，
  gap 向后顺移，与 RFC 5545 第 3.3.5 节和 Temporal 一致。也支持
  `earlier`、`later` 和 `reject`。
- 字符串同时带数字偏移和时区时，`offset: 'reject'`（默认）要求两者一致，
  `prefer` 不一致时退回时区，`ignore` 忽略偏移按时区解释，`use` 保留数字
  偏移。按 RFC 9557，`Z[zone]` 始终直接确定瞬间。
- `datetime.format(ms, pattern, [timezone: ...])` 支持 `yyyy`、`yy`、`mm`、
  `dd`、`hh`、`nn`、`ss`、`zzz`（毫秒）和 `ooo`（如 `+08:00` 的偏移）。
  时区可以是 `utc`、`local`、固定偏移，或 `Asia/Shanghai` 这类 IANA 名称。
- `datetime.iso(ms, [timezone: ...])` 对分钟级偏移输出 RFC 3339，UTC 用 `Z`。
  历史亚分钟偏移使用 ISO 8601 的秒形式，例如 `-00:44:30`。
- `datetime.fromParts(y, mo, d, h, mi, s, ms, [timezone: ..., disambiguation: ...])`
  可以直接用字段构造，不必先拼字符串。
- `datetime.add` 接受 `years`、`months`、`weeks`、`days`、`hours`、
  `minutes`、`seconds`；加月和加年会夹到目标月的最后一天。日历单位先作用在
  墙钟时间上，再在 `timezone` 中解析；`hours`、`minutes`、`seconds` 是精确时长，
  在解析之后相加。这与 `java.time` 和 Temporal 一致。
  `datetime.diff` 接受 `ms`、`seconds`、`minutes`、`hours`、`days`。
- `datetime.now()` 返回宿主墙钟的 Unix 毫秒。
- `datetime.zoneOffset` 返回 UTC 以东的分钟数，`datetime.zoneOffsetSeconds`
  返回秒数，可保留 `-00:44:30` 这类历史偏移。
- POSIX 上 IANA 命名时区读取宿主时区库（TZif）。Fun 不内置 tzdata，更新
  由操作系统或容器负责。查找顺序是 `FUN_TZDIR`、`ZONEINFO`，然后是
  `/usr/share/zoneinfo`、`/usr/lib/zoneinfo`、`/usr/share/lib/zoneinfo`
  和 `/etc/zoneinfo`。精简镜像需要安装 tzdata 或挂载 zoneinfo 目录。
  支持 RFC 9636 TZif v1 到 v4；Unix 时间不计闰秒，因此 TZif 的闰秒记录
  会被忽略。
- Windows 没有 IANA 时区库，命名时区会报错；`utc`、`local` 和固定偏移
  仍可用。safe 构建因禁用原生文件访问，行为相同。
- POSIX 上 `local` 按目标时刻调用宿主 `localtime`，因此 `TZ`、
  `/etc/localtime` 和当前时段之外的 DST 规则都能正确处理。Windows 的
  `local` 仍使用宿主当前偏移。

## Cron 调度

`cron` 在同一套单线程阻塞模型上提供 cron 表达式与固定间隔：

```fun
use 'cron.fun';
var s = CronScheduler([timezone: 'Asia/Shanghai', onError: (job, err) {
  logger.error('cron job failed', [job: job['id'], error: err]);
}]);
var daily = s.addJob('0 3 * * *', cleanup);          // 上海时间 03:00
var weekday = s.addJob('0 9 * * 1-5', report,
                       [timezone: 'America/New_York']); // 按任务覆盖时区
var every30s = s.addJob('0-30 * * * * *', cleanup, [withSeconds: true]);
s.every('1s', refresh);                              // 固定间隔，忽略时区
s.removeJob(daily);
s.run();                                             // 或在循环里调用 s.tick()
```

- 每个 daemon 一个调度器；id 从 1 开始且不复用。`addJob` 支持范围、列表、
  步长与 `@hourly`/`@daily`；Quartz/AWS 的 `?`、`L`、`W`、`#` 和年字段
  直接拒绝。
- 时区：`CronScheduler([timezone: ...])` 设置新任务的默认时区，
  `addJob(..., [timezone: ...])` 按任务覆盖。优先级为：任务选项、调度器默认值、
  进程本地时区。取值支持 IANA 名称、`UTC`、`local` 以及 `+08:00` 这类固定
  偏移。`jobs()` 会返回每个 cron 任务解析后的 `timezone`，进程本地时区显示为
  `local`。
- cron 字段按任务时区的墙钟匹配。墙钟时间走 RFC 5545 / Temporal 的
  `compatible` 规则：春季跳变按间隔顺延，秋季重叠取较早的时刻，因此重复的
  小时只跑一次。调度总是选择严格晚于“现在”的下一个时刻，所以在重复小时
  中间启动的调度器仍会补上剩下的一次。POSIX 上命名时区读取宿主 tzdata；
  Windows 只支持 `UTC`、`local` 和固定偏移，其中 `local` 使用宿主当前偏移。
- 容器里设置 `TZ`（并安装 tzdata）即可改变进程本地时区。没有写 `timezone` 的
  任务会跟随它，例如 `TZ=Asia/Shanghai fun app.fun` 就按上海时间调度。
  Kubernetes CronJob 不同：调度由控制器执行，应使用 `.spec.timeZone`。
- `run()` 睡到最近任务（单次上限 1s），错过的周期只补一次。cron 的到期时间
  是绝对时刻，只和单调时钟比较，因此 DST 切换不会再让任务早/晚一小时。
  `every` 仍是单调递增的固定间隔，忽略时区。
- 要和 `HttpServer` 或其它 poll 循环共用线程，用 `tick()` 和
  `nextWaitMs(maxMs)` 驱动单次 pass。回调同步执行，慢 handler 会拖住循环；
  `run()` 活跃时拒绝 `tick()`。
- `jobs()` 的每一项带一个 `stats` 子 map：`lastRunAt`、`lastSuccessAt`、
  `errors`、`lastErrorMessage`。回调开始时更新 `lastRunAt`；成功后清空
  `lastErrorMessage` 并更新 `lastSuccessAt`，`errors` 累计不清零。没有 `onError`
  时统计仍会更新，`onError` 看到的是更新后的快照。
- 没有 `onError` 时不会主动上报，但失败统计仍可在 `jobs()` 中看到。

## URL 解析

`lib-url` 可以拆分和重建 URL，组件保持原始文本、不做 decode：

```fun
use 'lib-url.fun';

var u = UrlParse('https://user:pass@example.com:8080/a/b?x=1#frag');
u['scheme'];    // https
u['host'];      // example.com
u['port'];      // 8080
u['path'];      // /a/b
u['query'];     // x=1
u['fragment'];  // frag
UrlBuild(u);    // 还原同一个 URL
```

query/fragment 是原始字符串；需要编码时用 `PercentEncode`/`UrlEncode`。
`UrlBuild` 接受同样的字段，并保留空的 `?`/`#`。

## HTTP 辅助

响应侧 `res.send` 原样发送 body；`res.text`、`res.html`、`res.json` 只在
调用方没有设置 `Content-Type` 时补默认值，因此自定义媒体类型不会被覆盖。
`res.json` 使用不带 charset 的 `application/json`。`HEAD` 自动复用匹配的
`GET` 路由，返回相同的 `Content-Length` 但不发送 body；`204`、`304` 和
`1xx` 不发送 body 与 `Content-Length`。响应 header 名大小写不敏感，值中的
控制字符会被拒绝；调用方设置的 `Content-Length`/`Transfer-Encoding` 会被
忽略。请求里冲突的 `Content-Length` 或不支持的 `Transfer-Encoding` 返回
400 并关闭连接。

`res.reply(name, value, opts)` 从同一张内部格式表选择表示。短名为 `json`、
`xml`、`fd`、`text`、`html`、`csv`、`form`、`binary`、`sse`，也可以直接传
媒体类型。`opts` 支持 `status`、`headers`，JSON 额外支持 `pretty` 与 `raw`。

| helper | 媒体类型 | body |
|---|---|---|
| `res.json(v, opts)` | `application/json` | JSON 编码值；`pretty` 控制缩进，`raw` 跳过编码 |
| `res.xml(s, opts)` | `application/xml; charset=utf-8` | XML 文本 |
| `res.fd(v, opts)` | `text/fd; charset=utf-8` | FD 编码值 |
| `res.form(m, opts)` | `application/x-www-form-urlencoded; charset=utf-8` | URL 编码的 map |
| `res.binary(data, type)` | `application/octet-stream` 或 `type` | 原始字节 |

`req.accepts(['json', 'xml'])` 按请求的 `Accept` 返回最合适的候选名，没有
匹配时返回 `nil`。`res.negotiate(req, [json: true, xml: true])` 返回选中的
key 并补 `Vary: Accept`；没有匹配时发送 406 并返回 `nil`，由调用方按 key
分发。

`res.file(path, opts)` 提供 ETag、条件 `GET`（`If-None-Match`）、单段
`Range`（206/416），以及 `download`、`type`、`maxAge`、`etag: false` 选项。
文件整块读入；很大的媒体文件应改用流式服务。

`res.sse()` 立即写出 `text/event-stream` 头并返回写入器。流长度未知，因此
响应以连接关闭为边界：

```fun
fun events(req, res)
  var e = res.sse();
  e.send('hello');
  e.send('two', [event: 'tick', id: '7']);
  e.json([ok: true]);
  e.comment('done');
  e.close();
end fun;
```

`app.ws(path, handler)` 注册 WebSocket 路由。握手由核心完成；处理器在 101
之后拿到连接并注册回调：

```fun
app.ws('/ws/echo', (c) {
  c.onOpen((x) { c.send('ready'); });
  c.onText((m) { c.send('echo:' & m); });
  c.onBinary((b) { c.sendBinary(b); });
  c.onClose((code) { });
});
```

`c.send`/`c.sendBinary` 发送文本或二进制帧；`c.ping`、`c.pong`、
`c.close(code, reason)` 发送控制帧。`c.path`、`c.header(k)`、`c.query(k)`、
`c.param(k)` 描述握手请求。`onPing`/`onPong` 观察控制帧，收到的 ping 会
自动回 pong。分片消息在 `onText`/`onBinary` 之前完成重组。
`app.ws(path, [maxPayload: n], handler)` 限制单条消息（默认 1 MiB），超限以
1009 关闭；未知路径在升级前返回 404。

上传表单直接从请求读取；客户端上传用 `HttpMultipartWriter` 生成同样的 body：

```fun
var m = req.multipart();
var name = m.fields['name'][0];
var file = m.files['avatar'][0];
```

cookie 可以签名，JWT 复用同一套鉴权工具：

```fun
res.signedCookie('uid', 'u1', secret, [path: '/', httpOnly: true]);
var r = req.signedCookie('uid', secret);

use 'jwt.fun';
var token = jwt.sign([sub: 'u1', exp: jwt.now() + 3600], secret);
var v = jwt.verify(token, secret, [issuer: 'app']);
```

## TLS 流

`tls` 给任意 TCP 对话加上 TLS。证书链与主机名校验默认开启（CA 库用系统自带的），
流对象满足 `io.Reader`/`io.Writer` 契约：

```fun
use 'tls.fun';

var cr = 13.toChar();
var nl = 10.toChar();
var s = tls.connect('example.com', 443, [timeout: 10000]);
s.write('GET / HTTP/1.0' & cr & nl & 'Host: example.com' & cr & nl & cr & nl);
var response = s.read(16384);
s.close();
```

`tls.wrap` 把已经跑了明文协议的连接原地升级——即 STARTTLS 形态。要求连接上
没有未读数据：

```fun
use 'lib-winsock.fun';
var fd = ConnectSocket('smtp.example.com', 587);
SendAll(fd, 'EHLO me\r\n');
... 读欢迎语、发 STARTTLS ...
var s = tls.wrap(fd, [host: 'smtp.example.com']);
```

`verify: false` 跳过证书校验。`opts.timeout`（毫秒）覆盖 TCP 连接与握手阶段；
读写阻塞。TLS 本体一律来自宿主系统（Linux/macOS 用 libssl）——fun 自身不带
任何密码学库。`close()` 发送 TLS `close_notify`。
在 POSIX 上首次调用会为本进程忽略 `SIGPIPE`，对端中途消失时表现为普通错误，
而不是终止解释器。（Windows 的 SChannel 后端尚未实现，调用会报错。）

## 发邮件

`smtp` 是 RFC 5321 发信客户端——协议状态机与 MIME 构造都在 Fun 层实现，
传输加密走 `tls` 模块，与 Python smtplib / Go net/smtp 的分层一致。
端口 465 用隐式 TLS；587/25 先明文连接，服务端通告 STARTTLS 时自动升级
（`opts.tls: 'auto'` 默认，`'implicit'` 与 `'none'` 可覆盖）。AUTH PLAIN/LOGIN
按服务端 EHLO 通告自动选择：

```fun
use 'smtp.fun';

var s = smtp.open('smtp.example.com', 587,
                  [user: 'me@example.com', pass: 'secret', timeout: 10000]);
var msg = smtp.message([from: 'me@example.com',
                        'to': ['you@example.com'],
                        subject: '报告',
                        body: '数据见附件',
                        attachments: [[name: 'data.csv', data: csvText]]]);
s.send('me@example.com', ['you@example.com'], msg);  // 信封；Bcc 只写在这里
s.close();
```

`smtp.message` 是纯函数，构造 RFC 5322/MIME 消息：CRLF 行尾、非 ASCII 主题用
RFC 2047 编码词、非 ASCII 正文用 base64、附件为 `multipart/mixed` 的 base64
part。信封地址（`send` 的参数）与消息头分离——Bcc 收件人只进信封。任何一步
失败都 raise `smtp: <阶段>: <应答码> <文本>`，阶段包括 connect、greet、ehlo、
starttls、auth、mail、rcpt、data、quit；`opts.timeout` 覆盖 TCP 连接与每条
命令的应答等待。头行不做折叠。（Windows 后端尚未实现，模块可加载、调用报错。）

## MCP

`lib-mcp` 实现 Model Context Protocol（JSON-RPC 2.0 上的 initialize/tools 握手），
任何 Fun 程序都能以库调用的方式暴露或消费 MCP server。协议层不碰 IO，传输在
`lib-mcp-stdio`（stdio）与 `lib-mcp-http`（Streamable HTTP v1 子集）里。

```fun
use 'lib-mcp.fun';
use 'lib-mcp-stdio.fun';

fun search(a)
  result = McpText('hits for ' & a.query);
end fun;

var s = McpServer();
s.info = new [name: 'my-server', version: '1.0'];
s.addTool('search', 'Search the catalog', schema, search);
McpStdioServer(s).run();                 // 在 stdin/stdout 上服务
```

- `McpServer.handle(msg)` map 进 map 出：通知返回 nil，其余返回响应 map。
  工具 handler 接收参数 map，返回字符串（自动包装成 text content）、带
  `content`/`isError` 的 result map 或 nil（空文本）；handler 抛错转为
  `isError` 结果，不断开连接。未知 tool 回 -32602。
- tool 声明了 `inputSchema` 时，参数先经 `jsonschema.fun` 校验再进 handler。
  不合法时返回 `isError` 结果：文本指出第一个问题，`structuredContent` 带
  `{error: 'invalid_arguments', tool, errors: [...]}`（path/keyword/message），
  让模型自行重试，而不是让客户端当成协议错误。`s.validateArgs = false`
  可关闭校验。JSON/FD 文本 schema 在 `addTool` 时解析一次，`tools/list`
  始终通告对象。
- `addTool(name, description, inputSchema, handler, opts)` 的第 5 个参数可选；
  `opts.annotations`（`title`、`readOnlyHint`、`idempotentHint`、
  `destructiveHint`、`openWorldHint`）原样传给 `tools/list`。
  `opts.outputSchema`（对象 schema）会通告到 `tools/list`，并把 handler 切到
  结构化输出：返回值先校验，再以 `structuredContent` 加一个 JSON 文本
  content 返回；不匹配时返回 `isError` 结果，`error: 'invalid_output'`。
- initialize 按 spec 协商协议版本：`McpVersions` 从新到旧列出支持的版本，
  客户端带来的版本在列表内则原样回显，否则返回最新版本。capabilities 恒带
  tools、resources（`subscribe: false, listChanged: false`）与 prompts 三段。
- `addResource(name, uri, description, mimeType, handler)` 注册静态资源；
  `addResourceTemplate(name, uriTemplate, description, mimeType, handler)`
  注册整段 `{var}` 捕获的 URI 模板。`resources/read` 先查静态表，再按注册
  顺序匹配模板；handler 对静态资源收 URI 字符串，对模板收捕获变量 map，
  返回文本或带 `contents` 的 map。
- `addPrompt(name, description, arguments, handler)` 注册 prompt；
  `prompts/get` 校验 `required` 参数后把参数 map 交给 handler，字符串返回
  包装成一条 user 文本消息（带 `messages` 的 map 原样返回）。
- 未知资源/prompt、缺必选 prompt 参数回 -32602；资源/prompt handler 抛错回
  -32603（与 tools 不同，tools 的业务错误是 `isError` 结果）。
- stdio 传输是 newline-delimited JSON-RPC（UTF-8 单行）：stdout 只写协议
  消息、诊断走 stderr；空行跳过，坏 JSON 行回 -32700 且继续读，EOF 正常退出。
- `McpStdioClient` 批处理模式驱动子进程：`initialize`/`listTools`/`callTool`/
  `listResources`/`readResource`/`listPrompts`/`getPrompt` 排队，`run()` 一次
  发全部请求、按 id 匹配响应（Fun 暂无交互式子进程 stdio）。结果分别挂
  `protocolVersion`/`serverInfo`/`tools`/`calls`、`resources`、展平的
  `contents`、`prompts`、展平的 `messages`（prompt 另带 `description`）。
  超时、非零退出、缺响应或坏响应行 raise；tool 级错误以 `isError` 结果出现
  在 `calls` 里。
- HTTP 传输（`lib-mcp-http`）实现 Streamable HTTP 的 v1 子集：`POST /mcp`
  一问一答；`Accept` 含 `text/event-stream` 时回单消息 SSE 流
  （`event: message`、`data: <response>`、`Connection: close`，无
  `Content-Length`），否则回 `application/json`。initialize 响应带
  `Mcp-Session-Id`，后续请求必须回带（缺失 400、未知 404）；通知回 202，
  HTTP 层错误保持 JSON/text。有 `Origin` 时其 host 必须与 `Host` 一致，
  否则 403；无 `Origin`（curl/SDK）放行。GET 仍回 405（暂无服务器主动 SSE 流）。
- `resources/subscribe`、服务器主动 SSE、分页（`nextCursor`）、OAuth、
  sampling/roots 等暂不支持。

## 环境变量

环境变量也可以直接读取，不需要自己写平台 FFI：

```fun
use 'env.fun';
var home = env.get('HOME');
var port = env.get('PORT', '8080');
```

## 命令行程序

`cli` 是一个小型命令框架。根命令持有全局 flag 与子命令，子命令同样用
`cli.command` 创建；help、version、别名、env 回退、required、钩子和退出码都已内置。

```fun
use 'cli.fun';

fun hello(ctx)
  var times = ctx.int('times');
  for i = 1 to times do
    ?. 'hello ' & ctx.string('name');
  end do;
end fun;

fun serve(ctx)
  ?. 'serving on port ' & ctx.int('port');
end fun;

var root = cli.command('demo', [
  usage: 'demo command-line tool',
  version: '1.0.0'
]);
root.flag(cli.string('name', [aliases: ['n'], value: 'world', usage: 'who to greet']));
root.flag(cli.int('times', [aliases: ['t'], value: 1, usage: 'repeat count']));
root.action(hello);
root.command(cli.command('serve', [
  usage: 'start the server',
  flags: [cli.int('port', [aliases: ['p'], value: 8080, usage: 'listen port'])],
  action: serve
]));

var code = root.run();          // nil：读取进程参数
if code <> 0 then cli.quit(code); end if;
```

```text
$ demo --name bob -t 2
hello bob
hello bob
$ demo serve -p 9000
serving on port 9000
$ demo --help
$ demo --version
```

`cli.command(name, opts)` 支持 `usage`（父命令列表中的一句话说明；自身没有
`description` 时也显示在自身 help 中）、`usageText`（替换自动生成的 usage 行）、
`argsUsage`、`version`、`description`、`aliases`、`flags`、`commands`、`action`、
`before`、`after`、`hidden`、`out`、`err`、`input`。

flag 由 `cli.string`、`cli.bool`、`cli.int`、`cli.float`、`cli.strings` 创建；
选项有 `aliases`、`value`（默认值）、`usage`、`env`（单个名字或名字列表）、
`required`、`hidden`、`placeholder`。`strings` 可以重复出现；默认列表只在
flag 未出现时使用，第一次显式赋值会替换默认值。help 会显示默认值和 env 名称。
`required` 只接受命令行或 env，默认值不算满足；空的 `--flag=` 也算已提供（非空
校验请放在 action 里）。flag 与命令名区分大小写，`-V` 和 `-v` 是两个不同的 flag。
`hidden` 的 flag/命令仍可解析，但不显示在 help 中。重复的 flag/命令名或别名在
构造时直接报错。

长短选项可混用：`--name=value`、`--name value`、`-n value`、`-n=value`、
`-ab` 这类两个 bool 的组合，以及用 `--` 终止选项解析。bool 接受
`true/false`、`1/0`、`yes/no`、`on/off`；bool flag 不吞下一个 token，请用
`--flag=false`。int 为十进制整数；float 支持小数和指数。非 bool 选项的下一个
token 作为值；如果值以 `-` 开头，请用紧贴形式
`--name=-x`/`-n=-x`（`--times -1` 这类负 int/float 仍可直接写）。全局 flag 要放在
子命令前，子命令后的 token 由子命令解析。命令有子命令时，第一个位置参数会被当作
命令名；根 action 需要位置参数时请用 `--`。

action 收到 context：`ctx.string/bool/int/float/strings(name)`、`ctx.has(name)`
（只有命令行或 env 显式设置才为 true）、`ctx.args()`、`ctx.arg(n)`、`ctx.narg()`、
`ctx.command()`，以及配置好的流 `ctx.out()`/`ctx.err()`/`ctx.stdin()`。带类型的
访问器会校验声明的 flag：未知名字或类型不匹配会报错，而不是静默返回零值；子命令仍可
访问父命令继承下来的 flag。访问器使用 flag 的规范名而不是别名。env 值按 flag
类型转换，`strings` 按逗号分隔；`env` 列表中先存在的名字生效。

help/version 自动提供：`--help`/`-h`、`help [command...]`；命令设置 `version` 后
还有 `-v`/`--version`。根命令和有子命令的命令提供 `help` 命令，叶子命令仍可把
`help` 当普通位置参数。`help`/`h` 是保留 flag 名；有版本的命令上 `version`/`v`
也是保留名，注册冲突 flag 会直接报错。子命令 help 只列自己的选项；全局选项在
父/根命令的 help 中。

钩子无需进程级初始化：`before(ctx)` 返回 nil/true/0 继续，返回 false 以退出码 1
停止，返回非零整数则以该码停止。父命令的 `before` 在子命令 action 前执行，
`after` 在子命令 action 后执行（action 抛异常也执行）；help/version/解析错误不会
触发父命令钩子。`after(ctx)` 在自己的 action 返回或抛异常后执行，前提是 `before`
已成功；`after` 的返回值会被忽略。

`run(args)` 不退出进程，只返回退出码；要精确控制参数时传列表，调用 `run()`
则读取进程参数（会丢掉开头的 `.fun`/`.foo`/`.fxx` 脚本路径；进程参数中遇到空
参数就停止扫描）。命令结束后需要退出时调用 `cli.quit(code)`。混用 `?.` 和重定向的
`out`/`err` 可能导致顺序错乱：`?.` 始终写进程控制台，`ctx.out()`/`ctx.err()`
才使用指定 writer。

退出码：解析错误、未知 flag/命令、非法值和缺失 required 返回 2；hook 返回 false
或抛出异常返回 1；action 返回的整数作为退出码。action 只能返回 nil、bool 或 int，
其他类型会报错并返回 1；`before` 同样只接受 nil、bool 或 int。

help 默认写 stdout，错误默认写 stderr。默认 console writer 直接写进程句柄；需要
捕获、重定向或非 ASCII 输出时请传 `out`/`err`。任意带 `write(s)` 的对象都可以；
action 通过 `ctx.out()`/`ctx.err()` 访问它们；子命令自己的 writer 优先，否则继承
根命令。框架不关闭也不 flush writer。

可选的 `input` 是任意带 `read(n)` 的对象，reader 契约与 `io.fun` 相同；默认惰性
使用 `io.stdin()`，因此读取 `ctx.stdin()` 的命令天然支持管道输入。子命令自己的
`input` 优先，否则继承根命令；父 hook 与子 action 共享同一个输入流，hook 的读取
会先消费输入。框架不主动读取、缓冲或关闭 reader，help/version 也不会消费输入。
测试用 `io.buffer` 同时注入输出和输入：

```fun
use 'io.fun';
var out = io.buffer();
var app = cli.command('demo', [out: out, err: out]);
app.flag(cli.string('name', [value: 'world']));
app.flag(cli.int('times', [value: 1]));
app.action(hello);

?. app.run(['--help']) = 0;
?. out.text().subpos('usage: demo') >= 0;
```

输入也是同样的方式：

```fun
var source = io.buffer('hello');
var copied = io.buffer();
fun copy(ctx)
  ctx.out().write(io.readAll(ctx.stdin()));
end fun;
var cat = cli.command('cat', [input: source, out: copied]);
cat.action(copy);
?. cat.run([]) = 0;
?. copied.text() = 'hello';
```

## 文件系统

文件系统辅助覆盖目录、遍历和临时文件/目录：

```fun
use 'fs.fun';
fs.mkdirAll('build/out');
fs.walk('src', (p, isDir) { ... });
fs.atomicWrite('build/out/config.json', data);
```

`walk` 与 `removeAll` 不跟随符号链接（`removeAll` 只删除链接本身，含断链）；
`exists/isDir/isFile` 跟随目标。整文件的创建/读取/追加仍用 built-in：
`save(data)`、`save(data, append: true)`、`load()`。

词法路径辅助在 `lib-path`；`PathMatch` 做大小写敏感、整串 glob 匹配，不访问
文件系统：

```fun
use 'lib-path.fun';
PathMatch('src/*/test.fun', 'src/a/test.fun');  // true
PathMatch('*.json', 'a.txt');                   // false
```

`*`/`?` 不跨分隔符；`**` 只是连续 `*`，不做递归。字符集支持 `[a-z]` 和
`[!...]`/`[^...]`；POSIX 下 `\` 转义，Windows 下 `/`/`\` 都是分隔符且 `\`
不作转义。非法 pattern 返回 false；匹配是词法的，不先 `PathClean`。匹配单元
跟随 Fun 字符串单元，UTF-8 构建下非 ASCII 的 `?`/字符集按字节处理；非 ASCII
文件名建议用 `*`。

分段/二进制读写用 `fs.open`，返回按字节操作的文件对象：

```fun
var f = fs.open('data.bin', 'r+');
f.seek(16, 0);
var head = f.read(4);
f.write(bytes);
f.close();
```

模式为 `r`、`w`、`a`、`r+`、`w+`、`a+`（可带 `b` 后缀）；默认 `r`，
`a`/`a+` 的写入追加到末尾。方法为 `read(n)`、`write(data)`、
`seek(offset, whence)`、`tell()`、`eof()`、`flush()`、`close()`；
`whence` 可省略（默认 0 起），也可为 1 当前/2 末尾。`read` 返回字节串（字符值 0..255），
`write` 写每个字符的低字节。打开/I/O 失败抛异常，EOF 时 `read` 返回 `''`；
使用完必须显式 `close()`。读写切换遵循 C stdio：读→写先 `seek`；写→读可
`seek` 或 `flush`。64 位宿主上偏移为 64 位；大值需用算术构造
（如 `0xFFFFFFFF + 1`）。Windows 上 `fs.open` 需要 64 位构建；64 位窄字符构建
的路径使用当前 ANSI 代码页。

## 字节流与进程标准流

通用流辅助接受任何 reader/writer，不关闭句柄，并把 `''` 视为 EOF：

```fun
use 'io.fun';
var b = io.buffer('hello');
var text = io.readAll(b);        // 仅适合小数据
var out = io.buffer();
var f = fs.open('copy.bin', 'r');
var n = io.copy(out, f);         // 按 8192 字符分块
f.close();
io.writeString(out, 'done');
```

`io.buffer` 是内存 reader/writer（`read/write/text/length/reset`）；
`io.readAll` 是便捷入口，`io.copy` 才是流式复制。格式库和辅助函数接受
`io.buffer` 作为流，`fs.open` 句柄也可直接使用；格式 reader/writer 不关闭、
不 flush 底层 IO。

`io.scanner` 按 token 遍历任意 Reader，默认按行（`\n` 或 `\r\n`，最后一行可无
换行）。`scan()` 在 EOF 或出错时返回 false，`text()` 是当前 token，`err()`
报告 `token too long` 或 Reader 错误。`maxToken` 默认 64 KB，`delimiter`
可替换换行符：

```fun
use 'io.fun';
var sc = io.scanner(io.stdin());
while sc.scan() do ?. sc.text(); end do;
if sc.err() <> nil then raise sc.err(); end if;
```

自定义分隔符用 `io.scanner(r, [delimiter: ','])`；扫描器不关闭 Reader，并且
可能预读，不要和直接 `read()` 混用。

进程标准流沿用同一契约：

```fun
use 'io.fun';
var input = io.stdin();
var output = io.stdout();
var errors = io.stderr();

var chunk = input.read(4096);     // 可能短读；'' 表示 EOF
output.write('received ' & chunk.length() & 10.toChar());
errors.write('warning' & 10.toChar());
```

`io.stdin` 是 Reader，`io.stdout`/`io.stderr` 是 Writer；三者都不关闭、不 flush、
不转换换行，也不创建管道；`io.pipe` 单独创建管道，CLI stdin 仍是后续独立层。
进程 stdio 按字节处理字符串：UTF-16 Windows 构建中每个字符写成一个字节，
因此 ASCII 和二进制数据可原样往返；非 ASCII 文本需调用方先编码。Windows
console 的代码页/UTF-16 不做转换。进程 stdio 依赖 `getapi`，需要启用 FFI 的
构建；安全构建或无 FFI 构建中 `io.buffer` 仍可用，但读写进程 stdio 会报错。
Unix 上管道关闭时进程可能按惯例收到 SIGPIPE 并退出。不要在同一个 stdin 上
混用 `io.stdin()` 与内置 `line`/`char`/`all` 输入；输出顺序重要时也不要混用
`io.stdout()` 和 `?.`，它们使用独立的缓冲/FFI 路径。

## 管道

进程管道沿用同一套 reader/writer 契约：

```fun
use 'io.fun';
var p = io.pipe();
p.writer.write('hello');
p.writer.close();                  // reader 读完缓冲后看到 EOF
var text = io.readAll(p.reader);   // 'hello'
p.close();
```

`io.pipe()` 创建阻塞式 OS 管道；`p.reader`/`p.writer` 是 Reader/Writer，另有显式
`close()`，`p.close()` 关闭两端并丢弃未读数据。关闭 writer 后 reader 先读完缓冲数据
再返回 `''`；关闭 reader 后再读会报错，之后的写可能直接触发 SIGPIPE 终止进程
（不可捕获）。管道拥有自己的句柄，必须显式关闭；`io.readAll`/`io.copy` 不会替
调用方关闭。管道缓冲有限：单线程脚本先写入超过系统缓冲容量再读会死锁；v1 只适合
小数据，当前没有受支持的线程/进程句柄交接，大数据需要后续的流式/进程交接层。
管道为空且 writer 未关闭时，read（含 readAll/copy）会阻塞；没有超时/取消；
关闭 writer 才能让空读以 EOF 结束。`p.reader`/`p.writer` 不是线程安全的：
不要并发 read/write/close。`io.pipe` 需要启用 FFI 的构建，字节语义与进程 stdio 相同。

## 子进程

用 `process.run` 启动子进程：

```fun
use 'process.fun';

var r = process.run('git', ['status', '--short'], [timeout: 5000]);
if r.ok then
  ?. r.stdout;
else
  ?. r.stderr;
  ?. r.exitCode;
end if;
```

`process.run(name[, args[, opts]])` 直接执行命令，不经过 shell；尾随参数可省略，
没有参数时也可传 `nil` 或空列表。选项为 `stdin`（字符串，默认 `''`）、
`cwd`（空表示继承当前目录）、`timeout`（毫秒；`nil`/`0` 表示不超时）、
`output`（字节；`nil`/`0` 表示不限）、`tree`（布尔，默认 `false`，见下）。
返回对象包含 `ok`、`exitCode`、`signal`、`timedOut`、`outputExceeded`、
`tree`（树终止是否已生效）、`stdout`、`stderr`。
非 0 退出码是正常结果；无法启动才 raise。Unix 上被信号终止时
`exitCode` 为负信号值（例如 `-15`），同时给出信号编号；Windows 返回进程退出码，
`signal` 为 `nil`。stdout/stderr 分开捕获为原始字节，不做编码或换行转换。

调用会阻塞到子进程退出或超时。超时后终止子进程并等待，结果中
`timedOut = true`、`ok = false`。实现使用单线程 stdio 泵，避免 stdout/stderr
互相堵死；不创建语言级线程；交互式用法见下文的 `process.start`。设置
`tree: true` 可连后代一起终止：Unix 把子进程放进独立进程组并给该组发信号，
Windows 先挂起创建，加入带 `KILL_ON_JOB_CLOSE` 的 Job Object，再恢复运行。
默认 `false` 只终止直接子进程，终端 Ctrl-C 的投递行为保持不变。若宿主禁止嵌套
Job 分配，`tree` 为 `false`，此时只终止直接子进程。设置 `output` 后 stdout 与
stderr 共用同一字节预算，超限会终止直接子进程并置 `outputExceeded = true`、
`ok = false`。需要 shell 语法时显式调用
`sh -c` / `cmd /c`。`process.run` 需要启用 FFI
的构建。Windows 上 `process.run` 的 stdin 用临时文件承载（Unix 用管道），
`process.start` 则用命名管道。命令、参数、`cwd`
和临时路径经 UTF-8 转 UTF-16 后走宽字符 `CreateProcessW`/`CreateFileW`，
非 ASCII 值可以保留；32 位 Unicode/Delphi 仍需人工验证。
如果直接子进程退出后孙进程仍持有 stdout/stderr，v1 可能在短暂宽限期后停止读取，
迟到输出可能丢失。

可用 `process.start(name[, args[, opts]])` 拿到不等待退出的流式句柄；
`opts` 只接受 `stdin`（初始数据）、`cwd`、`tree`。方法为 `pid()`、
`write(s)`、`closeStdin()`、`read(n)`、`readErr(n)`、`poll(ms)`、
`wait(timeout)`、`kill([tree])`、`close()`。`write` 把字节排入 stdin
并写出管道当前能接收的部分；`poll(ms)` 先刷新 stdin，最多等 `ms` 毫秒，
返回 `[stdout, stderr, exited]` 三个布尔值，表示此刻缓冲里是否有数据。
`read`/`readErr` 非阻塞；无数据或已到 EOF 时返回 `''`，用 `poll().exited`
区分。`wait(timeout)` 关闭 stdin，读到退出或超时，返回与 `process.run`
相同结构的对象（含剩余 `stdout`/`stderr`）。`close()` 对仍在运行的子进程
发送 SIGKILL 并回收，可重复调用。句柄不是线程安全的。Windows 的 stdin
使用重叠命名管道，`write` 不会阻塞单线程泵；stdout/stderr 仍是匿名管道。

## TOML

TOML 文档沿用同一套 reader/writer 契约：

```fun
use 'toml.fun';
var f = fs.open('config.toml', 'r');
var doc = toml.reader(f).read();   // 第一次读取后返回 nil
f.close();

var out = io.buffer();
toml.writer(out).write(doc);
```

表是 set，数组是 list；日期时间、`inf` 和 `nan` 用 `TomlLiteral` 保留
`.kind` / `.text`，writer 可以还原 TOML 语法。reader 一次返回一份文档，
之后返回 `nil`；writer 写一份文档；二者都不关闭句柄。

## CSV

CSV 文件按行流式读写；reader/writer 只包装文件句柄，不负责关闭：

```fun
use 'csv.fun';
var f = fs.open('users.csv', 'r');
var r = csv.reader(f);
var row = r.read();          // EOF 时返回 nil
while row <> nil do
  ...
  row = r.read();
end do;
f.close();

var g = fs.open('out.csv', 'w');
var w = csv.writer(g);
w.write(['name', 'age']);
g.close();
```

字段都是字符串，列数默认严格。空行按“一个空字段的记录”处理，在多列文件中会因
列数不一致报错；传 `[skipEmptyLines: true]` 可跳过完全空行。writer 按需加引号，
行尾默认 `\n`，传 `[crlf: true]` 写 CRLF。reader 接受任何有 `read(n)` 的对象，
writer 接受任何有 `write(s)` 的对象。

## 归档 (lib-zip / lib-tar)

`lib-zip` 负责 zip 容器，`lib-tar` 负责 tar。压缩算法不在这里：DEFLATE 与
gzip 来自 `lib-zlib`。

```fun
use 'lib-zip.fun';
var z = ZipOpenFile('assets.zip');
?. z.names();
var text = z.read('readme.txt');
z.extract('out', [overwrite: true]);

var w = ZipWriter([level: 6]);   // 默认 0 = STORE
w.add('readme.txt', 'hello');
w.addFile('data.bin', 'data.bin');
w.addDir('logs');
w.save('bundle.zip');

use 'lib-tar.fun';
use 'lib-zlib.fun';
var t = TarOpenFile('dist.tar');
t.extract('out', [links: false]);
var tw = TarWriter();
tw.add('readme.txt', 'hello');
tw.addDir('logs');
tw.addSymlink('latest', 'readme.txt');
tw.save('bundle.tar');

var tgz = TarOpenGz(gzip(tw.close()));
```

`ZipWriter` 默认 STORE，`fun-pack` 使用同一默认值，因此打包产物逐字节不变。
解包把归档当作不可信输入：绝对路径、盘符、反斜杠、`..` 段都会拒绝，
目标已存在时默认报错，`overwrite: true` 才会覆盖。`lib-zip` 还会拒绝空段和
`.` 段，`lib-tar` 则把这两类段折叠掉，因为 GNU tar 打包时经常写入前导 `./`。
zip 支持读取 ZIP64，写入限制在 4 GiB 与 65535 条目内；不支持 zip 加密、7z/rar。
tar 读取 ustar、GNU 长文件名和 pax `path`/`linkpath`；符号链接与硬链接只在
Unix 上创建，Windows 会报错而不是静默降级。

## JSON Schema

数据可以按 JSON Schema 校验。schema 默认用 FD 写，也接受 JSON 文本或已解析的对象：

```fun
use 'jsonschema.fun';

var schema = 'user.schema.fd'.load();
var r = JsonSchema.check(data, schema);
if not r.ok then
  ?. r.first.path & ': ' & r.first.message;
end if;
```

错误路径是 JSON Pointer（`/user/name`、`/tags/0`）。文本数据可以直接先解析再校验：
`JsonSchema.checkJson(text, schema)` / `JsonSchema.checkFd(text, schema)`，
布尔快捷方式是 `validJson` / `validFd`；解析失败会作为普通结果返回，关键字为
`parse`。

v0.x 支持 `type`（含类型列表）、`properties` / `required` /
`additionalProperties`、`items`（单 schema 或元组）/ `additionalItems` /
`minItems` / `maxItems` / `uniqueItems`、数值上下界、`minLength` / `maxLength`
（按 Unicode 码点计数）、`pattern` / `patternProperties` / `propertyNames`、
`enum`、`const`、`allOf` / `anyOf` / `oneOf` / `not`、同文档 `$ref` 与
`$defs` / `definitions`，以及 `format` 的 `email`、`date`、`time`、
`date-time`、`uri`、`uri-reference`、`uuid`、`ipv4`、`hostname`、`regex`。
外部 `$ref`、`dependencies`、`if` / `then` / `else` 和 `contains` 暂未支持。

## C 声明与结构体

`lib-cwinapi` 与 `lib-cstruct` 可以把 C 声明直接变成 Fun 对象。

`CWin32API(dll, prototype, defaults)` 解析函数原型，并用命名参数调用：

```fun
use 'lib-cwinapi.fun';

var msgBox = CWin32API('user32.dll',
  'int MessageBoxA(HWND hWnd, LPCSTR lpText, LPCSTR lpCaption, UINT uType);');
msgBox.args.lpText = 'Hello';
msgBox.call([lpCaption: 'Fun', uType: 0]);
```

`CStruct(decl, init)` 解析 `struct Name { ... }` 声明，计算字段偏移与对齐，
返回布局兼容的缓冲区：

```fun
use 'lib-cstruct.fun';

var point = CStruct('struct Point { int x; int y; };', [x: 3, y: 4]);
?. point.@totalSize;    // 8
?. point.@toPtr() != 0; // true
```

支持的字段包括整数/char 类型、数组、字符串指针与定长字符串、结构体指针和
回调字段。解析器刻意保持精简：只处理直接的 `struct Name { ... }` 声明，不处理
C 预处理器或多文件头文件。指针宽度字段沿用 `lib-cwinapi` 的 32 位 Win32 布局；
指针较多的 64 位 API 建议用带 `p` 的显式 `getapi` 签名。

## JIT 与机器码

`NewJit(code, args, names, name)` 把 `#!C`/`#!c` 交给内置 Tiny C 编译器
（`name` 选择 C 符号），其余交给宿主汇编后端：x86_64/i386 用 `AssemblyPro`，
aarch64（macOS/Linux）用 `AssemblyA64`。`#!asm` 只在匹配的 CPU 上执行，其他
宿主明确报错而不是回退。可执行文件旁有 libtcc 时，`ccompile` 在 Windows x64、
Linux x64/aarch64 和 macOS x64/arm64 均可用；缺少库时首次调用报错。汇编语法
与 ABI 见 `fun/lib/lib-jit.fun`、`lib-asm-pro.fun`、`lib-asm-a64.fun`。

## 平台拆分惯例

> Windows 实现保留原名，Unix 后端为 `<name>-unx.fun`（Linux + macOS），
> 旧的 `<name>-lnx.fun` 名字保留为它之上的薄包装；两者共用的逻辑放在
> `<name>-base.fun`（不计入上面的模块数）。只在 Linux 成立的后端（如读 `/proc` 的
> `lib-proc`）继续用 `<name>-lnx`。例如 `lib-os` / `lib-os-unx`（+ `lib-os-lnx`），
> 以及 `lib-unicode-base` + `lib-unicode` / `lib-unicode-unx`。
> 用 `use` 时也可以直接写中性名：会按平台探测变体（macOS `-darwin`→`-unx`，Linux `-lnx`→`-unx`，变体存在才替换）。
