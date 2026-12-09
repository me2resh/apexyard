#!/bin/bash
# _lib-approval-window.sh: approval windows for unattended merges.
# me2resh/apexyard#2270, AgDR-0341.
#
# An approval window is one human approval that covers a batch of PRs for a
# fixed time under fixed conditions. The human selects the approve option in
# an AskUserQuestion menu. record-menu-approval.sh reads the harness answer
# payload and writes the window record. That hook is the only supported
# writer. block-forged-menu-approval.sh blocks model writes to the window
# directory. The guard is a text-match backstop (AgDR-0104, AgDR-0234).
#
# Nothing in this library reads an environment variable or a config key that
# can create, extend or widen a window. The config key
# merge.approval_window.repos is an opt-in only. A repo must be in the config
# AND in a human window. The excluded-path floor is code, not config.
#
# Question shapes (the whole string, one line):
#   Approve merge window for <owner>/<repo>[,<owner>/<repo>...]?
#   End merge window <window-id>?
#
# Owner decision, 9 Dec 2026: the human chooses the window length in the
# menu answer. The question carries no length, so the agent cannot choose,
# change or extend it. Accepted answers for the create question:
#   presets  1 h | 4 h | 8 h | 12 h
#   custom   <N>m | <N>h (also "<N> m", "<N> h") | until HH:MM (local time, today)
#   decline  Not yet | No | Cancel (writes nothing, no message)
# The hook computes an absolute expiry from that answer at write time.
# Zero, over 12 hours, a past "until" time or an unparseable value is refused.
#
# End label, exact: End merge window
#
# Record: <marker_home>/.claude/session/approval-windows/<id>.window
# Evidence: <marker_home>/.claude/session/approval-windows/<id>.evidence.jsonl
#
# Bash 3.2. Sourced. Not executed.

[ -n "${_LIB_APPROVAL_WINDOW_SOURCED:-}" ] && return 0
_LIB_APPROVAL_WINDOW_SOURCED=1

APPROVAL_WINDOW_MAX_SECONDS=43200
APPROVAL_WINDOW_MAX_REPOS=10
APPROVAL_WINDOW_VERSION=1
APPROVAL_WINDOW_CONDITIONS="window_valid,repo_opted_in,rex_at_head,ci_green,not_behind,not_release_or_sync,no_excluded_path,session_merge,merge_pinned_to_head,rex_posted_at_head,hakim_for_security,qa_pass_when_required"
APPROVAL_WINDOW_LABEL_END="End merge window"

# Owner decision, 9 Dec 2026 (AgDR-0341 "Forge evidence"): a window merge
# also needs
#   merge_pinned_to_head   the gh merge command carries
#                          --match-head-commit <the checked head SHA>
#   rex_posted_at_head     Rex's posted review on the forge at the head, with
#                          an **APPROVED** verdict, in addition to the marker
#   hakim_for_security     Hakim's posted **APPROVED** review at the head when
#                          the diff touches a Security Auditor trigger path
#                          (_lib-security-paths.sh)
#   qa_pass_when_required  a pre-merge QA PASS stamp at the head when the
#                          repo's works_check is required: true
_AW_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"

if ! command -v apexyard_gh >/dev/null 2>&1; then
  _aw_timeout_lib="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_lib-gh-timeout.sh"
  if [ -r "$_aw_timeout_lib" ]; then
    # shellcheck source=/dev/null
    . "$_aw_timeout_lib"
  fi
  unset _aw_timeout_lib
fi
if ! command -v apexyard_gh >/dev/null 2>&1; then
  apexyard_gh() { gh "$@"; }
fi

# approval_window_dir <marker_home>
approval_window_dir() {
  printf '%s/.claude/session/approval-windows' "${1:-.}"
}

# approval_window_epoch <iso-utc>
# Print epoch seconds for YYYY-MM-DDTHH:MM:SSZ. Return 1 for any other shape.
approval_window_epoch() {
  local ts="$1" epoch
  case "$ts" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) ;;
    *) return 1 ;;
  esac
  if epoch=$(date -u -d "$ts" +%s 2>/dev/null); then
    case "$epoch" in
      ''|*[!0-9]*) ;;
      *) printf '%s\n' "$epoch"; return 0 ;;
    esac
  fi
  if epoch=$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$ts" +%s 2>/dev/null); then
    case "$epoch" in
      ''|*[!0-9]*) return 1 ;;
      *) printf '%s\n' "$epoch"; return 0 ;;
    esac
  fi
  return 1
}

# approval_window_iso <epoch>
approval_window_iso() {
  date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null ||
    date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null
}

_aw_now() { date -u +%s; }

_aw_repo_ok() {
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
}

_aw_lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# _aw_repo_list_ok <comma-list>
# Return 0 when the list has 1 to 10 valid, unique owner/repo values.
_aw_repo_list_ok() {
  local list="$1" one n=0 seen="|" low
  [ -n "$list" ] || return 1
  case "$list" in *,,*|,*|*,) return 1 ;; esac
  local IFS=,
  for one in $list; do
    _aw_repo_ok "$one" || return 1
    low=$(_aw_lower "$one")
    case "$seen" in *"|$low|"*) return 1 ;; esac
    seen="$seen$low|"
    n=$((n + 1))
  done
  [ "$n" -ge 1 ] && [ "$n" -le "$APPROVAL_WINDOW_MAX_REPOS" ]
}

