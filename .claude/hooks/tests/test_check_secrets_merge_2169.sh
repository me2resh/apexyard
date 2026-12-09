#!/bin/bash
# Tests for me2resh/apexyard#2169: check-secrets.sh judges a merge commit by
# the lines it adds against HEAD and against every MERGE_HEAD parent, so a
# secret-shaped line that the merge only brings in from another parent does
# not block the commit. Any doubt about MERGE_HEAD keeps the HEAD-only check
# (fail closed). A failed staged scan blocks the commit.
#
# The hook reports only the file and line of a match (#2009). Each blocked
# case also asserts the expected location and that the value is not printed.

set -u
# Isolate from live Claude Code session pin/cache (me2resh/apexyard#1549).
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
HOOK="${CHECK_SECRETS_TEST_HOOK:-$ROOT/.claude/hooks/check-secrets.sh}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s: %s\n' "$1" "$2"; }

# The secret shape is split so this file itself never matches the hook regex.
key=pass
key="${key}word"
line() { printf '%s = "%s"\n' "$key" "$1"; }

run_hook() { # <repo> -> exit code of the hook for "git -C <repo> commit -m x"
  jq -cn --arg r "$1" '{tool_input:{command:("git -C " + $r + " commit -m x")}, cwd:$r}' \
    | bash "$HOOK" >/dev/null 2>"$tmp/stderr"
}

# expect <id> <want-exit> <repo> [<location-or-text-in-stderr>...]
# Every value written with line() in this suite contains "-value-"; a blocked
# case must never print it.
expect() {
  local id="$1" want="$2" repo="$3" got needle
  shift 3
  run_hook "$repo"
  got=$?
  if [ "$got" != "$want" ]; then
    bad "$id" "want exit $want, got $got: $(head -2 "$tmp/stderr")"
    return
  fi
  for needle in "$@"; do
    if ! grep -qF -- "$needle" "$tmp/stderr"; then
      bad "$id" "stderr lacks: $needle (first match row: $(grep -m1 -F hardcoded-secret "$tmp/stderr"))"
      return
    fi
  done
  if grep -qF -- '-value-' "$tmp/stderr"; then
    bad "$id" "stderr prints a secret value"
    return
  fi
  ok "$id"
}

new_repo() { # <dir>: main has one commit; feature branches off it
  git init -q -b main "$1"
  git -C "$1" config user.name Test
  git -C "$1" config user.email test@example.invalid
  printf 'base\n' > "$1/readme"
  git -C "$1" add readme
  git -C "$1" commit -q -m base
  git -C "$1" branch feature
}

# A main gains a fixture secret line; merging main into feature brings it in.
setup_merge() { # <dir> [local]
  new_repo "$1"
  line fixture-value-only > "$1/fixture"
  git -C "$1" add fixture
  git -C "$1" commit -q -m "add fixture"
  # main is already on the remote, as after a fetch. Pass "local" to skip.
  [ "${2:-}" = local ] || git -C "$1" update-ref refs/remotes/origin/main main
  git -C "$1" checkout -q feature
  printf 'feature work\n' > "$1/feature.txt"
  git -C "$1" add feature.txt
  git -C "$1" commit -q -m "feature work"
  git -C "$1" merge -q --no-ff --no-commit main >/dev/null 2>&1
}

LOC_FIXTURE='fixture:1: hardcoded-secret-assignment'
LOC_NEW='new-secret:1: hardcoded-secret-assignment'

# M1: a merge that only brings in the other parent's line is allowed.
setup_merge "$tmp/m1"
[ -f "$tmp/m1/.git/MERGE_HEAD" ] || bad "M1 setup" "no MERGE_HEAD"
expect "M1 merge that only brings in a secret-shaped line from the other parent is allowed" 0 "$tmp/m1"

# M2: a secret-shaped line typed during the merge is still blocked, and only
# that line is reported.
setup_merge "$tmp/m2"
line typed-during-merge-value-x > "$tmp/m2/new-secret"
git -C "$tmp/m2" add new-secret
expect "M2 secret-shaped line added while resolving the merge is blocked" 2 "$tmp/m2" "$LOC_NEW"
if grep -qF "$LOC_FIXTURE" "$tmp/stderr"; then
  bad "M2 report" "names the line brought in from the other parent"
else
  ok "M2 report names only the line added during the merge"
fi

