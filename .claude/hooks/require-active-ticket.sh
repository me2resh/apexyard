#!/bin/bash
# Blocks Edit/Write/MultiEdit on code paths when no active ticket is set.
# This enforces the ticket-first rule instead of relying on prose in
# CLAUDE.md, workflows/sdlc.md, or .claude/rules/workflow-gates.md.
#
# Active tickets are declared by the /start-ticket skill. Each working tree
# keeps its own marker in its git dir (docs/agdr/AgDR-0222):
#
#   <repo>/.git/apexyard-ticket                   ← main clone
#   <repo>/.git/worktrees/<id>/apexyard-ticket    ← linked worktree
#
# _lib-active-ticket.sh finds and validates that git dir. It runs no git
# process for that step. During the move, the old-layout markers under
# ops_root/.claude/session/ still work everywhere they worked before
# (AgDR-0222, Backward compatibility).
#
# Resolution for a given FILE_PATH:
#   1. Validate the tree that holds FILE_PATH and read its marker. If present
#      → exempt.
#   2. Otherwise run the old-layout resolution in _lib-active-ticket.sh: the
#      per-worktree, per-project and session-level files under
#      ops_root/.claude/session/. If one is present → exempt. A tree that
#      fails validation lands here too.
#   3. Otherwise, block with instructions.
#
# The one write into a .git directory that this gate allows is the marker
# itself and its temporary file (active_ticket_is_marker_target), and only
# when that path is missing or has a single link.
#
# Ops root is the apexyard fork root (has both onboarding.yaml and
# apexyard.projects.yaml at the top level). It's discovered by walking
# up from the nearest git toplevel; this handles the case where an agent
# worktree or a cloned managed project lives inside the ops tree and
# would otherwise report a nested git root.
#
# Exempt paths (meta / framework / docs — no ticket required):
#   - anything under .claude/
#   - any *.md file (READMEs, CLAUDE.md, rule docs, AgDRs)
#   - anything under docs/
#   - anything under projects/*/docs/ (per-project apexyard docs)
#
# Everything else (source code, config, infra) requires a ticket marker.
#
# Out-of-governance exemption (apexyard#883): a write TARGET entirely
# outside every governed tree (the ops fork AND every registered
# workspace/<project> clone) AND not inside ANY git repository at all is
# outside this gate's jurisdiction — home dotfiles (~/.zshrc), /etc-style
# machine config, /tmp scratch files. See the "Out-of-governance
# exemption" block below for the fail-closed resolution rules (symlinked
# targets and unresolvable/ambiguous targets stay gated).
#
# ALL write targets are judged, not just the first (apexyard#886): a Bash
# command can name more than one write target (`echo a > /tmp/x; echo b >
# src/app.ts`, `tee /tmp/a src/b.ts`). The gate pipeline below is wrapped
# in a function and invoked ONCE PER EXTRACTED TARGET (see the dispatch
# section at the bottom); the command as a whole only passes if EVERY
# target independently clears the gate. Judging only the first target
# let a command that also names an out-of-governance target FIRST slip an
# in-repo target past a gate that stopped looking after target #1.
#
# Reviewer scratchpad exemption (#1417, AgDR-0231): while this session's
# active-reviewer marker exists, a write under the session scratchpad needs
# no ticket. The hook reads scratchpad_dir from its stdin when the harness
# sends it (Claude Code v2.1.257 or later). That directory must contain this
# session id as its own path segment. It must sit under /tmp, /var/tmp,
# TMPDIR, or CLAUDE_CODE_TMPDIR. It must not be the ops fork or a registered
# workspace, and it must not contain either tree. A `..` segment or a symlink
# keeps the gate closed. When scratchpad_dir is absent, only a path under
# those temp roots that contains this session id as a path segment qualifies.
# A present scratchpad_dir that fails a check does not use that wider rule.
# The write detector is unchanged. An export is recognized only as the
# literal command `git archive <ref> | tar -x -C <absolute-path>`.

# _resolve_real_path — portable directory path canonicalisation.
#
# Why this matters (#883): without resolving symlinks first, a symlink
# living under $HOME that POINTS INTO a governed tree (e.g.
# ~/link-into-repo → the ops fork) would compare as "outside" the repo
# under a naive string-prefix check, silently bypassing the gate.
#
# Sourced from the single shared definition at _lib-path-resolve.sh (PR
# #1087 review, Rex finding #4) rather than defined inline — this used to
# be a self-contained copy, which put THREE near-identical
# implementations of the same algorithm in .claude/hooks/ across two
# files, one of which had already silently diverged. See
# _lib-path-resolve.sh's own header comment for the full rationale.
# The helper leaves a symlink at the final component unchanged. Both
# exemptions below also check target components for symlinks.
_RATC_HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"

# Stale-hook notice (#1449). Advisory: appended to the refusal below when
# upstream's copy of this gate or a `_lib-*.sh` it sources has changed since
# the fork's version, so a fork owner does not debug or report a hook that may
# already be fixed. Degrades to silence if the helper is missing, exactly like
# every other failure path inside it.
if [ -f "$_RATC_HOOK_DIR/_lib-hook-drift.sh" ]; then
  # shellcheck source=/dev/null
  . "$_RATC_HOOK_DIR/_lib-hook-drift.sh"
fi
_ratc_stale_hook_notice() {
  command -v hook_drift_notice_for_gate >/dev/null 2>&1 || return 0
  hook_drift_notice_for_gate "$_RATC_HOOK_DIR/require-active-ticket.sh" 2>/dev/null || true
}

if [ -f "$_RATC_HOOK_DIR/_lib-path-resolve.sh" ]; then
  # shellcheck source=/dev/null
  . "$_RATC_HOOK_DIR/_lib-path-resolve.sh"
else
  # DELIBERATE DEGRADE, not an oversight (#1089 — closing #1087's LOW-2).
  # _lib-path-resolve.sh is tracked right next to this file, so this branch
  # only fires on genuine corruption (a partial checkout, a stray deletion) —
  # it should never happen in a normal clone. Both the code review and the
  # security review on PR #1087 independently verified that WITHOUT this
  # else branch (i.e. _resolve_real_path simply undefined), every call site
  # below still fails toward the SAFE outcome: an undefined-function call
  # substitutes an empty string, `_og_real_target` stays empty, the
  # `[ -n "$_og_real_target" ]` guard a few lines down is never satisfied,
  # and the out-of-governance exemption block is skipped entirely — the
  # target falls straight through to the ordinary ticket gate below
  # (GATED, never silently exempted). See #883 for why an unresolved/empty
  # target must never be treated as exempt.
  #
  # This is the deliberate asymmetry with bin/install-git-hooks.sh, which
  # HARD-FAILS (exit 2) when ITS required lib is missing: that script's
  # whole job is telling the operator "this clone IS protected," so a false
  # positive there is actively harmful. This hook is a safety GATE — the
  # safe direction for a gate that can't resolve a path is to keep gating,
  # not to wave it through — so a hard failure here would be strictly worse
  # than the silent degrade this else branch documents and pins.
  #
  # What this branch actually changes: nothing about the pass/fail outcome
  # above (that was already correct) — only the diagnostic. Without a
  # defined `_resolve_real_path`, bash prints a raw, unhelpful
  # "command not found" to stderr on every call. Defining a stand-in that
  # always echoes nothing (the same "unresolvable" contract the real
  # function's own header comment describes) replaces that with a named,
  # actionable message — printed once per hook invocation, not once per
  # call site, so a single Bash command naming several targets doesn't
  # spam the operator.
  _resolve_real_path() {
    if [ -z "${_RATC_PATH_RESOLVE_WARNED:-}" ]; then
      echo "ApexYard: _lib-path-resolve.sh is missing next to require-active-ticket.sh — path resolution is degrading to fail-closed (gated), not exempt. This should not happen in a normal clone; see me2resh/apexyard#1089." >&2
      _RATC_PATH_RESOLVE_WARNED=1
    fi
    return 0
  }
