# Fun 主控文档 (ROADMAP)

> 这是 Fun 的**唯一状态来源**。设计、证据和历史背景放在 `art/notes/` 与 `known-issues/`，
> 本文只维护当前基线、优先级、技术债和发版门槛。
> `art/notes/` 和 `known-issues/` 是维护者本地笔记，不在公开仓库；CI 只校验仓库内路径。
>
> 最近更新：2026-12-29
> 基线：Fun 9.5.10（tag `v9.5.10`）

## 0. 当前基线

- **版本**：基线 9.5.10；`src/core/version.inc` 已预置下一版本 `funRelease = '9.6.0'`，nightly 按 9.6.0 发布。
- **回归**：Linux `150/150`（`sh fun/test/run-linux-regression.sh`）。
- **标准库**：`fun/lib` 共 129 个 `.fun`，98 个候选模块，本机可加载 93 个
  （`sh fun/test/lib-loadcheck.sh`；5 个 FAIL 为 Windows 概念或 macOS 后端）。
- **平台**：Linux x86_64 / arm64、macOS x64 / arm64、Windows x64（FPC）；
  Delphi/Win32 人工验证。LoongArch64 / riscv64 为预发布目标。
- **CI**：`regression` 覆盖 6 个构建作业（4 个 POSIX 平台 + linux-safe + windows-x64），
  其中 5 个发布平台额外构建 `funcmd-mt` 并跑 worker 测试；`loongarch`/`riscv64`
  预发布作业同样构建 `funcmd-mt` 并在 qemu 下跑 `lib-worker-test`；`docs` 检查本文件。
- **能力链**：ffi → 同步文件 IO → 进程 → 网络 → 数据库；另有 C/JIT/汇编、
  HTTP/WebSocket 单线程事件循环、safe 构建。

## 1. 正在进行 (NOW)

| ID | 事项 | 状态 | 优先级 | 验收 | 关联 |
|---|---|---|---|---|---|
| （空） | | | | | |

## 2. 下一步 (NEXT)

| ID | 事项 | 状态 | 优先级 | 验收 | 关联 |
|---|---|---|---|---|---|
| P-18 | Android 支持：嵌入与宿主 | OPEN | P1 | 交叉构建 arm64-v8a / armeabi-v7a 的运行时共享库与 JNI 薄桥；fun-ui 增 Android WebView 宿主，jCAL/jRET 走通，处理前后台与生命周期；真机跑通示例与 worker | fun-ui 仓库、`fun/lib` |
| P-19 | iOS 支持：嵌入与宿主 | OPEN | P1 | 交叉构建 arm64 静态库/Framework 与 WKWebView 宿主；iOS 版只带解释器，关闭 TCC/JIT/内联汇编/裸内存并给出能力清单；真机验收 | fun-ui 仓库、`fun/lib` |
| S-17 | 语言服务 (LSP) | OPEN | P1 | 复用解析器与本体，提供诊断、补全、悬停、跳转定义与函数签名；VS Code 与通用 LSP 客户端可用 | `fun/lib`、`ontology` |
| S-18 | 包仓库与镜像 | OPEN | P2 | 给 `fun package` 加远端索引、搜索、发布、哈希与签名校验、可切换镜像；除 tidy 外仍不联网 | `docs/tooling.zh.md` |
| S-19 | WebAssembly 目标 | OPEN | P2 | 产出 wasm32 解释器或先经 C 转译，提供最小宿主 API；浏览器跑通 JSON/FD 与 HTTP 客户端示例 | `src/core`、`fun/lib` |

## 3. 以后 (LATER)

