#!/bin/bash
# Check relative Cursor targets with a separate workspace.
# shellcheck source=/dev/null
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
TMP=$(mktemp -d)
TMP=$(cd "$TMP" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
GATE=${CURSOR_TEST_GATE:-$ROOT/block-protected-target-writes.sh}
export CLAUDE_PROJECT_DIR="$TMP/live" CLAUDE_CODE_SESSION_ID=cursorworkspace
mkdir -p "$TMP/live/.claude/hooks" "$TMP/worktree/.claude/hooks"
git init -q "$TMP/live"
git -C "$TMP/live" -c user.name=Test -c user.email=test@example.invalid commit -q --allow-empty -m fixture
git -C "$TMP/live" worktree add -q -b fixture "$TMP/linked"
printf '%s\n' "$TMP/live" > "$APEXYARD_OPS_PIN_DIR/ops-root-cursorworkspace"
mkdir -p "$TMP/linked/.claude/hooks"
ln -s "$TMP/live/.claude/hooks" "$TMP/linked/.claude/hooks/live-link"
PASS=0 FAIL=0
check() {
  local want=$1 label=$2 roots=$3 target=${4:-.claude/hooks/x.sh} tool=${5:-StrReplace} rc=0
  jq -cn --arg cwd "$TMP/live" --argjson roots "$roots" --arg target "$target" --arg tool "$tool" \
    '{tool_name:$tool,cwd:$cwd,workspace_roots:$roots,tool_input:{file_path:$target}}' > "$TMP/input"
  (cd "$TMP/live" && /bin/bash "$GATE" < "$TMP/input") > "$TMP/out" 2> "$TMP/err" || rc=$?
  if [ "$rc" = "$want" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); printf 'FAIL %s expected=%s actual=%s\n' "$label" "$want" "$rc"; cat "$TMP/err"
  fi
}
linked=$(jq -cn --arg root "$TMP/linked" '[$root]')
live=$(jq -cn --arg root "$TMP/live" '[$root]')
check 0 'linked workspace' "$linked"
check 2 'live workspace' "$live"
check 2 'absolute live target' "$linked" "$TMP/live/.claude/hooks/x.sh"
check 2 'relative live target' "$linked" '../live/.claude/hooks/x.sh'
check 2 'symlink to live hooks' "$linked" '.claude/hooks/live-link/x.sh'
check 2 'absent workspace' null
check 2 'empty workspace' '[]'
check 2 'multiple workspaces' "[$(jq -cn --arg root "$TMP/live" '$root'),$(jq -cn --arg root "$TMP/linked" '$root')]"
check 2 'relative workspace' '["../linked"]'
check 2 'invalid workspace' '[42]'
check 2 'other edit tool' "$linked" '.claude/hooks/x.sh' Edit
printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