fi

# Path exemptions (AgDR-0219 / #1531). Sourced after _lib-path-resolve.sh so
# ticket_path_is_meta_exempt can reuse _resolve_real_path for /var vs
# /private/var prefix compares.
if [ -f "$_RATC_HOOK_DIR/_lib-ticket-path-exemptions.sh" ]; then
  # shellcheck source=/dev/null
  . "$_RATC_HOOK_DIR/_lib-ticket-path-exemptions.sh"
fi

# ------------------------------------------------------------------------------
# _ratc_quoted_origin_hint TOOL_NAME
#
# Echoes an explanatory note when every write sign the detector found in the
# Bash command sits INSIDE a quoted argument. Echoes nothing otherwise. It
# reads the command from $COMMAND.
#
# DIAGNOSIS ONLY (me2resh/apexyard#1356). This function never changes a
# verdict. It runs after the gate has already decided to block, and it only
# adds text to the message. AgDR-0113 forbids feeding quote-filtered text to a
# gate's presence question, because a parser bug there fails OPEN across every
# consumer at once. The gate's own presence check below still reads the raw
# command. This function asks the same question of the MASKED command, but
# only to choose a message. A bug here yields a worse message, never a
# skipped gate. See `_lib-mask-quoted.sh` and AgDR-0171.
# ------------------------------------------------------------------------------
_ratc_quoted_origin_hint() {
  local tool="${1-}"

  [ "$tool" = "Bash" ] || return 0
  [ -n "${COMMAND:-}" ] || return 0
  [ -f "$_RATC_HOOK_DIR/_lib-mask-quoted.sh" ] || return 0
  command -v bash_command_appears_to_write >/dev/null 2>&1 || return 0

  # shellcheck source=/dev/null
  . "$_RATC_HOOK_DIR/_lib-mask-quoted.sh"

  local masked
  masked=$(mask_quoted_metachars "$COMMAND" 2>/dev/null)

  # An empty mask is never a legitimate result for a non-empty command. It
  # means awk is missing, awk failed, or the command exceeded the kernel's
  # single-environment-string limit (MAX_ARG_STRLEN, 128 KiB on Linux) so
  # execve returned E2BIG. Without this guard, "" reads as "differs from
  # COMMAND" and the note fires on a genuine write that holds no quote at
  # all. Verified at 140 KB.
  [ -n "$masked" ] || return 0

  # No quoted metacharacter, or an uncertainty guard tripped. Say nothing.
  [ "$masked" != "$COMMAND" ] || return 0

  # Some write sign still sits outside quotes, so at least one target may be
  # real. Say nothing. This is a presence check, not a target extraction. It
  # costs far less. AgDR-0171 records the measured cost.
  #
  # DIAGNOSIS ONLY. Never copy this call into a verdict. A gate must ask this
  # question of the RAW command (AgDR-0113 governance rule 2). Here the answer
  # only chooses whether to print the note.
  bash_command_appears_to_write "$masked" && return 0

  # The note speaks about the quoted match only, not the whole command. The
  # quoted text may still run as code through eval, sh -c, or awk. The
  # command may also write in a way the detector does not see, such as touch
  # or ln. The note offers one remedy only. Advice to reword a command would
  # steer an agent toward a detector gap when the write is real.
  #
  # No surrounding blank lines here. The caller adds them, because command
  # substitution strips trailing newlines from whatever this prints.
  printf '%s' "NOTE: the detector found this match only inside quoted text. It matches raw
command text and does not parse shell quoting (me2resh/apexyard#1356). If
the quoted text is only data, this match is a false positive. If eval,
sh -c, awk, or another program runs the quoted text, it may write a file.
The detector does not see every kind of write. Declare a ticket to continue."
}

# A review scratch clone must live under a temporary directory. Check the
# physical path so a symlinked temp directory cannot expand this boundary.
_ratc_in_temp_dir() {
  local target="$1" candidate root
  for candidate in /tmp /var/tmp "${TMPDIR:-}"; do
    [ -n "$candidate" ] && [ -d "$candidate" ] || continue
    root=$(cd "$candidate" 2>/dev/null && pwd -P) || continue
    case "$target" in
      "$root"/*) return 0 ;;
    esac
  done
  return 1
}

# An exemption must not trust a path that traverses a symlink. The shared
# resolver follows directory links but can leave a final-component link
# (including a dangling one) unchanged. Start below a physical temp root so
# system aliases such as /tmp -> /private/tmp are not mistaken for target
# links. Still inspect every component beneath that root, including the final
# entry. Outside a temp root, inspect the whole path.
_ratc_path_has_symlink_component() {
  local path="$1" probe="$1" root="/" candidate physical parent
  for candidate in /tmp /var/tmp "${TMPDIR:-}"; do
    [ -n "$candidate" ] && [ -d "$candidate" ] || continue
    candidate="${candidate%/}"
    [ -n "$candidate" ] || continue
    physical=$(cd "$candidate" 2>/dev/null && pwd -P) || continue
    case "$path" in
      "$candidate"/*)
        probe="$physical/${path#"$candidate"/}"
        root="$physical"
        break ;;
      "$physical"/*)
        root="$physical"
        break ;;
    esac
  done
  # A parent traversal could leave the selected root; keep it gated rather
  # than skipping components on the other side of that traversal.
  if [ "$root" != "/" ]; then
    case "$probe" in */../*|*/..) return 0 ;; esac
  fi
  while [ -n "$probe" ] && [ "$probe" != "$root" ] && [ "$probe" != "/" ]; do
    # A trailing slash hides a directory symlink from `test -L`.
    case "$probe" in
      */) probe="${probe%/}"; continue ;;
    esac
    [ -L "$probe" ] && return 0
    parent=$(dirname "$probe"); [ "$parent" = "$probe" ] && break; probe="$parent"
  done
  return 1
}

# ------------------------------------------------------------------------------
# Reviewer scratchpad (#1417). These helpers fail closed. A doubt is a block.
# ------------------------------------------------------------------------------

# Read scratchpad_dir from this hook's stdin. Return 0 and an empty REPLY
# when the field is absent or null. That empty result is the only case that
# may use the wider temp rule. Return 1 when jq is missing, the payload is
# empty, or the field is present but not a non-empty string. A failure does
# not fall back.
_ratc_read_scratchpad_dir() {
  local kind=""
  if [ "${_RATC_PAD_READY:-}" = 1 ]; then
    REPLY="${_RATC_PAD:-}"
    return "${_RATC_PAD_RC:-1}"
  fi
  _RATC_PAD_READY=1
  _RATC_PAD=""
  _RATC_PAD_RC=1
  if ! command -v jq >/dev/null 2>&1 || [ -z "${INPUT:-}" ]; then
    REPLY=""
    return 1
  fi
  kind=$(printf '%s' "$INPUT" | jq -r 'if has("scratchpad_dir") | not then "absent" elif (.scratchpad_dir | type) != "string" then "bad" elif .scratchpad_dir == "" then "bad" else "ok" end' 2>/dev/null) || kind="bad"
  case "$kind" in
    absent)
      _RATC_PAD_RC=0
      ;;
    ok)
      _RATC_PAD=$(printf '%s' "$INPUT" | jq -r '.scratchpad_dir' 2>/dev/null) || _RATC_PAD=""
      _RATC_PAD=${_RATC_PAD%$'\r'}
      if [ -n "$_RATC_PAD" ]; then
        _RATC_PAD_RC=0
      fi
      ;;
  esac
  REPLY="$_RATC_PAD"
  return "$_RATC_PAD_RC"
}

