#!/usr/bin/env bash
# Generate t3.json and manage ApexYard integration with T3 Code.
# Decision record: AgDR-0355.
#
# T3 Code is an orchestrator over existing coding harnesses (Claude Code,
# Codex, opencode, Cursor, agy), not a standalone PreToolUse hook engine.
# Mechanical gates stay in .claude/hooks/*.sh and run inside each underlying
# harness. This script handles:
#   - generating/checking/cleaning a schema-valid repo-root t3.json
#   - reconciling installed adapters in fresh T3 worktrees (--worktree-setup)
#   - reporting read-only provider compatibility (--check-providers)
#   - installing allowlisted starter T3 Workflow templates (--install-workflows)
#
# Note: generating t3.json does NOT activate worktree setup by itself.
# Each T3 Code user must import the action from t3.json in T3 Code:
#   Settings -> Projects -> Actions -> Import from t3.json

set -euo pipefail

# shellcheck disable=SC1007  # Intentionally empty CDPATH keeps cd silent.
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)"
# shellcheck disable=SC1007
ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)"
SCHEMA_URL="https://t3.codes/schema/t3.json"
WORKFLOW_ALLOWLIST="apexyard-checks.ts apexyard-pr-review.ts"
ADAPTER_MODULES="index.ts gate-dispatcher.ts resolve-ops-root.ts derive-gates.ts derive-gates-core.ts"

MODE="sync"
FORCE=0
WORKFLOWS_DIR=""
WITH_AGY=0
WITH_CODEX=0
WITH_OPENCODE=0
WITH_PI=0

# Script-level temp file path so EXIT traps never see an unbound local.
TMP_FILE=""
cleanup_tmp() {
  [ -n "$TMP_FILE" ] && rm -f "$TMP_FILE"
  return 0
}
trap cleanup_tmp EXIT

usage() {
  cat <<'USAGE'
Usage: bin/sync-t3-adapter.sh [mode] [options]

Modes (default: generate t3.json):
  --check                  Do not write. Validates the t3.json file only
                           (does not verify whether T3 Code imported it).
                           Exits non-zero if missing, symlinked, or drifted.
  --clean                  Remove t3.json only if it matches an unmodified
                           ApexYard-generated file (or with --force).
  --worktree-setup         Reconcile ApexYard adapters in a fresh T3 worktree.
                           Refreshes adapters installed in this checkout or
                           the main Git worktree root, plus any --with-* flags.
  --check-codex-hooks      Check drift and verify that the local Codex app
                           server loads the required hooks as enabled and trusted.
  --check-providers        Read-only compatibility report across all harnesses
                           when run inside T3 Code.
  --install-workflows      Opt-in copy of allowlisted starter templates from
                           harness-adapters/t3/workflows/ into
                           ${T3CODE_WORKFLOWS:-${T3CODE_HOME:-$HOME/.t3}/workflows}.

Options:
  --root PATH              Repo/fork root to use instead of this script's parent.
  --workflows-dir PATH     Destination dir for --install-workflows.
  --with-agy               Always include/reconcile the agy adapter.
  --with-codex             Install Codex and require its hook trust at setup.
  --with-opencode          Always include/reconcile the opencode adapter.
  --with-pi                Always include/reconcile the pi adapter.
  --force                  Allow overwriting/removing customized t3.json or
                           modified workflow files.
  -h, --help               Show this help.
USAGE
}

set_mode() {
  local next="$1"
  if [ "$MODE" != "sync" ] && [ "$MODE" != "$next" ]; then
    echo "ERROR: choose only one mode (--check, --clean, --worktree-setup, --check-codex-hooks, --check-providers, --install-workflows)" >&2
    exit 2
  fi
  MODE="$next"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) set_mode "check" ;;
    --clean) set_mode "clean" ;;
    --worktree-setup) set_mode "worktree-setup" ;;
    --check-codex-hooks) set_mode "check-codex-hooks" ;;
    --check-providers) set_mode "check-providers" ;;
    --install-workflows) set_mode "install-workflows" ;;
    --root)
      [ "$#" -ge 2 ] || { echo "ERROR: --root requires a path" >&2; exit 2; }
      ROOT="$2"
      shift
      ;;
    --workflows-dir)
      [ "$#" -ge 2 ] || { echo "ERROR: --workflows-dir requires a path" >&2; exit 2; }
      WORKFLOWS_DIR="$2"
      shift
      ;;
    --with-agy) WITH_AGY=1 ;;
    --with-codex) WITH_CODEX=1 ;;
    --with-opencode) WITH_OPENCODE=1 ;;
    --with-pi) WITH_PI=1 ;;
    --force) FORCE=1 ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

