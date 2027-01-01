#!/usr/bin/env bash
# Generate Codex-facing adapter files from the canonical .claude runtime.
#
# .claude remains the source of truth. This script emits Codex-facing skills,
# agents, and hook wiring while delegating every gate to the unmodified
# .claude/hooks/*.sh scripts.
#
# The adapter folders can also hold a person's own files. The script therefore
# owns single files, not folders: see AgDR-0344.

set -euo pipefail

SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK=0
CLEAN=0
RECONCILE_INSTALLED=0
CHECK_INSTALLED=0
CHECK_HOOKS=0
TARGET_ROOT=""

usage() {
  cat <<'USAGE'
Usage: bin/sync-codex-adapter.sh [--check] [--clean] [--reconcile-installed] [--check-installed] [--check-hooks] [--root <path>]

Generate Codex adapter files from .claude:
  .claude/skills   -> .agents/skills
  .claude/agents   -> .codex/agents/*.toml
  .claude/settings.json -> .codex/hooks.json (commands still exec .claude/hooks)

Options:
  --check       Do not write files; fail if generated output would differ.
  --clean       Remove .agents/skills and .codex before writing, including
                your own files there. Each file is named before removal.
                Other files under .agents/ stay in place.
  --reconcile-installed
                Refresh and verify an existing ApexYard Codex adapter. Silently
                do nothing when no manifest or complete legacy adapter exists.
  --check-installed
                Read-only staleness check for an existing ApexYard Codex
                adapter. Never writes; exits non-zero when the installed
                adapter's generated files drift from what .claude would generate.
                Silently exits 0 when no adapter is installed.
  --check-hooks Read-only check of the generated hooks.json against .claude/settings.json.
  --root PATH   Repository root to use instead of this script's parent.

Your own files stay. .codex/apexyard-adapter.json lists the generated files
with a hash each. A generated file that you changed, or an own file where a new
generated file must go, moves to .codex/apexyard-kept/ and is named. For an
adapter from an older release, a skill file that the script cannot identify
stays. The generated .codex/hooks.json and agents are always the ones in force.
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) CHECK=1 ;;
    --clean) CLEAN=1 ;;
    --reconcile-installed) RECONCILE_INSTALLED=1 ;;
    --check-installed) CHECK_INSTALLED=1 ;;
    --check-hooks) CHECK_HOOKS=1 ;;
    --root)
      [ "$#" -ge 2 ] || { echo "ERROR: --root requires a path" >&2; exit 2; }
      ROOT="$2"
      shift
      ;;
    --target-root)
      [ "$#" -ge 2 ] || { echo "ERROR: --target-root requires a path" >&2; exit 2; }
      TARGET_ROOT="$2"
      shift
      ;;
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

ROOT="$(cd "$ROOT" && pwd)"
[ -n "$TARGET_ROOT" ] && TARGET_ROOT="$(cd "$TARGET_ROOT" && pwd)" || TARGET_ROOT="$ROOT"
CLAUDE_DIR="$ROOT/.claude"

[ -d "$CLAUDE_DIR" ] || { echo "ERROR: .claude not found under $ROOT" >&2; exit 1; }
[ -f "$CLAUDE_DIR/settings.json" ] || { echo "ERROR: .claude/settings.json not found" >&2; exit 1; }

# Paths where the script writes, relative to $TARGET_ROOT. None can be a symlink.
# KEPT_DIR holds the copy of each file that the script must replace. Codex does
# not load skills, agents or hooks from it.
KEPT_DIR=".codex/apexyard-kept"
ADAPTER_OUTPUT_PATHS=(
  ".agents/skills"
  ".codex/agents"
  ".codex/hooks.json"
  ".codex/apexyard-adapter.json"
  "$KEPT_DIR"
)

assert_safe_output_paths() {
  local path rel
  for path in "$TARGET_ROOT/.agents" "$TARGET_ROOT/.codex"; do
    if [ -L "$path" ]; then
      echo "ERROR: refusing Codex adapter output through symlink: $path" >&2
      return 1
    fi
  done
  for rel in "${ADAPTER_OUTPUT_PATHS[@]}"; do
    if [ -L "$TARGET_ROOT/$rel" ]; then
      echo "ERROR: refusing Codex adapter output through symlink: $ROOT/$rel" >&2
      return 1
    fi
  done
}

# The generator deletes and replaces generated files. Reject symlinks before
# installation detection reads a manifest and before any mutation can escape
# the repository through an adapter root or critical child path.
assert_safe_output_paths || exit 1

codex_adapter_installed() {
  local manifest="$TARGET_ROOT/.codex/apexyard-adapter.json"
  if [ -f "$manifest" ] \
    && grep -qE '"adapter"[[:space:]]*:[[:space:]]*"apexyard-codex"' "$manifest"; then
    return 0
  fi

  [ -d "$TARGET_ROOT/.agents/skills" ] \
    && [ -d "$TARGET_ROOT/.codex/agents" ] \
    && [ -f "$TARGET_ROOT/.codex/hooks.json" ]
}

if [ "$RECONCILE_INSTALLED" = "1" ] && ! codex_adapter_installed; then
  exit 0
fi

if [ "$CHECK_INSTALLED" = "1" ] && ! codex_adapter_installed; then
  exit 0
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "ERROR: jq is required to generate TOML strings safely" >&2
  exit 1
fi

generate_hooks_json() {
  jq '
    def wrap_session:
      .command = ("APEXYARD_CODEX_SESSION_HOOK=" + (.command | @sh) +
        " bash -c " +
        ("input=$(cat); sid=$(printf \"%s\" \"$input\" | jq -r \".session_id // empty | select(type == \\\"string\\\")\"); if [ -n \"$sid\" ]; then export APEXYARD_SESSION_ID=\"$sid\"; fi; printf \"%s\" \"$input\" | bash -c \"$APEXYARD_CODEX_SESSION_HOOK\"" | @sh));
    def wrap_if_handler:
      if has("if") then
        (.if | capture("^(?<tool>[^()]+)\\((?<glob>.*)\\)$")) as $predicate
        | .command = (
            "APEXYARD_CODEX_HOOK_TOOL=" + ($predicate.tool | @sh) +
            " APEXYARD_CODEX_HOOK_GLOB=" + ($predicate.glob | @sh) +
            " APEXYARD_CODEX_ORIGINAL_HOOK=" + (.command | @sh) +
            " bash -c " +
            ("input=$(cat); tool=$(printf \"%s\" \"$input\" | jq -r \".tool_name // \\\"\\\"\"); cmd=$(printf \"%s\" \"$input\" | jq -r \".tool_input.command // \\\"\\\"\"); [ \"$tool\" = \"$APEXYARD_CODEX_HOOK_TOOL\" ] || exit 0; [[ \"$cmd\" == $APEXYARD_CODEX_HOOK_GLOB ]] || exit 0; printf \"%s\" \"$input\" | bash -c \"$APEXYARD_CODEX_ORIGINAL_HOOK\"" | @sh)
          )
        | del(.if)
      else
        del(.if)
      end;

    { hooks:
      (.hooks
       | with_entries(
           .value |= map(
             .hooks |= map(wrap_if_handler | wrap_session)
           )
         ))
    }
  ' "$CLAUDE_DIR/settings.json"
}

if [ "$CHECK_HOOKS" = 1 ]; then
  expected="$(generate_hooks_json)"
  installed="$TARGET_ROOT/.codex/hooks.json"
  if [ ! -f "$installed" ] || ! cmp -s "$installed" - <<<"$expected"; then
    echo "DRIFT: .codex/hooks.json is missing or differs from the generated ApexYard hooks." >&2
    exit 1
  fi
  exit 0
fi

TMPDIR=$(mktemp -d "${TMPDIR:-/tmp}/codex-adapter.XXXXXX")
trap 'rm -rf "$TMPDIR"' EXIT

OUT_AGENTS="$TMPDIR/.agents"
OUT_CODEX="$TMPDIR/.codex"
mkdir -p "$OUT_AGENTS" "$OUT_CODEX/agents"

rewrite_skill_paths() {
  perl -0pi -e '
    s/\.claude\/skills/.agents\/skills/g;
  ' "$@"
}

# Map a Claude model to a Codex model through the tier map in
# .claude/harness-models.json (AgDR-0294). Today only this adapter and
# bin/sync-agent-tiers.sh read that file. Schema 2: find the tier whose claude.model equals the label and
# print its codex.model. A schema 1 file ({"<label>": {"codex": ...}}) still
# works. A model with no tier, such as a routing override, prints unchanged.
# A missing file, tier, or 'codex' column also prints the label unchanged.
map_codex_model() {
  jq -r --arg l "$1" '
    ([(.tiers // {})[] | select(.claude.model == $l) | .codex.model // empty] | first)
    // (if (.[$l] | type) == "object" then .[$l].codex else null end)
    // $l
  ' "$CLAUDE_DIR/harness-models.json" 2>/dev/null \
    || printf '%s\n' "$1"
}

# Codex reasoning effort for one agent from the tier map: the agent's own
# effort, else its tier's codex.effort. Codex has no "max", so "max" becomes
# "xhigh". "inherit", a missing entry, or a schema 1 file print nothing.
map_codex_effort() {
  jq -r --arg a "$1" '
    ((.agents // {})[$a]) as $e
    | if ($e | type) != "object" then empty
      elif $e.effort == "inherit" then empty
      elif $e.effort == "max" then "xhigh"
      elif $e.effort != null then $e.effort
      else (.tiers[$e.tier].codex.effort // empty)
      end
  ' "$CLAUDE_DIR/harness-models.json" 2>/dev/null || true
}

copy_tree() {
  local src="$1" dst="$2"
  [ -d "$src" ] || return 0
  mkdir -p "$(dirname "$dst")"
  cp -R "$src" "$dst"
}

copy_tree "$CLAUDE_DIR/skills" "$OUT_AGENTS/skills"
mkdir -p "$OUT_AGENTS/skills"
generate_hooks_json > "$OUT_CODEX/hooks.json"

# Fail loud on a silent gate-hole (Rex, #838/#840): generate_hooks_json's jq
# filter is written to be matcher-agnostic (it walks every event/matcher
# group generically rather than selecting by name), so nothing in this
# generator drops a hook today. This assertion is the regression backstop —
# if a future edit to the jq filter above narrows it to a recognized-matcher
# allowlist (the way the Cursor generator's event-mapping table already
# does), a silently dropped hook becomes a build error here instead of a
# quietly-inert gate in .codex/hooks.json.
assert_hook_counts_match() {
  local source_count generated_count matchers
  source_count=$(jq '[.hooks[][].hooks[]] | length' "$CLAUDE_DIR/settings.json")
  generated_count=$(jq '[.hooks[][].hooks[]] | length' "$OUT_CODEX/hooks.json")
  if [ "$source_count" != "$generated_count" ]; then
    matchers=$(jq -r '
      [.hooks | to_entries[] | .key as $event | .value[] | "\($event):\(.matcher // "(none)"):\(.hooks | length)"]
      | join(", ")
    ' "$CLAUDE_DIR/settings.json")
    echo "ERROR: generated .codex/hooks.json carries $generated_count hook(s) but .claude/settings.json wires $source_count — a matcher group was silently dropped during generation." >&2
    echo "ERROR: source matcher groups (event:matcher:hookCount) were: $matchers" >&2
    exit 1
  fi
}
assert_hook_counts_match

while IFS= read -r -d '' generated_file; do
  rewrite_skill_paths "$generated_file"
done < <(find "$OUT_AGENTS" -type f -print0)

generate_agent_toml() {
  local src="$1"
  local name description model effort body dst
  dst="$OUT_CODEX/agents/$(basename "${src%.md}").toml"

  name=$(awk -F': ' '/^name: / { print $2; exit }' "$src")
  description=$(awk -F': ' '/^description: / { sub(/^description: /, ""); print; exit }' "$src")
  model=$(awk -F': ' '/^model: / { print $2; exit }' "$src")
  [ -n "$model" ] && model=$(map_codex_model "$model")
  effort=$(map_codex_effort "$(basename "${src%.md}")")
  body=$(awk 'BEGIN { front=0; body=0 } /^---$/ { front++; if (front == 2) { body=1; next } } body { print }' "$src")
  body=$(printf '%s\n' "$body" | perl -0pe '
    s/\.claude\/skills/.agents\/skills/g;
  ')

  {
    printf 'name = %s\n' "$(printf '%s' "$name" | jq -Rs .)"
    printf 'description = %s\n' "$(printf '%s' "$description" | jq -Rs .)"
    [ -n "$model" ] && printf 'model = %s\n' "$(printf '%s' "$model" | jq -Rs .)"
    [ -n "$effort" ] && printf 'model_reasoning_effort = %s\n' "$(printf '%s' "$effort" | jq -Rs .)"
    printf 'developer_instructions = %s\n' "$(printf '%s' "$body" | jq -Rs .)"
  } > "$dst"
}

if [ -d "$CLAUDE_DIR/agents" ]; then
  while IFS= read -r agent; do
    generate_agent_toml "$agent"
  done < <(find "$CLAUDE_DIR/agents" -maxdepth 1 -type f -name '*.md' | sort)
fi

if grep -R "$(printf '%s' "$ROOT" | sed 's/[.[\*^$()+?{}|]/\\&/g')" "$OUT_AGENTS" "$OUT_CODEX" >/dev/null 2>&1; then
  echo "ERROR: generated adapter contains an absolute path to $ROOT" >&2
  exit 1
fi

# Print "<path><TAB><sha256>" for each path on stdin, relative to $1. A symlink
# hashes its target text, so the script never reads through a link.
hash_paths() {
  perl -MDigest::SHA -e '
    use strict; use warnings;
    chdir $ARGV[0] or die "$ARGV[0]: $!\n";
    while (my $p = <STDIN>) {
      chomp $p;
      my $sha = Digest::SHA->new(256);
      if (-l $p) { $sha->add("link:" . readlink($p)); }
      elsif (-f $p) { $sha->addfile($p, "b"); }
      else { next; }
      print "$p\t", $sha->hexdigest, "\n";
    }
  ' "$1"
}

# Files and links under the given paths of folder $1, relative to it.
list_files() {
  (cd "$1" && shift && for path in "$@"; do
    if [ -e "$path" ]; then find "$path" \( -type f -o -type l \); fi
  done) | LC_ALL=C sort
}

list_files "$TMPDIR" .agents/skills .codex/agents .codex/hooks.json > "$TMPDIR/new-paths"
hash_paths "$TMPDIR" < "$TMPDIR/new-paths" > "$TMPDIR/new-list"

# The list from the last run. It stays empty for an older adapter. "yours" names
# the generated paths where a person's version stays.
MANIFEST="$TARGET_ROOT/.codex/apexyard-adapter.json"
: > "$TMPDIR/old-list"
: > "$TMPDIR/old-yours"
: > "$TMPDIR/held"
HAVE_OLD_LIST=0
if [ -f "$MANIFEST" ] && jq -e '.adapter == "apexyard-codex" and (.files | type) == "object"' "$MANIFEST" >/dev/null 2>&1; then
  HAVE_OLD_LIST=1
  jq -r '.files | to_entries[] | select(.value | type == "string") | "\(.key)\t\(.value)"' "$MANIFEST" > "$TMPDIR/old-list"
  if jq -e '(.yours // []) | type == "array" and all(.[]; type == "string")' "$MANIFEST" >/dev/null 2>&1; then
    jq -r '(.yours // [])[]' "$MANIFEST" > "$TMPDIR/old-yours"
  else
    echo "WARNING: \"yours\" in .codex/apexyard-adapter.json is not a list of paths. It is treated as empty." >&2
  fi
fi

# Gate files. The generated version is always the one in force: the hook wiring,
# and the agents, which include the reviewers. A version that differs is moved
# to the kept folder, never left in place.
is_gate_file() {
  case "$1" in
    .codex/hooks.json|.codex/agents/*) return 0 ;;
  esac
  return 1
}

# True when each folder above $1 is a real folder or absent, never a symlink.
parents_are_plain() {
  local rest="$1" path="$TARGET_ROOT"
  while [[ "$rest" == */* ]]; do
    path="$path/${rest%%/*}"
    rest="${rest#*/}"
    [ ! -L "$path" ] || return 1
    [ ! -e "$path" ] || [ -d "$path" ] || return 1
  done
}

