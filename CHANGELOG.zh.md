# 更新日志

本项目采用 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.0.0/) 风格记录主要变更，并遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

**English**: [CHANGELOG.md](CHANGELOG.md) · **简体中文**（本文件）

## [Unreleased]

- `process.start` 现在支持 Windows。stdin 改用重叠命名管道
  （`PIPE_ACCESS_OUTBOUND | FILE_FLAG_OVERLAPPED`）：子进程继承读端，句柄持有
  写端，`write`/`closeStdin` 把字节排队，未完成的写经 `GetOverlappedResult`
  推进，不会阻塞单线程泵。stdout/stderr 仍是匿名管道，
  `poll`/`read`/`readErr`/`wait`/`kill` 与 Unix 句柄语义一致。
  `process.run` 的 stdin 仍用临时文件。

- `lib-zip` 新增公共 zip 容器层：读取中央目录、STORE 与 DEFLATE 条目、
  CRC32 校验、安全解包、ZIP64 读取，以及 STORE/DEFLATE 写入器。解包拒绝
  绝对路径、盘符、反斜杠、`.`/`..` 段，目标已存在时默认报错，
  `overwrite: true` 才会覆盖。`fun-pack` 改用该写入器，默认选项下打包
  产物保持逐字节不变。

- `lib-tar` 新增 ustar 读写、GNU 长文件名/长链接名记录、pax
  `path`/`linkpath`、校验和验证、安全解包，以及 Unix 上的符号链接与硬链接
  创建。`.tar.gz` 用 `gzip(tarBytes)` 加 `TarOpen` 组合。

- `lib-zlib` 新增 `gzip(s)` 与 `gunzip(s)`：`gzip` 写 RFC 1952 封装
  （windowBits 31），`gunzip` 自动识别 gzip 或 zlib（windowBits 47）。

## [9.5.10] - 2026-12-20

- `lib-icmp` 通过 `lib-icmp-unx.fun` 支持 Linux 与 macOS：`ping(ip, timeout)`
  优先使用无特权的 ICMP datagram socket，不可用时回退到 raw socket。回包按
  identifier 与 sequence 匹配并剥离 IPv4 头，`Status`、`IP`、`Time`、`Size`、
  `Data` 与 Windows 版同形。超时返回状态 11010（`IP_REQ_TIMED_OUT`）；
  没有 socket 权限时返回空对象。

- `UUID7()` 现在按 RFC 9562 第 6.2 节 Method 1 生成单调递增的值：12 位的
  `rand_a` 字段作为计数器，每到新的毫秒从 CSPRNG 重新播种，同一毫秒内
  逐次加一，因此同一毫秒创建的 UUID 按创建顺序排序。计数溢出时时间戳
  前移一毫秒并重新播种；墙钟回拨时沿用上一次的时间戳并继续递增计数。
  状态属于当前解释器，worker 和进程各自维护独立计数器。`UUID7(unixMs)`
  仍按给定时间戳原样生成，`rand_a` 保持随机，因此固定或导入的值不会被
  改写。

- `cron` 支持按任务时区调度。`CronScheduler([timezone: ...])` 设置新任务的默认
  时区，`addJob(..., [timezone: ...])` 按任务覆盖。优先级为：任务选项、调度器
  默认值、进程本地时区。cron 字段按任务时区的墙钟匹配，并通过 lib-datetime
  解析：春季 gap 向后顺移，秋季 overlap 取较早的瞬间，重复的小时只跑一次。
  调度总是选择严格晚于当前时刻的下一个瞬间，包括在重复小时内启动的情况。
  到期时间是绝对时刻，只和单调时钟比较，DST 不再让任务早/晚一小时。POSIX
  上命名时区读取宿主 tzdata，Windows 只支持 `UTC`、`local` 和固定偏移。
  `jobs()` 会返回解析后的 `timezone`，`every` 仍是单调递增的固定间隔。

- `datetime.parse` 现在接受 RFC 9557（IXDTF）后缀，例如
  `2026-07-01T12:00:00+08:00[Asia/Shanghai]`，并新增 `timezone` 和 `offset`
  选项。墙钟时间按 RFC 5545 / Temporal 的 `compatible` 规则解析：overlap
  取较早的瞬间，gap 向后顺移；也可以用
  `disambiguation: earlier | later | reject`。`datetime.fromParts` 支持用字段
  构造，`add` 的日历单位在目标时区解析，小时/分钟/秒仍按精确时长处理；
  `zoneOffsetSeconds` 暴露 TZif 的秒级偏移。接受 RFC 9636 TZif v1 到 v4，
  闰秒记录忽略。

- `lib-datetime` 新增带 UTC 和偏移的 `datetime` 对象。`lib-time` 保持不变，
  只保留原有的内置库和辅助函数。`datetime.parse` 接受
  ISO 8601 / RFC 3339 日期时间、小数秒和 `Z` / `+08:00` / `-0530` 偏移；
  `datetime.format` 支持常用的 Delphi 记号，另加 `zzz`（毫秒）和 `ooo`
  （偏移）；`iso`、`add`、`diff`、`unix`、`fromUnix` 和 `zoneOffset`
  覆盖常用换算和运算。支持固定偏移、`local` 和 IANA 命名时区。命名时区
  读取宿主 TZif 时区库，Fun 本身不内置也不更新 tzdata；Windows 和 safe
  构建保留固定偏移与 `local`。POSIX 上 `local` 现在按目标时刻调用宿主
  `localtime`，当前时段之外的 DST 也能正确处理。

- `fun pack` 现在为每个 payload 条目写入真实 CRC32，不再是全零占位。自带
  运行时在解包时逐条校验，损坏的归档会被拒绝；标准 zip 工具也能检查
  payload，不再报警告。旧版本打出的包 CRC 为 0，按“未记录”处理，仍然
  可以正常加载。

- `http-server` 新增 WebSocket 路由。`app.ws(path, handler)` 使用与普通路由
  相同的 `:name` 与 `*` 匹配；处理器在核心完成 RFC 6455 握手后拿到连接，
  可使用 `send`、`sendBinary`、`ping`、`pong`、`close`、`header`、`query`、
  `param`，以及 `onOpen`/`onText`/`onBinary`/`onPing`/`onPong`/`onClose`
  回调。收到 ping 自动回 pong，close 回显状态码，分片消息在交付前重组；
  `maxPayload`（默认 1 MiB）超限以 1009 关闭。未知路径在升级前返回 404。
  `HttpBase` 增加可选的 `onWsUpgrade`/`onWsOpen`/`onWsClose` 钩子，未设置时
  现有 `Server.HTTP` 行为不变。

- `http-server` 现在按 HTTP/1.1 规则处理 body 与响应元数据。`HEAD` 复用匹配
  的 `GET` 路由，返回相同的 `Content-Length` 但不发送 body；`204`、`304`
  和 `1xx` 不发送 body 与 `Content-Length`，`205` 发送
  `Content-Length: 0`。调用方设置的 `Content-Length`/`Transfer-Encoding`
  会被丢弃，响应不会出现重复 framing。header 名按 RFC token 字符校验并
  大小写不敏感，header 值拒绝控制字符；处理器抛错时返回通用 500，不再把
  异常文本发给客户端。请求中冲突的 `Content-Length` 和不支持的
  `Transfer-Encoding` 返回 400 并关闭连接。状态表补齐常用 2xx/3xx/4xx/5xx，
  `res.json` 改为不带 charset 参数的 `application/json`。

- `http-server` 新增表示格式层与内容协商。`res.reply(name, value, opts)` 与
  `res.json`、`res.xml`、`res.fd`、`res.form`、`res.binary` 共用一张媒体
  类型与编码表；`req.accepts(names)` 与 `res.negotiate(req, offers)` 解析
  `Accept` 的 q 值与通配符，匹配失败时返回 406 并补 `Vary: Accept`。
  `res.file` 支持 ETag、条件 `GET`、单段 `Range`（206/416）、
  `Content-Disposition` 与缓存选项。`res.sse()` 写出 `text/event-stream`
  并返回写入器，可发送事件、JSON、注释并关闭。静态文件 MIME 表与响应格式
  共用，覆盖常见 Web、字体、图片与媒体扩展名。

- `lib-asm-a64` 新增第三批指令：32x32→64 的长乘法（`smaddl`、`umaddl`、
  `smsubl`、`umsubl`、`smull`、`umull`、`smnegl`、`umnegl`）、独占对访问
  （`ldxp`、`ldaxp`、`stxp`、`stlxp`，状态寄存器为 W）、`dmb`/`dsb`/`isb`
  （符号或数值选项）、`bfc`、带符号扩展的成对加载 `ldpsw`，以及
  `brk`/`hlt`/`svc`。指令表已重新生成，Apple `as`/`otool` 差分在 Apple
  Silicon 上覆盖 350 条、0 mismatch；编码器快照与本体统计同步更新。
  `uxtw x,w` 仍暂缓，因为 Apple 与 GNU 汇编器会选择不同但等价的编码。

## [9.5.9] - 2026-12-06

- `process.start` 在 Unix 上提供流式 stdio 句柄：`pid`、`write`、
  `closeStdin`、非阻塞 `read`/`readErr`、`poll(ms)`、`wait(timeout)`、
  `kill`、`close`，Fun 进程可以边跑边驱动交互式子进程，而不是像
  `process.run` 那样一次性缓冲输入输出。`wait` 返回与 `process.run` 相同
  结构；`close` 会回收仍在运行的子进程。Windows 因 stdin 仍是临时文件，
  暂不支持该接口，ROADMAP S-09 的 Windows 部分保持 OPEN。

- Windows `process.run` 改用宽字符进程与文件 API。`CreateProcessW`、
  `CreateFileW`、`GetTempPathW`、`GetTempFileNameW`、`DeleteFileW` 接收由
  Fun 字符串转换出的 UTF-16LE，`cwd` 和临时路径同样转换，非 ASCII 命令行与
  路径不再依赖当前 ANSI 代码页；参数转义规则不变。stdin 临时文件保持不变。
  该改动仍以 Windows CI 为验收。

- `lib-jsbox` 在 Linux 可经 bubblewrap 运行 worker。新增 `isolation` 选项，
  默认 `auto`：worker 获得独立网络、PID、IPC、UTS、cgroup 命名空间和只读根
  （`--unshare-all --ro-bind / /`）；bubblewrap 或用户命名空间不可用时，每个
  Fun 进程只回退一次到普通子进程。结果通过 `sandbox.isolation`（`bwrap` 或
  `none`）和 `sandbox.isolation_error` 报告实际模式。`isolation: 'bwrap'`
  失败即报错，`none` 关闭该层，`FUN_JSBOX_BWRAP` / `FUN_JSBOX_ISOLATION`
  可覆盖发现逻辑。ROADMAP S-10 的 bubblewrap 部分关闭；nsjail 仍待做。

- CI 在每个 PR 上运行 aarch64 编码器差分：`linux-x64-modern` 安装 GNU
  `binutils-aarch64-linux-gnu`，用 `aarch64-linux-gnu-as`/`objdump` 汇编；
  `macos-arm64` 使用 Apple `as -arch arm64` 与 `otool -t`。两边都强制
  `A64_BACKEND`，缺工具链即失败而不是 SKIP；任何字节不一致或期望外的汇编器
  拒收都会让回归门禁变红。步骤复用各矩阵项已有的 `funcmd`，不新增 job、
  checkout 或构建。

