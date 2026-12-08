#!/usr/bin/env bash
# Check D1 order, candidate anchors, and the withdrawn-candidate base.
set -euo pipefail
root=${UPDATE_SOURCE_ROOT:-$(cd "$(dirname "$0")/../../../.." && pwd)}
# shellcheck disable=SC1091
source "$root/bin/_lib-version.sh"
# shellcheck disable=SC1091
source "$root/bin/_lib-update-chain.sh"
sb=$(mktemp -d)
trap 'rm -rf "$sb"' EXIT
export OPS_ROOT=$sb
mkdir -p "$sb/.claude/migrations"
for version in v2.0.0 v2.0.0-rc.1 v2.0.0-rc.10; do version_valid "$version"; done
for version in v2.0.0-rc1 v2.0.0-beta.1 v2.0.0-rc.01 v02.0.0 v2.0.0-rc.; do
  if version_valid "$version"; then echo "FAIL: accepted $version"; exit 1; fi
done
version_gt v2.0.0 v2.0.0-rc.10
version_gt v2.0.0-rc.10 v2.0.0-rc.9
version_gt v2.0.0-rc.1 v1.99.99
version_gt v1.2.3-rc.1 v1.2.2
if version_gt v2.0.0-rc.1 v2.0.0; then exit 1; fi
actual=$(printf '%s\n' v2.0.0 v2.0.0-rc.10 v1.99.99 v2.0.0-rc.1 | version_sort)
[ "$actual" = "$(printf '%s\n' v1.99.99 v2.0.0-rc.1 v2.0.0-rc.10 v2.0.0)" ]
migration_write_anchor v2.0.0-rc.1
[ "$(migration_current_version)" = v2.0.0-rc.1 ]
printf '# no-op\n' > "$sb/.claude/migrations/v1.0.0-to-v1.1.0.sh"
printf '# no-op\n' > "$sb/.claude/migrations/v1.1.0-to-v2.0.0.sh"
[ "$(migration_chain v1.0.0 v2.0.0-rc.1)" = "$(printf '%s\n' v1.0.0-to-v1.1.0 v1.1.0-to-v2.0.0)" ]
[ "$(migration_chain v2.0.0-rc.1 v2.0.0-rc.2)" = v1.1.0-to-v2.0.0 ]
# This candidate has no tag or release entry. Pair data must suffice.
[ "$(migration_chain v2.0.0-rc.99 v2.0.0-rc.100)" = v1.1.0-to-v2.0.0 ]
echo 'PASS: D1 order, anchors, chain base, withdrawn candidate'