# True when something is at the path, or a link or file blocks the way to it.
is_taken() {
  ! parents_are_plain "$1" || [ -e "$TARGET_ROOT/$1" ] || [ -L "$TARGET_ROOT/$1" ]
}

# True when the target already holds the generated file or link.
is_current() {
  local actual="$TARGET_ROOT/$1" expected="$TMPDIR/$1"
  parents_are_plain "$1" || return 1
  if [ -L "$expected" ]; then
    [ -L "$actual" ] && [ "$(readlink "$actual")" = "$(readlink "$expected")" ]
  else
    [ -f "$actual" ] && [ ! -L "$actual" ] && cmp -s "$expected" "$actual"
  fi
}

# True when the target still has the content that an earlier run generated.
is_unedited() {
  local listed now
  parents_are_plain "$1" || return 1
  listed=$(P="$1" awk -F'\t' '$1 == ENVIRON["P"] { print $2; exit }' "$TMPDIR/old-list")
  [ -n "$listed" ] || return 1
  now=$(printf '%s\n' "$1" | hash_paths "$TARGET_ROOT" | cut -f2)
  [ "$now" = "$listed" ]
}

# For an adapter with no list: find which files in the target an earlier version
# generated. Run this script on the .claude sources of earlier revisions from the
# framework's own git history, and keep the target files that match an output.
# Only this script runs: the history supplies data, never code. An older
# hooks.json does not match, and as a gate file it is replaced anyway. Without
# git history, only files equal to the present output are identified.
identify_older_files() {
  local rev sha done_shas=" " n=0 tags old prefix
  # Use history only when $ROOT is the top of its own repository. Never read the
  # history of a repository around it, or of one that the environment names.
  unset GIT_DIR GIT_WORK_TREE
  tags=$(git -C "$ROOT" tag --list 'v*' --sort=-v:refname 2>/dev/null | head -n 4 || true)
  list_files "$TARGET_ROOT" .agents/skills .codex/agents .codex/hooks.json \
    | hash_paths "$TARGET_ROOT" > "$TMPDIR/target-list"
  cp "$TMPDIR/new-list" "$TMPDIR/known"
  : > "$TMPDIR/old-list"
  if ! { prefix=$(git -C "$ROOT" rev-parse --show-prefix 2>/dev/null) && [ -z "$prefix" ]; }; then
    grep -xF -f "$TMPDIR/known" "$TMPDIR/target-list" > "$TMPDIR/old-list" || true
    return 0
  fi
  # The likely installed versions come first: the loop stops when each file in
  # the target is identified. An own file keeps the loop running to the end.
  for rev in "${APEXYARD_ADAPTER_PREVIOUS_REV:-}" "${tags%%$'\n'*}" ORIG_HEAD 'HEAD^1' $tags HEAD; do
    # Stop when each file in the target is identified.
    grep -qvxF -f "$TMPDIR/known" "$TMPDIR/target-list" || break
    [ -n "$rev" ] || continue
    sha=$(git -C "$ROOT" rev-parse --verify -q "$rev^{commit}" 2>/dev/null) || continue
    case "$done_shas" in *" $sha "*) continue ;; esac
    done_shas="$done_shas$sha "
    n=$((n + 1))
    # Sources and output both stay inside this run's temporary folder.
    old="$TMPDIR/rev$n"
    mkdir -p "$old/source" "$old/output"
    git -C "$ROOT" archive "$sha" .claude 2>/dev/null | tar -x -C "$old/source" 2>/dev/null || continue
    "$BASH" "$SELF" --root "$old/source" --target-root "$old/output" >/dev/null 2>&1 || continue
    list_files "$old/output" .agents/skills .codex/agents .codex/hooks.json \
      | hash_paths "$old/output" >> "$TMPDIR/known"
  done
  grep -xF -f "$TMPDIR/known" "$TMPDIR/target-list" > "$TMPDIR/old-list" || true
}

