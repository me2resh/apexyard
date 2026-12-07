#!/usr/bin/env bash
# Run the update recipe. Keep operator choices explicit.
# shellcheck disable=SC1091
# Parse this function before any file update can replace the runner itself.
update_main() {
set -uo pipefail
script_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd) || exit 2
root=${APEXYARD_UPDATE_ROOT:-$(git rev-parse --show-toplevel)} || exit 2

ask() {
  local prompt=$1 default=$2 answer
  if [ "$YES" = 1 ]; then printf '%s' "$default"; return; fi
  printf '%s ' "$prompt" >&2
  IFS= read -r answer || { echo 'Input is required.' >&2; return 2; }
  printf '%s' "${answer:-$default}"
}

YES=0
CONFIRM_SECURITY=0
CHECK=0
OFFLINE=0
TARGET_REF=''
TO=''
# shellcheck disable=SC1091
source "$script_root/bin/_lib-update-chain.sh"
FROM_DEV=0
DRY_RUN=0
PLAN=0
GIT_MERGE=0
REBASE=0
SKIP_MIGRATIONS=0
SKIP_ADAPTER_SYNC=0
FROM_VERSION_OVERRIDE=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --yes) YES=1 ;;
    --confirm-security) CONFIRM_SECURITY=1 ;;
    --check) CHECK=1 ;;
    --offline) OFFLINE=1 ;;
    --repo|--target-ref|--to)
      [ "$#" -ge 2 ] && [ -n "$2" ] || exit 2
      flag=$1; shift
      case "$flag" in --repo) root=$1 ;; --target-ref) TARGET_REF=$1 ;; --to) TO=$1 ;; esac ;;
    --to=*) TO=${1#--to=} ;;
    --help|-h)
      echo 'Usage: update.sh [--to TAG] [--plan|--dry-run|--check] [--from-version TAG]'
      echo 'Local smoke: --repo DIR --offline --target-ref REF --from-version TAG'
      exit 0 ;;
    --from-dev)         FROM_DEV=1 ;;
    --dry-run)          DRY_RUN=1 ;;
    --plan)             PLAN=1 ;;
    --git-merge)        GIT_MERGE=1 ;;
    --rebase)           REBASE=1 ;;
    --skip-migrations)  SKIP_MIGRATIONS=1 ;;
    --skip-adapter-sync) SKIP_ADAPTER_SYNC=1 ;;
    --from-version)     [ "$#" -ge 2 ] || exit 2; shift; FROM_VERSION_OVERRIDE="$1" ;;
    --from-version=*)   FROM_VERSION_OVERRIDE="${1#--from-version=}" ;;
    *) echo "Unknown update argument: $1" >&2; exit 2 ;;
  esac
  shift
done

cd "$root" || exit 2
root=$(pwd -P)
export OPS_ROOT=$root
[ -z "$TO" ] || version_valid "$TO" || { echo 'Invalid --to tag.' >&2; exit 2; }
if [ -n "$TO" ] && { [ "$FROM_DEV" = 1 ] || [ -n "$TARGET_REF" ]; }; then
  echo '--to cannot be combined with another target.' >&2; exit 2
fi
# Resolve the upstream ref + sync-branch suffix once, at the top, so every
# downstream step references the same target.
if [ "$FROM_DEV" = "1" ]; then
  UPSTREAM_REF=upstream/dev
  BRANCH_SUFFIX=sync-upstream-dev
  # Pre-release work has no release tag - chain walking is meaningless.
  SKIP_MIGRATIONS=1
else
  UPSTREAM_REF=upstream/main
  BRANCH_SUFFIX=sync-upstream-apexyard
fi

# Validate the stable or D1 candidate anchor before any fetch.
if [ -n "$FROM_VERSION_OVERRIDE" ]; then
  if ! version_valid "$FROM_VERSION_OVERRIDE"; then
    echo "--from-version: expected vMAJOR.MINOR.PATCH or vMAJOR.MINOR.PATCH-rc.N (got '$FROM_VERSION_OVERRIDE')." >&2
    exit 1
  fi
