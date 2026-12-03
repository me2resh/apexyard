#!/bin/bash
# CLASS: CONTROL (AgDR-0104 labelling, AgDR-0109). This hook decides on
# STRUCTURED STATE, not on the text of a command: the PR's real diff from the forge, plus a marker file's SHA.
# That is what makes it trustworthy where a text-matching backstop like
# warn-review-marker-write.sh is not. Keep it fail-closed: if it cannot
# evaluate its precondition it must block, never allow (AgDR-0104).
#
# PreToolUse hook on `gh pr merge` AND `gh api .../pulls/<N>/merge`: when the
# PR's diff touches UI files, require a design approval marker at
# .claude/session/reviews/<owner>__<repo>__<pr>-design.approved (matching HEAD SHA) before
# letting the merge through.
#
# Both merge shapes are covered — see _lib-extract-pr.sh for the parser and
# #47 for why the API-shape bypass was a gap worth closing.
#
# Enforces .claude/rules/pr-quality.md § "Design Review" and
# workflows/code-review.md § "UI Designer (conditional)" — which were
# prose-only until this hook shipped.
#
# What counts as "UI":
#   - *.tsx, *.jsx (React)
#   - *.vue (Vue)
#   - *.svelte (Svelte)
#   - *.astro (Astro)
#   - *.mdx (MDX — Markdown with embedded components)
#   - *.hbs, *.njk, *.liquid (Handlebars / Nunjucks / Liquid templates)
#   - *.css, *.scss, *.sass, *.less (styles)
#   - design-tokens.* (design systems)
#
# The full default pattern list lives in _lib-ui-paths.sh — the single
# source shared with the /approve-design skill's own UI-touch check (step 5),
# so the two lists cannot drift apart (me2resh/apexyard#1390).
#
# Projects that want a broader/narrower list can override via
# .claude/project-config.json:
#   `.ui_paths`         — REPLACE the default UI_GLOBS entirely (JSON array of regex patterns)
#   `.ui_paths_exclude` — ADDITIVE: paths matching any pattern here are removed
#                         from the touched-UI set AFTER UI_GLOBS matching. Mirrors
#                         the `migration_paths`-exclude precedent (#275).
#
# Use `ui_paths_exclude` when you want to keep the default broad matching but
# carve out a specific dir (e.g. `^docs/examples/`, `^wiki/artifacts/`) where
# `.jsx`/`.tsx` files are documentation samples rather than real UI.
#
# How the marker gets written: a HUMAN runs the `/approve-design <pr>` skill,
# which writes the repo-qualified marker via `review_marker_path` (AgDR-0060).
# Since #1042 that skill is `disable-model-invocation: true`, so the model
# cannot invoke it — and unlike the architecture gate (where the spawned
# solution-architect sub-agent writes its own marker), NO agent writes
# `*-design.approved`. A human records this one, always.
#
# This comment previously said "there is no /approve-design skill yet" and the
# unblock message below told the reader to hand-write the marker with a raw
# redirect. Both were stale and, after #1042, actively harmful: the hand-write
# became the ONLY path the message offered, on a marker type
# `warn-review-marker-write.sh` does not guard.
#
# Trust model: same as other markers. Local session state, gitignored,
# converts invisible inference ("ah, the UI change looked fine") into
# visible file existence. For adversarial trust, use CODEOWNERS.

INPUT=$(cat)

