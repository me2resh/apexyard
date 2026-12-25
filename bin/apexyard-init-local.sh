#!/usr/bin/env bash
# Create a private portfolio or join one beside a local framework copy.
set -euo pipefail
# shellcheck disable=SC1091
bin=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# Preserve the old entry point and all of its flags.
for arg in "$@"; do
  if [ "$arg" = --one-repo ]; then exec bash "$bin/apexyard-init.sh" "$@"; fi
done
# shellcheck source=bin/_lib-local-copy.sh
source "$bin/_lib-local-copy.sh"
fail() { echo "apexyard init: $*" >&2; exit 2; }
usage() {
  echo 'Usage: apexyard init [--join owner/repo | --org OWNER --name apexyard-portfolio] [--dir PARENT] [--ref vX.Y.Z] [--agent NAME] [--dry-run] [-i] [-y]'
  echo '       apexyard init --one-repo [--private|--public] [options]'
}
org='' name=apexyard-portfolio join='' parent=$PWD agent=claude
parent_set=0 agent_set=0
ref=${APEXYARD_FRAMEWORK_REF:-${APEXYARD_CLI_RELEASE_TAG:-}}
interactive=0 yes=0 dry_run=0
[ ! -t 0 ] || interactive=1
while [ "$#" -gt 0 ]; do
  case "$1" in
    --join|--org|--name|--dir|--ref|--agent)
      [ "$#" -ge 2 ] && [ -n "$2" ] || fail "$1 requires a value"
      case "$1" in
        --join) join=$2 ;; --org) org=$2 ;; --name) name=$2 ;;
        --dir) parent=$2; parent_set=1 ;; --ref) ref=$2 ;; --agent) agent=$2; agent_set=1 ;;
      esac
      shift 2 ;;
    --private) shift ;;
    --public) fail '--public requires --one-repo' ;;
    -i|--interactive) interactive=1; shift ;;
    -y|--yes) yes=1; shift ;;
    --dry-run) dry_run=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown option: $1" ;;
  esac
