#!/usr/bin/env bash
# The interactive first run of apexyard init (me2resh/apexyard#2319).
# Offline: fake gh, fake agents and a local git source.
# shellcheck disable=SC1091,SC2154
source "$(dirname "${BASH_SOURCE[0]:-$0}")/test_local_copy_init.sh"

# A release tag is annotated.
git -C "$sb/framework.git" tag -f -a v6.1.0 -m release v6.1.0 > /dev/null

# Only the fake agents may be visible. Real ones live outside this PATH.
unset APEXYARD_AGENT_CMD
ln -sf "$(command -v git)" "$sb/tools/git"
ln -sf "$(command -v jq)" "$sb/tools/jq"
mkdir -p "$sb/agents" "$sb/cwd"
export FAKE_AGENT_LOG="$sb/agent.log"
for name in claude codex cursor opencode; do
  # The stub expands these variables when it runs.
  # shellcheck disable=SC2016
  printf '#!/bin/bash\nprintf "%%s|%%s|%%s\\n" "${0##*/}" "$PWD" "$*" >> "$FAKE_AGENT_LOG"\n' > "$sb/agents/$name"
  chmod +x "$sb/agents/$name"
done
export PATH="$sb/agents:$sb/tools:/usr/bin:/bin"

out="$sb/run.out" rc=0
# run INPUT [init flags]. Sets rc.
run() {
  local input=$1; shift
  rc=0
  # The input is a printf format, so that each test can write \n.
  # shellcheck disable=SC2059
  printf "$input" | (cd "$sb/cwd" && bash "$root/bin/apexyard" init --ref v6.1.0 "$@") > "$out" 2>&1 || rc=$?
}
has() { grep -Fq -- "$1" "$out"; }
lacks() { ! grep -Eq -- "$1" "$out"; }
onboard='Read .claude/skills/onboard/SKILL.md and follow it.'

# Codex: asked, set up, opened.
run "$sb/d1\n\nacme\np1\ncodex\ny\ny\n" -i
copy="$sb/d1/apexyard"
check 'codex run succeeds' test "$rc" = 0
check 'agent question' has 'Coding agent (claude, codex, cursor, opencode, pi, other) [claude]:'
check 'installed agent marked' grep -Eq '^  codex +\(installed\)$' "$out"
check 'missing agent not marked' grep -Eq '^  pi *$' "$out"
check 'account is the gh account' has 'gh is signed in as alice.'
check 'full private repo shown' has 'Private repository: acme/p1'
check 'no annotated tag warning' lacks 'is not a commit'
check 'no detached HEAD advice' lacks 'detached HEAD'
check 'codex adapter generated' test -f "$copy/.codex/hooks.json"
check 'codex adapter keeps the copy clean' test -z "$(git -C "$copy" status --porcelain -- .codex .agents)"
check 'codex trust is stated' has 'trust the project hooks'
check 'codex offer' has 'Open Codex now? (y/n) [y]:'
check 'codex starts in the copy' grep -Fxq "codex|$copy|$onboard" "$FAKE_AGENT_LOG"

# opencode: setup not run, exact command, offer defaults to no.
: > "$FAKE_AGENT_LOG"
run "$sb/d2\n\nacme\np2\nopencode\ny\n\n" -i
check 'opencode run succeeds' test "$rc" = 0
check 'opencode not claimed' has 'opencode setup is not done.'
check 'opencode command' has "cd $sb/d2/apexyard && (cd harness-adapters/opencode && npm install) && bash bin/install-opencode-adapter.sh && bash bin/sync-opencode-commands.sh"
check 'opencode writes nothing' test ! -e "$sb/d2/apexyard/.opencode/plugins"
check 'opencode offer defaults to no' has 'Open opencode now? (y/n) [n]:'
check 'opencode not started' test ! -s "$FAKE_AGENT_LOG"
run "$sb/d2b\n\nacme\np2b\nopencode\ny\ny\n" -i
check 'opencode starts with a prompt flag' grep -Fxq "opencode|$sb/d2b/apexyard|--prompt $onboard" "$FAKE_AGENT_LOG"

# pi is not installed: command only, no offer.
run "$sb/d3\n\nacme\np3\npi\ny\n" -i
check 'pi run succeeds' test "$rc" = 0
check 'pi command' has "cd $sb/d3/apexyard && (cd harness-adapters/pi && npm install) && bash bin/install-pi-adapter.sh"
check 'pi no offer' lacks 'Open pi now'

