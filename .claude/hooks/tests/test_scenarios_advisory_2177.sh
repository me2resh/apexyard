#!/bin/bash
# Tests for the advisory Scenarios line in validate-pr-create.sh
# (me2resh/apexyard#2177, AgDR-0327).
#
# The hook reads the linked ticket. When the ticket body has a `## Scenarios`
# heading and the PR body has none, the hook prints one WARN line. The line
# never changes the exit code. A fake `gh` returns the ticket body that each
# case sets, so no case calls a live tracker.
#
# Exit 0 if all cases pass. Exit 1 if any case fails.

set -u

# Isolate from live Claude Code session pin/cache (me2resh/apexyard#1549).
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"

HOOK_SRC="$(cd "$(dirname "$0")/.." && pwd)/validate-pr-create.sh"
SRC_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
if [ ! -f "$HOOK_SRC" ]; then
  echo "FAIL: hook not found at $HOOK_SRC" >&2
  exit 1
fi

PASS=0
FAIL=0
FAILED_CASES=""
ADVISORY="WARN: PR body missing advisory '## Scenarios' section"

TICKET_WITH_SCENARIOS='## User Story
As an owner, I want X so that Y.

## Acceptance Criteria
- [ ] X works

## Scenarios
```gherkin
Scenario: X works
  Given a state
  When an action happens
  Then X works
```'

TICKET_WITHOUT_SCENARIOS='## User Story
As an owner, I want X so that Y.

## Acceptance Criteria
- [ ] X works'

PR_COMPLETE='## Summary
x

## Decisions made for you
None: the ticket specified all behaviour.

## Testing
y

## Glossary
| Term | Definition |
| t | d |'

PR_WITH_SCENARIOS="${PR_COMPLETE}

## Scenarios
Scenario: X works. Evidence: test_x passes."

make_sandbox() {
  local sb
  sb=$(mktemp -d)
  (
    cd "$sb" || exit 1
    git init -q
    git config user.email "test@example.com"
    git config user.name "test"
    git checkout -q -b feature/GH-2177-test 2>/dev/null || git checkout -q -B feature/GH-2177-test
    touch onboarding.yaml
    git add onboarding.yaml
    git commit -q -m "init"
  )
  mkdir -p "$sb/.claude/hooks" "$sb/bin"
  cp "$HOOK_SRC" "$sb/.claude/hooks/validate-pr-create.sh"
  for lib in _lib-awk-fallback.sh _lib-review-markers.sh _lib-read-config.sh _lib-tracker.sh _lib-pr-repo.sh; do
    [ -f "$SRC_ROOT/.claude/hooks/$lib" ] && cp "$SRC_ROOT/.claude/hooks/$lib" "$sb/.claude/hooks/$lib"
  done
  cp "$SRC_ROOT/.claude/project-config.defaults.json" "$sb/.claude/project-config.defaults.json"
  # Fake gh: `gh issue view <N> ...` returns an OPEN issue whose body is the
  # content of $sb/ticket-body.md. Every other call fails.
  cat > "$sb/bin/gh" <<EOF
#!/bin/bash
if [ "\$1" = issue ] && [ "\$2" = view ]; then
  body=""
  [ -f "$sb/ticket-body.md" ] && body=\$(cat "$sb/ticket-body.md")
  jq -nc --arg b "\$body" --argjson n "\$3" '{number:\$n,state:"OPEN",title:"t",url:"u",labels:[],body:\$b}'
  exit 0
fi
exit 1
EOF
  chmod +x "$sb/bin/gh"
  echo "$sb"
}

# run_case <label> <ticket-body> <pr-body> <want-rc> <want-advisory-count>
run_case() {
  local label="$1" ticket_body="$2" pr_body="$3" want_rc="$4" want_count="$5"
  local sb; sb=$(make_sandbox)
  printf '%s\n' "$ticket_body" > "$sb/ticket-body.md"
  printf '%s\n\nRefs #2177\n' "$pr_body" > "$sb/body.md"
  local cmd="gh pr create --repo me2resh/apexyard --title 'feat(#2177): test' --body-file $sb/body.md"
  local input got_stderr got_rc got_count
  input=$(jq -nc --arg c "$cmd" '{tool_input:{command:$c}}')
  got_stderr=$(cd "$sb" && echo "$input" | PATH="$sb/bin:$PATH" bash .claude/hooks/validate-pr-create.sh 2>&1 >/dev/null)
  got_rc=$?
  rm -rf "$sb"
  got_count=$(printf '%s\n' "$got_stderr" | grep -cF "$ADVISORY")

  if [ "$got_rc" != "$want_rc" ]; then
    echo "FAIL [$label]: want rc=$want_rc, got $got_rc (stderr: ${got_stderr:0:300})" >&2
    FAIL=$((FAIL+1)); FAILED_CASES="${FAILED_CASES}${label}; "; return
  fi
  if [ "$got_count" != "$want_count" ]; then
    echo "FAIL [$label]: want $want_count advisory line(s), got $got_count" >&2
    echo "    stderr: $got_stderr" >&2
    FAIL=$((FAIL+1)); FAILED_CASES="${FAILED_CASES}${label}; "; return
  fi
  echo "PASS [$label]"
  PASS=$((PASS+1))
}

run_case "ticket has scenarios, PR body has none: one advisory line, exit 0" \
  "$TICKET_WITH_SCENARIOS" "$PR_COMPLETE" 0 1

run_case "ticket has scenarios, PR body has them: no advisory line" \
  "$TICKET_WITH_SCENARIOS" "$PR_WITH_SCENARIOS" 0 0

run_case "ticket without scenarios, PR body without them: no advisory line (old ticket passes)" \
  "$TICKET_WITHOUT_SCENARIOS" "$PR_COMPLETE" 0 0

run_case "ticket without scenarios, PR body with them: no advisory line" \
  "$TICKET_WITHOUT_SCENARIOS" "$PR_WITH_SCENARIOS" 0 0

run_case "lower-case ticket heading counts as scenarios" \
  "$(printf '%s' "$TICKET_WITH_SCENARIOS" | sed 's/^## Scenarios$/## scenarios/')" "$PR_COMPLETE" 0 1

run_case "H3 Scenarios heading in the ticket does not count" \
  "$(printf '%s' "$TICKET_WITH_SCENARIOS" | sed 's/^## Scenarios$/### Scenarios/')" "$PR_COMPLETE" 0 0

# The advisory never changes the gate result. A body that the existing check
# blocks still blocks for its own reason, and the exit code stays 2.
run_case "existing block is unchanged: missing Testing still blocks" \
  "$TICKET_WITH_SCENARIOS" "## Summary
x

## Glossary
| t | d |" 2 1

echo ""
echo "==================================="
echo "  PASS: $PASS   FAIL: $FAIL"
echo "==================================="
if [ "$FAIL" -gt 0 ]; then
  echo "Failed: $FAILED_CASES" >&2
  exit 1
fi
exit 0
