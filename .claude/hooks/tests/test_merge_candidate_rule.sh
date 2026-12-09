#!/bin/bash
# Check the merge candidate rule text (me2resh/apexyard#2162).
# Each check fails when its text is removed.
set -u
SRC_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
PASS=0 FAIL=0
pass() { printf 'PASS: %s\n' "$1"; PASS=$((PASS+1)); }
fail() { printf 'FAIL: %s\n' "$1" >&2; FAIL=$((FAIL+1)); }
has() { # <label> <file> <fixed text>
  if grep -qF -- "$3" "$SRC_ROOT/$2"; then pass "$1"; else fail "$1 ($2)"; fi
}

RULE=.claude/rules/pr-workflow.md
has 'rule: merge candidate section' "$RULE" '### Merge candidate'
has 'rule: one candidate at a time' "$RULE" 'Exactly one PR at a time is the merge candidate.'
has 'rule: no update of a waiting PR' "$RULE" 'Do not update a waiting PR from the base branch.'
has 'rule: no rebase of a waiting PR' "$RULE" 'Do not rebase a waiting PR from the base branch.'
has 'rule: update only with a shared file' "$RULE" 'Update the candidate only when the merge gate reports it behind with a shared file.'
has 'rule: merge without update otherwise' "$RULE" 'When the base commits change no shared file, merge without an update.'
has 'rule: no other merge between steps' "$RULE" 'Merge no other PR between these steps.'
has 'rule: prefer a merge queue' "$RULE" 'Prefer the host merge queue when one exists.'

SCRIPT=.claude/skills/approve-merge/scripts/approve-merge.sh
has 'exit 10 names the candidate' "$SCRIPT" 'is the merge candidate.'
has 'exit 10 leaves waiting PRs alone' "$SCRIPT" 'Leave other waiting PRs unchanged.'
has 'draft refusal: check behind first' "$SCRIPT" 'Check behind before you mark a draft PR ready.'
has 'draft refusal: mark ready before the question' "$SCRIPT" 'Mark the PR ready before the merge question.'
has 'skill: the operator runs the update on the first choice' .claude/skills/approve-merge/SKILL.md 'With the first choice, the operator runs it.'

BRIEF=.claude/rules/agent-role-selection.md
has 'brief note section' "$BRIEF" '## Command text in briefs'
has 'brief note: literal paths' "$BRIEF" 'Use literal paths in commands.'
# shellcheck disable=SC2016  # the backticks are literal Markdown
has 'brief note: no piped commit' "$BRIEF" 'Do not pipe `git commit`.'
has 'brief note: no variable redirect' "$BRIEF" 'Do not use a shell variable as a redirect target.'

REVIEW=workflows/code-review.md
has 'review: fast-lane draft section' "$REVIEW" '### Draft PR with a fast CI lane'
has 'review: mark ready after 0 blocking' "$REVIEW" 'After a round with 0 blocking findings, mark the PR ready.'
has 'review: full lane runs once' "$REVIEW" 'Let the full lane run once.'

# Self-test: a removed line must fail the check.
tmp=$(mktemp) || exit 1
trap 'rm -f "$tmp"' EXIT
grep -vF 'Exactly one PR at a time is the merge candidate.' "$SRC_ROOT/$RULE" > "$tmp"
if grep -qF 'Exactly one PR at a time is the merge candidate.' "$tmp"; then
  fail 'self-test: a removed rule line is detected'
else
  pass 'self-test: a removed rule line is detected'
fi

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
