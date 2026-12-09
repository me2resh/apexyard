#!/bin/bash
# Merge words in read-only data must not start a merge gate. Ambiguous and
# executable forms stay visible to the raw merge detector.
set -u

# Isolate from live Claude Code session pin/cache (me2resh/apexyard#1549).
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"


ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
HOOKS=${HOOKS_OVERRIDE:-$ROOT/.claude/hooks}
TMP=$(mktemp -d)
export GIT_CEILING_DIRECTORIES="$TMP"
trap 'rm -rf "$TMP"' EXIT
PASS=0
FAIL=0

# shellcheck source=/dev/null
. "$HOOKS/_lib-extract-pr.sh"

check() {
  local label="$1" want="$2" cmd="$3" got=no
  if is_merge_command "$cmd"; then got=yes; fi
  if [ "$got" = "$want" ]; then
    printf 'PASS [%s]\n' "$label"
    PASS=$((PASS + 1))
  else
    printf 'FAIL [%s]: want %s, got %s\n' "$label" "$want" "$got" >&2
    FAIL=$((FAIL + 1))
  fi
}

check 'grep pattern is data' no "grep -nE 'gh pr merge [0-9]+' notes.txt"
check 'quoted zsh ~[ in a grep pattern is data' no "grep '~[gh pr merge 7]' notes.txt"
check 'rg retains raw merge scan' yes "rg 'glab mr merge 7' notes.txt"
check 'echo argument is data' no "echo 'gh api repos/demo/service/pulls/7/merge'"
check 'quoted scratch heredoc is data' no "$(printf "cat > /tmp/merge-notes <<'TEXT'\ngh pr merge 7\nglab mr merge 7\nTEXT")"
check 'read-only heredoc is data' no "$(printf "cat <<'TEXT'\ntracker_pr_merge demo/service 7 squash\nTEXT")"
for word in grep egrep fgrep cat echo jq head tail wc; do
  check "$word quoted data" no "$word 'gh pr merge 7'"
done
# printf can run code through an array subscript, so it keeps the raw scan.
check 'printf keeps raw merge scan' yes "printf 'gh pr merge 7'"
check 'allowlisted words across segments' no $'echo "gh pr merge 7; git commit" | grep merge && echo ok; head notes.txt\ntail notes.txt | wc'
check 'descriptor redirect remains data' no "echo 'gh pr merge 7' 2>&1 | cat"
check 'multiple heredoc bodies are data' no $'cat <<\'A\' <<\'B\' | grep merge\ngh pr merge 7\nA\nglab mr merge 7\nB'
check 'tab-stripped heredoc is data' no $'cat <<-\'TEXT\'\n\tgh pr merge 7\n\tTEXT'
check 'unquoted literal heredoc is data' no $'cat <<TEXT\ngh pr merge 7\nTEXT'

# #1639: jq programs and JSON are data unless another segment can execute them.
check 'jq JSON merge word is data' no "jq -n '{\"cmd\":\"tracker_pr_merge\"}'"
check 'jq filter merge phrase is data' no "jq -r '.[] | select(.n==\"gh pr merge 7\")' file.json"
check 'echo JSON piped into jq is data' no "echo '{\"a\":\"tracker_pr_merge demo/service 7 squash\"}' | jq ."
check 'quoted jq heredoc is data' no $'jq . <<\'TEXT\'\n{"cmd":"tracker_pr_merge"}\nTEXT'
check 'jq then real tracker merge' yes "jq -n '{\"cmd\":\"x\"}'; tracker_pr_merge demo/service 7 squash true"
check 'jq then real gh merge' yes "jq -n '{\"cmd\":\"x\"}' && gh pr merge 7 --squash"
check 'jq pipeline into bash retains raw scan' yes "echo 'gh pr merge 7'; jq -r '.cmd' f.json | bash"
check 'bash tracker merge retains raw scan' yes "bash -c 'tracker_pr_merge demo/service 7 squash'"
check 'bare tracker merge retains raw scan' yes 'tracker_pr_merge demo/service 7 squash'
check 'jq substitution retains raw scan' yes 'jq -n "$(tracker_pr_merge demo/service 7 squash)"'
check 'jq startup redirect retains raw scan' yes "jq -n '\"gh pr merge 7\"' > ~/.zshenv"