# approval_window_parse_question <question>
# On success print one line: "create|<repos>" or "end|<id>".
approval_window_parse_question() {
  local q="$1" parsed
  [ -n "$q" ] || return 1
  case "$q" in *$'\n'*|*$'\r'*) return 1 ;; esac
  parsed=$(printf '%s\n' "$q" | sed -nE \
    's/^Approve merge window for ([A-Za-z0-9_.,\/-]+)\?$/create|\1/p')
  if [ -n "$parsed" ]; then
    _aw_repo_list_ok "${parsed#create|}" || return 1
    printf '%s\n' "$parsed"
    return 0
  fi
  parsed=$(printf '%s\n' "$q" | sed -nE \
    's/^End merge window ([0-9]{8}T[0-9]{6}Z-[0-9a-f]{6})\?$/end|\1/p')
  [ -n "$parsed" ] || return 1
  printf '%s\n' "$parsed"
}

# approval_window_label end
approval_window_label() {
  case "$1" in
    end) printf '%s' "$APPROVAL_WINDOW_LABEL_END" ;;
    *) return 1 ;;
  esac
}

# approval_window_is_decline <answer>
# rc 0 for an answer that declines without a message.
approval_window_is_decline() {
  local a
  a=$(_aw_lower "$1")
  case "$a" in
    "not yet"|no|cancel) return 0 ;;
    *) return 1 ;;
  esac
}

# _aw_local_epoch <YYYY-MM-DD HH:MM>
_aw_local_epoch() {
  local v="$1" e
  if e=$(date -d "$v" +%s 2>/dev/null); then
    case "$e" in ''|*[!0-9]*) ;; *) printf '%s\n' "$e"; return 0 ;; esac
  fi
  if e=$(date -j -f '%Y-%m-%d %H:%M' "$v" +%s 2>/dev/null); then
    case "$e" in ''|*[!0-9]*) return 1 ;; *) printf '%s\n' "$e"; return 0 ;; esac
  fi
  return 1
}

