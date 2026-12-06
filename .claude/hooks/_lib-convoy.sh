#!/bin/bash
# _lib-convoy.sh — convoy evidence check (me2resh/apexyard#2239, AgDR-0336).
#
# Slice 1 only. This file holds convoy_evidence_accepts. It does not push,
# merge, classify, dispatch, or take a lock. Later slices add those.
#
# convoy_evidence_accepts <owner/repo> <pr> <head_sha> <base_branch>
#   Echoes true, false, unknown, or timeout. Exits 0.
#   On true, sets CONVOY_EVIDENCE_LINE and prints that line on stderr.
#   true only when all nine conditions hold:
#     1. merge.convoy.enabled is true in the config approve-merge reads.
#     2. merge.convoy.workflows names at least one workflow file.
#     3. An evidence record younger than merge.convoy.max_age_minutes has
#        one entry for this PR and this exact head SHA.
#     4. The forge GraphQL ref gives the current base tip. A local ref
#        never counts.
#     5. Isolated git merge-tree --write-tree <head> <base tip> exits 0.
#        That tree is X.
#     6. X and the base tip have the same .github/workflows tree id.
#     7. The forge reports that the recorded prefix commit has tree X.
#     8. Each configured workflow has exactly one recorded run, at least
#        one run exists, and the forge confirms each run.
#     9. Each required check of the base branch passed on the prefix
#        commit, inside a recorded check suite. Names in
#        merge.convoy.pr_scoped_checks are skipped. No required checks
#        makes this condition empty. Conditions 1, 2, and 8 still apply.
#   A forge or git error echoes unknown. A forge timeout echoes timeout.
#   Every other failed condition echoes false.
#
# The record is a pointer file under the marker home:
#   .claude/session/convoys/<owner>__<repo>__<convoy-id>.json
# The check reads facts from the forge or from an isolated git computation.

# Fresh verdict. Callers in this process can also read CONVOY_EVIDENCE_LINE.
_convoy_verdict() {
  if [ "$1" = true ]; then
    CONVOY_EVIDENCE_LINE=$2
    printf '%s\n' "$CONVOY_EVIDENCE_LINE" >&2
  else
    CONVOY_EVIDENCE_LINE=
  fi
  printf '%s\n' "$1"
  return 0
}

_convoy_sha40() {
  printf '%s' "${1:-}" | grep -qE '^[0-9a-f]{40}$'
}

_convoy_lib_dir() {
  local src
  src=${BASH_SOURCE[0]:-}
  [ -n "$src" ] || return 1
  cd "$(dirname "$src")" && pwd
}

# Load config, the isolated-git helpers, and the forge timeout wrapper.
# Returns 1 when a required library cannot be sourced.
_convoy_load_deps() {
  local libdir
  libdir=$(_convoy_lib_dir) || return 1
  if ! command -v config_get >/dev/null 2>&1; then
    [ -r "$libdir/_lib-read-config.sh" ] || return 1
    # shellcheck source=/dev/null
    . "$libdir/_lib-read-config.sh" >/dev/null || return 1
  fi
  if ! command -v _rex_carry_git_isolated >/dev/null 2>&1 \
    || ! command -v rex_carry_repo_dir >/dev/null 2>&1; then
    [ -r "$libdir/_lib-merge-behind.sh" ] || return 1
    # shellcheck source=/dev/null
    . "$libdir/_lib-merge-behind.sh" >/dev/null || return 1
  fi
  if ! command -v apexyard_gh >/dev/null 2>&1; then
    if [ -r "$libdir/_lib-gh-timeout.sh" ]; then
      # shellcheck source=/dev/null
      . "$libdir/_lib-gh-timeout.sh"
    fi
  fi
  if ! command -v apexyard_gh >/dev/null 2>&1; then
    apexyard_gh() { gh "$@"; }
  fi
  command -v config_get >/dev/null 2>&1 \
    && command -v _rex_carry_git_isolated >/dev/null 2>&1 \
    && command -v rex_carry_repo_dir >/dev/null 2>&1
}

