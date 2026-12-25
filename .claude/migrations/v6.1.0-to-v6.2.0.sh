#!/bin/bash
# v6.1.0 -> v6.2.0 migration: PLACEHOLDER (no-op)
# migration-kind: no-op
#
# v6.2.0 needs no per-adopter migration.
# No gitignored region moved. No default config key was added.
# No directory was renamed. The CLI writes its list of trusted folders itself.
#
# This script keeps the migration chain unbroken at this hop.
# See `.claude/migrations/README.md`: a release with no migration still
# needs a no-op script, because `migration_chain` refuses to skip a gap.
# The `migration-kind` line lets a local copy update past this script.
#
# Exit codes:
#   0 - no-op (placeholder)
#   1 - conflict (reserved)
#   2 - hard error (reserved)

set -u

QUIET="${APEXYARD_MIGRATION_QUIET:-0}"
info() { [ "$QUIET" = "1" ] || echo "$@"; }

info "migration v6.1.0->v6.2.0: placeholder (no adopter-facing migration for this release)."
exit 0
