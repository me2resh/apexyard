#!/bin/bash
# CLASS: CONTROL -- blocks repository-mutating git commands while a sanctioned
# review-class agent is active (me2resh/apexyard#1233, AgDR-0145). Worktree
# creation remains available for a path outside the ops fork and managed
# workspace so a reviewer can provision an isolated checkout after the
# active-reviewer marker is set (AgDR-0147, AgDR-0205 / #1509).
#
# WHO IS BLOCKED (me2resh/apexyard#1649, AgDR-0145 amendment): a review agent
# only. The harness sets agent_type on every sub-agent tool call; the shared
# helper review_caller_class (_lib-review-markers.sh) reads it. The orchestrator
# and build agents are never blocked, so reviews and builds run at the same
# time. A sub-agent with no type is blocked only while the session has a marker.
#
# The active-reviewer markers are written by the review skill immediately
# before Rex, Hakim, or Tariq is spawned: one file per review. When one exists,
# review-class work is in flight, so Bash git mutations by a review agent must
# be rejected before they can alter the reviewed branch or working tree. Read-only git commands
# remain available for evidence gathering and review submission.
#
# SESSION-SCOPED marker (me2resh/apexyard#1376): the marker path is keyed on
# CLAUDE_CODE_SESSION_ID via active_reviewer_marker_path (_lib-review-markers.sh),
# so this hook only ever sees the marker THIS session's own review wrote. A
# review running in a different session (a different worktree, a different
# terminal, on the same ops fork) can no longer block -- or, on the overwrite
# race the fixed shared path used to have, fail to block -- this session.

set -u

INPUT=$(cat)
COMMAND=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null || true)

HOOK_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)
if [ -f "$HOOK_DIR/_lib-review-markers.sh" ]; then
  # shellcheck source=/dev/null
  . "$HOOK_DIR/_lib-review-markers.sh"
fi
if [ -f "$HOOK_DIR/_lib-path-resolve.sh" ]; then
  # shellcheck source=/dev/null
  . "$HOOK_DIR/_lib-path-resolve.sh"
fi

