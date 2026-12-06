// Copyright (c) 2026 Zhang Weidong <zwd@funlang.org>
// SPDX-License-Identifier: MIT
//
// fun-jsbox: one-shot, JSON-only JavaScript sandbox worker.
//
// Protocol (stdin -> stdout):
//
//   {"protocol":1,"op":"eval","code":"...","input":<json>,
//    "limits":{"timeout_ms":200,"memory_bytes":4194304,"output_bytes":262144},
//    "seed":1,"now_ms":0}
//
// The worker evaluates `code` as the body of
//
//   (function(input){"use strict"; ... })
//
// and writes exactly one JSON object to stdout. Diagnostics never go to
// stdout. A non-eval request is rejected. The parent (Fun) is expected to
// enforce its own timeout and to treat the worker as untrusted.
//
// This file intentionally does not link quickjs-libc: no console, no module
// loader, no file/process APIs. The host capabilities are `input` and a
// bounded `log(...)` diagnostic channel; the result channel is `return`.
// Logged text is returned in the response `logs` field (never on our stdout)
// and is capped by limits.logs_bytes.

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <ctype.h>
#include <errno.h>
#include <stddef.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#else
#include <signal.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <unistd.h>
#ifdef __linux__
#include <fcntl.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#endif
#ifdef __APPLE__
#include <sandbox.h>
#endif
#endif

#include "quickjs.h"

#define JSBOX_PROTOCOL 1

#define JSBOX_STR2(x) #x
#define JSBOX_STR(x) JSBOX_STR2(x)
#define JSBOX_ENGINE_VERSION \
    JSBOX_STR(QJS_VERSION_MAJOR) "." JSBOX_STR(QJS_VERSION_MINOR) "." JSBOX_STR(QJS_VERSION_PATCH)

#define DEFAULT_TIMEOUT_MS 200
#define DEFAULT_MEMORY_BYTES ((int64_t)4 * 1024 * 1024)
#define DEFAULT_OUTPUT_BYTES ((int64_t)256 * 1024)
#define DEFAULT_LOGS_BYTES ((int64_t)8 * 1024)

#define HARD_INPUT_BYTES ((int64_t)16 * 1024 * 1024)
#define HARD_DRAIN_BYTES ((int64_t)64 * 1024 * 1024)
#define HARD_TIMEOUT_MS ((int64_t)10000)
#define HARD_MEMORY_BYTES ((int64_t)64 * 1024 * 1024)
#define HARD_OUTPUT_BYTES ((int64_t)4 * 1024 * 1024)
#define HARD_LOGS_BYTES ((int64_t)1024 * 1024)

#define HOST_MEMORY_BYTES ((size_t)64 * 1024 * 1024)
#define HOST_STACK_BYTES ((size_t)2 * 1024 * 1024)

#ifndef SECCOMP_RET_KILL_PROCESS
#define SECCOMP_RET_KILL_PROCESS SECCOMP_RET_KILL
#endif

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} Buf;

typedef struct {
    char kind[24];
    char name[64];
    char *message;
    char *stack;
    int line;
    int column;
    int retryable;
} Err;

typedef struct {
    int64_t deadline_ms;
    int timed_out;
} Deadline;

typedef struct {
    char *code;
    size_t code_len;
    char *input;
    size_t input_len;
    int64_t timeout_ms;
    int64_t memory_bytes;
    int64_t output_bytes;
    int64_t logs_bytes;
    uint32_t seed;
    int64_t now_ms;
} Request;

static int g_seccomp_on = 0;
static const char *g_sandbox_kind = "none";
static Buf g_logs;
static size_t g_logs_cap = 0;
static int g_logs_truncated = 0;

static int64_t now_ms(void)
{
#ifdef _WIN32
    return (int64_t)GetTickCount64();
#else
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
#endif
}

static void *xmalloc(size_t n)
{
    void *p = malloc(n ? n : 1);
    if (!p) {
        fputs("fun-jsbox: out of memory\n", stderr);
        exit(2);
    }
    return p;
}

static void *xrealloc(void *p, size_t n)
{
    void *q = realloc(p, n ? n : 1);
    if (!q) {
        fputs("fun-jsbox: out of memory\n", stderr);
        exit(2);
    }
    return q;
}

static char *xstrndup(const char *s, size_t n)
{
    char *p = xmalloc(n + 1);
    memcpy(p, s, n);
    p[n] = '\0';
    return p;
}

static void buf_reserve(Buf *b, size_t extra)
{
    size_t need = b->len + extra + 1;
    if (need <= b->cap)
        return;
    size_t cap = b->cap ? b->cap : 256;
    while (cap < need)
        cap *= 2;
    b->data = xrealloc(b->data, cap);
    b->cap = cap;
}

static void buf_append(Buf *b, const char *s, size_t n)
{
    buf_reserve(b, n);
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
}

static void buf_puts(Buf *b, const char *s)
{
    buf_append(b, s, strlen(s));
}

static void buf_putc(Buf *b, char c)
{
    buf_reserve(b, 1);
    b->data[b->len++] = c;
    b->data[b->len] = '\0';
}

static void buf_printf(Buf *b, const char *fmt, ...)
{
    char tmp[512];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(tmp, sizeof(tmp), fmt, ap);
    va_end(ap);
    if (n < 0)
        return;
    if ((size_t)n >= sizeof(tmp))
        n = (int)sizeof(tmp) - 1;
    buf_append(b, tmp, (size_t)n);
}

