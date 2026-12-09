#!/bin/bash
# Validates `gh issue create` body shape per title prefix.
#
# Fires on PreToolUse Bash(gh issue create …). Enforces the team's ticket
# schema (required sections per bracketed prefix) as a mechanical backstop
# for the /feature, /task, /bug skills: agents that bypass the interactive
# skills and file raw `gh issue create` calls with bespoke body shapes get
# blocked here with a message that names the missing sections and points
# at the matching skill.
#
# Schema source:
#   .claude/project-config.defaults.json → .ticket.required_sections (map)
#   .claude/project-config.json          → user overrides (shallow-merged)
# Read via the shared _lib-read-config.sh landed in apexyard#109. If the
# lib is missing (very bare checkout), the hook falls back to inlined
# defaults that match the shipped schema.
#
# Behaviour:
#   - Non-`gh issue create` command          → exit 0 silently.
#   - No body (interactive issue editor)     → exit 0 silently.
#   - Skip marker in body                    → exit 0, WARN on stderr.
#   - Prefix not in prefix_whitelist         → exit 2, name accepted prefixes.
#   - Prefix has no schema entry             → exit 0 silently (nothing to check).
#   - Required section missing (or empty)    → exit 2 with per-section messages.
#   - Config lib + defaults both absent      → exit 0 silently (no-op).
#
# Section matching:
#   - Case-insensitive.
#   - A pipe separates alternative headings. One must have content.
#   - Whitespace-tolerant: `## User Story`, `##  User  Story`, `##User Story`.
#   - Slash variants are canonicalised: a section named "Given / When / Then"
#     matches headings like `## Given/When/Then`, `## Given / When / Then`,
#     `## given when then`. Slashes and the spaces around them are optional.
#   - Content check: the heading must be followed by at least one non-empty,
#     non-heading line before the next `##` heading.

INPUT=$(cat)
COMMAND=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)

if [ -z "$COMMAND" ]; then
  exit 0
fi

# Only fire on `gh issue create`. Any other invocation is a silent no-op.
if ! echo "$COMMAND" | grep -qE '\bgh\s+issue\s+create\b'; then
  exit 0
fi

# ---------------------------------------------------------------------------
# Arg extraction. Shared parser in _lib-flag-value.sh. This hook passes
# anchor `either` so a single-dash follower (`-F`, `-t`) closes the value
# (me2resh/apexyard#695).
# ---------------------------------------------------------------------------

flag_lib="$(dirname "$0")/_lib-flag-value.sh"
if [ ! -r "$flag_lib" ]; then
  echo "BLOCKED: _lib-flag-value.sh is missing. Cannot read issue flags." >&2
  exit 2
fi
# shellcheck source=./_lib-flag-value.sh
. "$flag_lib"

TITLE=$(extract_flag_value '--title|-t' "$COMMAND" sub either)
BODY=$(extract_flag_value '--body|-b' "$COMMAND" sub either)

# --body-file <path> / -F <path> (only when -F's value is NOT a key=val pair,
# because some gh shapes reuse -F for field values).
BODY_FILE=$(extract_flag_value '--body-file' "$COMMAND" sub either)
if [ -z "$BODY_FILE" ]; then
  F_VAL=$(echo "$COMMAND" | sed -nE "s/.*(^|[[:space:]])-F[[:space:]]+\"([^\"]*)\".*/\2/p" | head -1)
  if [ -z "$F_VAL" ]; then
    F_VAL=$(echo "$COMMAND" | sed -nE "s/.*(^|[[:space:]])-F[[:space:]]+'([^']*)'.*/\2/p" | head -1)
  fi
  if [ -z "$F_VAL" ]; then
    F_VAL=$(echo "$COMMAND" | sed -nE "s/.*(^|[[:space:]])-F[[:space:]]+([^[:space:]]+).*/\2/p" | head -1)
  fi
  if [ -n "$F_VAL" ] && ! echo "$F_VAL" | grep -q '='; then
    BODY_FILE="$F_VAL"
  fi
fi

# `gh api … -F body=@<path>` (or --field / -f, raw `body@=<path>`) is the
# canonical REST shape for posting an issue body from a file — distinct from
# the `gh issue create --body-file <path>` form handled above. Here the field
# VALUE carries the file path after an `@` sigil, so the skip-marker + section
# checks were blind to the file's content (me2resh/apexyard#695). Extract the
# path from any `body=@<path>` / `body@=<path>` field on -F / --field / -f.
if [ -z "$BODY_FILE" ]; then
  BODY_AT=$(echo "$COMMAND" | sed -nE "s/.*(^|[[:space:]])(-F|--field|-f)[[:space:]]+[\"']?body@?=@([^[:space:]\"']+).*/\3/p" | head -1)
  if [ -n "$BODY_AT" ]; then
    BODY_FILE="$BODY_AT"
  fi