- `process.run` 新增 `tree: true`：超时或输出超限时终止整棵进程树。Unix 把子
  进程放进独立进程组并给该组发信号；Windows 先挂起创建，加入带
  `KILL_ON_JOB_CLOSE` 的 Job Object，再恢复运行，后代无法在挂接前逃逸。默认
  `false` 仍只终止直接子进程，终端 Ctrl-C 的投递行为不变。本体 `fun_run`
  工具已启用。

- `fun-jsbox` 新增有界的 `log(...)` 诊断通道：日志文本放在响应 `logs` 字段
  （不写 worker 的 stdout），由 `limits.logs_bytes` 限制（默认 8 KiB，0 表示
  关闭），超出时 `logs_truncated` 为 true。`lib-jsbox` 接受 `logs` 选项并返回
  这两个字段，agent 可以查看中间值而不必把它们塞进返回值。

- `lib-jsbox` 不再丢大整数精度：超出 ±(2^53-1) 的 Fun `Int64` 以十进制字符串
  传给 JavaScript，JS 的 `BigInt` 结果也以十进制字符串返回。值保持精确，只有
  类型改变。D-04 在 jsbox 边界关闭；core 的 FD/JSON 仍按宿主数字类型。

- `lib-mcp` 在调用 handler 前按 `inputSchema` 校验 tool 参数：不合法时返回
  `isError` 结果，文本给出第一个 path/keyword/message，并带
  `structuredContent.errors` 列表，方便 agent 重试；`McpServer.validateArgs
  = false` 可关闭校验。文本 schema 在 `addTool` 时解析一次。`addTool` 还接受
  可选的 annotations map（`readOnlyHint` 等），由 `tools/list` 原样传出；
  可选的 `outputSchema` 会把 handler 返回值校验后作为 `structuredContent`
  返回。

- `package.fun` 依赖支持最低版本：`version: '>=v1.2.3'`。`fun package tidy`
  会解析到满足条件的最高 git tag，并把该 tag 和固定的 commit 写入 `resolved`
  段，因此 `fun run` 与 `fun pack` 仍然可复现、可离线。不带前缀的版本仍是精确
  的 tag、分支或 commit。多个依赖方声明不同最低版本时取较高者；精确版本必须
  满足旁边的限制。`fun package add` 的 `--version` 也接受同样写法。缓存键现在
  会去掉结尾的斜杠，这类来源可以复用已有克隆。

- `lib-jit` 按 host CPU 选择汇编后端：`#!asm` 在 macOS/Linux aarch64 上走
  `AssemblyA64`，在 x86_64/i386 上走 `AssemblyPro`，`#!C` 仍走 TCC。`lib-tcc`
  的模块头改为与既有的 macOS x64/arm64 支持一致；`lib-jit-test` 在 macOS
  x64/arm64 与 Linux arm64 上运行。aarch64 的 `<name>` 回调改为按正确字节序
  编码地址，Linux 按 `__clear_cache(begin, end)` 约定传参，汇编结果的 `.call`
  转发参数。

- aarch64 编码器新增本机差分校验：`fun/test/tools/asm-a64-diff.sh` 在 macOS
  上优先使用 Apple `as`/`otool`，Linux 保留 GNU 交叉工具链（默认工具名修正为
  `aarch64-linux-gnu-*`），比较整段指令序列，并把编码器的内存序字节与汇编器
  的字序统一后再比对。只允许 3 条已记录的多指令 `mov` 伪指令被汇编器拒收；
  期望外拒收、空输出、全拒收都会失败。现有用例在 Apple as 与 GNU binutils
  2.42 下结果一致。

- aarch64 后端补上第一批整数指令：`mul`/`madd`/`msub`/`mneg`/`smulh`/
  `umulh`/`sdiv`/`udiv`，寄存器与立即数 `lsl`/`lsr`/`asr`/`ror`，
  `cbz`/`cbnz`，`bic`/`orn`/`eon`，以及 `sxtb`/`sxth`/`sxtw`/`uxtb`/`uxth`。
  立即数移位走 UBFM/SBFM/EXTR 别名，`cbz`/`cbnz` 复用标签 fixup；
  新形态已经与 Apple as 和 GNU binutils 2.42 逐字节比对。

- aarch64 后端补上第二批整数指令：位域别名
  `ubfx`/`sbfx`/`bfi`/`bfxil`/`ubfiz`/`sbfiz`，测试位跳转 `tbz`/`tbnz`，
  非对齐访存（`ldur`/`stur` 系列），独占与有序访问
  （`ldxr`/`ldaxr`/`stxr`/`stlxr`/`ldar`/`stlr`），单源操作
  （`clz`/`rbit`/`rev`/`rev16`/`rev32`），条件选择别名与显式形式，以及
  `ccmp`/`ccmn`。位域立即数按寄存器宽度计算，`tbz`/`tbnz` 复用标签 fixup；
  新形态已经与 Apple as 和 GNU binutils 2.42 逐字节比对。

## [9.5.8] - 2026-11-29

- 新增 `smtp`：发信客户端。`smtp.open(host, port, opts)` 建立会话（EHLO、经
  `tls` 模块的 STARTTLS 升级、按服务端通告选择 AUTH PLAIN/LOGIN），
  `session.send(from, tos, msg)` 投递信封与 DATA，`smtp.message(opts)` 以纯函数
  构造 RFC 5322/MIME 消息——CRLF 行尾、RFC 2047 编码词、base64 正文与附件。
  端口 465 即隐式 TLS；失败按阶段报错。协议与 MIME 在 Fun 层实现，传输加密用
  宿主 TLS 库；Windows 暂无后端。

- 新增 `tls`：在宿主 TLS 库之上提供客户端流，`tls.connect(host, port, opts)`
  用于新建连接，`tls.wrap(fd, opts)` 用于 STARTTLS 原地升级；默认校验证书链与
  主机名，DNS 名称会发送 SNI，流满足 `io.Reader`/`io.Writer` 契约。fun 仍不
  自带密码学实现：Linux/macOS 使用系统 libssl，Windows 暂无后端。

- `uuid` 新增 `UUID7([unixMs])`，生成 RFC 9562 version 7 UUID：前 48 位是大端序
  的 Unix 毫秒时间戳，因此生成值大致按时间有序；剩余 74 位与 `UUID()` 同源，
  来自操作系统的 CSPRNG。`unixMs` 省略时取宿主墙钟，必须是 `0 .. 2^48 - 1`
  的整数；同一毫秒内生成值的顺序仍然随机，不带毫秒计数器。

- `lib-path` 新增 `PathMatch()`，支持 `*`、`?`、字符集和 POSIX 转义；不访问
  文件系统，也不依赖正则引擎。

- `lib-url` 新增 `UrlParse()` 与 `UrlBuild()`，支持绝对/相对 URL、userinfo、
  端口、IPv6、原始 query/fragment 保留，以及 `file:///` 这类空 authority URL。

- `CronScheduler.jobs()` 现在包含 per-job `stats` 子 map：`lastRunAt`、
  `lastSuccessAt`、`errors`、`lastErrorMessage`。没有 `onError` 时统计仍会更新；
  成功后清空 `lastErrorMessage` 并更新 `lastSuccessAt`，`onError` 收到的是
  更新后的快照。

- linux-x64 发布产物改为在 manylinux2014 容器（CentOS 7，glibc 2.17）中构建，
  不再直接用 Ubuntu 24.04 runner。旧构建继承了 GLIBC_2.34 地板，把麒麟 V10 /
  统信 UOS 20 等 glibc 2.28~2.31 的国产系统挡在门外；容器构建把地板降到
  2.17。Ubuntu 构建仍保留为 `linux-x64-modern`。

- 当第三方源码存在时，PCRE 与 libffi 改为静态链入，libtcc 也在同一容器内重建，
  因此 linux-x64 产物运行时不再需要 `libpcre.so.1`、`libffi.so.8` 或更新版本的
  libtcc。`src/prj/fun/check-linux-floor.sh` 会报告二进制需要的最高 `GLIBC_*`
  符号版本，超过 2.17 或出现意外共享库时 CI 直接失败。实测地板与 `DT_NEEDED`
  清单也会写入 `capabilities.json` 和发布说明。

- manylinux 构建现在会安装 FPC 的 `utils-fpcmkcfg` 包，并把 `ppc*` 编译器
  链接进 `bin/`，干净 CentOS 7 容器才能生成 `fpc.cfg` 并运行编译器。下载会
  先探测 `--retry-all-errors`，不再假定 curl 足够新；`FPC_ARCH` 选择容器原生
  的编译器归档。

- linux-arm64 也改为在 glibc 2.28（manylinux_2_28）容器中构建，麒麟 V10 /
  统信 UOS 20 的 ARM 机器可直接运行发布产物；Ubuntu 24.04 的 arm64 构建
  保留为 `linux-arm64-modern`。

- `getapi` 在 musl 上可用：请求的 C 库在本机没有对应共享对象时（musl 没有
  `libc.so.6`，只有 `libc.musl-<cpu>.so.1`），已知的
  libc/libm/libdl/libpthread/librt 别名会改从进程自身解析。裸库名也会依次探测
  发行版实际提供的带版本 soname（`libz` 能找到 `libz.so.1`）；已经带
  `.so`/`.so.N` 后缀的名字会先归一化再探测，不会拼出 `libz.so.so`。未知库仍然
  报错，不会静默借用别的同名符号；只有精确的 `.so`/`.so.N` 后缀才算 libc 别名
  （`libc.something` 不再被当成 `libc.so`）。于是 LoongArch64/riscv64 的 musl
  产物无需兼容符号链接即可使用 `io`、`process`、`lib-asm*`、`lib-proc` 与 FFI 套件。

- Unix 的 `getapi`/`@toCallback` 中 `'w'` 现在是真正的宽字符串类型：Fun 的
  UTF-8 文本会转换成 NUL 结尾的 UCS-4 缓冲区并在返回时转回（Linux/macOS 上
  `wchar_t` 为 4 字节），不再把 `char*` 当作宽字符指针交给 C。`'r'` 原始字符串
  类型在 Unix 上也与 Windows 一样等同于 `'s'`。

- `lib-worker` 新增常驻 worker 池：`WorkerPool(file, size)`、按任务指定入口的
  `submit(entry, payload)`、带 `join`/`result`/`error`/`alive`/`cancel` 的任务
  句柄，以及 `poolMap`/`poolRun` 辅助函数。每个槽位只解析一次模块，成功任务
  之间保留模块全局量，任务失败或被取消后重建环境。池大小即并发上限。

- worker 与池任务支持协作式取消：`Worker.cancel()` 与 `task.cancel()` 在下一个
  循环迭代、Fun 调用或 `Channel.recv` 处停止，任务以 `worker cancelled` 结束；
  `ECancelled` 会绕过脚本 `try/except`（`finally` 仍执行）。取消是协作式的，
  阻塞中的原生调用无法被打断。

- `lib-worker-test` 从 49 项扩到 72 项，覆盖两种取消路径、取消不可被脚本捕获、
  槽位常驻全局量、取消后的槽位复用，以及向已关闭的池提交任务。

- `fun-mt` 现在也支持 linux-loongarch64 与 linux-riscv64：
  `FUN_THREADS=1 FULL=1` 会加上 `-dFunThreads -dUseCThreads` 并输出
  `*-musl-mt`。两个架构在 qemu-user 下跑 `lib-worker-test` 均为 72/72，
  预发布 CI 会构建、测试并打包 `fun/funcmd-mt`。

