#!/usr/bin/env bash
# Shared by the apexyard init scripts. Bash 3.2.

# A broken input must not loop, so each question has this many tries.
ASK_TRIES=3

ask_lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# Ask a yes or no question. $1 is the full prompt, $2 the answer for Enter.
# Returns 0 for yes, 1 for no, 2 at end of input, 3 with no clear answer.
ask_yes() {
  local prompt=$1 default=$2 reply try=0
  while [ "$try" -lt "$ASK_TRIES" ]; do
    printf '%s ' "$prompt" >&2
    reply=''
    # A last line with no newline is still an answer.
    IFS= read -r reply || [ -n "$reply" ] || return 2
    case "$(ask_lower "${reply:-$default}")" in
      y|yes) return 0 ;;
      n|no) return 1 ;;
    esac
    try=$((try + 1))
    echo 'Please answer y or n (yes or no).' >&2
  done
  return 3
}

# Clone a release tag. A good clone of an annotated tag prints a "not a commit"
# warning and the detached HEAD advice. Hide only those. Show all other output,
# and all output of a failed clone.
clone_tag() {
  local messages
  if ! messages=$(git -c advice.detachedHead=false clone -q "$@" 2>&1); then
    printf '%s\n' "$messages" >&2
    return 1
  fi
  printf '%s\n' "$messages" | sed -e '/^warning: refs\/tags\/.* is not a commit!$/d' -e '/^$/d' >&2
}
