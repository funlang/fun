# syntax=docker/dockerfile:1
# Fun container images.
#   docker build -t funlang/fun:dev .                                # Debian
#   docker build --target distroless -t funlang/fun:dev-distroless . # distroless
# The release archive is downloaded from GitHub and verified against SHA256SUMS.
# TARGETARCH maps amd64/arm64 to the archive's x64/arm64 names.

ARG FUN_VERSION=9.5.10

# fetch: download, verify and trim the release tree
FROM debian:bookworm-slim AS fetch

ARG TARGETARCH
ARG FUN_VERSION

RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates curl tzdata; \
    rm -rf /var/lib/apt/lists/*; \
    case "${TARGETARCH:-amd64}" in \
      amd64) fun_arch=x64 ;; \
      arm64) fun_arch=arm64 ;; \
      *) echo "unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    asset="fun-v${FUN_VERSION}-linux-${fun_arch}.tar.gz"; \
    base="https://github.com/funlang/fun/releases/download/v${FUN_VERSION}"; \
    curl -fsSL --retry 5 --retry-all-errors -o "/tmp/${asset}" "${base}/${asset}"; \
    curl -fsSL --retry 5 --retry-all-errors -o /tmp/SHA256SUMS "${base}/SHA256SUMS"; \
    line="$(awk -v a="${asset}" '$2 == a { print; exit }' /tmp/SHA256SUMS)"; \
    test -n "${line}"; \
    (cd /tmp && printf '%s\n' "${line}" | sha256sum -c -); \
    mkdir -p /opt; \
    tar -xzf "/tmp/${asset}" -C /opt; \
    mv "/opt/fun-v${FUN_VERSION}-linux-${fun_arch}/fun" /opt/fun; \
    cp "/opt/fun-v${FUN_VERSION}-linux-${fun_arch}/LICENSE" /opt/fun/LICENSE; \
    rm -rf /opt/fun/demo /opt/fun/demos /opt/fun/test "/tmp/${asset}" /tmp/SHA256SUMS; \
    test -x /opt/fun/fun; \
    test -f /opt/fun/lib/http-server.fun; \
    install -d -m 0755 -o 65532 -g 65532 /app

# distroless: smallest runtime, no shell and no git
FROM gcr.io/distroless/base-debian12:nonroot AS distroless

COPY --from=fetch /opt/fun /opt/fun
COPY --from=fetch /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=fetch /usr/share/zoneinfo /usr/share/zoneinfo
COPY --from=fetch --chown=65532:65532 /app /app

ENV PATH=/opt/fun:$PATH \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    FUN_HOME=/tmp/.fun

WORKDIR /app
USER 65532:65532
STOPSIGNAL SIGTERM
ENTRYPOINT ["/opt/fun/fun"]

# debian: default runtime, includes a shell and optional git
FROM debian:bookworm-slim AS debian

ARG WITH_GIT=0

RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates tzdata passwd; \
    if [ "${WITH_GIT}" = "1" ]; then \
      apt-get install -y --no-install-recommends git; \
    fi; \
    rm -rf /var/lib/apt/lists/*; \
    groupadd --gid 10001 fun; \
    useradd --uid 10001 --gid fun --create-home --home-dir /home/fun --shell /usr/sbin/nologin fun; \
    install -d -m 0755 -o fun -g fun /app

COPY --from=fetch /opt/fun /opt/fun

ENV PATH=/opt/fun:$PATH \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    FUN_HOME=/home/fun/.fun

WORKDIR /app
USER 10001:10001
STOPSIGNAL SIGTERM
ENTRYPOINT ["/opt/fun/fun"]