fi

reconcile_installed_codex_adapter() {
  if [ "$SKIP_ADAPTER_SYNC" = "1" ]; then
    echo "Codex adapter reconciliation skipped (--skip-adapter-sync)."
    return 0
  fi
  if [ "$DRY_RUN" = "1" ]; then
    echo "DRY-RUN: would reconcile an installed Codex adapter."
    return 0
  fi

  local script
  script="$(git rev-parse --show-toplevel)/bin/sync-codex-adapter.sh"
  if [ ! -f "$script" ]; then
    echo "Codex adapter reconciliation failed: missing $script" >&2
    return 1
  fi
  bash "$script" --reconcile-installed
}

reconcile_installed_opencode_commands() {
  if [ "$SKIP_ADAPTER_SYNC" = "1" ]; then
    echo "opencode command reconciliation skipped (--skip-adapter-sync)."
    return 0
  fi
  local root script
  root="$(git rev-parse --show-toplevel)"
  if [ ! -f "$root/.opencode/plugins/apexyard.ts" ] && [ ! -d "$root/.opencode/plugins/apexyard" ]; then
    return 0
  fi
  if [ "$DRY_RUN" = "1" ]; then
    echo "DRY-RUN: would regenerate opencode command wrappers."
    return 0
  fi
  script="$root/bin/sync-opencode-commands.sh"
  if [ ! -f "$script" ]; then
    echo "opencode command reconciliation failed: missing $script" >&2
    return 1
  fi
  bash "$script" --root "$root"
}


PLAN_FILE=''
skill_marker=''
# The EXIT trap invokes this function.
# shellcheck disable=SC2329
cleanup() {
  [ -z "$PLAN_FILE" ] || rm -f "$PLAN_FILE" "$PLAN_FILE.err" "$PLAN_FILE.paths"
  [ -z "$skill_marker" ] || rm -f "$skill_marker"
}
trap cleanup EXIT
# A CLI session has no harness marker. A harness session retains its marker.
if [ "$CHECK" = 0 ] && [ -n "${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}" ]; then

marker_home="$(git rev-parse --show-toplevel)"
. "$marker_home/.claude/hooks/_lib-session-markers.sh"
skill_marker=$(active_bootstrap_marker_path "$marker_home") || { echo "A session id is required. Restart through the harness adapter." >&2; exit 2; }
mkdir -p "$marker_home/.claude/session" && echo "update" > "$skill_marker"

fi
if [ "$FROM_DEV" = 1 ]; then
  echo 'PRE-RELEASE SYNC: pulling from upstream/dev. This is unreleased work.' >&2
fi

# 1a. upstream remote exists
git remote | grep -qx upstream || {
  if [ "$CHECK" = 1 ]; then echo 'apexyard update: upstream remote not found' >&2; exit 2; fi
  echo "No 'upstream' remote configured."
  echo "Add it with:"
  echo "  git remote add upstream https://github.com/me2resh/apexyard.git"
  echo "Then re-run /update."
  exit 1
}

# 1b. working tree is clean
if [ "$CHECK" = 0 ] && [ -n "$(git status --porcelain)" ]; then
  echo "Working tree is dirty. Commit or stash first, then re-run /update."
  exit 1
fi

# 1c. on default branch
DEFAULT_BRANCH=$(git symbolic-ref refs/remotes/origin/HEAD --short 2>/dev/null | sed 's|origin/||')
DEFAULT_BRANCH=${DEFAULT_BRANCH:-main}
CURRENT_BRANCH=$(git branch --show-current)
if [ "$CHECK" = 0 ] && [ "$CURRENT_BRANCH" != "$DEFAULT_BRANCH" ]; then
  echo "Not on default branch ($DEFAULT_BRANCH). Currently on: $CURRENT_BRANCH"
  echo "Run: git checkout $DEFAULT_BRANCH"
  exit 1