fi

BODY_FILE_CONTENT=""
if [ -n "$BODY_FILE" ] && [ -f "$BODY_FILE" ]; then
  BODY_FILE_CONTENT=$(cat "$BODY_FILE" 2>/dev/null)
fi

# Full body text to inspect — inline --body and/or file contents.
FULL_BODY=$(printf '%s\n%s\n' "$BODY" "$BODY_FILE_CONTENT")

# Strip the leading / trailing blank line the printf inevitably adds, so
# "empty body" detection is accurate.
BODY_STRIPPED=$(echo "$FULL_BODY" | tr -d '[:space:]')

if [ -z "$BODY_STRIPPED" ]; then
  # No body — `gh issue create` opens the editor. Nothing to validate.
  exit 0
fi

# ---------------------------------------------------------------------------
# Config: load prefix_whitelist, required_sections, skip_marker.
# ---------------------------------------------------------------------------

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null)
PREFIX_WHITELIST=""
SKIP_MARKER=""
EXEMPT_SKILLS=""
HAVE_CONFIG_LIB=0

if [ -n "$REPO_ROOT" ] && [ -f "$REPO_ROOT/.claude/hooks/_lib-read-config.sh" ]; then
  # shellcheck disable=SC1090,SC1091
  . "$REPO_ROOT/.claude/hooks/_lib-read-config.sh"
  HAVE_CONFIG_LIB=1
  PREFIX_WHITELIST=$(config_get '.ticket.prefix_whitelist[]' 2>/dev/null | tr '\n' ' ')
  SKIP_MARKER=$(config_get_or '.ticket.skip_marker' '<!-- validate-issue-structure: skip -->' 2>/dev/null)
  EXEMPT_SKILLS=$(config_get '.ticket.schema_exempt_skills[]' 2>/dev/null | tr '\n' ' ')
fi

# Inline defaults for bare checkouts predating apexyard#109. Mirror the
# shipped .claude/project-config.defaults.json so behaviour is identical.
if [ -z "$PREFIX_WHITELIST" ]; then
  PREFIX_WHITELIST="Feature Slice Bug Chore Refactor Testing CI Docs Spike Prototype Investigation Migration Idea"
fi
SKIP_MARKER="${SKIP_MARKER:-<!-- validate-issue-structure: skip -->}"
# Framework-filing skills that file upstream with their own body template
# (mirrors .ticket.schema_exempt_skills; see the #712 exemption below).
if [ -z "$EXEMPT_SKILLS" ]; then
  EXEMPT_SKILLS="request-apexyard-feature report-apexyard-bug"
fi

# ---------------------------------------------------------------------------
# Skip marker — visible bypass, logs to stderr.
# ---------------------------------------------------------------------------

if echo "$FULL_BODY" | grep -qF -- "$SKIP_MARKER"; then
  echo "WARN: $SKIP_MARKER present — validate-issue-structure bypassed." >&2
  exit 0
fi

# ---------------------------------------------------------------------------
# Framework-filing exemption (me2resh/apexyard#712).
#
# /request-apexyard-feature and /report-apexyard-bug file [Feature]/[Bug] issues
# UPSTREAM (me2resh/apexyard) using their own body template (Problem/Proposed/Why;
# Affected/Notes), which is deliberately distinct from this project's
# required_sections schema. When one of those skills is the active filing skill,
# the project schema does not apply — they are the trusted producers of those
# bodies. Detected via the SAME active-issue-skill marker that
# require-skill-for-issue-create.sh reads, so the two hooks agree on its location.
#
# Narrow by design: a project /feature or /bug writes ITS OWN name to the marker
# and is therefore NOT exempt. The exempt list is config-driven
# (.ticket.schema_exempt_skills) with the inline fallback set above.
# ---------------------------------------------------------------------------

HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"
OPS_ROOT=""
if [ -f "$HOOK_DIR/_lib-ops-root.sh" ]; then
  # shellcheck source=/dev/null
  . "$HOOK_DIR/_lib-ops-root.sh"
  OPS_ROOT=$(resolve_ops_root "${REPO_ROOT:-$PWD}" 2>/dev/null)
else
  # Inline fallback (mirror of require-skill-for-issue-create.sh): walk up for
  # the v2 .apexyard-fork anchor or the legacy v1 onboarding+projects pair.
  cur="${REPO_ROOT:-$PWD}"
  while [ -n "$cur" ] && [ "$cur" != "/" ]; do
    if [ -f "$cur/.apexyard-fork" ]; then OPS_ROOT="$cur"; break; fi
    if [ -f "$cur/onboarding.yaml" ] && [ -f "$cur/apexyard.projects.yaml" ]; then
      OPS_ROOT="$cur"; break
    fi
    parent=$(dirname "$cur"); [ "$parent" = "$cur" ] && break; cur="$parent"
  done