| ID | 事项 | 状态 | 优先级 | 验收 | 关联 |
|---|---|---|---|---|---|
| S-20 | 可选类型标注与检查 | OPEN | P3 | 不改变动态语义的注解语法与离线检查命令，覆盖函数签名、类字段与集合元素 | `fun/lib` |
| S-21 | 解释器热点加速 | OPEN | P2 | 字节码/线程化分派或热点 JIT；JSON 解析、循环、FFI 调用基准有公开收益，语义回归不变 | `src/core` |
| S-03 | `#!fun` 经 tcc 编译 | DEFERRED | P2 | 先做数值/字符串/函数/控制流子集，再做模块导入 | `art/notes/todo.md` |
| S-05 | create-fun-app 脚手架 | OPEN | P3 | Fun 后端 + z-data 前端 + 一体发布 | `art/notes/todo.md` |
| S-07 | funcally AI agent | OPEN | P3 | 基于沙箱、CLI、HTTP 的 agent | `art/notes/todo.md` |
| S-15 | Windows 32 位 Unicode/Delphi 与非 ASCII 端到端 | OPEN | P3 | 人工验证 Delphi/Win32 宽字符命令行；补非 ASCII 参数、`cwd`、可执行路径的 Windows 端到端用例 | `fun/lib/process.fun`，S-13 |
| S-16 | jsbox nsjail/无 bwrap 路径 | OPEN | P3 | 在 Linux 上提供不依赖宿主机 bubblewrap 的网络/挂载隔离，或接入 nsjail；保持失败可见与自动回退 | `src/prj/fun/jsbox/README.md`，S-10 |

## 4. 技术债台账

| ID | 区域 | 优先级 | 状态 | 说明 | 证据 |
|---|---|---|---|---|---|
| K-01 | 内核 | P3 | OPEN | H-09 `_eval` 的 `$@@` 整体重扫 | 本地 hazards 清单 |
| K-02 | 内核 | P2 | OPEN | H-05 `div/mod 0` 抛 RTL `EDivByZero`，按兼容保留 | 本地 hazards 清单 |
| K-03 | 内核 | P2 | OPEN | H-06 Delphi/32 位与 Int64 极值边界未复测 | 本地 hazards 清单 |
| D-02 | 数据 | P2 | OPEN | FD fixed-length binary 跨端退化为文本 | `art/notes/data-format-alignment.md` |
| D-03 | 数据 | P2 | OPEN | 命名时区已改为读取宿主 TZif（不内置 tzdata）；Windows 无 IANA 树，仍只支持 UTC/local/固定偏移 | `fun/lib/lib-datetime.fun`，D-02 |
| D-05 | 数据 | P3 | OPEN | FD/JSON 其余低风险一致性项 | `art/notes/data-format-alignment.md` |
| P-02 | 平台 | P2 | OPEN | `lib-os` 全量 host 分派器未做 | `art/notes/library-port-plan.md` |
| P-03 | 平台 | P2 | OPEN | `lib-message`/`lib-async`/`lib-jsasync` 仍依赖消息泵或线程 | `art/notes/linux-capabilities.md` |
| P-06 | 平台 | P3 | OPEN | `lib-os` B 档（GetIPs/inotify 等）未做 | `art/notes/linux-capabilities.md` |
| P-07 | 机器码 | P2 | OPEN | `asm-list` 的 x86-64 表覆盖不全 | `art/notes/arch-machine-code-plan.md` |
| P-13 | Windows/ARM | P3 | OPEN | win-arm64 因 FPC 生成物在真机 `0xC0000005` 崩溃（#42048/#42091）；已备交叉脚本与 bring-up，待 FPC 修复接回 nightly | `src/prj/fun/make-win-arm64.sh`、`.github/workflows/winarm64.yml` |
| P-15 | macOS 分发收尾 | P2 | OPEN | 正式 `codesign`/公证、Apple TCC 授权、物理机抽查 | `art/notes/macos-port.md` |
| P-16 | LoongArch 发布与真机 | P3 | OPEN | 已有独立 loongarch CI、打包与 nightly 资产、asm live 验收；剩余 TCC 龙芯后端策略与整包真机验收 | `art/notes/loongarch-port-assessment.md` |

## 5. 接受 / 不做 / 已完成

> 终态归档：DONE 表示已交付；WONTFIX / DEFERRED 表示明确不做或暂不做。
> 开放中的事项只保留在第 1-4 节。

### 5.1 已完成 (DONE)

