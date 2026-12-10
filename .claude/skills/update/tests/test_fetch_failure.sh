#!/usr/bin/env bash
# update.sh --check must show git's error and a hint when the upstream fetch fails.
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
mkdir -p "$up/.claude"
git -C "$up" init -q -b main
cp "$root/.claude/ownership-manifest.yaml" "$up/.claude/"
printf 'v1.0.0\n' > "$up/.claude/framework-version"
git -C "$up" add -- .claude
git -C "$up" commit -qm base
git -C "$up" tag v1.0.0
repo=$sb/repo
git clone -q "$up" "$repo" 2>/dev/null
git -C "$repo" remote add upstream "$up"
git -C "$repo" remote set-head origin main

# (b) A clean fetch keeps the quiet output.
ok=0
(cd "$repo" && bash "$entry" --check) > "$sb/ok.log" 2>&1 || ok=$?
if grep -q 'update: .* failed' "$sb/ok.log" || grep -q 'From ' "$sb/ok.log"; then
  cat "$sb/ok.log"; echo 'FAIL: clean fetch printed fetch output'; exit 1
fi
echo "PASS: clean fetch prints no fetch output (exit $ok)"

# (a) A clashing tag: same name, different commit.
git -C "$up" commit -q --allow-empty -m next
git -C "$up" tag -f v1.0.0 >/dev/null
rc=0
(cd "$repo" && bash "$entry" --check) > "$sb/bad.log" 2>&1 || rc=$?
[ "$rc" -ne 0 ] || { cat "$sb/bad.log"; echo 'FAIL: exit 0 on clashing tag'; exit 1; }
grep -q 'would clobber existing tag' "$sb/bad.log" || { cat "$sb/bad.log"; echo 'FAIL: no git error'; exit 1; }
grep -q 'update: git fetch upstream --tags failed: local tags clash with upstream tags: v1.0.0' "$sb/bad.log" || { cat "$sb/bad.log"; echo 'FAIL: no clash line'; exit 1; }
grep -q 'git ls-remote --tags upstream' "$sb/bad.log" || { cat "$sb/bad.log"; echo 'FAIL: no next step'; exit 1; }
if grep -Eq -- '--force|fetch.* -f' "$sb/bad.log"; then echo 'FAIL: hint suggests a forced fetch'; exit 1; fi
echo "PASS: clashing tag prints git error, hint, and exits non-zero (exit $rc)"
