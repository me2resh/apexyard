#!/usr/bin/env bash
# shellcheck disable=SC2016  # Backticks in the expected Markdown are literal.
# Harness-specific rule files come from the neutral area paths, and only for
# harnesses that the repo already uses (me2resh/apexyard#2176, AgDR-0326).

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

mkdir -p "$SB/notes/areas"
printf 'API code.\n' > "$SB/notes/areas/api.md"
printf 'src/api/**\nlib/http/*.js\n' > "$SB/notes/areas/api.paths"

map_repo() { # dir harness-folders...
  local dir=$1 f
  shift
  make_repo "$dir"
  for f in "$@"; do mkdir -p "$dir/$f"; done
  commit_all "$dir" init
  "$SCRIPTS/write-map.sh" "$dir" --notes "$SB/notes" > "$SB/changed" 2>/dev/null
}

# No harness folder: no rule files. Every harness reads AGENTS.md.
map_repo "$SB/none"
check 'no harness folder: no .claude rule file' test ! -e "$SB/none/.claude"
check 'no harness folder: no .cursor rule file' test ! -e "$SB/none/.cursor"
check 'the area map holds the neutral paths' grep -qx '  - "src/api/\*\*"' "$SB/none/docs/harness-map/areas/api.md"

# Only .claude: only the .claude rule file.
map_repo "$SB/claude" .claude
check '.claude repo gets .claude/rules/harness-map-api.md' test -f "$SB/claude/.claude/rules/harness-map-api.md"
check '.claude repo gets no .cursor folder' test ! -e "$SB/claude/.cursor"
check '.claude rule file carries the area paths' grep -qx '  - "lib/http/\*.js"' "$SB/claude/.claude/rules/harness-map-api.md"
check '.claude rule file points to the area map' grep -qF 'docs/harness-map/areas/api.md' "$SB/claude/.claude/rules/harness-map-api.md"
check 'changed list names the rule file' grep -qx '.claude/rules/harness-map-api.md' "$SB/changed"

# Only .cursor: only the .cursor rule file.
map_repo "$SB/cursor" .cursor
check '.cursor repo gets .cursor/rules/harness-map-api.mdc' test -f "$SB/cursor/.cursor/rules/harness-map-api.mdc"
check '.cursor repo gets no .claude folder' test ! -e "$SB/cursor/.claude"
check '.cursor rule file has the globs from the area paths' grep -qx 'globs: src/api/\*\*,lib/http/\*.js' "$SB/cursor/.cursor/rules/harness-map-api.mdc"
check '.cursor rule file is not always applied' grep -qx 'alwaysApply: false' "$SB/cursor/.cursor/rules/harness-map-api.mdc"

# The generated files follow the neutral source.
B="$SB/both"
map_repo "$B" .claude .cursor
check 'both harnesses get a rule file' test -f "$B/.claude/rules/harness-map-api.md" -a -f "$B/.cursor/rules/harness-map-api.mdc"
printf 'src/api/v2/**\n' > "$SB/notes/areas/api.paths"
"$SCRIPTS/write-map.sh" "$B" --refresh --notes "$SB/notes" > /dev/null 2>&1
check 'a path change in the area map reaches the .claude rule file' grep -qx '  - "src/api/v2/\*\*"' "$B/.claude/rules/harness-map-api.md"
check 'a path change in the area map reaches the .cursor rule file' grep -qx 'globs: src/api/v2/\*\*' "$B/.cursor/rules/harness-map-api.mdc"

# A rule file that a person wrote is never overwritten.
printf 'My own rule.\n' > "$B/.claude/rules/harness-map-web.md"
mkdir -p "$B/docs/harness-map/areas"
printf -- '---\nstale_after: 2026-12-31\npaths:\n  - "web/**"\n---\n<!-- Written by /harness-map. -->\n# Area: web\n' > "$B/docs/harness-map/areas/web.md"
"$SCRIPTS/rule-files.sh" "$B" > /dev/null 2>&1
check 'a person-written rule file is unchanged' test "$(cat "$B/.claude/rules/harness-map-web.md")" = 'My own rule.'

# A removed area removes its generated rule files only.
rm -f "$B/docs/harness-map/areas/api.md" "$B/docs/harness-map/areas/web.md"
"$SCRIPTS/rule-files.sh" "$B" > "$SB/removed" 2>/dev/null
check 'a removed area removes the generated .claude rule file' test ! -e "$B/.claude/rules/harness-map-api.md"
check 'a removed area removes the generated .cursor rule file' test ! -e "$B/.cursor/rules/harness-map-api.mdc"
check 'a removed area keeps the person-written rule file' test -f "$B/.claude/rules/harness-map-web.md"

finish
