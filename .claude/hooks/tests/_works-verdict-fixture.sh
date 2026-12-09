#!/bin/bash
# Behaviour tests for the opt-in works gate, AgDR-0335 / #2236.
set -eu
# shellcheck source=/dev/null
. "$(dirname "$0")/_test-session-isolation.sh"
root=$(cd "$(dirname "$0")/../../.." && pwd)
[ -f "$root/.claude/hooks/require-works-verdict.sh" ] || { echo 'FAIL: works gate missing'; exit 1; }
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/.claude" "$scratch/bin"
cp -R "$root/.claude/hooks" "$scratch/.claude/"
cp "$root/.claude/project-config.defaults.json" "$scratch/.claude/"
touch "$scratch/.apexyard-fork"
export WORKS_FIXTURE="$scratch/evidence.json" WORKS_CALLS="$scratch/calls"
export PATH="$scratch/bin:$PATH"
cat > "$scratch/bin/gh" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$WORKS_CALLS"
case "${WORKS_STUB_MODE:-}" in fail) exit 1 ;; stall) sleep 100; exit 1 ;; esac
case "$*" in
  'pr view '*) printf '%040d\n' 1 ;;
  'api graphql '*) cat "$WORKS_FIXTURE" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$scratch/bin/gh"
cd "$scratch"
sha=0000000000000000000000000000000000000001
old=0000000000000000000000000000000000000002
stamp="<!-- apexyard-works: sha=$sha status=WORKS kind=web -->"
body=$(printf '## Pre-merge QA (Salim)\n%s' "$stamp")
# shellcheck source=/dev/null
. "$root/.claude/hooks/_lib-works-verdict.sh"
fixture() {
  jq -n --arg body "$1" '{data:{repository:{pullRequest:{
    comments:{pageInfo:{hasPreviousPage:false},nodes:[{body:$body,
      author:{login:"salim",__typename:"User"},authorAssociation:"MEMBER",
      createdAt:"2026-12-06T12:00:00Z",lastEditedAt:null,url:"https://example.test/comment"}]},
    reviews:{pageInfo:{hasPreviousPage:false},nodes:[]}}}}}' > "$WORKS_FIXTURE"
}
parse_case() {
  fixture "$2"
  result=$(works_latest_stamp "$sha" operator '' < "$WORKS_FIXTURE" | jq -r .status)
  [ "$result" = "$3" ] || { echo "FAIL: $1 ($result)"; exit 1; }
  echo "PASS: $1"
}
registry() {
  cat > apexyard.projects.yaml <<YAML
projects:
  - name: web
    repo: acme/web
    works_check:
      required: ${1:-true}
      kind: ${2:-web}
YAML
}
gate() {
  : > "$WORKS_CALLS"
  rc=0
  output=$(jq -nc --arg c "$2" '{tool_input:{command:$c}}' | /bin/bash .claude/hooks/require-works-verdict.sh 2>&1) || rc=$?
  [ "$rc" = "$3" ] || { echo "FAIL: $1 rc=$rc $output"; exit 1; }
  if [ "${4:-}" = silent ]; then
    [ -z "$output" ] && [ ! -s "$WORKS_CALLS" ] || { echo "FAIL: $1 off path: $output"; exit 1; }
  fi
  case "$output" in
    *'No WORKS verdict'*)
      case "$output" in *'Run /works-check 42.'*) ;; *) echo 'FAIL: missing slice 3 remedy'; exit 1 ;; esac ;;
  esac
  echo "PASS: $1"
}
cmd='gh pr merge 42 --repo acme/web'
case "$WORKS_TEST_GROUP" in
evidence)
parse_case valid "$body" WORKS
parse_case short-sha "${body/$sha/abc}" NONE
parse_case uppercase-sha "${body/$sha/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA}" NONE
parse_case unknown-status "${body/WORKS/PASS}" NONE
parse_case extra-text "$body extra" NONE
parse_case inline "${body/<!--/text <!--}" NONE
parse_case no-heading "$stamp" NONE
parse_case rex-quote "## Rex review
> $body" NONE
parse_case two-stamps "$body
$stamp" NONE
parse_case invalid-second-stamp "$body
<!-- apexyard-works: bad -->" NONE
parse_case reason "${body/ -->/ reason=smoke-only -->}" WORKS