# M3: a line changed during the merge in a file from the other parent is blocked.
setup_merge "$tmp/m3"
line edited-during-merge-value-x > "$tmp/m3/fixture"
git -C "$tmp/m3" add fixture
expect "M3 secret-shaped line edited during the merge is blocked" 2 "$tmp/m3" "$LOC_FIXTURE"

# M4: a MERGE_HEAD with malformed content fails closed to the HEAD-only check.
setup_merge "$tmp/m4"
printf 'not-a-sha\n' > "$tmp/m4/.git/MERGE_HEAD"
expect "M4 MERGE_HEAD with malformed content fails closed" 2 "$tmp/m4" "$LOC_FIXTURE"

# M5: an empty MERGE_HEAD fails closed.
setup_merge "$tmp/m5"
: > "$tmp/m5/.git/MERGE_HEAD"
expect "M5 empty MERGE_HEAD fails closed" 2 "$tmp/m5" "$LOC_FIXTURE"

# M6: a symlinked MERGE_HEAD fails closed.
setup_merge "$tmp/m6"
mv "$tmp/m6/.git/MERGE_HEAD" "$tmp/m6/real-merge-head"
ln -s "$tmp/m6/real-merge-head" "$tmp/m6/.git/MERGE_HEAD"
expect "M6 symlinked MERGE_HEAD fails closed" 2 "$tmp/m6" "$LOC_FIXTURE"

# M7: a MERGE_HEAD that names a missing commit fails closed.
setup_merge "$tmp/m7"
printf '%s\n' 0123456789abcdef0123456789abcdef01234567 > "$tmp/m7/.git/MERGE_HEAD"
expect "M7 MERGE_HEAD naming a missing commit fails closed" 2 "$tmp/m7" "$LOC_FIXTURE"

# M8: a merge of a parent that no remote-tracking ref contains keeps the strict check.
setup_merge "$tmp/m8" local
expect "M8 merge of a parent that is not on any remote keeps the HEAD-only check" 2 "$tmp/m8" "$LOC_FIXTURE"

# M9: a hand-made commit that holds a new staged secret, named in MERGE_HEAD, is blocked.
setup_merge "$tmp/m9"
line hidden-by-hand-made-parent-value-x > "$tmp/m9/new-secret"
git -C "$tmp/m9" add new-secret
m9_tree=$(git -C "$tmp/m9" write-tree)
m9_commit=$(git -C "$tmp/m9" commit-tree "$m9_tree" -p HEAD -m forged)
printf '%s\n' "$m9_commit" > "$tmp/m9/.git/MERGE_HEAD"
expect "M9 hand-made parent commit named in MERGE_HEAD does not hide a new secret" 2 "$tmp/m9" "$LOC_NEW"

# M10: a MERGE_HEAD that names a tree, not a commit, fails closed.
setup_merge "$tmp/m10"
git -C "$tmp/m10" write-tree > "$tmp/m10/.git/MERGE_HEAD"
expect "M10 MERGE_HEAD naming a tree fails closed" 2 "$tmp/m10" "$LOC_FIXTURE"

# M11: an octopus merge of two remote parents brings in a line from each; allowed.
new_repo "$tmp/m11"
git -C "$tmp/m11" branch other
line main-fixture-value-x > "$tmp/m11/fixture-main"
git -C "$tmp/m11" add fixture-main
git -C "$tmp/m11" commit -q -m "main fixture"
git -C "$tmp/m11" update-ref refs/remotes/origin/main main
git -C "$tmp/m11" checkout -q other
line other-fixture-value-x > "$tmp/m11/fixture-other"
git -C "$tmp/m11" add fixture-other
git -C "$tmp/m11" commit -q -m "other fixture"
git -C "$tmp/m11" update-ref refs/remotes/origin/other other
git -C "$tmp/m11" checkout -q feature
git -C "$tmp/m11" merge -q --no-ff --no-commit main other >/dev/null 2>&1
[ "$(wc -l < "$tmp/m11/.git/MERGE_HEAD" | tr -d ' ')" = 2 ] || bad "M11 setup" "MERGE_HEAD does not hold two parents"
expect "M11 octopus merge that only brings in each remote parent's line is allowed" 0 "$tmp/m11"