static void buf_json_string(Buf *b, const char *s, size_t n)
{
    static const char hex[] = "0123456789abcdef";
    buf_putc(b, '"');
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        switch (c) {
        case '"':  buf_puts(b, "\\\""); break;
        case '\\': buf_puts(b, "\\\\"); break;
        case '\b': buf_puts(b, "\\b"); break;
        case '\f': buf_puts(b, "\\f"); break;
        case '\n': buf_puts(b, "\\n"); break;
        case '\r': buf_puts(b, "\\r"); break;
        case '\t': buf_puts(b, "\\t"); break;
        default:
            if (c < 0x20) {
                char esc[7] = {'\\', 'u', '0', '0', hex[c >> 4], hex[c & 15], 0};
                buf_puts(b, esc);
            } else {
                buf_putc(b, (char)c);
            }
            break;
        }
    }
    buf_putc(b, '"');
}

static void buf_free(Buf *b)
{
    free(b->data);
    b->data = NULL;
    b->len = b->cap = 0;
}

// Bounded diagnostic text. Once the cap is reached the rest is dropped and
// logs_truncated is reported; logging never fails the call.
static void logs_append(const char *s, size_t n)
{
    if (n == 0)
        return;
    if (g_logs.len >= g_logs_cap) {
        g_logs_truncated = 1;
        return;
    }
    size_t room = g_logs_cap - g_logs.len;
    size_t take = n < room ? n : room;
    buf_append(&g_logs, s, take);
    if (take < n)
        g_logs_truncated = 1;
}

static void logs_js_value(JSContext *ctx, JSValueConst v)
{
    JSValue json;
    size_t n = 0;
    const char *s;

    if (JS_IsString(v)) {
        s = JS_ToCStringLen(ctx, &n, v);
        if (!s) {
            JS_FreeValue(ctx, JS_GetException(ctx));
            logs_append("?", 1);
            return;
        }
        logs_append(s, n);
        JS_FreeCString(ctx, s);
        return;
    }

    // JSON.stringify gives objects/arrays their data form; undefined,
    // functions and symbols stringify to undefined and fall back to toString.
    json = JS_JSONStringify(ctx, v, JS_UNDEFINED, JS_UNDEFINED);
    if (JS_IsException(json)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
        logs_append("?", 1);
        return;
    }
    if (!JS_IsUndefined(json)) {
        s = JS_ToCStringLen(ctx, &n, json);
        if (!s) {
            JS_FreeValue(ctx, JS_GetException(ctx));
            logs_append("?", 1);
        } else {
            logs_append(s, n);
            JS_FreeCString(ctx, s);
        }
        JS_FreeValue(ctx, json);
        return;
    }
    JS_FreeValue(ctx, json);

    s = JS_ToCStringLen(ctx, &n, v);
    if (!s) {
        JS_FreeValue(ctx, JS_GetException(ctx));
        logs_append("?", 1);
        return;
    }
    logs_append(s, n);
    JS_FreeCString(ctx, s);
}

static JSValue js_log(JSContext *ctx, JSValueConst this_val, int argc,
                      JSValueConst *argv)
{
    (void)this_val;
    for (int i = 0; i < argc; i++) {
        if (i > 0)
            logs_append(" ", 1);
        logs_js_value(ctx, argv[i]);
        if (g_logs_truncated)
            break;
    }
    logs_append("\n", 1);
    return JS_UNDEFINED;
}

// JSON.stringify replacer: BigInt has no JSON number form, but its decimal
// text is exact and round-trips as a string. Only the type changes; nested
// BigInts are covered because the replacer runs for every value.
static JSValue js_json_replacer(JSContext *ctx, JSValueConst this_val,
                                int argc, JSValueConst *argv)
{
    (void)this_val;
    if (argc >= 2 && JS_IsBigInt(argv[1]))
        return JS_ToString(ctx, argv[1]);
    if (argc >= 2)
        return JS_DupValue(ctx, argv[1]);
    return JS_UNDEFINED;
}

static void cap_utf8(char **ps, size_t cap)
{
    char *s = *ps;
    size_t n = strlen(s);
    if (n <= cap)
        return;
    size_t k = cap;
    while (k > 0 && ((unsigned char)s[k] & 0xc0) == 0x80)
        k--;
    char *t = xmalloc(k + 4);
    memcpy(t, s, k);
    memcpy(t + k, "...", 3);
    t[k + 3] = '\0';
    free(s);
    *ps = t;
}

static char *shift_stack_lines(const char *s)
{
    if (!s)
        return NULL;
    const char *m = strstr(s, "<jsbox>:");
    if (!m)
        return xstrndup(s, strlen(s));

    Buf b = {0};
    const char *p = s;
    while ((m = strstr(p, "<jsbox>:")) != NULL) {
        size_t prefix = (size_t)(m - p) + strlen("<jsbox>:");
        buf_append(&b, p, prefix);
        p += prefix;
        if (isdigit((unsigned char)*p)) {
            char *end = NULL;
            long l = strtol(p, &end, 10);
            if (l > 1)
                l--;
            buf_printf(&b, "%ld", l);
            p = end;
        }
    }
    buf_puts(&b, p);
    return b.data;
}

static void err_free(Err *e)
{
    free(e->message);
    free(e->stack);
    memset(e, 0, sizeof(*e));
}

static void err_set(Err *e, const char *kind, const char *name,
                    const char *message, int retryable)
{
    snprintf(e->kind, sizeof(e->kind), "%s", kind ? kind : "internal");
    snprintf(e->name, sizeof(e->name), "%s", name ? name : "Error");
    free(e->message);
    e->message = xstrndup(message ? message : "", strlen(message ? message : ""));
    e->retryable = retryable;
}