done
[ "$yes" -eq 0 ] || interactive=0
case "$agent" in claude|codex|cursor|opencode|pi|other) ;; *) fail "invalid agent: $agent" ;; esac
ask() {
  printf '%s [%s]: ' "$1" "$2" >&2
  IFS= read -r answer || [ -n "$answer" ] || fail "no answer for $1"
  answer=${answer:-$2}
}
# Ask until the answer is one of the words in $3. $4 names them for a person.
ask_choice() {
  local try=0 reply word
  while [ "$try" -lt "$ASK_TRIES" ]; do
    ask "$1" "$2"
    reply=$(ask_lower "$answer")
    # One whole word. A part of the list, such as two words, is no answer.
    for word in $3; do
      [ "$reply" != "$word" ] || { answer=$word; return 0; }
    done
    try=$((try + 1))
    echo "Please answer $4." >&2
  done
  fail "no clear answer for $1. Nothing created."
}
valid_org() {
  case "$1" in ''|*[!a-zA-Z0-9_-]*) echo 'invalid organisation name'; return 1 ;; esac
}
valid_name() {
  case "$1" in ''|.|..|apexyard|*[!a-zA-Z0-9_.-]*) echo 'invalid repository name'; return 1 ;; esac
}
valid_slug() {
  case "$1" in */*) ;; *) echo 'Use owner/repo.'; return 1 ;; esac
  valid_org "${1%%/*}" && valid_name "${1#*/}"
}
# Ask a name until valid_$1 accepts it, so that a typo does not end init.
ask_name() {
  local try=0 reason
  while [ "$try" -lt "$ASK_TRIES" ]; do
    ask "$2" "$3"
    if reason=$("valid_$1" "$answer"); then return 0; fi
    try=$((try + 1))
    echo "$reason" >&2
  done
  fail "no valid answer for $2. Nothing created."
}
# Return 1 for a clear no. Stop at end of input or with no clear answer.
confirm() {
  local rc=0
  ask_yes "$1" "$2" || rc=$?
  case "$rc" in
    2) fail "no answer for $3" ;;
    3) fail "no clear answer for $3 Nothing created." ;;
  esac
  return "$rc"
}
agent_command() {
  case "$1" in
    claude) printf '%s\n' "${APEXYARD_AGENT_CMD:-claude}" ;;
    other) return 1 ;;
    *) printf '%s\n' "$1" ;;
  esac
}
agent_installed() {
  local command_name
  command_name=$(agent_command "$1") && command -v "$command_name" >/dev/null 2>&1
}
ask_folder() {
  ask 'Parent folder. Init puts apexyard and the portfolio folder in it' "$1"
  parent=$answer
  # The shell does not expand ~ in a typed answer. Match it literally.
  # shellcheck disable=SC2088
  case "$parent" in '~') parent=$HOME ;; '~/'*) parent="$HOME/${parent#\~/}" ;; esac
}
ask_agent() {
  local default_agent='' candidate mark
  echo 'Coding agents. "installed" means that this computer has the command.' >&2
  for candidate in claude codex cursor opencode pi other; do
    mark=''
    if agent_installed "$candidate"; then
      mark='(installed)'
      default_agent=${default_agent:-$candidate}
    fi
    printf '  %-9s %s\n' "$candidate" "$mark" >&2
  done
  ask_choice 'Coding agent (claude, codex, cursor, opencode, pi, other)' "${default_agent:-claude}" \
    'claude codex cursor opencode pi other' 'claude, codex, cursor, opencode, pi or other'
  agent=$answer
}
absolute_parent() {
  case "$parent" in /*) ;; *) parent="$PWD/${parent#./}" ;; esac
  if [ -d "$parent" ]; then parent=$(cd "$parent" && pwd -P); fi
}
# Claude Code needs no setup. Other agents need an adapter. $1 is "run" when init
# may run a setup that writes inside a new copy. It is "new" for a new copy with
# no run, and "existing" for a copy that was already there.
setup_pending=0
# Some versions of the generator delete own files, so init never runs it over a copy.
codex_warning='First copy your own files in .agents/skills and .codex to another folder. Some versions of this command delete them.'
agent_setup() {
  local mode=$1 quoted
  quoted=$(printf '%q' "$copy")
  if [ "$mode" = existing ]; then
    case "$agent" in
      codex)
        if [ -f "$copy/.codex/apexyard-adapter.json" ]; then
          if ! bash "$copy/bin/sync-codex-adapter.sh" --root "$copy" --check-installed >/dev/null 2>&1; then
            setup_pending=1
            printf 'The Codex adapter differs from the framework files. To update it, run:\n  cd %s && bash bin/sync-codex-adapter.sh\n%s\n' "$quoted" "$codex_warning"
          fi
          return 0
        fi ;;
      opencode) [ ! -f "$copy/.opencode/plugins/apexyard.ts" ] || return 0 ;;
      pi) [ ! -f "$copy/.pi/extensions/apexyard/index.ts" ] || return 0 ;;
      cursor)
        printf 'Init cannot check the Cursor setup. If you did not do it, run:\n  cd %s && bash bin/install-cursor-adapter.sh\n' "$quoted"
        return 0 ;;
    esac
  fi
  # $1 is the agent name, $2 the reason, $3 the command to run in the copy.
  setup_not_done() {
    setup_pending=1
    printf '%s setup is not done.%s Run:\n  cd %s && %s\n' "$1" "$2" "$quoted" "$3"
  }
  case "$agent" in
    codex)
      if [ "$mode" = run ] && bash "$copy/bin/sync-codex-adapter.sh" --root "$copy" >/dev/null; then
        # Generated files are per machine, so the copy does not report them.
        printf '/.agents/skills/\n/.codex/\n' >> "$copy/.git/info/exclude"
        echo 'Codex adapter generated in the local copy. Codex asks you to trust the project hooks. No ApexYard gate runs until you trust them.'
      else
        setup_not_done Codex '' 'bash bin/sync-codex-adapter.sh'
        [ "$mode" != existing ] || echo "$codex_warning"
        echo 'Then trust the project hooks in Codex. Until then, no ApexYard gate runs in Codex.'
      fi ;;
    cursor)
      setup_not_done Cursor ' It changes ~/.cursor for all projects, so init does not run it.' 'bash bin/install-cursor-adapter.sh'
      echo 'Then enable Settings > Rules, Skills, Subagents > Include third-party Plugins, Skills, and other configs.'
      echo 'Until then, ApexYard gates do not run in Cursor. The cursor-agent CLI does not enforce them.' ;;
    opencode)
      setup_not_done opencode ' It downloads npm packages, so init does not run it.' \
        '(cd harness-adapters/opencode && npm install) && bash bin/install-opencode-adapter.sh && bash bin/sync-opencode-commands.sh'
      echo 'Until then, no ApexYard gate runs in opencode.' ;;
    pi)
      setup_not_done pi ' It downloads npm packages, so init does not run it.' \
        '(cd harness-adapters/pi && npm install) && bash bin/install-pi-adapter.sh'
      echo 'Until then, no ApexYard gate runs in pi.' ;;
    other)
      echo 'ApexYard has no adapter for your agent. It can read AGENTS.md in the local copy, but no ApexYard gate is enforced.' ;;
  esac
}
# Replace this process with the agent in the copy. $1 is the first request.
start_agent() {
  local command_name
  command_name=$(agent_command "$agent")
  cd "$copy"
  # Cursor is an editor. It opens the folder and takes no prompt.
  [ "$agent" != cursor ] || exec "$command_name" "$copy"
  [ -n "$1" ] || exec "$command_name"
  [ "$agent" != opencode ] || exec "$command_name" --prompt "$1"
  exec "$command_name" "$1"
}
agent_label() {
  case "$agent" in
    claude) echo Claude ;; codex) echo Codex ;; cursor) echo Cursor ;; *) echo "$agent" ;;
  esac
}
# Ask to start the agent. The default is no while its setup is not done.
confirm_start() {
  local label default=y rc=0
  label=$(agent_label)
  [ "$setup_pending" -eq 0 ] || default=n
  ask_yes "Open $label now? (y/n) [$default]:" "$default" || rc=$?
  [ "$rc" -ne 2 ] || fail "no answer for Open $label now?"
  [ "$rc" -eq 0 ]
}
open_existing() {
  [ "$agent_set" -eq 1 ] || ask_agent
  agent_setup existing
  # An agent screen hides the setup message, so ask before a start without it.
  if agent_installed "$agent" && { [ "$setup_pending" -eq 0 ] || confirm_start; }; then
    start_agent ''
  fi
  printf 'Open %s in your agent.\n' "$copy"
  exit 0
}
# The update changes the skills, so an installed Codex adapter is then old.
codex_next_step() {
  [ -f "$copy/.codex/apexyard-adapter.json" ] || return 0
  printf 'The Codex adapter is from the old version. To update it, run:\n  cd %q && bash bin/sync-codex-adapter.sh\n%s\n' "$copy" "$codex_warning"
}
# A copy is already in the target folder. Change nothing before a clear choice.
# Returns only when the person chose another folder.
existing_copy() {
  local version slug_now registry portfolio_dir broken='' newer=0 choices='open other' command rc=0
  version=$(cat "$copy/.claude/framework-version" 2>/dev/null) || version=''
  version_valid "$version" || version='unknown version'
  slug_now=$(local_copy_config "$copy" '.portfolio.repo') || slug_now=''
  registry=$(local_copy_config "$copy" '.portfolio.registry') || registry=''
  portfolio_dir=${registry%/*}
  [ -f "$registry" ] && [ -r "$registry" ] || broken=' (missing or unreadable)'
  # A control character from the config could rewrite the terminal.
  slug_now=$(printf '%s' "$slug_now" | jq -Rrs 'gsub("\\p{Cc}"; "")')
  portfolio_dir=$(printf '%s' "$portfolio_dir" | jq -Rrs 'gsub("\\p{Cc}"; "")')
  if [ -z "$broken" ] && version_gt "$ref" "$version" 2>/dev/null; then newer=1; fi
  command="cd $(printf '%q' "$copy") && apexyard update"
  [ "$newer" -eq 0 ] || command="$command --to $ref"
  printf 'ApexYard is already installed in %s\n  Version: %s\n  Portfolio: %s in %s%s\n' \
    "$copy" "$version" "${slug_now:-not set}" "${portfolio_dir:-not set}" "$broken" >&2
  # The npm launcher checks a --join with --dry-run first. Let the real run,
  # which offers the choices, start.
  if [ "$interactive" -eq 1 ] && [ "$dry_run" -eq 1 ] && [ -n "$join" ]; then
    echo 'Dry run. Without --dry-run, init offers to open this copy or use another folder.' >&2
    exit 0
  fi
  if [ "$interactive" -eq 0 ] || [ "$dry_run" -eq 1 ]; then
    printf 'To update it, run: %s\n' "$command" >&2
    fail "an ApexYard copy ($version) is already at $copy. Nothing was changed."
  fi
  echo '  open    Open this copy (recommended).' >&2
  if [ "$newer" -eq 1 ]; then
    choices='open update other'
    echo "  update  Update it to $ref. This also writes the version pin in your portfolio. You review and commit it." >&2
  fi
  echo '  other   Install in another folder.' >&2
  if [ -n "$broken" ]; then
    echo 'Init cannot read the portfolio, so it offers no update.' >&2
  elif [ "$version" = 'unknown version' ]; then
    echo 'Init cannot read the version of the copy, so it offers no update.' >&2
  elif [ "$version" = "$ref" ]; then
    echo "The copy already has the version of this installer ($ref), so there is no update." >&2
  elif [ "$newer" -eq 0 ] && [ -n "$ref" ]; then
    echo "This installer has $ref, which is not newer than the copy, so there is no update." >&2
  fi
  ask_choice "Choose: $choices" open "$choices" "one of: $choices"
  # local_copy_detect accepted the copy, and the person selected it (#2328).
  # Without the record, the CLI asks one question in the copy later.
  [ "$answer" = other ] || bash "$bin/apexyard" use --trust "$copy" >/dev/null || true
  case "$answer" in
    open) open_existing ;;
    update)
      # The one updater. It keeps local edits and writes nothing on a conflict.
      (cd "$copy" && bash "$bin/apexyard" update --to "$ref") || rc=$?
      if [ "$rc" -ne 0 ]; then
        printf 'apexyard init: the update did not finish. Read the messages above. To try again, run: %s\n' "$command" >&2
        exit "$rc"
      fi
      codex_next_step
      if confirm 'Open the copy now? (y/n) [y]:' y 'Open the copy now?'; then open_existing; fi
      exit 0 ;;
  esac
}
# The --join flag and --dry-run ask no new question about a new install.
wizard=0
if [ "$interactive" -eq 1 ] && [ -z "$join" ] && [ "$dry_run" -eq 0 ]; then wizard=1; fi
gh_cmd=${APEXYARD_GH:-gh}
for tool in git jq "$gh_cmd"; do command -v "$tool" >/dev/null || fail "required command not found: $tool"; done
# Find a copy that is already there before any account or repository question.
if [ "$wizard" -eq 1 ] && [ "$parent_set" -eq 0 ]; then ask_folder "$parent"; fi
tries=0
while :; do
  absolute_parent
  copy="$parent/apexyard"
  local_copy_detect "$copy" || break
  existing_copy
  tries=$((tries + 1))
  [ "$tries" -lt "$ASK_TRIES" ] || fail 'each folder already holds a copy. Nothing was changed.'
  ask_folder "$parent"
done
if [ "$interactive" -eq 1 ] && [ -z "$join" ]; then
  ask_choice 'Create a new private portfolio repo, or join one that your company already has? (new/join)' new 'new join' 'new or join'
  if [ "$answer" = join ]; then ask_name slug 'Portfolio repo (owner/repo)' ''; join=$answer; fi
fi
"$gh_cmd" auth status >/dev/null 2>&1 || fail 'Sign in with gh auth login, then run the same command again.'
login=$("$gh_cmd" api user --jq .login)
if [ -z "$join" ]; then
  if [ "$interactive" -eq 1 ]; then
    if [ -z "$org" ]; then
      echo "gh is signed in as $login. Press Enter to use that account." >&2
      ask_name org 'GitHub account or organisation' "$login"; org=$answer
    fi
    ask_name name 'Repository name' "$name"; name=$answer
  fi
  [ -n "$org" ] || { [ "$yes" -eq 1 ] && org=$login; } || fail 'no terminal, so it cannot ask. Missing flags: --org. Pass --org, --join or --yes.'
  slug="$org/$name"
else
  slug=$join
fi
case "$slug" in */*) ;; *) fail 'Use owner/repo.' ;; esac
org=${slug%%/*}; name=${slug#*/}
reason=$(valid_org "$org") || fail "$reason"
reason=$(valid_name "$name") || fail "$reason"
if [ "$wizard" -eq 1 ] && [ "$agent_set" -eq 0 ]; then ask_agent; fi
[ ! -e "$parent" ] || [ -d "$parent" ] || fail "Use --dir with a parent directory: $parent"
copy="$parent/apexyard"; portfolio="$parent/$name"
source_url=$(local_copy_source)
# Offer the existing portfolio before starting the shared join checks.
if [ -z "$join" ] && "$gh_cmd" repo view "$slug" --json name >/dev/null 2>&1; then
  if local_copy_signal "$slug" >/dev/null 2>&1; then
    if [ "$interactive" -eq 0 ]; then
      fail "$slug already exists. Run: apexyard init --join $slug --dir $parent"
    fi
    if confirm 'Join it instead? [Y/n]' y 'Join it instead?'; then
      join=$slug
    else
      fail "$slug already exists on GitHub. Choose a different name."
    fi
  else
    fail "$slug already exists on GitHub. Choose a different name."
  fi
