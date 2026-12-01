#!/usr/bin/env bash
# A hostile target repo cannot make /harness-map read or write outside itself
# through symlinks (me2resh/apexyard#2176, AgDR-0326, security review of #2182).

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

OUT="$SB/outside"
mkdir -p "$OUT/mapdir" "$OUT/docsdir"
printf 'operator file: keep\n' > "$OUT/victim.txt"
printf '# SECRET-TITLE from outside\n' > "$OUT/secret.md"
printf 'jobs:\n  t:\n    steps:\n      - run: make secret-test\n' > "$OUT/wf.yml"
outside_before=$(tree_sum "$OUT")
outside_same() { test "$(tree_sum "$OUT")" = "$outside_before"; }

mkdir -p "$SB/notes/areas"
printf 'API code.\n' > "$SB/notes/areas/api.md"
printf 'src/api/**\n' > "$SB/notes/areas/api.paths"

new_repo() { # dir
  make_repo "$1"
  write_ci "$1" 'make test'
  commit_all "$1" init
}
run_map() { # dir [notes]
  rc=0
  "$SCRIPTS/write-map.sh" "$1" ${2:+--notes "$2"} > "$SB/changed" 2> "$SB/err" || rc=$?
}

# --- (a) AGENTS.md is a symlink to a file outside the repo ---
A="$SB/a"
new_repo "$A"
ln -s "$OUT/victim.txt" "$A/AGENTS.md"
run_map "$A"
check '(a) map refuses a symlinked AGENTS.md' test "$rc" != 0
check '(a) the refusal names the file' grep -qF 'refused to write AGENTS.md' "$SB/err"
check '(a) the outside file is unchanged' outside_same
check '(a) nothing is written in the repo' test ! -e "$A/docs/harness-map" -a ! -e "$A/CLAUDE.md"
printf 'x\n' > "$SB/content"
rc=0
"$SCRIPTS/merge-section.sh" "$A/AGENTS.md" "$SB/content" > /dev/null 2>&1 || rc=$?
check '(a) merge-section refuses a symlinked file' test "$rc" != 0
check '(a) merge-section leaves the outside file unchanged' outside_same

# --- (b) dangling symlinks for architecture.md, CLAUDE.md and a rule file ---
B="$SB/b"
new_repo "$B"
mkdir -p "$B/docs/harness-map"
ln -s "$OUT/arch-created.md" "$B/docs/harness-map/architecture.md"
run_map "$B"
check '(b) map refuses a dangling architecture.md link' test "$rc" != 0
check '(b) no file is created outside the repo' test ! -e "$OUT/arch-created.md"
check '(b) nothing is written in the repo' test ! -e "$B/AGENTS.md"

C="$SB/c"
new_repo "$C"
ln -s "$OUT/claude-created.md" "$C/CLAUDE.md"
run_map "$C"
check '(b) map refuses a dangling CLAUDE.md link' test "$rc" != 0
check '(b) no CLAUDE.md target is created outside' test ! -e "$OUT/claude-created.md"

R="$SB/r"
new_repo "$R"
mkdir -p "$R/.claude/rules"
ln -s "$OUT/rule-created.md" "$R/.claude/rules/harness-map-api.md"
run_map "$R" "$SB/notes"
check '(b) map refuses a dangling rule file link' test "$rc" != 0
check '(b) no rule target is created outside' test ! -e "$OUT/rule-created.md"
check '(b) map writes nothing before it refuses' test ! -e "$R/AGENTS.md" -a ! -e "$R/docs/harness-map"
mkdir -p "$R/docs/harness-map/areas"
printf -- '---\npaths:\n  - "src/**"\n---\n' > "$R/docs/harness-map/areas/api.md"
rc=0
"$SCRIPTS/rule-files.sh" "$R" > /dev/null 2>&1 || rc=$?
check '(b) rule-files refuses a dangling rule file link' test "$rc" != 0
check '(b) rule-files creates nothing outside' test ! -e "$OUT/rule-created.md"

# --- (c) a symlinked docs/harness-map folder and a symlinked docs folder ---
D="$SB/d"
new_repo "$D"
mkdir -p "$D/docs"
ln -s "$OUT/mapdir" "$D/docs/harness-map"
run_map "$D" "$SB/notes"
check '(c) map refuses a symlinked docs/harness-map folder' test "$rc" != 0
check '(c) the outside folder stays empty' test -z "$(ls -A "$OUT/mapdir")"
E="$SB/e"
new_repo "$E"
ln -s "$OUT/docsdir" "$E/docs"
run_map "$E"
check '(c) map refuses a symlinked docs folder' test "$rc" != 0
check '(c) the outside docs folder stays empty' test -z "$(ls -A "$OUT/docsdir")"
check '(c) every outside file is unchanged' outside_same

# --- (d) symlinked input files on the read side ---
F="$SB/f"
make_repo "$F"
mkdir -p "$F/docs/agdr" "$F/.github/workflows"
printf '# AgDR-0001: Real record\n' > "$F/docs/agdr/AgDR-0001-real.md"
ln -s "$OUT/secret.md" "$F/docs/agdr/AgDR-0002-linked.md"
ln -s "$OUT/wf.yml" "$F/.github/workflows/linked.yml"
commit_all "$F" init
check '(d) decision-rules skips a symlinked record' test -z "$("$SCRIPTS/decision-rules.sh" "$F" | grep -F SECRET)"
check '(d) decision-rules keeps the real record' test -n "$("$SCRIPTS/decision-rules.sh" "$F" | grep -F 'Real record')"
check '(d) ci-commands skips a symlinked workflow' test -z "$("$SCRIPTS/ci-commands.sh" "$F" | grep -F secret-test)"
run_map "$F"
check '(d) map runs on a repo with symlinked inputs' test "$rc" = 0
check '(d) the map holds no outside content' test -z "$(grep -rF -e SECRET -e secret-test "$F/AGENTS.md" "$F/docs/harness-map")"
check '(d) repo-facts holds no outside content' test -z "$("$SCRIPTS/repo-facts.sh" "$F" | grep -F -e SECRET -e secret-test)"

# The check script does not trust a map file that is a symlink.
G="$SB/g"
new_repo "$G"
"$SCRIPTS/write-map.sh" "$G" > /dev/null 2>&1
cp "$G/docs/harness-map/architecture.md" "$OUT/current-map.md"
rm -f "$G/docs/harness-map/architecture.md"
ln -s "$OUT/current-map.md" "$G/docs/harness-map/architecture.md"
rc=0
"$CHECK" --root "$G" > "$SB/out" 2>&1 || rc=$?
check '(d) the check script treats a symlinked map as missing' test "$rc" = 1
check '(d) the check script names the file' grep -qF 'missing map: docs/harness-map/architecture.md' "$SB/out"
"$SCRIPTS/repo-facts.sh" "$G" > "$SB/facts"
check '(d) repo-facts does not read a symlinked map' grep -qx 'map: absent' "$SB/facts"

finish
