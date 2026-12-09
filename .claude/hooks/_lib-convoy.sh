#!/bin/bash
# _lib-convoy.sh — convoy evidence, rounds, and dispatch (me2resh/apexyard#2241, AgDR-0336).
#
# Slice 2 adds read-only preflight, prefix objects, and lock helpers.
# Slice 3 adds one CI round, the round decision, and the post-merge compare.
# The skill owns ref publication and the merge statement.
#
# convoy_evidence_accepts <owner/repo> <pr> <head_sha> <base_branch>
#   Echoes true, false, unknown, or timeout. Exits 0.
#   On true, sets CONVOY_EVIDENCE_LINE and CONVOY_EVIDENCE_BASE_TIP.
#   The base tip is the forge ref used for the tree check. It prints the
#   evidence line on stderr.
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
    CONVOY_EVIDENCE_BASE_TIP=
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
  CONVOY_EVIDENCE_BASE_TIP=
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

  # shellcheck disable=SC2034  # read by the convoy merge block, not in this file
  CONVOY_EVIDENCE_BASE_TIP=$base_tip
  evidence=$(printf 'EVIDENCE: convoy %s run %s tree %s' "$convoy_id" "$run_ids" "$tree")
  _convoy_verdict true "$evidence"
}

# Read one PR view field. Use the timeout wrapper when this process loaded it.
# Classification does not load the isolated git helpers. A caller can replace
# _lib-merge-behind.sh and still classify the PR through gh.
_convoy_pr_view() {
  local repo="$1" pr="$2" field="$3" query="$4"
  if command -v apexyard_gh >/dev/null 2>&1; then
    apexyard_gh pr view "$pr" --repo "$repo" --json "$field" -q "$query"
  else
    gh pr view "$pr" --repo "$repo" --json "$field" -q "$query"
  fi
}