cmd='gh pr merge 42 --repo acme/web'
gate absent-registry "$cmd" 0 silent
printf 'projects: []\n' > apexyard.projects.yaml
gate no-token 'gh pr merge 42' 0 silent
registry false
gate disabled "$cmd" 0 silent
registry true
fixture "$body"
gate works "$cmd" 0
case "$output" in *'EVIDENCE:'*'salim'*'https://example.test/comment'*) ;; *) exit 1 ;; esac
fixture "${body/$sha/$old}"
gate stale "$cmd" 2
fixture ''
gate missing "$cmd" 2
for status in FAIL INCOMPLETE; do
  fixture "${body/WORKS/$status}"
  gate "status-$status" "$cmd" 2
done
fixture "$body"
jq '.data.repository.pullRequest.comments.nodes[0].lastEditedAt="2026-12-06T13:00:00Z"' "$WORKS_FIXTURE" > edit.json
mv edit.json "$WORKS_FIXTURE"
gate edited "$cmd" 2
fixture "$body"
jq '.data.repository.pullRequest.comments.nodes[0].authorAssociation="NONE"' "$WORKS_FIXTURE" > edit.json
mv edit.json "$WORKS_FIXTURE"
gate untrusted "$cmd" 2
fixture "$body"
jq '.data.repository.pullRequest as $p | .data.repository.pullRequest.reviews.nodes=[$p.comments.nodes[0] + {body:($p.comments.nodes[0].body|sub("WORKS";"FAIL")),submittedAt:"2026-12-06T14:00:00Z",createdAt:"2026-12-06T10:00:00Z"}]' "$WORKS_FIXTURE" > edit.json
mv edit.json "$WORKS_FIXTURE"
gate later-review-fail "$cmd" 2
jq '.data.repository.pullRequest.comments.nodes[0].createdAt="2026-12-06T15:00:00Z"' "$WORKS_FIXTURE" > edit.json
mv edit.json "$WORKS_FIXTURE"
gate later-comment-works "$cmd" 0
fixture ''
jq --arg body "$body" '.data.repository.pullRequest.comments.pageInfo.hasPreviousPage=true | .data.repository.pullRequest.reviews.nodes=[.data.repository.pullRequest.comments.nodes[0]+{body:$body,createdAt:"2026-12-06T10:00:00Z",submittedAt:"2026-12-06T11:00:00Z"}]' "$WORKS_FIXTURE" > edit.json
mv edit.json "$WORKS_FIXTURE"
gate truncated-window "$cmd" 2
fixture "$body"
jq '.data.viewer.login="salim" | .data.repository.pullRequest.comments.nodes[0].authorAssociation="NONE"' "$WORKS_FIXTURE" > edit.json
mv edit.json "$WORKS_FIXTURE"
gate rex-operator-account "$cmd" 0
fixture "$body"
printf '{"review_identity":{"kind":"github_app","app_slug":"salim-app[bot]"}}' > .claude/project-config.json
gate app-rejects-operator "$cmd" 2
jq '.data.repository.pullRequest.comments.nodes[0].author={login:"salim-app",__typename:"Bot"}' "$WORKS_FIXTURE" > edit.json
mv edit.json "$WORKS_FIXTURE"
gate app-bot "$cmd" 0
printf '{"review_identity":{"kind":"github_app","app_slug":""}}' > .claude/project-config.json
gate missing-app-slug "$cmd" 2
rm .claude/project-config.json
;;
config)
# A commented example block (as in apexyard.projects.yaml.example) is off.
printf 'projects:\n  - name: web\n    repo: acme/web\n# works_check:\n#   required: true\n' > apexyard.projects.yaml
gate commented-token 'gh pr merge 42' 0 silent
gate commented-token-repo "$cmd" 0 silent
# A repo with no registry entry is not required, even when its name appears
# in another entry's text and another entry turns the check on.
printf 'projects:\n  - name: other\n    repo: acme/other\n    description: "talks to acme/web"\n    works_check:\n      required: true\n      kind: web\n' > apexyard.projects.yaml
gate unregistered-mentioned "$cmd" 0 silent
# Two entries for one repo still block.
printf 'projects:\n  - name: a\n    repo: acme/web\n    works_check:\n      required: true\n      kind: web\n  - name: b\n    repo: acme/web\n' > apexyard.projects.yaml
gate two-entries "$cmd" 2
# A quoted key is a real setting.
printf 'projects:\n  - name: web\n    repo: acme/web\n    "works_check":\n      required: true\n      kind: web\n' > apexyard.projects.yaml
fixture ''
gate quoted-key "$cmd" 2
registry true
registry true native
gate native "$cmd" 0
registry true unknown
gate unknown-kind "$cmd" 2
sed '/kind:/d' apexyard.projects.yaml > edit.yaml
mv edit.yaml apexyard.projects.yaml
gate missing-kind "$cmd" 2
for boolean in yes on True; do
  registry "$boolean"
  fixture ''
  gate "required-$boolean" "$cmd" 2
