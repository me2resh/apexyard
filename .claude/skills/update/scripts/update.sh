#!/usr/bin/env bash
# Run the update recipe. Keep operator choices explicit.
# shellcheck disable=SC1091
# Parse this function before any file update can replace the runner itself.
update_main() {
set -uo pipefail
script_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd) || exit 2
root=${APEXYARD_UPDATE_ROOT:-$(git rev-parse --show-toplevel)} || exit 2

# Hand off before the old-layout upstream and dirty-tree checks.
source "$script_root/.claude/hooks/_lib-read-config.sh"
if [ "$(cd "$root" && config_get '.install.layout')" = local-copy ]; then
  exec bash "$script_root/bin/apexyard-copy-update.sh" "$@"
fi

# Choices use flags in the harness and stdin only at a terminal.
DECISION_IDS=()
DECISION_VALUES=()
set_decision() {
  DECISION_IDS+=("$1")
  DECISION_VALUES+=("$2")
}
ask() {
  local id=$1 options=$2 prompt=$3 default=$4 i value=''
  answer=''
  for ((i=0; i<${#DECISION_IDS[@]}; i++)); do
    if [ "${DECISION_IDS[$i]}" = "$id" ]; then value=${DECISION_VALUES[$i]}; fi
  done
  if [ -n "$value" ]; then
    case ",$options," in
      *",$value,"*) answer=$value; return 0 ;;
      *) echo "Invalid choice for $id: $value (choose $options)." >&2; return 2 ;;
    esac
  fi
  if [ "$YES" = 1 ] && [ "$id" != workspace-move ]; then answer=$default; return 0; fi
  printf '%s\n' "$prompt"
  if [ ! -t 0 ]; then
    printf 'DECISION %s %s %s\n' "$id" "$options" "$default"
    return 20
  fi
  IFS= read -r answer || return 2
  answer=${answer:-$default}
  case "$options:$answer" in
    run,skip*:[yY]) answer=run ;;
    run,skip*:[nN]) answer=skip ;;
    run,skip,show,skip-all:d) answer=show ;;
    run,skip,show,skip-all:a) answer=skip-all ;;
    Y,n*:[yY]) answer=Y ;;
    Y,n*:N) answer=n ;;
    yes,no:[yY]) answer=yes ;;
    yes,no:[nN]) answer=no ;;
    y,n*:[yY]) answer=y ;;
    y,n*:N) answer=n ;;
    merge,rebase:1) answer=merge ;;
    merge,rebase:2) answer=rebase ;;
  esac
  # A ticket entered at a terminal can be a numeric issue ID.
  if [ "$id" = ticket ] && [[ "$answer" =~ ^[0-9]+$ ]]; then return 0; fi
  case ",$options," in
    *",$answer,"*) return 0 ;;
    *) echo "Invalid choice for $id: $answer (choose $options)." >&2; return 2 ;;
  esac
}

YES=0
CONFIRM_SECURITY=0
CHECK=0
OFFLINE=0
TARGET_REF=''
TO=''
CONTINUE=0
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
    --continue) CONTINUE=1 ;;
    --proceed) set_decision proceed y ;;
    --proceed=*) value=${1#*=}; [ "$value" != no ] || value=n; [ "$value" != yes ] || value=y; set_decision proceed "$value" ;;
    --history-merge=*|--strategy=*|--ticket=*|--deprecated=*|--split-portfolio=*|--onboarding-copy=*|--workspace-move=*|--base-version=*)
      key=${1%%=*}; set_decision "${key#--}" "${1#*=}" ;;
    --migration|--topology|--topology-file)
      [ "$#" -ge 2 ] || exit 2
      key=${1#--}; shift
      [[ "$1" = *=* ]] || exit 2
      set_decision "$key:${1%%=*}" "${1#*=}" ;;
    --decision)
      [ "$#" -ge 2 ] || exit 2; shift
      [[ "$1" = *=* ]] || exit 2
      set_decision "${1%%=*}" "${1#*=}" ;;
    --confirm-security) CONFIRM_SECURITY=1 ;;
    --check) CHECK=1 ;;
    --offline) OFFLINE=1 ;;
    --repo|--target-ref|--to)
      [ "$#" -ge 2 ] && [ -n "$2" ] || exit 2
      flag=$1; shift
      case "$flag" in --repo) root=$1 ;; --target-ref) TARGET_REF=$1 ;; --to) TO=$1 ;; esac ;;
    --to=*) TO=${1#--to=} ;;
    --help|-h)
      echo 'Choices: --proceed[=yes|no] --history-merge=y|n --strategy=merge|rebase --ticket=NUMBER|none'
      echo '--deprecated=y|n|s --split-portfolio=Y|n|dry-run --onboarding-copy=Y|n --workspace-move=yes|no'
      echo '--base-version=TAG|skip|abort --migration PAIR=run|skip|show|skip-all'
      echo '--topology PROJECT=y|n|dry-run --topology-file PROJECT/PATH=y|n|d|s'
      echo '--decision ID=VALUE answers a secondary confirmation. --continue resumes saved work.'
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

