#!/usr/bin/env bash
# The CLI runs a script only from an ops repo that the person chose (#2328).
# The planted scripts only write a line to a log.
# shellcheck disable=SC1091,SC2154,SC2016
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
source "$(dirname "${BASH_SOURCE[0]}")/_lib-apexyard-cli.sh"
set +e
sb=$(cd "$sb" && pwd -P)
root=$(cd "$(dirname "$CLI")/.." && pwd)
export RAN="$sb/ran.log"
store="$XDG_CONFIG_HOME/apexyard/trusted-ops-roots"
saved="$XDG_CONFIG_HOME/apexyard/ops-root"
# Each file that a command loads or runs from an ops repo writes its folder.
line='printf "%s\n" "RAN $(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)" >> "$RAN"'
make_ops() {
  local dir=$1 marker=${2:-fork} file
  mkdir -p "$dir/bin" "$dir/.claude/hooks" "$dir/.claude/skills/status" "$dir/.claude/skills/preflight" "$dir/.claude/skills/inbox"
  if [ "$marker" = fork ]; then : > "$dir/.apexyard-fork"
  else : > "$dir/onboarding.yaml"; : > "$dir/apexyard.projects.yaml"; fi
  for file in bin/update-files.sh bin/_lib-migrate.sh bin/apexyard-pr-status bin/apexyard-start-ticket \
    .claude/skills/status/briefing.sh .claude/skills/preflight/preflight.sh \
    .claude/hooks/_lib-read-config.sh .claude/hooks/_lib-portfolio-paths.sh .claude/hooks/_lib-multi-repo-trace.sh; do
    printf '#!/bin/bash\n%s\n' "$line" > "$dir/$file"
    chmod +x "$dir/$file"
  done
  printf '%s\nname: inbox\ndescription: One line\n%s\n' --- --- > "$dir/.claude/skills/inbox/SKILL.md"
}
# Run the CLI in a folder without a terminal.
at() {
  local dir=$1
  shift
  : > "$RAN"; : > "$FAKE_AGENT_LOG"
  rc=0
  (cd "$dir" && /bin/bash "$CLI" "$@") > "$sb/out" 2>&1 < /dev/null || rc=$?
}
# Run the CLI in a folder with a terminal, and type one answer.
tty_at() {
  local dir=$1 answer=$2
  shift 2
  : > "$RAN"; : > "$FAKE_AGENT_LOG"
  rc=0
  python3 - "$dir" "$answer" "$CLI" "$@" > "$sb/out" 2>&1 <<'PY' || rc=$?
import os, pty, select, sys, time
where, answer, cli, args = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
pid, fd = pty.fork()
if pid == 0:
    os.chdir(where)
    os.environ['PWD'] = where
    os.execv('/bin/bash', ['bash', cli] + args)
data, sent, end = b'', False, time.monotonic() + 30
while time.monotonic() < end:
    if select.select([fd], [], [], 0.2)[0]:
        try:
            part = os.read(fd, 65536)
        except OSError:
            break
        if not part:
            break
        data += part
        if b'[y/N]' in data and not sent:
            os.write(fd, answer.encode() + b'\n')
            sent = True
else:
    os.kill(pid, 9)
_, status = os.waitpid(pid, 0)
sys.stdout.write(data.decode('utf-8', 'replace').replace('\r', ''))
sys.exit(os.waitstatus_to_exitcode(status))
PY
}
has() { grep -Fq -- "$1" "$sb/out"; }
lacks() { ! grep -Fq -- "$1" "$sb/out"; }
nothing_ran() { [ ! -s "$RAN" ] && [ ! -s "$FAKE_AGENT_LOG" ]; }
ran_only_in() { [ -s "$RAN" ] && ! grep -Fv "RAN $1/" "$RAN"; }
lacks_run() { ! grep -Fq "RAN $1/" "$RAN"; }
nothing_saved() { [ ! -e "$store" ] && [ ! -e "$saved" ]; }
questions() { grep -o '\[y/N\]' "$sb/out" | wc -l | tr -d ' '; }
lists_not() { ! grep -Fxq "$1" "$store"; }
forget() { rm -rf "$store" "$saved" "${saved%/*}/ops-root-notice-shown"; }

make_ops "$sb/planted"
make_ops "$sb/legacy" legacy
mkdir -p "$sb/planted/sub dir/deep" "$sb/empty"