done
registry true
printf '{"tracker":{"kind":"glab"}}' > .claude/project-config.json
gate unsupported-forge "$cmd" 2
rm .claude/project-config.json
printf '{"errors":[{"message":"denied"}]}' > "$WORKS_FIXTURE"
gate graphql-error "$cmd" 2
printf '{"data":{}}' > "$WORKS_FIXTURE"
gate missing-lists "$cmd" 2
fixture "$body"
printf '{"review_identity":{"kind":"github_app","app_slug":"salim-app"}}' > .claude/project-config.json
mv .claude/project-config.defaults.json defaults.saved
gate missing-identity-defaults "$cmd" 2
[ ! -s "$WORKS_CALLS" ] || exit 1
mv defaults.saved .claude/project-config.defaults.json
rm .claude/project-config.json
registry true
printf '    tracker:\n      review_kind: \"\"\n      kind: glab\n' >> apexyard.projects.yaml
sed 's@repo: acme/web@repo: "https://github.com/Acme/Web.git" # YAML value@' apexyard.projects.yaml > edit.yaml
mv edit.yaml apexyard.projects.yaml
gate normalised-project-forge "$cmd" 2
case "$output" in *'requires GitHub'*) ;; *) echo 'FAIL: normalised forge'; exit 1 ;; esac
[ ! -s "$WORKS_CALLS" ] || exit 1
printf 'projects:\n  - name: web\n    repo: acme/web\n    works_check: false\n' > apexyard.projects.yaml
gate invalid-works-block "$cmd" 2
registry true
mv .claude/hooks/_lib-works-verdict.sh works.saved
gate missing-own-library "$cmd" 2
printf 'projects: []\n' > apexyard.projects.yaml
gate off-without-own-library "$cmd" 0 silent
mv works.saved .claude/hooks/_lib-works-verdict.sh
mv .claude/hooks/_lib-portfolio-paths.sh portfolio.saved
gate broken-portfolio-library "$cmd" 2
mv portfolio.saved .claude/hooks/_lib-portfolio-paths.sh
registry true
registry true
WORKS_STUB_MODE=fail; export WORKS_STUB_MODE
gate forge-failure "$cmd" 2
unset WORKS_STUB_MODE
printf '{"tracker":{"review":{"kind":"glab"}}}' > .claude/project-config.json
gate glab-command 'glab mr merge 42 -R acme/web' 2
rm .claude/project-config.json
;;
repos)
registry true
fixture ''
gate host-prefix 'gh pr merge 42 -R github.com/acme/web' 2
gate capitals 'gh pr merge 42 --repo Acme/Web' 2
gate api 'gh api repos/acme/web/pulls/42/merge -X PUT' 2
gate wrapper 'tracker_pr_merge acme/web 42 squash true' 2
gate missing-pr-number 'gh pr merge --repo acme/web' 2
[ ! -s "$WORKS_CALLS" ] || exit 1
fixture "$body"
gate explicit-pr-url 'gh pr merge https://github.com/Acme/Web/pull/42 --repo acme/web' 0
grep -q '^pr view 42 --repo acme/web ' "$WORKS_CALLS" || exit 1
gate mismatched-pr-url 'gh pr merge https://github.com/acme/other/pull/42 --repo acme/web' 2
[ ! -s "$WORKS_CALLS" ] || exit 1
fixture '' 
gate no-repo 'gh pr merge 42' 2
[ ! -s "$WORKS_CALLS" ] || exit 1
sed 's@repo: acme/web@repo: "https://github.com/Acme/Web.git" # comment@' apexyard.projects.yaml > edit.yaml
mv edit.yaml apexyard.projects.yaml
gate quoted-repo "$cmd" 2
fixture "$body"
gate quoted-repo-works "$cmd" 0
fixture '' 
sed 's@repo:.*@repos: [acme/web, acme/other]@' apexyard.projects.yaml > edit.yaml
mv edit.yaml apexyard.projects.yaml
gate flow-repos "$cmd" 2
sed 's@repos:.*@repos:\n      - acme/web\n      - acme/other@' apexyard.projects.yaml > edit.yaml
mv edit.yaml apexyard.projects.yaml
gate block-repos "$cmd" 2
registry true
cat >> apexyard.projects.yaml <<'YAML'
  - name: other
    repo: acme/other
