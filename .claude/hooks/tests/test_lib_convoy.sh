#!/bin/bash
# Evidence check for convoy slice 1 (me2resh/apexyard#2239, AgDR-0336).
# Each case fails when _lib-convoy.sh is absent, so this file fails on the
# base commit and passes only after the check exists.
set -u
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"

WT=$(cd "$(dirname "$0")/../../.." && pwd)
LIB="$WT/.claude/hooks/_lib-convoy.sh"
APPROVE="$WT/.claude/skills/approve-merge/scripts/approve-merge.sh"
DEFAULTS="$WT/.claude/project-config.defaults.json"
PASS=0
FAIL=0
pass() { printf 'PASS: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'FAIL: %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_TERMINAL_PROMPT=0

if grep -q 'convoy_evidence_accepts' "$APPROVE" 2>/dev/null; then
  pass 'approve-merge calls convoy_evidence_accepts'
else
  fail 'approve-merge calls convoy_evidence_accepts'
fi

if jq -e '.merge.convoy.enabled == false
  and (.merge.convoy.workflows | length == 0)
  and (.merge.convoy.pr_scoped_checks | length == 0)
  and .merge.convoy.max_age_minutes == 180
  and .merge.convoy.ci_timeout_minutes == 90' "$DEFAULTS" >/dev/null 2>&1; then
  pass 'shipped convoy defaults stay closed'
else
  fail 'shipped convoy defaults stay closed'
fi

if [ -r "$LIB" ] && grep -qE 'gh pr merge|tracker_pr_merge|git push|pulls/.*/merge' "$LIB"; then
  fail 'evidence check has no merge or push'
elif [ -r "$LIB" ]; then
  pass 'evidence check has no merge or push'
else
  fail 'evidence check has no merge or push'
fi

missing_cases() {
  local c
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    fail "$c"
  done <<'CASES'
exact tree
changed head
moved base
failed run
wrong run head
wrong event
wrong workflow
missing required check
forge timeout
forge error
disabled feature
empty lane
shipped default
no recorded run
changed workflows tree
new run attempt
check outside recorded suite
stale record
empty required checks with a verified run
CASES
}

if [ ! -r "$LIB" ]; then
  missing_cases
  printf 'Passed: %s\nFailed: %s\n' "$PASS" "$FAIL"
  exit 1
fi

if ! command -v git >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
  missing_cases
  printf 'Passed: %s\nFailed: %s\n' "$PASS" "$FAIL"
  exit 1
fi

REPO=$(mktemp -d "$WT/.convoy-lib-test.XXXXXX") || exit 1
trap 'rm -rf "$REPO"' EXIT
GHLOG="$REPO/gh.log"
ERR="$REPO/err"
PREFIX=1111111111111111111111111111111111111111
CONVOY_ID=20261206T040000Z-abcdef
export CONVOY_ID PREFIX GHLOG

mkdir -p "$REPO/.claude/session/convoys" "$REPO/bin"
cp "$DEFAULTS" "$REPO/.claude/project-config.defaults.json"
touch "$REPO/.apexyard-fork"

git -C "$REPO" init -b main >/dev/null
git -C "$REPO" config user.email 'dev@example.com'
git -C "$REPO" config user.name 'dev'
mkdir -p "$REPO/.github/workflows"
printf '%s\n' base > "$REPO/app.txt"
printf '%s\n' v1 > "$REPO/.github/workflows/tests.yml"
git -C "$REPO" add -- app.txt .github/workflows/tests.yml
git -C "$REPO" -c commit.gpgsign=false commit -m 'base' >/dev/null
B0=$(git -C "$REPO" rev-parse HEAD)
git -C "$REPO" branch dev "$B0"
git -C "$REPO" checkout -q -b pr-head "$B0"
printf '%s\n' pr > "$REPO/app.txt"
git -C "$REPO" add -- app.txt
git -C "$REPO" -c commit.gpgsign=false commit -m 'pr' >/dev/null
H=$(git -C "$REPO" rev-parse HEAD)
git -C "$REPO" checkout -q main
printf '%s\n' other > "$REPO/other.txt"
git -C "$REPO" add -- other.txt
git -C "$REPO" -c commit.gpgsign=false commit -m 'base moves' >/dev/null
B1=$(git -C "$REPO" rev-parse HEAD)
printf '%s\n' more > "$REPO/more.txt"
git -C "$REPO" add -- more.txt
git -C "$REPO" -c commit.gpgsign=false commit -m 'base moves again' >/dev/null
B2=$(git -C "$REPO" rev-parse HEAD)
git -C "$REPO" checkout -q -b pr-wf "$B0"
printf '%s\n' v2 > "$REPO/.github/workflows/tests.yml"
git -C "$REPO" add -- .github/workflows/tests.yml
git -C "$REPO" -c commit.gpgsign=false commit -m 'workflows change' >/dev/null
H2=$(git -C "$REPO" rev-parse HEAD)
git -C "$REPO" checkout -q main
git -C "$REPO" remote add origin 'https://github.com/convoyfix/repo.git'

T=$(git -C "$REPO" merge-tree --write-tree "$H" "$B1")
T2=$(git -C "$REPO" merge-tree --write-tree "$H2" "$B1")
TB2=$(git -C "$REPO" merge-tree --write-tree "$H" "$B2")
WF_B1=$(git -C "$REPO" rev-parse "$B1:.github/workflows")
WF_T2=$(git -C "$REPO" rev-parse "$T2:.github/workflows")
if [ "$B0" = "$B1" ] || [ "$T" = "$TB2" ] || [ "$WF_B1" = "$WF_T2" ]; then
  fail 'fixture trees are distinct'
  printf 'Passed: %s\nFailed: %s\n' "$PASS" "$FAIL"
  exit 1
fi
pass 'fixture trees are distinct'

RECORD="$REPO/.claude/session/convoys/convoyfix__repo__${CONVOY_ID}.json"
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
GOOD_RUNS='[{"workflow":"tests.yml","run_id":1001,"run_attempt":1,"check_suite_id":9001}]'

write_record() {
  jq -n \
    --arg id "$CONVOY_ID" \
    --arg created "$3" \
    --arg head "$1" \
    --arg tree "$2" \
    --arg prefix "$PREFIX" \
    --argjson runs "$4" \
    '{schema:1,convoy_id:$id,repo:"convoyfix/repo",base_branch:"dev",round:1,created_at:$created,
      entries:[{pr:42,head_sha:$head,prefix_sha:$prefix,tree:$tree,runs:$runs}]}' > "$RECORD"
}