# Echo workflow file names, one per line. Return 1 when the lane is empty
# or a name is not a single workflow file name.
_convoy_workflow_names() {
  local raw w n=0 seen=
  raw=$(config_get '.merge.convoy.workflows[]') || return 1
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    [ "$w" = "null" ] && continue
    case "$w" in
      *.yml|*.yaml) ;;
      *) return 1 ;;
    esac
    case "$w" in
      *[!A-Za-z0-9._-]*) return 1 ;;
    esac
    case "$seen" in
      *"|${w}|"*) return 1 ;;
    esac
    seen="${seen}|${w}|"
    printf '%s\n' "$w"
    n=$((n + 1))
  done <<EOF
$raw
EOF
  [ "$n" -ge 1 ]
}

_convoy_epoch() {
  local ts="$1" norm epoch
  norm=$(printf '%s' "$ts" | sed -E 's/\.[0-9]+Z$/Z/')
  case "$norm" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) ;;
    *) return 1 ;;
  esac
  if epoch=$(date -u -d "$norm" +%s 2>/dev/null); then
    case "$epoch" in
      ''|*[!0-9]*) ;;
      *) printf '%s\n' "$epoch"; return 0 ;;
    esac
  fi
  if epoch=$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$norm" +%s 2>/dev/null); then
    case "$epoch" in
      ''|*[!0-9]*) return 1 ;;
      *) printf '%s\n' "$epoch"; return 0 ;;
    esac
  fi
  return 1
}

_convoy_marker_home() {
  if [ -n "${_CONFIG_ROOT_CACHE:-}" ]; then
    printf '%s\n' "$_CONFIG_ROOT_CACHE"
    return 0
  fi
  if command -v _config_repo_root >/dev/null 2>&1; then
    _config_repo_root
    return 0
  fi
  pwd -P
}

# Echo the path of the youngest matching evidence file. Return 1 when no
# young record has one entry for this PR and head.
_convoy_pick_record() {
  local repo="$1" pr="$2" head="$3" base="$4" max_age="$5"
  local home dir slug f created epoch now age best best_epoch
  home=$(_convoy_marker_home) || return 1
  dir="${home}/.claude/session/convoys"
  [ -d "$dir" ] || return 1
  slug=${repo//\//__}
  now=$(date -u +%s 2>/dev/null) || return 1
  case "$now" in
    ''|*[!0-9]*) return 1 ;;
  esac
  best=
  best_epoch=-1
  for f in "$dir/${slug}__"*.json; do
    [ -f "$f" ] || continue
    jq -e \
      --arg repo "$repo" --arg base "$base" --arg head "$head" --argjson pr "$pr" \
      '.schema == 1 and .repo == $repo and .base_branch == $base
       and (.convoy_id | type == "string")
       and (.created_at | type == "string")
       and (.entries | type == "array")
       and (([.entries[] | select(.pr == $pr and .head_sha == $head)] | length) == 1)' \
      "$f" >/dev/null 2>&1 || continue
    created=$(jq -r '.created_at' "$f" 2>/dev/null) || continue
    epoch=$(_convoy_epoch "$created") || continue
    age=$(((now - epoch) / 60))
    # Younger than max_age. A future stamp is younger. A negative age stays.
    if [ "$age" -ge "$max_age" ]; then
      continue
    fi
    if [ "$epoch" -gt "$best_epoch" ]; then
      best=$f
      best_epoch=$epoch
    fi
  done
  [ -n "$best" ] || return 1
  printf '%s\n' "$best"
}

# git inside an empty GIT_DIR. Same isolation as _rex_carry_git_isolated.
_convoy_git_in() {
  local empty_git="$1" objects_dir="$2"
  shift 2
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
}

_convoy_objects_dir() {
  local objects_dir gd
  objects_dir=$(_rex_carry_local_git rev-parse --path-format=absolute --git-path objects 2>/dev/null) || true
  if [ -z "${objects_dir:-}" ]; then
    gd=$(_rex_carry_local_git rev-parse --absolute-git-dir 2>/dev/null) || return 1
    objects_dir="${gd}/objects"
  fi
  [ -d "$objects_dir" ] || return 1
  printf '%s\n' "$objects_dir"
}

_convoy_empty_git() {
  local empty_git
  empty_git=$(mktemp -d "${TMPDIR:-/tmp}/convoy-git.XXXXXX") || return 1
  if ! mkdir -p "${empty_git}/objects" "${empty_git}/refs"; then
    rm -rf "$empty_git"
    return 1
  fi
  if ! printf 'ref: refs/heads/main\n' > "${empty_git}/HEAD"; then
    rm -rf "$empty_git"
    return 1
  fi
  printf '%s\n' "$empty_git"
}

