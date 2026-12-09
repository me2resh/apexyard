#!/usr/bin/env bash
# Keep the current tier unless only docs changed after a successful run.
set -euo pipefail
cd "$(dirname "$0")/.."
tier=${1:-light}
keep() { printf '%s\n' "$tier"; exit 0; }
[ "$tier" = light ] || keep
[ "${HEAD_REPO:-}" = "${GITHUB_REPOSITORY:-}" ] || keep
[ -n "${HEAD_REPO:-}" ] && [ -n "${BASE_BRANCH:-}" ] || keep
[ -n "${HEAD_BRANCH:-}" ] || keep
[[ ${PR_NUMBER:-} =~ ^[0-9]+$ ]] || keep
[[ ${BASE_SHA:-} =~ ^[0-9a-f]{40}$ && ${HEAD_SHA:-} =~ ^[0-9a-f]{40}$ ]] || keep
runs=$(mktemp)
paths=$(mktemp)
trap 'rm -f "$runs" "$paths"' EXIT
# Read all pages. An API failure cannot permit a skip.
if ! branch=$(jq -rn --arg b "$HEAD_BRANCH" '$b|@uri'); then keep; fi
if ! gh api --paginate --slurp \
  "repos/$GITHUB_REPOSITORY/actions/workflows/tests.yml/runs?event=pull_request&status=success&per_page=100&branch=$branch" > "$runs"; then keep; fi
# Require a complete response. GitHub limits filtered results to 1000 runs.
if ! green=$(jq -er --arg repo "$GITHUB_REPOSITORY" --arg base "$BASE_BRANCH" \
  --arg base_sha "$BASE_SHA" --argjson pr "$PR_NUMBER" '
  if type != "array" or length == 0 then error("Invalid pages") else . end |
  if (map(.workflow_runs | length) | add) != .[0].total_count
    then error("Incomplete runs") else . end |
  [.[].workflow_runs[] |
    select(.event == "pull_request" and .status == "completed" and .conclusion == "success") |
    select(.head_repository.full_name == $repo) |
    select(any(.pull_requests[]; .number == $pr and
      .base.ref == $base and .base.sha == $base_sha and .base.repo.id != null))] |
  sort_by(.run_number, .run_attempt) | last | .head_sha |
  select(type == "string" and test("^[0-9a-f]{40}$"))
' "$runs" 2>/dev/null); then keep; fi
if ! git merge-base --is-ancestor "$green" "$HEAD_SHA" 2>/dev/null; then keep; fi
if ! merges=$(git rev-list --merges "$green..$HEAD_SHA" 2>/dev/null); then keep; fi
[ -z "$merges" ] || keep
if ! git diff --name-only --no-renames "$green" "$HEAD_SHA" > "$paths"; then keep; fi
if bash bin/select-affected-tests.sh --docs-only "$paths"; then
  echo docs
else
  keep
fi