# ORBIT joins only the general scrubber; every merge wrapper remains visible.
for merge_form in \
  'gh pr merge 7' \
  "sh -c 'gh pr merge 7'" \
  "eval 'gh pr merge 7'" \
  'env gh pr merge 7' \
  'command gh pr merge 7' \
  '(gh pr merge 7)' \
  "echo 'gh pr merge 7' | bash" \
  'echo "$(gh pr merge 7)"' \
  'echo `gh pr merge 7`'; do
  check "orbit followed by merge: $merge_form" yes "orbit validate && $merge_form"
done

check 'gh CLI merge' yes 'gh pr merge 7 --squash'
check 'gh API merge' yes 'gh api repos/demo/service/pulls/7/merge -X PUT'
check 'glab CLI merge' yes 'glab mr merge 7 -R demo/service'
check 'glab API merge' yes 'glab api projects/demo%2Fservice/merge_requests/7/merge -X PUT'
check 'tracker wrapper merge' yes 'tracker_pr_merge demo/service 7 squash true'
check 'bash wrapper merge' yes "bash -lc 'gh pr merge 7'"
check 'pipe into bash merge' yes "echo 'gh pr merge 7' | bash"
check 'heredoc executed by bash' yes "$(printf "bash <<'TEXT'\ngh pr merge 7\nTEXT")"
check 'grep then real merge' yes "grep -q 'gh pr merge' notes.txt && gh pr merge 7"
check 'scratch heredoc then real merge' yes "$(printf "cat > /tmp/merge-notes <<'TEXT'\ngh pr merge 7\nTEXT\ngh pr merge 8")"
check 'python subprocess list in heredoc stays visible' yes \
  $'python3 - <<\'EOF\'\nimport subprocess\nsubprocess.run(["gh","pr","merge", PR, "--repo", R])\nEOF'
python_payload=$(jq -nc --arg c $'python3 - <<\'EOF\'\nimport subprocess\nsubprocess.run(["gh","pr","merge", PR])\nEOF' \
  '{tool_input:{command:$c}}')
if is_merge_command_raw "$(_normalize_json_escapes "$python_payload")"; then
  printf 'PASS [python subprocess list in raw JSON stays visible]\n'; PASS=$((PASS + 1))
else
  printf 'FAIL [python subprocess list in raw JSON was missed]\n' >&2; FAIL=$((FAIL + 1))
fi
# This conservative route is pinned by test_command_scrub_must_block.sh.
check 'cd then quoted API remains gated' yes "cd /tmp && echo 'gh api repos/demo/service/pulls/7/merge'"

# These strings are inspected, never executed. Every gate must block them.
mkdir -p "$TMP/must-detect"
case_count=0
must_detect() {
  case_count=$((case_count + 1))
  printf '%s' "$1" > "$TMP/must-detect/$case_count.label"
  printf '%s' "$2" > "$TMP/must-detect/$case_count.cmd"
  check "$1" yes "$2"
}
# Construct security regression inputs only in this test. Labels stay neutral.
g='gh'; p='pr'; m='merge'; phrase="$g $p $m 7"
must_detect 'N01' "$g >/dev/null $p $m 7"
must_detect 'N02' "$g $p 2>x $m 7"
must_detect 'N03' "g\"\$Q\"h $p $m 7"
must_detect 'N04' "$g p\"\$Q\"r $m 7"
must_detect 'N05' "$g $p mer\"\$Q\"ge 7"
must_detect 'N06' "\"\$G\" $p $m 7"
for op in '>&' '>!'; do
  must_detect "N07 $op" "echo '$phrase' $op ~/.zshenv"
  must_detect "N08 $op" "echo '$phrase' $op ~/\"\$Q\".zshenv"
  must_detect "N09 $op" "echo '$phrase' $op\"\$HOME/.zshenv\""
done
for op in '>&2' '2>&1' '>&-'; do
  check "N10 $op" no "echo '$phrase' $op"
  must_detect "N11 $op" "echo '$phrase' $op | sh"