- Linux 构建脚本现在同时查找 `/usr/lib64`（Fedora/RHEL）与 `/usr/lib` 下的
  FPC 内置 libffi 单元，`getapi()` 会自动启用，不再静默退化成无 FFI 构建。

## [9.5.7] - 2026-11-22

- opt-in 的 worker 构建（`funcmd-mt`，`FUN_THREADS=1`）从仅 Linux x64 扩展到
  Linux x64/arm64、macOS x64/arm64 与 Windows x64。`make-macos.sh` 与
  `make-darwin.sh` 走 Unix 的 `-dUseCThreads`；`make-win64.bat` 使用原生线程
  驱动与系统堆，只需 `-dFunThreads`。CI 在每个 MT 平台构建并运行
  `lib-worker-test`，发布包在二进制存在时附带 `fun-mt`（Windows 为
  `fun-mt.exe`）。`package.py` 同时修正了 Windows stage 的文件名，win-x64
  包不会再静默丢掉 worker 二进制。

- Windows CI 不再把缺少可选的 `zlib.dll` 当成回归：DLL 无法加载时
  `lib-zlib` 保持静默，便携测试集先探测 zlib 并跳过依赖它的两个汇编表测试；
  win64 运行时 DLL 缓存改为按固定的第三方构建脚本计算键，而不再随每次
  `src/` 变更失效，成功构建后可在后续提交中复用，无需每次重新下载。

- `funcmd-mt` 现在会串行化共享的 PCRE 已编译模式缓存、引用计数和 JIT 升级，
  多个 worker 并发执行正则时不再竞争。直接 `Worker(...)` 构造也会报告
  需要 `funcmd-mt`，而不是以 `.start not found` 失败；`lib-os-lnx` 测试现在
  接受 `funcmd-mt` 这个二进制名。

- `lib-worker` 新增按名字共享的 FIFO **通道**（`Channel(name)`，含 `send`、
  `recv(timeout)`、`tryRecv`、`close`、`closed`、`count`）和主线程完成回调
  （`Worker.onDone`、`workerTick`、`workerPending`、`workerWaitAll`）。通道在
  进出时复制字符串/FD，因此不同线程上的生产者与消费者不会共享 Fun 对象。
  `Shared` 还新增 `del(key)`、`clear()` 与 `keyAt(i)`，`workerMapLimit` 以固定
  并发数执行 map；`workerAttach` 把完成回调接到带 `onTick` 钩子的事件循环，
  `lib-winsock-base` 的 `Scheduler` 已提供该钩子。Linux x64 发布包还把 worker
  二进制作为 `fun/fun-mt` 附带。仅 `funcmd-mt` 支持。

- Windows arm64 **还不是发布目标**。FPC 3.2.2 没有 win64/aarch64 目标；
  支持该目标的 FPC 3.3.1（主线）目前生成的二进制在真机 Windows ARM64 上会以
  `0xC0000005` 崩溃（连它自己的编译器也一样）。裸 `writeln('hello')` 在
  `-O-`、`-O1`、`-O2` 下都能复现（上游 #42048/#42091），问题在 FPC 而非
  Fun。新增 `src/prj/fun/make-win-arm64.sh` 与 `src/prj/fun/win-arm64/clang`，
  以及手动 `winarm64.yml` bring-up 工装：Linux 交叉构建、`windows-11-arm`
  测试，不发布任何产物；nightly 不包含 win-arm64 资产。

- Linux riscv64 现在是仅预发布目标。`riscv64.yml` 在 main 推送时交叉构建
  完整的 musl 解释器，`run-riscv64-qemu.sh` 在 qemu-user 下运行 Linux 回归
  套件，nightly 预发布附带 `fun-stage-linux-riscv64`。该构建包含 regex、FFI、
  `-lnx` 后端和 `lib-asm-riscv64`；目标平台暂不支持 TinyCC。

- 新增 `lib-asm-riscv64.fun`：RISC-V 64 的手写 `#!asm` 后端。基于 GNU binutils
  指令表生成编码表，覆盖 RV64I 基础集以及 M（乘除）、Zicsr、Zifencei；支持
  B/J 型分支的标签解析，并展开 `li`/`mv`/`nop`/`ret`/`j`/`jr` 和零比较分支别名。
  暂不支持 C、F/D、向量与原子扩展。JIT 调用在 riscv64 真机和 qemu-user 下都可用
  （`__clear_cache` 负责 `fence.i`）。

- qemu 回归运行器保留目标平台的 `libffitest`，不再让
  `run-linux-regression.sh` 用宿主构建覆盖它；FFI 测试现在测试交叉构建本身，
  而不是因加载失败而报错。

- riscv64 上的 `@toCallback` 闭包恢复正常。libffi 的 riscv64 `ffi_cif` 比
  FPC 自带绑定多两个尾部字段，`ffi_prep_cif` 会越界写入并破坏闭包的参数类型
  数组；FFI 路径现在为 libffi 提供带余量的 `ffi_cif` 缓冲区。

- `CronScheduler` 的任务现在有实例内唯一 id：`addJob`/`every` 返回 id，
  `removeJob(id)` 删除任务，`jobs()` 返回任务快照。id 从 1 开始，删除后不复用。
  回调里新增的任务下一 tick 生效，回调里删除的任务本 tick 后续不再触发。
  批量清空用 `for j in s.jobs() do s.removeJob(j['id']); end do`。

- `CronScheduler` 接受 `[onError: (job, err) { ... }]`，回调异常时以任务快照和
  `runtime.lastError()` 上报。未配置时异常仍被隔离且静默。

- cron 改为按下次执行时间调度，不再每 50ms 轮询：`nextRun(id)` 返回下次执行
  时间，`run()` 睡到最近任务（上限 1s）。错过触发只执行一次，下一次从醒来的
  时间重新计算。

- cron 任务改为按下次执行时间排序的最小堆 + id 映射；空闲唤醒只看最近到期
  任务，不再遍历全部任务。

- cron 调度改为通过实例内部的时钟端口读取墙钟、单调时钟和睡眠。默认行为
  不变；测试现在可以确定性地覆盖墙钟重投影、回拨、长回调和错过触发。

- `CronScheduler` 新增 `tick()` 和 `nextWaitMs(maxMs)`，用于单线程服务中的
  协作驱动。`tick()` 执行一次不 sleep 的调度 pass 并返回触发数；`nextWaitMs()`
  返回下一次 poll 的等待上限。这样 cron 可以和 `HttpServer.runOnce()` 或自定义
  poll 循环共用线程，而不再需要独立的阻塞循环；回调仍同步执行，慢回调会阻塞
  共享线程。`run()` 仍保持原有阻塞行为。

## [9.5.6] - 2026-11-15

- 默认构建的运行时错误现在会带调用点 traceback（不再需要
  `-dFunTraceback` 开关）。每帧记录调用方源码行和被调函数，使用固定 32 帧
  环。新增 `fun/lib/runtime.fun`，提供 `source()`、`stack()`、`lastError()`
  与 `root()`；logging 自动填充 `LogRecord.source`（文本默认显示短路径，
  `sourcePath` 可选 short/full/base），`fun test` 在断言失败时输出用户测试
  文件行号。`lib-path.fun` 新增 `PathRel()`。

- 新增 `fun/lib/cron.fun`：Vixie/POSIX 5 字段 cron 表达式、可选的
  秒优先 6 字段表达式（`withSeconds: true`）、固定间隔任务，以及阻塞式
  单线程 run/stop 循环。调度器是显式的 `CronScheduler` 实例，各自持有任务和
  run/stop 状态；不存在进程级全局调度器。Quartz/AWS 扩展（`?`、`L`、
  `W`、`#`、年字段）直接拒绝，不做猜测。

- Linux LoongArch64（龙芯）构建现在作为 **nightly 预发布**资产发布。新增
  独立的 `loongarch` 工作流，用 FPC 主线快照与 Alpine musl sysroot 交叉
  构建解释器、跑 qemu 回归并上传 stage；在 FPC 提供稳定 loongarch64 后端
  之前，正式版有意不包含该目标。该构建含正则、FFI 与原生汇编后端，但没有
  TinyCC。
- 机器码（asm）能力现在实测而非假定：`release/probe.sh` 对每个 POSIX 产物都用
  目标自身的后端 JIT 一个单行叶函数。龙芯的 Alpine sysroot 现在随带
  `libgcc_s`（提供 `__clear_cache`），因此 qemu 回归会真正执行
  `lib-asm-loongarch64` 的 live 调用，`capabilities.json` 报告 `asm: true`；
  TinyCC 仍不可用。README、包内说明与能力矩阵已同步更正。
- `fun package tidy` 现在会自愈“目录存在但不是可用 git 仓库”的依赖缓存：
  缓存的 checkout 无法读出 `HEAD` 时（Windows 上克隆目录移动被打断时出现过），
  删除该条目并重新克隆，而不是以 `git cat-file -p HEAD failed` 失败。

## [9.5.5] - 2026-11-08

- 新增 `fun/lib/lib-hmac.fun`（`HmacSha1`、`HmacSha1Hex`）与
  `fun/lib/lib-url.fun`（`PercentEncode`、`UrlEncode`）。HMAC-SHA1 基于解释器
  内置的 `str.sha1()` 与 `lib-utils` 的原始摘要转换实现，不依赖本机加密库；
  `PercentEncode` 按 RFC 3986 的 unreserved 字符集编码，`UrlEncode` 复现
  PHP `urlencode` 的行为（空格转 `+`，`~` 转义）。分别由
  `fun/test/lib-hmac-test.fun`（RFC 2202 测试向量）与
  `fun/test/lib-url-test.fun` 覆盖。

- 循环 Fun 集合经 `new [...]` 或 `a.@clone()` 深拷贝时不再栈溢出。
  `CSet.clone` 现在统一处理 set 和 object 的循环判断，使用 `CSet2.calc` /
  `@clone` 建立的每 `CEnv` 祖先栈；循环保留在副本内部，共享的无环引用仍按
  原语义分别复制。`@toJson` 仍在重复节点输出 `"(Object)"`。
  `fun/test/clone-cycle-test.fun` 覆盖自引用、嵌套、list、object、`@clone`
  和共享引用。clone/new 基准（`fun/demos/benchmarks/clone-bench.md`）测得
  约 3% 开销；最初的 hash 方案约慢 2 倍，已改为祖先栈。

- 新增 `fun-jsbox` 沙箱进程与 `fun/lib/lib-jsbox.fun` 桥接，用于运行机写
  JavaScript。worker 是基于 QuickJS-ng v0.18.0 的独立一次性进程，不链接
  `quickjs-libc`，因此脚本只有 JSON `input` 和 JSON 返回值，没有文件、网络、
  进程、模块或 console API。`process.run` 负责硬超时；worker 侧限制内存、
  栈和输出，QuickJS 固定 `Math.random` 种子与 `Date.now`。错误带稳定的
  `kind` / `line` / `column` 字段。`src/prj/fun/build-jsbox.sh` 按需下载并
  SHA256 校验引擎；`fun/test/run-jsbox-test.sh` 覆盖语法/运行时错误、超时、
  OOM、输出上限、进程隔离、现代语法、Unicode 和选项处理。Linux x86-64/arm64
  上 worker 在求值前安装 seccomp-bpf 白名单，越权系统调用会以 `SIGSYS`
  终止，响应中报告 `sandbox.seccomp`；`--selftest-seccomp` 验证拒绝行为，
  安装失败则拒绝运行。bubblewrap/nsjail 隔离尚未实现。