fi

# shellcheck source=/dev/null
[ ! -r "$HOOK_DIR/_lib-session-markers.sh" ] || . "$HOOK_DIR/_lib-session-markers.sh"
SKILL_MARKER=""
if command -v active_issue_skill_marker_path >/dev/null 2>&1; then
  SKILL_MARKER=$(active_issue_skill_marker_path "${OPS_ROOT:-${REPO_ROOT:-.}}") || SKILL_MARKER=""
fi
if [ -f "$SKILL_MARKER" ]; then
  ACTIVE_SKILL=$(tr -d '[:space:]' < "$SKILL_MARKER" 2>/dev/null)
  if [ -n "$ACTIVE_SKILL" ]; then
    for s in $EXEMPT_SKILLS; do
      if [ "$s" = "$ACTIVE_SKILL" ]; then
        echo "WARN: active filing skill '$ACTIVE_SKILL' is schema-exempt (.ticket.schema_exempt_skills) — validate-issue-structure skipped." >&2
        exit 0
      fi
    done
  fi
fi

# ---------------------------------------------------------------------------
# Extract title prefix: `[Feature]`, `[Bug]`, etc. Leading whitespace allowed.
# Case-insensitive whitelist check.
# ---------------------------------------------------------------------------

if [ -z "$TITLE" ]; then
  # Title not resolvable — likely an unusual invocation shape; hook cannot
  # meaningfully validate body against prefix. Fall through to prefix-less
  # handling (no-op).
  exit 0
fi

PREFIX=$(echo "$TITLE" | sed -nE 's/^[[:space:]]*\[([A-Za-z]+)\].*/\1/p' | head -1)

if [ -z "$PREFIX" ]; then
  # No bracketed prefix — nothing to key the schema on. Let it through; the
  # hook only enforces shape when a prefix is declared.
  exit 0
fi

# Case-insensitive whitelist match. Capture the canonical-cased name from
# the whitelist so downstream lookups hit the JSON key exactly.
PREFIX_LC=$(echo "$PREFIX" | tr '[:upper:]' '[:lower:]')
CANONICAL_PREFIX=""
for p in $PREFIX_WHITELIST; do
  p_lc=$(echo "$p" | tr '[:upper:]' '[:lower:]')
  if [ "$p_lc" = "$PREFIX_LC" ]; then
    CANONICAL_PREFIX="$p"
    break
  fi
done

if [ -z "$CANONICAL_PREFIX" ]; then
  # Prefix not on the whitelist.
  ACCEPTED=$(echo "$PREFIX_WHITELIST" | sed -E 's/[[:space:]]+/, /g; s/, $//')
  cat >&2 <<MSG
BLOCKED: issue title '[${PREFIX}]' uses an unrecognised prefix.

Accepted prefixes (from .claude/project-config.*.json → .ticket.prefix_whitelist):
  ${ACCEPTED}

Either fix the bracketed prefix in the title, or extend prefix_whitelist in
.claude/project-config.json if this team actually uses a new category.

See docs/project-config.md for the config schema.
MSG
  exit 2
fi

# ---------------------------------------------------------------------------
# Required sections for this prefix. If the schema has no entry, silent pass.
# ---------------------------------------------------------------------------

REQUIRED_SECTIONS=""
if [ "$HAVE_CONFIG_LIB" = "1" ]; then
  # Read the array for this prefix. jq handles missing keys by emitting null,
  # which config_get swallows to an empty string.
  REQUIRED_SECTIONS=$(config_get ".ticket.required_sections[\"${CANONICAL_PREFIX}\"][]? // empty" 2>/dev/null)
fi

# Inline fallback matching the shipped defaults, keyed by canonical prefix.
if [ -z "$REQUIRED_SECTIONS" ] && [ "$HAVE_CONFIG_LIB" = "0" ]; then
  case "$CANONICAL_PREFIX" in
    Feature) REQUIRED_SECTIONS=$(printf 'User Story\nAcceptance Criteria\n') ;;
    Chore)   REQUIRED_SECTIONS=$(printf 'Driver\nScope\nAcceptance Criteria\n') ;;
    Bug)     REQUIRED_SECTIONS=$(printf 'Scenarios|Given / When / Then\nRepro\n') ;;
    Docs)    REQUIRED_SECTIONS=$(printf 'Driver\nAcceptance Criteria\n') ;;
    Spike)   REQUIRED_SECTIONS=$(printf 'Hypothesis\nBudget\nKill Criteria\nDisposition\n') ;;
    *)       REQUIRED_SECTIONS="" ;;
  esac
