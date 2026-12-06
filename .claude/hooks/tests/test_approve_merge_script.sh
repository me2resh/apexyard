#!/bin/bash
# Test the read-only approval checks with a stub forge.
set -u
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
SRC_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
SCRIPT="$SRC_ROOT/.claude/skills/approve-merge/scripts/approve-merge.sh"
PASS=0 FAIL=0
pass() { printf 'PASS: %s\n' "$1"; PASS=$((PASS+1)); }
fail() { printf 'FAIL: %s\n' "$1" >&2; FAIL=$((FAIL+1)); }
if [ ! -x "$SCRIPT" ]; then
  fail 'executable script exists'
  exit 1
fi
if grep -qE 'gh pr merge|glab mr merge|tracker_pr_merge|approved_by|>[^;]*session/reviews' "$SCRIPT"; then
  fail 'script has no merge command or marker write'
else
  pass 'script has no merge command or marker write'
fi
SB=$(mktemp -d "$SRC_ROOT/.approve-merge-test.XXXXXX") || exit 1
trap 'rm -rf "$SB"' EXIT
mkdir -p "$SB/.claude/hooks" "$SB/.claude/session/reviews" "$SB/bin"
touch "$SB/.apexyard-fork"
cp "$SRC_ROOT/.claude/hooks/"_lib-*.sh "$SB/.claude/hooks/"
cp "$SRC_ROOT/.claude/project-config.defaults.json" "$SB/.claude/"
cat > "$SB/bin/gh" <<'GH'
#!/bin/bash
set -u
case "$*" in
  *'--json state,'*) jq -cn --arg state "$TEST_STATE" '{state:$state,isDraft:false,mergeable:"MERGEABLE",headRefOid:"abc123",mergeStateStatus:"CLEAN",baseRefName:"dev"}' ;;
  *'--json url,baseRefName'*) echo 'https://github.com/owner/repo/pull/42' ;;
  *'--json headRefName'*) printf '%s\n' "$TEST_BRANCH" ;;
  *'--json title'*) printf '%s\n' "$TEST_TITLE" ;;
  *'--json body'*) [ "$TEST_BODY" != READ_ERROR ] || exit 1; printf '%s' "$TEST_BODY" ;;
  *'.behind_by'*) printf '%s\n' "$TEST_BEHIND" ;;
  *'.merge_base_commit.sha'*) echo base123 ;;
  *) exit 1 ;;
esac
GH
chmod +x "$SB/bin/gh"
export PATH="$SB/bin:$PATH"
export TEST_STATE=OPEN TEST_BRANCH=feature/example TEST_TITLE='feat(#42): example' TEST_BODY='Released-From: abc123' TEST_BEHIND=0
MARKER="$SB/.claude/session/reviews/owner__repo__42-rex.approved"
# Start with no markers. A missing review must not create one.
before=$(ls -a "$SB/.claude/session/reviews")
run() {
  bash "$SCRIPT" 42 owner/repo "$SB" > "$SB/out" 2> "$SB/err"
  RC=$?
}
expect_code() {
  run
  if [ "$RC" -eq "$2" ] && { [ "$2" -eq 0 ] || [ ! -s "$SB/out" ]; }; then pass "$1"; else fail "$1 (exit $RC)"; fi
}
expect_code 'missing marker' 12
after=$(ls -a "$SB/.claude/session/reviews")
[ "$before" = "$after" ] && pass 'missing marker leaves empty directory unchanged' || fail 'missing marker changed directory'
printf '%s\n' abc123 > "$MARKER"
before=$(ls -a "$SB/.claude/session/reviews"; cksum "$MARKER")
expect_code 'normal PR' 0
if [ "$(wc -l < "$SB/out" | tr -d ' ')" = 1 ] && jq -e --arg home "$SB" '.marker_home == $home and .pr_host_repo == "owner/repo" and .strategy == "squash" and .release_class == false and .head_sha == "abc123" and length == 5' "$SB/out" >/dev/null; then
  pass 'normal PR prints one compact JSON result'