# M12: the other parent's exact line, copied into a new file during the merge,
# is blocked at the new file. The comparison is by location, not by content.
setup_merge "$tmp/m12"
cp "$tmp/m12/fixture" "$tmp/m12/copied"
git -C "$tmp/m12" add copied
expect "M12 the other parent's line copied into a new file during the merge is blocked" 2 "$tmp/m12" \
  'copied:1: hardcoded-secret-assignment'
if grep -qF "$LOC_FIXTURE" "$tmp/stderr"; then
  bad "M12 report" "names the line brought in from the other parent"
else
  ok "M12 report names only the copied line"
fi

# M13-M15: the remote parent holds the path "cfg" as a symlink, a binary file
# or a submodule, and a secret-shaped line is typed into "cfg" during the
# merge. The line is added against that parent too, so the commit is blocked.
# A parent diff that hides a type change or a binary file must not drop it.
add_parent_path() { # <dir> <symlink|binary|submodule>: main gets "cfg" of that kind
  case "$2" in
    symlink) ln -s readme "$1/cfg"; git -C "$1" add cfg ;;
    binary) printf 'bin\000ary\n' > "$1/cfg"; git -C "$1" add cfg ;;
    submodule)
      git -C "$1" update-index --add --cacheinfo "160000,$(git -C "$1" rev-parse HEAD),cfg" ;;
  esac
  git -C "$1" commit -q -m "add cfg as $2"
}
merge_typed_over_parent_path() { # <dir> <kind>
  new_repo "$1"
  add_parent_path "$1" "$2"
  git -C "$1" update-ref refs/remotes/origin/main main
  git -C "$1" checkout -q feature
  printf 'feature work\n' > "$1/feature.txt"
  git -C "$1" add feature.txt
  git -C "$1" commit -q -m "feature work"
  git -C "$1" merge -q --no-ff --no-commit main >/dev/null 2>&1
  git -C "$1" rm -q --cached cfg
  rm -rf "${1:?}/cfg"
  line "typed-over-$2-value-x" > "$1/cfg"
  git -C "$1" add cfg
}
LOC_CFG='cfg:1: hardcoded-secret-assignment'
merge_typed_over_parent_path "$tmp/m13" symlink
expect "M13 secret-shaped line typed over the remote parent's symlink is blocked" 2 "$tmp/m13" "$LOC_CFG"
merge_typed_over_parent_path "$tmp/m14" binary
expect "M14 secret-shaped line typed over the remote parent's binary file is blocked" 2 "$tmp/m14" "$LOC_CFG"
merge_typed_over_parent_path "$tmp/m15" submodule
expect "M15 secret-shaped line typed over the remote parent's submodule is blocked" 2 "$tmp/m15" "$LOC_CFG"

# S1: when the staged scan itself fails, the hook blocks instead of passing.
new_repo "$tmp/s1"
line scan-failure-value-x > "$tmp/s1/conf"
git -C "$tmp/s1" add conf
printf 'not an index' > "$tmp/s1/.git/index"
expect "S1 a failed staged scan blocks the commit" 2 "$tmp/s1" \
  "could not scan the staged changes" "run git init in a separate call first"

# S2: a target that is not yet a repository fails the scan and blocks too.
mkdir "$tmp/s2"
expect "S2 a commit in a directory that is not a repository blocks" 2 "$tmp/s2" \
  "run git init in a separate call first"

# O1/O2: ordinary commits (no MERGE_HEAD) behave as before.
new_repo "$tmp/o1"
line ordinary-commit-value-x > "$tmp/o1/conf"
git -C "$tmp/o1" add conf
expect "O1 ordinary commit with a new secret-shaped line is blocked" 2 "$tmp/o1" \
  'conf:1: hardcoded-secret-assignment'
new_repo "$tmp/o2"
printf 'plain text\n' > "$tmp/o2/notes"
git -C "$tmp/o2" add notes
expect "O2 ordinary commit with no secret-shaped line is allowed" 0 "$tmp/o2"

# O3/O4: HEAD holds the path as a symlink or a binary file, and an ordinary
# commit replaces it with a secret-shaped line. The staged scan must show it.
ordinary_typed_over_path() { # <dir> <symlink|binary>
  new_repo "$1"
  add_parent_path "$1" "$2"
  rm -f "$1/cfg"
  line "typed-over-head-$2-value-x" > "$1/cfg"
  git -C "$1" add cfg
}
ordinary_typed_over_path "$tmp/o3" symlink
expect "O3 ordinary commit that types a secret-shaped line over a symlink is blocked" 2 "$tmp/o3" "$LOC_CFG"
ordinary_typed_over_path "$tmp/o4" binary
expect "O4 ordinary commit that types a secret-shaped line over a binary file is blocked" 2 "$tmp/o4" "$LOC_CFG"

