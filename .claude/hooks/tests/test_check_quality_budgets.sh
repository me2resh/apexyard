#!/bin/bash
# Tests for the mechanical quality budgets: bin/quality-gate.py (scanner,
# baseline, ratchet) and .claude/hooks/check-quality-budgets.sh (the
# PostToolUse nudge). See the feature issue and
# docs/agdr/AgDR-0355-mechanical-quality-budgets.md.

set -u

# Isolate from live Claude Code session pin/cache (me2resh/apexyard#1549).
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"

SRC_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
GATE="$SRC_ROOT/bin/quality-gate.py"
HOOK="$SRC_ROOT/.claude/hooks/check-quality-budgets.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export APEXYARD_OPS_DISABLE_PIN=1
unset CLAUDE_CODE_SESSION_ID || true
PASS=0
FAIL=0

ok()   { echo "PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $1" >&2; FAIL=$((FAIL + 1)); }

expect_rc() { # label expected_rc command...
  local label="$1" expected="$2" rc=0
  shift 2
  "$@" >/dev/null 2>&1 || rc=$?
  if [ "$rc" -eq "$expected" ]; then ok "$label"; else fail "$label (expected $expected, got $rc)"; fi
}

expect_rc_in() { # label expected_rc dir command...
  local label="$1" expected="$2" dir="$3" rc=0
  shift 3
  ( cd "$dir" && "$@" >/dev/null 2>&1 ) || rc=$?
  if [ "$rc" -eq "$expected" ]; then ok "$label"; else fail "$label (expected $expected, got $rc)"; fi
}

# new_repo <name>: a fresh git repo under $TMP with no config and no baseline.
new_repo() {
  local dir="$TMP/$1"
  mkdir -p "$dir"
  git init -q --template= "$dir"
  printf 'nothing to see\n' > "$dir/README.md"
  ( cd "$dir" && git add README.md && git -c user.email=t@t -c user.name=t commit -qm init ) >/dev/null 2>&1
  echo "$dir"
}

# fx <repo> <relpath>: write a fixture file from stdin (creates parents).
# Tree mode scans tracked files, so stage the fixture too (out-of-repo paths
# tolerate the missing git).
fx() {
  mkdir -p "$(dirname "$1/$2")"
  cat > "$1/$2"
  git -C "$1" add -f "$2" 2>/dev/null || true
}

# write_config <repo> <json>
write_config() {
  mkdir -p "$1/.claude"
  printf '%s\n' "$2" > "$1/.claude/quality-budgets.json"
}

# hook_call <file_path>: pipe a realistic PostToolUse payload into the hook.
hook_call() {
  printf '%s' "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$1\"}}"
}

echo "== scanner: clean file and per-rule errors =="
R1=$(new_repo clean)
fx "$R1" src/app.py <<'PY'
def add(a, b):
    return a + b
PY
expect_rc_in 'clean python file passes in tree mode' 0 "$R1" python3 "$GATE"
expect_rc 'clean python file passes via --file' 0 python3 "$GATE" --file "$R1/src/app.py"

fx "$R1" src/ternary.js <<'JS'
const y = a ? (b ? c : d) : e;
JS
expect_rc_in 'nested ternary fails' 1 "$R1" python3 "$GATE"

fx "$R1" src/empty-catch.js <<'JS'
try { run(); } catch (err) {}
JS
expect_rc_in 'empty catch fails' 1 "$R1" python3 "$GATE"

fx "$R1" src/evals.py <<'PY'
def go(code):
    return eval(code)
PY
expect_rc_in 'dangerous eval fails' 1 "$R1" python3 "$GATE"

fx "$R1" src/debug.ts <<'JS'
function probe() {
  debugger;
}
JS
expect_rc_in 'debugger leftover fails' 1 "$R1" python3 "$GATE"

fx "$R1" src/shelltrue.py <<'PY'
import subprocess
def go(cmd):
    return subprocess.run(cmd, shell=True)
