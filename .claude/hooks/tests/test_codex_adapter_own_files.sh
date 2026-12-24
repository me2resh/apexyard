#!/usr/bin/env bash
# bin/sync-codex-adapter.sh keeps a person's own files (me2resh/apexyard#2324).
# One block for each scenario in the ticket.

set -u

# Isolate from live Claude Code session pin/cache (me2resh/apexyard#1549).
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SCRIPT="$ROOT/bin/sync-codex-adapter.sh"
TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/codex-own-files.XXXXXX")
trap 'rm -rf "$TMPROOT"' EXIT

PASS=0
FAIL=0

pass() { echo "  ok   $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL $1" >&2; FAIL=$((FAIL+1)); }
check() {
  local label="$1"
  shift
  if "$@" >/dev/null 2>&1; then pass "$label"; else fail "$label"; fi
}

OWN_FILES=".agents/skills/my-skill/SKILL.md .codex/agents/mine.toml .codex/rules/mine.rules .codex/hooks/mine.sh"

build_root() {
  local root="$TMPROOT/$1" skill
  for skill in status retired; do
    mkdir -p "$root/.claude/skills/$skill"
    printf '# %s version one\n' "$skill" > "$root/.claude/skills/$skill/SKILL.md"
  done
  printf '%s\n' '{"hooks":{}}' > "$root/.claude/settings.json"
  commit_source "$root"
  bash "$SCRIPT" --root "$root" >/dev/null 2>&1
  printf '%s\n' "$root"
}

# A real framework has its earlier versions in git.
commit_source() {
  local root="$1"
  [ -d "$root/.git" ] || git -C "$root" init -q
  git -C "$root" add .claude
  git -C "$root" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm source
}

add_own_files() {
  local rel
  for rel in $OWN_FILES; do
    mkdir -p "$(dirname "$1/$rel")"
    printf 'own %s\n' "$rel" > "$1/$rel"
  done
}

check_own_files() {
  local rel
  for rel in $OWN_FILES; do
    check "$2: keeps $rel" grep -qxF "own $rel" "$1/$rel"
  done
}

reconcile() {
  bash "$SCRIPT" --root "$1" --reconcile-installed >"$1/out" 2>&1
}

snapshot() {
  (cd "$1" && find .agents .codex -type f -exec ls -li {} + | awk '{print $1, $NF}' | LC_ALL=C sort)
}

echo "== Scenario 1: an update keeps the files of a person"
R=$(build_root keep)
add_own_files "$R"
printf '# status version two\n' > "$R/.claude/skills/status/SKILL.md"
check "s1: reconcile succeeds" reconcile "$R"
check "s1: adapter is current" grep -q 'version two' "$R/.agents/skills/status/SKILL.md"
check_own_files "$R" s1

echo "== Scenario 2: a current adapter stays as it is"
R=$(build_root current)
add_own_files "$R"
before=$(snapshot "$R")
check "s2: reconcile succeeds" reconcile "$R"
check "s2: changes no file" test "$before" = "$(snapshot "$R")"

echo "== Scenario 3: a retired generated file goes away"
R=$(build_root retired)
add_own_files "$R"
rm -rf "$R/.claude/skills/retired"
check "s3: reconcile succeeds" reconcile "$R"
check "s3: retired skill is gone" test ! -e "$R/.agents/skills/retired"
check_own_files "$R" s3

echo "== Scenario 4: an adapter from a release with no list"
R=$(build_root older)
add_own_files "$R"
printf '%s\n' '{"adapter":"apexyard-codex","schema":1,"generated_from":".claude"}' \
  > "$R/.codex/apexyard-adapter.json"
printf '# status version two\n' > "$R/.claude/skills/status/SKILL.md"
check "s4: reconcile succeeds" reconcile "$R"
check "s4: adapter is current" grep -q 'version two' "$R/.agents/skills/status/SKILL.md"
check_own_files "$R" s4
for rel in $OWN_FILES; do
  check "s4: output names $rel" grep -qF "$rel" "$R/out"
done

