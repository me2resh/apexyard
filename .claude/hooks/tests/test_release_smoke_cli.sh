#!/usr/bin/env bash
# Check CLI errors without a smoke run.
set -u
# shellcheck source=/dev/null
. "$(dirname "${BASH_SOURCE[0]}")/_test-session-isolation.sh"
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
passed=0 failed=0
expect() {
  local label=$1 want=$2 rc=0
  shift 2
  "$@" > "$scratch/output" 2>&1 || rc=$?
  if [ "$rc" -eq "$want" ]; then
    echo "PASS: $label"; passed=$((passed + 1))
  else
    echo "FAIL: $label"; failed=$((failed + 1))
  fi
}
expect help 0 bash "$root/bin/release-smoke.sh" --help
expect 'missing stage' 2 bash "$root/bin/release-smoke.sh"
expect 'unknown stage' 2 bash "$root/bin/release-smoke.sh" unknown
expect 'missing base value' 2 bash "$root/bin/release-smoke.sh" upgrade --base-ref
expect 'extra argument' 2 bash "$root/bin/release-smoke.sh" install extra
# Replace candidate preparation in a temporary script. Do not run a stage.
mkdir -p "$scratch/bin"
ln -s "$root/.claude" "$scratch/.claude"
awk '/^check / { print "setup_candidate() { return 1; }" } { print }' \
  "$root/bin/release-smoke.sh" > "$scratch/bin/release-smoke.sh"
expect 'failed check exits non-zero' 1 bash "$scratch/bin/release-smoke.sh" all
cp "$scratch/output" "$scratch/failure"
expect 'failed check has a name' 0 grep -Fx 'FAIL: candidate: prepare local source' "$scratch/failure"
printf '%s passed, %s failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
