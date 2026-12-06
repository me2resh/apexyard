#!/bin/bash
# Exercise the real v5.10.1 walker and fork with the new release link.
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
# The v6.0.0 migration row must sit inside the table: the line after the
# v5.10.1 row is the v6.0.0 row, with no blank line that ends the table.
next=$(awk 'f{print; exit} /^\| `v5\.10\.0-to-v5\.10\.1\.sh`/{f=1}' "$root/docs/upgrading.md")
case "$next" in
  '| `v5.10.1-to-v6.0.0.sh`'*) ;;
  *) echo "FAIL: docs/upgrading.md: the v6.0.0 migration row must follow the v5.10.1 row in the table" >&2; exit 1 ;;
esac
git -C "$root" rev-parse -q --verify refs/tags/v5.10.1 >/dev/null || { echo "FAIL: this test needs the v5.10.1 tag; run git fetch --tags" >&2; exit 1; }
git -C "$root" archive v5.10.1 | tar -x -C "$scratch"
mkdir -p "$scratch/.claude/migrations" "$scratch/.opencode" "$scratch/custom-skills/local"
cp "$root/.claude/migrations/v5.10.1-to-v6.0.0.sh" "$scratch/.claude/migrations/"
printf 'v5.10.1\n' > "$scratch/.claude/framework-version"
printf 'head-of-security: model\n' > "$scratch/agent-routing.yaml"
printf 'Use ux-designer.\n' > "$scratch/custom-skills/local/SKILL.md"
git -C "$scratch" init -q
# Index entries suffice. This fixture needs no commit or tag.
git -C "$scratch" add -f agent-routing.yaml custom-skills/local/SKILL.md
OPS_ROOT="$scratch"
export OPS_ROOT
# shellcheck disable=SC1090,SC1091
source "$scratch/.claude/hooks/_lib-migration-chain.sh"
pair=$(migration_chain "$(migration_current_version)" v6.0.0)
[ "$pair" = v5.10.1-to-v6.0.0 ]
before=$(git -C "$scratch" diff --cached)
first=$(migration_run "$pair")
second=$(migration_run "$pair")
[ "$first" = "$second" ]
printf '%s' "$first" | grep -q '#upgrading-to-v600'
printf '%s' "$first" | grep -q 'Removed agent references in agent-routing.yaml'
printf '%s' "$first" | grep -q 'Removed agent references in custom-skills'
printf '%s' "$first" | grep -q 'restart opencode'
printf '%s' "$first" | grep -q 'after the framework files update'
[ "$(cat "$scratch/.claude/framework-version")" = v5.10.1 ]
[ "$(git -C "$scratch" diff --cached)" = "$before" ]
[ -z "$(APEXYARD_MIGRATION_QUIET=1 migration_run "$pair")" ]
# The post-update ownership check reports tracked paths outside the manifest.
mkdir -p "$scratch/bin"
cp "$root/bin/"{check-ownership-manifest.sh,_lib-ownership.sh} "$scratch/bin/"
cp "$root/.claude/ownership-manifest.yaml" "$scratch/.claude/"
printf 'custom\n' > "$scratch/unlisted-file"
git -C "$scratch" add unlisted-file
report=$(migration_run "$pair")
printf '%s' "$report" | grep -q 'unmatched: unlisted-file'
[ -f "$scratch/unlisted-file" ]
echo 'PASS: v5.10.1 walker, repeatability, quiet mode, notices, ownership report, and data preservation'
