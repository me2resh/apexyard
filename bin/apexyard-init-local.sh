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
ref=${APEXYARD_FRAMEWORK_REF:-${APEXYARD_CLI_RELEASE_TAG:-}}
interactive=0 yes=0 dry_run=0
[ ! -t 0 ] || interactive=1
while [ "$#" -gt 0 ]; do
  case "$1" in
    --join|--org|--name|--dir|--ref|--agent)
      [ "$#" -ge 2 ] && [ -n "$2" ] || fail "$1 requires a value"
      case "$1" in
        --join) join=$2 ;; --org) org=$2 ;; --name) name=$2 ;;
        --dir) parent=$2 ;; --ref) ref=$2 ;; --agent) agent=$2 ;;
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
if [ "$interactive" -eq 1 ] && [ -z "$join" ]; then
  ask 'Create a new private portfolio repo, or join one that your company already has? (new/join)' new
  case "$answer" in
    join) ask 'Portfolio repo (owner/repo)' ''; join=$answer ;;
    new) ;;
    *) fail 'enter new or join' ;;
  esac
fi
gh_cmd=${APEXYARD_GH:-gh}
for tool in git jq "$gh_cmd"; do command -v "$tool" >/dev/null || fail "required command not found: $tool"; done
"$gh_cmd" auth status >/dev/null 2>&1 || fail 'Sign in with gh auth login, then run the same command again.'
login=$("$gh_cmd" api user --jq .login)
if [ -z "$join" ]; then
  if [ "$interactive" -eq 1 ]; then
    [ -n "$org" ] || { ask 'GitHub account or organisation' "$login"; org=$answer; }
    ask 'Repository name' "$name"; name=$answer
  fi
  [ -n "$org" ] || { [ "$yes" -eq 1 ] && org=$login; } || fail 'no terminal, so it cannot ask. Missing flags: --org. Pass --org, --join or --yes.'
  slug="$org/$name"
else
  slug=$join
fi
case "$slug" in */*) ;; *) fail 'Use owner/repo.' ;; esac
org=${slug%%/*}; name=${slug#*/}
case "$org" in ''|*[!a-zA-Z0-9_-]*) fail 'invalid organisation name' ;; esac
case "$name" in ''|.|..|apexyard|*[!a-zA-Z0-9_.-]*) fail 'invalid repository name' ;; esac
case "$parent" in /*) ;; *) parent="$PWD/${parent#./}" ;; esac
if [ -d "$parent" ]; then parent=$(cd "$parent" && pwd -P); fi
[ ! -e "$parent" ] || [ -d "$parent" ] || fail "Use --dir with a parent directory: $parent"
copy="$parent/apexyard"; portfolio="$parent/$name"
source_url=$(local_copy_source)
# Offer the existing portfolio before starting the shared join checks.
if [ -z "$join" ] && "$gh_cmd" repo view "$slug" --json name >/dev/null 2>&1; then
  if local_copy_signal "$slug" >/dev/null 2>&1; then
    if [ "$interactive" -eq 0 ]; then
      fail "$slug already exists. Run: apexyard init --join $slug --dir $parent"
    fi
    printf 'Join it instead? [Y/n] ' >&2
    IFS= read -r answer || [ -n "$answer" ] || fail 'no answer for Join it instead?'
    case "$answer" in
      ''|y|Y|yes) join=$slug ;;
      *) fail "$slug already exists on GitHub. Choose a different name." ;;
    esac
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
  ask 'Continue? (y/n)' y
  case "$answer" in y|Y|yes) ;; *) echo 'Nothing created.'; exit 0 ;; esac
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
if [ -z "$join" ]; then echo 'Run /onboard to configure your company and first project.'; fi
if [ "$interactive" -eq 1 ] && [ "$agent" = claude ] && command -v "${APEXYARD_AGENT_CMD:-claude}" >/dev/null; then
  ask 'Open Claude now? (y/n)' y
  case "$answer" in
    y|Y|yes)
      cd "$copy"
      if [ -n "$join" ]; then exec "${APEXYARD_AGENT_CMD:-claude}"; else exec "${APEXYARD_AGENT_CMD:-claude}" /onboard; fi ;;
  esac
fi
