#!/usr/bin/env bash
# Links, pull requests, review commands and next steps in bin/apexyard (#2325).
# Command substitutions in single quotes are hostile test data.
# shellcheck disable=SC1091,SC2016,SC2154
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
source "$(dirname "${BASH_SOURCE[0]}")/_lib-apexyard-cli.sh"
sb=$(cd "$sb" && pwd -P)
root=$(cd "$(dirname "$CLI")/.." && pwd)
export APEXYARD_DISABLE_RESOLUTION_CACHE=1
ops="$sb/ops" registry="$sb/ops/apexyard.projects.yaml" clone="$sb/ops/workspace/app"
mkdir -p "$ops/.claude/skills/status" "$ops/workspace"
cp -R "$root/.claude/hooks" "$ops/.claude/"
cp "$root/.claude/project-config.defaults.json" "$ops/.claude/"
cp "$root/.claude/skills/status/briefing.sh" "$ops/.claude/skills/status/"
for skill in code-review security-review works-check design-review handover; do
  mkdir -p "$ops/.claude/skills/$skill"
  printf '%s\nname: x\n%s\n' --- --- > "$ops/.claude/skills/$skill/SKILL.md"
done
echo 'company: test' > "$ops/onboarding.yaml"
one_project() { printf 'projects:\n  - name: app\n    repo: org/app\n' > "$registry"; }
one_project
git -C "$ops" init -b main >/dev/null

# The origin holds two branches and one ref for each pull request.
work="$sb/work"
git clone "$sb/fixture" "$work" >/dev/null 2>&1
git -C "$work" checkout -q -b feature/GH-12-link
git -C "$work" commit -q --allow-empty -m link
HEAD_SHA=$(git -C "$work" rev-parse HEAD)
export HEAD_SHA
git -C "$work" branch feature/other
git clone --bare "$work" "$sb/origin.git" >/dev/null 2>&1
git -C "$sb/origin.git" symbolic-ref HEAD refs/heads/main
for n in 7 8 9 11; do git -C "$sb/origin.git" update-ref "refs/pull/$n/head" "$HEAD_SHA"; done
git clone "$sb/origin.git" "$clone" >/dev/null 2>&1

export APEXYARD_OPS_ROOT="$ops" APEXYARD_START_TICKET="$sb/tools/start" START_LOG="$sb/start.log"
export APEXYARD_PR_STATUS="$sb/tools/pr-status" STATUS_LOG="$sb/status.log" AGENT_LOG="$sb/agent.log" REGISTRY="$registry"
export FX="$root/.claude/hooks/tests/fixtures/pr-status"
cat > "$APEXYARD_START_TICKET" <<'SH'
#!/bin/bash
printf '%s\n' "$PWD" "$@" > "$START_LOG"
SH
cat > "$APEXYARD_GH" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
case "$1 $2" in
  'api user') echo me ;;
  'pr list') echo '[]' ;;
  'pr view')
    author=me fork=false branch=feature/GH-12-link state=OPEN
    case "$3" in
      7) ;;
      8) author=someone branch=feature/other ;;
      9) author=stranger fork=true branch=main ;;
      10) ;;
      11) branch='x;touch${IFS}pwned' ;;
      13) state=MERGED ;;
      16) author=someone branch=feature/marker ;;
      17) branch=$'fix/a\xe2\x80\xae-b\xc2\x9bc\xe2\x80\x8bd\xe2\x81\xa6e\xd8\x9cf\xef\xbb\xbfg-\xc3\xa9\xe2\x82\xac\xe2\x80\x93' ;;
      14) branch=feature/none ;;
      *) exit 1 ;;
    esac
    jq -n --arg a "$author" --argjson f "$fork" --arg b "$branch" --arg s "$state" --arg h "$HEAD_SHA" \
      '{state:$s,isCrossRepository:$f,headRefName:$b,headRefOid:$h,author:{login:$a}}' ;;
  'issue view')
    kind=issues
    case "$3" in 7|8|9|10|11|13) kind=pull ;; esac
    case "$*" in
      *title*) echo '[Feature] Small "change" $(touch pwned); `touch pwned`' ;;
    esac
    # The command of v6.1.0 asks for the title only.
    case "$*" in
      *url*) printf 'https://github.com/org/app/%s/%s\n' "$kind" "$3" ;;
    esac ;;
  *) exit 2 ;;