# _require_lib <path>: source a REQUIRED library or fail closed.
#
# Without this guard, a missing/unreadable library leaves is_merge_command
# (and the other functions the library defines) undefined. In default
# (non-POSIX) bash, sourcing a missing file with a bare `.` returns 1 and
# the script keeps running — the later `if ! is_merge_command "$COMMAND";
# then exit 0; fi` check then calls an undefined function, bash reports
# "command not found" (exit 127), the negated check reads that as "not a
# merge command", and the hook exits 0. That exit is a clean, deliberate-
# looking 0, not a crash, so the dispatcher's fail-closed wrapper
# (AgDR-0169) cannot see it — this gate silently opens. See
# me2resh/apexyard#1405 review finding H2 and AgDR-0169.
#
# Checking readability with `[ -r ]` BEFORE ever calling `.` also matters
# under `bash --posix` / `POSIXLY_CORRECT=1`: a special builtin such as `.`
# that fails to find its argument ends a non-interactive POSIX-mode shell
# immediately, even inside an `if`/`||` guard around the `.` call itself —
# verified empirically (see AgDR-0169). `[ -r ]` is an ordinary test
# builtin, so it never triggers that behavior; this function never calls
# `.` on a path it has not already confirmed is readable.
_require_lib() {
  local lib="$1" fn
  shift
  if [ ! -r "$lib" ]; then
    echo "BLOCKED: merge gate cannot load a required library." >&2
    echo "Missing or unreadable: $lib" >&2
    echo "A merge gate that cannot load its own logic fails closed" >&2
    echo "instead of skipping the check. Restore the file and retry." >&2
    exit 2
  fi
  # shellcheck disable=SC1090,SC1091
  if ! . "$lib"; then
    echo "BLOCKED: merge gate failed to load a required library." >&2
    echo "Source failed: $lib" >&2
    echo "A merge gate that cannot load its own logic fails closed" >&2
    echo "instead of skipping the check. Fix the file and retry." >&2
    exit 2
  fi
  for fn in "$@"; do
    if ! command -v "$fn" >/dev/null 2>&1 || ! declare -F "$fn" >/dev/null 2>&1; then
      printf 'BLOCKED: merge gate missing required function %s after sourcing %s. Restore the library and retry.\n' "$fn" "$lib" >&2
      exit 2
    fi
  done
}

# Shared merge-shape detector + PR-number parser (see _lib-extract-pr.sh).
# Handles `gh pr merge <N>` and `gh api repos/<owner>/<repo>/pulls/<N>/merge`.
# Sourced BEFORE the jq-based command parse below (moved up from its
# original position after the parse) so is_merge_command is available as
# the jq-independent fallback detector when the parse can't be trusted —
# see #965.
_require_lib "$(dirname "$0")/_lib-extract-pr.sh" \
  is_merge_command is_merge_command_raw \
  _run_awk_or_fallback join_shell_continuations _join_shell_continuations_fallback \
  _scrub_merge_command _has_split_merge_phrase _normalize_json_escapes \
  has_conflicting_repo_flags merge_command_uses_variable extract_pr_number resolve_merge_repo resolve_pr_head \
  resolve_pr_base_ref resolve_pr_base_config \
  prmeta_get prmeta_file_list
# Repo-qualified marker path helper (#485).
_require_lib "$(dirname "$0")/_lib-review-markers.sh" \
  review_marker_path unqualified_marker_hint
# cd-target → origin recovery for the no---repo split-portfolio merge (#687).
# Required here (unlike its optional `if [ -f ]` treatment in
# block-unreviewed-merge.sh / block-merge-on-red-ci.sh) — this hook has
# always sourced it unconditionally, so _require_lib preserves that
# "required" semantic while making a missing file fail closed instead of
# either silently continuing (default bash) or fatally exiting the whole
# script before this hook's own BLOCKED logic can run (POSIX mode). See
# me2resh/apexyard#1405 review (Hakim's second matrix) and AgDR-0169.
_require_lib "$(dirname "$0")/_lib-pr-repo.sh" pr_cmd_cd_target git_origin_repo

# Parse .tool_input.command via jq. #965: this used to be the ONLY parse
# path, and an empty/failed result — jq missing from PATH, or jq erroring
# on unexpected input — fell straight through to `exit 0`, silently
# ALLOWING the merge command through with NO design-review check at all.
# A gate must fail CLOSED when it can't evaluate its own precondition,
# not fail open.
#
# But this hook's PreToolUse matcher is `Bash` (every Bash call this
# session runs, not just merges — see .claude/settings.json), so the fix
# can't be "exit 2 whenever jq is unavailable": that would block every
# unrelated Bash command for the rest of the session the moment jq broke,
# which is worse than the bug it replaces. The resolution below keeps the
# jq-unparseable case a no-op EXCEPT when the raw payload text itself
# looks merge-shaped — in that narrower case we cannot safely let the
# command through, so we fail closed instead.
COMMAND=""
if command -v jq >/dev/null 2>&1; then
  COMMAND=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)
