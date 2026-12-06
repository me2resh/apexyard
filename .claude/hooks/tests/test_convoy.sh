#!/bin/bash
# Slice 2 offline acceptance tests (GH-2240, AgDR-0336).
set -u
# shellcheck source=/dev/null
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
LIB="$ROOT/.claude/hooks/_lib-convoy.sh"
SKILL="$ROOT/.claude/skills/convoy/SKILL.md"
PASS=0 FAIL=0
pass() { printf 'PASS: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'FAIL: %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }
if ! grep -q '^convoy_preflight()' "$LIB" || [ ! -f "$SKILL" ]; then
  fail 'slice 2 implementation exists'
  exit 1
fi
# shellcheck source=/dev/null
. "$LIB"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/convoy-test.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0
LOG="$TMP/forge.log"; : > "$LOG"
_CONFIG_ROOT_CACHE="$TMP/home"
mkdir -p "$_CONFIG_ROOT_CACHE"
MODE=normal KIND=gh ENABLED=true LANE=tests.yml PATTERN=$(convoy_ref_pattern)
BASE_SHA=1111111111111111111111111111111111111111
HEAD_SHA=2222222222222222222222222222222222222222
config_get() {
  case "$1" in
    .tracker.kind) echo "$KIND" ;;
    .merge.convoy.enabled) echo "$ENABLED" ;;
    '.merge.convoy.workflows[]') echo "$LANE" ;;
    '.branch.extra_patterns[]') echo "$PATTERN" ;;
    *) return 1 ;;
  esac
}
config_get_or() { printf '%s\n' "$2"; }
_convoy_load_deps() { return 0; }
apexyard_gh() {
  printf '%s\n' "$*" >> "$LOG"
  if [ "$1" = pr ]; then
    case "$*" in
      *headRefName*)
        case "$MODE" in release) echo release/v1.2.3 ;; sync) echo sync/main-to-dev-after-v1.2.3 ;; *) echo feature/GH-1-test ;; esac ;;
      *title*)
        case "$MODE" in title-release) echo 'release(v1.2.3): release' ;; title-sync) echo 'sync(dev): sync' ;; ops-sync) echo 'chore: sync ops fork with upstream' ;; *) echo 'feat: change' ;; esac ;;
      *) return 1 ;;
    esac
    return
  fi
  local endpoint
  shift
  endpoint="$*"
  case "$endpoint" in
    repos/o/r/pulls/[1-4])
      jq -cn --arg head "$HEAD_SHA" --arg mode "$MODE" '{state:(if $mode=="closed" then "closed" else "open" end),draft:($mode=="draft"),head:{sha:$head,repo:{full_name:(if $mode=="fork" then "fork/r" else "o/r" end)}},base:{ref:(if $mode=="different-base" and env.PR_TEST=="2" then "other" else "dev" end),repo:{full_name:"o/r"}}}' ;;
    repos/o/r/rules/branches/*)
      [ "$MODE" = rules-error ] && return 1
      [ "$MODE" = rules-404 ] && { echo 'HTTP 404' >&2; return 1; }
      if [ "$MODE" = strict ]; then echo '[{"parameters":{"strict_required_status_checks_policy":true}}]'; else echo '[]'; fi ;;
    repos/o/r/branches/*/protection)
      case "$MODE" in
        classic-404|protected-404|unknown-404) echo 'HTTP 404' >&2; return 1 ;;
        classic-error) return 1 ;;
        classic-strict) echo '{"required_status_checks":{"strict":true}}' ;;
        *) echo '{}' ;;
      esac ;;
    repos/o/r/branches/*)
      case "$MODE" in classic-404) echo '{"protection":{"enabled":false}}' ;; protected-404) echo '{"protection":{"enabled":true}}' ;; *) echo '{}' ;; esac ;;
    '--paginate --slurp repos/o/r/pulls/'*'/files?per_page=100')
      case "$MODE" in
        workflow) echo '[[{"filename":".github/workflows/ci.yml"}]]' ;;
        renamed-workflow) echo '[[{"filename":"ci.yml","previous_filename":".github/workflows/old.yml"}]]' ;;
        malformed-files) echo '{}' ;;
        *) echo '[[{"filename":"src/app.sh"}]]' ;;
      esac ;;
    repos/o/r/git/ref/heads/*) jq -cn --arg sha "$BASE_SHA" '{object:{sha:$sha}}' ;;
    *) return 1 ;;
  esac
}
# Eligibility tests isolate the unchanged gates, tested by their own suites.
convoy_check_approval_ci() { [ "$MODE" != approval-error ] && [ "$MODE" != ci-red ]; }
refuses() {
  local label="$1" expected="$2"
  shift 2
  if convoy_preflight "$@" > "$TMP/out" 2> "$TMP/err"; then fail "$label";
  elif grep -qi "$expected" "$TMP/err"; then pass "$label";
  else fail "$label: missing reason $(cat "$TMP/err")"; fi
}
refuses 'too many PRs' 'limit is 4' o/r 1 2 3 4 5
[ ! -s "$LOG" ] && pass 'limit checked before forge calls' || fail 'limit checked before forge calls'
refuses 'empty convoy' '1 to 4' o/r
refuses 'duplicate PR' 'Duplicate' o/r 1 1
KIND=glab; refuses 'tracker kind' 'must be gh' o/r 1; KIND=gh
ENABLED=false; refuses 'disabled feature' 'disabled' o/r 1; ENABLED=true
LANE=''; refuses 'empty lane' 'lane' o/r 1; LANE=tests.yml
PATTERN=''; refuses 'missing extra pattern' 'pattern' o/r 1; PATTERN=$(convoy_ref_pattern)
[ ! -s "$LOG" ] && pass 'local refusals make no forge call' || fail 'local refusals make no forge call'
for MODE in strict classic-strict rules-error rules-404 classic-error protected-404 unknown-404; do
  refuses "$MODE" 'policy\|protection\|rules' o/r 1
done
for MODE in closed draft fork release sync title-release title-sync ops-sync workflow renamed-workflow malformed-files approval-error ci-red; do
  refuses "$MODE" 'PR #1' o/r 1
done
for MODE in normal classic-404; do
  if convoy_preflight o/r 1 2 > "$TMP/plan"; then pass "$MODE eligible plan"; else fail "$MODE eligible plan"; fi
done
if grep -Eq '(^| )(POST|PATCH|PUT|DELETE|dispatch)( |$)' "$LOG"; then fail 'preflight is read only'; else pass 'preflight is read only'; fi

# Real local object construction. No clone, checkout, or network.
mkdir "$TMP/repo"
git -C "$TMP/repo" init -q
empty=$(printf '' | git -C "$TMP/repo" hash-object -w --stdin)
tree=$(printf '100644 blob %s\tbase\n' "$empty" | git -C "$TMP/repo" mktree)
commit() { printf 'fixture\n' | git -C "$TMP/repo" -c user.name=Test -c user.email=test@localhost commit-tree "$@"; }
base=$(commit "$tree")
blob=$(printf a | git -C "$TMP/repo" hash-object -w --stdin)
ta=$(printf '100644 blob %s\tbase\n100644 blob %s\ta\n' "$empty" "$blob" | git -C "$TMP/repo" mktree)
tb=$(printf '100644 blob %s\tbase\n100644 blob %s\tb\n' "$empty" "$blob" | git -C "$TMP/repo" mktree)
a=$(commit "$ta" -p "$base"); b=$(commit "$tb" -p "$base")
plan=$(jq -cn --arg base "$base" --arg a "$a" --arg b "$b" '{base_sha:$base,entries:[{pr:1,head_sha:$a},{pr:2,head_sha:$b}]}')
if convoy_build "$TMP/repo" "$plan" > "$TMP/built"; then
  p1=$(jq -r '.entries[0].prefix_sha' "$TMP/built")
  p2=$(jq -r '.entries[1].prefix_sha' "$TMP/built")
  if [ "$(git -C "$TMP/repo" show -s --format=%P "$p1")" = "$base $a" ] &&
     [ "$(git -C "$TMP/repo" show -s --format=%P "$p2")" = "$p1 $b" ] &&
     [ "$(git -C "$TMP/repo" ls-tree --name-only "$p2" | wc -l | tr -d ' ')" = 3 ]; then
    pass 'prefix parents and integrated trees'
  else fail 'prefix parents and integrated trees'; fi
else fail 'prefix build'; fi
[ -z "$(git -C "$TMP/repo" for-each-ref)" ] && pass 'build changes no refs' || fail 'build changes no refs'
# Conflicting heads fail before any ref publication.
other=$(printf other | git -C "$TMP/repo" hash-object -w --stdin)
tc=$(printf '100644 blob %s\tbase\n100644 blob %s\ta\n' "$empty" "$other" | git -C "$TMP/repo" mktree)
c=$(commit "$tc" -p "$base")
plan=$(printf '%s' "$plan" | jq -c --arg c "$c" '.entries[1].head_sha=$c')
if convoy_build "$TMP/repo" "$plan" >/dev/null 2>&1; then fail 'conflict refuses build'; else pass 'conflict refuses build'; fi

# Literal pushes below target only a local bare repository.
git init -q --bare "$TMP/remote.git"
git -C "$TMP/repo" remote add origin "$TMP/remote.git"
clone="$TMP/repo"
# Extract skill examples, substitute literals, and pass the real branch gate.
python3 - "$SKILL" "$clone" "$base" "$TMP" <<'PY'
import pathlib, sys
skill, clone, sha, tmp = sys.argv[1:]
commands = [x for x in pathlib.Path(skill).read_text().splitlines() if x.startswith('git -C ')]
assert len(commands) == 2
for name, cmd in zip(('push', 'delete'), commands):
    cmd = cmd.replace('/path/to/workspace/clone', clone).replace('0123456789abcdef0123456789abcdef01234567', sha)
    pathlib.Path(tmp, name).write_text(cmd+'\n')
PY
mkdir -p "$clone/.claude"
cp "$ROOT/.claude/project-config.defaults.json" "$clone/.claude/"
touch "$clone/.apexyard-fork"
# The framework default carries no convoy pattern (AgDR-0336): a project opts in.
if jq -e --arg p "$PATTERN" '.branch.extra_patterns | index($p)' "$ROOT/.claude/project-config.defaults.json" >/dev/null; then
  fail "framework defaults must not carry the convoy pattern"
else pass "framework defaults carry no convoy pattern"; fi
cmd=$(cat "$TMP/push")
if (cd "$clone" && jq -cn --arg cmd "$cmd" --arg cwd "$clone" '{cwd:$cwd,tool_input:{command:$cmd}}' |
    APEXYARD_OPS_DISABLE_PIN=1 APEXYARD_DISABLE_RESOLUTION_CACHE=1 bash "$ROOT/.claude/hooks/validate-branch-name.sh") > "$TMP/gate" 2>&1; then
  fail "real branch gate accepted a convoy push without the project opt-in"
else pass "real branch gate blocks a convoy push without the project opt-in"; fi
# The project opts in by adding the pattern to its own config.
jq -n --arg p "$PATTERN" '{branch:{extra_patterns:[$p]}}' > "$clone/.claude/project-config.json"
for action in push delete; do
  cmd=$(cat "$TMP/$action")
  if (cd "$clone" && jq -cn --arg cmd "$cmd" --arg cwd "$clone" '{cwd:$cwd,tool_input:{command:$cmd}}' |
      APEXYARD_OPS_DISABLE_PIN=1 APEXYARD_DISABLE_RESOLUTION_CACHE=1 bash "$ROOT/.claude/hooks/validate-branch-name.sh") > "$TMP/gate" 2>&1; then
    pass "real branch gate: literal $action"
  else fail "real branch gate: literal $action $(cat "$TMP/gate")"; fi
done
# Exercise the same literal commands, substituting only fixture values.
# No eval: Bash reads a file containing one literal top-level command.
for outcome in green red dispatch-error; do
  bash "$TMP/push" >/dev/null 2>&1 || fail "fixture publish $outcome"
  bash "$TMP/delete" >/dev/null 2>&1 || fail "fixture delete $outcome"
  [ -z "$(git -C "$clone" ls-remote --heads origin 'refs/heads/convoy/*')" ] && pass "cleanup after $outcome fixture" || fail "cleanup after $outcome fixture"
done
lock=$(convoy_lock_path o/r dev)
id=20200101T000000Z-abcdef
convoy_lock "$lock" "$id" test || fail 'take lock'
if convoy_lock "$lock" "$id" another 2>/dev/null; then fail 'live lock refuses'; else pass 'live lock refuses'; fi
sweep=$(convoy_sweep_plan o/r "$clone") || fail 'live sweep'
[ "$(printf '%s' "$sweep" | jq '.locks|length')" = 0 ] && pass 'sweep preserves live lock' || fail 'sweep preserves live lock'
# Simulate interruption after the first publication.
# Fix the example's timestamp to a deterministically stale value.
sed 's/20261205T101500Z-3f9a1c/20200101T000000Z-abcdef/' "$TMP/push" > "$TMP/interrupted"
bash "$TMP/interrupted" >/dev/null 2>&1 || fail 'interrupted fixture'
jq '.created_at="2020-01-01T00:00:00Z"' "$lock" > "$TMP/old-lock"
cp "$TMP/old-lock" "$lock"
record="${lock%__dev.lock}__${id}.json"; echo '{}' > "$record"
sweep=$(convoy_sweep_plan o/r "$clone") || fail 'stale scan'
if [ "$(printf '%s' "$sweep" | jq '.refs|length')" = 1 ] && [ "$(printf '%s' "$sweep" | jq '.locks|length')" = 1 ]; then pass 'interrupt swept next time'; else fail 'interrupt swept next time'; fi
if convoy_finish_sweep "$clone" "$sweep" 2>/dev/null; then fail 'failed delete preserves metadata';
elif [ -f "$lock" ] && [ -f "$record" ]; then pass 'failed delete preserves metadata'; else fail 'failed delete preserves metadata'; fi
sed 's/20261205T101500Z-3f9a1c/20200101T000000Z-abcdef/' "$TMP/delete" > "$TMP/sweep-delete"
bash "$TMP/sweep-delete" >/dev/null 2>&1 || fail 'sweep delete'
if convoy_finish_sweep "$clone" "$sweep" && [ ! -e "$lock" ] && [ ! -e "$record" ]; then pass 'cleanup removes stale refs record and lock'; else fail 'cleanup removes stale refs record and lock'; fi
convoy_lock "$lock" "$id" owner || fail 'new lock after sweep'
if convoy_unlock "$lock" wrong 2>/dev/null; then fail 'unlock ownership'; else pass 'unlock ownership'; fi
convoy_unlock "$lock" "$id" || fail 'release owned lock'

# Static path checks include negative mutations of the same validator.
if python3 - "$LIB" "$SKILL" <<'PY'
import pathlib, re, sys
lib, skill = [pathlib.Path(p).read_text() for p in sys.argv[1:]]
def valid(lib, skill):
    # The library must never hide a push or a merge inside any helper.
    if re.search(r'\bgit\b[^\n]*\bpush\b', lib):
        return False
    if re.search(r'gh pr merge|tracker_pr_merge|pulls/[^\s]*/merge', lib):
        return False
    if re.search(r'\bgh pr merge\b|pulls/[^\s]*/merge', skill):
        return False
    merges = [s for s in skill.splitlines() if s.startswith('tracker_pr_merge ')]
    if len(merges) != 1:
        return False
    line = merges[0]
    if '$(' in line or '`' in line or '|' in line:
        return False
    if not re.search(r'> "\$MERGE_RESULT_FILE"$', line):
        return False
    if skill.find('gh pr view') < skill.find(line):
        return False
    commands = [s for s in skill.splitlines() if re.search(r'\bgit\b.*\bpush\b', s)]
    if len(commands) != 2 or any('--force' in s for s in commands):
        return False
    return all(re.fullmatch(
        r'git -C /[\w/.-]+ push origin (?:[0-9a-f]{40})?:refs/heads/convoy/[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}-p[1-4]', s) for s in commands)
