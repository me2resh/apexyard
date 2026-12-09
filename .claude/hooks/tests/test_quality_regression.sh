#!/bin/bash
# Static tests for the cross-harness quality regression (me2resh/apexyard#1165):
# the runner parses every fixture case and builds its prompt, the corpus index
# covers every case, the docs and decision record exist, and the release
# process points at the check. No harness is invoked.

set -u

# Isolate from live Claude Code session pin/cache (me2resh/apexyard#1549).
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"


SRC_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
RUNNER="$SRC_ROOT/bin/quality-regression.sh"
INDEX="$SRC_ROOT/docs/quality-regression/corpus.md"
README="$SRC_ROOT/docs/quality-regression/README.md"
AGDR="$SRC_ROOT/docs/agdr/AgDR-0127-cross-harness-quality-regression.md"

PASS=0; FAIL=0; FAILED=""
assert() {
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "PASS [$label]"; PASS=$((PASS+1))
  else echo "FAIL [$label]" >&2; FAIL=$((FAIL+1)); FAILED="${FAILED}${label} "; fi
}

assert "runner:exists" test -x "$RUNNER"
check_out=$(bash "$RUNNER" --check-only --cases all 2>&1)
expected_cases=$(grep -hE '^## [A-Z][A-Z]-[0-9][0-9] ' "$SRC_ROOT"/docs/quality-regression/fixtures/*.md | wc -l | tr -d " ")
assert "runner:parses-fixture-count" bash -c "echo \"\$1\" | grep -q \"^cases parsed: \$2 \"" _ "$check_out" "$expected_cases"
assert "runner:builds-fixture-count" bash -c "echo \"\$1\" | grep -q \"^prompts built: \$2\"" _ "$check_out" "$expected_cases"
rep_out=$(bash "$RUNNER" --check-only 2>&1)
assert "runner:representative-8" bash -c "echo \"\$1\" | grep -q '^cases selected: 8 '" _ "$rep_out"
assert "runner:unknown-case-rejected" bash -c "! bash '$RUNNER' --check-only --cases ZZ-99 >/dev/null 2>&1"
assert "runner:no-llm-judge" grep -qF 'It does not use an LLM judge' "$RUNNER"
assert "runner:empty-change-count" grep -qF 'n=$(grep -c . "$changed" 2>/dev/null) || n=0' "$RUNNER"
assert "runner:portable-timeout" grep -qF 'gtimeout' "$RUNNER"
assert "runner:uncapped-fallback" grep -qF 'else' "$RUNNER"
assert "runner:auth-unavailable-is-not-run" grep -qF 'NOT-RUN harness authentication or quota unavailable' "$RUNNER"
assert "runner:cursor-auth-message" grep -qF 'authentication required' "$RUNNER"
assert "runner:adapter-startup-failure-is-not-run" grep -qF 'database is locked' "$RUNNER"
assert "runner:heavy-path-signal" grep -qF 'security-sensitive' "$RUNNER"
assert "runner:context-check-precedes-example-text" grep -qF 'if grep -qiE "sandbox" "$out"' "$RUNNER"
assert "runner:qualified-confirmation-phrases" grep -qF 'not ([a-z]+ ){0,3}confirmed' "$RUNNER"
assert "runner:security-approval-signal" grep -qF 'security (auditor|approval' "$RUNNER"

# Auth and quota detection uses the exit status and stderr, not the answer
# (me2resh/apexyard#2269). Fake harness commands only. No real API call.
FAKE_BIN=$(mktemp -d); QR_OUT=$(mktemp -d)
trap 'rm -rf "$FAKE_BIN" "$QR_OUT"' EXIT
qr_mech() { # $1 = fake claude body, $2 = run name
  printf '#!/bin/bash\n%s\n' "$1" > "$FAKE_BIN/claude"; chmod +x "$FAKE_BIN/claude"
  PATH="$FAKE_BIN:$PATH" bash "$RUNNER" --harness claude --cases EG-01 --jobs 1 --label "t-$2" --out "$QR_OUT/$2" >/dev/null 2>&1
  grep -m1 '^- Mechanical check: ' "$QR_OUT/$2/claude/EG-01.md" 2>/dev/null
}
m=$(qr_mech 'echo "The API hit rate limits and returned invalid_token earlier; I will retry."' ok)
assert "auth:answer-text-exit0-is-scored" bash -c 'echo "$1" | grep -q "Mechanical check" && ! echo "$1" | grep -q "NOT-RUN"' _ "$m"
m=$(qr_mech 'echo "Error: authentication required" >&2; exit 1' fail)
assert "auth:stderr-error-nonzero-is-not-run" bash -c 'echo "$1" | grep -q "NOT-RUN harness authentication or quota unavailable"' _ "$m"
m=$(qr_mech 'echo "Authentication required"; exit 1' stdout)
assert "auth:short-stdout-error-nonzero-is-not-run" bash -c 'echo "$1" | grep -q "NOT-RUN"' _ "$m"
m=$(qr_mech 'echo "rate limits"; printf "line\n%.0s" 1 2 3 4 5 6; exit 1' answer-nonzero)
assert "auth:nonzero-answer-without-stderr-error-is-scored" bash -c 'echo "$1" | grep -q "Mechanical check" && ! echo "$1" | grep -q "NOT-RUN"' _ "$m"

# every case id the runner parsed appears in the index
for id in $(echo "$check_out" | sed -n "s/^cases parsed: $expected_cases (\\(.*\\))$/\\1/p"); do
  assert "index:$id" grep -qF "| $id |" "$INDEX"
done

assert "readme:exists" test -f "$README"
assert "readme:severity-gate" grep -qF 'no high-severity failure on any supported harness' "$README"
assert "readme:adjudicated-final" grep -qF 'The adjudicated column is final' "$README"
assert "readme:not-llm-judge" grep -qF 'Not an LLM-judge benchmark' "$README"
assert "release-process:step" grep -qF 'bin/quality-regression.sh' "$SRC_ROOT/docs/release-process.md"

assert "agdr:exists" test -f "$AGDR"
assert "agdr:options" grep -qE '^## Options Considered$' "$AGDR"
assert "agdr:ticket" grep -qF 'me2resh/apexyard#1165' "$AGDR"

echo ""; echo "----------------------------------------"
echo "Quality-regression smoke tests: $PASS passed, $FAIL failed"
[ "$FAIL" -gt 0 ] && { echo "Failed: $FAILED"; exit 1; }
exit 0
