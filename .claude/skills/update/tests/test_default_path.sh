#!/usr/bin/env bash
# Record the default file plan before and after extraction.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../../.." && pwd)
sb=$(mktemp -d)
trap 'rm -rf "$sb"' EXIT
unset CLAUDE_CODE_SESSION_ID APEXYARD_SESSION_ID APEXYARD_UPDATE_ROOT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
mkdir -p "$sb/repo/.claude" "$sb/repo/bin"
git -C "$sb/repo" init -q -b main
git -C "$sb/repo" config user.name Test
git -C "$sb/repo" config user.email test@example.invalid
cp "$root/.claude/ownership-manifest.yaml" "$sb/repo/.claude/"
printf 'old\n' > "$sb/repo/bin/example"
printf 'v1.0.0\n' > "$sb/repo/.claude/framework-version"
git -C "$sb/repo" add -- .claude bin
git -C "$sb/repo" commit -qm base
git -C "$sb/repo" tag v1.0.0
printf 'new\n' > "$sb/repo/bin/example"
git -C "$sb/repo" add -- bin/example
git -C "$sb/repo" commit -qm release
git -C "$sb/repo" tag v1.1.0
git clone -q --bare "$sb/repo" "$sb/upstream"
git -C "$sb/repo" remote add upstream "$sb/upstream"
git -C "$sb/repo" remote add origin "$sb/upstream"
git -C "$sb/repo" switch -q --detach v1.0.0
git -C "$sb/repo" branch -f main v1.0.0
git -C "$sb/repo" switch -q main
before=$(git -C "$sb/repo" rev-parse HEAD)
entry=${UPDATE_ENTRY:-$root/.claude/skills/update/scripts/update.sh}
if [ -f "$entry" ]; then
  (cd "$sb/repo" && bash "$entry" --plan) > "$sb/result"
else
  # Run the original step 2a with the original default target.
  git -C "$sb/repo" fetch -q upstream
  bash "$root/bin/update-files.sh" --plan --repo "$sb/repo" --target upstream/main > "$sb/result"
fi
cat > "$sb/expected" <<'OUT'
# Per-file update by owner class. This is the default. /update --git-merge runs the history merge instead.
# Nothing is written. Statuses: unchanged, updated, kept (yours), merged, conflict.
kept	adopter	.claude/framework-version
updated	framework	bin/example
plan: 1 unchanged, 1 updated, 1 kept, 0 merged, 0 conflict
OUT
# Use a literal tab in the expected record.
awk '{gsub(/\\t/, "\t"); print}' "$sb/expected" > "$sb/golden"
diff -u "$sb/golden" "$sb/result"
[ "$(git -C "$sb/repo" rev-parse HEAD)" = "$before" ]
[ "$(cat "$sb/repo/bin/example")" = old ]
[ "$(cat "$sb/repo/.claude/framework-version")" = v1.0.0 ]
[ -z "$(git -C "$sb/repo" status --porcelain)" ]
echo 'PASS: default plan result and repository state'