| ID | 事项 | 状态 | 说明 |
|---|---|---|---|
| S-14 | Windows 交互式子进程 stdio | DONE | `process.start` 的 Windows 实现改用重叠命名管道承载 stdin：子进程继承读端，父进程持有可重叠写的服务端，未完成写由 `GetOverlappedResult` 轮询推进；stdout/stderr 仍是匿名管道，`write`/`closeStdin`/`read`/`readErr`/`poll`/`wait`/`kill` 与 Unix 句柄语义一致。`lib-process-test` 的 Windows 分支改为真实流式用例。`process.run` 仍用临时文件。 |
| S-02 | jsbox 沙箱运行器 | DONE | `fun-jsbox` 为唯一沙箱边界；Linux seccomp-bpf、Windows Job Object、macOS sandbox profile、桥接与测试已交付。剩余拆 S-10/S-11。 |
| S-09 | 流式/交互式子进程 stdio（Unix） | DONE | `process.start` 提供 `pid`/`write`/`closeStdin`/非阻塞 `read`/`readErr`/`poll`/`wait`/`kill`/`close`，含 stdin 背压与退出回收；Linux/macOS CI 通过。Windows 部分拆 S-14。 |
| S-10 | jsbox 网络与挂载隔离 | DONE | `lib-jsbox` 在 Linux 默认经 bubblewrap `--unshare-all --ro-bind / /` 运行 worker，网络/PID/IPC/UTS/cgroup 命名空间加只读根；`isolation` 选项与 `sandbox.isolation` 报告、自动回退和测试已落地。剩余见 S-16。 |
| S-13 | Windows Unicode 子进程命令行 | DONE | `process.run` 改用 `CreateProcessW`/`CreateFileW`/`GetTempPathW` 等，命令、参数、`cwd`、临时路径统一 UTF-8→UTF-16；Windows x64 CI 的进程与编码测试通过。剩余人工项见 S-15。 |
| S-06 | 用 fun-ui 重写 funide | DONE | IDE2：Fun 页面 + IDE2 调试器（`funcmd-ide2`）+ fun-ui 桥接与原生宿主；浏览器宿主与 GTK3/WebKitGTK、WKWebView 原生窗口在 Linux x86_64/arm64 与 macOS 上可用。旧 Delphi IDE 保留为 Windows 选项。 |
| P-01 | 平台/并发：worker 模型 | DONE | worker 独立解析 AST/CEnv，跨线程只走字符串/FD；`Shared`/`Channel`/`onDone`/`workerMapLimit`、常驻池与协作式取消已落地；5 个发布平台 CI 跑 `lib-worker-test`，发布包附带 fun-mt。 |
| P-17 | LoongArch64/riscv64 `fun-mt` | DONE | 交叉脚本支持 `FUN_THREADS=1`，两架构 qemu 下 `lib-worker-test` 72/72；CI 构建、测试并打包为 `fun-mt`。 |
| S-04 | 站点 PHP 用 Fun 重写 | DONE | 页面与接口全部迁到 Fun，PHP-FPM 停用，nginx 反代旧 URL。 |
| K-04 | 循环集合深拷贝递归溢出 | DONE | `CEnv` clone 栈 + `CSet.clone`；`fun/test/clone-cycle-test.fun` 覆盖。 |
| D-04 | 跨 JS 大整数精度 | DONE | `lib-jsbox` 把超出 ±(2^53-1) 的 Fun `Int64` 转为十进制字符串，JS `BigInt` 结果同法返回；值精确，仅类型变为字符串。core FD/JSON 仍按宿主类型。 |
| S-12 | 子进程树终止 | DONE | `process.run(tree: true)`：Unix 独立进程组 + 组信号；Windows 挂起创建 + `KILL_ON_JOB_CLOSE` Job Object + 恢复。默认关闭以保留原信号语义；`lib-process-test` 与本体 `fun_run` 已使用。 |
| S-11 | jsbox Windows/macOS 沙箱验证 | DONE | CI 的 jsbox 用例断言 `sandbox.kind`：Linux seccomp、macOS sandbox profile、Windows Job Object；沙箱安装失败不再静默降级。 |
| P-05 | 第二数据库后端：unixODBC | DONE | MySQL/PostgreSQL 等经 unixODBC 接入（与 P-11 同一交付）。 |
| P-11 | unixODBC 后端 | DONE | `lib-ado-unx` 自动分派 `odbc:`/`DRIVER=`/`DSN=`；参数、事务、OpenSchema 齐全，CI 跑 `run-ado-odbc.sh`。 |
| P-09 | LoongArch 解释器/标准库/汇编后端 | DONE | 交叉构建与 musl 全栈跑通；`lib-asm-loongarch64` 编码器经 GNU as 差分与 QEMU 验证。收尾见 P-16。 |
| P-08 | macOS 运行时复验 | DONE | CI 原生 macOS x64/arm64 跑完整套件，含 `MAP_JIT` 与 FFI 回调。签名/TCC 见 P-15。 |
| P-14 | macOS 构建与运行时接入 | DONE | x64/arm64 引擎、`lib-proc-darwin`、`libtcc.dylib` 与 ad-hoc 签名完成。剩余归 P-15。 |
| Q-01 | `lib-ado-schema.Filter` 丢外键 | DONE | ORM `@Parent`/`@Children` 走 OpenSchema，Windows/Unix 均恢复外键。 |
| Q-02 | `lib-fd`/`lib-bnf` 已知功能项 | DONE | 重名组已修，其余功能项关闭。 |
| Q-03 | Windows `make-*.bat` 的 `-dRegexx` | DONE | 改为 `-dRegex -dPCRE_WinDLL`。 |
| Q-05 | safe 模式只接 Linux 构建脚本 | DONE | `SAFE=...` 覆盖 Linux aarch64、macOS 原生/交叉与 win64。 |
| P-04 | 平台 | DONE | `lib-icmp` Unix 后端：`lib-icmp-unx.fun` 优先用 ICMP DGRAM socket（Linux 无特权 ping group / macOS 无需 root），不可用时回退 RAW socket（需 root/CAP_NET_RAW）；剥离 IPv4 头并按 id/seq 匹配回包，返回与 Windows 版同形的 `Status`/`IP`/`Time`/`Size`/`Data`（超时 11010，开不了 socket 返回空）。macOS 原生与 Linux 实机验证；`lib-icmp-test.fun` 以 smoke 进回归，Windows `--portable` 跳过。 |