fi
# All join checks above and below this line are read-only.
if [ -n "$join" ]; then
  if ! metadata=$("$gh_cmd" repo view "$slug" --json nameWithOwner,isPrivate,defaultBranchRef); then
    printf 'apexyard init: cannot read %s as %s.\nThe repo does not exist, or your GitHub account has no access to it.\nAsk a repo admin to add %s, then run the same command again.\nNothing was created.\n' "$slug" "$login" "$login" >&2
    exit 2
  fi
  [ "$(jq -r '.isPrivate' <<< "$metadata")" = true ] || fail 'The portfolio repo must be private. Nothing was created.'
  pin=$(local_copy_signal "$slug") || fail 'The repo has no valid portfolio signal. Nothing was created.'
  if [ -n "$pin" ]; then
    if [ -n "${APEXYARD_CLI_RELEASE_TAG:-}" ] && version_gt "$pin" "$APEXYARD_CLI_RELEASE_TAG"; then
      echo "Warning: the CLI is older than portfolio pin $pin. Upgrade your installed ApexYard CLI." >&2
    fi
    ref=$pin
  fi
fi
[ -n "$ref" ] || fail 'Use a release CLI or pass --ref vX.Y.Z.'
local_copy_version_check "$ref" || exit 2
empty_or_absent() {
  [ ! -L "$1" ] && { [ ! -e "$1" ] || { [ -d "$1" ] && [ -z "$(ls -A "$1")" ]; }; }
}
empty_or_absent "$copy" || fail "$copy is occupied. Use --dir with another parent. Nothing was created."
reuse=0
if ! empty_or_absent "$portfolio"; then
  if [ -n "$join" ] && [ ! -L "$portfolio" ] && [ "$(git -C "$portfolio" rev-parse --show-toplevel 2>/dev/null)" = "$portfolio" ] && local_copy_origin_matches "$portfolio" "$slug"; then
    reuse=1
  else
    fail "$portfolio is occupied. Use --dir with another parent. Nothing was created."
  fi
