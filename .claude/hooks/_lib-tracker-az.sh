#!/bin/bash
# Azure Boards adapter. Registry context never comes from global config.

# 0: valid registry parser, 2: no parser, 3: parse error.
_tracker_registry_parse_status() {
  local registry="$1" rc
  if command -v yq >/dev/null 2>&1; then
    yq eval '.' "$registry" >/dev/null 2>&1 && return 0
    return 3
  fi
  python3 - "$registry" <<'PY' 2>/dev/null
import sys
try:
    import yaml
except ImportError:
    sys.exit(2)
try:
    doc = yaml.safe_load(open(sys.argv[1]))
    if not isinstance(doc, dict) or not isinstance(doc.get('projects'), list):
        sys.exit(3)
except Exception:
    sys.exit(3)
PY
  rc=$?
  [ "$rc" -ne 127 ] || rc=2
  return "$rc"
}

# Positive evidence only. This narrow block scan is not a YAML parser.
_tracker_registry_az_evidence() {
  awk -v target="$2" '
    function value(s) {
      sub(/^[^:]*:[ \t]*/, "", s)
      sub(/[ \t]+#.*/, "", s)
      gsub(/^[ \t]+|[ \t]+$/, "", s)
      gsub(/^["\047]|["\047]$/, "", s)
      return s
    }
    function hit() { return matched && (kind == "az" || selected == "az") }
    BEGIN { item=-1; tracker=-1; repos=-1; projects=-1 }
    /^[ \t]*#/ { next }
    {
      sub(/\r$/, "")
      match($0,/^[ \t]*/); indent=RLENGTH
      if ($0 ~ /^[ \t]*projects:[ \t]*$/) { projects=indent; item=-1; next }
      if (projects < 0) next
      if (indent <= projects && $0 !~ /^[ \t]*-/ && $0 !~ /^[ \t]*$/) {
        if (hit()) found=1
        matched=0; projects=-1; next
      }
      if ($0 ~ /^[ \t]*-[ \t]/) {
        if (item < 0) item=indent
        if (indent == item) {
          if (hit()) found=1
          matched=0; kind=""; selected=""; tracker=-1; repos=-1
        }
      }
      line=$0; sub(/^[ \t]*-[ \t]*/, "", line); sub(/^[ \t]*/, "", line)
      if (line ~ /^repo:/ && value(line) == target) matched=1
      if (repos >= 0 && (indent < repos || (indent == repos && $0 !~ /^[ \t]*-[ \t]/))) repos=-1
      if (line ~ /^repos:[ \t]*$/) repos=indent
      if (repos >= 0 && indent >= repos && $0 ~ /^[ \t]*-[ \t]/) {
        entry=line; gsub(/^["\047]|["\047]$/, "", entry)
        sub(/[ \t]+#.*/, "", entry)
        if (entry == target) matched=1
      }
      if (tracker >= 0 && indent <= tracker) tracker=-1
      if (line ~ /^tracker:[ \t]*$/) tracker=indent
      if (tracker >= 0 && indent > tracker) {
        if (line ~ /^kind:/) kind=value(line)
        if (line ~ /^(issue_kind|review_kind):/ && value(line) == "az") selected="az"
      }
    }
    END { if (found || hit()) exit 0; exit 1 }
  ' "$1"
}

_tracker_alias_guard() {
  local repo="$1" axis="$2" kind="$3" registry rc
  [ -n "$repo" ] || return 0
  _tracker_load_portfolio_lib >/dev/null 2>&1 || return 0
  registry=$(portfolio_registry 2>/dev/null)
  [ -f "$registry" ] || return 0
  _tracker_registry_az_evidence "$registry" "$repo" "$axis" || return 0
  _tracker_registry_parse_status "$registry"
  rc=$?
  [ "$rc" -ne 0 ] || return 0
  # A parse error is not a missing dependency. Azure evidence blocks both.
  # Other projects retain the historical fallback on a broken registry.
  if [ "$rc" -eq 3 ]; then
    printf 'BLOCKED: Azure registry parse error for %s.\n' "$repo" >&2
  else
    printf 'BLOCKED: Azure registry parser is missing for %s (resolved %s).\n' "$repo" "$kind" >&2
  fi
  return 1
}

_tracker_issue_guard() {
  _tracker_alias_guard "$1" issue "$2" || return 1
  case "$2" in gh|glab)
    if [ "$(tracker_review_kind "$1")" = az ]; then
      printf 'BLOCKED: an az review axis cannot use the gh or glab issue axis.\n' >&2
      return 1
    fi ;;
  esac
  return 0
}

# Read exactly one flat string. Lists, maps, booleans and numbers are invalid.
_tracker_az_registry_string() {
  local registry
  _tracker_load_portfolio_lib >/dev/null 2>&1 || return 1
  registry=$(portfolio_registry 2>/dev/null) || return 1
  case "$2" in azure_organization|azure_project|azure_repository|azure_work_item_type|azure_closed_states) : ;; *) return 1 ;; esac
  if command -v yq >/dev/null 2>&1; then
    REPO="$1" yq eval -o=json ".projects[] | select(.repo == strenv(REPO) or ((.repos // []) | contains([strenv(REPO)]))) | .tracker.$2" "$registry" 2>/dev/null |
      jq -ers 'if length == 1 and (.[0]|type) == "string" and (.[0]|length) > 0 and (.[0]|explode|all(. >= 32 and . != 127)) then .[0] else error("invalid registry string") end' 2>/dev/null
    return $?
  fi
  python3 - "$registry" "$1" "$2" <<'PYAZ' 2>/dev/null