if [ "$YES" = 1 ] && [ -n "${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}" ] && [ "${CI:-}" != true ] && [ "${CI:-}" != 1 ]; then
  echo 'The agent path requires explicit decision flags. Do not use --yes.' >&2
  exit 2
fi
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
  # An adapter with no file list is compared with the version before this sync.
  export APEXYARD_ADAPTER_PREVIOUS_REV="${SYNC_HEAD:-}"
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


reconcile() {
  reconcile_installed_codex_adapter || {
    echo 'Fix the generator error, then retry: bash bin/sync-codex-adapter.sh --reconcile-installed' >&2
    return 1
  }
  reconcile_installed_opencode_commands || {
    printf 'Fix the generator error, then retry: bash bin/sync-opencode-commands.sh --root "%s"\n' "$root" >&2
    return 1
  }
}

state_path=$(git rev-parse --git-path apexyard-update-state)
STATE_KEYS='SYNC_TARGET SYNC_MODE UPSTREAM_REF TARGET_VERSION CURRENT_VERSION ANCHOR_REF CHAIN_BASE LEGACY_CANDIDATE_STATE BRANCH DEFAULT_BRANCH FROM_DEV SKIP_MIGRATIONS SKIP_ADAPTER_SYNC REBASE RESUME_PHASE SYNC_HEAD'
save_state() {
  local key tmp
  tmp=$(mktemp "${state_path}.XXXXXXXX") || return 2
  for key in $STATE_KEYS; do printf '%s\t%s\n' "$key" "${!key}"; done > "$tmp"
  mv "$tmp" "$state_path"
}
load_state() {
  local key value
  [ -f "$state_path" ] && [ ! -L "$state_path" ] || { echo 'No saved update to continue.' >&2; return 2; }
  while IFS=$'\t' read -r key value; do
    case " $STATE_KEYS " in *" $key "*) printf -v "$key" '%s' "$value" ;; *) return 2 ;; esac
  done < "$state_path"
}
RESUME_PHASE=offers
SYNC_HEAD=''
SYNC_TARGET=''
KEEP_MARKER=0
PLAN_FILE=''
skill_marker=''
# The EXIT trap invokes this function.
# shellcheck disable=SC2329
cleanup() {
  [ -z "$PLAN_FILE" ] || rm -f "$PLAN_FILE" "$PLAN_FILE.err" "$PLAN_FILE.paths"
  [ "$KEEP_MARKER" = 1 ] || [ -z "$skill_marker" ] || rm -f "$skill_marker"
}
trap cleanup EXIT
if [ "$FROM_DEV" = 1 ]; then
  echo 'PRE-RELEASE SYNC: pulling from upstream/dev. This is unreleased work; expect breakage.' >&2
  echo 'Revert hint: git reset --hard origin/main discards local changes. Preserve local work and obtain operator approval first.' >&2
fi

if [ "$CONTINUE" = 0 ]; then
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
  # Quiet on success. On failure, show git's own error (--quiet hides it).
  fetch_or_explain() {
    local step=$1 err rc=0 clash
    shift
    err=$(git fetch "$@" 2>&1 >/dev/null) || rc=$?
    [ "$rc" = 0 ] && return 0
    printf '%s\n' "$err" >&2
    clash=$(printf '%s\n' "$err" | awk '/would clobber existing tag/ {print $3}' | tr '\n' ' ')
    if [ -n "$clash" ]; then
      echo "update: $step failed: local tags clash with upstream tags: ${clash}" >&2
      echo "Next: compare each with 'git show-ref --tags <tag>' and 'git ls-remote --tags upstream <tag>', then delete the local tag you do not want with 'git tag -d <tag>' and run again." >&2
    else
      echo "update: $step failed. Next: fix the error above (check network and remote access), then run again, or use --offline." >&2
    fi
    return 1
  }
  fetch_or_explain 'git fetch upstream --tags' upstream --tags || exit 1
  if [ "$CHECK" = 0 ]; then fetch_or_explain 'git fetch origin' origin || exit 1; fi