# approval_window_answer_expiry <answer> <now-epoch>
# Turn the human's menu answer into an absolute expiry epoch.
# rc 0: print the epoch.
# rc 1: unparseable value. rc 2: zero. rc 3: over 12 hours.
# rc 4: an "until" time that is already past.
approval_window_answer_expiry() {
  local a="$1" now="$2" n unit secs hh mm day target
  a=$(printf '%s' "$a" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
  case "$now" in ''|*[!0-9]*) return 1 ;; esac
  if [[ "$a" =~ ^([0-9]{1,5})[[:space:]]?([mMhH])$ ]]; then
    n=$((10#${BASH_REMATCH[1]}))
    unit=$(_aw_lower "${BASH_REMATCH[2]}")
    if [ "$unit" = h ]; then secs=$((n * 3600)); else secs=$((n * 60)); fi
    [ "$secs" -gt 0 ] || return 2
    [ "$secs" -le "$APPROVAL_WINDOW_MAX_SECONDS" ] || return 3
    printf '%s\n' "$((now + secs))"
    return 0
  fi
  if [[ "$a" =~ ^[uU][nN][tT][iI][lL][[:space:]]+([0-9]{1,2}):([0-9]{2})$ ]]; then
    hh=$((10#${BASH_REMATCH[1]}))
    mm=$((10#${BASH_REMATCH[2]}))
    [ "$hh" -le 23 ] && [ "$mm" -le 59 ] || return 1
    day=$(date -d "@$now" +%Y-%m-%d 2>/dev/null || date -r "$now" +%Y-%m-%d 2>/dev/null) || return 1
    target=$(_aw_local_epoch "$(printf '%s %02d:%02d' "$day" "$hh" "$mm")") || return 1
    [ "$target" -gt "$now" ] || return 4
    [ $((target - now)) -le "$APPROVAL_WINDOW_MAX_SECONDS" ] || return 3
    printf '%s\n' "$target"
    return 0
  fi
  return 1
}

# approval_window_refusal_text <rc> <answer>
approval_window_refusal_text() {
  case "$1" in
    2) printf 'Approval window not recorded: the length "%s" is zero.' "$2" ;;
    3) printf 'Approval window not recorded: the length "%s" is more than 12 hours.' "$2" ;;
    4) printf 'Approval window not recorded: the time in "%s" is already past.' "$2" ;;
    *) printf 'Approval window not recorded: "%s" is not a valid length. Use 1 h, 4 h, 8 h, 12 h, <N>m, <N>h or until HH:MM.' "$2" ;;
  esac
}

_aw_field() {
  local file="$1" key="$2" line
  line=$(grep -E "^${key}=" "$file" 2>/dev/null | head -1) || true
  line=${line#"${key}="}
  case "$line" in
    \"*\") line=${line#\"}; line=${line%\"} ;;
  esac
  printf '%s' "$line"
}

_aw_random_hex() {
  od -An -N3 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n'
}

# approval_window_create <dir> <repos> <answer>
# Called only by record-menu-approval.sh with the human's menu answer.
# Print the window id. On refusal print the reason and return non-zero.
approval_window_create() {
  local dir="$1" repos="$2" answer="$3" now exp rc
  now=$(_aw_now)
  exp=$(approval_window_answer_expiry "$answer" "$now")
  rc=$?
  if [ "$rc" != 0 ]; then
    approval_window_refusal_text "$rc" "$answer"
    return "$rc"
  fi
  approval_window_write_record "$dir" "$repos" "$exp" "$now" ||
    { printf 'Approval window not recorded: the record write failed.'; return 1; }
}

# approval_window_write_record <dir> <repos> <expiry-epoch> <now-epoch>
# Print the window id. Return 1 when a rule fails.
approval_window_write_record() {
  local dir="$1" repos="$2" exp="$3" now="$4" expires id rnd created path tmp
  [ -n "$dir" ] || return 1
  _aw_repo_list_ok "$repos" || return 1
  case "$exp$now" in ''|*[!0-9]*) return 1 ;; esac
  [ "$exp" -gt "$now" ] || return 1
  [ $((exp - now)) -le "$APPROVAL_WINDOW_MAX_SECONDS" ] || return 1
  expires=$(approval_window_iso "$exp") || return 1
  created=$(approval_window_iso "$now") || return 1
  rnd=$(_aw_random_hex)
  printf '%s' "$rnd" | grep -Eq '^[0-9a-f]{6}$' || return 1
  id="$(printf '%s' "$created" | tr -d ':-')-${rnd}"
  printf '%s' "$id" | grep -Eq '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$' || return 1
  mkdir -p "$dir" || return 1
  path="$dir/$id.window"
  [ ! -e "$path" ] || return 1
  tmp="$dir/.$id.tmp.$$"
  {
    printf 'window_id=%s\n' "$id"
    printf 'repos=%s\n' "$repos"
    printf 'expires_at=%s\n' "$expires"
    printf 'created_at=%s\n' "$created"
    printf 'approved_by=user\n'
    printf 'approval_channel=menu\n'
    printf 'record_version=%s\n' "$APPROVAL_WINDOW_VERSION"
    printf 'conditions=%s\n' "$APPROVAL_WINDOW_CONDITIONS"
  } > "$tmp" || { rm -f "$tmp"; return 1; }
  mv "$tmp" "$path" || { rm -f "$tmp"; return 1; }
  printf '%s\n' "$id"
}

# approval_window_status <file> [now]
# Print one of: active, expired, revoked, invalid. Always return 0.
# A valid record has exactly the known keys, each once, and these rules:
# window_id matches the file name; repos is a valid list; created_at is not in
# the future; expires_at is after created_at and at most 12 hours later;
# approved_by=user; approval_channel=menu; record_version=1; conditions is the
# fixed list. revoked_at is optional and must be a valid time.
approval_window_status() {
  local file="$1" now="${2:-}" key keys base id repos exp created by ch ver cond rev ce ee re
  [ -n "$now" ] || now=$(_aw_now)
  if [ -z "$file" ] || [ -L "$file" ] || [ ! -f "$file" ] || [ ! -r "$file" ]; then
    echo invalid; return 0
  fi
  keys=$(sed -nE 's/^([a-z_]+)=.*/\1/p' "$file" 2>/dev/null)
  if [ "$(grep -c '' "$file" 2>/dev/null)" != "$(printf '%s\n' "$keys" | grep -c .)" ]; then
    echo invalid; return 0
  fi
  for key in $keys; do
    case "$key" in
      window_id|repos|expires_at|created_at|approved_by|approval_channel|record_version|conditions|revoked_at) ;;
      *) echo invalid; return 0 ;;
    esac
    if [ "$(grep -c "^${key}=" "$file")" != 1 ]; then
      echo invalid; return 0
    fi
  done
  base=$(basename "$file" .window)
  id=$(_aw_field "$file" window_id)
  repos=$(_aw_field "$file" repos)
  exp=$(_aw_field "$file" expires_at)
  created=$(_aw_field "$file" created_at)
  by=$(_aw_field "$file" approved_by)
  ch=$(_aw_field "$file" approval_channel)
  ver=$(_aw_field "$file" record_version)
  cond=$(_aw_field "$file" conditions)
  rev=$(_aw_field "$file" revoked_at)
  if [ "$id" != "$base" ] || ! printf '%s' "$id" | grep -Eq '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$' ||
     ! _aw_repo_list_ok "$repos" || [ "$by" != user ] || [ "$ch" != menu ] ||
     [ "$ver" != "$APPROVAL_WINDOW_VERSION" ] || [ "$cond" != "$APPROVAL_WINDOW_CONDITIONS" ]; then
    echo invalid; return 0
  fi
  ce=$(approval_window_epoch "$created") || { echo invalid; return 0; }
  ee=$(approval_window_epoch "$exp") || { echo invalid; return 0; }
  if [ "$ee" -le "$ce" ] || [ $((ee - ce)) -gt "$APPROVAL_WINDOW_MAX_SECONDS" ] ||
     [ "$ce" -gt $((now + 60)) ]; then
    echo invalid; return 0
  fi
  if [ "$(printf '%s' "$created" | tr -d ':-')" != "${id%-*}" ]; then
    echo invalid; return 0
  fi
  if grep -q '^revoked_at=' "$file"; then
    re=$(approval_window_epoch "$rev") || { echo invalid; return 0; }
    [ "$re" -ge "$ce" ] || { echo invalid; return 0; }
    echo revoked; return 0
  fi
  if [ "$now" -ge "$ee" ]; then
    echo expired; return 0
  fi
  echo active
}

# approval_window_covers <file> <owner/repo>
approval_window_covers() {
  local file="$1" want one IFS=,
  want=$(_aw_lower "$2")
  for one in $(_aw_field "$file" repos); do
    [ "$(_aw_lower "$one")" = "$want" ] && return 0
  done
  return 1
}