fi

if [ -z "$COMMAND" ]; then
  # jq is missing, OR jq is present but the parse produced nothing — a
  # genuinely empty command (legitimate no-op) or jq choking on
  # malformed/unexpected JSON. Those two cases are indistinguishable from
  # a parsed field alone, so fall back to a parser-independent scan: reuse
  # is_merge_command (plain grep/sed, no jq dependency) directly against
  # the RAW JSON payload text instead of the parsed command. The command
  # text's own words (`gh`, `pr`, `merge`, digits, spaces) survive JSON
  # string-encoding unchanged, so this is the exact same tested
  # merge-shape detector used below — not a second, drift-prone regex.
  #
  # #973: the command's SEPARATORS do not always survive unchanged — a
  # literal tab (or other JSON-escaped whitespace) encodes as a
  # multi-character escape sequence (`\t`, `\uXXXX`) that `is_merge_command`'s
  # `\s+` regex class won't recognise as whitespace. Normalize the small set
  # of escapes that matter BEFORE scanning, so a merge command with
  # JSON-escaped separators is caught exactly like a space-separated one —
  # see `_normalize_json_escapes` in _lib-extract-pr.sh for the decode and
  # why it's only ever applied on this raw-payload path, never on COMMAND.
  #
  # A payload that isn't merge-shaped at all is a genuine no-op — exit 0,
  # unchanged behaviour for the overwhelming majority of Bash calls this
  # hook sees. A payload that DOES look merge-shaped but that we can't
  # safely parse/verify fails CLOSED (exit 2) instead of silently letting
  # an unreviewed UI change through.
  if is_merge_command_raw "$(_normalize_json_escapes "$INPUT")"; then
    echo "BLOCKED: design-review gate cannot evaluate this command — jq is unavailable or .tool_input.command could not be parsed, but the raw input looks merge-related. Refusing to merge until this can be verified. Restore jq (see .claude/hooks/check-jq-installed.sh) and retry." >&2
    exit 2
  fi
  exit 0
fi

_has_split_merge_phrase "$COMMAND"
scan_status=$?
if [ "$scan_status" -eq 2 ]; then
  echo "BLOCKED: merge gate could not scan the command. Check awk and the command size." >&2
  exit 2
fi

if ! is_merge_command "$COMMAND"; then
  exit 0
fi

if has_conflicting_repo_flags "$COMMAND"; then
  echo "BLOCKED: merge command has conflicting repo flags. Re-run with one repo value." >&2
  exit 2
fi

if merge_command_uses_variable "$COMMAND" "$scan_status"; then
  echo "BLOCKED: design-review gate cannot resolve a merge command containing an unexpanded PR or repo variable. Re-run with literal values." >&2
  exit 2
fi

PR_NUMBER=$(extract_pr_number "$COMMAND")
CMD_REPO=$(resolve_merge_repo "$COMMAND")

if [ -z "$PR_NUMBER" ]; then
  # Let block-unreviewed-merge.sh handle the "no PR number" error — we skip
  exit 0
fi

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null)
# Resolve the ops fork root (where session markers live), not the
# workspace clone's git toplevel. Inside `workspace/<project>/`,
# REPO_ROOT is the project clone — markers live in the ops fork
# above it. See me2resh/apexyard#229 + #230.
HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HOOK_DIR/_lib-ops-root.sh" ]; then
  # shellcheck source=/dev/null
  . "$HOOK_DIR/_lib-ops-root.sh"
  OPS_ROOT=$(resolve_ops_root "$REPO_ROOT")
fi
MARKER_HOME="${OPS_ROOT:-${REPO_ROOT:-.}}"