# Echo "<tree> <workflows-of-X> <workflows-of-base>".
# Return 1 when merge-tree conflicts. Return 2 on a git error.
# The shared isolated helper is the tree authority. This dir stays alive
# long enough to read the workflows tree of the new object.
_convoy_integrated() {
  local head="$1" base_tip="$2"
  local objects_dir shared shared_rc empty_git line tree tree_rc
  local wf_x wf_base wrc
  objects_dir=$(_convoy_objects_dir) || return 2
  shared=$(_rex_carry_git_isolated merge-tree --write-tree "$head" "$base_tip")
  shared_rc=$?
  shared=$(printf '%s\n' "$shared" | head -n 1 | tr -d '[:space:]')
  if [ "$shared_rc" -eq 1 ]; then
    return 1
  fi
  if [ "$shared_rc" -ne 0 ] || ! _convoy_sha40 "$shared"; then
    return 2
  fi
  empty_git=$(_convoy_empty_git) || return 2
  line=$(_convoy_git_in "$empty_git" "$objects_dir" merge-tree --write-tree "$head" "$base_tip")
  tree_rc=$?
  tree=$(printf '%s\n' "$line" | head -n 1 | tr -d '[:space:]')
  if [ "$tree_rc" -ne 0 ] || [ "$tree" != "$shared" ]; then
    rm -rf "$empty_git"
    return 2
  fi
  wf_x=$(_convoy_git_in "$empty_git" "$objects_dir" rev-parse "${tree}:.github/workflows" 2>/dev/null)
  wrc=$?
  if [ "$wrc" -eq 0 ]; then
    wf_x=$(printf '%s' "$wf_x" | tr -d '[:space:]')
    if ! _convoy_sha40 "$wf_x"; then
      rm -rf "$empty_git"
      return 2
    fi
  elif [ "$wrc" -eq 128 ]; then
    wf_x=__absent__
  else
    rm -rf "$empty_git"
    return 2
  fi
  wf_base=$(_convoy_git_in "$empty_git" "$objects_dir" rev-parse "${base_tip}:.github/workflows" 2>/dev/null)
  wrc=$?
  rm -rf "$empty_git"
  if [ "$wrc" -eq 0 ]; then
    wf_base=$(printf '%s' "$wf_base" | tr -d '[:space:]')
    _convoy_sha40 "$wf_base" || return 2
  elif [ "$wrc" -eq 128 ]; then
    wf_base=__absent__
  else
    return 2
  fi
  printf '%s %s %s\n' "$tree" "$wf_x" "$wf_base"
}

# Echo the body. Return 0, 4 on HTTP 404, 124 on timeout, 1 on any other error.
_convoy_rest() {
  local errf body rc
  errf=$(mktemp "${TMPDIR:-/tmp}/convoy-api.XXXXXX") || return 1
  body=$(apexyard_gh api "$@" 2>"$errf")
  rc=$?
  if [ "$rc" -eq 124 ]; then
    rm -f "$errf"
    return 124
  fi
  if [ "$rc" -ne 0 ]; then
    if grep -q 'HTTP 404\|Not Found' "$errf"; then
      rm -f "$errf"
      return 4
    fi
    rm -f "$errf"
    return 1
  fi
  rm -f "$errf"
  printf '%s' "$body"
  return 0
}

_convoy_url_encode() {
  printf '%s' "$1" | jq -sRr @uri
}

# Echo one required-check name per line. Return 1 on a bad payload.
_convoy_rule_names() {
  printf '%s' "$1" | jq -r '
    if type != "array" then
      error("rules")
    else
      .[] | select(.type == "required_status_checks")
      | .parameters.required_status_checks[]?.context
      | select(type == "string" and length > 0)
    end
  '
}

_convoy_protection_names() {
  printf '%s' "$1" | jq -r '
    if type != "object" then
      error("protection")
    else
      (
        [.required_status_checks.contexts[]? | select(type == "string" and length > 0)],
        [.required_status_checks.checks[]?.context | select(type == "string" and length > 0)]
      ) | .[]
    end
  '
}