# approval_window_revoke_record <dir> <id>
# Called only by record-menu-approval.sh after the human selected the end
# option. Add revoked_at to an active window. Return 1 otherwise.
approval_window_revoke_record() {
  local dir="$1" id="$2" path tmp st
  printf '%s' "$id" | grep -Eq '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$' || return 1
  path="$dir/$id.window"
  st=$(approval_window_status "$path")
  [ "$st" = active ] || return 1
  tmp="$dir/.$id.tmp.$$"
  { cat "$path"; printf 'revoked_at=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"; } > "$tmp" || { rm -f "$tmp"; return 1; }
  mv "$tmp" "$path" || { rm -f "$tmp"; return 1; }
}

# approval_window_find <marker_home> <owner/repo>
# rc 0: print the id of an active window that covers the repo.
# rc 1: no active window covers the repo. Print "expired <id>" or
#       "revoked <id>" when an ended window covers it.
# rc 2: a window record is invalid or unreadable. Print the file name.
approval_window_find() {
  local home="$1" repo="$2" dir f st now found="" ended=""
  dir=$(approval_window_dir "$home")
  [ -d "$dir" ] || return 1
  if [ -L "$dir" ] || [ ! -r "$dir" ]; then
    printf '%s\n' "$dir"; return 2
  fi
  now=$(_aw_now)
  for f in "$dir"/*.window; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    st=$(approval_window_status "$f" "$now")
    case "$st" in
      invalid) printf '%s\n' "$(basename "$f")"; return 2 ;;
    esac
    approval_window_covers "$f" "$repo" || continue
    case "$st" in
      active) [ -n "$found" ] || found=$(basename "$f" .window) ;;
      *) ended="$st $(basename "$f" .window)" ;;
    esac
  done
  if [ -n "$found" ]; then
    printf '%s\n' "$found"; return 0
  fi
  [ -n "$ended" ] && printf '%s\n' "$ended"
  return 1
}

# approval_window_excluded_path <path>
# The default floor. No window and no config can remove an entry.
# 9 Dec 2026: agent instruction files (CLAUDE.md, AGENTS.md), MCP server
# config (.mcp.json), CI helper scripts (.github/scripts/), files in a
# secrets/ folder at any depth, and CI files of other forges (GitLab,
# CircleCI, Azure Pipelines, Bitbucket, Jenkins, Dependabot) joined it.
approval_window_excluded_path() {
  local p="$1" b
  [ -n "$p" ] || return 0
  p=${p#./}
  b=${p##*/}
  local was=0 rc=1
  shopt -q nocasematch && was=1
  shopt -s nocasematch
  case "/$p" in
    */.claude/hooks/*|*/.claude/settings*|*/.claude/rules/*|*/.claude/agents/*|\
    */.claude/skills/*|*/.claude/commands/*|*/.claude/project-config*|*/roles/*|\
    */.github/workflows/*|*/.github/actions/*|*/.github/CODEOWNERS|*/CODEOWNERS|\
    */.githooks/*|*/.husky/*|*/.gitattributes|*/.gitmodules|\
    */CLAUDE.md|*/AGENTS.md|*/.mcp.json|*/.github/scripts/*|*/.github/dependabot.y*ml|\
    */.gitlab-ci.yml|*/.gitlab/*|*/.circleci/*|*/azure-pipelines*.y*ml|*/bitbucket-pipelines.y*ml|\
    */secrets/*|\
    */infra/*|*/infrastructure/*|*/terraform/*|*/terragrunt/*|*/.terraform*|\
    */deploy/*|*/deployment/*|*/deployments/*|*/k8s/*|*/kubernetes/*|*/helm/*|*/charts/*|\
    */apexyard.projects.yaml|*/onboarding.yaml)
      rc=0 ;;
  esac
  if [ "$rc" = 1 ]; then
    case "$b" in
      *.tf|*.tfvars|*.tfstate|*.tf.json|*.hcl|terramate*|\
      Dockerfile*|*.dockerfile|docker-compose*|Jenkinsfile*|compose.y*ml|compose.*.y*ml|\
      netlify.toml|vercel.json|fly.toml|render.yaml|app.yaml|serverless.y*ml|Procfile|\
      cdk.json|samconfig.toml|template.y*ml|\
      .env|.env.*|*.env|*.pem|*.key|*.p12|*.pfx|*.jks|*.keystore|id_rsa*|id_ed25519*|id_ecdsa*|\
      *credential*|*secret*|.npmrc|.pypirc|.netrc|.htpasswd|*.kubeconfig|kubeconfig*)
        rc=0 ;;
    esac
  fi
  [ "$was" = 1 ] || shopt -u nocasematch
  return "$rc"
}

# approval_window_opted_in <owner/repo>
# rc 0 when merge.approval_window.repos lists the repo. rc 2 when the config
# reader is missing. rc 1 otherwise.
approval_window_opted_in() {
  local want one list
  command -v config_get >/dev/null 2>&1 || return 2
  want=$(_aw_lower "$1")
  list=$(config_get '.merge.approval_window.repos // [] | if type == "array" then .[] | select(type == "string") else empty end')
  while IFS= read -r one; do
    [ -n "$one" ] || continue
    [ "$(_aw_lower "$one")" = "$want" ] && return 0
  done <<EOF
$list
EOF
  return 1
}

# approval_window_release_class <head_ref> <title>
# rc 0 for a release, promotion or sync PR.
approval_window_release_class() {
  local branch="$1" title="$2" sync_pattern
  sync_pattern='^chore(\([^)]*\))?: sync ops fork with upstream'
  [[ "$branch" =~ ^(release|releases|sync|hotfix)/ ]] && return 0
  [[ "$branch" =~ ^(main|master|dev|develop|staging|production)$ ]] && return 0
  [[ "$branch" =~ ^chore/(#[^/]+-)?sync-upstream-(apexyard|dev)$ ]] && return 0
  [[ "$title" =~ ^(release|sync)\( ]] && return 0
  [[ "$title" =~ ^(release|sync): ]] && return 0
  [[ "$title" =~ $sync_pattern ]] && return 0
  return 1
}

# _aw_checks_green <checks-output>
# rc 0 when every row is pass or skipping and one row at least is pass.
# The state is the second tab-separated field of the non-TTY gh output, so a
# check name or description that contains "fail" does not change the state.
_aw_checks_green() {
  local text="$1" line state rest saw_pass=0
  [ -n "$text" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "${line//[[:space:]]/}" ] || continue
    state=""
    case "$line" in
      *$'\t'*) IFS=$'\t' read -r _ state rest <<EOF
$line
EOF
        ;;
    esac
    case "$state" in
      pass) saw_pass=1 ;;
      skipping) ;;
      *) return 1 ;;
    esac
  done <<EOF
$text
EOF
  [ "$saw_pass" = 1 ]
}

