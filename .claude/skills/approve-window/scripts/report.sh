#!/bin/bash
# report.sh [<window-id>]
# Read-only report for approval windows (me2resh/apexyard#2270, AgDR-0341).
# With an id, report that window. Without one, report every window, newest
# first. For each window: the repos, the times, the status, the merged PRs,
# and the held PRs with the reason for each.
#
# A PR is "merged" when the gate allowed it and the forge reports MERGED.
# An allowed PR that the forge does not report as MERGED is listed as
# "allowed, not merged". A PR the gate held and never allowed is "held".
# This script writes nothing.

set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT=$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null) || ROOT=""
HOOKS="${ROOT:-$SCRIPT_DIR/../../../..}/.claude/hooks"
for lib in _lib-ops-root.sh _lib-approval-window.sh; do
  if [ ! -r "$HOOKS/$lib" ]; then
    echo "report: missing $HOOKS/$lib" >&2
    exit 1
  fi
  # shellcheck source=/dev/null
  . "$HOOKS/$lib"
done

CWD_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || true)
OPS_ROOT=$(resolve_ops_root ${CWD_ROOT:+"$CWD_ROOT"})
MARKER_HOME="${OPS_ROOT:-${CWD_ROOT:-$PWD}}"
DIR=$(approval_window_dir "$MARKER_HOME")

want="${1:-}"
if [ -n "$want" ] && ! printf '%s' "$want" | grep -Eq '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$'; then
  echo "report: invalid window id: $want" >&2
  exit 1
fi
if [ ! -d "$DIR" ]; then
  echo "No approval windows recorded in $DIR."
  exit 0
fi

files=$(for f in "$DIR"/*.window; do
  [ -e "$f" ] || continue
  basename "$f"
done | grep -E '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}\.window$' | sort -r)
[ -n "$want" ] && files=$(printf '%s\n' "$files" | grep -Fx "$want.window")
if [ -z "$files" ]; then
  echo "No matching approval window in $DIR."
  exit 0
fi

pr_state() {
  local repo="$1" pr="$2" s
  s=$(apexyard_gh pr view "$pr" --repo "$repo" --json state -q .state 2>/dev/null) || s=""
  printf '%s' "${s:-UNKNOWN}"
}

while IFS= read -r f; do
  [ -n "$f" ] || continue
  path="$DIR/$f"
  id=${f%.window}
  st=$(approval_window_status "$path")
  echo "## Approval window $id"
  echo
  if [ "$st" = invalid ]; then
    echo "Status: invalid record. No window merge is allowed while it exists."
    echo
    continue
  fi
  echo "| Field | Value |"
  echo "|-------|-------|"
  echo "| Repos | $(_aw_field "$path" repos) |"
  echo "| Created (UTC) | $(_aw_field "$path" created_at) |"
  echo "| Expires (UTC) | $(_aw_field "$path" expires_at) |"
  rev=$(_aw_field "$path" revoked_at)
  [ -n "$rev" ] && echo "| Ended early (UTC) | $rev |"
  echo "| Status | $st |"
  echo
  ev="$DIR/$id.evidence.jsonl"
  if [ ! -s "$ev" ]; then
    echo "No merge attempts used this window."
    echo
    continue
  fi
  # Last entry per (repo, pr). An allowed entry wins over a later held one
  # only when the forge reports the PR as merged.
  rows=$(jq -rs '
    [ .[] | select(type == "object") ]
    | group_by([.repo, .pr])
    | map({repo: .[0].repo, pr: .[0].pr,
           allowed: (map(select(.decision == "allowed")) | last),
           last: last})
    | .[]
    | [ .repo, (.pr|tostring),
        (if .allowed then "allowed" else "held" end),
        (if .allowed then .allowed.sha else .last.sha end),
        (if .allowed then .allowed.at else .last.at end),
        .last.reason ] | @tsv' "$ev" 2>/dev/null) || rows=""
  if [ -z "$rows" ]; then
    echo "The evidence file could not be read: $ev"
    echo
    continue
  fi
  echo "| PR | Result | SHA | Time (UTC) | Reason |"
  echo "|----|--------|-----|------------|--------|"
  while IFS=$'\t' read -r repo pr decision sha at reason; do
    [ -n "$repo" ] || continue
    if [ "$decision" = allowed ]; then
      state=$(pr_state "$repo" "$pr")
      if [ "$state" = MERGED ]; then
        result="merged"; reason="all conditions held"
      else
        result="allowed, not merged ($state)"
      fi
    else
      result="held"
    fi
    echo "| ${repo}#${pr} | $result | ${sha:0:7} | $at | $reason |"
  done <<EOF
$rows
EOF
  echo
done <<EOF
$files
EOF