fi
printf 'Use %s at %s with private portfolio %s at %s.\n' "$ref" "$copy" "$slug" "$portfolio"
[ "$dry_run" -eq 0 ] || exit 0
if [ "$interactive" -eq 1 ]; then
  if [ -z "$join" ]; then
    printf 'Private repository: %s (new, on GitHub)\n' "$slug"
  else
    printf 'Private repository: %s (on GitHub, you join it)\n' "$slug"
  fi
  if ! confirm 'Continue? (y/n) [y]:' y 'Continue?'; then echo 'Nothing created.'; exit 0; fi
fi
copy_created=0 portfolio_created=0 step=7 remote_created=0
missing_parents=()
ancestor=$parent
while [ ! -e "$ancestor" ]; do
  missing_parents+=("$ancestor")
  ancestor=$(dirname "$ancestor")
done
cleanup() {
  local status=$? directory
  [ "$status" -ne 0 ] || return 0
  [ "$copy_created" -eq 0 ] || rm -rf -- "$copy"
  if [ "$portfolio_created" -eq 1 ] && { [ -n "$join" ] || [ "$remote_created" -eq 0 ]; }; then rm -rf -- "$portfolio"; fi
  if [ -n "${missing_parents[0]:-}" ]; then
    for directory in "${missing_parents[@]}"; do rmdir "$directory" 2>/dev/null || true; done
  fi
  printf 'Init stopped at step %s. Kept folders that existed before this run.\nRun again: apexyard init --join %q --dir %q\n' "$step" "$slug" "$parent" >&2
}
trap cleanup EXIT
# Mark only absent folders for cleanup. Keep pre-existing empty folders too.
[ -e "$portfolio" ] || portfolio_created=1
[ -e "$copy" ] || copy_created=1
mkdir -p "$parent"
if [ -n "$join" ]; then
  if [ "$reuse" -eq 0 ]; then "$gh_cmd" repo clone "$slug" "$portfolio"; fi