- `fun-jsbox` 支持 Windows（MSVC，`src/prj/fun/build-jsbox.ps1`，输出 `.exe`）
  与 macOS（`build-jsbox.sh` 链接 `-lsandbox`）。Windows 上 worker 把自己
  加入带内存上限和单进程限制的 Job Object；macOS 上应用拒绝网络与新进程的
  sandbox profile（`sandbox_init` 不可用时回退到 `RLIMIT_*` 并报告
  `sandbox.kind = "limits"`）。响应新增 `sandbox.kind`；调试时可用
  `--no-sandbox` / `FUN_JSBOX_SANDBOX=0` 关闭。CI 在 POSIX 矩阵与
  Windows x64 上运行 jsbox 测试。

- `process.run` 新增 `output` 选项：stdout 与 stderr 共用字节预算，超限会
  终止直接子进程并返回 `outputExceeded = true`、`ok = false`。jsbox 桥接
  用它限制 worker 退出前的 stdout，补上被攻破的 worker 可以无限写出的缺口；
  小结果行为不变。

- `jsonschema` 补齐 v0.x 关键字。`checkJson` / `checkFd`（以及布尔快捷
  `validJson` / `validFd`）先解析文本再校验；JSON 标量根保留原类型，非法
  JSON 作为普通结果返回（关键字 `parse`），schema 文本按严格模式解析。新增
  同文档 `$ref` 与 `$defs` / `definitions`（含转义与递归指针）、
  `allOf` / `anyOf` / `oneOf` / `not`、`uniqueItems`、元组式 `items` 与
  `additionalItems`、`patternProperties`、`propertyNames`，以及 `format`
  （`email`、`date`、`time`、`date-time`、`uri`、`uri-reference`、`uuid`、
  `ipv4`、`hostname`、`regex`）。未知 format 仍按注解放行。外部 `$ref`、
  `dependencies`、`if` / `then` / `else` 和 `contains` 暂不在范围内。

- Unix 的 `lib-ado-unx` 新增 unixODBC 后端。连接串带 `odbc:`/`ODBC;` 前缀、
  `DRIVER=`、`DSN=` 或 `FILEDSN=` 时改走 `lib-ado-odbc-unx.fun`，不再只连内嵌 SQLite，现有 ORM
  栈可直接接 MySQL、PostgreSQL、SQL Server 等驱动。参数按 ORM DataType
  绑定，结果按列类型读回（超过 2^53 的 Int64 不丢精度），事务和 ODBC 目录
  函数（表/列/主键/外键）齐全。未安装 unixODBC 的机器仍走原来的内嵌
  SQLite 路径；新增的 `run-ado-odbc.sh` 回归在无驱动时自动 SKIP。

- macOS x64 与 arm64 补上运行时 C：`make-macos.sh` 通过 `build-tcc-darwin.sh`
  从内置 TCC 源码构建 `libtcc.dylib`，放到 `funcmd` 旁，`lib-tcc.fun` 会从
  可执行文件目录加载。两个 macOS 产物都报告 `tcc: true`，并运行
  `lib-tcc-test` 回归。Apple Silicon 通过 `patches/tcc-darwin-arm64.patch`
  补上 Darwin ucontext 字段与 MAP_JIT 写保护处理。

- 发布压缩包内置安装器。macOS/Linux 的 `install.sh` 新增 `--bin-dir` 和可选的
  幂等 `--add-path`（向 shell 配置追加带标记的 PATH 块），`--local` 可离线
  安装解压目录，Linux 压缩包也开始携带该脚本。Windows `.7z` 新增
  `install.cmd`/`install.ps1` 与
  `uninstall.cmd`/`uninstall.ps1`：默认按用户（或 `-AllUsers`）安装到
  `%LOCALAPPDATA%\Programs\Fun`，注册用户 PATH、`.fun`/`.foo`/`.fxx` 文件关联、
  Win+R 的 `App Paths` 项，以及“设置 > 应用”卸载项。其他布局可用
  `-Portable`、`-NoPath`、`-NoAssoc`、`-Dir`。

- win64 现在随包提供能力受限解释器：Windows CI 用与 `funcmd.exe` 相同的特性
  集构建 `funcmd-safe.exe`，运行 safe 能力测试，并把两个二进制一起放入产物。
  探针通过时 `capabilities.json` 报告 `safe: true`。

- win64 补齐运行时 C 与 zlib。`build-win64-deps.sh` 用钉住的 TCC / zlib 源码
  编译 x86-64 的 `libtcc.dll` 与 `zlib.dll`（旧包内副本是 32 位），Windows job
  在发布前实测两者。README 与 release notes 用同一张矩阵展示 regex、FFI、
  运行时 C、asm 与 safe。

- Release notes 把直接下载链接放在最前，缩短变更列表，去掉许可证段落；
  每个压缩包内仍保留 LICENSE 文件。

- 发布压缩包不再携带汇编表中间文件 `asm-list.fd`/`asm-list.fd2` 及其
  AArch64 版本。运行时只嵌入 `asm-list*.fd2.gz`，因此每个平台可减少约
  1.6 MB 的无效体积（Linux tar.gz 约小 245 KB）；仓库中仍保留这四个文件供
  `make-asm-list.fun` 使用。

## [9.5.4] - 2026-11-03

- `if` 和条件循环新增 `{}` 块写法：`if 表达式 { ... }`、
  `while 表达式 { ... }`、`for ... { ... }`。闭合的 `}` 与匿名闭包走同一套
  块规则，因此这些写法不再需要 `end if` / `end loop` / `end do`。

- `cli` 命令支持可选的 `input` 流，`ctx.stdin()` 会按需包装
  `io.stdin()`（PR #46）。

- 修复裸 `var` 实参被当作 COM 命名实参发送的问题。`var x` 直接复用了被引用变量
  的节点，其 `.name` 让 `winole` 把它按命名实参交给 `IDispatch`
  （`DISP_E_UNKNOWNNAME`），导致 `db.Execute(sql, var i)` 失败。裸 `var` 实参
  现在使用独立的 `CRef` 节点且不带实参名：仍按位置、按引用传递，而显式写法的
  `param: var x` 依旧按名字绑定。同时修复按名字查找实参的内建函数，例如
  `'abcdef'.substr(var k)`。

- 新增 `process.run()` 与 `process.fun`（PR #45）：不经 shell 启动子进程，可传
  参数、stdin、cwd 和超时；以原始字节捕获 stdout/stderr，并返回 `exitCode`、
  `signal`、`timedOut`。这是 `io.pipe` 的一次性配套；流式/交互式子进程 stdio
  留作后续。

## [9.5.3] - 2026-11-02

- 新增 `io.pipe()` 与操作系统管道对（PR #44）：`p.reader`/`p.writer` 遵循与
  进程 stdio 相同的 Reader/Writer 契约，并提供显式 `close()`；`p.close()`
  关闭两端。阻塞式管道需要启用 FFI 的构建，单线程下适用于小数据量传输。

- 修复 `lib-ado-schema.Filter` 把所有外键丢掉的问题。最后一步 FKey 过滤复用了
  主键映射，但值已经被替换成 `1`，而 Fun 的 `in` 判断的是值不是键，所以任何表名
  都匹配不上。现在单独保留存活表名集合，并以子/父表名为键查询；`ToSchema()`
  不再需要“备份原始 FKeys”的绕过。空 `PRAGMA foreign_key_list` 结果（SQLite 3.7
  返回 0 列）也不会再生成一条表名为空的外键。

- 把 ADO 的 OpenSchema/DataType 常量集中到 `lib-ado-base.fun`，由
  `lib-ado.fun`、`lib-ado-unx.fun` 和两个 schema 文件共享，不再按平台各拷一份。

- `lib-fd`：值为空时保持键处于打开状态。带 `#!kvd:<字符>` 时，`a=` 后跟缩进
  子键现在会把子键挂到 `a` 下，而不是挂到祖父层。lib-fd 与
  `getJson(fd:true)` 的差分测试增加了嵌套和 kvd 空值用例。

- Windows 构建：`-dRegexx` 只是占位符、不是真正的宏，所以 regex 从未启用。
  `make-win64.bat` 现在在 `pcre3.dll` 与 `funcmd.exe` 同目录时自动加上
  `-dRegex -dPCRE_WinDLL`；交叉目标脚本删掉这个无效开关并注明原因。

- safe 构建不再只支持 Linux x86_64。`SAFE=...` 统一由
  `src/prj/fun/safe-flags.sh` 解析，Linux aarch64、原生 macOS、darwin 交叉和
  win64 脚本共用，各自产出 `*-safe` 二进制并使用独立的 FPC 单元目录。

## [9.5.2] - 2026-10-31

- 新增 `io.stdin`、`io.stdout`、`io.stderr` 进程 stdio 字节流适配器。它们遵循
  与 `io.buffer`、`fs.open` 相同的 reader/writer 契约，因此 `io.readAll`、
  `io.copy`、`io.writeString` 可直接使用。进程 stdio 需要启用 FFI 的构建；
  管道与 CLI stdin 层仍留待后续。附带 stdin/stdout/stderr shell 测试。

- 修复 Linux/macOS 上的 `SHA256()`：它把 `lib-crypt-lnx.fun` 当作模块别名导入，
  但 `-lnx` 只是转发包装，别名里没有 `Crypt`，于是每次调用都静默退回纯 Fun 实现。
  改为直接导入 `lib-crypt-unx.fun`。在有 libcrypto 的机器上，1 MB 哈希从约
  9.6 秒降到约 3 毫秒；没有加密库时仍走原来的纯 Fun 回退。

- `use '...' as Alias` 现在会暴露转发模块导入的一级名字。限定访问先查模块自己的
  定义，再按逆序查它的 `use` 链，直接复用 `UID`。模块是独立根节点
  （`parent = nil`），不会泄漏调用方全局；循环 `use` 由 `CModu.UID` 的
  `useLevel` 守卫。`-lnx` 兼容包装因此对 `use` 和 `use ... as` 都透明；
  新增 `alias-re-export.fun` 回归。

- 明确并锁定 `compile(inline: true)` 的词法内联语义：返回模块的 parent 是调用方，
  `m.name` 可以读写调用方变量；非 inline `compile()` 保持隔离。新增
  `compile-inline-scope.fun` 回归。

- 新增 `ROADMAP.md` 作为唯一状态源，配套 `src/prj/fun/check-roadmap.sh` 和
  `docs` CI；发版清单与贡献指南已指向它。

## [9.5.1] - 2026-10-30

- 新增 `cli` 模块：小型命令框架，支持根命令、子命令、带别名和默认值的
  类型化 flag、自动生成 help 以及 hooks，附带 `cli-demo` 示例和 CLI 测试；
  标准库模块数增至 76。

- 修复向二进制缓冲区写字符串索引：写路径的边界检查用了 `Length(PChar)`
  （即 strlen），含 `#0` 字节的字符串（例如 lib-ui2 `_buildBlock` 里
  `0.toChar().x(n)` 分配的缓冲区）会被当成空串，导致 `block[0.1] = ...`
  报 `string index out of range: 0`。现在改用 Variant 字符串的真实长度，
  内嵌的 NUL 字节不再掩盖实际大小。

- 补记 `io` 与 `toml` 模块：代码已在 9.5.0 中发布，但当时的更新日志漏掉了。

## [9.5.0] - 2026-10-29