# O5: a new binary file with no secret-shaped line is allowed, and the hook
# prints nothing (no shell warning about NUL bytes in the scanned diff).
new_repo "$tmp/o5"
printf 'bin\000ary\000data\n' > "$tmp/o5/image.bin"
git -C "$tmp/o5" add image.bin
expect "O5 ordinary commit of a binary file with no secret-shaped line is allowed" 0 "$tmp/o5"
if [ -s "$tmp/stderr" ]; then
  bad "O5 stderr" "the hook printed output: $(head -1 "$tmp/stderr")"
else
  ok "O5 the hook prints nothing for a binary file"
fi

# W1: the merge case works in a linked worktree (MERGE_HEAD is per worktree).
new_repo "$tmp/w1"
line fixture-value-only > "$tmp/w1/fixture"
git -C "$tmp/w1" add fixture
git -C "$tmp/w1" commit -q -m "add fixture"
git -C "$tmp/w1" update-ref refs/remotes/origin/main main
git -C "$tmp/w1" worktree add -q "$tmp/w1-wt" feature
printf 'feature work\n' > "$tmp/w1-wt/feature.txt"
git -C "$tmp/w1-wt" add feature.txt
git -C "$tmp/w1-wt" commit -q -m "feature work"
git -C "$tmp/w1-wt" merge -q --no-ff --no-commit main >/dev/null 2>&1
[ -f "$tmp/w1/.git/worktrees/w1-wt/MERGE_HEAD" ] || bad "W1 setup" "no per-worktree MERGE_HEAD"
expect "W1 merge in a linked worktree that only brings in the other parent's line is allowed" 0 "$tmp/w1-wt"

# L1-L4: a secret-shaped line that holds a byte that is not valid UTF-8 is
# blocked under a UTF-8 locale. Some grep builds match no such line in a
# UTF-8 locale, so the hook must match bytes (LC_ALL=C).
ff=$(printf '\377')
new_repo "$tmp/l1"
printf 'x%s %s = "%s"\n' "$ff" "$key" "byte-before-key-value-x" > "$tmp/l1/conf"
git -C "$tmp/l1" add conf
LC_ALL=en_US.UTF-8 expect "L1 ordinary commit, non-UTF-8 byte before the key, is blocked" 2 "$tmp/l1" \
  'conf:1: hardcoded-secret-assignment'
new_repo "$tmp/l2"
line "by${ff}inside-value-x" > "$tmp/l2/conf"
git -C "$tmp/l2" add conf
LC_ALL=en_US.UTF-8 expect "L2 ordinary commit, non-UTF-8 byte inside the value, is blocked" 2 "$tmp/l2" \
  'conf:1: hardcoded-secret-assignment'
setup_merge "$tmp/l3"
printf 'x%s %s = "%s"\n' "$ff" "$key" "merge-byte-before-key-value-x" > "$tmp/l3/new-secret"
git -C "$tmp/l3" add new-secret
LC_ALL=en_US.UTF-8 expect "L3 merge, non-UTF-8 byte before the key of a typed line, is blocked" 2 "$tmp/l3" "$LOC_NEW"
setup_merge "$tmp/l4"
line "mb${ff}inside-value-x" > "$tmp/l4/new-secret"
git -C "$tmp/l4" add new-secret
LC_ALL=en_US.UTF-8 expect "L4 merge, non-UTF-8 byte inside the value of a typed line, is blocked" 2 "$tmp/l4" "$LOC_NEW"

# F1-F3: a helper that fails during the scan blocks the commit. A PATH shim
# makes one tool fail. The shim matches one argument of one call only and
# runs the real tool for every other call.
make_shim() { # <dir> <tool> <argument-to-fail-on> <exit-code> [<fail-from-call-n>]
  local real
  real=$(command -v "$2")
  mkdir -p "$1"
  cat > "$1/$2" <<SHIM
#!/bin/bash
case " \$* " in
  *" $3"*)
    n=\$(cat "$1/count" 2>/dev/null || echo 0)
    n=\$((n + 1))
    echo "\$n" > "$1/count"
    [ "\$n" -lt "${5:-1}" ] || exit $4 ;;
