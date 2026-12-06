#!/usr/bin/env bash
# shellcheck disable=SC2016  # Backticks in the Markdown output are literal.
# Write or refresh the harness map of one repo. See AgDR-0326.
#
# Usage: write-map.sh <repo> [--notes DIR] [--refresh] [--owner NAME]
#
# The agent reads the repo and writes the prose parts as note files in DIR:
#   summary.md      AGENTS.md "What this repo is"
#   layout.md       AGENTS.md "Layout"
#   conventions.md  AGENTS.md "Conventions"
#   traps.md        AGENTS.md "Known traps"
#   features.md     architecture "Features and tests"
#   blocks.md       architecture "Building blocks"
#   everywhere.md   architecture "Rules that apply everywhere"
#   concerns.md     architecture "Concern index"
#   sources.txt     extra source files, one path per line
#   references.tsv  section heading and human rule reference, separated by a tab
#   areas/<area>.md     body of one area map (large repos)
#   areas/<area>.paths  globs of that area, one per line
#
# This script writes the parts that it can take from the repo itself:
# the CI commands, the decision-record rules, the front matter and the
# "Last verified" line. A missing note reads "unknown" with --notes on a
# new map. With --refresh, a missing note keeps the current text.
#
# Files: AGENTS.md (marked section only), CLAUDE.md (only when absent),
# docs/harness-map/{architecture,decision-rules}.md, area maps, and the
# harness rule files from rule-files.sh. Prints each changed path.
#
# Exit codes: 0 done, 2 usage, 3 a file that a person wrote blocks the
# write, 4 the AGENTS.md section is longer than the line limit, 5 a symlink
# or a path outside the repo blocks the write. Exit 4 and 5 write nothing.

set -u

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "$0")" && pwd)/_lib.sh"

repo=""
notes=""
refresh=0
owner_arg=""
while [ $# -gt 0 ]; do
  case "$1" in
    --notes) notes=${2:-}; shift 2 ;;
    --refresh) refresh=1; shift ;;
    --owner) owner_arg=${2:-}; shift 2 ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    -*) echo "write-map: unknown option: $1" >&2; exit 2 ;;
    *) repo=$1; shift ;;
  esac
done
if [ -z "$repo" ] || [ ! -d "$repo" ]; then
  echo "usage: write-map.sh <repo> [--notes DIR] [--refresh] [--owner NAME]" >&2
  exit 2
fi
repo=$(CDPATH='' cd "$repo" && pwd)
if [ -n "$notes" ] && [ ! -d "$notes" ]; then
  echo "write-map: notes folder not found: $notes" >&2
  exit 2
fi

DECISIONS=docs/harness-map/decision-rules.md
ARCH="$repo/$HM_ARCH"
GEN_NOTE='<!-- Written by /harness-map.'

# Refuse a symlink anywhere on a path that this script reads or writes,
# before the first read. A hostile repo must not redirect a write, or pull
# an outside file into its map (AgDR-0326).
for rel in AGENTS.md "$DECISIONS" "$HM_ARCH" "$HM_AREAS" .claude/rules .cursor/rules; do
  hm_safe_target "$repo" "$rel" || exit 5
done
# CLAUDE.md is written only when absent. A relative symlink to an existing
# file inside the repo (for example to AGENTS.md) is left unchanged. Any
# other symlink is refused.
if [ -L "$repo/CLAUDE.md" ]; then
  if [ ! -e "$repo/CLAUDE.md" ] || ! kb_path_inside "$repo" "$(readlink "$repo/CLAUDE.md")"; then
    hm_safe_target "$repo" CLAUDE.md || exit 5
  fi
elif ! hm_safe_target "$repo" CLAUDE.md; then
  exit 5
fi
if [ "$refresh" = 1 ] && [ ! -f "$ARCH" ]; then
  echo "write-map: no map in $repo. Run /harness-map map first." >&2
  exit 2
