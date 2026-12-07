#!/usr/bin/env bash
# Exercise consent, early safety checks, and conflict continuation.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../../.." && pwd)
entry=$root/.claude/skills/update/scripts/update.sh
sb=$(mktemp -d)
trap 'rm -rf "$sb"' EXIT
unset CLAUDE_CODE_SESSION_ID APEXYARD_SESSION_ID APEXYARD_UPDATE_ROOT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid
up=$sb/up
mkdir -p "$up/.claude/migrations" "$up/.claude/hooks" "$up/bin"
git -C "$up" init -qb main
cp "$root/.claude/ownership-manifest.yaml" "$up/.claude/"
echo v1.0.0 > "$up/.claude/framework-version"
echo base > "$up/bin/content"
cat > "$up/.gitignore" <<'IGNORE'
/.claude/project-config.json
/workspace/*
/projects/
IGNORE
cat > "$up/.claude/hooks/_lib-read-config.sh" <<'LIB'
# Fixture configuration comes from project-config.json.
LIB
cat > "$up/.claude/hooks/_lib-portfolio-paths.sh" <<'LIB'
portfolio_is_v2() { [ -f .apexyard-fork ]; }
portfolio_clear_cache() { :; }
portfolio_validate() { return 0; }
portfolio_projects_dir() { echo "$OPS_ROOT/projects"; }
LIB
cat > "$up/.claude/hooks/_lib-detect-deprecated-config.sh" <<'LIB'
detect_deprecated_config_keys() { jq -r 'select(.old != null) | "old"' .claude/project-config.json 2>/dev/null || true; }
show_deprecated_config_keys() { jq '.old' .claude/project-config.json; }
remove_deprecated_config_keys() { jq 'del(.old)' .claude/project-config.json > .claude/config.tmp && mv .claude/config.tmp .claude/project-config.json; }
LIB
git -C "$up" add -- .claude bin .gitignore
git -C "$up" commit -qm base
git -C "$up" tag v1.0.0
cat > "$up/.claude/migrations/v1.0.0-to-v1.1.0.sh" <<'MIG'
#!/usr/bin/env bash
echo migrated >> migration.log
MIG
for script in sync-codex-adapter sync-opencode-commands manage-portfolio-adapters record-origin-verified-public; do
  printf '#!/usr/bin/env bash\necho %s >> remaining.log\n' "$script" > "$up/bin/$script.sh"
done
echo upstream > "$up/bin/content"
git -C "$up" add -- .claude bin
git -C "$up" commit -qm release
git -C "$up" tag v1.1.0
git -C "$up" tag v01.0.0
fixture() {
  repo=$sb/$1
  git clone -q "$up" "$repo"
  git -C "$repo" switch -qc start v1.0.0
  git -C "$repo" branch -f main v1.0.0
  git -C "$repo" switch -q main
  git -C "$repo" remote add upstream "$up"
  git -C "$repo" fetch -q upstream
}
run() {
  set +e
  (cd "$repo" && bash "$entry" --offline "$@" </dev/null) > "$sb/log" 2>&1
  rc=$?
  set -e
}
expect() { [ "$rc" = "$1" ] || { cat "$sb/log"; echo "expected $1, got $rc"; exit 1; }; }
if [ "${UPDATE_FIXTURE_ONLY:-0}" = 1 ]; then return 0; fi
fixture consent
before=$(git -C "$repo" rev-parse HEAD)
run
expect 20
grep -q '^DECISION proceed ' "$sb/log"
[ -z "$(git -C "$repo" status --porcelain)" ]
[ "$(git -C "$repo" rev-parse HEAD)" = "$before" ]
[ "$(git -C "$repo" branch --show-current)" = main ]
plan_line=$(awk '/updated.*bin\/content/{print NR; exit}' "$sb/log")
decision_line=$(awk '/^DECISION proceed /{print NR}' "$sb/log")
[ "$plan_line" -lt "$decision_line" ]
grep -q 'Ignoring malformed tag: v01.0.0' "$sb/log"
echo 'PASS: non-terminal consent exits 20, prints plan first, and writes nothing'
run --proceed=no --skip-adapter-sync
expect 0
run --proceed
expect 20
grep -q '^DECISION ticket ' "$sb/log"
[ "$(git -C "$repo" branch --show-current)" = main ]
run --proceed --ticket=none --migration v1.0.0-to-v1.1.0=skip --skip-adapter-sync
expect 0
[ ! -e "$repo/migration.log" ]
[ "$(cat "$repo/.claude/framework-version")" = v1.1.0 ]
grep -q 'AskUserQuestion' "$root/.claude/skills/update/SKILL.md"
grep -q 'true merge commit' "$root/.claude/skills/update/operator-guidance.md"
grep -q 'Do not squash or rebase a sync PR' "$root/.claude/skills/update/operator-guidance.md"
echo 'PASS: explicit proceed, ticket prompt, migration skip flags, and sync merge guidance'
fixture migration
run --proceed --ticket=none
expect 20
grep -q '^DECISION migration:v1.0.0-to-v1.1.0 ' "$sb/log"
run --continue --migration v1.0.0-to-v1.1.0=run
expect 0
[ "$(cat "$repo/migration.log")" = migrated ]
grep -q sync-codex "$repo/remaining.log"
grep -q record-origin "$repo/remaining.log"
echo 'PASS: migration decision resumes and runs remaining steps'
fixture conflict
mkdir -p "$repo/projects/demo/.topology" "$repo/projects/demo/handbooks" "$repo/topologies/test/handbooks"
echo test > "$repo/projects/demo/.topology/name"
echo 1 > "$repo/projects/demo/.topology/VERSION"
echo 2 > "$repo/topologies/test/VERSION"
echo new > "$repo/topologies/test/handbooks/example.md"
echo old > "$repo/projects/demo/handbooks/example.md"
git -C "$repo" add -- topologies
echo local > "$repo/bin/content"
git -C "$repo" add -- bin/content
git -C "$repo" commit -qm local
run --git-merge --proceed --strategy=merge --ticket=none
expect 1
grep -q 'update.sh --continue' "$sb/log"
[ -f "$repo/.git/apexyard-update-state" ]
run --continue
expect 1
grep -q 'Resolve and commit' "$sb/log"
echo resolved > "$repo/bin/content"
git -C "$repo" add -- bin/content
git -C "$repo" commit -qm resolved
run --continue --migration v1.0.0-to-v1.1.0=run --topology demo=y --topology-file demo/handbooks/example.md=y
expect 0
[ "$(cat "$repo/projects/demo/.topology/VERSION")" = 2 ]
[ "$(cat "$repo/projects/demo/handbooks/example.md")" = new ]
[ "$(cat "$repo/migration.log")" = migrated ]
[ "$(cat "$repo/.claude/framework-version")" = v1.1.0 ]
grep -q sync-codex "$repo/remaining.log"
grep -q manage-portfolio "$repo/remaining.log"
grep -q record-origin "$repo/remaining.log"
[ ! -e "$repo/.git/apexyard-update-state" ]
echo 'PASS: resolved history conflict continues migrations, anchor, adapters, and origin proof'
fixture history-plan
run --git-merge
expect 20
grep -q '^DECISION proceed ' "$sb/log"
plan_line=$(awk '/updated.*bin\/content/{print NR; exit}' "$sb/log")
decision_line=$(awk '/^DECISION proceed /{print NR}' "$sb/log")
[ "$plan_line" -lt "$decision_line" ]
fixture agent-yes
set +e
# CI runners set CI=true, and the script allows --yes in CI. Clear it here so
# this case checks the agent path.
(cd "$repo" && CI= APEXYARD_SESSION_ID=review-fixture bash "$entry" --yes </dev/null) > "$sb/log" 2>&1
rc=$?
set -e
expect 2
grep -q 'agent path requires explicit decision flags' "$sb/log"
[ -z "$(git -C "$repo" status --porcelain)" ]
echo 'PASS: history mode previews files before consent and agent --yes is refused'
fixture downgrade
echo v1.1.0 > "$repo/.claude/framework-version"
git -C "$repo" add -- .claude/framework-version
git -C "$repo" commit -qm anchor
before=$(git -C "$repo" rev-parse HEAD)
run --to v1.0.0 --yes
expect 2
grep -q 'anchor v1.1.0.*target v1.0.0' "$sb/log"
[ "$(git -C "$repo" rev-parse HEAD)" = "$before" ]
[ -z "$(git -C "$repo" status --porcelain)" ]
echo 'PASS: downgrade refuses before writes'
fixture choices
run --proceed --ticket=2256 --migration v1.0.0-to-v1.1.0=show --decision migration-confirm:v1.0.0-to-v1.1.0=skip --skip-adapter-sync
expect 0
[ ! -e "$repo/migration.log" ]
[ "$(git -C "$repo" branch --show-current)" = 'chore/#2256-sync-upstream-apexyard' ]
fixture skipall
run --proceed --ticket=none --migration v1.0.0-to-v1.1.0=skip-all --skip-adapter-sync
expect 0
[ ! -e "$repo/migration.log" ]
fixture deprecated
echo '{"old": 1}' > "$repo/.claude/project-config.json"
run --proceed --ticket=none --deprecated=s
expect 20
grep -q '^DECISION deprecated-confirm ' "$sb/log"
run --continue --deprecated=s --decision deprecated-confirm=y --migration v1.0.0-to-v1.1.0=run
expect 0
jq -e '.old == null' "$repo/.claude/project-config.json" >/dev/null
jq -e '.old == 1' "$repo/.claude/project-config.json.bak" >/dev/null
fixture history
rm "$repo/.claude/framework-version"
git -C "$repo" add -- .claude/framework-version
git -C "$repo" commit -qm unknown-anchor
before=$(git -C "$repo" rev-parse HEAD)
run --plan
expect 0
[ "$(git -C "$repo" rev-parse HEAD)" = "$before" ]
run --history-merge=y
expect 20
grep -q '^DECISION base-version v1.0.0,v1.1.0,skip,abort v1.0.0$' "$sb/log"
run --history-merge=y --base-version=abort
expect 1
[ "$(git -C "$repo" branch --show-current)" = main ]
run --proceed --history-merge=y --base-version=v1.0.0 --strategy=rebase --ticket=none --migration v1.0.0-to-v1.1.0=run
expect 0
[ "$(cat "$repo/migration.log")" = migrated ]
echo 'PASS: ticket number, show, confirmation, skip-all, config cleanup, base version, history fallback, and rebase flags'
fixture topology
mkdir -p "$repo/projects/demo/.topology" "$repo/topologies/test/handbooks" "$repo/projects/demo/handbooks"
echo test > "$repo/projects/demo/.topology/name"
echo 1 > "$repo/projects/demo/.topology/VERSION"
echo 2 > "$repo/topologies/test/VERSION"
echo framework > "$repo/topologies/test/handbooks/example.md"
echo adopter > "$repo/projects/demo/handbooks/example.md"
git -C "$repo" add -- topologies
git -C "$repo" commit -qm topology
run --proceed --ticket=none --migration v1.0.0-to-v1.1.0=run --topology demo=y --topology-file demo/handbooks/example.md=d
expect 20
grep -q '^DECISION topology-confirm:demo/handbooks/example.md ' "$sb/log"
run --continue --topology demo=y --topology-file demo/handbooks/example.md=d --decision topology-confirm:demo/handbooks/example.md=y
expect 0
[ "$(cat "$repo/projects/demo/handbooks/example.md")" = framework ]
[ "$(cat "$repo/projects/demo/.topology/VERSION")" = 2 ]
echo 'PASS: topology project, file, diff, and confirmation flags'
# A tagged release without its chain must fail before consent or commit.
git -C "$up" rm -q .claude/migrations/v1.0.0-to-v1.1.0.sh
git -C "$up" commit -qm missing-link
git -C "$up" tag v1.2.0
fixture missing
before=$(git -C "$repo" rev-parse HEAD)
run --yes
expect 2
grep -q 'No complete migration chain' "$sb/log"
[ "$(git -C "$repo" rev-parse HEAD)" = "$before" ]
[ -z "$(git -C "$repo" status --porcelain)" ]
echo 'PASS: missing chain stops before files commit'