fi

if [ "$OFFLINE" = 0 ]; then
  git fetch upstream --quiet --tags || exit 1
  if [ "$CHECK" = 0 ]; then git fetch origin --quiet || exit 1; fi
fi
latest_stable() {
  git tag --list --merged "$1" | LC_ALL=C grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | version_sort | tail -1
}
UPSTREAM_TAG=$(latest_stable upstream/main)
LOCAL_TAG=$(latest_stable main)
if [ -n "$TO" ]; then
  git rev-parse --verify "refs/tags/$TO^{commit}" >/dev/null || exit 2
  UPSTREAM_REF=$TO
  UPSTREAM_TAG=$TO
  BRANCH_SUFFIX="sync-upstream-$TO"
elif [ -n "$TARGET_REF" ]; then
  UPSTREAM_REF=$TARGET_REF
  UPSTREAM_TAG=$(latest_stable "$TARGET_REF")
elif [ "$FROM_DEV" = 0 ]; then
  # A candidate accidentally reachable from main must not become a default target.
  candidate_tags=$(git tag --points-at upstream/main | LC_ALL=C grep -E -- '-rc\.[0-9]+$') || candidate_tags=''
  if [ -n "$candidate_tags" ]; then
    [ -n "$UPSTREAM_TAG" ] || { echo 'No stable target.' >&2; exit 2; }
    UPSTREAM_REF=$UPSTREAM_TAG
  fi
fi
if [ "$CHECK" = 1 ]; then
  lib_dir=${APEXYARD_LIB_DIR:-$script_root/bin}
  if [ -f "$lib_dir/_lib-ownership.sh" ]; then
    source "$lib_dir/_lib-ownership.sh"
  else
    echo 'ownership manifest library not found' >&2
    ownership_class() { echo unknown; }
    ownership_is_security() { return 1; }
  fi
  check_base=${FROM_VERSION_OVERRIDE:-$(migration_current_version)}
  git diff --name-only "$check_base" "$UPSTREAM_REF" > /dev/null || exit 2
  echo '!!! SECURITY-OWNED CHANGES !!!'
  while IFS= read -r path; do
    ownership_is_security "$path" && printf '  %s [%s]\n' "$path" "$(ownership_class "$path" || echo unmatched)"
  done < <(git diff --name-only "$check_base" "$UPSTREAM_REF")
  echo 'Other changes:'
  while IFS= read -r path; do
    ownership_is_security "$path" || printf '  %s [%s]\n' "$path" "$(ownership_class "$path" || echo unmatched)"
  done < <(git diff --name-only "$check_base" "$UPSTREAM_REF")
  exit 0
fi

ENGINE="$script_root/bin/update-files.sh"
PLAN_FILE=$(mktemp "${TMPDIR:-/tmp}/apexyard-plan.XXXXXXXX")
SYNC_MODE=git
PLAN_ERROR=""
if [ "$GIT_MERGE" = "0" ] && [ -f "$ENGINE" ]; then
  if bash "$ENGINE" --plan --target "$UPSTREAM_REF" \
      ${FROM_VERSION_OVERRIDE:+--base "$FROM_VERSION_OVERRIDE"} > "$PLAN_FILE" 2> "$PLAN_FILE.err"; then
    SYNC_MODE=files
  else
    SYNC_MODE=ask
    PLAN_ERROR=$(cat "$PLAN_FILE.err")
  fi
elif [ "$GIT_MERGE" = "0" ]; then
  SYNC_MODE=ask
  PLAN_ERROR="bin/update-files.sh is not in this fork."
fi


if [ "$PLAN" = 1 ]; then
  if [ "$SYNC_MODE" = files ]; then cat "$PLAN_FILE"; exit 0; fi
  echo "$PLAN_ERROR" >&2
  exit 2
