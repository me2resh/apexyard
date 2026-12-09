#!/bin/bash
# Tests for the rebase carry-over, the change fingerprint, and the
# merge.dependents map (me2resh/apexyard#2192, AgDR-0330).
#
# Each carry-over case builds real git history and a stub forge that answers
# from the same objects: the GraphQL chain (parents, trees, base tip) and the
# compare API (behind_by). No network.
#
# Fail-before: on 687d297c a one-parent head always gives "false", and
# merge_refresh_required ignores a sixth argument. Each negative case is
# paired with a positive control on the same history, so every case fails on
# that commit.

set -u

# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"

SRC_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
LIB="$SRC_ROOT/.claude/hooks/_lib-merge-behind.sh"

PASS=0
FAIL=0
pass() { printf '  PASS: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL: %s: %s\n' "$1" "$2" >&2; FAIL=$((FAIL + 1)); }

if ! command -v jq >/dev/null 2>&1; then
  echo "SKIP: jq is not installed"
  exit 0
fi
if ! git merge-tree --write-tree HEAD HEAD >/dev/null 2>&1 \
   && ! git -C "$SRC_ROOT" merge-tree --write-tree HEAD HEAD >/dev/null 2>&1; then
  echo "SKIP: git merge-tree --write-tree is not available"
  exit 0
fi

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/rebase-carry.XXXXXX") || exit 1
trap 'rm -rf "$TMP_ROOT"' EXIT

# --- Stub forge ------------------------------------------------------------
# Reads the repo from $MOCK_REPO. $MOCK_COMPARE: "" (real), fail, or sleep.
mkdir -p "$TMP_ROOT/bin"
cat > "$TMP_ROOT/bin/gh" <<'EOF'
#!/bin/bash
GD="$MOCK_REPO/gitdir"
gq() { GIT_DIR="$GD" git "$@"; }
printf '%s\n' "$*" >> "$MOCK_REPO/gh-calls"
case "$*" in
  *"api graphql"*)
    oid=""; qname=""; prev=""
    for a in "$@"; do
      if [ "$prev" = "-f" ]; then
        case "$a" in oid=*) oid="${a#oid=}" ;; qname=*) qname="${a#qname=}" ;; esac
      fi
      prev="$a"
    done
    tip=$(gq rev-parse "$qname" 2>/dev/null) || exit 1
    # Up to 10 first-parent commits, nested from the tip.
    list=""; cur="$oid"; n=0
    while [ "$n" -lt 10 ] && gq cat-file -e "${cur}^{commit}" 2>/dev/null; do
      list="$cur $list"
      cur=$(gq show -s --format=%P "$cur" | awk '{print $1}')
      [ -z "$cur" ] && break
      n=$((n + 1))
    done
    nested=null
    for c in $list; do
      ps=$(gq show -s --format=%P "$c" | jq -Rc 'split(" ") | map(select(length > 0) | {oid: .})')
      t=$(gq rev-parse "${c}^{tree}")
      nested=$(jq -nc --arg o "$c" --arg t "$t" --argjson p "$ps" --argjson f "$nested" \
        '{oid:$o, tree:{oid:$t}, allParents:{nodes:$p}} + (if $f == null then {} else {firstParent:{nodes:[$f]}} end)')
    done
    jq -nc --arg tip "$tip" --argjson c "$nested" '{data:{repository:{ref:{target:{oid:$tip}},c0:$c}}}'
    exit 0 ;;
  *"/compare/"*)
    case "${MOCK_COMPARE:-}" in
      fail) echo "HTTP 502" >&2; exit 1 ;;
      sleep) exec sleep 30 ;;
    esac
    spec=$(printf '%s' "$*" | sed -E 's#.*compare/([^ ]+).*#\1#')
    from="${spec%%...*}"; to="${spec#*...}"
    gq rev-list --count "${to}..${from}" || exit 1
    exit 0 ;;
esac
exit 1
EOF
chmod +x "$TMP_ROOT/bin/gh"

