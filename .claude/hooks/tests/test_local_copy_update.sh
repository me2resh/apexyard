#!/usr/bin/env bash
# Exercise the actual file engine on a shallow local copy.
# shellcheck disable=SC1091,SC2154,SC2016
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
source "$(dirname "${BASH_SOURCE[0]:-$0}")/test_local_copy_init.sh"
init_copy
copy="$sb/new/apexyard"; portfolio="$sb/new/apexyard-portfolio"
printf 'first\nsecond\nupstream\n' > "$sb/framework/.claude/skills/update/local-copy-test.txt"
git -C "$sb/framework" add -- .claude/skills/update/local-copy-test.txt
git -C "$sb/framework" -c core.hooksPath=/dev/null commit -qm next
git -C "$sb/framework" tag v6.1.1
git -C "$sb/framework" push -q "$APEXYARD_FRAMEWORK_URL" refs/tags/v6.1.1
printf 'local\nsecond\nthird\n' > "$copy/.claude/skills/update/local-copy-test.txt"
mkdir -p "$copy/.claude/memory" "$copy/.claude/session" "$portfolio/custom-skills/acme"
echo session > "$copy/.claude/session/keep"
echo memory > "$copy/.claude/memory/MEMORY.md"
echo state > "$copy/.claude/migration-state.tsv"
echo '# Acme' > "$portfolio/custom-skills/acme/SKILL.md"
ln -s "$portfolio/custom-skills/acme" "$copy/.claude/skills/acme"
printf 'agents:\n  code-reviewer:\n    model: opus\n' > "$portfolio/agent-routing.yaml"
sed 's/^model:.*/model: opus/' "$copy/.claude/agents/code-reviewer.md" > "$sb/agent"
cp "$sb/agent" "$copy/.claude/agents/code-reviewer.md"
# SessionStart reapplies the routed model; an agent's own local body edit stays.
printf '\nLocal reviewer instruction.\n' >> "$copy/.claude/agents/code-reviewer.md"
for file in .claude/project-config.json .claude/settings.local.json .claude/session/keep .claude/memory/MEMORY.md .claude/migration-state.tsv; do cksum "$copy/$file"; done > "$sb/before"
run_update() { APEXYARD_UPDATE_ROOT="$copy" bash "$root/bin/apexyard-copy-update.sh" "$@" > "$sb/update.out" 2>&1; }
check 'update succeeds' run_update --to v6.1.1
for file in .claude/project-config.json .claude/settings.local.json .claude/session/keep .claude/memory/MEMORY.md .claude/migration-state.tsv; do cksum "$copy/$file"; done > "$sb/after"
check 'per-machine bytes unchanged' cmp "$sb/before" "$sb/after"
check 'link stays' test -L "$copy/.claude/skills/acme"
check 'local skill edit survives' grep -q '^local$' "$copy/.claude/skills/update/local-copy-test.txt"
check 'upstream edit applied' grep -q '^upstream$' "$copy/.claude/skills/update/local-copy-test.txt"
check 'agent edit survives' grep -q 'Local reviewer instruction' "$copy/.claude/agents/code-reviewer.md"
check 'routed agent line survives' grep -q '^model: opus$' "$copy/.claude/agents/code-reviewer.md"
check 'routing source unchanged' grep -q 'model: opus' "$portfolio/agent-routing.yaml"
check 'HEAD target' test "$(git -C "$copy" rev-parse HEAD)" = "$(git -C "$sb/framework" rev-parse v6.1.1)"
check 'pin updated' grep -q 'framework_version: v6.1.1' "$portfolio/apexyard-portfolio.yaml"
check 'pin not committed' test "$(git -C "$portfolio" show HEAD:apexyard-portfolio.yaml | tail -1)" = 'framework_version: v6.1.0'
rm "$portfolio/apexyard-portfolio.yaml"
check 'no pin succeeds' run_update
check 'no pin keeps HEAD' test "$(cat "$copy/.claude/framework-version")" = v6.1.1
check 'no pin offers latest' grep -q 'Latest release: v6.1.1.*apexyard update --latest' "$sb/update.out"
check 'latest creates pin' run_update --latest
check 'created marker' test -f "$portfolio/apexyard-portfolio.yaml"
rc=0; run_update --to v6.0.1 || rc=$?
check 'low target refused' test "$rc" = 2
git -C "$copy" remote add origin "$APEXYARD_FRAMEWORK_URL"
rc=0; run_update || rc=$?
check 'remote refused' test "$rc" = 2
check 'remove advice' grep -q 'git remote remove origin' "$sb/update.out"
check 'no add advice' test "$(grep -c 'git remote add' "$sb/update.out" || true)" = 0
git -C "$copy" remote remove origin
# Gate edits still require the file engine's explicit security confirmation.
printf '\n# Local gate edit.\n' >> "$copy/.claude/hooks/require-active-ticket.sh"
before=$(git -C "$copy" rev-parse HEAD)
rc=0; run_update --to v6.1.1 < /dev/null || rc=$?
check 'security confirmation exit' test "$rc" = 3
check 'security refusal keeps HEAD' test "$(git -C "$copy" rev-parse HEAD)" = "$before"
git -C "$copy" show HEAD:.claude/hooks/require-active-ticket.sh > "$sb/gate"
cp "$sb/gate" "$copy/.claude/hooks/require-active-ticket.sh"
# Change the same line on both sides to force an engine conflict.
printf 'conflicting\nsecond\nupstream\n' > "$sb/framework/.claude/skills/update/local-copy-test.txt"
git -C "$sb/framework" add -- .claude/skills/update/local-copy-test.txt
git -C "$sb/framework" -c core.hooksPath=/dev/null commit -qm conflict
git -C "$sb/framework" tag v6.1.2
git -C "$sb/framework" push -q "$APEXYARD_FRAMEWORK_URL" refs/tags/v6.1.2
before=$(git -C "$copy" rev-parse HEAD)
rc=0; run_update --to v6.1.2 || rc=$?
check 'conflict exit' test "$rc" = 1
check 'conflict keeps HEAD' test "$(git -C "$copy" rev-parse HEAD)" = "$before"
check 'conflict keeps pin' grep -q 'framework_version: v6.1.1' "$portfolio/apexyard-portfolio.yaml"
# The remote advances; the working tree pin stays behind.
printf 'schema: 1\nframework_version: v6.1.2\n' > "$sb/marker"
cp "$sb/marker" "$portfolio/apexyard-portfolio.yaml"
git -C "$portfolio" add -- apexyard-portfolio.yaml
git -C "$portfolio" commit -qm pin
git -C "$portfolio" push -q origin main
printf 'schema: 1\nframework_version: v6.1.1\n' > "$portfolio/apexyard-portfolio.yaml"
check 'stale pin succeeds' run_update
check 'behind remote warning' grep -q 'behind or differs from the remote default branch (v6.1.2)' "$sb/update.out"
# Both public entry points use the same local-copy runner.
check 'skill handoff' env APEXYARD_UPDATE_ROOT="$copy" bash "$root/.claude/skills/update/scripts/update.sh" --help > "$sb/handoff.out" 2>&1
check 'skill local usage' grep -q -- '--latest' "$sb/handoff.out"
check 'CLI selects saved copy from portfolio' bash -c 'cd "$1"; bash "$2/bin/apexyard" update --help' _ "$portfolio" "$root" > "$sb/cli.out" 2>&1
check 'CLI local usage' grep -q -- '--latest' "$sb/cli.out"
mkdir -p "$sb/framework/.claude/migrations"
echo '# Future migration.' > "$sb/framework/.claude/migrations/v6.1.2-to-v6.2.0.sh"
git -C "$sb/framework" add -- .claude/migrations/v6.1.2-to-v6.2.0.sh
git -C "$sb/framework" -c core.hooksPath=/dev/null commit -qm migration
git -C "$sb/framework" tag v6.2.0
git -C "$sb/framework" push -q "$APEXYARD_FRAMEWORK_URL" refs/tags/v6.2.0
rc=0; run_update --to v6.2.0 || rc=$?
check 'migration refuses' test "$rc" = 2
check 'migration keeps HEAD' test "$(git -C "$copy" rev-parse HEAD)" = "$before"
check 'migration is named' grep -q 'cannot run migration .claude/migrations/v6.1.2-to-v6.2.0.sh' "$sb/update.out"
# publish_script PAIR SOURCE TAG: publish a release with this migration script.
publish_script() {
  cp "$2" "$sb/framework/.claude/migrations/$1.sh"
  git -C "$sb/framework" add -- .claude/migrations .claude/skills/update/local-copy-test.txt
  git -C "$sb/framework" -c core.hooksPath=/dev/null commit -qm "migration $3"
  git -C "$sb/framework" tag "$3"
  git -C "$sb/framework" push -q "$APEXYARD_FRAMEWORK_URL" "refs/tags/$3"
}
no_op="$root/.claude/migrations/v6.1.0-to-v6.2.0.sh"
# A no-op script after a real one does not hide the real one.
publish_script v6.2.0-to-v6.2.1 "$no_op" v6.2.1
rc=0; run_update --to v6.2.1 || rc=$?
check 'a no-op script does not hide a real one' test "$rc" = 2
check 'the real one is named' grep -q 'cannot run migration .claude/migrations/v6.1.2-to-v6.2.0.sh' "$sb/update.out"
# Only the exact line counts.
echo '# migration-kind: no-op, but not for all' > "$sb/near"
publish_script v6.1.2-to-v6.2.0 "$sb/near" v6.2.2
rc=0; run_update --to v6.2.2 || rc=$?
check 'a near match refuses' test "$rc" = 2
check 'refusals keep HEAD' test "$(git -C "$copy" rev-parse HEAD)" = "$before"
# The shipped no-op script lets the update pass, forward and back.
printf 'first\nsecond\nupstream\n' > "$sb/framework/.claude/skills/update/local-copy-test.txt"
publish_script v6.1.2-to-v6.2.0 "$no_op" v6.2.3
check 'no-op scripts pass' run_update --to v6.2.3
check 'no-op update moves HEAD' test "$(git -C "$copy" rev-parse HEAD)" = "$(git -C "$sb/framework" rev-parse v6.2.3)"
check 'no-op update writes the pin' grep -q 'framework_version: v6.2.3' "$portfolio/apexyard-portfolio.yaml"
check 'no-op scripts pass on the way back' run_update --to v6.1.1
check 'the way back moves HEAD' test "$(git -C "$copy" rev-parse HEAD)" = "$before"
finish