fi
if [ "$SYNC_MODE" = ask ]; then
  echo "$PLAN_ERROR" >&2
  answer=$(ask 'Use the history merge? [y/N]' n) || exit 2
  [ "$answer" = y ] || exit 0
  SYNC_MODE=git
fi

AHEAD=$(git rev-list --count "$UPSTREAM_REF..$DEFAULT_BRANCH") || exit 2
BEHIND=$(git rev-list --count "$DEFAULT_BRANCH..$UPSTREAM_REF") || exit 2
# Capture the anchor and candidate base before the engine replaces files.
CURRENT_VERSION=${FROM_VERSION_OVERRIDE:-$(migration_current_version)}
ANCHOR_REF=$CURRENT_VERSION
LEGACY_CANDIDATE_STATE=0
[ -f "$root/.claude/migration-state.tsv" ] || LEGACY_CANDIDATE_STATE=1
CHAIN_BASE=$CURRENT_VERSION
case "$CURRENT_VERSION" in
  *-rc.*) CHAIN_BASE=$(migration_candidate_base "$CURRENT_VERSION" "$ANCHOR_REF") || exit 2 ;;
esac
TARGET_VERSION=${UPSTREAM_TAG:-}
reconcile() {
  reconcile_installed_codex_adapter || return 1
  reconcile_installed_opencode_commands
}
if [ "$AHEAD" = 0 ] && [ "$BEHIND" = 0 ] && [ "$CURRENT_VERSION" = "$TARGET_VERSION" ]; then
  reconcile || exit 1
  echo 'Fork is up to date with upstream/main. Nothing to sync.'
  exit 0
fi
printf 'Fork has %s local commits and is %s commits behind %s.\n' "$AHEAD" "$BEHIND" "$UPSTREAM_REF"
git log --oneline -20 "$DEFAULT_BRANCH..$UPSTREAM_REF"
if [ "$DRY_RUN" = 1 ]; then
  if [ "$FROM_DEV" = 0 ] && [ -n "$TARGET_VERSION" ]; then
    MIGRATION_TREE_REF=$UPSTREAM_REF migration_chain "$CHAIN_BASE" "$TARGET_VERSION" || exit 2
  fi
  reconcile
  exit $?
fi
default=y
if [ "$FROM_DEV" = 0 ] && [ -z "$TO" ] && [ -z "$TARGET_REF" ] && [ "$UPSTREAM_TAG" = "$LOCAL_TAG" ]; then default=n; fi
answer=$(ask "Proceed with sync? [$default]" "$default") || exit 2
case "$answer" in y|Y|yes) ;; *) reconcile; exit $? ;; esac
if [ "$SYNC_MODE" = git ] && [ "$REBASE" = 0 ]; then
  answer=$(ask 'Strategy: [1] merge, [2] rebase. Choose [1]:' 1) || exit 2
  [ "$answer" != 2 ] || REBASE=1
fi
TICKET=${APEXYARD_UPDATE_TICKET:-}

# Find or create a tracking issue. If a recent "sync" issue is open, reuse its number.
# Otherwise prompt the user to create one (or offer to create it via `gh issue create`).

# $BRANCH_SUFFIX was set in the pre-step:
#   sync-upstream-apexyard  for upstream/main (default)
#   sync-upstream-dev       for upstream/dev (--from-dev)
if [ -n "$TICKET" ]; then
  BRANCH="chore/#${TICKET}-${BRANCH_SUFFIX}"
else
  BRANCH="chore/${BRANCH_SUFFIX}"
fi
# Use a distinct branch for a later update while an earlier sync branch exists.
if git show-ref --verify --quiet "refs/heads/$BRANCH"; then BRANCH="$BRANCH-$(date -u +%Y%m%dT%H%M%SZ)-$$"; fi
git switch -c "$BRANCH" || exit 2


if [ "$SYNC_MODE" = files ]; then