# --- History helpers -------------------------------------------------------
REPO=""
new_repo() {
  REPO=$(mktemp -d "$TMP_ROOT/repo.XXXXXX")
  mkdir -p "$REPO/gitdir/objects" "$REPO/gitdir/refs/heads" "$REPO/.claude"
  printf 'ref: refs/heads/main\n' > "$REPO/gitdir/HEAD"
  printf '[core]\n\trepositoryformatversion = 0\n\tbare = false\n' > "$REPO/gitdir/config"
  # The ops-root anchor and the shipped defaults, so the real config reader
  # resolves merge.rebase_carry_over from this repo.
  touch "$REPO/.apexyard-fork"
  cp "$SRC_ROOT/.claude/project-config.defaults.json" "$REPO/.claude/"
  g config user.email t@example.com
  g config user.name t
  g config commit.gpgsign false
  printf '1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n' > "$REPO/a.txt"
  g add a.txt
  g commit -q -m base
}
g() { GIT_DIR="$REPO/gitdir" GIT_WORK_TREE="$REPO" git "$@"; }
sha() { g rev-parse "$1"; }
# set_line <n> <text>: replace line n of a.txt.
set_line() {
  awk -v n="$1" -v t="$2" 'NR == n { print t; next } { print }' "$REPO/a.txt" > "$REPO/a.tmp"
  mv "$REPO/a.tmp" "$REPO/a.txt"
}
commit_all() { g add a.txt; g commit -q -m change; }

