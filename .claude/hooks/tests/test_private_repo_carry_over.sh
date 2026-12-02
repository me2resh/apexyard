#!/bin/bash
# Tests for the carry-over check with a private managed repository in
# split-portfolio mode (me2resh/apexyard#2195, AgDR-0331).
#
# Layout (all under one temp folder, no network):
#   forge/              the "GitHub" copy of acme-org/example. The gh stub
#                       answers GraphQL and compare calls from it.
#   ops/                the ops fork. Its origin is acme-org/ops. It has none
#                       of the managed project's objects.
#   pf/                 the portfolio repo: registry + workspace/example, a
#                       clone of forge/ whose origin is acme-org/example.
#
# "Private": GIT_CONFIG_COUNT rewrites https://github.com/ to a missing
# folder, so every anonymous fetch fails. Workspace clones use the SSH form
# git@github.com:acme-org/<repo>.git, which that rewrite does not touch. A
# fake GIT_SSH_COMMAND that serves forge/ stands in for the operator's
# credentials.
#
# Fail-before: on 053e2842 the check runs in ops/, finds no objects, and the
# anonymous fetch fails, so every "true" case below gives "unknown" (exit 12
# at approve-merge.sh, exit 2 at the merge gate). Each negative case is
# paired with its positive control, so it fails on 053e2842 too. The
# single-repo cases pass on both commits: they prove no change. The
# multi-repo and bare-slug cases (round 2) also fail on 63499956.

set -u

# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"

SRC_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
LIB="$SRC_ROOT/.claude/hooks/_lib-merge-behind.sh"
APPROVE="$SRC_ROOT/.claude/skills/approve-merge/scripts/approve-merge.sh"

PASS=0
FAIL=0
pass() { printf '  PASS: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL: %s: %s\n' "$1" "$2" >&2; FAIL=$((FAIL + 1)); }

if ! command -v jq >/dev/null 2>&1; then
  echo "SKIP: jq is not installed"
  exit 0
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/private-carry.XXXXXX") || exit 1
T=$(cd "$T" && pwd -P)
trap 'rm -rf "$T"' EXIT

# Keep the developer's own git config out of every git call in this test.
printf '[user]\n\temail = t@example.com\n\tname = t\n' > "$T/gitconfig-base"
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL="$T/gitconfig-base"
# Anonymous fetches from github.com fail ("private repository").
export GIT_CONFIG_COUNT=1
export GIT_CONFIG_KEY_0="url.$T/no-such-forge/.insteadOf"
export GIT_CONFIG_VALUE_0="https://github.com/"
unset GIT_SSH_COMMAND GIT_SSH
WS_URL="git@github.com:acme-org/example.git"
# The operator's SSH access: serve forge/ for any upload-pack request.
mkdir -p "$T/ssh"
cat > "$T/ssh/ok" <<'EOF'
#!/bin/bash
exec git upload-pack "$MOCK_FORGE"
EOF
# No access: the SSH login fails.
printf '#!/bin/bash\necho "Permission denied (publickey)." >&2\nexit 255\n' > "$T/ssh/denied"
chmod +x "$T/ssh/ok" "$T/ssh/denied"

