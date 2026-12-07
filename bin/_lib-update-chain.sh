#!/usr/bin/env bash
# Extend the existing chain API for the update runner.
# The hook library stays unchanged because hooks are outside this slice.
# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/hooks/_lib-migration-chain.sh"
# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/_lib-version.sh"

migration_current_version() {
  local path raw
  path=$(migration_anchor_path) || { echo unknown; return; }
  if [ ! -f "$path" ] || [ "$(awk 'END {print NR}' "$path")" != 1 ]; then
    echo unknown; return
  fi
  raw=$(cat "$path")
  if version_valid "$raw"; then echo "$raw"; else echo unknown; fi
}
migration_write_anchor() {
  version_valid "$1" || { echo "Invalid version: $1" >&2; return 1; }
  local path
  path=$(migration_anchor_path) || return 1
  mkdir -p "$(dirname "$path")" || return 1
  printf '%s\n' "$1" > "$path"
}
_migration_semver_gt() { version_gt "$@"; }
migration_known_versions() {
  local root file pair
  root=$(_migration_ops_root) || return 1
  for file in "$root"/.claude/migrations/v*-to-v*.sh; do
    [ -f "$file" ] || continue
    pair=${file##*/}; pair=${pair%.sh}
    printf '%s\n' "${pair%-to-*}" "${pair#*-to-}"
  done | version_sort | uniq
}
# An optional ref reads the old candidate tree before the engine replaces it.
migration_candidate_base() {
  local version=$1 ref=${2:-} root path pair core paths match=''
  core=$(version_core "$version") || return 2
  root=$(_migration_ops_root) || return 2
  if [ -n "$ref" ]; then
    paths=$(git -C "$root" ls-tree -r --name-only "$ref" -- .claude/migrations) || return 2
  else
    paths=$(printf '%s\n' "$root"/.claude/migrations/v*-to-v*.sh)
  fi
  while IFS= read -r path; do
    pair=${path##*/}; pair=${pair%.sh}
    [ "${pair#*-to-}" = "$core" ] || continue
    [ -z "$match" ] || { echo 'Ambiguous candidate base.' >&2; return 2; }
    match=${pair%-to-*}
  done <<< "$paths"
  [ -n "$match" ] || { echo "No base pair for $version" >&2; return 2; }
  printf '%s\n' "$match"
}
migration_chain() {
  local from=$1 to=$2 root file pair current next match chain='' guard=0 files
  [ "$from" != unknown ] || return 0
  version_valid "$from" && version_valid "$to" || return 2
  [ "$from" != "$to" ] || return 0
  if version_gt "$from" "$to"; then return 0; fi
  case "$from" in *-rc.*) from=$(migration_candidate_base "$from") || return 2 ;; esac
  to=$(version_core "$to") || return 2
  root=$(_migration_ops_root) || return 2
  current=$from
  while [ "$current" != "$to" ]; do
    guard=$((guard + 1))
    [ "$guard" -le 50 ] || return 2
    match=''
    if [ -n "${MIGRATION_TREE_REF:-}" ]; then
      files=$(git -C "$root" ls-tree -r --name-only "$MIGRATION_TREE_REF" -- .claude/migrations) || return 2
    else
      files=$(printf '%s\n' "$root/.claude/migrations/$current"-to-v*.sh)
    fi
    while IFS= read -r file; do
      if [ -z "${MIGRATION_TREE_REF:-}" ]; then [ -f "$file" ] || continue; fi
      pair=${file##*/}; pair=${pair%.sh}
      [ "${pair%-to-*}" = "$current" ] || continue
      next=${pair#*-to-}
      version_valid "$next" || return 2
      [ -z "$match" ] || return 2
      match=$pair
    done <<< "$files"
    [ -n "$match" ] || return 0
    next=${match#*-to-}
    version_gt "$next" "$current" || return 2
    if version_gt "$next" "$to"; then return 0; fi
    chain="${chain}${match}"$'\n'
    current=$next
  done
  printf '%s' "${chain%$'\n'}"
}