fi
if [ -f "$repo/$DECISIONS" ] && ! grep -qF "$GEN_NOTE" "$repo/$DECISIONS"; then
  echo "write-map: $DECISIONS exists and /harness-map did not write it. Left unchanged." >&2
  exit 3
fi
if [ -f "$ARCH" ] && ! grep -qF "$GEN_NOTE" "$ARCH"; then
  echo "write-map: $HM_ARCH exists and /harness-map did not write it. Left unchanged." >&2
  exit 3
fi

today=$(hm_today)
head_sha=$(hm_head "$repo")
stale=$(kb_add_days "$today" "$HM_STALE_DAYS") || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/harness-map-write.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

# Fingerprint every file that this script can change, to report the changes.
snapshot() {
  local f
  for f in AGENTS.md CLAUDE.md; do
    [ -f "$repo/$f" ] && printf '%s %s\n' "$f" "$(cksum < "$repo/$f")"
  done
  (cd "$repo" && find docs/harness-map .claude/rules .cursor/rules -type f \
    \( -path 'docs/harness-map/*' -o -name 'harness-map-*' \) 2>/dev/null) |
    LC_ALL=C sort | while IFS= read -r f; do
      printf '%s %s\n' "$f" "$(cksum < "$repo/$f")"
    done
  return 0
}
snapshot > "$work/before"

# Text of one part: the note, else the current text (refresh), else "unknown".
part() { # note-name current-file heading
  local note=$1 file=$2 heading=$3 cur="" ref
  ref=$(reference "$heading")
  if [ -n "$ref" ]; then
    printf 'See AGENTS.md: %s.\n' "$ref"
    return 0
  fi
  if [ -n "$notes" ] && [ -s "$notes/$note" ]; then
    cat "$notes/$note"
    return 0
  fi
  if [ "$refresh" = 1 ]; then
    cur=$(hm_section "$file" "$heading" | sed '/^<!-- harness-map:reference /d')
    if [ "$heading" = "Rules that apply everywhere" ]; then
      cur=$(printf '%s\n' "$cur" | awk '/^### Decision records$/ { exit } { print }' | awk 'NF { last = NR } { l[NR] = $0 } END { for (i = 1; i <= last; i++) print l[i] }')
    fi
  fi
  if [ -n "$cur" ]; then
    printf '%s\n' "$cur"
  else
    printf 'unknown\n'
  fi
}

# Read the current AGENTS.md parts only from inside the markers. A heading
# that a person wrote outside the markers is never a source.
AG="$repo/AGENTS.md"
if [ -f "$AG" ]; then
  awk -v b="$HM_BEGIN" -v e="$HM_END" '$0 == b { on = 1; next } $0 == e { on = 0 } on' "$AG" > "$work/agents-current"
else
  : > "$work/agents-current"
fi

# Record explicit human-rule references inside the generated section.
if [ -n "$notes" ] && [ -f "$notes/references.tsv" ]; then
  cat "$notes/references.tsv" > "$work/references"
elif [ "$refresh" = 1 ]; then
  sed -n 's/^<!-- harness-map:reference \(.*\) -->$/\1/p' "$work/agents-current" > "$work/references"
else
  : > "$work/references"
fi
reference() {
  awk -F '\t' -v h="$1" '$1 == h { print $2; exit }' "$work/references"
}

"$HM_SCRIPT_DIR/ci-commands.sh" "$repo" > "$work/commands"
"$HM_SCRIPT_DIR/decision-rules.sh" "$repo" > "$work/rules"

commands_md() {
  awk -F'\t' '
    BEGIN { label["build"] = "Build"; label["test"] = "Test"; label["lint"] = "Lint" }
    {
      if ($2 == "unknown") print "- " label[$1] ": unknown"
      else print "- " label[$1] ": `" $2 "` (source: `" $3 "`)"
    }
  ' "$work/commands"
}

rules_md() {
  if [ -s "$work/rules" ]; then
    awk -F'\t' '{ print "- " $2 " (rule-id: " $1 ")" }' "$work/rules"
  else
    printf 'No decision records found.\n'
  fi
}