assert valid(lib, skill)
assert not valid(lib+'\nconvoy_bad() { git push origin a:b; }\n', skill)
assert not valid(lib+'\nconvoy_bad() { git -C /clone push origin a:b; }\n', skill)
assert not valid(lib, skill.replace('push origin ', 'push origin a:b ', 1))
wrapped = skill.replace(
    'tracker_pr_merge "<repo>" "<pr>" squash true "" "" "<head_sha>" > "$MERGE_RESULT_FILE"',
    'MERGE_SHA=$(tracker_pr_merge "<repo>" "<pr>" squash true "" "" "<head_sha>")',
    1)
assert wrapped != skill and not valid(lib, wrapped)
assert 'disable-model-invocation: true' in skill
assert skill.index('convoy_sweep_plan') < skill.index('Call `convoy_lock <')
assert '--cleanup' in skill
one = skill.split('### One round', 1)[1].split('## Merge block', 1)[0]
assert one.index('convoy_previous_refs') < one.index('convoy_dispatch_round')
assert 'convoy_refresh_lock' in one
PY
then pass 'static ref safety and negative mutations'; else fail 'static ref safety and negative mutations'; fi

# Slice 3 acceptance cases (GH-2241, AgDR-0336). Each case fails when the
# round and merge functions are absent, which is the base of this slice.
SCOPED='Verify Ticket ID'
RULES_JSON='[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"hook test suite"},{"context":"Verify Ticket ID"}]}}]'
RUNSTATE="$TMP/runstate.json"
DISPATCH_LOG="$TMP/dispatch.log"
MERGE_LOG="$TMP/merge.log"
: > "$DISPATCH_LOG"
: > "$MERGE_LOG"
echo '{}' > "$RUNSTATE"
config_get() {
  case "$1" in
    .tracker.kind) echo gh ;;
    .merge.convoy.enabled) echo true ;;
    '.merge.convoy.workflows[]') echo tests.yml ;;
    '.merge.convoy.pr_scoped_checks[]') printf '%s\n' "$SCOPED" ;;
    '.branch.extra_patterns[]') echo "$PATTERN" ;;
    *) return 1 ;;
  esac
}
eval "$(declare -f apexyard_gh | sed '1s/apexyard_gh/apexyard_gh_preflight/')"
apexyard_gh() {
  if [ "$1" = workflow ]; then
    printf '%s\n' "$*" >> "$DISPATCH_LOG"
    return 0
  fi
  case "$*" in
    *actions/workflows/*/runs\?head_sha=*)
      local sha
      sha=$(printf '%s' "$*" | sed -n 's/.*head_sha=\([0-9a-f]\{40\}\).*/\1/p')
      jq -c --arg sha "$sha" '
        .[$sha] as $row
        | if $row == null then {total_count:0, workflow_runs:[]}
          else {total_count:1, workflow_runs:[{
            id:$row.run_id, run_attempt:$row.run_attempt, check_suite_id:$row.check_suite_id,
            conclusion:$row.conclusion, status:$row.status, event:"workflow_dispatch",
            head_sha:$sha, html_url:$row.html_url}]}
          end
      ' "$RUNSTATE"
      ;;
    *rules/branches/*) printf '%s\n' "$RULES_JSON" ;;
    *protection*) echo 'HTTP 404' >&2; return 1 ;;
    *check-runs*)
      local sha
      sha=$(printf '%s' "$*" | sed -n 's/.*commits\/\([0-9a-f]\{40\}\).*/\1/p')
      jq -c --arg sha "$sha" '
        (.[$sha].checks // []) as $c
        | {total_count: ($c|length), check_runs: [ $c[] | {name, status, conclusion, check_suite:{id:.check_suite_id}} ]}
      ' "$RUNSTATE"
      ;;
    *) apexyard_gh_preflight "$@" ;;
  esac
}
obs_for() {
  jq -nc --arg prefix "$1" --arg conclusion "$2" --arg status "${3:-completed}" --argjson suite "${4:-9001}" '
    {prefix_sha:$prefix, workflows:["tests.yml"], scoped:["Verify Ticket ID"],
     required:["hook test suite","Verify Ticket ID"],
     runs:[{workflow:"tests.yml", head_sha:$prefix, event:"workflow_dispatch",
            conclusion:$conclusion, status:$status, check_suite_id:$suite,
            run_id:1, run_attempt:1, html_url:"https://github.com/o/r/actions/runs/1"}],
     checks:[{name:"hook test suite", conclusion:"success", status:"completed", check_suite_id:$suite}]}
  '
}
expect_class() {
  local label="$1" want="$2" json="$3" got
  if ! got=$(convoy_classify_observation "$json" 2>/dev/null); then
    fail "$label"
  elif [ "$got" = "$want" ]; then
    pass "$label"
  else
    fail "$label got $got"
  fi
}
PFX=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
expect_class 'classify green' green "$(obs_for "$PFX" success)"
expect_class 'classify red run' red "$(obs_for "$PFX" failure)"
expect_class 'classify cancelled' incomplete "$(obs_for "$PFX" cancelled)"
expect_class 'classify timed out' incomplete "$(obs_for "$PFX" timed_out)"
expect_class 'classify startup_failure' incomplete "$(obs_for "$PFX" startup_failure)"
expect_class 'classify missing run' incomplete "$(jq -nc --arg p "$PFX" \
  '{prefix_sha:$p, workflows:["tests.yml"], scoped:[], required:[], runs:[], checks:[]}')"