- 修复 2^31 以上的整数解析：`StrToNum` 先用 32 位 `TryStrToInt`，而 FPC
  会报告成功并把值截断（`9007199254740991` 变成 `-1`）。数字字面量以及
  JSON/FD 数字现在保持原值，超出 32 位时使用 `Int64`。

- `getJson(json: 2)` 的数字校验改为 RFC 8259：`.5`、`03`、`1.`、`1e`、
  `1e+`、`--1`、`1.2.3` 以及超出范围的整数/浮点都会以 `strict:` 消息
  报错。宽松模式 `json: true` 保留原有超集行为。

- 对齐三个 FD 读取器（`libfd.inc`、`fd.js`/`fd2.js`、`lib-fd.fun`）与
  writer：FD 数字改用与 `json: 2` 相同的 RFC 8259 语法，`03`/`01` 现在是
  字符串（以前是数字），`.5`、`1.`、`+1`、`0x10`、`1e` 也都是字符串。
  数值跟随宿主类型（Fun/Pascal 是 Int64，JS 是 IEEE-754 double），JS 里
  超过 2^53 的整数会丢精度；需要精确往返的大 ID 请写成字符串。支持
  `\xHH`、`#!kvd:` 指令，空文档解析为 `[]`，重复命名键后者覆盖前者。
  `lib-fd.fun` 也不再因缺少缩进匹配而崩溃。

- FD 数字转换改为直接复用 `CParser.StrToNum`，不再有单独的 `FdNumber`。
  文法和转换与 strict JSON 共用，FD 只多一层宽松兜底：放不进 Int64 或
  溢出 double 的值保留源文本。

- JSON writer 现在把 C0 控制字符写成 `\u00XX`（此前会替换成 `.`），
  与 `JSON.stringify` 一致。

- JSON/FD writer 保持和 `toStr` 一样的 15 位有效数字友好输出，`0.1 + 0.2`
  写成 `0.3`。为了可读性，接受细小的浮点往返差异；整数仍然精确。

## [9.4.9] - 2026-10-28

- 新增 `csv` 标准库模块：基于任意带 `read`/`write` 的句柄（例如
  `fs.open`）的流式逐行 reader 与 writer。选项包括 `delimiter`、`quote`、
  `skipEmptyLines`，writer 还支持 `crlf`。列数严格校验，空行默认算作一条
  记录（可用 `skipEmptyLines` 跳过）。标准库现为 73 个模块。

- 词法分析器现在会记录移入的 `.` 是否为成员访问，所有保留字都能作为
  成员名使用（`obj.fun`、`obj?.end`），`bit` 前缀也不会再泄漏到后续
  标识符。移除 `FunNoSoftKeyword` 编译开关，该行为始终生效。

- 修复 `bit` 后跟 `and`/`or`/`not` 之外的保留字时解析器死循环的问题：
  不再重喂内部错误 token，非法输入只报一次语法错误并退出。

- `end if`、`end case`、`end loop`、`end do`、`end try`、`end fun`、
  `end class` 之后的分号可以省略。这只是块边界的局部放宽：`end` 之前的
  语句仍必须写 `;`，而 `end` 后多写一个 `;` 也仍然接受。

## [9.4.8] - 2026-10-27

- 新增 `jsonschema` 标准库模块：按 JSON Schema 子集校验 JSON/FD 数据。schema
  可以用 FD（默认书写格式）、JSON 文本或已解析的值；v0 支持 `type`（含类型
  列表）、`properties` / `required` / `additionalProperties`、`items` /
  `minItems` / `maxItems`、数值上下界、`minLength` / `maxLength`（按 Unicode
  码点计数）、`pattern`（PCRE）、`enum` 与 `const`。错误带 JSON Pointer
  路径；未知关键字默认忽略，`opts.strict` 可改为报错。`$ref`、组合关键字、
  元组式 `items` 与 `format` 暂未支持。

- 新增 `env` 模块：`env.get(name, default)`、`env.has`、`env.set`、
  `env.unset`，底层是 `lib-host` 新增的 `HostEnv*` 原语（POSIX 区分大小写，
  Windows 不区分）。

- 新增 `fs` 模块：目录创建、递归 list/walk、临时文件与目录、符号链接安全
  删除、原子写。整文件读写/追加仍用 built-in。附带 `fs-demo` 示例和
  与宿主无关的测试。

- 补记 `logging` 模块：代码已在 9.4.7 中发布，但当时的更新日志漏掉了。

## [9.4.7] - 2026-10-25

- 新增分级的编译期安全构建：`SAFE=strict|readonly|readwrite|custom
  ./make-linux-x86_64.sh` 生成独立的 `funcmd-safe`（`-dFunSafe` 加
  `-dFunSafeAllowRead/Write/Compile`）。严格档去掉本机代码（`getapi`、
  `@toCallback`、COM）、任意地址读写、文件访问，以及从文件或 `inline`
  加载代码；只读档放开文件读，读写档再放开文件写，`custom` 通过
  `SAFE_ALLOW` 选择。默认 `funcmd` 与其完整回归不变；`linux-safe` CI job
  分别验证 strict 和 readonly，且只在手动触发时运行。

- 新增 `HttpSession` cookie 服务端会话（RFC 6265）。cookie 里只放随机
  SID，数据留在 store（默认内存，也可换成带 `get`/`set`/`destroy` 的后端）。
  选项覆盖 `ttl`、`maxAge`、`secure`、`sameSite`、`domain`、`path` 和
  `httpOnly`；登录后用 `SessionRegenerate` 轮换 SID，`req.session = nil`
  即登出。附带 `http-session-demo` 示例与测试。