last_verified="Last verified: $today at $head_sha."

# ---- AGENTS.md marked section ----
{
  printf '%s Run /harness-map refresh to update the text between the markers. People own the text outside the markers. -->\n\n' "$GEN_NOTE"
  printf '## What this repo is\n\n'
  part summary.md "$work/agents-current" "What this repo is"
  printf '\n## Rules before you build\n\n'
  if [ -n "$(reference 'Rules before you build')" ]; then
    printf 'See AGENTS.md: %s.\n' "$(reference 'Rules before you build')"
  else
    printf '1. Search the code for an existing helper, config reader or test fixture before you add one.\n'
    printf '2. Reuse existing code before you add new code. The concern index in `%s` shows where each concern lives.\n' "$HM_ARCH"
  fi
  printf 'Use grep to search the rule files by rule id, area or keyword: `%s` and `%s`.\n' "$HM_ARCH" "$DECISIONS"
  printf 'Do not read the rule files whole. Apply the rules that match the change.\n'
  if [ "$(reference Commands)" != omit ]; then
    printf '\n## Commands\n\n'
    if [ -n "$(reference Commands)" ]; then
      printf 'See AGENTS.md: %s.\n' "$(reference Commands)"
    else
      printf 'These commands come from the CI configuration. "unknown" means that the script found no such step in the CI configuration.\n\n'
      commands_md
    fi
  fi
  printf '\n## Layout\n\n'
  part layout.md "$work/agents-current" "Layout"
  printf '\n## Conventions\n\n'
  part conventions.md "$work/agents-current" "Conventions"
  printf '\n## Known traps\n\n'
  part traps.md "$work/agents-current" "Known traps"
  printf '\n## Keep this map current\n\n'
  if [ -n "$(reference 'Keep this map current')" ]; then
    printf 'See AGENTS.md: %s.\n' "$(reference 'Keep this map current')"
  else
    printf -- '- Change this section and `docs/harness-map/` in the same PR as the code that they describe.\n'
    printf -- '- Run `/harness-map refresh` when a map file is past its `stale_after` date.\n'
  fi
  printf -- '- %s\n' "$last_verified"
  while IFS= read -r ref; do
    [ -n "$ref" ] && printf '\n<!-- harness-map:reference %s -->\n' "$ref"
  done < "$work/references"
} > "$work/agents-section"

section_lines=$(($(wc -l < "$work/agents-section") + 2))
if [ "$section_lines" -gt "$HM_AGENTS_MAX_LINES" ]; then
  echo "write-map: the AGENTS.md section has $section_lines lines. The limit is $HM_AGENTS_MAX_LINES. Shorten the notes. Nothing changed." >&2
  exit 4
fi

# ---- docs/harness-map/architecture.md ----
fm_value() { # file key
  [ -f "$1" ] || return 0
  kb_fm_scalar "$(kb_front_matter_body "$1")" "$2"
}
owner=$(fm_value "$ARCH" owner)
[ -n "$owner" ] || owner=$owner_arg
[ -n "$owner" ] || owner=$(kb_file_author "$repo" "$HM_ARCH")
verifier=$owner_arg
[ -n "$verifier" ] || verifier=$(kb_file_author "$repo" "$HM_ARCH.none")
version=$(fm_value "$ARCH" version)
[ -n "$version" ] || version=1