# REPLY is the -C directory of one literal export command. Any other shape
# returns 1. The write detector is not modified; tar -x stays unextractable,
# and this hook names the directory itself. The exempt shape has no archive
# options: a ref or later argument that starts with "-" is rejected. Git
# opens -o before it checks the tree-ish.
_ratc_literal_export_dir() {
  local cmd="${1:-}" rest="" ref="" dir=""
  REPLY=""
  [ -n "$cmd" ] || return 1
  case "${TAR_OPTIONS:-}${TAR_OPTS:-}" in
    "") ;;
    *) return 1 ;;
  esac
  case "$cmd" in
    *$'\n'*|*$'\r'*|*$'\t'*|*\\*) return 1 ;;
  esac
  case "$cmd" in
    *'$'*|*'`'*|*'..'*|*';'*|*'&'*|*'('*|*')'*|*'<'*|*'>'*|*'"'*|*"'"*|*'*'*|*'?'*|*'['*|*'{'*|*'--absolute-names'*|*'--absolute-paths'*|*'--transform'*|*'--xform'*|*'--to-command'*|*' -P'*|*' -s'*)
      return 1
      ;;
  esac
  rest=${cmd#*|}
  case "$rest" in
    *'|'*) return 1 ;;
  esac
  case "$cmd" in
    'git archive '*' | tar -x -C '/*' -')
      rest=${cmd#git archive }
      ref=${rest%% | tar -x -C *}
      dir=${rest#* | tar -x -C }
      dir=${dir% -}
      ;;
    'git archive '*' | tar -x -C '/*)
      rest=${cmd#git archive }
      ref=${rest%% | tar -x -C *}
      dir=${rest#* | tar -x -C }
      ;;
    'git archive '*' | tar --extract -C '/*' -')
      rest=${cmd#git archive }
      ref=${rest%% | tar --extract -C *}
      dir=${rest#* | tar --extract -C }
      dir=${dir% -}
      ;;
    'git archive '*' | tar --extract -C '/*)
      rest=${cmd#git archive }
      ref=${rest%% | tar --extract -C *}
      dir=${rest#* | tar --extract -C }
      ;;
    'tar -x -C '/*' -')
      ref=HEAD
      dir=${cmd#tar -x -C }
      dir=${dir% -}
      ;;
    'tar -x -C '/*)
      ref=HEAD
      dir=${cmd#tar -x -C }
      ;;
    'tar --extract -C '/*)
      ref=HEAD
      dir=${cmd#tar --extract -C }
      ;;
    *)
      return 1
      ;;
  esac
  # The tree-ish charset allows an interior dash (release-1). A leading
  # dash is an option, including a later argument such as "HEAD -o...".
  case "$ref" in
    ""|-*|*' '-*|*[!A-Za-z0-9._~/-]*) return 1 ;;
  esac
  case "$dir" in
    /*) ;;
    *) return 1 ;;
  esac
  case "$dir" in
    *[!/A-Za-z0-9._-]*|*//*|/) return 1 ;;
  esac
  REPLY=$dir
  return 0
}

# Return 0 when this session has one valid Rex, Security, or Architecture
# marker and the caller is not a typed build agent. Another session's marker
# is never read.
_ratc_sanctioned_reviewer() {
  local ops="$1" hook_dir="$2" marker="" hook_root="" cwd_root="" session_root=""
  local ops_phys="" hook_phys="" p="" found=1
  [ -n "${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}" ] || return 1
  [ -n "$ops" ] || return 1
  [ -f "$hook_dir/_lib-review-markers.sh" ] || return 1
  [ -f "$hook_dir/_lib-ops-root.sh" ] || return 1
  # shellcheck source=/dev/null
  . "$hook_dir/_lib-review-markers.sh"
  # shellcheck source=/dev/null
  . "$hook_dir/_lib-ops-root.sh"
  if [ "$(review_caller_class "${INPUT:-}" "$ops")" = "other-agent" ]; then
    return 1
  fi
  command -v resolve_ops_root_walk >/dev/null 2>&1 || return 1
  command -v resolve_ops_root >/dev/null 2>&1 || return 1
  hook_root=$(resolve_ops_root_walk "$hook_dir")
  cwd_root=$(resolve_ops_root_walk "$PWD")
  session_root=$(resolve_ops_root "$PWD")
  [ -n "$hook_root" ] && [ -n "$cwd_root" ] && [ -n "$session_root" ] || return 1
  [ "$cwd_root" = "$hook_root" ] || return 1
  [ "$session_root" = "$hook_root" ] || return 1
  ops_phys=$(cd "$ops" 2>/dev/null && pwd -P) || return 1
  hook_phys=$(cd "$hook_root" 2>/dev/null && pwd -P) || return 1
  [ "$ops_phys" = "$hook_phys" ] || return 1
  while IFS= read -r marker; do
    [ -n "$marker" ] || continue
    [ -f "$marker" ] && [ ! -L "$marker" ] || continue
    p=$marker
    found=1
    while [ -n "$p" ] && [ "$p" != / ]; do
      [ -L "$p" ] && found=1 && break
      case "$p" in
        */.claude/session) found=0; break ;;
      esac
      p=${p%/*}
    done
    [ "$found" = 0 ] || continue
    if grep -Eq '^[[:alnum:]_.-]+(/[[:alnum:]_.-]+)+#[1-9][0-9]*:(rex|security|architecture)$' "$marker" && \
       awk 'END { exit (NR != 1) }' "$marker"; then
      return 0
    fi
  done <<EOF
$(active_reviewer_marker_files "$ops")
EOF
  return 1
}

# Return 0 when TARGET may use the scratchpad exemption for this review.
_ratc_reviewer_scratchpad_target() {
  local target="$1" ops="$2" ws="$3" hook_dir="$4" pad=""
  [ -n "$target" ] || return 1
  [ -n "$ops" ] || return 1
  [ -n "$hook_dir" ] || return 1
  [ -f "$hook_dir/_lib-active-ticket.sh" ] || return 1
  # shellcheck source=/dev/null
  . "$hook_dir/_lib-active-ticket.sh"
  command -v active_ticket_in_session_scratchpad >/dev/null 2>&1 || return 1
  # A path that fails the wide temp rule cannot sit under a valid scratchpad.
  # Reject it before jq. A present scratchpad_dir is then a second, narrower
  # check. An unreadable or invalid field fails closed and does not fall back.
  active_ticket_in_session_scratchpad "$target" "" "$ops" "$ws" "${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}" || return 1
  _ratc_read_scratchpad_dir || return 1
  pad=$REPLY
  if [ -n "$pad" ]; then
    active_ticket_in_session_scratchpad "$target" "$pad" "$ops" "$ws" "${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}" || return 1
  fi
  _ratc_sanctioned_reviewer "$ops" "$hook_dir"
}

# ------------------------------------------------------------------------------
# _ratc_evaluate_target FILE_PATH TOOL_NAME
#
# Runs the full ticket-gate pipeline for ONE candidate write target:
# variable-target exemptions, REPO_ROOT/REL_PATH normalisation, path-prefix
# exemptions, ops-root discovery, the out-of-governance exemption
# (#883/#885), the bootstrap-skill exemption, and marker resolution
# (tier 0 per-worktree / tier 1 per-project / tier 2 ops fallback).
#
# Returns 0 if this target is exempt OR a matching ticket marker is found.
# Returns 2 (and prints a BLOCKED message to stderr) if this target
# requires an active ticket that isn't set.
#
# #886: called ONCE PER EXTRACTED BASH WRITE TARGET by the dispatch section
# below — not just the first. All local state (REPO_ROOT, OPS_ROOT,
# PROJECT, the markers, ...) is scoped to this function so each call is
# independent; nothing leaks between targets.
# ------------------------------------------------------------------------------
_ratc_evaluate_target() {
  local FILE_PATH="$1"
  local TOOL_NAME="$2"

  # Variable target (e.g. `cat > "$VAR"`): the extractor returns the literal
  # shell-variable token. Exempt a temp-dir var, and a BARE whole-target variable
  # (`$CEO`, `${marker}` — unresolvable, in practice a .claude/ scratch path). A
  # variable WITH a concatenated path tail (`$PWD/src/app.ts`, `$D/app.ts`,
  # `$HOME/work/src/x.ts`) is NOT exempt — that path could be tracked source, and
  # the old blanket `$*` exemption let such a write dodge the ticket gate (#582
  # review: fail-open on a security gate). A var+tail target isn't bare and isn't
  # absolute, so it falls through to the ticket gate below and blocks — which is
  # the safe direction. (We deliberately do NOT expand $PWD/$HOME here: that adds
  # nothing for blocking and tripped a /var↔/private/var symlink mismatch.)
  case "$FILE_PATH" in
    '$TMPDIR'/*|'${TMPDIR}'/*|'$TMP'/*|'${TMP}'/*) return 0 ;;  # temp dir → outside the repo
  esac
  # Bare whole-target variable only (no path/extension tail) → exempt.
  if printf '%s' "$FILE_PATH" | grep -qE '^\$\{?[A-Za-z_][A-Za-z0-9_]*\}?$'; then
    return 0
  fi

  if [ -z "$FILE_PATH" ] && [ "$TOOL_NAME" != "Bash" ]; then
    return 0
  fi

  # A drive-letter path is absolute. The slash tests below do not see a
  # leading slash in C:\..., so the old code joined that path onto $PWD.
  # A source write from a non-git directory then looked ungoverned.
  # _windows_path_to_posix uses cygpath -u when cygpath is present.
  # That call applies the Git Bash mount table before the slash tests.
  if [ -n "$FILE_PATH" ] && command -v _windows_path_to_posix >/dev/null 2>&1; then
    FILE_PATH=$(_windows_path_to_posix "$FILE_PATH")
  fi

  # Normalise to repo-relative path when possible.
  #
  # BUG #744 FIX: derive REPO_ROOT from the FILE_PATH's directory, NOT the
  # hook's CWD. The harness can fire with any CWD (e.g. /tmp, the ops root,
  # a totally unrelated directory). Using `git rev-parse --show-toplevel`
  # from the hook process's CWD returns the WRONG root whenever the CWD
  # differs from the file's actual git repo — which breaks the OPS_ROOT
  # walk-up and causes the per-project marker to be missed, blocking edits
  # even when /start-ticket set a valid marker (#744, #745).
  #
  # Resolution order:
  #   1. FILE_PATH is set and absolute: run git in the file's nearest existing
  #      ancestor directory.  Works for new files (dirname of a not-yet-created
  #      path still points at the parent dir).
  #   2. FILE_PATH is set but relative (Bash write-target extracted from the
  #      command): relative paths are relative to the process CWD, so fall
  #      back to the legacy CWD-based git rev-parse — same behaviour as before.
  #   3. FILE_PATH is empty (Bash command, no extractable target): CWD-based
  #      fallback as before.
  # REPO_ROOT drives ops-root / marker resolution. For a LINKED worktree,
  # AgDR-0141 still rewrites REPO_ROOT to the main-checkout root so the
  # walk-up finds the real ops fork. Path exemptions below MUST NOT use
  # that rewritten root — they match against the file's OWN toplevel via
  # ticket_path_is_meta_exempt (AgDR-0219 / #1531).
  local REPO_ROOT="" _fp_dir _wt_gd _wt_gcd _main_root parent
  if [ -n "$FILE_PATH" ]; then
    case "$FILE_PATH" in
      /*)
        # Absolute path — find the nearest existing ancestor directory.
        # dirname works on non-existent files; the while loop handles the
        # case where the new file's parent dir doesn't exist yet.
        _fp_dir="$(dirname "$FILE_PATH")"
        while [ -n "$_fp_dir" ] && [ "$_fp_dir" != "/" ] && [ ! -d "$_fp_dir" ]; do
          parent=$(dirname "$_fp_dir"); [ "$parent" = "$_fp_dir" ] && break; _fp_dir="$parent"
        done
        if [ -d "$_fp_dir" ]; then
          REPO_ROOT=$(git -C "$_fp_dir" rev-parse --show-toplevel 2>/dev/null)
          # When the file's repo is a LINKED git worktree the worktree dir
          # inherits the main branch's files — including anchor files like
          # onboarding.yaml / apexyard.projects.yaml.  The OPS_ROOT walk-up
          # below would then stop at the worktree instead of the real ops
          # fork.  Detect a linked worktree (absolute git-dir ≠ common-dir)
          # and replace REPO_ROOT with the main-checkout root (dirname of
          # the common-dir, i.e. parent of the main .git dir).  This keeps
          # the walk-up anchored to the actual ops fork while leaving the
          # later per-worktree branch detection (which re-reads git from
          # _fdir) unaffected.
          if [ -n "$REPO_ROOT" ]; then
            _wt_gd=$(git -C "$_fp_dir" rev-parse --absolute-git-dir 2>/dev/null)
            _wt_gcd=$(git -C "$_fp_dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
            if [ -n "$_wt_gd" ] && [ -n "$_wt_gcd" ] && [ "$_wt_gd" != "$_wt_gcd" ]; then
              _main_root=$(dirname "$_wt_gcd")
              [ -d "$_main_root" ] && REPO_ROOT="$_main_root"
            fi
          fi
        fi
        ;;
      *)
        # Relative path (Bash write-target): resolve against CWD.
        REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null)
        ;;
    esac
  fi
  # Fallback: FILE_PATH empty (Bash command, no extractable target).
  if [ -z "$REPO_ROOT" ]; then
    REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null)
  fi

  # NOTE: the narrow "Bash absolute path outside REPO_ROOT" exemption that
  # used to live here (#569) has been superseded by the out-of-governance
  # exemption below (apexyard#883), which covers BOTH Bash and Edit/Write/
  # MultiEdit, resolves symlinks before judging, and checks the actual
  # governance boundaries (ops root + registered workspaces) rather than
  # just "outside the nearest git repo". See that block for the full design.

  # Exempt paths (AgDR-0219 / #1531).
  #
  # Match against the file's OWN worktree top via the shared helper — not
  # against REPO_ROOT after the AgDR-0141 main-clone rewrite. Absolute
  # */.claude/* and */docs/* arms apply only when the path was not stripped
  # (out-of-repo / no git root), preserving projects/*/docs/ and bare
  # absolute meta paths. See _lib-ticket-path-exemptions.sh.
  #
  # Skipped entirely when FILE_PATH is empty (Bash command writes to an
  # unextractable target — e.g. `python -c '...write...'`). Those fall
  # through to the ticket gate; the bootstrap-skill exemption below covers
  # the legitimate use case (/setup writing to fork-root files via Bash).
  if [ -n "$FILE_PATH" ] && command -v ticket_path_is_meta_exempt >/dev/null 2>&1; then
    if ticket_path_is_meta_exempt "$FILE_PATH"; then
      return 0
    fi
  elif [ -n "$FILE_PATH" ]; then
    # Lib missing (partial checkout): fail closed — do not path-exempt.
    :
  fi

  # Discover the ops root. Walk up from REPO_ROOT looking for either the
  # v2 `.apexyard-fork` marker (split-portfolio v2 layout) OR the legacy
  # v1 anchor (onboarding.yaml + apexyard.projects.yaml). Stop at /. If
  # not found, OPS_ROOT stays empty and we treat the REPO_ROOT itself as
  # the marker home (pre-#41 behaviour).
  #
  # Guard change (#744/#745): the lib-based resolver is always invoked when
  # the lib is available — even when REPO_ROOT is empty. This matters for
  # split-portfolio v2 where the workspace is a sibling repo with no git
  # history: REPO_ROOT is empty (no git in the sibling dir) but the
  # session-pin resolver in _lib-ops-root.sh can still locate the ops fork
  # from the pin written at session-start, regardless of start dir.
  local HOOK_DIR OPS_ROOT="" r parent _ratc_hook_root="" _ratc_cwd_root="" _ratc_session_root=""
  HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"
  if [ -f "$HOOK_DIR/_lib-ops-root.sh" ]; then
    # shellcheck source=/dev/null
    . "$HOOK_DIR/_lib-ops-root.sh"
    # Pass REPO_ROOT as the walk-up start dir when available; the pin
    # resolver ignores the start dir and uses the session pin directly.
    OPS_ROOT=$(resolve_ops_root "${REPO_ROOT:-}")
    # A cloned ops fork carries the same anchor files, so without a pin the
    # target walk can identify the scratch clone as OPS_ROOT. For a review
    # target in a temp repo, prefer the session's working directory only
    # when it resolves to the fork that owns this hook. A missing or
    # mismatched root cannot activate the reviewer exception below.
    if [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] && [ -n "$FILE_PATH" ] \
       && [ -n "$REPO_ROOT" ] && _ratc_in_temp_dir "$REPO_ROOT"; then
      _ratc_hook_root=$(resolve_ops_root_walk "$HOOK_DIR")
      _ratc_cwd_root=$(resolve_ops_root_walk "$PWD")
      if [ -n "$_ratc_hook_root" ] && [ "$_ratc_cwd_root" = "$_ratc_hook_root" ]; then
        # Keep a valid session pin authoritative if it names another fork.
        _ratc_session_root=$(resolve_ops_root "$PWD")
        if [ "$_ratc_session_root" = "$_ratc_hook_root" ]; then
          OPS_ROOT="$_ratc_hook_root"
        fi
      fi
    fi
  elif [ -n "$REPO_ROOT" ]; then
    # Inline walk-up fallback when the lib is absent (e.g. minimal test
    # sandboxes that only copy the core libs).
    r="$REPO_ROOT"
    while [ -n "$r" ] && [ "$r" != "/" ]; do
      if [ -f "$r/.apexyard-fork" ]; then
        OPS_ROOT="$r"
        break
      fi
      if [ -f "$r/onboarding.yaml" ] && [ -f "$r/apexyard.projects.yaml" ]; then
        OPS_ROOT="$r"
        break
      fi
      parent=$(dirname "$r"); [ "$parent" = "$r" ] && break; r="$parent"
    done
  fi

  local MARKER_HOME="${OPS_ROOT:-$REPO_ROOT}"
  MARKER_HOME="${MARKER_HOME:-.}"

  # Resolve the workspace dir for the per-project marker resolution below.
  # Defaults to $OPS_ROOT/workspace; split-portfolio v2 adopters override
  # via portfolio.workspace_dir to point at their private sibling repo.
  # portfolio_resolve_into_vars reads the config once per process, so a Bash
  # command with several targets does not resolve the workspace dir again for
  # each one.
  # WORKSPACE_DIR keeps the value the hook used before markers moved: any
  # non-empty resolved value. TREE_WS is the value the tree validation uses: an
  # absolute resolved value, else the default.
  local WORKSPACE_DIR="$OPS_ROOT/workspace" TREE_WS="$OPS_ROOT/workspace"
  if [ -n "$OPS_ROOT" ] && [ -f "$HOOK_DIR/_lib-portfolio-paths.sh" ] && [ -f "$HOOK_DIR/_lib-read-config.sh" ]; then
    # shellcheck source=/dev/null
    . "$HOOK_DIR/_lib-read-config.sh"
    # shellcheck source=/dev/null
    . "$HOOK_DIR/_lib-portfolio-paths.sh"
    portfolio_resolve_into_vars
    [ -z "${_PP_WS:-}" ] || WORKSPACE_DIR="$_PP_WS"
    # A relative value means the hook runs outside the fork. Keep the default.
    case "${_PP_WS:-}" in
      /*) TREE_WS="$_PP_WS" ;;
    esac
  fi

  # --- Out-of-governance exemption (apexyard#883) -------------------------
  #
  # A write TARGET that is outside every governed tree — the ops fork
  # itself AND every registered workspace/<project> clone — AND not inside
  # ANY git repository at all is outside this gate's jurisdiction. Applies
  # to BOTH Bash-detected writes and Edit/Write/MultiEdit tool calls (the
  # earlier #569 exemption was Bash-only, which left Edit-tool writes to
  # e.g. ~/.zshrc gated with no legitimate way to satisfy the gate on forks
  # with GitHub Issues disabled — the exact bug reported in #883).
  #
  # Fail-closed directions (deliberate):
  #   - An unresolvable FILE_PATH (empty — a Bash target the extractor
  #     couldn't identify) is NEVER exempted here; it falls through to the
  #     ticket gate below, unchanged from before this change.
  #   - Relative paths (a Bash write-target like `src/app.ts`) resolve
  #     against the hook's CWD before judging.
  #   - A symlink below a physical temp root (or anywhere in a non-temp
  #     target path) keeps both exemptions closed, including dangling links.
  #     The resolver alone does not follow a link at the final component.
  #   - Being inside SOME git repository that is neither the ops fork nor a
  #     registered workspace project does NOT exempt the write on its own —
  #     the ops-root/workspace boundaries are checked EXPLICITLY (not
  #     merely inferred from "is this a git repo"), because a
  #     split-portfolio workspace project is governed even when its clone
  #     isn't itself a git repository (e.g. a docs-only project, or a test
  #     fixture that never ran `git init`).
  #   - RAW-AND-RESOLVED containment (security review finding on #885,
  #     apexyard PR #885 — Hakim/security-reviewer): checking ops-root and
  #     workspace containment ONLY on the symlink-resolved target has a
  #     mirror-image hole to the one `_resolve_real_path` fixes. If a
  #     REGISTERED workspace/<project> entry is ITSELF a symlink whose real
  #     target lives OUTSIDE workspace/ in a non-git directory
  #     (`workspace/proj -> /some/nongit/dir`), resolving the target
  #     "escapes" the workspace boundary the same way the fix escapes a
  #     symlink-into-repo attack — the RESOLVED path no longer sits under
  #     WORKSPACE_DIR, so the naive single-check reads it as ungoverned and
  #     wrongly exempts it. The fix: evaluate ops-root/workspace
  #     containment against BOTH the RAW (pre-resolution) absolute target
  #     AND the fully resolved target, using the SAME canonicalized
  #     boundary anchors for both comparisons (only the anchors are
  #     canonicalized once; the raw target itself is deliberately left
  #     symlink-unresolved so a governed raw path can't be laundered away
  #     by a symlink further down it). A path counts as governed — and
  #     therefore NOT exempt — if EITHER the raw or the resolved check
  #     lands inside ops-root or workspace. Exemption requires ALL FOUR
  #     containment checks below (raw-ops, raw-ws, resolved-ops,
  #     resolved-ws) to say "outside", plus the git-repo probe to say "not
  #     in a repo".
  if [ -n "$FILE_PATH" ]; then
    local _og_abs_target _og_real_target
    case "$FILE_PATH" in
      /*) _og_abs_target="$FILE_PATH" ;;
      *)  _og_abs_target="$PWD/$FILE_PATH" ;;
    esac
    _og_real_target="$(_resolve_real_path "$_og_abs_target")"
    if [ -n "$_og_real_target" ]; then
      local _og_has_symlink=0
      if _ratc_path_has_symlink_component "$_og_abs_target" \
         || _ratc_path_has_symlink_component "$_og_real_target"; then
        _og_has_symlink=1
      fi
      local _og_in_ops_raw=0
      local _og_in_ws_raw=0
      local _og_in_ops_res=0
      local _og_in_ws_res=0
      local _og_in_git=0
      local _og_real_ops="" _og_real_ws="" _og_probe _og_git_root=""
      local _og_drive="" _og_drive_seen=1

      # Canonicalize the boundary anchors ONCE — used as the comparison
      # basis for both the raw-target check and the resolved-target check.
      # This keeps the two checks internally consistent even when OPS_ROOT
      # was resolved via a non-canonical path (e.g. a CWD-based walk-up
      # that never ran through `pwd -P`).
      if [ -n "$OPS_ROOT" ]; then
        _og_real_ops="$(cd "$OPS_ROOT" 2>/dev/null && pwd -P)"
      fi
      if [ -n "$WORKSPACE_DIR" ] && [ -d "$WORKSPACE_DIR" ]; then
        _og_real_ws="$(cd "$WORKSPACE_DIR" 2>/dev/null && pwd -P)"
      fi

      # RAW check — the pre-resolution absolute target against the
      # canonical boundary. Catches a registered workspace/<project> that
      # is itself a symlink pointing OUTSIDE workspace/: the raw path
      # still literally names the governed workspace/<project> location,
      # even though resolving it lands elsewhere.
      if [ -n "$_og_real_ops" ]; then
        case "$_og_abs_target" in
          "$_og_real_ops") _og_in_ops_raw=1 ;;
          "$_og_real_ops"/*) _og_in_ops_raw=1 ;;
        esac
      fi
      if [ -n "$_og_real_ws" ]; then
        case "$_og_abs_target" in
          "$_og_real_ws") _og_in_ws_raw=1 ;;
          "$_og_real_ws"/*) _og_in_ws_raw=1 ;;
        esac
      fi

      # RESOLVED check — the symlink-resolved target against the same
      # canonical boundary. Catches a symlink OUTSIDE any governed tree
      # that POINTS INTO one (the original #883 defense).
      if [ -n "$_og_real_ops" ]; then
        case "$_og_real_target" in
          "$_og_real_ops") _og_in_ops_res=1 ;;
          "$_og_real_ops"/*) _og_in_ops_res=1 ;;
        esac
      fi
      if [ -n "$_og_real_ws" ]; then
        case "$_og_real_target" in
          "$_og_real_ws") _og_in_ws_res=1 ;;
          "$_og_real_ws"/*) _og_in_ws_res=1 ;;
        esac
      fi

      # Nearest-existing-ancestor git-repo probe on the REAL (symlink-
      # resolved) target — catches any git repo, governed or not. A single
      # probe suffices for both raw and resolved forms: directory
      # traversal (`-d`, `git -C`) transparently follows symlinks at the
      # OS level regardless of which path string reaches the location, so
      # raw-path traversal and resolved-path traversal of the SAME logical
      # target always land on the same physical directory.
      _og_probe="$_og_real_target"
      while [ -n "$_og_probe" ] && [ "$_og_probe" != "/" ] && [ ! -d "$_og_probe" ]; do
        parent=$(dirname "$_og_probe"); [ "$parent" = "$_og_probe" ] && break; _og_probe="$parent"
      done
      if [ -n "$_og_probe" ] && [ -d "$_og_probe" ]; then
        _og_git_root=$(git -C "$_og_probe" rev-parse --show-toplevel 2>/dev/null) || _og_git_root=""
      fi
      if [ -n "$_og_git_root" ]; then
        _og_in_git=1
      fi

      # Git Bash mounts C: at /c. If that drive root is not on this machine,
      # the path was not shown to sit outside a repository. Do not exempt it.
      # On Windows the drive root exists, so a real outside file still can.
      case "$_og_abs_target" in
        /[a-z]/*)
          _og_drive="${_og_abs_target#/}"
          _og_drive="${_og_drive%%/*}"
          _og_drive="/${_og_drive}"
          [ -d "$_og_drive" ] || _og_drive_seen=0
          ;;
      esac

      if [ "$_og_drive_seen" = 1 ] \
         && [ "$_og_has_symlink" = 0 ] \
         && [ "$_og_in_ops_raw" = 0 ] && [ "$_og_in_ws_raw" = 0 ] \
         && [ "$_og_in_ops_res" = 0 ] && [ "$_og_in_ws_res" = 0 ] \
         && [ "$_og_in_git" = 0 ]; then
        return 0
      fi

      # Issue #1402: a session-scoped review may write inside a temporary
      # standalone clone. The marker must belong to the ops fork that owns
      # this hook. A linked worktree has a .git file, so it is not a clone.
      # Every target must also be free of symlinks and pass both governance
      # boundary checks.
      if [ "$_og_has_symlink" = 0 ] \
         && [ "$_og_in_ops_raw" = 0 ] && [ "$_og_in_ws_raw" = 0 ] \
         && [ "$_og_in_ops_res" = 0 ] && [ "$_og_in_ws_res" = 0 ] \
         && [ "$_og_in_git" = 1 ] && [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] \
         && [ -n "$OPS_ROOT" ] && [ -d "$_og_git_root/.git" ] \
         && git -C "$_og_git_root" remote get-url origin >/dev/null 2>&1 \
         && [ -f "$HOOK_DIR/_lib-review-markers.sh" ] \
         && command -v resolve_ops_root_walk >/dev/null 2>&1; then
        local _review_hook_root _review_marker _review_git_root
        _review_hook_root=$(resolve_ops_root_walk "$HOOK_DIR")
        _review_git_root=$(_resolve_real_path "$_og_git_root")
        if [ -n "$_review_hook_root" ] && [ "$_review_hook_root" = "$_og_real_ops" ] \
           && [ "$_ratc_cwd_root" = "$_review_hook_root" ] \
           && [ -n "$_review_git_root" ] \
           && _ratc_in_temp_dir "$_review_git_root" \
           && [ "$_og_real_target" != "$_review_git_root" ]; then
          case "$FILE_PATH" in
            */../*|*/..) ;;
            *)
              case "$_og_real_target" in
                "$_review_git_root"/*)
                  # shellcheck source=/dev/null
                  . "$HOOK_DIR/_lib-review-markers.sh"
                  # A typed sub-agent that is not a review agent gets no
                  # review exemption (me2resh/apexyard#1649). The marker set
                  # holds one file per review plus the legacy single file.
                  if [ "$(review_caller_class "$INPUT" "$OPS_ROOT")" != "other-agent" ]; then
                    while IFS= read -r _review_marker; do
                      [ -n "$_review_marker" ] || continue
                      if grep -Eq '^[[:alnum:]_.-]+(/[[:alnum:]_.-]+)+#[1-9][0-9]*:(rex|security|architecture)$' "$_review_marker" && \
                         awk 'END { exit (NR != 1) }' "$_review_marker"; then
                        return 0
                      fi
                    done <<EOF_REVIEW_MARKERS
$(active_reviewer_marker_files "$OPS_ROOT")
EOF_REVIEW_MARKERS
                  fi
                  ;;
              esac
              ;;
          esac
        fi
      fi
      # #1417: a governed-tree miss can still be this session's scratchpad.
      # #883 already returned when the target is outside git. This arm covers
      # a scratchpad that is its own git directory. A linked worktree has a
      # .git file, so the directory check keeps it gated, the same check as
      # #1402. Symlinks and `..` stay gated.
      if [ "$_og_has_symlink" = 0 ] \
         && [ "$_og_in_ops_raw" = 0 ] && [ "$_og_in_ws_raw" = 0 ] \
         && [ "$_og_in_ops_res" = 0 ] && [ "$_og_in_ws_res" = 0 ] \
         && [ -d "$_og_git_root/.git" ]; then
        if _ratc_reviewer_scratchpad_target "$_og_abs_target" "$OPS_ROOT" "$WORKSPACE_DIR" "$HOOK_DIR"; then
          return 0
        fi
      fi
    fi
  fi

  # An unextractable export has no file path. Recognize only the literal
  # archive command, then apply the same scratchpad rule to its -C directory.
  if [ -z "$FILE_PATH" ] && [ "$TOOL_NAME" = "Bash" ]; then
    if _ratc_literal_export_dir "${COMMAND:-}"; then
      if _ratc_reviewer_scratchpad_target "$REPLY" "$OPS_ROOT" "$WORKSPACE_DIR" "$HOOK_DIR"; then
        return 0
      fi
    fi
  fi

  # Bootstrap-skill exemption (apexyard#150): skills like /setup,
  # /handover, /update, /split-portfolio run BEFORE any ticket can exist
  # (no portfolio configured yet, no projects registered). They write a
  # marker at .claude/session/active-bootstrap with the skill name on
  # entry; this hook reads the marker, looks up the configured
  # bootstrap_skills list, and exits 0 if the active skill is on the list.
  #
  # The marker is cleared at SessionStart by clear-bootstrap-marker.sh so
  # a stale marker from an interrupted session can't carry over.
  local BOOTSTRAP_MARKER active_bootstrap
  # shellcheck source=/dev/null
  [ ! -r "$_RATC_HOOK_DIR/_lib-session-markers.sh" ] || . "$_RATC_HOOK_DIR/_lib-session-markers.sh"
  BOOTSTRAP_MARKER=""
  if command -v active_bootstrap_marker_path >/dev/null 2>&1; then
    BOOTSTRAP_MARKER=$(active_bootstrap_marker_path "$MARKER_HOME") || BOOTSTRAP_MARKER=""
  fi
  if [ -f "$BOOTSTRAP_MARKER" ]; then
    active_bootstrap=$(tr -d '[:space:]' < "$BOOTSTRAP_MARKER" 2>/dev/null)
    if [ -n "$active_bootstrap" ]; then
      # Source the config reader and look up bootstrap_skills.
      if [ -f "$_RATC_HOOK_DIR/_lib-read-config.sh" ]; then
        # shellcheck source=/dev/null
        . "$_RATC_HOOK_DIR/_lib-read-config.sh"
        if command -v config_get >/dev/null 2>&1; then
          # `config_get '.ticket.bootstrap_skills[]'` outputs one skill per
          # line. Use grep -wF for whole-word, fixed-string match.
          if config_get '.ticket.bootstrap_skills[]' 2>/dev/null | grep -qwF "$active_bootstrap"; then
            return 0
          fi
        fi
      fi
    fi
  fi

  # Marker resolution is shared with the migration gate and the other
  # readers, so no two gates can authorise the same path against different
  # tickets. The library reads the marker in the git dir of a validated tree
  # with shell builtins only. Without one, it runs the old-layout resolution.
  local ACTIVE_TICKET_LIB="$HOOK_DIR/_lib-active-ticket.sh"
  if [ -f "$ACTIVE_TICKET_LIB" ]; then
    # shellcheck source=/dev/null
    . "$ACTIVE_TICKET_LIB"
  fi
  local MARKER="" LOOKUP_RC=1 marker_link_refused=0
  if command -v active_ticket_lookup >/dev/null 2>&1; then
    active_ticket_set_context "$OPS_ROOT" "$TREE_WS" "$MARKER_HOME" "$WORKSPACE_DIR"
    # The only write into a .git directory that needs no ticket is the
    # marker itself and its temporary file. Each target must pass on its own.
    # ln is not a write, so a hard link of another file onto the marker name
    # must not exempt a later write through that name. An unreadable link
    # count is refused too, and that refusal does not fall through to lookup.
    case "$FILE_PATH" in
      */.git/*|.git/*)
        if active_ticket_is_marker_target "$FILE_PATH"; then
          if active_ticket_marker_single_link "$FILE_PATH"; then
            return 0
          fi
          marker_link_refused=1
        fi
        ;;
    esac
    if [ "$marker_link_refused" != 1 ]; then
      if [ -z "$FILE_PATH" ]; then
        # An unextractable Bash target is judged against the working directory
        # of the hook. Without a marker there, the session-level old-layout
        # marker still counts for it.
        active_ticket_lookup_cwd
      else
        active_ticket_lookup "$FILE_PATH"
      fi
      LOOKUP_RC=$?
      [ "$LOOKUP_RC" != 0 ] || MARKER="$REPLY"
    fi
  fi
  if [ -n "$MARKER" ]; then
    # Advisory only (AgDR-0257 / #1533): warn when the marker belongs to
    # another session or another branch. Never changes this exit code.
    if command -v active_ticket_warn_if_mismatch >/dev/null 2>&1; then
      active_ticket_warn_if_mismatch "$MARKER" "${AT_TREE:-}" "$OPS_ROOT" || true
    fi
    return 0
  fi

  # Nothing found. Say whether the tree failed validation or only has no
  # marker. An old-layout file that exists but does not cover the target is
  # named as information about the move, not as the reason for the block.
  #
  # The quoted-origin note, when present, sits between the Target line and
  # "Exempt paths" with a blank line on each side. A plain variable keeps the
  # trailing newline that a command substitution inside the heredoc would
  # strip. With no note, the variable is empty and the one blank line stays.
  local QUOTED_HINT WHY_LINE TREE_LINE LEGACY_LINE="" CWD_HINT=""
  local FALLBACK_MARKER=""
  if command -v active_ticket_legacy_fallback >/dev/null 2>&1; then
    active_ticket_legacy_fallback
    FALLBACK_MARKER="$REPLY"
  fi
  QUOTED_HINT=$(_ratc_quoted_origin_hint "$TOOL_NAME")
  [ -n "$QUOTED_HINT" ] && QUOTED_HINT=$'\n'"$QUOTED_HINT"$'\n'
  if [ "$marker_link_refused" = 1 ]; then
    WHY_LINE="The path has more than one hard link, or its link count cannot be read. The marker-write exemption does not apply."
    TREE_LINE="  this tree:    $FILE_PATH"
  elif [ -n "${AT_REASON:-}" ]; then
    WHY_LINE="A marker in the git dir of the target's tree is not read ($AT_REASON). Old-layout markers under .claude/session/ still count."
    TREE_LINE="  this tree:    not read ($AT_REASON)"
  else
    WHY_LINE="The working tree ${AT_TREE:-unknown} has no marker, and no old-layout marker covers the target."
    TREE_LINE="  this tree:    ${AT_GITDIR:+$AT_GITDIR/}apexyard-ticket"
  fi
  if [ -n "${AT_LEGACY_FILE:-}" ]; then
    LEGACY_LINE="Note: ticket markers are moving to each working tree's git dir (AgDR-0222). Old markers are still read and written during the move. Old marker found: $AT_LEGACY_FILE (${AT_LEGACY_WHY:-it does not cover this target}).
"
  fi
  if [ -z "$FILE_PATH" ]; then
    CWD_HINT="Prefer an absolute target path. The gate checked the tree of the hook working directory ($PWD).
"
  fi
  cat >&2 <<MSG
BLOCKED: No active ticket set for this session.
$WHY_LINE

ApexYard requires a ticket BEFORE any code changes (workflow-gates rule #3,
pre-build gate, "one ticket at a time").

To unblock:

  1. Create or find the ticket (GitHub Issue in the project's own repo):
       gh issue create --repo <owner/repo> --title "..."
  2. Declare it for this working tree: run the /start-ticket skill from the
     tree you edit, with the issue number (or pass owner/repo#number to pin
     it). The skill writes the marker into that tree's git dir, and the
     old-layout marker under .claude/session/ too.
  3. Retry the edit

Markers looked up for this path (in order):
$TREE_LINE
  ops fallback: $FALLBACK_MARKER

${LEGACY_LINE}Target: ${FILE_PATH:-<unextractable Bash write target>}
${CWD_HINT}${QUOTED_HINT}
Exempt paths (no ticket required): .claude/, docs/, projects/*/docs/, *.md
$(_ratc_stale_hook_notice)
MSG
  return 2
}

