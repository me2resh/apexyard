#!/usr/bin/env bash
# The pi, opencode and Cursor adapter scripts keep a person's own files
# (me2resh/apexyard#2324).

set -u

# Isolate from live Claude Code session pin/cache (me2resh/apexyard#1549).
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/adapter-own-files.XXXXXX")
trap 'rm -rf "$TMPROOT"' EXIT

PASS=0
FAIL=0

check() {
  local label="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "  ok   $label"
    PASS=$((PASS+1))
  else
    echo "  FAIL $label" >&2
    FAIL=$((FAIL+1))
  fi
}

own() {
  mkdir -p "$(dirname "$1")"
  printf 'own\n' > "$1"
}

echo "== pi installer"
PI="$TMPROOT/pi/.pi/extensions"
install_pi() { bash "$ROOT/bin/install-pi-adapter.sh" --root "$ROOT" --target-dir "$PI"; }
check "pi: first install" install_pi
own "$PI/apexyard/mine.ts"
check "pi: second install" install_pi
check "pi: own file stays" grep -qx own "$PI/apexyard/mine.ts"
check "pi: adapter is installed" test -f "$PI/apexyard/derive-gates-core.ts"

echo "== opencode installer"
OC="$TMPROOT/oc/.opencode"
install_oc() { bash "$ROOT/bin/install-opencode-adapter.sh" --root "$ROOT" --target-dir "$OC/plugins"; }
check "opencode: first install" install_oc
own "$OC/apexyard/mine.ts"
own "$OC/plugins/apexyard/index.ts"
own "$OC/plugins/apexyard/notes.md"
check "opencode: upgrade from the in-tree layout" install_oc
check "opencode: own file stays" grep -qx own "$OC/apexyard/mine.ts"
check "opencode: own file in the old folder stays" grep -qx own "$OC/plugins/apexyard/notes.md"
check "opencode: old entry is gone" test ! -e "$OC/plugins/apexyard/index.ts"
check "opencode: a later run still works" install_oc

echo "== opencode installer: a stopped install repairs itself"
rm -f "$OC/apexyard/mine.ts" "$OC/apexyard/index.ts" "$OC/apexyard/derive-gates-core.ts"
check "opencode: partial folder without index.ts is repaired" install_oc
check "opencode: entry is back" test -f "$OC/apexyard/index.ts"

echo "== Cursor overlay"
CU="$TMPROOT/cursor"
mkdir -p "$CU/.claude/hooks"
cp "$ROOT/.claude/hooks/cursor-session-pin.sh" "$CU/.claude/hooks/"
sync_cursor() { bash "$ROOT/bin/sync-cursor-adapter.sh" --root "$CU" "$@" >"$CU/out" 2>&1; }
own "$CU/.cursor/hooks.json"
check "cursor: sync" sync_cursor
kept=$(find "$CU/.cursor" -name 'hooks.json.bak-*' | head -n 1)
check "cursor: own hooks.json is kept" grep -qx own "${kept:-/nonexistent}"
check "cursor: output says so" grep -q '^KEPT: .cursor/hooks.json' "$CU/out"
own "$CU/.cursor/rules/mine.mdc"
check "cursor: --clean" sync_cursor --clean
check "cursor: --clean names the own rule" grep -qF 'REMOVING (--clean): .cursor/rules/mine.mdc' "$CU/out"

echo
echo "Passed: $PASS"
echo "Failed: $FAIL"
[ "$FAIL" -eq 0 ]
