#!/bin/bash
# _lib-merge-behind.sh — decide whether a PR's head is behind its base
# branch, without relying on the forge's own `mergeStateStatus` field.
#
# WHY THIS EXISTS (me2resh/apexyard#1386)
# ----------------------------------------
# GitHub reports `mergeStateStatus=BEHIND` only when the base branch's
# ruleset has `strict_required_status_checks_policy=true`. When that policy
# is off — the common case, and the case #1386's own issue body describes —
# GitHub instead reports `BLOCKED`, `CLEAN`, or `UNKNOWN` for a PR that is
# genuinely behind its base. A check that reads `mergeStateStatus == BEHIND`
# therefore misses the exact race it was written to catch: a PR 8 or 19
# commits behind an unprotected base branch reports `BLOCKED`, `CLEAN`, or
# `UNKNOWN`, never `BEHIND`.
#
# This library computes "behind" directly from the compare API instead,
# which reports the real commit graph and does not depend on any ruleset
# setting.
#
# PUBLIC FUNCTIONS
# -----------------
#   is_pr_behind_base <owner/repo> <base_branch> <head_sha>
#       Echoes one of: true | false | unknown
#       - "true"    the base branch has commits the head does not (behind_by > 0)
#       - "false"   the head has every commit the base branch has (behind_by == 0)
#       - "unknown" the lookup failed (network/auth, a non-zero exit code
#                    even when stdout printed a number) or an argument was
#                    empty — the caller decides what "unknown" means; this
#                    function never blocks and always exits 0.
#
# The caller supplies the base branch name and the head SHA — this library
# does not itself resolve them, so it stays testable with a stubbed `gh`
# and has no opinion on where those values came from.

# Per-call gh timeout (#1796). Optional when a minimal test copies only this
# file — then fall back to bare `gh`.
if [ -z "${APEXYARD_GH_TIMEOUT_LOADED:-}" ]; then
  _rex_carry_timeout_lib="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_lib-gh-timeout.sh"
  if [ -r "$_rex_carry_timeout_lib" ]; then
    # shellcheck source=/dev/null
    . "$_rex_carry_timeout_lib"
    APEXYARD_GH_TIMEOUT_LOADED=1
  fi
  unset _rex_carry_timeout_lib
fi
if ! command -v apexyard_gh >/dev/null 2>&1; then
  apexyard_gh() { gh "$@"; }
fi

is_pr_behind_base() {
  local repo="$1" base="$2" head_sha="$3"
  if command -v tracker_review_kind >/dev/null 2>&1 && [ "$(tracker_review_kind "$repo")" = az ]; then
    local azure_behind
    azure_behind=$(_tracker_azure behind "$repo" "$base" "$head_sha") || azure_behind=unknown
    printf '%s\n' "$azure_behind"
    return 0
  fi
  if [ -z "$repo" ] || [ -z "$base" ] || [ -z "$head_sha" ]; then
    echo "unknown"
    return 0
  fi

  local behind_by rc
  behind_by=$(apexyard_gh api "repos/${repo}/compare/${base}...${head_sha}" -q '.behind_by' 2>/dev/null)
  rc=$?
  if [ "$rc" -eq 124 ]; then
    echo "unknown"
    return 0
  fi
  if [ "$rc" -ne 0 ]; then
    echo "unknown"
    return 0
  fi

  case "$behind_by" in
    ''|*[!0-9]*)
      echo "unknown"
      ;;
    0)
      echo "false"
      ;;
    *)
      echo "true"
      ;;
  esac
}

# ---------------------------------------------------------------------------
# CHEAPER MERGE REFRESH (me2resh/apexyard#1437)
# ---------------------------------------------------------------------------
# Two independent cost-cutters for the behind-base flow. Neither weakens the
# skew protection #1386 added — both fail closed on any uncertainty.
#
#   rex_approval_carries_over <owner/repo> <old_sha> <new_sha> <base_branch>
#       Echoes one of: true | false | unknown | timeout
#       "true" only when ALL of the following hold, each verified against
#       the forge (never against local git state alone — me2resh/apexyard#1437
#       round-2 review, Rex B1 + Hakim A1; hardened further in #1456; batched
#       in one GraphQL call per walk in #1796):
#         - Each step is a two-parent commit, per the forge GraphQL Commit
#           fields (oid, tree, parents), not local `git log`.
#         - The first-parent chain reaches <old_sha> within 10 merge steps.
#         - parent[1] is an ancestor of (or equal to) <base_branch>'s CURRENT
#           tip, resolved from repository.ref(qualifiedName: refs/heads/...)
#           in the same GraphQL query. The commits/{ref} endpoint is NOT used
#           for the tip: a tag with the same name can shadow a branch there.
#           Never a local ref — a local branch/remote-tracking ref can be
#           stale or attacker-set.
#         - Rex and CEO checks in the same process share one memoised chain
#           for the same (repo, new_sha, base). A forge timeout echoes
#           "timeout" (gate exits 2).
#           This is the fix for the critical bypass an earlier version had:
#           checking only parent[0] lets an attacker merge in ANY second
#           parent (e.g. a throwaway descendant of the approved commit) and
#           still pass, because nothing verified that second parent was
#           actually the real base.
#         - the merge is reproducible: `git merge-tree --write-tree
#           <parent0> <parent1>` runs inside a fresh empty GIT_DIR that
#           reads objects only via GIT_ALTERNATE_OBJECT_DIRECTORIES, with
#           core.commitGraph=false. The tree ID is read from stdout only.
#           A local .git/config merge driver, info/grafts entry, replace
#           ref, or commit-graph cannot change the result (#1456). The
#           computed tree must equal the forge-reported tree for
#           each step (`.commit.tree.sha`). Never trusts the commit's own
#           locally-recorded tree.
#       Every other shape — a missing/unresolvable base tip, a missing
#       object, a failed fetch, a non-merge commit, an octopus merge, a
#       parent[1] not on the base branch, or a merge-tree mismatch — is
#       "false" or "unknown", never "true", unless the rebase proof below
#       holds (#2192). Every "true" also needs equal change fingerprints.
#       See "REBASE CARRY-OVER AND CHANGE FINGERPRINT" further down.
#       <old_sha> and <new_sha> must be
#       40 lowercase hex characters or the function returns "unknown"
#       without making any git or forge call. Requires a local git checkout
#       plus `gh` and `jq` on PATH. The checkout is the one
#       rex_carry_repo_dir picks: the registered workspace clone of a
#       managed project, else the current directory (#2195).
#
#   merge_refresh_required <owner/repo> <base_branch> <pr_number> <merge_base_sha> <shared_patterns> [<dependents_json>]
#       Echoes one of: required | skippable
#       Optional <dependents_json> (#2192) is the merge.dependents object:
#       a glob mapped to an array of globs that depend on it. A base path
#       that matches one side of a pair, with a PR name that matches the
#       other side, also gives "required". Either direction counts. An empty
#       argument or "{}" keeps the rule unchanged. A value that is not an
#       object of string arrays gives "required".
#       "skippable" only when every name the base branch touched since
#       <merge_base_sha> — filename AND previous_filename, so a rename on
#       either side of the comparison still counts as touching a path — is
#       NEITHER one of the PR's own names (filename AND previous_filename)
#       NOR matched by any pattern in <shared_patterns> (newline-separated
#       glob patterns, matched with the same syntax as a bash `case`
#       pattern). "required" on: a lookup failure, a truncated compare (300
#       files or more on either side), a missing/non-array `.files` field
#       (a null `.files` would otherwise jq-`length` to 0 and be silently
#       misread as "the base touched nothing" — me2resh/apexyard#1437
#       round-2 review, Rex 4 / Hakim A4), an empty <shared_patterns>
#       argument, an empty PR file list, or any empty/missing argument.
#       This function never returns "skippable" on a result it could not
#       fully verify.

