#!/bin/sh
# ============================================================
# asm-a64-diff: differential check of the aarch64 backend against an
# independent assembler.
#
# The encodings lib-asm-a64 emits must be byte-for-byte what a real assembler
# produces for the same instructions. On macOS the reference is Apple's
# toolchain (`as -arch arm64` + `otool -t`, shipped with the Xcode command-line
# tools); elsewhere it is the GNU cross toolchain (`aarch64-linux-gnu-as` plus
# `aarch64-linux-gnu-objdump`; Debian/Ubuntu: gcc-aarch64-linux-gnu +
# binutils-aarch64-linux-gnu). The two sides are run over
# fun/test/tools/a64-cases.txt and every mismatch is reported.
#
# Usage, from the repository root:
#   fun/test/tools/asm-a64-diff.sh [cases-file]
#
# Environment:
#   A64_BACKEND=auto|apple|gnu|skip  force a backend (default: auto)
#   A64_AS, A64_OBJDUMP             GNU assembler/objdump overrides
#   A64_OTOOL                       Apple otool override
#   A64_APPLE_AS                    Apple assembler override
#   A64_ENCODER                     encoder executable override (self-test)
#
# Under A64_BACKEND=auto an explicitly set Apple or GNU override selects that
# backend; otherwise macOS prefers Apple and other hosts try GNU.
#
# The fun side prints machine bytes in memory order (`add x0,x1,#1` ->
# 20040091); Apple otool -t prints 32-bit words (`91000420`), and GNU objdump
# prints either orientation depending on the build. Both sides are normalized
# to word order per instruction before the whole .text sequence is compared.
#
# The only accepted AS-REJECT cases are the multi-instruction MOV
# pseudo-immediates that gas/clang cannot assemble as one instruction; they are
# covered by the snapshot regression. Any other rejection fails the run, as do
# an empty case set and a run where every case was rejected.
#
# With no reference toolchain the script prints a skip line and exits 0, so it
# is safe to call unconditionally.
#
# The x86 assembler table was generated with the same method (assemble, dump
# .text, compare) back when asm-list.fd was built.
set -u
export LC_ALL=C

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
FUNCMD="$ROOT/src/prj/fun/funcmd"
CASES="${1:-$ROOT/fun/test/tools/a64-cases.txt}"

if [ ! -f "$CASES" ]; then
    echo "cases file not found: $CASES" >&2
    exit 2
fi
# The encoder runs with ROOT as its working directory; make a relative cases
# path independent of the caller's cwd.
CASES="$(cd "$(dirname "$CASES")" && pwd)/$(basename "$CASES")"

# ---------------------------------------------------------------- backends
AS_GNU="${A64_AS:-aarch64-linux-gnu-as}"
OD_GNU="${A64_OBJDUMP:-aarch64-linux-gnu-objdump}"
AS_APPLE="${A64_APPLE_AS:-as}"
OTOOL="${A64_OTOOL:-otool}"

have() { command -v "$1" >/dev/null 2>&1; }

BACKEND="${A64_BACKEND:-auto}"
case "$BACKEND" in
    auto)
        if [ -n "${A64_APPLE_AS:-}" ] || [ -n "${A64_OTOOL:-}" ]; then
            BACKEND=apple
        elif [ -n "${A64_AS:-}" ] || [ -n "${A64_OBJDUMP:-}" ]; then
            BACKEND=gnu
        elif [ "$(uname -s 2>/dev/null)" = Darwin ] \
             && have "$AS_APPLE" && have "$OTOOL"; then
            BACKEND=apple
        elif have "$AS_GNU" && have "$OD_GNU"; then
            BACKEND=gnu
        else
            echo "SKIP asm-a64-diff: no Apple '$AS_APPLE'/'$OTOOL' and no '$AS_GNU'/'$OD_GNU' (install gcc-aarch64-linux-gnu on Debian/Ubuntu)"
            exit 0
        fi
        ;;
    apple|gnu|skip) ;;
    *)
        echo "asm-a64-diff: bad A64_BACKEND '$BACKEND' (auto|apple|gnu|skip)" >&2
        exit 2
        ;;
esac

if [ "$BACKEND" = skip ]; then
    echo "SKIP asm-a64-diff: disabled by A64_BACKEND=skip"
    exit 0
fi
if [ "$BACKEND" = apple ]; then
    if ! have "$AS_APPLE" || ! have "$OTOOL"; then
        echo "asm-a64-diff: Apple backend needs '$AS_APPLE' and '$OTOOL'" >&2
        exit 2
    fi
else
    if ! have "$AS_GNU" || ! have "$OD_GNU"; then
        echo "asm-a64-diff: GNU backend needs '$AS_GNU' and '$OD_GNU'" >&2
        exit 2
    fi
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Rejections that are expected and covered by the snapshot regression.
cat > "$TMP/expected-rejects.txt" <<'EOF'
mov x0, #0xff00ff00
mov x0, #0x12345678
mov x8, #0xdeadbeefcafeba
EOF

# ------------------------------------------------ our side: instruction<TAB>hex
if [ -n "${A64_ENCODER:-}" ]; then
    if ! "$A64_ENCODER" "$CASES" > "$TMP/fun.txt" 2> "$TMP/fun.err"; then
        cat "$TMP/fun.err" >&2
        echo "asm-a64-diff: encoder failed" >&2
        exit 2
    fi