_convoy_is_scoped() {
  local name="$1" raw s
  raw=$(config_get '.merge.convoy.pr_scoped_checks[]') || return 1
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    [ "$s" = "null" ] && continue
    [ "$s" = "$name" ] && return 0
  done <<EOF
$raw
EOF
  return 1
}

# Return 0 when every required check passed in a recorded suite.
# Return 4 when a check is missing or failed. Return 1 on a read error.
# Return 124 on timeout.
_convoy_required_checks() {
  # repo_name is the repository name. name is the loop variable below. Keep
  # them apart: read sets name to empty when each loop ends (#2244 review).
  local owner="$1" repo_name="$2" base_enc="$3" prefix="$4" suites="$5"
  local rules_body prot_body rc names name checks_body needed=
  rules_body=$(_convoy_rest "repos/${owner}/${repo_name}/rules/branches/${base_enc}")
  rc=$?
  [ "$rc" -eq 124 ] && return 124
  [ "$rc" -eq 1 ] && return 1
  if [ "$rc" -eq 4 ]; then
    rules_body='[]'
  fi
  prot_body=$(_convoy_rest "repos/${owner}/${repo_name}/branches/${base_enc}/protection")
  rc=$?
  [ "$rc" -eq 124 ] && return 124
  [ "$rc" -eq 1 ] && return 1
  if [ "$rc" -eq 4 ]; then
    prot_body='{}'
  fi
  names=$(_convoy_rule_names "$rules_body") || return 1
  names="${names}"$'\n'"$(_convoy_protection_names "$prot_body")" || return 1
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    if _convoy_is_scoped "$name"; then
      continue
    fi
    case "$needed" in
      *"|${name}|"*) ;;
      *) needed="${needed}|${name}|" ;;
    esac
  done <<EOF
$names
EOF
  [ -n "$needed" ] || return 0
  checks_body=$(_convoy_rest "repos/${owner}/${repo_name}/commits/${prefix}/check-runs?per_page=100")
  rc=$?
  [ "$rc" -eq 124 ] && return 124
  [ "$rc" -eq 0 ] || return 4
  printf '%s' "$checks_body" | jq -e '
    (.total_count | type == "number")
    and (.check_runs | type == "array")
    and (.total_count == (.check_runs | length))
  ' >/dev/null 2>&1 || return 1
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    case "$needed" in
      *"|${name}|"*) ;;
      *) continue ;;
    esac
    printf '%s' "$checks_body" | jq -e \
      --arg n "$name" --argjson suites "$suites" '
      [.check_runs[] | select(
        .name == $n
        and .status == "completed"
        and .conclusion == "success"
        and ((.check_suite.id | type) == "number")
        and (.check_suite.id as $id | $suites | index($id) != null)
      )] | length > 0
    ' >/dev/null 2>&1 || return 4
  done <<EOF
$names
EOF
  return 0
}