static char *js_to_cstring(JSContext *ctx, JSValue v, size_t *out_len)
{
    size_t n = 0;
    const char *s = JS_ToCStringLen(ctx, &n, v);
    if (!s)
        return NULL;
    char *p = xstrndup(s, n);
    JS_FreeCString(ctx, s);
    if (out_len)
        *out_len = n;
    return p;
}

static void parse_pos(const char *stack, int *line, int *column)
{
    *line = 0;
    *column = 0;
    if (!stack)
        return;
    const char *mark = strstr(stack, "<jsbox>:");
    if (mark) {
        const char *p = mark + strlen("<jsbox>:");
        if (isdigit((unsigned char)*p)) {
            char *end = NULL;
            long l = strtol(p, &end, 10);
            if (*end == ':' && isdigit((unsigned char)end[1])) {
                char *end2 = NULL;
                long c = strtol(end + 1, &end2, 10);
                *line = (int)l;
                *column = (int)c;
                return;
            }
        }
    }
    const char *p = stack;
    for (; *p; p++) {
        if (*p != ':' || !isdigit((unsigned char)p[1]))
            continue;
        char *end = NULL;
        long l = strtol(p + 1, &end, 10);
        if (*end != ':' || !isdigit((unsigned char)end[1]))
            continue;
        char *end2 = NULL;
        long c = strtol(end + 1, &end2, 10);
        if (l > 0) {
            *line = (int)l;
            *column = (int)c;
            return;
        }
    }
}

static void capture_exception(JSContext *ctx, int phase, Deadline *dl, Err *e)
{
    JSValue exc = JS_GetException(ctx);
    char name[64] = "Error";
    char *message = NULL;
    char *stack = NULL;

    JSValue jname = JS_GetPropertyStr(ctx, exc, "name");
    if (JS_IsException(jname)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
    } else if (JS_IsString(jname)) {
        size_t n = 0;
        const char *s = JS_ToCStringLen(ctx, &n, jname);
        if (s) {
            size_t k = n < sizeof(name) - 1 ? n : sizeof(name) - 1;
            memcpy(name, s, k);
            name[k] = '\0';
            JS_FreeCString(ctx, s);
        }
    }
    JS_FreeValue(ctx, jname);

    JSValue jmsg = JS_GetPropertyStr(ctx, exc, "message");
    if (JS_IsException(jmsg)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
    } else if (JS_IsString(jmsg)) {
        message = js_to_cstring(ctx, jmsg, NULL);
    }
    JS_FreeValue(ctx, jmsg);
    if (!message)
        message = js_to_cstring(ctx, exc, NULL);
    if (!message)
        message = xstrndup("", 0);
    cap_utf8(&message, 4096);

    JSValue jstack = JS_GetPropertyStr(ctx, exc, "stack");
    if (JS_IsException(jstack)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
    } else if (JS_IsString(jstack)) {
        stack = js_to_cstring(ctx, jstack, NULL);
    }
    JS_FreeValue(ctx, jstack);
    if (stack) {
        cap_utf8(&stack, 8192);
        char *shifted = shift_stack_lines(stack);
        free(stack);
        stack = shifted;
    }

    const char *kind = "runtime";
    int retryable = 1;
    if (dl && dl->timed_out) {
        kind = "timeout";
    } else if (strstr(message, "out of memory") || strstr(message, "Out of memory")) {
        kind = "oom";
    } else if (phase == 1) {
        kind = "syntax";
    }

    snprintf(e->kind, sizeof(e->kind), "%s", kind);
    snprintf(e->name, sizeof(e->name), "%s", name);
    e->message = message;
    e->stack = stack;
    e->retryable = retryable;
    parse_pos(stack, &e->line, &e->column);
    if (dl && dl->timed_out) {
        // The interrupt can fire inside the wrapper or eval frame; a line
        // number there is misleading. The error kind carries the meaning.
        e->line = 0;
        e->column = 0;
    }

    JS_FreeValue(ctx, exc);
}

static int64_t clamp_i64(int64_t v, int64_t lo, int64_t hi)
{
    if (v < lo)
        return lo;
    if (v > hi)
        return hi;
    return v;
}

static int64_t get_int_prop(JSContext *ctx, JSValue obj, const char *name, int64_t def)
{
    if (JS_IsException(obj)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
        return def;
    }
    JSValue v = JS_GetPropertyStr(ctx, obj, name);
    int64_t out = def;
    if (JS_IsException(v)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
        return def;
    }
    if (!JS_IsUndefined(v) && !JS_IsNull(v)) {
        if (JS_ToInt64Ext(ctx, &out, v) != 0) {
            JS_FreeValue(ctx, JS_GetException(ctx));
            out = def;
        }
    }
    JS_FreeValue(ctx, v);
    return out;
}

static char *read_stdin(size_t *out_len, int *too_large)
{
    size_t cap = 65536;
    size_t len = 0;
    char *p = xmalloc(cap + 1);

    for (;;) {
        if (len == cap) {
            if ((int64_t)cap >= HARD_INPUT_BYTES) {
                *too_large = 1;
                char tmp[65536];
                int64_t drained = 0;
                size_t n;
                // Drain a bounded amount so the parent can finish writing and
                // read the error response, without hanging forever on an
                // infinite stream such as /dev/zero.
                while (drained < HARD_DRAIN_BYTES &&
                       (n = fread(tmp, 1, sizeof(tmp), stdin)) > 0) {
                    drained += (int64_t)n;
                }
                free(p);
                return NULL;
            }
            size_t ncap = cap * 2;
            if ((int64_t)ncap > HARD_INPUT_BYTES + 1)
                ncap = (size_t)HARD_INPUT_BYTES + 1;
            p = xrealloc(p, ncap + 1);
            cap = ncap;
        }
        size_t n = fread(p + len, 1, cap - len, stdin);
        if (n == 0)
            break;
        len += n;
    }
    p[len] = '\0';
    *out_len = len;
    return p;
}