# ------------------------------------------------------------------------------
# Dispatch
# ------------------------------------------------------------------------------
INPUT=$(cat)
TOOL_NAME=$(echo "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)
# Remap Cursor shell aliases only. Known Claude Code tools keep the prior path
# so fixture sandboxes that omit _lib-fail-closed-json.sh still behave as on
# 5c9df59 (GH-1909 CI regressions).
case "$TOOL_NAME" in
  Bash|Edit|Write|MultiEdit|NotebookEdit|'') ;;
  *)
    # shellcheck source=/dev/null
    . "$(dirname "$0")/_lib-fail-closed-json.sh" || exit 2
    if hook_is_shell_call "$INPUT"; then TOOL_NAME=Bash; fi
    ;;
esac
FILE_PATH=$(echo "$INPUT" | jq -r '.tool_input.file_path // .tool_input.path // empty' 2>/dev/null)

# If jq cannot decode the envelope, do not silently allow an edit/write tool
# call. The raw check is intentionally limited to tool names whose payloads can
# change files; unrelated tool calls remain no-ops.
if [ -z "$TOOL_NAME" ]; then
  . "$(dirname "$0")/_lib-fail-closed-json.sh"
  if raw_payload_tool_matches "$INPUT" 'Edit' || \
     raw_payload_tool_matches "$INPUT" 'Write' || \
     raw_payload_tool_matches "$INPUT" 'MultiEdit'; then
    echo "BLOCKED: active-ticket hook cannot parse this file-write request. Restore jq and retry." >&2
    exit 2
  fi
  if raw_payload_tool_matches "$INPUT" 'Bash' && \
     raw_payload_command_matches "$INPUT" '(tee[[:space:]]|write_(text|bytes)|>[[:space:]]*[A-Za-z0-9_./${-])'; then
    echo "BLOCKED: active-ticket hook cannot parse this Bash write request. Restore jq and retry." >&2
    exit 2
  fi