# True when PATH is exactly BASE or a file under BASE.
_brrm_path_under() {
  local path="$1" base="$2"
  [ -n "$path" ] && [ -n "$base" ] || return 1
  case "$path" in
    "$base"|"$base"/*) return 0 ;;
  esac
  return 1
}

# First non-option path argument of one `git worktree add` segment. Empty on
# failure. Only fully spelled options from a fixed list are accepted. Git
# also reads grouped short options (-fb) and long-option prefixes (--reas),
# which would make this parser read the wrong word, so any other option
# fails the check (review of PR #1518).
_brrm_worktree_add_path_arg() {
  local seg="$1" rest skip=0
  rest=$(printf '%s' "$seg" | sed -E 's/^.*[[:space:]]worktree[[:space:]]+add([[:space:]]+|$)//')
  # The strict segment shape below allows no quotes or globbing characters.
  # shellcheck disable=SC2086
  set -f; set -- $rest; set +f
  while [ "$#" -gt 0 ]; do
    if [ "$skip" -eq 1 ]; then
      # An option value that looks like an option is ambiguous: fail.
      case "$1" in -*) return 1 ;; esac
      skip=0; shift; continue
    fi
    case "$1" in
      -b|-B|--reason) skip=1 ;;
      -f|--force|--detach|--checkout|--no-checkout|--lock|-q|--quiet|--track|--no-track|--guess-remote|--no-guess-remote|--orphan) ;;
      -*) return 1 ;;
      *) printf '%s' "$1"; return 0 ;;
    esac
    shift
  done
  return 1
}

# Physical path for ABS, whose tail may not exist yet. Empty on failure.
_brrm_real_path() {
  local abs="$1" dir tail="" parent
  if command -v _resolve_real_path >/dev/null 2>&1; then
    _resolve_real_path "$abs"
    return
  fi
  dir="$abs"
  while [ -n "$dir" ] && [ "$dir" != / ] && [ ! -d "$dir" ]; do
    if [ -z "$tail" ]; then tail=$(basename "$dir"); else tail=$(basename "$dir")/$tail; fi
    parent=$(dirname "$dir"); [ "$parent" = "$dir" ] && break; dir="$parent"
  done
  parent=$(cd "$dir" 2>/dev/null && pwd -P) || return 0
  if [ "$parent" = / ]; then printf '/%s' "$tail"; else printf '%s/%s' "$parent" "${tail:+$tail}"; fi
}

# Governed trees a review worktree must not land in: the ops fork, its
# workspace/, and the configured portfolio workspace (split-portfolio mode).
_brrm_governed_roots() {
  local root="$1" ws
  (cd "$root" 2>/dev/null && pwd -P) || printf '%s\n' "$root"
  printf '%s\n' "$root/workspace"
  ws=$(
    cd "$root" 2>/dev/null || exit 0
    # shellcheck source=/dev/null
    . "$root/.claude/hooks/_lib-read-config.sh" 2>/dev/null || exit 0
    # shellcheck source=/dev/null
    . "$root/.claude/hooks/_lib-portfolio-paths.sh" 2>/dev/null || exit 0
    portfolio_workspace_dir 2>/dev/null
  )
  [ -n "$ws" ] && printf '%s\n' "$ws"
}

# Check one `git worktree add` segment. BASE is the directory a relative path
# resolves against (empty when unknown). Return 0 when the new path is outside
# every governed tree; print the reason and return 2 otherwise.
_brrm_check_worktree_add_segment() {
  local seg="$1" root="$2" base="$3" path cdir abs resolved gov gov_real
  path=$(_brrm_worktree_add_path_arg "$seg") || path=""
  if [ -z "$path" ]; then
    echo "BLOCKED: review-class agent cannot alter worktrees during an active review (no literal worktree path found)." >&2
    return 2
  fi
  cdir=$(printf '%s' "$seg" | sed -nE 's/^[[:space:]]*git[[:space:]]+-C[[:space:]]+([^[:space:]]+)[[:space:]].*/\1/p')
  if [ -n "$cdir" ]; then
    case "$cdir" in /*) base="$cdir" ;; *) [ -n "$base" ] && base="$base/$cdir" ;; esac
  fi
  case "$path" in
    /*) abs="$path" ;;
    *)
      if [ -z "$base" ]; then
        echo "BLOCKED: review-class agent cannot resolve this worktree path during an active review. Use an absolute path." >&2
        return 2
      fi
      abs="$base/$path"
      ;;
  esac
  resolved=$(_brrm_real_path "$abs")
  if [ -z "$resolved" ]; then
    echo "BLOCKED: review-class agent cannot resolve this worktree path during an active review." >&2
    return 2
  fi
  # The resolver appends the missing tail literally. Git creates the missing
  # directories, so a . or .. in that tail can climb into a governed tree.
  case "/$resolved/" in
    */../*|*/./*)
      echo "BLOCKED: review-class agent cannot use . or .. after a missing directory in a worktree path during an active review." >&2
      return 2
      ;;
  esac
  while IFS= read -r gov; do
    [ -n "$gov" ] || continue
    gov_real=$(_brrm_real_path "$gov")
    for g in "$gov" "$gov_real"; do
      [ -n "$g" ] || continue
      if _brrm_path_under "$resolved" "$g" || { case "$abs" in *..*) false ;; *) _brrm_path_under "$abs" "$g" ;; esac; }; then
        echo "BLOCKED: review-class agent cannot create a worktree inside the ops fork or a managed workspace during an active review." >&2
        return 2
      fi
    done
  done < <(_brrm_governed_roots "$root")
  # Compare by file identity too, so a case variant on a case-insensitive
  # file system cannot name a governed directory by another spelling.
  # Read the governed roots once, not once per ancestor.
  # Walk from the resolved physical path. The raw path can hold `..`, and
  # dirname on it would climb lexically into the wrong directory.
  local anc="$resolved" govs parent
  govs=$(_brrm_governed_roots "$root")
  while [ -n "$anc" ] && [ "$anc" != / ] && [ ! -e "$anc" ]; do parent=$(dirname "$anc"); [ "$parent" = "$anc" ] && break; anc="$parent"; done
  while [ -n "$anc" ]; do
    while IFS= read -r gov; do
      [ -n "$gov" ] && [ -e "$gov" ] || continue
      if [ "$anc" -ef "$gov" ]; then
        echo "BLOCKED: review-class agent cannot create a worktree inside the ops fork or a managed workspace during an active review." >&2
        return 2
      fi
    done <<<"$govs"
    [ "$anc" = / ] && break
    parent=$(dirname "$anc"); [ "$parent" = "$anc" ] && break; anc="$parent"
  done
  return 0
}

# Validate every `git worktree add` segment in CMD. Print CMD with each of
# those segments replaced by `true`, so the checks after this still read every
# other segment. Return 2 after a message on any doubt (me2resh/apexyard#1509,
# AgDR-0205). A segment must be a literal, single-line `git [-C dir] worktree
# add ...` with no quotes, expansions, environment prefix or other git global
# option: `-c core.hooksPath=...` or a GIT_CONFIG_* prefix can run code on
# checkout.
_brrm_scope_worktree_adds() {
  local cmd="$1" root="$2" rest seg sep out="" base="$PWD"
  local split_re='^([^;&|]*)(&&|\|\||;|\||&)(.*)$'
  local wt_re='(^|[[:space:]])worktree[[:space:]]+add([[:space:]]|$)'
  local shape_re='^[[:space:]]*git([[:space:]]+-C[[:space:]]+[A-Za-z0-9_./@:+-]+)?[[:space:]]+worktree[[:space:]]+add([[:space:]]+[A-Za-z0-9_./@:^+=-]+)*[[:space:]]*$'
  # The splitter below is not linear in the command length. This hook runs in
  # the same dispatcher as the merge gates, and a gate that times out does
  # not block, so refuse a long command that holds a worktree add (Hakim,
  # review of PR #1518). Reviewers use short, literal commands.
  if [ "${#cmd}" -gt 8192 ]; then
    echo "BLOCKED: review-class agent may run git worktree add only in a command of 8192 characters or fewer during an active review." >&2
    return 2
  fi
  case "$cmd" in
    *$'\n'*)
      echo "BLOCKED: review-class agent must run git worktree add as a single-line command during an active review." >&2
      return 2
      ;;
  esac
  # A relative path resolves against the working directory only in the
  # first segment, where no earlier command on the line can have changed
  # directory. After that the base is unknown, so a relative path is blocked.
  # A list of directory-changing words could not see \cd, "cd", eval or a
  # variable (review of PR #1518).
  rest="$cmd"
  while :; do
    if [[ $rest =~ $split_re ]]; then
      seg=${BASH_REMATCH[1]} sep=${BASH_REMATCH[2]} rest=${BASH_REMATCH[3]}
    else
      seg=$rest sep="" rest=""
    fi
    if [[ $seg =~ $wt_re ]]; then
      if ! [[ $seg =~ $shape_re ]]; then
        echo "BLOCKED: review-class agent may run only a literal 'git [-C dir] worktree add <path> <commit>' during an active review." >&2
        return 2
      fi
      _brrm_check_worktree_add_segment "$seg" "$root" "$base" || return 2
      seg=" true "
    fi
    # Rebuild with ` ; ` between segments. The later checks recognise `;`
    # before git, but not a lone `&` (background), so keeping `&` would hide
    # the next segment from them (review of PR #1518).
    base=""
    if [ -n "$sep" ]; then out="$out$seg ; "; else out="$out$seg"; break; fi
  done
  printf '%s' "$out"
}

# If the hook cannot parse the tool payload, do not invent a block when there
# is no active review. With an active marker, fail closed for payloads that
# visibly contain a git mutation.
ROOT="${APEXYARD_REVIEW_OPS_ROOT:-}"
if [ -z "$ROOT" ] || [ ! -d "$ROOT/.claude/session" ]; then
  ROOT=$(git rev-parse --show-toplevel 2>/dev/null || true)
  while [ -n "$ROOT" ] && [ "$ROOT" != / ]; do
    if [ -f "$ROOT/.apexyard-fork" ] || { [ -f "$ROOT/onboarding.yaml" ] && [ -f "$ROOT/apexyard.projects.yaml" ]; }; then
      break
    fi
    parent=$(dirname "$ROOT"); [ "$parent" = "$ROOT" ] && break; ROOT="$parent"
  done
fi

[ -n "$ROOT" ] || exit 0

# Who is calling? The harness sets agent_type on a sub-agent call (AgDR-0145
# amendment, me2resh/apexyard#1649). Only a review agent is locked. The
# orchestrator (main thread) and build agents are never blocked, so reviews
# and builds run at the same time. A sub-agent with no type is locked only
# while this session has an active-reviewer marker. An unreadable payload
# fails closed while a marker exists.
CALLER_CLASS=main
LIB_MISSING=0
if command -v review_caller_class >/dev/null 2>&1; then
  CALLER_CLASS=$(review_caller_class "$INPUT" "$ROOT")
else
  # The lib is missing. Fail closed (me2resh/apexyard#1649, review of PR 1651):
  # a payload whose top-level agent_type is a review agent is treated as a
  # reviewer and locked even with no marker. Any other caller keeps the old
  # behaviour: locked while any marker exists.
  LIB_MISSING=1
  CALLER_CLASS=unparsable
  _brrm_type=$(printf '%s' "$INPUT" | jq -r '.agent_type // empty' 2>/dev/null || true)
  # This list must equal REVIEW_AGENT_SLUGS in _lib-review-markers.sh. A test checks it.
  # Config types cannot apply without the lib. This fallback is built-in only by design.
  case "$_brrm_type" in
    code-reviewer|security-reviewer|solution-architect) CALLER_CLASS=reviewer ;;
  esac
fi
case "$CALLER_CLASS" in
  reviewer|unparsable) ;;
  *) exit 0 ;;
esac

if command -v active_reviewer_marker_path >/dev/null 2>&1; then
  ACTIVE=$(active_reviewer_marker_path "$ROOT")
else
  # Defensive fallback if the lib is missing -- pre-#1376 fixed path, so a
  # broken install fails no worse than it did before this change.
  ACTIVE="$ROOT/.claude/session/active-reviewer"
fi

# True when this session has any active-reviewer marker: one per review, or
# the legacy single file kept readable during the transition.
_brrm_has_marker() {
  if [ "$LIB_MISSING" -eq 1 ]; then
    [ "$CALLER_CLASS" = reviewer ] && return 0
    [ -f "$ACTIVE" ] && return 0
    local _f
    for _f in "$ROOT"/.claude/session/active-reviewer.* "$ROOT"/.claude/session/active-reviewers/*/*; do
      [ -f "$_f" ] && return 0
    done
    return 1
  fi
  if command -v active_reviewer_any_marker >/dev/null 2>&1; then
    active_reviewer_any_marker "$ROOT"
  else
    [ -f "$ACTIVE" ]
  fi
}

