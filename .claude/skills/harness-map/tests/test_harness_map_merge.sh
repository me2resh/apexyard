#!/usr/bin/env bash
# shellcheck disable=SC2016  # Backticks in the expected Markdown are literal.
# /harness-map never overwrites text that a person wrote
# (me2resh/apexyard#2176, AgDR-0326).
# Scenario: "a person wrote AGENTS.md".

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

R="$SB/app"
make_repo "$R"
write_ci "$R" 'make test'
cat > "$R/AGENTS.md" <<'EOF'
# Team notes

Ask Dana before you touch billing.

## Layout

Hand-written layout. Keep it.
EOF
# No newline at the end of the file that a person wrote.
printf 'Last line with no newline' >> "$R/AGENTS.md"
printf 'Project rules for one harness.\n' > "$R/CLAUDE.md"
commit_all "$R" init
cp "$R/AGENTS.md" "$SB/agents.orig"
cp "$R/CLAUDE.md" "$SB/claude.orig"
orig_bytes=$(wc -c < "$SB/agents.orig" | tr -d ' ')

mkdir -p "$SB/notes"
printf 'Generated layout.\n' > "$SB/notes/layout.md"
"$SCRIPTS/write-map.sh" "$R" --notes "$SB/notes" > "$SB/changed" 2>/dev/null
check 'map exits 0 on a person-written AGENTS.md' test "$?" = 0
check 'the text that a person wrote is unchanged, byte for byte' \
  cmp -s "$SB/agents.orig" <(head -c "$orig_bytes" "$R/AGENTS.md")
check 'the PR adds only one marked section' test "$(grep -cx '<!-- harness-map:begin -->' "$R/AGENTS.md")" = 1
added=$(tail -c "+$((orig_bytes + 1))" "$R/AGENTS.md")
first=$(printf '%s\n' "$added" | awk 'NF { print; exit }')
check 'all added text sits inside the markers' test "$first" = '<!-- harness-map:begin -->'
check 'the file ends with the end marker' test "$(tail -n 1 "$R/AGENTS.md")" = '<!-- harness-map:end -->'
check 'an existing pointer file is not changed' cmp -s "$SB/claude.orig" "$R/CLAUDE.md"
check 'CLAUDE.md is not in the changed list' test -z "$(grep -x CLAUDE.md "$SB/changed")"

# A second run replaces only the section.
printf 'Second layout.\n' > "$SB/notes/layout.md"
"$SCRIPTS/write-map.sh" "$R" --notes "$SB/notes" > /dev/null 2>&1
check 'a second run keeps one section' test "$(grep -cx '<!-- harness-map:begin -->' "$R/AGENTS.md")" = 1
check 'a second run keeps the text that a person wrote' \
  cmp -s "$SB/agents.orig" <(head -c "$orig_bytes" "$R/AGENTS.md")
check 'a second run replaces the section text' grep -qx 'Second layout.' "$R/AGENTS.md"
check 'the hand-written Layout heading outside the markers stays' grep -qx 'Hand-written layout. Keep it.' "$R/AGENTS.md"

# Text after the end marker also stays.
printf '\nFooter that a person wrote.\n' >> "$R/AGENTS.md"
"$SCRIPTS/write-map.sh" "$R" --notes "$SB/notes" > /dev/null 2>&1
check 'text after the end marker stays' test "$(tail -n 1 "$R/AGENTS.md")" = 'Footer that a person wrote.'

# A broken marker layout stops the merge and changes nothing.
B="$SB/broken"
make_repo "$B"
printf '# Notes\n<!-- harness-map:begin -->\nhalf a section\n' > "$B/AGENTS.md"
cp "$B/AGENTS.md" "$SB/broken.orig"
printf 'x\n' > "$SB/content"
"$SCRIPTS/merge-section.sh" "$B/AGENTS.md" "$SB/content" > /dev/null 2>&1
check 'an unmatched marker exits 3' test "$?" = 3
check 'an unmatched marker changes nothing' cmp -s "$SB/broken.orig" "$B/AGENTS.md"

# A map file that a person wrote is not replaced.
P="$SB/person-map"
make_repo "$P"
mkdir -p "$P/docs/harness-map"
printf '# My own map\n' > "$P/docs/harness-map/architecture.md"
"$SCRIPTS/write-map.sh" "$P" > /dev/null 2>&1
check 'a person-written architecture map exits 3' test "$?" = 3
check 'a person-written architecture map is unchanged' test "$(cat "$P/docs/harness-map/architecture.md")" = '# My own map'

finish