else
  mkdir -p "$portfolio"
  git -C "$portfolio" init -q
  git -C "$portfolio" checkout -q -b main
fi
step=8
local_copy_create "$copy" "$ref" "$source_url"
if [ -z "$join" ]; then
  mkdir -p "$portfolio/projects" "$portfolio/workspace" "$portfolio/custom-skills" "$portfolio/custom-handbooks"
  # A new portfolio has no project. The .example file keeps the examples.
  # Keep the projects key last, so a plain text append stays valid.
  printf '%s\n' '# ApexYard portfolio registry. No project is registered yet.' \
    '# Run /handover <repo> to add your first one.' \
    '# apexyard.projects.yaml.example in your local copy shows all fields.' \
    'version: 1' 'defaults:' '  status: active' '  ticket_prefix: GH' \
    'projects: []' > "$portfolio/apexyard.projects.yaml"
  cp "$copy/onboarding.example.yaml" "$portfolio/onboarding.yaml"
  cp "$copy/agent-routing.yaml.example" "$portfolio/agent-routing.yaml"
  touch "$portfolio/projects/.gitkeep" "$portfolio/workspace/.gitkeep"
  echo 'Put company skills in <name>/SKILL.md here.' > "$portfolio/custom-skills/README.md"
  echo 'Put company handbooks in architecture/, general/ and language/ here.' > "$portfolio/custom-handbooks/README.md"
  printf 'workspace/*/\n' > "$portfolio/.gitignore"
  local_copy_pin_write "$portfolio" "$ref"
  git -C "$portfolio" add -- apexyard.projects.yaml projects/.gitkeep workspace/.gitkeep onboarding.yaml custom-skills/README.md custom-handbooks/README.md agent-routing.yaml .gitignore apexyard-portfolio.yaml
  git -C "$portfolio" commit -q -m 'chore: create private portfolio'
  "$gh_cmd" repo create "$slug" --private
  remote_created=1
  metadata=$("$gh_cmd" repo view "$slug" --json nameWithOwner,isPrivate,defaultBranchRef)
  [ "$(jq -r '.isPrivate' <<< "$metadata")" = true ] || fail 'Refusing to push: the portfolio repo is not private.'
  git -C "$portfolio" remote add origin "https://github.com/$slug.git"
  git -C "$portfolio" push -u origin main