static int parse_request(const char *json, size_t len, Request *r, Err *e)
{
    JSRuntime *rt = JS_NewRuntime();
    if (!rt) {
        err_set(e, "internal", "InternalError", "cannot create QuickJS runtime", 0);
        return 0;
    }
    JS_SetMemoryLimit(rt, HOST_MEMORY_BYTES);
    JS_SetMaxStackSize(rt, HOST_STACK_BYTES);
    JSContext *ctx = JS_NewContext(rt);
    if (!ctx) {
        JS_FreeRuntime(rt);
        err_set(e, "internal", "InternalError", "cannot create QuickJS context", 0);
        return 0;
    }

    int ok = 0;
    JSValue req = JS_UNDEFINED;
    JSValue jproto = JS_UNDEFINED;
    JSValue jop = JS_UNDEFINED;
    JSValue jcode = JS_UNDEFINED;
    JSValue jinput = JS_UNDEFINED;
    JSValue jstr = JS_UNDEFINED;
    JSValue jlim = JS_UNDEFINED;

    req = JS_ParseJSON(ctx, json, len, "<request>");
    if (JS_IsException(req)) {
        capture_exception(ctx, 0, NULL, e);
        snprintf(e->kind, sizeof(e->kind), "protocol");
        e->retryable = 0;
        goto done;
    }

    jproto = JS_GetPropertyStr(ctx, req, "protocol");
    if (JS_IsException(jproto)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
        err_set(e, "protocol", "ProtocolError", "cannot read protocol", 0);
        goto done;
    }
    if (!JS_IsUndefined(jproto) && !JS_IsNull(jproto)) {
        int64_t proto = -1;
        int conv = JS_ToInt64Ext(ctx, &proto, jproto);
        if (conv != 0)
            JS_FreeValue(ctx, JS_GetException(ctx));
        if (conv != 0 || proto != JSBOX_PROTOCOL) {
            err_set(e, "protocol", "ProtocolError", "unsupported protocol version", 0);
            goto done;
        }
    }

    jop = JS_GetPropertyStr(ctx, req, "op");
    if (JS_IsException(jop)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
        err_set(e, "protocol", "ProtocolError", "cannot read op", 0);
        goto done;
    }
    if (!JS_IsUndefined(jop) && !JS_IsNull(jop)) {
        char *op = js_to_cstring(ctx, jop, NULL);
        int is_eval = op && strcmp(op, "eval") == 0;
        free(op);
        if (!is_eval) {
            if (JS_HasException(ctx))
                JS_FreeValue(ctx, JS_GetException(ctx));
            err_set(e, "protocol", "ProtocolError", "unsupported op", 0);
            goto done;
        }
    }

    jcode = JS_GetPropertyStr(ctx, req, "code");
    if (JS_IsException(jcode)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
        err_set(e, "protocol", "ProtocolError", "cannot read code", 0);
        goto done;
    }
    if (!JS_IsString(jcode)) {
        err_set(e, "protocol", "ProtocolError", "missing string field: code", 0);
        goto done;
    }
    r->code = js_to_cstring(ctx, jcode, &r->code_len);
    if (!r->code) {
        if (JS_HasException(ctx))
            JS_FreeValue(ctx, JS_GetException(ctx));
        err_set(e, "protocol", "ProtocolError", "code is not valid UTF-8", 0);
        goto done;
    }

    jinput = JS_GetPropertyStr(ctx, req, "input");
    if (JS_IsException(jinput)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
        err_set(e, "protocol", "ProtocolError", "cannot read input", 0);
        goto done;
    }
    if (JS_IsUndefined(jinput) || JS_IsNull(jinput)) {
        r->input = xstrndup("null", 4);
        r->input_len = 4;
    } else {
        jstr = JS_JSONStringify(ctx, jinput, JS_UNDEFINED, JS_UNDEFINED);
        if (JS_IsException(jstr) || JS_IsUndefined(jstr)) {
            if (JS_IsException(jstr))
                JS_FreeValue(ctx, JS_GetException(ctx));
            err_set(e, "protocol", "ProtocolError", "input is not JSON-serializable", 0);
            goto done;
        }
        r->input = js_to_cstring(ctx, jstr, &r->input_len);
        if (!r->input) {
            if (JS_HasException(ctx))
                JS_FreeValue(ctx, JS_GetException(ctx));
            err_set(e, "protocol", "ProtocolError", "input is not valid UTF-8", 0);
            goto done;
        }
    }

    jlim = JS_GetPropertyStr(ctx, req, "limits");
    if (JS_IsException(jlim)) {
        JS_FreeValue(ctx, JS_GetException(ctx));
        jlim = JS_UNDEFINED;
    }
    r->timeout_ms = clamp_i64(get_int_prop(ctx, jlim, "timeout_ms", DEFAULT_TIMEOUT_MS),
                              1, HARD_TIMEOUT_MS);
    r->memory_bytes = clamp_i64(get_int_prop(ctx, jlim, "memory_bytes", DEFAULT_MEMORY_BYTES),
                                256 * 1024, HARD_MEMORY_BYTES);
    r->output_bytes = clamp_i64(get_int_prop(ctx, jlim, "output_bytes", DEFAULT_OUTPUT_BYTES),
                                1024, HARD_OUTPUT_BYTES);
    r->logs_bytes = clamp_i64(get_int_prop(ctx, jlim, "logs_bytes", DEFAULT_LOGS_BYTES),
                              0, HARD_LOGS_BYTES);

    r->seed = (uint32_t)get_int_prop(ctx, req, "seed", 1);
    r->now_ms = get_int_prop(ctx, req, "now_ms", 0);

    ok = 1;

done:
    JS_FreeValue(ctx, jlim);
    JS_FreeValue(ctx, jstr);
    JS_FreeValue(ctx, jinput);
    JS_FreeValue(ctx, jcode);
    JS_FreeValue(ctx, jop);
    JS_FreeValue(ctx, jproto);
    JS_FreeValue(ctx, req);
    if (!ok) {
        free(r->code);
        r->code = NULL;
        r->code_len = 0;
        free(r->input);
        r->input = NULL;
        r->input_len = 0;
    }
    JS_FreeContext(ctx);
    JS_FreeRuntime(rt);
    return ok;
}

