#!/usr/bin/env bash
# Exercise the real update pipeline against local release fixtures.
set -euo pipefail
root=${UPDATE_SOURCE_ROOT:-$(cd "$(dirname "$0")/../../../.." && pwd)}
entry=$root/.claude/skills/update/scripts/update.sh
sb=$(mktemp -d)
trap 'rm -rf "$sb"' EXIT
unset CLAUDE_CODE_SESSION_ID APEXYARD_SESSION_ID APEXYARD_UPDATE_ROOT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid
up=$sb/upstream
mkdir -p "$up/.claude/migrations" "$up/.claude/hooks" "$up/bin"
git -C "$up" init -q -b main
cp "$root/.claude/ownership-manifest.yaml" "$up/.claude/"
printf 'base\n' > "$up/bin/content"
printf 'adopter\n' > "$up/onboarding.yaml"
printf '#!/bin/bash\necho base\n' > "$up/.claude/hooks/example.sh"
cat > "$up/.claude/settings.json" <<'JSON'
{
  "permissions": {"allow": []},
  "extra": {},
  "hooks": {}
}
JSON
printf 'v1.0.0\n' > "$up/.claude/framework-version"
printf '/.claude/session/\n' > "$up/.gitignore"
git -C "$up" add -- .claude bin onboarding.yaml .gitignore
git -C "$up" commit -qm base
git -C "$up" tag v1.0.0
cat > "$up/.claude/migrations/v1.0.0-to-v1.1.0.sh" <<'MIG'
#!/usr/bin/env bash
printf 'first\n' >> migration.log
MIG
git -C "$up" add -- .claude/migrations
git -C "$up" commit -qm stable
git -C "$up" tag v1.1.0
git -C "$up" switch -qc candidate
printf 'candidate one\n' > "$up/bin/content"
printf '#!/bin/bash\necho candidate\n' > "$up/.claude/hooks/example.sh"
python3 - "$up/.claude/settings.json" <<'PY'
import sys
p=sys.argv[1]
s=open(p).read().replace('"hooks": {}', '"hooks": {"PreToolUse": ["example.sh"]}')
open(p,'w').write(s)
PY
cat > "$up/.claude/migrations/v1.1.0-to-v1.2.0.sh" <<'MIG'
#!/usr/bin/env bash
printf 'last-one\n' >> migration.log
MIG
git -C "$up" add -- bin/content .claude
git -C "$up" commit -qm candidate-one
git -C "$up" tag v1.2.0-rc.1
printf 'candidate two\n' > "$up/bin/content"
cat > "$up/.claude/migrations/v1.1.0-to-v1.2.0.sh" <<'MIG'
#!/usr/bin/env bash
printf 'last-two\n' >> migration.log
MIG
git -C "$up" add -- bin/content .claude/migrations
git -C "$up" commit -qm candidate-two
git -C "$up" tag v1.2.0-rc.2
# The next candidate changes no migration.
printf 'candidate three\n' > "$up/bin/content"
git -C "$up" add -- bin/content
git -C "$up" commit -qm candidate-three
git -C "$up" tag v1.2.0-rc.3
cat > "$up/.claude/migrations/v1.1.0-to-v1.2.0.sh" <<'MIG'
#!/usr/bin/env bash
printf 'failed\n' >> migration.log
exit 1
MIG
git -C "$up" add -- .claude/migrations
git -C "$up" commit -qm failed-migration-fixture
git -C "$up" tag v1.2.0-rc.4
# A withdrawn candidate can have a core version absent from the next chain.
rm "$up/.claude/migrations/v1.1.0-to-v1.2.0.sh"
cat > "$up/.claude/migrations/v1.1.0-to-v1.3.0.sh" <<'MIG'
#!/usr/bin/env bash
printf 'next-core\n' >> migration.log
MIG
git -C "$up" add -- .claude/migrations
git -C "$up" commit -qm next-core-fixture
git -C "$up" tag v1.3.0-rc.1
fixture() {
  local name=$1 version=$2
  repo=$sb/$name
  git clone -q --branch "$version" "$up" "$repo" 2>/dev/null
  git -C "$repo" switch -qc main
  git -C "$repo" remote add upstream "$up"
  git -C "$repo" remote set-head origin main
  printf '%s\n' "$version" > "$repo/.claude/framework-version"
  printf 'local owner\n' > "$repo/onboarding.yaml"
  python3 - "$repo/.claude/settings.json" <<'PY'
import sys
p=sys.argv[1]
s=open(p).read().replace('"allow": []', '"allow": ["Read"]')
open(p,'w').write(s)
PY
  git -C "$repo" add -- .claude/framework-version .claude/settings.json onboarding.yaml
  git -C "$repo" commit -qm adopter
}
run_update() {
  # Security confirmation is separate from the general prompt default.
  (cd "$repo" && bash "$entry" --to "$1" --yes --confirm-security --skip-adapter-sync) > "$sb/update.log" 2>&1 || {
    cat "$sb/update.log"; return 1;
  }
}
check_target() {
  local tag=$1
  [ "$(cat "$repo/.claude/framework-version")" = "$tag" ]
  git -C "$up" show "$tag:bin/content" > "$sb/expected"
  cmp "$sb/expected" "$repo/bin/content"
  git -C "$up" show "$tag:.claude/hooks/example.sh" > "$sb/expected"
  cmp "$sb/expected" "$repo/.claude/hooks/example.sh"
  jq -e '.permissions.allow == ["Read"] and .hooks.PreToolUse == ["example.sh"]' "$repo/.claude/settings.json" >/dev/null
  [ "$(cat "$repo/onboarding.yaml")" = 'local owner' ]
}
fixture plain v1.0.0
(cd "$repo" && bash "$entry" --yes --confirm-security --skip-adapter-sync) > "$sb/plain.log" 2>&1 || {
  cat "$sb/plain.log"; exit 1;
}
[ "$(cat "$repo/.claude/framework-version")" = v1.1.0 ]
[ "$(cat "$repo/bin/content")" = base ]
[ "$(cat "$repo/migration.log")" = first ]
echo 'PASS: default stable update runs the stable migration and writes its anchor'
fixture preview v1.1.0
before=$(git -C "$repo" rev-parse HEAD)
(cd "$repo" && bash "$entry" --to v1.2.0-rc.1 --plan) > "$sb/plan.log" 2>&1
[ -z "$(git -C "$repo" status --porcelain)" ]
(cd "$repo" && bash "$entry" --to v1.2.0-rc.1 --dry-run --skip-adapter-sync) > "$sb/dry.log" 2>&1
grep -q v1.1.0-to-v1.2.0 "$sb/dry.log"
[ "$(git -C "$repo" rev-parse HEAD)" = "$before" ]
[ ! -e "$repo/migration.log" ]
[ -z "$(git -C "$repo" status --porcelain)" ]
echo 'PASS: candidate plan and dry run leave files, branch, and migrations unchanged'
fixture stable v1.1.0
# --yes must never supply security approval.
if (cd "$repo" && bash "$entry" --to v1.2.0-rc.1 --yes --skip-adapter-sync) > "$sb/security.log" 2>&1; then
  echo 'FAIL: security edits accepted without confirmation'; exit 1