fi

# Bash-tool path: extract the target file(s) from the command if it appears
# to be a write. Closes the bypass surface where Bash file-writes
# (`echo > file`, `tee file`, `sed -i ... file`, `python -c
# 'pathlib.Path(...).write_text(...)'`, etc.) routed around the
# Edit/Write/MultiEdit-only gate. See me2resh/apexyard#151 + the
# _lib-detect-bash-write helper for the matcher details and design
# choice (false-negatives preferred over false-positives).
if [ "$TOOL_NAME" = "Bash" ]; then
  COMMAND=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)
  if [ -z "$COMMAND" ]; then
    exit 0
  fi

  # Source the bash-write detector. Library lives next to this hook.
  HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"
  if [ ! -f "$HOOK_DIR/_lib-detect-bash-write.sh" ]; then
    # Library missing — fall back to non-Bash behavior to avoid bricking
    # the hook entirely.
    exit 0
  fi
  # shellcheck source=/dev/null
  . "$HOOK_DIR/_lib-detect-bash-write.sh"
  for fn in _run_awk_or_fallback join_shell_continuations _join_shell_continuations_fallback; do
    if ! declare -F "$fn" >/dev/null 2>&1; then
      printf 'BLOCKED: missing required awk helper %s. Restore _lib-awk-fallback.sh and retry.\n' "$fn" >&2
      exit 2
    fi
  done

  if ! bash_command_appears_to_write "$COMMAND"; then
    # Read-only command — no gate.
    exit 0
  fi

  # Deletion-only (rm without any content-writing sibling) does not add repo
  # content, so it should not require a ticket (#569).
  if bash_command_is_deletion_only "$COMMAND"; then
    exit 0
  fi

  # Extract ALL write targets (#886) — not just the first. A command can
  # name more than one (`echo a > /tmp/x; echo b > src/app.ts`, `tee a b
  # c`); judging only the first let the rest slip past the gate whenever
  # the first happened to be exempt.
  ALL_TARGETS=$(bash_extract_write_targets "$COMMAND")

  if bash_command_has_unextractable_write "$COMMAND"; then
    _ratc_evaluate_target "" "Bash" || exit 2
  fi

  if [ -z "$ALL_TARGETS" ]; then
    # No target extractable at all — categorical fail-closed gate, same
    # as the pre-#886 empty-FILE_PATH behaviour (single call, FILE_PATH="").
    _ratc_evaluate_target "" "Bash"
    exit $?
  fi

  # AND semantics: the command as a whole passes only if EVERY extracted
  # target independently clears the gate. Stop at (and report) the first
  # target that doesn't — the overall verdict is already "block" at that
  # point, so there's nothing to gain from evaluating the rest.
  while IFS= read -r _tgt; do
    [ -z "$_tgt" ] && continue
    if ! _ratc_evaluate_target "$_tgt" "Bash"; then
      exit 2
    fi
  done <<< "$ALL_TARGETS"

  exit 0
fi

# Non-Bash tool call (Edit/Write/MultiEdit): a single, explicit file_path —
# no multi-target concern, one evaluation.
_ratc_evaluate_target "$FILE_PATH" "$TOOL_NAME"
exit $?
