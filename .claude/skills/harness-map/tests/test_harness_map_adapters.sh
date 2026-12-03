#!/usr/bin/env bash
# shellcheck disable=SC2016  # Backticks in the expected Markdown are literal.
# Every harness gets /harness-map through the existing adapter sync scripts
# (me2resh/apexyard#2176, AgDR-0326). Scenario: "every harness gets the skill".

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

check 'the skill folder has a SKILL.md' test -f "$ROOT/.claude/skills/harness-map/SKILL.md"
check 'SKILL.md names the skill' grep -qx 'name: harness-map' "$ROOT/.claude/skills/harness-map/SKILL.md"

# Codex: .claude/skills -> .agents/skills.
CX="$SB/codex"
mkdir -p "$CX"
bash "$ROOT/bin/sync-codex-adapter.sh" --target-root "$CX" > /dev/null 2>&1
check 'codex sync writes the skill' test -f "$CX/.agents/skills/harness-map/SKILL.md"
check 'codex sync copies the scripts' test -f "$CX/.agents/skills/harness-map/scripts/write-map.sh"
check 'codex sync --check passes' bash "$ROOT/bin/sync-codex-adapter.sh" --check --target-root "$CX"

# opencode: one slash-command wrapper for each skill.
OC="$SB/opencode"
bash "$ROOT/bin/sync-opencode-commands.sh" --out "$OC" > /dev/null 2>&1
check 'opencode sync writes the /harness-map wrapper' test -f "$OC/harness-map.md"
check 'the wrapper loads the skill by its id' grep -qF 'harness-map' "$OC/harness-map.md"
check 'opencode sync --check passes' bash "$ROOT/bin/sync-opencode-commands.sh" --check --out "$OC"

# Cursor reads .claude/skills natively. Its overlay has no skill list, so the
# check passes with no change for the new skill.
check 'cursor sync --check passes' bash "$ROOT/bin/sync-cursor-adapter.sh" --check

# The skill is in the tier map and the skill catalogue.
check 'tier map lists the skill' jq -e '.skills["harness-map"] == "build"' "$ROOT/.claude/harness-models.json"
check 'tier sync --check passes' bash "$ROOT/bin/sync-agent-tiers.sh" --check
check 'skill catalogue lists /harness-map' grep -qE '^\| `/harness-map` \|' "$ROOT/docs/claude-md-reference.md"

finish