fi

if [ -z "$REQUIRED_SECTIONS" ]; then
  # No schema for this prefix — hook has nothing to enforce, silent pass.
  exit 0
fi

# ---------------------------------------------------------------------------
# Section presence + content checks.
#
# For each required section:
#   1. Build a whitespace-tolerant, slash-tolerant regex for the heading.
#   2. Find the line of the first match.
#   3. Scan forward until the next `##` heading or EOF. If no non-heading,
#      non-whitespace line appears in that range, the section is empty.
# ---------------------------------------------------------------------------

# Skill suggestion per prefix. Chore / Refactor / Testing / CI / Docs all
# use /task; Feature uses /feature; Bug uses /bug; Spike uses /spike.
case "$CANONICAL_PREFIX" in
  Feature)                              SUGGESTED_SKILL="/feature" ;;
  Bug)                                  SUGGESTED_SKILL="/bug" ;;
  Spike)                                SUGGESTED_SKILL="/spike" ;;
  Chore|Refactor|Testing|CI|Docs)       SUGGESTED_SKILL="/task" ;;
  *)                                    SUGGESTED_SKILL="" ;;
esac

# Build a regex that matches a heading case-insensitively, with flexible
# whitespace around slashes. Called per-section.
heading_regex() {
  local section="$1"
  # Escape regex-special characters except '/', which we'll soften.
  local esc
  esc=$(printf '%s' "$section" | sed -E 's/[][\\.^$*+?(){}|]/\\&/g')
  # Collapse whitespace to a single space, then replace spaces with a
  # regex fragment that matches any whitespace (including zero around a
  # slash separator).
  esc=$(echo "$esc" | tr -s ' ')
  # Convert ` / ` (with surrounding spaces) to `[[:space:]]*/[[:space:]]*`,
  # then remaining single spaces to `[[:space:]]+`. Order matters.
  esc=$(echo "$esc" | sed -E 's# +/ +#[[:space:]]*/[[:space:]]*#g')
  esc=$(echo "$esc" | sed -E 's# +#[[:space:]]+#g')
  # Also accept bare `/` without surrounding spaces (already handled when
  # the input had spaces; no change needed for bare).
  echo "^[[:space:]]*##[[:space:]]*${esc}[[:space:]]*\$"
}

ERRORS=""

# Iterate required sections line-by-line. REQUIRED_SECTIONS is newline-separated.
while IFS= read -r section; do
  [ -z "$section" ] && continue

  matched=0
  valid=0
  # Check each alternative with the existing heading and content rules.
  while IFS= read -r alternative; do
    regex=$(heading_regex "$alternative")
    line_no=$(echo "$FULL_BODY" | grep -n -iE "$regex" | head -1 | cut -d: -f1)
    [ -z "$line_no" ] && continue
    matched=1

    content=$(echo "$FULL_BODY" | awk -v start="$line_no" '
      NR <= start { next }
      /^[[:space:]]*##[[:space:]]/ { exit }
      { print }
    ')
    stripped=$(echo "$content" | sed -E '/^[[:space:]]*$/d; /^[[:space:]]*##[[:space:]]/d' | tr -d '[:space:]')
    if [ -n "$stripped" ]; then
      valid=1
      break
    fi
  done <<ALTERNATIVES
$(printf '%s' "$section" | tr '|' '\n')
ALTERNATIVES

  if [ "$valid" = 0 ]; then
    if [ "$matched" = 0 ]; then
      ERRORS="${ERRORS}  - missing section: ## ${section}
"
    else
      ERRORS="${ERRORS}  - empty section: ## ${section} (heading present, no content)
"
    fi
  fi
done <<EOF
$REQUIRED_SECTIONS
EOF

if [ -z "$ERRORS" ]; then
  exit 0
fi

# ---------------------------------------------------------------------------
# Block with a message naming missing / empty sections and the right skill.
# ---------------------------------------------------------------------------

cat >&2 <<MSG
BLOCKED: issue body for '[${CANONICAL_PREFIX}]' does not match the required schema.

Problems:
${ERRORS}
Fix the body and retry, or use the matching interactive skill${SUGGESTED_SKILL:+ (${SUGGESTED_SKILL})}.
The skill produces a body that satisfies this check by construction.

Escape hatch (rare — legitimate off-template tickets like epics or meta-threads):
  Add this marker anywhere in the body:
    ${SKIP_MARKER}

Schema source: .claude/project-config.*.json → .ticket.required_sections.
See docs/project-config.md for the full config reference.
MSG

exit 2