# --- Stub forge ------------------------------------------------------------
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'EOF'
#!/bin/bash
gq() { GIT_CONFIG_COUNT=0 git -C "$MOCK_FORGE" "$@"; }
case "$*" in
  *"--json state,"*)
    jq -cn --arg h "$MOCK_HEAD" '{state:"OPEN",isDraft:false,mergeable:"MERGEABLE",headRefOid:$h,mergeStateStatus:"CLEAN",baseRefName:"main"}'
    exit 0 ;;
  *"--json url,baseRefName"*) echo "https://github.com/acme-org/example/pull/42"; exit 0 ;;
  *"pr view"*"headRefOid"*)     echo "$MOCK_HEAD"; exit 0 ;;
  *"pr view"*"headRefName"*)    echo "feature/GH-42-example"; exit 0 ;;
  *"pr view"*"headRepository"*) echo "acme-org/example"; exit 0 ;;
  *"pr view"*"--json title"*)   echo "feat(#42): example"; exit 0 ;;
  *"pr view"*"mergeStateStatus"*) echo "CLEAN"; exit 0 ;;
  *"pr view"*"baseRefName"*)    echo "main"; exit 0 ;;
  *"api graphql"*)
    oid=""; qname=""; prev=""
    for a in "$@"; do
      if [ "$prev" = "-f" ]; then
        case "$a" in oid=*) oid="${a#oid=}" ;; qname=*) qname="${a#qname=}" ;; esac
      fi
      prev="$a"
    done
    tip=$(gq rev-parse "$qname" 2>/dev/null) || exit 1
    list=""; cur="$oid"; n=0
    while [ "$n" -lt 10 ] && gq cat-file -e "${cur}^{commit}" 2>/dev/null; do
      list="$cur $list"
      cur=$(gq show -s --format=%P "$cur" | awk '{print $1}')
      [ -z "$cur" ] && break
      n=$((n + 1))
    done
    nested=null
    for c in $list; do
      ps=$(gq show -s --format=%P "$c" | jq -Rc 'split(" ") | map(select(length > 0) | {oid: .})')
      t=$(gq rev-parse "${c}^{tree}")
      nested=$(jq -nc --arg o "$c" --arg t "$t" --argjson p "$ps" --argjson f "$nested" \
        '{oid:$o, tree:{oid:$t}, allParents:{nodes:$p}} + (if $f == null then {} else {firstParent:{nodes:[$f]}} end)')
    done
    jq -nc --arg tip "$tip" --argjson c "$nested" '{data:{repository:{ref:{target:{oid:$tip}},c0:$c}}}'
    exit 0 ;;
  *"/compare/"*)
    spec=$(printf '%s' "$*" | sed -E 's#.*compare/([^ ]+).*#\1#')
    from="${spec%%...*}"; to="${spec#*...}"
    case "$*" in
      *merge_base_commit*) gq merge-base "$from" "$to"; exit $? ;;
    esac
    gq rev-list --count "${to}..${from}" || exit 1
    exit 0 ;;
esac
exit 0
EOF
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"

# --- Repositories ----------------------------------------------------------
FORGE="$T/forge-repo-root/example.git"
export MOCK_FORGE="$FORGE"
fg() { git -C "$FORGE" "$@"; }
set_line() {
  awk -v n="$1" -v t="$2" 'NR == n { print t; next } { print }' "$FORGE/a.txt" > "$FORGE/a.tmp"
  mv "$FORGE/a.tmp" "$FORGE/a.txt"
}
commit_all() { fg add a.txt; fg commit -q -m "$1"; }

mkdir -p "$FORGE"
git -C "$FORGE" init -q -b main
fg config commit.gpgsign false
printf '1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n' > "$FORGE/a.txt"
commit_all base
if ! fg merge-tree --write-tree HEAD HEAD >/dev/null 2>&1; then
  echo "SKIP: git merge-tree --write-tree is not available"
  exit 0
fi
# The PR changes line 2. Rex and the human approve A.
fg checkout -q -b pr
set_line 2 pr; commit_all "pr work"
A=$(fg rev-parse HEAD)
# The base changes line 9. A clean update merge gives M.
fg checkout -q main
set_line 9 main; commit_all "base moves on"
fg checkout -q -b pr-clean pr
fg merge -q --no-ff main -m "merge main" >/dev/null
M=$(fg rev-parse HEAD)
# Second PR for the conflict case: approved at B (line 5), then the base
# changes line 5 too and the update merge needs a manual fix (C).
fg checkout -q -b pr2 "$A~1"
set_line 5 pr2; commit_all "pr2 work"
B=$(fg rev-parse HEAD)
fg checkout -q -b base2 main
set_line 5 main; commit_all "base edits line 5"
fg checkout -q -b pr2-fixed pr2
fg merge -q --no-ff base2 -m "merge base2" >/dev/null 2>&1
set_line 5 fixed-by-hand; fg add a.txt
fg commit -q --no-edit -m "merge base2, conflict fixed by hand"
C=$(fg rev-parse HEAD)
fg checkout -q main

# Portfolio repo with the workspace clone (origin = acme-org/example).
PF="$T/pf"
WS="$PF/workspace/example"
mkdir -p "$PF/workspace"
git clone -q "$FORGE" "$WS"
git -C "$WS" remote set-url origin "$WS_URL"
# Every branch the forge has, so the clone holds every object.
git -C "$WS" fetch -q "$FORGE" '+refs/heads/*:refs/remotes/origin/*'
cat > "$PF/apexyard.projects.yaml" <<'EOF'
projects:
  - name: example
    repo: acme-org/example