fi
step=9
local_copy_configure "$copy" "$portfolio" "$slug"
step=10
state=$(
  cd "$copy"
  source .claude/hooks/_lib-portfolio-paths.sh
  portfolio_validate >&2 || exit 2
  source .claude/hooks/_lib-fresh-fork.sh
  fresh_fork_state
)
case "$state" in
  configured) ;;
  fresh) if [ -n "$join" ]; then echo 'Warning: the owner has not finished /onboard. The portfolio still has placeholder values.' >&2; fi ;;
  *) fail "Unexpected portfolio state: $state" ;;
esac
# Save last, so a failed join cannot replace the user's saved ops root.
bash "$bin/apexyard" use "$copy"
trap - EXIT
# Telemetry must not prevent a successful create or join.
# shellcheck source=bin/_lib-telemetry.sh
source "$bin/_lib-telemetry.sh"
telemetry_notice_once || true
telemetry_send "$agent" || true
printf 'Done. Portfolio state: %s. Open %s in %s.\n' "$state" "$copy" "$agent"

# Init runs a setup only when a person is at the terminal for a new install.
if [ "$wizard" -eq 1 ]; then agent_setup run; else agent_setup new; fi
# /onboard is a slash command in Claude Code. Other agents get a plain request.
onboard_prompt=/onboard
[ "$agent" = claude ] || onboard_prompt='Read .claude/skills/onboard/SKILL.md and follow it.'
if [ -z "$join" ]; then
  if [ "$agent" = claude ]; then
    echo 'Run /onboard to configure your company and first project.'
  else
    printf 'To configure your company and first project, tell your agent: "%s"\n' "$onboard_prompt"
  fi
fi
# The --join flag offers Claude only, as before.
if [ "$interactive" -eq 1 ] && { [ "$agent" = claude ] || [ "$wizard" -eq 1 ]; } && agent_installed "$agent"; then
  if confirm_start; then
    [ -z "$join" ] || onboard_prompt=''
    start_agent "$onboard_prompt"
  fi
fi