# Generated paths that the script must leave as they are.
find_held() {
  local rel
  : > "$TMPDIR/held"
  while IFS= read -r rel; do
    grep -qxF -- "$rel" "$TMPDIR/new-paths" || continue
    is_gate_file "$rel" && continue
    if is_taken "$rel" && ! is_current "$rel"; then
      printf '%s\n' "$rel" >> "$TMPDIR/held"
    fi
  done < "$TMPDIR/old-yours"
  [ "$HAVE_OLD_LIST" = "0" ] && [ "$1" = "write" ] || return 0
  while IFS= read -r rel; do
    is_gate_file "$rel" && continue
    if is_taken "$rel" && ! is_current "$rel" && ! is_unedited "$rel"; then
      printf '%s\n' "$rel" >> "$TMPDIR/held"
    fi
  done < "$TMPDIR/new-paths"
}

is_held() {
  grep -qxF -- "$1" "$TMPDIR/held"
}

report_held() {
  local rel
  while IFS= read -r rel; do
    echo "YOURS: $rel is not a version that the script can identify. It was left in place and can be out of date. To take the generated file, move or delete it, then run bin/sync-codex-adapter.sh" >&2
  done < "$TMPDIR/held"
}

# The manifest: each generated file that the script owns, and the held paths.
build_manifest() {
  local yours
  yours=$(jq -R . < "$TMPDIR/held" | jq -s .)
  awk -F'\t' -v f="$TMPDIR/held" 'BEGIN { while ((getline line < f) > 0) held[line] = 1 } !($1 in held)' "$TMPDIR/new-list" \
    | jq -Rn --argjson yours "$yours" '{
        adapter: "apexyard-codex",
        schema: 1,
        generated_from: ".claude",
        files: ([inputs | split("\t") | {(.[0]): .[1]}] | add // {})
      } + (if ($yours | length) > 0 then {yours: $yours} else {} end)' \
    > "$OUT_CODEX/apexyard-adapter.json"
}