static void apply_rlimits(int64_t memory_bytes, int64_t timeout_ms,
                          int64_t output_bytes, int64_t logs_bytes)
{
#ifndef _WIN32
    struct rlimit rl;
    rl.rlim_cur = rl.rlim_max = (rlim_t)(memory_bytes + (int64_t)128 * 1024 * 1024);
    setrlimit(RLIMIT_AS, &rl);
    rl.rlim_cur = rl.rlim_max = (rlim_t)((timeout_ms + 999) / 1000 + 2);
    setrlimit(RLIMIT_CPU, &rl);
    rl.rlim_cur = rl.rlim_max =
        (rlim_t)(output_bytes + logs_bytes + (int64_t)1024 * 1024);
    setrlimit(RLIMIT_FSIZE, &rl);
    rl.rlim_cur = rl.rlim_max = 0;
    setrlimit(RLIMIT_CORE, &rl);
    rl.rlim_cur = rl.rlim_max = 16;
    setrlimit(RLIMIT_NOFILE, &rl);
#ifdef RLIMIT_NPROC
    rl.rlim_cur = rl.rlim_max = 0;
    setrlimit(RLIMIT_NPROC, &rl);
#endif

#ifdef __linux__
    // No setuid/setgid escalation and no ptrace/core attachment. The worker
    // never needs either capability.
    prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0);
    prctl(PR_SET_DUMPABLE, 0, 0, 0, 0);
#endif
    // Only stdin/stdout/stderr are meaningful. Close anything inherited from
    // the parent so a compromised engine cannot reuse an open descriptor.
    for (int fd = 3; fd < 32; fd++)
        close(fd);
#else
    (void)memory_bytes;
    (void)timeout_ms;
    (void)output_bytes;
    (void)logs_bytes;
#endif
}

#if defined(__linux__) && (defined(__x86_64__) || defined(__aarch64__))

#if defined(__x86_64__)
#define JSBOX_SECCOMP_ARCH AUDIT_ARCH_X86_64
#elif defined(__aarch64__)
#define JSBOX_SECCOMP_ARCH AUDIT_ARCH_AARCH64
#endif

// Allow one syscall number. Two instructions: if nr matches, fall through to
// SECCOMP_RET_ALLOW; otherwise skip the allow and continue down the list.
#define JSBOX_ALLOW(nr)                                                    \
    BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (nr), 0, 1),                       \
    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW)

/*
 * The filter is the security boundary around the JavaScript engine. It is an
 * allowlist: anything not listed here kills the worker. File, network,
 * process, and module syscalls are deliberately absent, so even an engine
 * escape cannot open a path, create a socket, or spawn a process.
 *
 * Only syscalls reachable after the filter is installed are listed. QuickJS
 * setup (runtime/context creation) happens before installation. The runtime
 * needs memory management, stdio writes, time, signals, and exit.
 */
static struct sock_filter jsbox_filter[] = {
    BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, arch)),
    BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, JSBOX_SECCOMP_ARCH, 1, 0),
    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),

    BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
#ifdef __x86_64__
    // Reject the x32 ABI, whose syscall numbers carry this bit.
    BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, 0x40000000U, 0, 1),
    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
#endif

    // Memory management (malloc/GC).
    JSBOX_ALLOW(SYS_brk),
    JSBOX_ALLOW(SYS_mmap),
    JSBOX_ALLOW(SYS_mprotect),
    JSBOX_ALLOW(SYS_munmap),
    JSBOX_ALLOW(SYS_mremap),
    JSBOX_ALLOW(SYS_madvise),

    // Result channel and diagnostics. stdin is fully drained before this
    // filter is installed; read remains for stdio edge cases.
    JSBOX_ALLOW(SYS_read),
    JSBOX_ALLOW(SYS_write),
    JSBOX_ALLOW(SYS_writev),
    JSBOX_ALLOW(SYS_close),
    JSBOX_ALLOW(SYS_lseek),
    JSBOX_ALLOW(SYS_fstat),
    JSBOX_ALLOW(SYS_newfstatat),
#ifdef SYS_statx
    JSBOX_ALLOW(SYS_statx),
#endif

    // Signals. A denied syscall is killed with SIGSYS; these remain for libc
    // and normal teardown paths.
    JSBOX_ALLOW(SYS_rt_sigaction),
    JSBOX_ALLOW(SYS_rt_sigprocmask),
    JSBOX_ALLOW(SYS_rt_sigreturn),
    JSBOX_ALLOW(SYS_tgkill),
    JSBOX_ALLOW(SYS_getpid),
    JSBOX_ALLOW(SYS_gettid),

    // Time (Date) and futex (glibc's uncontended locks).
    JSBOX_ALLOW(SYS_clock_gettime),
    JSBOX_ALLOW(SYS_gettimeofday),
    JSBOX_ALLOW(SYS_futex),

    // Miscellaneous single-threaded runtime housekeeping.
    JSBOX_ALLOW(SYS_sched_yield),
    JSBOX_ALLOW(SYS_restart_syscall),