EOF

# Ops fork: own history only, origin acme-org/ops.
OPS="$T/ops"
mkdir -p "$OPS/.claude/hooks" "$OPS/.claude/session/reviews"
git -C "$OPS" init -q -b main
touch "$OPS/.apexyard-fork"
git -C "$OPS" add .apexyard-fork
git -C "$OPS" -c commit.gpgsign=false commit -q -m ops
git -C "$OPS" remote add origin https://github.com/acme-org/ops.git
cp "$SRC_ROOT/.claude/hooks/"_lib-*.sh "$OPS/.claude/hooks/"
cp "$SRC_ROOT/.claude/hooks/block-unreviewed-merge.sh" "$OPS/.claude/hooks/"
cp "$SRC_ROOT/.claude/project-config.defaults.json" "$OPS/.claude/"
cat > "$OPS/.claude/project-config.json" <<'EOF'
{"portfolio":{"registry":"../pf/apexyard.projects.yaml","workspace_dir":"../pf/workspace"}}
EOF
if git -C "$OPS" cat-file -e "${A}^{commit}" 2>/dev/null; then
  echo "SETUP ERROR: the ops fork must not hold the PR objects" >&2
  exit 1
fi

# --- Runners ---------------------------------------------------------------
# carry_in <dir> <old> <new> — the manual check, run in <dir>.
carry_in() {
  ( cd "$1" && bash -c '. "$1"; rex_approval_carries_over acme-org/example "$2" "$3" main' _ "$LIB" "$2" "$3" 2>/dev/null )
}
marker() { printf '%s/.claude/session/reviews/acme-org__example__42-%s.approved' "$OPS" "$1"; }
set_markers() {
  rm -f "$OPS/.claude/session/reviews/"*
  printf '%s\n' "$1" > "$(marker rex)"
  printf 'sha=%s\napproved_by=user\napproved_at=2026-12-01T10:00:00Z\nskill_version=2\napproval_summary="test approval"\n' \
    "$2" > "$(marker ceo)"
}
# approve <head> — exit code of approve-merge.sh for PR 42 at <head>.
approve() {
  MOCK_HEAD="$1" bash "$APPROVE" 42 acme-org/example "$OPS" >/dev/null 2>"$T/approve.err"
  echo $?
}
# gate <head> — exit code of the merge gate for PR 42 at <head>.
gate() {
  local input
  input=$(jq -nc --arg c "gh pr merge 42 --repo acme-org/example --squash" '{tool_name:"Bash", tool_input:{command:$c}}')
  ( cd "$OPS" && printf '%s' "$input" | MOCK_HEAD="$1" bash .claude/hooks/block-unreviewed-merge.sh >/dev/null 2>"$T/gate.err" )
  echo $?
}
# Find the marker format the gate reads (review_marker_path).
# shellcheck source=/dev/null
. "$SRC_ROOT/.claude/hooks/_lib-review-markers.sh"
want_rex=$(review_marker_path acme-org/example 42 rex "$OPS")
if [ "$want_rex" != "$(marker rex)" ]; then
  echo "SETUP ERROR: marker path is $want_rex" >&2
  exit 1
fi

echo "== Scenario: clean update in a private managed repo"
got=$(carry_in "$WS" "$A" "$M")
[ "$got" = true ] && pass "manual check in the workspace clone -> true" || fail "manual check in clone" "got '$got'"
got=$(carry_in "$OPS" "$A" "$M")
[ "$got" = true ] && pass "same check from the ops fork -> true (agrees with the clone)" || fail "check from ops fork" "got '$got'"

set_markers "$A" "$A"
rc=$(approve "$M")
[ "$rc" = 0 ] && pass "approve-merge.sh: Rex approval carries over -> exit 0" \
              || fail "approve-merge.sh clean update" "exit $rc: $(head -c 300 "$T/approve.err")"

set_markers "$A" "$A"
rc=$(gate "$M")
if [ "$rc" = 0 ] && grep -q 'EVIDENCE: Rex approval carries over' "$T/gate.err" \
   && grep -q 'EVIDENCE: CEO approval carries over' "$T/gate.err"; then
  pass "merge gate: Rex and CEO approvals both carry over -> exit 0"
else
  fail "merge gate clean update" "exit $rc: $(head -c 400 "$T/gate.err")"