else
  fail 'normal PR JSON result'
fi
after=$(ls -a "$SB/.claude/session/reviews"; cksum "$MARKER")
[ "$before" = "$after" ] && pass 'normal PR leaves markers unchanged' || fail 'normal PR changed markers'
TEST_BRANCH=sync/main-to-dev-after-v1.0.0
expect_code 'sync PR' 0
jq -e '.strategy == "merge"' "$SB/out" >/dev/null && pass 'sync strategy' || fail 'sync strategy'
TEST_BRANCH=release/v1.2.3
expect_code 'release PR' 0
jq -e '.release_class == true and .strategy == "squash"' "$SB/out" >/dev/null && pass 'release classification' || fail 'release classification'
TEST_BODY=''
expect_code 'release empty body' 13
TEST_BODY=READ_ERROR
expect_code 'release unreadable body' 13
TEST_TITLE=''
expect_code 'release empty title' 13
TEST_TITLE='feat(#42): example' TEST_BRANCH=feature/example TEST_STATE=CLOSED
expect_code 'closed PR' 1
TEST_STATE=OPEN
printf '%s\n' stale > "$MARKER"
# Stub graph checks for deterministic carry-over and refresh outcomes.
cat > "$SB/.claude/hooks/_lib-merge-behind.sh" <<'LIB'
is_pr_behind_base() { printf '%s\n' "$TEST_GRAPH"; }
merge_refresh_required() { printf '%s\n' "$TEST_REFRESH"; }
rex_approval_carries_over() { printf '%s\n' "$TEST_CARRY"; }
LIB
export TEST_GRAPH=false TEST_REFRESH=required TEST_CARRY=false
expect_code 'stale Rex marker' 12
TEST_CARRY=unknown
expect_code 'unknown carry-over' 12
TEST_CARRY=true
expect_code 'verified carry-over' 0
rm "$MARKER"
printf '%s\n' abc123 > "$SB/.claude/session/reviews/42-rex.approved"
expect_code 'near-miss marker' 12
grep -q 'do not move, rename or copy' "$SB/err" && pass 'near-miss recovery guidance' || fail 'near-miss recovery guidance'
printf '%s\n' abc123 > "$MARKER"
TEST_GRAPH=true
expect_code 'behind PR requires refresh' 10
grep -q 'behind its base' "$SB/err" && pass 'behind-base explanation' || fail 'behind-base explanation'
TEST_REFRESH=skippable
expect_code 'unrelated base changes skip refresh' 0
# #2192: merge.dependents reaches merge_refresh_required as a sixth argument.
cat > "$SB/.claude/hooks/_lib-merge-behind.sh" <<'LIB'
is_pr_behind_base() { printf '%s\n' "$TEST_GRAPH"; }
merge_refresh_required() { printf '%s' "${6:-}" > "$TEST_DEP_OUT"; printf '%s\n' "$TEST_REFRESH"; }
rex_approval_carries_over() { printf '%s\n' "$TEST_CARRY"; }
LIB
export TEST_DEP_OUT="$SB/dep-arg"
printf '%s\n' '{"merge":{"dependents":{"src/a.ts":["src/b.ts"]}}}' > "$SB/.claude/project-config.json"
expect_code 'dependents map: skippable refresh' 0
if jq -e '. == {"src/a.ts":["src/b.ts"]}' "$TEST_DEP_OUT" >/dev/null 2>&1; then
  pass 'dependents map is passed to merge_refresh_required'
else
  fail "dependents map is passed to merge_refresh_required (got: $(cat "$TEST_DEP_OUT" 2>/dev/null))"
fi
rm -f "$SB/.claude/project-config.json"
TEST_GRAPH=unknown
expect_code 'unknown behind-base state' 11
TEST_GRAPH=''
expect_code 'empty behind-base state' 11
printf '%s\n' '{"merge":{"require_up_to_date":false}}' > "$SB/.claude/project-config.json"
expect_code 'explicit false disables behind check' 0

