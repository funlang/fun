#!/bin/sh
# Build and smoke-test a Fun container image.
#
#   sh docker/smoke.sh
#   TARGET=distroless sh docker/smoke.sh
#   FUN_VERSION=9.5.10-nightly.20261208 sh docker/smoke.sh
#   PLATFORM=linux/amd64 sh docker/smoke.sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
VERSION="${FUN_VERSION:-9.5.10}"
TARGET="${TARGET:-debian}"
PLATFORM="${PLATFORM:-linux/$(uname -m | sed 's/x86_64/amd64/; s/aarch64/arm64/')}"
IMAGE="fun:smoke-${TARGET}-$(printf '%s' "$PLATFORM" | tr '/' '-')"

echo "smoke: building $IMAGE from $VERSION ($PLATFORM, target $TARGET)"
docker build \
  --platform "$PLATFORM" \
  --target "$TARGET" \
  --build-arg "FUN_VERSION=$VERSION" \
  -t "$IMAGE" \
  "$ROOT"

echo "smoke: checking the interpreter banner"
docker run --rm "$IMAGE" | grep -q "Fun " || {
  echo "smoke: interpreter did not print its banner" >&2
  exit 1
}

echo "smoke: running docker/hello.fun"
out=$(docker run --rm --tmpfs /tmp -v "$ROOT:/app:ro" "$IMAGE" /app/docker/hello.fun)
[ "$out" = "hello from Fun in Docker" ] || {
  echo "smoke: unexpected output: $out" >&2
  exit 1
}

echo "smoke: ok ($TARGET, $PLATFORM, $VERSION)"