# Listed paths that the new version no longer ships. The manifest is a file in
# the target, so accept only paths that the generator can write.
retired_paths() {
  cut -f1 "$TMPDIR/old-list" | while IFS= read -r rel; do
    case "/$rel/" in *//*|*/./*|*/../*) continue ;; esac
    case "$rel" in
      .agents/skills/*|.codex/agents/*|.codex/hooks.json) ;;
      *) continue ;;
    esac
    grep -qxF -- "$rel" "$TMPDIR/new-paths" || printf '%s\n' "$rel"
  done
}

# Fail when a generated file is missing or stale, or a retired one remains.
# A person's own files are not drift.
check_drift() {
  local rc=0 rel
  # Hash the target in one pass, then look closely at the differences only. This
  # check runs at SessionStart under a short time limit.
  hash_paths "$TARGET_ROOT" < "$TMPDIR/new-paths" > "$TMPDIR/target-new"
  {
    grep -vxF -f "$TMPDIR/target-new" "$TMPDIR/new-list" | cut -f1 || true
    while IFS= read -r rel; do
      parents_are_plain "$rel" || printf '%s\n' "$rel"
    done < "$TMPDIR/new-paths"
    echo ".codex/apexyard-adapter.json"
  } > "$TMPDIR/suspects"
  while IFS= read -r rel; do
    if is_held "$rel" || is_current "$rel"; then
      continue
    fi
    if [ -e "$TARGET_ROOT/$rel" ]; then
      echo "DRIFT: $rel differs from generated output; run bin/sync-codex-adapter.sh" >&2
    else
      echo "DRIFT: $rel is missing; run bin/sync-codex-adapter.sh" >&2
    fi
    rc=1
  done < "$TMPDIR/suspects"
  while IFS= read -r rel; do
    if parents_are_plain "$rel" && is_taken "$rel"; then
      echo "DRIFT: $rel is no longer generated; run bin/sync-codex-adapter.sh" >&2
      rc=1
    fi
  done < <(retired_paths)
  return "$rc"
}

# Move a file, link or folder out of the way and say where it went. The new name
# has no leading dot and ends in ".kept", so Codex does not load it.
KEPT_RUN=""
keep_aside() {
  local rel="$1" why="$2" kept
  if [ -z "$KEPT_RUN" ]; then
    mkdir -p "$TARGET_ROOT/$KEPT_DIR"
    KEPT_RUN=$(mktemp -d "$TARGET_ROOT/$KEPT_DIR/$(date +%Y%m%d-%H%M%S).XXXXXX")
  fi
  kept="$KEPT_RUN/${rel#.}.kept"
  mkdir -p "$(dirname "$kept")"
  mv "$TARGET_ROOT/$rel" "$kept"
  echo "KEPT: $rel $why. Your copy is now ${kept#"$TARGET_ROOT"/}" >&2
}

remove_retired() {
  local rel dir
  retired_paths > "$TMPDIR/retired"
  while IFS= read -r rel; do
    parents_are_plain "$rel" && is_taken "$rel" || continue
    if is_unedited "$rel"; then
      rm -f "$TARGET_ROOT/$rel"
    else
      keep_aside "$rel" "was changed after generation and is no longer shipped"
    fi
    # Drop folders that are now empty. A folder with other files stays.
    dir=$(dirname "$rel")
    while [ "$dir" != ".agents/skills" ] && [ "$dir" != ".codex/agents" ] && [ "$dir" != ".codex" ]; do
      rmdir "$TARGET_ROOT/$dir" 2>/dev/null || break
      dir=$(dirname "$dir")
    done
  done < "$TMPDIR/retired"
}

write_generated() {
  local rel target
  # Folders first, parents before children, so no write goes through a link.
  while IFS= read -r rel; do
    target="$TARGET_ROOT/$rel"
    parents_are_plain "$rel" || continue
    if [ -L "$target" ] || { [ -e "$target" ] && [ ! -d "$target" ]; }; then
      if grep -q "^$rel/" "$TMPDIR/held"; then
        continue
      fi
      keep_aside "$rel" "was where a generated folder must go"
    fi
    mkdir -p "$target"
  done < <(cd "$TMPDIR" && find .agents .codex -type d | LC_ALL=C sort)

  # The manifest goes last: after a failed run, the old list still applies.
  while IFS= read -r rel; do
    target="$TARGET_ROOT/$rel"
    if is_held "$rel" || is_current "$rel"; then
      continue
    fi
    if { [ -e "$target" ] || [ -L "$target" ]; } && ! is_unedited "$rel"; then
      keep_aside "$rel" "differs from the generated file and is not a known generated copy. The generated file takes its place"
    fi
    put_in_place "$TMPDIR/$rel" "$target"
  done < "$TMPDIR/new-paths"

  if ! is_current ".codex/apexyard-adapter.json"; then
    put_in_place "$OUT_CODEX/apexyard-adapter.json" "$MANIFEST"
  fi
}

# Copy under a temporary name, then rename. A stopped copy must not leave a
# half-written file that a later run would take for a person's own.
put_in_place() {
  local source="$1" target="$2" partial
  partial="$target.apexyard-tmp.$$"
  rm -f "$partial"
  cp -R "$source" "$partial"
  # mv would move into a link that points at a folder.
  [ ! -L "$target" ] || rm -f "$target"
  mv -f "$partial" "$target"
}

# Name each file of an older adapter that the script cannot identify. The held
# paths have their own message.
name_unidentified() {
  local rel
  cut -f1 "$TMPDIR/old-list" > "$TMPDIR/identified"
  list_files "$TARGET_ROOT" .agents/skills .codex/agents .codex/hooks .codex/rules \
    .codex/migrations .codex/registries .codex/project-config.defaults.json .codex/framework-version \
    | while IFS= read -r rel; do
      grep -qxF -- "$rel" "$TMPDIR/new-paths" && continue
      grep -qxF -- "$rel" "$TMPDIR/identified" && continue
      case "$rel" in
        .agents/skills/*)
          echo "LEFT IN PLACE: $rel (not identified as generated)" >&2 ;;
        .codex/agents/*)
          echo "LEFT IN PLACE: $rel (not identified as generated. Codex can still load this agent. Delete it if you did not write it)" >&2 ;;
        *)
          echo "LEFT IN PLACE: $rel (ApexYard does not generate it now, and the generated hooks do not use it)" >&2 ;;
      esac
    done
}

find_held read
build_manifest

if [ "$CHECK" = "1" ] || [ "$CHECK_INSTALLED" = "1" ]; then
  report_held
  rc=0
  check_drift || rc=1
  exit "$rc"
fi

if [ "$RECONCILE_INSTALLED" = "1" ] && check_drift 2>/dev/null; then
  report_held
  exit 0
fi

if [ "$CLEAN" = "1" ]; then
  # Remove only the Codex-owned path under .agents/. Other harnesses keep
  # files there, for example agy's .agents/hooks.json (AgDR-0325).
  list_files "$TARGET_ROOT" .agents/skills .codex | while IFS= read -r rel; do
    echo "REMOVING (--clean): $rel" >&2
  done
  rm -rf "$TARGET_ROOT/.agents/skills" "$TARGET_ROOT/.codex"
  : > "$TMPDIR/old-list"
  : > "$TMPDIR/old-yours"
  HAVE_OLD_LIST=1
fi

mkdir -p "$TARGET_ROOT/.agents" "$TARGET_ROOT/.codex"
if [ "$HAVE_OLD_LIST" = "0" ]; then
  identify_older_files
  name_unidentified
fi
find_held write
build_manifest
report_held
remove_retired
write_generated

if [ "$RECONCILE_INSTALLED" = "1" ]; then
  # The list now matches the new manifest, so check against it.
  : > "$TMPDIR/old-list"
  check_drift || exit 1
  echo "Reconciled installed Codex adapter from .claude."
  exit 0
fi

echo "Generated Codex adapter from .claude:"
echo "  .agents/skills"
echo "  .codex/agents"
echo "  .codex/hooks.json"
echo "  .codex/apexyard-adapter.json"
