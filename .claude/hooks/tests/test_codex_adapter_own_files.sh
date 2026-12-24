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

echo "== Gate files: a real v5.10.1 adapter"
# The v5 generator wrote other hooks.json and agent content than the present
# one. CI can use a shallow clone, so fetch the tag when it is absent.
V5=v5.10.1
git -C "$ROOT" rev-parse -q --verify "$V5^{commit}" >/dev/null 2>&1 \
  || git -C "$ROOT" fetch -q --depth=1 origin "refs/tags/$V5:refs/tags/$V5" >/dev/null 2>&1
OLD="$TMPROOT/v5-source"
mkdir -p "$OLD"
git -C "$ROOT" archive "$V5" .claude bin/sync-codex-adapter.sh 2>/dev/null | tar -x -C "$OLD"
check "v5: the v5.10.1 sources are available" test -f "$OLD/bin/sync-codex-adapter.sh"

# A framework folder with the present sources, with or without the v5 history.
framework() {
  local dir="$TMPROOT/$1"
  mkdir -p "$dir"
  if [ "$2" = history ]; then
    cp -R "$OLD/.claude" "$OLD/bin" "$dir/"
    git -C "$dir" init -q
    git -C "$dir" add .claude bin
    git -C "$dir" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm v5
    git -C "$dir" tag "$V5"
    rm -rf "${dir:?}/.claude" "${dir:?}/bin"
  fi
  git -C "$ROOT" ls-files -z .claude | (cd "$ROOT" && xargs -0 tar -cf -) | tar -x -C "$dir"
  printf '%s\n' "$dir"
}

v5_target() {
  local target="$TMPROOT/$1"
  mkdir -p "$target"
  rm -rf "$OLD/.agents" "$OLD/.codex"
  bash "$OLD/bin/sync-codex-adapter.sh" --root "$OLD" >/dev/null 2>&1
  cp -R "$OLD/.agents" "$OLD/.codex" "$target/"
  printf '%s\n' "$target"
}

# The generated PreToolUse gates for the present sources.
REF="$TMPROOT/reference"
mkdir -p "$REF"
bash "$SCRIPT" --root "$ROOT" --target-root "$REF" >/dev/null 2>&1
gates_in_force() {
  [ -f "$1/.codex/hooks.json" ] \
    && [ "$(jq -S .hooks.PreToolUse "$1/.codex/hooks.json")" = "$(jq -S .hooks.PreToolUse "$REF/.codex/hooks.json")" ]
}
agents_in_force() {
  local agent
  for agent in "$REF/.codex/agents"/*.toml; do
    cmp -s "$agent" "$1/.codex/agents/${agent##*/}" || return 1
  done
}
# An agent that the present version does not ship is gone, or the output names it.
old_agents_reported() {
  local agent name
  for agent in "$1/.codex/agents"/*.toml; do
    name="${agent##*/}"
    [ -f "$REF/.codex/agents/$name" ] && continue
    grep -q "^LEFT IN PLACE: .codex/agents/$name .*Codex can still load" "$1/out" || return 1
  done
}
update_from() {
  bash "$SCRIPT" --root "$1" --target-root "$2" --reconcile-installed >"$2/out" 2>&1
}

for history in history nohistory; do
  F=$(framework "fw-$history" "$history")
  T=$(v5_target "t-$history")
  check "v5 $history: the old adapter has other gates" test ! "$(jq -S . "$T/.codex/hooks.json")" = "$(jq -S . "$REF/.codex/hooks.json")"
  check "v5 $history: update succeeds" update_from "$F" "$T"
  check "v5 $history: generated PreToolUse gates are in force" gates_in_force "$T"
  check "v5 $history: generated agents are in force" agents_in_force "$T"
  check "v5 $history: each retired agent is gone or named" old_agents_reported "$T"
  check "v5 $history: the check passes" bash "$SCRIPT" --root "$F" --target-root "$T" --check-installed
  if [ "$history" = history ]; then
    check "v5 history: only the old hooks.json is named" \
      test "$(grep -E '^(KEPT|LEFT IN PLACE):' "$T/out" | awk '{print $2}')" = ".codex/hooks.json"
    check "v5 history: nothing is held" test "$(grep -c '^YOURS:' "$T/out")" = 0
  else
    check "v5 nohistory: the old hooks.json is kept and named" grep -q '^KEPT: .codex/hooks.json ' "$T/out"
  fi
done

T=$(v5_target t-ownhook)
jq '.hooks.PreToolUse += [{matcher: "Bash", hooks: [{type: "command", command: "my-own-hook"}]}]' \
  "$T/.codex/hooks.json" > "$T/hooks.tmp" && mv "$T/hooks.tmp" "$T/.codex/hooks.json"
check "v5 own hook: update succeeds" update_from "$TMPROOT/fw-history" "$T"
check "v5 own hook: generated PreToolUse gates are in force" gates_in_force "$T"
check "v5 own hook: the own entry is kept" grep -rq my-own-hook "$T/.codex/apexyard-kept"
check "v5 own hook: output names it" grep -q '^KEPT: .codex/hooks.json ' "$T/out"

echo "== History supplies data, never code"
R=$(build_root nocode)
mkdir -p "$R/bin"
printf '#!/usr/bin/env bash\ntouch "%s/history-code-ran"\n' "$TMPROOT" > "$R/bin/sync-codex-adapter.sh"
git -C "$R" add bin
git -C "$R" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm code
printf '%s\n' '{"adapter":"apexyard-codex","schema":1}' > "$R/.codex/apexyard-adapter.json"
printf '# status version two\n' > "$R/.claude/skills/status/SKILL.md"
check "nocode: reconcile succeeds" reconcile "$R"
check "nocode: no code from history ran" test ! -e "$TMPROOT/history-code-ran"
check "nocode: older skill is still identified" grep -q 'version two' "$R/.agents/skills/status/SKILL.md"

# A framework folder with no git, inside another repository.
OUTER=$(build_root outer)
INNER="$OUTER/inner"
mkdir -p "$INNER"
cp -R "$OUTER/.claude" "$INNER/"
bash "$SCRIPT" --root "$INNER" >/dev/null 2>&1
printf '%s\n' '{"adapter":"apexyard-codex","schema":1}' > "$INNER/.codex/apexyard-adapter.json"
printf '# status version two\n' > "$INNER/.claude/skills/status/SKILL.md"
check "nested: reconcile succeeds" reconcile "$INNER"
check "nested: the outer history is not read" grep -q '^YOURS: .agents/skills/status/SKILL.md' "$INNER/out"

echo "== A bad yours value and a stale one"
R=$(build_root badyours)
jq '.yours = 5' "$R/.codex/apexyard-adapter.json" > "$R/m" && mv "$R/m" "$R/.codex/apexyard-adapter.json"
check "yours: a number does not stop the script" reconcile "$R"
check "yours: output says so" grep -q '^WARNING: "yours"' "$R/out"
jq '.yours = [".codex/hooks.json"]' "$R/.codex/apexyard-adapter.json" > "$R/m" && mv "$R/m" "$R/.codex/apexyard-adapter.json"
printf '{}\n' > "$R/.codex/hooks.json"
check "yours: reconcile succeeds" reconcile "$R"
check "yours: hooks.json is never held" jq -e .hooks "$R/.codex/hooks.json"
check "kept folder is ignored by git" git -C "$ROOT" check-ignore -q .codex/apexyard-kept/x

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
