#!/bin/bash
# _lib-review-markers.sh — single source of truth for review-marker path
# construction.
#
# WHY THIS EXISTS
# ---------------
# Review markers (.claude/session/reviews/<qualifier>-<role>.approved) were
# previously keyed by bare PR number, e.g. `429-rex.approved`. Because PR
# numbers are per-repository and routinely overlap across managed repos, two
# repos could each have a PR #429 whose markers shared the same filename —
# a (repo, pr) collision hazard.
#
# This library encodes the repo in every marker path using the scheme:
#
#   <owner>__<repo>__<pr>-<role>.approved
#
# Double-underscore is the separator because GitHub owner/repo slugs use only
# [a-zA-Z0-9._-] — they never contain `__`. Splitting on `__` reliably
# recovers the three components. See docs/agdr/AgDR-0060-review-marker-repo-qualifier.md.
#
# FUNCTIONS
# ---------
#   review_marker_path <owner/repo> <pr> <role>
#       Returns the absolute path to the marker file, anchored at the
#       resolved MARKER_HOME/.claude/session/reviews/ directory. Exits with
#       a non-zero status and an error message if required args are missing.
#       Does NOT create the directory — callers must `mkdir -p` as needed.
#
#   review_markers_dir <marker_home>
#       Returns the absolute path to the reviews directory:
#       <marker_home>/.claude/session/reviews
#
#   review_body_dir <marker_home>
#   review_body_path <owner/repo> <pr> <role> [marker_home]
#       The sanctioned review-body folder and one body file in it. A review
#       agent writes its body there with the Write tool (#1840, AgDR-0266).
#
#   review_validate_rex_body <body_file>
#       Exit 0 when the Rex review body has the required Output Format
#       headings. Exit 1 otherwise. Does not write a marker.
#
#   review_validate_body <rex|tariq|pr|agdr> <body_file> [pr_sections]
#       Check the selected artifact profile. On failure,
#       REVIEW_VALIDATION_MISSING lists missing PR requirements.
#
#   review_write_rex_approved <body_file> <sha> <marker_path>
#       Validate the body, require a **APPROVED** verdict line and a
#       matching Reviewed commit footer SHA, then write the bare SHA
#       plus newline. See AgDR-0161 / me2resh/apexyard#1322.
#
# USAGE (in a hook or skill)
# --------------------------
#   . "$(dirname "$0")/_lib-review-markers.sh"
#   # ... resolve MARKER_HOME as usual via _lib-ops-root.sh ...
#   MARKER_HOME="${OPS_ROOT:-${REPO_ROOT:-.}}"
#   REX_MARKER=$(review_marker_path "owner/repo" "$PR_NUMBER" rex)
#
# SOURCE GUARD
# ------------
# Idempotent: sourcing more than once is a no-op (standard _lib pattern).

[ -n "${_LIB_REVIEW_MARKERS_SOURCED:-}" ] && return 0
_LIB_REVIEW_MARKERS_SOURCED=1

# review_markers_dir <marker_home>
# Returns the path: <marker_home>/.claude/session/reviews
review_markers_dir() {
  local marker_home="${1:-.}"
  printf '%s/.claude/session/reviews' "$marker_home"
}

# review_marker_path <owner/repo> <pr> <role> [marker_home]
#
# Args:
#   owner/repo  — the fully-qualified GitHub repo (e.g. "me2resh/apexyard").
#                 Slashes are sanitised to double-underscores in the filename.
#   pr          — the PR number (integer)
#   role        — the marker role: rex | ceo | design | architecture
#   marker_home — optional; defaults to $MARKER_HOME if set, then "." as last
#                 resort. Callers that have already resolved the ops fork root
#                 via _lib-ops-root.sh should pass it explicitly.
#
# Output (stdout): the absolute marker file path.
# Exit code: 0 on success; 1 if required args are missing (with stderr msg).
review_marker_path() {
  local repo="${1:-}"
  local pr="${2:-}"
  local role="${3:-}"
  local marker_home="${4:-${MARKER_HOME:-.}}"

  if [ -z "$repo" ] || [ -z "$pr" ] || [ -z "$role" ]; then
    echo "_lib-review-markers.sh: review_marker_path requires <owner/repo> <pr> <role>" >&2
    return 1
  fi

  # Sanitise: replace every '/' with '__' so the repo slug is flat-file safe.
  local safe_repo
  safe_repo=$(printf '%s' "$repo" | tr '/' '_' | sed 's/_/__/g; s/____/__/g')
  # The tr+sed above can double the underscores incorrectly for repos that
  # already use underscores. Use a single, cleaner transformation instead:
  # replace ALL '/' with the two-char string '__'.
  safe_repo=$(printf '%s' "$repo" | sed 's|/|__|g')

  local reviews_dir
  reviews_dir=$(review_markers_dir "$marker_home")

  printf '%s/%s__%s-%s.approved' "$reviews_dir" "$safe_repo" "$pr" "$role"
}