# Convoy evidence (me2resh/apexyard#2239). Each case fails when the script
# has no evidence check, so the new cases fail on the base commit.
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0
cp "$SRC_ROOT/.claude/hooks/_lib-merge-behind.sh" "$SB/.claude/hooks/_lib-merge-behind.sh"
cat >> "$SB/.claude/hooks/_lib-merge-behind.sh" <<'LIB'
is_pr_behind_base() { printf '%s\n' "$TEST_GRAPH"; }
merge_refresh_required() { printf '%s\n' "$TEST_REFRESH"; }
rex_approval_carries_over() { printf '%s\n' "$TEST_CARRY"; }
LIB
git -C "$SB" init -q -b main
git -C "$SB" config user.email 'dev@example.com'
git -C "$SB" config user.name 'dev'
mkdir -p "$SB/.github/workflows" "$SB/.claude/session/convoys"
printf '%s\n' base > "$SB/app.txt"
printf '%s\n' v1 > "$SB/.github/workflows/tests.yml"
git -C "$SB" add -- app.txt .github/workflows/tests.yml
git -C "$SB" -c commit.gpgsign=false commit -q -m base
B0=$(git -C "$SB" rev-parse HEAD)
git -C "$SB" branch dev "$B0"
git -C "$SB" checkout -q -b pr-head "$B0"
printf '%s\n' pr > "$SB/app.txt"
git -C "$SB" add -- app.txt
git -C "$SB" -c commit.gpgsign=false commit -q -m pr
H=$(git -C "$SB" rev-parse HEAD)
git -C "$SB" checkout -q main
printf '%s\n' other > "$SB/other.txt"
git -C "$SB" add -- other.txt
git -C "$SB" -c commit.gpgsign=false commit -q -m 'base moves'
B1=$(git -C "$SB" rev-parse HEAD)
printf '%s\n' more > "$SB/more.txt"
git -C "$SB" add -- more.txt
git -C "$SB" -c commit.gpgsign=false commit -q -m 'base moves again'
B2=$(git -C "$SB" rev-parse HEAD)
git -C "$SB" checkout -q -b pr-wf "$B0"
printf '%s\n' v2 > "$SB/.github/workflows/tests.yml"
git -C "$SB" add -- .github/workflows/tests.yml
git -C "$SB" -c commit.gpgsign=false commit -q -m 'workflows change'
H2=$(git -C "$SB" rev-parse HEAD)
git -C "$SB" checkout -q main
git -C "$SB" remote add origin 'https://github.com/owner/repo.git'
T=$(git -C "$SB" merge-tree --write-tree "$H" "$B1")
T2=$(git -C "$SB" merge-tree --write-tree "$H2" "$B1")
PREFIX=1111111111111111111111111111111111111111
CONVOY_ID=20261206T040000Z-abcdef
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
CRECORD="$SB/.claude/session/convoys/owner__repo__${CONVOY_ID}.json"
GOOD_RUNS='[{"workflow":"tests.yml","run_id":1001,"run_attempt":1,"check_suite_id":9001}]'
GOOD_CONFIG='{"merge":{"convoy":{"enabled":true,"workflows":["tests.yml"],"pr_scoped_checks":["Verify Ticket ID"],"max_age_minutes":180}}}'
RULES_BOTH='[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"hook test suite"},{"context":"Verify Ticket ID"}]}}]'
CHECKS_OK='{"total_count":1,"check_runs":[{"name":"hook test suite","status":"completed","conclusion":"success","check_suite":{"id":9001}}]}'
write_convoy_record() {
  jq -n \
    --arg id "$CONVOY_ID" --arg created "$3" --arg head "$1" --arg tree "$2" \
    --arg prefix "$PREFIX" --argjson runs "$4" \
    '{schema:1,convoy_id:$id,repo:"owner/repo",base_branch:"dev",round:1,created_at:$created,
      entries:[{pr:42,head_sha:$head,prefix_sha:$prefix,tree:$tree,runs:$runs}]}' > "$CRECORD"
}
cat > "$SB/bin/gh" <<'GH'
#!/bin/bash
set -u
mode=${CONVOY_GH_MODE:-ok}
convoy_fault() {
  if [ "$mode" = timeout ]; then
    exit 124
  fi
  if [ "$mode" = error ]; then
    printf '%s\n' 'gh: HTTP 500' >&2
    exit 1
  fi
}
case "$*" in
  *'--json state,'*) jq -cn --arg state "$TEST_STATE" --arg head "$TEST_HEAD" '{state:$state,isDraft:false,mergeable:"MERGEABLE",headRefOid:$head,mergeStateStatus:"CLEAN",baseRefName:"dev"}' ;;
  *'--json url,baseRefName'*) echo 'https://github.com/owner/repo/pull/42' ;;
  *'--json headRefName'*) printf '%s\n' "$TEST_BRANCH" ;;
  *'--json title'*) printf '%s\n' "$TEST_TITLE" ;;
  *'--json body'*) printf '%s' "$TEST_BODY" ;;
  *'.behind_by'*) printf '%s\n' "$TEST_BEHIND" ;;
  *'.merge_base_commit.sha'*) echo base123 ;;
  *graphql*)
    convoy_fault
    jq -n --arg base "$CONVOY_BASE_SHA" --arg tree "$CONVOY_PREFIX_TREE" \
      '{data:{repository:{ref:{target:{oid:$base}},prefix:{tree:{oid:$tree}}}}}'
    ;;
  *actions/runs/*)
    convoy_fault
    jq -n \
      --arg head "$CONVOY_RUN_HEAD" --arg event "$CONVOY_RUN_EVENT" --arg path "$CONVOY_RUN_PATH" \
      --arg status "${CONVOY_RUN_STATUS:-completed}" --arg conclusion "$CONVOY_RUN_CONCLUSION" \
      --argjson attempt "${CONVOY_RUN_ATTEMPT:-1}" --argjson suite "${CONVOY_RUN_SUITE:-9001}" \
      '{head_sha:$head,event:$event,path:$path,status:$status,conclusion:$conclusion,run_attempt:$attempt,check_suite_id:$suite}'
    ;;
  *rules/branches/*) convoy_fault; printf '%s\n' "$CONVOY_RULES" ;;
  *protection*) convoy_fault; printf '%s\n' 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  *repos/owner/repo/commits/*/check-runs*) convoy_fault; printf '%s\n' "$CONVOY_CHECKS" ;;
  *) exit 1 ;;