security_args=()
[ "$CONFIRM_SECURITY" = 0 ] || security_args+=(--confirm-security)
bash "$ENGINE" --apply --target "$UPSTREAM_REF" \
  ${FROM_VERSION_OVERRIDE:+--base "$FROM_VERSION_OVERRIDE"} ${security_args[@]+"${security_args[@]}"}
ENGINE_EXIT=$?


  if [ "$ENGINE_EXIT" = 3 ] && [ "$CONFIRM_SECURITY" = 0 ] && [ -t 0 ] && [ "$YES" = 0 ]; then
    answer=$(ask 'Keep these gate edits and continue? [y/N]' n) || exit 2
    [ "$answer" = y ] || exit 3
    bash "$ENGINE" --apply --target "$UPSTREAM_REF" \
      ${FROM_VERSION_OVERRIDE:+--base "$FROM_VERSION_OVERRIDE"} --confirm-security
    ENGINE_EXIT=$?
  fi
  if [ "$ENGINE_EXIT" != 0 ]; then
    # The engine wrote nothing. Remove only the empty branch this run created.
    git switch "$DEFAULT_BRANCH" && git branch -d "$BRANCH" || exit 2
    exit "$ENGINE_EXIT"
  fi

awk -F '\t' '$1 == "updated" || $1 == "merged" { print $3 }' "$PLAN_FILE" > "$PLAN_FILE.paths"
# A deleted path needs git rm. git add on a missing path fails.
while IFS= read -r p; do
  if [ -e "$p" ]; then git add -- "$p"; else git rm -q --cached -- "$p" 2>/dev/null || true; fi
done < "$PLAN_FILE.paths"
git add -- .claude/framework-version 2>/dev/null || true
# Same ticket rule as the branch name in step 5. Never write "chore(#)".
if [ -n "$TICKET" ]; then
  SUBJECT="chore(#${TICKET}): sync framework files from $UPSTREAM_REF"
else
  SUBJECT="chore: sync framework files from $UPSTREAM_REF"
fi
if git diff --cached --quiet; then
  # Exit 0 with no updated or merged path: there is nothing to commit.
  echo "No framework file changed. Nothing to commit."
else
  git commit -m "$SUBJECT"
fi
rm -f "$PLAN_FILE" "$PLAN_FILE.paths" "$PLAN_FILE.err"


else
  if [ "$REBASE" = 1 ]; then
    git rebase "$UPSTREAM_REF" || exit 1
  else
    git merge "$UPSTREAM_REF" --no-edit || exit 1
  fi
fi
# Deprecated keys are advisory. Never remove one without the operator's choice.
if [ -f .claude/hooks/_lib-detect-deprecated-config.sh ]; then

source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-detect-deprecated-config.sh"
DEPRECATED=$(detect_deprecated_config_keys)


  if [ -n "$DEPRECATED" ]; then
    printf 'Config keys absent from defaults:\n%s\n' "$DEPRECATED"
    answer=$(ask 'Remove [y], keep [n], or show [s]? [n]' n) || exit 2
    if [ "$answer" = s ]; then
      show_deprecated_config_keys
      answer=$(ask 'Remove these keys? [y/N]' n) || exit 2
    fi
    if [ "$answer" = y ]; then
      cp .claude/project-config.json .claude/project-config.json.bak || exit 2
      remove_deprecated_config_keys || exit 2
    fi
  fi
fi
# Legacy split-portfolio offer precedes the version chain.
if [ -f .claude/hooks/_lib-portfolio-paths.sh ]; then

source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-read-config.sh"
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-portfolio-paths.sh"

# Already v2 (or single-fork) - no migration needed.
if portfolio_is_v2; then
  V2_NEEDED=0
elif ! jq -e '.portfolio.registry' .claude/project-config.json >/dev/null 2>&1; then
  # No portfolio block at all -> single-fork mode -> no migration.
  V2_NEEDED=0
else
  # Has a portfolio block (split-portfolio) but no .apexyard-fork marker
  # -> pre-v2 split-portfolio adopter. Migration applies.
  V2_NEEDED=1
