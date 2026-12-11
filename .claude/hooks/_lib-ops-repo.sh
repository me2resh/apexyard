#!/bin/bash
# Resolve ops writes without ambient gh discovery.
_ops_repo_slug() {
  printf '%s\n' "$1" | sed -nE 's#^(https?://github\.com/|ssh://git@github\.com/|git@github\.com:)([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/?$#\2#p' | sed 's/\.git$//' | tr '[:upper:]' '[:lower:]'
}

ops_repo() (
  local root="${1:-}" lib layout slug registry origin public remotes
  lib=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  if [ ! -r "$lib/_lib-read-config.sh" ] || [ ! -r "$lib/_lib-portfolio-paths.sh" ]; then
    echo "ops_repo: restore $lib/_lib-read-config.sh and $lib/_lib-portfolio-paths.sh" >&2
    return 1
  fi
  # shellcheck source=/dev/null
  . "$lib/_lib-read-config.sh"
  # shellcheck source=/dev/null
  . "$lib/_lib-portfolio-paths.sh"
  [ -n "$root" ] || root=$(_config_repo_root)
  cd "$root" 2>/dev/null || { echo "ops_repo: fix ops root $root" >&2; return 1; }
  _CONFIG_ROOT_CACHE=$PWD
  _CONFIG_ROOT_CACHE_SET=1
  _CONFIG_CACHE=""
  portfolio_clear_cache
  _PORTFOLIO_ROOT_CACHE=$PWD
  layout=$(config_get '.install.layout // empty' 2>/dev/null)
  if [ "$layout" != local-copy ] && grep -Eq '"layout"[[:space:]]*:[[:space:]]*"local-copy"' .claude/project-config.json 2>/dev/null; then
    echo "ops_repo: fix $root/.claude/project-config.json" >&2
    return 1
  fi
  if [ "$layout" != local-copy ]; then
    origin=$(git remote get-url origin 2>/dev/null | sed -nE 's|.*[:/]([^/:]+/[^/]+)\.git$|\1|p; s|.*[:/]([^/:]+/[^/]+)$|\1|p' | head -1)
    [ -n "$origin" ] || { echo "ops_repo: fix origin in $root" >&2; return 1; }
    printf '%s\n' "$origin"
    return 0
  fi
  if ! jq -e 'type == "object"' .claude/project-config.json >/dev/null 2>&1; then
    echo "ops_repo: fix $root/.claude/project-config.json" >&2
    return 1
  fi
  remotes=$(git remote 2>/dev/null) || { echo "ops_repo: cannot read remotes in $root" >&2; return 1; }
  [ -z "$remotes" ] || { echo "ops_repo: remove git remotes in $root" >&2; return 1; }
  [ -z "${GH_REPO+x}" ] || { echo 'ops_repo: unset GH_REPO' >&2; return 1; }
  slug=$(config_get '.portfolio.repo // empty' 2>/dev/null | tr '[:upper:]' '[:lower:]')
  [[ "$slug" =~ ^[a-z0-9_.-]+/[a-z0-9_.-]+$ ]] || { echo "ops_repo: fix portfolio.repo in $root/.claude/project-config.json" >&2; return 1; }
  registry=$(portfolio_registry 2>/dev/null)
  origin=$(_ops_repo_slug "$(git -C "$(dirname "$registry")" remote get-url origin 2>/dev/null)")
  [ "$origin" = "$slug" ] || { echo "ops_repo: fix portfolio.repo or origin at $(dirname "$registry")" >&2; return 1; }
  public=$(config_get '.leak_protection.public_framework_repos[]' 2>/dev/null)
  public=${public:-me2resh/apexyard}
  if printf '%s\n' "$public" | tr '[:upper:]' '[:lower:]' | grep -Fxq "$slug"; then
    echo "ops_repo: fix portfolio.repo or leak_protection.public_framework_repos in $root/.claude/project-config.json" >&2
    return 1
  fi
  printf '%s\n' "$slug"
)