esac
GH
chmod +x "$SB/bin/gh"
reset_convoy() {
  export TEST_GRAPH=true TEST_REFRESH=required TEST_CARRY=false
  export TEST_STATE=OPEN TEST_BRANCH=feature/example TEST_TITLE='feat(#42): example' TEST_BODY='body' TEST_BEHIND=0
  export TEST_HEAD="$H"
  export CONVOY_GH_MODE=ok CONVOY_BASE_SHA="$B1" CONVOY_PREFIX_TREE="$T"
  export CONVOY_RUN_HEAD="$PREFIX" CONVOY_RUN_EVENT=workflow_dispatch
  export CONVOY_RUN_PATH='.github/workflows/tests.yml' CONVOY_RUN_STATUS=completed
  export CONVOY_RUN_CONCLUSION=success CONVOY_RUN_ATTEMPT=1 CONVOY_RUN_SUITE=9001
  export CONVOY_RULES="$RULES_BOTH" CONVOY_CHECKS="$CHECKS_OK"
  printf '%s\n' "$GOOD_CONFIG" > "$SB/.claude/project-config.json"
  write_convoy_record "$H" "$T" "$NOW" "$GOOD_RUNS"
  printf '%s\n' "$H" > "$MARKER"
}
expect_convoy() {
  local label="$1" code="$2"
  if ! grep -q 'convoy_evidence_accepts' "$SCRIPT"; then
    fail "$label"
    return
  fi
  run
  if [ "$RC" -ne "$code" ]; then
    fail "$label (exit $RC)"
    printf 'stderr:\n%s\n' "$(cat "$SB/err")" >&2
    return
  fi
  if [ "$code" -eq 0 ]; then
    if grep -q "EVIDENCE: convoy ${CONVOY_ID} run 1001 tree ${T}" "$SB/err" \
      && ! grep -q 'behind its base' "$SB/err" \
      && jq -e --arg head "$H" '.strategy == "squash" and .head_sha == $head' "$SB/out" >/dev/null; then
      pass "$label"
    else
      fail "$label result"
    fi
  elif [ ! -s "$SB/out" ] && grep -q 'behind its base' "$SB/err" && ! grep -q '^EVIDENCE:' "$SB/err"; then
    pass "$label"
  else
    fail "$label kept the refresh stop"
  fi
}
reset_convoy
expect_convoy 'convoy exact tree accepts' 0
reset_convoy
write_convoy_record "$H2" "$T" "$NOW" "$GOOD_RUNS"
expect_convoy 'convoy changed head stays behind' 10
reset_convoy
CONVOY_BASE_SHA=$B2
expect_convoy 'convoy moved base stays behind' 10
reset_convoy
CONVOY_RUN_CONCLUSION=failure
expect_convoy 'convoy failed run stays behind' 10
reset_convoy
CONVOY_RUN_HEAD=2222222222222222222222222222222222222222
expect_convoy 'convoy wrong run head stays behind' 10
reset_convoy
CONVOY_RUN_EVENT=pull_request
expect_convoy 'convoy wrong event stays behind' 10
reset_convoy
CONVOY_RUN_PATH='.github/workflows/other.yml'
expect_convoy 'convoy wrong workflow stays behind' 10
reset_convoy
CONVOY_CHECKS='{"total_count":1,"check_runs":[{"name":"other","status":"completed","conclusion":"success","check_suite":{"id":9001}}]}'
expect_convoy 'convoy missing required check stays behind' 10
reset_convoy
CONVOY_GH_MODE='timeout'
expect_convoy 'convoy forge timeout stays behind' 10
reset_convoy
CONVOY_GH_MODE=error
expect_convoy 'convoy forge error stays behind' 10
reset_convoy
printf '%s\n' '{"merge":{"convoy":{"enabled":false,"workflows":["tests.yml"],"max_age_minutes":180}}}' > "$SB/.claude/project-config.json"
expect_convoy 'convoy disabled feature stays behind' 10
reset_convoy
printf '%s\n' '{"merge":{"convoy":{"enabled":true,"workflows":[],"max_age_minutes":180}}}' > "$SB/.claude/project-config.json"
expect_convoy 'convoy empty lane stays behind' 10
reset_convoy
rm -f "$CRECORD"
expect_convoy 'convoy no recorded run stays behind' 10
reset_convoy
export TEST_HEAD="$H2"
printf '%s\n' "$H2" > "$MARKER"
write_convoy_record "$H2" "$T2" "$NOW" "$GOOD_RUNS"
CONVOY_PREFIX_TREE=$T2
expect_convoy 'convoy changed workflows tree stays behind' 10
reset_convoy
CONVOY_RUN_ATTEMPT=2
expect_convoy 'convoy new run attempt stays behind' 10
reset_convoy
CONVOY_CHECKS='{"total_count":1,"check_runs":[{"name":"hook test suite","status":"completed","conclusion":"success","check_suite":{"id":1111}}]}'
expect_convoy 'convoy check outside recorded suite stays behind' 10
printf 'Passed: %s\nFailed: %s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