done
must_detect 'F1.1 echo then quoted API' "echo checking; gh api -X PUT 'repos/me2resh/apexyard/pulls/1497/merge' -f merge_method=squash"
must_detect 'F1.2 grep then quoted API' 'grep -q ok status.txt && gh api --method PUT "repos/o/r/pulls/7/merge"'
must_detect 'F1.3 quoted API then echo line' $'gh api -X PUT "repos/o/r/pulls/7/merge" -f merge_method=squash\necho merged'
must_detect 'F1.4 cd API then echo line' $'cd /x && gh api -X PUT "repos/o/r/pulls/7/merge"\necho done'
must_detect 'F2.1 rg preprocessor payload' "echo 'gh pr merge 7 --squash' > m.sh; rg --pre sh . m.sh"
must_detect 'F2.2 git hook payload' "echo x; echo 'gh pr merge 7 --squash' > .git/hooks/pre-commit; git commit --allow-empty -m x"
must_detect 'F2.3 git external diff payload' "echo '[diff]' >> .git/config; echo 'external = sh -c \"gh pr merge 7\" #' >> .git/config; git diff"
must_detect 'sort compressor payload' "echo 'gh pr merge 7' > m.sh; sort --compress-program=./m.sh input.txt"
# B3 (#1489 review round 2): printf -v into an array element evaluates the
# subscript, which runs the substitution inside the quoted name.
must_detect 'B3.1 printf -v array subscript' "printf -v 'a[\$(gh pr merge 7 --admin)]' x"
must_detect 'B3.2 printf %d array subscript' "printf -v 'a[1]' x; printf '%d' 'a[\$(gh pr merge 7)]'"
must_detect 'B3.3 zsh printf %d with no -v' "printf '%d\n' 'path[\$(gh pr merge 1497)]'"
must_detect 'B3.4 printf subscript with gh api' "echo start; printf -v 'y[\$(gh api -X PUT repos/o/r/pulls/7/merge)]' %s 1 | wc -c"
# #1507: three more execution shapes must keep the raw merge scan.
must_detect 'S1 unquoted zsh ~[' "echo 'gh pr merge 7' ~[demo]"
must_detect 'S1 grep --regexp=~[' "grep --regexp=~['gh pr merge 7'] notes.txt"
must_detect 'S1 grep assignment =~[' "grep a=~['gh pr merge 7'] notes.txt"
must_detect 'S1 grep -e~[' "grep -e~['gh pr merge 7'] notes.txt"
must_detect 'S2 redirect to zshenv' "echo 'gh pr merge 7' > ~/.zshenv"
must_detect 'S2 redirect to git hooks' "echo 'gh pr merge 7' > .git/hooks/pre-commit"
must_detect 'S2 variable redirect to zshenv' "echo 'gh pr merge 7' > \"\$HOME/.zshenv\""
must_detect 'S2 variable redirect to zshrc' "echo 'gh pr merge 7' > \"\${HOME}/.zshrc\""
must_detect 'S2 append variable redirect to zshenv' "echo 'gh pr merge 7' >> \"\$ZDOTDIR/.zshenv\""
must_detect 'S2 variable redirect to pre-push hook' "echo 'gh pr merge 7' > \"\$PWD/.git/hooks/pre-push\""
must_detect 'S2 cat variable redirect to bashrc' "$(printf "cat > \"\$HOME/.bashrc\" <<'EOF'\ngh pr merge 7\nEOF")"
# Hakim, review of PR #1765. A "$NAME" span after the first character of a
# redirect target must keep the raw command. The word reader stops on that
# span. The first character is not a quote and not a dollar sign.
must_detect 'S2 trailing variable on zshenv' "echo 'gh pr merge 7' > ~/.zshenv\"\$Q\""
must_detect 'S2 variable span after tilde' "echo 'gh pr merge 7' > ~/\"\$Q\".zshenv"
must_detect 'S2 variable span in home path' "echo 'gh pr merge 7' > /Users/\"\$USER\"/.zshenv"
must_detect 'S2 trailing variable on pre-commit' "echo 'gh pr merge 7' > .git/hooks/pre-commit\"\$Q\""
must_detect 'S2 braced variable in hook name' "echo 'gh pr merge 7' > .git/hooks/\"\${Q}\"pre-commit"
must_detect 'S2 variable span before dot git' "echo 'gh pr merge 7' > ./\"\$Q\".git/hooks/pre-commit"
must_detect 'S2 cat trailing variable on bashrc' "$(printf "cat > ~/.bashrc\"\$Q\" <<'EOF'\ngh pr merge 7\nEOF")"
# Rex, review of PR #1765. A variable in the middle of the redirect word
# keeps the raw command. An unset name expands to nothing.
must_detect 'S2 mid-word variable before zshenv' "echo 'gh pr merge 7' > ~/\"\$NOPE\".zshenv"
must_detect 'S2 mid-word variable in pre-push' "echo 'gh pr merge 7' > .git/hooks/pre\"\$NOPE\"-push"
must_detect 'S2 mid-word cat variable before bashrc' "$(printf "cat > ~/\"\$NOPE\".bashrc <<'EOF'\ngh pr merge 7\nEOF")"
must_detect 'S3 grep --filter=' "grep --filter='gh pr merge 7' notes.txt"
must_detect 'S3 grep --pager separate' "grep --pager sh 'gh pr merge 7' notes.txt"
must_detect 'S3 grep quoted --view' "grep '--view' sh 'gh pr merge 7' notes.txt"
must_detect 'S3 egrep --format-open=' "egrep --format-open='gh pr merge 7' notes.txt"
must_detect 'S3 fgrep --filter=' "fgrep --filter=./run.sh 'gh pr merge 7' notes.txt"
# Review of PR #1517: a merge phrase split by quotes must still be seen in
# the three shapes. dev scrubbed each quoted span to spaces, which joins the
# words; the raw text alone keeps the quotes between them.
must_detect 'S1q quote-split phrase with zsh ~[' "echo gh' 'pr' 'merge' '7 ~[demo]"
must_detect 'S2q quote-split phrase to zshenv' "echo gh' 'pr' 'merge' '7 > ~/.zshenv"
must_detect 'S2q quote-split phrase to git hooks' "echo gh' 'pr' 'merge' '7 > .git/hooks/pre-commit"
must_detect 'S3q quote-split phrase with grep --filter' "grep --filter=sh gh' 'pr' 'merge' '7 notes.txt"