# approval_window_merge_pin <command> <head-sha>
# rc 0 when the command carries --match-head-commit with the exact checked
# head SHA, and no other value. rc 1 otherwise. gh then refuses the merge when
# a push moves the head between this check and the merge. A shell variable is
# not a pin: the gate cannot see its value.
approval_window_merge_pin() {
  local cmd="$1" head="$2" vals v n=0
  printf '%s' "$head" | grep -Eq '^[0-9a-f]{40}$' || return 1
  vals=$(printf '%s\n' "$cmd" | grep -oE -- "--match-head-commit(=|[[:space:]]+)[\"']?[^[:space:]\"';&|)]*[\"']?" |
    sed -E "s/^--match-head-commit(=|[[:space:]]+)//; s/[\"']//g")
  while IFS= read -r v; do
    [ -n "$v" ] || continue
    [ "$v" = "$head" ] || return 1
    n=$((n + 1))
  done <<EOF
$vals
EOF
  # A flag with no readable value (for example a variable) is not a pin.
  [ "$n" -ge 1 ] || return 1
  [ "$(printf '%s\n' "$cmd" | grep -oE -- '--match-head-commit' | grep -c .)" = "$n" ]
}

# approval_window_security_hit <path>
# rc 0 when the path is a Security Auditor trigger path. The list is
# _lib-security-paths.sh (from .claude/rules/role-triggers.md). The match is
# case-insensitive here, so a case change cannot skip Hakim.
# rc 2 when the list cannot be loaded.
approval_window_security_hit() {
  if ! command -v security_trigger_path >/dev/null 2>&1; then
    [ -r "$_AW_LIB_DIR/_lib-security-paths.sh" ] || return 2
    # shellcheck source=/dev/null
    . "$_AW_LIB_DIR/_lib-security-paths.sh" || return 2
    command -v security_trigger_path >/dev/null 2>&1 || return 2
  fi
  security_trigger_path "$(_aw_lower "$1")" >/dev/null
}

# approval_window_qa_required <owner/repo>
# Read works_check the way /code-review step 8 and require-works-verdict.sh
# do: portfolio_registry, then works_config.
# rc 0: required: true. rc 1: not required (no registry file, no works_check
# text in it, or no required: true). rc 2: unreadable. The caller holds.
approval_window_qa_required() {
  local repo registry scan config
  repo=$(_aw_lower "$1")
  if ! command -v portfolio_registry >/dev/null 2>&1; then
    [ -r "$_AW_LIB_DIR/_lib-portfolio-paths.sh" ] || return 2
    # shellcheck source=/dev/null
    . "$_AW_LIB_DIR/_lib-portfolio-paths.sh" || return 2
    command -v portfolio_registry >/dev/null 2>&1 || return 2
  fi
  registry=$(portfolio_registry) || return 2
  [ -n "$registry" ] || return 2
  # Same rule as require-works-verdict.sh: no registry file, no works check.
  [ -e "$registry" ] || return 1
  [ -f "$registry" ] && [ -r "$registry" ] || return 2
  scan=$(sed -e 's/^[[:space:]]*#.*//' -e 's/[[:space:]]#.*//' "$registry") || return 2
  case "$scan" in *works_check*) : ;; *) return 1 ;; esac
  if ! command -v works_config >/dev/null 2>&1; then
    [ -r "$_AW_LIB_DIR/_lib-works-verdict.sh" ] || return 2
    # shellcheck source=/dev/null
    . "$_AW_LIB_DIR/_lib-works-verdict.sh" || return 2
    command -v works_config >/dev/null 2>&1 || return 2
  fi
  config=$(works_config "$(cat "$registry")" "$repo" 2>/dev/null) || return 2
  case "$(printf '%s' "$config" | jq -r '.required' 2>/dev/null)" in
    true) return 0 ;;
    false) return 1 ;;
    *) return 2 ;;
  esac
}

# approval_window_forge_read <owner/repo> <pr>
# One GraphQL read: the viewer login, the PR head, the last 100 reviews and
# the last 100 comments. Print the JSON. rc 1 on a failed or invalid read.
approval_window_forge_read() {
  local repo="$1" pr="$2" query json
  # shellcheck disable=SC2016 # GraphQL variables, not shell expansions.
  query='query($owner:String!,$name:String!,$pr:Int!){viewer{login} repository(owner:$owner,name:$name){pullRequest(number:$pr){headRefOid comments(last:100){pageInfo{hasPreviousPage} nodes{body author{login __typename} authorAssociation createdAt lastEditedAt url}} reviews(last:100){pageInfo{hasPreviousPage} nodes{body state author{login __typename} authorAssociation createdAt submittedAt lastEditedAt url commit{oid}}}}}}'
  json=$(apexyard_gh api graphql -f "query=$query" -f "owner=${repo%/*}" -f "name=${repo#*/}" -F "pr=$pr" 2>/dev/null) || return 1
  printf '%s' "$json" | jq -e '
      .errors == null and (.data.viewer.login | type == "string") and
      (.data.repository.pullRequest.headRefOid | type == "string") and
      (.data.repository.pullRequest.reviews.nodes | type == "array") and
      (.data.repository.pullRequest.comments.nodes | type == "array") and
      (.data.repository.pullRequest.reviews.pageInfo.hasPreviousPage | type == "boolean") and
      (.data.repository.pullRequest.comments.pageInfo.hasPreviousPage | type == "boolean")' >/dev/null 2>&1 || return 1
  printf '%s' "$json"
}

