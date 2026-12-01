#!/usr/bin/env bash
# Print the facts that /harness-map takes from a repo. Read-only.
# Usage: repo-facts.sh <repo>
#
# Output lines are "key: value". The agent reads them before it writes
# the notes for write-map.sh. When a map exists, the output also shows
# what changed after the "Last verified" commit, for refresh. See AgDR-0326.

set -u

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "$0")" && pwd)/_lib.sh"

repo=${1:-}
if [ -z "$repo" ] || [ ! -d "$repo" ]; then
  echo "usage: repo-facts.sh <repo>" >&2
  exit 2
fi

count=$(hm_source_file_count "$repo")
printf 'today: %s\n' "$(hm_today)"
printf 'head: %s\n' "$(hm_head "$repo")"
printf 'source_files: %s\n' "$count"
if [ "$count" -gt "$HM_LARGE_FILES" ]; then
  printf 'large: yes (write one area note for each top-level area)\n'
else
  printf 'large: no\n'
fi
folders=$(hm_harness_folders "$repo" | tr '\n' ' ' | sed 's/ $//')
printf 'harness_folders: %s\n' "${folders:-none}"

if [ -L "$repo/AGENTS.md" ] || ! kb_path_inside "$repo" AGENTS.md; then
  printf 'agents_md: symlink or outside the repo (map refuses to write it)\n'
elif [ ! -f "$repo/AGENTS.md" ]; then
  printf 'agents_md: absent\n'
elif grep -qxF "$HM_BEGIN" "$repo/AGENTS.md"; then
  printf 'agents_md: present with a harness-map section\n'
else
  printf 'agents_md: present, written by a person (map adds a marked section)\n'
fi
if [ -L "$repo/CLAUDE.md" ]; then
  printf 'pointer_file: CLAUDE.md is a symlink (left unchanged, or refused when it is dangling or leaves the repo)\n'
elif [ -e "$repo/CLAUDE.md" ]; then
  printf 'pointer_file: CLAUDE.md present (left unchanged)\n'
else
  printf 'pointer_file: CLAUDE.md absent (map writes "@AGENTS.md")\n'
fi

"$HM_SCRIPT_DIR/ci-commands.sh" "$repo" | awk -F'\t' '{
  if ($2 == "unknown") print $1 ": unknown"
  else print $1 ": " $2 " (source: " $3 ")"
}'
"$HM_SCRIPT_DIR/decision-rules.sh" "$repo" | awk -F'\t' '{ print "rule: " $2 " (rule-id: " $1 ")" }'

arch="$repo/$HM_ARCH"
# A symlinked map, or one outside the repo, is never read (AgDR-0326).
if ! hm_safe_read "$repo" "$HM_ARCH"; then
  printf 'map: absent\n'
  exit 0
fi
body=$(kb_front_matter_body "$arch")
printf 'map: present\n'
printf 'map_stale_after: %s\n' "$(kb_fm_scalar "$body" stale_after)"
line=$(grep -m 1 '^Last verified: ' "$arch" || true)
printf 'map_last_verified: %s\n' "${line#Last verified: }"
since=$(printf '%s\n' "$line" | sed -n 's/^Last verified: .* at \([0-9a-fA-F]*\)\.$/\1/p')
if [ -z "$since" ] || ! git -C "$repo" cat-file -e "$since^{commit}" 2>/dev/null; then
  printf 'changes_since_verified: unknown (the verified commit is not in this clone)\n'
  exit 0
fi
# The map files themselves are not drift.
changed=$(git -C "$repo" diff --name-only "$since" HEAD -- 2>/dev/null |
  grep -Ev '^(AGENTS\.md|CLAUDE\.md|docs/harness-map/.*|\.claude/rules/harness-map-.*|\.cursor/rules/harness-map-.*)$' || true)
printf 'changes_since_verified: %s files\n' "$(printf '%s' "$changed" | awk 'END { print NR }')"
printf '%s\n' "$changed" | sed -n '1,40p' | awk 'NF { print "changed: " $0 }'
git -C "$repo" diff --name-only --diff-filter=A "$since" HEAD -- 2>/dev/null |
  awk 'tolower($0) ~ /(^|\/)(agdr|adr|adrs|decisions)\/[^\/]+\.md$/ { print "new_record: " $0 }'
