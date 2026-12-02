#!/bin/bash

# Scans staged files for hardcoded secrets before git commit.
# Blocks the commit if potential secrets are detected in the diff.

# Run one target check. The visitor isolates each call in a subshell.
_git_gate_body() {
INPUT="$_GIT_GATE_INPUT"
COMMAND=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)
HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -r "$HOOK_DIR/_lib-git-global.sh" ]; then
  # shellcheck disable=SC1091
  . "$HOOK_DIR/_lib-git-global.sh"
fi

if [ -z "$COMMAND" ]; then
  . "$(dirname "$0")/_lib-fail-closed-json.sh"
  _secrets_pat='git[[:space:]]+commit'
  if command -v git_subcommand_payload_pattern >/dev/null 2>&1; then
    _secrets_pat="$(git_subcommand_payload_pattern commit)"
  fi
  if raw_payload_command_matches "$INPUT" "$_secrets_pat"; then
    echo "BLOCKED: secrets hook cannot parse this commit command. Restore jq and retry so staged content can be scanned." >&2
    exit 2
  fi
  exit 0
fi

# Only check on git commit. Global options such as -C and -c sit between
# git and commit (#1731).
if command -v command_has_git_subcommand >/dev/null 2>&1; then
  command_has_git_subcommand "$COMMAND" commit || exit 0
elif ! echo "$COMMAND" | grep -qE '\bgit\s+commit\b'; then
  exit 0
fi

PAYLOAD_CWD=$(printf '%s' "$INPUT" | jq -r '.cwd // .tool_input.cwd // empty' 2>/dev/null || true)
if command -v git_prepare_invocation >/dev/null 2>&1; then
  git_prepare_invocation "$COMMAND" commit "$PAYLOAD_CWD"
fi

# Check staged files for secret patterns. macOS-compatible regex.
# -C selects the index git will commit, not the hook process directory.
_secrets_git() {
  if command -v git_target >/dev/null 2>&1; then
    git_target "$@"
  else
    git "$@"
  fi
}

# Keep the original matching and exclusion rules. Retain only diff row numbers.
SECRET_PATTERN="(api[_-]?key|api[_-]?secret|password|passwd|secret[_-]?key|access[_-]?token|private[_-]?key|client[_-]?secret)[[:space:]]*[:=][[:space:]]*[\"'][^\"']{8,}"

# Print the diff row number of each added secret-shaped row in a diff ($1).
# LC_ALL=C: BSD grep in a UTF-8 locale matches no line that holds a byte
# that is not valid UTF-8, and BSD cut stops at such a byte. Either would
# let the commit through. grep -a: GNU grep treats a diff with such a byte
# as binary and prints no row numbers. Return 2 when a grep fails (exit
# status above 1), so the caller blocks instead of reading "no match".
_secrets_rows() {
  local _m _rc
  _m=$(printf '%s\n' "$1" | LC_ALL=C grep -naiE "$SECRET_PATTERN")
  _rc=$?
  [ "$_rc" -le 1 ] || return 2
  _m=$(printf '%s\n' "$_m" | LC_ALL=C grep -av '^[0-9][0-9]*:-')
  _rc=$?
  [ "$_rc" -le 1 ] || return 2
  printf '%s\n' "$_m" | LC_ALL=C cut -d: -f1
}