# _rex_carry_git — fetch (and other real-checkout git calls) go through this
# wrapper (Hakim A1): GIT_NO_REPLACE_OBJECTS=1 defeats a locally-installed
# replace-object; GIT_CONFIG_NOSYSTEM and GIT_CONFIG_GLOBAL=/dev/null ignore
# system/global config; GIT_TERMINAL_PROMPT=0 makes a fetch fail instead of
# hanging on a credential prompt. Assignment-prefix form, not `export` —
# scoped to this one command, never leaks into the caller's shell.
# NOTE: this does NOT isolate the local repo's .git/config or info/grafts.
# merge-base and merge-tree use _rex_carry_git_isolated instead (#1456).
_rex_carry_git() {
  GIT_NO_REPLACE_OBJECTS=1 GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
  GIT_TERMINAL_PROMPT=0 git -c merge.renormalize=false -c core.attributesFile= "$@"
}

# _rex_carry_git_isolated — run merge-base / merge-tree in a fresh empty
# GIT_DIR that reads real objects only through GIT_ALTERNATE_OBJECT_DIRECTORIES
# (me2resh/apexyard#1456). A local merge driver, info/grafts entry, replace
# ref, or commit-graph in the real clone cannot change the result. The tree
# ID from merge-tree is on stdout; callers must not merge stderr into it.
_rex_carry_git_isolated() {
  local objects_dir empty_git gd rc
  objects_dir=$(_rex_carry_local_git rev-parse --path-format=absolute --git-path objects 2>/dev/null)
  if [ -z "$objects_dir" ]; then
    gd=$(_rex_carry_local_git rev-parse --absolute-git-dir 2>/dev/null) || return 128
    objects_dir="${gd}/objects"
  fi
  if [ ! -d "$objects_dir" ]; then
    return 128
  fi

  empty_git=$(mktemp -d 2>/dev/null) || return 128
  # Minimal empty git dir — no config, no grafts, no replace refs. Avoid
  # `git init` so nothing writes a config an attacker could race.
  if ! mkdir -p "${empty_git}/objects" "${empty_git}/refs"; then
    rm -rf "$empty_git"
    return 128
  fi
  if ! printf 'ref: refs/heads/main\n' > "${empty_git}/HEAD"; then
    rm -rf "$empty_git"
    return 128
  fi

  # Start from an empty environment (env -i). An inherited GIT_* variable
  # such as GIT_GRAFT_FILE, GIT_OBJECT_DIRECTORY, GIT_REPLACE_REF_BASE or
  # GIT_CONFIG_PARAMETERS / GIT_CONFIG_COUNT could otherwise re-introduce
  # the local state this wrapper exists to exclude (#1456, Hakim MEDIUM-1).
  # Keep only PATH (to find git), HOME and TMPDIR, then set every GIT_*
  # variable this call needs explicitly. GIT_WORK_TREE stays unset.
  env -i \
    PATH="${PATH:-/usr/bin:/bin}" \
    HOME="${HOME:-/}" \
    TMPDIR="${TMPDIR:-/tmp}" \
    GIT_DIR="$empty_git" \
    GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects_dir" \
    GIT_NO_REPLACE_OBJECTS=1 \
    GIT_CONFIG_NOSYSTEM=1 \
    GIT_CONFIG_GLOBAL=/dev/null \
    GIT_TERMINAL_PROMPT=0 \
    git -c core.commitGraph=false -c merge.renormalize=false -c core.attributesFile= "$@"
  rc=$?
  rm -rf "$empty_git"
  return "$rc"
}

# _rex_carry_is_sha40 <value> — 40 lowercase hex characters, exactly.
_rex_carry_is_sha40() {
  printf '%s' "${1:-}" | grep -qE '^[0-9a-f]{40}$'
}

# Process-local memo for the forge chain (#1796). Rex and CEO checks in the
# same gate process share one GraphQL result when they walk the same
# (repo, new_sha, base_branch). Keyed facts only — never an allow verdict.
_REX_CARRY_MEMO_KEY=
_REX_CARRY_MEMO_BASE_TIP=
_REX_CARRY_MEMO_CHAIN_JSON=

# _rex_carry_graphql_commit_sel <remaining> — nested Commit selection that
# follows firstParent up to <remaining> more levels (10 commits total when
# called with 9). Each level exposes oid, tree, and allParents (up to 3).
_rex_carry_graphql_commit_sel() {
  local remaining="$1"
  printf 'oid tree { oid } allParents: parents(first: 3) { nodes { oid } }'
  if [ "$remaining" -gt 0 ]; then
    printf ' firstParent: parents(first: 1) { nodes { ... on Commit { '
    _rex_carry_graphql_commit_sel $((remaining - 1))
    printf ' } } }'
  fi
}

# _rex_carry_parse_owner_name <repo> — sets _rex_carry_owner and _rex_carry_name
# from OWNER/REPO or github.com/OWNER/REPO. Returns 1 when the shape is wrong
# or the host is not github.com (Hakim H1 on #1809: a non-github host must not
# reach GraphQL on the default host, which is a different repository).
_rex_carry_parse_owner_name() {
  local repo="$1" host
  _rex_carry_owner=
  _rex_carry_name=
  _rex_carry_explicit_host=0
  case "$repo" in
    */*/*)
      # Exactly three segments: github.com/OWNER/REPO. Four or more fail
      # closed, as merge_repo_is_valid does (Hakim A8).
      case "$repo" in
        */*/*/*) return 1 ;;
      esac
      host=$(printf '%s' "$repo" | awk -F/ '{print $1}')
      # Enterprise / other forges: fail closed with no forge call. Do not strip
      # the host and query github.com/OWNER/REPO (cross-forge twin attack).
      if [ "$host" != "github.com" ]; then
        return 1
      fi
      _rex_carry_owner=$(printf '%s' "$repo" | awk -F/ '{print $(NF-1)}')
      _rex_carry_name=$(printf '%s' "$repo" | awk -F/ '{print $NF}')
      _rex_carry_explicit_host=1
      ;;
    */*)
      _rex_carry_owner=$(printf '%s' "$repo" | awk -F/ '{print $1}')
      _rex_carry_name=$(printf '%s' "$repo" | awk -F/ '{print $2}')
      ;;
    *)
      return 1
      ;;
  esac
  [ -n "$_rex_carry_owner" ] && [ -n "$_rex_carry_name" ]
}