esac
exec "$real" "\$@"
SHIM
  chmod +x "$1/$2"
}
# F1: the location map fails for the parent diff (second call), not for HEAD.
make_shim "$tmp/shim-f1" awk 'rows=' 1 2
setup_merge "$tmp/f1"
line awk-failure-value-x > "$tmp/f1/new-secret"
git -C "$tmp/f1" add new-secret
# The HEAD-only fallback also reports the fixture line. A normal merge result
# (M2) reports only the typed line, so LOC_FIXTURE shows the fallback ran.
shim_fired() { # <id> <shim dir> <minimum matching calls>
  local n
  n=$(cat "$2/count" 2>/dev/null || echo 0)
  if [ "$n" -ge "$3" ]; then
    ok "$1"
  else
    bad "$1" "the shim matched $n calls, want at least $3"
  fi
}
PATH="$tmp/shim-f1:$PATH" expect "F1 a failed location map for a merge parent blocks a typed secret" 2 "$tmp/f1" \
  "$LOC_NEW" "$LOC_FIXTURE"
shim_fired "F1 shim failed the parent location map" "$tmp/shim-f1" 2
# F2: the comparison of locations fails with a grep error.
make_shim "$tmp/shim-f2" grep '-Fx ' 2
setup_merge "$tmp/f2"
line compare-failure-value-x > "$tmp/f2/new-secret"
git -C "$tmp/f2" add new-secret
PATH="$tmp/shim-f2:$PATH" expect "F2 a failed location comparison blocks a typed secret" 2 "$tmp/f2" \
  "$LOC_NEW" "$LOC_FIXTURE"
shim_fired "F2 shim failed the location comparison" "$tmp/shim-f2" 1
# F3: the match on the staged diff fails with a grep error.
make_shim "$tmp/shim-f3" grep '-naiE ' 2
new_repo "$tmp/f3"
line match-failure-value-x > "$tmp/f3/conf"
git -C "$tmp/f3" add conf
PATH="$tmp/shim-f3:$PATH" expect "F3 a failed match on the staged diff blocks the commit" 2 "$tmp/f3" \
  "could not scan the staged changes"
shim_fired "F3 shim failed the match" "$tmp/shim-f3" 1
# F4: the location map fails for the HEAD diff of an ordinary commit.
make_shim "$tmp/shim-f4" awk 'rows=' 1
new_repo "$tmp/f4"
line head-map-failure-value-x > "$tmp/f4/conf"
git -C "$tmp/f4" add conf
PATH="$tmp/shim-f4:$PATH" expect "F4 a failed location map for HEAD blocks with the scan-failed message" 2 "$tmp/f4" \
  "could not scan the staged changes"
shim_fired "F4 shim failed the HEAD location map" "$tmp/shim-f4" 1

# G1/G2: git older than 2.28 rejects --no-relative with exit 129. A git
# wrapper reports version 2.25.1 and rejects the flag. The hook must not pass
# the flag, so an ordinary commit works and a secret still blocks.
real_git=$(command -v git)
mkdir -p "$tmp/shim-git"
cat > "$tmp/shim-git/git" <<SHIM
#!/bin/bash
for a in "\$@"; do
  if [ "\$a" = --no-relative ]; then
    echo "error: unknown option \\\`no-relative'" >&2
    exit 129
  fi
done
if [ "\$*" = version ]; then
  echo "git version 2.25.1"
  exit 0
fi
exec "$real_git" "\$@"
SHIM
chmod +x "$tmp/shim-git/git"
new_repo "$tmp/g1"
printf 'plain text\n' > "$tmp/g1/notes"
git -C "$tmp/g1" add notes
PATH="$tmp/shim-git:$PATH" expect "G1 git 2.25 (no --no-relative): ordinary commit with no secret is allowed" 0 "$tmp/g1"
new_repo "$tmp/g2"
line old-git-value-x > "$tmp/g2/conf"
git -C "$tmp/g2" add conf
PATH="$tmp/shim-git:$PATH" expect "G2 git 2.25 (no --no-relative): a secret is still blocked" 2 "$tmp/g2" \
  'conf:1: hardcoded-secret-assignment'

