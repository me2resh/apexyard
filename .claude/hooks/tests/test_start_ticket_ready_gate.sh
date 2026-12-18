#!/bin/bash
# /start-ticket refuses a request issue that is not ready (GH-2310). Bash 3.2.
# shellcheck source=/dev/null
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd -P)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export APEXYARD_OPS_DISABLE_PIN=1 CLAUDE_CODE_SESSION_ID=ready-gate-2310
export APEXYARD_OPS_PIN_DIR="$TMP/pins"
mkdir -p "$TMP/ops/.claude/hooks" "$TMP/ops/bin" "$TMP/fixtures"
cp "$ROOT"/.claude/hooks/_lib*.sh "$TMP/ops/.claude/hooks/"
cp "$ROOT/bin/apexyard-start-ticket" "$TMP/ops/bin/"
touch "$TMP/ops/.apexyard-fork"
printf 'projects: []\n' > "$TMP/ops/apexyard.projects.yaml"
# The stub returns the fixture file named by the issue number.
cat > "$TMP/ops/.claude/hooks/_lib-tracker.sh" <<STUB
tracker_view() {
  [ -f "$TMP/fixtures/\$1.json" ] || return 1
  cat "$TMP/fixtures/\$1.json"
}
STUB
git -C "$TMP/ops" init -q
git -C "$TMP/ops" remote add origin https://github.com/me2resh/apexyard.git
cd -P "$TMP/ops" || exit 1
pass=0; fail=0
check() {
  local want=$1 name=$2 rc=0
  shift 2
  "$@" > "$TMP/out" 2>&1 || rc=$?
  if [ "$rc" = "$want" ]; then pass=$((pass+1)); else
    printf 'FAIL: %s (wanted %s got %s)\n' "$name" "$want" "$rc"
    cat "$TMP/out"; fail=$((fail+1))
  fi
}
issue() { # number labels-json body
  jq -n --argjson l "$2" --arg b "$3" '{title:"[Feature] gated work",url:"https://example.test/x",state:"OPEN",labels:$l,body:$b}' > "$TMP/fixtures/$1.json"
}
start() {
  local rc=0
  rm -f .git/apexyard-ticket
  /bin/bash bin/apexyard-start-ticket "me2resh/apexyard#$1" > "$TMP/start.out" 2>&1 || rc=$?
  cat "$TMP/start.out"
  return "$rc"
}
issue 1 '[{"name":"request"}]' $'Intro\nRequest page: https://example.test/r/1\nMore'
issue 2 '[{"name":"request"}]' 'No page line here'
issue 3 '[{"name":"request"},{"name":"ready"}]' 'Request page: https://example.test/r/3'
issue 4 '[{"name":"enhancement"}]' 'Plain'
issue 5 '[{"name":"Request"}]' 'Request page: https://example.test/r/5'
issue 6 '[{"name":"REQUEST"},{"name":"Ready"}]' 'Request page: https://example.test/r/6'
issue 7 '[]' 'Plain'
jq -n '{title:"[Feature] t",url:"https://example.test/8",state:"OPEN",body:"x"}' > "$TMP/fixtures/8.json"
issue 9 '["request"]' 'Request page: http://example.test/insecure'

check 1 'refuses request without ready' start 1
check 0 'refusal prints the request page link' grep -q 'https://example.test/r/1' "$TMP/start.out"
check 0 'refusal says not ready' grep -q 'not ready' "$TMP/start.out"
check 0 'refusal writes no marker' test ! -e .git/apexyard-ticket
check 1 'refuses request without a page line' start 2
check 0 'no-link refusal says no request page' grep -q 'names no request page' "$TMP/start.out"
check 0 'no-link refusal writes no marker' test ! -e .git/apexyard-ticket
check 0 'accepts request with ready' start 3
check 0 'ready start writes the marker' grep -qx 'number=3' .git/apexyard-ticket
check 0 'accepts plain issue' start 4
check 1 'label case is ignored: Request refused' start 5
check 0 'case-folded refusal keeps the link' grep -q 'https://example.test/r/5' "$TMP/start.out"
check 0 'label case is ignored: Request + Ready accepted' start 6
check 0 'accepts issue with an empty label list' start 7
check 0 'accepts tracker that returns no labels' start 8
check 1 'refuses glab-style string labels' start 9
check 0 'non-https page line is not printed' sh -c '! grep -q insecure "$1"' _ "$TMP/start.out"
check 1 'failed tracker read still stops' start 404

printf 'ready-gate tests: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" = 0 ]