fi

set_markers "$M" "$A"
rc=$(gate "$M")
[ "$rc" = 0 ] && pass "merge gate: CEO carry-over alone (Rex at head) -> exit 0" \
              || fail "merge gate CEO carry-over" "exit $rc: $(head -c 300 "$T/gate.err")"

echo "== Scenario: conflict-fixed update in a private managed repo"
got=$(carry_in "$OPS" "$B" "$C")
ctl=$(carry_in "$OPS" "$A" "$M")
[ "$got" = false ] && [ "$ctl" = true ] && pass "manual check: conflict-fixed update -> false (clean control -> true)" \
                                        || fail "conflict check" "got '$got', control '$ctl'"
set_markers "$B" "$B"
rc=$(approve "$C")
set_markers "$A" "$A"
ctl=$(approve "$M")
[ "$rc" = 12 ] && [ "$ctl" = 0 ] && pass "approve-merge.sh: conflict-fixed update -> exit 12 (control -> 0)" \
                                 || fail "approve-merge.sh conflict" "exit $rc, control $ctl"
set_markers "$B" "$B"
rc=$(gate "$C")
blocked=$(grep -c 'Code-reviewer approved commit' "$T/gate.err")
set_markers "$C" "$B"
rc_ceo=$(gate "$C")
ceo_blocked=$(grep -c 'CEO approved commit' "$T/gate.err")
if [ "$rc" = 2 ] && [ "$blocked" -ge 1 ] && [ "$rc_ceo" = 2 ] && [ "$ceo_blocked" -ge 1 ] && [ "$ctl" = 0 ]; then
  pass "merge gate: conflict-fixed update blocks the Rex and the CEO approval"
else
  fail "merge gate conflict" "rex exit $rc ($blocked), ceo exit $rc_ceo ($ceo_blocked), control $ctl"
fi

echo "== Workspace clone fails validation: fall back to the current directory"
# The ops fork has no objects and the repo is private, so the fallback gives
# "unknown". It is the pre-#2195 path, so it can never give a false "true".
git -C "$WS" remote set-url origin https://github.com/someone-else/example.git
got=$(carry_in "$OPS" "$A" "$M")
git -C "$WS" remote set-url origin "$WS_URL"
ctl=$(carry_in "$OPS" "$A" "$M")
[ "$got" = unknown ] && [ "$ctl" = true ] && pass "clone origin is another repo -> fallback, unknown (control -> true)" \
                                          || fail "origin mismatch" "got '$got', control '$ctl'"
mv "$WS/.git" "$WS/.git-away"
got=$(carry_in "$OPS" "$A" "$M")
mv "$WS/.git-away" "$WS/.git"
[ "$got" = unknown ] && [ "$ctl" = true ] && pass "clone folder is not its own git work tree -> fallback, unknown (control -> true)" \
                     || fail "not a work tree" "got '$got'"
# A bare slug is a local path to git, not a github.com remote.
for bad in acme-org/example github.com/acme-org/example; do
  git -C "$WS" remote set-url origin "$bad"
  got=$(carry_in "$OPS" "$A" "$M")
  git -C "$WS" remote set-url origin "$WS_URL"
  [ "$got" = unknown ] && [ "$ctl" = true ] && pass "clone origin '$bad' is not a github.com URL -> fallback, unknown (control -> true)" \
                       || fail "bare slug origin $bad" "got '$got'"
done
# The check reads origin after url.insteadOf rewrites.
git -C "$WS" config "url.$T/elsewhere/.insteadOf" "git@github.com:acme-org/"
got=$(carry_in "$OPS" "$A" "$M")
git -C "$WS" config --unset "url.$T/elsewhere/.insteadOf"
[ "$got" = unknown ] && [ "$ctl" = true ] && pass "origin rewritten to another place -> fallback, unknown (control -> true)" \
                     || fail "insteadOf origin" "got '$got'"

echo "== Missing object: fetch through the clone's origin with the operator's access"
git clone -q --no-local --single-branch --branch pr "$FORGE" "$T/partial"
git -C "$T/partial" remote set-url origin "$WS_URL"
rm -rf "$WS"; mv "$T/partial" "$WS"
if git -C "$WS" cat-file -e "${M}^{commit}" 2>/dev/null; then
  fail "partial clone setup" "the clone already holds M"