# R1/R2: rename detection (-M). An unchanged rename of a fixture adds no
# line and is allowed. A rename that edits the secret line is blocked.
new_repo "$tmp/r1"
line rename-fixture-value-x > "$tmp/r1/old-name"
git -C "$tmp/r1" add old-name
git -C "$tmp/r1" commit -q -m "fixture"
git -C "$tmp/r1" mv old-name new-name
expect "R1 an unchanged rename of a file with a secret-shaped line is allowed" 0 "$tmp/r1"
new_repo "$tmp/r2"
{ printf 'one\ntwo\nthree\nfour\n'; line rename-before-value-x; } > "$tmp/r2/old-name"
git -C "$tmp/r2" add old-name
git -C "$tmp/r2" commit -q -m "fixture"
git -C "$tmp/r2" mv old-name new-name
{ printf 'one\ntwo\nthree\nfour\n'; line rename-after-value-x; } > "$tmp/r2/new-name"
git -C "$tmp/r2" add new-name
expect "R2 a rename that edits the secret-shaped line is blocked" 2 "$tmp/r2" \
  'new-name:5: hardcoded-secret-assignment'

# C1-C3: user git config does not hide the staged lines from the scan.
config_commit() { # <dir> <key> <value>
  new_repo "$1"
  git -C "$1" config "$2" "$3"
  line "config-$2-value-x" > "$1/conf"
  git -C "$1" add conf
}
printf '#!/bin/sh\nexit 0\n' > "$tmp/no-diff"
chmod +x "$tmp/no-diff"
config_commit "$tmp/c1" diff.external "$tmp/no-diff"
expect "C1 an external diff tool in the git config does not hide a secret" 2 "$tmp/c1" \
  'conf:1: hardcoded-secret-assignment'
config_commit "$tmp/c2" color.diff always
expect "C2 color.diff=always in the git config does not hide a secret" 2 "$tmp/c2" \
  'conf:1: hardcoded-secret-assignment'
# C3: with diff.renames=copies, an exact copy of a changed file shows as a
# copy with no added rows. The copy is a new location and must block. The
# changed line comes first, so no hunk header names the secret line.
new_repo "$tmp/c3"
{ printf 'other\n'; line copy-source-value-x; } > "$tmp/c3/src"
git -C "$tmp/c3" add src
git -C "$tmp/c3" commit -q -m "src"
cp "$tmp/c3/src" "$tmp/c3/dst"
{ printf 'changed\n'; line copy-source-value-x; } > "$tmp/c3/src"
git -C "$tmp/c3" add src dst
git -C "$tmp/c3" config diff.renames copies
expect "C3 diff.renames=copies in the git config does not hide a copied secret" 2 "$tmp/c3" \
  'dst:2: hardcoded-secret-assignment'
# C4: diff.relative=true and a commit from a subdirectory still scan the
# whole index, so a secret staged outside the subdirectory blocks.
config_commit "$tmp/c4" diff.relative true
mkdir "$tmp/c4/sub"
printf 'plain\n' > "$tmp/c4/sub/notes"
git -C "$tmp/c4" add sub/notes
expect "C4 diff.relative=true and a commit from a subdirectory do not hide a secret" 2 "$tmp/c4/sub" \
  'conf:1: hardcoded-secret-assignment'
