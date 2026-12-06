#!/bin/bash
# Inspect finished worktrees. Use --apply to remove eligible items.
set -eu
APPLY=0
if [ "${1:-}" = --apply ]; then APPLY=1; shift; fi
[ "$#" -le 1 ] || { echo 'usage: sweep-worktrees.sh [--apply] [source-tree]' >&2; exit 2; }
ROOT=$(cd "$(dirname "$0")/.." && pwd)
HELPER="$ROOT/.claude/skills/approve-merge/remove-worktree.sh"
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
SOURCE=$(git -C "${1:-.}" rev-parse --show-toplevel)
COMMON=$(git -C "$SOURCE" rev-parse --git-common-dir)
COMMON=$(cd "$SOURCE" && cd "$COMMON" && pwd -P)
MAIN=$(dirname "$COMMON")
size() { du -sk "$1" 2>/dev/null | awk '{print $1}'; }
report() { printf '%s\t%s\t%s\t%s KiB\n' "$1" "$2" "$3" "$(size "$3")"; }
measure() {
  local p total=0 n
  while IFS= read -r -d '' p; do
    case "$p" in 'worktree '*)
      p=${p#worktree }
      # The main checkout's size already includes nested worktrees.
      case "$p" in "$MAIN/"*) continue ;; esac
      n=$(size "$p")
      total=$((total + ${n:-0})) ;;
    esac
  done < <(git -C "$SOURCE" worktree list --porcelain -z)
  printf '%s' "$total"
}
BEFORE=$(measure)
printf 'Before: %s KiB\n' "$BEFORE"
process() {
  local path=$1 branch=$2 reason='' pr state head listing folder rel young tracked
  if [ "$path" = "$MAIN" ]; then reason='main worktree'
  elif [ -z "$branch" ]; then reason='detached HEAD'
  elif [ ! -d "$path" ]; then reason='missing path'
  else
    # Query all states. A failed or ambiguous lookup keeps the tree.
    if ! pr=$(cd "$SOURCE" && gh pr list --head "$branch" --state all --json state,headRefOid); then
      reason='PR lookup failed'
    elif [ "$(printf '%s' "$pr" | jq 'length')" != 1 ]; then reason='no unique PR'
    else
      state=$(printf '%s' "$pr" | jq -r '.[0].state')
      head=$(printf '%s' "$pr" | jq -r '.[0].headRefOid')
      case "$state" in
        MERGED|CLOSED) ;;
        OPEN) reason='open PR' ;;
        *) reason='unknown PR state' ;;
      esac
      if [ -z "$reason" ]; then
        listing=$(cd "$SOURCE" && bash "$HELPER" list "$SOURCE" "$branch" --merged-head "$head" 2>&1) || reason='safety check failed'
        if [ -z "$reason" ]; then
          case "$listing" in ok$'\t'"$path"*) ;; *) reason=$(printf '%s\n' "$listing" | head -n 1) ;; esac
        fi
      fi
    fi
  fi
  if [ -z "$reason" ]; then
    if [ "$(git -C "$path" rev-list --count HEAD --not --remotes)" != 0 ] &&
      [ "$(git -C "$path" rev-parse HEAD)" != "$head" ]; then
      reason='unpushed commits'
    fi
  fi
  # Each generated folder receives a decision, including folders in kept trees.
  if [ -d "$path" ]; then
    while IFS= read -r -d '' folder; do
      rel=${folder#"$path"/}
      if [ -n "$reason" ]; then report keep "$reason" "$folder"; continue; fi
      tracked=$(git -C "$path" ls-files -- "$rel")
      young=$(find "$folder" -mtime -7 -print -quit)
      if [ -n "$tracked" ]; then report keep 'tracked files' "$folder"
      elif [ -n "$(find "$folder" -name .env -print -quit)" ]; then report keep '.env present' "$folder"
      elif [ -n "$young" ]; then report keep 'changed within 7 days' "$folder"
      else
        report remove 'idle generated folder' "$folder"
        if [ "$APPLY" = 1 ]; then rm -rf -- "$folder"; fi
      fi
    done < <(find "$path" -type d -name .git -prune -o -type d \( -name target -o -name .terraform -o -name node_modules \) -print0 -prune)
  fi
  if [ -z "$reason" ]; then
    case "$path" in "$MAIN.worktrees/"*|"$MAIN/.claude/worktrees/"*) ;;
      *) reason='outside agent worktree paths' ;;
    esac
  fi
  if [ -n "$reason" ]; then report keep "$reason" "$path"; return; fi
  # Preserve protected generated content even when the whole tree is eligible.
  if [ -n "$(find "$path" -name .env -print -quit)" ]; then
    report keep '.env present' "$path"; return
  fi
  report remove 'finished clean PR' "$path"
  if [ "$APPLY" = 1 ]; then
    (cd "$SOURCE" && bash "$HELPER" remove-finished "$SOURCE" "$path" "$branch" --merged-head "$head")
  fi
}
path='' branch=''
while IFS= read -r -d '' field; do
  case "$field" in
    'worktree '*) path=${field#worktree }; branch='' ;;
    'branch '*) branch=${field#branch refs/heads/} ;;
    '') [ -z "$path" ] || process "$path" "$branch"; path='' ;;
  esac
done < <(git -C "$SOURCE" worktree list --porcelain -z)
if [ "$APPLY" = 1 ]; then git -C "$SOURCE" worktree prune; fi
printf 'After: %s KiB\n' "$(measure)"