# approval_window_review_verdict <forge-json> <rex|hakim> <head> <pr> <mode> <app>
# Read the latest unedited review at <head> that the reviewer identity posted
# with the reviewer's body header and footer. Print APPROVED, NOT_APPROVED or
# NONE. The verdict lives in the body (AgDR-0075): GitHub refuses an APPROVE
# state on the operator's own PR, so a COMMENTED review with **APPROVED** in
# its Verdict block counts. A CHANGES_REQUESTED state never counts.
# Identity: review_identity.kind github_app needs the app bot. Otherwise the
# operator login (the GraphQL viewer) posts both Rex and Hakim (AgDR-0235).
approval_window_review_verdict() {
  local json="$1" who="$2" head="$3" pr="$4" mode="$5" app="${6%\[bot\]}" heading footer
  case "$who" in
    rex) heading="## Code Review: PR #$pr"; footer='Reviewed by Rex \(Code Reviewer Agent\)' ;;
    hakim) heading="## Security Review: PR #$pr"; footer='Reviewed by Hakim \(Security Auditor\)' ;;
    *) return 1 ;;
  esac
  printf '%s' "$json" | jq -r --arg head "$head" --arg mode "$mode" --arg app "$app" \
      --arg heading "$heading" --arg footer "$footer" '
    def verdict_block:
      . as $l
      | ([range(0; length) | select($l[.] | test("^### Verdict(\\s|$)"))] | first) as $i
      | if $i == null then [] else
          $l[($i + 1):] as $rest
          | ([range(0; $rest | length) | select($rest[.] | test("^### |^---\\s*$"))] | first // ($rest | length)) as $e
          | $rest[0:$e]
        end;
    .data.viewer.login as $viewer
    | [.data.repository.pullRequest.reviews.nodes[]
       | select(.lastEditedAt == null and .author != null and .author.login != null)
       | select(if $mode == "github_app" then
           (.author.__typename == "Bot" and .author.login == $app)
         else .author.login == $viewer end)
       | select((.commit.oid // "") == $head)
       | select(.state == "COMMENTED" or .state == "APPROVED" or .state == "CHANGES_REQUESTED")
       | (.body // "" | gsub("\r"; "") | split("\n")) as $l
       | select(any($l[]; . == $heading))
       | select(any($l[]; test($footer)))
       | ($l | verdict_block) as $v
       | {time: .submittedAt,
          ok: (.state != "CHANGES_REQUESTED"
               and any($l[]; test("Reviewed commit: `" + $head + "`"))
               and any($v[]; test("^\\*\\*APPROVED\\*\\*\\s*$"))
               and (any($v[]; test("CHANGES REQUESTED")) | not))}]
    | sort_by(.time) | last
    | if . == null then "NONE" elif .ok then "APPROVED" else "NOT_APPROVED" end' 2>/dev/null
}

# approval_window_qa_stamp <forge-json> <head> <mode> <app>
# The /code-review step 8 rules: a "## Pre-merge QA (Salim)" comment or review,
# unedited, with one stamp line
#   <!-- apexyard-pre-merge-qa: sha=<full head sha> status=PASS -->
# The author is OWNER, MEMBER or COLLABORATOR, or the Rex account (the app bot
# in github_app mode, else the operator login). The latest stamp at <head>
# decides. Print PASS, FAIL, INCOMPLETE or NONE.
approval_window_qa_stamp() {
  local json="$1" head="$2" mode="$3" app="${4%\[bot\]}"
  printf '%s' "$json" | jq -r --arg head "$head" --arg mode "$mode" --arg app "$app" '
    .data.viewer.login as $viewer
    | .data.repository.pullRequest as $pr
    | [($pr.comments, $pr.reviews) | select(.pageInfo.hasPreviousPage)
        | if (.nodes | length) == 0 then error("empty truncated list")
          else [.nodes[].createdAt] | min end] as $cuts
    | [($pr.comments.nodes[] | . + {time: .createdAt}),
       ($pr.reviews.nodes[] | . + {time: .submittedAt})
       | select(.lastEditedAt == null and .author != null and .author.login != null)
       | select((.authorAssociation as $a | (["OWNER","MEMBER","COLLABORATOR"] | index($a)) != null)
           or (if $mode == "github_app" then
                 (.author.__typename == "Bot" and .author.login == $app)
               else .author.login == $viewer end))
       | select(.time != null and (.time as $t | all($cuts[]; $t >= .)))
       | . as $item | (.body // "" | gsub("\r"; "") | split("\n")) as $lines
       | select($lines[0] == "## Pre-merge QA (Salim)")
       | select(([$lines[] | scan("<!-- apexyard-pre-merge-qa:")] | length) == 1)
       | $lines[]
       | capture("^<!-- apexyard-pre-merge-qa: sha=(?<sha>[0-9a-f]{40}) status=(?<status>PASS|FAIL|INCOMPLETE) -->$")
       | select(.sha == $head)
       | . + {time: $item.time}]
    | sort_by(.time) | last
    | if . == null then "NONE" else .status end' 2>/dev/null
}

# approval_window_evidence <marker_home> <id> <repo> <pr> <sha> <decision> <reason> <checks-json>
approval_window_evidence() {
  local home="$1" id="$2" repo="$3" pr="$4" sha="$5" decision="$6" reason="$7" checks="${8:-}" dir line
  [ -n "$checks" ] || checks='{}'
  dir=$(approval_window_dir "$home")
  [ -d "$dir" ] && [ ! -L "$dir" ] || return 1
  printf '%s' "$id" | grep -Eq '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$' || return 1
  line=$(jq -cn --arg id "$id" --arg repo "$repo" --arg pr "$pr" --arg sha "$sha" \
    --arg decision "$decision" --arg reason "$reason" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson checks "$checks" \
    '{window_id:$id,repo:$repo,pr:($pr|tonumber),sha:$sha,decision:$decision,reason:$reason,at:$at,checks:$checks}') || return 1
  [ ! -L "$dir/$id.evidence.jsonl" ] || return 1
  printf '%s\n' "$line" >> "$dir/$id.evidence.jsonl"
}

# approval_window_gate <marker_home> <repo> <pr> <current_sha> <rex_sha> <command>
# Called by block-unreviewed-merge.sh when no per-PR human marker exists.
# rc 0: allow. The evidence record is written.
# rc 1: no active window covers this repo. The caller keeps its own block.
# rc 2: blocked. The reason is on stderr. A held record is written when an
#       active window covers the repo.
approval_window_gate() {
  local home="$1" repo="$2" pr="$3" cur="$4" rex="$5" cmd="$6"
  local id rc pr_json files_json checks_out checks_rc behind reason="" n_files got_files
  local head_sha head_ref base_ref title state changed bad sec_hit sec_rc
  local forge_json id_mode id_app verdict qa_rc qa_status
  local c_opt=false c_rex=false c_ci=false c_behind=false c_rel=false c_path=false c_cmd=false
  local c_pin=false c_rex_posted=false c_hakim=false c_qa=false

  if [ -z "$repo" ] || ! _aw_repo_ok "$repo"; then
    # Without an explicit owner/repo the window cannot match a repo.
    return 1
  fi
  id=$(approval_window_find "$home" "$repo")
  rc=$?
  if [ "$rc" = 2 ]; then
    printf 'BLOCKED: approval window record is invalid or unreadable: %s. No window merge is allowed until the owner removes or replaces it. Until then, each PR needs /approve-merge <pr>.\n' "$id" >&2
    return 2
  fi
  if [ "$rc" != 0 ]; then
    case "$id" in
      expired*|revoked*)
        printf 'NOTE: approval window %s for %s is %s. Run /approve-window report %s for the merged and held PRs.\n' \
          "${id#* }" "$repo" "${id%% *}" "${id#* }" >&2 ;;
    esac
    return 1
  fi

  _aw_checks_json() {
    jq -cn --argjson opt "$c_opt" --argjson cmd "$c_cmd" --argjson rex "$c_rex" \
      --argjson rel "$c_rel" --argjson path "$c_path" --argjson behind "$c_behind" --argjson ci "$c_ci" \
      --argjson pin "$c_pin" --argjson posted "$c_rex_posted" --argjson hakim "$c_hakim" --argjson qa "$c_qa" \
      '{window_valid:true,repo_opted_in:$opt,session_merge:$cmd,merge_pinned_to_head:$pin,rex_at_head:$rex,not_release_or_sync:$rel,no_excluded_path:$path,not_behind:$behind,ci_green:$ci,rex_posted_at_head:$posted,hakim_for_security:$hakim,qa_pass_when_required:$qa}'
  }
  _aw_hold() {
    reason="$1"
    printf 'BLOCKED: approval window %s does not cover PR #%s in %s: %s.\nThe PR needs a per-PR human approval (/approve-merge %s) or a fix for that condition.\n' \
      "$id" "$pr" "$repo" "$reason" "$pr" >&2
    if ! approval_window_evidence "$home" "$id" "$repo" "$pr" "${cur:-unknown}" held "$reason" "$(_aw_checks_json)"; then
      echo "WARN: approval window could not write the held record." >&2
    fi
    return 2
  }

  approval_window_opted_in "$repo"
  case $? in
    0) c_opt=true ;;
    2) _aw_hold "the config reader is missing"; return 2 ;;
    *) _aw_hold "the repo has not opted in (merge.approval_window.repos)"; return 2 ;;
  esac

  if printf '%s' "$cmd" | grep -qE '(^|[[:space:]])--(auto|admin)([[:space:]=]|$)'; then
    _aw_hold "the merge command uses --auto or --admin; a window merge is the session's own merge"; return 2
  fi
  if printf '%s' "$cmd" | grep -qE '(^|[^A-Za-z0-9_])(glab|tracker_pr_merge)([^A-Za-z0-9_]|$)'; then
    _aw_hold "a window merge supports gh merge commands only"; return 2
  fi
  c_cmd=true

  if ! printf '%s' "$cur" | grep -Eq '^[0-9a-f]{40}$'; then
    _aw_hold "the PR head SHA is unknown"; return 2
  fi
  # Pin the merge to the checked head. gh pr merge --match-head-commit makes
  # the forge refuse the merge when a push lands after this check.
  if ! approval_window_merge_pin "$cmd" "$cur"; then
    _aw_hold "the merge command is not pinned to the checked head; add --match-head-commit $cur"; return 2
  fi
  c_pin=true
  if [ "$rex" != "$cur" ]; then
    _aw_hold "Rex approved ${rex:0:7}, but HEAD is ${cur:0:7}"; return 2
  fi

  pr_json=$(apexyard_gh api "repos/${repo}/pulls/${pr}" 2>/dev/null) || { _aw_hold "the PR read failed"; return 2; }
  if ! printf '%s' "$pr_json" | jq -e '
      type == "object" and (.state | type == "string") and
      (.head.sha | type == "string") and (.head.ref | type == "string") and
      (.base.ref | type == "string") and (.title | type == "string") and
      (.changed_files | type == "number")' >/dev/null 2>&1; then
    _aw_hold "the PR read returned an invalid response"; return 2
  fi
  state=$(printf '%s' "$pr_json" | jq -r '.state')
  head_sha=$(printf '%s' "$pr_json" | jq -r '.head.sha')
  head_ref=$(printf '%s' "$pr_json" | jq -r '.head.ref')
  base_ref=$(printf '%s' "$pr_json" | jq -r '.base.ref')
  title=$(printf '%s' "$pr_json" | jq -r '.title')
  changed=$(printf '%s' "$pr_json" | jq -r '.changed_files')
  if [ "$state" != open ]; then
    _aw_hold "the PR is not open"; return 2
  fi
  if [ "$head_sha" != "$cur" ]; then
    _aw_hold "the PR head changed during the check"; return 2
  fi
  c_rex=true

  if approval_window_release_class "$head_ref" "$title"; then
    _aw_hold "the PR is a release or sync PR"; return 2
  fi
  c_rel=true

  case "$changed" in ''|*[!0-9]*) _aw_hold "the changed-file count is invalid"; return 2 ;; esac
  if [ "$changed" -lt 1 ] || [ "$changed" -ge 3000 ]; then
    _aw_hold "the changed-file count ($changed) cannot be checked"; return 2
  fi
  files_json=$(apexyard_gh api --paginate "repos/${repo}/pulls/${pr}/files?per_page=100" 2>/dev/null) ||
    { _aw_hold "the changed-file read failed"; return 2; }
  files_json=$(printf '%s' "$files_json" | jq -cs '
      if all(.[]; type == "array") then add // [] else error("bad") end |
      if all(.[]; type == "object" and (.filename | type == "string")) then . else error("bad") end' 2>/dev/null) ||
    { _aw_hold "the changed-file read returned an invalid response"; return 2; }
  got_files=$(printf '%s' "$files_json" | jq 'length')
  if [ "$got_files" != "$changed" ]; then
    _aw_hold "the changed-file list is incomplete ($got_files of $changed)"; return 2
  fi
  bad=""
  sec_hit=""
  sec_rc=0
  while IFS= read -r n_files; do
    [ -n "$n_files" ] || continue
    if approval_window_excluded_path "$n_files"; then
      bad="$n_files"; break
    fi
    if [ -z "$sec_hit" ]; then
      approval_window_security_hit "$n_files"
      case $? in
        0) sec_hit="$n_files" ;;
        1) ;;
        *) sec_rc=2 ;;
      esac
    fi
  done <<EOF
