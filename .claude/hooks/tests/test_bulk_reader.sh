#!/bin/bash
# Check the hook-free bulk reader contract for #2029.
set -u
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$TEST_DIR/../../.." && pwd)"
FAIL=0
PASS=0
pass() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$1"; }
frontmatter() {
  awk 'NR == 1 && $0 == "---" { fm = 1; next }
       fm && $0 == "---" { exit }
       fm { print }' "$1"
}
agent="$ROOT/.claude/agents/bulk-reader.md"
skill="$ROOT/.claude/skills/bulk-reader/SKILL.md"
if [ -f "$agent" ] &&
   [ "$(frontmatter "$agent" | sed -n 's/^tools: //p')" = 'Read, Grep, Glob' ] &&
   ! frontmatter "$agent" | grep -Eq '^tools:.*(Write|Edit|Bash)'; then
  pass 'Agent exists with read-only tools'
else
  fail 'Agent must exist with only Read, Grep, Glob'
fi
if [ -f "$agent" ] && frontmatter "$agent" | grep -qx 'model: sonnet' &&
   frontmatter "$agent" | grep -Eq '^persona_name: [A-Za-z]+$'; then
  pass 'Agent declares model and persona'
else
  fail 'Agent model or persona is missing'
fi
if [ -f "$skill" ] && grep -qF '.bulk_read.enabled' "$skill" &&
   grep -qF '.bulk_read.min_lines' "$skill" &&
   grep -qF '_lib-read-config.sh' "$skill" && grep -qF 'config_get_or' "$skill"; then
  pass 'Skill exists and reads bulk_read through the helper'
else
  fail 'Skill or configuration contract is missing'
fi
if jq -e '.bulk_read.enabled == false and .bulk_read.min_lines == 350' \
   "$ROOT/.claude/project-config.defaults.json" >/dev/null; then
  pass 'Defaults disable bulk read with 350 lines'
else
  fail 'Bulk read defaults are missing or incorrect'
fi
if grep -Eq '^#[[:space:]]+bulk-reader:' "$ROOT/agent-routing.yaml.example"; then
  pass 'Routing example lists bulk-reader'
else
  fail 'Routing example must list bulk-reader'
fi
printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
