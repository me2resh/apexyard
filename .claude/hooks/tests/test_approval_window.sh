#!/bin/bash
# Tests for approval windows (me2resh/apexyard#2270, AgDR-0341).
#
# Covers the ticket scenarios:
#   - happy path: a qualifying PR merges inside the window, with evidence
#   - forged window: a model write is blocked, and a malformed record allows nothing
#   - expired window
#   - excluded path (also through a rename), held in the report with the reason
#   - new commit after Rex
#   - red CI and no CI
#   - wrong repo and a repo that has not opted in
#   - release and sync PRs
#   - revoke and report
# plus the recorder rules (exact label, 12-hour limit, timeout) and command
# shapes (--auto, --admin).
#
# gh is a stub. Each sandbox is a full copy of .claude/hooks so the gate,
# the recorder and the report run exactly as shipped.

set -u

# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"

SRC_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
# shellcheck source=/dev/null
. "$SRC_ROOT/.claude/hooks/_lib-review-markers.sh"
# shellcheck source=/dev/null
. "$SRC_ROOT/.claude/hooks/_lib-approval-window.sh"

PASS=0
FAIL=0
FAILED_CASES=""

HEAD_SHA="abcdef1234567890abcdef1234567890abcdef12"
OLD_SHA="1111111111111111111111111111111111111111"
REPO="me2resh/apexyard"
OTHER="me2resh/other"

pass() { echo "PASS [$1]"; PASS=$((PASS + 1)); }
fail() { echo "FAIL [$1]: $2" >&2; FAIL=$((FAIL + 1)); FAILED_CASES="${FAILED_CASES}$1; "; }

make_template() {
  local sb
  sb=$(mktemp -d) || return 1
  mkdir -p "$sb/gitdir/objects" "$sb/gitdir/refs/heads"
  printf 'ref: refs/heads/main\n' > "$sb/gitdir/HEAD"
  printf '[core]\n\trepositoryformatversion = 0\n\tbare = false\n' > "$sb/gitdir/config"
  : > "$sb/.apexyard-fork"
  : > "$sb/onboarding.yaml"
  : > "$sb/apexyard.projects.yaml"
  (
    cd "$sb" || exit 1
    export GIT_DIR="$sb/gitdir" GIT_WORK_TREE="$sb"
    git config user.email t@t
    git config user.name t
    git add onboarding.yaml
    git commit -q -m init
  ) || return 1
  mkdir -p "$sb/.claude/session/reviews" "$sb/bin" "$sb/.claude/skills/approve-window/scripts"
  cp "$SRC_ROOT/.claude/project-config.defaults.json" "$sb/.claude/project-config.defaults.json"
  cp "$SRC_ROOT/.claude/skills/approve-window/scripts/report.sh" "$sb/.claude/skills/approve-window/scripts/report.sh"
  cat > "$sb/bin/gh" <<'EOF'
#!/bin/bash
sb=${0%/bin/gh}
m() { cat "$sb/mock/$1" 2>/dev/null; }
args="$*"
case "$args" in
  "api graphql"*)
    [ -f "$sb/mock/graphql_fail" ] && exit 1
    jq -n --arg head "$(m head)" --arg viewer "$(m viewer)" \
      --argjson reviews "$(m reviews)" --argjson comments "$(m comments)" \
      '{data:{viewer:{login:$viewer},repository:{pullRequest:{headRefOid:$head,
        reviews:{pageInfo:{hasPreviousPage:false},nodes:$reviews},
        comments:{pageInfo:{hasPreviousPage:false},nodes:$comments}}}}}'
    ;;
  *"pr view"*"headRefOid"*) m head ;;
  *"pr view"*"baseRefName"*) echo dev ;;
  *"pr view"*"headRefName"*) m head_ref ;;
  *"pr view"*"--json state"*) m state_word ;;
  *"pr checks"*)
    m checks
    exit "$(m checks_rc)"
    ;;
  *"api"*"/compare/"*) m behind ;;
  *"api"*"/pulls/"*"/files"*)
    [ -f "$sb/mock/files_fail" ] && exit 1
    m files
    ;;
  *"api"*"/pulls/"*)
    jq -cn --arg sha "$(m head)" --arg ref "$(m head_ref)" --arg title "$(m title)" \
      --argjson n "$(m changed)" \
      '{state:"open",head:{sha:$sha,ref:$ref},base:{ref:"dev"},title:$title,changed_files:$n}'
    ;;
  *) ;;
esac
exit 0
EOF
  chmod +x "$sb/bin/gh"
  printf '%s' "$sb"
}

TEMPLATE=$(make_template) || { echo "FAIL: template" >&2; exit 1; }
# One read-only copy of the shipped hooks. Each sandbox links to it, so a
# case costs one small copy, not a copy of every hook.
HOOKS_COPY=$(mktemp -d) || exit 1
cp -R "$SRC_ROOT/.claude/hooks/." "$HOOKS_COPY/" || exit 1
rm -rf "$HOOKS_COPY/tests"
trap 'rm -rf "$TEMPLATE" "$HOOKS_COPY"' EXIT

