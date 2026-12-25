#!/usr/bin/env bash
# Resolve a registered repository without changing it.
# Sets resolved_repo and resolved_clone in the caller.
# shellcheck source=.claude/hooks/_lib-registry-examples.sh
# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/../.claude/hooks/_lib-registry-examples.sh"

# Load the registry libraries of the ops repo.
repo_load() {
  local root=$1
  # shellcheck source=/dev/null
  source "$root/.claude/hooks/_lib-read-config.sh"
  # shellcheck source=/dev/null
  source "$root/.claude/hooks/_lib-portfolio-paths.sh"
  if [ -f "$root/.claude/hooks/_lib-ops-repo.sh" ]; then
    # shellcheck source=/dev/null
    . "$root/.claude/hooks/_lib-ops-repo.sh"
  fi
  # shellcheck source=/dev/null
  source "$root/.claude/hooks/_lib-multi-repo-trace.sh"
}

repo_registry() { (cd "$1" && portfolio_registry); }

# Print the registered projects without the shipped examples. Call repo_load first.
repo_projects() {
  (cd "$1" && registry_projects) && return 0
  printf 'apexyard: cannot read the project list %s. Check that it is valid YAML.\n' "$(repo_registry "$1")" >&2
  return 2
}

# Return 3 when the repo is not registered, and 2 for each other refusal.
# ref_command is the command that the person typed.
# shellcheck disable=SC2034
repo_resolve() {
  local root=$1 selector=$2 current=$3 json=$4 parsed name repo ws rest origin top
  local choice index=0 selected="" wanted command=${ref_command:-apexyard}
  unregistered_repo=""
  repo_load "$root"
  parsed=$(repo_projects "$root") || return 2
  origin=$(git -C "$current" remote get-url origin 2>/dev/null) || origin=""
  origin=${origin%.git}
  case "$origin" in
    *://*) origin=${origin#*://}; origin=${origin#*/} ;;
    *@*:*) origin=${origin#*:} ;;
  esac
  if [ -z "$selector" ]; then
    while IFS='|' read -r name repo ws rest; do
      if [ -n "$repo" ] && [ "$repo" = "$origin" ]; then selector=$repo; break; fi
    done <<< "$parsed"
  fi
  if [ -z "$selector" ]; then
    top=$(git -C "$current" rev-parse --show-toplevel 2>/dev/null) || top=""
    # Compare physical paths. The ops root may come from a symlinked path.
    [ -z "$top" ] || top=$(cd "$top" && pwd -P)
    if [ -n "$top" ] && [ "$top" = "$(cd "$root" && pwd -P)" ]; then
      [ -n "$parsed" ] || { registry_no_project_text "$(repo_registry "$root")" >&2; return 2; }
      echo 'Select a registered project:' >&2
      while IFS='|' read -r name repo ws rest; do
        [ -n "$repo" ] || continue
        index=$((index + 1))
        printf '%s) %s (%s)\n' "$index" "$name" "$repo" >&2
      done <<< "$parsed"
      [ "$json" = 0 ] && [ -t 0 ] && [ "$index" -gt 0 ] || return 2
      printf 'Project number: ' >&2
      IFS= read -r choice || return 2
      index=0
      while IFS='|' read -r name repo ws rest; do
        [ -n "$repo" ] || continue
        index=$((index + 1))
        if [ "$choice" = "$index" ]; then selected=$repo; break; fi
      done <<< "$parsed"
      [ -n "$selected" ] || { echo 'Invalid project number.' >&2; return 2; }
      selector=$selected
    else
      if [ "$command" = apexyard ]; then
        echo 'apexyard: no repo found. Use --repo <name|owner/name>.' >&2
      else
        printf '%s: no repo found for this number. Use --repo <name|owner/name>, owner/repo#N, or a GitHub link. Example: %s your-org/example-app#12\n' "$command" "$command" >&2
      fi
      return 2
    fi
  fi
  # GitHub ignores case in a repo name. A link can use another case than the list.
  wanted=$(printf '%s\n' "$parsed" | LC_ALL=C awk -F'|' -v want="$selector" '
    $2 == "" { next }
    $1 == want || $2 == want { exact = $2; exit }
    tolower($2) == tolower(want) { near = $2 }
    index("," tolower($6) ",", "," tolower(want) ",") { part = $1 "|" $2 }
    END { if (exact == "" && near != "") print "repo|" near; else if (exact == "" && part != "") print "part|" part }')
  case "$wanted" in
    repo\|*) selector=${wanted#repo|} ;;
    part\|*)
      wanted=${wanted#part|}
      printf '%s: this repo belongs to the project %s. The command reads only its primary repo, %s.\n' "$command" "${wanted%%|*}" "${wanted#*|}" >&2
      return 2 ;;
  esac
  while IFS='|' read -r name repo ws rest; do
    [ -n "$repo" ] || continue
    if [ "$selector" = "$name" ] || [ "$selector" = "$repo" ]; then
      resolved_repo=$repo
      ws=${ws:-workspace/$name}
      case "$ws" in
        /*) resolved_clone=$ws ;;
        *) resolved_clone="$(cd "$root" && dirname "$(portfolio_registry)")/$ws" ;;
      esac
      return 0
    fi
  done <<< "$parsed"
  if ! [[ "$selector" =~ ^([A-Za-z0-9_.-]+/)?[A-Za-z0-9_.-]+$ ]] || ! repo_name_ok "$selector"; then
    printf '%s: --repo needs a registered project name or owner/name.\n' "$command" >&2
    return 2
  fi
  unregistered_repo=$selector
  printf '%s: %s is not registered in this portfolio.\nProject list: %s\n' "$command" "$selector" "$(repo_registry "$root")" >&2
  case "$selector" in
    */*) printf 'To register it: %s\n' "$(repo_handover_command "$selector")" >&2 ;;
    *) printf 'To register it: apexyard handover %s https://github.com/<owner>/%s\n' "$selector" "$selector" >&2 ;;
  esac
  return 3
}

