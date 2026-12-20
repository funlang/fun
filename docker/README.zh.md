# Fun 容器镜像

Fun 的官方风格容器镜像。镜像包含解释器、标准库、`fun-mt`、`fun-safe` 和
`libtcc.so`，不包含示例、测试、文档和 Delphi IDE。

## 快速开始

```sh
docker run --rm funlang/fun:latest
docker run --rm -v "$PWD:/app:ro" funlang/fun:latest /app/hello.fun
docker run --rm -v "$PWD:/app" -w /app funlang/fun:latest run
```

入口是 `/opt/fun/fun`。不传参数运行镜像会打印版本和用法。

## 构建

```sh
# 默认 Debian 运行时
docker build -t funlang/fun:dev .

# distroless 运行时
docker build --target distroless -t funlang/fun:dev-distroless .

# 固定版本
docker build --build-arg FUN_VERSION=9.5.10 -t funlang/fun:9.5.10 .
```

构建时从 GitHub 下载发布包，并用发布页的 `SHA256SUMS` 校验。
`TARGETARCH` 会把 Docker 的 `amd64`/`arm64` 映射到发布包的 `x64`/`arm64`。

## 变体

| 目标 | 基础镜像 | 约体积 | 用途 |
|---|---|---|---|
| `debian`（默认） | `debian:bookworm-slim` | 约 156 MB | 通用、有 shell、可跑子进程和 git |
| `distroless` | `gcr.io/distroless/base-debian12:nonroot` | 约 57 MB | 生产服务、攻击面小 |

Debian 变体以 UID/GID `10001` 运行，`FUN_HOME=/home/fun/.fun`。
distroless 变体以 `65532:65532` 运行，`FUN_HOME=/tmp/.fun`。

需要 `fun package` 的 git 时：

```sh
docker build --build-arg WITH_GIT=1 -t funlang/fun:dev-git .
```

## 标签

- `9.5.10`、`9.5`、`9`、`latest`：Debian 变体。
- `9.5.10-debian`：显式 Debian 变体。
- `9.5.10-distroless`、`9.5-distroless`、`9-distroless`、`latest-distroless`：distroless 变体。
- `nightly`、`nightly-distroless`：最新 nightly。

## Compose

```sh
docker compose -f docker/compose.yaml run --build --rm hello
docker compose -f docker/compose.yaml --profile http up --build http
```

示例以只读方式挂载仓库，丢掉所有 capability，开启
`no-new-privileges`，并把 `/tmp` 设为 tmpfs。`http` profile 会运行
`docker/http-hello.fun`，监听 8080。

## 打包应用

`docker/app.Dockerfile` 是一个多阶段示例：

```sh
docker build -f docker/app.Dockerfile -t myapp .
```

它在 Debian 镜像里执行 `fun pack`，把单文件可执行程序复制到 distroless
运行时。如果应用在运行时使用 C 编译器、JIT 或 `asm-list`，需要额外复制
`/opt/fun/libtcc.so` 和对应的 `asm-list` 文件，或者直接用
`funlang/fun` 镜像，不要用 distroless。

## 注意事项

- **glibc，不是 musl。** Linux 构建链接 glibc，不支持 Alpine。
- **distroless 没有 shell。** `process.run` 调 `/bin/sh`、`fun package` 需要
  git 时，请用 Debian 变体。
- **`/tmp` 必须可写。** 多个功能会写临时文件。像 compose 示例那样挂一个
  tmpfs 到 `/tmp`。
- **包缓存。** distroless 的 `FUN_HOME` 指向 `/tmp/.fun`。需要跨重启保留
  缓存时，挂一个卷，或把 `FUN_HOME` 设到可写路径。
- **jsbox。** Linux 沙箱在可用时走 bubblewrap。镜像没有安装
  `bubblewrap`，需要隔离 worker 时在 Debian 派生镜像里加。
- **TLS。** 两个变体都带 CA 证书。自定义的 `app.Dockerfile` 从构建阶段
  复制证书。
- **时区。** 两个变体都带 `tzdata`。
- **未公证。** 这些是 Linux 镜像，macOS 签名是另一条线。

## 发布

`.github/workflows/docker.yml` 会在稳定版发布、nightly 发布和每日定时任务
时构建 `linux/amd64` 与 `linux/arm64`。只有设置了
`DOCKER_USERNAME` 和 `DOCKERHUB_TOKEN` 才会推送。

手动构建但不推送：

```sh
gh workflow run docker.yml -f version=9.5.10 -f push=false
```

正式发布时，在 Docker Hub 建 `funlang/fun`，加两个 secret，再跑 workflow。
镜像会带 SBOM 和 provenance。

## 冒烟测试

```sh
sh docker/smoke.sh
TARGET=distroless sh docker/smoke.sh
FUN_VERSION=9.5.10-nightly.20261208 sh docker/smoke.sh
```