$(printf '%s' "$files_json" | jq -r '.[] | .filename, (.previous_filename // empty)')
EOF
  if [ -n "$bad" ]; then
    _aw_hold "the PR touches an excluded path ($bad)"; return 2
  fi
  c_path=true
  if [ "$sec_rc" != 0 ]; then
    _aw_hold "the security trigger list (_lib-security-paths.sh) cannot be loaded"; return 2
  fi

  if ! command -v is_pr_behind_base >/dev/null 2>&1; then
    _aw_hold "the behind check is not loaded"; return 2
  fi
  behind=$(is_pr_behind_base "$repo" "$base_ref" "$cur")
  if [ "$behind" != false ]; then
    _aw_hold "the branch is behind its base or the behind check failed ($behind)"; return 2
  fi
  c_behind=true

  checks_out=$(apexyard_gh pr checks "$pr" --repo "$repo" 2>/dev/null)
  checks_rc=$?
  if [ "$checks_rc" != 0 ] || ! _aw_checks_green "$checks_out"; then
    _aw_hold "CI is not green (every check must pass; no checks counts as not green)"; return 2
  fi
  c_ci=true

  # --- Forge evidence (owner decision, 9 Dec 2026) ---
  # A marker file is local. These checks read the posted reviews and comments.
  # The shipped defaults set review_identity.kind, so an empty read means the
  # config is unreadable. Any value other than github_app posts with the
  # operator login, the same rule as _tracker_review_identity_is_app.
  id_mode=$(config_get '.review_identity.kind // empty' 2>/dev/null) || id_mode=""
  if [ -z "$id_mode" ]; then
    _aw_hold "review_identity.kind is unreadable, so the reviewer identity is unknown"; return 2
  fi
  [ "$id_mode" = github_app ] || id_mode=operator
  id_app=""
  if [ "$id_mode" = github_app ]; then
    id_app=$(config_get '.review_identity.app_slug // empty' 2>/dev/null) || id_app=""
    if [ -z "${id_app%\[bot\]}" ]; then
      _aw_hold "review_identity.app_slug is required to identify the reviewer app"; return 2
    fi
  fi

  approval_window_qa_required "$repo"
  qa_rc=$?
  if [ "$qa_rc" = 2 ]; then
    _aw_hold "the works_check config for the repo is unreadable"; return 2
  fi

  forge_json=$(approval_window_forge_read "$repo" "$pr") ||
    { _aw_hold "the forge read of reviews and comments failed or returned an invalid response"; return 2; }
  if [ "$(printf '%s' "$forge_json" | jq -r '.data.repository.pullRequest.headRefOid')" != "$cur" ]; then
    _aw_hold "the PR head changed during the check"; return 2
  fi

  verdict=$(approval_window_review_verdict "$forge_json" rex "$cur" "$pr" "$id_mode" "$id_app")
  if [ "$verdict" != APPROVED ]; then
    _aw_hold "no posted Rex review with an APPROVED verdict at ${cur:0:7} (latest: ${verdict:-unreadable})"; return 2
  fi
  c_rex_posted=true

  if [ -n "$sec_hit" ]; then
    verdict=$(approval_window_review_verdict "$forge_json" hakim "$cur" "$pr" "$id_mode" "$id_app")
    if [ "$verdict" != APPROVED ]; then
      _aw_hold "the PR touches a security trigger path ($sec_hit) and has no posted Hakim review with an APPROVED verdict at ${cur:0:7} (latest: ${verdict:-unreadable})"; return 2
    fi
  fi
  c_hakim=true

  if [ "$qa_rc" = 0 ]; then
    qa_status=$(approval_window_qa_stamp "$forge_json" "$cur" "$id_mode" "$id_app")
    if [ "$qa_status" != PASS ]; then
      _aw_hold "works_check is required and no pre-merge QA PASS is stamped at ${cur:0:7} (latest: ${qa_status:-unreadable})"; return 2
    fi
  fi
  c_qa=true

  if ! approval_window_evidence "$home" "$id" "$repo" "$pr" "$cur" allowed "all conditions hold" "$(_aw_checks_json)"; then
    printf 'BLOCKED: approval window %s could not write the evidence record for PR #%s. No window merge without evidence.\n' "$id" "$pr" >&2
    return 2
  fi
  printf 'EVIDENCE: approval window %s allowed PR #%s in %s at %s.\n' "$id" "$pr" "$repo" "$cur" >&2
  return 0
}