# Default + effective UI path patterns (regex) — sourced from _lib-ui-paths.sh,
# the single list shared with /approve-design's step 5 (me2resh/apexyard#1390).
# Fail closed if the library cannot be sourced or resolves to an empty list.
# Without this guard a missing, unreadable, empty, or broken library left
# UI_GLOBS empty and the pattern loop below matched no file, so the gate
# exited 0 on every PR — the opposite of this hook's CONTROL / fail-closed
# contract (AgDR-0104 decision 1). me2resh/apexyard#1397 HIGH-1.
#
# The `[ ! -r ]` readability check runs FIRST in this `||` chain, and `||`
# short-circuits — so a missing file never reaches the `.` call at all.
# That matters under `bash --posix` / `POSIXLY_CORRECT=1`: a special
# builtin such as `.` that fails to find its argument ends a non-
# interactive POSIX-mode shell immediately, even from inside this exact
# `if ! . ... || ...` condition — verified empirically (see AgDR-0169 and
# me2resh/apexyard#1405's second review round). Before this fix, the
# BLOCKED branch below was unreachable in POSIX mode: the fatal exit
# happened mid-evaluation of the `if`'s test list, before bash ever got to
# decide the branch. `[ ! -r ]` is an ordinary test builtin, so it never
# triggers that fatal case, and the BLOCKED message now prints in both
# default and POSIX-mode bash.
if [ ! -r "$HOOK_DIR/_lib-ui-paths.sh" ] || ! . "$HOOK_DIR/_lib-ui-paths.sh" 2>/dev/null || ! command -v ui_effective_globs >/dev/null 2>&1; then
  echo "BLOCKED: design-review gate could not load its UI pattern list (_lib-ui-paths.sh). Refusing to merge until the list can be read." >&2
  exit 2
fi
UI_GLOBS=$(ui_project_globs "$REPO_ROOT")
if [ -z "$(printf '%s' "$UI_GLOBS" | tr -d '[:space:]')" ]; then
  echo "BLOCKED: design-review gate resolved an empty UI pattern list. Refusing to merge until the list can be read." >&2
  exit 2
fi

# Get the PR's changed files. The diff endpoint rejects responses over 300
# files; the files API is paginated and supports larger PRs. It caps at 3,000
# files, so refuse to evaluate a truncated result rather than fail open.
#
# The dispatcher snapshot gives the count and the list first (AgDR-0256).
# On a miss, the gate makes its own two calls. It reads the output straight
# into memory. A temporary file let a same-uid process rewrite the list
# between the write and the read (AgDR-0256 D2 rules 24 and 25).
CHANGED_RC=0
TOTAL_FILES=""
CHANGED=""
# Only the tracker_pr_merge wrapper can complete an Azure PR (dispatch-bash.sh
# blocks raw az PR writes), so only that shape pays for the registry lookup.
# gh and glab command text keeps the unchanged path below.
CMD_FORGE=gh
if printf '%s' "$COMMAND" | grep -qE 'tracker_pr_merge'; then
  if command -v tracker_review_kind_prime >/dev/null 2>&1; then
    tracker_review_kind_prime "$CMD_REPO" 2>/dev/null || true
  fi
  CMD_FORGE=$(_forge_kind_for "$CMD_REPO")
fi
if [ "$CMD_FORGE" = az ]; then
  AZURE_FILES=$(_tracker_azure files "$CMD_REPO" "$PR_NUMBER") || CHANGED_RC=1
  CHANGED=$(printf '%s' "$AZURE_FILES" | jq -r '.files[]') || CHANGED_RC=1
  TOTAL_FILES=$(printf '%s' "$AZURE_FILES" | jq -er .count) || CHANGED_RC=1
elif [ -n "$CMD_REPO" ] && CHANGED=$(prmeta_file_list "$PR_NUMBER" "$CMD_REPO") \
  && TOTAL_FILES=$(prmeta_get count "$PR_NUMBER" "$CMD_REPO"); then
  CHANGED_RC=0