# Cursor: the setup changes the home folder, so init prints it.
: > "$FAKE_AGENT_LOG"
run "$sb/d4\n\nacme\np4\ncursor\ny\ny\n" -i
check 'cursor command' has "cd $sb/d4/apexyard && bash bin/install-cursor-adapter.sh"
check 'cursor toggle' has 'Include third-party'
check 'cursor home untouched' test ! -e "$HOME/.cursor"
check 'cursor opens the folder' grep -Fxq "cursor|$sb/d4/apexyard|$sb/d4/apexyard" "$FAKE_AGENT_LOG"

run "$sb/d5\n\nacme\np5\nother\ny\n" -i
check 'other line' has 'ApexYard has no adapter for your agent.'
check 'other no offer' lacks 'Open .* now'

: > "$FAKE_AGENT_LOG"
run "$sb/d6\n\nacme\np6\n\ny\ny\n" -i
check 'claude is the default' grep -Fxq "claude|$sb/d6/apexyard|/onboard" "$FAKE_AGENT_LOG"

# The --agent flag skips the question.
run "$sb/d7\n\nacme\np7\ny\n\n" -i --agent pi
check 'flag skips agent question' lacks 'Coding agent \('
check 'flag gets the same advice' has 'pi setup is not done.'

# Without Claude, the default is the first installed agent.
mv "$sb/agents/claude" "$sb/claude.off"
run "$sb/d8\n\nacme\np8\n\nn\n" -i
check 'first installed is the default' has 'other) [codex]:'
mv "$sb/claude.off" "$sb/agents/claude"

# Unclear answers are asked again.
run "$sb/d9\nnwe\nnew\nacme\np9\ncodx\nother\ny]\ny\n" -i
check 'typing slips recover' test "$rc" = 0
check 'new or join explained' has 'Please answer new or join.'
check 'agent explained' has 'Please answer claude, codex, cursor, opencode, pi or other.'
check 'yes or no explained' has 'Please answer y or n'
check 'slip still creates' test -d "$sb/d9/apexyard/.git"

# A broken input cannot loop.
run "$sb/d10\n\nacme\np10\nother\nq\nq\nq\ny\n" -i
check 'continue limit exit' test "$rc" = 2
check 'continue limit reason' has 'no clear answer for Continue?'
check 'continue limit creates nothing' test ! -e "$sb/d10"
run "q\nq\nq\nnew\n" -i --dir "$sb/d10b"
check 'choice limit exit' test "$rc" = 2
run "$sb/d10\n\nacme\np10\nother\n" -i
check 'end of input is an error' test "$rc" = 2
check 'end of input reason' has 'no answer for Continue?'
run "new\np1\nx]\ny\n" -i --org acme --dir "$sb/d11" --dry-run
check 'join offer asks again' test "$rc" = 0
check 'join offer explained' has 'Please answer y or n'

# The parent folder defaults to the current folder.
run "\n\nacme\np12\nother\nn\n" -i
check 'folder question' has "[$sb/cwd]:"
check 'folder default used' has "at $sb/cwd/apexyard with"
check 'no is still no' has 'Nothing created.'

# Join by answer is still a person at a terminal.
run "$sb/d13\njoin\nacme/p1\nother\nn\n" -i
check 'join answer asks folder and agent' has 'Coding agent ('
check 'join shows the repo' has 'Private repository: acme/p1'

# Scripts ask nothing and change nothing extra.
run '' --yes --org acme --name p14 --dir "$sb/d14" --agent codex
check 'yes succeeds' test "$rc" = 0
check 'yes asks nothing' lacks 'Coding agent \(|Parent folder|Continue\?|now\?'
check 'yes runs no adapter' test ! -e "$sb/d14/apexyard/.codex"
check 'yes prints the command' has "cd $sb/d14/apexyard && bash bin/sync-codex-adapter.sh"
run '' --join acme/p1 -i --dir "$sb/d15" --dry-run
check 'join flag asks nothing new' lacks 'Coding agent \(|Parent folder'
run '\n' -i --org acme --dry-run
check 'dry run asks nothing new' lacks 'Coding agent \(|Parent folder'

