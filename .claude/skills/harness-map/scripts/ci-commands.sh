#!/usr/bin/env bash
# Print the build, test and lint commands that the CI configuration runs.
# Usage: ci-commands.sh <repo>
# Output: one tab-separated line per command: <kind> <command> <source file>.
# A kind with no command prints "<kind> unknown" and an empty source.
# Reads every .github/workflows/*.yml and *.yaml file. Never guesses.
# Skips release, deploy, publish, stale, labeler, dependabot and auto-merge
# workflows, unless the name also has a build, test or CI word. See AgDR-0326.

set -u

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "$0")" && pwd)/_lib.sh"

repo=${1:-}
if [ -z "$repo" ] || [ ! -d "$repo" ]; then
  echo "usage: ci-commands.sh <repo>" >&2
  exit 2
fi

workflows=$(cd "$repo" && find .github/workflows -maxdepth 1 -type f \( -name '*.yml' -o -name '*.yaml' \) 2>/dev/null | sed 's|^\./||' | LC_ALL=C sort)

commands=""
if [ -n "$workflows" ]; then
  commands=$(
    while IFS= read -r wf; do
      [ -n "$wf" ] || continue
      # Skip a symlink or a path that leaves the repo (AgDR-0326).
      hm_safe_read "$repo" "$wf" || continue
      # Read every workflow. Skip one whose purpose is not build or test.
      # Judge that by the file name and the workflow name. A workflow with
      # no build, test or lint step adds no command.
      identity="$(basename "$wf") $(sed -n 's/^name:[[:space:]]*//p' "$repo/$wf")"
      # A build, test or CI word in the name keeps the workflow, so
      # "Build and Deploy" and ci-release.yml are still read.
      if printf '%s\n' "$identity" | grep -Eiq '(^|[^a-z])(release|deploy|publish|stale|labeler|dependabot|auto-merge|automerge)' &&
        ! printf '%s\n' "$identity" | grep -Eiq '(^|[^a-z])(ci|build|test|tests|lint|check|checks|typecheck)([^a-z]|$)'; then
        continue
      fi
      awk -v src="$wf" -v q="'" '
        function indent(s) { match(s, /^[ \t]*/); return RLENGTH }
        function emit(cmd) {
          sub(/^[ \t]+/, "", cmd)
          sub(/[ \t]+$/, "", cmd)
          sub(/[ \t]*\\$/, "", cmd)
          if (cmd ~ /^"/ && cmd ~ /"$/) cmd = substr(cmd, 2, length(cmd) - 2)
          if (length(cmd) >= 2 && substr(cmd, 1, 1) == q && substr(cmd, length(cmd), 1) == q) cmd = substr(cmd, 2, length(cmd) - 2)
          if (cmd == "" || cmd ~ /^#/) return
          print cmd "\t" src
        }
        block {
          if ($0 ~ /^[ \t]*$/) next
          if (indent($0) > key_indent) { emit($0); next }
          block = 0
        }
        /^[ \t]*(-[ \t]+)?run:/ {
          key_indent = indent($0)
          v = $0
          sub(/^[ \t]*(-[ \t]+)?run:[ \t]*/, "", v)
          if (v ~ /^[|>][-+]?[ \t]*$/ || v == "") { block = 1; next }
          emit(v)
        }
      ' "$repo/$wf"
    done <<EOF
$workflows
EOF
  )
fi

# Classify each command. Strip leading NAME=value assignments first.
# Drop setup noise. Keep a build, test or lint verb, including a
# repo-relative script with or without ./.
classified=$(printf '%s\n' "$commands" | awk -F'\t' -v q="'" '
  function strip_env(s,   rest, c, i) {
    while (match(s, /^[A-Za-z_][A-Za-z0-9_]*=/)) {
      rest = substr(s, RLENGTH + 1)
      if (rest == "") { s = ""; break }
      c = substr(rest, 1, 1)
      if (c == "\"" || c == q) {
        i = index(substr(rest, 2), c)
        if (i < 1) break
        rest = substr(rest, i + 2)
      } else if (c != " " && c != "\t") {
        if (!match(rest, /^[^ \t]+/)) break
        rest = substr(rest, RLENGTH + 1)
      }
      sub(/^[ \t]+/, "", rest)
      if (length(rest) >= length(s)) break
      s = rest
    }
    return s
  }
  function is_noise(seg,   low, w1, w2) {
    low = tolower(seg)
    w1 = low
    sub(/[ \t].*$/, "", w1)
    w2 = low
    sub(/^[^ \t]+[ \t]+/, "", w2)
    sub(/[ \t].*$/, "", w2)
    if (w1 ~ /^(echo|cd|mkdir|export|cat|ls|set|checkout|pushd|popd|source|true|false|git|gh|jq|sed|awk|grep|cp|mv|rm|chmod|patch)$/) return 1
    if (w1 == "[" || w1 == "if" || w1 == "fi" || w1 == "then" || w1 == "else" || w1 == "for" || w1 == "do" || w1 == "done" || w1 == "test") return 1
    if (w1 ~ /^(checkout|cache)$/ || w2 ~ /^(checkout|cache)$/) return 1
    if (low ~ /^(npm|pnpm|yarn|bun)[ \t]+(ci|install)([ \t]|$)/) return 1
    if (low ~ /^(pip|pip3|pipx)[ \t]+install([ \t]|$)/) return 1
    if (low ~ /^(python|python3)[ \t]+-m[ \t]+pip[ \t]+install([ \t]|$)/) return 1
    if (low ~ /^(apt-get|apt|brew|choco|curl|wget)([ \t]|$)/) return 1
    return 0
  }
  # A keyword counts only after a separator, so "user@host.test" is not a test.
  function tok_kind(tok,   t) {
    t = tolower(tok)
    if (t ~ /(^|[ \t\/:"=-])(lint|eslint|ruff|flake8|pylint|golangci-lint|shellcheck|clippy|rubocop|stylelint|markdownlint|markdownlint-cli2|tflint|hadolint|vet)([^a-z]|$)/) return "lint"
    if (t ~ /(^|[ \t\/:"=-])(test|tests|pytest|jest|vitest|rspec|phpunit|tox|ctest)([^a-z]|$)/) return "test"
    if (t ~ /(^|[ \t\/:"=-])(build|compile|typecheck|type-check|tsc|webpack|bundle)([^a-z]|$)/) return "build"
    return ""
  }
  function note(k) {
    if (k == "lint") lint_hit = 1
    else if (k == "test") test_hit = 1
    else if (k == "build") build_hit = 1
  }
  function classify_segment(seg,   n, i, tok, tl, k, toks) {
    if (tolower(seg) ~ /(prettier|fmt|format)[^|;&]*--check/) lint_hit = 1
    n = split(seg, toks, /[ \t]+/)
    for (i = 1; i <= n; i++) {
      tok = toks[i]
      if (tok == "") continue
      tl = tolower(tok)
      if (tl == "run" || tl == "-m" || tl == "--module") continue
      if (tl ~ /^-/) {
        k = tok_kind(tok)
        if (k != "") note(k)
        else if (i < n && toks[i + 1] !~ /^-/) i++
        continue
      }
      note(tok_kind(tok))
    }
  }
  function line_kind(orig,   s, n, i, seg, any, segs) {
    s = strip_env(orig)
    if (s == "") return ""
    lint_hit = 0
    test_hit = 0
    build_hit = 0
    any = 0
    n = split(s, segs, /&&|\|\||;/)
    for (i = 1; i <= n; i++) {
      seg = segs[i]
      sub(/^[ \t]+/, "", seg)
      sub(/[ \t]+$/, "", seg)
      seg = strip_env(seg)
      sub(/^sudo[ \t]+/, "", seg)
      if (seg == "") continue
      if (is_noise(seg)) continue
      any = 1
      classify_segment(seg)
    }
    if (any == 0) return ""
    if (lint_hit) return "lint"
    if (test_hit) return "test"
    if (build_hit) return "build"
    return ""
  }
  NF < 2 { next }
  {
    kind = line_kind($1)
    if (kind == "") next
    key = kind SUBSEP $1
    if (key in seen) next
    seen[key] = 1
    count[kind]++
    if (count[kind] > 3) next
    print kind "\t" $1 "\t" $2
  }
')

for kind in build test lint; do
  lines=$(printf '%s\n' "$classified" | awk -F'\t' -v k="$kind" '$1 == k')
  if [ -n "$lines" ]; then
    printf '%s\n' "$lines"
  else
    printf '%s\tunknown\t\n' "$kind"
  fi
done