fi


if [ "$V2_NEEDED" = 1 ]; then
  answer=$(ask 'Migrate to split-portfolio v2? [Y/n/dry-run]' Y) || exit 2
  if [ "$answer" = dry-run ]; then
    echo 'Copy onboarding, move workspace, then write the v2 marker and config.'
  elif [ "$answer" = Y ] || [ "$answer" = y ]; then

SIBLING_ROOT=$(dirname "$(jq -r '.portfolio.registry' .claude/project-config.json)")
# e.g. SIBLING_ROOT=../apexyard-portfolio


    answer=$(ask 'Copy onboarding.yaml to the sibling repo? [Y/n]' Y) || exit 2
    if [ "$answer" != n ]; then

if [ -f onboarding.yaml ] && [ ! -f "$SIBLING_ROOT/onboarding.yaml" ]; then
  # COPY (cp -p preserves mtimes/permissions). The sibling-repo copy
  # becomes the canonical source of truth; the public-fork copy is left
  # on disk as a snapshot for the legacy ops-root walk-up fallback.
  cp -p onboarding.yaml "$SIBLING_ROOT/onboarding.yaml"
  (cd "$SIBLING_ROOT" && git add onboarding.yaml)

  # Untrack from the public fork so future commits don't ship it.
  # The file stays on disk (gitignored in the next sub-step) as a
  # legacy-tool snapshot.
  git rm --cached onboarding.yaml 2>/dev/null || true
elif [ -f "$SIBLING_ROOT/onboarding.yaml" ] && [ -f onboarding.yaml ]; then
  # Both present - sibling is canonical; we still need to untrack the
  # public-fork copy if it's currently tracked. Idempotent.
  git rm --cached onboarding.yaml 2>/dev/null || true
fi

fi
    answer=$(ask 'Move workspace to the sibling repo? [Y/n]' Y) || exit 2
    if [ "$answer" != n ]; then