# review_body_dir <marker_home>
# The one folder where a review agent may write with the Write tool
# (me2resh/apexyard#1840, AgDR-0266): <marker_home>/.claude/session/reviews/bodies
review_body_dir() {
  printf '%s/bodies' "$(review_markers_dir "${1:-.}")"
}

# review_body_path <owner/repo> <pr> <role> [marker_home]
# The review-body file for one review, in review_body_dir. The name uses the
# marker qualifier with a .md suffix, for example
# <home>/.claude/session/reviews/bodies/me2resh__apexyard__42-rex.md.
# limit-reviewer-writes.sh lets a review agent write only in that folder.
review_body_path() {
  local repo="${1:-}" pr="${2:-}" role="${3:-}"
  local marker_home="${4:-${MARKER_HOME:-.}}" safe_repo safe_pr safe_role
  if [ -z "$repo" ] || [ -z "$pr" ] || [ -z "$role" ]; then
    echo "_lib-review-markers.sh: review_body_path requires <owner/repo> <pr> <role>" >&2
    return 1
  fi
  safe_repo=$(printf '%s' "$repo" | sed 's#/#__#' | tr -c 'A-Za-z0-9._-' '_')
  safe_pr=$(printf '%s' "$pr" | tr -c '0-9' '_')
  safe_role=$(printf '%s' "$role" | tr -c 'A-Za-z0-9._-' '_')
  printf '%s/%s__%s-%s.md' "$(review_body_dir "$marker_home")" "$safe_repo" "$safe_pr" "$safe_role"
}

