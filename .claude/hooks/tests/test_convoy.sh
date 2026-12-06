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
    # The library must never hide a push inside any helper.
    if re.search(r'\bgit\b[^\n]*\bpush\b', lib):
        return False
    if re.search(r'gh pr merge|tracker_pr_merge|pulls/[^\s]*/merge', lib+skill):
        return False
    commands = [s for s in skill.splitlines() if re.search(r'\bgit\b.*\bpush\b', s)]
    return len(commands) == 2 and all(re.fullmatch(
        r'git -C /[\w/.-]+ push origin (?:[0-9a-f]{40})?:refs/heads/convoy/[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}-p[1-4]', s) for s in commands)
assert valid(lib, skill)
assert not valid(lib+'\nconvoy_bad() { git push origin a:b; }\n', skill)
assert not valid(lib+'\nconvoy_bad() { git -C /clone push origin a:b; }\n', skill)
assert not valid(lib, skill.replace('push origin ', 'push origin a:b ', 1))
assert 'disable-model-invocation: true' in skill
assert skill.index('convoy_sweep_plan') < skill.index('Call `convoy_lock <')
assert '--cleanup' in skill
PY
then pass 'static ref safety and negative mutations'; else fail 'static ref safety and negative mutations'; fi
printf 'Passed: %s Failed: %s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