fi
got=$(GIT_SSH_COMMAND="$T/ssh/denied" carry_in "$OPS" "$A" "$M")
got_creds=$(GIT_SSH_COMMAND="$T/ssh/ok" carry_in "$OPS" "$A" "$M")
if [ "$got" = unknown ] && [ "$got_creds" = true ]; then
  pass "no access -> unknown; operator access -> fetched, true"
else
  fail "fetch through origin" "no access '$got', access '$got_creds'"
fi
# With no GIT_SSH_COMMAND or core.sshCommand, ssh runs in batch mode, so it
# cannot wait for a passphrase or a host-key answer.
git clone -q --no-local --single-branch --branch pr "$FORGE" "$T/partial2"
git -C "$T/partial2" remote set-url origin "$WS_URL"
rm -rf "$WS"; mv "$T/partial2" "$WS"
mkdir -p "$T/sshbin"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/ssh-args"\nexec git upload-pack "$MOCK_FORGE"\n' "$T" > "$T/sshbin/ssh"
chmod +x "$T/sshbin/ssh"
got=$(PATH="$T/sshbin:$PATH" carry_in "$OPS" "$A" "$M")
if [ "$got" = true ] && grep -q 'BatchMode=yes' "$T/ssh-args" 2>/dev/null; then
  pass "default ssh runs with BatchMode=yes"
else
  fail "ssh batch mode" "got '$got', ssh args '$(cat "$T/ssh-args" 2>/dev/null)'"
fi

echo "== Registered multi-repo project (repos:)"
cat > "$PF/apexyard.projects.yaml" <<'EOF'
projects:
  - name: multi
    repos:
      - acme-org/other
      - acme-org/example
EOF
MULTI="$PF/workspace/multi"
# (a) Public repo. The project folder is the clone of the other repo.
git clone -q "$FORGE" "$MULTI"
git -C "$MULTI" remote set-url origin git@github.com:acme-org/other.git
got=$(GIT_CONFIG_KEY_0="url.$T/forge-repo-root/.insteadOf" GIT_CONFIG_VALUE_0="https://github.com/acme-org/" \
  carry_in "$OPS" "$A" "$M")
[ "$got" = true ] && pass "public repo, project folder is another repo's clone -> fallback, anonymous fetch, true" \
                  || fail "multi-repo public fallback" "got '$got'"
# (b) Private repo. The project folder holds one clone for each repo.
rm -rf "$MULTI"; mkdir -p "$MULTI"
git clone -q "$FORGE" "$MULTI/example"
git -C "$MULTI/example" fetch -q "$FORGE" '+refs/heads/*:refs/remotes/origin/*'
git -C "$MULTI/example" remote set-url origin "$WS_URL"
got=$(carry_in "$OPS" "$A" "$M")
[ "$got" = true ] && pass "private repo, container folder with <folder>/example -> true" \
                  || fail "multi-repo container" "got '$got'"

echo "== Scenario: single-repo mode (no change)"
SINGLE="$T/single"
git clone -q "$FORGE" "$SINGLE"
git -C "$SINGLE" fetch -q "$FORGE" '+refs/heads/*:refs/remotes/origin/*'
git -C "$SINGLE" remote set-url origin https://github.com/acme-org/example.git
got=$(carry_in "$SINGLE" "$A" "$M")
[ "$got" = true ] && pass "check run inside the project's own clone -> true" || fail "single-repo clean" "got '$got'"
got=$(carry_in "$SINGLE" "$B" "$C")
[ "$got" = false ] && pass "single-repo conflict-fixed update -> false" || fail "single-repo conflict" "got '$got'"
# A public repo with no registered clone: the anonymous fetch still runs.
PUB="$T/public-ops"
git -C "$T" init -q public-ops
git -C "$PUB" -c commit.gpgsign=false commit -q --allow-empty -m ops
got=$(cd "$PUB" && GIT_CONFIG_KEY_0="url.$T/forge-repo-root/.insteadOf" GIT_CONFIG_VALUE_0="https://github.com/acme-org/" \
  bash -c '. "$1"; rex_approval_carries_over acme-org/example "$2" "$3" main' _ "$LIB" "$A" "$M" 2>/dev/null)
[ "$got" = true ] && pass "public repo, no registered clone: anonymous fetch -> true" || fail "public anonymous fetch" "got '$got'"

printf '\nPassed: %d\nFailed: %d\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