yaml_quote() {
  local v=$1
  v=${v//\\/\\\\}
  v=${v//\"/\\\"}
  printf '"%s"' "$v"
}

# Sources: CI files, note sources and retained architecture sources.
{
  awk -F'\t' '$3 != "" { print $3 }' "$work/commands"
  if [ -n "$notes" ] && [ -f "$notes/sources.txt" ]; then
    cat "$notes/sources.txt"
  fi
  if [ "$refresh" = 1 ]; then
    kb_fm_list "$(kb_front_matter_body "$ARCH")" sources | grep -viE '(^|/)(agdr|adr|adrs|decisions)/'
  fi
} | while IFS= read -r s; do
  [ -n "$s" ] && [ -e "$repo/$s" ] && printf '%s\n' "$s"
done | LC_ALL=C sort -u > "$work/sources"

front_matter() { # sources-file extra-lines
  printf -- '---\n'
  printf 'owner: %s\n' "$(yaml_quote "$owner")"
  printf 'verified_by: %s\n' "$(yaml_quote "$verifier")"
  printf 'verified_on: %s\n' "$today"
  printf 'stale_after: %s\n' "$stale"
  if [ -s "$1" ]; then
    printf 'sources:\n'
    while IFS= read -r s; do
      printf '  - %s\n' "$(yaml_quote "$s")"
    done < "$1"
  else
    printf 'sources: []\n'
  fi
  printf 'version: %s\n' "$version"
  printf 'status: active\n'
  if [ -n "${2:-}" ]; then
    printf '%s\n' "$2"
  fi
  printf -- '---\n\n'
}

# ---- area maps ----
area_names=$(
  {
    if [ -n "$notes" ] && [ -d "$notes/areas" ]; then
      (cd "$notes/areas" && find . -maxdepth 1 -type f \( -name '*.md' -o -name '*.paths' \) | sed 's|^\./||; s|\.md$||; s|\.paths$||')
    fi
    if [ "$refresh" = 1 ] && [ -d "$repo/$HM_AREAS" ]; then
      (cd "$repo/$HM_AREAS" && find . -maxdepth 1 -type f -name '*.md' | sed 's|^\./||; s|\.md$||')
    fi
  } | LC_ALL=C sort -u
)

area_body() { # area current-file
  local area=$1 file=$2
  if [ -n "$notes" ] && [ -s "$notes/areas/$area.md" ]; then
    cat "$notes/areas/$area.md"
  elif [ -f "$file" ]; then
    awk -v h="# Area: $area" '
      $0 == h { on = 1; next }
      on && /^## Last verified$/ { exit }
      on { l[++n] = $0 }
      END {
        s = 1; while (s <= n && l[s] ~ /^[[:space:]]*$/) s++
        e = n; while (e >= s && l[e] ~ /^[[:space:]]*$/) e--
        for (i = s; i <= e; i++) print l[i]
      }
    ' "$file"
  else
    printf 'unknown\n'
  fi
}

# Check every area and rule file target before the first write.
while IFS= read -r area; do
  [ -n "$area" ] || continue
  hm_safe_target "$repo" "$HM_AREAS/$area.md" || exit 5
  hm_safe_target "$repo" ".claude/rules/harness-map-$area.md" || exit 5
  hm_safe_target "$repo" ".cursor/rules/harness-map-$area.mdc" || exit 5
done <<EOF
$area_names
EOF

areas_index=""
while IFS= read -r area; do
  [ -n "$area" ] || continue
  case "$area" in
    *[!A-Za-z0-9._-]*) echo "write-map: area name '$area' has characters other than letters, digits, '.', '_' and '-'. Skipped." >&2; continue ;;
  esac
  afile="$repo/$HM_AREAS/$area.md"
  if [ -f "$afile" ] && ! grep -qF "$GEN_NOTE" "$afile"; then
    echo "write-map: $HM_AREAS/$area.md exists and /harness-map did not write it. Left unchanged." >&2
    continue
  fi
  if [ -n "$notes" ] && [ -s "$notes/areas/$area.paths" ]; then
    grep -v '^[[:space:]]*$' "$notes/areas/$area.paths" > "$work/paths"
  else
    kb_fm_list "$(kb_front_matter_body "$afile" 2>/dev/null)" paths > "$work/paths"
  fi
  if [ ! -s "$work/paths" ]; then
    echo "write-map: area '$area' has no paths. Add $area.paths to the notes." >&2
  fi
  paths_yaml="paths:"
  if [ -s "$work/paths" ]; then
    while IFS= read -r p; do
      paths_yaml="$paths_yaml
  - $(yaml_quote "$p")"
    done < "$work/paths"
  else
    paths_yaml="paths: []"
  fi
  body=$(area_body "$area" "$afile")
  # The globs of an area are its sources.
  {
    front_matter "$work/paths" "$paths_yaml"
    printf '%s Run /harness-map refresh to update this file. -->\n\n' "$GEN_NOTE"
    printf '# Area: %s\n\n' "$area"
    printf '%s\n\n' "$body"
    printf '## Last verified\n\n%s\n' "$last_verified"
  } > "$work/area"
  hm_safe_target "$repo" "$HM_AREAS/$area.md" || exit 5
  mkdir -p "$repo/$HM_AREAS"
  cat "$work/area" > "$afile"
  globs=$(awk '{ printf "%s`%s`", (NR > 1 ? ", " : ""), $0 }' "$work/paths")
  areas_index="$areas_index
- [$area](areas/$area.md): ${globs:-no paths}"
done <<EOF
$area_names
EOF

{
  front_matter "$work/sources"
  printf '%s Run /harness-map refresh to update this file. -->\n\n' "$GEN_NOTE"
  printf '# Architecture map\n\n'
  printf '## Features and tests\n\n'
  part features.md "$ARCH" "Features and tests"
  printf '\n## Building blocks\n\n'
  part blocks.md "$ARCH" "Building blocks"
  printf '\n## Rules that apply everywhere\n\n'
  part everywhere.md "$ARCH" "Rules that apply everywhere"
  printf '\n## Concern index\n\n'
  part concerns.md "$ARCH" "Concern index"
  if [ -n "$areas_index" ]; then
    printf '\n## Areas\n\n'
    printf 'Read the area map before you change a file that matches its paths.\n'
    printf '%s\n' "$areas_index"
  fi
  printf '\n## Last verified\n\n%s\n' "$last_verified"
} > "$work/arch"
hm_safe_target "$repo" "$HM_ARCH" || exit 5
mkdir -p "$(dirname "$ARCH")"
cat "$work/arch" > "$ARCH"

awk -F'\t' '{ print $3 }' "$work/rules" > "$work/decision-sources"
{
  front_matter "$work/decision-sources"
  printf '%s Run /harness-map refresh to update this file. -->\n\n' "$GEN_NOTE"
  printf '# Decision rules\n\n'
  rules_md
  printf '\n## Last verified\n\n%s\n' "$last_verified"
} > "$work/decisions"
hm_safe_target "$repo" "$DECISIONS" || exit 5
cat "$work/decisions" > "$repo/$DECISIONS"

"$HM_SCRIPT_DIR/merge-section.sh" "$AG" "$work/agents-section" '# AGENTS.md' "$repo" || exit $?
total=$(wc -l < "$AG" | tr -d ' ')
if [ "$total" -gt "$HM_AGENTS_MAX_LINES" ]; then
  echo "write-map: AGENTS.md has $total lines. The text outside the markers makes it longer than $HM_AGENTS_MAX_LINES lines." >&2
fi

# The pointer file holds no content of its own. Write it only when absent.
if [ ! -e "$repo/CLAUDE.md" ] && [ ! -L "$repo/CLAUDE.md" ] && hm_safe_target "$repo" CLAUDE.md; then
  printf '@AGENTS.md\n' > "$repo/CLAUDE.md"
fi

"$HM_SCRIPT_DIR/rule-files.sh" "$repo" > /dev/null || exit $?

if [ "$(hm_source_file_count "$repo")" -gt "$HM_LARGE_FILES" ] && [ -z "$area_names" ]; then
  echo "write-map: the repo has more than $HM_LARGE_FILES source files. Add area notes under areas/." >&2
fi

snapshot > "$work/after"
# Print each path that is new, changed or removed.
awk 'NR == FNR { b[$1] = $0; next } { a[$1] = $0; if (!($1 in b) || b[$1] != $0) print $1 }
     END { for (k in b) if (!(k in a)) print k }' "$work/before" "$work/after" | LC_ALL=C sort