write_config() {
  printf '%s\n' "$1" > "$REPO/.claude/project-config.json"
}

GOOD_CONFIG='{"merge":{"convoy":{"enabled":true,"workflows":["tests.yml"],"pr_scoped_checks":["Verify Ticket ID"],"max_age_minutes":180}}}'

cat > "$REPO/bin/gh" <<'GH'
#!/bin/bash
printf '%s\n' "$*" >> "$GHLOG"
mode=${CONVOY_GH_MODE:-ok}
if [ "$mode" = timeout ]; then
  exit 124
fi
if [ "$mode" = error ]; then
  printf '%s\n' 'gh: HTTP 500' >&2
  exit 1
fi
case "$*" in
  *graphql*)
    jq -n --arg base "$CONVOY_BASE_SHA" --arg tree "$CONVOY_PREFIX_TREE" \
      '{data:{repository:{ref:{target:{oid:$base}},prefix:{tree:{oid:$tree}}}}}'
    ;;
  *actions/runs/*)
    jq -n \
      --arg head "$CONVOY_RUN_HEAD" \
      --arg event "$CONVOY_RUN_EVENT" \
      --arg path "$CONVOY_RUN_PATH" \
      --arg status "${CONVOY_RUN_STATUS:-completed}" \
      --arg conclusion "$CONVOY_RUN_CONCLUSION" \
      --argjson attempt "${CONVOY_RUN_ATTEMPT:-1}" \
      --argjson suite "${CONVOY_RUN_SUITE:-9001}" \
      '{head_sha:$head,event:$event,path:$path,status:$status,conclusion:$conclusion,run_attempt:$attempt,check_suite_id:$suite}'
    ;;
  *rules/branches/*)
    printf '%s\n' "$CONVOY_RULES"
    ;;
  *protection*)
    printf '%s\n' 'gh: Not Found (HTTP 404)' >&2
    exit 1
    ;;
  *repos/convoyfix/repo/commits/*/check-runs*)
    # Exact repo path: a lost repo name must reach the unexpected branch.
    printf '%s\n' "$CONVOY_CHECKS"
    ;;
  *)
    printf 'unexpected gh: %s\n' "$*" >&2
    exit 1
    ;;
esac
GH
chmod +x "$REPO/bin/gh"
export PATH="$REPO/bin:$PATH"

RULES_BOTH='[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"hook test suite"},{"context":"Verify Ticket ID"}]}}]'
CHECKS_OK='{"total_count":1,"check_runs":[{"name":"hook test suite","status":"completed","conclusion":"success","check_suite":{"id":9001}}]}'
CHECKS_OUTSIDE='{"total_count":1,"check_runs":[{"name":"hook test suite","status":"completed","conclusion":"success","check_suite":{"id":1111}}]}'
CHECKS_MISSING='{"total_count":1,"check_runs":[{"name":"other","status":"completed","conclusion":"success","check_suite":{"id":9001}}]}'
CHECKS_NONE='{"total_count":0,"check_runs":[]}'

