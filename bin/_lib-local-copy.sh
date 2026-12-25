#!/usr/bin/env bash
# Shared install and update operations for a local framework copy.
# shellcheck disable=SC1091
_local_copy_bin=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$_local_copy_bin/_lib-version.sh"
source "$_local_copy_bin/_lib-init.sh"
source "$_local_copy_bin/../.claude/hooks/_lib-read-config.sh"

local_copy_source() {
  printf '%s\n' "${APEXYARD_FRAMEWORK_URL:-https://github.com/me2resh/apexyard.git}"
}
# Read one config value of the copy in $1. Pin the config root to that folder.
local_copy_config() (
  cd "$1" 2>/dev/null || exit 1
  _CONFIG_ROOT_CACHE=$PWD _CONFIG_ROOT_CACHE_SET=1 _CONFIG_CACHE=''
  config_get "$2" 2>/dev/null
)
# A local framework copy has the fork anchor, the skills and the local-copy
# layout in its config. The folder name proves nothing.
local_copy_detect() {
  # A repository can commit every marker file below. It cannot carry its own
  # .git directory or a local git value, and init writes apexyard.source there.
  [ ! -L "$1" ] && [ -d "$1/.git" ] && [ ! -L "$1/.git" ] &&
    [ -n "$(git --git-dir="$1/.git" config --local --get apexyard.source 2>/dev/null)" ] &&
    [ -d "$1/.claude/skills" ] && [ -e "$1/.apexyard-fork" ] &&
    [ -f "$1/.claude/project-config.json" ] &&
    [ "$(local_copy_config "$1" '.install.layout')" = local-copy ]
}
local_copy_version_check() {
  if ! version_valid "$1" || version_gt v6.1.0 "$1"; then
    echo "Local copies require v6.1.0 or later; got $1." >&2
    return 2
  fi
}
local_copy_latest() {
  local tags tag
  tags=$(git ls-remote --tags --refs "$1") || return 2
  while IFS= read -r tag; do
    tag=${tag##*refs/tags/}
    case "$tag" in *-rc.*) continue ;; esac
    if version_valid "$tag"; then printf '%s\n' "$tag"; fi
  done <<< "$tags" | version_sort | tail -1
}
# Read the deliberately small marker schema without evaluating YAML.
local_copy_pin_read() {
  local text schema pin
  text=$(cat) || return 2
  schema=$(printf '%s\n' "$text" | sed -n 's/^schema: *\([0-9][0-9]*\) *$/\1/p')
  pin=$(printf '%s\n' "$text" | sed -n 's/^framework_version: *\([^ #]*\) *$/\1/p')
  if [ "$schema" != 1 ] || ! version_valid "$pin"; then
    echo 'Invalid apexyard-portfolio.yaml: require schema: 1 and framework_version: vX.Y.Z.' >&2
    return 2
  fi
  local_copy_version_check "$pin" || return 2
  printf '%s\n' "$pin"
}
local_copy_pin_write() {
  local_copy_version_check "$2" || return 2
  printf '# ApexYard portfolio marker. Commit this file. Put no secrets here.\nschema: 1\nframework_version: %s\n' "$2" > "$1/apexyard-portfolio.yaml"
}
local_copy_create() {
  local dest=$1 tag=$2 source_url=$3 exclude
  local_copy_version_check "$tag" || return 2
  clone_tag --depth 1 --branch "$tag" -- "$source_url" "$dest" || return 2
  git -C "$dest" remote remove origin || return 2
  git -C "$dest" config apexyard.source "$source_url" || return 2
  exclude="$dest/.git/info/exclude"
  printf '\n/.claude/framework-version\n/.claude/migration-state.tsv\n/.claude/memory/MEMORY.md\n' >> "$exclude" || return 2
  mkdir -p "$dest/.claude" || return 2
  printf '%s\n' "$tag" > "$dest/.claude/framework-version"
}
local_copy_configure() {
  local copy portfolio slug=$3 skill
  copy=$(cd "$1" && pwd -P) || return 2
  portfolio=$(cd "$2" && pwd -P) || return 2
  jq -n --arg p "$portfolio" --arg repo "$slug" '{install:{layout:"local-copy"},portfolio:{repo:$repo,registry:($p+"/apexyard.projects.yaml"),projects_dir:($p+"/projects"),ideas_backlog:($p+"/projects/ideas-backlog.md"),onboarding:($p+"/onboarding.yaml"),workspace_dir:($p+"/workspace"),custom_skills_dir:($p+"/custom-skills"),custom_handbooks_dir:($p+"/custom-handbooks"),agent_routing:($p+"/agent-routing.yaml")}}' > "$copy/.claude/project-config.json" || return 2
  for skill in "$portfolio"/custom-skills/*; do
    [ -f "$skill/SKILL.md" ] || continue
    printf '/.claude/skills/%s\n' "${skill##*/}" >> "$copy/.git/info/exclude" || return 2
  done
  # These scripts run against the new copy, never the package prefix.
  (cd "$copy" && bash .claude/hooks/write-rule-excludes.sh) || return 2
  (cd "$copy" && bash bin/install-git-hooks.sh) || return 2
}
# The gh contents API returns raw text with this Accept header.
local_copy_contents() {
  "${APEXYARD_GH:-gh}" api "repos/$1/contents/$2" -H 'Accept: application/vnd.github.raw+json'
}
local_copy_signal() {
  local slug=$1 marker
  if marker=$(local_copy_contents "$slug" apexyard-portfolio.yaml 2>/dev/null); then
    local_copy_pin_read <<< "$marker"
  else
    local_copy_contents "$slug" apexyard.projects.yaml >/dev/null 2>&1 &&
      local_copy_contents "$slug" onboarding.yaml >/dev/null 2>&1
  fi
}
local_copy_origin_matches() {
  local origin
  origin=$(git -C "$1" config --get remote.origin.url 2>/dev/null) || return 1
  case "$origin" in
    "https://github.com/$2"|"https://github.com/$2.git"|"git@github.com:$2"|"git@github.com:$2.git"|"ssh://git@github.com/$2"|"ssh://git@github.com/$2.git") return 0 ;;
  esac
  return 1
}
