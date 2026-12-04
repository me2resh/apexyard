#!/usr/bin/env bash
# Use local commits and API fixtures. Do not use the network.
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
root=$(cd "$(dirname "$0")/../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/repo/bin" "$tmp/stubs"
cp "$root/bin/select-pr-test-tier.sh" "$root/bin/select-affected-tests.sh" "$tmp/repo/bin/"
cat > "$tmp/stubs/gh" <<'STUB'
#!/usr/bin/env bash
[ "${API_FAIL:-0}" = 0 ] || exit 1
printf '%s\n' "$*" > "$API_CALL"
cat "$API_FIXTURE"
STUB
chmod +x "$tmp/stubs/gh"
export PATH="$tmp/stubs:$PATH" API_FIXTURE="$tmp/runs.json" API_CALL="$tmp/call"
export GITHUB_REPOSITORY=owner/repo HEAD_REPO=owner/repo BASE_BRANCH=dev PR_NUMBER=42
export HEAD_BRANCH=docs-update
export GIT_AUTHOR_NAME=test GIT_COMMITTER_NAME=test
export GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_EMAIL=test@example.invalid
cd "$tmp/repo"
git init -q
commit() { git add -- "$1"; git commit -qm "$1"; }
echo base > README.md
commit README.md
BASE_SHA=$(git rev-parse HEAD)
export BASE_SHA
echo script > bin/example.sh
commit bin/example.sh
green=$(git rev-parse HEAD)
mkdir docs
echo docs > docs/change.md
commit docs/change.md
docs_head=$(git rev-parse HEAD)
echo root >> README.md
commit README.md
HEAD_SHA=$(git rev-parse HEAD)
export HEAD_SHA
fixture() {
  jq -n --arg sha "$1" --arg base "$BASE_SHA" '[{total_count: 1, workflow_runs: [{
    run_number: 10, run_attempt: 1, event: "pull_request", status: "completed",
    conclusion: "success", head_sha: $sha, head_repository: {full_name: "owner/repo"},
    pull_requests: [{number: 42, base: {ref: "dev", sha: $base, repo: {id: 1}}}]
  }]}]' > "$API_FIXTURE"
}
passed=0
check() {
  local label=$1 expected=$2 initial=${3:-light} actual
  actual=$(bash bin/select-pr-test-tier.sh "$initial")
  if [ "$actual" != "$expected" ]; then
    echo "FAIL: $label: expected $expected, got $actual"
    exit 1
  fi
  passed=$((passed + 1))
  echo "PASS: $label"
}
edit_fixture() {
  jq "$1" "$API_FIXTURE" > "$tmp/edit.json"
  mv "$tmp/edit.json" "$API_FIXTURE"
}
fixture "$green"
check 'docs and root Markdown after a script change' docs
grep -Fxq 'api --paginate --slurp repos/owner/repo/actions/workflows/tests.yml/runs?event=pull_request&status=success&per_page=100&branch=docs-update' "$API_CALL"
grep -Fq -- '--paginate --slurp' "$API_CALL"
HEAD_BRANCH=feature/docs-update check 'branch with a slash' docs
grep -Fxq 'api --paginate --slurp repos/owner/repo/actions/workflows/tests.yml/runs?event=pull_request&status=success&per_page=100&branch=feature%2Fdocs-update' "$API_CALL"
rm "$API_CALL"
HEAD_BRANCH='' check 'empty head branch' light
[ ! -e "$API_CALL" ]
HEAD_SHA=$docs_head check 'docs directory after a script change' docs
HEAD_SHA=$green check 'empty delta' light
edit_fixture '.[0].total_count = 2 | . + [{total_count: 2, workflow_runs: [.[0].workflow_runs[0] | .run_number = 9 | .pull_requests[0].number = 99]}]'
check 'matching run across complete pages' docs
fixture "$green"
edit_fixture '.[0] = {total_count: 0, workflow_runs: []}'
check 'no green run' light
fixture "$green"
API_FAIL=1 check 'API error' light
HEAD_REPO=other/repo check 'fork PR' light
check 'release PR' release release
check 'existing docs tier' docs docs
for filter in \
  '.[0].workflow_runs[0].pull_requests[0].number = 43' \
  '.[0].workflow_runs[0].pull_requests[0].base.ref = "main"' \
  '.[0].workflow_runs[0].pull_requests[0].base.sha = "unknown"' \
  '.[0].workflow_runs[0].conclusion = "failure"' \
  '.[0].workflow_runs[0].head_repository.full_name = "other/repo"' \
  '.[0].total_count = 2' \
  '.[0].workflow_runs[0].head_sha = "unknown"'; do
  fixture "$green"
  edit_fixture "$filter"
  check "$filter" light
done
printf 'invalid JSON' > "$API_FIXTURE"
check 'invalid API response' light
fixture "$green"
# Select the latest matching run, even if an older run would permit a skip.
edit_fixture '.[0].total_count = 2 | .[0].workflow_runs += [.[0].workflow_runs[0] | .run_number = 11 | .head_sha = "0000000000000000000000000000000000000000"]'
check 'latest matching run has no local commit' light
fixture "$green"
echo script >> bin/example.sh
commit bin/example.sh
code_head=$(git rev-parse HEAD)
HEAD_SHA=$code_head check 'script delta' light
# Both paths of a rename must reach the existing safe-path selector.
mkdir -p .claude/rules
echo rule > .claude/rules/rule.md
commit .claude/rules/rule.md
rule_head=$(git rev-parse HEAD)
fixture "$rule_head"
git mv .claude/rules/rule.md docs/rule.md
commit docs/rule.md
HEAD_SHA=$(git rev-parse HEAD) check 'rename from an unsafe path' light
fixture "$green"
git checkout -q --detach "$BASE_SHA"
echo rewritten > README.md
commit README.md
HEAD_SHA=$(git rev-parse HEAD) check 'force push' light
git cherry-pick "$docs_head" >/dev/null
HEAD_SHA=$(git rev-parse HEAD) check 'rebase' light
# A base merge must reject reuse even when its tree delta is documentation.
git checkout -q --detach "$BASE_SHA"
echo base > docs-base.md
commit docs-base.md
base_update=$(git rev-parse HEAD)
git checkout -q --detach "$docs_head"
git merge -q --no-ff "$base_update" -m merge
HEAD_SHA=$(git rev-parse HEAD) check 'merge from base' light
# A missing selector must not permit a skip.
mv bin/select-affected-tests.sh bin/selector-disabled
check 'selector error' light
mv bin/selector-disabled bin/select-affected-tests.sh
printf 'PASS=%s FAIL=0 TOTAL=%s\n' "$passed" "$passed"