# A real git failure still shows and stops init.
rc=0
bash "$root/bin/apexyard" init --yes --org acme --name p16 --dir "$sb/d16" --ref v6.9.9 > "$out" 2>&1 || rc=$?
check 'bad tag fails' test "$rc" -ne 0
check 'bad tag shows the git error' grep -Eq 'fatal: .*v6\.9\.9' "$out"
check 'bad tag stops init' has 'Init stopped at step 8.'

# A choice is one whole word. Two words or a glob are not an answer.
creates=$(grep -c '^repo create' "$FAKE_GH_LOG")
touch "$sb/cwd/claude"
run "$sb/e1\n\nacme\ne1\nclaude codex\n*\nother\nn\n" -i
check 'two agents are no answer' test "$(grep -c 'Please answer claude, codex' "$out")" = 2
run "$sb/e1b\n\nacme\ne1b\nclaude codex\ny\n" -i
check 'two agents install nothing' test ! -e "$sb/e1b"
run "$sb/e2\nnew join\nacme\ne2\nother\ny\n" -i
check 'two words for new or join' test "$rc" = 2
check 'two words create no repo' test "$(grep -c '^repo create' "$FAKE_GH_LOG")" = "$creates"
run "$sb/e3\n*\n\nacme\ne3\n\nn\n" -i
check 'glob is no answer for new or join' has 'Please answer new or join.'
check 'empty answers take the defaults' has 'Nothing created.'
run "$sb/d6\nopen other\n*\nopen other\n" -i
check 'two copy choices are no answer' test "$rc" = 2
check 'two copy choices explained' has 'Please answer one of: open other.'
for value in 'claude codex' '*'; do
  run '' --yes --org acme --name e4 --dir "$sb/e4" --agent "$value"
  check "flag refuses $value" has "invalid agent: $value"
  run '' --one-repo --yes --org acme --name e4 --dir "$sb/e4" --agent "$value"
  check "one-repo flag refuses $value" has "invalid agent: $value"
done
rm "$sb/cwd/claude"

# A typo in a name is asked again. A flag value still stops init.
run "$sb/e5\n\nac me\nacme\nbad name\ne5\nother\nn\n" -i
check 'organisation asked again' has 'invalid organisation name'
check 'repository asked again' has 'invalid repository name'
check 'corrected names are used' has 'Private repository: acme/e5'
run "$sb/e6\njoin\nacme\nacme/p1\nother\nn\n" -i
check 'portfolio slug asked again' has 'Private repository: acme/p1'
run "$sb/e7\n\nac me\nac me\nac me\n" -i
check 'name limit' test "$rc" = 2
run '' --yes --org 'ac me' --dir "$sb/e8"
check 'script name typo stops' has 'invalid organisation name'
check 'script name typo asks nothing' lacks 'GitHub account'

# A copy that is already there.
copy="$sb/d6/apexyard" portfolio="$sb/d6/p6"
creates=$(grep -c '^repo create' "$FAKE_GH_LOG")
# Everything that init could change in an existing install.
state() {
  git -C "$copy" rev-parse HEAD
  git -C "$copy" status --porcelain
  git -C "$portfolio" status --porcelain
  cksum "$copy/.claude/project-config.json" "$copy/.claude/framework-version" "$XDG_CONFIG_HOME/apexyard/ops-root"
}
state > "$sb/state.before"
unchanged() { state > "$sb/state.after"; cmp -s "$sb/state.before" "$sb/state.after"; }

: > "$FAKE_AGENT_LOG"
run "$sb/d6\n\n\n" -i
check 'copy found' has "ApexYard is already installed in $copy"
check 'copy version' has 'Version: v6.1.0'
check 'copy portfolio' has "Portfolio: acme/p6 in $portfolio"
check 'no account or repo question' lacks 'GitHub account|Repository name|new/join'
check 'same version is said' has 'already has the version of this installer (v6.1.0)'
check 'same version offers no update' lacks '^  update '
check 'open is the default' grep -Fxq "claude|$copy|" "$FAKE_AGENT_LOG"
check 'open changes nothing' unchanged

run "$sb/d6\n" -i
check 'end of input at the choice' test "$rc" = 2
check 'end of input changes nothing' unchanged