PY
expect_rc_in 'shell=True fails' 1 "$R1" python3 "$GATE"

fx "$R1" src/params.py <<'PY'
def wide(a, b, c, d, e, f, g):
    return a + b + c + d + e + f + g
PY
expect_rc_in 'too many params fails' 1 "$R1" python3 "$GATE"

fx "$R1" src/deep.py <<'PY'
def deep(x):
    if x > 0:
        for i in range(x):
            if i % 2:
                while i:
                    if i > 3:
                        for j in range(i):
                            return j
    return 0
PY
expect_rc_in 'nesting too deep fails' 1 "$R1" python3 "$GATE"

echo "== scanner: warnings and --strict =="
R2=$(new_repo warns)
fx "$R2" src/todo.py <<'PY'
def go():
    # TODO fix this someday
    return 1
PY
expect_rc_in 'ticketless TODO is a warning, not an error' 0 "$R2" python3 "$GATE"
expect_rc_in '--strict promotes warnings to errors' 1 "$R2" python3 "$GATE" --strict

fx "$R2" src/any.ts <<'JS'
const v: any = {};
JS
expect_rc_in 'bare any in ts is a warning' 0 "$R2" python3 "$GATE"

echo "== scanner: budgets come from the repo config =="
R3=$(new_repo budgets)
fx "$R3" src/long.py <<'PY'
x = 1
x = 2
x = 3
x = 4
x = 5
x = 6
x = 7
x = 8
PY
write_config "$R3" '{"file_max_lines":3}'
expect_rc_in 'the config file budget fails an 8-line file' 1 "$R3" python3 "$GATE"
write_config "$R3" '{"file_max_lines":3,"exclude_rules":["file-too-long"]}'
expect_rc_in 'exclude_rules silences a rule' 0 "$R3" python3 "$GATE"

echo "== scanner: the escape hatch and its abuse cap =="
R4=$(new_repo allows)
fx "$R4" src/evals.py <<'PY'
def go(code):
    return eval(code)  # apexyard: allow dangerous-eval (sandboxed calc engine)
PY
expect_rc_in 'an inline allow exempts one line' 0 "$R4" python3 "$GATE"

fx "$R4" src/evals.py <<'PY'
# apexyard: file-allow dangerous-eval (test fixtures exercise eval on purpose)
def go(code):
    return eval(code)
PY
expect_rc_in 'a file-allow exempts the file' 0 "$R4" python3 "$GATE"

{
  printf '# apexyard: file-allow dangerous-eval (stress)\n'
  for i in 1 2 3 4 5 6 7 8 9 10 11; do
    printf 'x%s = eval("1")  # apexyard: allow dangerous-eval\n' "$i"
  done
} > "$TMP/abuse.py"
cp "$TMP/abuse.py" "$R4/src/abuse.py"
git -C "$R4" add -f src/abuse.py
expect_rc_in 'more than 10 directives is allow-abuse' 1 "$R4" python3 "$GATE"

echo "== baseline: adoption, growth, ratchet =="
R5=$(new_repo baseline)
fx "$R5" src/a.js <<'JS'
const y = a ? (b ? c : d) : e;
const z = p ? (q ? r : s) : t;
JS
expect_rc_in 'without a baseline every violation is new' 1 "$R5" python3 "$GATE"
expect_rc_in '--update-baseline records the current counts' 0 "$R5" python3 "$GATE" --update-baseline
expect_rc_in 'recorded violations are grandfathered' 0 "$R5" python3 "$GATE"
expect_rc_in '--check-baseline passes on a fresh baseline' 0 "$R5" python3 "$GATE" --check-baseline

fx "$R5" src/a.js <<'JS'
const y = a ? (b ? c : d) : e;
const z = p ? (q ? r : s) : t;
const w = m ? (n ? o : u) : v;
JS
expect_rc_in 'a violation above the recorded count fails' 1 "$R5" python3 "$GATE"