else
  CHANGED=""
  TOTAL_FILES=""
  if [ -z "$CMD_REPO" ] || ! TOTAL_FILES=$(apexyard_gh api "repos/${CMD_REPO}/pulls/${PR_NUMBER}" --jq '.changed_files' 2>/dev/null) || ! printf '%s' "$TOTAL_FILES" | grep -qE '^[0-9]+$' || [ "$TOTAL_FILES" -gt 3000 ] || ! CHANGED=$(apexyard_gh api --paginate "repos/${CMD_REPO}/pulls/${PR_NUMBER}/files?per_page=100" --jq '.[].filename' 2>/dev/null); then
    CHANGED_RC=1
  fi
fi
if [ "$CHANGED_RC" -ne 0 ] || [ -z "$CHANGED" ] || [ "$TOTAL_FILES" -gt 3000 ]; then
  echo "BLOCKED: design-review gate could not determine the PR's changed files. Refusing to merge until the diff can be verified." >&2
  exit 2
fi

# A PR that changes the tracked project config must not narrow the gate that
# judges it (#2104, AgDR-0310). Only then, read the narrowing settings from
# the base branch. An absent or unreadable base copy gives the built-in
# defaults and no exclusions. A local `.ui_paths` may still add patterns.
# A PR that leaves the config alone keeps the local config unchanged.
CONFIG_IN_PR=0
BASE_CONFIG=""
if printf '%s\n' "$CHANGED" | grep -qxF '.claude/project-config.json'; then
  CONFIG_IN_PR=1
  BASE_CONFIG=$(resolve_pr_base_config "$PR_NUMBER" "$CMD_REPO")
  if [ "$CMD_FORGE" = az ] && [ -z "$BASE_CONFIG" ]; then
    echo 'BLOCKED: Azure base configuration is unavailable. Cannot evaluate changed gate configuration safely.' >&2
    exit 2
  fi
  if [ -z "$BASE_CONFIG" ]; then
    echo "NOTE: design-review gate could not read the base branch project config. Using the default UI paths and no exclusions." >&2
  fi
  BASE_UI=$(printf '%s' "$BASE_CONFIG" | jq -r '.ui_paths // [] | map(select(type == "string" and test("\\S"))) | .[]' 2>/dev/null)
  if [ -z "$BASE_UI" ]; then
    BASE_UI=$(ui_default_globs)
  fi
  HEAD_UI=""
  if [ -n "$REPO_ROOT" ] && [ -f "${REPO_ROOT}/.claude/project-config.json" ]; then
    HEAD_UI=$(jq -r '.ui_paths // [] | map(select(type == "string" and test("\\S"))) | .[]' "${REPO_ROOT}/.claude/project-config.json" 2>/dev/null)
  fi
  UI_GLOBS=$BASE_UI
fi

# The sibling overlay can only tighten the resolved project value.
if [ -r "$HOOK_DIR/_lib-config-guard.sh" ]; then
  # shellcheck source=/dev/null
  . "$HOOK_DIR/_lib-config-guard.sh"
  UI_GLOBS=$(config_overlay_lines ui_paths "$UI_GLOBS" paths "$REPO_ROOT")
fi

# Add head paths after the overlay guard compares against the base list.
if [ "$CONFIG_IN_PR" = 1 ] && [ -n "$HEAD_UI" ]; then
  UI_GLOBS="${UI_GLOBS}
${HEAD_UI}"
fi

TOUCHED_UI=""
while IFS= read -r FILE; do
  [ -z "$FILE" ] && continue
  while IFS= read -r PATTERN; do
    [ -z "$PATTERN" ] && continue
    if echo "$FILE" | grep -qE "$PATTERN"; then
      TOUCHED_UI="${TOUCHED_UI}${FILE} "
      break
    fi
  done <<< "$UI_GLOBS"
done <<< "$CHANGED"