# new_sb: a qualifying PR by default.
new_sb() {
  local sb
  sb=$(mktemp -d) || return 1
  cp -R "$TEMPLATE/." "$sb" || return 1
  ln -s "$HOOKS_COPY" "$sb/.claude/hooks" || return 1
  mkdir -p "$sb/mock"
  printf '%s' "$HEAD_SHA" > "$sb/mock/head"
  printf 'feature/GH-1-thing' > "$sb/mock/head_ref"
  printf 'feat(#1): add a thing' > "$sb/mock/title"
  printf '1' > "$sb/mock/changed"
  printf '[{"filename":"src/app.ts"}]' > "$sb/mock/files"
  printf '0' > "$sb/mock/behind"
  printf 'build\tpass\t1m\thttps://example.invalid\ntest\tpass\t2m\thttps://example.invalid\n' > "$sb/mock/checks"
  printf '0' > "$sb/mock/checks_rc"
  printf 'MERGED' > "$sb/mock/state_word"
  printf 'operator' > "$sb/mock/viewer"
  printf '[]' > "$sb/mock/comments"
  opt_in "$sb" "$REPO" "$OTHER"
  rex_at "$sb" 42 "$HEAD_SHA" "$REPO"
  set_reviews "$sb" "$(review_node rex 42 "$HEAD_SHA" APPROVED)"
  printf '%s' "$sb"
}

# review_body <rex|hakim> <pr> <sha> <verdict>: the agent output format.
# shellcheck disable=SC2016 # Markdown backticks, not command substitution.
review_body() {
  local who="$1" pr="$2" sha="$3" verdict="$4"
  if [ "$who" = rex ]; then
    printf 'Not covered by the checks: None\nImportant 0 | Nit 0 | Pre-existing 0\n## Code Review: PR #%s\n**Commit**: `%s`\n\n### Verdict\n**%s**\nNot covered by the checks: None\n\n---\n🤖 Reviewed by Rex (Code Reviewer Agent)\n📌 Reviewed commit: `%s`\n' "$pr" "$sha" "$verdict" "$sha"
  else
    printf '## Security Review: PR #%s\n\n**Commit**: `%s`\n\n### Verdict\n**%s**\nNot covered by the checks: None\n\n---\n🛡️ Reviewed by Hakim (Security Auditor)\n📌 Reviewed commit: `%s`\n' "$pr" "$sha" "$verdict" "$sha"
  fi
}

# review_node <rex|hakim> <pr> <sha> <verdict> [login] [typename] [edited] [time]
review_node() {
  jq -cn --arg body "$(review_body "$1" "$2" "$3" "$4")" --arg sha "$3" \
    --arg login "${5:-operator}" --arg type "${6:-User}" --arg edited "${7:-}" \
    --arg t "${8:-2026-12-09T10:00:00Z}" '
    {body:$body, state:"COMMENTED", author:{login:$login,__typename:$type},
     authorAssociation:"OWNER", createdAt:$t, submittedAt:$t,
     lastEditedAt:(if $edited == "" then null else $edited end),
     url:"https://example.invalid/r", commit:{oid:$sha}}'
}

# set_reviews <sb> <node>...: the posted reviews the forge returns.
set_reviews() {
  local sb="$1"
  shift
  if [ "$#" = 0 ]; then printf '[]' > "$sb/mock/reviews"; return; fi
  printf '%s\n' "$@" | jq -cs . > "$sb/mock/reviews"
}

# qa_comment <sha> <status> [association] [login] [time]
qa_comment() {
  jq -cn --arg body "$(printf '## Pre-merge QA (Salim)\n\nResults.\n\n<!-- apexyard-pre-merge-qa: sha=%s status=%s -->' "$1" "$2")" \
    --arg a "${3:-OWNER}" --arg login "${4:-salim-runner}" --arg t "${5:-2026-12-09T11:00:00Z}" '
    {body:$body, author:{login:$login,__typename:"User"}, authorAssociation:$a,
     createdAt:$t, lastEditedAt:null, url:"https://example.invalid/c"}'
}

set_comments() {
  local sb="$1"
  shift
  if [ "$#" = 0 ]; then printf '[]' > "$sb/mock/comments"; return; fi
  printf '%s\n' "$@" | jq -cs . > "$sb/mock/comments"
}

# works_required <sb> <true|false>: a registry entry for REPO.
works_required() {
  printf 'projects:\n  - name: apexyard\n    repo: %s\n    works_check:\n      required: %s\n      kind: web\n' "$REPO" "$2" > "$1/apexyard.projects.yaml"
}

opt_in() {
  local sb="$1"
  shift
  jq -n --args '{merge:{approval_window:{repos:$ARGS.positional}}}' "$@" > "$sb/.claude/project-config.json"
}

rex_at() {
  local sb="$1" pr="$2" sha="$3" repo="${4:-$REPO}"
  printf '%s\n' "$sha" > "$(review_marker_path "$repo" "$pr" rex "$sb")"
}

