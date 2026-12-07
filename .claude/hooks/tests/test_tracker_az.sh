#!/bin/bash
# Offline Azure Boards contract tests for GH-2258.
set -u
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../../.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/bin"
export AZ_LOG="$TMP/log" AZ_REPLY="$TMP/reply" AZ_RC=0 AZ_SLEEP=0
cat > "$TMP/bin/az" <<'STUB'
#!/bin/bash
printf '%s\n' "$AZURE_EXTENSION_USE_DYNAMIC_INSTALL:$AZURE_CORE_NO_COLOR" >> "$AZ_LOG"
printf '<%s>\n' "$@" >> "$AZ_LOG"
sleep "$AZ_SLEEP"
[ "$AZURE_EXTENSION_USE_DYNAMIC_INSTALL" = no ] && [ "$AZURE_CORE_NO_COLOR" = true ] || exit 93
seen_org=0 seen_detect=0 seen_output=0 seen_errors=0 seen_project=0
operation="$1 $2 $3"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --org) [ "${2:-}" = https://dev.azure.com/example-org ] || exit 94; seen_org=1 ;;
    --detect) [ "${2:-}" = false ] || exit 94; seen_detect=1 ;;
    --output) [ "${2:-}" = json ] || exit 94; seen_output=1 ;;
    --only-show-errors) seen_errors=1 ;;
    --project) [ "${2:-}" = 'Shop Platform' ] || exit 94; seen_project=1 ;;
  esac
  shift
done
[ "$seen_org$seen_detect$seen_output$seen_errors" = 1111 ] || exit 95
case "$operation" in 'boards work-item create'|'boards query --wiql') [ "$seen_project" = 1 ] || exit 95 ;; esac
cat "$AZ_REPLY"
exit "$AZ_RC"
STUB
chmod +x "$TMP/bin/az"
export PATH="$TMP/bin:$PATH"
# shellcheck source=/dev/null
. "${TRACKER_TEST_LIB:-$ROOT/.claude/hooks/_lib-tracker.sh}"
portfolio_registry() { echo "$TMP/registry"; }
_tracker_config_get_or() { case "$1" in .tracker.kind) echo gh ;; *) echo "${2:-}" ;; esac; }
cat > "$TMP/registry" <<'YAML'
projects:
  - name: azure
    repo: org/team/repo
    tracker:
      issue_kind: az
      review_kind: az
      azure_organization: example-org
      azure_project: Shop Platform
      azure_repository: shop-api
      azure_work_item_type: Issue
  - name: mixed
    repo: owner/repo
    tracker:
      issue_kind: az
      review_kind: gh
      azure_organization: example-org
      azure_project: Shop Platform
      azure_work_item_type: Bug
  - name: unsupported
    repo: org/team/unsupported
    tracker:
      issue_kind: gh
      review_kind: az
  - name: gitlab
    repo: grp/sub/repo
    tracker:
      kind: glab
      # kind: az