# Only the narrow command list can suppress merge text, regardless of the
# general scrubber policy. Unknown words and shell syntax retain the raw view.
for word in gh glab git tracker_pr_merge rg sort xargs find sh bash zsh unknown; do
  check "$word after data retains raw scan" yes "echo 'gh pr merge 7'; $word input"
done
check 'argument named echo is not first command word' yes "unknown echo 'gh pr merge 7'"
check 'quoted command word retains raw scan' yes "'echo' 'gh pr merge 7'"
check 'concatenated command word retains raw scan' yes "echo'runner' 'gh pr merge 7'"
check 'assignment retains raw scan' yes "RUNNER=sh echo 'gh pr merge 7'"
check 'double-quoted substitution retains raw scan' yes 'echo "$(gh pr merge 7)"'
check 'backtick substitution retains raw scan' yes 'echo "`gh pr merge 7`"'
check 'process substitution retains raw scan' yes "cat <(echo 'gh pr merge 7')"
check 'heredoc opener pipe to shell retains raw scan' yes $'cat <<\'TEXT\' | sh\ngh pr merge 7\nTEXT'
check 'heredoc opener API retains raw scan' yes $'cat <<\'TEXT\'; gh api -X PUT "repos/o/r/pulls/7/merge"\nnotes\nTEXT'
check 'heredoc then executor retains raw scan' yes $'cat > m.sh <<\'TEXT\'\ngh pr merge 7\nTEXT\nsh m.sh'
check 'unquoted heredoc substitution retains raw scan' yes $'cat <<TEXT\n$(gh pr merge 7)\nTEXT'
check 'incomplete heredoc retains raw scan' yes $'cat <<\'TEXT\'\ngh pr merge 7'
check 'incomplete quote retains raw scan' yes "echo 'gh pr merge 7"

# The general scrub library is no longer part of merge detection.
scrub_bash_command() { printf '%s' "$1"; }
check 'merge scrub is independent of general helper' no "grep 'gh pr merge 7' notes.txt"
unset -f scrub_bash_command