in_sb() {
  local sb="$1"
  shift
  ( cd "$sb" && export GIT_DIR="$sb/gitdir" GIT_WORK_TREE="$sb" PATH="$sb/bin:$PATH" && "$@" )
}

# record_via_hook <sb> <question> <answer> [extra-json]
record_via_hook() {
  local sb="$1" q="$2" a="$3" payload
  payload=$(jq -nc --arg q "$q" --arg a "$a" '{
    tool_name:"AskUserQuestion",
    tool_input:{questions:[{question:$q}]},
    tool_response:{answers:{($q):$a}}
  }')
  in_sb "$sb" bash -c 'bash .claude/hooks/record-menu-approval.sh' <<< "$payload" 2>"$sb/rec.err" >/dev/null
}

# open_window <sb> <repos> [answer]: the human's answer is the length.
open_window() {
  local sb="$1" repos="$2" answer="${3:-4 h}"
  record_via_hook "$sb" "Approve merge window for ${repos}?" "$answer"
}

# window_length <sb>: expires_at minus created_at, in seconds.
window_length() {
  local f c e
  f="$1/.claude/session/approval-windows/$(window_id "$1").window"
  c=$(approval_window_epoch "$(sed -n 's/^created_at=//p' "$f")")
  e=$(approval_window_epoch "$(sed -n 's/^expires_at=//p' "$f")")
  echo $((e - c))
}