[ -d "$ROOT" ] || { echo "ERROR: root directory not found: $ROOT" >&2; exit 1; }
# shellcheck disable=SC1007
ROOT="$(CDPATH= cd -- "$ROOT" && pwd -P)"
OUT="$ROOT/t3.json"
WORKFLOW_SRC="$ROOT/harness-adapters/t3/workflows"

require_jq() {
  command -v jq >/dev/null 2>&1 || { echo "ERROR: jq is required" >&2; exit 1; }
}

check_not_symlink() {
  local path="$1" label="$2"
  if [ -L "$path" ]; then
    echo "ERROR: refusing to operate on symlink $label: $path" >&2
    exit 1
  fi
}

check_regular_or_absent() {
  local path="$1" label="$2"
  check_not_symlink "$path" "$label"
  if [ -e "$path" ] && [ ! -f "$path" ]; then
    echo "ERROR: refusing to operate on non-regular $label: $path" >&2
    exit 1
  fi
}

has_symlink_component() {
  local p
  for p in "$@"; do
    if [ -L "$p" ]; then
      return 0
    fi
  done
  return 1
}

# Build repo-relative worktree setup command with explicit --with-* flags.
build_setup_cmd() {
  local wa="$1" wc="$2" wo="$3" wp="$4"
  local cmd="bash bin/sync-t3-adapter.sh --worktree-setup"
  [ "$wa" = 1 ] && cmd="$cmd --with-agy"
  [ "$wc" = 1 ] && cmd="$cmd --with-codex"
  [ "$wo" = 1 ] && cmd="$cmd --with-opencode"
  [ "$wp" = 1 ] && cmd="$cmd --with-pi"
  printf '%s' "$cmd"
}

# Generate schema-valid t3.json with repo-relative commands only (no absolute paths).
generate_t3_json_for_flags() {
  local wa="$1" wc="$2" wo="$3" wp="$4"
  local setup_cmd scripts
  setup_cmd="$(build_setup_cmd "$wa" "$wc" "$wo" "$wp")"

  scripts="$(jq -n --arg sc "$setup_cmd" '[
    {
      name: "ApexYard Setup Worktree",
      command: $sc,
      icon: "configure",
      runOnWorktreeCreate: true,
      async: false
    },
    {
      name: "ApexYard Check Providers",
      command: "bash bin/sync-t3-adapter.sh --check-providers",
      icon: "test"
    }
  ]')"

  if [ -f "$ROOT/bin/run-hook-tests.sh" ]; then
    scripts="$(jq '. + [{name: "ApexYard Hook Tests", command: "bash bin/run-hook-tests.sh", icon: "test"}]' <<< "$scripts")"
  fi
  if [ -f "$ROOT/bin/docs-lint.mjs" ]; then
    scripts="$(jq '. + [{name: "ApexYard Docs Lint", command: "node bin/docs-lint.mjs --strict", icon: "test"}]' <<< "$scripts")"
  fi
  if [ -f "$ROOT/bin/check-ownership-manifest.sh" ]; then
    scripts="$(jq '. + [{name: "ApexYard Ownership Check", command: "bash bin/check-ownership-manifest.sh", icon: "test"}]' <<< "$scripts")"
  fi
  if [ -f "$ROOT/bin/apexyard" ]; then
    scripts="$(jq '. + [{name: "ApexYard Status", command: "bash bin/apexyard status", icon: "play"}]' <<< "$scripts")"
  fi

  jq -S -n --arg schema "$SCHEMA_URL" --argjson scripts "$scripts" --arg codex "$wc" '
    {"$schema": $schema, scripts: $scripts}
    | if $codex == "1" then .defaultThreadEnvMode = "worktree" else . end
  '
}

generate_t3_json() {
  generate_t3_json_for_flags "$WITH_AGY" "$WITH_CODEX" "$WITH_OPENCODE" "$WITH_PI"
}

# Strict ownership check: matches ONLY an exact generated t3.json across the
# 16 valid --with-* combinations for this root. Any custom field, changed
# command, or extra script returns non-zero so sync/clean never clobber it.
is_exact_apexyard_t3_json() {
  local file="$1" norm wa wc wo wp expected
  [ -f "$file" ] && [ ! -L "$file" ] || return 1
  norm="$(jq -Sc '.' "$file" 2>/dev/null)" || return 1

  for wa in 0 1; do
    for wc in 0 1; do
      for wo in 0 1; do
        for wp in 0 1; do
          expected="$(generate_t3_json_for_flags "$wa" "$wc" "$wo" "$wp" | jq -Sc '.')" || return 1
          if [ "$norm" = "$expected" ]; then
            return 0
          fi
        done
      done
    done
  done
  return 1
}