expect_class 'classify missing required check' incomplete "$(jq -nc --arg p "$PFX" \
  '{prefix_sha:$p, workflows:["tests.yml"], scoped:[], required:["hook test suite"],
    runs:[{workflow:"tests.yml", head_sha:$p, event:"workflow_dispatch", conclusion:"success",
           status:"completed", check_suite_id:9, run_id:1, run_attempt:1}],
    checks:[]}')"
expect_class 'classify failed required check' red "$(jq -nc --arg p "$PFX" \
  '{prefix_sha:$p, workflows:["tests.yml"], scoped:[], required:["hook test suite"],
    runs:[{workflow:"tests.yml", head_sha:$p, event:"workflow_dispatch", conclusion:"success",
           status:"completed", check_suite_id:9, run_id:1, run_attempt:1}],
    checks:[{name:"hook test suite", conclusion:"failure", status:"completed", check_suite_id:9}]}')"
expect_class 'classify failure plus cancelled is incomplete' incomplete "$(jq -nc --arg p "$PFX" \
  '{prefix_sha:$p, workflows:["a.yml","b.yml"], scoped:[], required:[],
    runs:[{workflow:"a.yml", head_sha:$p, event:"workflow_dispatch", conclusion:"failure",
           status:"completed", check_suite_id:1, run_id:1, run_attempt:1},
          {workflow:"b.yml", head_sha:$p, event:"workflow_dispatch", conclusion:"cancelled",
           status:"completed", check_suite_id:2, run_id:2, run_attempt:1}],
    checks:[]}')"

