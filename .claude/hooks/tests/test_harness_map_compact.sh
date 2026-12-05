#!/usr/bin/env bash
# Check compact maps and recorded section choices.
# shellcheck disable=SC1091
. "$(cd "$(dirname "$0")/../../skills/harness-map/tests" && pwd)/_helpers.sh"
R="$SB/app"
make_repo "$R"
write_ci "$R" 'npm run build' 'npm test'
cat >> "$R/.github/workflows/ci.yml" <<'YAML'
      - run: |
          TITLE="test"
          QUERY="build"
          gh issue list --label test
          npm test
          npm run typecheck
YAML
cat > "$R/.github/workflows/deploy.yml" <<'YAML'
name: Deploy
jobs:
  deploy:
    steps:
      - run: gh cache list --key test
      - run: npm run build
YAML
mkdir -p "$R/docs/agdr" "$SB/notes"
for i in $(seq 1 300); do printf '# Decision %s\n' "$i" > "$R/docs/agdr/AgDR-$i.md"; done
printf '# Rules\n\n3. Use a PR for each change.\n' > "$R/AGENTS.md"
printf 'Use a PR for each change.\n' > "$SB/notes/conventions.md"
printf 'Conventions\trule 3\nCommands\tomit\n' > "$SB/notes/references.tsv"
"$SCRIPTS/ci-commands.sh" "$R" > "$SB/commands"
check 'assignments are absent' test -z "$(grep 'TITLE=\|QUERY=' "$SB/commands")"
check 'queries and deploy commands are absent' test -z "$(grep 'gh \|deploy.yml' "$SB/commands")"
check 'test command remains' grep -q 'npm test' "$SB/commands"
check 'typecheck command remains' grep -q 'npm run typecheck' "$SB/commands"
"$SCRIPTS/write-map.sh" "$R" --notes "$SB/notes" > /dev/null
A="$R/docs/harness-map/architecture.md"
D="$R/docs/harness-map/decision-rules.md"
check 'all decision rules have their own file' test "$(grep -c 'rule-id:' "$D" 2>/dev/null)" = 300
check 'architecture has no decision lines or sources' test -z "$(grep 'AgDR-' "$A")"
check 'rules use search guidance' grep -q 'grep.*rule id, area or keyword' "$R/AGENTS.md"
check 'whole-file instruction is absent' test -z "$(grep 'Obey each rule in' "$R/AGENTS.md")"
check 'human rule has a reference' grep -q 'See AGENTS.md: rule 3' "$R/AGENTS.md"
check 'human fact occurs once' test "$(grep -c 'Use a PR for each change.' "$R/AGENTS.md")" = 1
check 'recorded command trim applies' test -z "$(grep '^## Commands' "$R/AGENTS.md")"
"$SCRIPTS/write-map.sh" "$R" --refresh > /dev/null
check 'refresh keeps command trim' test -z "$(grep '^## Commands' "$R/AGENTS.md")"
check 'refresh keeps human reference' grep -q 'See AGENTS.md: rule 3' "$R/AGENTS.md"
finish