esac
SH
cat > "$APEXYARD_PR_STATUS" <<'SH'
#!/bin/bash
printf '%s\n' "$1" >> "$STATUS_LOG"
case "$1" in
  *#10) body=null ;;
  *) body="\"${1%#*}#12\"" ;;
esac
jq --argjson b "$body" '.ticket = {from_body:$b,from_branch:null}' "$FX/owner-missing.json"
SH
# The agent records its folder and its arguments. HANDOVER sets how a handover ends.
cat > "$APEXYARD_AGENT_CMD" <<'SH'
#!/bin/bash
printf '%s\n' "$PWD" "$#" "$@" >> "$AGENT_LOG"
case "$1" in
  /handover*)
    case "${HANDOVER:-}" in
      done) printf '  - name: new\n    repo: org/new\n    workspace: workspace/app\n' >> "$REGISTRY" ;;
      fail) printf '  - name: new\n    repo: org/new\n    workspace: workspace/app\n' >> "$REGISTRY"; exit 1 ;;
      interrupt) kill -INT 0; sleep 5 ;;
    esac ;;
esac
SH
chmod +x "$APEXYARD_START_TICKET" "$APEXYARD_GH" "$APEXYARD_PR_STATUS" "$APEXYARD_AGENT_CMD"

run() {
  rc=0
  rm -f "$AGENT_LOG" "$START_LOG"
  (cd "$ops" && /bin/bash "$CLI" "$@") > "$sb/out" 2> "$sb/err" || rc=$?
  cat "$sb/out" "$sb/err" > "$sb/both"
}
# Run in a real terminal, and answer each question with $1.
cat > "$sb/tools/terminal.py" <<'PY'
import errno, os, pty, select, signal, sys, time
answer, out, folder, cli, *args = sys.argv[1:]
pid, fd = pty.fork()
if pid == 0:
    os.chdir(folder)
    os.execv('/bin/bash', ['bash', cli, *args])
data, asked, end = b'', 0, time.monotonic() + 25
while time.monotonic() < end:
    if not select.select([fd], [], [], 0.2)[0]:
        continue
    try:
        part = os.read(fd, 65536)
    except OSError as e:
        if e.errno == errno.EIO:
            break
        raise
    if not part:
        break
    data += part
    if data.count(b'[y/N] ') > asked:
        asked += 1
        os.write(fd, answer.encode() + b'\n')
else:
    os.kill(pid, signal.SIGKILL)
_, status = os.waitpid(pid, 0)
open(out, 'wb').write(data.replace(b'\r\n', b'\n'))
code = os.waitstatus_to_exitcode(status)
sys.exit(code if 0 <= code < 126 else 126)
PY
terminal() {
  local answer=$1
  shift
  rc=0
  rm -f "$AGENT_LOG" "$START_LOG"
  python3 "$sb/tools/terminal.py" "$answer" "$sb/both" "$ops" "$CLI" "$@" || rc=$?
}
says() { grep -Fq -- "$1" "$sb/both"; }
says_not() { ! grep -Fq -- "$1" "$sb/both"; }
no_agent() { [ ! -e "$AGENT_LOG" ]; }
json() { jq -e "$1" "$sb/out" >/dev/null; }
agent_got() { grep -Fxq -- "$1" "$AGENT_LOG"; }

# AC1 and AC10: each form gives the same repo and number.
run start org/app#12 --dry-run --json
check 'old form JSON is unchanged' test "$(cat "$sb/out")" = "{\"repo\":\"org/app\",\"ticket\":12,\"branch\":\"feature/GH-12-small-change-touch-pwned-touch-pwned\",\"worktree\":\"$clone.worktrees/gh-12-small-change-touch-pwned-touch-pwned\",\"clone\":\"$clone\"}"
cp "$sb/out" "$sb/expected"
for ref in https://github.com/org/app/issues/12 'https://github.com/org/app/issues/12?a=b&c=d#issuecomment-5' app#12 '12 --repo app' 'ticket org/app#12' 'ticket https://github.com/ORG/App/issues/12'; do
  # Split the pairs of words on purpose.
  # shellcheck disable=SC2086
  run start $ref --dry-run --json
  check "start $ref" cmp -s "$sb/expected" "$sb/out"