- 新增 `lib-path` 标准库：跨平台的 `PathClean`、`PathJoin`、`PathDir`、
  `PathBase`、`PathExt`、`PathIsAbs`、`PathToSlash` 和 `PathFromSlash`，
  Unix 用 `/`，Windows 用 `\` 并识别盘符。

- Unix libc 没有 `getentropy` 时（glibc < 2.25），`uuid` 改为读取
  `/dev/urandom`，`UUID()` 因此在较老的 Linux 上也能用；仍然在没有 OS
  随机源时抛错。

- Unix 上文件 `size` 改用 `stat`，不再打开文件 seek 到末尾；不可读文件也能
  取得大小。

## [9.4.6] - 2026-10-22

- 新增 `fun test` 包测试运行器。它查找项目根目录下所有 `*_test.fun`，每个
  文件在独立子解释器中运行（可使用清单依赖），逐文件打印 `PASS`/`FAIL`，
  任一失败即以非零码退出。测试用 `test('名称', { ... })` 注册代码块，并使用
  新的 `test` 标准库模块；断言包括 `equal`、`not_equal`、`is_true`、
  `is_false`、`match`、`contains`、`greater`、`less`、`is_nil`、`not_nil`、
  `raises` 和 `fail`，均可附加消息。项目只需 `package.fun`，无需 `bin`；
  会跳过 `dist/`、点目录和路径依赖目录。新增可运行的
  `fun/demos/test-demo`。

- 新增 `uuid` 标准库模块。`UUID()` 从操作系统 CSPRNG（Unix 用
  `getentropy`，Windows 用 `RtlGenRandom`）生成 RFC 9562 版本 4 UUID，
  无种子、无全局状态、无伪随机回退；系统随机源不可用时抛出异常。

- `http-server` 新增 URL 解码的查询与表单访问（`req.query(k)`、
  `req.form()`）、Cookie 读取（`req.cookies`、`req.cookie(k)`）与写入
  （`res.cookie`、`res.clearCookie`），以及多值响应头
  （`res.addHeader`）。

- 新增 HTTP 认证与 CORS 中间件。`HttpBasicAuth`（RFC 7617）和
  `HttpBearerAuth`（RFC 6750）接受 `verify(req, credentials)` 钩子，可返回
  主体或自定义失败，并支持 `realm` 与 `optional` 选项。`HttpCors` 处理预检、
  来源/方法/请求头策略、凭据、暴露头、缓存时间及动态 `originCheck`。新增
  `http-cors-demo` 和 `http-bearer-demo` 示例。

- 标准库现有 66 个模块，两个 README 均补充了测试流程说明。

## [9.4.5] - 2026-10-20

- 新增基于清单的包管理。一个项目就是含 `package.fun` 清单的目录：
  `fun package init [dir] [--bin|--lib]` 写入清单和可运行模板，
  `add`/`remove` 只修改 `dependencies` 集合，`tidy` 把精确版本安装到共享的
  `~/.fun` 缓存（可用 `FUN_HOME` 覆盖），校验 git tree hash 并重写自动生成
  的 `resolved` 块。路径依赖原地使用，只有 git 依赖需要 `git`。

- 新增 `fun run [args...]`，从项目根目录运行清单中的 `bin`，并带上其依赖。
  在含 `package.fun` 的目录里，普通的 `fun <脚本>` 也走同一个项目感知启动
  器，脚本无需改动导入路径即可获得依赖查找；`FUN_PACKAGE_READY=1` 可绕过
  项目模式。运行过程只读：依赖缺失或过期时提示 `run 'fun package tidy'`，
  不会自行拉取。

- 当存在 `package.fun` 时，`fun pack` 默认使用清单中的 `bin`，按项目根目录
  解析路径，并把已解析的依赖嵌入到 `.funpack/packages/<name>/`，通过根目录
  shim 暴露，因此打包后的应用无需 `~/.fun` 即可运行。

- 修复打包后的控制台应用在 stdout 被重定向（未检测到控制台）时丢失输出的
  问题；`-gui` 仍按原样抑制输出。

- 在双语文档中补充包管理说明，新增可运行的 `fun/demos/package-demo`，并把
  包管理端到端测试加入回归列表。

- 让 GitHub 将 `.fun` 脚本识别为 Ada。linguist 没有 Fun 条目，而 `*.fun`
  是 Standard ML 的后缀之一，仓库因此被标记为 "Standard ML"，脚本也按 SML
  高亮。Fun 语法源自 Ada，故在 `.gitattributes` 中为 `*.fun` 设置
  `linguist-language=Ada`；待 Fun 注册进 linguist 后可移除。

## [9.4.4] - 2026-10-19

- 新增单文件打包：`fun pack <entry.fun> [-o <out>] [-a <path>]`。输出文件是
  解释器加上以 STORE 方式压缩的 zip 尾部数据，包含项目文件与声明的资源。
  启动时解压到临时目录，按正常的 `use`/资源路径运行入口脚本，并将参数整体
  后移一位，使 `2.arg()` 对应第一个真实参数。打包工具
  （`fun/lib/tools/fun-pack.fun`）会解析 `use` 依赖、处理 `-a` 文件/目录，
  并在 Windows 上把运行时 DLL 复制到输出旁边。构建可用
  `-dFunPack`/`-dFunPackUser` 控制，`FUNPACK=user` 只生成消费者运行时，
  不包含 `pack` 子命令。

- 新增 `Netif()`：在 Linux 和 macOS 上枚举 IPv4 网络接口，返回
  `[name, ip, family, up, loopback]` 集合，底层使用 `getifaddrs(3)`；
  Windows 后端后续补充。

- 修复 macOS 上当解析器指针位于 4 GB 以上时的 DNS 解析：`ReadU64` 丢失高位，
  导致域名查询失败或返回错误数据。

- 新增可选的启动阶段性能分析（`-dFunStartupTiming`），把各阶段耗时输出到
  stderr；普通构建不受影响。

- 从解释器中移除 RTL 的 `Classes` 单元（Linux x86_64 构建约减小 120 KiB），
  并把生成的汇编表后缀从 `.fd.2` 改为 `.fd2`，避免代码托管平台把它们误判为
  roff 手册页计入语言统计。

## [9.4.3] - 2026-10-18

- 带初始值的变量声明现在复用普通赋值在解析期做的特化。循环内的 `var` 只解析
  一次槽位，之后直接写入，不再重复走通用的赋值与作用域压栈链路。在项目自带的
  Linux x86_64 构建上，`var d = i` 从约 57 ns/次降到约 38 ns/次，与同一作用域内
  的普通赋值持平。

## [9.4.2] - 2026-10-18

- 正则匹配不再每次调用都重新编译同一个模式。编译后的 PCRE 代码按
  “模式文本 + 选项”放进一个小型 LRU 缓存，并用引用计数保证惰性匹配对象
  存活期间其编译代码不会被回收；每个正则字面量还各自持有引用，热路径无需
  再查缓存。同一模式第二次使用时还会升级到 PCRE 的 JIT 引擎；升级是延迟的，
  所以一次性的 `toRegex()` 不必承担 JIT 编译开销。
  全局 `match`/`replace` 改为写入一块可增长缓冲区，不再每匹配一次就改写并
  搬移主题字符串，原来的 O(n^2) 替换循环变成单遍扫描。在自带的 Linux
  x86_64 构建上，对约 100 KB 文本做 200 次全局替换从约 7.3 秒降到约
  0.24 秒，重复字面量匹配提升约 1.4-1.5 倍，全局匹配提升约 3 倍。替换串
  不含 `$` 或 `\` 引用时不再逐次扫描替换串，字面量全局替换再快约 25-40%。

- 全局正则替换现在按原始主题计算 `$_` 等主题引用。旧的原地循环会在两次
  匹配之间改写主题，因此 `'abcabc'.replace(/b/g, '[$_]')` 会得到
  `a[abcabc]ca[a[abcabc]cabc]c`；现在得到 `a[abcabc]ca[abcabc]c`。

- 普通变量赋值在解析期特化。首次执行时解析一次目标槽位，后续直接读取简单
  `CId` 源并写入标量槽，不再重复走虚赋值和作用域入栈。在自带的 Linux
  x86_64 构建上，`x = i` 从约 56 ns/次降到约 38 ns/次，全局 `gx = i`
  从约 52 ns/次降到约 33 ns/次。字段、索引、自赋值以及仍需入栈的作用域
  入口继续走通用路径。

## [9.4.1] - 2026-10-17

- 修复相距很远的整数比较。`varComp` 以及 `<`、`>`、`<=`、`>=`、`<>`、`=`
  的 CalcOpt 快路径原先先算 `a - b` 再判断符号，差值溢出 int32 后结果会反转
  （例如 `2147483647 > -1` 返回假）。现在直接比较两个操作数。

## [9.4] - 2026-10-17

- 标量值在热路径上绕开 Variant RTL：比较与逻辑运算直接写 `varBoolean`，
  标量赋值对 Boolean/Double 也走快路径（不再只优化 Integer），
  `CCtwo` 不再为左操作数构造临时 `CValue`。整数 `div`/`mod` 增加带保护的
  快路径，除数为零和 `Low(Integer) div -1` 仍回退到 RTL。在自带基准上，
  `1>2` 从约 193 降到约 130 ns/次，`if 1>2` 从约 166 降到约 130 ns，
  `not 1>2` 从约 343 降到约 196 ns，`7 div 3` 大约减半。

- 标准库新增 HTTP 服务端与客户端。`fun/lib/http-server.fun` 是单线程、平台
  无关的服务端（`HttpServer(port)` 或 `HttpServer('addr:port')`），路由支持
  字面量段、`:name` 参数与 `*` 通配尾巴（方法不匹配回 405 并带 `Allow`，无匹配
  回 404），支持路由组与全局 / 组内 / 单路由中间件、参数与查询串、静态文件、
  `json` / `text` / `html` 响应以及访问日志，可由自身的 poll 循环（`run`）
  驱动，也可一次推进一步（`runOnce`）。`fun/lib/http-client.fun` 是一次调用的
  阻塞客户端，`HttpClient(args) -> [rc, code, message, headers, body]`，落在
  宿主平台的 lib-ajax 后端上，同一份调用在各平台通用。服务端的 HTTP 分帧与
  keep-alive 位于 `lib-winsock-base.fun`；暂时只在 Linux/macOS 可用：Windows
  的 winsock 后端还没有 RunOnce/Run（消息泵驱动是后续工作）。

- Windows 的 `lib-ajax.fun` 现在也提供与 Unix 后端一致的 `Http(args)`，
  于是 `HttpClient` 不再需要退回 `Ajax`：它强制同步传输，把最终响应头以
  `Ajax.headers`（键名小写，与 `lib-ajax-unx` 相同）暴露出来，并返回同样的
  `[rc, code, message, headers, body]`。加上此前 `HttpServer` ->
  `HttpServerBase` 的更名（再别名为 `Server.HTTP` / `Server.HTP`，顺带修掉
  重复赋给 `HTP` 的笔误），服务端/客户端这轮工作暴露的 Windows 缺口就补齐了。

- `getapi` 新增 `variadic: <n>` 标记，告诉 FFI 前多少个参数是固定的，libffi
  据此按变参调用准备（`ffi_prep_cif_var`，若所载 libffi 拒绝则退回固定形式）。
  Darwin arm64 需要它，因为那里的变参尾巴走栈；libcurl 绑定的
  `curl_easy_setopt` 用上了它，lib-ajax 的测试因此能在 macOS 上跑。

- `funcmd` 会指出找不到的文件：指定的脚本不存在时打印 `not found: <file>`
  （仍为非零退出），而不是一言不发地失败。

- Delphi 构建恢复可用。`pcrd` 动态分支（`-dPCRE_LINKDLL`）的移植层把 FPC 的
  `dynlibs` 单元无条件写进了 `uses`，于是 `dcc32` 停在
  `pcrd.pas(542) Fatal: F1026 File not found: 'dynlibs.dcu'`——哪怕静态构建根本
  走不到那段代码（Delphi 没有 `dynlibs` 这个单元，FPC 才有）。现在该单元只在
  `{$IFDEF FPC}` 下引入，非 FPC 一侧改用 Win32 调用（`HINST` 句柄、
  `GetProcAddress`、`SafeLoadLibrary`、`FreeLibrary`）保持同样行为，两个编译器
  都能继续使用 `-dPCRE_LINKDLL`。

- CI 五个平台全部绿标（Windows arm64 暂时禁用：FPC 3.2.2 没有 win64/aarch64
  目标）。修掉三处只在 Windows 显形的差异，都放在 `{$IfDef FPC}` 分支里，
  Delphi 源码保持原样。其一，`ToFunTime` 在所有非 Unix 构建上走
  `VarToDateTime`，而 FPC 的 `VarToDateTime` 经 `TryStrToDateTime`、依赖宿主的
  `ShortDateFormat`/`DateSeparator`，于是美式区域下 Fun 的 ISO 时间字面量
  （`@'2010-04-09 15:35:15'`）抛 `EVariantError`（"Invalid variant type
  cast"），在 parse 期就把 `calc.fun`、`type.fun`、`lib-type-test.fun` 拖垮；
  现在 FPC 构建直接解析 ISO 形式（与既有 Unix 构建一致）。其二，日期回显又跟着
  宿主区域走（`7/18/2010` 而非 Unix 的 `18-7-10`），故 `funcmd` 把
  `DefaultFormatSettings` 钉到 FPC 在 Unix 上的内置值（Unix 下不引 clocale 读不到
  区域），日期与数字输出因此与宿主无关。其三，`Print` 走 RTL 的 `Output` 文本
  文件，而 FPC 会把它标成 `GetConsoleOutputCP()`，于是每次 `?.` 输出都从字符串
  代码页（CP1252）重编码到控制台代码页（runner 上是 CP65001），每个非 ASCII
  字节都变成两个；标准输出现在改走新增的 `WriteOut`，Windows 上直接向 stdout
  句柄写原始字节（与 `WriteErr` 对 stderr 的做法一致），`set-named.fun` 因此
  重新对齐。

- Windows 回归 runner 现在先探测正则引擎：PCRE 缺席时（没有 `-dRegex` 时正则
  字面量解析为 nil 节点）把依赖正则的用例报成 SKIP，而不是去比一份注定不同的
  输出；等 Windows 上有了 PCRE 构建它们会自动恢复。需要 `.getapi` 的用例即便
  构建已带上该能力也仍跳过（构建未开 `-dWinAPI`，`winapi.pas` 的 getapi 是
  32 位 x86 汇编，其余几个是 x86-64 System V 或要求 Unix 库名），需要 COM 的
  用例（`lib-orm-rows`，经 `lib-xml`）同样加入跳过名单；
  `lib-file-test`/`lib-dyns-test` 也是（`find()` 在 Windows 上给 `\`、
  别处给 `/`，而共享快照用的是 `/`）。工作流的 `expected-win` 复制改为逐字节
  （`ReadAllBytes`）：旧写法走文本模式，会把 `set-named.fun` 快照里的原始 GBK
  字节重编码，导致永远对不上。

- win64 的 FPC 构建现在有正则了，走**动态链接**。bcc32 那套 PCRE 对象属于 32 位
  构建，MinGW 编出来的对象又链不进 funcmd（FPC 两条链接路径都解不掉它们的 CRT
  符号），所以构建用 runner 的 MinGW-w64 gcc 把 PCRE 8.45 编成 `pcre3.dll` 放在
  funcmd.exe 旁，再用 `-dPCRE_WinDLL` 把 `{$LINK}` 对象与 CRT 声明换成
  `external 'pcre3.dll'` 导入（FPC 仅凭 DLL 名就能生成导入表）。随之而来两处
  Pascal 侧修复：`__llmul` 桩只对 32 位成立（win64 乘法是原生的，也没有
  `System.__llmul`）；PCRE 的内存必须交回它自己的 free —— DLL 用的是它自己的
  CRT 堆，静态路径的 `FreeMem` 在匹配成功后就把堆搞坏了（`pcre_free_substring`
  即 `(PUBL(free))(p)`，free 路径改走它）。32 位 Delphi 构建、Unix 静态构建与
  MinGW 搜索顺序都未受影响。Windows runner 的正则探测现在能探到引擎，那 8 个正则
  用例与 `portability-probe` 由 SKIP 变为实跑：51/51 通过、41 跳过。

- win64 同样有了 `getapi`。FPC 自带的 `ffi` 单元本就有 WIN64 目标
  （`FFI_DEFAULT_ABI = FFI_WIN64`），唯一缺的只是库：job 用 runner 的 MSYS2 装
  libffi 并复制到 funcmd.exe 旁作为 `ffi.dll`，而 `-dWinFFI`（映射到既有的
  `UnixFFI` 符号，即引擎 `getapi`/`@toCallback` 注册所依赖的开关）选择走 libffi
  的 `lffi` 单元。`lffi.pas` 在 Windows 上跳过 Unix 的 `{$LINKLIB ffi}`（FPC 仅凭
  单元 external 里的 `ffi` 名就能生成导入表），裸库名解析不到时再补 `.dll`，于是
  `'kernel32'.getapi(...)` 可用。若 libffi 或 DLL 缺失，job 退回核心解释器而不是
  失败；新增的探针步骤把正则与 getapi 的可用性以 annotation 报出（Fun 里
  `getapi()` 的结果对象是 falsy，所以探针会真的调用一次解析出来的函数）。
  随之而来两个构建细节：单元路径必须作为**单个**参数传入——PowerShell 的原生参数
  传递会把裸的 `-Fu..\..\lib` 拆成路径加一个多余的 `lib` 源文件；`libase.pas`
  现在与 `host.pas` 一样映射 `-dWinFFI`，两个文件不会因编译顺序而对 `UnixFFI`
  产生分歧。`make-win64.bat` 也加上了同样的 `-Fu..\..\lib`，这样把 `ffi.dll`
  放到 funcmd.exe 旁后可以手工启用 `-dWinFFI`。32 位（Delphi/bcc32）构建与 Unix
  各路径均未改动。

- FFI 用例套在 win64 上也跑起来了，并立刻又抓出一处只在 Windows 显形的差异。五个用例
  里的四个（`ffi-int64`、`ffi-float`、`ffi-float-cb`、`ffi-callbacks`）是纯粹的
  int/double/float/long long/回调 ABI，输出与宿主无关，因此直接共用共享快照；job 用
  MinGW gcc 编出 C 辅助库（`-Wl,--export-all-symbols`，因为 libffitest.c 没有
  `__declspec(dllexport)`），`lib-host.fun` 的 `DyLibWin()` 按宿主给出库名，runner 同时
  探测该 DLL 与可用的 `getapi`，任一缺失就把这几个用例放进跳过名单。`ffi-scalar` 仍限
  Unix（libc/libm，Windows 上也没有 `getpid`）。差异本身：这些用例会加载
  `lib-host.fun`，它的 Windows 分支调用 `'kernel32'.getapi('GetCommandLine', ':s')`，
  而 kernel32 导出的名字是 `GetCommandLineA`/`GetCommandLineW`——不带后缀的写法只是头
  文件宏；`io.GetProc`（Delphi 路径）本来就会在失败后补 A/W 后缀重试，libffi 路径却
  没有。于是 Fun 代码里所有不带后缀的 Windows API 名在 win64 上都取不到；现在
  `lffi.pas` 也会先补 `name + 'A'` 再报错（对窄字符串约定而言也正是该用的变体，
  显式写 `nameW` 仍直接生效）。windows-x64 从 51/51（跳 41）变成 55/55（跳 37）。

- 加密测试支持 OpenSSL 3，以及剩余的 CI 平台修复。`lib-crypt-unx` 之前探测
  `EVP_PKEY_size`，而 OpenSSL 3.0 把它变成了指向 `EVP_PKEY_get_size` 的头文件
  宏、符号已不存在，于是整个探测在 OpenSSL 3 的 CI 镜像上失败，连带拖垮
  `lib-crypt-lnx` 和 `lib-e2e-lnx`；现在会回退到 `EVP_PKEY_get_size`。macOS arm64
  改用 Homebrew 的 3.2.2 bottle 装 FPC，而不用官方 dmg——它的 PackageMaker `.mpkg`
  会被新系统以“与当前 macOS 版本不兼容”拒绝（`pkgutil --expand` 也打不开）；
  Intel 仍用 dmg。Windows 构建改为直接调用 `ppcrossx64`（与 `make-win64.bat` 一致），
  因为那里的通用 `fpc.exe` driver 其实是 i386 的，会把 `-Twin64` 转给 `ppc386.exe`。
  `lib-asm-a64` 在 Linux arm64 上跳过：它的实时 JIT 调用会让解释器在那里崩溃
  （`Load()` 报成 `Open "<repo>/" failed` 的 EFAULT），而且其快照本就是 x86_64 专用的。

- Windows 上 `funcmd` 带脚本运行且 stdout 被重定向（到文件、管道、CI runner）时
  完全没有输出：GUI/命令行模式的判断用了 `AttachConsole`，没有父控制台时它返回
  false，于是即使给了脚本也被当成 GUI 启动，`isLog` 一直是 false。现在只要指定了
  脚本就强制命令行模式。Windows 的 CI 任务改为用“补回末尾换行”的快照副本做比较：
  Fun 在所有平台都写 CRLF，而 POSIX runner 用 `$(...)` 捕获会吃掉末尾换行，因此
  Windows 原始重定向比每个快照都多一个字节。

- CI 在所有平台都缓存 Free Pascal 工具链（此前只有 Linux 有）。Linux 命中时本就跳过
  安装；Windows 现在缓存 `C:\FPC`，命中时同样跳过两个安装包。macOS 缓存的是安装包而
  非安装结果：Intel 缓存 274 MB 的 dmg，arm64 缓存 Homebrew 下载，因此这两者不再重复
  下载（但安装仍需执行——它写入 `/usr/local`、`/opt/homebrew` 等系统路径，无法直接缓存）。

- 修复全新 checkout 下 CI 首次构建失败。原始 PCRE 压缩包只有
  `config.h.generic` / `pcre.h.generic` / `pcre_chartables.c.dist`（上游
  `./configure` 的产物与它们逐字节相同），且没有 dftables 生成的
  `pcre_default_tables.c`，导致 `make-linux-x86_64.sh` 与 `make-macos.sh`
  在 runner 上立刻中止。现在两者会用随包提供的副本生成构建所需的文件，并
  跳过可选的生成副本。另外从 `lib-loadcheck.sh` 的 FAIL 行中去掉仓库绝对
  路径，使其快照与主机无关。

- 可移植的回归测试框架与 macOS CI。`fun/test/run-linux-regression.sh` 现在会
  自动识别主机（linux / macos），读取 `fun/test/regression-skip-<platform>.txt`
  跳过清单，并支持 `fun/test/expected/<platform>/` 覆盖快照，因此那些“按设计仅
  Linux”的测试（libc.so.6 / `/proc` / x86-64 汇编 / TCC / JIT）在 macOS 上会记为
  SKIP 而不是失败；`ffi-*.fun` 则改为与主机无关（`LibC()`/`DyLib()`，`libffitest`
  在 macOS 上构建为 `.dylib`），因此在 macOS 上同样验证 getapi。新增
  `fun/test/run-macos-regression.sh`、
  `regression-skip-macos.txt`、macOS 原生构建脚本 `src/prj/fun/make-macos.sh`、
  第三方源码下载脚本 `src/prj/fun/fetch-3rd-party.sh`、
  `fun/test/ffi/build.sh`（按需构建 FFI 辅助库，该产物不入库），以及
  `.github/workflows/regression.yml`（6 个 job：Linux / macOS / Windows 各 x64 与
  arm64）。当时 Windows 尚属首次接入；现在所有平台都作为通过门槛（见最新的
  条目）。依据 Issue #2 的 macOS 真机报告修复：`find()` 现在按固定字节序输出目录项
  （ext4、APFS、NTFS 的枚举顺序不同，`lib-dyns-test` / `lib-file-test` 快照此前
  依赖主机）；`run-benchmarks.sh` 不再依赖 GNU `timeout`（原生 macOS 没有）；
  `lib-loadcheck.sh` 的模块 glob 改为字节序；`builtin-dispatch` 与 `lib-host-test`
  快照改为与主机无关；`lib-bounds-test` 中依赖分配失败的“超大下标抛异常”断言已
  移除（Linux 上抛 `EOutOfMemory`，macOS 上可能惰性成功；见 `safety-bounds.md`）。
  Linux 回归仍为 92/92。

- 解释器的 Linux aarch64 (arm64) 交叉构建，与 x86_64 版一并保留。
  `bootstrap-linux-aarch64.sh` 在 x86_64 主机上建出 aarch64-linux 的 FPC
  RTL/rtl-objpas/hash 单元（复用 darwin 工具链的 `ppcrossa64`），
  `make-linux-aarch64.sh` 产出 `fun/funcmd-linux-aarch64`（静态、基于系统调用、
  已 strip）。汇编与链接经 `src/prj/fun/linux-aarch64/{as,ld}`（Zig 的 clang/lld），
  因此不需要 aarch64 binutils 或 glibc。尚未启用：`-dRegex`（需 libc）与
  `getapi`/`-dLinuxFFI`（需 aarch64 的 libffi）。
- 解释器命令行：不接脚本文件运行时，现在会打印用法并以 0 退出。
  之前它会尝试把可执行文件自己当脚本跑，只会报一句来自 ELF/PE/Mach-O 头的
  `syntax error[ELF]` 并以 1 退出。点名但不存在的脚本仍是非零错误；
  “可执行旁边同名 `<exe>.fun`”的兼容运行仍保留。用法行在非 Windows 上不再显示
  `fun.exe`（改为 `fun`）。
- macOS 交叉编译产物缩小约 67%。FPC 的 Darwin 目标会向 ld64 传 `-dead_strip` 与
  剥除（`-x`，来自 `-Xs`），但 `darwin/ld` shim 原先把两者都丢掉，而 Apple 单独的
  `strip` 步骤在 Linux 上也跑不了——于是链出的 Mach-O 带着完整符号表
  （__LINKEDIT 约 1.4 MB、3.8 万个符号）。现在 shim 把它们转给 lld
  （`-Wl,-dead_strip`，剥除请求用 `-Wl,-s`），结果 `funcmd-darwin-x86_64`
  2.62 MB -> 858 KB、`funcmd-darwin-aarch64` 2.69 MB -> 939 KB，arm64 的
  ad-hoc 签名依然有效。
- macOS 的 Fun 层库适配（引擎 FFI + `-unx` 后端）。Darwin 上现在可用 `getapi`：
  把 `-dLinuxFFI` 泛化为单一的 `UnixFFI` 符号（macOS 构建传 `-dDarwinFFI`），
  `bootstrap-darwin-cross.sh` 为两个 darwin CPU 编译 FPC 自带的 `ffi` 单元，并从
  `DARWIN_SDK` 拷入 `libffi.tbd` 链接桩，于是 `make-darwin.sh` 会链到
  `/usr/lib/libffi.dylib`（已在两个 Mach-O 产物中确认）。Fun 层把**只差库名**
  的后端改成 `lib-*-unx.fun`（Linux + macOS），`lib-*-lnx.fun` 保留为 `use` 薄包装：
  os、cmdline、unicode、ado、ado-schema、xml、crypt、ajax、winsock、jsonrpc、orm-rpc。
  `lib-host.fun` 新增 `IsMac()`/`IsUnix()` 与库名助手 `LibC()`（`libc.so.6` vs
  `libSystem.B.dylib`）、`DyLib()`、`DyLibList()`。Darwin 专门修正：`.dylib`
  库名、`GetProcName` 改用 `proc_pidpath`、256 字节的 `struct utsname` 布局、
  Darwin 的 `sockaddr_in`（8 位 `sin_len`/`sin_family`）与套接字选项值、
  `__error`（而非 glibc 的 `__errno_location`）、`addrinfo` 的 `ai_addr` 偏移。
  `lib-zlib`、`lib-tcc` 补上 macOS 库名。仍为 Linux 专有：`lib-proc`（需
  sysctl/libproc）与 `lib-asm`（JIT/可执行内存；Apple Silicon 需 `MAP_JIT`）。
  本机无 macOS，运行时正确性未经验证；Linux 回归仍 91/91。
- macOS (Darwin) 交叉编译。新增 `src/prj/fun/bootstrap-darwin-cross.sh`（在 Linux 上
  搭出 FPC 3.2.2 的 x86_64-darwin / aarch64-darwin 交叉工具链）与
  `src/prj/fun/make-darwin.sh`（产出 `fun/funcmd-darwin-<cpu>`）。Mach-O 的汇编与
  链接经 `src/prj/fun/darwin/{clang,ld}` 两个 shim 转交 Zig 0.13 自带的 clang/lld，
  因此不需要 macOS SDK。引擎侧把只表示"非 Windows"的 `{$IfDef Linux}` 统一改为 FPC
  内建的 `UNIX`（Linux 行为不变，Darwin 也走同一分支），`'host'.arg()` 上报
  `os macos`，并让随仓库的 PCRE 外部声明在 Darwin 下加 `cdecl` 以生成 Mach-O 的
  前导下划线。该步只是"能编能链"的里程碑；Fun 层后端与 `getapi` 的 FFI 已在上面
  那条完成（见 `art/notes/macos-port.md`）。
- 手写汇编新增 AArch64 (ARM64) 后端。新增 `lib-asm-a64.fun` 及其指令表
  `asm-list-a64.fd`（仍走 `fun/lib/tools/make-asm-list.fun` 同一条构建链），
  输出定长、位域编码的 aarch64 指令：add/sub（立即数与移位寄存器）、逻辑
  （寄存器与立即数，含位掩码立即数编码器）、move wide、`mov` 别名、`csel`、
  装载/存储（无偏移、前后变址、寄存器偏移，以及 `stp`/`ldp` 成对）、分支与
  `ret`。本地标签与 `B`/`BL`/`B.cond` 偏移两遍解析；`mov` 立即数按汇编器
  的习惯选 movz/movn/orr/movk。该后端为显式启用（`Assembly = AssemblyA64();`），
  在非 aarch64 上拒绝运行。
- aarch64 指令缓存一致性：`lib-asm.fun` 在把代码拷入可执行内存后调用可选的
  `_asm_flush(ptr, len)` 钩子，`lib-asm-a64.fun` 把 libc 的 `__clear_cache`
  （回退 `cacheflush`、再回退 libgcc）绑到该钩子——不做刷新时 cpu 可能执行旧
  字节，且只在 aarch64 上发作。
- `lib-asm.fun` 增加两个后端共用的钩子：可覆写的 `ret_hex` 收尾（x86 `C3`、
  aarch64 `C0035FD6`）、下沉到基类的 `_ptr2hex`/`int2hex64`/`<name>` 回调地址
  解析，以及由 `Load()` 校验的每后端 `arch`。后端不会再静默执行异构机器码
  （此前 aarch64 会跑进 x86 字节导致 SIGILL）。
- `'host'.arg()` 在 AArch64 上正确上报 `cpu arch64`（`CPUARCH64` 分支此前拼错，
  落到了 `cpu64`）；aarch64 汇编器的 cpu 门禁即以该值为准。
- 测试：`fun/test/lib-asm-a64.fun` 对编码器做快照（其编码已与 keystone/gas
  汇编器逐字节比对），`fun/test/tools/asm-a64-diff.sh` 在装有
  `gcc-aarch64-linux-gnu` 时重跑该逐字节对拍。Linux 回归清单已加入该用例。

- 运行版本探测：版本号改到生成式 include `src/core/version.inc`（`funVersion`，数值
  YYYYMMDD；`funRelease`，人工维护的语言版本串），由 `fun.pas` 用 `{$I}` 引入。
  用纯 Fun 脚本重新生成：`fun src/prj/fun/gen-version.fun [YYYYMMDD] ["release"]`，
  不依赖 shell/git，Windows 与 Linux 同一条命令。不传日期就盖当天日期（发版时传显式日期保证可复现）。
  脚本可用两条路径探测当前解释器，且读的是同一个常量：`N.time()`（N 在 2010..2099 时返回
  `funVersion`）与 `'host'.arg()` 新增的 `version` 字段。此前该数字是 `_time` 里的硬编码
  字面量，`'host'.arg()` 也只有可读串 `fun`。回归 `lib-host-test.fun` 断言两条路径相等。
- 首次以开源形式发布 Fun 核心与标准库源码。
- 命令行 `funcmd` 现在把诊断信息写入 stderr，并在解析或运行时出错时返回非零退出码 (1)，
  使 `a.fun && b.fun`、CI 任务与 cron 告警不再把失败脚本当成成功。运行时错误前缀为
  `文件:行:`。函数调用栈（每帧一行 `  in 名称() (文件:行)`，由内向外，最多 10 帧）仅在
  定义了 `-dFunTraceback` 的构建中追加；默认构建只报出错命令，因此每次调用零开销。
  脚本正常输出（`?.`）仍走 stdout。内嵌 `fun.dll` 的 `Run` 返回码约定不变，`-gui`/非控制台
  运行与原先一样保持静默。诊断信息直接写操作系统标准错误句柄（不再用 RTL 的
  `StdErr`/`ErrOutput` 文本文件，Delphi 7 未声明这两个标识符），因此驱动在 Delphi 7
  与 Free Pascal 上都能原样编译。
- 把输入结尾视为隐式语句终结符：文件最后一条语句即使漏写结尾的 `;`，现在也会被解析并执行，
  不再被静默丢弃。此前词法层在输入结尾不产生任何 token，待归约的语句永远无法归约，脚本会以
  0 退出且没有任何输出（例如末行为 `?. x` 的程序什么都不打印）。改动只作用于输入结尾，
  语句之间漏写 `;` 仍然是语法错误。该逻辑位于词法运行时（`src/parse/lib/lexlib.pas`），
  不涉及任何生成的解析/词法表文件。
- 新增 `README.md`、`CONTRIBUTING.md`、`.gitignore`、`.gitattributes`。
- 加固字符串/列表下标与字节访问，杜绝越界内存访问：越界**写**改为抛异常，越界**读**返回安全
  默认值（`s[i]`、`.toByte`、`.fromByte`、`.toNum(ptr:)`、`.movs`、`.x`、`.toStr`、列表
  `@count`）。字符串赋值保持引用语义。
- 语言版本：9.0。
- 限制 JSON/FD 解析的嵌套深度。扫描本身是迭代的，但生成的树在释放、克隆与序列化时
  是递归的，因此攻击者提交数千层 `[`/`{` 的文档会使栈溢出导致进程崩溃（DoS）。现在
  嵌套超过 512 层会抛异常，而不再构建出无法使用的结构。
- 修复多行 `DObject.Get`：内嵌的 `Read` 会遮蔽 `args` 成员，取多于一行的结果时抛
  `@Fields not found`。取行循环改为读 `this.args`。
- 在 `libase.pas` 中新增控制台输入内建：`'line'.input([prompt])`、
  `'char'.input([prompt])`（终端上为原始模式的单键读取）与 `'all'.input([prompt])`。
  可选的第二个参数用于接收 `ok` 标志，表示本次是否读到内容；由于 Fun 中空串与 nil
  相等，存在空行时该标志是让读循环可靠结束的唯一方式。Linux 逐字节读取标准输入，
  三种模式都支持；Windows 上只按行读取（用 RTL 的 `ReadLn`），得到的文本直接是
  本构建的字符串编码（ANSI；Delphi 2009 为 Unicode），不会把多字节字符拆成字节。
- 为基本类型新增严格比较与类型号：`a.eq(b)` 仅在类型与值都相同时为真（`nil`/`0`/`''`/`false`
  互不相等，`'1' <> 1`，`1 <> 1.0`，字符串区分大小写），`a.type()` 返回可移植的逻辑类型号。
  编号对标 COM `VARENUM`（`VT_*`，即 Delphi `VType` 与 ADO `DataTypeEnum` 的底层表），并把运行时
  依赖平台的标签归一化：所有整型宽度 -> 3，所有浮点宽度 -> 5，所有字符串形态 -> 8。两者都位于
  `libase`，只作用于基本（非对象）值，宽松的 `=` 保持不变；`100+` 预留给 Fun 专有的对象类型。
- 为容器新增键探测：`s.@has(key)` 在列表或集合确实含有该键时为真，即使其值是 nil。
  `m[key]` 无法区分键不存在与值为 nil（两者都读作 nil），而 `key in m` 扫描的是值而非键，
  因此这是判断键是否存在的唯一方式。数字键（或全数字字符串，与 `m[key]` 的解析保持一致）
  指向列表槽位，其他键则是集合成员。它与 `@count`、`@each`、`@add` 等原生集合方法同在
  `libset`。
- 补齐标准库中一直漏列的内建方法说明：`lib-file` 的 `x.input(prompt, ok)`、`lib-type` 的
  `a.eq(b)` / `a.type()`（从本地手工增补的副本同步），以及 `lib-host` 的 `n.arg()` /
  `'host'.arg()` / `'defaultCodePage'.set(cp)`。仅注释改动，不影响行为。
- 修复 Free Pascal 下布尔与数字比较不对称的问题：variant 比较按操作数顺序做隐式转换，
  于是 `true = 1` 为假而 `1 = true` 为真（`<`/`>`、`<=`/`>=`、`<>` 同理）。`varComp` 现在
  把布尔与数字统一按数值类型比较，`true` 取 -1（`VARIANT_BOOL`，与 Delphi/COM `VarCmp` 一致），
  两种顺序结果一致。该分支仅在 FPC 下生效（`{$IfDef FPC}`）；Delphi 的 `VarCmp` 本就对称。
  由 fun/test/bool-num-cmp.fun 覆盖（本地套件：89/89）。
- `str.getJson(json: 2)` 现在真正校验 RFC 8259 的分隔符文法，而不只是「未闭合 /
  括号失衡 / 顶层残留」。用一个分隔符状态机取代原先的「冒号之后」标志：尾逗号
  （`{"a":1,}`）、首逗号 / 重复逗号（`[,1]`、`[1,,2]`）、缺逗号（`[1 2]`、
  `{"a":1 "b":2}`）、缺冒号 / 重复冒号（`{"a" 1}`、`{"a"::1}`）、`;`/`=` 分隔符、
  单引号 / 反引号串、`@` 日期、十六进制数（`0xff`）、`nil`、非字符串键
  （`{a:1}`、`{1:2}`、`{[1]:2}`）全部拒绝。收尾括号与打开的容器类型匹配
  （`[1,2}`、`{"a":1]`），顶层值完成后不容许任何残留（`{"a":1} 2`、
  `[1,2] "x"`），空串或纯空白报 `no JSON value`。裸标量现在是合法根
  （`20`、`"hi"`、`true`、`null`），旧的 strict 反而误拒。strict 字符串拒绝
  未转义控制字符并校验转义（`\uXXXX` 需 4 位十六进制；不强制 surrogate 配对）。
  数字有意保持宽松（`.5`、`03`、`1.` 仍接受，真实 JSON 里会出现；完全不含数字的
  记号，如单独的 `.` 或 `-`，则拒绝）；宽松模式 `json:true` 与 FD 解析逐字节不变。

## [9.0] - 2026

- 以数据为中心的脚本能力：内置 JSON 与 FD 数据格式、原生 list / set / tree 集合、内嵌 PCRE 正则。
- 解释器核心（值模型 / 对象系统 / 流程控制）、内建运行时库与 58 个标准库模块。
- 双形态构建：命令行 `funcmd` 与嵌入运行时 `fun.dll`。
- Delphi 2006/2009 与 Free Pascal 跨平台构建（Windows / Linux / ARM / WinCE）。
- 附带 IDE（`funide`）及示例应用（`notepad--`、`odbc-search`、基准测试）。
- 通过标准库支持运行时 C 编译（TCC）、JIT 与内联汇编。

> 注：本仓库在开源发布前已有长期的历史版本（可追溯到 2010 年）。由于历史提交未随源码迁移，此处的更新日志从开源首版开始记录。