fi
latest_stable() {
  local tag
  while IFS= read -r tag; do
    case "$tag" in *-rc.*) continue ;; esac
    if version_valid "$tag"; then printf '%s\n' "$tag"
    else echo "Ignoring malformed tag: $tag" >&2; fi
  done < <(git tag --list --merged "$1") | version_sort | tail -1
}
UPSTREAM_TAG=$(latest_stable upstream/main)
LOCAL_TAG=$(latest_stable main)
if [ -n "$TO" ]; then
  git rev-parse --verify "refs/tags/$TO^{commit}" >/dev/null 2>&1 || { echo "Unknown target tag: $TO" >&2; exit 2; }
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
  [ -z "$PLAN_ERROR" ] || echo "$PLAN_ERROR" >&2
  echo "No file-level plan: use --from-version TAG, or check bin/update-files.sh. History mode has no file plan."
  exit 0
fi
if [ "$SYNC_MODE" = ask ]; then
  echo "$PLAN_ERROR" >&2
  ask history-merge y,n 'Use the history merge? [y/N]' n || exit $?
  if [ "$answer" != y ]; then reconcile_installed_codex_adapter || exit 1; exit 0; fi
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
if [ "$FROM_DEV" = 0 ] && [ -n "$TARGET_VERSION" ]; then
  if [ "$CURRENT_VERSION" = unknown ]; then
    versions=$({ migration_known_versions; git tag --list | while IFS= read -r tag; do
      [[ "$tag" != *-rc.* ]] || continue
      version_valid "$tag" && printf '%s\n' "$tag"
    done; } | version_sort | uniq)
    printf '%s\n' "$versions"
    base_default=$(printf '%s\n' "$versions" | tail -2 | head -1)
    ask base-version "$(printf '%s' "$versions" | tr '\n' ','),skip,abort" 'Choose the last aligned release, skip migrations, or abort sync:' "${base_default:-abort}" || exit $?
    CURRENT_VERSION=$answer
    CHAIN_BASE=$answer
    case "$answer" in abort) exit 1 ;; skip) SKIP_MIGRATIONS=1; CHAIN_BASE=$TARGET_VERSION ;; esac
  fi
  if version_valid "$CURRENT_VERSION" && version_gt "$CURRENT_VERSION" "$TARGET_VERSION"; then
    echo "Refuse downgrade: anchor $CURRENT_VERSION is newer than target $TARGET_VERSION." >&2
    exit 2
  fi
  if [ "$SKIP_MIGRATIONS" = 0 ]; then
    CHAIN=$(MIGRATION_TREE_REF=$UPSTREAM_REF migration_chain "$CHAIN_BASE" "$TARGET_VERSION") || exit 2
    if [ -z "$CHAIN" ] && [ "$CURRENT_VERSION" != "$TARGET_VERSION" ]; then
      echo "No complete migration chain from $CHAIN_BASE to $TARGET_VERSION. No files were applied." >&2
      exit 2
    fi
  fi
fi
if [ "$AHEAD" = 0 ] && [ "$BEHIND" = 0 ] && [ "$CURRENT_VERSION" = "$TARGET_VERSION" ]; then
  reconcile || exit 1
  echo 'Fork is up to date with upstream/main. Nothing to sync.'
  exit 0
fi
if [ "$FROM_DEV" = 0 ]; then
  printf 'Planned migration chain (%s to %s):\n%s\n' "$CHAIN_BASE" "$TARGET_VERSION" "${CHAIN:-skipped}"
fi
if [ "$SYNC_MODE" = files ]; then
  cat "$PLAN_FILE"
else
  # History mode still previews the file engine plan when it can resolve a base.
  bash "$ENGINE" --plan --target "$UPSTREAM_REF" --base "$CURRENT_VERSION" 2>/dev/null || git diff --stat "$DEFAULT_BRANCH" "$UPSTREAM_REF"