# Same detection contract as bin/sync-codex-adapter.sh's codex_adapter_installed().
codex_adapter_installed_in() {
  local dir="$1"
  local manifest="$dir/.codex/apexyard-adapter.json"
  if has_symlink_component "$dir/.agents" "$dir/.codex" "$dir/.agents/skills" \
    "$dir/.codex/agents" "$dir/.codex/hooks.json" "$manifest"; then
    return 1
  fi
  if [ -f "$manifest" ] \
    && grep -qE '"adapter"[[:space:]]*:[[:space:]]*"apexyard-codex"' "$manifest"; then
    return 0
  fi
  [ -d "$dir/.agents/skills" ] \
    && [ -d "$dir/.codex/agents" ] \
    && [ -f "$dir/.codex/hooks.json" ]
}

# Full Codex output check: manifest alone is NOT sufficient.
codex_outputs_complete_in() {
  local dir="$1"
  codex_adapter_installed_in "$dir" \
    && [ -f "$dir/.codex/hooks.json" ] && [ ! -L "$dir/.codex/hooks.json" ] \
    && [ -d "$dir/.agents/skills" ] && [ ! -L "$dir/.agents/skills" ] \
    && [ -d "$dir/.codex/agents" ] && [ ! -L "$dir/.codex/agents" ]
}

adapter_modules_regular_in() {
  local dir="$1" mod
  for mod in $ADAPTER_MODULES; do
    if [ ! -f "$dir/$mod" ] || [ -L "$dir/$mod" ]; then
      return 1
    fi
  done
  return 0
}

opencode_shim_valid_in() {
  local dir="$1"
  local shim="$dir/.opencode/plugins/apexyard.ts"
  local code_dir="$dir/.opencode/apexyard"
  ! has_symlink_component "$dir/.opencode" "$dir/.opencode/plugins" "$shim" "$code_dir" \
    && [ -f "$shim" ] \
    && adapter_modules_regular_in "$code_dir" \
    && [ "$(cat "$shim" 2>/dev/null || true)" = 'export { default } from "../apexyard/index.ts";' ]
}

pi_adapter_valid_in() {
  local dir="$1"
  local code_dir="$dir/.pi/extensions/apexyard"
  ! has_symlink_component "$dir/.pi" "$dir/.pi/extensions" "$code_dir" \
    && adapter_modules_regular_in "$code_dir"
}

# Resolve the primary non-bare worktree root using `git worktree list --porcelain -z`
# in a single NUL-safe pass via a temp file, scrubbing inherited Git env vars.
# Sets global MAIN_ROOT and MAIN_ROOT_STATUS ("ok", "bare", "no-git", "error").
MAIN_ROOT=""
MAIN_ROOT_STATUS="no-git"
resolve_main_worktree_root() {
  MAIN_ROOT="$ROOT"
  MAIN_ROOT_STATUS="no-git"
  if ! command -v git >/dev/null 2>&1; then
    return 0
  fi

  local wt_file
  wt_file="$(mktemp "${TMPDIR:-/tmp}/apexyard-t3-wt.XXXXXX")"
  TMP_FILE="$wt_file"

  if ! env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE \
    git -C "$ROOT" worktree list --porcelain -z > "$wt_file" 2>/dev/null; then
    if env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE \
      git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
      MAIN_ROOT_STATUS="error"
    else
      MAIN_ROOT_STATUS="no-git"
    fi
    rm -f "$wt_file"
    TMP_FILE=""
    return 0
  fi

  local line in_first=1 first_wt="" first_is_bare=0 found_wt=""
  while IFS= read -r -d '' line || [ -n "$line" ]; do
    if [ -z "$line" ]; then
      if [ "$in_first" = 1 ]; then
        in_first=0
        if [ "$first_is_bare" = 0 ] && [ -n "$first_wt" ]; then
          found_wt="$first_wt"
          break
        fi
      fi
      continue
    fi
    case "$line" in
      worktree\ *)
        if [ "$in_first" = 1 ]; then
          first_wt="${line#worktree }"
        elif [ -z "$found_wt" ]; then
          found_wt="${line#worktree }"
          break
        fi
        ;;
      bare)
        if [ "$in_first" = 1 ]; then
          first_is_bare=1
        fi
        ;;
    esac
  done < "$wt_file"

  rm -f "$wt_file"
  TMP_FILE=""

  if [ "$first_is_bare" = 1 ]; then
    MAIN_ROOT_STATUS="bare"
    MAIN_ROOT="$ROOT"
    return 0
  fi

  if [ -n "$found_wt" ] && [ -d "$found_wt" ]; then
    # shellcheck disable=SC1007
    MAIN_ROOT="$(CDPATH= cd -- "$found_wt" && pwd -P)"
    MAIN_ROOT_STATUS="ok"
    return 0
  fi

  # git worktree list exited 0 but produced no usable worktree path (empty or
  # malformed output) — fail closed instead of treating it as no-git.
  MAIN_ROOT_STATUS="error"
  return 0
}