# Apply `.ui_paths_exclude` — additive override that REMOVES paths from the
# touched-UI set even when UI_GLOBS matched. Lets adopters keep the broad
# defaults while carving out specific directories (e.g. `^docs/examples/`,
# `^wiki/artifacts/`) where `.jsx`/`.tsx` files are doc samples not UI (#275).
# When the PR changes the project config, exclusions come from the base copy only.
EXCLUDE=""
if [ "$CONFIG_IN_PR" = 1 ]; then
  if [ -n "$BASE_CONFIG" ]; then
    EXCLUDE=$(printf '%s' "$BASE_CONFIG" | jq -r '.ui_paths_exclude // [] | join("|")' 2>/dev/null)
  fi
elif [ -n "$REPO_ROOT" ] && [ -f "${REPO_ROOT}/.claude/project-config.json" ]; then
  EXCLUDE=$(jq -r '.ui_paths_exclude // [] | join("|")' "${REPO_ROOT}/.claude/project-config.json" 2>/dev/null)
fi
if command -v config_overlay_lines >/dev/null 2>&1; then
  OVERLAY_BASE='[]'
  if [ "$CONFIG_IN_PR" = 1 ]; then
    OVERLAY_BASE=$(printf '%s' "${BASE_CONFIG:-}" | jq -c '.ui_paths_exclude // []' 2>/dev/null)
  elif [ -f "${REPO_ROOT}/.claude/project-config.json" ]; then
    OVERLAY_BASE=$(jq -c '.ui_paths_exclude // []' "${REPO_ROOT}/.claude/project-config.json" 2>/dev/null)
  fi
  EXCLUDE=$(config_overlay ui_paths_exclude "${OVERLAY_BASE:-[]}" excludes "$REPO_ROOT" | jq -r 'join("|")')
fi
if true; then
  if [ -n "$EXCLUDE" ] && [ "$EXCLUDE" != "null" ] && [ -n "$TOUCHED_UI" ]; then
    FILTERED=""
    for FILE in $TOUCHED_UI; do
      if ! echo "$FILE" | grep -qE "$EXCLUDE"; then
        FILTERED="${FILTERED}${FILE} "
      fi
    done
    TOUCHED_UI="$FILTERED"
  fi
fi

if [ -z "$TOUCHED_UI" ]; then
  # Not a UI PR — nothing to enforce, merge-gate will continue
  exit 0
fi

# UI PR detected — require a design approval marker
# Marker lives at the ops fork root (MARKER_HOME), repo-qualified (#485).
APPROVAL=$(review_marker_path "${CMD_REPO:-unknown}" "$PR_NUMBER" design "$MARKER_HOME")

if [ ! -f "$APPROVAL" ]; then
  cat >&2 <<MSG
BLOCKED: PR #${PR_NUMBER} touches UI files but has no design-review approval marker.

UI files in this diff:
$(echo "$TOUCHED_UI" | tr ' ' '\n' | sed 's/^/  /' | grep -v '^  $' | head -20)

ApexYard requires a design review on any PR that touches user-facing UI —
see .claude/rules/pr-quality.md § "Design Review (UI Changes)" and
workflows/code-review.md § "UI Designer (conditional)".

The expected approval file does not exist:
  ${APPROVAL}

