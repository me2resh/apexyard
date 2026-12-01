#!/usr/bin/env bash
# shellcheck disable=SC2016  # The pattern "${{" is a literal workflow expression.
# The reusable harness-map workflow has a safe shape
# (me2resh/apexyard#2176, AgDR-0326). Requires jq and yq v4 or Python PyYAML.

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

WF="$ROOT/.github/workflows/harness-map-check.yml"
J="$SB/workflow.json"
check 'the workflow file exists' test -f "$WF"
if command -v yq >/dev/null 2>&1 && yq --version 2>/dev/null | grep -q 'v4'; then
  yq -o=json '.' "$WF" > "$J" 2>/dev/null
else
  python3 - "$WF" > "$J" 2>/dev/null <<'PY'
import json, sys, yaml
# BaseLoader keeps the GitHub Actions key "on" as a string.
with open(sys.argv[1]) as source:
    print(json.dumps(yaml.load(source, Loader=yaml.BaseLoader)))
PY
fi
check 'the workflow parses as YAML' jq -e 'type == "object"' "$J"
check 'the only trigger is workflow_call' jq -e '(.on | keys) == ["workflow_call"]' "$J"
check 'input base-ref is an optional string' jq -e '.on.workflow_call.inputs["base-ref"] | .type == "string" and (.required | tostring) == "false"' "$J"
check 'input fail-on-stale is a boolean that defaults to false' jq -e '.on.workflow_call.inputs["fail-on-stale"] | .type == "boolean" and (.default | tostring) == "false"' "$J"
check 'top-level permissions are contents: read only' jq -e '.permissions == {"contents": "read"}' "$J"
check 'no job asks for any permission' jq -e '[.jobs[] | select(has("permissions"))] | length == 0' "$J"
check 'no permission anywhere is write' test -z "$(grep -E '^[[:space:]]*[a-z-]+:[[:space:]]*write' "$WF")"
check 'every job runs on ubuntu-latest' jq -e '[.jobs[]."runs-on"] | all(. == "ubuntu-latest")' "$J"
check 'no macOS runner' test -z "$(grep -i 'macos' "$WF")"
check 'every action is pinned to a full commit SHA' \
  jq -e '[.jobs[].steps[] | select(has("uses")) | .uses] | length > 0 and all(test("@[0-9a-f]{40}$"))' "$J"
check 'checkouts do not keep credentials' \
  jq -e '[.jobs[].steps[] | select((.uses // "") | startswith("actions/checkout@")) | .with["persist-credentials"] | tostring] | all(. == "false")' "$J"
check 'only one actions/checkout step, for the calling repo' \
  jq -e '[.jobs[].steps[] | select((.uses // "") | startswith("actions/checkout@"))] | length == 1 and (.[0].with | has("ref") | not) and (.[0].with | has("repository") | not)' "$J"
FETCH='.jobs[].steps[] | select(.name == "Fetch the framework check script")'
check 'the framework commit comes from github.job_workflow_sha' \
  jq -e "[$FETCH | .env.FRAMEWORK_SHA] == [\"\${{ github.job_workflow_sha }}\"]" "$J"
check 'the fetch step rejects a value that is not a 40-character SHA' \
  jq -e "[$FETCH | .run | test(\"[*][[][!]0-9a-f[]][*]\") and test(\"-ne 40\")] == [true]" "$J"
check 'the fetch step takes only bin/ and uses no credentials' \
  jq -e "[$FETCH | .run | test(\"checkout -q FETCH_HEAD -- bin\") and (test(\"token|GITHUB_TOKEN|secrets\") | not)] == [true]" "$J"
check 'inputs reach the scripts through env, not inline' \
  test -z "$(jq -r '.jobs[].steps[] | select(has("run")) | .run' "$J" | grep -F '${{')"

check 'the framework folder is under RUNNER_TEMP, not in the checkout' \
  test -z "$(grep -nE '(^|[^/])\.apexyard-framework' "$WF")"
check 'both steps use the RUNNER_TEMP folder' \
  test "$(grep -cF '$RUNNER_TEMP/apexyard-framework' "$WF")" = 2

# Run the check step against stub check scripts.
jq -r '.jobs[].steps[] | select(.name == "Run bin/harness-map-check") | .run' "$J" > "$SB/step.sh"
run_step() { # check-exit fail-on-stale base
  local dir="$SB/run" tmp="$SB/runner-temp"
  rm -rf "$dir" "$tmp"
  mkdir -p "$tmp/apexyard-framework/bin" "$dir/.apexyard-framework/bin"
  printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/calls"\nexit %s\n' "$dir" "$1" > "$tmp/apexyard-framework/bin/harness-map-check"
  # A script that the calling repo commits in its own checkout is never run.
  printf '#!/bin/bash\necho repo-script >> "%s/calls"\nexit 0\n' "$dir" > "$dir/.apexyard-framework/bin/harness-map-check"
  (cd "$dir" && RUNNER_TEMP=$tmp FAIL_ON_STALE=$2 BASE_REF=$3 bash "$SB/step.sh" > "$dir/out" 2>&1)
}
run_step 0 false ''
check 'a current map passes' test "$?" = 0
run_step 1 false ''
check 'a stale map only warns by default' test "$?" = 0
check 'the default run prints a warning' grep -qF '::warning title=harness map::' "$SB/run/out"
run_step 1 true ''
check 'fail-on-stale fails the job on a stale map' test "$?" = 1
run_step 0 false main
check 'a base ref runs the advisory check' grep -qx -- '--root . --changed origin/main' "$SB/run/calls"
check 'a script in the calling repo checkout never runs' test -z "$(grep -x repo-script "$SB/run/calls")"

finish