else
  rc=$?
  [ "$rc" = 3 ] || { cat "$sb/security.log"; exit 1; }
fi
[ "$(cat "$repo/bin/content")" = base ]
# A blocked apply must leave the default branch available for retry.
run_update v1.2.0-rc.1
check_target v1.2.0-rc.1
[ "$(cat "$repo/migration.log")" = last-one ]
echo 'PASS: stable to RC: files, settings, hooks, migration, anchor'
fixture older v1.0.0
run_update v1.2.0-rc.1
check_target v1.2.0-rc.1
[ "$(cat "$repo/migration.log")" = "$(printf 'first\nlast-one')" ]
# Commit the operator-owned migration results for a second normal update.
git -C "$repo" add -- migration.log .claude/migration-state.tsv .claude/framework-version
git -C "$repo" diff --cached --quiet || git -C "$repo" commit -qm results
git -C "$repo" branch -f main HEAD
git -C "$repo" switch -q main
run_update v1.2.0-rc.2
check_target v1.2.0-rc.2
[ "$(cat "$repo/migration.log")" = "$(printf 'first\nlast-one\nlast-two')" ]
echo 'PASS: older stable to RC in order; changed RC migration repeats once'
git -C "$repo" add -- migration.log .claude/migration-state.tsv .claude/framework-version
git -C "$repo" diff --cached --quiet || git -C "$repo" commit -qm results
git -C "$repo" branch -f main HEAD
git -C "$repo" switch -q main
run_update v1.2.0-rc.3
check_target v1.2.0-rc.3
[ "$(cat "$repo/migration.log")" = "$(printf 'first\nlast-one\nlast-two')" ]
echo 'PASS: unchanged RC migration does not repeat'
fixture legacy v1.2.0-rc.1
run_update v1.2.0-rc.2
[ "$(cat "$repo/migration.log")" = last-two ]
echo 'PASS: candidate without migration state detects changed script'
fixture withdrawn v1.2.0-rc.1
run_update v1.3.0-rc.1
[ "$(cat "$repo/migration.log")" = next-core ]
[ "$(cat "$repo/.claude/framework-version")" = v1.3.0-rc.1 ]
echo 'PASS: withdrawn candidate resolves its base from the anchor tree'
fixture failure v1.1.0
run_update v1.2.0-rc.2
git -C "$repo" add -- migration.log .claude/migration-state.tsv .claude/framework-version
git -C "$repo" commit -qm results
cp "$repo/.claude/migration-state.tsv" "$sb/state.before"
git -C "$repo" branch -f main HEAD
git -C "$repo" switch -q main
if run_update v1.2.0-rc.4; then echo 'FAIL: migration failure was ignored'; exit 1; fi
cmp "$sb/state.before" "$repo/.claude/migration-state.tsv"
echo 'PASS: failed migration does not replace its successful hash'
fixture default v1.1.0
# Put candidates on main as a hostile input. A plain run must still select stable.
git -C "$up" branch -f main candidate
(cd "$repo" && bash "$entry" --yes --skip-adapter-sync) > "$sb/default.log" 2>&1 || {
  cat "$sb/default.log"; exit 1;
}
[ "$(cat "$repo/bin/content")" = base ]
[ "$(cat "$repo/.claude/framework-version")" = v1.1.0 ]
echo 'PASS: default update never selects an RC'