run "$sb/d6\nother\n$sb/d17\n\nacme\np17\nother\ny\n" -i
check 'other folder installs' test -d "$sb/d17/apexyard/.git"
check 'other folder keeps the first copy' grep -q '^framework_version: v6.1.0$' "$portfolio/apexyard-portfolio.yaml"
creates=$((creates + 1))
# The new install saved its own folder. Take a new snapshot.
state > "$sb/state.before"

run '' --yes --org acme --dir "$sb/d6" --ref v6.1.1
check 'script stops' test "$rc" = 2
check 'script names version and folder' has "an ApexYard copy (v6.1.0) is already at $copy"
check 'script names the update command' has "cd $copy && apexyard update --to v6.1.1"
check 'script changes nothing' unchanged
run '' --org acme --dir "$sb/d6"
check 'no terminal stops' test "$rc" = 2
check 'no terminal names the command' has "cd $copy && apexyard update"
check 'no create for an existing copy' test "$(grep -c '^repo create' "$FAKE_GH_LOG")" = "$creates"

# A copy with no adapter does not start the agent without a clear yes.
: > "$FAKE_AGENT_LOG"
run "$sb/d14\n\ncodex\n\n" -i
check 'pending setup is asked' has 'Open Codex now? (y/n) [n]:'
check 'pending setup starts nothing' test ! -s "$FAKE_AGENT_LOG"
run "$sb/d14\n\ncodex\ny\n" -i
check 'pending setup opens on yes' grep -Fxq "codex|$sb/d14/apexyard|" "$FAKE_AGENT_LOG"

# The npm launcher checks a join with --dry-run before the real run.
run '' --join acme/p6 -i --dir "$sb/d6" --dry-run
check 'join check passes with a copy' test "$rc" = 0
run '' --join acme/p6 --dir "$sb/d6" --dry-run
check 'join check without terminal stops' test "$rc" = 2

# The portfolio is gone.
mv "$sb/d7/p7" "$sb/p7.off"
run "$sb/d7\nupdate\nopen\n\n" -i --ref v6.1.1
check 'missing portfolio is said' has '(missing or unreadable)'
check 'missing portfolio offers no update' has 'Please answer one of: open other.'
run '' --yes --dir "$sb/d7"
check 'script with missing portfolio' has '(missing or unreadable)'
mv "$sb/p7.off" "$sb/d7/p7"

# A folder that only has the name is not a copy.
mkdir -p "$sb/junk/apexyard/.claude/skills"
touch "$sb/junk/apexyard/.apexyard-fork"
run "$sb/junk\n\nacme\np18\nother\n" -i
check 'other content is no copy' lacks 'already installed'
check 'other content stops as before' has "$sb/junk/apexyard is occupied."
check 'other content creates nothing' test ! -e "$sb/junk/p18"

# A newer release. The update goes through apexyard update and keeps local edits.
local_file=.claude/skills/update/local-copy-test.txt
printf 'first\nsecond\nupstream\n' > "$sb/framework/$local_file"
git -C "$sb/framework" add -- "$local_file"
git -C "$sb/framework" -c core.hooksPath=/dev/null commit -qm next
git -C "$sb/framework" tag -a v6.1.1 -m release
git -C "$sb/framework" push -q "$APEXYARD_FRAMEWORK_URL" refs/tags/v6.1.1

# A conflicting local edit: nothing is written.
printf 'first\nsecond\nmine\n' > "$sb/d9/apexyard/$local_file"
before=$(git -C "$sb/d9/apexyard" rev-parse HEAD)
run "$sb/d9\nupdate\n" -i --ref v6.1.1
check 'conflict fails' test "$rc" = 1
check 'conflict is reported' has 'the update did not finish'
check 'conflict keeps the edit' grep -q '^mine$' "$sb/d9/apexyard/$local_file"
check 'conflict keeps HEAD' test "$(git -C "$sb/d9/apexyard" rev-parse HEAD)" = "$before"
check 'conflict keeps the pin' grep -q '^framework_version: v6.1.0$' "$sb/d9/p9/apexyard-portfolio.yaml"

