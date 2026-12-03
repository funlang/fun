#!/usr/bin/env bash
# Execute the ```fun examples in the README and guide documents.
#
# Prose examples drift from the interpreter: a wrong argument order or a
# renamed helper can sit in a tutorial for months because only the ontology's
# own examples are executed. This gate closes that gap.
#
# A block that cannot run standalone (blocking server, platform-specific FFI,
# or a fragment that depends on surrounding setup) is marked in the fence:
#
#   ```fun no-run
#
# Everything else must exit 0. Example output is not compared.
#
# Usage: sh src/prj/fun/check-doc-examples.sh [path/to/funcmd]
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
cd "$ROOT" || exit 1

FUNCMD=${1:-fun/funcmd}
if [ ! -x "$FUNCMD" ]; then
    FUNCMD=src/prj/fun/funcmd
fi
if [ ! -x "$FUNCMD" ]; then
    echo "docs: no funcmd found (pass one as the first argument)" >&2
    exit 1
fi
FUNCMD=$(CDPATH= cd -- "$(dirname -- "$FUNCMD")" && pwd)/$(basename -- "$FUNCMD")

FUNCMD="$FUNCMD" python3 - <<'PY'
import os
import re
import subprocess
import sys
import tempfile

fun = os.environ["FUNCMD"]
files = [
    "README.md",
    "README.zh.md",
    "docs/tutorial.md",
    "docs/tutorial.zh.md",
    "docs/tooling.md",
    "docs/tooling.zh.md",
]

fence = re.compile(r"^```fun([^\n]*)\n(.*?)^```[ \t]*$", re.S | re.M)
total = 0
skipped = 0
bad = []

for path in files:
    if not os.path.exists(path):
        continue
    text = open(path, encoding="utf-8").read()
    for n, m in enumerate(fence.finditer(text), 1):
        info = m.group(1).strip()
        code = m.group(2)
        if "no-run" in info.split():
            skipped += 1
            continue
        total += 1
        d = tempfile.mkdtemp(prefix="fun-doc-")
        script = os.path.join(d, "case.fun")
        with open(script, "w", encoding="utf-8") as f:
            f.write(code)
        try:
            r = subprocess.run(
                [fun, script],
                cwd=d,
                capture_output=True,
                text=True,
                timeout=30,
            )
            ok = r.returncode == 0
            detail = (r.stderr or r.stdout).strip().splitlines()[:3]
        except subprocess.TimeoutExpired:
            ok = False
            detail = ["timed out after 30s"]
        if not ok:
            first = re.search(r"^```fun[^\n]*\n(.*)$", m.group(0), re.M)
            head = (first.group(1) if first else "").strip()
            bad.append((path, n, head, " | ".join(detail)))

for path, n, head, detail in bad:
    print(f"docs: {path}: block {n}: {head}", file=sys.stderr)
    if detail:
        print(f"docs:   {detail}", file=sys.stderr)
if bad:
    print(
        f"docs: FAILED ({len(bad)} of {total} runnable examples failed, "
        f"{skipped} skipped)",
        file=sys.stderr,
    )
    sys.exit(1)
print(f"docs: OK ({total} runnable examples, {skipped} skipped)")
PY
