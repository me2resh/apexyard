#!/usr/bin/env bash
# Print one rule for each decision record (AgDR or ADR) in a repo.
# Usage: decision-rules.sh <repo>
# Output: one tab-separated line per record: <rule-id> <title> <path>.
# The rule id is the repo-relative path without ".md", the same format
# that Rex uses for handbook rules. See AgDR-0326.

set -u

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "$0")" && pwd)/_lib.sh"

repo=${1:-}
if [ -z "$repo" ] || [ ! -d "$repo" ]; then
  echo "usage: decision-rules.sh <repo>" >&2
  exit 2
fi

# A record lives in a folder named agdr, adr, adrs or decisions.
# README, index, SKILL and template files are not records. A template file
# has one of these exact names: template.md, agdr-template.md,
# adr-template.md, decision-template.md, or 0000-template.md (any number of
# zeros, "-" or "_"). A record whose name only contains "template" stays a record.
hm_repo_files "$repo" | LC_ALL=C sort | awk '
  {
    p = tolower($0)
    if (p !~ /(^|\/)(agdr|adr|adrs|decisions)\/[^\/]+\.md$/) next
    n = split(p, parts, "/")
    base = parts[n]
    if (base == "readme.md" || base == "index.md" || base == "skill.md" || base ~ /^((agdr|adr|decision|0+)[-_])?template\.md$/ || base ~ /\.draft\.md$/) next
    print
  }
' | while IFS= read -r path; do
  # Skip a symlink or a path that leaves the repo (AgDR-0326).
  hm_safe_read "$repo" "$path" || continue
  title=$(awk '/^# / { sub(/^# +/, ""); print; exit }' "$repo/$path")
  [ -n "$title" ] || title=$(basename "$path" .md)
  title=$(printf '%s' "$title" | tr '\t' ' ')
  printf '%s\t%s\t%s\n' "${path%.md}" "$title" "$path"
done