# carry <old> <new> [base] — prints "<verdict>|<evidence>".
carry() {
  ( cd "$REPO" && GIT_DIR="$REPO/gitdir" GIT_WORK_TREE="$REPO" MOCK_REPO="$REPO" \
      PATH="$TMP_ROOT/bin:$PATH" bash -c '
        . "$1"
        rex_approval_carries_over acme-org/example "$2" "$3" "$4" >/dev/null
        printf "%s|%s" "$_REX_CARRY_LAST" "$_REX_CARRY_EVIDENCE"' _ "$LIB" "$1" "$2" "${3:-main}" 2>/dev/null )
}
verdict() { printf '%s' "${1%%|*}"; }

# The PR changes line 2, approved at A. Main then changes line 9.
# rebase_clean builds N: a one-parent commit on the main tip with A's change.
build_pr() {
  new_repo
  g checkout -q -b pr
  set_line 2 pr; commit_all
  A=$(sha HEAD)
  g checkout -q main
  set_line 9 main; commit_all
}
rebase_clean() {
  g checkout -q -b "rebased-$1" main
  g cherry-pick "$A" >/dev/null
  N=$(sha HEAD)
  g checkout -q main
}

echo "== Scenario: clean rebase keeps approvals"
build_pr; rebase_clean one
out=$(carry "$A" "$N")
if [ "$(verdict "$out")" = true ]; then
  pass "clean rebase -> true"
else
  fail "clean rebase" "got '$out'"
fi
ev="${out#*|}"
fp=$(printf '%s' "$ev" | grep -oE 'fingerprint [0-9a-f]{40} \(approved\) = [0-9a-f]{40} \(head\)')
if printf '%s' "$ev" | grep -q '^rebase update from ' && [ -n "$fp" ]; then
  pass "clean rebase -> evidence names the rebase and both fingerprints"
else
  fail "clean rebase evidence" "got '$ev'"
fi

echo "== Clean rebase of a two-commit PR"
new_repo
g checkout -q -b pr
set_line 2 pr; commit_all; A1=$(sha HEAD)
set_line 4 pr2; commit_all; A=$(sha HEAD)
g checkout -q main
set_line 9 main; commit_all
g checkout -q -b rebased main
g cherry-pick "$A1" "$A" >/dev/null
N=$(sha HEAD)
out=$(carry "$A" "$N")
[ "$(verdict "$out")" = true ] && pass "two-commit rebase -> true" || fail "two-commit rebase" "got '$out'"

echo "== Scenario: rebase changes the PR's diff (conflict resolved by hand)"
new_repo
g checkout -q -b pr
set_line 2 pr; commit_all; A=$(sha HEAD)
g checkout -q main
set_line 9 main; commit_all
rebase_clean clean; CLEAN_N=$N
g checkout -q main
set_line 2 main; commit_all
g checkout -q -b resolved main
set_line 2 resolved; commit_all
N=$(sha HEAD)
CLEAN_NOW=$(verdict "$(carry "$A" "$CLEAN_N")")
got=$(verdict "$(carry "$A" "$N")")
# Control: before the conflicting base change, the clean rebase carried over.
g branch -q -f main "$(sha "$CLEAN_N~1")"
CONTROL=$(verdict "$(carry "$A" "$CLEAN_N")")
if [ "$got" = false ] && [ "$CONTROL" = true ] && [ "$CLEAN_NOW" = false ]; then
  pass "conflict-resolved rebase -> false (clean control -> true)"
else
  fail "conflict-resolved rebase" "got '$got', control '$CONTROL', stale clean '$CLEAN_NOW'"
fi

echo "== Scenario: rebase changes the PR's diff (identical change already on base)"
build_pr; rebase_clean control
CONTROL=$(verdict "$(carry "$A" "$N")")
g checkout -q main
set_line 2 pr; commit_all
g checkout -q -b same main
g commit -q --allow-empty -m "rebased PR, now empty"
N=$(sha HEAD)
got=$(verdict "$(carry "$A" "$N")")
if [ "$got" = false ] && [ "$CONTROL" = true ]; then
  pass "fingerprint mismatch alone -> false (control -> true)"
else
  fail "fingerprint mismatch" "got '$got', control '$CONTROL'"
fi

echo "== Scenario: tree mismatch"
build_pr; rebase_clean control
CONTROL=$(verdict "$(carry "$A" "$N")")
g checkout -q -b extra main
g cherry-pick "$A" >/dev/null
echo extra > "$REPO/extra.txt"
g add extra.txt
g commit -q --amend --no-edit
N=$(sha HEAD)
got=$(verdict "$(carry "$A" "$N")")
if [ "$got" = false ] && [ "$CONTROL" = true ]; then
  pass "rebased tree differs from isolated merge-tree -> false (control -> true)"
else
  fail "tree mismatch" "got '$got', control '$CONTROL'"
fi

echo "== New head not on the current base tip"
build_pr; rebase_clean control
CONTROL=$(verdict "$(carry "$A" "$N")")
set_line 7 later; commit_all
got=$(verdict "$(carry "$A" "$N")")
if [ "$got" = false ] && [ "$CONTROL" = true ]; then
  pass "base moved after the rebase -> false (control -> true)"
else
  fail "head not on base tip" "got '$got', control '$CONTROL'"
fi

echo "== Scenario: carry-over turned off"
build_pr; rebase_clean control
CONTROL=$(verdict "$(carry "$A" "$N")")
printf '%s\n' '{"merge":{"rebase_carry_over":false}}' > "$REPO/.claude/project-config.json"
got=$(verdict "$(carry "$A" "$N")")
if [ "$got" = false ] && [ "$CONTROL" = true ]; then
  pass "merge.rebase_carry_over false -> false (default -> true)"
else
  fail "rebase_carry_over false" "got '$got', control '$CONTROL'"
fi
rm -f "$REPO/.claude/project-config.json"
# A merge-chain carry-over still works with the switch off.
g checkout -q -b merged "$A"
g merge -q --no-ff main -m "merge base" >/dev/null
M=$(sha HEAD)
g checkout -q main
printf '%s\n' '{"merge":{"rebase_carry_over":false}}' > "$REPO/.claude/project-config.json"
out=$(carry "$A" "$M")
if [ "$(verdict "$out")" = true ] && printf '%s' "${out#*|}" | grep -q '^merge update from '; then
  pass "switch off: base merge still carries over, with merge evidence"
else
  fail "switch off merge path" "got '$out'"
fi

echo "== Scenario: forge check fails"
build_pr; rebase_clean control
CONTROL=$(verdict "$(carry "$A" "$N")")
got=$(MOCK_COMPARE=fail; export MOCK_COMPARE; verdict "$(carry "$A" "$N")")
if [ "$got" = unknown ] && [ "$CONTROL" = true ]; then
  pass "compare API error -> unknown (control -> true)"
else
  fail "compare API error" "got '$got', control '$CONTROL'"
fi
got=$(export MOCK_COMPARE=sleep APEXYARD_GH_CALL_TIMEOUT=1 APEXYARD_GH_FORCE_WATCHDOG=1; verdict "$(carry "$A" "$N")")
if [ "$got" = timeout ] && [ "$CONTROL" = true ]; then
  pass "compare API timeout -> timeout (control -> true)"
else
  fail "compare API timeout" "got '$got', control '$CONTROL'"
fi

echo "== merge.dependents"
# stub_refresh <pr files> <base files>: gh stub for merge_refresh_required.
stub_refresh() {
  local d
  d=$(mktemp -d "$TMP_ROOT/refresh.XXXXXX")
  mkdir -p "$d/bin"
  printf '%s\n' "$1" > "$d/pr-files"
  jq -nc --arg f "$2" '{files: ($f | split(" ") | map({filename: .}))}' > "$d/compare.json"
  cat > "$d/bin/gh" <<EOF
#!/bin/bash
case "\$*" in
  *"pulls/1/files"*) tr ' ' '\n' < "$d/pr-files" ;;
  *"compare/base123...main"*) cat "$d/compare.json" ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$d/bin/gh"
  printf '%s' "$d"
}
refresh() {
  PATH="$1/bin:$PATH" bash -c '. "$1"; merge_refresh_required acme-org/example main 1 base123 ".github/workflows/*" "$2"' _ "$LIB" "$2"
}
MAP='{"src/a.ts":["src/b.ts"]}'
d=$(stub_refresh "src/b.ts" "src/a.ts")
none=$(refresh "$d" "")
with=$(refresh "$d" "$MAP")
if [ "$with" = required ] && [ "$none" = skippable ]; then
  pass "base changes src/a.ts, PR changes dependent src/b.ts -> required (no map -> skippable)"