#ifdef SYS_getrandom
    JSBOX_ALLOW(SYS_getrandom),
#endif
#ifdef SYS_rseq
    JSBOX_ALLOW(SYS_rseq),
#endif
#ifdef SYS_membarrier
    JSBOX_ALLOW(SYS_membarrier),
#endif

    JSBOX_ALLOW(SYS_exit),
    JSBOX_ALLOW(SYS_exit_group),

    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
};

// Returns 0 when the filter is active, -1 when installation failed, and -2
// when the platform or ABI is unsupported.
static int install_seccomp(void)
{
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0)
        return -1;

    struct sock_fprog prog;
    prog.len = (unsigned short)(sizeof(jsbox_filter) / sizeof(jsbox_filter[0]));
    prog.filter = jsbox_filter;
    if (prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, (unsigned long)&prog) != 0)
        return -1;
    return 0;
}

#else

static int install_seccomp(void)
{
    return -2;
}

#endif

#ifdef _WIN32

static HANDLE g_job = NULL;

// A Job Object is the Windows equivalent of a lightweight process cage: it
// caps committed memory and the number of processes, and keeps the worker
// single-process. Windows has no seccomp equivalent that is usable without
// AppContainer packaging, so file/network isolation remains the parent's job.
static int install_windows_job(int64_t memory_bytes)
{
    HANDLE job = CreateJobObjectW(NULL, NULL);
    if (!job)
        return -1;

    JOBOBJECT_EXTENDED_LIMIT_INFORMATION info;
    memset(&info, 0, sizeof(info));
    info.BasicLimitInformation.LimitFlags =
        JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE |
        JOB_OBJECT_LIMIT_PROCESS_MEMORY |
        JOB_OBJECT_LIMIT_JOB_MEMORY |
        JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
    info.BasicLimitInformation.ActiveProcessLimit = 1;
    SIZE_T limit = (SIZE_T)(memory_bytes + (int64_t)128 * 1024 * 1024);
    info.ProcessMemoryLimit = limit;
    info.JobMemoryLimit = limit;

    if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation,
                                 &info, sizeof(info))) {
        CloseHandle(job);
        return -1;
    }
    if (!AssignProcessToJobObject(job, GetCurrentProcess())) {
        CloseHandle(job);
        return -1;
    }
    g_job = job;
    return 0;
}

#elif defined(__APPLE__)

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"

// Keep the sandbox compatible with inherited stdio and normal libc use, but
// deny networking and new processes. File access is not exposed by the worker
// runtime; a stricter profile would need to allow writes to pipes explicitly.
static int install_macos_sandbox(void)
{
    static const char profile[] =
        "(version 1)\n"
        "(allow default)\n"
        "(deny network*)\n"
        "(deny process-exec*)\n"
        "(deny process-fork)\n";
    char *err = NULL;
    if (sandbox_init(profile, 0, &err) != 0) {
        if (err)
            sandbox_free_error(err);
        return -1;
    }
    return 0;
}

#pragma GCC diagnostic pop

#endif

static int on_interrupt(JSContext *ctx, void *opaque)
{
    (void)ctx;
    Deadline *dl = (Deadline *)opaque;
    if (now_ms() >= dl->deadline_ms) {
        dl->timed_out = 1;
        return 1;
    }
    return 0;
}

static void emit_response(const char *value, size_t value_len, const Err *e,
                          int64_t wall_ms, const Request *r)
{
    Buf b = {0};
    buf_puts(&b, "{\"protocol\":");
    buf_printf(&b, "%d", JSBOX_PROTOCOL);
    buf_puts(&b, ",\"engine\":\"quickjs-ng\",\"engine_version\":\"");
    buf_puts(&b, JSBOX_ENGINE_VERSION);
    buf_puts(&b, "\"");
    buf_puts(&b, ",\"sandbox\":{\"kind\":");
    buf_json_string(&b, g_sandbox_kind, strlen(g_sandbox_kind));
    buf_puts(&b, ",\"seccomp\":");
    buf_puts(&b, g_seccomp_on ? "true" : "false");
    buf_puts(&b, "}");
    buf_puts(&b, ",\"ok\":");
    buf_puts(&b, e ? "false" : "true");
    buf_puts(&b, ",\"value\":");
    if (e)
        buf_puts(&b, "null");
    else if (value)
        buf_append(&b, value, value_len);
    else
        buf_puts(&b, "null");
    buf_puts(&b, ",\"logs\":");
    buf_json_string(&b, g_logs.data ? g_logs.data : "", g_logs.len);
    buf_puts(&b, ",\"logs_truncated\":");
    buf_puts(&b, g_logs_truncated ? "true" : "false");
    buf_puts(&b, ",\"error\":");
    if (!e) {
        buf_puts(&b, "null");
    } else {
        buf_puts(&b, "{\"kind\":");
        buf_json_string(&b, e->kind, strlen(e->kind));
        buf_puts(&b, ",\"name\":");
        buf_json_string(&b, e->name, strlen(e->name));
        buf_puts(&b, ",\"message\":");
        buf_json_string(&b, e->message ? e->message : "", e->message ? strlen(e->message) : 0);
        buf_puts(&b, ",\"line\":");
        buf_printf(&b, "%d", e->line);
        buf_puts(&b, ",\"column\":");
        buf_printf(&b, "%d", e->column);
        buf_puts(&b, ",\"stack\":");
        buf_json_string(&b, e->stack ? e->stack : "", e->stack ? strlen(e->stack) : 0);
        buf_puts(&b, ",\"retryable\":");
        buf_puts(&b, e->retryable ? "true" : "false");
        buf_putc(&b, '}');
    }
    buf_puts(&b, ",\"usage\":{\"wall_ms\":");
    buf_printf(&b, "%lld", (long long)wall_ms);
    buf_puts(&b, ",\"timeout_ms\":");
    buf_printf(&b, "%lld", (long long)(r ? r->timeout_ms : 0));
    buf_puts(&b, ",\"memory_bytes\":");
    buf_printf(&b, "%lld", (long long)(r ? r->memory_bytes : 0));
    buf_puts(&b, ",\"output_bytes\":");
    buf_printf(&b, "%lld", (long long)(r ? r->output_bytes : 0));
    buf_puts(&b, "}}\n");

    fwrite(b.data, 1, b.len, stdout);
    fflush(stdout);
    buf_free(&b);
}