echo "== Scenario 5: a person changed a generated file"
R=$(build_root edited)
printf 'my edit\n' >> "$R/.agents/skills/status/SKILL.md"
printf '# status version two\n' > "$R/.claude/skills/status/SKILL.md"
check "s5: reconcile succeeds" reconcile "$R"
check "s5: new generated file is in place" grep -q 'version two' "$R/.agents/skills/status/SKILL.md"
copy=$(grep -rlx 'my edit' "$R/.codex" "$R/.agents" 2>/dev/null | head -n 1)
check "s5: edited copy is kept" test -n "$copy"
shown="${copy#"$R"/}"
check "s5: output shows the kept name" grep -qF "${shown:-no-copy-was-kept}" "$R/out"
check "s5: the kept copy is not loadable" test "${copy%.kept}" != "$copy"
check "s5: a second reconcile reports no drift" bash "$SCRIPT" --root "$R" --check

echo "== Scenario 4b: an older adapter, earlier version in git history"
R="$TMPROOT/history"
mkdir -p "$R/.claude/skills/status" "$R/.claude/skills/retired" "$R/.claude/skills/edited"
for skill in status retired edited; do
  printf '# %s version one\n' "$skill" > "$R/.claude/skills/$skill/SKILL.md"
done
printf '%s\n' '{"hooks":{}}' > "$R/.claude/settings.json"
commit_source "$R"
bash "$SCRIPT" --root "$R" >/dev/null 2>&1
printf '%s\n' '{"adapter":"apexyard-codex","schema":1,"generated_from":".claude"}' \
  > "$R/.codex/apexyard-adapter.json"
printf 'my edit\n' >> "$R/.agents/skills/edited/SKILL.md"
rm -rf "$R/.claude/skills/retired"
printf '# status version two\n' > "$R/.claude/skills/status/SKILL.md"
printf '# edited version two\n' > "$R/.claude/skills/edited/SKILL.md"
commit_source "$R"
check "s4b: reconcile succeeds" reconcile "$R"
check "s4b: old generated file is replaced" grep -q 'status version two' "$R/.agents/skills/status/SKILL.md"
check "s4b: old retired file is removed" test ! -e "$R/.agents/skills/retired"
check "s4b: unidentified file stays" grep -q 'my edit' "$R/.agents/skills/edited/SKILL.md"
check "s4b: output names it" grep -qF 'YOURS: .agents/skills/edited/SKILL.md' "$R/out"
check "s4b: drift check passes afterwards" bash "$SCRIPT" --root "$R" --check
check "s4b: next reconcile succeeds" reconcile "$R"
check "s4b: next reconcile still keeps it" grep -q 'my edit' "$R/.agents/skills/edited/SKILL.md"
rm "$R/.agents/skills/edited/SKILL.md"
check "s4b: deleting it takes the generated file" reconcile "$R"
check "s4b: generated file is in place" grep -q 'edited version two' "$R/.agents/skills/edited/SKILL.md"

echo "== A new generated file where an own file sits, and --clean"
R=$(build_root collide)
mkdir -p "$R/.agents/skills/added" "$R/.claude/skills/added" "$TMPROOT/outside"
printf 'own added\n' > "$R/.agents/skills/added/SKILL.md"
printf '# added by the framework\n' > "$R/.claude/skills/added/SKILL.md"
rm -rf "$R/.agents/skills/status"
ln -s "$TMPROOT/outside" "$R/.agents/skills/status"
check "collide: reconcile succeeds" reconcile "$R"
check "collide: own file is kept" grep -rqx 'own added' "$R/.codex/apexyard-kept"
check "collide: output names it" grep -qF 'KEPT: .agents/skills/added/SKILL.md' "$R/out"
check "collide: nothing is written through a link" test -z "$(ls -A "$TMPROOT/outside")"
printf 'mine\n' > "$R/.codex/config.toml"
bash "$SCRIPT" --root "$R" --clean >"$R/out" 2>&1
check "clean: names an own file before removal" grep -qF 'REMOVING (--clean): .codex/config.toml' "$R/out"

echo
echo "Passed: $PASS"
echo "Failed: $FAIL"
[ "$FAIL" -eq 0 ]