YAML
fixture() {
  jq -nc --arg state "${1:-New}" '{id:12,fields:{"System.TeamProject":"Shop Platform","System.Title":"A title","System.State":$state,"System.Tags":"one; two ","System.Description":"<p>A &amp; B<br/>docs/agdr/AgDR-0339-azure.md</p>","System.ChangedDate":"2026-12-07T00:00:00Z"}}' > "$AZ_REPLY"
}
failures=0
check() { if (eval "$2"); then echo "PASS: $1"; else echo "FAIL: $1"; failures=$((failures+1)); fi; }
gh() { echo gh >> "$TMP/wrong"; return 91; }
glab() { echo glab >> "$TMP/wrong"; return 92; }
fixture
check 'AC2 view and explicit argv' 'out=$(tracker_view AB#12 org/team/repo) && jq -e '\'' .state=="OPEN" and .labels==["one","two"] and (.body|contains("A & B\ndocs/agdr/AgDR-0339-azure.md")) and (.url|contains("Shop%20Platform")) '\'' <<< "$out" && grep -Eq "<--detect>" "$AZ_LOG" && grep -Eq "<--org>" "$AZ_LOG" && grep -Eq "no:true" "$AZ_LOG"'
check 'AC2 process states and accepted IDs' 'for state in Done Closed Removed Resolved Completed Cancelled Canceled; do fixture "$state"; for id in 12 AB-12 "#12"; do [ "$(tracker_state "$id" org/team/repo)" = CLOSED ] || exit 1; done; done'
fixture
check 'AC6 bad IDs do not call CLI' 'tracker_view 12 org/team/repo >/dev/null && cp "$AZ_LOG" "$TMP/before"; ! tracker_view "12;bad" org/team/repo && cmp "$AZ_LOG" "$TMP/before"'
check 'AC6 invalid responses' 'tracker_view 12 org/team/repo >/dev/null && for raw in "" null "<html>bad</html>" "{}" "{bad"; do echo "$raw" > "$AZ_REPLY"; if tracker_view 12 org/team/repo; then exit 1; fi; done'
fixture
check 'AC6 project mismatch' 'tracker_view 12 org/team/repo >/dev/null && sed "s/Shop Platform/Other/g" "$AZ_REPLY" > "$TMP/other" && cp "$TMP/other" "$AZ_REPLY" && ! tracker_view 12 org/team/repo'
fixture
check 'AC6 CLI failure' 'tracker_view 12 org/team/repo >/dev/null && export AZ_RC=1 && ! tracker_view 12 org/team/repo'
check 'AC1 registry-only keys and named error' 'tracker_view 12 org/team/repo >/dev/null && cp "$TMP/registry" "$TMP/original" && sed /azure_organization:/d "$TMP/original" > "$TMP/registry"; ! tracker_view 12 org/team/repo 2>"$TMP/error" && grep -Eq azure_organization "$TMP/error"; result=$?; cp "$TMP/original" "$TMP/registry"; [ "$result" = 0 ]'
check 'AC3 create body tags milestone and private check' '_tracker_check_private_refs() { echo private >> "$TMP/order"; }; echo "A & B <test>" > "$TMP/body"; out=$(tracker_create org/team/repo title "$TMP/body" one,two "Shop Platform/Iteration 1") && jq -e '\''.ref=="12" and (.url|contains("/_workitems/edit/12"))'\'' <<< "$out" && grep -Eq "System.Tags=one; two" "$AZ_LOG" && grep -Eq "A &amp; B &lt;test&gt;" "$AZ_LOG" && grep -Eq "<--iteration>" "$AZ_LOG" && test -s "$TMP/order"'
check 'AC3 private rejection precedes CLI' 'tracker_view 12 org/team/repo >/dev/null && cp "$AZ_LOG" "$TMP/before"; _tracker_check_private_refs() { return 1; }; ! tracker_create org/team/repo title && cmp "$AZ_LOG" "$TMP/before"'
_tracker_check_private_refs() { return 0; }
fixture
jq -s '.[0] as $x | [$x,$x]' "$AZ_REPLY" > "$TMP/list"
cp "$TMP/list" "$AZ_REPLY"
check 'AC3 WIQL escapes and truncation' 'tracker_list org/team/repo "search=owner'\''s" state=open assignee=@me author=writer labels=one since=2026-12-01 limit=1 > "$TMP/out" && [ "$TRACKER_LIST_STATUS" = TRUNCATED ] && jq -e "length==1 and .[0].ref==\"12\"" "$TMP/out" && grep -Eq "owner'\'''\''s" "$AZ_LOG" && grep -Eq "@project" "$AZ_LOG" && grep -Eq "SELECT .*System.TeamProject.*System.ChangedDate.* FROM" "$AZ_LOG"'
check 'AC8 mixed axes and slice 3 refusal' 'fixture; tracker_view 12 owner/repo >/dev/null && ! tracker_review_submit org/team/repo 1 comment 2>"$TMP/error" && grep -Eq "slice 3" "$TMP/error" && ! tracker_pr_merge org/team/repo 1 2>"$TMP/error" && grep -Eq "slice 3" "$TMP/error" && ! tracker_review_at_sha org/team/repo 1 aaaaaaa 2>"$TMP/error" && grep -Eq "slice 3" "$TMP/error"'
check 'D8 rejects issue axis pair' 'tracker_label_ensure org/team/repo label && ! tracker_label_ensure org/team/unsupported label 2>"$TMP/error" && grep -Eq "issue axis" "$TMP/error"'
check 'AC6 wrapper timeout 124' 'fixture; export AZ_SLEEP=3 APEXYARD_GH_CALL_TIMEOUT=1; apexyard_az boards work-item show --org https://dev.azure.com/example-org --detect false >/dev/null 2>"$TMP/error"; result=$?; export AZ_SLEEP=0; unset APEXYARD_GH_CALL_TIMEOUT; [ "$result" = 124 ]'
check 'AC7 nested GitLab key and parser guard' '[ "$(tracker_issue_kind grp/sub/repo)" = glab ] && tracker_label_ensure org/team/repo label && ! test -s "$TMP/wrong"'
check 'AC6 WIQL rejects control and bad date' 'fixture; tracker_view 12 org/team/repo >/dev/null && cp "$AZ_LOG" "$TMP/before" && ! tracker_list org/team/repo "search=$(printf "bad\nvalue")" && ! tracker_list org/team/repo since=not-a-date && ! tracker_list org/team/repo since=2026-02-31 && cmp "$AZ_LOG" "$TMP/before"'
check 'AC1 invalid organization and alias' 'fixture; tracker_view 12 org/team/repo >/dev/null && cp "$TMP/registry" "$TMP/original" && sed "s/azure_organization: example-org/azure_organization: https:\/\/dev.azure.com\/org/" "$TMP/original" > "$TMP/registry" && ! tracker_view 12 org/team/repo 2>"$TMP/error" && grep -Eq azure_organization "$TMP/error"; result=$?; cp "$TMP/original" "$TMP/registry"; [ "$result" = 0 ]'
check 'Alias guard missing parser uses positive evidence only' 'fixture; tracker_view 12 org/team/repo >/dev/null && mkdir "$TMP/noparser" && for tool in awk grep head jq cat; do ln -s "$(command -v "$tool")" "$TMP/noparser/$tool"; done; PATH="$TMP/noparser"; ! tracker_view 12 org/team/repo 2>"$TMP/error" && grep -q "parser is missing" "$TMP/error" && _tracker_alias_guard grp/sub/repo issue gh && _tracker_alias_guard org/team/unknown issue gh'
check 'Alias guard parse error differs from missing parser' 'fixture; tracker_view 12 org/team/repo >/dev/null && cp "$TMP/registry" "$TMP/original" && printf "broken: [\\n" >> "$TMP/registry" && ! tracker_view 12 org/team/repo 2>"$TMP/error" && grep -Eq "parse error" "$TMP/error"; result=$?; cp "$TMP/original" "$TMP/registry"; [ "$result" = 0 ]'
check 'D7 project override' 'fixture Shipped; cp "$TMP/registry" "$TMP/original"; awk '\''{ print; if ($0 ~ /azure_work_item_type: Issue/) print "      azure_closed_states: Shipped" }'\'' "$TMP/original" > "$TMP/registry"; [ "$(tracker_state 12 org/team/repo)" = CLOSED ]; result=$?; cp "$TMP/original" "$TMP/registry"; [ "$result" = 0 ]'