### 5.2 接受 / 不做 (WONTFIX / DEFERRED)

| ID | 事项 | 状态 | 说明 |
|---|---|---|---|
| X-01 | 短期不设 Delphi 编译器 CI | WONTFIX | GitHub 不适合引入非开源 Delphi；人工验证。 |
| X-02 | Windows UI/registry/trayicon/message 不移植 | WONTFIX | Windows 概念，Linux/macOS 无干净等价物。 |
| X-03 | `move` / `toNum(ptr:-1)` 保持不安全 | WONTFIX | 裸内存原语，由 `-safe` 按 MEM 类拦截。 |
| X-04 | H-07 递归求值栈 | WONTFIX | 16M 栈当前够用。 |
| X-05 | writer 15 位浮点输出 | WONTFIX | 可读性优先，接受细小往返差异。 |
| X-06 | 重复键 last-wins、孤立 surrogate 不额外拒绝 | WONTFIX | 与 RFC 8259 / JSON.parse 一致。 |
| X-07 | `compile(inline: true)` 是词法内联 | WONTFIX | 可读写调用方状态；需要隔离时用非 inline 或传状态容器。 |
| X-08 | `str.sha256()` 的 Pascal 内置实现 | DEFERRED | 正常构建走 libcrypto/CryptoAPI/CommonCrypto；纯 Fun 版正确但约 12 ms/KB。 |
| P-10 | Linux aarch64 交叉产物补齐 regex/FFI | WONTFIX | 交叉产物只用于开发验证；正式发布用 CI 原生 linux-arm64。 |
| X-09 | 函数出口 `result` 不自动初始化 | WONTFIX | 出口由程序员管理，不提供默认值，与参数入口缺省为 `nil` 不同；`result` 复用栈槽，函数入口需自行写 `result = nil` / `0`。 |

## 6. 发版检查

