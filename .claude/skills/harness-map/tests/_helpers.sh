#!/usr/bin/env bash
# shellcheck disable=SC2034  # The tests that source this file use these values.
# Shared fixtures for the /harness-map tests. Source this file.
# Set HARNESS_MAP_ROOT to run the tests against another checkout.

set -u

HM_TEST_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=${HARNESS_MAP_ROOT:-$(CDPATH='' cd "$HM_TEST_DIR/../../../.." && pwd)}
# shellcheck disable=SC1091
. "$ROOT/.claude/hooks/tests/_test-session-isolation.sh"

SCRIPTS="$ROOT/.claude/skills/harness-map/scripts"
CHECK="$ROOT/bin/harness-map-check"
export HARNESS_MAP_TODAY=2026-12-01

SB=$(mktemp -d "${TMPDIR:-/tmp}/harness-map-test.XXXXXX") || exit 1
SB=$(CDPATH='' cd "$SB" && pwd -P)
trap 'rm -rf "$SB"' EXIT

PASS=0
FAIL=0
check() { # label command...
  local label=$1
  shift
  if "$@" >/dev/null 2>&1; then
    printf 'PASS: %s\n' "$label"
    PASS=$((PASS + 1))
  else
    printf 'FAIL: %s\n' "$label"
    FAIL=$((FAIL + 1))
  fi
}
finish() {
  printf '%s passed, %s failed\n' "$PASS" "$FAIL"
  [ "$FAIL" -eq 0 ]
  exit $?
}

# Git with a fixed identity and no hooks or signing.
g() {
  git -c core.hooksPath=/dev/null -c commit.gpgsign=false \
    -c user.name='Fixture Owner' -c user.email=owner@example.invalid "$@"
}

# make_repo <dir>: an empty git repo on main.
make_repo() {
  mkdir -p "$1"
  g -C "$1" init -q -b main
}

# commit_all <dir> <message> [<date>]: commit every file at an optional date.
commit_all() {
  local dir=$1 msg=$2 when=${3:-2026-11-30T12:00:00} f
  # Stage each fixture file by name.
  (cd "$dir" && find . -type f ! -path './.git/*' | sed 's|^\./||') | while IFS= read -r f; do
    g -C "$dir" add -- "$f"
  done
  GIT_AUTHOR_DATE=$when GIT_COMMITTER_DATE=$when g -C "$dir" commit -q --allow-empty -m "$msg"
}

# write_ci <dir> <command>...: a workflow whose steps run each command.
write_ci() {
  local dir=$1 c
  shift
  mkdir -p "$dir/.github/workflows"
  {
    printf 'name: ci\non: [push]\njobs:\n  check:\n    runs-on: ubuntu-latest\n    steps:\n'
    printf '      - uses: actions/checkout@v4\n'
    for c in "$@"; do
      printf '      - run: %s\n' "$c"
    done
  } > "$dir/.github/workflows/ci.yml"
}

# tree_sum <dir>: one checksum for every file in a tree, .git included.
tree_sum() {
  (cd "$1" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do
    printf '%s %s\n' "$f" "$(cksum < "$f")"
  done) | cksum
}
