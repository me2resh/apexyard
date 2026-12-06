#!/bin/bash
# Regression (#2248): a suite must not inherit the CI shard variables.
# CI sets HOOK_TEST_SHARD and HOOK_TEST_SHARDS for its runner. A suite that
# starts the runner itself (test_ci_tiers.sh) then lost part of its own list.
set -euo pipefail
unset HOOK_TEST_SHARD HOOK_TEST_SHARDS
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../../.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/run-hook-tests-shard-env.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/.claude/hooks/tests"
cp "$ROOT/bin/run-hook-tests.sh" "$tmp/bin/"
# The probe suite fails when either shard variable reaches it.
printf '%s\n' '#!/bin/bash' \
  '[ -z "${HOOK_TEST_SHARD+x}" ] && [ -z "${HOOK_TEST_SHARDS+x}" ]' \
  > "$tmp/.claude/hooks/tests/test_probe.sh"
printf '%s\n' .claude/hooks/tests/test_probe.sh > "$tmp/list"
# Shard 1 of 1 keeps the probe in this job, so only the leak can fail it.
if HOOK_TEST_SHARD=1 HOOK_TEST_SHARDS=1 /bin/bash "$tmp/bin/run-hook-tests.sh" \
    --files "$tmp/list" > "$tmp/result" 2>&1 &&
    grep -q 'PASS=1.*FAIL=0.*TOTAL=1' "$tmp/result"; then
  echo 'PASS: suites do not inherit HOOK_TEST_SHARD or HOOK_TEST_SHARDS'
else
  echo 'FAIL: a suite inherited the CI shard variables' >&2
  cat "$tmp/result" >&2
  exit 1
fi
