#!/usr/bin/env bash
# shellcheck disable=SC2034  # The scripts that source this file use these values.
# Shared helpers for the /harness-map scripts. Source this file. Do not execute it.
# Bash 3.2 safe. Portable to BSD and GNU tools. See AgDR-0326.

HM_SCRIPT_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HM_OPS_ROOT=$(CDPATH='' cd "$HM_SCRIPT_DIR/../../../.." && pwd)
# shellcheck disable=SC1091
. "$HM_OPS_ROOT/bin/_lib-kb.sh"

HM_BEGIN='<!-- harness-map:begin -->'
HM_END='<!-- harness-map:end -->'
HM_ARCH='docs/harness-map/architecture.md'
HM_AREAS='docs/harness-map/areas'
HM_STALE_DAYS=30
HM_ACTIVE_COMMITS=10
HM_LARGE_FILES=500
HM_AGENTS_MAX_LINES=200

# hm_safe_target <repo> <rel>: call before every write, mkdir and rm in a
# target repo. Refuses (prints why, returns 1) when <rel> or an existing
# parent folder is a symlink, or when the path leaves the physical repo
# root. A hostile repo must not redirect a map write outside itself.
hm_safe_target() {
  if kb_path_inside "$1" "$2"; then
    return 0
  fi
  echo "harness-map: refused to write $2: the path is a symlink, has a symlinked folder, or leaves the repo. Nothing was written." >&2
  return 1
}

# hm_safe_read <repo> <rel>: true when <rel> is a regular file that stays
# inside the repo with no symlink on its path. Readers skip any other file,
# so a repo cannot pull outside file content into its map.
hm_safe_read() {
  [ -f "$1/$2" ] && kb_path_inside "$1" "$2"
}

# Today as YYYY-MM-DD. HARNESS_MAP_TODAY overrides the clock for tests.
hm_today() {
  if [ -n "${HARNESS_MAP_TODAY:-}" ]; then
    printf '%s\n' "$HARNESS_MAP_TODAY"
  else
    kb_today
  fi
}

# True when $1 is a YYYY-MM-DD string.
hm_is_date() {
  case "$1" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) return 0 ;;
  esac
  return 1
}

# True when date $1 is before date $2. Both are YYYY-MM-DD.
hm_date_before() {
  [ "$(printf '%s\n%s\n' "$1" "$2" | LC_ALL=C sort | head -n 1)" = "$1" ] && [ "$1" != "$2" ]
}

# Body of the "## <heading>" section in a file, without the heading line.
# Stops at the next "## " heading or at the harness-map end marker.
# Leading and trailing blank lines are removed.
hm_section() {
  local file=$1 heading=$2
  [ -f "$file" ] || return 0
  awk -v h="## $heading" -v endm="$HM_END" '
    $0 == h { on = 1; next }
    on && (/^## / || $0 == endm) { exit }
    on { buf[++n] = $0 }
    END {
      s = 1; while (s <= n && buf[s] ~ /^[[:space:]]*$/) s++
      e = n; while (e >= s && buf[e] ~ /^[[:space:]]*$/) e--
      for (i = s; i <= e; i++) print buf[i]
    }
  ' "$file"
}

# Path list of tracked and untracked (not ignored) files in a repo.
hm_repo_files() {
  local repo=$1
  if git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
    git -C "$repo" ls-files --cached --others --exclude-standard
  else
    (cd "$repo" && find . -type f ! -path './.git/*' | sed 's|^\./||')
  fi
}

# Number of source files: every file except docs, text and image assets.
hm_source_file_count() {
  hm_repo_files "$1" | awk '
    tolower($0) ~ /\.(md|mdx|txt|rst|png|jpg|jpeg|gif|svg|ico|webp|pdf|lock)$/ { next }
    { n++ }
    END { print n + 0 }
  '
}

# Harness config folders that exist in the repo. One folder per line.
hm_harness_folders() {
  local repo=$1 d
  for d in .claude .cursor; do
    [ -d "$repo/$d" ] && printf '%s\n' "$d"
  done
  return 0
}

# Head commit as a short SHA, or "unknown" outside git.
hm_head() {
  git -C "$1" rev-parse --short HEAD 2>/dev/null || printf '%s\n' unknown
}