To unblock:

  1. Review the UI changes against the design system — adopt the UI Designer
     role (Nour), or ask a human designer to look at the PR diff
  2. Report the verdict plainly. Do NOT write the marker yourself: since
     #1042 recording a design approval is a human action, and no agent
     writes this marker type
  3. Ask the designer or operator to run:
       /approve-design ${PR_NUMBER}
     That skill writes the repo-qualified marker against the PR's HEAD on
     GitHub, which is what this gate compares.
     Or show the approval menu. The question must name the repo, the PR,
     and the full head SHA. record-menu-approval.sh writes the marker
     when the operator selects the approve option. Do not write it yourself.
  4. They retry the merge

  Do not hand-write this file. A raw redirect produces the wrong path (the
  marker is repo-qualified, see AgDR-0060) and usually the wrong SHA (the
  gate reads the PR's HEAD from the forge, not your local HEAD — #55).

To customize which file patterns count as "UI":

  \`.ui_paths\`         — REPLACE the default list entirely (JSON array of regex)
  \`.ui_paths_exclude\` — ADDITIVE carve-out: keep the broad defaults but skip
                          specific dirs (e.g. ["^docs/examples/", "^wiki/"]).
                          Useful when .jsx/.tsx files are doc samples not UI
                          (#275).

Both keys live in .claude/project-config.json.

For projects that deliberately ship UI without design review (e.g. admin tools,
internal dashboards), touch the marker file manually — that's a visible,
auditable "we decided to skip design review" artifact rather than an
invisible omission.
MSG
  # Name the gate-invisible near-miss, if one is sitting on disk under the
  # bare-number filename. Silent when there is nothing to report. See
  # _lib-review-markers.sh :: unqualified_marker_hint and me2resh/apexyard#1144.
  if _NEAR_MISS_HINT=$(unqualified_marker_hint "$MARKER_HOME" "$PR_NUMBER" design "$APPROVAL" 2>/dev/null); then
    printf '%s\n' "$_NEAR_MISS_HINT" >&2
  fi
  exit 2
fi

# SHA consistency check — resolve the PR's real HEAD via the forge rather than
# local HEAD (see #55). If that resolution fails we BLOCK rather than fall back
# to the local HEAD (#1091) — a local value is agent-controlled, so falling
# back would silently void the check.
#
# The typed /approve-design path writes a bare SHA. The menu path
# (AgDR-0234) writes a structured record. Carry-over is unchanged: this
# gate still requires an exact head match.
if grep -q '^approval_channel=' "$APPROVAL" 2>/dev/null; then
  _menu_lib="$(dirname "$0")/_lib-menu-approval.sh"
  if [ ! -r "$_menu_lib" ]; then
    echo "BLOCKED: design gate cannot load _lib-menu-approval.sh." >&2
    exit 2
  fi
  # shellcheck source=/dev/null
  . "$_menu_lib"
  APPROVED_SHA=$(menu_approval_record_sha "$APPROVAL") || {
    echo "BLOCKED: design approval menu record is invalid." >&2
    echo "Re-run the approval menu or /approve-design ${PR_NUMBER}." >&2
    exit 2
  }
else
  APPROVED_SHA=$(tr -d '[:space:]' < "$APPROVAL")
fi
CURRENT_SHA=$(resolve_pr_head "$PR_NUMBER" "$CMD_REPO")
if [ -z "$CURRENT_SHA" ]; then
  cat >&2 <<MSG
BLOCKED: could not resolve PR #${PR_NUMBER}'s HEAD from the forge.

This gate compares the recorded approval SHA against the PR's HEAD **as the
forge reports it** — state that a local file write cannot fabricate. That
comparison IS the property the gate exists to provide.

Until me2resh/apexyard#1091 this fell back to the LOCAL HEAD
(\`git rev-parse HEAD\`) with only a warning. That substituted an
agent-controlled value for the one value in this system an agent cannot
author, so on any forge hiccup the gate silently stopped meaning anything.
A gate that cannot evaluate its precondition must BLOCK, not guess — the same
principle already applied to the jq-unavailable path in #965 (AgDR-0104).

Likely causes: expired or absent forge token, network failure, API rate
limit, or the forge CLI not installed.

To unblock:
  1. Check auth — \`gh auth status\` (or \`glab auth status\`), re-login if needed
  2. Confirm connectivity to the forge
  3. Retry the merge — no approval needs re-recording; the markers are still valid
MSG
  exit 2
fi
if [ -n "$APPROVED_SHA" ] && [ -n "$CURRENT_SHA" ] && [ "$APPROVED_SHA" != "$CURRENT_SHA" ]; then
  cat >&2 <<MSG
BLOCKED: Design review approved commit ${APPROVED_SHA:0:7} but HEAD is now ${CURRENT_SHA:0:7}.

New commits were pushed after the design review. Re-request design review
on the latest HEAD before merging.
MSG
  exit 2
fi

exit 0
