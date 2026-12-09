#!/usr/bin/env bash
# shellcheck disable=SC2016  # Backticks in the expected Markdown are literal.
# /harness-map map on fixture repos (me2resh/apexyard#2176, AgDR-0326).
# Scenarios: "map a repo with no map", "a fact is not in the repo",
# "decision records become rules". Also checks the front matter fields
# and the AGENTS.md line limit.

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

# --- Scenario: map a repo with no map ---
R="$SB/app"
make_repo "$R"
write_ci "$R" 'npm ci' 'make test' 'npm run build'
mkdir -p "$R/docs/agdr" "$R/src"
printf '# AgDR-0001: Use Postgres\n\nWe use Postgres.\n' > "$R/docs/agdr/AgDR-0001-use-postgres.md"
printf 'console.log(1)\n' > "$R/src/index.js"
commit_all "$R" init
head=$(git -C "$R" rev-parse --short HEAD)

N="$SB/notes"
mkdir -p "$N"
printf 'A small web app that prints one line.\n' > "$N/summary.md"
printf -- '- `src/`: the app code.\n' > "$N/layout.md"

"$SCRIPTS/write-map.sh" "$R" --notes "$N" > "$SB/changed" 2> "$SB/err"
rc=$?
check 'map exits 0' test "$rc" = 0
printf 'AGENTS.md\nCLAUDE.md\ndocs/harness-map/architecture.md\ndocs/harness-map/decision-rules.md\n' > "$SB/want"
check 'map changes exactly AGENTS.md, the pointer file and the architecture map' cmp -s "$SB/changed" "$SB/want"
check 'pointer file is one line: @AGENTS.md' test "$(cat "$R/CLAUDE.md")" = '@AGENTS.md'
check 'AGENTS.md lists "make test" as the test command' grep -qF -- '- Test: `make test` (source: `.github/workflows/ci.yml`)' "$R/AGENTS.md"
check 'AGENTS.md lists the build command from CI' grep -qF -- '- Build: `npm run build`' "$R/AGENTS.md"
check 'setup step "npm ci" is not a command' test -z "$(grep -F 'npm ci' "$R/AGENTS.md")"
check 'AGENTS.md has the "Keep this map current" section' grep -qx '## Keep this map current' "$R/AGENTS.md"
check 'AGENTS.md has the reuse rules' grep -qF 'Reuse existing code before you add new code.' "$R/AGENTS.md"
check 'AGENTS.md has at most 200 lines' test "$(wc -l < "$R/AGENTS.md")" -le 200
check 'note text reaches AGENTS.md' grep -qF 'A small web app that prints one line.' "$R/AGENTS.md"
check 'a missing note reads unknown' test "$(awk '/^## Conventions$/{f=1;next} f&&NF{print;exit}' "$R/AGENTS.md")" = unknown
check 'AGENTS.md section has markers' grep -qx '<!-- harness-map:begin -->' "$R/AGENTS.md"
A="$R/docs/harness-map/architecture.md"
for k in owner verified_by verified_on stale_after sources version status; do
  check "architecture front matter has $k" grep -q "^$k:" "$A"
done
check 'verified_on is today' grep -qx 'verified_on: 2026-12-01' "$A"
check 'stale_after is verified_on plus 30 days' grep -qx 'stale_after: 2026-12-31' "$A"
check 'sources name the CI file' grep -qx '  - ".github/workflows/ci.yml"' "$A"
check 'kb reader sees stale_after' test "$(bash -c '. "$1/bin/_lib-kb.sh"; kb_fm_scalar "$(kb_front_matter_body "$2")" stale_after' _ "$ROOT" "$A")" = 2026-12-31
check 'architecture map has Last verified with date and commit' grep -qx "Last verified: 2026-12-01 at $head." "$A"
for h in 'Features and tests' 'Building blocks' 'Rules that apply everywhere' 'Concern index'; do
  check "architecture map has \"$h\"" grep -qx "## $h" "$A"
done

# --- Scenario: decision records become rules ---
D="$R/docs/harness-map/decision-rules.md"
check 'decision record becomes a rule with rule-id' grep -qF 'rule-id: docs/agdr/AgDR-0001-use-postgres' "$D"
check 'rule line carries the record title' grep -qF -- '- AgDR-0001: Use Postgres (rule-id: docs/agdr/AgDR-0001-use-postgres)' "$D"
mkdir -p "$SB/adr/doc/adr"
printf '# 1. Record decisions\n' > "$SB/adr/doc/adr/0001-record-decisions.md"
printf '# Template\n' > "$SB/adr/doc/adr/template.md"
# Only a real template file is skipped. A record whose name contains
# "template" is still a rule (code review of #2182).
T="$SB/tpl"
mkdir -p "$T/docs/agdr" "$T/.claude/skills/agdr"
printf '# AgDR-0002: PR template format\n' > "$T/docs/agdr/AgDR-0002-pr-template-format.md"
printf '# Template\n' > "$T/docs/agdr/template.md"
printf '# Template\n' > "$T/docs/agdr/agdr-template.md"
printf '# Template\n' > "$T/docs/agdr/0000-template.md"
printf '# AgDR-0003: Skill and template\n' > "$T/docs/agdr/AgDR-0003-skill-and-template.md"
printf -- '---\nname: agdr\n---\n# /agdr\n' > "$T/.claude/skills/agdr/SKILL.md"
"$SCRIPTS/decision-rules.sh" "$T" | cut -f1 > "$SB/tpl-ids"
check 'a record with "template" in its name becomes a rule' grep -qx 'docs/agdr/AgDR-0002-pr-template-format' "$SB/tpl-ids"
check 'a record whose name ends in -template.md becomes a rule' grep -qx 'docs/agdr/AgDR-0003-skill-and-template' "$SB/tpl-ids"
check 'the real template files are not rules' test "$(wc -l < "$SB/tpl-ids" | tr -d ' ')" = 2
check 'a SKILL.md in an agdr folder is not a rule' test -z "$(grep -F SKILL "$SB/tpl-ids")"
check 'ADR folder records also become rules' test "$("$SCRIPTS/decision-rules.sh" "$SB/adr" | cut -f1)" = doc/adr/0001-record-decisions

# --- Scenario: a fact is not in the repo ---
check 'lint command reads unknown when CI has no lint step' grep -qx -- '- Lint: unknown' "$R/AGENTS.md"
E="$SB/no-ci"
make_repo "$E"
printf 'x\n' > "$E/a.txt"
commit_all "$E" init
check 'all commands read unknown when there is no CI configuration' test "$("$SCRIPTS/ci-commands.sh" "$E" | cut -f2 | sort -u)" = unknown
"$SCRIPTS/write-map.sh" "$E" > /dev/null 2>&1
check 'prose parts read unknown without notes' test "$(awk '/^## What this repo is$/{f=1;next} f&&NF{print;exit}' "$E/AGENTS.md")" = unknown
check 'no decision records reads as such' grep -qx 'No decision records found.' "$E/docs/harness-map/decision-rules.md"

# --- Line limit ---
L="$SB/long"
make_repo "$L"
commit_all "$L" init
mkdir -p "$SB/long-notes"
i=0
while [ "$i" -lt 220 ]; do printf -- '- line %s\n' "$i"; i=$((i + 1)); done > "$SB/long-notes/layout.md"
"$SCRIPTS/write-map.sh" "$L" --notes "$SB/long-notes" > /dev/null 2>&1
rc=$?
check 'a section over 200 lines exits 4' test "$rc" = 4
check 'a section over 200 lines changes nothing' test ! -e "$L/AGENTS.md"

finish