# ---------------------------------------------------------------------------
# CHECKOUT FOR THE CARRY-OVER CHECK (me2resh/apexyard#2195, AgDR-0331)
# ---------------------------------------------------------------------------
# The merge gate and /approve-merge run from the ops fork. In split-portfolio
# mode the ops fork has none of a managed project's objects, and an anonymous
# fetch from a private repository fails. rex_carry_repo_dir picks the
# registered workspace clone instead. Both call sites reach it through
# rex_approval_carries_over, so they share one resolution path.
# Every computation (merge-base, merge-tree, diff, patch-id) still runs in
# _rex_carry_git_isolated. The forge stays the source of parents, trees and
# the base tip.

# Absolute path of the checkout to read objects from. Empty means the
# current directory, as before #2195.
_REX_CARRY_DIR=

# _rex_carry_local_git <git-args...> — git in the checkout the check reads.
# For a workspace clone, drop the caller's GIT_* location variables so they
# cannot point git at a different repository.
_rex_carry_local_git() {
  if [ -n "${_REX_CARRY_DIR:-}" ]; then
    env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE \
      -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_NAMESPACE \
      git -C "$_REX_CARRY_DIR" "$@"
  else
    git "$@"
  fi
}

# _rex_carry_fetch_commit <sha> — best-effort fetch of one commit object.
# Needs _rex_carry_owner/_rex_carry_name. Current directory: anonymous HTTPS
# fetch with system and global config ignored, as before. Workspace clone:
# fetch through the clone's own validated origin with the operator's global
# config, so the credential helper works for a private repository. The
# workspace fetch ignores the system config and runs no auto-maintenance and
# no hooks. It never prompts: GIT_TERMINAL_PROMPT=0, and SSH runs with
# BatchMode=yes unless GIT_SSH_COMMAND or core.sshCommand is already set.
# Both forms use GIT_NO_REPLACE_OBJECTS=1. A fetch only adds objects. It
# decides nothing: the verdict comes from the forge data and the isolated
# computation.
_rex_carry_fetch_commit() {
  local sha="$1"
  if [ -n "${_REX_CARRY_DIR:-}" ]; then
    if [ -z "${GIT_SSH_COMMAND:-}" ] \
       && [ -z "$(_rex_carry_local_git config --get core.sshCommand 2>/dev/null)" ]; then
      GIT_SSH_COMMAND="ssh -o BatchMode=yes" \
      GIT_NO_REPLACE_OBJECTS=1 GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never \
        _rex_carry_local_git -c maintenance.auto=false -c gc.auto=0 -c core.hooksPath=/dev/null \
        fetch -q --no-tags --no-recurse-submodules origin "$sha" >/dev/null 2>&1
    else
      GIT_NO_REPLACE_OBJECTS=1 GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never \
        _rex_carry_local_git -c maintenance.auto=false -c gc.auto=0 -c core.hooksPath=/dev/null \
        fetch -q --no-tags --no-recurse-submodules origin "$sha" >/dev/null 2>&1
    fi
  else
    _rex_carry_git fetch -q "https://github.com/${_rex_carry_owner}/${_rex_carry_name}.git" "$sha" >/dev/null 2>&1
  fi
}

# _rex_carry_remote_slug <url> — strict form for a remote URL. Echoes the
# lowercase OWNER/REPO only for https://github.com/OWNER/REPO,
# ssh://git@github.com/OWNER/REPO or git@github.com:OWNER/REPO (each with an
# optional .git). A bare OWNER/REPO or github.com/OWNER/REPO is a local path
# to git, so it returns 1.
_rex_carry_remote_slug() {
  local u path
  u=$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')
  u="${u%/}"
  u="${u%.git}"
  case "$u" in
    https://github.com/*) path="${u#https://github.com/}" ;;
    ssh://git@github.com/*) path="${u#ssh://git@github.com/}" ;;
    git@github.com:*) path="${u#git@github.com:}" ;;
    *) return 1 ;;
  esac
  case "$path" in
    */*/*|/*|*/|*:*) return 1 ;;
    ?*/?*) printf '%s\n' "$path" ;;
    *) return 1 ;;
  esac
}

# _rex_carry_origin_slug <dir> — the strict slug of <dir>'s origin, after
# url.insteadOf rewrites (git ls-remote --get-url). Empty <dir>: the current
# directory.
_rex_carry_origin_slug() {
  _rex_carry_remote_slug "$(_REX_CARRY_DIR="${1:-}" _rex_carry_local_git ls-remote --get-url origin 2>/dev/null)"
}

# _rex_carry_valid_clone <dir> <owner/repo> — echoes the real path of <dir>
# when it is the top level of a git work tree whose origin is <owner/repo>.
# Returns 1 otherwise.
_rex_carry_valid_clone() {
  local dir="$1" want="$2" real top
  [ -d "$dir" ] || return 1
  real=$(cd "$dir" 2>/dev/null && pwd -P) || return 1
  top=$(_REX_CARRY_DIR="$real" _rex_carry_local_git rev-parse --show-toplevel 2>/dev/null) || return 1
  [ "$top" = "$real" ] || return 1
  [ "$(_rex_carry_origin_slug "$real")" = "$want" ] || return 1
  printf '%s\n' "$real"
}

# _rex_carry_url_slug <url-or-slug> — echoes the lowercase OWNER/REPO of a
# github.com remote URL (HTTPS, SSH, or scp form) or of an OWNER/REPO or
# github.com/OWNER/REPO slug. Returns 1 for any other host or shape.
_rex_carry_url_slug() {
  local u host path
  u=$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')
  u="${u%/}"
  u="${u%.git}"
  case "$u" in
    https://*|http://*|ssh://*|git://*)
      u="${u#*://}"
      host="${u%%/*}"
      path="${u#*/}"
      host="${host##*@}"
      host="${host%%:*}"
      ;;
    *@*:*)
      host="${u#*@}"
      host="${host%%:*}"
      path="${u#*:}"
      ;;
    github.com/*)
      host=github.com
      path="${u#github.com/}"
      ;;
    */*)
      host=github.com
      path="$u"
      ;;
    *)
      return 1
      ;;
  esac
  [ "$host" = "github.com" ] || return 1
  case "$path" in
    */*/*|/*|*/) return 1 ;;
    ?*/?*) printf '%s\n' "$path" ;;
    *) return 1 ;;
  esac
}