static void emit_early_error(const char *kind, const char *message, int retryable,
                             int64_t start_ms)
{
    Err e;
    memset(&e, 0, sizeof(e));
    err_set(&e, kind, "ProtocolError", message, retryable);
    emit_response(NULL, 0, &e, now_ms() - start_ms, NULL);
    err_free(&e);
}

static void usage(const char *argv0)
{
    fprintf(stderr,
            "usage: %s [--no-sandbox] [--selftest-seccomp]\n"
            "  --no-sandbox  do not install the platform sandbox "
            "(debugging only; --no-seccomp is an alias)\n"
            "  --selftest-seccomp  install the filter, then verify that a "
            "forbidden syscall is denied\n",
            argv0);
}

int main(int argc, char **argv)
{
    int want_seccomp = 1;
    int selftest_seccomp = 0;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--no-sandbox") == 0 ||
            strcmp(argv[i], "--no-seccomp") == 0) {
            want_seccomp = 0;
        } else if (strcmp(argv[i], "--selftest-seccomp") == 0) {
            selftest_seccomp = 1;
        } else if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
            usage(argv[0]);
            return 0;
        } else {
            fprintf(stderr, "fun-jsbox: unknown option: %s\n", argv[i]);
            usage(argv[0]);
            return 2;
        }
    }
#ifdef __linux__
    const char *seccomp_env = getenv("FUN_JSBOX_SECCOMP");
    if (seccomp_env && strcmp(seccomp_env, "0") == 0)
        want_seccomp = 0;
#endif
    const char *sandbox_env = getenv("FUN_JSBOX_SANDBOX");
    if (sandbox_env && strcmp(sandbox_env, "0") == 0)
        want_seccomp = 0;

#ifdef _WIN32
    // JSON is byte-oriented; keep the CRT from translating CRLF or ^Z.
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
    _setmode(_fileno(stderr), _O_BINARY);