# Exercise the real nested-group dispatcher for each public issue operation.
test_nested_dispatch() (
  fixture
  tracker_view 12 org/team/repo >/dev/null || return 1
  rm -f "$TMP/wrong"
  glab() {
    printf '%s\n' "$*" >> "$TMP/glab"
    case "$1 $2" in
      'issue view') echo '{"state":"opened","title":"glab","web_url":"https://gitlab.com/grp/sub/repo/-/issues/12","labels":[],"description":"body"}' ;;
      'issue list') echo '[]' ;;
      'issue create') echo 'https://gitlab.com/grp/sub/repo/-/issues/12' ;;
      'mr merge') : ;;
      'mr view') echo '{"merge_commit_sha":"abc"}' ;;
      *) : ;;
    esac
  }
  _tracker_check_private_refs() { return 0; }
  tracker_view 12 grp/sub/repo >/dev/null &&
  tracker_state 12 grp/sub/repo >/dev/null &&
  tracker_create grp/sub/repo title >/dev/null &&
  tracker_list grp/sub/repo >/dev/null &&
  tracker_label_ensure grp/sub/repo label &&
  tracker_review_submit grp/sub/repo 12 comment "$TMP/body" &&
  tracker_pr_merge grp/sub/repo 12 >/dev/null &&
  ! test -s "$TMP/wrong" || return 1
  # With no parser, keep the legacy gh fallback for this nested key.
  mkdir -p "$TMP/noparser2"
  for tool in awk grep head jq cat; do ln -s "$(command -v "$tool")" "$TMP/noparser2/$tool"; done
  # shellcheck disable=SC2123 # Deliberately remove both registry parsers.
  PATH="$TMP/noparser2"
  [ "$(tracker_issue_kind grp/sub/repo)" = gh ] &&
  _tracker_alias_guard grp/sub/repo issue gh &&
  ! tracker_view 12 grp/sub/repo &&
  ! tracker_state 12 grp/sub/repo &&
  ! tracker_create grp/sub/repo title &&
  ! tracker_list grp/sub/repo &&
  tracker_label_ensure grp/sub/repo label &&
  ! tracker_review_submit grp/sub/repo 12 comment "$TMP/body" &&
  ! tracker_pr_merge grp/sub/repo 12 && test -s "$TMP/wrong"
)
check 'AC7 all nested GitLab operations and no-parser fallback' 'test_nested_dispatch'

