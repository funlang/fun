# syntax=docker/dockerfile:1
#
# Build a Fun application into a single executable, then copy it into a
# distroless runtime. Run this from the application directory:
#
#   docker build -f /path/to/fun/docker/app.Dockerfile -t myapp .
#
# The application must have src/main.fun, or pass another entry point:
#
#   docker build --build-arg FUN_ENTRY=src/server.fun -t myapp .
#
# If the application uses the runtime C compiler or asm-list at run time,
# copy /opt/fun/libtcc.so and asm-list files as well, or base the final image
# on funlang/fun instead of distroless.

ARG FUN_VERSION=9.5.10

FROM funlang/fun:${FUN_VERSION} AS build

ARG FUN_ENTRY=src/main.fun

WORKDIR /src
COPY . .
RUN fun pack "${FUN_ENTRY}" -o /tmp/app

FROM gcr.io/distroless/base-debian12:nonroot

COPY --from=build /tmp/app /app
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /usr/share/zoneinfo /usr/share/zoneinfo

ENV FUN_HOME=/tmp/.fun
USER 65532:65532
STOPSIGNAL SIGTERM
ENTRYPOINT ["/app"]
