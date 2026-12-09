#!/bin/bash
# _lib-security-paths.sh: the one list of Security Auditor (Hakim) trigger
# paths. me2resh/apexyard#2270, AgDR-0341.
#
# Source: .claude/rules/role-triggers.md, "Diff/path" rows for the Security
# Auditor: a path that contains auth/, crypto/, secrets/ or .env*, and the
# trust chain (#777, #1302): production .claude/hooks/ files,
# .claude/settings.json, .githooks/ and the delegated gate runners.
#
# Before #2270 this list was inline in detect-role-trigger.sh. Two consumers
# now call this file, so there is one list to update:
#   - detect-role-trigger.sh (advisory banner on Edit, Write, MultiEdit)
#   - _lib-approval-window.sh (a window merge needs Hakim when a diff hits it)
#
# The role table also names "user data". No path pattern exists for it in
# the source list, so this file adds none.
#
# Bash 3.2. Sourced. Not executed.

[ -n "${_LIB_SECURITY_PATHS_SOURCED:-}" ] && return 0
_LIB_SECURITY_PATHS_SOURCED=1

# security_trigger_path <repo-relative path>
# rc 0 and print "sensitive" or "trust-chain" when the path is a Security
# Auditor trigger. rc 1 otherwise. Patterns are anchored to path segments,
# so "author.tsx" and "myauth" do not match.
security_trigger_path() {
  local rel="${1#./}"
  [ -n "$rel" ] || return 1
  case "$rel" in
    auth|auth/*|*/auth|*/auth/*|\
    crypto|crypto/*|*/crypto|*/crypto/*|\
    secrets|secrets/*|*/secrets|*/secrets/*|\
    .env|.env.*|*/.env|*/.env.*)
      printf 'sensitive\n'
      return 0
      ;;
  esac
  case "$rel" in
    .claude/hooks/tests/*|*/.claude/hooks/tests/*)
      # Test fixtures exercise the controls but are not controls themselves.
      return 1
      ;;
    .claude/hooks/*|*/.claude/hooks/*|\
    .claude/settings.json|*/.claude/settings.json|\
    .githooks/*|*/.githooks/*|\
    bin/run-pre-push-checks.sh|*/bin/run-pre-push-checks.sh|\
    bin/run-configured-pre-push-checks.sh|*/bin/run-configured-pre-push-checks.sh)
      printf 'trust-chain\n'
      return 0
      ;;
  esac
  return 1
}