test_missing_keys() (
  fixture
  tracker_view 12 org/team/repo >/dev/null || return 1
  cp "$TMP/registry" "$TMP/key-original"
  # A global Azure value must not repair a missing registry key.
  _tracker_config_get_or() { case "$1" in .tracker.azure_*) echo GLOBAL-MUST-NOT-APPLY ;; .tracker.kind) echo gh ;; *) echo "${2:-}" ;; esac; }
  local key
  for key in azure_organization azure_project azure_work_item_type; do
    sed "/$key:/d" "$TMP/key-original" > "$TMP/registry"
    cp "$AZ_LOG" "$TMP/key-before"
    if [ "$key" = azure_work_item_type ]; then
      _tracker_check_private_refs() { return 0; }
      tracker_create org/team/repo title >/dev/null 2>"$TMP/error"
    else
      tracker_view 12 org/team/repo >/dev/null 2>"$TMP/error"
    fi
    rc=$?
    cp "$TMP/key-original" "$TMP/registry"
    [ "$rc" = 1 ] && grep -Eq "$key" "$TMP/error" && cmp "$AZ_LOG" "$TMP/key-before" || return 1
  done
)
check 'AC1 each required key fails before a call' 'test_missing_keys'

test_bad_key_type() (
  fixture
  tracker_view 12 org/team/repo >/dev/null || return 1
  cp "$TMP/registry" "$TMP/type-original"
  sed 's/azure_project: Shop Platform/azure_project: [Shop Platform]/' "$TMP/type-original" > "$TMP/registry"
  cp "$AZ_LOG" "$TMP/type-before"
  tracker_view 12 org/team/repo >/dev/null 2>"$TMP/error"
  rc=$?
  cp "$TMP/type-original" "$TMP/registry"
  [ "$rc" = 1 ] && grep -Eq azure_project "$TMP/error" && cmp "$AZ_LOG" "$TMP/type-before"
)
check 'AC1 non-string context fails before a call' 'test_bad_key_type'

