#!/bin/bash
# v5.10.1 -> v6.0.0: report upgrade actions without changing user data.
# Exit 0: advice complete. Exit 2: cannot locate the fork.
# No prompts or staging are necessary because this migration only reads files.
set -u
QUIET="${APEXYARD_MIGRATION_QUIET:-0}"
info() { [ "$QUIET" = "1" ] || echo "$@"; }
ROOT="${OPS_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null)}"
[ -n "$ROOT" ] && [ -d "$ROOT" ] || exit 2
info 'migration v5.10.1->v6.0.0: review the upgrade actions.'
info 'Guide: https://github.com/me2resh/apexyard/blob/v6.0.0/docs/upgrading.md#upgrading-to-v600'
removed='head-of-engineering|head-of-product|head-of-security|head-of-design|head-of-data|ux-designer|data-analyst|product-analyst'
for path in agent-routing.yaml agent-routing.local.yaml custom-skills; do
  if [ -e "$ROOT/$path" ]; then
    matches=$(grep -rEn -- "$removed" "$ROOT/$path" 2>/dev/null || true)
    if [ -n "$matches" ]; then
      info "Removed agent references in $path: use the receiver map in the guide."
      # Report locations only. Custom skill lines can contain private data.
      info "$(printf '%s\n' "$matches" | cut -d: -f1,2)"
    fi
  fi
done
if [ -d "$ROOT/.opencode" ]; then
  info 'opencode: run bash bin/install-opencode-adapter.sh, then restart opencode. Minimum version: 1.3.4.'
fi
if [ -f "$ROOT/bin/check-ownership-manifest.sh" ] && [ -f "$ROOT/.claude/ownership-manifest.yaml" ]; then
  if ! report=$(bash "$ROOT/bin/check-ownership-manifest.sh" 2>&1); then
    info 'Ownership manifest check needs attention. Review the CI section of the guide.'
    info "$report"
  fi
else
  info 'Run bash bin/check-ownership-manifest.sh after the framework files update.'
fi
info '/update now defaults to per-file updates. Use --git-merge --rebase for a history rebase.'
exit 0