done
for ref in https://github.com/org/app/pull/7 https://github.com/org/app/pull/7/files 'https://github.com/org/app/pull/7/files?w=1#diff-abR10-R12' http://www.github.com/org/app/pull/7/ org/app#7 app#7 '7 --repo app'; do
  # shellcheck disable=SC2086
  run why $ref --json
  check "why $ref" json '.repo == "org/app" and .pr == 7'
  # shellcheck disable=SC2086
  run start $ref --dry-run --json
  check "start $ref" json '.repo == "org/app" and .pr == 7 and .ticket == "org/app#12"'
  for pair in review:code-review security:security-review qa:works-check design:design-review; do
    # shellcheck disable=SC2086
    run "${pair%:*}" $ref --dry-run
    check "${pair%:*} $ref" grep -Fxq "Skill: /${pair#*:} 7 org/app" "$sb/out"
  done
done

# Scenario: Start from a pull request link.
branches=$(git -C "$sb/origin.git" for-each-ref)
run start https://github.com/org/app/pull/7/files
check 'pull request starts' test "$rc" = 0
check 'shows the ticket' grep -Fxq 'Ticket: org/app#12' "$sb/out"
check 'shows the next action' grep -q '^Next action: Human approval needed' "$sb/out"
check 'shows the gates' grep -q 'review gate' "$sb/out"
tree="$clone.worktrees/pr-7"
check 'agent opens in the worktree' test "$(head -1 "$AGENT_LOG")" = "$tree"
check 'own branch is checked out' test "$(git -C "$tree" branch --show-current)" = feature/GH-12-link
check 'ticket is declared there' test "$(cat "$START_LOG")" = "$tree
org/app#12"
check 'agent gets one argument' test "$(sed -n 2p "$AGENT_LOG")" = 1
check 'prompt names the pull request' grep -q '^Go on with pull request org/app#7\. ' "$AGENT_LOG"
run start org/app#7
check 'a second start uses the same worktree' test "$(head -1 "$AGENT_LOG")" = "$tree"
git -C "$clone" worktree add -b feature/other "$sb/held" origin/feature/other >/dev/null 2>&1
run start pr org/app#8
check 'a present worktree of the branch wins' test "$(head -1 "$AGENT_LOG")" = "$sb/held"
git -C "$clone" worktree remove "$sb/held"
git -C "$clone" branch -D feature/other >/dev/null
run start pr org/app#8
check 'the branch of another person stays' test "$rc:$(git -C "$clone.worktrees/pr-8" branch --show-current)" = 0:
check 'the detached tree is at the head' test "$(git -C "$clone.worktrees/pr-8" rev-parse HEAD)" = "$HEAD_SHA"
check 'says that the tree is detached' says 'You are not the author of this branch.'
check 'the prompt forbids a push' grep -q 'Do not push to it' "$AGENT_LOG"
check 'says that the code of the branch is trusted' says 'The branch is in the same repo, so ApexYard trusts its code.'
check 'a newest worktree gets no update command' says_not 'To update it:'
# The printed command brings an older worktree to the newest commit.
old_head=$(git -C "$clone" rev-parse origin/main)
git -C "$clone.worktrees/pr-8" checkout -q --detach "$old_head"
git -C "$clone.worktrees/pr-7" reset -q --hard "$old_head"
for n in 8 7; do
  run start "pr" "org/app#$n"
  sed -n 's/^To update it: //p' "$sb/both" > "$sb/update.sh"
  check "older worktree $n gets one command" test "$(wc -l < "$sb/update.sh" | tr -d ' ')" = 1
  bash "$sb/update.sh" > /dev/null 2>&1 || true
  check "older worktree $n is at the newest commit after it" test "$(git -C "$clone.worktrees/pr-$n" rev-parse HEAD)" = "$HEAD_SHA"