convoy_evidence_accepts() {
  local repo="${1:-}" pr="${2:-}" head="${3:-}" base="${4:-}"
  local enabled workflows max_age record owner name explicit
  local gql gql_rc base_tip integrated irc tree wf_x wf_base
  local convoy_id record_tree runs_json run_line run_ids
  local workflow run_id attempt suite path run_body suites rc
  local base_enc evidence query qname forge_tree prefix_sha

  CONVOY_EVIDENCE_LINE=
  if [ -z "$repo" ] || [ -z "$pr" ] || [ -z "$head" ] || [ -z "$base" ]; then
    _convoy_verdict unknown
    return 0
  fi
  case "$pr" in
    ''|*[!0-9]*) _convoy_verdict false; return 0 ;;
  esac
  case "$base" in
    *..*|*[!A-Za-z0-9._/+-]*) _convoy_verdict unknown; return 0 ;;
  esac
  if ! _convoy_sha40 "$head"; then
    _convoy_verdict false
    return 0
  fi
  if ! command -v config_get >/dev/null 2>&1; then
    if ! _convoy_load_deps; then
      _convoy_verdict unknown
      return 0
    fi
  fi
  enabled=$(config_get '.merge.convoy.enabled') || enabled=
  if [ "$enabled" != true ]; then
    _convoy_verdict false
    return 0
  fi
  workflows=$(_convoy_workflow_names) || {
    _convoy_verdict false
    return 0
  }
  max_age=$(config_get_or '.merge.convoy.max_age_minutes' '180') || max_age=
  case "$max_age" in
    ''|*[!0-9]*|0) _convoy_verdict false; return 0 ;;
  esac
  record=$(_convoy_pick_record "$repo" "$pr" "$head" "$base" "$max_age") || {
    _convoy_verdict false
    return 0
  }
  convoy_id=$(jq -r '.convoy_id' "$record" 2>/dev/null) || convoy_id=
  case "$convoy_id" in
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;;
    *) _convoy_verdict false; return 0 ;;
  esac
  if ! _convoy_load_deps; then
    _convoy_verdict unknown
    return 0
  fi
  if ! command -v jq >/dev/null 2>&1; then
    _convoy_verdict unknown
    return 0
  fi
  if ! _rex_carry_parse_owner_name "$repo"; then
    _convoy_verdict unknown
    return 0
  fi
  # Set by _rex_carry_parse_owner_name in _lib-merge-behind.sh.
  # shellcheck disable=SC2154
  owner=$_rex_carry_owner
  # shellcheck disable=SC2154
  name=$_rex_carry_name
  explicit=${_rex_carry_explicit_host:-0}
  case "$owner" in
    ''|*[!A-Za-z0-9._-]*) _convoy_verdict unknown; return 0 ;;
  esac
  case "$name" in
    ''|*[!A-Za-z0-9._-]*) _convoy_verdict unknown; return 0 ;;
  esac
  _REX_CARRY_DIR=
  _REX_CARRY_DIR=$(rex_carry_repo_dir "$repo") || _REX_CARRY_DIR=
  if ! _rex_carry_local_git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    _convoy_verdict unknown
    return 0
  fi

  runs_json=$(jq -c --argjson pr "$pr" --arg head "$head" \
    '[.entries[] | select(.pr == $pr and .head_sha == $head)] | .[0]' "$record") || {
    _convoy_verdict unknown
    return 0
  }
  prefix_sha=$(printf '%s' "$runs_json" | jq -r '.prefix_sha // empty')
  record_tree=$(printf '%s' "$runs_json" | jq -r '.tree // empty')
  if ! _convoy_sha40 "$prefix_sha" || ! _convoy_sha40 "$record_tree"; then
    _convoy_verdict false
    return 0
  fi

  query='query($owner:String!,$name:String!,$qname:String!,$prefix:GitObjectID!){repository(owner:$owner,name:$name){ref(qualifiedName:$qname){target{oid}}prefix:object(oid:$prefix){... on Commit{tree{oid}}}}}'
  qname="refs/heads/${base}"
  if [ "$explicit" = "1" ]; then
    gql=$(apexyard_gh api graphql --hostname github.com \
      -f "query=$query" \
      -f "owner=$owner" \
      -f "name=$name" \
      -f "qname=$qname" \
      -f "prefix=$prefix_sha")
  else
    gql=$(apexyard_gh api graphql \
      -f "query=$query" \
      -f "owner=$owner" \
      -f "name=$name" \
      -f "qname=$qname" \
      -f "prefix=$prefix_sha")
  fi
  gql_rc=$?
  if [ "$gql_rc" -eq 124 ]; then
    _convoy_verdict timeout
    return 0
  fi
  if [ "$gql_rc" -ne 0 ]; then
    _convoy_verdict unknown
    return 0
  fi
  if ! printf '%s' "$gql" | jq -e . >/dev/null 2>&1; then
    _convoy_verdict unknown
    return 0
  fi
  if printf '%s' "$gql" | jq -e '(.errors | type == "array") and (.errors | length > 0)' >/dev/null 2>&1; then
    _convoy_verdict unknown
    return 0
  fi
  if ! printf '%s' "$gql" | jq -e '.data.repository != null' >/dev/null 2>&1; then
    _convoy_verdict unknown
    return 0
  fi
  base_tip=$(printf '%s' "$gql" | jq -r '.data.repository.ref.target.oid // empty')
  if ! _convoy_sha40 "$base_tip"; then
    _convoy_verdict false
    return 0
  fi

  integrated=$(_convoy_integrated "$head" "$base_tip")
  irc=$?
  if [ "$irc" -eq 1 ]; then
    _convoy_verdict false
    return 0
  fi
  if [ "$irc" -ne 0 ]; then
    _convoy_verdict unknown
    return 0
  fi
  tree=${integrated%% *}
  integrated=${integrated#* }
  wf_x=${integrated%% *}
  wf_base=${integrated#* }
  if [ "$wf_x" != "$wf_base" ]; then
    _convoy_verdict false
    return 0
  fi
  if ! _convoy_sha40 "$tree" || [ "$record_tree" != "$tree" ]; then
    _convoy_verdict false
    return 0
  fi
  forge_tree=$(printf '%s' "$gql" | jq -r '.data.repository.prefix.tree.oid // empty')
  if ! _convoy_sha40 "$forge_tree" || [ "$forge_tree" != "$tree" ]; then
    _convoy_verdict false
    return 0
  fi

  # Condition 8 starts with the recorded set. The forge then confirms it.
  if ! printf '%s' "$runs_json" | jq -e --argjson want "$(printf '%s\n' "$workflows" | jq -Rsc 'split("\n") | map(select(length > 0))')" '
    . as $entry
    | ($entry.runs | type == "array")
    and ($want | length >= 1)
    and (($entry.runs | length) == ($want | length))
    and all($want[]; . as $w | [$entry.runs[] | select(.workflow == $w)] | length == 1)
  ' >/dev/null 2>&1; then
    _convoy_verdict false
    return 0
  fi

  suites='[]'
  run_ids=
  while IFS= read -r run_line; do
    [ -n "$run_line" ] || continue
    workflow=$(printf '%s' "$run_line" | jq -r '.workflow')
    run_id=$(printf '%s' "$run_line" | jq -r '.run_id')
    attempt=$(printf '%s' "$run_line" | jq -r '.run_attempt')
    suite=$(printf '%s' "$run_line" | jq -r '.check_suite_id')
    case "$run_id" in
      ''|*[!0-9]*|0) _convoy_verdict false; return 0 ;;
    esac
    case "$attempt" in
      ''|*[!0-9]*|0) _convoy_verdict false; return 0 ;;
    esac
    case "$suite" in
      ''|*[!0-9]*|0) _convoy_verdict false; return 0 ;;
    esac
    path=".github/workflows/${workflow}"
    run_body=$(_convoy_rest "repos/${owner}/${name}/actions/runs/${run_id}")
    rc=$?
    if [ "$rc" -eq 124 ]; then
      _convoy_verdict timeout
      return 0
    fi
    if [ "$rc" -eq 4 ]; then
      _convoy_verdict false
      return 0
    fi
    if [ "$rc" -ne 0 ]; then
      _convoy_verdict unknown
      return 0
    fi
    if ! printf '%s' "$run_body" | jq -e \
      --arg prefix "$prefix_sha" --arg path "$path" \
      --argjson attempt "$attempt" --argjson suite "$suite" '
      .head_sha == $prefix
      and .event == "workflow_dispatch"
      and .path == $path
      and .status == "completed"
      and .conclusion == "success"
      and .run_attempt == $attempt
      and .check_suite_id == $suite
    ' >/dev/null 2>&1; then
      _convoy_verdict false
      return 0
    fi
    suites=$(printf '%s' "$suites" | jq -c --argjson id "$suite" '. + [$id]') || {
      _convoy_verdict unknown
      return 0
    }
    if [ -z "$run_ids" ]; then
      run_ids=$run_id
    else
      run_ids="${run_ids},${run_id}"
    fi
  done <<EOF
$(printf '%s' "$runs_json" | jq -c '.runs[]')
EOF
  if [ -z "$run_ids" ]; then
    _convoy_verdict false
    return 0
  fi

  base_enc=$(_convoy_url_encode "$base") || {
    _convoy_verdict unknown
    return 0
  }
  [ -n "$base_enc" ] || {
    _convoy_verdict unknown
    return 0
  }
  _convoy_required_checks "$owner" "$name" "$base_enc" "$prefix_sha" "$suites"
  rc=$?
  if [ "$rc" -eq 124 ]; then
    _convoy_verdict timeout
    return 0
  fi
  if [ "$rc" -eq 4 ]; then
    _convoy_verdict false
    return 0
  fi
  if [ "$rc" -ne 0 ]; then
    _convoy_verdict unknown
    return 0
  fi

  evidence=$(printf 'EVIDENCE: convoy %s run %s tree %s' "$convoy_id" "$run_ids" "$tree")
  _convoy_verdict true "$evidence"
}
