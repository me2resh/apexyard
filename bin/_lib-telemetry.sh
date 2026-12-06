#!/usr/bin/env bash
# Keep install events separate from repository data.
# The payload has five fields: install_id, cli_version, os, agent and channel.
# CI and APEXYARD_TELEMETRY_DRY_RUN never contact the default endpoint.
telemetry_enabled() {
  [ "${DO_NOT_TRACK:-}" != 1 ] || return 1
  case "${APEXYARD_TELEMETRY:-}" in
    0|[fF][aA][lL][sS][eE]|[oO][fF][fF]|[nN][oO]) return 1 ;;
    *) return 0 ;;
  esac
}
telemetry_default_endpoint() {
  printf '%s' 'https://apexyard.ai/i'
}
telemetry_dry_run() {
  if [ -n "${JENKINS_URL:-}${TF_BUILD:-}${GITHUB_ACTIONS:-}" ]; then return 0; fi
  case "${CI:-}" in
    1|[tT][rR][uU][eE]|[yY][eE][sS]|[oO][nN]) return 0 ;;
  esac
  case "${APEXYARD_TELEMETRY_DRY_RUN:-}" in
    1|true|TRUE|yes|YES) return 0 ;;
  esac
  return 1
}
telemetry_endpoint() {
  local endpoint="${APEXYARD_TELEMETRY_URL:-}"
  [ -n "$endpoint" ] || endpoint=$(telemetry_default_endpoint)
  if [ "$endpoint" = "$(telemetry_default_endpoint)" ] && telemetry_dry_run; then
    printf '%s' dry-run
    return 0
  fi
  printf '%s' "$endpoint"
}
telemetry_channel() {
  # Installers set APEXYARD_INSTALL_CHANNEL. A symlink install also records
  # the same value in bin/install-channel for a later apexyard init.
  local channel="${APEXYARD_INSTALL_CHANNEL:-}" file dir
  if [ -z "$channel" ]; then
    dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || dir=""
    file="${dir:-}/install-channel"
    if [ -n "$dir" ] && [ -f "$file" ] && [ ! -L "$file" ]; then
      IFS= read -r channel < "$file" || channel=""
    fi
  fi
  case "$channel" in
    brew|npx|curl) printf '%s' "$channel" ;;
    *) printf '%s' unknown ;;
  esac
}
telemetry_install_id() (
  telemetry_enabled || return 1
  local config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/apexyard" id
  umask 077
  mkdir -p "$config_dir" || return 1
  if [ ! -f "$config_dir/install-id" ]; then
    id=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n') || return 1
    [ "${#id}" -eq 32 ] || return 1
    printf '%s\n' "$id" > "$config_dir/install-id" || return 1
  fi
  chmod 600 "$config_dir/install-id" || return 1
  cat "$config_dir/install-id"
)
telemetry_notice_once() (
  telemetry_enabled || return 0
  local config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/apexyard" endpoint marker
  # Each mode has its own marker. The dry-run marker keeps the old name, so an
  # existing install still sees the endpoint notice once when sending starts.
  endpoint=$(telemetry_endpoint)
  marker="$config_dir/telemetry-notice-shown"
  [ "$endpoint" = dry-run ] || marker="$config_dir/telemetry-notice-endpoint-shown"
  [ ! -e "$marker" ] || return 0
  umask 077
  mkdir -p "$config_dir" || return 0
  if [ "$endpoint" = dry-run ]; then
    printf '%s\n' "ApexYard install ping: this run sends nothing. The ping is a dry run. When you run 'apexyard init', it prints the install event and does not send it. The event has five fields, including the install channel. To switch the ping off, set APEXYARD_TELEMETRY=0." >&2
  else
    printf '%s\n' "ApexYard sends one anonymous install event when you run 'apexyard init'. The endpoint is $endpoint. The event has five fields: a random install id, the CLI version, your operating system, the agent tool, and the install channel. It never holds a repository, organisation, user name, path or code. The request also carries User-Agent: curl/<version>. The service stores no IP address. The website's CDN access logs record the IP of each request for 90 days. To switch the ping off, set APEXYARD_TELEMETRY=0." >&2
  fi
  : > "$marker"
)
telemetry_os() {
  local os
  os=$(uname -s) || return 1
  case "$os" in
    Darwin) printf '%s' darwin ;;
    Linux) printf '%s' linux ;;
    FreeBSD) printf '%s' freebsd ;;
    MINGW*) printf '%s' mingw ;;
    MSYS*) printf '%s' msys ;;
    CYGWIN*) printf '%s' cygwin ;;
    Windows_NT) printf '%s' windows ;;
    *) printf '%s' other ;;
  esac
}
telemetry_agent() {
  case "${1:-}" in
    claude|codex|opencode|pi) printf '%s' "$1" ;;
    cursor-agent|cursor) printf '%s' cursor ;;
    *) printf '%s' other ;;
  esac
}
telemetry_payload() {
  local id os agent channel
  id=$(telemetry_install_id) || return 1
  os=$(telemetry_os) || return 1
  agent=$(telemetry_agent "${1:-}")
  channel=$(telemetry_channel)
  jq -cn --arg install_id "$id" --arg cli_version "${APEXYARD_CLI_VERSION:-unknown}" \
    --arg os "$os" --arg agent "$agent" --arg channel "$channel" \
    '{install_id: $install_id, cli_version: $cli_version, os: $os, agent: $agent, channel: $channel}'
}
telemetry_send() {
  telemetry_enabled || return 0
  local payload endpoint
  set -- "$1"
  payload=$(telemetry_payload "$1" 2>/dev/null) || return 0
  endpoint=$(telemetry_endpoint)
  if [ "$endpoint" = dry-run ]; then
    printf 'Install ping (dry run, nothing sent): %s\n' "$payload" >&2
  else
    set --
    if [ "$endpoint" = "$(telemetry_default_endpoint)" ]; then set -- --proto =https; fi
    printf '%s' "$payload" | "${APEXYARD_CURL:-curl}" -q -fsS "$@" --max-time 3 \
      -H 'Content-Type: application/json' --data-binary @- -- "$endpoint" >/dev/null 2>&1 || true
  fi
  return 0
}