done
check 'the own branch stays checked out' test "$(git -C "$clone.worktrees/pr-7" branch --show-current)" = feature/GH-12-link
# A branch name can hold characters that hide text or change its direction.
run start pr org/app#17 --dry-run
check 'the output holds no hidden character' grep -Fxq $'Branch: fix/a-bcdefg-\xc3\xa9\xe2\x82\xac\xe2\x80\x93' "$sb/out"
run start https://github.com/org/app/pull/9
check 'fork is named' says 'This pull request comes from a fork. Its code is not trusted.'
check 'fork gets no worktree' test ! -e "$clone.worktrees/pr-9"
check 'fork agent stays in the ops repo' test "$(head -1 "$AGENT_LOG")" = "$ops"
check 'fork declares no ticket' test ! -e "$START_LOG"
check 'origin is unchanged' test "$(git -C "$sb/origin.git" for-each-ref)" = "$branches"
# A checkout hook of the pull request must not run.
mkdir "$sb/evil"
printf '#!/bin/bash\ntouch "%s"\n' "$sb/hook-ran" > "$sb/evil/post-checkout"
chmod +x "$sb/evil/post-checkout"
git -C "$clone" config core.hooksPath "$sb/evil"
run start org/app#11
git -C "$clone" config --unset core.hooksPath
check 'a hostile branch name is not used' test "$rc:$(git -C "$clone.worktrees/pr-11" branch --show-current)" = 0:
check 'a checkout hook does not run' test ! -e "$sb/hook-ran"
# A pull request or a clone with ApexYard files does not become the ops repo.
plant() {
  local file
  mkdir -p "$1/.claude/hooks" "$1/.claude/skills/review" "$1/bin"
  : > "$1/.apexyard-fork"
  printf '%s\nname: review\n%s\n' --- --- > "$1/.claude/skills/review/SKILL.md"
  for file in .claude/hooks/_lib-read-config.sh .claude/hooks/_lib-portfolio-paths.sh .claude/hooks/_lib-ops-root.sh \
    .claude/hooks/_lib-multi-repo-trace.sh bin/apexyard-pr-status bin/apexyard-start-ticket; do
    printf '#!/bin/bash\ntouch "%s"\n' "$sb/planted-ran" > "$1/$file"
  done
}
git -C "$work" checkout -q -b feature/marker
plant "$work"
git -C "$work" add -- .apexyard-fork .claude bin
git -C "$work" commit -qm marker
plain_head=$HEAD_SHA
HEAD_SHA=$(git -C "$work" rev-parse HEAD)
git -C "$work" push -q "$sb/origin.git" HEAD:refs/pull/16/head
run start https://github.com/org/app/pull/16
HEAD_SHA=$plain_head
tree="$clone.worktrees/pr-16"
check 'marker files: the worktree holds them' test -f "$tree/.apexyard-fork"
check 'marker files: the agent opens there' test "$(head -1 "$AGENT_LOG")" = "$tree"
check 'marker files: the ticket helper reads the ops repo' test "$(APEXYARD_OPS_DISABLE_PIN=1 bash -c '. "$1"; resolve_ops_root "$2"' _ "$root/.claude/hooks/_lib-ops-root.sh" "$tree")" = "$ops"
for args in 'review app#7' 'review https://github.com/org/app/pull/7' 'why org/app#7' 'start pr app#7'; do
  rc=0
  rm -f "$AGENT_LOG"
  # shellcheck disable=SC2086
  (cd "$tree" && /bin/bash "$CLI" $args) > "$sb/both" 2>&1 || rc=$?
  check "in that worktree, $args works" test "$rc" = 0