print_import_instructions() {
  cat <<'NOTES'
Next step (required in T3 Code):
  Generating t3.json does NOT activate worktree setup automatically.
  Each user must import the action in T3 Code:
    Settings -> Projects -> Actions -> Import from t3.json
  - If you already have a setup action, combine the commands (T3 runs the
    first matching setup action).
  - Re-import after changing commands or --with-* flags in t3.json.
  - Create a test worktree to confirm ApexYard Setup Worktree runs.
NOTES
}

do_sync() {
  require_jq
  check_regular_or_absent "$OUT" "t3.json"

  if [ -e "$OUT" ] && [ "$FORCE" != 1 ] && ! is_exact_apexyard_t3_json "$OUT"; then
    echo "ERROR: $OUT exists and differs from an unmodified ApexYard-generated t3.json." >&2
    echo "ERROR: merge the ApexYard scripts manually or re-run with --force." >&2
    exit 1
  fi

  TMP_FILE="$(mktemp "$ROOT/.t3.json.tmp.XXXXXX")"
  generate_t3_json > "$TMP_FILE"
  mv -f "$TMP_FILE" "$OUT"
  TMP_FILE=""

  echo "Generated T3 Code project config:"
  echo "  t3.json"
  echo ""
  print_import_instructions
}

do_check() {
  require_jq
  if [ -L "$OUT" ]; then
    echo "DRIFT: t3.json is a symlink; refusing to trust it" >&2
    exit 1
  fi
  if [ -e "$OUT" ] && [ ! -f "$OUT" ]; then
    echo "DRIFT: t3.json is not a regular file" >&2
    exit 1
  fi
  if [ ! -f "$OUT" ]; then
    echo "DRIFT: t3.json is missing; run bin/sync-t3-adapter.sh" >&2
    exit 1
  fi

  TMP_FILE="$(mktemp "${TMPDIR:-/tmp}/apexyard-t3-check.XXXXXX")"
  generate_t3_json > "$TMP_FILE"

  if ! diff -q "$TMP_FILE" "$OUT" >/dev/null 2>&1; then
    echo "DRIFT: t3.json differs from generated output; run bin/sync-t3-adapter.sh" >&2
    diff "$TMP_FILE" "$OUT" >&2 || true
    exit 1
  fi
  echo "OK: t3.json matches generated output (file check only; import it in T3 Code Settings -> Projects -> Actions)."
  exit 0
}

do_clean() {
  require_jq
  check_regular_or_absent "$OUT" "t3.json"
  if [ ! -e "$OUT" ]; then
    echo "Nothing to clean: t3.json does not exist."
    return 0
  fi
  if [ "$FORCE" != 1 ] && ! is_exact_apexyard_t3_json "$OUT"; then
    echo "ERROR: refusing to delete $OUT because it does not match an unmodified ApexYard-generated t3.json (use --force to override)." >&2
    exit 1
  fi
  rm -f "$OUT"
  echo "Removed ApexYard-generated t3.json"
}

guard_adapter_paths() {
  local mod
  check_not_symlink "$ROOT/.agents" ".agents"
  check_not_symlink "$ROOT/.agents/hooks.json" ".agents/hooks.json"
  check_not_symlink "$ROOT/.agents/skills" ".agents/skills"
  check_not_symlink "$ROOT/.codex" ".codex"
  check_not_symlink "$ROOT/.codex/agents" ".codex/agents"
  check_not_symlink "$ROOT/.codex/hooks.json" ".codex/hooks.json"
  check_not_symlink "$ROOT/.codex/apexyard-adapter.json" ".codex/apexyard-adapter.json"
  check_not_symlink "$ROOT/.opencode" ".opencode"
  check_not_symlink "$ROOT/.opencode/plugins" ".opencode/plugins"
  check_regular_or_absent "$ROOT/.opencode/plugins/apexyard.ts" ".opencode/plugins/apexyard.ts"
  check_not_symlink "$ROOT/.opencode/apexyard" ".opencode/apexyard"
  for mod in $ADAPTER_MODULES; do
    check_regular_or_absent "$ROOT/.opencode/apexyard/$mod" ".opencode/apexyard/$mod"
  done
  check_not_symlink "$ROOT/.pi" ".pi"
  check_not_symlink "$ROOT/.pi/extensions" ".pi/extensions"
  check_not_symlink "$ROOT/.pi/extensions/apexyard" ".pi/extensions/apexyard"
  for mod in $ADAPTER_MODULES; do
    check_regular_or_absent "$ROOT/.pi/extensions/apexyard/$mod" ".pi/extensions/apexyard/$mod"
  done
  check_not_symlink "$ROOT/.cursor" ".cursor"
  check_not_symlink "$ROOT/.cursor/hooks.json" ".cursor/hooks.json"
}

