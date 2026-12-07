#!/usr/bin/env bash
# Run the shipped updater against split-portfolio fixtures.
# shellcheck disable=SC2154
set -euo pipefail
export UPDATE_FIXTURE_ONLY=1
# Fixture variables and helpers come from the sourced test.
# shellcheck disable=SC1091,SC2154
source "$(dirname "$0")/test_review_regressions.sh"
setup_split() {
  fixture "$1"
  mkdir -p "$sb/private-$1" "$repo/workspace/demo"
  git -C "$sb/private-$1" init -qb main
  echo clone > "$repo/workspace/demo/content"
  echo snapshot > "$repo/onboarding.yaml"
  echo '' > "$repo/workspace/README.md"
  git -C "$repo" add -- onboarding.yaml
  git -C "$repo" add -f -- workspace/README.md
  git -C "$repo" commit -qm adopter
  printf '{"portfolio":{"registry":"%s/apexyard.projects.yaml"}}\n' "$sb/private-$1" > "$repo/.claude/project-config.json"
}
setup_split yesguard
run --yes
expect 20
grep -q '^DECISION workspace-move yes,no yes$' "$sb/log"
[ -e "$repo/workspace/demo/content" ]
[ ! -e "$sb/private-yesguard/onboarding.yaml" ]
run --continue --yes --workspace-move=no
expect 0
[ -e "$repo/workspace/demo/content" ]
[ -e "$sb/private-yesguard/onboarding.yaml" ]
[ -f "$repo/.apexyard-fork" ]
[ -z "$(git -C "$repo" ls-files onboarding.yaml)" ]
echo 'PASS: --yes requires explicit workspace choice before split writes'
setup_split move
run --proceed --ticket=none --split-portfolio=Y --onboarding-copy=n --workspace-move=yes --migration v1.0.0-to-v1.1.0=skip --skip-adapter-sync
expect 0
[ -e "$sb/private-move/workspace/demo/content" ]
[ ! -e "$sb/private-move/onboarding.yaml" ]
[ -e "$repo/workspace/README.md" ]
echo 'PASS: split, onboarding, and workspace flags run the shipped migration'
for choice in n dry-run; do
  setup_split "skip-$choice"
  run --proceed --ticket=none --split-portfolio="$choice" --migration v1.0.0-to-v1.1.0=skip --skip-adapter-sync
  expect 0
  [ ! -e "$repo/.apexyard-fork" ]
  [ -e "$repo/workspace/demo/content" ]
done
setup_split preview
before=$(git -C "$repo" rev-parse HEAD)
run --dry-run
expect 0
[ "$(git -C "$repo" rev-parse HEAD)" = "$before" ]
[ ! -e "$repo/.apexyard-fork" ]
echo 'PASS: decline, split preview, and global dry-run preserve split files'
for mode in single v2; do
  fixture "$mode"
  if [ "$mode" = v2 ]; then
    touch "$repo/.apexyard-fork"
    git -C "$repo" add -- .apexyard-fork
    git -C "$repo" commit -qm v2
  fi
  run --proceed --ticket=none --migration v1.0.0-to-v1.1.0=skip --skip-adapter-sync
  expect 0
  if grep -q '^DECISION split-portfolio ' "$sb/log"; then exit 1; fi
done
echo 'PASS: single-fork and v2 layouts need no split decision'