# Map diff rows ($2) to new-file locations in a diff ($1) without printing
# source content. A "+++ " row is a file header only before the file's first
# hunk; inside a hunk it is an added line that starts with "++ ". Inside a
# hunk (after "@@ " and before the next "diff --git "), an empty row counts as
# a context row, just like a space-prefixed row, so diff.suppressBlankEmpty
# with GIT_DIFF_OPTS or inter-hunk context cannot shift line numbers. LC_ALL=C
# and the stderr redirect stop awk from echoing row text in an encoding error.
_secrets_locations() {
  printf '%s\n' "$1" | LC_ALL=C awk -v rows="$(printf '%s\n' "$2" | tr '\n' ',')" '
    BEGIN { split(rows, selected, ","); for (i in selected) wanted[selected[i]] = 1; header = 1 }
    /^diff --git / { file = "(diff header)"; line = 0; header = 1 }
    header && /^\+\+\+ / { file = substr($0, 5); sub(/\t$/, "", file); sub(/^b\//, "", file); next }
    /^@@ / {
      header = 0
      range = $3
      sub(/^\+/, "", range)
      sub(/,.*/, "", range)
      line = range + 0
      next
    }
    header { next }
    wanted[NR] { printf "%s:%d: hardcoded-secret-assignment\n", file, line }
    /^\+/ { line++ }
    /^ / { line++ }
    /^$/ { line++ }
  ' 2>/dev/null
}

# Print the staged diff against a commit ($1, or HEAD when empty) for the scan.
# --text and the T (type change) filter show every staged text line, also
# where the other side holds the path as a binary file, a symlink or a
# submodule. Without them git prints "Binary files differ" or drops the path,
# and a typed secret is not seen (#2169). The user's git config must not
# change the rows: --no-ext-diff, --no-textconv and --no-color keep the plain
# patch format, and -M sets rename detection without copy detection. With
# diff.renames=copies, an exact copy of a file would show no added rows.
# --no-relative scans the whole index when diff.relative is set and the
# commit runs from a subdirectory. The prefixes pin the "+++ b/" header that
# _secrets_locations reads, whatever diff.noprefix or diff.mnemonicPrefix say.
# --inter-hunk-context=0 keeps -U0 free of context rows when
# diff.interHunkContext is set. _secrets_locations also counts empty hunk
# rows as context for cases where context rows still appear (such as
# GIT_DIFF_OPTS with diff.suppressBlankEmpty=true).
# The brace group silences the shell's warning about NUL bytes from a binary
# file. Git's own exit code still reaches the caller.
_secrets_diff() {
  local _out
  { _out=$(_secrets_git diff --cached --no-ext-diff --no-textconv --no-color ${_secrets_no_relative:+"$_secrets_no_relative"} --src-prefix=a/ --dst-prefix=b/ -M --text --diff-filter=ACMRT -U0 --inter-hunk-context=0 ${1:+"$1"} -- 2>/dev/null); } 2>/dev/null || return 1
  printf '%s\n' "$_out"
}

# git 2.28 added both diff.relative and --no-relative. Older git rejects the
# flag (exit 129), and it also has no diff.relative to override. Drop the flag
# only when "git version" reads as older than 2.28. A version that does not
# parse keeps the flag, so the scan fails closed. "-c diff.relative=false" is
# not used: git_target adds its safety flags only when "diff" comes first.
_secrets_no_relative="--no-relative"
_secrets_version=$(git version 2>/dev/null) || _secrets_version=""
if [[ "$_secrets_version" =~ ^git\ version\ ([0-9]+)\.([0-9]+) ]]; then
  if [ "${BASH_REMATCH[1]}" -lt 2 ] || { [ "${BASH_REMATCH[1]}" -eq 2 ] && [ "${BASH_REMATCH[2]}" -lt 28 ]; }; then
    _secrets_no_relative=""
  fi
fi

_secrets_scan_failed() {
  cat >&2 <<'MSG'
BLOCKED: secrets hook could not scan the staged changes (git diff --cached
or the match on its output failed), so the commit cannot be checked for
secrets. Fix the repository state and retry.

If this command also creates the repository (for example, git init in the
same command), run git init in a separate call first, then commit.
MSG
  exit 2
}

# A failed scan must not let the commit through unscanned (#2169).
STAGED_DIFF=$(_secrets_diff "") || _secrets_scan_failed
SECRETS_FOUND=$(_secrets_rows "$STAGED_DIFF") || _secrets_scan_failed
SECRET_LOCATIONS=""
if [ -n "$SECRETS_FOUND" ]; then
  SECRET_LOCATIONS=$(_secrets_locations "$STAGED_DIFF" "$SECRETS_FOUND") || _secrets_scan_failed
fi

# A merge commit (#2169): a line that the merge brings in from another parent
# is not added by this commit. Keep only the locations added against HEAD and
# against every MERGE_HEAD parent. The staged index is the new side of each of
# these diffs, so one file:line location names the same staged line in all of
# them. A parent counts only when it is a commit that a remote-tracking ref
# already contains: its lines are already on the remote, so this merge cannot
# newly leak them. A commit made or named by hand is not trusted. Any doubt
# about MERGE_HEAD keeps the HEAD-only result, so the check fails closed.
# Decision record: docs/agdr/AgDR-0329-merge-parent-trust-in-secrets-gate.md.
if [ -n "$SECRETS_FOUND" ]; then
  _secrets_gd=$(_secrets_git rev-parse --absolute-git-dir 2>/dev/null) || _secrets_gd=""
  _secrets_mh="$_secrets_gd/MERGE_HEAD"
  if [ -n "$_secrets_gd" ] && [ -f "$_secrets_mh" ] && [ ! -L "$_secrets_mh" ] && [ -r "$_secrets_mh" ]; then
    _secrets_parents=$(cat "$_secrets_mh" 2>/dev/null) || _secrets_parents=""
    _secrets_ok=1
    [ -n "$_secrets_parents" ] || _secrets_ok=0
    # Every matched row must have a location. Otherwise a row could drop out
    # of the comparison without being judged.
    _secrets_nrows=$(printf '%s\n' "$SECRETS_FOUND" | LC_ALL=C sed '/^$/d' | wc -l)
    _secrets_nlocs=$(printf '%s\n' "$SECRET_LOCATIONS" | LC_ALL=C sed '/^$/d' | wc -l)
    [ "$_secrets_nrows" -eq "$_secrets_nlocs" ] || _secrets_ok=0
    _secrets_kept="$SECRET_LOCATIONS"
    while IFS= read -r _secrets_p; do
      [ "$_secrets_ok" = 1 ] || break
      if ! printf '%s' "$_secrets_p" | grep -qE '^[0-9a-f]{40}([0-9a-f]{24})?$'; then
        _secrets_ok=0
        break
      fi
      if ! _secrets_git rev-parse -q --verify "${_secrets_p}^{commit}" >/dev/null 2>&1; then
        _secrets_ok=0
        break
      fi
      _secrets_remote=$(_secrets_git for-each-ref --count=1 --contains "$_secrets_p" --format='%(refname)' refs/remotes 2>/dev/null) || _secrets_remote=""
      if [ -z "$_secrets_remote" ]; then
        _secrets_ok=0
        break
      fi
      _secrets_pdiff=$(_secrets_diff "$_secrets_p") || { _secrets_ok=0; break; }
      _secrets_prows=$(_secrets_rows "$_secrets_pdiff") || { _secrets_ok=0; break; }
      if [ -z "$_secrets_prows" ]; then
        _secrets_kept=""
      else
        # A failed helper must not empty the kept set. Each parent row needs
        # a location, and grep exit 1 (no line kept) is the only other
        # result that is not an error.
        _secrets_plocs=$(_secrets_locations "$_secrets_pdiff" "$_secrets_prows") || { _secrets_ok=0; break; }
        _secrets_nprows=$(printf '%s\n' "$_secrets_prows" | LC_ALL=C sed '/^$/d' | wc -l)
        _secrets_nplocs=$(printf '%s\n' "$_secrets_plocs" | LC_ALL=C sed '/^$/d' | wc -l)
        [ "$_secrets_nprows" -eq "$_secrets_nplocs" ] || { _secrets_ok=0; break; }
        _secrets_kept=$(printf '%s\n' "$_secrets_kept" | LC_ALL=C grep -Fx -f <(printf '%s\n' "$_secrets_plocs"))
        [ "$?" -le 1 ] || { _secrets_ok=0; break; }
      fi
    done <<< "$_secrets_parents"
    if [ "$_secrets_ok" = 1 ]; then
      # Clear the match only when the kept list was read without an error.
      if SECRET_LOCATIONS=$(printf '%s\n' "$_secrets_kept" | LC_ALL=C sed '/^$/d'); then
        [ -n "$SECRET_LOCATIONS" ] || SECRETS_FOUND=""
      fi
    fi
  fi
fi

if [ -n "$SECRETS_FOUND" ]; then
  SECRET_LOCATIONS=$(printf '%s\n' "$SECRET_LOCATIONS" | LC_ALL=C sed '/^$/d' | head -5)
  cat >&2 <<MSG
BLOCKED: Potential hardcoded secrets detected in staged files.

Matches (max 5 shown):
$SECRET_LOCATIONS

Open each file at the listed line to inspect the match.

ApexYard's no-hardcoded-secrets rule (.claude/rules/git-conventions.md
§ "No Hardcoded Secrets"). Secrets in commits are forever — even after
removal the value lives in the reflog and on any clone that's been
fetched.

To unblock:
  1. Move each secret value into an environment variable, read it via
     process.env / os.environ / etc. in code, and add the var name to
     your .env.example or equivalent (a placeholder, NOT the real value)
  2. Add the real .env to .gitignore if it isn't already
  3. Unstage the file: git restore --staged <file>
  4. Edit the file to use the env var, then re-stage: git add <file>
  5. Retry the commit

If the match is a false positive (e.g. a test fixture, a literal in a
markdown code block, or a public-by-design API key constant):
  - Refactor so the value isn't on a line matching the secret-pattern
    regex (rename the variable, or move to a fixtures file), OR
  - Add a one-line comment above the line explaining why it's safe and
    retry. The hook only matches actual secret-shape lines; comments
    don't trip it.

Pattern source: .claude/hooks/check-secrets.sh (the regex is
intentionally noisy on the false-positive side — secret leaks are
worse than extra friction).
MSG
  exit 2
fi

exit 0

}

_GIT_GATE_INPUT=$(cat)
_GIT_GATE_LIB="$(cd "$(dirname "$0")" && pwd)/_lib-git-global.sh"
if [ -r "$_GIT_GATE_LIB" ]; then
  # shellcheck disable=SC1090
  . "$_GIT_GATE_LIB"
fi
if command -v git_visit_invocations >/dev/null 2>&1; then
  git_visit_invocations _git_gate_body block "$_GIT_GATE_INPUT" commit
  exit $?
fi
_git_gate_body
