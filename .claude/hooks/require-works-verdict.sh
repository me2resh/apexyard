#!/bin/bash
# CLASS: CONTROL. AgDR-0335: exact-head, trusted, unedited works evidence.
# Off on a working install unless the registry names works_check.

hook_dir=$(cd "$(dirname "$0")" && pwd)
blocked() { printf 'BLOCKED: %s\n' "$*" >&2; exit 2; }
load_lib() {
  [ -r "$hook_dir/$1" ] || blocked "Cannot load $1. Restore the works gate library."
  # shellcheck source=/dev/null
  . "$hook_dir/$1" || blocked "Cannot load $1. Restore the works gate library."
}
INPUT=$(cat)
load_lib _lib-extract-pr.sh
declare -F is_merge_command >/dev/null || blocked 'Cannot load the merge detector.'
command=$(printf '%s' "$INPUT" | jq -er '.tool_input.command | select(type == "string")' 2>/dev/null) || {
  if is_merge_command_raw "$(_normalize_json_escapes "$INPUT")"; then
    blocked 'Cannot read the merge command.'
  fi
  exit 0
}
is_merge_command "$command" || exit 0
load_lib _lib-portfolio-paths.sh
registry=$(portfolio_registry) || blocked 'Cannot resolve the works registry.'
[ -f "$registry" ] || exit 0
# A YAML comment never turns the gate on. Drop full-line and trailing
# comments, then look for the key in any form (plain, quoted, flow).
scan=$(sed -e 's/^[[:space:]]*#.*//' -e 's/[[:space:]]#.*//' "$registry") || blocked 'Cannot read the works registry.'
case "$scan" in *works_check*) : ;; *) exit 0 ;; esac