fx "$R5" src/a.js <<'JS'
const y = 1;
const z = 2;
const w = 3;
JS
expect_rc_in 'the cleaned file passes the gate' 0 "$R5" python3 "$GATE"
expect_rc_in 'a stale baseline entry fails --check-baseline' 1 "$R5" python3 "$GATE" --check-baseline
expect_rc_in '--update-baseline shrinks the record' 0 "$R5" python3 "$GATE" --update-baseline
expect_rc_in '--check-baseline passes after the shrink' 0 "$R5" python3 "$GATE" --check-baseline
if [ -s "$R5/.claude/quality-budgets-baseline.json" ]; then
  ok 'the baseline file exists next to the config'
else
  fail 'the baseline file exists next to the config'
fi

echo "== hook: the PostToolUse nudge =="
R6=$(new_repo hooks)
fx "$R6" src/clean.py <<'PY'
def add(a, b):
    return a + b
PY
hook_call "$R6/src/clean.py" | "$HOOK" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then ok 'a clean write exits 0'; else fail "a clean write exits 0 (got $rc)"; fi

fx "$R6" src/bad.js <<'JS'
const y = a ? (b ? c : d) : e;
JS
hook_call "$R6/src/bad.js" | "$HOOK" > "$TMP/hook-out" 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then ok 'a new violation nudges with exit 2'; else fail "a new violation nudges with exit 2 (got $rc)"; fi
if grep -q 'BLOCKED (quality budgets)' "$TMP/hook-out"; then ok 'the nudge names the gate'; else fail 'the nudge names the gate'; fi

hook_call "$R6/README.md" | "$HOOK" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then ok 'a markdown write takes the fast path'; else fail "a markdown write takes the fast path (got $rc)"; fi

printf '%s' '{"tool_name":"Write","tool_input":{}}' | "$HOOK" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then ok 'a payload without file_path exits 0'; else fail "a payload without file_path exits 0 (got $rc)"; fi

fx "$TMP" ungoverned.js <<'JS'
const y = a ? (b ? c : d) : e;
JS
hook_call "$TMP/ungoverned.js" | "$HOOK" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then ok 'a file outside any git repository exits 0'; else fail "a file outside any git repository exits 0 (got $rc)"; fi

echo "== hook: degrade open when python3 is missing =="
FAKEBIN="$TMP/fakebin"
mkdir -p "$FAKEBIN"
for tool in jq cat dirname; do
  p=$(command -v "$tool") && ln -s "$p" "$FAKEBIN/$tool"
done
hook_call "$R6/src/bad.js" | env PATH="$FAKEBIN" /bin/bash "$HOOK" > "$TMP/hook-nopy" 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then ok 'missing python3 degrades open with a note'; else fail "missing python3 degrades open (got $rc)"; fi
if grep -q 'python3 not found' "$TMP/hook-nopy"; then ok 'the degrade note names python3'; else fail 'the degrade note names python3'; fi

echo "== worktrees: tree mode uses ls-files, never the walk =="
R9=$(new_repo wtbase)
fx "$R9" src/ok.py <<'PYEOF'
def ok():
    return 1
PYEOF
git -C "$R9" add -A >/dev/null 2>&1
git -C "$R9" -c user.email=t@t -c user.name=t commit -qm second >/dev/null 2>&1
git -C "$R9" worktree add -q "$TMP/wt" >/dev/null 2>&1
mkdir -p "$TMP/wt/dist-server"
{ echo "function long() {"; for _ in $(seq 1 120); do echo "  x = 1;"; done; echo "}"; } > "$TMP/wt/dist-server/generated.js"
expect_rc_in "worktree ignores untracked build output" 0 "$TMP/wt" python3 "$GATE"

echo
echo
if [ "$FAIL" -gt 0 ]; then
  echo "test_check_quality_budgets: PASS=$PASS FAIL=$FAIL"
  exit 1
fi
echo "test_check_quality_budgets: PASS=$PASS FAIL=$FAIL"