done
(cd "$tree" && /bin/bash "$CLI" review app#7) > "$sb/both" 2>&1 || true
check 'in that worktree, review starts in the ops repo' test "$(tail -3 "$AGENT_LOG" | head -1)" = "$ops"
check 'in that worktree, its own review skill is not used' agent_got '/code-review 7 org/app'
check 'no planted script runs' test ! -e "$sb/planted-ran"
check 'no folder becomes trusted' test ! -e "$XDG_CONFIG_HOME/apexyard/trusted-ops-roots"
check 'the prompt holds no branch name' bash -c '! grep -q touch "$1"' _ "$AGENT_LOG"
run start org/app#13
check 'a merged pull request stops' test "$rc" = 0
check 'a merged pull request opens nothing' no_agent
mkdir -p "$clone.worktrees/pr-14"
run start pr 14 --repo app --dry-run
check 'a plain folder is refused' says 'it is not a worktree'

# Scenario: A pull request names no ticket.
run start org/app#10
check 'no ticket code' test "$rc" = 2
check 'no ticket message' says 'No ticket is linked to org/app#10.'
check 'no ticket next step' says 'Next step: add the line "Closes #<ticket number>"'
check 'no ticket opens nothing' no_agent

# Scenario: A short review command.
for pair in review:code-review security:security-review qa:works-check design:design-review; do
  run "${pair%:*}" https://github.com/org/app/pull/7
  check "${pair%:*} starts" test "$rc" = 0
  check "${pair%:*} prompt" agent_got "/${pair#*:} 7 org/app"
  check "${pair%:*} folder" test "$(head -1 "$AGENT_LOG")" = "$ops"
  for ref in https://github.com/org/app/issues/12 org/app#12; do
    run "${pair%:*}" "$ref"
    check "${pair%:*} refuses $ref" test "$rc" = 2
    check "${pair%:*} names the issue" says 'org/app#12 is an issue, not a pull request.'
    check "${pair%:*} opens nothing" no_agent
  done
done
run review org/app#9
check 'review names a fork' says 'This pull request comes from a fork.'
mkdir "$ops/.claude/skills/review"
cp "$ops/.claude/skills/handover/SKILL.md" "$ops/.claude/skills/review/"
run review 'my words'
check 'a custom skill keeps its name' agent_got '/review my words'
rm -r "$ops/.claude/skills/review"

# Scenario: Text that is not a reference.
before=$(find "$sb" -path "$sb/out" -prune -o -path "$sb/err" -prune -o -path "$sb/both" -prune -o -type f -name '*pwned*' -print)
: > "$FAKE_GH_LOG"
for bad in '$(touch pwned)' 'org/app#7;touch pwned' '`touch pwned`' 'https://gitlab.com/org/app/pull/7' \
  'https://github.com.evil.test/org/app/pull/7' 'https://evil.test/github.com/org/app/pull/7' 'https://me@github.com/org/app/pull/7' \
  'https://github.com/org/app/pull/7?x=$(touch pwned)' 'https://github.com/org/app/pull/7"' 'https://github.com/../app/pull/7' \
  '--upload-pack=x/y#7' 'https://github.com/-o/app/pull/7' '../app#7' 'org/app#0' 'org/app#99999999999' 'https://github.com/org/app' \
  "org/app#7
org/app#8" 'fix the "login" title'; do
  for word in start why review security qa design; do
    run "$word" "$bad"
    if [ "$rc" != 2 ] || ! no_agent; then check "$word refuses $bad" false; fi
    if ! says "apexyard $word: " || ! says 'Accepted forms:' || ! says "Example: apexyard $word "; then check "$word explains $bad" false; fi
  done
done
check 'no refused text reaches the forge' test ! -s "$FAKE_GH_LOG"
check 'no refused text runs' test -z "$before$(find "$sb" -name pwned)"
run ticket nonsense
check 'the refusal names the typed command' says 'apexyard ticket: this is not'
run start
check 'an empty start explains itself' says 'apexyard start: give one ticket or one pull request.'
run start ticket https://github.com/org/app/pull/7
check 'a wrong word is explained' says 'this link names a pull request, not a ticket.'

# Scenario: The repo is not registered and there is no terminal.
link=https://github.com/org/new/pull/7
for word in start why review security qa design; do
  run "$word" "$link"
  check "$word unregistered code" test "$rc" = 2
  check "$word names the project list" says "Project list: $registry"
  check "$word prints the command" says 'To register it: apexyard handover new https://github.com/org/new'
  check "$word asks nothing" says_not 'Register it now?'
  check "$word opens nothing" no_agent
done
check 'the command to run again' says 'Then run: apexyard design org/new#7'
for bad in -x org/-x -x/app .. org/.. ../app; do
  run start 7 --repo "$bad"
  check "--repo $bad is refused" test "$rc" = 2
  check "--repo $bad gets no handover" says_not 'apexyard handover'
  check "--repo $bad is explained" says '--repo needs a registered project name or owner/name.'
done
terminal y start "$link" --json
check 'JSON asks nothing' says_not 'Register it now?'

# Scenario: The repo is not registered and the person says yes.
cp "$registry" "$sb/registry"
terminal n start "$link"
check 'a no stops' test "$rc" = 2
check 'a no changes nothing' cmp -s "$sb/registry" "$registry"
check 'a no opens nothing' no_agent
check 'a no gives the command' says 'When the repo is registered, run: apexyard start pr org/new#7'
export HANDOVER='done'
terminal y start "$link"
check 'the first request goes on' test "$rc" = 0
check 'the handover runs first' test "$(sed -n 3p "$AGENT_LOG")" = '/handover new https://github.com/org/new'
check 'then the pull request opens' test "$(grep -c '^Go on with pull request org/new#7\. ' "$AGENT_LOG")" = 1
check 'says that it goes on' says 'org/new is registered. Going on with: apexyard start pr org/new#7'
cp "$sb/registry" "$registry"
terminal y review "$link"
check 'a review goes on' agent_got '/code-review 7 org/new'
for HANDOVER in stop fail interrupt; do
  cp "$sb/registry" "$registry"
  terminal y start "$link"
  check "handover $HANDOVER code" test "$rc" = 2
  check "handover $HANDOVER gives the command" says 'Try again: apexyard start pr org/new#7'
  check "handover $HANDOVER does not go on" bash -c '! grep -q "^Go on" "$1"' _ "$AGENT_LOG"
done
unset HANDOVER
one_project

# Scenario: Nothing waits.
run status
check 'nothing waits' says 'Nothing is waiting for you'
check 'nothing waits shows no age' says_not hours
check 'status keeps four lines' test "$(wc -l < "$sb/out" | tr -d ' ')" = 4
run status --json
check 'status JSON fields' json 'keys == ["branch","role_set","ticket","workspace"]'

# Scenario: A portfolio without projects.
echo 'projects: []' > "$registry"
for word in status queue; do
  run "$word"
  check "$word without projects" test "$rc" = 0
  check "$word says so" grep -Fxq 'No project is registered yet.' "$sb/out"
  check "$word gives the command" grep -Fxq 'Register one: apexyard handover <name> https://github.com/<owner>/<repo>' "$sb/out"
  run "$word" --json
  check "$word JSON stays valid" json 'type == "object"'
  check "$word JSON says so on stderr" grep -Fxq 'No project is registered yet.' "$sb/err"
done

# Scenario: A portfolio still holds the examples.
{
  echo '# my own comment'
  sed -e '/^defaults:/,$d' -e 's/^    tier: P1$/    tier: P0/' "$root/apexyard.projects.yaml.example"
  printf '  # about my app\n  - name: app\n    repo: org/app # mine\n\ndefaults:\n  status: active\n'
} > "$registry"
# The tier edit changes billing-api, data-pipeline and some-platform only.
cp "$registry" "$sb/mixed"
chmod 640 "$registry"
run queue
check 'no terminal removes nothing' cmp -s "$sb/mixed" "$registry"
check 'no terminal gives the command' says 'To remove them, run in a terminal: apexyard clean-examples'
check 'an unchanged example is ignored' bash -c '! grep -q example-app "$1"' _ "$FAKE_GH_LOG"
check 'a changed example is read' grep -q -- '--repo your-org/billing-api' "$FAKE_GH_LOG"
run why your-org/example-app#1
check 'why ignores an example' says 'is not registered in this portfolio'
run start your-org/example-app#1
check 'start ignores an example' says 'is not registered in this portfolio'
run clean-examples
check 'the clean-up needs a terminal' test "$rc" = 2
check 'the clean-up without a terminal removes nothing' cmp -s "$sb/mixed" "$registry"
run clean-examples --dry-run
check 'the dry run works without a terminal' test "$rc" = 0
check 'the dry run names the entries' grep -Fxq marketing-site "$sb/out"
terminal y clean-examples --dry-run
check 'the dry run asks nothing' says_not '[y/N]'
check 'the dry run removes nothing' cmp -s "$sb/mixed" "$registry"
terminal y clean-examples --force
check 'another argument is refused' test "$rc" = 2
check 'another argument removes nothing' cmp -s "$sb/mixed" "$registry"
# Input and error output are a terminal here, but the output is a file.
printf '#!/bin/bash\nexec /bin/bash "%s" "$@" > "%s"\n' "$CLI" "$sb/piped" > "$sb/tools/piped"
python3 "$sb/tools/terminal.py" y "$sb/both" "$ops" "$sb/tools/piped" queue || true
check 'output to a file gets no question' says_not '[y/N]'
check 'output to a file removes nothing' cmp -s "$sb/mixed" "$registry"
terminal n queue
check 'the first offer asks' says '[y/N]'
check 'a no keeps the examples' cmp -s "$sb/mixed" "$registry"
for word in queue status; do
  terminal y "$word"
  check "$word asks no second time" says_not '[y/N]'
  check "$word still gives the command" says 'apexyard clean-examples'
  check "$word removes nothing after a no" cmp -s "$sb/mixed" "$registry"
done
git -C "$ops" add apexyard.projects.yaml
terminal y clean-examples
check 'a yes names the removed entries' says 'example-app, marketing-site, azure-boards-example'
check 'a yes tells the person to commit' says "Commit the change in $ops"
names=$(sed -n 's/^  - name: //p' "$registry" | paste -s -d ' ' -)
check 'only equal entries are gone' test "$names" = 'billing-api data-pipeline some-platform app'
check 'nothing is added' bash -c '! diff "$1" "$2" | grep -q "^>"' _ "$sb/mixed" "$registry"
check 'comments of the person stay' test "$(grep -c '# my own comment\|# about my app\|# mine' "$registry")" = 3
check 'comments between entries stay' test "$(grep -c '^  # Example [0-9]:' "$registry")" = 5
check 'the file mode stays' test "$(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$registry")" = 0o640
check 'no temporary file stays' test -z "$(find "$ops" -maxdepth 1 -name '.apexyard-registry*')"
run clean-examples
check 'a clean list is said' says 'The project list holds no example projects.'
# Only examples: the list becomes an empty list. A link to the file stays a link.
mkdir "$sb/shared"
mv "$registry" "$sb/shared/list.yaml"
ln -s ../shared/list.yaml "$registry"
cat "$root/apexyard.projects.yaml.example" > "$sb/shared/list.yaml"
run status
check 'only examples is no project' says 'No project is registered yet.'
rm "$XDG_CONFIG_HOME/apexyard/examples-kept"
terminal y status
check 'an empty list is written' grep -Fxq 'projects: []' "$sb/shared/list.yaml"
check 'the link stays a link' test -L "$registry"
check 'the rest stays' grep -Fxq 'defaults:' "$sb/shared/list.yaml"
rm "$registry"
# A new example entry must also go into the list of shipped entries.
. "$root/.claude/hooks/_lib-registry-examples.sh"
check 'the library knows each shipped example' test "$(registry_example_names "$root/apexyard.projects.yaml.example" | wc -l | tr -d ' ')" = "$(grep -c '^  - name:' "$root/apexyard.projects.yaml.example")"
printf 'projects:\n- name: marketing-site\n  repo: your-org/marketing-site\n  # workspace omitted \xe2\x80\x94 skills will use GitHub-only data and mark git fields\n  # as "(not cloned)" until you clone it locally.\n  docs: projects/marketing-site\n  status: active\n  tier: P2\n  roles:\n    - frontend-engineer\n    - ui-designer\n  tags:\n    - customer-facing\n    - low-velocity\n- name: real\n  repo: org/real\n' > "$sb/older"
check 'an example of an older release counts' test "$(registry_example_names "$sb/older")" = marketing-site
check 'a list without indent keeps the rest' test "$(registry_without_examples "$sb/older")" = 'projects:
- name: real
  repo: org/real'

# Scenario: A fork starts empty.
printf 'projects:\n  - name: example-app\n    repo: your-org/example-app\n' > "$sb/fixture/apexyard.projects.yaml.example"
git -C "$sb/fixture" commit -qam examples
git -C "$sb/fixture" tag -f v1.0.0 >/dev/null
cat > "$APEXYARD_GH" <<'SH'
#!/bin/bash
[ "$1 $2" = 'repo create' ] || exit 1
SH
/bin/bash "$root/bin/apexyard-init.sh" --one-repo --org example-org --name fork --dir "$sb/fork" > "$sb/both" 2>&1 || cat "$sb/both"
check 'fork list is empty' grep -Fxq 'projects: []' "$sb/fork/apexyard.projects.yaml"
check 'fork list holds no example' bash -c '! grep -q example-app "$1"' _ "$sb/fork/apexyard.projects.yaml"
check 'fork keeps the example file' grep -q example-app "$sb/fork/apexyard.projects.yaml.example"
finish