if [ -d workspace ] && [ "$(ls -A workspace 2>/dev/null)" ]; then
  mkdir -p "$SIBLING_ROOT/workspace"
  # Move each entry individually so we don't trip on `mv` of a populated dir
  # to an existing dir (some shells refuse).
  for entry in workspace/*; do
    [ -e "$entry" ] || continue
    name=$(basename "$entry")
    # workspace/README.md is a committed framework artefact explaining the
    # workspace/*/ convention - it stays in the public fork (matches the
    # manual recipe in docs/multi-project.md section "What if you want to migrate
    # by hand?"). See AgDR-0021 section G for the rationale.
    if [ "$name" = "README.md" ]; then
      continue
    fi
    if [ -e "$SIBLING_ROOT/workspace/$name" ]; then
      echo "WARNING: workspace/$name exists in BOTH locations - skipped." >&2
      continue
    fi
    mv "$entry" "$SIBLING_ROOT/workspace/$name"
  done
fi

fi

NEEDS=()
grep -qxF onboarding.yaml .gitignore 2>/dev/null || NEEDS+=(onboarding.yaml)
grep -qxF 'workspace/*' .gitignore 2>/dev/null || NEEDS+=('workspace/*')
grep -qxF '!workspace/README.md' .gitignore 2>/dev/null || NEEDS+=('!workspace/README.md')

if [ "${#NEEDS[@]}" -gt 0 ]; then
  {
    echo ""
    echo "# Split-portfolio v2 (framework >= #242): onboarding + workspace entries live in the private sibling repo."
    for n in "${NEEDS[@]}"; do echo "$n"; done
  } >> .gitignore
  git add .gitignore
fi

if [ ! -f .apexyard-fork ]; then
  echo "# This file marks the directory as an ApexYard ops fork (split-portfolio v2)." > .apexyard-fork
  git add .apexyard-fork
fi

PCONFIG=.claude/project-config.json
if [ -f "$PCONFIG" ]; then
  TMP=$(mktemp)
  jq --arg onb "$SIBLING_ROOT/onboarding.yaml" \
     --arg ws "$SIBLING_ROOT/workspace" \
     '.portfolio.onboarding = (.portfolio.onboarding // $onb)
      | .portfolio.workspace_dir = (.portfolio.workspace_dir // $ws)' \
     "$PCONFIG" > "$TMP" && mv "$TMP" "$PCONFIG"
  # The override is not tracked.
fi

portfolio_clear_cache
if portfolio_validate >/dev/null 2>&1; then
  echo "OK Migration to split-portfolio v2 layout complete."
  echo "  Files moved to: $SIBLING_ROOT"
  echo "  Public-fork changes staged for review (git diff --cached)."
  echo "  Don't forget to commit + push the sibling repo as well:"
  echo "    cd $SIBLING_ROOT && git status"
else
  echo "ERROR Migration left portfolio_validate broken - fix manually:"
  portfolio_validate
fi

  fi
fi
fi
# State is adopter-owned and is written only after a successful script.
state="$root/.claude/migration-state.tsv"
if [ -L "$state" ]; then echo 'Refuse a linked migration state file.' >&2; exit 2; fi
migration_hash() { git hash-object "$(migration_script_path "$1")"; }
migration_completed() {
  local pair=$1 hash recorded old
  hash=$(migration_hash "$pair") || return 2
  recorded=''
  if [ -f "$state" ]; then
    recorded=$(awk -F '\t' -v pair="$pair" '$1 == pair {print $2}' "$state")
  fi
  case "$CURRENT_VERSION" in
    *-rc.*)
      if [ -n "$recorded" ]; then [ "$recorded" = "$hash" ]; return; fi
      [ "$LEGACY_CANDIDATE_STATE" = 1 ] || return 1
      # Legacy candidates had no state. Compare their immutable tree.
      old=$(git rev-parse --verify "$ANCHOR_REF:.claude/migrations/$pair.sh" 2>/dev/null) || return 1
      [ "$old" = "$hash" ] || return 1
      migration_record "$pair" || return 2
      return 0 ;;
  esac
  return 1
}
migration_record() {
  local pair=$1 hash tmp
  hash=$(migration_hash "$pair") || return 2
  tmp=$(mktemp "$root/.claude/.migration-state.XXXXXXXX") || return 2
  if [ -f "$state" ]; then
    awk -F '\t' -v pair="$pair" '$1 != pair' "$state" > "$tmp" || { rm -f "$tmp"; return 2; }
  fi
  printf '%s\t%s\n' "$pair" "$hash" >> "$tmp"
  mv "$tmp" "$state" || return 2
  git add -- .claude/migration-state.tsv
}
if [ "$FROM_DEV" = 0 ] && [ -n "$TARGET_VERSION" ]; then
  if [ "$CURRENT_VERSION" = unknown ]; then
    migration_known_versions
    CURRENT_VERSION=$(ask 'Enter the base version, skip, or abort:' abort) || exit 2
    case "$CURRENT_VERSION" in
      abort) exit 1 ;;
      skip) SKIP_MIGRATIONS=1 ;;
    esac
    CHAIN_BASE=$CURRENT_VERSION
  fi
  [ "$CURRENT_VERSION" != skip ] || CHAIN_BASE=$TARGET_VERSION
  CHAIN=$(migration_chain "$CHAIN_BASE" "$TARGET_VERSION") || exit 2
  if [ -z "$CHAIN" ] && [ "$CURRENT_VERSION" != "$TARGET_VERSION" ] && [ "$SKIP_MIGRATIONS" = 0 ]; then
    echo 'No complete migration chain. Check the base version.' >&2
    exit 2
  fi
  while IFS= read -r PAIR; do
    [ -n "$PAIR" ] || continue
    if [ "$SKIP_MIGRATIONS" = 1 ]; then
      echo "Skipped migration: bash .claude/migrations/$PAIR.sh"
      continue
    fi
    if migration_completed "$PAIR"; then
      echo "$PAIR unchanged. Do not repeat."
      continue
    fi
    answer=$(ask "$PAIR: apply [Y], skip [n], show [d], skip-all [a]?" Y) || exit 2
    if [ "$answer" = d ]; then
      cat "$(migration_script_path "$PAIR")"
      answer=$(ask 'Apply? [Y/n]' Y) || exit 2
    fi
    case "$answer" in
      a) SKIP_MIGRATIONS=1 ;;
      n) echo "Skipped migration: bash .claude/migrations/$PAIR.sh" ;;
      *) migration_run "$PAIR" || exit $?
         migration_record "$PAIR" || exit 2 ;;
    esac
  done <<< "$CHAIN"