window_list() {
  local f
  for f in "$1"/.claude/session/approval-windows/*.window; do
    [ -e "$f" ] && basename "$f" .window
  done
}
window_files() { window_list "$1" | grep -c .; }
window_id() { window_list "$1" | head -1; }

# merge <sb> <pr> [repo] [extra flags]
# The merge is pinned to the mock head with --match-head-commit unless
# mock/pin holds other pin text (an empty file means no pin).
merge() {
  local sb="$1" pr="$2" repo="${3:-$REPO}" extra="${4:-}" input pin
  if [ -f "$sb/mock/pin" ]; then
    pin=$(cat "$sb/mock/pin")
  else
    pin=" --match-head-commit $(cat "$sb/mock/head")"
  fi
  input=$(jq -nc --arg c "gh pr merge $pr --repo $repo --squash$extra$pin" '{tool_name:"Bash",tool_input:{command:$c}}')
  in_sb "$sb" bash -c 'bash .claude/hooks/block-unreviewed-merge.sh' <<< "$input" 2>"$sb/gate.err" >/dev/null
}

expect_merge() {
  local label="$1" want="$2" regex="$3" sb="$4"
  shift 4
  merge "$sb" "$@"
  local rc=$?
  if [ "$rc" != "$want" ]; then
    fail "$label" "want rc=$want got $rc: $(head -c 400 "$sb/gate.err")"
    return
  fi
  if [ -n "$regex" ] && ! grep -qE "$regex" "$sb/gate.err"; then
    fail "$label" "stderr did not match /$regex/: $(head -c 400 "$sb/gate.err")"
    return
  fi
  pass "$label"
}

evidence() { cat "$1"/.claude/session/approval-windows/*.evidence.jsonl 2>/dev/null; }

# Hand-written fixture record. The test plays the forger or the clock.
write_fixture() {
  local sb="$1" created_epoch="$2" exp_epoch="$3" repos="$4" by="${5:-user}" created id dir
  created=$(approval_window_iso "$created_epoch")
  id="$(printf '%s' "$created" | tr -d ':-')-abc123"
  dir="$sb/.claude/session/approval-windows"
  mkdir -p "$dir"
  {
    printf 'window_id=%s\n' "$id"
    printf 'repos=%s\n' "$repos"
    printf 'expires_at=%s\n' "$(approval_window_iso "$exp_epoch")"
    printf 'created_at=%s\n' "$created"
    printf 'approved_by=%s\n' "$by"
    printf 'approval_channel=menu\n'
    printf 'record_version=1\n'
    printf 'conditions=%s\n' "$APPROVAL_WINDOW_CONDITIONS"
  } > "$dir/$id.window"
}

NOW=$(date -u +%s)

# --- Recorder -----------------------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
if [ "$(window_files "$sb")" = 1 ] && [ "$(approval_window_status "$sb/.claude/session/approval-windows/$(window_id "$sb").window")" = active ]; then
  pass "recorder writes an active window from the menu answer"
else
  fail "recorder writes an active window from the menu answer" "$(cat "$sb/rec.err")"
fi
rm -rf "$sb"

# Each preset sets the length the human chose.
for preset in "1 h:3600" "4 h:14400" "8 h:28800" "12 h:43200"; do
  sb=$(new_sb)
  open_window "$sb" "$REPO" "${preset%%:*}"
  if [ "$(window_files "$sb")" = 1 ] && [ "$(window_length "$sb")" = "${preset##*:}" ]; then
    pass "preset ${preset%%:*} records a ${preset##*:}s window"
  else
    fail "preset ${preset%%:*} records a ${preset##*:}s window" "$(cat "$sb/rec.err")"
  fi
  rm -rf "$sb"
done

# Custom values.
for custom in "90m:5400" "6h:21600" "45 m:2700"; do
  sb=$(new_sb)
  open_window "$sb" "$REPO" "${custom%%:*}"
  if [ "$(window_files "$sb")" = 1 ] && [ "$(window_length "$sb")" = "${custom##*:}" ]; then
    pass "custom ${custom%%:*} records a ${custom##*:}s window"
  else
    fail "custom ${custom%%:*} records a ${custom##*:}s window" "$(cat "$sb/rec.err")"
  fi
  rm -rf "$sb"
done

# "until HH:MM" local time: 30 minutes from now, unless that crosses midnight.
until_epoch=$((NOW + 1800))
if [ "$(date -r "$until_epoch" +%Y-%m-%d 2>/dev/null || date -d "@$until_epoch" +%Y-%m-%d)" = \
     "$(date -r "$NOW" +%Y-%m-%d 2>/dev/null || date -d "@$NOW" +%Y-%m-%d)" ]; then
  hhmm=$(date -r "$until_epoch" +%H:%M 2>/dev/null || date -d "@$until_epoch" +%H:%M)
  sb=$(new_sb)
  open_window "$sb" "$REPO" "until $hhmm"
  len=$(window_length "$sb" 2>/dev/null)
  if [ "$(window_files "$sb")" = 1 ] && [ "$len" -gt 1500 ] && [ "$len" -le 1800 ]; then
    pass "custom until $hhmm records a window to that local time"
  else
    fail "custom until $hhmm records a window to that local time" "len=$len $(cat "$sb/rec.err")"
  fi
  rm -rf "$sb"
else
  echo "SKIP [custom until HH:MM]: 30 minutes from now crosses local midnight"
fi

# refused <label> <answer> <message-regex>
refused() {
  local label="$1" answer="$2" regex="$3" sb
  sb=$(new_sb)
  open_window "$sb" "$REPO" "$answer"
  if [ "$(window_files "$sb")" = 0 ] && grep -qE "$regex" "$sb/rec.err"; then
    pass "$label"
  else
    fail "$label" "files=$(window_files "$sb") err=$(cat "$sb/rec.err")"
  fi
  rm -rf "$sb"
}
refused "13h is refused as over 12 hours" "13h" "more than 12 hours"
refused "721m is refused as over 12 hours" "721m" "more than 12 hours"
refused "0h is refused as zero" "0h" "is zero"
refused "a negative value is refused" "-2h" "not a valid length"
refused "an unparseable value is refused" "tonight please" "not a valid length"
refused "the old approve label is not a length" "Approve merge window" "not a valid length"
refused "until 25:00 is refused" "until 25:00" "not a valid length"
past_epoch=$((NOW - 120))
if [ "$(date -r "$past_epoch" +%Y-%m-%d 2>/dev/null || date -d "@$past_epoch" +%Y-%m-%d)" = \
     "$(date -r "$NOW" +%Y-%m-%d 2>/dev/null || date -d "@$NOW" +%Y-%m-%d)" ]; then
  refused "until a past time is refused" "until $(date -r "$past_epoch" +%H:%M 2>/dev/null || date -d "@$past_epoch" +%H:%M)" "already past"
else
  echo "SKIP [until a past time]: two minutes ago was yesterday"
fi

sb=$(new_sb)
open_window "$sb" "$REPO" "Not yet"
[ "$(window_files "$sb")" = 0 ] && pass "Not yet writes nothing" || fail "Not yet writes nothing" "file written"
rm -rf "$sb"

sb=$(new_sb)
record_via_hook "$sb" "Approve merge window for ${REPO} until 2026-12-10T08:00:00Z?" "8 h"
[ "$(window_files "$sb")" = 0 ] && pass "a question that carries a length writes nothing" || fail "a question that carries a length writes nothing" "file written"
rm -rf "$sb"

sb=$(new_sb)
q="Approve merge window for ${REPO}? Also merge everything"
record_via_hook "$sb" "$q" "4 h"
[ "$(window_files "$sb")" = 0 ] && pass "question with extra text writes nothing" || fail "question with extra text writes nothing" "file written"
rm -rf "$sb"

sb=$(new_sb)
q="Approve merge window for ${REPO}?"
payload=$(jq -nc --arg q "$q" '{tool_name:"AskUserQuestion",tool_input:{questions:[{question:$q}]},tool_response:{answers:{($q):"4 h"},afkTimeoutMs:1000}}')
in_sb "$sb" bash -c 'bash .claude/hooks/record-menu-approval.sh' <<< "$payload" >/dev/null 2>&1
[ "$(window_files "$sb")" = 0 ] && pass "menu timeout writes nothing" || fail "menu timeout writes nothing" "file written"
rm -rf "$sb"

# --- Happy path ------------------------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
expect_merge "qualifying PR merges inside the window" 0 "EVIDENCE: approval window" "$sb" 42
ev=$(evidence "$sb")
if printf '%s' "$ev" | jq -e --arg sha "$HEAD_SHA" 'select(.decision == "allowed" and .pr == 42 and .sha == $sha and (.window_id | length) > 0 and .checks.ci_green and .checks.rex_at_head and .checks.no_excluded_path and .checks.not_behind and .checks.not_release_or_sync and .checks.repo_opted_in and .checks.merge_pinned_to_head and .checks.rex_posted_at_head and .checks.hakim_for_security and .checks.qa_pass_when_required)' >/dev/null; then
  pass "window merge writes an evidence record"
else
  fail "window merge writes an evidence record" "$ev"
fi
rm -rf "$sb"

# A PR opened after the window started is still covered.
sb=$(new_sb)
open_window "$sb" "$REPO"
rex_at "$sb" 77 "$HEAD_SHA"
set_reviews "$sb" "$(review_node rex 77 "$HEAD_SHA" APPROVED)"
expect_merge "a PR opened after the window starts is covered" 0 "" "$sb" 77
rm -rf "$sb"

# No window and no human marker: the existing block stays.
sb=$(new_sb)
expect_merge "no window keeps the per-PR block" 2 "no CEO approval marker" "$sb" 42
rm -rf "$sb"

# --- Forged window -----------------------------------------------------------

GUARD="$SRC_ROOT/.claude/hooks/block-forged-menu-approval.sh"
guard_rc() { printf '%s' "$1" | bash "$GUARD" >/dev/null 2>&1; echo $?; }
WPATH="/x/.claude/session/approval-windows/20261209T220000Z-abc123.window"

p=$(jq -nc --arg p "$WPATH" '{tool_name:"Write",tool_input:{file_path:$p,content:"window_id=x"}}')
[ "$(guard_rc "$p")" = 2 ] && pass "model Write of a window record is blocked" || fail "model Write of a window record is blocked" "allowed"
p=$(jq -nc --arg p "$WPATH" '{tool_name:"Edit",tool_input:{file_path:$p,old_string:"a",new_string:"b"}}')
[ "$(guard_rc "$p")" = 2 ] && pass "model Edit of a window record is blocked" || fail "model Edit of a window record is blocked" "allowed"
for c in "cat > $WPATH <<'EOF'
repos=me2resh/apexyard
EOF" "cp /tmp/forged.window $WPATH" "printf 'x' >> $WPATH" "rm -f $WPATH" \
         "mv /tmp/f .claude/session/approval-windows/" \
         "source .claude/hooks/_lib-approval-window.sh; approval_window_write_record d r e" \
         "source .claude/hooks/_lib-approval-window.sh; approval_window_create d r 12h"; do
  p=$(jq -nc --arg c "$c" '{tool_name:"Bash",tool_input:{command:$c}}')
  [ "$(guard_rc "$p")" = 2 ] && pass "model Bash write is blocked: ${c:0:40}" || fail "model Bash write is blocked: ${c:0:40}" "allowed"
done
p=$(jq -nc '{tool_name:"Bash",tool_input:{command:"ls .claude/session/approval-windows/"}}')
[ "$(guard_rc "$p")" = 0 ] && pass "reading the window directory is allowed" || fail "reading the window directory is allowed" "blocked"
p=$(jq -nc '{tool_name:"Bash",tool_input:{command:"bash .claude/skills/approve-window/scripts/report.sh"}}')
[ "$(guard_rc "$p")" = 0 ] && pass "running the report is allowed" || fail "running the report is allowed" "blocked"

sb=$(new_sb)
write_fixture "$sb" "$NOW" $((NOW + 3600)) "$REPO" model
expect_merge "forged record with approved_by=model allows nothing" 2 "invalid or unreadable" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
write_fixture "$sb" "$NOW" $((NOW + 3600)) "$REPO" model
expect_merge "a malformed record blocks even a valid window" 2 "invalid or unreadable" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
write_fixture "$sb" "$NOW" $((NOW + 13 * 3600)) "$REPO"
expect_merge "a record longer than 12h is invalid" 2 "invalid or unreadable" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
write_fixture "$sb" "$NOW" $((NOW + 3600)) "$REPO"
printf 'extra_repo=me2resh/other\n' >> "$sb"/.claude/session/approval-windows/*.window
expect_merge "a record with an unknown key is invalid" 2 "invalid or unreadable" "$sb" 42
rm -rf "$sb"

# --- Expired ---------------------------------------------------------------

sb=$(new_sb)
write_fixture "$sb" $((NOW - 5 * 3600)) $((NOW - 3600)) "$REPO"
expect_merge "expired window blocks" 2 "is expired" "$sb" 42
rm -rf "$sb"

# --- Excluded path -----------------------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
printf '2' > "$sb/mock/changed"
printf '[{"filename":"src/app.ts"},{"filename":".claude/hooks/block-unreviewed-merge.sh"}]' > "$sb/mock/files"
expect_merge "excluded path blocks" 2 "excluded path \(.claude/hooks/" "$sb" 42
report=$(in_sb "$sb" bash .claude/skills/approve-window/scripts/report.sh 2>&1)
if printf '%s' "$report" | grep -q "me2resh/apexyard#42 | held" && printf '%s' "$report" | grep -q "excluded path"; then
  pass "report lists the excluded-path PR as held with the reason"
else
  fail "report lists the excluded-path PR as held with the reason" "$report"
fi
rm -rf "$sb"

# The floor itself, checked through the library (the gate path above uses it).
for path in .github/workflows/ci.yml infra/main.tf deploy/app.yaml .env.production config/prod.pem \
            .claude/settings.json .claude/settings.local.json .claude/rules/x.md .claude/skills/a/SKILL.md \
            .claude/agents/a.md .claude/project-config.json Dockerfile pkg/.CLAUDE/Hooks/x.sh \
            CLAUDE.md docs/CLAUDE.md AGENTS.md pkg/agents.md .mcp.json .github/scripts/release.sh \
            config/secrets/prod.yaml secrets/db.json .gitlab-ci.yml .gitlab/ci/build.yml \
            .circleci/config.yml azure-pipelines.yml bitbucket-pipelines.yml Jenkinsfile \
            ci/Jenkinsfile.prod .github/dependabot.yml; do
  approval_window_excluded_path "$path" && pass "excluded path: $path" || fail "excluded path: $path" "not excluded"
done
for path in src/app.ts docs/guide.md README.md src/author.ts docs/agents-guide.md; do
  approval_window_excluded_path "$path" && fail "ordinary path: $path" "excluded" || pass "ordinary path: $path"
done
sb=$(new_sb)
open_window "$sb" "$REPO"
printf '[{"filename":"infra/main.tf"}]' > "$sb/mock/files"
expect_merge "excluded path blocks: infra/main.tf through the gate" 2 "excluded path" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
printf '[{"filename":"docs/hooks.md","previous_filename":".claude/hooks/x.sh"}]' > "$sb/mock/files"
expect_merge "rename out of an excluded path blocks" 2 "excluded path" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
printf '3' > "$sb/mock/changed"
expect_merge "incomplete file list blocks" 2 "incomplete" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
: > "$sb/mock/files_fail"
expect_merge "file read failure blocks" 2 "changed-file read failed" "$sb" 42
rm -rf "$sb"

# --- New commit after Rex ----------------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
rex_at "$sb" 42 "$OLD_SHA"
expect_merge "new commit after Rex blocks" 2 "HEAD is now|Rex approved" "$sb" 42
rm -rf "$sb"

# --- Red CI ------------------------------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
printf 'build\tpass\t1m\tu\ntest\tfail\t2m\tu\n' > "$sb/mock/checks"
printf '1' > "$sb/mock/checks_rc"
expect_merge "red CI blocks" 2 "CI is not green" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
printf 'build\tpending\t1m\tu\n' > "$sb/mock/checks"
printf '8' > "$sb/mock/checks_rc"
expect_merge "pending CI blocks" 2 "CI is not green" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
printf "no checks reported on the 'x' branch\n" > "$sb/mock/checks"
printf '1' > "$sb/mock/checks_rc"
expect_merge "no CI blocks" 2 "CI is not green" "$sb" 42
rm -rf "$sb"

# --- Behind --------------------------------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
printf '3' > "$sb/mock/behind"
expect_merge "behind base blocks" 2 "behind its base" "$sb" 42
rm -rf "$sb"

# --- Wrong repo and not opted in ---------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
rex_at "$sb" 42 "$HEAD_SHA" "$OTHER"
expect_merge "window for repo A does not cover repo B" 2 "no CEO approval marker" "$sb" 42 "$OTHER"
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
opt_in "$sb" "$OTHER"
expect_merge "repo without the opt-in blocks" 2 "not opted in" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
rm -f "$sb/.claude/project-config.json"
expect_merge "default config (no opt-in) blocks" 2 "not opted in" "$sb" 42
rm -rf "$sb"

# --- Release and sync ----------------------------------------------------------

for ref_title in "release/v6.1.0|chore: cut" "feature/x|release(v6.1.0): ship" \
                 "sync/main-to-dev-after-v6.1.0|chore: sync" "feature/y|sync(upstream): pull" \
                 "dev|chore: promote dev"; do
  sb=$(new_sb)
  open_window "$sb" "$REPO"
  printf '%s' "${ref_title%%|*}" > "$sb/mock/head_ref"
  printf '%s' "${ref_title#*|}" > "$sb/mock/title"
  # A sync branch with --squash stops at the existing sync guard first.
  expect_merge "release or sync PR blocks: ${ref_title}" 2 "release or sync|Sync PR" "$sb" 42
  rm -rf "$sb"
done

# --- Command shape ---------------------------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
expect_merge "--auto is not a window merge" 2 "auto or --admin" "$sb" 42 "$REPO" " --auto"
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
expect_merge "--admin is not a window merge" 2 "auto or --admin" "$sb" 42 "$REPO" " --admin"
rm -rf "$sb"

# --- New default excluded paths through the gate ------------------------------------

for path in CLAUDE.md AGENTS.md .mcp.json .github/scripts/x.sh config/secrets/app.json .gitlab-ci.yml; do
  sb=$(new_sb)
  open_window "$sb" "$REPO"
  jq -cn --arg f "$path" '[{filename:$f}]' > "$sb/mock/files"
  expect_merge "excluded path blocks through the gate: $path" 2 "excluded path" "$sb" 42
  rm -rf "$sb"
done

# --- CI state field (Rex nit 5) -------------------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
printf 'fail-fast-lint\tpass\t1m\tu\n' > "$sb/mock/checks"
expect_merge "a passing check named fail-fast is green" 0 "EVIDENCE" "$sb" 42
rm -rf "$sb"

# --- Merge pinned to the checked head -------------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
: > "$sb/mock/pin"
expect_merge "an unpinned merge holds" 2 "not pinned to the checked head" "$sb" 42
ev=$(evidence "$sb")
if printf '%s' "$ev" | jq -e 'select(.decision == "held" and (.checks.merge_pinned_to_head | not) and .checks.session_merge)' >/dev/null; then
  pass "an unpinned merge writes a held record with the pin check false"
else
  fail "an unpinned merge writes a held record with the pin check false" "$ev"
fi
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
printf ' --match-head-commit %s' "$OLD_SHA" > "$sb/mock/pin"
expect_merge "a merge pinned to another SHA holds" 2 "not pinned" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
# shellcheck disable=SC2016
printf ' --match-head-commit "$HEAD"' > "$sb/mock/pin"
expect_merge "a pin through a shell variable holds" 2 "not pinned" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
printf ' --match-head-commit=%s' "$HEAD_SHA" > "$sb/mock/pin"
expect_merge "a pin in --flag=value form merges" 0 "EVIDENCE" "$sb" 42
rm -rf "$sb"

if approval_window_merge_pin "gh pr merge 1 --match-head-commit $HEAD_SHA --match-head-commit $OLD_SHA" "$HEAD_SHA"; then
  fail "two different pins are not a pin" "accepted"
else
  pass "two different pins are not a pin"
fi

# --- Rex posted review on the forge ---------------------------------------------------

rex_case() {
  local label="$1" regex="$2" sb
  shift 2
  sb=$(new_sb)
  open_window "$sb" "$REPO"
  set_reviews "$sb" "$@"
  expect_merge "$label" 2 "$regex" "$sb" 42
  rm -rf "$sb"
}
rex_case "a marker with no posted Rex review holds" "no posted Rex review.*NONE"
rex_case "a posted Rex review at an older commit holds" "no posted Rex review" \
  "$(review_node rex 42 "$OLD_SHA" APPROVED)"
rex_case "a posted Rex CHANGES REQUESTED verdict holds" "NOT_APPROVED" \
  "$(review_node rex 42 "$HEAD_SHA" "CHANGES REQUESTED")"
rex_case "a later Rex review that is not APPROVED holds" "NOT_APPROVED" \
  "$(review_node rex 42 "$HEAD_SHA" APPROVED)" \
  "$(review_node rex 42 "$HEAD_SHA" "CHANGES REQUESTED" operator User "" 2026-12-09T12:00:00Z)"
rex_case "a Rex-format review by another login holds" "no posted Rex review" \
  "$(review_node rex 42 "$HEAD_SHA" APPROVED someone-else)"
rex_case "an edited Rex review holds" "no posted Rex review" \
  "$(review_node rex 42 "$HEAD_SHA" APPROVED operator User 2026-12-09T10:05:00Z)"
rex_case "a review for another PR number holds" "no posted Rex review" \
  "$(review_node rex 41 "$HEAD_SHA" APPROVED)"
rex_case "a Hakim review does not count as Rex" "no posted Rex review" \
  "$(review_node hakim 42 "$HEAD_SHA" APPROVED)"

sb=$(new_sb)
open_window "$sb" "$REPO"
: > "$sb/mock/graphql_fail"
expect_merge "a failed forge read holds" 2 "forge read of reviews" "$sb" 42
rm -rf "$sb"

# review_identity github_app: only the app bot counts.
sb=$(new_sb)
open_window "$sb" "$REPO"
jq '. + {review_identity:{kind:"github_app",app_slug:"rex-app"}}' "$sb/.claude/project-config.json" > "$sb/cfg.tmp" &&
  mv "$sb/cfg.tmp" "$sb/.claude/project-config.json"
expect_merge "github_app mode: an operator-posted Rex review holds" 2 "no posted Rex review" "$sb" 42
set_reviews "$sb" "$(review_node rex 42 "$HEAD_SHA" APPROVED rex-app Bot)"
expect_merge "github_app mode: the app bot's Rex review merges" 0 "EVIDENCE" "$sb" 42
rm -rf "$sb"

# --- Hakim for security trigger paths ---------------------------------------------------

hakim_case() {
  local label="$1" want="$2" regex="$3" sb
  shift 3
  sb=$(new_sb)
  open_window "$sb" "$REPO"
  printf '[{"filename":"src/auth/login.ts"}]' > "$sb/mock/files"
  set_reviews "$sb" "$(review_node rex 42 "$HEAD_SHA" APPROVED)" "$@"
  expect_merge "$label" "$want" "$regex" "$sb" 42
  rm -rf "$sb"
}
hakim_case "a security path without Hakim holds" 2 "security trigger path \(src/auth/login.ts\).*Hakim.*NONE"
hakim_case "a security path with Hakim APPROVED at head merges" 0 "EVIDENCE" \
  "$(review_node hakim 42 "$HEAD_SHA" APPROVED operator User "" 2026-12-09T10:30:00Z)"
hakim_case "a security path with Hakim CHANGES REQUESTED holds" 2 "Hakim.*NOT_APPROVED" \
  "$(review_node hakim 42 "$HEAD_SHA" "CHANGES REQUESTED" operator User "" 2026-12-09T10:30:00Z)"
hakim_case "a security path with Hakim at an older commit holds" 2 "Hakim" \
  "$(review_node hakim 42 "$OLD_SHA" APPROVED operator User "" 2026-12-09T10:30:00Z)"

sb=$(new_sb)
open_window "$sb" "$REPO"
printf '[{"filename":"src/Crypto/keys.ts"}]' > "$sb/mock/files"
expect_merge "a case change does not skip the Hakim check" 2 "security trigger path" "$sb" 42
rm -rf "$sb"

sb=$(new_sb)
open_window "$sb" "$REPO"
printf '[{"filename":"bin/run-pre-push-checks.sh"}]' > "$sb/mock/files"
expect_merge "a trust-chain runner needs Hakim" 2 "security trigger path" "$sb" 42
rm -rf "$sb"

for path in src/auth/x.ts auth lib/crypto/a.go .env.local bin/run-pre-push-checks.sh; do
  approval_window_security_hit "$path" && pass "security trigger: $path" || fail "security trigger: $path" "not a trigger"
done
for path in src/author.ts src/app.ts .claude/hooks/tests/test_x.sh; do
  approval_window_security_hit "$path" && fail "not a security trigger: $path" "trigger" || pass "not a security trigger: $path"
done

# --- Salim pre-merge QA when works_check is required --------------------------------------

qa_case() {
  local label="$1" want="$2" regex="$3" required="$4" sb
  shift 4
  sb=$(new_sb)
  open_window "$sb" "$REPO"
  works_required "$sb" "$required"
  set_comments "$sb" "$@"
  expect_merge "$label" "$want" "$regex" "$sb" 42
  rm -rf "$sb"
}
qa_case "works_check required without a QA stamp holds" 2 "pre-merge QA PASS.*NONE" true
qa_case "works_check required with a QA PASS at head merges" 0 "EVIDENCE" true \
  "$(qa_comment "$HEAD_SHA" PASS)"
qa_case "a later QA FAIL at head holds" 2 "latest: FAIL" true \
  "$(qa_comment "$HEAD_SHA" PASS)" "$(qa_comment "$HEAD_SHA" FAIL OWNER salim-runner 2026-12-09T12:00:00Z)"
qa_case "a QA PASS at another SHA holds" 2 "pre-merge QA PASS" true \
  "$(qa_comment "$OLD_SHA" PASS)"
qa_case "a QA PASS from an outside author holds" 2 "pre-merge QA PASS" true \
  "$(qa_comment "$HEAD_SHA" PASS NONE drive-by)"
qa_case "a QA PASS from the Rex account merges" 0 "EVIDENCE" true \
  "$(qa_comment "$HEAD_SHA" PASS NONE operator)"
qa_case "works_check not required needs no QA stamp" 0 "EVIDENCE" false

sb=$(new_sb)
open_window "$sb" "$REPO"
printf 'projects:\n  - name: [broken\n    works_check: {required: true\n' > "$sb/apexyard.projects.yaml"
expect_merge "an unreadable works_check config holds" 2 "works_check config .* unreadable" "$sb" 42
rm -rf "$sb"

# --- Revoke and report -----------------------------------------------------------

sb=$(new_sb)
open_window "$sb" "$REPO"
wid=$(window_id "$sb")
expect_merge "merge before revoke" 0 "" "$sb" 42
record_via_hook "$sb" "End merge window ${wid}?" "Keep it"
expect_merge "Keep it leaves the window active" 0 "" "$sb" 42
record_via_hook "$sb" "End merge window ${wid}?" "End merge window"
rex_at "$sb" 43 "$HEAD_SHA"
expect_merge "revoked window blocks further merges" 2 "is revoked" "$sb" 43
report=$(in_sb "$sb" bash .claude/skills/approve-window/scripts/report.sh "$wid" 2>&1)
if printf '%s' "$report" | grep -q "| Status | revoked |" &&
   printf '%s' "$report" | grep -q "me2resh/apexyard#42 | merged" &&
   printf '%s' "$report" | grep -q "Ended early"; then
  pass "report after revoke lists the merged PR and the end time"
else
  fail "report after revoke lists the merged PR and the end time" "$report"
fi
rm -rf "$sb"

echo
echo "approval window: $PASS passed, $FAIL failed"
if [ "$FAIL" -gt 0 ]; then
  echo "Failed: $FAILED_CASES" >&2
  exit 1
fi
exit 0