# ---------------------------------------------------------------------------
# ACTIVE-REVIEWER MARKER PATH — session-scoped (me2resh/apexyard#1376)
# ---------------------------------------------------------------------------
#
# Before this fix, .claude/session/active-reviewer was ONE fixed path shared
# by every Claude Code session and worktree on the same ops fork. A review
# running in session B set that one file, and block-reviewer-repo-mutation.sh
# read it from EVERY session — so session A's unrelated `git commit` was
# blocked by a review it had no part in. Two concurrent reviews (different
# sessions) also overwrote each other's marker, and the first to finish
# deleted the file out from under the other's still-running review.
#
# active_reviewer_marker_path scopes the marker filename to the session that
# wrote it, so a review in one session can be read only by hooks running in
# that SAME session — never granting, and never blocking, mutations in any
# other session.
#
# active_reviewer_marker_path [marker_home] [session_id] [repo pr kind]
#
# Args:
#   marker_home — the ops-fork root (or "." when unresolved). Defaults to ".".
#   session_id  — defaults to $CLAUDE_CODE_SESSION_ID. When both this arg and
#                 the env var are empty, the function falls back to the
#                 pre-#1376 FIXED path (no session suffix). This is the safe
#                 fallback for callers that legitimately have no Claude Code
#                 session at all — a standalone git-native hook, CI, or a
#                 bare test-harness invocation.
#   repo pr kind — optional (me2resh/apexyard#1649, AgDR-0145 amendment).
#                 When all three are given, the function returns the
#                 PER-REVIEW marker path:
#                   <home>/.claude/session/active-reviewers/<sid>/<repo>__<pr>-<kind>
#                 One file per review, so two reviews in one session never
#                 overwrite each other and each review clears only its own.
#                 With fewer than three, the function returns the legacy
#                 single-file path, which readers still honour during the
#                 transition (see active_reviewer_any_marker).
#
# Output (stdout): the absolute marker path.
active_reviewer_marker_path() {
  local marker_home="${1:-.}"
  local sid="${2:-${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}}"
  local repo="${3:-}" pr="${4:-}" kind="${5:-}"
  local base="${marker_home}/.claude/session/active-reviewer"

  if [ -n "$repo" ] && [ -n "$pr" ] && [ -n "$kind" ]; then
    local d safe_repo safe_kind safe_pr
    d=$(active_reviewers_dir "$marker_home" "$sid")
    safe_repo=$(printf '%s' "$repo" | sed 's#/#__#' | tr -c 'A-Za-z0-9._-' '_')
    safe_pr=$(printf '%s' "$pr" | tr -c '0-9' '_')
    safe_kind=$(printf '%s' "$kind" | tr -c 'A-Za-z0-9._-' '_')
    printf '%s/%s__%s-%s' "$d" "$safe_repo" "$safe_pr" "$safe_kind"
    return 0
  fi

  if [ -z "$sid" ]; then
    printf '%s' "$base"
    return 0
  fi

  # Sanitise: a session id is expected to already be a safe token (the
  # harness's own id), but never trust it as a bare path component. Collapse
  # anything outside [A-Za-z0-9._-] to '_' so the result can never contain a
  # '/' (or other separator) and escape the .claude/session/ directory.
  local safe_sid
  safe_sid=$(printf '%s' "$sid" | tr -c 'A-Za-z0-9._-' '_')
  printf '%s.%s' "$base" "$safe_sid"
}

# active_reviewers_dir [marker_home] [session_id]
# The directory that holds this session's per-review markers.
active_reviewers_dir() {
  local marker_home="${1:-.}"
  local sid="${2:-${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}}"
  local safe_sid
  safe_sid=$(printf '%s' "${sid:-nosession}" | tr -c 'A-Za-z0-9._-' '_')
  printf '%s/.claude/session/active-reviewers/%s' "$marker_home" "$safe_sid"
}

