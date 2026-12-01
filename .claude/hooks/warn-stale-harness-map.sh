#!/bin/bash
# Advisory hook: on `gh pr create`, warn when the change touches an area
# whose harness map is past stale_after (me2resh/apexyard#2176, AgDR-0326).
#
# This hook never blocks. It exits 0 on every path:
#   - The repo has no docs/harness-map/ folder: silent.
#   - bin/harness-map-check is missing, fails, prints an error or runs
#     longer than the time limit: silent.
#   - Otherwise it prints only the "harness-map: advisory:" lines that
#     `bin/harness-map-check --changed <base>` prints, one per stale area,
#     to stderr.
# The check script is advisory by design. A stale map is a reason to run
# /harness-map refresh, not a reason to stop a PR. Do not move this hook to
# run_fail_closed_hook. It carries no "# CLASS:" header because it gates
# nothing.

INPUT=$(cat)
HOOK_DIR=$(CDPATH='' cd "$(dirname "$0")" 2>/dev/null && pwd)

main() {
  local command repo base_arg base candidate check out secs
  command=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null) || return 0
  printf '%s' "$command" | grep -qE '(^|[[:space:];&|])gh[[:space:]]+pr[[:space:]]+create([[:space:]]|$)' || return 0

  repo=$(git rev-parse --show-toplevel 2>/dev/null) || return 0
  [ -d "$repo/docs/harness-map" ] || return 0
  check="$HOOK_DIR/../../bin/harness-map-check"
  [ -f "$check" ] || return 0

  # The PR base: --base or -B, else the remote default branch, else a common name.
  base_arg=$(printf '%s' "$command" | grep -oE -- '(--base|-B)[[:space:]=]+[^[:space:]]+' | head -n 1 |
    sed -E 's/^(--base|-B)[[:space:]=]+//' | tr -d "\"'")
  base=""
  for candidate in ${base_arg:+"origin/$base_arg" "upstream/$base_arg" "$base_arg"} \
      "$(git -C "$repo" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)" \
      origin/main origin/dev main master; do
    [ -n "$candidate" ] || continue
    if git -C "$repo" rev-parse --verify --quiet "$candidate^{commit}" >/dev/null 2>&1; then
      base=$candidate
      break
    fi
  done
  [ -n "$base" ] || return 0

  case "${APEXYARD_HARNESS_MAP_HOOK_TIMEOUT:-}" in
    ''|*[!0-9]*|0) secs=10 ;;
    *) secs=$APEXYARD_HARNESS_MAP_HOOK_TIMEOUT ;;
  esac
  [ -r "$HOOK_DIR/_lib-gh-timeout.sh" ] || return 0
  # shellcheck disable=SC1091
  . "$HOOK_DIR/_lib-gh-timeout.sh" 2>/dev/null || return 0
  command -v _apexyard_gh_watchdog >/dev/null 2>&1 || return 0
  # The bash-native watchdog ends a hung check. Its exit status is ignored.
  out=$(_apexyard_gh_watchdog "$secs" bash "$check" --root "$repo" --changed "$base" 2>/dev/null) || return 0
  printf '%s\n' "$out" | grep -E '^harness-map: advisory: docs/harness-map/' | head -n 20 >&3
  return 0
}

# fd 3 keeps the real stderr for the advisory lines. Every other message from
# main goes to /dev/null, so a failing step prints nothing.
exec 3>&2
main 2>/dev/null </dev/null || true
exit 0