do_worktree_setup() {
  resolve_main_worktree_root
  echo "ApexYard T3 worktree setup: $ROOT"
  if [ "$MAIN_ROOT_STATUS" = "error" ]; then
    echo "ERROR: failed to resolve main Git worktree root (fail closed)." >&2
    exit 1
  elif [ "$MAIN_ROOT_STATUS" = "bare" ]; then
    echo "Note: repository uses a bare common dir; checking current root and explicit --with-* flags only."
  elif [ "$MAIN_ROOT" != "$ROOT" ]; then
    echo "Main Git worktree root: $MAIN_ROOT"
  fi

  guard_adapter_paths

  local want_agy=0 want_codex=0 want_opencode=0 want_pi=0
  local reconciled=0

  if [ "$WITH_AGY" = 1 ] || [ -f "$ROOT/.agents/hooks.json" ] \
    || { [ "$MAIN_ROOT_STATUS" = "ok" ] && [ -f "$MAIN_ROOT/.agents/hooks.json" ] && [ ! -L "$MAIN_ROOT/.agents/hooks.json" ]; }; then
    want_agy=1
  fi

  if [ "$WITH_CODEX" = 1 ] || codex_adapter_installed_in "$ROOT" \
    || { [ "$MAIN_ROOT_STATUS" = "ok" ] && codex_adapter_installed_in "$MAIN_ROOT"; }; then
    want_codex=1
  fi

  if [ "$WITH_OPENCODE" = 1 ] || opencode_shim_valid_in "$ROOT" \
    || { [ "$MAIN_ROOT_STATUS" = "ok" ] && opencode_shim_valid_in "$MAIN_ROOT"; }; then
    want_opencode=1
  fi

  if [ "$WITH_PI" = 1 ] || pi_adapter_valid_in "$ROOT" \
    || { [ "$MAIN_ROOT_STATUS" = "ok" ] && pi_adapter_valid_in "$MAIN_ROOT"; }; then
    want_pi=1
  fi

  # 1. agy (.agents/hooks.json)
  if [ "$want_agy" = 1 ]; then
    if [ ! -f "$ROOT/bin/sync-agy-adapter.sh" ]; then
      echo "ERROR: agy adapter requested/detected, but missing $ROOT/bin/sync-agy-adapter.sh" >&2
      exit 1
    fi
    echo "  [agy] syncing .agents/hooks.json"
    bash "$ROOT/bin/sync-agy-adapter.sh" --root "$ROOT"
    if [ ! -f "$ROOT/.agents/hooks.json" ] || [ -L "$ROOT/.agents/hooks.json" ]; then
      echo "ERROR: agy adapter ran but $ROOT/.agents/hooks.json was not created as a regular file" >&2
      exit 1
    fi
    reconciled=$((reconciled + 1))
  fi

  # 2. Codex (.codex/hooks.json) — run full install when worktree lacks an install.
  if [ "$want_codex" = 1 ]; then
    if [ ! -f "$ROOT/bin/sync-codex-adapter.sh" ]; then
      echo "ERROR: codex adapter requested/detected, but missing $ROOT/bin/sync-codex-adapter.sh" >&2
      exit 1
    fi
    if codex_adapter_installed_in "$ROOT"; then
      echo "  [codex] reconciling existing Codex adapter"
      bash "$ROOT/bin/sync-codex-adapter.sh" --reconcile-installed --root "$ROOT" --target-root "$ROOT"
    else
      echo "  [codex] installing Codex adapter into fresh worktree"
      bash "$ROOT/bin/sync-codex-adapter.sh" --root "$ROOT" --target-root "$ROOT"
    fi
    if ! codex_outputs_complete_in "$ROOT"; then
      echo "ERROR: codex adapter ran but $ROOT lacks complete outputs (.codex/hooks.json, .codex/agents, .agents/skills)" >&2
      exit 1
    fi
    reconciled=$((reconciled + 1))
  fi

  # 3. opencode (.opencode/plugins/apexyard.ts + all .opencode/apexyard/* modules)
  if [ "$want_opencode" = 1 ]; then
    if [ ! -f "$ROOT/bin/install-opencode-adapter.sh" ]; then
      echo "ERROR: opencode adapter requested/detected, but missing $ROOT/bin/install-opencode-adapter.sh" >&2
      exit 1
    fi
    echo "  [opencode] installing .opencode/plugins/apexyard.ts"
    bash "$ROOT/bin/install-opencode-adapter.sh" --target-dir "$ROOT/.opencode/plugins" --root "$ROOT"
    if ! opencode_shim_valid_in "$ROOT"; then
      echo "ERROR: opencode adapter ran but shim or helper modules under $ROOT/.opencode are missing or invalid" >&2
      exit 1
    fi
    reconciled=$((reconciled + 1))
  fi

  # 4. pi (all .pi/extensions/apexyard/* modules)
  if [ "$want_pi" = 1 ]; then
    if [ ! -f "$ROOT/bin/install-pi-adapter.sh" ]; then
      echo "ERROR: pi adapter requested/detected, but missing $ROOT/bin/install-pi-adapter.sh" >&2
      exit 1
    fi
    echo "  [pi] installing .pi/extensions/apexyard/"
    bash "$ROOT/bin/install-pi-adapter.sh" --target-dir "$ROOT/.pi/extensions" --root "$ROOT"
    if ! pi_adapter_valid_in "$ROOT"; then
      echo "ERROR: pi adapter ran but helper modules under $ROOT/.pi/extensions/apexyard/ are missing or invalid" >&2
      exit 1
    fi
    reconciled=$((reconciled + 1))
  fi

  # 5. Cursor (.cursor/hooks.json) — report only; never overwrite blindly.
  if [ -f "$ROOT/.cursor/hooks.json" ]; then
    echo "  [cursor] .cursor/hooks.json present (no change made)"
  fi

  if [ "$reconciled" -eq 0 ]; then
    echo "  No optional harness adapters detected or requested. Claude Code loads .claude/settings.json natively."
  fi
  if [ "$WITH_CODEX" = 1 ]; then
    check_codex_hook_trust
  fi
}