#endif

    int64_t start_ms = now_ms();

    if (selftest_seccomp) {
#if defined(__linux__) && (defined(__x86_64__) || defined(__aarch64__))
        int sc = install_seccomp();
        if (sc == -2) {
            fputs("fun-jsbox: seccomp is not supported on this platform\n", stderr);
            return 2;
        }
        if (sc != 0) {
            fputs("fun-jsbox: cannot install the seccomp filter\n", stderr);
            return 3;
        }
        // `getpid` is allowlisted; `openat` is not. The kernel kills the
        // process with SIGSYS, which the shell reports as 128+SIGSYS (159).
        if (getpid() <= 0) {
            fputs("fun-jsbox: seccomp self-test: allowlisted call failed\n", stderr);
            return 4;
        }
        int fd = (int)syscall(SYS_openat, AT_FDCWD, "/dev/null", O_RDONLY);
        fprintf(stderr,
                "fun-jsbox: seccomp self-test failed: openat returned %d\n", fd);
        return 5;
#else
        fputs("fun-jsbox: seccomp is not supported on this platform\n", stderr);
        return 2;
#endif
    }

    size_t input_len = 0;
    int too_large = 0;
    char *input = read_stdin(&input_len, &too_large);

    if (!input) {
        if (too_large)
            emit_early_error("input_limit", "request is too large", 1, start_ms);
        else
            emit_early_error("input_limit", "cannot read request", 1, start_ms);
        return 0;
    }
    if (input_len == 0) {
        free(input);
        emit_early_error("protocol", "empty request", 0, start_ms);
        return 0;
    }

    Request req;
    memset(&req, 0, sizeof(req));
    Err e;
    memset(&e, 0, sizeof(e));
    if (!parse_request(input, input_len, &req, &e)) {
        free(input);
        emit_response(NULL, 0, &e, now_ms() - start_ms, NULL);
        err_free(&e);
        return 0;
    }
    free(input);

    g_logs_cap = (size_t)req.logs_bytes;
    apply_rlimits(req.memory_bytes, req.timeout_ms, req.output_bytes, req.logs_bytes);

    JSRuntime *rt = JS_NewRuntime();
    if (!rt) {
        err_set(&e, "internal", "InternalError", "cannot create sandbox runtime", 0);
        goto done;
    }
    JS_SetMemoryLimit(rt, (size_t)req.memory_bytes);
    JS_SetMaxStackSize(rt, (size_t)clamp_i64(req.memory_bytes / 2, 256 * 1024, 2 * 1024 * 1024));

    JSContext *ctx = JS_NewContext(rt);
    if (!ctx) {
        JS_FreeRuntime(rt);
        err_set(&e, "internal", "InternalError", "cannot create sandbox context", 0);
        goto done;
    }

    Deadline dl = {now_ms() + req.timeout_ms, 0};
    JS_SetInterruptHandler(rt, on_interrupt, &dl);

    {
        JSValue global = JS_GetGlobalObject(ctx);
        JS_SetPropertyStr(ctx, global, "log",
                          JS_NewCFunction(ctx, js_log, "log", 1));
        JS_FreeValue(ctx, global);
    }

    if (want_seccomp) {
        int sc;
#if defined(_WIN32)
        sc = install_windows_job(req.memory_bytes);
        if (sc == 0)
            g_sandbox_kind = "job";
#elif defined(__APPLE__)
        sc = install_macos_sandbox();
        if (sc == 0) {
            g_sandbox_kind = "macos";
        } else {
            // sandbox_init is deprecated and can be unavailable in restricted
            // runners. Keep the RLIMIT backstops and report the weaker mode.
            sc = -2;
            g_sandbox_kind = "limits";
        }
#else
        sc = install_seccomp();
        if (sc == 0) {
            g_seccomp_on = 1;
            g_sandbox_kind = "seccomp";
        }
#endif
        if (sc != 0 && sc != -2) {
            err_set(&e, "sandbox", "SandboxError",
                    "cannot install the platform sandbox", 0);
            JS_FreeContext(ctx);
            JS_FreeRuntime(rt);
            goto done;
        }
    }

    Buf src = {0};
    buf_puts(&src, "(function(input){\"use strict\";");
    buf_printf(&src,
               "var __jsbox_seed=%u>>>0;"
               "try{Math.random=function(){__jsbox_seed=(__jsbox_seed+0x6D2B79F5)>>>0;"
               "var t=__jsbox_seed;t=Math.imul(t^(t>>>15),t|1);"
               "t^=t+Math.imul(t^(t>>>7),t|61);"
               "return ((t^(t>>>14))>>>0)/4294967296;};}catch(e){}"
               "try{Date.now=function(){return %lld;};}catch(e){}",
               (unsigned)req.seed, (long long)req.now_ms);
    buf_puts(&src, "\n");
    buf_append(&src, req.code, req.code_len);
    buf_puts(&src, "\n})");

    JSValue fn = JS_Eval(ctx, src.data, src.len, "<jsbox>", JS_EVAL_TYPE_GLOBAL);
    buf_free(&src);
    if (JS_IsException(fn)) {
        capture_exception(ctx, 1, &dl, &e);
        JS_FreeContext(ctx);
        JS_FreeRuntime(rt);
        goto done;
    }

    JSValue jinput = JS_ParseJSON(ctx, req.input, req.input_len, "<input>");
    if (JS_IsException(jinput)) {
        capture_exception(ctx, 0, &dl, &e);
        JS_FreeValue(ctx, fn);
        JS_FreeContext(ctx);
        JS_FreeRuntime(rt);
        goto done;
    }

    JSValue ret = JS_Call(ctx, fn, JS_UNDEFINED, 1, &jinput);
    JS_FreeValue(ctx, jinput);
    JS_FreeValue(ctx, fn);

    if (JS_IsException(ret)) {
        capture_exception(ctx, 0, &dl, &e);
        JS_FreeContext(ctx);
        JS_FreeRuntime(rt);
        goto done;
    }

    if (JS_IsPromise(ret)) {
        err_set(&e, "runtime", "TypeError",
                "return a plain JSON value, not a Promise", 1);
        JS_FreeValue(ctx, ret);
        JS_FreeContext(ctx);
        JS_FreeRuntime(rt);
        goto done;
    }

    JSValue json = JS_UNDEFINED;
    if (!JS_IsUndefined(ret)) {
        JSValue replacer = JS_NewCFunction(ctx, js_json_replacer, "replacer", 2);
        if (JS_IsException(replacer)) {
            capture_exception(ctx, 0, &dl, &e);
            JS_FreeValue(ctx, ret);
            JS_FreeContext(ctx);
            JS_FreeRuntime(rt);
            goto done;
        }
        json = JS_JSONStringify(ctx, ret, replacer, JS_UNDEFINED);
        JS_FreeValue(ctx, replacer);
    }
    if (JS_IsException(json)) {
        capture_exception(ctx, 0, &dl, &e);
        JS_FreeValue(ctx, ret);
        JS_FreeContext(ctx);
        JS_FreeRuntime(rt);
        goto done;
    }
    if (JS_IsUndefined(json)) {
        err_set(&e, "runtime", "TypeError",
                "return value is not JSON-serializable (undefined, function, or symbol)",
                1);
        JS_FreeValue(ctx, ret);
        JS_FreeContext(ctx);
        JS_FreeRuntime(rt);
        goto done;
    }

    size_t value_len = 0;
    const char *value = JS_ToCStringLen(ctx, &value_len, json);
    if (!value) {
        capture_exception(ctx, 0, &dl, &e);
        JS_FreeValue(ctx, json);
        JS_FreeValue(ctx, ret);
        JS_FreeContext(ctx);
        JS_FreeRuntime(rt);
        goto done;
    }

    if ((int64_t)value_len > req.output_bytes) {
        err_set(&e, "output_limit", "RangeError", "result exceeds output limit", 1);
        JS_FreeCString(ctx, value);
        JS_FreeValue(ctx, json);
        JS_FreeValue(ctx, ret);
        JS_FreeContext(ctx);
        JS_FreeRuntime(rt);
        goto done;
    }

    emit_response(value, value_len, NULL, now_ms() - start_ms, &req);
    JS_FreeCString(ctx, value);
    JS_FreeValue(ctx, json);
    JS_FreeValue(ctx, ret);
    JS_FreeContext(ctx);
    JS_FreeRuntime(rt);
    free(req.code);
    free(req.input);
    return 0;

done:
    emit_response(NULL, 0, &e, now_ms() - start_ms, &req);
    err_free(&e);
    free(req.code);
    free(req.input);
    return 0;
}
