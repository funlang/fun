# Fun containers

Official-style container images for Fun. The image contains the interpreter,
the standard library, `fun-mt`, `fun-safe` and `libtcc.so`. It does not contain
the examples, tests, docs or the Delphi IDE.

## Quick start

```sh
docker run --rm funlang/fun:latest
docker run --rm -v "$PWD:/app:ro" funlang/fun:latest /app/hello.fun
docker run --rm -v "$PWD:/app" -w /app funlang/fun:latest run
```

The entrypoint is `/opt/fun/fun`. Running the image with no arguments prints
the interpreter banner and usage.

## Build

```sh
# Default Debian runtime
docker build -t funlang/fun:dev .

# Distroless runtime
docker build --target distroless -t funlang/fun:dev-distroless .

# Pin a release
docker build --build-arg FUN_VERSION=9.5.10 -t funlang/fun:9.5.10 .
```

The build downloads the release archive from GitHub and verifies it against
the release `SHA256SUMS`. `TARGETARCH` selects `x64` or `arm64`.

## Variants

| Target | Base | Approx size | Use |
|---|---|---|---|
| `debian` (default) | `debian:bookworm-slim` | ~156 MB | General use, shell, subprocesses, `git` |
| `distroless` | `gcr.io/distroless/base-debian12:nonroot` | ~57 MB | Production services, no shell |

The Debian image runs as UID/GID `10001`, with `FUN_HOME=/home/fun/.fun`.
The distroless image runs as `65532:65532`, with `FUN_HOME=/tmp/.fun`.

To install `git` in the Debian image for `fun package`:

```sh
docker build --build-arg WITH_GIT=1 -t funlang/fun:dev-git .
```

## Tags

- `9.5.10`, `9.5`, `9`, `latest`: the Debian variant.
- `9.5.10-debian`: explicit Debian variant.
- `9.5.10-distroless`, `9.5-distroless`, `9-distroless`, `latest-distroless`: the distroless variant.
- `nightly`, `nightly-distroless`: the newest nightly.

## Compose

```sh
docker compose -f docker/compose.yaml run --build --rm hello
docker compose -f docker/compose.yaml --profile http up --build http
```

The example mounts the repository read-only, drops all capabilities, sets
`no-new-privileges`, and uses a temporary `/tmp`. The `http` profile runs
`docker/http-hello.fun` on port 8080.

## Package an application

`docker/app.Dockerfile` is a multi-stage example:

```sh
docker build -f docker/app.Dockerfile -t myapp .
```

It runs `fun pack` in the Debian image and copies the single executable into a
distroless runtime. If the application uses runtime C, JIT or `asm-list`, copy
`/opt/fun/libtcc.so` and the relevant `asm-list` files as well, or use the
normal `funlang/fun` image instead of distroless.

## Notes

- **glibc, not musl.** The Linux build links glibc, so Alpine is not supported.
- **No shell in distroless.** `process.run` that invokes `/bin/sh` and
  `fun package` that needs `git` require the Debian image.
- **`/tmp` must be writable.** Several features use temporary files. Mount a
  tmpfs at `/tmp`, as the compose example does.
- **Package cache.** In the distroless image `FUN_HOME` points at `/tmp/.fun`.
  Mount a volume there, or set `FUN_HOME` to a writable path, if the cache must
  survive a restart.
- **jsbox.** The Linux sandbox uses bubblewrap when available. The image does
  not install `bubblewrap`; add it in a derived Debian image if you need the
  isolated worker path.
- **TLS.** Both variants include CA certificates. The custom `app.Dockerfile`
  copies them from the builder stage.
- **Time zone.** Both variants include `tzdata`.
- **Not notarized.** These are Linux images; macOS signing is separate.

## Publishing

The workflow `.github/workflows/docker.yml` builds `linux/amd64` and
`linux/arm64` on stable releases, nightly releases, and a daily schedule. It
pushes only when `DOCKER_USERNAME` and `DOCKERHUB_TOKEN` are set.

Manual build without pushing:

```sh
gh workflow run docker.yml -f version=9.5.10 -f push=false
```

To publish, create `funlang/fun` on Docker Hub, add the two secrets, and run the
workflow. The images include SBOM and provenance attestations.

## Smoke test

```sh
sh docker/smoke.sh
TARGET=distroless sh docker/smoke.sh
FUN_VERSION=9.5.10-nightly.20261208 sh docker/smoke.sh
```