fi
printf 'Fork has %s local commits and is %s commits behind %s.\n' "$AHEAD" "$BEHIND" "$UPSTREAM_REF"
echo 'Local commits (preserved):'
git log --oneline -20 "$UPSTREAM_REF..$DEFAULT_BRANCH"
[ "$AHEAD" -le 20 ] || printf '(%s more local commits)\n' "$((AHEAD - 20))"
echo 'Upstream commits to pull in:'
git log --oneline -20 "$DEFAULT_BRANCH..$UPSTREAM_REF"
[ "$BEHIND" -le 20 ] || printf '(%s more upstream commits)\n' "$((BEHIND - 20))"
if [ "$DRY_RUN" = 1 ]; then
  if [ "$FROM_DEV" = 0 ] && [ -n "$TARGET_VERSION" ]; then
    MIGRATION_TREE_REF=$UPSTREAM_REF migration_chain "$CHAIN_BASE" "$TARGET_VERSION" || exit 2
  fi
  reconcile
  exit $?
fi
default=y
if [ "$FROM_DEV" = 0 ] && [ -z "$TO" ] && [ -z "$TARGET_REF" ] && [ "$UPSTREAM_TAG" = "$LOCAL_TAG" ]; then default=n; fi
ask proceed y,n "Proceed with sync? [$default]" "$default" || exit $?
case "$answer" in y|Y|yes) ;; *) reconcile; exit $? ;; esac
if [ "$SYNC_MODE" = git ] && [ "$REBASE" = 0 ]; then
  [ "$AHEAD" -lt 50 ] || echo 'WARNING: 50+ commits. Rebase can require repeated conflict resolution.'
  ask strategy merge,rebase 'Sync strategy: merge preserves local history; rebase rewrites local SHAs. Choose merge:' merge || exit $?
  [ "$answer" != rebase ] || REBASE=1