# Shared classification. Preserve approve-merge's branch and title rules.
merge_classify_pr() {
  local repo="$1" pr="$2" branch title strategy=squash release_class=false sync_pattern
  branch=$(_convoy_pr_view "$repo" "$pr" headRefName '.headRefName') || return 1
  title=$(_convoy_pr_view "$repo" "$pr" title '.title') || return 1
  sync_pattern='^chore(\([^)]*\))?: sync ops fork with upstream'
  if [[ "$branch" =~ ^(sync/main-to-dev-after-|chore/(#[^/]+-)?sync-upstream-(apexyard|dev)$) ]] ||
     [[ "$title" =~ ^sync\( ]] || [[ "$title" =~ $sync_pattern ]]; then
    strategy=merge
  fi
  if [[ "$branch" =~ ^release/v[0-9]+\.[0-9]+\.[0-9]+$ ]] || [[ "$title" =~ ^release\( ]]; then
    release_class=true
    [ -n "$title" ] || return 1
  fi
  jq -cn --arg strategy "$strategy" --argjson release_class "$release_class" \
    '{strategy:$strategy,release_class:$release_class}'
}

convoy_ref_pattern() {
  printf '%s\n' '^convoy/[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}-p[1-4]$'
}

_convoy_refuse() { printf 'Convoy refused: %s\n' "$*" >&2; return 1; }

# Read-only evaluation of the existing gates. No shell executes the payload.
# This preserves marker carry-over, menu records, and the CI fallback rules.
convoy_check_approval_ci() {
  local repo="$1" pr="$2" libdir payload
  libdir=$(_convoy_lib_dir) || return 1
  payload=$(jq -cn --arg repo "$repo" --arg pr "$pr" --arg cwd "$(_convoy_marker_home)" \
    '{cwd:$cwd,tool_input:{command:(["gh","pr","merge",$pr,"--repo",$repo,"--squash"]|join(" "))}}') || return 1
  printf '%s\n' "$payload" | bash "$libdir/block-unreviewed-merge.sh" || return 1
  printf '%s\n' "$payload" | bash "$libdir/block-merge-on-red-ci.sh"
}

# Echo a plan. This function writes no ref, marker, lock, or record.
convoy_preflight() {
  local repo="${1:-}" pr seen='|' base='' state head classification files rules prot branch rc enc entries='[]'
  [ "$#" -ge 1 ] || { _convoy_refuse 'Specify a repository and 1 to 4 PRs.'; return 1; }
  shift
  [ "$#" -le 4 ] || { _convoy_refuse 'The limit is 4 PRs.'; return 1; }
  [ "$#" -ge 1 ] || { _convoy_refuse 'Specify 1 to 4 PRs.'; return 1; }
  printf '%s' "$repo" | grep -qE '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' || return 1
  for pr in "$@"; do
    case "$pr" in ''|*[!0-9]*|0) _convoy_refuse "Invalid PR: $pr"; return 1 ;; esac
    case "$seen" in *"|$pr|"*) _convoy_refuse "Duplicate PR #$pr"; return 1 ;; esac
    seen="$seen$pr|"
  done
  _convoy_load_deps || return 1
  [ "$(config_get '.tracker.kind')" = gh ] || { _convoy_refuse 'tracker.kind must be gh.'; return 1; }
  [ "$(config_get '.merge.convoy.enabled')" = true ] || { _convoy_refuse 'The feature is disabled.'; return 1; }
  _convoy_workflow_names >/dev/null || { _convoy_refuse 'The workflow lane is empty or invalid.'; return 1; }
  config_get '.branch.extra_patterns[]' | grep -Fx -- "$(convoy_ref_pattern)" >/dev/null || {
    _convoy_refuse 'The convoy extra pattern is missing.'; return 1;
  }
  for pr in "$@"; do
    state=$(_convoy_rest "repos/$repo/pulls/$pr") || { _convoy_refuse "PR #$pr: cannot read state."; return 1; }
    printf '%s' "$state" | jq -e '.state == "open" and .draft == false and (.base.ref|type == "string" and length > 0)' >/dev/null || {
      _convoy_refuse "PR #$pr: must be open and not draft."; return 1;
    }
    if [ -z "$base" ]; then
      base=$(printf '%s' "$state" | jq -r '.base.ref')
      enc=$(_convoy_url_encode "$base") || return 1
      rules=$(_convoy_rest "repos/$repo/rules/branches/$enc") || { _convoy_refuse 'Cannot read base rules.'; return 1; }
      printf '%s' "$rules" | jq -e 'type == "array" and all(.[]; .parameters.strict_required_status_checks_policy != true)' >/dev/null || {
        _convoy_refuse 'The base policy is strict or unreadable.'; return 1;
      }
      prot=$(_convoy_rest "repos/$repo/branches/$enc/protection"); rc=$?
      if [ "$rc" -eq 4 ]; then
        branch=$(_convoy_rest "repos/$repo/branches/$enc") || return 1
        # protection.enabled (GraphQL-shaped stubs) and protected (REST)
        # distinguish no protection from an inaccessible protection API.
        printf '%s' "$branch" | jq -e '(if .protection | type == "object" then .protection.enabled else .protected end) == false' >/dev/null || {
          _convoy_refuse 'Classic protection is enabled or unknown after HTTP 404.'; return 1;
        }
        prot='{}'
      elif [ "$rc" -ne 0 ]; then
        _convoy_refuse 'Cannot read classic protection.'; return 1
      fi
      printf '%s' "$prot" | jq -e 'type == "object" and .required_status_checks.strict != true' >/dev/null || {
        _convoy_refuse 'The classic base policy is strict or unreadable.'; return 1;
      }
    fi
    printf '%s' "$state" | jq -e --arg base "$base" --arg repo "$repo" \
      '.base.ref == $base and .head.repo.full_name == $repo and .base.repo.full_name == $repo' >/dev/null || {
      _convoy_refuse "PR #$pr: fork or different base."; return 1;
    }
    head=$(printf '%s' "$state" | jq -r '.head.sha')
    _convoy_sha40 "$head" || { _convoy_refuse "PR #$pr: invalid head."; return 1; }
    classification=$(merge_classify_pr "$repo" "$pr") || return 1
    printf '%s' "$classification" | jq -e '.release_class == false and .strategy == "squash"' >/dev/null || {
      _convoy_refuse "PR #$pr: release or sync PR."; return 1;
    }
    files=$(_convoy_rest --paginate --slurp "repos/$repo/pulls/$pr/files?per_page=100") || return 1
    printf '%s' "$files" | jq -e 'type == "array" and length > 0 and all(.[]; type == "array" and all(.[];
      (.filename|type == "string") and ([.filename,.previous_filename // ""] | all(.[]; startswith(".github/workflows/")|not))))' >/dev/null || {
      _convoy_refuse "PR #$pr: CI-workflow PR or unreadable file list."; return 1;
    }
    convoy_check_approval_ci "$repo" "$pr" || { _convoy_refuse "PR #$pr: approval or head CI failed."; return 1; }
    entries=$(printf '%s' "$entries" | jq -c --argjson pr "$pr" --arg head "$head" '. + [{pr:$pr,head_sha:$head}]') || return 1
  done
  branch=$(_convoy_rest "repos/$repo/git/ref/heads/$enc") || return 1
  head=$(printf '%s' "$branch" | jq -r '.object.sha')
  _convoy_sha40 "$head" || return 1
  jq -cn --arg repo "$repo" --arg base "$base" --arg tip "$head" --argjson entries "$entries" \
    '{repo:$repo,base_branch:$base,base_sha:$tip,entries:$entries}'
}

# Build prefix objects in the clone through an empty GIT_DIR. No ref changes.
convoy_build() {
  local clone="$1" plan="$2" gd objects previous entry head tree commit entries='[]' rc=0
  gd=$(_convoy_empty_git) || return 1
  objects=$(git -C "$clone" rev-parse --path-format=absolute --git-path objects) || { rm -rf "$gd"; return 1; }
  # New objects belong to the clone, never the temporary directory.
  rm -rf "$gd/objects"
  ln -s "$objects" "$gd/objects" || { rm -rf "$gd"; return 1; }
  previous=$(printf '%s' "$plan" | jq -r '.base_sha')
  while IFS= read -r entry; do
    head=$(printf '%s' "$entry" | jq -r '.head_sha')
    tree=$(_convoy_git_in "$gd" "$objects" merge-tree --write-tree "$previous" "$head") || { rc=1; break; }
    _convoy_sha40 "$tree" || { rc=1; break; }
    commit=$(printf 'Convoy prefix\n' | _convoy_git_in "$gd" "$objects" \
      -c user.name=Convoy -c user.email=convoy@localhost commit-tree "$tree" -p "$previous" -p "$head") || { rc=1; break; }
    entries=$(printf '%s' "$entries" | jq -c --argjson e "$entry" --arg tree "$tree" --arg prefix "$commit" \
      '. + [$e + {tree:$tree,prefix_sha:$prefix,runs:[]}]') || { rc=1; break; }
    previous=$commit
  done <<EOF_ENTRIES
$(printf '%s' "$plan" | jq -c '.entries[]')
EOF_ENTRIES
  rm -rf "$gd"
  [ "$rc" -eq 0 ] || { _convoy_refuse 'Prefix build failed. No refs were published.'; return 1; }
  printf '%s' "$plan" | jq -c --argjson entries "$entries" '.entries=$entries'
}

convoy_stale_seconds() {
  local age wait
  age=$(config_get_or '.merge.convoy.max_age_minutes' 180)
  wait=$(config_get_or '.merge.convoy.ci_timeout_minutes' 90)
  case "$age:$wait" in *[!0-9:]*|:*|*:) return 1 ;; esac
  printf '%s\n' "$(((age + wait) * 60))"
}

_convoy_id_epoch() {
  local stamp="${1%%-*}"
  printf '%s' "$stamp" | grep -qE '^[0-9]{8}T[0-9]{6}Z$' || return 1
  _convoy_epoch "${stamp:0:4}-${stamp:4:2}-${stamp:6:2}T${stamp:9:2}:${stamp:11:2}:${stamp:13:2}Z"
}

# List only. The skill deletes each listed ref in a separate Bash call.
convoy_stale_refs() {
  local clone="$1" refs ref id epoch now limit
  limit=$(convoy_stale_seconds) || return 1
  now=$(date -u +%s)
  refs=$(git -C "$clone" ls-remote --heads origin 'refs/heads/convoy/*') || return 1
  while read -r _ ref; do
    [ -n "$ref" ] || continue
    printf '%s' "${ref#refs/heads/}" | grep -Eq "$(convoy_ref_pattern)" || continue
    id=${ref#refs/heads/convoy/}; id=${id%-p*}
    epoch=$(_convoy_id_epoch "$id") || return 1
    [ "$((now - epoch))" -gt "$limit" ] && printf '%s\n' "$ref"
  done <<EOF_REFS
$refs
EOF_REFS
  return 0
}

convoy_lock_path() {
  local repo="$1" base="$2" key
  key=$(printf '%s__%s' "${repo/\//__}" "$base" | sed 's/[^A-Za-z0-9_.-]/_/g')
  printf '%s/.claude/session/convoys/%s.lock\n' "$(_convoy_marker_home)" "$key"
}

convoy_lock() {
  local path="$1" id="$2" session="$3" body
  body=$(jq -cn --arg id "$id" --arg session "$session" --arg created "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{convoy_id:$id,session_id:$session,created_at:$created}') || return 1
  mkdir -p "$(dirname "$path")" || return 1
  (set -C; printf '%s\n' "$body" > "$path") 2>/dev/null || { _convoy_refuse 'A live lock exists.'; return 1; }
}

convoy_lock_stale() {
  local path="$1" created epoch limit
  created=$(jq -er '.created_at' "$path") || return 1
  epoch=$(_convoy_epoch "$created") || return 1
  limit=$(convoy_stale_seconds) || return 1
  [ "$(($(date -u +%s) - epoch))" -gt "$limit" ]
}

# List stale metadata and refs. A malformed lock fails closed.
convoy_sweep_plan() {
  local repo="$1" clone="$2" dir slug path id refs remote result='[]'
  dir="$(_convoy_marker_home)/.claude/session/convoys"
  slug=${repo/\//__}
  refs=$(convoy_stale_refs "$clone") || return 1
  remote=$(git -C "$clone" ls-remote --heads origin 'refs/heads/convoy/*') || return 1
  for path in "$dir/${slug}__"*.lock; do
    [ -e "$path" ] || continue
    jq -e '.convoy_id|test("^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$")' "$path" >/dev/null || return 1
    jq -e '.created_at|type == "string"' "$path" >/dev/null || return 1
    _convoy_epoch "$(jq -r '.created_at' "$path")" >/dev/null || return 1
    if convoy_lock_stale "$path"; then
      id=$(jq -r '.convoy_id' "$path")
      refs="$refs
$(printf '%s\n' "$remote" | awk -v prefix="refs/heads/convoy/$id-p" 'index($2,prefix)==1 {print $2}')"
      result=$(printf '%s' "$result" | jq -c --arg path "$path" --arg id "$id" \
        --arg record "$dir/${slug}__${id}.json" '. + [{path:$path,convoy_id:$id,record:$record}]') || return 1
    fi
  done
  jq -cn --arg refs "$refs" --argjson locks "$result" \
    '{refs:($refs|split("\n")|map(select(length>0))|unique),locks:$locks}'
}

# Remove metadata only after the skill's literal deletions succeeded.
convoy_finish_sweep() {
  local clone="$1" plan="$2" remote item path id ref
  remote=$(git -C "$clone" ls-remote --heads origin 'refs/heads/convoy/*') || return 1
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    if printf '%s\n' "$remote" | awk '{print $2}' | grep -Fx "$ref" >/dev/null; then
      printf 'Cleanup failed: %s\n' "$ref" >&2
      return 1
    fi
  done <<EOF_REFS
$(printf '%s' "$plan" | jq -r '.refs[]')
EOF_REFS
  while IFS= read -r item; do
    path=$(printf '%s' "$item" | jq -r '.path')
    id=$(printf '%s' "$item" | jq -r '.convoy_id')
    [ "$(jq -r '.convoy_id' "$path")" = "$id" ] && convoy_lock_stale "$path" || return 1
    rm -f "$(printf '%s' "$item" | jq -r '.record')" "$path" || return 1
  done <<EOF_LOCKS
$(printf '%s' "$plan" | jq -c '.locks[]')
EOF_LOCKS
}

convoy_unlock() {
  local path="$1" id="$2"
  [ "$(jq -r '.convoy_id' "$path")" = "$id" ] || return 1
  rm -f "$path"
}

# Slice 3 (me2resh/apexyard#2241). Dispatch, round results, and the
# post-merge tree check. Ref publication and the merge statement stay in
# the skill, one literal command each, so this file never publishes a ref.

# Echo green, red, or incomplete. Any result that is not green and not a
# failure conclusion is incomplete. A missing required check is incomplete.
# A check conclusion of failure, or a run conclusion of failure, is red
# only when every other signal is green or red.
convoy_classify_observation() {
  printf '%s' "${1:-}" | jq -r '
    . as $o
    | if ($o | type) != "object"
        or $o.unreadable == true
        or (($o.workflows // []) | length) < 1 then "incomplete"
      else
        ([ ($o.workflows // [])[] as $wf
           | [ ($o.runs // [])[]
               | select(.workflow == $wf and .head_sha == $o.prefix_sha and .event == "workflow_dispatch")
             ] as $m
           | if ($m | length) != 1 then "incomplete"
             elif $m[0].conclusion == "failure" then "red"
             elif ($m[0].conclusion == "success" and $m[0].status == "completed") then "green"
             else "incomplete" end
         ]) as $rs
        | ([ ($o.workflows // [])[] as $wf
             | [ ($o.runs // [])[]
                 | select(.workflow == $wf and .head_sha == $o.prefix_sha and .event == "workflow_dispatch")
               ]
             | if length == 1 then .[0].check_suite_id else empty end
           ]) as $suites
        | ([ ($o.required // [])[]
             | select(. as $n | (($o.scoped // []) | index($n)) | not)
             | . as $n
             | [ ($o.checks // [])[]
                 | select(.name == $n and (.check_suite_id as $id | ($suites | index($id)) != null))
               ] as $c
             | if ($c | length) < 1 then "incomplete"
               elif any($c[]; .conclusion == "failure") then "red"
               elif all($c[]; .conclusion == "success" and .status == "completed") then "green"
               else "incomplete" end
           ]) as $cs
        | ($rs + $cs) as $all
        | if ($all | length) < ($o.workflows | length) then "incomplete"
          elif all($all[]; . == "green") then "green"
          elif any($all[]; . == "incomplete") then "incomplete"
          elif any($all[]; . == "red") then "red"
          else "incomplete" end
      end
  '
}

# entries is a JSON array of {pr, verdict, run_url}.
# action merge: every prefix is green.
# action drop: the first prefix that is not green is red.
# action stop: that prefix is incomplete. Later PRs stay unmerged.
convoy_round_decision() {
  printf '%s' "${1:-}" | jq -c '
    if type != "array" or length < 1 then
      {action:"stop", merge:[], drop:null, next:[], run_url:null, reason:"incomplete"}
    else
      . as $e
      | [ range(0; length) | select($e[.].verdict != "green") ][0] as $i
      | if $i == null then
          {action:"merge", merge:[$e[].pr], drop:null, next:[], run_url:null, reason:"green"}
        elif $e[$i].verdict == "red" then
          {action:"drop",
           merge:[ $e[0:$i][] | .pr ],
           drop:$e[$i].pr,
           next:[ $e[($i+1):][] | .pr ],
           run_url:($e[$i].run_url // null),
           reason:"red"}
        else
          {action:"stop",
           merge:[ $e[0:$i][] | .pr ],
           drop:null,
           next:[],
           run_url:($e[$i].run_url // null),
           reason:"incomplete"}
        end
    end
  '
}

# Echo refs/heads/convoy/<id>-pN that the remote still has. The skill
# deletes each name with one literal command before the next publication.
convoy_previous_refs() {
  local clone="$1" id="$2" remote ref
  printf '%s' "$id" | grep -qE '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$' || return 1
  remote=$(git -C "$clone" ls-remote --heads origin "refs/heads/convoy/${id}-p*") || return 1
  while read -r _ ref; do
    [ -n "${ref:-}" ] || continue
    printf '%s' "${ref#refs/heads/}" | grep -Eq "^convoy/${id}-p[1-4]$" || continue
    printf '%s\n' "$ref"
  done <<EOF
$remote
EOF
}

# Rewrite created_at when this convoy owns the lock. Each round calls this
# so a later round does not look stale.
convoy_refresh_lock() {
  local path="$1" id="$2" tmp now
  [ -f "$path" ] || return 1
  [ "$(jq -er '.convoy_id' "$path" 2>/dev/null)" = "$id" ] || return 1
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  tmp=$(mktemp "${path}.XXXXXX") || return 1
  if ! jq --arg created "$now" '.created_at = $created' "$path" > "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  mv "$tmp" "$path"
}

convoy_evidence_path() {
  local repo="$1" id="$2"
  printf '%s' "$repo" | grep -qE '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' || return 1
  printf '%s' "$id" | grep -qE '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$' || return 1
  printf '%s/.claude/session/convoys/%s__%s.json\n' \
    "$(_convoy_marker_home)" "${repo/\//__}" "$id"
}

# Write the pointer record. The evidence check reads facts from the forge.
convoy_write_evidence() {
  local repo="$1" id="$2" base="$3" round="$4" entries="$5" path body
  path=$(convoy_evidence_path "$repo" "$id") || return 1
  mkdir -p "$(dirname "$path")" || return 1
  body=$(jq -cn \
    --arg id "$id" --arg repo "$repo" --arg base "$base" \
    --argjson round "$round" --arg created "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson entries "$entries" \
    '{schema:1,convoy_id:$id,repo:$repo,base_branch:$base,round:$round,created_at:$created,entries:$entries}') || return 1
  printf '%s' "$body" | jq -e '
    (.entries | type == "array" and length >= 1)
    and all(.entries[];
      (.pr | type == "number")
      and (.head_sha | test("^[0-9a-f]{40}$"))
      and (.prefix_sha | test("^[0-9a-f]{40}$"))
      and (.tree | test("^[0-9a-f]{40}$"))
      and (.runs | type == "array" and length >= 1)
      and all(.runs[];
        (.workflow | type == "string")
        and (.run_id | type == "number" and . > 0)
        and (.run_attempt | type == "number" and . > 0)
        and (.check_suite_id | type == "number" and . > 0)))
  ' >/dev/null || return 1
  printf '%s\n' "$body" > "$path"
}

# Keep only the entries the decision merges, in convoy order.
convoy_evidence_entries() {
  printf '%s' "${1:-}" | jq -c '
    . as $c
    | [ $c.entries[]
        | select(.pr as $p | ($c.decision.merge // []) | index($p) != null)
        | {pr, head_sha, prefix_sha, tree, runs} ]
  '
}

# Drop merged and removed PRs. The next convoy_build uses the new base tip.
convoy_continue_plan() {
  local plan="$1" keep="$2" base="$3"
  _convoy_sha40 "$base" || return 1
  printf '%s' "$plan" | jq -e --argjson keep "$keep" --arg base "$base" '
    .base_sha = $base
    | .entries = [ .entries[] | select(.pr as $p | $keep | index($p) != null) ]
  ' >/dev/null || return 1
  printf '%s' "$plan" | jq -c --argjson keep "$keep" --arg base "$base" '
    .base_sha = $base
    | .entries = [ .entries[]
        | select(.pr as $p | $keep | index($p) != null)
        | {pr, head_sha} ]
  '
}

# Return 0 when the forge commit has the tested tree and the checked base tip.
convoy_commit_matches() {
  local tree="$1" parent="$2" want_tree="$3" want_parent="$4"
  _convoy_sha40 "$tree" || return 1
  _convoy_sha40 "$parent" || return 1
  _convoy_sha40 "$want_tree" || return 1
  _convoy_sha40 "$want_parent" || return 1
  [ "$tree" = "$want_tree" ] && [ "$parent" = "$want_parent" ]
}

_convoy_scoped_json() {
  local raw
  raw=$(config_get '.merge.convoy.pr_scoped_checks[]' 2>/dev/null) || raw=
  printf '%s\n' "$raw" | jq -Rsc 'split("\n") | map(select(length > 0 and . != "null"))'
}

_convoy_required_name_json() {
  local repo="$1" base="$2" enc rules prot rc names
  enc=$(_convoy_url_encode "$base") || return 1
  rules=$(_convoy_rest "repos/${repo}/rules/branches/${enc}")
  rc=$?
  if [ "$rc" -eq 4 ]; then
    rules='[]'
  elif [ "$rc" -ne 0 ]; then
    return 1
  fi
  prot=$(_convoy_rest "repos/${repo}/branches/${enc}/protection")
  rc=$?
  if [ "$rc" -eq 4 ]; then
    prot='{}'
  elif [ "$rc" -ne 0 ]; then
    return 1
  fi
  names=$(_convoy_rule_names "$rules") || return 1
  names="${names}"$'\n'"$(_convoy_protection_names "$prot")" || return 1
  printf '%s\n' "$names" | jq -Rsc 'split("\n") | map(select(length > 0)) | unique'
}

# Echo a JSON object. waiting is true when a run is still open and the
# CI wait has not ended. A forge read error is not waiting.
_convoy_observe_prefix() {
  local repo="$1" base="$2" prefix="$3" wf_file="$4"
  local wf body rc runs='[]' mapped waiting=0 fetch_bad=0 names
  local required scoped checks obs
  while IFS= read -r wf; do
    [ -n "$wf" ] || continue
    body=$(_convoy_rest "repos/${repo}/actions/workflows/${wf}/runs?head_sha=${prefix}&event=workflow_dispatch&per_page=100")
    rc=$?
    if [ "$rc" -ne 0 ]; then
      fetch_bad=1
      continue
    fi
    mapped=$(printf '%s' "$body" | jq -c --arg wf "$wf" '
      if (.total_count | type) != "number" or (.workflow_runs | type) != "array" then {bad:true}
      elif .total_count != (.workflow_runs | length) then {bad:true}
      else [ .workflow_runs[] | {
        workflow:$wf, run_id:.id, run_attempt, check_suite_id,
        conclusion, status, event, head_sha, html_url
      } ] end
    ') || { fetch_bad=1; continue; }
    if printf '%s' "$mapped" | jq -e '.bad == true' >/dev/null 2>&1; then
      fetch_bad=1
      continue
    fi
    runs=$(printf '%s' "$runs" | jq -c --argjson add "$mapped" '. + $add') || return 1
  done < "$wf_file"
  if [ "$fetch_bad" -eq 0 ]; then
    # Wait only while a workflow has no run, or its one run is still open.
    # Two finished runs are terminal and classify as incomplete.
    names=$(jq -Rsc 'split("\n") | map(select(length > 0))' "$wf_file") || return 1
    waiting=$(printf '%s' "$runs" | jq -r --argjson names "$names" '
      . as $got
      | if ($names | length) < 1 then 1
        elif any($names[]; . as $wf
          | [ $got[] | select(.workflow == $wf) ] as $m
          | ($m | length) == 0 or (($m | length) == 1 and $m[0].status != "completed"))
        then 1 else 0 end
    ') || return 1
  fi
  if [ "$waiting" = 1 ] || [ "$waiting" = true ]; then
    jq -cn --arg prefix "$prefix" '{waiting:true, prefix_sha:$prefix}'
    return 0
  fi
  required='[]'
  scoped='[]'
  checks='[]'
  if ! required=$(_convoy_required_name_json "$repo" "$base"); then
    fetch_bad=1
    required='[]'
  fi
  scoped=$(_convoy_scoped_json) || scoped='[]'
  if [ "$fetch_bad" -eq 0 ]; then
    body=$(_convoy_rest "repos/${repo}/commits/${prefix}/check-runs?per_page=100")
    rc=$?
    if [ "$rc" -ne 0 ]; then
      fetch_bad=1
    else
      checks=$(printf '%s' "$body" | jq -c '
        if (.total_count | type) != "number" or (.check_runs | type) != "array" then empty
        elif .total_count != (.check_runs | length) then empty
        else [ .check_runs[] | {name, conclusion, status, check_suite_id:.check_suite.id} ] end
      ') || checks=
      if [ -z "$checks" ]; then
        fetch_bad=1
        checks='[]'
      fi
    fi
  fi
  names=$(jq -Rsc 'split("\n") | map(select(length > 0))' "$wf_file") || return 1
  obs=$(jq -cn \
    --arg prefix "$prefix" \
    --argjson names "$names" \
    --argjson runs "$runs" \
    --argjson required "$required" \
    --argjson scoped "$scoped" \
    --argjson checks "$checks" \
    --argjson bad "$fetch_bad" \
    '{waiting:false, unreadable:($bad == 1), prefix_sha:$prefix,
      workflows:$names, runs:$runs, required:$required, scoped:$scoped, checks:$checks}') || return 1
  printf '%s\n' "$obs"
}

# Dispatch one workflow run for every prefix. Echo {round, dispatches}.
# The skill publishes the refs before this call. This function does not.
convoy_dispatch_round() {
  local repo="$1" id="$2" plan="$3" round="${4:-1}"
  local wf_file entry_file entry wf k pr prefix ref out='[]'
  printf '%s' "$repo" | grep -qE '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' || return 1
  printf '%s' "$id" | grep -qE '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$' || return 1
  case "$round" in ''|*[!0-9]*) return 1 ;; esac
  command -v apexyard_gh >/dev/null 2>&1 || apexyard_gh() { gh "$@"; }
  wf_file=$(mktemp) || return 1
  entry_file=$(mktemp) || { rm -f "$wf_file"; return 1; }
  if ! _convoy_workflow_names > "$wf_file"; then
    rm -f "$wf_file" "$entry_file"
    return 1
  fi
  if ! printf '%s' "$plan" | jq -c '.entries[]' > "$entry_file"; then
    rm -f "$wf_file" "$entry_file"
    return 1
  fi
  k=0
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    k=$((k + 1))
    if [ "$k" -gt 4 ]; then
      rm -f "$wf_file" "$entry_file"
      return 1
    fi
    pr=$(printf '%s' "$entry" | jq -r '.pr') || { rm -f "$wf_file" "$entry_file"; return 1; }
    prefix=$(printf '%s' "$entry" | jq -r '.prefix_sha') || { rm -f "$wf_file" "$entry_file"; return 1; }
    if ! _convoy_sha40 "$prefix"; then
      rm -f "$wf_file" "$entry_file"
      return 1
    fi
    ref="convoy/${id}-p${k}"
    while IFS= read -r wf; do
      [ -n "$wf" ] || continue
      if ! apexyard_gh workflow run "$wf" --repo "$repo" --ref "$ref"; then
        rm -f "$wf_file" "$entry_file"
        return 1
      fi
      out=$(printf '%s' "$out" | jq -c --argjson pr "$pr" --arg wf "$wf" --arg ref "$ref" --arg prefix "$prefix" \
        '. + [{pr:$pr, workflow:$wf, ref:$ref, prefix_sha:$prefix}]') || {
        rm -f "$wf_file" "$entry_file"
        return 1
      }
    done < "$wf_file"
  done < "$entry_file"
  rm -f "$wf_file" "$entry_file"
  jq -cn --argjson d "$out" --argjson round "$round" '{round:$round, dispatches:$d}'
}

# Read every prefix. Echo {"state":"waiting"} or a ready round with a decision.
# started_epoch is seconds. A wait past ci_timeout_minutes is incomplete.
convoy_collect_round() {
  local repo="$1" base="$2" id="$3" plan="$4" started="${5:-}"
  local wf_file now limit timed=0 entry_json prefix pr head tree names
  local obs waiting verdict run_url runs_out entries='[]' row decision
  printf '%s' "$repo" | grep -qE '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' || return 1
  printf '%s' "$id" | grep -qE '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$' || return 1
  case "$base" in ''|*..*|*[!A-Za-z0-9._/+-]*) return 1 ;; esac
  command -v apexyard_gh >/dev/null 2>&1 || apexyard_gh() { gh "$@"; }
  now=$(date -u +%s)
  if [ -z "$started" ]; then
    started=$now
  fi
  case "$started" in ''|*[!0-9]*) return 1 ;; esac
  limit=$(config_get_or '.merge.convoy.ci_timeout_minutes' 90) || return 1
  case "$limit" in ''|*[!0-9]*) return 1 ;; esac
  if [ $((now - started)) -gt $((limit * 60)) ]; then
    timed=1
  fi
  wf_file=$(mktemp) || return 1
  if ! _convoy_workflow_names > "$wf_file"; then
    rm -f "$wf_file"
    return 1
  fi
  while IFS= read -r entry_json; do
    [ -n "$entry_json" ] || continue
    prefix=$(printf '%s' "$entry_json" | jq -r '.prefix_sha') || { rm -f "$wf_file"; return 1; }
    pr=$(printf '%s' "$entry_json" | jq -r '.pr') || { rm -f "$wf_file"; return 1; }
    head=$(printf '%s' "$entry_json" | jq -r '.head_sha') || { rm -f "$wf_file"; return 1; }
    tree=$(printf '%s' "$entry_json" | jq -r '.tree') || { rm -f "$wf_file"; return 1; }
    obs=$(_convoy_observe_prefix "$repo" "$base" "$prefix" "$wf_file") || { rm -f "$wf_file"; return 1; }
    waiting=$(printf '%s' "$obs" | jq -r '.waiting') || { rm -f "$wf_file"; return 1; }
    if [ "$waiting" = true ] && [ "$timed" -eq 0 ]; then
      rm -f "$wf_file"
      printf '%s\n' '{"state":"waiting"}'
      return 0
    fi
    if [ "$waiting" = true ]; then
      names=$(jq -Rsc 'split("\n") | map(select(length > 0))' "$wf_file") || { rm -f "$wf_file"; return 1; }
      obs=$(jq -cn --argjson names "$names" --arg prefix "$prefix" \
        '{waiting:false, unreadable:false, prefix_sha:$prefix, workflows:$names,
          runs:[], required:[], scoped:[], checks:[]}') || { rm -f "$wf_file"; return 1; }
    fi
    verdict=$(convoy_classify_observation "$obs") || { rm -f "$wf_file"; return 1; }
    case "$verdict" in
      green|red|incomplete) ;;
      *) rm -f "$wf_file"; return 1 ;;
    esac
    run_url=$(printf '%s' "$obs" | jq -r '
      ([.runs[] | select(.conclusion == "failure" or .conclusion == "startup_failure" or .conclusion == "cancelled" or .conclusion == "timed_out") | .html_url][0]
       // [.runs[] | .html_url][0] // empty)
    ') || run_url=
    runs_out=$(printf '%s' "$obs" | jq -c '[.runs[] | {workflow, run_id, run_attempt, check_suite_id}]') || { rm -f "$wf_file"; return 1; }
    row=$(jq -cn --argjson pr "$pr" --arg head "$head" --arg prefix "$prefix" --arg tree "$tree" \
      --arg verdict "$verdict" --arg url "$run_url" --argjson runs "$runs_out" \
      '{pr:$pr, head_sha:$head, prefix_sha:$prefix, tree:$tree, verdict:$verdict, run_url:(if $url == "" then null else $url end), runs:$runs}') || {
      rm -f "$wf_file"
      return 1
    }
    entries=$(printf '%s' "$entries" | jq -c --argjson row "$row" '. + [$row]') || { rm -f "$wf_file"; return 1; }
  done <<EOF
$(printf '%s' "$plan" | jq -c '.entries[]')
EOF
  rm -f "$wf_file"
  decision=$(convoy_round_decision "$entries") || return 1
  jq -cn --argjson entries "$entries" --argjson decision "$decision" \
    '{state:"ready", entries:$entries, decision:$decision}'
}