repo=$(extract_explicit_repo_from_command "$command")
if [ -z "$repo" ]; then
  load_lib _lib-pr-repo.sh
  target=$(pr_cmd_cd_target "$command")
  [ -n "$target" ] || blocked 'Name the merge repo with --repo.'
  # A URL argument and GH_REPO can override the cd target in gh.
  if printf '%s' "$command" | grep -Eq 'GH_REPO=|https?://[^[:space:]]+/pull/[0-9]'; then
    blocked 'The cd merge target is ambiguous. Name the merge repo with --repo.'
  fi
  [ "$(git -C "$target" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || blocked 'Name the merge repo with --repo.'
  [ "$(git -C "$target" remote 2>/dev/null)" = origin ] || blocked 'The cd clone has ambiguous remotes. Name the merge repo with --repo.'
  resolved=$(git -C "$target" config --get-regexp '^remote\..*\.gh-resolved$' 2>/dev/null || true)
  if printf '%s\n' "$resolved" | grep -Ev '^remote\.origin\.gh-resolved |^$' | grep -q .; then
    blocked 'The cd clone has another default remote. Name the merge repo with --repo.'
  fi
  repo=$(git_origin_repo "$target")
fi
# Normalise the explicit target, without a forge fallback.
repo=$(printf '%s\n' "$repo" | awk '
  { s=tolower($0); sub(/^[a-z][a-z0-9+.-]*:\/\//,"",s); sub(/^git@[^:]+:/,"",s)
    sub(/\/+$/,"",s); sub(/\.git$/,"",s); n=split(s,a,"/"); if(n>=2) print a[n-1] "/" a[n] }')
[ -n "$repo" ] || blocked 'Name the merge repo with --repo.'

# Select a supported entry without parsing unrelated YAML. Unusual shapes
# go through the real parser. Quotes and comments belong to YAML, not slugs.
candidate=$(awk -v want="$repo" '
  function norm(s, n,a) {
    sub(/[[:space:]]+#.*/,"",s); gsub(/^[[:space:]]+|[[:space:]]+$/,"",s)
    gsub(/^["\047]|["\047]$/,"",s); s=tolower(s)
    sub(/^[a-z][a-z0-9+.-]*:\/\//,"",s); sub(/^git@[^:]+:/,"",s)
    sub(/\/+$/,"",s); sub(/\.git$/,"",s); n=split(s,a,"/")
    return n>=2 ? a[n-1] "/" a[n] : s
  }
  function emit() {
    if (hit && setting) { selected=selected block; count++ }
    if (uncertain) fallback=1
    block=""; hit=0; setting=0; uncertain=0; inrepos=0
  }
  { all=all $0 "\n" }
  /^  - name:/ { emit(); active=1 }
  active { block=block $0 "\n" }
  /^    ["\047]?works_check["\047]?[[:space:]]*:/ { setting=1 }
  /^    repo:/ { s=$0; sub(/^    repo:[[:space:]]*/,"",s); if(norm(s)==want) hit=1; next }
  /^    repos:[[:space:]]*(#.*)?$/ { inrepos=1; next }
  inrepos && /^      - / { s=$0; sub(/^      - /,"",s); if(norm(s)==want) hit=1; next }
  /^    [^ ]/ { inrepos=0 }
  { if(index(tolower($0),want)) uncertain=1 }
  END { emit(); if(fallback) printf "%s",all; else if(count) printf "projects:\n%s",selected }
' "$registry") || blocked 'Cannot scan the works registry.'
[ -n "$candidate" ] || exit 0
load_lib _lib-works-verdict.sh
config=$(works_config "$candidate" "$repo" 2>/dev/null) || blocked "Cannot read works_check for $repo."
[ "$(printf '%s' "$config" | jq -r .required)" = true ] || exit 0
kind=$(printf '%s' "$config" | jq -r .kind)
case "$kind" in
  native) printf 'NOTE: native UI not supported yet. Works verdict is not required.\n' >&2; exit 0 ;;
  web|desktop-webview) : ;;
  *) blocked "works_check for $repo needs kind web, desktop-webview or native." ;;
esac
forge=$(printf '%s' "$config" | jq -r .forge)
[ -n "$forge" ] || forge=$(tracker_review_kind "$repo")
[ "$forge" = gh ] && [ "$(_forge_from_command "$command")" = gh ] || blocked 'Works verdict lookup requires GitHub.'
load_lib _lib-read-config.sh
config_root=$(_config_repo_root)
[ -r "$config_root/.claude/project-config.defaults.json" ] || blocked 'Cannot read the works identity defaults.'
for config_path in "$config_root/.claude/project-config.defaults.json" "$config_root/.claude/project-config.json"; do
  [ -e "$config_path" ] || continue
  jq -e 'type == "object"' "$config_path" >/dev/null 2>&1 || blocked 'Cannot read the works identity configuration.'
done
mode=$(config_get '.review_identity.kind')
app=$(config_get '.review_identity.app_slug // empty')
[ "$mode" != github_app ] || [ -n "${app%\[bot\]}" ] || blocked 'review_identity.app_slug is required for works evidence.'
# Never ask the ambient working branch which PR to check.
pr=$(extract_pr_number "$command" text-only)
if [ -z "$pr" ]; then
  url=$(printf '%s' "$command" | grep -oE 'gh[[:space:]]+pr[[:space:]]+merge[[:space:]]+https?://[^/[:space:]]+/[^/[:space:]]+/[^/[:space:]]+/pull/[0-9]+' | head -1)
  url=${url##* }
  url_repo=$(printf '%s' "$url" | sed -nE 's#^https?://[^/]+/([^/]+/[^/]+)/pull/[0-9]+$#\1#p' | LC_ALL=C tr '[:upper:]' '[:lower:]')
  [ -n "$url_repo" ] && [ "$url_repo" = "$repo" ] || blocked 'Cannot resolve the merge PR number. Use a literal PR number and --repo.'
  pr=${url##*/}
fi
[[ "$pr" =~ ^[0-9]+$ ]] || blocked 'Cannot resolve the merge PR number.'
export APEXYARD_GH_CALL_TIMEOUT=10
head=$(resolve_pr_head "$pr" "$repo")
[[ "$head" =~ ^[0-9a-f]{40}$ ]] || blocked 'Cannot read the PR head for works evidence.'
query='query($owner:String!,$name:String!,$pr:Int!){viewer{login} repository(owner:$owner,name:$name){pullRequest(number:$pr){comments(last:100){pageInfo{hasPreviousPage} nodes{body author{login __typename} authorAssociation createdAt lastEditedAt url}} reviews(last:100){pageInfo{hasPreviousPage} nodes{body author{login __typename} authorAssociation createdAt submittedAt lastEditedAt url}}}}}'
json=$(apexyard_gh api graphql -f "query=$query" -f "owner=${repo%/*}" -f "name=${repo#*/}" -F "pr=$pr" 2>/dev/null) || blocked 'Cannot read works verdicts from GitHub.'
# Operator mode posts Rex reviews with the operator login (AgDR-0235).
rex=$(printf '%s' "$json" | jq -r '.data.viewer.login // empty' 2>/dev/null)
stamp=$(printf '%s' "$json" | works_latest_stamp "$head" "$mode" "$app" "$rex" 2>/dev/null) || blocked 'Cannot parse works verdicts from GitHub.'
status=$(printf '%s' "$stamp" | jq -r .status)
[ "$status" = WORKS ] || blocked "No WORKS verdict at head $head. Latest status: $status. Run /works-check $pr."
printf '%s' "$stamp" | jq -r '"EVIDENCE: WORKS at \(.sha) by \(.author) \(.url)"' >&2