fi
TICKET=${APEXYARD_UPDATE_TICKET:-}
if [ -z "$TICKET" ]; then
  # Numeric issue IDs are accepted separately from the fixed none choice.
  for ((i=0; i<${#DECISION_IDS[@]}; i++)); do
    [ "${DECISION_IDS[$i]}" != ticket ] || TICKET=${DECISION_VALUES[$i]}
  done
  if [ -z "$TICKET" ]; then
    ask ticket none 'Reuse a recent sync issue, create a tracking issue, or continue without one? Pass --ticket=NUMBER or --ticket=none.' none || exit $?
    TICKET=$answer
  fi
fi
if [ "$TICKET" = none ]; then TICKET=''; fi
case "$TICKET" in *[!0-9]*) echo 'Invalid ticket number.' >&2; exit 2 ;; esac
# A CLI session has no harness marker. A harness session retains its marker.
if [ "$CHECK" = 0 ] && [ -n "${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}" ]; then

marker_home="$(git rev-parse --show-toplevel)"
. "$marker_home/.claude/hooks/_lib-session-markers.sh"
skill_marker=$(active_bootstrap_marker_path "$marker_home") || { echo "A session id is required. Restart through the harness adapter." >&2; exit 2; }
mkdir -p "$marker_home/.claude/session" && echo "update" > "$skill_marker"

fi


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
SYNC_HEAD=$(git rev-parse HEAD)
SYNC_TARGET=$(git rev-parse "$UPSTREAM_REF")
save_state || exit 2
printf 'Saved update state: %s. Resume with update.sh --continue.\n' "$state_path"


history_conflict() {
  KEEP_MARKER=1
  echo "History conflict. Saved update state: $state_path"
  echo 'Resolve each file, stage each resolved path, then commit the merge or finish the rebase.'
  echo 'Then run: bash .claude/skills/update/scripts/update.sh --continue'
  echo 'To cancel, abort the merge or rebase. Keep the sync branch until you have reviewed its changes.'
  exit 1
}
if [ "$SYNC_MODE" = files ]; then

security_args=()
[ "$CONFIRM_SECURITY" = 0 ] || security_args+=(--confirm-security)
bash "$ENGINE" --apply --target "$UPSTREAM_REF" \
  ${FROM_VERSION_OVERRIDE:+--base "$FROM_VERSION_OVERRIDE"} ${security_args[@]+"${security_args[@]}"}
ENGINE_EXIT=$?


  if [ "$ENGINE_EXIT" = 3 ] && [ "$CONFIRM_SECURITY" = 0 ] && [ -t 0 ] && [ "$YES" = 0 ]; then
    ask security y,n 'Keep these gate edits and continue? [y/N]' n || exit $?
    [ "$answer" = y ] || exit 3
    bash "$ENGINE" --apply --target "$UPSTREAM_REF" \
      ${FROM_VERSION_OVERRIDE:+--base "$FROM_VERSION_OVERRIDE"} --confirm-security
    ENGINE_EXIT=$?
  fi
  if [ "$ENGINE_EXIT" != 0 ]; then
    # The engine wrote nothing. Remove only the empty branch this run created.
    git switch "$DEFAULT_BRANCH" && git branch -d "$BRANCH" || exit 2
    rm -f "$state_path"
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
    git rebase "$UPSTREAM_REF" || history_conflict
  else
    git merge "$UPSTREAM_REF" --no-edit || history_conflict
  fi
fi
else
  load_state || exit $?
  [ "$(git branch --show-current)" = "$BRANCH" ] || { echo "Continue on saved branch $BRANCH." >&2; exit 2; }
  if [ -n "$(git ls-files -u)" ] || [ -f "$(git rev-parse --git-path MERGE_HEAD)" ] || [ -d "$(git rev-parse --git-path rebase-merge)" ] || [ -d "$(git rev-parse --git-path rebase-apply)" ]; then
    echo 'Resolve and commit the history operation before --continue.' >&2; exit 1
  fi
  if [ "$SYNC_MODE" = files ]; then
    git merge-base --is-ancestor "$SYNC_HEAD" HEAD || { echo 'Saved sync history changed. Refuse continuation.' >&2; exit 2; }
  fi
  if [ "$SYNC_MODE" = git ]; then
  git merge-base --is-ancestor "$SYNC_TARGET" HEAD || {
    echo 'The saved target is not in HEAD. Finish the history operation before --continue.' >&2; exit 2;
  }
  fi
# A CLI session has no harness marker. A harness session retains its marker.
if [ "$CHECK" = 0 ] && [ -n "${CLAUDE_CODE_SESSION_ID:-${APEXYARD_SESSION_ID:-}}" ]; then

marker_home="$(git rev-parse --show-toplevel)"
. "$marker_home/.claude/hooks/_lib-session-markers.sh"
skill_marker=$(active_bootstrap_marker_path "$marker_home") || { echo "A session id is required. Restart through the harness adapter." >&2; exit 2; }
mkdir -p "$marker_home/.claude/session" && echo "update" > "$skill_marker"

fi

fi
# Deprecated keys are advisory. Never remove one without the operator's choice.
if [ "$RESUME_PHASE" = offers ] && [ -f .claude/hooks/_lib-detect-deprecated-config.sh ]; then

source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-detect-deprecated-config.sh"
DEPRECATED=$(detect_deprecated_config_keys)


  if [ -n "$DEPRECATED" ]; then
    printf 'Config keys absent from defaults:\n%s\n' "$DEPRECATED"
    ask deprecated y,n,s 'Remove [y], keep [n], or show [s]? [n]' n || exit $?
    if [ "$answer" = s ]; then
      show_deprecated_config_keys
      ask deprecated-confirm y,n 'Remove these keys? [y/N]' n || exit $?
    fi
    if [ "$answer" = y ]; then
      cp .claude/project-config.json .claude/project-config.json.bak || exit 2
      remove_deprecated_config_keys || exit 2
      echo 'Removed keys. Backup: .claude/project-config.json.bak. Compare: diff .claude/project-config.json.bak .claude/project-config.json'
    fi
  fi
fi
if [ "$RESUME_PHASE" = offers ]; then RESUME_PHASE='split'; save_state || exit 2; fi
# Legacy split-portfolio offer precedes the version chain.
if [ "$RESUME_PHASE" = split ] && [ -f .claude/hooks/_lib-portfolio-paths.sh ]; then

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
  echo 'Copy onboarding.yaml, move workspace entries, add ignore rules, and write the v2 marker and config.'
  ask split-portfolio Y,n,dry-run 'Migrate to split-portfolio v2? [Y/n/dry-run]' Y || exit $?
  if [ "$answer" = dry-run ]; then
    echo 'Copy onboarding, move workspace, then write the v2 marker and config.'
  elif [ "$answer" = Y ] || [ "$answer" = y ]; then

SIBLING_ROOT=$(dirname "$(jq -r '.portfolio.registry' .claude/project-config.json)")
# e.g. SIBLING_ROOT=../apexyard-portfolio


    ask onboarding-copy Y,n 'Copy onboarding.yaml to the sibling repo? [Y/n]' Y || exit $?
    copy_onboarding=$answer
    du -sh workspace 2>/dev/null || true
    ask workspace-move yes,no 'Move workspace to the sibling repo? [Y/n]' yes || exit $?
    move_workspace=$answer
    if [ "$copy_onboarding" != n ]; then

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
    if [ "$move_workspace" = yes ]; then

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
if [ "$RESUME_PHASE" = split ]; then RESUME_PHASE=migrations; save_state || exit 2; fi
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
if [ "$RESUME_PHASE" = migrations ] && [ "$FROM_DEV" = 0 ] && [ -n "$TARGET_VERSION" ]; then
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
    printf 'Script: .claude/migrations/%s.sh (%s lines)\n' "$PAIR" "$(wc -l < "$(migration_script_path "$PAIR")" | tr -d ' ')"
    ask "migration:$PAIR" run,skip,show,skip-all "$PAIR: apply, skip, show-diff, or skip-all remaining steps?" run || exit $?
    if [ "$answer" = show ]; then
      cat "$(migration_script_path "$PAIR")"
      ask "migration-confirm:$PAIR" run,skip 'Apply? [Y/n]' run || exit $?
    fi
    case "$answer" in
      skip-all) SKIP_MIGRATIONS=1 ;;
      skip) echo "Skipped migration: bash .claude/migrations/$PAIR.sh" ;;
      *) migration_run "$PAIR" || exit $?
         migration_record "$PAIR" || exit 2 ;;
    esac
  done <<< "$CHAIN"