# ADVISORY ONLY (me2resh/apexyard#1400 security re-review, LOW 3): a session
# with an id resolves ACTIVE to the session-suffixed path and never falls
# back to the bare legacy path once that id exists (AgDR-0166). A caller that
# still writes the literal `.claude/session/active-reviewer` string -- a
# prompt or doc that predates the #1376 fix, or a stale write left over from
# before an upgrade -- arms no lock for this session: this hook silently
# never reads that file, so a reviewing session's own git mutations are not
# blocked, without any message saying why. This warning names that state on
# stderr. It does not gate on the legacy file -- the session-scoped check
# above and below remains the only thing that blocks.
LEGACY_ACTIVE="$ROOT/.claude/session/active-reviewer"
SID="${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}"

# Remove confirmed heredoc bodies before inspecting command text. Review prose
# often mentions git verbs; only the command portion should be classified.
if [ -f "$HOOK_DIR/_lib-strip-heredoc.sh" ]; then
  # shellcheck source=/dev/null
  . "$HOOK_DIR/_lib-strip-heredoc.sh"
  COMMAND=$(strip_heredoc_bodies "$COMMAND")
fi

# A git subcommand is mutating when it can change the index, worktree, refs, or
# remote. The command-position anchor avoids matching quoted review prose such
# as `echo 'git commit is forbidden'`. Options such as `git -C repo commit` are
# accepted by the middle token span.
MUTATING='add|commit|push|restore|reset|stash|clean|checkout|checkout-index|switch|mv|rm|rebase|cherry-pick|merge|update-ref|fetch|apply|revert|am|bisect|replace|filter-branch|gc|init|repack|prune|fast-import|pull|read-tree|write-tree|commit-tree|update-index|index-pack|pack-refs|mktag|mktree|clone|init-db|stage|subtree|replay'

