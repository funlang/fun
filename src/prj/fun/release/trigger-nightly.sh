#!/bin/sh
# ============================================================
# trigger-nightly.sh -- start the nightly release from a host cron.
#
# GitHub's scheduled workflows are best-effort and can be queued for many
# hours. In December 2026 the eight 00:37..07:37 entries were all delivered
# between 22:05 and 02:27 Asia/Shanghai, so the night's prerelease landed
# almost a day late. A workflow_dispatch created through the API starts
# immediately, so a host cron can supply the timing and GitHub only runs the
# job.
#
# This script is a thin wrapper around
#   POST /repos/<repo>/actions/workflows/release.yml/dispatches
# It is deliberately idempotent: it does nothing when a nightly for the night
# just ended already exists, and it does nothing while another release run is
# still in flight. Install it a few times in the morning (for example 04:37,
# 06:37 and 08:37 Asia/Shanghai) so a failed attempt is retried.
#
# Token: a GitHub token with the `workflow` scope (classic) or
# "Actions: write" (fine-grained) on the repository. Read from
# $GITHUB_TOKEN / $GH_TOKEN, else from $NIGHTLY_TOKEN_FILE
# (default ~/.config/funlang/nightly-token). Without a token the script logs
# and exits 0, so cron stays quiet and the workflow's own schedule remains the
# fallback.
#
# Usage:
#   trigger-nightly.sh [--dry-run] [--force]
#   --dry-run  show what would happen, make no API call
#   --force    dispatch even if a nightly for the night exists (no effect on
#              an in-flight run: the workflow still serialises itself)
# ============================================================
set -eu

REPO=${NIGHTLY_REPO:-funlang/fun}
WORKFLOW=${NIGHTLY_WORKFLOW:-release.yml}
REF=${NIGHTLY_REF:-main}
TOKEN_FILE=${NIGHTLY_TOKEN_FILE:-$HOME/.config/funlang/nightly-token}
DEFAULT_REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
REPO_DIR=${NIGHTLY_REPO_DIR:-$DEFAULT_REPO_DIR}
LOG_PREFIX=${NIGHTLY_LOG_PREFIX:-nightly-trigger}

DRY_RUN=false
FORCE=false
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=true ;;
    --force) FORCE=true ;;
    -h|--help) sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "$LOG_PREFIX: unknown argument: $arg" >&2; exit 2 ;;
  esac
done

log() { printf '%s %s\n' "$(TZ='Asia/Shanghai' date +'%Y-%m-%d %H:%M:%S')" "$*"; }

for tool in git curl jq date; do
  command -v "$tool" >/dev/null 2>&1 || { log "ERROR: $tool not found in PATH" >&2; exit 1; }
done

api() {
  # api <method> <path> [body]
  _method=$1
  _path=$2
  _body=${3:-}
  if [ -n "$_body" ]; then
    curl -sS -X "$_method" \
      -H "Authorization: Bearer $TOKEN" \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      -d "$_body" "https://api.github.com$_path"
  else
    curl -sS -X "$_method" \
      -H "Authorization: Bearer $TOKEN" \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      "https://api.github.com$_path"
  fi
}

TOKEN=${GITHUB_TOKEN:-${GH_TOKEN:-}}
if [ -z "$TOKEN" ] && [ -r "$TOKEN_FILE" ]; then
  TOKEN=$(tr -d '[:space:]' < "$TOKEN_FILE")
fi
if [ -z "$TOKEN" ]; then
  log "no GitHub token in GITHUB_TOKEN, GH_TOKEN or $TOKEN_FILE; leaving timing to GitHub's scheduler"
  exit 0
fi

# A nightly published on day D names the night that just ended (D-1), so at
# 04:37 the tag we want is *-nightly.<yesterday>. The workflow derives the same
# date for a dispatch, so this check and the tag the run creates always agree.
YMD=$(TZ='Asia/Shanghai' date -d 'yesterday' +%Y%m%d)
NIGHT_TAG_RE="refs/tags/v[0-9][0-9.]*-nightly\.${YMD}(\.([0-9]+))?\$"

log "night=$YMD repo=$REPO workflow=$WORKFLOW ref=$REF"

if [ "$FORCE" = false ] && git -C "$REPO_DIR" ls-remote --tags --refs origin "v*-nightly.${YMD}*" 2>/dev/null \
     | grep -Eq "$NIGHT_TAG_RE"; then
  log "nightly for $YMD already published; nothing to do"
  exit 0
fi

# If a run is still queued or in progress, another dispatch would only wait
# behind it in the same concurrency group. Skip while it is fresh; after two
# hours assume it is stuck and let a retry through.
STARTED_AT=$(TZ='UTC' date +'%Y-%m-%dT%H:%M:%SZ')
if [ "$FORCE" = false ]; then
  ACTIVE=$(api GET "/repos/$REPO/actions/workflows/$WORKFLOW/runs?per_page=10" \
    | jq -r --arg cutoff "$(TZ='UTC' date -d '2 hours ago' +'%Y-%m-%dT%H:%M:%SZ')" '
        [.workflow_runs[]
         | select(.status != "completed")
         | select(.created_at >= $cutoff)
         | select(.event == "workflow_dispatch" or .event == "schedule")]
        | length' 2>/dev/null || echo 0)
  if [ "${ACTIVE:-0}" -gt 0 ]; then
    log "another release run is still active; skipping this attempt"
    exit 0
  fi
fi

if [ "$DRY_RUN" = true ]; then
  log "dry-run: would POST /repos/$REPO/actions/workflows/$WORKFLOW/dispatches ref=$REF channel=nightly"
  exit 0
fi

BODY=$(jq -cn --arg ref "$REF" '{ref:$ref, inputs:{channel:"nightly"}}')
CODE=$(curl -sS -o /tmp/nightly-dispatch-body.$$ -w '%{http_code}' \
  -X POST \
  -H "Authorization: Bearer $TOKEN" \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  -d "$BODY" \
  "https://api.github.com/repos/$REPO/actions/workflows/$WORKFLOW/dispatches" || echo 000)
BODY_TEXT=$(cat /tmp/nightly-dispatch-body.$$ 2>/dev/null || true)
rm -f /tmp/nightly-dispatch-body.$$

case "$CODE" in
  204) ;;
  401|403)
    log "ERROR: dispatch rejected ($CODE): $BODY_TEXT" >&2
    log "the token needs the workflow scope (classic) or Actions: write (fine-grained)" >&2
    exit 1 ;;
  *)
    log "ERROR: dispatch failed ($CODE): $BODY_TEXT" >&2
    exit 1 ;;
esac

log "dispatched $WORKFLOW on $REF"

# Report the run URL when it appears. Not fatal: the dispatch itself is the
# delivery, and the next cron attempt retries if the run never shows up.
for _ in 1 2 3 4 5 6; do
  sleep 5
  URL=$(api GET "/repos/$REPO/actions/workflows/$WORKFLOW/runs?event=workflow_dispatch&per_page=5" \
    | jq -r --arg since "$STARTED_AT" '
        [.workflow_runs[] | select(.created_at >= $since)][0].html_url // empty' 2>/dev/null || true)
  if [ -n "$URL" ]; then
    log "run: $URL"
    exit 0
  fi
done

log "warning: dispatch accepted but no run appeared yet" >&2
exit 0