migration_write_anchor "$TARGET_VERSION"
printf 'Framework version anchor advanced: %s -> %s\n' "$CURRENT_VERSION" "$TARGET_VERSION"
git add .claude/framework-version 2>/dev/null || true

fi
if [ "$RESUME_PHASE" = migrations ]; then RESUME_PHASE=topology; save_state || exit 2; fi
# Topology changes remain an optional, per-file offer.
if [ "$RESUME_PHASE" = topology ] && [ -f .claude/hooks/_lib-portfolio-paths.sh ]; then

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
  ask "topology:$project" y,n,dry-run 'Re-instantiate now? [y/N/dry-run]' n || exit $?
  case "$answer" in y|dry-run) ;; *)
    echo "Drift left in place. Re-run /update or /handover --topology $topology for $project."
    continue ;;
  esac
  preview=$answer
  for category in handbooks golden-paths templates; do
    [ -d "$root/topologies/$topology/$category" ] || continue
    while IFS= read -r file; do
      relative=${file#"$root/topologies/$topology/"}
      dest="$PROJECTS_DIR/$project/$relative"
      diff -u "$dest" "$file" || true
      [ "$preview" != dry-run ] || continue
      ask "topology-file:$project/$relative" y,n,d,s "$relative: copy [y], keep [n], diff [d], skip project [s]? [n]" n || exit $?
      if [ "$answer" = d ]; then
        diff -u "$dest" "$file" || true
        ask "topology-confirm:$project/$relative" y,n,s 'Copy, keep, or skip project? [n]' n || exit $?
      fi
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
RESUME_PHASE=reconcile
save_state || exit 2
reconcile || exit 1
if [ "$SKIP_ADAPTER_SYNC" = 0 ] && [ -f bin/manage-portfolio-adapters.sh ]; then
  bash bin/manage-portfolio-adapters.sh --install || exit 1
fi
if [ -f bin/record-origin-verified-public.sh ]; then
  bash bin/record-origin-verified-public.sh || true
fi
printf 'Target commit: %s. Commits: %s. Changed files: %s.\n' "$(git rev-parse "$UPSTREAM_REF")" "$(git rev-list --count "$SYNC_HEAD..HEAD")" "$(git diff --name-only "$SYNC_HEAD" | wc -l | tr -d ' ')"
rm -f "$state_path"
echo 'Next: inspect git status and git diff. Commit the migration state and anchor. Test the fork and open a sync PR.'
echo 'Merge sync PRs with a true merge commit (--merge). Never squash or rebase the sync PR.'
printf 'Synced to %s on branch %s. Review the changes before you push.\n' "$UPSTREAM_REF" "$BRANCH"

}
update_main "$@"; exit $?