reset_happy() {
  export CONVOY_GH_MODE=ok
  export CONVOY_BASE_SHA="$B1"
  export CONVOY_PREFIX_TREE="$T"
  export CONVOY_RUN_HEAD="$PREFIX"
  export CONVOY_RUN_EVENT=workflow_dispatch
  export CONVOY_RUN_PATH='.github/workflows/tests.yml'
  export CONVOY_RUN_STATUS=completed
  export CONVOY_RUN_CONCLUSION=success
  export CONVOY_RUN_ATTEMPT=1
  export CONVOY_RUN_SUITE=9001
  export CONVOY_RULES="$RULES_BOTH"
  export CONVOY_CHECKS="$CHECKS_OK"
  write_config "$GOOD_CONFIG"
  write_record "$H" "$T" "$NOW" "$GOOD_RUNS"
  HEAD_ARG=$H
}

# Run one case. $1 label, $2 expected verdict, $3 optional evidence tree.
run_case() {
  local label="$1" expect="$2" tree="${3:-}"
  : > "$GHLOG"
  : > "$ERR"
  local verdict
  verdict=$(
    cd "$REPO" && \
    _CONFIG_ROOT_CACHE="$REPO" \
    _CONFIG_ROOT_CACHE_SET=1 \
    bash -c '
      set -u
      # shellcheck source=/dev/null
      . "$1" >/dev/null
      convoy_evidence_accepts convoyfix/repo 42 "$2" dev
    ' _ "$LIB" "$HEAD_ARG" 2>"$ERR"
  )
  verdict=$(printf '%s\n' "$verdict" | tail -n 1)
  if [ "$verdict" != "$expect" ]; then
    fail "$label (got ${verdict:-empty} expect $expect)"
    printf 'stderr:\n%s\n' "$(cat "$ERR")" >&2
    return
  fi
  if [ "$expect" = true ]; then
    if grep -q "EVIDENCE: convoy ${CONVOY_ID} run 1001 tree ${tree}" "$ERR"; then
      pass "$label"
    else
      fail "$label evidence line"
      printf 'stderr:\n%s\n' "$(cat "$ERR")" >&2
    fi
  else
    if grep -q '^EVIDENCE:' "$ERR"; then
      fail "$label leaked an evidence line"
    else
      pass "$label"
    fi
  fi
}

reset_happy
if [ "$(git -C "$REPO" rev-parse dev)" != "$B0" ]; then
  fail 'local dev stays on the old base'
else
  pass 'local dev stays on the old base'
fi
run_case 'exact tree' true "$T"

reset_happy
HEAD_ARG=$H2
run_case 'changed head' false

reset_happy
CONVOY_BASE_SHA=$B2
CONVOY_PREFIX_TREE=$T
run_case 'moved base' false

reset_happy
CONVOY_RUN_CONCLUSION=failure
run_case 'failed run' false

reset_happy
CONVOY_RUN_HEAD=2222222222222222222222222222222222222222
run_case 'wrong run head' false

reset_happy
CONVOY_RUN_EVENT=pull_request
run_case 'wrong event' false

reset_happy
CONVOY_RUN_PATH='.github/workflows/other.yml'
run_case 'wrong workflow' false

reset_happy
CONVOY_CHECKS=$CHECKS_MISSING
run_case 'missing required check' false

reset_happy
CONVOY_GH_MODE='timeout'
run_case 'forge timeout' timeout

reset_happy
CONVOY_GH_MODE=error
run_case 'forge error' unknown

reset_happy
write_config '{"merge":{"convoy":{"enabled":false,"workflows":["tests.yml"],"pr_scoped_checks":["Verify Ticket ID"],"max_age_minutes":180}}}'
run_case 'disabled feature' false
if grep -q graphql "$GHLOG"; then
  fail 'disabled feature does not call the forge'
else
  pass 'disabled feature does not call the forge'
fi

reset_happy
write_config '{"merge":{"convoy":{"enabled":true,"workflows":[],"pr_scoped_checks":[],"max_age_minutes":180}}}'
run_case 'empty lane' false
if grep -q graphql "$GHLOG"; then
  fail 'empty lane does not call the forge'
else
  pass 'empty lane does not call the forge'
fi

reset_happy
rm -f "$REPO/.claude/project-config.json"
run_case 'shipped default' false

reset_happy
write_record "$H" "$T" "$NOW" '[]'
CONVOY_RULES='[]'
CONVOY_CHECKS=$CHECKS_NONE
run_case 'no recorded run' false

reset_happy
HEAD_ARG=$H2
write_record "$H2" "$T2" "$NOW" "$GOOD_RUNS"
CONVOY_BASE_SHA=$B1
CONVOY_PREFIX_TREE=$T2
run_case 'changed workflows tree' false

reset_happy
CONVOY_RUN_ATTEMPT=2
run_case 'new run attempt' false

reset_happy
CONVOY_CHECKS=$CHECKS_OUTSIDE
run_case 'check outside recorded suite' false

reset_happy
write_record "$H" "$T" '2020-01-01T00:00:00Z' "$GOOD_RUNS"
run_case 'stale record' false

reset_happy
CONVOY_RULES='[]'
CONVOY_CHECKS=$CHECKS_NONE
run_case 'empty required checks with a verified run' true "$T"

printf 'Passed: %s\nFailed: %s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
