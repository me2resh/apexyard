#!/bin/bash
# v6.0.1 -> v6.1.0: report uses of the four removed skill aliases.
# Exit 0: advice complete. Exit 2: cannot locate the fork.
# This migration only reads files. It prompts for nothing and changes nothing.
set -u
QUIET="${APEXYARD_MIGRATION_QUIET:-0}"
info() { [ "$QUIET" = "1" ] || echo "$@"; }
ROOT="${OPS_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null)}"
[ -n "$ROOT" ] && [ -d "$ROOT" ] || exit 2
info 'migration v6.0.1->v6.1.0: v6.1.0 removes 4 deprecated skill aliases.'
info 'Replacements: /tickets-batch -> /task --batch, /spike-close -> /spike --close,'
info '/prototype-close -> /prototype --close, /approach -> /tech-design.'
info 'The replacements need Skill(task), Skill(spike), Skill(prototype), or Skill(tech-design).'
info 'Guide: https://github.com/me2resh/apexyard/blob/v6.1.0/docs/upgrading.md#upgrading-to-v610'
removed='/(tickets-batch|spike-close|prototype-close|approach)([^A-Za-z0-9_-]|$)|Skill\((tickets-batch|spike-close|prototype-close|approach)[):]'

# Read one portfolio path from this fork's own config. A split-portfolio
# fork keeps custom skills and agent routing in the private sibling repo.
# Read the file directly: the shared resolvers use a session pin and a
# session cache, which can name another fork. Print nothing when the key,
# the file or jq is missing.
resolve_portfolio_path() {
  config="$ROOT/.claude/project-config.json"
  [ -f "$config" ] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  jq -r "$1 // empty | strings" "$config" 2>/dev/null || true
}

# Make a path absolute against the fork root.
absolute_path() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *) printf '%s/%s\n' "$ROOT" "${1#./}" ;;
  esac
}

targets=""
for path in agent-routing.yaml agent-routing.local.yaml custom-skills CLAUDE.md .claude/settings.json .claude/settings.local.json; do
  targets="$targets
$ROOT/$path"
done
for key in .portfolio.custom_skills_dir .portfolio.agent_routing; do
  resolved=$(resolve_portfolio_path "$key")
  [ -n "$resolved" ] || continue
  targets="$targets
$(absolute_path "$resolved")"
done

printf '%s\n' "$targets" | awk 'NF && !seen[$0]++' | while IFS= read -r target; do
  [ -e "$target" ] || continue
  matches=$(grep -rEnH -- "$removed" "$target" 2>/dev/null || true)
  [ -n "$matches" ] || continue
  info "Removed alias references in ${target#"$ROOT"/}: use the replacement command."
  # Report locations only. Custom lines can contain private data.
  info "$(printf '%s\n' "$matches" | cut -d: -f1,2)"
done
exit 0
