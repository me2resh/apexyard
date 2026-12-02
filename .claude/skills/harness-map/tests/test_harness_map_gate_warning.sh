#!/usr/bin/env bash
# The advisory stale-map warning on `gh pr create` (me2resh/apexyard#2176,
# AgDR-0326 item 10). The hook prints one line per stale area and never
# changes a gate result: it exits 0 on every path.

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

HOOK="$ROOT/.claude/hooks/warn-stale-harness-map.sh"
DISPATCH="$ROOT/.claude/hooks/dispatch-bash.sh"
PR_CMD='{"tool_input":{"command":"gh pr create --base main --title t --body b"}}'
OTHER_CMD='{"tool_input":{"command":"git status"}}'

# run_hook_in <dir> <payload> [<hook>]: run the hook from <dir>.
run_hook_in() {
  local dir=$1 payload=$2 hook=${3:-$HOOK}
  rc=0
  (cd "$dir" && printf '%s' "$payload" | "$hook") > "$SB/out" 2> "$SB/err" || rc=$?
}

# --- A repo with one area map and a change in that area ---
R="$SB/app"
make_repo "$R"
mkdir -p "$R/src/api" "$R/src/web" "$SB/notes/areas"
printf 'a\n' > "$R/src/api/a.js"
printf 'b\n' > "$R/src/web/b.js"
commit_all "$R" init 2026-10-01T12:00:00
printf 'API code.\n' > "$SB/notes/areas/api.md"
printf 'src/api/**\n' > "$SB/notes/areas/api.paths"
printf 'Web code.\n' > "$SB/notes/areas/web.md"
printf 'src/web/**\n' > "$SB/notes/areas/web.paths"
HARNESS_MAP_TODAY=2026-10-01 "$SCRIPTS/write-map.sh" "$R" --notes "$SB/notes" > /dev/null 2>&1
commit_all "$R" 'docs: map' 2026-10-01T13:00:00
g -C "$R" checkout -q -b feature
printf 'c\n' > "$R/src/api/c.js"
commit_all "$R" 'feat: api change' 2026-11-14T12:00:00

# (a) A stale area prints one advisory line, and the hook exits 0.
HARNESS_MAP_TODAY=2026-11-15 run_hook_in "$R" "$PR_CMD"
check 'stale area: the hook exits 0' test "$rc" = 0
check 'stale area: one advisory line on stderr' test "$(grep -c '^harness-map: advisory: docs/harness-map/areas/api.md' "$SB/err")" = 1
check 'stale area: nothing on stdout' test ! -s "$SB/out"

# (b) The exit code is the same with and without a stale map.
HARNESS_MAP_TODAY=2026-10-15 run_hook_in "$R" "$PR_CMD"
check 'current map: the hook exits 0' test "$rc" = 0
check 'current map: the hook prints nothing' test ! -s "$SB/err"

# Allow pin: an ordinary `gh pr create` in a repo with no map is silent.
P="$SB/plain"
make_repo "$P"
printf 'x\n' > "$P/x.txt"
commit_all "$P" init
run_hook_in "$P" "$PR_CMD"
check 'no map: the hook exits 0' test "$rc" = 0
check 'no map: the hook prints nothing' test ! -s "$SB/err"

# A command that is not `gh pr create` is silent.
HARNESS_MAP_TODAY=2026-11-15 run_hook_in "$R" "$OTHER_CMD"
check 'other command: the hook exits 0' test "$rc" = 0
check 'other command: the hook prints nothing' test ! -s "$SB/err"

# (c) A missing, failing or hung check script changes nothing.
F="$SB/fw"
mkdir -p "$F/.claude/hooks" "$F/bin"
cp "$HOOK" "$ROOT/.claude/hooks/_lib-gh-timeout.sh" "$F/.claude/hooks/"
chmod +x "$F/.claude/hooks/warn-stale-harness-map.sh"
FHOOK="$F/.claude/hooks/warn-stale-harness-map.sh"

HARNESS_MAP_TODAY=2026-11-15 run_hook_in "$R" "$PR_CMD" "$FHOOK"
check 'missing check script: the hook exits 0' test "$rc" = 0
check 'missing check script: the hook prints nothing' test ! -s "$SB/err"

printf '#!/bin/sh\necho "harness-map: boom" >&2\necho not-an-advisory\nexit 3\n' > "$F/bin/harness-map-check"
HARNESS_MAP_TODAY=2026-11-15 run_hook_in "$R" "$PR_CMD" "$FHOOK"
check 'failing check script: the hook exits 0' test "$rc" = 0
check 'failing check script: the hook prints nothing' test ! -s "$SB/err"

printf '#!/bin/sh\nsleep 5\necho "harness-map: advisory: docs/harness-map/late.md"\n' > "$F/bin/harness-map-check"
APEXYARD_HARNESS_MAP_HOOK_TIMEOUT=1 HARNESS_MAP_TODAY=2026-11-15 run_hook_in "$R" "$PR_CMD" "$FHOOK"
check 'hung check script: the hook exits 0' test "$rc" = 0
check 'hung check script: the hook prints nothing' test ! -s "$SB/err"

# The dispatcher runs the hook on the fail-open path, after the PR gates.
check 'the dispatcher lists the hook for gh pr create' \
  grep -qF '# APEXYARD_DISPATCH_GATE: Bash|gh pr create *|warn-stale-harness-map.sh' "$DISPATCH"
check 'the dispatcher calls it with run_hook' grep -qE '^[[:space:]]+run_hook warn-stale-harness-map\.sh$' "$DISPATCH"
check 'the dispatcher never calls it fail-closed' \
  test -z "$(grep -E 'run_fail_closed_hook[[:space:]]+warn-stale-harness-map' "$DISPATCH")"

finish
