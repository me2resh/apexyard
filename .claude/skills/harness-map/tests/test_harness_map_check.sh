#!/usr/bin/env bash
# shellcheck disable=SC2016  # Backticks in the expected Markdown are literal.
# bin/harness-map-check on fixture repos (me2resh/apexyard#2176, AgDR-0326).
# Scenarios: "the check script finds a stale map" and
# "advisory warning on a change".

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

run_check() { # args...
  rc=0
  "$CHECK" "$@" > "$SB/out" 2> "$SB/err" || rc=$?
}

# --- A missing map ---
M="$SB/missing"
make_repo "$M"
commit_all "$M" init
run_check --root "$M"
check 'missing map exits non-zero' test "$rc" = 1
check 'missing map names the architecture file' grep -qF 'missing map: docs/harness-map/architecture.md' "$SB/out"
check 'missing map names AGENTS.md' grep -qF 'missing map section: AGENTS.md' "$SB/out"

# --- A current map ---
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
run_check --root "$R" --today 2026-10-15
check 'current map exits 0' test "$rc" = 0
check 'current map says current' grep -qF 'harness-map: current (3 map files)' "$SB/out"

# --- Scenario: the check script finds a stale map ---
run_check --root "$R" --today 2026-11-15
check 'stale map exits non-zero' test "$rc" = 1
check 'stale map names the stale file' grep -qF 'stale map: docs/harness-map/architecture.md (stale_after 2026-10-31' "$SB/out"
check 'stale map names each stale area file' grep -qF 'stale map: docs/harness-map/areas/api.md' "$SB/out"
HARNESS_MAP_TODAY=2026-11-15 run_check --root "$R"
check 'HARNESS_MAP_TODAY also sets the date' test "$rc" = 1
check 'the stale_after day itself is still current' test "$("$CHECK" --root "$R" --today 2026-10-31 > /dev/null; echo $?)" = 0

# A map file with no stale_after counts as stale.
cp -R "$R" "$SB/nodate"
sed '/^stale_after:/d' "$SB/nodate/docs/harness-map/areas/web.md" > "$SB/web.md"
cat "$SB/web.md" > "$SB/nodate/docs/harness-map/areas/web.md"
run_check --root "$SB/nodate" --today 2026-10-15
check 'no stale_after exits non-zero' test "$rc" = 1
check 'no stale_after names the file' grep -qF 'no valid stale_after date: docs/harness-map/areas/web.md' "$SB/out"

# --- Scenario: advisory warning on a change ---
g -C "$R" checkout -q -b feature
printf 'c\n' > "$R/src/api/c.js"
printf 'd\n' > "$R/src/api/d.js"
commit_all "$R" 'feat: api change' 2026-11-14T12:00:00
run_check --root "$R" --today 2026-11-15 --changed main
check '--changed exits 0 for a stale area' test "$rc" = 0
check '--changed prints one advisory line for that area' test "$(grep -c 'advisory' "$SB/out")" = 1
check 'the advisory line names the stale area' grep -qF 'advisory: docs/harness-map/areas/api.md is past stale_after (2026-10-31)' "$SB/out"
check 'the advisory line names the changed path' grep -qF 'touches src/api/c.js and 1 more in that area' "$SB/out"
check 'an area that the change does not touch gets no line' test -z "$(grep -F 'areas/web.md' "$SB/out")"
run_check --root "$R" --today 2026-10-15 --changed main
check '--changed is silent when the area map is current' test ! -s "$SB/out"
check '--changed exits 0 when the area map is current' test "$rc" = 0
run_check --root "$R" --today 2026-11-15 --changed no-such-ref
check '--changed exits 0 when the base ref is unknown' test "$rc" = 0
run_check --root "$M" --changed main
check '--changed exits 0 when there is no map' test "$rc" = 0

finish
