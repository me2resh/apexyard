#!/usr/bin/env bash
# Update a local copy without adding a framework remote.
# Parse the runner before the file engine can replace it.
# shellcheck disable=SC1091
local_copy_update_main() {
  set -euo pipefail
  local bin root portfolio registry pin='' target='' source_url current latest remote_pin remote_ref paths path pair next script
  local write_pin=0 confirm=0
  bin=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  source "$bin/_lib-local-copy.sh"
  root=${APEXYARD_UPDATE_ROOT:-$(git rev-parse --show-toplevel)}
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [ "$#" -ge 2 ] || return 2; root=$2; shift 2 ;;
      --to) [ "$#" -ge 2 ] || return 2; [ -z "$target" ] || return 2; target=$2; write_pin=1; shift 2 ;;
      --to=*) [ -z "$target" ] || return 2; target=${1#*=}; write_pin=1; shift ;;
      --latest) [ -z "$target" ] || return 2; target=latest; write_pin=1; shift ;;
      --confirm-security) confirm=1; shift ;;
      -h|--help) echo 'Usage: apexyard update [--to vX.Y.Z|--latest] [--confirm-security]'; return 0 ;;
      *) echo "apexyard update: unknown option: $1" >&2; return 2 ;;
    esac
  done
  [ -d "$root/.claude/skills" ] || { echo 'Choose a local framework copy with apexyard use.' >&2; return 2; }
  cd "$root"
  if [ -n "$(git remote)" ]; then
    while IFS= read -r remote_ref; do printf 'Remove the local-copy remote: git remote remove %q\n' "$remote_ref" >&2; done < <(git remote)
    return 2
  fi
  [ -z "${GH_REPO+x}" ] || { echo 'Unset GH_REPO before updating the local copy.' >&2; return 2; }
  source "$bin/../.claude/hooks/_lib-portfolio-paths.sh"
  registry=$(portfolio_registry)
  portfolio=$(dirname "$registry")
  current=$(cat .claude/framework-version)
  source_url=$(git config --get apexyard.source) || { echo 'Set apexyard.source to the framework URL.' >&2; return 2; }
  if [ -f "$portfolio/apexyard-portfolio.yaml" ]; then
    pin=$(local_copy_pin_read < "$portfolio/apexyard-portfolio.yaml") || return 2
  fi
  printf 'Pin: %s/apexyard-portfolio.yaml (commit %s)\n' "$portfolio" "$(git -C "$portfolio" rev-parse HEAD)"
  git -C "$portfolio" fetch --quiet origin || { echo 'Cannot check the remote portfolio pin.' >&2; return 2; }
  remote_ref=$(git -C "$portfolio" symbolic-ref --quiet refs/remotes/origin/HEAD || true)
  if [ -z "$remote_ref" ]; then
    remote_ref=$(git -C "$portfolio" ls-remote --symref origin HEAD | sed -n 's@^ref: refs/heads/\([^[:space:]]*\).*@refs/remotes/origin/\1@p')
  fi
  remote_pin=$(git -C "$portfolio" show "$remote_ref:apexyard-portfolio.yaml" 2>/dev/null | local_copy_pin_read 2>/dev/null) || remote_pin=''
  if [ -n "$remote_pin" ] && [ "$remote_pin" != "$pin" ]; then
    printf 'Warning: the working-tree pin is behind or differs from the remote default branch (%s). Fetch did not change your files.\n' "$remote_pin" >&2
  fi
  if [ -z "$target" ] && [ -z "$pin" ]; then
    latest=$(local_copy_latest "$source_url") || return 2
    printf 'No portfolio pin. Keeping %s. Latest release: %s. Run apexyard update --latest to create the pin.\n' "$current" "$latest"
    return 0
  fi
  [ -n "$target" ] || target=$pin
  if [ "$target" = latest ]; then target=$(local_copy_latest "$source_url") || return 2; fi
  local_copy_version_check "$target" || return 2
  git fetch --depth 1 --no-tags "$source_url" "+refs/tags/$target:refs/tags/$target"
  # Check the fetched tree too: a future release can introduce a migration.
  paths=$({ git ls-tree -r --name-only HEAD -- .claude/migrations; git ls-tree -r --name-only "refs/tags/$target" -- .claude/migrations; } | LC_ALL=C sort -u)
  for path in $paths; do
    pair=${path##*/}; pair=${pair%.sh}; next=${pair#*-to-}
    version_valid "$next" || continue
    if { version_gt "$next" "$current" && ! version_gt "$next" "$target"; } ||
       { version_gt "$next" "$target" && ! version_gt "$next" "$current"; }; then
      # Forks need a script for each release. This exact line says that it changes nothing.
      script=$(git show "refs/tags/$target:$path" 2>/dev/null || git show "HEAD:$path") || return 2
      case $'\n'"$script"$'\n' in *$'\n# migration-kind: no-op\n'*) continue ;; esac
      echo "Local-copy update cannot run migration $path." >&2
      return 2
    fi
  done
  local engine_args=(--apply --repo "$root" --target "refs/tags/$target")
  [ "$confirm" -eq 0 ] || engine_args+=(--confirm-security)
  bash "$bin/update-files.sh" "${engine_args[@]}" || return $?
  git reset -q --mixed "refs/tags/$target"
  if [ "$write_pin" -eq 1 ]; then
    local_copy_pin_write "$portfolio" "$target"
    printf 'Review the pin in the portfolio repo:\n  git -C %q add -- apexyard-portfolio.yaml\n  git -C %q commit -m %q\n  gh pr create --repo %q\n' "$portfolio" "$portfolio" "chore: pin framework $target" "$(config_get '.portfolio.repo')"
  fi
  echo 'Updated the local copy. Start a new agent session to apply routing and custom skills.'
}
local_copy_update_main "$@"