- [ ] `sh fun/test/run-linux-regression.sh` 全绿，更新第 0 节回归数字。
- [ ] `sh fun/test/lib-loadcheck.sh`，更新第 0 节可加载数字。
- [ ] `src/core/version.inc` 与 `CHANGELOG.md` 版本一致。
- [ ] NOW/NEXT 已复核，完成项移出，技术债状态已翻转。
- [ ] `sh src/prj/fun/check-roadmap.sh` 通过。
- [ ] 按 `RELEASING.md` 打 annotated tag，不用裸 tag。

## 7. 变更记录

> 详细历史见 `CHANGELOG.md` 与 git；这里只留影响当前基线的里程碑。

- 2026-12-29：补 2027 方向。NEXT 增 Android/iOS 支持（P-18/P-19）、LSP 语言服务
  （S-17）、包仓库与镜像（S-18）、WebAssembly 目标（S-19）；LATER 增可选类型标注
  与检查（S-20）、解释器热点加速（S-21）。技术债 K-05 决定不自动初始化 `result`：
  函数出口由程序员管理，不提供默认值，与参数入口缺省为 `nil` 不同（归入 X-09）。
- 2026-12-25：`process.start` 在 Windows 用重叠命名管道实现流式 stdin（S-14 完成），
  `write`/`closeStdin`/`poll`/`wait`/`kill` 与 Unix 同语义；`process.run` 仍用临时文件。
- 2026-12-20：发布 9.5.10。新增 `lib-datetime`（UTC/偏移/IANA 时区）与 RFC 9557
  解析、`cron` 时区调度；`lib-icmp` 支持 Linux/macOS；`UUID7()` 同毫秒单调；
  `fun pack` 写入并校验 CRC32；`http-server` 支持 WebSocket 路由、RFC 7230
  framing、响应格式与内容协商；`lib-asm-a64` 增补第三批指令。回归 `148/148`，
  加载 `91/96`。
- 2026-12-06：发布 9.5.9。新增 `lib-mcp` 与 MCP inputSchema/outputSchema 校验、
  SSE/resources；jsbox 增加 Linux bubblewrap 隔离、大整数精确边界与 `log`
  通道；`process.start` 提供 Unix 流式 stdio，`process.run` 支持进程树终止，
  Windows 子进程改用宽字符 API；`package.fun` 支持最低版本依赖；aarch64
  JIT 分派与两批整数指令落地。回归 `145/145`，加载 `89/95`。
- 2026-11-29：发布 9.5.8。新增 `smtp` 与 `tls` 客户端、`UUID7`、`PathMatch`、
  `UrlParse`/`UrlBuild`、worker 常驻池与协作式取消；`getapi` 支持 musl 库名
  解析与 Unix 宽字符串；linux-x64/arm64 发布产物改为 glibc 2.17/2.28 容器
  构建。S-06 完成：fun-ui 重写的 IDE2 已覆盖浏览器与原生窗口，Linux
  x86_64/arm64 与 macOS 均可用。回归 `143/143`，加载 `86/92`。
- 2026-11-23：linux-x64 发布产物的 glibc 地板从 2.34 降到 2.17（manylinux2014
  容器构建，PCRE/libffi 静态链入），linux-arm64 降到 2.28（manylinux_2_28），
  覆盖麒麟 V10 / 统信 UOS；FPC 安装补齐 utils-fpcmkcfg 与 ppc 编译器链接；
  glibc 地板写入 capabilities.json 与发布页；`getapi` 支持 musl 库名解析与
  Unix 宽字符串 `'w'`。回归 `141/141`。
- 2026-11-22：发布 9.5.7。P-01/P-17 完成（常驻池、协作式取消、LoongArch64/riscv64 `fun-mt`）。回归 `139/139`，加载 `84/90`。
- 2026-11-15：发布 9.5.6。traceback、`lib-cron`、LoongArch nightly、`fun package tidy`。回归 `137/137`。
- 2026-11-10：P-09/P-08 完成：LoongArch asm 后端与 macOS 原生 runner 复验。
- 2026-11-08：发布 9.5.5。jsbox、JSON Schema v0.x、unixODBC、站点 PHP→Fun。
- 2026-11-02：S-01 关闭；流式/交互式子进程 stdio 拆为 S-09。