test_bad_responses() (
  local operation raw
  fixture
  tracker_view 12 org/team/repo >/dev/null || return 1
  _tracker_check_private_refs() { return 0; }
  rm -f "$TMP/wrong"
  for operation in create list; do
    for raw in '' null '<html>error</html>' '{}' '{bad'; do
      printf '%s' "$raw" > "$AZ_REPLY"
      if [ "$operation" = create ]; then
        if tracker_create org/team/repo title >/dev/null 2>"$TMP/error"; then return 1; fi
      else
        if tracker_list org/team/repo >/dev/null 2>"$TMP/error"; then return 1; fi
      fi
    done
    export AZ_RC=1
    if [ "$operation" = create ]; then
      if tracker_create org/team/repo title >/dev/null; then return 1; fi
    else
      if tracker_list org/team/repo >/dev/null; then return 1; fi
    fi
    export AZ_RC=0
  done
  ! test -s "$TMP/wrong"
)
check 'AC6 create and list reject malformed or failed responses without gh recovery' 'test_bad_responses'

test_flow_and_plural() (
  fixture
  tracker_view 12 org/team/repo >/dev/null || return 1
  local original_path="$PATH"
  cp "$TMP/registry" "$TMP/flow-original"
  sed 's|repo: org/team/repo|repos:\
      - org/team/repo|' "$TMP/flow-original" > "$TMP/registry"
  _tracker_registry_az_evidence "$TMP/registry" org/team/repo issue || return 1
  printf '%s\n' 'projects: [{repo: org/team/repo, tracker: {kind: az}}]' > "$TMP/registry"
  mkdir -p "$TMP/flow-bin"
  for tool in awk grep head jq cat; do ln -s "$(command -v "$tool")" "$TMP/flow-bin/$tool"; done
  # shellcheck disable=SC2123 # Test the documented flow-style residual.
  PATH="$TMP/flow-bin"
  if tracker_view 12 org/team/repo >/dev/null; then return 1; fi
  test -s "$TMP/wrong"
  result=$?
  PATH="$original_path"
  cp "$TMP/flow-original" "$TMP/registry"
  return "$result"
)
check 'Alias plural keys and flow-style residual fail closed' 'test_flow_and_plural'

test_provider_matrix() (
  fixture
  tracker_view 12 org/team/repo >/dev/null || return 1
  cp "$TMP/registry" "$TMP/matrix-original"
  cat >> "$TMP/registry" <<'MATRIX'
  - name: github
    repo: owner/github
    tracker:
      kind: gh
  - name: jira
    repo: org/team/jira
    tracker:
      issue_kind: jira
      review_kind: az
      view_command: 'jira issue view {id} --raw'
MATRIX
  gh() { echo gh >> "$TMP/matrix-gh"; echo '{"state":"OPEN","title":"GitHub","url":"https://github.com/owner/github/issues/12","labels":[],"body":"body"}'; }
  jira() { echo jira >> "$TMP/matrix-jira"; echo '{"self":"https://jira.example/12","fields":{"summary":"Jira","status":{"name":"Open"},"labels":[],"description":"body"}}'; }
  tracker_view 12 owner/github >/dev/null &&
  tracker_review_submit owner/repo 12 comment >/dev/null &&
  tracker_view ENG-12 org/team/jira >/dev/null &&
  ! tracker_review_submit org/team/jira 12 comment 2>"$TMP/error" &&
  grep -Eq 'slice 3' "$TMP/error" && test -s "$TMP/matrix-gh" && test -s "$TMP/matrix-jira" || return 1
  sed 's/issue_kind: gh/issue_kind: glab/' "$TMP/matrix-original" > "$TMP/registry"
  ! tracker_view 12 org/team/unsupported 2>"$TMP/error" &&
  grep -Eq 'issue axis' "$TMP/error" &&
  ! tracker_create org/team/unsupported title &&
  ! tracker_list org/team/unsupported &&
  ! tracker_label_ensure org/team/unsupported label
  result=$?
  cp "$TMP/matrix-original" "$TMP/registry"
  return "$result"
)
check 'AC8 full provider matrix and glab D8' 'test_provider_matrix'