SB="$TMP/loop"
mkdir -p "$SB"
git -C "$SB" init -q
git -C "$SB" config user.email 'convoy@localhost'
git -C "$SB" config user.name 'Convoy'
printf 'base\n' > "$SB/base.txt"
git -C "$SB" add base.txt
git -C "$SB" -c commit.gpgsign=false commit -q -m base
B0=$(git -C "$SB" rev-parse HEAD)
git -C "$SB" checkout -q -b pr-a
printf 'a\n' > "$SB/a.txt"
git -C "$SB" add a.txt
git -C "$SB" -c commit.gpgsign=false commit -q -m a
HA=$(git -C "$SB" rev-parse HEAD)
git -C "$SB" checkout -q "$B0"
git -C "$SB" checkout -q -b pr-b
printf 'b\n' > "$SB/b.txt"
git -C "$SB" add b.txt
git -C "$SB" -c commit.gpgsign=false commit -q -m b
HB=$(git -C "$SB" rev-parse HEAD)
git -C "$SB" checkout -q "$B0"
git -C "$SB" checkout -q -b pr-c
printf 'c\n' > "$SB/c.txt"
git -C "$SB" add c.txt
git -C "$SB" -c commit.gpgsign=false commit -q -m c
HC=$(git -C "$SB" rev-parse HEAD)
git -C "$SB" checkout -q "$B0"
git init -q --bare "$TMP/loop.git"
git -C "$SB" remote add origin "$TMP/loop.git"
mkdir -p "$SB/.claude/skills/approve-merge/scripts" "$SB/.claude/session/reviews" "$SB/bin"
cp -R "$ROOT/.claude/hooks" "$SB/.claude/hooks"
cp "$ROOT/.claude/project-config.defaults.json" "$SB/.claude/project-config.defaults.json"
touch "$SB/.apexyard-fork"
printf 'name: test\n' > "$SB/onboarding.yaml"
printf 'version: 1\nprojects: []\n' > "$SB/apexyard.projects.yaml"
cat > "$SB/.claude/project-config.json" <<'JSON'
{"tracker":{"kind":"gh"},"merge":{"convoy":{"enabled":true,"workflows":["tests.yml"],"pr_scoped_checks":["Verify Ticket ID"],"max_age_minutes":180,"ci_timeout_minutes":90}}}
JSON
cat > "$SB/.claude/skills/approve-merge/scripts/approve-merge.sh" <<'EOF'
#!/bin/bash
printf '%s\n' "$STUB_JSON"
EOF
chmod +x "$SB/.claude/skills/approve-merge/scripts/approve-merge.sh"
cat > "$SB/bin/gh" <<'EOF'
#!/bin/bash
log=${MERGE_LOG:-/tmp/merge.log}
rec=${EVIDENCE_FILE:-}
case "$*" in
  *"pr merge"*) printf '%s\n' "$*" >> "$log"; exit 0 ;;
  *mergeCommit*) printf '%s\n' "$MERGE_SHA"; exit 0 ;;
  *check-runs*)
    sha=$(printf '%s' "$*" | sed -n 's/.*commits\/\([0-9a-f]\{40\}\).*/\1/p')
    jq -nc --arg sha "$sha" --argjson suite "${CONVOY_RUN_SUITE:-9001}" \
      '{total_count:1, check_runs:[{name:"hook test suite", status:"completed", conclusion:"success", check_suite:{id:$suite}}]}'
    ;;
  *actions/runs/[0-9]*)
    jq -nc --arg head "$CONVOY_RUN_HEAD" --argjson attempt "${CONVOY_RUN_ATTEMPT:-1}" --argjson suite "${CONVOY_RUN_SUITE:-9001}" \
      '{head_sha:$head, event:"workflow_dispatch", path:".github/workflows/tests.yml", status:"completed", conclusion:"success", run_attempt:$attempt, check_suite_id:$suite}'
    ;;
  *actions/runs\?*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *actions/workflows\?*) printf '%s\n' '{"total_count":0,"workflows":[]}' ;;
  *rules/branches/*) printf '%s\n' '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"hook test suite"},{"context":"Verify Ticket ID"}]}}]' ;;
  *protection*) echo 'HTTP 404' >&2; exit 1 ;;
  *graphql*)
    jq -nc --arg base "$CONVOY_BASE_SHA" --arg tree "$CONVOY_PREFIX_TREE" \
      '{data:{repository:{ref:{target:{oid:$base}},prefix:{tree:{oid:$tree}}}}}'
    ;;
  *commits/*)
    # The skill asks gh to filter the commit. Return that filtered object.
    jq -nc --arg t "$COMMIT_TREE" --arg p "$COMMIT_PARENT" '{tree:$t, parent:$p}'
    ;;
  *headRefOid*) printf '%s\n' "${GATE_SHA:-$HEAD_SHA}" ;;
  *headRefName*) printf '%s\n' 'feature/GH-1-test' ;;
  *baseRefName*) printf '%s\n' dev ;;
  *"pr checks"*) printf '%s\n' "no checks reported on the 'feature/GH-1-test' branch" >&2; exit 1 ;;
  *compare/*) printf '%s\n' 0 ;;
  *title*) printf '%s\n' 'feat: change' ;;
  *pulls/[1-4]/files*) printf '%s\n' '[[{"filename":"src/app.sh"}]]' ;;
  *pulls/[1-4]*)
    jq -nc --arg head "${GATE_SHA:-$HEAD_SHA}" \
      '{state:"open", draft:false, head:{sha:$head, repo:{full_name:"o/r"}}, base:{ref:"dev", repo:{full_name:"o/r"}}}'
    ;;
  *git/ref/heads/*)
    jq -nc --arg sha "${PREFLIGHT_BASE:-${CONVOY_BASE_SHA:-}}" '{object:{sha:$sha}}'
    ;;
  *branches/*) printf '%s\n' '{"protection":{"enabled":false}}' ;;
  *) printf 'unexpected gh: %s\n' "$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$SB/bin/gh"
CID=20261206T061500Z-a1b2c3
plan3=$(jq -nc --arg base "$B0" --arg a "$HA" --arg b "$HB" --arg c "$HC" \
  '{repo:"o/r", base_branch:"dev", base_sha:$base, entries:[{pr:1, head_sha:$a},{pr:2, head_sha:$b},{pr:3, head_sha:$c}]}')
built=$(convoy_build "$SB" "$plan3") || { fail 'build three prefixes'; built='{"entries":[]}'; }
T1=$(printf '%s' "$built" | jq -r '.entries[0].tree')
T2=$(printf '%s' "$built" | jq -r '.entries[1].tree')
P1=$(printf '%s' "$built" | jq -r '.entries[0].prefix_sha')
P2=$(printf '%s' "$built" | jq -r '.entries[1].prefix_sha')
P3=$(printf '%s' "$built" | jq -r '.entries[2].prefix_sha')
pair=$(printf '%s' "$built" | jq -c '.entries |= .[:2]')
M1=$(printf 'm1\n' | git -C "$SB" -c user.name=Test -c user.email=t@t commit-tree "$T1" -p "$B0")
M2=$(printf 'm2\n' | git -C "$SB" -c user.name=Test -c user.email=t@t commit-tree "$T2" -p "$M1")
seed_runs() {
  # $1 json object of prefix -> row
  printf '%s\n' "$1" > "$RUNSTATE"
}
row_ok() {
  jq -nc --argjson id "$1" --arg url "$2" \
    '{status:"completed", conclusion:"success", run_id:$id, run_attempt:1, check_suite_id:(9000+$id), html_url:$url,
      checks:[{name:"hook test suite", status:"completed", conclusion:"success", check_suite_id:(9000+$id)}]}'
}
write_ev() {
  local round="$1" col="$2" ents
  ents=$(convoy_evidence_entries "$col") || return 1
  [ "$(printf '%s' "$ents" | jq 'length')" -gt 0 ] || return 0
  (
    unset _CONFIG_ROOT_CACHE _CONFIG_ROOT_CACHE_SET
    cd "$SB" || exit 1
    convoy_write_evidence o/r "$CID" dev "$round" "$ents"
  )
}
run_merge() {
  local pr="$1" head="$2" tree="$3" base="$4" prefix="$5" merge_sha="$6" suite="$7"
  local block="$TMP/merge-block.sh" rc=0
  export STUB_JSON MERGE_SHA="$merge_sha" COMMIT_TREE="$tree" COMMIT_PARENT="$base"
  export CONVOY_BASE_SHA="$base" CONVOY_PREFIX_TREE="$tree" CONVOY_RUN_HEAD="$prefix"
  export CONVOY_RUN_ATTEMPT=1 CONVOY_RUN_SUITE="$suite" MERGE_LOG GATE_SHA="$head" HEAD_SHA="$head"
  STUB_JSON=$(jq -nc --arg head "$head" --arg home "$SB" \
    '{marker_home:$home, pr_host_repo:"o/r", strategy:"squash", release_class:false, head_sha:$head}')
  export STUB_JSON
  python3 - "$SKILL" "$block" "$SB" "$pr" "$head" "$tree" <<'PY'
import pathlib, sys
skill, dest, home, pr, head, tree = sys.argv[1:]
text = pathlib.Path(skill).read_text()
needle = 'tracker_pr_merge "<repo>" "<pr>" squash true "" "" "<head_sha>" > "$MERGE_RESULT_FILE"'
at = text.index(needle)
start = text.rindex("```bash\n", 0, at)
body = text[start + len("```bash\n"): text.index("\n```", at)]
body = (body.replace("<marker_home>", home).replace("<repo>", "o/r")
        .replace("<pr>", pr).replace("<head_sha>", head)
        .replace("<base_branch>", "dev").replace("<tree>", tree))
pathlib.Path(dest).write_text(body)
PY
  PATH="$SB/bin:$PATH" bash "$block" > "$TMP/merge-out" 2> "$TMP/merge-err" || rc=$?
  if [ "$rc" -ne 0 ]; then
    printf '%s\n' "$(cat "$TMP/merge-err")" >&2
  fi
  return "$rc"
}
merge_ready() {
  local col="$1" round="$2" pr head tree base prefix suite merge_sha
  write_ev "$round" "$col" || { fail "write evidence round $round"; return 1; }
  while IFS= read -r pr; do
    [ -n "$pr" ] || continue
    head=$(printf '%s' "$col" | jq -r --argjson pr "$pr" '.entries[] | select(.pr==$pr) | .head_sha')
    tree=$(printf '%s' "$col" | jq -r --argjson pr "$pr" '.entries[] | select(.pr==$pr) | .tree')
    prefix=$(printf '%s' "$col" | jq -r --argjson pr "$pr" '.entries[] | select(.pr==$pr) | .prefix_sha')
    suite=$(printf '%s' "$col" | jq -r --argjson pr "$pr" '.entries[] | select(.pr==$pr) | .runs[0].check_suite_id')
    case "$pr" in
      1) base=$B0; merge_sha=$M1 ;;
      2) base=$M1; merge_sha=$M2 ;;
      *) base=${NEXT_BASE:-$M2}; merge_sha=${NEXT_MERGE:-} ;;
    esac
    if ! run_merge "$pr" "$head" "$tree" "$base" "$prefix" "$merge_sha" "$suite"; then
      fail "merge PR $pr"
      return 1
    fi
  done <<EOF
$(printf '%s' "$col" | jq -r '.decision.merge[]')
EOF
}

# Green convoy: three dispatches in one round, then merges 1, 2, 3.
: > "$DISPATCH_LOG"
: > "$MERGE_LOG"
seed_runs "$(jq -nc --arg p1 "$P1" --arg p2 "$P2" --arg p3 "$P3" \
  --argjson r1 "$(row_ok 101 'https://github.com/o/r/actions/runs/101')" \
  --argjson r2 "$(row_ok 102 'https://github.com/o/r/actions/runs/102')" \
  --argjson r3 "$(row_ok 103 'https://github.com/o/r/actions/runs/103')" \
  '{($p1):$r1, ($p2):$r2, ($p3):$r3}')"
if dis=$(convoy_dispatch_round o/r "$CID" "$built" 1) \
  && [ "$(printf '%s' "$dis" | jq '.round')" = 1 ] \
  && [ "$(printf '%s' "$dis" | jq '.dispatches|length')" = 3 ] \
  && [ "$(grep -c 'workflow run' "$DISPATCH_LOG")" = 3 ]; then
  pass 'green convoy dispatches three prefixes in one round'
else
  fail 'green convoy dispatches three prefixes in one round'
fi
if col=$(convoy_collect_round o/r dev "$CID" "$built" "$(date -u +%s)") \
  && [ "$(printf '%s' "$col" | jq -r '.decision.action')" = merge ] \
  && [ "$(printf '%s' "$col" | jq -c '.decision.merge')" = '[1,2,3]' ]; then
  pass 'green convoy decision merges in order'
else
  fail "green convoy decision merges in order $(printf '%s' "${col:-}" | jq -c '.decision' 2>/dev/null)"
fi
NEXT_BASE=$M2
NEXT_MERGE=$(printf 'm3\n' | git -C "$SB" -c user.name=Test -c user.email=t@t commit-tree "$(printf '%s' "$built" | jq -r '.entries[2].tree')" -p "$M2")
if merge_ready "$col" 1 && [ "$(grep -c 'pr merge' "$MERGE_LOG")" = 3 ] \
  && [ "$(grep -c -- '--match-head-commit' "$MERGE_LOG")" = 3 ]; then
  pass 'green convoy merges A B and C in order'
else
  fail 'green convoy merges A B and C in order'
fi
grep -q -- "--match-head-commit $HA" "$MERGE_LOG" && pass 'merge binds the approved head' || fail 'merge binds the approved head'

# Red convoy: prefix 2 fails. A merges. B drops with a run link. Round 2 tests C.
: > "$DISPATCH_LOG"
: > "$MERGE_LOG"
seed_runs "$(jq -nc --arg p1 "$P1" --arg p2 "$P2" --arg p3 "$P3" \
  --argjson r1 "$(row_ok 201 'https://github.com/o/r/actions/runs/201')" \
  --argjson r2 "$(jq -nc '{status:"completed", conclusion:"failure", run_id:202, run_attempt:1, check_suite_id:9202, html_url:"https://github.com/o/r/actions/runs/202", checks:[{name:"hook test suite", status:"completed", conclusion:"success", check_suite_id:9202}]}')" \
  --argjson r3 "$(row_ok 203 'https://github.com/o/r/actions/runs/203')" \
  '{($p1):$r1, ($p2):$r2, ($p3):$r3}')"
col=$(convoy_collect_round o/r dev "$CID" "$built" "$(date -u +%s)") || col='{}'
if [ "$(printf '%s' "$col" | jq -r '.decision.action')" = drop ] \
  && [ "$(printf '%s' "$col" | jq -c '.decision.merge')" = '[1]' ] \
  && [ "$(printf '%s' "$col" | jq -r '.decision.drop')" = 2 ] \
  && [ "$(printf '%s' "$col" | jq -c '.decision.next')" = '[3]' ] \
  && printf '%s' "$col" | jq -e '.decision.run_url | test("actions/runs/202")' >/dev/null; then
  pass 'red convoy drops B and names the run'
else
  fail "red convoy drops B and names the run $(printf '%s' "$col" | jq -c '.decision')"
fi
merge_ready "$col" 1 || fail 'red convoy merges the green prefix'
rest=$(convoy_continue_plan "$built" '[3]' "$M1") || { fail 'continue plan'; rest='{}'; }
built2=$(convoy_build "$SB" "$rest") || { fail 'round 2 build'; built2='{"entries":[]}'; }
PC=$(printf '%s' "$built2" | jq -r '.entries[0].prefix_sha')
TC=$(printf '%s' "$built2" | jq -r '.entries[0].tree')
MC=$(printf 'mc\n' | git -C "$SB" -c user.name=Test -c user.email=t@t commit-tree "$TC" -p "$M1")
: > "$DISPATCH_LOG"
seed_runs "$(jq -nc --arg p "$PC" --argjson r "$(row_ok 301 'https://github.com/o/r/actions/runs/301')" '{($p):$r}')"
if dis=$(convoy_dispatch_round o/r "$CID" "$built2" 2) \
  && [ "$(printf '%s' "$dis" | jq '.dispatches|length')" = 1 ] \
  && [ "$(printf '%s' "$dis" | jq -r '.round')" = 2 ]; then
  pass 'red convoy round 2 dispatches the remaining PR'
else
  fail 'red convoy round 2 dispatches the remaining PR'
fi
col=$(convoy_collect_round o/r dev "$CID" "$built2" "$(date -u +%s)") || col='{}'
NEXT_BASE=$M1
NEXT_MERGE=$MC
if [ "$(printf '%s' "$col" | jq -r '.decision.action')" = merge ] && merge_ready "$col" 2 \
  && grep -q 'pr merge 1 ' "$MERGE_LOG" && grep -q 'pr merge 3 ' "$MERGE_LOG" \
  && ! grep -q 'pr merge 2 ' "$MERGE_LOG"; then
  pass 'red convoy merges A then C and not B'
else
  fail 'red convoy merges A then C and not B'
fi

# Delete the previous round's refs before the next publication. Never force.
ref_push() {
  local sha="$1" name="$2" dest="$3"
  python3 - "$SKILL" "$SB" "$sha" "$name" "$dest" <<'PY'
import pathlib, sys
skill, clone, sha, name, dest = sys.argv[1:]
line = next(x for x in pathlib.Path(skill).read_text().splitlines() if x.startswith("git -C ") and ":refs/" in x)
line = line.replace("/path/to/workspace/clone", clone).replace("0123456789abcdef0123456789abcdef01234567", sha)
line = line.replace("convoy/20261205T101500Z-3f9a1c-p1", name)
pathlib.Path(dest).write_text(line + "\n")
PY
  grep -q -- '--force' "$dest" && return 1
  bash "$dest"
}
ref_del() {
  local name="$1" dest="$2"
  python3 - "$SKILL" "$SB" "$name" "$dest" <<'PY'
import pathlib, sys
skill, clone, name, dest = sys.argv[1:]
line = next(x for x in pathlib.Path(skill).read_text().splitlines() if x.startswith("git -C ") and "origin :" in x)
line = line.replace("/path/to/workspace/clone", clone).replace("convoy/20261205T101500Z-3f9a1c-p1", name)
pathlib.Path(dest).write_text(line + "\n")
PY
  grep -q -- '--force' "$dest" && return 1
  bash "$dest"
}
ref_push "$P1" "convoy/${CID}-p1" "$TMP/pub1" && ref_push "$P2" "convoy/${CID}-p2" "$TMP/pub2" || fail 'publish round refs'
if [ "$(convoy_previous_refs "$SB" "$CID" | wc -l | tr -d ' ')" = 2 ]; then
  pass 'previous round refs are listed'
else
  fail 'previous round refs are listed'
fi
ref_del "convoy/${CID}-p1" "$TMP/del1" && ref_del "convoy/${CID}-p2" "$TMP/del2" || fail 'delete previous refs'
if convoy_previous_refs "$SB" "$CID" > "$TMP/left-refs" && [ ! -s "$TMP/left-refs" ]; then
  pass 'previous refs are deleted before the next publication'
else
  fail 'previous refs are deleted before the next publication'
fi
ref_push "$PC" "convoy/${CID}-p1" "$TMP/pub3" && pass 'next round publishes without force' || fail 'next round publishes without force'
lock=$(convoy_lock_path o/r dev)
convoy_lock "$lock" "$CID" round || fail 'lock for refresh'
jq '.created_at="2020-01-01T00:00:00Z"' "$lock" > "$TMP/oldlock"
cp "$TMP/oldlock" "$lock"
if convoy_refresh_lock "$lock" "$CID" && [ "$(jq -r '.created_at' "$lock")" != '2020-01-01T00:00:00Z' ] \
  && [ "$(jq -r '.convoy_id' "$lock")" = "$CID" ]; then
  pass 'each round refreshes the lock time'
else
  fail 'each round refreshes the lock time'
fi
if ! command -v convoy_refresh_lock >/dev/null 2>&1; then
  fail 'refresh refuses a different convoy'
elif convoy_refresh_lock "$lock" 20200101T000000Z-ffffff 2>/dev/null; then
  fail 'refresh refuses a different convoy'
else
  pass 'refresh refuses a different convoy'
fi
convoy_unlock "$lock" "$CID" || true

# Incomplete rounds merge the earlier green prefix and drop nobody.
incomplete_case() {
  local label="$1" p2json="$2"
  : > "$MERGE_LOG"
  seed_runs "$(jq -nc --arg p1 "$P1" --arg p2 "$P2" --argjson r1 "$(row_ok 401 'https://github.com/o/r/actions/runs/401')" --argjson r2 "$p2json" '{($p1):$r1, ($p2):$r2}')"
  local col
  col=$(convoy_collect_round o/r dev "$CID" "$pair" "$(date -u +%s)") || col='{}'
  if [ "$(printf '%s' "$col" | jq -r '.decision.action')" = stop ] \
    && [ "$(printf '%s' "$col" | jq -c '.decision.merge')" = '[1]' ] \
    && [ "$(printf '%s' "$col" | jq '.decision.drop')" = null ] \
    && [ "$(printf '%s' "$col" | jq -c '.decision.next')" = '[]' ] \
    && NEXT_BASE=$B0 merge_ready "$col" 1 \
    && grep -q 'pr merge 1 ' "$MERGE_LOG" && ! grep -q 'pr merge 2 ' "$MERGE_LOG"; then
    pass "$label"
  else
    fail "$label $(printf '%s' "$col" | jq -c '.decision' 2>/dev/null)"
  fi
}
incomplete_case 'cancelled run is incomplete' \
  "$(jq -nc '{status:"completed", conclusion:"cancelled", run_id:402, run_attempt:1, check_suite_id:9402, html_url:"https://github.com/o/r/actions/runs/402", checks:[{name:"hook test suite", status:"completed", conclusion:"success", check_suite_id:9402}]}')"
incomplete_case 'timed out run is incomplete' \
  "$(jq -nc '{status:"completed", conclusion:"timed_out", run_id:403, run_attempt:1, check_suite_id:9403, html_url:"https://github.com/o/r/actions/runs/403", checks:[{name:"hook test suite", status:"completed", conclusion:"success", check_suite_id:9403}]}')"
incomplete_case 'startup_failure is incomplete' \
  "$(jq -nc '{status:"completed", conclusion:"startup_failure", run_id:404, run_attempt:1, check_suite_id:9404, html_url:"https://github.com/o/r/actions/runs/404", checks:[]}')"
incomplete_case 'missing required check is incomplete' \
  "$(jq -nc '{status:"completed", conclusion:"success", run_id:405, run_attempt:1, check_suite_id:9405, html_url:"https://github.com/o/r/actions/runs/405", checks:[{name:"other", status:"completed", conclusion:"success", check_suite_id:9405}]}')"
# A run that never appears, after the CI wait, is incomplete. No drop.
seed_runs "$(jq -nc --arg p1 "$P1" --argjson r1 "$(row_ok 406 'https://github.com/o/r/actions/runs/406')" '{($p1):$r1}')"
col=$(convoy_collect_round o/r dev "$CID" "$built" 0) || col='{}'
if [ "$(printf '%s' "$col" | jq -r '.state')" = ready ] \
  && [ "$(printf '%s' "$col" | jq -r '.entries[1].verdict')" = incomplete ] \
  && [ "$(printf '%s' "$col" | jq '.decision.drop')" = null ] \
  && [ "$(printf '%s' "$col" | jq -c '.decision.next')" = '[]' ]; then
  pass 'missing run after the wait is incomplete'
else
  fail "missing run after the wait is incomplete $(printf '%s' "$col" | jq -c '.decision')"
fi
seed_runs "$(jq -nc --arg p1 "$P1" --argjson r1 "$(jq -nc '{status:"in_progress", conclusion:null, run_id:407, run_attempt:1, check_suite_id:9407, html_url:"https://github.com/o/r/actions/runs/407", checks:[]}')" '{($p1):$r1}')"
col=$(convoy_collect_round o/r dev "$CID" "$built" "$(date -u +%s)") || col='{}'
[ "$(printf '%s' "$col" | jq -r '.state')" = waiting ] && pass 'open run keeps the round waiting' || fail 'open run keeps the round waiting'

# Merge step: release class stops before the merge. A bad tree or parent stops after it.
(
  unset _CONFIG_ROOT_CACHE _CONFIG_ROOT_CACHE_SET
  cd "$SB" || exit 1
  ents=$(jq -nc --arg head "$HA" --arg prefix "$P1" --arg tree "$T1" \
    '[{pr:1, head_sha:$head, prefix_sha:$prefix, tree:$tree, runs:[{workflow:"tests.yml", run_id:101, run_attempt:1, check_suite_id:9101}]}]')
  convoy_write_evidence o/r "$CID" dev 1 "$ents"
) || fail 'seed evidence for the merge step'
before=$(grep -c 'pr merge' "$MERGE_LOG" || true)
STUB_JSON=$(jq -nc --arg head "$HA" --arg home "$SB" \
  '{marker_home:$home, pr_host_repo:"o/r", strategy:"squash", release_class:true, head_sha:$head}')
export STUB_JSON MERGE_SHA="$M1" COMMIT_TREE="$T1" COMMIT_PARENT="$B0" CONVOY_BASE_SHA="$B0" CONVOY_PREFIX_TREE="$T1"
export CONVOY_RUN_HEAD="$P1" CONVOY_RUN_SUITE=9101 PREFLIGHT_BASE="$B0"
python3 - "$SKILL" "$TMP/rel.sh" "$SB" 1 "$HA" "$T1" <<'PY'
import pathlib, sys
skill, dest, home, pr, head, tree = sys.argv[1:]
text = pathlib.Path(skill).read_text()
needle = 'tracker_pr_merge "<repo>" "<pr>" squash true "" "" "<head_sha>" > "$MERGE_RESULT_FILE"'
at = text.index(needle)
start = text.rindex("```bash\n", 0, at)
body = text[start + len("```bash\n"): text.index("\n```", at)]
body = (body.replace("<marker_home>", home).replace("<repo>", "o/r").replace("<pr>", pr)
        .replace("<head_sha>", head).replace("<base_branch>", "dev").replace("<tree>", tree))
pathlib.Path(dest).write_text(body)
PY
if [ ! -s "$TMP/rel.sh" ] || ! grep -q '^tracker_pr_merge ' "$TMP/rel.sh"; then
  fail 'release class stops before merge'
elif PATH="$SB/bin:$PATH" bash "$TMP/rel.sh" >"$TMP/rel.out" 2>"$TMP/rel.err"; then
  fail 'release class stops before merge'
else
  after=$(grep -c 'pr merge' "$MERGE_LOG" || true)
  [ "$before" = "$after" ] && pass 'release class stops before merge' || fail 'release class stops before merge'
fi
# Wrong tree: the merge is recorded, then the convoy stops.
export COMMIT_TREE=0000000000000000000000000000000000000000
before_bad=$(grep -c 'pr merge' "$MERGE_LOG" || true)
if PATH="$SB/bin:$PATH" STUB_JSON="$(jq -nc --arg head "$HA" --arg home "$SB" '{marker_home:$home, pr_host_repo:"o/r", strategy:"squash", release_class:false, head_sha:$head}')" \
  bash "$TMP/rel.sh" >"$TMP/bad.out" 2>"$TMP/bad.err"; then
  fail 'wrong tree stops the convoy'
else
  after_bad=$(grep -c 'pr merge' "$MERGE_LOG" || true)
  [ "$after_bad" -eq $((before_bad + 1)) ] && pass 'wrong tree stops the convoy' || fail "wrong tree stops the convoy $(cat "$TMP/bad.err")"
fi
export COMMIT_TREE="$T1" COMMIT_PARENT=0000000000000000000000000000000000000000
before_bad=$(grep -c 'pr merge' "$MERGE_LOG" || true)
if PATH="$SB/bin:$PATH" STUB_JSON="$(jq -nc --arg head "$HA" --arg home "$SB" '{marker_home:$home, pr_host_repo:"o/r", strategy:"squash", release_class:false, head_sha:$head}')" \
  bash "$TMP/rel.sh" >"$TMP/par.out" 2>"$TMP/par.err"; then
  fail 'wrong first parent stops the convoy'
else
  after_bad=$(grep -c 'pr merge' "$MERGE_LOG" || true)
  [ "$after_bad" -eq $((before_bad + 1)) ] && pass 'wrong first parent stops the convoy' || fail "wrong first parent stops the convoy $(cat "$TMP/par.err")"
fi

# Missing approval. Preflight uses the real gate. A later deletion blocks that PR only.
# shellcheck source=/dev/null
. "$ROOT/.claude/hooks/_lib-review-markers.sh"
write_mark() {
  local pr="$1" role="$2" sha="$3" path
  path=$(review_marker_path o/r "$pr" "$role" "$SB")
  if [ "$role" = rex ]; then
    printf '%s\n' "$sha" > "$path"
  else
    cat > "$path" <<EOF
sha=${sha}
approved_by=user
approved_at=2026-12-06T00:00:00Z
skill_version=2
approval_summary="convoy test"
EOF
  fi
}
HEAD_SHA=$HA
export HEAD_SHA GATE_SHA=$HA
write_mark 1 rex "$HA"
# No CEO marker. Restore the real approval check for this call.
if (
  cd "$SB" || exit 1
  unset _CONFIG_ROOT_CACHE _CONFIG_ROOT_CACHE_SET
  # shellcheck source=/dev/null
  . "$LIB"
  export PATH="$SB/bin:$PATH" HEAD_SHA GATE_SHA
  convoy_preflight o/r 1
) >"$TMP/pf.out" 2>"$TMP/pf.err"; then
  fail 'preflight refuses a missing approval'
else
  grep -q 'approval' "$TMP/pf.err" && pass 'preflight refuses a missing approval' || fail "preflight refuses a missing approval $(cat "$TMP/pf.err")"
fi
write_mark 1 ceo "$HA"
write_mark 2 rex "$HA"
write_mark 2 ceo "$HA"
write_mark 3 rex "$HA"
write_mark 3 ceo "$HA"
if (
  cd "$SB" || exit 1
  unset _CONFIG_ROOT_CACHE _CONFIG_ROOT_CACHE_SET
  # shellcheck source=/dev/null
  . "$LIB"
  export PATH="$SB/bin:$PATH" HEAD_SHA GATE_SHA
  convoy_preflight o/r 1 2 3
) >"$TMP/pf3.out" 2>"$TMP/pf3.err"; then
  pass 'preflight accepts three approved PRs'
else
  fail "preflight accepts three approved PRs $(cat "$TMP/pf3.err")"
fi
rm -f "$(review_marker_path o/r 3 ceo "$SB")"
merge_line=$(python3 - "$SKILL" <<'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text().splitlines()
print(next(x for x in text if x.startswith("tracker_pr_merge ")))
PY
)
merged=
for pr in 1 2 3 4; do
  cmd=$(printf '%s\n' "$merge_line" | sed "s/<repo>/o\\/r/g; s/<pr>/$pr/g; s/<head_sha>/$HA/g")
  if (
    cd "$SB" || exit 1
    export PATH="$SB/bin:$PATH" GATE_SHA="$HA" HEAD_SHA="$HA"
    jq -nc --arg cmd "$cmd" --arg cwd "$SB" '{cwd:$cwd, tool_input:{command:$cmd}}' |
      bash "$ROOT/.claude/hooks/block-unreviewed-merge.sh"
  ) >"$TMP/gate.out" 2>"$TMP/gate.err"; then
    merged="$merged $pr"
  else
    break
  fi
done
if [ "$merged" = " 1 2" ]; then
  pass 'missing approval blocks C and nothing after C'
else
  fail "missing approval blocks C and nothing after C merged=[$merged] $(cat "$TMP/gate.err")"
fi

printf 'Passed: %s Failed: %s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