# C5/C6: the diff prefix config does not change the reported location.
# With diff.noprefix, a file under a directory named "b" lost that directory.
new_repo "$tmp/c5"
git -C "$tmp/c5" config diff.noprefix true
mkdir "$tmp/c5/b"
line noprefix-value-x > "$tmp/c5/b/conf"
git -C "$tmp/c5" add b/conf
expect_line() { # <id> <exact report line>: run after expect on the same case
  if grep -qxF -- "$2" "$tmp/stderr"; then
    ok "$1"
  else
    bad "$1" "no report line equals: $2 (first match row: $(grep -m1 -F hardcoded-secret "$tmp/stderr"))"
  fi
}
expect "C5 diff.noprefix=true blocks the secret" 2 "$tmp/c5"
expect_line "C5 diff.noprefix=true keeps the reported location" 'b/conf:1: hardcoded-secret-assignment'
config_commit "$tmp/c6" diff.mnemonicPrefix true
expect "C6 diff.mnemonicPrefix=true blocks the secret" 2 "$tmp/c6"
expect_line "C6 diff.mnemonicPrefix=true keeps the reported location" 'conf:1: hardcoded-secret-assignment'
# C7: diff.suppressBlankEmpty=true with diff.interHunkContext>=1 merges nearby
# hunks and prints a blank context row as an empty line. Without
# --inter-hunk-context=0, the parent diff counts one line too low and drops a
# secret typed during the merge.
new_repo "$tmp/c7"
printf 'one\n\nthree\n' > "$tmp/c7/conf"
git -C "$tmp/c7" add conf
git -C "$tmp/c7" commit -q -m "add conf"
git -C "$tmp/c7" update-ref refs/remotes/origin/main main
git -C "$tmp/c7" checkout -q feature
printf 'feature work\n' > "$tmp/c7/feature.txt"
git -C "$tmp/c7" add feature.txt
git -C "$tmp/c7" commit -q -m "feature work"
git -C "$tmp/c7" merge -q --no-ff --no-commit main >/dev/null 2>&1
{ printf 'one-edited\n\n'; line interhunk-value-x; } > "$tmp/c7/conf"
git -C "$tmp/c7" add conf
git -C "$tmp/c7" config diff.suppressBlankEmpty true
git -C "$tmp/c7" config diff.interHunkContext 1
expect "C7 diff.suppressBlankEmpty and diff.interHunkContext do not hide a secret typed during a merge" 2 "$tmp/c7"
expect_line "C7 diff.suppressBlankEmpty and diff.interHunkContext keep the reported location" 'conf:3: hardcoded-secret-assignment'
# C8: GIT_DIFF_OPTS=-u1 with diff.suppressBlankEmpty=true adds context rows
# and prints a blank context row as an empty line. If _secrets_locations skips
# empty rows inside a hunk, the parent diff shifts line numbers and drops a
# secret typed during a merge.
new_repo "$tmp/c8"
printf 'one\n\nthree\n' > "$tmp/c8/conf"
git -C "$tmp/c8" add conf
git -C "$tmp/c8" commit -q -m "add conf"
git -C "$tmp/c8" update-ref refs/remotes/origin/main main
git -C "$tmp/c8" checkout -q feature
printf 'feature work\n' > "$tmp/c8/feature.txt"
git -C "$tmp/c8" add feature.txt
git -C "$tmp/c8" commit -q -m "feature work"
git -C "$tmp/c8" merge -q --no-ff --no-commit main >/dev/null 2>&1
{ printf 'one\n\n'; line gitdiffopts-value-x; } > "$tmp/c8/conf"
git -C "$tmp/c8" add conf
git -C "$tmp/c8" config diff.suppressBlankEmpty true
GIT_DIFF_OPTS=-u1 expect "C8 GIT_DIFF_OPTS=-u1 and diff.suppressBlankEmpty do not hide a secret typed during a merge" 2 "$tmp/c8"
expect_line "C8 GIT_DIFF_OPTS=-u1 and diff.suppressBlankEmpty keep the reported location" 'conf:3: hardcoded-secret-assignment'

# P1-P4: comments and file moves do not clear a match.
# The message must give a remedy that clears a fake fixture match.
new_repo "$tmp/p1"
{ printf '// Safe: fake test password.\n'; line comment-fixture-value-x; } > "$tmp/p1/conf"
git -C "$tmp/p1" add conf
expect "P1 a comment above a fake fixture does not clear the block" 2 "$tmp/p1" \
  'conf:2: hardcoded-secret-assignment'
if grep -qF 'Add a one-line comment above the line' "$tmp/stderr"; then
  bad "P1 message" "the message gives the comment remedy"
else
  ok "P1 message does not give the comment remedy"
fi
expect "P2 the message gives the fixture reference remedy" 2 "$tmp/p1" \
  'Use an unquoted reference on the assignment line.'
git -C "$tmp/p1" mv conf fixture
expect "P3 a file move does not clear the block" 2 "$tmp/p1" \
  'fixture:2: hardcoded-secret-assignment'
{
  printf 'fixture_value = "comment-fixture-value-x"\n'
  printf '%s = fixture_value\n' "$key"
} > "$tmp/p1/fixture"
git -C "$tmp/p1" add fixture
expect "P4 a separate fake value and an unquoted reference clear the block" 0 "$tmp/p1"

echo
echo "check-secrets merge (#2169): $pass passed, $fail failed"
[ "$fail" = 0 ]