import sys
import yaml
reg, repo, key = sys.argv[1:]
doc = yaml.safe_load(open(reg))
values = [(p.get('tracker') or {}).get(key) for p in doc['projects']
          if p.get('repo') == repo or repo in (p.get('repos') or [])]
if len(values) != 1 or not isinstance(values[0], str) or not values[0]:
    sys.exit(1)
if any(ord(c) < 32 or ord(c) == 127 for c in values[0]):
    sys.exit(1)
print(values[0])
PYAZ
}

# Azure CLI expands @file both as a whole value and after the first equals.
_tracker_az_safe_arg() {
  case "$2" in
    @*|*=*)
      if [[ "$2" == @* ]] || [[ "${2#*=}" == @* ]]; then
        printf 'BLOCKED: Azure file expansion in %s.\n' "$1" >&2
        return 1
      fi ;;
  esac
  return 0
}

_tracker_az_key() {
  local val
  val=$(_tracker_az_registry_string "$1" "$2") || val=""
  if [[ "$val" =~ ^[[:space:]]*$ ]] || [[ "$val" =~ [[:cntrl:]] ]]; then
    printf 'BLOCKED: missing or invalid %s in Azure registry.\n' "$2" >&2
    return 1
  fi
  _tracker_az_safe_arg "$2" "$val" || return 1
  case "$2" in
    azure_organization)
      case "$val" in *[!A-Za-z0-9-]*)
        printf 'BLOCKED: invalid azure_organization in registry.\n' >&2; return 1 ;; esac ;;
  esac
  printf '%s\n' "$val"
}