else
    if [ ! -x "$FUNCMD" ]; then
        echo "funcmd not found at $FUNCMD (build it first)" >&2
        exit 2
    fi
    if ! (cd "$ROOT" && "$FUNCMD" fun/test/tools/a64-encode.fun "$CASES") \
            > "$TMP/fun.txt" 2> "$TMP/fun.err"; then
        cat "$TMP/fun.err" >&2
        echo "asm-a64-diff: encoder failed" >&2
        exit 2
    fi
fi

# memory-order bytes -> 32-bit word order, one instruction per 8 hex digits.
to_word_order() {
    tr -d ' \r' | tr 'a-f' 'A-F' | awk '{
        out = ""
        for (i = 1; i + 7 <= length($0); i += 8) {
            w = substr($0, i, 8)
            out = out substr(w, 7, 2) substr(w, 5, 2) \
                      substr(w, 3, 2) substr(w, 1, 2)
        }
        print out
    }'
}

# Apple otool -t: a 16-hex-digit address followed by up to four 32-bit words
# per line; only the words matter.
apple_words() {
    "$OTOOL" -t "$1" | awk '
        /^[0-9a-fA-F]+[ \t]/ {
            for (i = 2; i <= NF; i++)
                if (length($i) == 8 && $i ~ /^[0-9a-fA-F]+$/) printf "%s", $i
        }' | tr 'a-f' 'A-F'
}

# GNU objdump -d: each instruction line starts with "addr:"; field 2 holds the
# bytes either as one 8-hex word or as four spaced octets in memory order.
gnu_words() {
    "$OD_GNU" -d "$1" | awk -F'\t' '
        /^[ \t]*[0-9a-fA-F]+:/ {
            raw = $2
            gsub(/^[ \t]+|[ \t]+$/, "", raw)
            spaced = (raw ~ / /)
            gsub(/ /, "", raw)
            if (spaced && length(raw) == 8) {
                raw = substr(raw, 7, 2) substr(raw, 5, 2) \
                      substr(raw, 3, 2) substr(raw, 1, 2)
            }
            raw = toupper(raw)
            if (length(raw) == 8 && raw ~ /^[0-9A-F]+$/) printf "%s", raw
        }'
}

reject_case() {
    if grep -Fqx -e "$1" "$TMP/expected-rejects.txt"; then
        echo "AS-REJECT  $1"
        skip=$((skip + 1))
    else
        echo "UNEXPECTED-AS-REJECT  $1"
        unexpected=$((unexpected + 1))
    fi
}

n=0; bad=0; skip=0; unexpected=0
TAB="$(printf '\t')"
while IFS= read -r line || [ -n "$line" ]; do
    [ -z "$line" ] && continue
    case "$line" in
        *"$TAB"*) ;;
        *)
            echo "asm-a64-diff: malformed encoder line: $line" >&2
            exit 2
            ;;
    esac
    ins="${line%$TAB*}"
    hex="${line##*$TAB}"
    if [ -z "$ins" ]; then
        echo "asm-a64-diff: empty instruction in encoder line: $line" >&2
        exit 2
    fi
    hex="$(printf '%s' "$hex" | tr -d ' \r' | tr 'a-f' 'A-F')"
    case "$hex" in
        ''|*[!0-9A-F]*)
            echo "asm-a64-diff: bad encoder hex for: $ins" >&2
            exit 2
            ;;
    esac
    if [ $(( ${#hex} % 8 )) -ne 0 ]; then
        echo "asm-a64-diff: encoder hex is not whole instructions for: $ins" >&2
        exit 2
    fi
    n=$((n + 1))
    printf '.text\n%s\n' "$ins" > "$TMP/one.s"
    if [ "$BACKEND" = apple ]; then
        if ! "$AS_APPLE" -arch arm64 -o "$TMP/one.o" "$TMP/one.s" 2>/dev/null; then
            reject_case "$ins"
            continue
        fi
        want="$(apple_words "$TMP/one.o")"
    else
        if ! "$AS_GNU" -o "$TMP/one.o" "$TMP/one.s" 2>/dev/null; then
            reject_case "$ins"
            continue
        fi
        want="$(gnu_words "$TMP/one.o")"
    fi
    fun_hex="$(printf '%s' "$hex" | to_word_order)"
    if [ "$want" != "$fun_hex" ]; then
        echo "MISMATCH   $ins  fun=$fun_hex  as=$want"
        bad=$((bad + 1))
    fi
done < "$TMP/fun.txt"

if [ "$n" -eq 0 ]; then
    echo "asm-a64-diff: encoder produced no cases" >&2
    exit 2
fi

echo "asm-a64-diff: $n cases, $bad mismatches, $skip assembler-rejected"
if [ "$skip" -eq "$n" ]; then
    echo "asm-a64-diff: every case was rejected by the reference assembler" >&2
    exit 2
fi
if [ "$unexpected" -gt 0 ]; then
    echo "asm-a64-diff: $unexpected unexpected assembler rejections" >&2
fi
[ "$bad" -eq 0 ] && [ "$unexpected" -eq 0 ]
