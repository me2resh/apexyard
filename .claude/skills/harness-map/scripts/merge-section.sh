#!/usr/bin/env bash
# Merge generated text into the harness-map marked section of a file.
# Usage: merge-section.sh <file> <content-file> [<new-file-heading>] [<repo-root>]
#
# - No file: write the heading line (when given), a blank line, and the
#   marked section.
# - File with one marked section: replace only the text between the markers.
# - File with no markers: append a blank line and the marked section.
# - Any other marker layout: change nothing and exit 3.
# - <file> is a symlink, has a symlinked folder, or leaves <repo-root>
#   (default: the folder of <file>): change nothing and exit 5.
# Text outside the markers never changes. See AgDR-0326.

set -u

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "$0")" && pwd)/_lib.sh"

file=${1:-}
content=${2:-}
heading=${3:-}
root=${4:-}
if [ -z "$file" ] || [ -z "$content" ] || [ ! -f "$content" ]; then
  echo "usage: merge-section.sh <file> <content-file> [<new-file-heading>] [<repo-root>]" >&2
  exit 2
fi
[ -n "$root" ] || root=$(dirname "$file")
root=${root%/}
case "$file" in
  "$root"/*) rel=${file#"$root"/} ;;
  *) echo "merge-section: $file is not inside $root." >&2; exit 5 ;;
esac
hm_safe_target "$root" "$rel" || exit 5

tmp=$(mktemp "${TMPDIR:-/tmp}/harness-map-merge.XXXXXX") || exit 1
trap 'rm -f "$tmp"' EXIT

write_section() {
  printf '%s\n' "$HM_BEGIN"
  cat "$content"
  printf '%s\n' "$HM_END"
}

if [ ! -e "$file" ]; then
  {
    if [ -n "$heading" ]; then
      printf '%s\n\n' "$heading"
    fi
    write_section
  } > "$tmp"
else
  begins=$(grep -cxF "$HM_BEGIN" "$file" || true)
  ends=$(grep -cxF "$HM_END" "$file" || true)
  if [ "$begins" = 0 ] && [ "$ends" = 0 ]; then
    cat "$file" > "$tmp"
    # Add a newline only when the last line has none. The original bytes stay first.
    if [ -s "$file" ] && [ "$(tail -c 1 "$file" | od -An -c | tr -d ' ')" != '\n' ]; then
      printf '\n' >> "$tmp"
    fi
    if [ -s "$file" ]; then
      printf '\n' >> "$tmp"
    fi
    write_section >> "$tmp"
  elif [ "$begins" = 1 ] && [ "$ends" = 1 ]; then
    bline=$(grep -nxF "$HM_BEGIN" "$file" | cut -d: -f1)
    eline=$(grep -nxF "$HM_END" "$file" | cut -d: -f1)
    if [ "$bline" -ge "$eline" ]; then
      echo "merge-section: $file: the end marker comes before the begin marker. Fix the markers by hand." >&2
      exit 3
    fi
    {
      head -n "$bline" "$file"
      cat "$content"
      # Keep every byte from the end marker to the end of the file.
      tail -n "+$eline" "$file"
    } > "$tmp"
  else
    echo "merge-section: $file: found $begins begin and $ends end markers. Expected one of each. Fix the markers by hand." >&2
    exit 3
  fi
fi

if [ -f "$file" ] && cmp -s "$tmp" "$file"; then
  exit 0
fi
hm_safe_target "$root" "$rel" || exit 5
mkdir -p "$(dirname "$file")"
cat "$tmp" > "$file"