# Round 1: each check runs in a subshell with a fresh call log.
test_file_arg() (
  local field="$1" payload="$2" rc
  fixture
  : > "$AZ_LOG"
  _tracker_check_private_refs() { return 0; }
  case "$field" in
    title) tracker_create org/team/repo "$payload" ;;
    tags) tracker_create org/team/repo title '' "$payload" ;;
    iteration) tracker_create org/team/repo title '' '' "$payload" ;;
    *)
      awk -v key="$field" -v val="$payload" '{if ($1 == key ":") print "      " key ": \047" val "\047"; else print}' "$TMP/registry" > "$TMP/unsafe-registry"
      portfolio_registry() { echo "$TMP/unsafe-registry"; }
      tracker_create org/team/repo title ;;
  esac > "$TMP/out" 2> "$TMP/error"
  rc=$?
  [ "$rc" = 1 ] && grep -Eq 'BLOCKED: Azure file expansion in' "$TMP/error" && ! test -s "$AZ_LOG"
)
for field in title tags iteration azure_project azure_work_item_type azure_organization; do
  for payload in '@~/.config/gh/hosts.yml' 'x=@~/.config/gh/hosts.yml'; do
    check "R1 file expansion $field $payload" 'test_file_arg "$field" "$payload"'
  done
done
check 'R1 description at-sign and AgDR round trip' '
  fixture; printf "%s" "x=@~/.config/gh/hosts.yml
@owner docs/agdr/AgDR-0339-azure.md & &#64;" > "$TMP/body-at"
  : > "$AZ_LOG"
  tracker_create org/team/repo title "$TMP/body-at" >/dev/null &&
  grep -Eq "x=&#64;" "$AZ_LOG" &&
  encoded=$(awk '\''/^<--description>$/ {getline; sub(/^</, ""); sub(/>$/, ""); print}'\'' "$AZ_LOG") &&
  jq --arg body "$encoded" '\''.fields["System.Description"]=$body'\'' "$AZ_REPLY" > "$TMP/encoded" && cp "$TMP/encoded" "$AZ_REPLY" &&
  tracker_view 12 org/team/repo | jq -rj .body > "$TMP/decoded" && cmp "$TMP/body-at" "$TMP/decoded"'
check 'R1 list default state' 'echo "[]" > "$AZ_REPLY"; : > "$AZ_LOG"; tracker_list org/team/repo >/dev/null && grep -Fq "[System.State] NOT IN" "$AZ_LOG"'
check 'R1 inbox author and assignee macros' 'echo "[]" > "$AZ_REPLY"; : > "$AZ_LOG"; tracker_list org/team/repo state=open author=@me assignee=@me >/dev/null && grep -Fq "[System.CreatedBy] = @Me" "$AZ_LOG" && grep -Fq "[System.AssignedTo] = @Me" "$AZ_LOG"'
check 'R1 Azure cap contract' '[ "$(_tracker_page_cap_for_kind az)" = 1000 ]'
check 'R1 1000 rows are truncated' 'fixture; jq "[range(1000) as \$i | .]" "$AZ_REPLY" > "$TMP/thousand"; cp "$TMP/thousand" "$AZ_REPLY"; tracker_list org/team/repo limit=10000 > "$TMP/out" && [ "$TRACKER_LIST_STATUS" = TRUNCATED ]'
test_evidence_shape() (
  local shape="$1"
  case "$shape" in
    crlf) printf 'projects:\r\n  - repo: owner/repo\r\n    tracker:\r\n      issue_kind: az\r\n' ;;
    flat-repos) printf 'projects:\n  - name: azure\n    repos:\n    - owner/repo\n    tracker:\n      issue_kind: az\n' ;;
    earlier-list) printf 'other:\n      - first\nprojects:\n  - repo: grp/sub/repo\n    tracker:\n      kind: glab\n  - repo: owner/repo\n    tracker:\n      issue_kind: az\n' ;;
  esac > "$TMP/shape"
  if [ "$shape" = earlier-list ]; then
    _tracker_registry_parse_status() { return 2; }
    portfolio_registry() { echo "$TMP/shape"; }
    _tracker_alias_guard grp/sub/repo issue gh && _tracker_registry_az_evidence "$TMP/shape" owner/repo issue
  else
    _tracker_registry_az_evidence "$TMP/shape" owner/repo issue
  fi
)
for shape in crlf flat-repos earlier-list; do
  check "R1 evidence $shape" 'test_evidence_shape "$shape"'
done

echo "$failures failed"
[ "$failures" = 0 ]
