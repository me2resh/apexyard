#!/usr/bin/env bash
# Sort repos by the state of their harness map. Read-only: writes no file.
#
# Usage: scan.sh [--org ORG] [--ops-root DIR] [--tsv]
#
# Without --org, the script reads the portfolio registry of the ops fork.
# A repo with a local clone (registry "workspace:") is read from the clone.
# Any other repo is read through the forge CLI. Each repo goes into one group:
#   current   has a map, and the map is current
#   stale     has a map, and the map is past stale_after
#   active    has no map, and has 10 or more commits in 30 days
#   quiet     has no map, and has fewer commits
#   archived  the forge marks the repo as archived
# --tsv prints "<group> <repo> <detail>" lines with tabs. See AgDR-0326.

set -u

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "$0")" && pwd)/_lib.sh"
# shellcheck disable=SC1091
. "$HM_OPS_ROOT/.claude/hooks/_lib-gh-timeout.sh"

org=""
ops_root=$HM_OPS_ROOT
tsv=0
while [ $# -gt 0 ]; do
  case "$1" in
    --org) org=${2:-}; shift 2 ;;
    --ops-root) ops_root=${2:-}; shift 2 ;;
    --tsv) tsv=1; shift ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "scan: unknown argument: $1" >&2; exit 2 ;;
  esac
done

today=$(hm_today)
since=$(kb_add_days "$today" "-$HM_STALE_DAYS") || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/harness-map-scan.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

# Repo list: "<owner/repo>|<clone dir or empty>|<archived: true, false or empty>".
if [ -n "$org" ]; then
  if ! apexyard_gh repo list "$org" --limit 1000 --json nameWithOwner,isArchived \
      --jq '.[] | "\(.nameWithOwner)||\(.isArchived)"' > "$work/repos"; then
    echo "scan: cannot list the repos of $org" >&2
    exit 1
  fi
  source_label="org $org"
else
  # shellcheck disable=SC1091
  . "$ops_root/.claude/hooks/_lib-read-config.sh"
  # shellcheck disable=SC1091
  . "$ops_root/.claude/hooks/_lib-portfolio-paths.sh"
  # shellcheck disable=SC1091
  . "$ops_root/.claude/hooks/_lib-multi-repo-trace.sh"
  registry=$(cd "$ops_root" && portfolio_registry)
  if [ ! -f "$registry" ]; then
    echo "scan: no registry found at $registry" >&2
    exit 1
  fi
  reg_dir=$(dirname "$registry")
  (cd "$ops_root" && _mrt_parse_registry) | while IFS='|' read -r name repo ws _rest; do
    [ -n "$repo" ] || continue
    ws=${ws:-workspace/$name}
    case "$ws" in
      /*) clone=$ws ;;
      *) clone="$reg_dir/$ws" ;;
    esac
    [ -d "$clone/.git" ] || [ -f "$clone/.git" ] || clone=""
    printf '%s|%s|\n' "$repo" "$clone"
  done > "$work/repos"
  source_label="registry"
fi

classify() { # repo clone archived
  local repo=$1 clone=$2 archived=$3 map="$work/map" commits stale_after
  if [ -z "$archived" ]; then
    archived=$(apexyard_gh repo view "$repo" --json isArchived --jq .isArchived 2>/dev/null) || archived=""
  fi
  if [ "$archived" = true ]; then
    printf 'archived\t%s\t\n' "$repo"
    return
  fi
  rm -f "$map"
  if [ -n "$clone" ]; then
    hm_safe_read "$clone" "$HM_ARCH" && cat "$clone/$HM_ARCH" > "$map"
    commits=$(git -C "$clone" rev-list --count --since="$since" HEAD 2>/dev/null) || commits=""
  else
    apexyard_gh api "repos/$repo/contents/$HM_ARCH" -H 'Accept: application/vnd.github.raw' > "$map" 2>/dev/null || rm -f "$map"
    commits=$(apexyard_gh api "repos/$repo/commits?since=${since}T00:00:00Z&per_page=100" --jq length 2>/dev/null) || commits=""
  fi
  if [ -s "$map" ]; then
    stale_after=$(kb_fm_scalar "$(kb_front_matter_body "$map")" stale_after)
    if hm_is_date "$stale_after" && ! hm_date_before "$stale_after" "$today"; then
      printf 'current\t%s\tstale_after %s\n' "$repo" "$stale_after"
    else
      printf 'stale\t%s\tstale_after %s\n' "$repo" "${stale_after:-missing}"
    fi
    return
  fi
  case "$commits" in
    ''|*[!0-9]*) printf 'quiet\t%s\tcommit count unknown\n' "$repo"; return ;;
  esac
  if [ "$commits" -ge "$HM_ACTIVE_COMMITS" ]; then
    printf 'active\t%s\t%s commits in %s days\n' "$repo" "$commits" "$HM_STALE_DAYS"
  else
    printf 'quiet\t%s\t%s commits in %s days\n' "$repo" "$commits" "$HM_STALE_DAYS"
  fi
}

while IFS='|' read -r repo clone archived; do
  [ -n "$repo" ] || continue
  classify "$repo" "$clone" "$archived" < /dev/null
done < "$work/repos" > "$work/result"

if [ "$tsv" = 1 ]; then
  cat "$work/result"
  exit 0
fi

total=$(awk 'END { print NR }' "$work/result")
printf 'harness-map scan (%s, %s): %s repos. Nothing changed.\n' "$source_label" "$today" "$total"
for group in current stale active quiet archived; do
  case "$group" in
    current) title='Map current' ;;
    stale) title='Map stale' ;;
    active) title='No map, active' ;;
    quiet) title='No map, quiet' ;;
    archived) title='Archived' ;;
  esac
  n=$(awk -F'\t' -v g="$group" '$1 == g' "$work/result" | awk 'END { print NR }')
  printf '\n%s (%s)\n' "$title" "$n"
  awk -F'\t' -v g="$group" '$1 == g { print "  - " $2 ($3 != "" ? " (" $3 ")" : "") }' "$work/result"
done
