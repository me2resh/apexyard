#!/usr/bin/env bash
# Keep the former CLI helper as a forwarding entry point.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
exec "$BASH" "$root/.claude/skills/update/scripts/update.sh" "$@"