_tracker_az_context() {
  AZ_ORG=$(_tracker_az_key "$1" azure_organization) || return 1
  AZ_PROJECT=$(_tracker_az_key "$1" azure_project) || return 1
  if [ "$(tracker_review_kind "$1")" = az ]; then
    if ! [[ "$1" =~ ^[A-Za-z0-9_-]+/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
      printf 'BLOCKED: invalid Azure review registry alias.\n' >&2
      return 1
    fi
  fi
  if _tracker_project_value "$1" azure_closed_states >/dev/null 2>&1; then
    AZ_CLOSED=$(_tracker_az_key "$1" azure_closed_states) || return 1
  else
    AZ_CLOSED='Done,Closed,Removed,Resolved,Completed,Cancelled,Canceled'
  fi
}

_tracker_az_id() {
  local id="$1"
  case "$id" in AB\#*) id=${id#AB\#} ;; AB-*) id=${id#AB-} ;; \#*) id=${id#\#} ;; esac
  case "$id" in ''|*[!0-9]*) printf 'BLOCKED: invalid Azure work item ID.\n' >&2; return 1 ;; esac
  printf '%s\n' "$id"
}

# Validate before normalization. Empty strings are valid descriptions and tags.
_tracker_az_normalise() {
  jq -ce --arg project "$AZ_PROJECT" --arg org "$AZ_ORG" --arg closed "$AZ_CLOSED" '
    def text: type == "string";
    if (.id|type) != "number" or .id <= 0 or .id != (.id|floor)
       or (.fields["System.TeamProject"]|text|not)
       or ((.fields["System.TeamProject"]|ascii_downcase) != ($project|ascii_downcase))
       or (.fields["System.Title"]|text|not) or (.fields["System.State"]|text|not)
       or ((.fields["System.Tags"] // "")|text|not)
       or ((.fields["System.Description"] // "")|text|not)
    then error("invalid Azure work item or project mismatch") else . end |
    . as $item | .fields as $f |
    {ref:(.id|tostring), number:.id,
     state:(if ($closed|split(",")|map(gsub("^ +| +$"; ""))|index($f["System.State"])) != null then "CLOSED" else "OPEN" end),
     title:$f["System.Title"],
     url:("https://dev.azure.com/" + $org + "/" + ($project|@uri) + "/_workitems/edit/" + (.id|tostring)),
     labels:(($f["System.Tags"] // "")|split(";")|map(gsub("^\\s+|\\s+$"; ""))|map(select(length>0))),
     body:(($f["System.Description"] // "")
       |gsub("(?i)<br\\s*/?>|</p>|</div>|</li>"; "\n")|gsub("<[^>]*>"; "")
       |gsub("&lt;"; "<")|gsub("&gt;"; ">")|gsub("&quot;"; "\"")
       |gsub("&#64;"; "@")|gsub("&#39;"; "\u0027")|gsub("&nbsp;"; " ")|gsub("&amp;"; "&")),
     updatedAt:($f["System.ChangedDate"] // "")}'
}

_tracker_az_view() (
  local id raw
  _tracker_az_context "$2" || return 1
  id=$(_tracker_az_id "$1") || return 1
  raw=$(apexyard_az boards work-item show --id "$id" --org "https://dev.azure.com/$AZ_ORG" --detect false) || return 1
  printf '%s' "$raw" | _tracker_az_normalise | jq -ce --argjson id "$id" 'select(.number == $id) | {state,title,url,labels,body}'
)

_tracker_az_create() (
  local type raw body="" tags
  _tracker_az_context "$1" || return 1
  type=$(_tracker_az_key "$1" azure_work_item_type) || return 1
  _tracker_az_safe_arg title "$2" || return 1
  _tracker_az_safe_arg iteration "$5" || return 1
  local args=(boards work-item create --type "$type" --title "$2" --org "https://dev.azure.com/$AZ_ORG" --project "$AZ_PROJECT" --detect false)
  if [ -n "$3" ]; then
    [ -f "$3" ] && [ -r "$3" ] || return 1
    body=$(jq -Rs 'gsub("&"; "&amp;")|gsub("@"; "&#64;")|gsub("<"; "&lt;")|gsub(">"; "&gt;")|gsub("\n"; "<br/>")' "$3") || return 1
    body=$(printf '%s' "$body" | jq -r .) || return 1
    args+=(--description "$body")
  fi
  if [ -n "$4" ]; then
    _tracker_az_safe_arg tags "$4" || return 1
    tags=$(jq -nr --arg tags "$4" '$tags|split(",")|map(gsub("^ +| +$"; ""))|join("; ")') || return 1
    _tracker_az_safe_arg tags "System.Tags=$tags" || return 1
    args+=(--fields "System.Tags=$tags")
  fi
  [ -z "$5" ] || args+=(--iteration "$5")
  raw=$(apexyard_az "${args[@]}") || return 1
  printf '%s' "$raw" | _tracker_az_normalise | jq -ce '{ref,url}'
)

_tracker_az_literal() {
  if [[ "$1" =~ [[:cntrl:]] ]]; then
    printf 'BLOCKED: control character in WIQL value.\n' >&2; return 1
  fi
  local value="$1"
  value=${value//\'/\'\'}
  printf "'%s'" "$value"
}

_tracker_az_list() {
  local repo="$1" state="$2" assignee="$3" author="$4" labels="$5" search="$6" since="$7" limit="$8"
  local query raw out count value part clause closed_values="" rest
  local AZ_ORG AZ_PROJECT AZ_CLOSED
  _tracker_az_context "$repo" || return 1
  case "$limit" in ''|*[!0-9]*) return 1 ;; esac
  [ "${#limit}" -le 6 ] && [ "$limit" -gt 0 ] || return 1
  query='SELECT [System.Id], [System.Title], [System.State], [System.TeamProject], [System.Tags], [System.ChangedDate] FROM WorkItems WHERE [System.TeamProject] = @project'
  rest="$AZ_CLOSED"
  while [ -n "$rest" ]; do
    part=${rest%%,*}
    part=$(jq -nr --arg value "$part" '$value|gsub("^ +| +$"; "")') || return 1
    value=$(_tracker_az_literal "$part") || return 1
    closed_values="${closed_values}${closed_values:+,}$value"
    case "$rest" in *,*) rest=${rest#*,} ;; *) rest="" ;; esac
  done
  case "$state" in
    ''|open) query="$query AND [System.State] NOT IN ($closed_values)" ;;
    closed) query="$query AND [System.State] IN ($closed_values)" ;;
    all) : ;; *) return 1 ;;
  esac
  if [ -n "$assignee" ]; then
    case "$assignee" in @me) value=@Me ;; none) value="''" ;; *) value=$(_tracker_az_literal "$assignee") || return 1 ;; esac
    query="$query AND [System.AssignedTo] = $value"
  fi
  for clause in author search since; do
    case "$clause" in
      author) value="$author"; part='[System.CreatedBy] =' ;;
      search) value="$search"; part='[System.Title] CONTAINS' ;;
      since) value="$since"; part='[System.ChangedDate] >='
        if [ -n "$since" ]; then
          [[ "$since" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || return 1
          jq -ne --arg date "$since" '($date + "T00:00:00Z" | fromdateiso8601 | strftime("%Y-%m-%d")) == $date' >/dev/null 2>&1 || return 1
        fi ;;
    esac
    [ -n "$value" ] || continue
    if [ "$clause" = author ] && [ "$value" = @me ]; then
      value=@Me
    else
      value=$(_tracker_az_literal "$value") || return 1
    fi
    query="$query AND $part $value"
  done
  rest="$labels"
  while [ -n "$rest" ]; do
    value=$(_tracker_az_literal "${rest%%,*}") || return 1
    query="$query AND [System.Tags] CONTAINS $value"
    case "$rest" in *,*) rest=${rest#*,} ;; *) rest="" ;; esac
  done
  query="$query ORDER BY [System.ChangedDate] DESC"
  raw=$(apexyard_az boards query --wiql "$query" --org "https://dev.azure.com/$AZ_ORG" --project "$AZ_PROJECT" --detect false) || return 1
  count=$(printf '%s' "$raw" | jq -er 'if type=="array" then length else error("invalid Azure list") end') || return 1
  # Validate every row before applying the client limit.
  out=$(printf '%s' "$raw" | jq -c '.[]' | while IFS= read -r value; do
    printf '%s' "$value" | _tracker_az_normalise |
      jq -ce 'if (.updatedAt|type) == "string" and (.updatedAt|length) > 0 then . else error("missing Azure changed date") end' || exit 1
  done) || return 1
  out=$(printf '%s\n' "$out" | jq -sce --argjson limit "$limit" '.[:$limit] | map({ref,number,state,title,url,labels,updatedAt})') || return 1
  # shellcheck disable=SC2034 # Public result read by tracker_list callers.
  TRACKER_LIST_STATUS=COMPLETE
  # shellcheck disable=SC2034
  [ "$count" -lt "$(_tracker_page_cap_for_kind az)" ] && [ "$count" -le "$limit" ] || TRACKER_LIST_STATUS=TRUNCATED
  printf '%s\n' "$out"
}

_tracker_az_slice3() {
  printf 'BLOCKED: Azure review and merge operations require slice 3.\n' >&2
  return 1
}
