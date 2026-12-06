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

# Starter workflows with no ci/build/test keyword in the name are still read
# (PR #2227 review, blocker 1).
for wf in 'go.yml:Go:go test ./...' 'rust.yml:Rust:cargo test --verbose' \
  'python-app.yml:Python application:pytest' 'pr.yml:PR:npm test'; do
  file=${wf%%:*}; rest=${wf#*:}; name=${rest%%:*}; cmd=${rest#*:}
  S="$SB/starter-${file%.yml}"
  make_repo "$S"
  mkdir -p "$S/.github/workflows"
  printf 'name: %s\njobs:\n  build:\n    steps:\n      - run: %s\n' "$name" "$cmd" > "$S/.github/workflows/$file"
  "$SCRIPTS/ci-commands.sh" "$S" > "$SB/starter.out"
  check "starter workflow $file keeps its command" grep -qF "$cmd" "$SB/starter.out"
done

# Real commands that the first filter dropped are kept (blocker 2). Each
# command gets its own repo, because the output keeps at most three
# commands of each kind.
k=0
for c in 'CI=true npm test' 'deno test' 'deno lint' 'composer test' \
  'vendor/bin/phpunit' 'just test' 'bazel test //...' 'mix test' \
  'cmake --build build' 'scripts/test.sh'; do
  k=$((k + 1))
  K="$SB/kept-$k"
  make_repo "$K"
  mkdir -p "$K/.github/workflows"
  printf 'name: CI\njobs:\n  test:\n    steps:\n      - run: %s\n' "$c" > "$K/.github/workflows/ci.yml"
  "$SCRIPTS/ci-commands.sh" "$K" > "$SB/kept.out"
  check "command kept: $c" grep -qF "$c" "$SB/kept.out"
done
# A deploy or release workflow that also builds or tests is still read
# (PR #2227 review round 2). A deploy-only workflow is still skipped.
for wf in 'main.yml:Build and Deploy' 'deploy.yml:Build, test and deploy' \
  'test-deploy.yml:Test deployment' 'ci-release.yml:CI'; do
  file=${wf%%:*}; name=${wf#*:}
  D="$SB/deploy-${file%.yml}"
  make_repo "$D"
  mkdir -p "$D/.github/workflows"
  printf 'name: %s\njobs:\n  ship:\n    steps:\n      - run: npm run build\n      - run: npm test\n' "$name" > "$D/.github/workflows/$file"
  "$SCRIPTS/ci-commands.sh" "$D" > "$SB/deploy.out"
  check "workflow $file ($name) keeps its build command" grep -qF 'npm run build' "$SB/deploy.out"
  check "workflow $file ($name) keeps its test command" grep -qF 'npm test' "$SB/deploy.out"
done
O="$SB/deploy-only"
make_repo "$O"
mkdir -p "$O/.github/workflows"
printf 'name: Deploy to Pages\njobs:\n  ship:\n    steps:\n      - run: npm test\n' > "$O/.github/workflows/pages.yml"
"$SCRIPTS/ci-commands.sh" "$O" > "$SB/deploy-only.out"
check 'deploy-only workflow is skipped' test -z "$(grep -F 'npm test' "$SB/deploy-only.out")"
finish