# Each gate must also no-op silently on the reported read-only shapes. The
# sandbox is its own repository so any git lookup stays off the worktree.
SB="$TMP/gates"
mkdir -p "$SB/.claude/hooks" "$SB/bin"
cp "$HOOKS"/_lib-*.sh "$SB/.claude/hooks/"
cat > "$SB/bin/gh" <<'EOF'
#!/bin/bash
case "$*" in
  *"pr checks"*) printf 'build\tfail\t1m\thttps://example.invalid\n'; exit 1 ;;
  *"pr view"*"number"*) echo 7 ;;
  *"pr view"*"headRepository"*|*"repo view"*) echo demo/service ;;
  *"pr view"*"headRefOid"*) echo aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa ;;
  *"api"*"changed_files"*) echo 2 ;;
  *"api"*"/files"*) printf '%s\n' docs/technical-design.md src/App.tsx ;;
  *) exit 1 ;;
esac
EOF
cat > "$SB/bin/glab" <<'EOF'
#!/bin/bash
exit 0
EOF
chmod +x "$SB/bin/gh" "$SB/bin/glab"
(cd "$SB" && git init -q --template=) || exit 1
# The four gates are independent. Each runs in its own background job and
# writes its PASS lines and FAIL lines to its own files. The parent prints
# them and counts them. Every assertion still runs, with less wall time
# (me2resh/apexyard#2268).
run_gate_cases() {
  local gate="$1" part="$2" shape cmd payload rc n label errf
  errf="$TMP/stderr-$gate-$part"
  # Part 0 runs the five read-only shapes. Every part runs its share of the
  # must-detect cases (case number modulo 4 equals the part number).
  for shape in grep heredoc fd1 fd2 fd3; do
    [ "$part" -eq 0 ] || break
    case "$shape" in
      grep) cmd="grep -nE 'gh pr merge [0-9]+' notes.txt" ;;
      heredoc) cmd="$(printf "cat > /tmp/merge-notes <<'TEXT'\ngh pr merge 7\nTEXT")" ;;
      fd1) cmd="echo '$phrase' >&2" ;;
      fd2) cmd="echo '$phrase' 2>&1" ;;
      fd3) cmd="echo '$phrase' >&-" ;;
    esac
    payload=$(jq -nc --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}')
    (cd "$SB" && printf '%s' "$payload" | PATH="$SB/bin:$PATH" APEXYARD_OPS_DISABLE_PIN=1 /bin/bash ".claude/hooks/$gate" >/dev/null 2>"$errf")
    rc=$?
    if [ "$rc" -eq 0 ] && [ ! -s "$errf" ]; then
      printf 'PASS [%s / %s data no-op]\n' "$gate" "$shape"
    else
      printf 'FAIL [%s / %s data no-op]: rc=%s stderr=%s\n' "$gate" "$shape" "$rc" "$(tr '\n' ' ' < "$errf")" >&2
    fi
  done
  n=$part
  [ "$n" -ge 1 ] || n=4
  while [ "$n" -le "$case_count" ]; do
    label=$(cat "$TMP/must-detect/$n.label")
    cmd=$(cat "$TMP/must-detect/$n.cmd")
    payload=$(jq -nc --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}')
    (cd "$SB" && printf '%s' "$payload" | PATH="$SB/bin:$PATH" APEXYARD_OPS_DISABLE_PIN=1 /bin/bash ".claude/hooks/$gate" >/dev/null 2>"$errf")
    rc=$?
    if [ "$rc" -eq 2 ] && grep -q 'BLOCKED' "$errf"; then
      printf 'PASS [%s / %s blocks]\n' "$gate" "$label"
    else
      printf 'FAIL [%s / %s blocks]: rc=%s stderr=%s\n' "$gate" "$label" "$rc" "$(tr '\n' ' ' < "$errf")" >&2
    fi
    n=$((n + 4))
  done
}
gate_pids=()
for gate in block-unreviewed-merge.sh block-merge-on-red-ci.sh require-architecture-review.sh require-design-review-for-ui.sh; do
  cp "$HOOKS/$gate" "$SB/.claude/hooks/$gate"
  for part in 0 1 2 3; do
    run_gate_cases "$gate" "$part" >"$TMP/out-$gate-$part" 2>"$TMP/err-$gate-$part" &
    gate_pids+=($!)
  done
