#!/usr/bin/env bash
# Reject a caller that bypasses the shared update entry point.
set -euo pipefail
root=${UPDATE_SOURCE_ROOT:-$(cd "$(dirname "$0")/../../../.." && pwd)}
check_wiring() {
  local tree=$1
  grep -Eq '^bash \.claude/skills/update/scripts/update\.sh' "$tree/.claude/skills/update/SKILL.md" || return 1
  grep -Eq '^[[:space:]]*exec .*update/scripts/update\.sh' "$tree/bin/apexyard" || return 1
  grep -Eq '^[[:space:]]*check .*bash .*update/scripts/update\.sh' "$tree/bin/release-smoke.sh" || return 1
  if grep -Eq 'bash .*bin/update-files.sh.*--apply' "$tree/bin/release-smoke.sh"; then
    return 1
  fi
}
check_wiring "$root"
# Check the CLI at runtime with a sentinel script, not only a path match.
sb=$(mktemp -d)
trap 'rm -rf "$sb"' EXIT
# Remove each caller in turn. The same guard must reject each mutation.
for caller in .claude/skills/update/SKILL.md bin/apexyard bin/release-smoke.sh; do
  tree=$sb/mutant
  mkdir -p "$tree/.claude/skills/update" "$tree/bin"
  cp "$root/.claude/skills/update/SKILL.md" "$tree/.claude/skills/update/"
  cp "$root/bin/apexyard" "$root/bin/release-smoke.sh" "$tree/bin/"
  sed '/update\/scripts\/update\.sh/d' "$tree/$caller" > "$sb/mutated"
  cp "$sb/mutated" "$tree/$caller"
  if check_wiring "$tree"; then echo "FAIL: bypass accepted: $caller"; exit 1; fi
done
mkdir -p "$sb/cli/bin" "$sb/cli/.claude/skills/update/scripts" "$sb/ops/.claude/skills"
cp "$root/bin/apexyard" "$root/bin/_lib-telemetry.sh" "$sb/cli/bin/"
mkdir -p "$sb/cli/.claude/hooks"
cp "$root/.claude/hooks/"_lib-*.sh "$sb/cli/.claude/hooks/"
cp "$root/.claude/project-config.defaults.json" "$sb/ops/.claude/"
printf '#!/usr/bin/env bash\nprintf "shared:%%s\\n" "$*"\n' > "$sb/cli/.claude/skills/update/scripts/update.sh"
touch "$sb/ops/.apexyard-fork"
export APEXYARD_DISABLE_TELEMETRY=1 APEXYARD_TELEMETRY=off APEXYARD_OPS_DISABLE_PIN=1
# The CLI saves the ops repo. Never write the real configuration.
export XDG_CONFIG_HOME="$sb/config"
unset APEXYARD_OPS_ROOT
bash "$sb/cli/bin/apexyard" use "$sb/ops" >/dev/null
result=$(cd "$sb/ops" && bash "$sb/cli/bin/apexyard" update --to v2.0.0-rc.1)
[ "$result" = 'shared:--to v2.0.0-rc.1' ]
echo 'PASS: skill, CLI, smoke use one script'
# A released CLI must carry the same runner and its runtime libraries.
bash "$root/bin/build-release-assets.sh" v0.0.0 "$sb/assets"
mkdir "$sb/packed"
tar -xzf "$sb/assets/apexyard-v0.0.0.tar.gz" -C "$sb/packed"
for path in .claude/skills/update/scripts/update.sh bin/_lib-version.sh bin/_lib-update-chain.sh bin/update-files.sh; do
  test -f "$sb/packed/apexyard-v0.0.0/$path"
done
echo 'PASS: packed CLI carries the shared update runtime'