# active_reviewer_marker_files [marker_home] [session_id]
# Prints every active-reviewer marker file for this session, one per line:
# the per-review files first, then the legacy single file when it exists.
active_reviewer_marker_files() {
  local marker_home="${1:-.}" sid="${2:-${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}}"
  local d f legacy
  d=$(active_reviewers_dir "$marker_home" "$sid")
  if [ -d "$d" ]; then
    for f in "$d"/*; do
      [ -f "$f" ] && printf '%s\n' "$f"
    done
  fi
  legacy=$(active_reviewer_marker_path "$marker_home" "$sid")
  [ -f "$legacy" ] && printf '%s\n' "$legacy"
  return 0
}

# active_reviewer_any_marker [marker_home] [session_id]
# Exit 0 when this session has at least one active-reviewer marker (per-review
# or legacy single file).
active_reviewer_any_marker() {
  local first
  first=$(active_reviewer_marker_files "$@" | head -n 1)
  [ -n "$first" ]
}

# Capture this library's directory only under bash, as _lib-read-config.sh does.
_REVIEW_MARKERS_LIB_DIR=""
if [ -n "${BASH_VERSION:-}" ]; then
  _REVIEW_MARKERS_LIB_DIR=$(cd "$(dirname "${BASH_SOURCE[0]:-}")" 2>/dev/null && pwd) || true
fi

# review_agent_extra_slugs
# Print validated extra types. Config can only add to the fixed built-ins.
# Missing, empty, or malformed values leave the built-in list unchanged.
review_agent_extra_slugs() {
  local slug extras
  if ! command -v config_get >/dev/null 2>&1; then
    if [ -n "$_REVIEW_MARKERS_LIB_DIR" ] && [ -r "$_REVIEW_MARKERS_LIB_DIR/_lib-read-config.sh" ]; then
      # shellcheck source=/dev/null
      . "$_REVIEW_MARKERS_LIB_DIR/_lib-read-config.sh" 2>/dev/null || true
    fi
  fi
  command -v config_get >/dev/null 2>&1 || return 0
  extras=$(config_get '.review_markers.extra_review_agents | select(type == "array") | .[] | select(type == "string") | select(contains("\n") | not)' 2>/dev/null) || extras=""
  while IFS= read -r slug; do
    case "$slug" in
      ""|[!A-Za-z0-9]*|*[!A-Za-z0-9._:-]*) continue ;;
    esac
    printf '%s\n' "$slug"
  done <<EOF_EXTRAS
$extras
EOF_EXTRAS
  return 0
}

# review_agent_slug_match <agent_type>
# Match exact types in the union of fixed built-ins and validated config extras.
# Config can only add types. Empty or malformed values cannot remove built-ins.
REVIEW_AGENT_SLUGS="code-reviewer security-reviewer solution-architect"
review_agent_slug_match() {
  local t="${1:-}" slug extras
  [ -n "$t" ] || return 1
  for slug in $REVIEW_AGENT_SLUGS; do
    [ "$t" = "$slug" ] && return 0
  done
  extras=$(review_agent_extra_slugs)
  while IFS= read -r slug; do
    [ -n "$slug" ] && [ "$t" = "$slug" ] && return 0
  done <<EOF_EXTRAS
$extras
EOF_EXTRAS
  return 1
}

# review_caller_class <hook_input_json> [marker_home]
#
# Trust root (AgDR-0145 amendment, me2resh/apexyard#1649): the harness sets
# agent_type on every tool call made inside a sub-agent, and sets neither
# agent_type nor agent_id on a main-thread call. The values were captured
# live; see tests/fixtures/pretooluse-payloads/.
#
# Prints one word:
#   reviewer      agent_type is in the review allowlist, or the call is from a
#                 sub-agent with NO type and this session has an active marker
#   other-agent   a typed sub-agent that is not a review agent (build agent,
#                 general-purpose, ...); never blocked by the review lock
#   untyped-agent a sub-agent with no type and no active marker in this session
#   main          the orchestrator (neither agent_type nor agent_id)
#   unparsable    no jq, or the payload is not JSON. The mutation lock fails
#                 closed here when a marker exists; other hooks treat it as main.
review_caller_class() {
  local input="${1:-}" home="${2:-}" atype aid sid
  if ! command -v jq >/dev/null 2>&1 || ! printf '%s' "$input" | jq -e . >/dev/null 2>&1; then
    printf 'unparsable'
    return 0
  fi
  atype=$(printf '%s' "$input" | jq -r '.agent_type // empty' 2>/dev/null || true)
  aid=$(printf '%s' "$input" | jq -r '.agent_id // empty' 2>/dev/null || true)
  if [ -n "$atype" ]; then
    if review_agent_slug_match "$atype"; then printf 'reviewer'; else printf 'other-agent'; fi
    return 0
  fi
  if [ -n "$aid" ]; then
    sid="${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}"
    [ -n "$sid" ] || sid=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null || true)
    if [ -n "$home" ] && active_reviewer_any_marker "$home" "$sid"; then
      printf 'reviewer'
    else
      printf 'untyped-agent'
    fi
    return 0
  fi
  printf 'main'
}

# pr_base_repo <pr> <repo>
#
# Echoes the PR/MR's BASE (host) repo as "owner/repo" — the repo the PR *lives
# on* and is numbered against. This is the canonical key for approval markers
# (me2resh/apexyard#765).
#
# WHY THE BASE REPO IS CANONICAL
# ------------------------------
# The merge gates (block-unreviewed-merge.sh, require-architecture-review.sh,
# require-design-review-for-ui.sh) derive their marker-lookup repo (`CMD_REPO`)
# from the merge command's `--repo` value or `gh api repos/<o>/<r>/pulls/.../merge`
# path. For a CROSS-FORK PR that is ALWAYS the base repo — you cannot merge a
# fork's copy (`gh pr merge <n> --repo <fork>` errors; the PR doesn't live
# there). So `merge --repo == CMD_REPO == base`. Historically the marker WRITERS
# keyed on `headRepository` (the fork) instead, so on a cross-fork PR the marker
# was written under the fork qualifier while the gate searched under the base →
# a valid approval never satisfied the gate. Keying every writer on the base via
# this helper makes writer/reader agreement STRUCTURAL, not coincidental.
#
# WHY A REQUIRED <repo>, NOT GH'S AMBIENT DEFAULT (me2resh/apexyard#887)
# -----------------------------------------------------------------------
# An earlier version queried `gh pr view "$pr" --json url` with NO --repo,
# trusting gh's ambient base-repo resolution (from the working copy's remotes)
# to prefer the parent/upstream. That assumption holds for a PR filed FROM a
# fork branch TO upstream (ambient parent happens to equal the true base) but
# NOT for a SAME-REPO fork PR (opened against the fork's own main) — there
# gh's ambient default STILL prefers the parent even though the true base is
# the fork itself. The unscoped call then SUCCEEDS with the WRONG repo: it
# resolves to an unrelated PR of the same number on the parent, and the old
# hint/fallback path only fired on a gh ERROR, never on this wrong-but-
# successful resolution. Reviews got posted to, and merge markers got keyed
# on, a public repo the PR never lived on. See #887.
#
# The fix: never let gh guess. `<repo>` is now REQUIRED — the repo the CALLER
# already knows hosts this PR (that is how it found the PR number in the
# first place: an explicit `[repo]` skill argument, an `owner/repo#N` the user
# named, or the current checkout's own remote). Scoping to it is authoritative,
# not a "hint": a PR object only resolves through its own base repo's API
# namespace, so `gh pr view <pr> --repo <repo>` can only succeed when <repo>
# IS that PR's base — querying through the wrong repo (e.g. the head/fork of a
# genuine cross-fork PR) fails closed (gh 404s) instead of silently returning
# an unrelated repo's data. Do NOT pass the head/fork repo here on the
# assumption it's "close enough" — pass the repo you are confident hosts the
# PR (almost always the project's own base repo you're reviewing/merging
# against).
#
# `gh pr view` exposes no baseRepository field, but the PR URL is ALWAYS rooted
# on the base repo — parse owner/repo from it (handles GitHub /pull/ and GitLab
# /-/merge_requests/, including nested GitLab groups). Falls back to the passed
# <repo> when the URL cannot be parsed or the scoped gh call fails. Returning
# the caller's repo would create a marker that the merge gate cannot read.
#
# Args:
#   pr    — the PR/MR number.
#   repo  — REQUIRED "owner/repo": the repo the caller already knows hosts
#           this PR. Used to SCOPE the gh query (`--repo`), never omitted in
#           favour of gh's ambient default.
#
# Output (stdout): "owner/repo" derived from the resolved PR URL.
# Exit code: 0 on a parsed PR URL; 1 with no stdout when the query fails, the
# URL is unparseable, or <repo> is missing.
pr_base_repo() {
  local pr="${1:-}" repo="${2:-}" url base
  if [ -z "$pr" ]; then
    [ -n "$repo" ] && printf '%s' "$repo"
    return 0
  fi
  if [ -z "$repo" ]; then
    echo "_lib-review-markers.sh: pr_base_repo requires an explicit <repo> (never gh's ambient default — see me2resh/apexyard#887)" >&2
    return 1
  fi
  # ALWAYS scoped to the caller-supplied repo — never an unscoped/ambient gh
  # call. See the WHY-A-REQUIRED-REPO note above.
  url=$(gh pr view "$pr" --repo "$repo" --json url,baseRefName --jq '.url' 2>/dev/null) || {
    echo "_lib-review-markers.sh: cannot resolve PR #$pr in base repo $repo; no review marker written" >&2
    return 1
  }
  base=$(printf '%s' "$url" | sed -E 's#^https?://[^/]+/(.+)/(pull|-/merge_requests)/[0-9].*#\1#')
  if [ -n "$base" ] && [ "$base" != "$url" ]; then
    printf '%s' "$base"
  else
    echo "_lib-review-markers.sh: cannot parse base repo from PR #$pr URL; no review marker written" >&2
    return 1
  fi
}

# ---------------------------------------------------------------------------
# GATE-INVISIBLE (bare-number) MARKER DETECTION — me2resh/apexyard#1144
# ---------------------------------------------------------------------------

# review_role_skill <role>
#
# Maps a marker role to the skill that legitimately produces it, so refusal
# messages can name the right re-run command instead of a generic one.
review_role_skill() {
  case "${1:-}" in
    rex)          printf '/code-review' ;;
    security)     printf '/security-review' ;;
    architecture) printf '/design-review' ;;
    design)       printf '/approve-design' ;;
    ceo)          printf '/approve-merge' ;;
    *)            printf '/code-review' ;;
  esac
}

# unqualified_marker_path <marker_home> <pr> <role>
#
# Echoes the BARE-NUMBER sibling of `review_marker_path`'s output:
#
#   <marker_home>/.claude/session/reviews/<pr>-<role>.approved
#
# This is the pre-AgDR-0060 filename shape, and it is the shape an agent
# produces when a spawn prompt hands it a literal marker path instead of
# letting it resolve one through `review_marker_path` (me2resh/apexyard#1144).
#
# NOTHING READS THIS PATH. Every merge gate — block-unreviewed-merge.sh,
# require-architecture-review.sh, require-design-review-for-ui.sh — resolves
# the marker it looks for through `review_marker_path`, which always emits the
# repo-qualified form. There is no bare-number fallback on any on-disk marker
# lookup. (block-unreviewed-merge.sh does match a bare-number basename when
# scanning the *command text* of a compound write-then-merge command, but that
# is inline-content validation for the CEO marker, not an on-disk read — it
# does not make a bare-number file on disk visible to the gate.)
#
# So a file at this path is GATE-INVISIBLE while looking, to a human running
# `ls .claude/session/reviews/`, exactly like a valid approval. This helper
# exists so gates and skills can NAME that near-miss in their refusal message
# rather than reporting a bare "marker missing".
#
# Output (stdout): the bare-number marker path.
# Exit code: 0 on success; 1 if required args are missing (with stderr msg).
unqualified_marker_path() {
  local marker_home="${1:-${MARKER_HOME:-.}}"
  local pr="${2:-}"
  local role="${3:-}"

  if [ -z "$pr" ] || [ -z "$role" ]; then
    echo "_lib-review-markers.sh: unqualified_marker_path requires <marker_home> <pr> <role>" >&2
    return 1
  fi

  local reviews_dir
  reviews_dir=$(review_markers_dir "$marker_home")

  printf '%s/%s-%s.approved' "$reviews_dir" "$pr" "$role"
}

# unqualified_marker_hint <marker_home> <pr> <role> <expected_path>
#
# Echoes a ready-to-print diagnostic paragraph when a gate-invisible
# bare-number sibling EXISTS on disk for this (pr, role); echoes nothing and
# returns 1 otherwise. Callers append the output to their own refusal message:
#
#   if HINT=$(unqualified_marker_hint "$MARKER_HOME" "$PR" rex "$REX_APPROVAL"); then
#     printf '%s\n' "$HINT" >&2
#   fi
#
# WHY THE "DO NOT MOVE IT" LINE IS THE LOAD-BEARING PART
# -----------------------------------------------------
# The obvious repair for a near-miss marker — renaming it to the qualified
# path — is exactly the marker-forging behaviour `.claude/rules/pr-workflow.md`
# § "Build agents cannot self-review" exists to prevent. An agent that has
# blocked itself on a path mistake, and believes the review genuinely passed,
# is one rationalisation away from hand-writing a gate signal for a review
# this session cannot vouch for. Naming the near-miss without also naming the
# wrong fix would hand that agent a diagnosis and a temptation in the same
# breath. See me2resh/apexyard#1144.
unqualified_marker_hint() {
  local marker_home="${1:-${MARKER_HOME:-.}}"
  local pr="${2:-}"
  local role="${3:-}"
  local expected="${4:-}"
  local near_miss skill

  near_miss=$(unqualified_marker_path "$marker_home" "$pr" "$role") || return 1
  [ -f "$near_miss" ] || return 1
  skill=$(review_role_skill "$role")

  cat <<HINT

NEAR MISS — a gate-invisible marker for this PR exists on disk:

  found:    ${near_miss}
  expected: ${expected}

That file is named in the pre-AgDR-0060 bare-number form. No gate reads it,
which is why this PR reads as unreviewed even though a marker is sitting in
.claude/session/reviews/. It is what you get when a reviewer is handed a
literal marker path in its spawn prompt instead of resolving one through
review_marker_path (me2resh/apexyard#1144).

Do NOT rename, move, or copy it into place. Nothing mechanically stops you,
and that is the point: the qualified path is a gate signal, and relocating a
file to satisfy a gate records a review this session cannot vouch for — the
exact behaviour .claude/rules/pr-workflow.md forbids.

Delete it and re-run the real review, passing NO marker path:

  rm ${near_miss}
  ${skill} ${pr}
HINT
}

# Required Rex Output Format headings (me2resh/apexyard#1322, AgDR-0161).
# Matched as start-of-line prefixes so `## Code Review: PR #N` still counts.
_REVIEW_REX_BODY_HEADINGS='## Code Review
### Summary
### Checklist Results
### Issues Found
### Validation
### Verdict'

_REVIEW_TARIQ_BODY_HEADINGS='## Design Review
### Summary
### Review Lens Results
### Blocking Findings
### Suggestions
### Verdict'

_REVIEW_AGDR_HEADINGS='## Context
## Options Considered
## Decision
## Consequences
## Artifacts'

# review_validate_body <profile> <body_file> [pr_sections] [verified_initiative]
# Only the qualifying records-PR caller supplies verified_initiative.
# The same local, read-only validator serves review, PR, and AgDR bodies.
# It checks required structure and reference evidence, not prose quality.
review_validate_body() {
  local profile="${1:-}" body_file="${2:-}" pr_sections="${3:-}"
  local initiative="${4:-}"
  local headings="" heading section section_re
  REVIEW_VALIDATION_MISSING=""
  REVIEW_VALIDATION_RESULT="incomplete"

  case "$profile" in
    rex) headings="$_REVIEW_REX_BODY_HEADINGS" ;;
    tariq) headings="$_REVIEW_TARIQ_BODY_HEADINGS" ;;
    agdr) headings="$_REVIEW_AGDR_HEADINGS" ;;
    pr) ;;
    *) echo "review_validate_body: unknown profile: $profile" >&2; return 1 ;;
  esac
  if [ -z "$body_file" ] || [ ! -f "$body_file" ]; then
    echo "review_validate_body: body file missing" >&2
    return 1
  fi
  if [ ! -s "$body_file" ]; then
    if [ "$profile" = pr ]; then
      REVIEW_VALIDATION_MISSING="Summary
Testing
Glossary
Closes or Refs line
"
    fi
    echo "review_validate_body: body is empty" >&2
    return 1
  fi

  if [ "$profile" = pr ]; then
    # Config may add sections. These four requirements are fixed for PRs.
    while IFS= read -r section; do
      [ -z "$section" ] && continue
      case "
$REVIEW_VALIDATION_MISSING
" in *"
$section
"*) continue ;; esac
      section_re=$(printf '%s' "$section" | sed 's/[][\.^$*+?(){}|]/\\&/g')
      # Optional trailing colon: "## Testing:" is the same heading as "## Testing".
      if ! grep -qiE "^##[[:space:]]+${section_re}:?([[:space:]]|$)" "$body_file"; then
        REVIEW_VALIDATION_MISSING="${REVIEW_VALIDATION_MISSING}${section}
"
      fi
    done <<EOF
${pr_sections}
Summary
Testing
Glossary
EOF
    # Hash refs accept optional owner/repo (each [A-Za-z0-9._-]+) before #N.
    # Tracker keys (ABC-12) stay unscoped. Only Closes and Refs count — not
    # Fixes/Resolves — so the required line is the explicit ticket link, not
    # every GitHub auto-close keyword.
    if [ -n "$initiative" ]; then
      if ! grep -qxF "Initiative: $initiative" "$body_file"; then
        REVIEW_VALIDATION_MISSING="${REVIEW_VALIDATION_MISSING}Initiative: $initiative line
"
      fi
    elif ! grep -qiE '^[[:space:]]*(Closes|Refs)[[:space:]]+(([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)?#[0-9]+|[A-Z]{2,10}-[0-9]+)([[:space:][:punct:]]|$)' "$body_file"; then
      REVIEW_VALIDATION_MISSING="${REVIEW_VALIDATION_MISSING}Closes or Refs line
"
    fi
    if [ -n "$REVIEW_VALIDATION_MISSING" ]; then
      echo "review_validate_body: incomplete PR body" >&2
      return 1
    fi
  else
    while IFS= read -r heading; do
      [ -z "$heading" ] && continue
      if ! grep -qE "^${heading}([[:space:]:]|$)" "$body_file"; then
        echo "review_validate_body: missing heading: ${heading}" >&2
        return 1
      fi
    done <<EOF
${headings}
EOF
    if [ "$profile" = agdr ]; then
      if ! grep -qE '^# [^[:space:]]' "$body_file"; then
        echo "review_validate_body: missing AgDR title" >&2
        return 1
      fi
    elif ! grep -q 'Reviewed commit' "$body_file"; then
      echo "review_validate_body: missing Reviewed commit footer" >&2
      return 1
    fi
  fi
  # The sourcing caller reads this result after the function returns.
  # shellcheck disable=SC2034
  REVIEW_VALIDATION_RESULT="complete"
  return 0
}

# review_validate_rex_body <body_file>
#
# Exit 0 when the file is non-empty and contains every required heading
# plus a Reviewed commit footer. Exit 1 with a stderr reason otherwise.
# Does not inspect the host review. Does not write a marker.
review_validate_rex_body() {
  review_validate_body rex "${1:-}"
}

# _review_rex_verdict_block <body_file>
# Print lines after ### Verdict until the next ### heading, a --- rule, or EOF.
_review_rex_verdict_block() {
  awk '
    /^### Verdict([[:space:]]|$)/ { p=1; next }
    p && /^### / { exit }
    p && /^---[[:space:]]*$/ { exit }
    p { print }
  ' "$1"
}

# review_write_rex_approved <body_file> <sha> <marker_path>
#
# Validate the local body. Refuse a verdict that is not **APPROVED**.
# Refuse a footer SHA that does not match. Then write the bare 40-char
# SHA plus newline. The merge gate still reads only that SHA.
review_write_rex_approved() {
  local body_file="${1:-}"
  local sha="${2:-}"
  local marker_path="${3:-}"

  if [ -z "$body_file" ] || [ -z "$sha" ] || [ -z "$marker_path" ]; then
    echo "review_write_rex_approved: need <body_file> <sha> <marker_path>" >&2
    return 1
  fi
  if ! printf '%s' "$sha" | grep -qE '^[0-9a-f]{40}$'; then
    echo "review_write_rex_approved: sha must be 40 lowercase hex chars" >&2
    return 1
  fi

  review_validate_rex_body "$body_file" || return 1

  if ! grep -F "Reviewed commit" "$body_file" | grep -Fq "$sha"; then
    echo "review_write_rex_approved: Reviewed commit footer does not match sha" >&2
    return 1
  fi

  local verdict
  verdict=$(_review_rex_verdict_block "$body_file")
  if echo "$verdict" | grep -q 'CHANGES REQUESTED'; then
    echo "review_write_rex_approved: CHANGES REQUESTED must not write a marker" >&2
    return 1
  fi
  # Exact bold token only. A substring match would accept "NOT APPROVED".
  if ! echo "$verdict" | grep -qE '^\*\*APPROVED\*\*[[:space:]]*$'; then
    echo "review_write_rex_approved: verdict is not **APPROVED**" >&2
    return 1
  fi

  mkdir -p "$(dirname "$marker_path")"
  printf '%s\n' "$sha" > "$marker_path"
}
