#!/bin/bash
# PostToolUse hook (Write / Edit / MultiEdit / NotebookEdit): re-check the written
# file against the mechanical quality budgets and nudge when the write ADDS
# violations above the recorded baseline.
#
# The budgets and the baseline live in the repository being edited, at
# .claude/quality-budgets.json and .claude/quality-budgets-baseline.json.
# bin/quality-gate.py resolves them from the file's own git root, so the same
# hook covers the framework fork and every managed project. A repository with
# no config gets the default budgets and an empty baseline.
#
# FAIL DIRECTION — deliberate, and the opposite of the governance gates: a
# governance gate (tickets, merges) fails CLOSED because a miss bypasses
# process. This hook is quality feedback, not governance. When python3 or the
# gate is missing, or the gate itself crashes, this hook exits 0 with a stderr
# note instead of blocking every write. Red CI remains the hard enforcement:
# the quality-budgets workflow fails the pull request either way. The
# governance-gate asymmetry is recorded in AgDR-0355.
#
# Exit codes follow the hooks README contract:
#   0  allow (clean write, non-code write, or degraded mode)
#   2  nudge — the write added violations above the baseline
#
# Exemptions (fast path, before python3 ever runs):
#   - no file_path in the payload, or jq cannot parse the payload
#   - the path is not a scannable source extension
#   - the file is not inside a git repository (out of governance, #883 rule)
#   - the file does not exist on disk after the write

set -u

INPUT=$(cat)

HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"
GATE="$HOOK_DIR/../../bin/quality-gate.py"

# jq is a hard dependency of every hook (README, Dependencies). Without it the
# payload cannot be parsed, so this hook short-circuits like the others.
command -v jq >/dev/null 2>&1 || exit 0
FILE_PATH=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // .tool_input.path // .tool_input.notebook_path // empty' 2>/dev/null)
[ -n "$FILE_PATH" ] || exit 0

# Fast path: only scannable source files reach python3. Everything else
# (markdown, json, yaml, images) is outside the budgets by definition.
case "$FILE_PATH" in
  *.py|*.js|*.ts|*.mjs|*.cjs|*.jsx|*.tsx|*.sh|*.bash|*.go) ;;
  *) exit 0 ;;
esac
[ -f "$FILE_PATH" ] || exit 0

# The gate script travels with this hook (ops fork). A missing gate means a
# broken or partial checkout: degrade loudly, never block.
if [ ! -f "$GATE" ]; then
  printf 'quality-budgets (#2346): gate script missing at %s — budgets skipped.\n' "$GATE" >&2
  exit 0
fi
command -v python3 >/dev/null 2>&1 || {
  printf 'quality-budgets: python3 not found — budgets skipped for %s.\n' "$FILE_PATH" >&2
  exit 0
}

GATE_OUT=$(python3 "$GATE" --file "$FILE_PATH" 2>&1)
GATE_RC=$?

case "$GATE_RC" in
  0)
    # A write that shrinks a baselined count is progress, not a violation. CI
    # still pins the ratchet with --check-baseline, so say nothing here.
    exit 0
    ;;
  1)
    cat >&2 <<MSG
BLOCKED (quality budgets): this write adds violation(s) above the baseline.

$GATE_OUT

Fix the violations, or add an inline \`apexyard: allow <rule>\` comment with a
reason on the offending line (counted: more than 10 per file is allow-abuse).
Shrink .claude/quality-budgets-baseline.json only when counts fall, in the
same change. The budgets and the escape hatch live in
.claude/rules/quality-budgets.md.
MSG
    exit 2
    ;;
  *)
    # Usage error or crash inside the gate itself: degrade loudly, never block.
    printf 'quality-budgets: gate exited %s on %s — skipped (report this if it repeats):\n%s\n' \
      "$GATE_RC" "$FILE_PATH" "$GATE_OUT" >&2
    exit 0
    ;;
esac