# ADVISORY ONLY (me2resh/apexyard#1400, narrowed in #1408): when this session
# resolves a scoped marker path but only a legacy shared file exists on disk,
# mutations are not blocked. Name that fail-open state on stderr, but only when
# the Bash payload is a git mutation -- read-only commands such as `ls` must
# stay silent (the legacy file is irrelevant to them).
if ! _brrm_has_marker && [ -n "$SID" ] && [ "$ACTIVE" != "$LEGACY_ACTIVE" ] && [ -f "$LEGACY_ACTIVE" ]; then
  _legacy_advise=0
  if [ -z "$COMMAND" ]; then
    if printf '%s' "$INPUT" | grep -qE '(^|[^[:alnum:]_-])git[[:space:]]+([^;&|]*[[:space:]])?(add|commit|push|restore|reset|stash|clean|checkout|switch|mv|rm|rebase|cherry-pick|merge|tag|branch)([[:space:];|&]|$)'; then
      _legacy_advise=1
    fi
  elif printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?(${MUTATING})([[:space:];|&]|$)"; then
    _legacy_advise=1
  fi
  if [ "$_legacy_advise" -eq 1 ]; then
    echo "ADVISORY: a legacy shared active-reviewer marker exists at $LEGACY_ACTIVE, but this session ($SID) reads only $ACTIVE. A writer that used the bare legacy path arms no mutation lock for this session. Resolve the marker path through active_reviewer_marker_path instead of the literal string." >&2
  fi
  exit 0
