#!/bin/bash
# Pin /setup Step 2a: the privacy gate reads the origin repo, not upstream.
# With no argument, gh reads the `upstream` remote first, and
# `apexyard init` adds one (me2resh/apexyard#2290 review).
# The skill is markdown. This test checks the text the agent must follow.
#
# Exit 0 on all-pass, 1 on any fail.
# The patterns are literal skill text, so they stay in single quotes.
# shellcheck disable=SC2016

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../../../.." && pwd)"
SKILL="$ROOT/.claude/skills/setup/SKILL.md"

if [ ! -f "$SKILL" ]; then
  echo "FAIL: missing $SKILL" >&2
  exit 1
fi

PASS=0
FAIL=0
FAILED_CASES=""

mark_pass() { printf '  ok   %s\n' "$1"; PASS=$((PASS + 1)); }
mark_fail() {
  printf '  FAIL %s: %s\n' "$1" "$2" >&2
  FAIL=$((FAIL + 1))
  FAILED_CASES="$FAILED_CASES\n  - $1"
}

# The Step 2a section: from its heading to the next "### " heading.
STEP=$(awk '/^### Step 2a:/{on=1; print; next} on && /^### /{exit} on{print}' "$SKILL")

if [ -z "$STEP" ]; then
  mark_fail "Step 2a section exists" "heading not found"
else
  mark_pass "Step 2a section exists"
fi

if printf '%s\n' "$STEP" | grep -qF -- 'gh repo view "$(git remote get-url origin)" --json visibility'; then
  mark_pass "visibility read names the origin repo"
else
  mark_fail "visibility read names the origin repo" "missing text"
fi

if printf '%s\n' "$STEP" | grep -qE -- 'gh repo view --json'; then
  mark_fail "no bare visibility read" "found gh repo view with no repo argument"
else
  mark_pass "no bare visibility read"
fi

if printf '%s\n' "$STEP" | grep -qF -- 'isFork'; then
  mark_fail "isFork is not read" "found isFork"
else
  mark_pass "isFork is not read"
fi

PUBLIC_ITEM=$(printf '%s\n' "$STEP" | grep -E '^[0-9]+\. When `visibility` is `PUBLIC`')
PRIVATE_ITEM=$(printf '%s\n' "$STEP" | grep -E '^[0-9]+\. When `visibility` is `PRIVATE`')

if printf '%s\n' "$PUBLIC_ITEM" | grep -qF 'A public fork cannot be made private.'; then
  mark_pass "fork rule sits in the PUBLIC item"
else
  mark_fail "fork rule sits in the PUBLIC item" "missing text"
fi

if printf '%s\n' "$PRIVATE_ITEM" | grep -qF 'A public fork cannot be made private.'; then
  mark_fail "fork rule is not in the PRIVATE item" "found the sentence"
else
  mark_pass "fork rule is not in the PRIVATE item"
fi

if printf '%s\n' "$PUBLIC_ITEM" | grep -qF 'when the read fails, ask once'; then
  mark_pass "a failed read asks once"
else
  mark_fail "a failed read asks once" "missing text"
fi

echo
echo "===== test_setup_step2a_reads_origin_slug.sh ====="
echo "Passed: $PASS"
echo "Failed: $FAIL"
if [ "$FAIL" -gt 0 ]; then
  printf 'Failed cases:%b\n' "$FAILED_CASES"
  exit 1
fi
exit 0