# _rex_carry_registered_workspace <owner/repo> — echoes the workspace clone
# path of the registered project that declares <owner/repo> (any entry of
# repo: or repos:). Returns 1 when no project declares it, the libraries
# cannot load, or the clone directory does not exist. Runs in a subshell, so
# the libraries it loads stay out of the caller's shell.
_rex_carry_registered_workspace() {
  local want="$1"
  (
    lib="${_REX_CARRY_LIB_DIR:-}"
    for f in _lib-read-config.sh _lib-portfolio-paths.sh _lib-multi-repo-trace.sh; do
      [ -n "$lib" ] && [ -r "$lib/$f" ] || exit 1
    done
    if ! command -v config_get_or >/dev/null 2>&1; then
      # shellcheck source=/dev/null
      . "$lib/_lib-read-config.sh" >/dev/null 2>&1 || exit 1
    fi
    if ! command -v portfolio_registry >/dev/null 2>&1; then
      # shellcheck source=/dev/null
      . "$lib/_lib-portfolio-paths.sh" >/dev/null 2>&1 || exit 1
    fi
    if ! command -v mrt_workspace_for >/dev/null 2>&1; then
      # shellcheck source=/dev/null
      . "$lib/_lib-multi-repo-trace.sh" >/dev/null 2>&1 || exit 1
    fi
    command -v _mrt_parse_registry >/dev/null 2>&1 || exit 1
    entries=$(_mrt_parse_registry 2>/dev/null) || exit 1
    while IFS='|' read -r name _repo ws _hosts _topics all_repos; do
      [ -n "$name" ] || continue
      old_ifs="$IFS"
      IFS=','
      for r in $all_repos; do
        if [ "$(_rex_carry_url_slug "$r")" = "$want" ]; then
          IFS="$old_ifs"
          # mrt_workspace_for resolves a relative workspace: value against
          # the ops fork. In split-portfolio mode the value is usually
          # relative to the registry's own folder, so try that next, then
          # <workspace_dir>/<name>. The first folder that exists wins.
          if mrt_workspace_for "$name" 2>/dev/null; then
            exit 0
          fi
          case "$ws" in
            ''|/*) ;;
            *)
              reg_dir=$(dirname "$(portfolio_registry)")
              if [ -d "$reg_dir/$ws" ]; then
                printf '%s\n' "$reg_dir/$ws"
                exit 0
              fi
              ;;
          esac
          ws_dir=$(portfolio_workspace_dir 2>/dev/null)
          if [ -n "$ws_dir" ] && [ -d "$ws_dir/$name" ]; then
            printf '%s\n' "$ws_dir/$name"
            exit 0
          fi
          exit 1
        fi
      done
      IFS="$old_ifs"
    done <<ENTRIES
$entries
ENTRIES
    exit 1
  )
}

# rex_carry_repo_dir <owner/repo>
# Echoes the absolute path of the checkout the carry-over check must read
# objects from, or nothing for the current directory.
#   - The current checkout's origin is <owner/repo>: nothing (as before).
#   - A registered project declares <owner/repo> and a valid clone exists:
#     the clone's top-level path. The clone is the project's workspace folder,
#     or <folder>/<repo name> for a multi-repo project. It must be the top
#     level of a git work tree whose origin (after url.insteadOf rewrites)
#     is https://github.com/, ssh://git@github.com/ or git@github.com: plus
#     <owner/repo>.
#   - Anything else, including a clone that fails validation: nothing (as
#     before #2195).
rex_carry_repo_dir() {
  local repo="$1" want ws real name
  _rex_carry_parse_owner_name "$repo" || return 0
  want=$(printf '%s/%s' "$_rex_carry_owner" "$_rex_carry_name" | tr '[:upper:]' '[:lower:]')
  name="$_rex_carry_name"
  if [ "$(_rex_carry_origin_slug "")" = "$want" ]; then
    return 0
  fi
  ws=$(_rex_carry_registered_workspace "$want") || return 0
  [ -n "$ws" ] || return 0
  # The project folder itself, then <folder>/<repo name> for a multi-repo
  # project whose folder holds one clone for each repository.
  if real=$(_rex_carry_valid_clone "$ws" "$want") \
     || real=$(_rex_carry_valid_clone "$ws/$name" "$want"); then
    printf '%s\n' "$real"
  fi
  # No valid clone: keep the current directory, as before #2195. That path
  # reads only content-addressed objects and forge data, so it cannot give
  # a false "true".
  return 0
}

# _rex_carry_fetch_chain <repo> <new_sha> <base_branch>
# One GraphQL call: base tip (refs/heads/...) + up to 10 first-parent commits
# with parents and trees. Fills the process memo. Returns 0 on success,
# 124 on forge timeout, 1 on any other fetch/parse failure.
_rex_carry_fetch_chain() {
  local repo="$1" new_sha="$2" base_branch="$3"
  local key owner name qname query gql_json gql_rc chain_json base_tip

  key="${repo}|${new_sha}|${base_branch}"
  if [ "$key" = "${_REX_CARRY_MEMO_KEY:-}" ] && [ -n "${_REX_CARRY_MEMO_CHAIN_JSON:-}" ] \
     && _rex_carry_is_sha40 "${_REX_CARRY_MEMO_BASE_TIP:-}"; then
    return 0
  fi
  _REX_CARRY_MEMO_KEY=
  _REX_CARRY_MEMO_BASE_TIP=
  _REX_CARRY_MEMO_CHAIN_JSON=

  if ! _rex_carry_parse_owner_name "$repo"; then
    return 1
  fi
  owner="$_rex_carry_owner"
  name="$_rex_carry_name"
  qname="refs/heads/${base_branch}"

  query=$(printf 'query($owner:String!,$name:String!,$oid:GitObjectID!,$qname:String!){repository(owner:$owner,name:$name){ref(qualifiedName:$qname){target{oid}}c0:object(oid:$oid){... on Commit{%s}}}}' \
    "$(_rex_carry_graphql_commit_sel 9)")

  # stderr stays open so a per-call timeout BLOCKED line reaches the operator.
  # String variables use -f (not -F): -F coerces an all-digit value to an
  # integer and GraphQL then rejects String! / GitObjectID! (Hakim A3).
  # Pin --hostname github.com only for the explicit github.com/OWNER/REPO
  # form. A plain OWNER/REPO passes no --hostname and follows GH_HOST, as the
  # rest of the gate does (Hakim B6).
  if [ "${_rex_carry_explicit_host:-0}" = "1" ]; then
    gql_json=$(apexyard_gh api graphql --hostname github.com \
      -f "query=$query" \
      -f "owner=$owner" \
      -f "name=$name" \
      -f "oid=$new_sha" \
      -f "qname=$qname")
  else
    gql_json=$(apexyard_gh api graphql \
      -f "query=$query" \
      -f "owner=$owner" \
      -f "name=$name" \
      -f "oid=$new_sha" \
      -f "qname=$qname")
  fi
  gql_rc=$?
  if [ "$gql_rc" -eq 124 ]; then
    return 124
  fi
  if [ "$gql_rc" -ne 0 ] || [ -z "$gql_json" ]; then
    return 1
  fi

  base_tip=$(printf '%s' "$gql_json" | jq -r '.data.repository.ref.target.oid // empty' 2>/dev/null)
  if ! _rex_carry_is_sha40 "$base_tip"; then
    return 1
  fi

  # Flatten the nested firstParent spine into a JSON array of
  # {sha, tree, parents:[...]}. Stop when a node is missing.
  chain_json=$(printf '%s' "$gql_json" | jq -c '
    def flatten:
      if . == null or .oid == null then
        []
      else
        [{
          sha: .oid,
          tree: .tree.oid,
          parents: [(.allParents.nodes // [])[].oid]
        }]
        + (if .firstParent.nodes[0] then (.firstParent.nodes[0] | flatten) else [] end)
      end;
    .data.repository.c0 | flatten
  ' 2>/dev/null)
  if [ -z "$chain_json" ] || [ "$chain_json" = "null" ]; then
    return 1
  fi

  _REX_CARRY_MEMO_KEY="$key"
  _REX_CARRY_MEMO_BASE_TIP="$base_tip"
  _REX_CARRY_MEMO_CHAIN_JSON="$chain_json"
  return 0
}

# _rex_carry_step_from_chain <index> — reads memo chain entry into
# forge_parent_count / forge_parent0 / forge_parent1 / forge_tree / step_sha.
# Returns 1 when the index is missing or malformed.
_rex_carry_step_from_chain() {
  local idx="$1" entry
  entry=$(printf '%s' "$_REX_CARRY_MEMO_CHAIN_JSON" | jq -c --argjson i "$idx" '.[$i] // empty' 2>/dev/null)
  if [ -z "$entry" ] || [ "$entry" = "null" ]; then
    return 1
  fi
  step_sha=$(printf '%s' "$entry" | jq -r '.sha // empty' 2>/dev/null)
  forge_tree=$(printf '%s' "$entry" | jq -r '.tree // empty' 2>/dev/null)
  forge_parent_count=$(printf '%s' "$entry" | jq -r '.parents | length' 2>/dev/null)
  forge_parent0=$(printf '%s' "$entry" | jq -r '.parents[0] // empty' 2>/dev/null)
  forge_parent1=$(printf '%s' "$entry" | jq -r '.parents[1] // empty' 2>/dev/null)
  [ -n "$step_sha" ]
}

# _rex_carry_emit <verdict> — set _REX_CARRY_LAST (current-shell capture for
# the gate) and echo the verdict (for `$()` callers / tests).
_rex_carry_emit() {
  _REX_CARRY_LAST="$1"
  printf '%s\n' "$1"
}

# rex_approval_carries_over <owner/repo> <old_sha> <new_sha> <base_branch>
# Echoes one of: true | false | unknown | timeout
# Also sets _REX_CARRY_LAST to the same value. The merge gate must call this
# in the current shell (not only via `$()`) so Rex and CEO share the
# process-local GraphQL memo (#1796). `$()` alone runs each call in a
# subshell and cannot share the memo.
# "timeout" means a forge call hit the per-call limit — the gate must exit 2
# with the BLOCKED timeout line already on stderr.
rex_approval_carries_over() {
  local repo="$1" old_sha="$2" new_sha="$3" base_branch="$4"
  _REX_CARRY_LAST="unknown"
  _REX_CARRY_EVIDENCE=

  # Carry-over's GraphQL proof is GitHub-specific. Azure approvals must be
  # renewed at the new SHA; never query GitHub for an Azure registry alias.
  if command -v tracker_review_kind >/dev/null 2>&1 && [ "$(tracker_review_kind "$repo")" = az ]; then
    _rex_carry_emit false
    return 0
  fi

  if [ -z "$repo" ] || [ -z "$base_branch" ]; then
    _rex_carry_emit "unknown"
    return 0
  fi
  # Validate BEFORE any git or forge call — an unvalidated value could
  # otherwise reach a shell-interpolated API path or git ref argument.
  if ! _rex_carry_is_sha40 "$old_sha" || ! _rex_carry_is_sha40 "$new_sha"; then
    _rex_carry_emit "unknown"
    return 0
  fi

  # Pick the checkout that holds this repository's objects (#2195). Without a
  # valid registered clone, the check runs in the current directory.
  _REX_CARRY_DIR=
  if ! _REX_CARRY_DIR=$(rex_carry_repo_dir "$repo"); then
    _REX_CARRY_DIR=
    _rex_carry_emit "unknown"
    return 0
  fi

  if ! _rex_carry_local_git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    _rex_carry_emit "unknown"
    return 0
  fi

  # 1. One GraphQL call for the base tip and up to 10 first-parent steps
  # (#1796). The forge stays the source of parents and trees. A second call
  # in the same process for the same (repo, new, base) reuses the memo so
  # Rex and CEO share one walk result.
  local fetch_rc base_tip
  _rex_carry_fetch_chain "$repo" "$new_sha" "$base_branch"
  fetch_rc=$?
  if [ "$fetch_rc" -eq 124 ]; then
    _rex_carry_emit "timeout"
    return 0
  fi
  if [ "$fetch_rc" -ne 0 ]; then
    _rex_carry_emit "unknown"
    return 0
  fi
  base_tip="$_REX_CARRY_MEMO_BASE_TIP"
  if ! _rex_carry_is_sha40 "$base_tip"; then
    _rex_carry_emit "unknown"
    return 0
  fi

  # Verify each merge before following its first parent (#1682).
  # At least one merge is required. No unverified step can retain approval.
  local current_sha="$new_sha" steps=0
  local step_sha forge_parent_count forge_parent0 forge_parent1 forge_tree
  while [ "$steps" -lt 10 ]; do
    # 2. Resolve this step from the memoised forge chain — never from local
    # `git log` / `git show`.
    if ! _rex_carry_step_from_chain "$steps"; then
      _rex_carry_emit "unknown"
      return 0
    fi
    if [ "$step_sha" != "$current_sha" ]; then
      # Chain spine drifted from the first-parent walk — fail closed.
      _rex_carry_emit "unknown"
      return 0
    fi
    case "$forge_parent_count" in
      ''|*[!0-9]*)
        _rex_carry_emit "unknown"
        return 0
        ;;
    esac
    if [ "$forge_parent_count" -ne 2 ]; then
      # A non-merge commit (1 parent) or an octopus merge (3+ parents) is
      # never a "clean base merge". A head with one parent has no merge
      # chain at all: a rebased head can still pass the rebase proof
      # (#2192). Every other shape stays "false".
      if [ "$steps" -eq 0 ] && [ "$forge_parent_count" -eq 1 ]; then
        _rex_carry_try_rebase "$repo" "$old_sha" "$new_sha" "$base_tip"
      else
        _rex_carry_emit "false"
      fi
      return 0
    fi

    if ! _rex_carry_is_sha40 "$forge_parent0" || ! _rex_carry_is_sha40 "$forge_parent1" \
       || ! _rex_carry_is_sha40 "$forge_tree"; then
      _rex_carry_emit "unknown"
      return 0
    fi

    # 3. The objects needed for the LOCAL computation below (parent0,
    # parent1, base_tip) must be present. Best-effort fetch when missing; a
    # failed fetch leaves the object absent and the follow-up check returns
    # "unknown". Fetch only computation inputs. Each step's parents and
    # recorded tree come from the forge, even when its object exists locally.
    local sha
    if ! _rex_carry_parse_owner_name "$repo"; then
      _rex_carry_emit "unknown"
      return 0
    fi
    for sha in "$forge_parent0" "$forge_parent1" "$base_tip"; do
      if ! _rex_carry_have_commit "$sha"; then
        _rex_carry_emit "unknown"
        return 0
      fi
    done

    # 4. parent[1] must be an ancestor of (or equal to) the REAL base tip.
    # This is the fix for the critical bypass: without this check, a merge
    # whose second parent is any descendant of <old_sha> — not actually the
    # base branch at all — would otherwise pass on parent[0] alone.
    # Runs in an isolated empty GIT_DIR (#1456) so a local grafts entry
    # cannot invent the ancestor relationship.
    # No `!` negation here on purpose: `if ! cmd; then` would make `$?` inside
    # the branch reflect the NEGATION's exit status (always 0), not cmd's own
    # code — and rc 1 (not an ancestor) must be distinguished from rc 128+ (an
    # object couldn't be read / an internal error).
    _rex_carry_git_isolated merge-base --is-ancestor "$forge_parent1" "$base_tip" 2>/dev/null
    local anc_rc=$?
    if [ "$anc_rc" -ne 0 ]; then
      if [ "$anc_rc" -eq 1 ]; then
        _rex_carry_emit "false"
      else
        _rex_carry_emit "unknown"
      fi
      return 0
    fi

    # 5. Recompute the merge in an isolated empty GIT_DIR (#1456) and compare
    # its TREE (stdout only) against this step's forge-reported tree.
    # Never parses diff text, never trusts the step's local tree, and
    # never lets a local merge driver alter the recomputation.
    local mt_tree mt_rc mt_err
    mt_err=$(mktemp 2>/dev/null) || {
      _rex_carry_emit "unknown"
      return 0
    }
    mt_tree=$(_rex_carry_git_isolated merge-tree --write-tree "$forge_parent0" "$forge_parent1" 2>"$mt_err")
    mt_rc=$?
    if [ "$mt_rc" -ne 0 ]; then
      if grep -qiE 'unknown option|usage: git merge-tree' "$mt_err" 2>/dev/null; then
        # This git build doesn't support `merge-tree --write-tree` — cannot
        # verify, not "verified and conflicting".
        rm -f "$mt_err"
        _rex_carry_emit "unknown"
      else
        # A real conflict: the recorded merge required a decision git's own
        # merge could not make on its own — not a mechanical replay.
        rm -f "$mt_err"
        _rex_carry_emit "false"
      fi
      return 0
    fi
    rm -f "$mt_err"

    mt_tree=$(printf '%s' "$mt_tree" | head -1 | tr -d '[:space:]')
    if ! _rex_carry_is_sha40 "$mt_tree"; then
      _rex_carry_emit "unknown"
      return 0
    fi
    if [ "$mt_tree" != "$forge_tree" ]; then
      _rex_carry_emit "false"
      return 0
    fi

    if [ "$forge_parent0" = "$old_sha" ]; then
      # The tree proof holds. The fingerprint check decides last (#2192).
      _rex_carry_finish_true merge "$repo" "$old_sha" "$new_sha" "$base_tip"
      return 0
    fi
    current_sha="$forge_parent0"
    steps=$((steps + 1))
  done

  # The reviewed commit was not reached within the fixed verification limit.
  _rex_carry_emit "false"
}

# ---------------------------------------------------------------------------
# REBASE CARRY-OVER AND CHANGE FINGERPRINT (me2resh/apexyard#2192, AgDR-0330)
# ---------------------------------------------------------------------------
# The merge walk above proves a chain of clean base merges. A rebase leaves
# no merge commit: the new head has one parent. For that head shape only,
# the rebase proof checks the content instead of the history:
#   - the new head descends from the CURRENT base tip (forge compare,
#     behind_by == 0), and
#   - the new head's forge-reported tree equals an isolated
#     `git merge-tree --write-tree <approved_sha> <base_tip>`.
# A merge-tree conflict or a tree mismatch gives "false". A forge or git
# error gives "unknown". A forge timeout gives "timeout".
# `merge.rebase_carry_over: false` turns the rebase proof off. The walk then
# gives "false", as before #2192.
#
# Every "true" verdict (merge or rebase) then compares two change
# fingerprints: the stable patch id of each head's own diff against its
# merge base with the base tip (zero context lines, no rename detection).
# A mismatch forces "false". A match alone never gives "true".
# On "true", _REX_CARRY_EVIDENCE holds one line for the gate to print.

_REX_CARRY_EVIDENCE=
_REX_CARRY_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"
_REX_CARRY_MEMO_DESC_KEY=
_REX_CARRY_MEMO_DESC_VAL=

# _rex_carry_rebase_enabled — 0 when the rebase proof may run. Reads
# merge.rebase_carry_over (default true). When the config reader cannot
# load, the rebase proof stays off (fail closed).
_rex_carry_rebase_enabled() {
  local v
  if ! command -v config_get_or >/dev/null 2>&1 \
     && [ -n "${_REX_CARRY_LIB_DIR:-}" ] && [ -r "${_REX_CARRY_LIB_DIR}/_lib-read-config.sh" ]; then
    # shellcheck source=/dev/null
    . "${_REX_CARRY_LIB_DIR}/_lib-read-config.sh" >/dev/null 2>&1
  fi
  if ! command -v config_get_or >/dev/null 2>&1; then
    return 1
  fi
  v=$(config_get_or '.merge.rebase_carry_over' 'true' 2>/dev/null)
  [ "$v" != "false" ]
}

# _rex_carry_have_commit <sha> — 0 when the commit object is local, after a
# best-effort fetch (_rex_carry_fetch_commit). Needs
# _rex_carry_owner/_rex_carry_name. Reads the checkout in _REX_CARRY_DIR.
_rex_carry_have_commit() {
  local sha="$1"
  if ! _rex_carry_local_git cat-file -e "${sha}^{commit}" 2>/dev/null; then
    _rex_carry_fetch_commit "$sha"
  fi
  _rex_carry_local_git cat-file -e "${sha}^{commit}" 2>/dev/null
}

# _rex_carry_fingerprint <sha> <base_tip> — echoes the stable patch id of
# <sha>'s diff against its merge base with <base_tip>. Echoes "empty" for an
# empty diff. Returns non-zero on any git error. Runs isolated (#1456).
_rex_carry_fingerprint() {
  local sha="$1" base_tip="$2" mb diff_file pid
  mb=$(_rex_carry_git_isolated merge-base "$sha" "$base_tip" 2>/dev/null) || return 1
  mb=$(printf '%s' "$mb" | head -1 | tr -d '[:space:]')
  _rex_carry_is_sha40 "$mb" || return 1
  diff_file=$(mktemp 2>/dev/null) || return 1
  if ! _rex_carry_git_isolated diff -U0 --no-renames --no-color --no-ext-diff --no-textconv \
       "$mb" "$sha" > "$diff_file" 2>/dev/null; then
    rm -f "$diff_file"
    return 1
  fi
  if [ ! -s "$diff_file" ]; then
    rm -f "$diff_file"
    printf 'empty\n'
    return 0
  fi
  pid=$(_rex_carry_git_isolated patch-id --stable < "$diff_file" 2>/dev/null | awk 'NR==1{print $1}')
  rm -f "$diff_file"
  _rex_carry_is_sha40 "$pid" || return 1
  printf '%s\n' "$pid"
}

# _rex_carry_finish_true <kind> <repo> <old> <new> <base_tip> — the tree
# proof holds. Compare fingerprints, then emit true, false, or unknown.
_rex_carry_finish_true() {
  local kind="$1" repo="$2" old_sha="$3" new_sha="$4" base_tip="$5" fp_old fp_new sha
  _REX_CARRY_EVIDENCE=
  if ! _rex_carry_parse_owner_name "$repo"; then
    _rex_carry_emit "unknown"
    return 0
  fi
  for sha in "$old_sha" "$new_sha" "$base_tip"; do
    if ! _rex_carry_have_commit "$sha"; then
      _rex_carry_emit "unknown"
      return 0
    fi
  done
  if ! fp_old=$(_rex_carry_fingerprint "$old_sha" "$base_tip") \
     || ! fp_new=$(_rex_carry_fingerprint "$new_sha" "$base_tip"); then
    _rex_carry_emit "unknown"
    return 0
  fi
  # An empty diff on either side is not a reviewed change. Fail closed.
  if [ "$fp_old" = "empty" ] || [ "$fp_new" = "empty" ] || [ "$fp_old" != "$fp_new" ]; then
    _rex_carry_emit "false"
    return 0
  fi
  _REX_CARRY_EVIDENCE="${kind} update from ${old_sha:0:12} to ${new_sha:0:12}; change fingerprint ${fp_old} (approved) = ${fp_new} (head)"
  _rex_carry_emit "true"
}

# _rex_carry_new_head_on_base <repo> <base_tip> <new_sha> — sets
# _rex_carry_on_base to true | false | unknown | timeout. "true" when the
# forge compare reports behind_by == 0 for <new_sha> against <base_tip>.
# Call it in the current shell. The memo lets Rex and CEO share one call.
_rex_carry_new_head_on_base() {
  local repo="$1" base_tip="$2" new_sha="$3" key behind rc
  _rex_carry_on_base="unknown"
  key="${repo}|${base_tip}|${new_sha}"
  if [ "$key" = "${_REX_CARRY_MEMO_DESC_KEY:-}" ] && [ -n "${_REX_CARRY_MEMO_DESC_VAL:-}" ]; then
    _rex_carry_on_base="$_REX_CARRY_MEMO_DESC_VAL"
    return 0
  fi
  if ! _rex_carry_parse_owner_name "$repo"; then
    return 0
  fi
  if [ "${_rex_carry_explicit_host:-0}" = "1" ]; then
    behind=$(apexyard_gh api --hostname github.com \
      "repos/${_rex_carry_owner}/${_rex_carry_name}/compare/${base_tip}...${new_sha}" -q '.behind_by')
  else
    behind=$(apexyard_gh api \
      "repos/${_rex_carry_owner}/${_rex_carry_name}/compare/${base_tip}...${new_sha}" -q '.behind_by')
  fi
  rc=$?
  if [ "$rc" -eq 124 ]; then
    _rex_carry_on_base="timeout"
    return 0
  fi
  if [ "$rc" -ne 0 ]; then
    return 0
  fi
  case "$behind" in
    0) _rex_carry_on_base="true" ;;
    ''|*[!0-9]*) return 0 ;;
    *) _rex_carry_on_base="false" ;;
  esac
  _REX_CARRY_MEMO_DESC_KEY="$key"
  _REX_CARRY_MEMO_DESC_VAL="$_rex_carry_on_base"
}

# _rex_carry_try_rebase <repo> <old> <new> <base_tip> — the new head has one
# parent, so no merge chain exists. Emit "false" when the rebase proof is
# off, else the rebase proof's verdict.
_rex_carry_try_rebase() {
  local repo="$1" old_sha="$2" new_sha="$3" base_tip="$4"
  if ! _rex_carry_rebase_enabled; then
    _rex_carry_emit "false"
    return 0
  fi

  # The new head's tree comes from the forge chain (index 0), never from
  # local git. Local names keep the caller's variables intact.
  local entry head_tree sha mt_tree mt_rc mt_err
  entry=$(printf '%s' "${_REX_CARRY_MEMO_CHAIN_JSON:-}" | jq -c '.[0] // empty' 2>/dev/null)
  if [ -z "$entry" ] || [ "$(printf '%s' "$entry" | jq -r '.sha // empty' 2>/dev/null)" != "$new_sha" ]; then
    _rex_carry_emit "unknown"
    return 0
  fi
  head_tree=$(printf '%s' "$entry" | jq -r '.tree // empty' 2>/dev/null)
  if ! _rex_carry_is_sha40 "$head_tree"; then
    _rex_carry_emit "unknown"
    return 0
  fi

  _rex_carry_new_head_on_base "$repo" "$base_tip" "$new_sha"
  case "${_rex_carry_on_base:-unknown}" in
    true) ;;
    false) _rex_carry_emit "false"; return 0 ;;
    timeout) _rex_carry_emit "timeout"; return 0 ;;
    *) _rex_carry_emit "unknown"; return 0 ;;
  esac

  if ! _rex_carry_parse_owner_name "$repo"; then
    _rex_carry_emit "unknown"
    return 0
  fi
  for sha in "$old_sha" "$base_tip"; do
    if ! _rex_carry_have_commit "$sha"; then
      _rex_carry_emit "unknown"
      return 0
    fi
  done

  mt_err=$(mktemp 2>/dev/null) || {
    _rex_carry_emit "unknown"
    return 0
  }
  mt_tree=$(_rex_carry_git_isolated merge-tree --write-tree "$old_sha" "$base_tip" 2>"$mt_err")
  mt_rc=$?
  if [ "$mt_rc" -ne 0 ]; then
    if [ "$mt_rc" -eq 1 ] && ! grep -qiE 'unknown option|usage: git merge-tree' "$mt_err" 2>/dev/null; then
      # A conflict: the rebase needed a decision git could not make.
      rm -f "$mt_err"
      _rex_carry_emit "false"
    else
      rm -f "$mt_err"
      _rex_carry_emit "unknown"
    fi
    return 0
  fi
  rm -f "$mt_err"
  mt_tree=$(printf '%s' "$mt_tree" | head -1 | tr -d '[:space:]')
  if ! _rex_carry_is_sha40 "$mt_tree"; then
    _rex_carry_emit "unknown"
    return 0
  fi
  if [ "$mt_tree" != "$head_tree" ]; then
    _rex_carry_emit "false"
    return 0
  fi
  _rex_carry_finish_true rebase "$repo" "$old_sha" "$new_sha" "$base_tip"
}

# _merge_behind_path_matches_any <path> <newline-separated patterns>
# Internal helper. Echoes "true"/"false". Patterns use bash `case` glob
# syntax (`*` matches any run of characters, including `/`).
_merge_behind_path_matches_any() {
  local path="$1" patterns="$2" pattern
  [ -z "$path" ] && { echo "false"; return 0; }
  while IFS= read -r pattern; do
    [ -z "$pattern" ] && continue
    # shellcheck disable=SC2254
    case "$path" in
      $pattern) echo "true"; return 0 ;;
    esac
  done <<EOF
${patterns}
EOF
  echo "false"
}

# merge_refresh_required <owner/repo> <base_branch> <pr_number> <merge_base_sha> <shared_patterns>
merge_refresh_required() {
  local repo="$1" base="$2" pr="$3" merge_base="$4" patterns="${5:-}" dependents="${6:-}"

  if [ -z "$repo" ] || [ -z "$base" ] || [ -z "$pr" ] || [ -z "$merge_base" ]; then
    echo "required"
    return 0
  fi

  # merge.dependents (#2192): flatten to "<glob>\t<dependent glob>" pairs.
  # A malformed map cannot be honoured, so it requires the refresh.
  local dep_pairs=""
  if [ -n "$(printf '%s' "$dependents" | tr -d '[:space:]')" ]; then
    if ! printf '%s' "$dependents" | jq -e \
         'type == "object" and all(.[]; type == "array" and all(.[]; type == "string"))' \
         >/dev/null 2>&1; then
      echo "required"
      return 0
    fi
    dep_pairs=$(printf '%s' "$dependents" \
      | jq -r 'to_entries[] | .key as $k | .value[] | [$k, .] | @tsv' 2>/dev/null) || {
      echo "required"
      return 0
    }
  fi

  # An empty shared-pattern argument is indistinguishable from "the config
  # read failed" and from "an adopter deliberately emptied the list" — this
  # function cannot tell which, so it does not treat either as "nothing to
  # worry about" (Rex 4 / Hakim A4).
  local patterns_nonblank
  patterns_nonblank=$(printf '%s\n' "$patterns" | grep -c '[^[:space:]]')
  if [ "$patterns_nonblank" -eq 0 ]; then
    echo "required"
    return 0
  fi

  # Names (filename AND, on a rename, previous_filename) the PR itself
  # touches. --paginate avoids the 30-per-page default truncating a large
  # PR's file list before the 300-file guard below sees it. A rename shows
  # up as ONE entry with both fields set, not two separate entries, so this
  # does not double the 300-file truncation threshold's meaning.
  local pr_files pr_rc
  pr_files=$(apexyard_gh api "repos/${repo}/pulls/${pr}/files" --paginate \
    -q '.[] | .filename, (.previous_filename // empty)' 2>/dev/null)
  pr_rc=$?
  if [ "$pr_rc" -eq 124 ] || [ "$pr_rc" -ne 0 ]; then
    echo "required"
    return 0
  fi
  local pr_file_count=0
  if [ -n "$pr_files" ]; then
    pr_file_count=$(printf '%s\n' "$pr_files" | grep -c .)
  fi
  # An empty PR file list is not a real, ordinary state — every PR touches
  # at least one file — so it reads as a silently-swallowed API problem,
  # not "nothing to compare against" (Rex 4 / Hakim A4).
  if [ "$pr_file_count" -eq 0 ]; then
    echo "required"
    return 0
  fi
  if [ "$pr_file_count" -ge 300 ]; then
    echo "required"
    return 0
  fi

  # Files the base branch touched since the merge base — i.e. exactly the
  # commits a refresh would pull in.
  local compare_json compare_rc
  compare_json=$(apexyard_gh api "repos/${repo}/compare/${merge_base}...${base}" 2>/dev/null)
  compare_rc=$?
  if [ "$compare_rc" -eq 124 ] || [ "$compare_rc" -ne 0 ] || [ -z "$compare_json" ]; then
    echo "required"
    return 0
  fi

  # A missing or `null` `.files` field must NOT be read as "zero files
  # touched" — jq's `length` builtin returns 0 for `null` with no error,
  # which would otherwise silently misclassify an unparseable/truncated
  # response as "skippable" (Rex 4 / Hakim A4). Require a genuine array.
  local files_type
  files_type=$(printf '%s' "$compare_json" | jq -r '.files | type' 2>/dev/null)
  if [ "$files_type" != "array" ]; then
    echo "required"
    return 0
  fi

  local base_file_count
  base_file_count=$(printf '%s' "$compare_json" | jq -r '.files | length' 2>/dev/null)
  case "$base_file_count" in
    ''|*[!0-9]*)
      echo "required"
      return 0
      ;;
  esac
  if [ "$base_file_count" -ge 300 ]; then
    echo "required"
    return 0
  fi
  if [ "$base_file_count" -eq 0 ]; then
    echo "skippable"
    return 0
  fi

  # Names (filename AND previous_filename) the base branch touched — a
  # rename counts as touching BOTH its old and new path, so a PR that
  # touched the file under either name still overlaps (Rex 3 / Hakim A3).
  local base_files
  base_files=$(printf '%s' "$compare_json" \
    | jq -r '.files[] | .filename, (.previous_filename // empty)' 2>/dev/null)
  if [ -z "$base_files" ]; then
    echo "required"
    return 0
  fi

  local f overlap
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    # -e prevents a filename that happens to start with "-" from being
    # read as a grep option (Hakim A5).
    if printf '%s\n' "$pr_files" | grep -qxF -e "$f"; then
      echo "required"
      return 0
    fi
    overlap=$(_merge_behind_path_matches_any "$f" "$patterns")
    if [ "$overlap" = "true" ]; then
      echo "required"
      return 0
    fi
    if [ -n "$dep_pairs" ] && _merge_behind_dependent_hit "$f" "$pr_files" "$dep_pairs"; then
      echo "required"
      return 0
    fi
  done <<EOF
${base_files}
EOF

  echo "skippable"
}

# _merge_behind_dependent_hit <base_path> <pr_files> <pairs> — 0 when a
# "<glob>\t<dependent>" pair links <base_path> to a PR name, in either
# direction: the base path matches one side and a PR name matches the other.
_merge_behind_dependent_hit() {
  local f="$1" pr_files="$2" pairs="$3" key dep pr_f
  while IFS=$'\t' read -r key dep; do
    [ -z "$key" ] || [ -z "$dep" ] && continue
    while IFS= read -r pr_f; do
      [ -z "$pr_f" ] && continue
      # shellcheck disable=SC2254
      case "$f" in
        $key)
          case "$pr_f" in $dep) return 0 ;; esac ;;
      esac
      # shellcheck disable=SC2254
      case "$f" in
        $dep)
          case "$pr_f" in $key) return 0 ;; esac ;;
      esac
    done <<EOF
${pr_files}
EOF
  done <<EOF
${pairs}
EOF
  return 1
}