printf 'local\nsecond\nthird\n' > "$copy/$local_file"
run "$sb/d6\nupdate\nn\n" -i --ref v6.1.1
check 'update offered' has 'Update it to v6.1.1.'
check 'update succeeds' test "$rc" = 0
check 'local edit survives' grep -q '^local$' "$copy/$local_file"
check 'upstream edit applied' grep -q '^upstream$' "$copy/$local_file"
check 'version moved' grep -Fxq v6.1.1 "$copy/.claude/framework-version"
check 'update has no tag noise' lacks 'is not a commit|detached HEAD'

# Some versions of the generator delete own files, so init never runs it over a copy.
own="$sb/d1/apexyard"
own_files=(.agents/skills/my-skill/SKILL.md .codex/agents/my-agent.toml .codex/rules/my.rules)
for file in "${own_files[@]}"; do
  mkdir -p "$own/${file%/*}"
  echo mine > "$own/$file"
done
run "$sb/d1\nupdate\nn\n" -i --ref v6.1.1
check 'codex update succeeds' test "$rc" = 0
for file in "${own_files[@]}"; do
  check "own file stays: $file" grep -qx mine "$own/$file"
done
check 'codex sync command' has "cd $own && bash bin/sync-codex-adapter.sh"
check 'codex sync warns about own files' has 'First copy your own files in .agents/skills and .codex to another folder. Some versions of this command delete them.'

# A Codex adapter that differs from the framework gets a warning before a start.
: > "$FAKE_AGENT_LOG"
run "$sb/d1\n\ncodex\n\n" -i --ref v6.1.1
check 'stale adapter is said' has 'The Codex adapter differs from the framework files.'
check 'stale adapter command' has "cd $own && bash bin/sync-codex-adapter.sh"
check 'stale adapter asks with no' has 'Open Codex now? (y/n) [n]:'
check 'stale adapter starts nothing' test ! -s "$FAKE_AGENT_LOG"
bash "$own/bin/sync-codex-adapter.sh" --root "$own" > /dev/null
run "$sb/d1\n\ncodex\n" -i --ref v6.1.1
check 'current adapter has no warning' lacks 'adapter differs|Open Codex now'
check 'current adapter starts' grep -Fxq "codex|$own|" "$FAKE_AGENT_LOG"

# Marker files alone are not a copy. A repository can commit all of them.
plant="$sb/plant/apexyard"
mkdir -p "$sb/plant"
cp -R "$sb/d6/apexyard" "$plant"
mv "$plant/.git" "$sb/plant.git"
mkdir -p "$plant/.opencode/plugins"
touch "$plant/.opencode/plugins/apexyard.ts"
planted() {
  : > "$FAKE_AGENT_LOG"
  run "$sb/plant\n\nacme\np20\nopencode\ny\n" -i
  check "$1: not found" lacks 'already installed'
  check "$1: occupied" has "$plant is occupied."
  check "$1: starts nothing" test ! -s "$FAKE_AGENT_LOG"
}
planted 'no git directory'
echo "gitdir: $sb/plant.git" > "$plant/.git"
planted 'git file'
rm "$plant/.git"
ln -s "$sb/plant.git" "$plant/.git"
planted 'git symlink'
rm "$plant/.git"
git -C "$plant" init -q
planted 'git directory without the source value'
run '' --yes --org acme --dir "$sb/plant"
check 'script planted folder is occupied' has "$plant is occupied."

# No recorded version: say that, not "not newer".
cp "$sb/d5/apexyard/.claude/framework-version" "$sb/version.keep"
echo junk > "$sb/d5/apexyard/.claude/framework-version"
run "$sb/d5\n" -i --ref v6.1.1
check 'unknown version is said' has 'Init cannot read the version of the copy'
check 'unknown version has no false reason' lacks 'not newer than the copy'
cp "$sb/version.keep" "$sb/d5/apexyard/.claude/framework-version"

# Values from the config of the copy reach the terminal without control bytes.
config="$sb/d4/apexyard/.claude/project-config.json"
jq '.portfolio.repo = "acme/\u001b[31mred\u009b2J"' "$config" > "$sb/config.new"
cp "$sb/config.new" "$config"
run '' --yes --dir "$sb/d4"
check 'config value is shown' has 'Portfolio: acme/'
check 'no escape byte' lacks "$(printf '\033')"
check 'no C1 byte' lacks "$(printf '\302\233')"

# An older installer offers no update.
run "$sb/d6\nopen\n\n" -i --ref v6.1.0
check 'older installer' has 'which is not newer than the copy'
finish