YAML
gate mixed-off 'gh pr merge 42 --repo acme/other' 0 silent
printf '    malformed: [\n' >> apexyard.projects.yaml
gate mixed-malformed-off 'gh pr merge 42 --repo acme/other' 0 silent
registry true
sed 's@acme/web@acme/web-admin@' apexyard.projects.yaml > edit.yaml
mv edit.yaml apexyard.projects.yaml
gate prefix-collision "$cmd" 0 silent
registry true
git init -q clone
git -C clone remote add origin https://github.com/acme/web.git
gate cd-target 'cd clone && gh pr merge 42' 2
[ -s "$WORKS_CALLS" ] || exit 1
gate cd-url 'cd clone && gh pr merge https://github.com/acme/other/pull/42' 2
[ ! -s "$WORKS_CALLS" ] || exit 1
gate cd-env 'cd clone && GH_REPO=acme/other gh pr merge 42' 2
[ ! -s "$WORKS_CALLS" ] || exit 1
git -C clone remote add upstream https://github.com/acme/other.git
gate cd-upstream 'cd clone && gh pr merge 42' 2
[ ! -s "$WORKS_CALLS" ] || exit 1
git -C clone remote remove upstream
git -C clone config remote.upstream.gh-resolved base
gate cd-default 'cd clone && gh pr merge 42' 2
[ ! -s "$WORKS_CALLS" ] || exit 1
;;
budget)
registry true
# A stall must fail closed within the design budget, using the real timeout.
WORKS_STUB_MODE=stall; export WORKS_STUB_MODE
start=$SECONDS
gate stalled-head "$cmd" 2
elapsed=$((SECONDS-start))
[ "$elapsed" -le 20 ] || { echo "FAIL: gate took ${elapsed}s"; exit 1; }
echo "PASS: stalled head blocked in ${elapsed}s"
# Time the actual dispatcher merge route with every gh call stalled.
# No merge is executed: this payload only invokes the PreToolUse gate.
: > "$WORKS_CALLS"
start=$SECONDS
rc=0
jq -nc --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' > payload.json
/bin/bash .claude/hooks/dispatch-bash.sh < payload.json > route.log 2>&1 || rc=$?
elapsed=$((SECONDS-start))
[ "$rc" = 2 ] && [ "$elapsed" -lt 75 ] && [ -s "$WORKS_CALLS" ] || {
  echo "FAIL: stalled dispatcher rc=$rc elapsed=$elapsed"; cat route.log; exit 1;
}
echo "PASS: stalled dispatcher blocked in ${elapsed}s"
unset WORKS_STUB_MODE
# Wiring must reach the gate after architecture and before the head recheck.
[ "$(grep -c 'APEXYARD_DISPATCH_GATE:.*|require-works-verdict.sh' "$root/.claude/hooks/dispatch-bash.sh")" = 5 ]
grep -q 'run_merge_gate_hook require-works-verdict.sh' "$root/.claude/hooks/dispatch-bash.sh"
grep -q 'gate_item "works verdict"' "$root/bin/apexyard-pr-status"
echo 'PASS: dispatcher and status wiring'
;;
esac
