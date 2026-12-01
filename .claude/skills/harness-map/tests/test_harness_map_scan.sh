#!/usr/bin/env bash
# shellcheck disable=SC2016  # Backticks in the expected Markdown are literal.
# /harness-map scan on a fixture registry and a fixture org
# (me2resh/apexyard#2176, AgDR-0326). Scenario: "scan changes nothing".

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

# A sandbox ops fork with the hook libraries and a registry of five repos.
OPS="$SB/ops"
mkdir -p "$OPS/.claude" "$OPS/workspace"
cp -R "$ROOT/.claude/hooks" "$OPS/.claude/"
printf 'company: test\n' > "$OPS/onboarding.yaml"
cat > "$OPS/apexyard.projects.yaml" <<'EOF'
version: 1
projects:
  - name: current
    repo: org/current
    workspace: workspace/current
  - name: stale
    repo: org/stale
    workspace: workspace/stale
  - name: active
    repo: org/active
    workspace: workspace/active
  - name: quiet
    repo: org/quiet
  - name: archived
    repo: org/archived
EOF
make_repo "$OPS"

# current: a map verified today.
C="$OPS/workspace/current"
make_repo "$C"
commit_all "$C" init
"$SCRIPTS/write-map.sh" "$C" > /dev/null 2>&1
commit_all "$C" 'docs: map'

# stale: a map verified 91 days ago.
S="$OPS/workspace/stale"
make_repo "$S"
commit_all "$S" init 2026-09-01T12:00:00
HARNESS_MAP_TODAY=2026-09-01 "$SCRIPTS/write-map.sh" "$S" > /dev/null 2>&1
commit_all "$S" 'docs: map' 2026-09-01T13:00:00

# active: no map, 12 commits in the last 30 days.
A="$OPS/workspace/active"
make_repo "$A"
i=1
while [ "$i" -le 12 ]; do
  printf '%s\n' "$i" > "$A/f.txt"
  commit_all "$A" "change $i" "2026-11-$(printf '%02d' "$((i + 10))")T12:00:00"
  i=$((i + 1))
done

# quiet and archived have no clone. The fake forge CLI answers for them.
BIN="$SB/bin"
mkdir -p "$BIN"
export FAKE_GH_LOG="$SB/gh.log"
cat > "$BIN/gh" <<'FAKE'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
case "$1 $2 $3" in
  'repo view org/archived'|'repo view myorg/old') echo true; exit 0 ;;
  'repo view '*) echo false; exit 0 ;;
  'repo list myorg')
    printf 'myorg/old||true\nmyorg/mapped||false\nmyorg/busy||false\nmyorg/calm||false\n'; exit 0 ;;
esac
case "$1 $2" in
  'api repos/myorg/mapped/contents/'*)
    printf -- '---\nowner: x\nstale_after: 2026-12-20\n---\n# Architecture map\n'; exit 0 ;;
  'api repos/'*'/contents/'*) echo '{"message":"Not Found"}'; exit 1 ;;
  'api repos/myorg/busy/commits'*) echo 40; exit 0 ;;
  'api repos/'*'/commits'*) echo 2; exit 0 ;;
esac
exit 9
FAKE
chmod +x "$BIN/gh"
export PATH="$BIN:$PATH"

before_ops=$(tree_sum "$OPS")

# --- Scenario: scan changes nothing ---
"$SCRIPTS/scan.sh" --ops-root "$OPS" --tsv > "$SB/tsv" 2> "$SB/err"
check 'registry scan exits 0' test "$?" = 0
check 'every registry repo appears exactly once' \
  test "$(cut -f2 "$SB/tsv" | LC_ALL=C sort | uniq -c | awk '$1 != 1' | wc -l | tr -d ' ')" = 0
check 'the report lists all five registry repos' test "$(wc -l < "$SB/tsv" | tr -d ' ')" = 5
check 'map current group' test "$(awk -F'\t' '$2 == "org/current" { print $1 }' "$SB/tsv")" = current
check 'map stale group' test "$(awk -F'\t' '$2 == "org/stale" { print $1 }' "$SB/tsv")" = stale
check 'no map and active group' test "$(awk -F'\t' '$2 == "org/active" { print $1 }' "$SB/tsv")" = active
check 'no map and quiet group' test "$(awk -F'\t' '$2 == "org/quiet" { print $1 }' "$SB/tsv")" = quiet
check 'archived group' test "$(awk -F'\t' '$2 == "org/archived" { print $1 }' "$SB/tsv")" = archived
check 'active detail counts the commits' grep -qF '12 commits in 30 days' "$SB/tsv"

"$SCRIPTS/scan.sh" --ops-root "$OPS" > "$SB/report" 2>&1
check 'the report says that nothing changed' grep -qF 'Nothing changed.' "$SB/report"
for title in 'Map current (1)' 'Map stale (1)' 'No map, active (1)' 'No map, quiet (1)' 'Archived (1)'; do
  check "the report has the group \"$title\"" grep -qxF "$title" "$SB/report"
done
check 'no file changes in the ops fork or any clone' test "$(tree_sum "$OPS")" = "$before_ops"
for d in "$C" "$S" "$A"; do
  check "git status stays clean in $(basename "$d")" test -z "$(git -C "$d" status --porcelain)"
done
check 'the forge calls are read-only' test -z "$(grep -E 'pr create|issue create|-X|--method|POST|PATCH|DELETE' "$FAKE_GH_LOG")"

# --- A named org ---
"$SCRIPTS/scan.sh" --org myorg --tsv > "$SB/org" 2> "$SB/err"
check 'org scan exits 0' test "$?" = 0
check 'org: archived repo' test "$(awk -F'\t' '$2 == "myorg/old" { print $1 }' "$SB/org")" = archived
check 'org: current map read through the forge' test "$(awk -F'\t' '$2 == "myorg/mapped" { print $1 }' "$SB/org")" = current
check 'org: active repo' test "$(awk -F'\t' '$2 == "myorg/busy" { print $1 }' "$SB/org")" = active
check 'org: quiet repo' test "$(awk -F'\t' '$2 == "myorg/calm" { print $1 }' "$SB/org")" = quiet
check 'org: each repo once' test "$(wc -l < "$SB/org" | tr -d ' ')" = 4

finish
