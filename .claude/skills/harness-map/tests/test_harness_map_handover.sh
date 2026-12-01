#!/usr/bin/env bash
# shellcheck disable=SC2016  # Backticks in the expected Markdown are literal.
# /handover runs /harness-map map for its AGENTS.md step
# (me2resh/apexyard#2176, AgDR-0326).
# Scenario: "handover uses the map writer".

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

H="$ROOT/.claude/skills/handover/SKILL.md"
step=$(awk '/^### 8\.5\. /{f=1} /^### 8\.6\. /{f=0} f' "$H")

check 'step 8.5 runs /harness-map map' grep -qF 'Run `/harness-map map <name>` against the clone.' <(printf '%s\n' "$step")
check 'step 8.5 keeps the exempt branch docs/agents-md' grep -qF 'Use the branch `docs/agents-md`.' <(printf '%s\n' "$step")
check 'step 8.5 has no AGENTS.md writer of its own' \
  test -z "$(printf '%s\n' "$step" | grep -E 'Compose `AGENTS.md`|Never-overwrite check|echo .@AGENTS\.md. >|git add AGENTS\.md|gh pr create')"
check 'handover has no AGENTS.md composer anywhere' test -z "$(grep -E '^#### Compose `AGENTS.md`|AGENTS_EXISTS=|CLAUDE_EXISTS=' "$H")"
check 'handover no longer skips an existing AGENTS.md' test -z "$(grep -F 'preserved (already present in repo)' "$H")"
check 'catalogue row 8 runs /harness-map map' grep -qE '^\| 8 \| In-repo `AGENTS.md`.*runs `/harness-map map`' "$H"
check 'step 8.5 says the assessment file does not change' grep -qF 'This step does not change `projects/<name>/handover-assessment.md`.' "$H"
check 'Rule 21 names /harness-map as the writer' grep -qE '^21\. .*`/harness-map map`, which owns the `AGENTS.md` writer' "$H"
check 'harness-map is the only AGENTS.md writer' grep -qF '`/harness-map` is the only skill that writes `AGENTS.md` into a target repo.' "$ROOT/.claude/skills/harness-map/SKILL.md"

# The assessment template (step 5) is the same as before this change.
# Update this pin only for a deliberate change to the assessment output.
template_sum=$(awk '/^### 5\. Synthesise the assessment/{f=1} /^### 5\.5\. /{f=0} f' "$H" | cksum | awk '{ print $1 }')
check 'the step 5 assessment template does not change' test "$template_sum" = 750469825
check 'the assessment template has no map content' \
  test -z "$(awk '/^### 5\. Synthesise the assessment/{f=1} /^### 5\.5\. /{f=0} f' "$H" | grep -E 'harness-map|AGENTS\.md')"

# The handover run and a direct map run give the same map, and the handover
# run leaves the assessment file unchanged.
OPS="$SB/ops"
mkdir -p "$OPS/projects/app"
printf '# app: Handover Assessment\n\nRisks: none.\n' > "$OPS/projects/app/handover-assessment.md"
before=$(cksum < "$OPS/projects/app/handover-assessment.md")
for clone in via-handover via-map; do
  R="$SB/$clone"
  make_repo "$R"
  write_ci "$R" 'make test'
  printf 'Team notes.\n' > "$R/AGENTS.md"
  commit_all "$R" init 2026-11-01T12:00:00
done
mkdir -p "$SB/notes"
printf 'An app.\n' > "$SB/notes/summary.md"
"$SCRIPTS/write-map.sh" "$SB/via-handover" --notes "$SB/notes" > "$SB/changed-handover" 2>/dev/null
"$SCRIPTS/write-map.sh" "$SB/via-map" --notes "$SB/notes" > "$SB/changed-map" 2>/dev/null
check 'both runs change the same files' cmp -s "$SB/changed-handover" "$SB/changed-map"
same=1
while IFS= read -r f; do
  cmp -s "$SB/via-handover/$f" "$SB/via-map/$f" || same=0
done < "$SB/changed-map"
check 'both runs write the same content' test "$same" = 1
check 'an existing AGENTS.md now gets a marked section' grep -qx '<!-- harness-map:begin -->' "$SB/via-handover/AGENTS.md"
check 'the assessment file does not change' test "$(cksum < "$OPS/projects/app/handover-assessment.md")" = "$before"

finish