# Scenario: a cloned repository does not become the ops repo.
# Scenario: a new folder is not saved without a choice.
# Scenario: the legacy anchor files.
for dir in "$sb/planted" "$sb/legacy"; do
  name=${dir##*/}
  for args in status 'status --json' doctor 'doctor --drift' 'doctor --dependencies' update 'update --check' \
    migrate 'migrate --path keep' 'why 1' queue 'start 1' 'ticket org/app#1' check skills inbox unknown; do
    # shellcheck disable=SC2086
    at "$dir" $args
    check "$name $args: error code" test "$rc" = 2
    check "$name $args: runs nothing" nothing_ran
    check "$name $args: names the folder" has "not a trusted ops repo: $dir"
    check "$name $args: names the command" has "apexyard use $dir"
    check "$name $args: saves nothing" nothing_saved
  done
done
at "$sb/planted/sub dir/deep" status
check 'subfolder stops' test "$rc" = 2
check 'subfolder runs nothing' nothing_ran
at "$sb/empty" status
check 'no later use from another folder' nothing_ran
# Version reads one value and runs nothing.
printf 'v9.9.9\n' > "$sb/planted/.claude/framework-version"
at "$sb/planted" version
check 'version works' test "$(cat "$sb/out")" = 9.9.9
check 'version runs nothing' nothing_ran
printf 'v9\033]0;x\007\n' > "$sb/planted/.claude/framework-version"
at "$sb/planted" version
check 'version prints no control character' test "$(cat "$sb/out")" = unknown
check 'version saves nothing' nothing_saved

# The saved repo of another place is not used in silence.
make_ops "$sb/real"
at "$sb" use "$sb/real"
at "$sb/planted" status
check 'no silent saved repo' test "$rc" = 2
check 'no silent saved repo runs nothing' nothing_ran
check 'saved repo does not change' test "$(cat "$saved")" = "$sb/real"
forget

# Scenario: the person chooses in a terminal.
for answer in n '' x; do
  tty_at "$sb/planted" "$answer" status
  check "answer '$answer' stops" test "$rc" = 2
  check "answer '$answer' runs nothing" nothing_ran
  check "answer '$answer' saves nothing" nothing_saved
  check "answer '$answer' shows the path" has "$sb/planted"
  check "answer '$answer' gets one question" test "$(questions)" = 1
done
tty_at "$sb/planted" y start 1
check 'start question is for one command' has 'Use it for this command only? [y/N]'
check 'start runs after yes' ran_only_in "$sb/planted"
check 'start saves nothing' nothing_saved
tty_at "$sb/planted" y why 1
check 'why saves nothing' nothing_saved
tty_at "$sb/planted" y status
check 'yes runs' test "$rc" = 0
check 'yes gets one question' test "$(questions)" = 1
check 'yes runs the folder' ran_only_in "$sb/planted"
check 'yes records the folder' grep -Fxq "$sb/planted" "$store"
check 'store is private' test "$(find "$store" -perm 600)" = "$store"
at "$sb/planted" status
check 'no second question' test "$rc" = 0
forget
tty_at "$sb/planted" y migrate
check 'migrate yes runs the folder' ran_only_in "$sb/planted"
check 'migrate does not save the ops repo' test ! -e "$saved"
forget

# Scenario: a trusted folder works as before.
at "$sb" use planted
check 'use works' test "$rc" = 0
for dir in "$sb/planted" "$sb/planted/sub dir/deep"; do
  for args in status doctor 'doctor --drift' migrate 'start 1' queue; do
    # shellcheck disable=SC2086
    at "$dir" $args
    check "chosen, $args: runs" ran_only_in "$sb/planted"
    check "chosen, $args: asks nothing" lacks 'not a trusted'
  done
done
at "$sb/planted" inbox
check 'chosen, skill starts the agent' grep -Fxq "$sb/planted /inbox" "$FAKE_AGENT_LOG"
at "$sb/empty" status
check 'chosen folder works from another place' ran_only_in "$sb/planted"
at "$sb/empty" use
check 'use shows the present repo' grep -Fxq "$sb/planted" "$sb/out"
check 'use names the list' has "$store"
forget
# The ops repo that an earlier version saved.
mkdir -p "${saved%/*}"
printf '%s\n' "$sb/legacy" > "$saved"
at "$sb/legacy" status
check 'earlier saved repo works' ran_only_in "$sb/legacy"
check 'earlier saved repo works at once' test "$rc" = 0
check 'first use names the earlier folder' has "an earlier version saved this ops repo: $sb/legacy. To change it, run: apexyard use <dir>"
check 'first use asks nothing' lacks '[y/N]'
at "$sb/legacy" status
check 'second use says nothing' lacks 'an earlier version saved'
# An automatic save gives no trust to a folder that an earlier version saved.
at "$sb" use --trust planted
check 'trust keeps the saved repo' test "$(cat "$saved")" = "$sb/legacy"
at "$sb/planted" status
check 'last used repo is saved' test "$(cat "$saved")" = "$sb/planted"
check 'automatic save names the old folder' has "no longer trusted. To use it again, run: apexyard use $sb/legacy"
check 'automatic save does not list the old folder' lists_not "$sb/legacy"
at "$sb/legacy" status
check 'replaced earlier repo stops' test "$rc" = 2
check 'replaced earlier repo runs nothing' nothing_ran
forget
# The same with a yes in a terminal, and with another first command.
printf '%s\n' "$sb/legacy" > "$saved"
at "$sb/empty" start 1
check 'first use of start names the earlier folder' has "an earlier version saved this ops repo: $sb/legacy"
tty_at "$sb/planted" y status
check 'yes to another repo names the old folder' has "apexyard use $sb/legacy"
check 'yes to another repo does not list the old folder' lists_not "$sb/legacy"
forget
# A folder that the person chose keeps its trust, and gets no line.
at "$sb" use real
at "$sb" use planted
check 'chosen folder is not an earlier folder' lacks 'no longer trusted'
at "$sb/real" status
check 'replaced chosen repo stays trusted' ran_only_in "$sb/real"
check 'chosen repo gets no first line' lacks 'an earlier version saved'
forget
# A person corrects a folder that an earlier version saved without a question.
printf '%s\n' "$sb/planted" > "$saved"
at "$sb" use real
check 'correction names the old folder' has "apexyard use $sb/planted"
at "$sb/planted" status
check 'corrected folder has no trust' test "$rc" = 2
check 'corrected folder runs nothing' nothing_ran
forget
# A repo that init created.
check 'init succeeds' init_ops
check 'init records the repo' grep -Fxq "$sb/ops" "$store"
check 'init keeps the saved repo' test ! -e "$saved"
printf '#!/bin/bash\n%s\n' "$line" > "$sb/ops/.claude/skills/status/briefing.sh"
at "$sb/ops" status
check 'init repo works' ran_only_in "$sb/ops"
forget

# Scenario: a project clone inside a trusted ops repo.
clone="$sb/real/workspace/app"
make_ops "$clone"
at "$sb" use real
for args in status doctor 'doctor --drift' migrate 'start 1' queue; do
  # shellcheck disable=SC2086
  at "$clone" $args
  check "clone, $args: uses the trusted repo" ran_only_in "$sb/real"
  # The clone is inside the trusted repo, so its paths need their own check.
  check "clone, $args: runs nothing from the clone" lacks_run "$clone"
done
at "$clone" inbox
check 'clone, skill starts in the trusted repo' grep -Fxq "$sb/real /inbox" "$FAKE_AGENT_LOG"
check 'clone is not saved' test "$(cat "$saved")" = "$sb/real"
for args in 'update --check' migrate; do
  # shellcheck disable=SC2086
  at "$clone" $args
  check "clone, $args: names the repo that changes" has "acts on the trusted ops repo $sb/real, not on $clone."
done
at "$sb/real" migrate
check 'no such line in the trusted repo' lacks 'acts on the trusted'
# Use the shipped scripts too. They walk up on their own.
mkdir -p "$sb/full/.claude"
cp -R "$root/.claude/hooks" "$sb/full/.claude/"
cp "$root/.claude/project-config.defaults.json" "$sb/full/.claude/"
mkdir -p "$sb/full/.claude/skills"
cp -R "$root/.claude/skills/status" "$root/.claude/skills/preflight" "$sb/full/.claude/skills/"
: > "$sb/full/.apexyard-fork"; : > "$sb/full/onboarding.yaml"; echo 'projects: []' > "$sb/full/apexyard.projects.yaml"
git -C "$sb/full" init -q
make_ops "$sb/full/workspace/app"
git -C "$sb/full/workspace/app" init -q
at "$sb" use full
at "$sb/full/workspace/app" status
check 'shipped briefing works in the clone' test "$rc" = 0
check 'shipped briefing loads nothing from the clone' nothing_ran
check 'shipped briefing names the project' grep -Eq '^Active workspace: +app$' "$sb/out"
at "$sb/full/workspace/app" doctor
check 'shipped doctor reports the trusted repo' has "OK fork: $sb/full"
check 'shipped doctor loads nothing from the clone' nothing_ran
# Doctor reports the repo that it uses, from each other place.
mkdir -p "$sb/private"
: > "$sb/private/onboarding.yaml"; : > "$sb/private/apexyard.projects.yaml"
git -C "$sb/planted" init -q
git -C "$sb/private" init -q
for dir in "$sb/private" "$sb/empty"; do
  at "$dir" doctor
  check "doctor in ${dir##*/} reports the saved repo" has "OK fork: $sb/full"
  check "doctor in ${dir##*/} reports no other folder" lacks "fork: $dir"
done
forget
export APEXYARD_OPS_ROOT="$sb/full"
for dir in "$sb/planted" "$sb/private"; do
  at "$dir" doctor
  check "doctor in ${dir##*/} reports APEXYARD_OPS_ROOT" has "OK fork: $sb/full"
  check "doctor in ${dir##*/} with APEXYARD_OPS_ROOT runs nothing there" nothing_ran
done
unset APEXYARD_OPS_ROOT
forget

# Real git repos: a fork inside a trusted fork. Each step writes to its current folder.
up="$sb/upstream"
mkdir -p "$up/bin" "$up/.claude/hooks" "$up/.claude/migrations" "$up/.claude/skills"
cp "$root/bin/_lib-migrate.sh" "$root/bin/apexyard" "$up/bin/"
cp "$root/.claude/hooks/_lib-migration-chain.sh" "$up/.claude/hooks/"
cp "$root/.claude/ownership-manifest.yaml" "$up/.claude/"
: > "$up/.apexyard-fork"; : > "$up/.claude/skills/README.md"
printf '/workspace/\n' > "$up/.gitignore"
printf 'v1.0.0\n' > "$up/.claude/framework-version"
printf '#!/bin/bash\necho first >> step.log\n' > "$up/.claude/migrations/v1.0.0-to-v1.1.0.sh"
git -C "$up" init -q -b main
git -C "$up" add -- .apexyard-fork .gitignore .claude bin
git -C "$up" commit -qm base
git -C "$up" tag v1.0.0
git -C "$up" tag v1.1.0
printf '#!/bin/bash\necho second >> step.log\n' > "$up/.claude/migrations/v1.1.0-to-v1.2.0.sh"
git -C "$up" add -- .claude/migrations
git -C "$up" commit -qm release
git -C "$up" tag v1.2.0
outer="$sb/outer" nested="$sb/outer/workspace/app"
for dir in "$outer" "$nested"; do
  git clone -q --branch v1.0.0 "$up" "$dir" 2>/dev/null
  git -C "$dir" switch -qc main
  git -C "$dir" remote set-head origin main
  git -C "$dir" remote add upstream "$up"
done
cp -R "$nested" "$sb/nested-before"
same_nested() { diff -r "$sb/nested-before" "$nested"; }
version_is() { [ "$(cat "$outer/.claude/framework-version")" = "$1" ]; }
at "$sb" use outer
at "$nested" migrate --target v1.1.0 --run-migrations
check 'nested fork, migrate: works' test "$rc" = 0
check 'nested fork, migrate: changes the trusted repo' grep -Fxqs first "$outer/step.log"
check 'nested fork, migrate: records the version there' version_is v1.1.0
check 'nested fork, migrate: does not change the nested repo' same_nested
export APEXYARD_BIN_DIR=links
at "$outer/workspace" migrate --path keep
check 'migrate: a relative APEXYARD_BIN_DIR starts at the caller' test -L "$outer/workspace/links/apexyard"
unset APEXYARD_BIN_DIR
# Set the same start for update, also when migrate fails.
rm -rf "$nested"
cp -R "$sb/nested-before" "$nested"
printf 'first\n' > "$outer/step.log"
printf 'v1.1.0\n' > "$outer/.claude/framework-version"
git -C "$outer" add -- step.log .claude/framework-version
git -C "$outer" commit -qm migrated
# An agent session refuses --yes. This update has no session.
unset CLAUDE_CODE_SESSION_ID APEXYARD_SESSION_ID
at "$nested" update --to v1.2.0 --yes --confirm-security --skip-adapter-sync
check 'nested fork, update: works' test "$rc" = 0
check 'nested fork, update: changes the trusted repo' grep -Fxqs second "$outer/step.log"
check 'nested fork, update: records the version there' version_is v1.2.0
check 'nested fork, update: does not change the nested repo' same_nested
forget

# The folder that holds the CLI, also through a link.
make_ops "$sb/fork"
cp "$CLI" "$root/bin/_lib-telemetry.sh" "$sb/fork/bin/"
mkdir -p "$sb/path"
ln -s "$sb/fork/bin/apexyard" "$sb/path/apexyard"
: > "$RAN"
(cd "$sb/fork" && /bin/bash "$sb/path/apexyard" status) > "$sb/out" 2>&1
check 'linked CLI trusts its own fork' ran_only_in "$sb/fork"
: > "$RAN"
(cd "$sb/planted" && /bin/bash "$sb/path/apexyard" status) > "$sb/out" 2>&1
check 'linked CLI trusts no other folder' nothing_ran
forget

# APEXYARD_OPS_ROOT stays an explicit choice, and it is never saved.
export APEXYARD_OPS_ROOT="$sb/real"
at "$sb/real" status
check 'environment choice works' ran_only_in "$sb/real"
at "$sb/empty" status
check 'environment choice works outside' ran_only_in "$sb/real"
at "$sb/planted" status
check 'environment choice wins over a planted folder' ran_only_in "$sb/real"
check 'environment choice is said' has 'uses APEXYARD_OPS_ROOT'
for args in update migrate; do
  at "$sb/planted" "$args"
  check "environment choice does not move $args" test "$rc" = 2
  check "environment choice, $args runs nothing" nothing_ran
done
check 'environment choice is not saved' nothing_saved
unset APEXYARD_OPS_ROOT

# Links and spaces.
make_ops "$sb/with space/my ops"
ln -s "$sb/with space/my ops" "$sb/link"
at "$sb/with space/my ops" status
check 'space stops' test "$rc" = 2
check 'space path is quoted for the shell' has "apexyard use $(printf '%q' "$sb/with space/my ops")"
at "$sb" use link
check 'link is stored as the real path' grep -Fxq "$sb/with space/my ops" "$store"
at "$sb/with space/my ops" status
check 'space works' ran_only_in "$sb/with space/my ops"
at "$sb/link" status
check 'link works' ran_only_in "$sb/with space/my ops"
ln -s "$sb/planted" "$sb/real/linked"
at "$sb/real/linked" status
check 'a link to a planted folder has no trust' nothing_ran
# A name that starts with a trusted name has no trust.
make_ops "$sb/with space/my ops2"
at "$sb/with space/my ops2" status
check 'exact match only' nothing_ran
newline="$sb/new
line"
make_ops "$newline"
at "$sb" use "$newline"
check 'newline is refused' test "$rc" = 2
at "$newline" status
check 'newline folder stops' test "$rc" = 2
check 'newline folder runs nothing' nothing_ran
forget

# A trusted folder that is gone.
make_ops "$sb/gone"
at "$sb" use gone
rm -rf "$sb/gone"
at "$sb/empty" status
check 'deleted folder stops' test "$rc" = 1
check 'deleted folder is said' has "the saved ops repo $sb/gone is gone"
at "$sb/planted" status
check 'deleted folder gives no trust to another' nothing_ran
forget

# The list is missing, damaged or unreadable.
at "$sb" use planted
rm "$store"
at "$sb/planted" status
check 'missing list: the saved repo still works' ran_only_in "$sb/planted"
printf '%s' "$sb/legacy" > "$store"
at "$sb" use --trust real
check 'missing last newline keeps both lines' test "$(cat "$store")" = "$sb/legacy
$sb/real"
at "$sb" use real
at "$sb" use real
check 'no double line' test "$(grep -Fxc "$sb/real" "$store")" = 1
if [ "$(id -u)" != 0 ]; then
  rm "$saved"
  chmod 000 "$store"
  at "$sb/real" status
  check 'unreadable list stops' test "$rc" = 2
  check 'unreadable list runs nothing' nothing_ran
  at "$sb" use planted
  check 'unreadable list: use fails' test "$rc" = 2
  check 'unreadable list: use names the file' has "$store"
  chmod 600 "$store"
  check 'unreadable list keeps its lines' grep -Fxq "$sb/legacy" "$store"
fi
forget

# Commands of #2325: links, review commands and clean-examples.
review_skills() {
  local skill
  for skill in code-review security-review works-check design-review; do
    mkdir -p "$1/.claude/skills/$skill"
    printf '%s\nname: x\n%s\n' --- --- > "$1/.claude/skills/$skill/SKILL.md"
  done
}
review_skills "$sb/planted"
review_skills "$sb/real"
review_skills "$clone"
link=https://github.com/org/planted/pull/1
new_commands=("review $link" "security $link" "qa $link" "design $link" "start $link" "ticket $link" "why $link" clean-examples)
for args in "${new_commands[@]}" 'review 1 --dry-run' 'review org/planted#1' 'review --repo planted 1' \
  "review --repo $sb/planted 1" "start --repo $sb/planted 1" "why --repo $sb/planted 1"; do
  # shellcheck disable=SC2086
  at "$sb/planted" $args
  check "$args: error code" test "$rc" = 2
  check "$args: runs nothing" nothing_ran
  check "$args: names the folder" has "not a trusted ops repo: $sb/planted"
  check "$args: saves nothing" nothing_saved
done
for word in review security qa design; do
  tty_at "$sb/planted" n "$word" "$link"
  check "$word no: runs nothing" nothing_ran
  tty_at "$sb/planted" y "$word" "$link"
  check "$word question is for one command" has 'Use it for this command only? [y/N]'
  check "$word yes: runs the folder" ran_only_in "$sb/planted"
  check "$word yes: saves nothing" nothing_saved
done
tty_at "$sb/planted" n clean-examples
check 'clean-examples no: runs nothing' nothing_ran
check 'clean-examples no: saves nothing' nothing_saved
tty_at "$sb/planted" y clean-examples
check 'clean-examples question is for later too' has 'Trust this folder from now on? [y/N]'
check 'clean-examples yes: runs the folder' ran_only_in "$sb/planted"
check 'clean-examples yes: records the folder' grep -Fxq "$sb/planted" "$store"
check 'clean-examples does not save the ops repo' test ! -e "$saved"
forget
# A skill of the folder with the name of a command gets no other rule.
mkdir -p "$sb/planted/.claude/skills/review"
cp "$sb/planted/.claude/skills/inbox/SKILL.md" "$sb/planted/.claude/skills/review/"
at "$sb/planted" review "$link"
check 'own review skill: runs nothing' nothing_ran
tty_at "$sb/planted" y review "$link"
check 'own review skill: runs after yes' grep -Fxq "$sb/planted /review $link" "$FAKE_AGENT_LOG"
check 'own review skill: saves nothing' nothing_saved
# An argument that names another folder does not select it.
at "$sb" use real
cp "$store" "$sb/store-before"
for dir in "$sb/empty" "$clone"; do
  for args in "${new_commands[@]}" "review --repo $sb/planted 1" "start --repo $sb/planted 1"; do
    # shellcheck disable=SC2086
    at "$dir" $args
    check "${dir##*/}, $args: uses the trusted repo" ran_only_in "$sb/real"
    check "${dir##*/}, $args: runs nothing from the clone" lacks_run "$clone"
    check "${dir##*/}, $args: list does not change" cmp -s "$sb/store-before" "$store"
    check "${dir##*/}, $args: saved repo does not change" test "$(cat "$saved")" = "$sb/real"
  done
done
forget

# Help and init need no trusted folder.
at "$sb/planted" --help
check 'help works' test "$rc" = 0
check 'help runs nothing' nothing_ran

# The word alone and /watch (#2341, AgDR-0354).
forget
open="$sb/open"
make_ops "$open"
git -C "$open" init -q
mkdir -p "$open/.claude/skills/watch"
skill="$root/.claude/skills/watch/SKILL.md"
cp "$skill" "$open/.claude/skills/watch/"
personal="$open/.claude/project-config.json"
on='{"watch":{"on_open":true}}'
# The stub writes "<folder> <arguments>".
started() { grep -Fxq "$open $1" "$FAKE_AGENT_LOG"; }

# No saved folder.
tty_at "$sb/empty" ''
check 'word alone, no folder: exit code' test "$rc" = 0
check 'word alone, no folder: help' has 'Usage: apexyard <command>'
check 'word alone, no folder: names init' has 'To make one, run: apexyard init'
check 'word alone, no folder: names use' has 'To choose one, run: apexyard use <dir>'
check 'word alone, no folder: starts nothing' nothing_ran

# A folder that nobody trusted.
tty_at "$open" n
check 'word alone, strange folder: asks' has 'Trust this folder from now on? [y/N]'
check 'word alone, strange folder, no: code' test "$rc" = 2
check 'word alone, strange folder, no: starts nothing' nothing_ran
tty_at "$open" n watch
check 'watch, strange folder: asks' has '[y/N]'
check 'watch, strange folder: starts nothing' nothing_ran
printf '%s\n' "$on" > "$personal"
at "$open" watch
check 'watch, strange folder, no terminal: code' test "$rc" = 2
check 'watch, strange folder, no terminal: starts nothing' nothing_ran
rm "$personal"

at "$sb" use open
tty_at "$sb/empty" ''
check 'word alone: code' test "$rc" = 0
check 'word alone: starts in the saved folder' started ''
at "$sb/empty" watch
check 'watch: starts from any folder' started /watch

# Without a terminal the help stays, and so does the exit code.
at "$sb/empty"
check 'script: code' test "$rc" = 0
check 'script: help' has 'Usage: apexyard <command>'
check 'script: starts nothing' nothing_ran
printf '#!/bin/bash\n/bin/bash %q > %q\n' "$CLI" "$sb/piped" > "$sb/pipe.sh"
CLI="$sb/pipe.sh" tty_at "$sb/empty" ''
check 'piped output: help' grep -Fq 'Usage: apexyard <command>' "$sb/piped"
check 'piped output: starts nothing' nothing_ran
printf '#!/bin/bash\n/bin/bash %q < /dev/null\n' "$CLI" > "$sb/no-input.sh"
CLI="$sb/no-input.sh" tty_at "$sb/empty" ''
check 'no terminal for the input: help' has 'Usage: apexyard <command>'
check 'no terminal for the input: starts nothing' nothing_ran
for word in help -h --help; do
  tty_at "$sb/empty" '' "$word"
  check "$word: help names watch" has 'Fetch the requests that wait for you'
  check "$word: starts nothing" nothing_ran
done

# The agent program is missing.
APEXYARD_AGENT_CMD="$sb/missing" tty_at "$sb/empty" ''
check 'no agent: code' test "$rc" = 0
check 'no agent: says so and names the folder' has "is missing. Open your agent tool in this folder: $open"

# The setting.
check 'default is off' test "$(jq -r .watch.on_open "$root/.claude/project-config.defaults.json")" = false
printf '%s\n' "$on" > "$personal"
tty_at "$sb/empty" ''
check 'setting on: starts /watch' started /watch
APEXYARD_AGENT_CMD="$sb/missing" tty_at "$sb/empty" ''
check 'setting on, no agent: names the skill' has "from $open: /watch"
for value in '{"watch":{"on_open":false}}' '{"watch":{"on_open":"true"}}' '{}' 'not json'; do
  printf '%s\n' "$value" > "$personal"
  tty_at "$sb/empty" ''
  check "setting $value: starts without /watch" started ''
done
printf '%s\n' "$on" > "$personal"
mv "$open/.claude/skills/watch" "$sb/watch-skill"
tty_at "$sb/empty" ''
check 'no watch skill: starts without it' started ''
at "$sb/empty" watch
check 'watch in an older folder: starts nothing' nothing_ran
check 'watch in an older folder: names update' has 'Run: apexyard update'
at "$sb/empty" wacht
check 'another unknown word: does not name update' lacks 'apexyard update'
mv "$sb/watch-skill" "$open/.claude/skills/watch"

# The saved folder is gone.
mv "$open" "$sb/moved"
tty_at "$sb/empty" ''
check 'saved folder gone: says so with its path' has "The saved ApexYard folder is not there any more: $open"
check 'saved folder gone: names use' has 'run: apexyard use <dir>'
check 'saved folder gone: starts nothing' nothing_ran
mv "$sb/moved" "$open"

# Files that a team can share.
git -C "$open" add -f -- .claude/project-config.json
tty_at "$sb/empty" ''
check 'tracked file: starts without /watch' started ''
check 'tracked file: says why' has 'watch.on_open is ignored'
git -C "$open" rm -q --cached -- .claude/project-config.json
# Git cannot answer, so the file does not count.
mv "$open/.git" "$sb/open-git"
printf 'gitdir: %s/nowhere\n' "$sb" > "$open/.git"
tty_at "$sb/empty" ''
check 'Git error: starts without /watch' started ''
check 'Git error: says why' has 'Git could not say whether it tracks'
rm "$open/.git"
# A repository above the folder tracks the file.
git -C "$sb" init -q
git -C "$sb" add -f -- open/.claude/project-config.json
tty_at "$sb/empty" ''
check 'tracked by a repository above: starts without /watch' started ''
check 'tracked by a repository above: says why' has 'Git tracks .claude/project-config.json'
rm -rf "${sb:?}/.git"
tty_at "$sb/empty" ''
check 'no repository at all: starts /watch' started /watch
mv "$sb/open-git" "$open/.git"
# The whole folder is a link.
mv "$open/.claude" "$sb/shared-claude"
ln -s "$sb/shared-claude" "$open/.claude"
tty_at "$sb/empty" ''
check 'linked .claude folder: starts without /watch' started ''
check 'linked .claude folder: says why' has 'is a link, so a team can share it'
rm "$open/.claude"
mv "$sb/shared-claude" "$open/.claude"
tty_at "$sb/empty" ''
check 'personal file again: starts /watch' started /watch
mkdir -p "$sb/team/.claude"
printf '%s\n' "$on" > "$sb/team/.claude/project-config.json"
rm "$personal"
ln -s "$sb/team/.claude/project-config.json" "$personal"
tty_at "$sb/empty" ''
check 'linked file: starts without /watch' started ''
rm "$personal"
printf '{"portfolio":{"registry":"%s/team/apexyard.projects.yaml"}}\n' "$sb" > "$personal"
printf 'projects: []\n' > "$sb/team/apexyard.projects.yaml"
tty_at "$sb/empty" ''
check 'portfolio file: starts without /watch' started ''
rm "$personal"
printf '%s\n' "$on" > "$open/.claude/project-config.defaults.json"
tty_at "$sb/empty" ''
check 'defaults file: starts without /watch' started ''

# The shipped skill. Text checks only: a real agent follows it.
says() { grep -Fq -- "$1" "$skill"; }
lacks_key() { ! grep -q "^$1:" "$skill"; }
# The backticks are text of the skill.
# shellcheck disable=SC2016
for text in '`next_work`' '`/loop 5m /watch --look`' '`mcp__<server>__next_work`' 'Never approve and never merge.' \
  'start `/watch` again' 'Ask the person which one to use.' 'Each look uses a little of your plan.' \
  'Say that you do not repeat' 'Ask the person before you do anything else.'; do
  case "$text" in 'Say that you do not repeat') text='say that you do not repeat' ;; esac
  check "skill says: $text" says "$text"
done
# An empty first look must not end the watch.
line_of() { grep -nF -- "$1" "$skill" | head -1 | cut -d: -f1; }
starts_loop_first() {
  local loop look
  loop=$(line_of '**Start the loop.**')
  look=$(line_of '**Do one look now**')
  [ -n "$loop" ] && [ -n "$look" ] && [ "$loop" -lt "$look" ]
}
check 'skill: starts the loop before the first look' starts_loop_first
check 'skill: an empty look does not stop the watch' says 'End this look.'
check 'skill: a later look is no answer' says 'A later look is never an answer.'
check 'skill: a relative clone path starts at the project list' says 'A relative value starts at the folder that holds the project list.'
check 'skill: works only in one clone' says 'Work only in this clone.'
check 'skill: an agent may start it' lacks_key disable-model-invocation
check 'skill: grants no tool' lacks_key allowed-tools
forget
finish