repo_handover_command() { printf 'apexyard handover %s https://github.com/%s' "${1#*/}" "$1"; }

# A name must not read as an option or as a parent folder.
repo_name_ok() {
  local part
  for part in "${1%%/*}" "${1#*/}"; do
    case "$part" in -*|.|..) return 1 ;; esac
  done
}

# A question needs a terminal on input, output and error output.
repo_can_ask() { [ -t 0 ] && [ -t 1 ] && [ -t 2 ]; }

# Remember a "no" for one project list. One path on each line. A failure is
# harmless: the next command asks again.
repo_examples_file() { printf '%s/apexyard/examples-kept' "${XDG_CONFIG_HOME:-$HOME/.config}"; }
repo_examples_keep() (
  file=$(repo_examples_file)
  case "$1" in *$'\n'*) exit 0 ;; esac
  ! grep -Fxq -- "$1" "$file" 2>/dev/null || exit 0
  umask 077
  { mkdir -p "$(dirname "$file")" && printf '%s\n' "$1" >> "$file"; } 2>/dev/null || true
)

# Shipped example projects are not real. Name them, and offer to remove them.
# <ask>=1 asks one time for each project list. <ask>=2 is a direct request, so
# it always asks. With <ask>=0 or without a terminal, change nothing.
repo_offer_cleanup() {
  local root=$1 ask=$2 registry names count answer dir
  registry=$(repo_registry "$root") || return 0
  names=$(registry_example_names "$registry")
  [ -n "$names" ] || return 0
  count=$(printf '%s\n' "$names" | wc -l | tr -d ' ')
  names=$(printf '%s\n' "$names" | paste -s -d ',' - | sed 's/,/, /g')
  if [ "$ask" = 1 ] && grep -Fxq -- "$registry" "$(repo_examples_file)" 2>/dev/null; then ask=0; fi
  if [ "$ask" = 0 ] || ! repo_can_ask; then
    printf 'The project list holds %s example projects that came with ApexYard. This command ignores them.\nTo remove them, run in a terminal: apexyard clean-examples\n' "$count" >&2
    return 0
  fi
  printf 'The project list holds %s example projects that came with ApexYard: %s.\n' "$count" "$names" >&2
  printf 'Remove them from %s? Your other entries and comments stay. [y/N] ' "$registry" >&2
  IFS= read -r answer || answer=""
  case "$answer" in
    y|Y|yes|Yes|YES) ;;
    *)
      repo_examples_keep "$registry"
      echo 'Nothing changed. To remove them later: apexyard clean-examples' >&2
      return 0 ;;
  esac
  if ! registry_remove_examples "$registry"; then
    printf 'apexyard: could not change %s. Nothing changed.\n' "$registry" >&2
    return 2
  fi
  printf 'Removed %s example projects.\n' "$count" >&2
  dir=$(dirname "$registry")
  if git -C "$dir" ls-files --error-unmatch -- "$registry" >/dev/null 2>&1; then
    printf 'Commit the change in %s when you are ready.\n' "$dir" >&2
  fi
}

# One adapter table supplies validation and launch argument style.
repo_agent_style() {
  case "$1" in
    claude) echo slash ;;
    codex|cursor-agent|pi) echo plain ;;
    opencode) echo opencode ;;
    *) echo 'Supported agents: claude, codex, cursor-agent, opencode, pi' >&2; return 2 ;;
  esac
}

repo_json_string() {
  local value=$1
  # Drop control characters other than tab, newline and CR. JSON forbids them raw.
  value=$(printf '%sx' "$value" | LC_ALL=C tr -d '\000-\010\013\014\016-\037')
  value=${value%x}
  value=${value//\\/\\\\}
  value=${value//\"/\\\"}
  value=${value//$'\n'/\\n}
  value=${value//$'\r'/\\r}
  value=${value//$'\t'/\\t}
  printf '"%s"' "$value"
}