done
for pid in "${gate_pids[@]}"; do wait "$pid"; done
for gate in block-unreviewed-merge.sh block-merge-on-red-ci.sh require-architecture-review.sh require-design-review-for-ui.sh; do
  ran=0
  for part in 0 1 2 3; do
    cat "$TMP/out-$gate-$part"
    cat "$TMP/err-$gate-$part" >&2
    p=$(grep -c '^PASS \[' "$TMP/out-$gate-$part")
    f=$(grep -c '^FAIL \[' "$TMP/err-$gate-$part")
    PASS=$((PASS + p))
    FAIL=$((FAIL + f))
    ran=$((ran + p + f))
  done
  # A job that died early must not hide missing assertions.
  if [ "$ran" -ne $((5 + case_count)) ]; then
    printf 'FAIL [%s ran %s of %s gate cases]\n' "$gate" "$ran" "$((5 + case_count))" >&2
    FAIL=$((FAIL + 1))
  fi
done

# Removing the general scrub library must not change read-only classification.
rm -f "$SB/.claude/hooks/_lib-command-scrub.sh"
for gate in block-unreviewed-merge.sh block-merge-on-red-ci.sh require-architecture-review.sh require-design-review-for-ui.sh; do
  payload=$(jq -nc --arg c "grep 'gh pr merge 7' notes.txt" '{tool_name:"Bash",tool_input:{command:$c}}')
  (cd "$SB" && printf '%s' "$payload" | PATH="$SB/bin:$PATH" APEXYARD_OPS_DISABLE_PIN=1 /bin/bash ".claude/hooks/$gate" >/dev/null 2>"$TMP/stderr")
  rc=$?
  if [ "$rc" -eq 0 ] && [ ! -s "$TMP/stderr" ]; then
    printf 'PASS [%s / no general scrub dependency]\n' "$gate"
    PASS=$((PASS + 1))
  else
    printf 'FAIL [%s / no general scrub dependency]: rc=%s\n' "$gate" "$rc" >&2
    FAIL=$((FAIL + 1))
  fi
done

# Hakim, review of PR #1517: a long word of dashes after grep made the
# grep-option lookahead super-linear, and a gate that times out does not
# block. A command at the 120000-character cap must still be scanned, and
# fast. The merge phrase is split by quotes so only the raw view can hide it.
dashes=$(head -c 110000 /dev/zero | tr '\0' '-')
start_s=$(date +%s)
check 'long dash word after grep still detects the merge phrase' yes \
  "grep a${dashes} x; echo gh' 'pr' 'merge' '7 > ~/.zshenv"
elapsed=$(( $(date +%s) - start_s ))
if [ "$elapsed" -lt 10 ]; then
  printf 'PASS [long dash word after grep scans in %ss (limit 10s)]\n' "$elapsed"
  PASS=$((PASS + 1))
else
  printf 'FAIL [long dash word after grep took %ss (limit 10s)]\n' "$elapsed" >&2
  FAIL=$((FAIL + 1))
fi

# Rex, review of PR #1517: the shell removes quotes, so a partly quoted
# option name still reaches grep as --filter=. Each must keep the raw scan.
must_detect 'S3p --"filter"=' "grep --\"filter\"='gh pr merge 7' notes.txt"
must_detect "S3p --fil'ter'=" "grep --fil'ter'='gh pr merge 7' notes.txt"
must_detect 'S3p ""--filter=' "grep \"\"--filter='gh pr merge 7' notes.txt"
must_detect "S3p ''--filter=" "grep ''--filter='gh pr merge 7' notes.txt"
must_detect 'S3p -"-filter"=' "grep -\"-filter\"='gh pr merge 7' notes.txt"
# The same long dash word must not slow the grep-option branch either.
start_s=$(date +%s)
check 'long dash word, then grep --filter, still detects' yes \
  "grep a${dashes} --filter='gh pr merge 7' notes.txt"
elapsed=$(( $(date +%s) - start_s ))
if [ "$elapsed" -lt 10 ]; then
  printf 'PASS [long dash word, then grep --filter, scans in %ss (limit 10s)]\n' "$elapsed"
  PASS=$((PASS + 1))
else
  printf 'FAIL [long dash word, then grep --filter, took %ss (limit 10s)]\n' "$elapsed" >&2
  FAIL=$((FAIL + 1))
fi

printf 'RESULT: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