else
  fail "dependents map" "with '$with', none '$none'"
fi
d=$(stub_refresh "src/a.ts" "src/b.ts")
with=$(refresh "$d" "$MAP")
[ "$with" = required ] && pass "reverse direction: base changes the dependent -> required" \
                        || fail "dependents reverse" "got '$with'"
d=$(stub_refresh "src/feature/x.ts" "src/core/y.ts")
with=$(refresh "$d" '{"src/core/*":["src/feature/*"]}')
unrelated=$(refresh "$d" '{"src/other/*":["src/feature/*"]}')
if [ "$with" = required ] && [ "$unrelated" = skippable ]; then
  pass "glob map -> required; unrelated map -> skippable"
else
  fail "dependents glob" "with '$with', unrelated '$unrelated'"
fi
d=$(stub_refresh "src/b.ts" "docs/x.md")
bad=$(refresh "$d" '{"src/a.ts":"src/b.ts"}')
good=$(refresh "$d" "$MAP")
empty=$(refresh "$d" '{}')
if [ "$bad" = required ] && [ "$good" = skippable ] && [ "$empty" = skippable ]; then
  pass "malformed map -> required (valid or empty map -> skippable)"
else
  fail "malformed dependents map" "bad '$bad', good '$good', empty '$empty'"
fi

# The rule file must not contradict the rebase proof (Rex/Hakim on #2194).
RULE="$(cd "$(dirname "$0")/../.." && pwd)/rules/pr-workflow.md"
if [ -f "$RULE" ] \
   && ! grep -q 'A rebase or a force-push does not qualify' "$RULE" \
   && grep -q 'A rebase qualifies only through the rebase proof' "$RULE"; then
  pass "pr-workflow.md states the rebase proof, not a blanket rebase refusal"
else
  fail "pr-workflow.md rebase text" "stale or missing rebase rule in $RULE"
fi

printf '\nPassed: %d\nFailed: %d\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