migration_write_anchor "$TARGET_VERSION"
git add .claude/framework-version 2>/dev/null || true

fi
# Topology changes remain an optional, per-file offer.
if [ -f .claude/hooks/_lib-portfolio-paths.sh ]; then

source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-read-config.sh"
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-portfolio-paths.sh"

PROJECTS_DIR=$(portfolio_projects_dir)
OPS_ROOT="$(git rev-parse --show-toplevel)"

DRIFTED=()
for proj in "$PROJECTS_DIR"/*/; do
  [ -d "$proj" ] || continue
  anchor="$proj/.topology"
  [ -f "$anchor/name" ] || continue
  [ -f "$anchor/VERSION" ] || continue

  topology=$(cat "$anchor/name")
  instantiated_ver=$(cat "$anchor/VERSION")
  framework_ver=$(cat "$OPS_ROOT/topologies/$topology/VERSION" 2>/dev/null)

  if [ -z "$framework_ver" ]; then
    echo "WARNING: $proj uses topology '$topology' but topologies/$topology/ is missing in this framework version."
    continue
  fi

  if [ "$instantiated_ver" != "$framework_ver" ]; then
    DRIFTED+=("$(basename "$proj")|$topology|$instantiated_ver|$framework_ver")
  fi
done


for item in ${DRIFTED[@]+"${DRIFTED[@]}"}; do
  IFS='|' read -r project topology old new <<< "$item"
  echo "Topology drift: $project ($old -> $new)"
  answer=$(ask 'Update topology files? [y/N/dry-run]' n) || exit 2
  case "$answer" in y|dry-run) ;; *) continue ;; esac
  preview=$answer
  for category in handbooks golden-paths templates; do
    [ -d "$root/topologies/$topology/$category" ] || continue
    while IFS= read -r file; do
      relative=${file#"$root/topologies/$topology/"}
      dest="$PROJECTS_DIR/$project/$relative"
      diff -u "$dest" "$file" || true
      [ "$preview" != dry-run ] || continue
      answer=$(ask "$relative: copy [y], keep [n], skip project [s]? [n]" n) || exit 2
      [ "$answer" != s ] || break
      [ "$answer" = y ] || continue
      mkdir -p "$(dirname "$dest")" && cp "$file" "$dest" || exit 2
    done < <(find "$root/topologies/$topology/$category" -type f)
    [ "$answer" != s ] || break
  done
  if [ "$preview" != dry-run ] && [ "$answer" != s ]; then
    printf '%s\n' "$new" > "$PROJECTS_DIR/$project/.topology/VERSION"
  fi
done
fi
reconcile || exit 1
if [ "$SKIP_ADAPTER_SYNC" = 0 ] && [ -f bin/manage-portfolio-adapters.sh ]; then
  bash bin/manage-portfolio-adapters.sh --install || exit 1
fi
if [ -f bin/record-origin-verified-public.sh ]; then
  bash bin/record-origin-verified-public.sh || true
fi
printf 'Synced to %s on branch %s. Review the changes before you push.\n' "$UPSTREAM_REF" "$BRANCH"

}
update_main "$@"; exit $?
