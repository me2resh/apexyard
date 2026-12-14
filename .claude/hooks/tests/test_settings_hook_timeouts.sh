#!/usr/bin/env bash
# Every command hook entry in .claude/settings.json sets a timeout of at
# least 10 seconds (me2resh/apexyard#2300).
#
# Claude Code uses a default timeout of 600 seconds for a command hook with
# no timeout. A hung hook then stalls the session for ten minutes.
#
# The test has two parts:
#   1. The real settings.json passes the check.
#   2. A temp copy with one timeout removed, and a temp copy with one timeout
#      under 10, both fail the check and name the entry.
#
# bash 3.2 compatible.

set -euo pipefail

# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../../.." && pwd)"
SETTINGS="$ROOT/.claude/settings.json"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

command -v jq >/dev/null 2>&1 || fail "jq is required"
[ -f "$SETTINGS" ] || fail "settings.json not found at $SETTINGS"

# check_file FILE -> prints one line for each bad entry. Exit 0 when none.
# An entry is "EVENT matcher=MATCHER script=SCRIPT timeout=VALUE".
check_file() {
  local bad
  bad=$(jq -r '
    .hooks | to_entries[] | .key as $event
    | .value[] | (.matcher // "-") as $matcher
    | .hooks[] | select(.type == "command")
    | select((.timeout | type) != "number" or .timeout < 10)
    | "\($event) matcher=\($matcher) script=\((.command | capture("(?<s>[A-Za-z0-9_.-]+\\.sh)[^A-Za-z0-9_.-]*$") | .s) // "?") timeout=\(.timeout // "unset")"
  ' "$1")
  if [ -n "$bad" ]; then
    printf '%s\n' "$bad"
    return 1
  fi
  return 0
}

PASS=0

# Part 1: the real file.
if out=$(check_file "$SETTINGS"); then
  PASS=$((PASS + 1))
  echo "PASS: every command hook entry sets timeout >= 10"
else
  echo "$out" >&2
  fail "command hook entries lack a timeout of 10 seconds or more"
fi

# The check must see command entries at all.
count=$(jq '[.. | objects | select(.type == "command")] | length' "$SETTINGS")
[ "$count" -gt 0 ] || fail "no command hook entries found; the check would pass for nothing"
PASS=$((PASS + 1))
echo "PASS: the check covers $count command hook entries"

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# Part 2a: remove one timeout.
jq 'del(.hooks.PreToolUse[0].hooks[0].timeout)' "$SETTINGS" >"$TMP_DIR/missing.json"
if out=$(check_file "$TMP_DIR/missing.json"); then
  fail "negative check: a copy with one timeout removed passed"
fi
case "$out" in
  *"timeout=unset"*) PASS=$((PASS + 1)); echo "PASS: a missing timeout fails and names the entry" ;;
  *) fail "negative check: output did not name the entry: $out" ;;
esac

# Part 2b: set one timeout under 10.
jq '.hooks.PreToolUse[0].hooks[0].timeout = 3' "$SETTINGS" >"$TMP_DIR/low.json"
if out=$(check_file "$TMP_DIR/low.json"); then
  fail "negative check: a copy with a timeout of 3 passed"
fi
case "$out" in
  *"timeout=3"*) PASS=$((PASS + 1)); echo "PASS: a timeout under 10 fails and names the entry" ;;
  *) fail "negative check: output did not name the entry: $out" ;;
esac

# Part 2c: an entry whose command does not end in a .sh name (the "*"
# shell-alias wildcard ends in --shell-alias-only) must still be reported.
jq '(.hooks.PreToolUse[] | select(.matcher == "*") | .hooks[0]) |= del(.timeout)' "$SETTINGS" >"$TMP_DIR/wildcard.json"
if out=$(check_file "$TMP_DIR/wildcard.json"); then
  fail "negative check: a copy with the wildcard entry timeout removed passed"
fi
case "$out" in
  *"matcher=*"*"timeout=unset"*) PASS=$((PASS + 1)); echo "PASS: an entry that does not end in a .sh name is still reported" ;;
  *) fail "negative check: output did not name the wildcard entry: $out" ;;
esac

# Part 3: network hooks keep their longer timeouts (docs/perf/hook-timeout-profile-2026-12.md).
# require-migration-ticket.sh has no onFailure, so a short timeout would let a
# migration write through while the tracker lookup is still running.
min_timeout() {
  jq -r --arg s "$1" '
    [.hooks | to_entries[] | .value[] | .hooks[]
     | select(.type == "command" and (.command | test("/" + $s)))
     | .timeout] | min // "none"' "$SETTINGS"
}
for pair in "require-migration-ticket.sh:60" "warn-stale-review-markers.sh:30" "dispatch-session-start.sh:30"; do
  script=${pair%%:*}
  want=${pair##*:}
  got=$(min_timeout "$script")
  case "$got" in
    ''|*[!0-9]*) fail "$script: no numeric timeout found (got $got)" ;;
  esac
  [ "$got" -ge "$want" ] || fail "$script: timeout $got is under the network floor of $want"
  PASS=$((PASS + 1))
  echo "PASS: $script timeout $got >= $want"
done

echo "Results: $PASS passed, 0 failed"