check_codex_hook_trust() {
  if ! command -v python3 >/dev/null 2>&1; then
    echo "ERROR: Codex hook readiness requires Python 3." >&2
    return 1
  fi
  python3 "$ROOT/harness-adapters/t3/codex_hook_readiness.py" "$ROOT"
}

do_check_codex_hooks() {
  guard_adapter_paths
  if ! bash "$ROOT/bin/sync-codex-adapter.sh" --check-installed --root "$ROOT" --target-root "$ROOT"; then
    echo "ERROR: Codex hook readiness requires an in-sync ApexYard Codex adapter." >&2
    return 1
  fi
  check_codex_hook_trust
}

do_check_providers() {
  local t3_state="missing"
  resolve_main_worktree_root

  if [ -L "$OUT" ]; then
    t3_state="unsafe (symlink)"
  elif [ -e "$OUT" ] && [ ! -f "$OUT" ]; then
    t3_state="unsafe (not a regular file)"
  elif [ -f "$OUT" ]; then
    if command -v jq >/dev/null 2>&1; then
      if [ "$WITH_AGY" = 1 ] || [ "$WITH_CODEX" = 1 ] || [ "$WITH_OPENCODE" = 1 ] || [ "$WITH_PI" = 1 ]; then
        TMP_FILE="$(mktemp "${TMPDIR:-/tmp}/apexyard-t3-prov.XXXXXX")"
        generate_t3_json > "$TMP_FILE"
        if diff -q "$TMP_FILE" "$OUT" >/dev/null 2>&1; then
          t3_state="in sync (import in T3 Code Settings -> Projects -> Actions to activate)"
        else
          t3_state="drifted or customized"
        fi
        rm -f "$TMP_FILE"
        TMP_FILE=""
      elif is_exact_apexyard_t3_json "$OUT"; then
        t3_state="in sync (import in T3 Code Settings -> Projects -> Actions to activate)"
      else
        t3_state="drifted or customized"
      fi
    else
      t3_state="present (jq missing, drift not checked)"
    fi
  fi

  echo "ApexYard T3 Code provider compatibility check"
  echo "Root: $ROOT"
  if [ "$MAIN_ROOT_STATUS" = "error" ]; then
    echo "Main Git worktree root: unresolved (git worktree list failed)"
  elif [ "$MAIN_ROOT_STATUS" = "bare" ]; then
    echo "Main Git worktree root: bare repository"
  elif [ "$MAIN_ROOT" != "$ROOT" ]; then
    echo "Main Git worktree root: $MAIN_ROOT"
  fi
  echo "t3.json: $t3_state"
  echo ""

  # Claude Code
  if [ -L "$ROOT/.claude/settings.json" ]; then
    echo "  [claude-code] unsafe (.claude/settings.json is a symlink)"
  elif [ -f "$ROOT/.claude/settings.json" ]; then
    if command -v jq >/dev/null 2>&1; then
      if ! jq -e 'type == "object"' "$ROOT/.claude/settings.json" >/dev/null 2>&1; then
        echo "  [claude-code] invalid JSON (.claude/settings.json)"
      elif jq -e '(.hooks.PreToolUse // []) | (type == "array" and length > 0)' "$ROOT/.claude/settings.json" >/dev/null 2>&1; then
        echo "  [claude-code] verified (.claude/settings.json has PreToolUse hooks) — runtime trust unverified."
      else
        echo "  [claude-code] present (.claude/settings.json has no PreToolUse hooks)"
      fi
    else
      echo "  [claude-code] present (.claude/settings.json exists; jq missing, hooks not verified)"
    fi
  else
    echo "  [claude-code] missing (.claude/settings.json)"
  fi

  # Codex
  if has_symlink_component "$ROOT/.agents" "$ROOT/.codex" "$ROOT/.agents/skills" \
    "$ROOT/.codex/agents" "$ROOT/.codex/hooks.json" "$ROOT/.codex/apexyard-adapter.json"; then
    echo "  [codex] unsafe (symlinked Codex adapter path)"
  elif codex_adapter_installed_in "$ROOT"; then
    if [ -f "$ROOT/bin/sync-codex-adapter.sh" ] \
      && bash "$ROOT/bin/sync-codex-adapter.sh" --check-installed --root "$ROOT" --target-root "$ROOT" >/dev/null 2>&1; then
      echo "  [codex] verified (in sync) — runtime hook trust unverified (/hooks or ~/.codex/hooks.json)."
    else
      echo "  [codex] drifted (run: bash bin/sync-codex-adapter.sh --reconcile-installed) — runtime hook trust unverified."
    fi
  elif [ -f "$ROOT/.codex/hooks.json" ]; then
    echo "  [codex] present (.codex/hooks.json exists, unverified ApexYard install)"
  elif [ "$MAIN_ROOT_STATUS" = "ok" ] && codex_adapter_installed_in "$MAIN_ROOT"; then
    echo "  [codex] main root wired, worktree missing — run --worktree-setup."
  else
    echo "  [codex] missing (run: bash bin/sync-codex-adapter.sh)."
  fi

  # opencode
  if has_symlink_component "$ROOT/.opencode" "$ROOT/.opencode/plugins" "$ROOT/.opencode/plugins/apexyard.ts" \
    "$ROOT/.opencode/apexyard" "$ROOT/.opencode/apexyard/index.ts" "$ROOT/.opencode/apexyard/gate-dispatcher.ts" \
    "$ROOT/.opencode/apexyard/resolve-ops-root.ts" "$ROOT/.opencode/apexyard/derive-gates.ts" \
    "$ROOT/.opencode/apexyard/derive-gates-core.ts"; then
    echo "  [opencode] unsafe (symlinked opencode adapter path)"
  elif [ -f "$ROOT/.opencode/plugins/apexyard/index.ts" ]; then
    echo "  [opencode] drifted (legacy in-tree layout runs gates twice; re-run bin/install-opencode-adapter.sh)."
  elif opencode_shim_valid_in "$ROOT"; then
    echo "  [opencode] verified (shim + all modules present) — run with --auto so commands reach gates."
  elif [ -e "$ROOT/.opencode/plugins/apexyard.ts" ] || [ -e "$ROOT/.opencode/apexyard" ]; then
    echo "  [opencode] drifted (incomplete modules or modified shim; re-run bin/install-opencode-adapter.sh)."
  elif [ "$MAIN_ROOT_STATUS" = "ok" ] && opencode_shim_valid_in "$MAIN_ROOT"; then
    echo "  [opencode] main root wired, worktree missing — run --worktree-setup."
  else
    echo "  [opencode] missing (run: bash bin/install-opencode-adapter.sh)."
  fi

  # pi
  if has_symlink_component "$ROOT/.pi" "$ROOT/.pi/extensions" "$ROOT/.pi/extensions/apexyard" \
    "$ROOT/.pi/extensions/apexyard/index.ts" "$ROOT/.pi/extensions/apexyard/gate-dispatcher.ts" \
    "$ROOT/.pi/extensions/apexyard/resolve-ops-root.ts" "$ROOT/.pi/extensions/apexyard/derive-gates.ts" \
    "$ROOT/.pi/extensions/apexyard/derive-gates-core.ts"; then
    echo "  [pi] unsafe (symlinked pi adapter path)"
  elif pi_adapter_valid_in "$ROOT"; then
    echo "  [pi] verified (all modules present) — headless requires -a/--approve."
  elif [ -e "$ROOT/.pi/extensions/apexyard" ]; then
    echo "  [pi] drifted (missing or non-regular helper module; re-run bin/install-pi-adapter.sh)."
  elif [ "$MAIN_ROOT_STATUS" = "ok" ] && pi_adapter_valid_in "$MAIN_ROOT"; then
    echo "  [pi] main root wired, worktree missing — run --worktree-setup."
  else
    echo "  [pi] missing (run: bash bin/install-pi-adapter.sh)."
  fi

  # Cursor
  if has_symlink_component "$ROOT/.cursor" "$ROOT/.cursor/hooks.json"; then
    echo "  [cursor] unsafe (symlinked Cursor adapter path)"
  elif [ -f "$ROOT/.cursor/hooks.json" ]; then
    if command -v jq >/dev/null 2>&1 \
      && jq -e '
        type == "object"
        and ((.hooks // {}) | type == "object")
        and ([(.hooks // {}) | to_entries[] | .value | arrays[] | objects | (.command? // empty) | strings | select(contains("cursor-session-pin.sh"))] | length > 0)
      ' "$ROOT/.cursor/hooks.json" >/dev/null 2>&1; then
      echo "  [cursor] verified overlay (.cursor/hooks.json) — IDE only; cursor-agent CLI ignores hooks."
    elif command -v jq >/dev/null 2>&1; then
      echo "  [cursor] present (.cursor/hooks.json, unrecognized or invalid JSON)"
    else
      echo "  [cursor] present (.cursor/hooks.json; jq missing, structure not verified)"
    fi
  else
    echo "  [cursor] missing (enable third-party configs, then run: bash bin/install-cursor-adapter.sh)."
  fi

  # agy
  if has_symlink_component "$ROOT/.agents" "$ROOT/.agents/hooks.json"; then
    echo "  [agy] unsafe (symlinked agy adapter path)"
  elif [ -f "$ROOT/.agents/hooks.json" ]; then
    if [ -f "$ROOT/bin/sync-agy-adapter.sh" ] \
      && bash "$ROOT/bin/sync-agy-adapter.sh" --check --root "$ROOT" >/dev/null 2>&1; then
      echo "  [agy] verified (in sync) — agy-hook.sh intentionally denies mcp_t3-code_* (AgDR-0325, AgDR-0355)."
    else
      echo "  [agy] drifted or unrecognized (.agents/hooks.json) — run: bash bin/sync-agy-adapter.sh."
    fi
  elif [ "$MAIN_ROOT_STATUS" = "ok" ] && [ -f "$MAIN_ROOT/.agents/hooks.json" ]; then
    echo "  [agy] main root wired, worktree missing — run --worktree-setup."
  else
    echo "  [agy] missing (run: bash bin/sync-agy-adapter.sh)."
  fi
}

do_install_workflows() {
  local default_dir="${T3CODE_HOME:-$HOME/.t3}/workflows"
  local dest="${WORKFLOWS_DIR:-${T3CODE_WORKFLOWS:-$default_dir}}"
  if [ ! -d "$WORKFLOW_SRC" ] || [ -L "$WORKFLOW_SRC" ]; then
    echo "ERROR: workflow template directory missing or symlinked: $WORKFLOW_SRC" >&2
    exit 1
  fi
  check_not_symlink "$dest" "workflows directory"
  if [ -e "$dest" ] && [ ! -d "$dest" ]; then
    echo "ERROR: workflows destination is not a directory: $dest" >&2
    exit 1
  fi

  # Pass 1: validate ALL allowlisted sources and destinations before writing any file.
  local base src target
  for base in $WORKFLOW_ALLOWLIST; do
    src="$WORKFLOW_SRC/$base"
    target="$dest/$base"
    if [ ! -f "$src" ] || [ -L "$src" ]; then
      echo "ERROR: expected allowlisted workflow template missing or symlinked: $src" >&2
      exit 1
    fi
    check_regular_or_absent "$target" "workflow target"
    if [ -f "$target" ] && ! cmp -s "$src" "$target" && [ "$FORCE" != 1 ]; then
      echo "ERROR: refusing to overwrite modified workflow file: $target (use --force to override)." >&2
      exit 1
    fi
  done

  mkdir -p "$dest"

  # Pass 2: write atomically via mktemp in destination directory.
  local installed=0 skipped=0
  for base in $WORKFLOW_ALLOWLIST; do
    src="$WORKFLOW_SRC/$base"
    target="$dest/$base"
    if [ -f "$target" ] && cmp -s "$src" "$target"; then
      echo "  [unchanged] $target"
      skipped=$((skipped + 1))
      continue
    fi
    TMP_FILE="$(mktemp "$dest/.apexyard-wf.tmp.XXXXXX")"
    cat "$src" > "$TMP_FILE"
    mv -f "$TMP_FILE" "$target"
    TMP_FILE=""
    echo "  [installed] $target"
    installed=$((installed + 1))
  done

  echo "T3 workflows: installed=$installed unchanged=$skipped dir=$dest"
  echo "Note: Workflows is a Labs feature in T3 Code (disabled by default); enable it in T3 Code settings."
}

case "$MODE" in
  sync) do_sync ;;
  check) do_check ;;
  clean) do_clean ;;
  worktree-setup) do_worktree_setup ;;
  check-codex-hooks) do_check_codex_hooks ;;
  check-providers) do_check_providers ;;
  install-workflows) do_install_workflows ;;
esac