fi

_brrm_has_marker || exit 0

if [ -z "$COMMAND" ]; then
  if printf '%s' "$INPUT" | grep -qE '(^|[^[:alnum:]_-])git[[:space:]]+([^;&|]*[[:space:]])?(add|commit|push|restore|reset|stash|clean|checkout|switch|mv|rm|rebase|cherry-pick|merge|tag|branch)([[:space:];|&]|$)'; then
    echo "BLOCKED: review-class agent cannot mutate the repository while an active review is in flight; use read-only git commands and report findings." >&2
    exit 2
  fi
  exit 0
fi

# `git worktree add` may provision an isolated checkout outside the ops fork
# and managed workspace (AgDR-0147, AgDR-0205 / #1509). The MUTATING list below
# would otherwise treat `worktree add` as `git add`, so this branch must handle
# every worktree-add form before that catch-all. Paths inside ROOT or
# ROOT/workspace stay blocked. Lock, move, prune, remove, repair, and unlock
# remain blocked because they alter existing worktree state.
# This runs before every other check, so that each one reads the rewritten
# command, where segments are joined by ` ; ` (review of PR #1518).
if printf '%s' "$COMMAND" | grep -qE '(^|&&|\|\||;|\|)[[:space:]]*([[:alnum:]_]+=[^[:space:];|&]+[[:space:]]+)*git[[:space:]]+([^;&|]*[[:space:]])?worktree[[:space:]]+add([[:space:];|&]|$)'; then
  COMMAND=$(_brrm_scope_worktree_adds "$COMMAND" "$ROOT") || exit 2
fi
# `git remote get-url` and `git remote -v` are read-only operations used to
# resolve the review host. Block only remote subcommands that change remotes.
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?remote[[:space:]]+(add|remove|set-url|rename|prune|update|set-branches|set-head)([[:space:];|&]|$)"; then
  echo "BLOCKED: review-class agent is read-only while an active review is in flight. Do not mutate repository remotes; report the finding to the orchestrator." >&2
  exit 2
fi

