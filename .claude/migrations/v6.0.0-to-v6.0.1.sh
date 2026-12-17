#!/bin/bash
# v6.0.0 -> v6.0.1 migration: PLACEHOLDER (no-op)
#
# v6.0.1 is a patch release. It needs no per-adopter migration.
# No gitignored region moved. No default config key was added.
# No marker file was introduced. No directory was renamed.
#
# This script keeps the migration chain unbroken at this hop.
# See `.claude/migrations/README.md`: a release with no migration still
# needs a no-op script, because `migration_chain` refuses to skip a gap.
#
# Exit codes:
#   0 - no-op (placeholder)
#   1 - conflict (reserved)
#   2 - hard error (reserved)

set -u

QUIET="${APEXYARD_MIGRATION_QUIET:-0}"
info() { [ "$QUIET" = "1" ] || echo "$@"; }

info "migration v6.0.0->v6.0.1: placeholder (no adopter-facing migration for this release)."
exit 0