# These commands have read-only subcommands that reviewers use for evidence;
# block their write-capable forms while preserving the read forms.
# Classify each branch/tag/hash-object segment independently. Consume only
# values of known listing options; a remaining name can create a ref.
_brrm_read_git_form() {
  local verb="$1" arg skip=0 list=0
  shift
  while [ "$#" -gt 0 ]; do
    arg="$1"; shift
    if [ "$skip" = 1 ]; then
      case "$arg" in -*) return 1 ;; esac
      skip=0; continue
    elif [ "$skip" = optional ]; then
      skip=0
      case "$arg" in -*) ;; *) continue ;; esac
    fi
    case "$verb:$arg" in
      branch:-a|branch:-r|branch:--all|branch:--remotes|branch:--show-current|branch:-v|branch:-vv|branch:--verbose) ;;
      branch:--list|branch:-l) list=1 ;;
      tag:-n|tag:-n[0-9]*) ;;
      tag:-l|tag:--list) list=1 ;;
      branch:--contains|branch:--no-contains|branch:--merged|branch:--no-merged|tag:--contains) skip=optional; list=1 ;;
      branch:--points-at|tag:--points-at) skip=1; list=1 ;;
      branch:--sort|branch:--format|tag:--sort|tag:--format) skip=1 ;;
      branch:--contains=*|branch:--no-contains=*|branch:--merged=*|branch:--no-merged=*|branch:--points-at=*|branch:--sort=*|branch:--format=*|tag:--contains=*|tag:--points-at=*|tag:--sort=*|tag:--format=*) ;;
      hash-object:-w|hash-object:--stdin-paths) return 1 ;;
      hash-object:--path) skip=1 ;;
      hash-object:--stdin|hash-object:--no-filters|hash-object:--literally|hash-object:--path=*) ;;
      hash-object:-t) skip=1 ;;
      hash-object:-*) return 1 ;;
      hash-object:*) ;;
      *) case "$arg" in -*) return 1 ;; esac; [ "$list" = 1 ] || return 1 ;;
    esac
  done
  [ "$skip" != 1 ]
}
# Split only shell separators outside quotes. Keep redirects and quoted text
# intact, and never rewrite COMMAND: later mutation checks need the original.
_brrm_segments() {
  printf '%s' "$1" | awk '
  BEGIN { q=""; s=""; esc=0 }
  {
    if(NR>1) text=text "\n"
    text=text $0
  }
  END {
    for(i=1;i<=length(text);i++) {
      c=substr(text,i,1); n=substr(text,i+1,1); p=substr(text,i-1,1)
      if(esc) {s=s c; esc=0; continue}
      if(c=="\\" && q!="\047") {s=s c; esc=1; continue}
      if(q!="") {s=s c; if(c==q) q=""; continue}
      if(c=="\047" || c=="\"") {q=c; s=s c; continue}
      if(c=="#" && (s=="" || p ~ /[ \t]/)) {
        while(i<=length(text) && substr(text,i,1)!="\n") i++
        c="\n"; n=""
      }
      if(c==";" || c=="\n" || c=="|" ||
         (c=="&" && p!="<" && p!=">" && n!=">")) {
        printf "%s%c",s,0; s=""
        if((c=="&" || c=="|") && n==c) i++
      } else s=s c
    }
    printf "%s%c",s,0
  }'
}
while IFS= read -r -d '' _brrm_seg; do
  _brrm_ref_re='^[[:space:]]*git[[:space:]]+((-C|-c)[[:space:]]+[^[:space:]]+[[:space:]]+|--(git-dir|work-tree)=[^[:space:]]+[[:space:]]+|(--no-pager|-P|--bare)[[:space:]]+)*(branch|tag|hash-object)([[:space:]]|$)'
  if [[ $_brrm_seg =~ $_brrm_ref_re ]]; then
    _brrm_verb=${BASH_REMATCH[5]}
    _brrm_args=${_brrm_seg#*"${BASH_REMATCH[0]}"}
    # Redirects do not name refs. Remove their operators and literal targets
    # only in this classification view; downstream checks retain COMMAND.
    _brrm_args=$(printf '%s' "$_brrm_args" | sed -E 's/(^|[[:space:]])([0-9]*[<>][<>]?\&?|\&>)[[:space:]]*[^[:space:]]+/ /g')
    set -f
    # shellcheck disable=SC2086
    _brrm_read_git_form "$_brrm_verb" $_brrm_args
    _brrm_rc=$?
    set +f
    if [ "$_brrm_rc" != 0 ]; then
      echo "BLOCKED: review-class agent cannot create or alter refs or objects during an active review." >&2
      exit 2
    fi
  fi
done < <(_brrm_segments "$COMMAND")
# Judge each `git ... config` segment alone, so that a read in one segment
# cannot cover a write in the next. A read may name a scope or display option
# before the read action, for example `git config --local --get-regexp x`, and
# may use the `get` and `list` subcommands of newer Git (#1840).
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?config([[:space:]]|$)"; then
  _brrm_cfg_seg_re='^[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?config([[:space:]]|$)'
  _brrm_cfg_read_re='config([[:space:]]+(--(local|global|system|worktree|show-origin|show-scope|name-only|includes|no-includes|null)|-z))*[[:space:]]+(-{1,2}(get|get-all|get-regexp|get-urlmatch|list|show-origin|show-scope|name-only|includes|null)|-l|get|list)([[:space:]]|$)'
  _brrm_cfg_found=0
  while IFS= read -r _brrm_seg; do
    [[ $_brrm_seg =~ $_brrm_cfg_seg_re ]] || continue
    _brrm_cfg_found=1
    if ! [[ $_brrm_seg =~ $_brrm_cfg_read_re ]]; then
      echo "BLOCKED: review-class agent cannot change Git configuration during an active review." >&2
      exit 2
    fi
  done < <(printf '%s\n' "$COMMAND" | tr ';&|' '\n\n\n')
  if [ "$_brrm_cfg_found" -eq 0 ]; then
    echo "BLOCKED: review-class agent cannot change Git configuration during an active review." >&2
    exit 2
  fi
fi
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?reflog([[:space:]]|$)([^;&|]*[[:space:]])?(expire|delete|drop)([[:space:];|&]|$)"; then
  echo "BLOCKED: review-class agent cannot alter reflogs during an active review." >&2
  exit 2
fi
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?notes([[:space:]]|$)([^;&|]*[[:space:]])?(add|append|copy|edit|merge|prune|remove|rewrite|strip)([[:space:];|&]|$)"; then
  echo "BLOCKED: review-class agent cannot alter Git notes during an active review." >&2
  exit 2
fi
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?worktree([[:space:]]|$)([^;&|]*[[:space:]])?(lock|move|prune|remove|repair|unlock)([[:space:];|&]|$)"; then
  echo "BLOCKED: review-class agent cannot alter worktrees during an active review." >&2
  exit 2
fi

if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?submodule([[:space:]]|$)" && \
   ! printf '%s' "$COMMAND" | grep -qE "git([^;&|]*[[:space:]])submodule[[:space:]]+(status|summary)([[:space:];|&]|$)"; then
  echo "BLOCKED: review-class agent cannot change submodules during an active review." >&2
  exit 2
fi
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?sparse-checkout([[:space:]]|$)" && \
   ! printf '%s' "$COMMAND" | grep -qE "git([^;&|]*[[:space:]])sparse-checkout[[:space:]]+list([[:space:];|&]|$)"; then
  echo "BLOCKED: review-class agent cannot change sparse-checkout state during an active review." >&2
  exit 2
fi
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?format-patch([[:space:]]|$)" && \
   ! printf '%s' "$COMMAND" | grep -qE "git([^;&|]*[[:space:]])format-patch([^;&|]*[[:space:]])--stdout([[:space:];|&]|$)"; then
  echo "BLOCKED: review-class agent cannot write patch files during an active review." >&2
  exit 2
fi
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?rerere([[:space:]]|$)([^;&|]*[[:space:]])?(forget|clear)([[:space:];|&]|$)"; then
  echo "BLOCKED: review-class agent cannot alter rerere state during an active review." >&2
  exit 2
fi
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?maintenance([[:space:]]|$)([^;&|]*[[:space:]])?(run|start|stop|register|unregister|start)([[:space:];|&]|$)"; then
  echo "BLOCKED: review-class agent cannot alter maintenance state during an active review." >&2
  exit 2
fi
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?fast-export([^;&|]*[[:space:]])--export-marks(=|[[:space:]])"; then
  echo "BLOCKED: review-class agent cannot write fast-export marks during an active review." >&2
  exit 2
fi
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\|\||;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?archive([^;&|]*[[:space:]])(-o=|-o[^[:space:];|&]+|-o[[:space:]]|--output=|--output[[:space:]])"; then
  echo "BLOCKED: review-class agent cannot write archive output during an active review." >&2
  exit 2
fi
if printf '%s' "$COMMAND" | grep -qE "(^|&&|\\|\\||;|\\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?(${MUTATING})([[:space:];|&]|$)"; then
  echo "BLOCKED: review-class agent is read-only while an active review is in flight. Do not stage, commit, push, restore, stash, or otherwise mutate the repository; report the finding to the orchestrator." >&2
  exit 2
fi

exit 0
