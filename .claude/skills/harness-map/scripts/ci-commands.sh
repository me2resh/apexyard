#!/usr/bin/env bash
# Print the build, test and lint commands that the CI configuration runs.
# Usage: ci-commands.sh <repo>
# Output: one tab-separated line per command: <kind> <command> <source file>.
# A kind with no command prints "<kind> unknown" and an empty source.
# Reads only .github/workflows/*.yml and *.yaml. Never guesses. See AgDR-0326.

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
      # Select CI workflows by file name or workflow name.
      identity="$(basename "$wf") $(sed -n 's/^name:[[:space:]]*//p' "$repo/$wf")"
      printf '%s\n' "$identity" | grep -Eiq '(^|[^a-z])(ci|build|test|tests|lint|check|checks|typecheck)([^a-z]|$)' || continue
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

# Classify each command. A setup line (install, download) is not a command.
classified=$(printf '%s\n' "$commands" | awk -F'\t' '
  NF < 2 { next }
  {
    c = tolower($1)
    if (c ~ /^[a-z_][a-z0-9_]*=/) next
    # Accept tool invocations. Do not classify query arguments as tools.
    if (c !~ /^(npm|npx|pnpm|yarn|bun|make|gmake|cargo|go|python|python3|poetry|uv|pipenv|bundle|bundler|dotnet|mvn|gradle|gradlew|bash|sh|pytest|jest|vitest|rspec|phpunit|tox|ctest|tsc|webpack|eslint|ruff|flake8|pylint|golangci-lint|shellcheck|rubocop|stylelint|markdownlint|markdownlint-cli2|tflint|hadolint|prettier)([ \t]|$)/ && c !~ /^\.\/(gradlew|mvnw|[^ ]*(test|build|lint|check)[^ ]*)([ \t]|$)/) next
    if (c ~ /(^|[^a-z])(install|apt-get|brew|curl|wget|choco|setup)([^a-z]|$)/) next
    # A line that starts with a shell word, such as the "test" builtin, is not a command to run.
    if (c ~ /^(echo|cd|export|set|source|if|fi|then|else|for|do|done|test|\[|git|patch|mkdir|cp|mv|rm|chmod|cat|jq|sed|awk|grep)([^a-z]|$)/) next
    # A keyword counts only after a separator, so "user@host.test" is not a test.
    kind = ""
    if (c ~ /(^|[ \t\/:"=-])(lint|eslint|ruff|flake8|pylint|golangci-lint|shellcheck|clippy|rubocop|stylelint|markdownlint|markdownlint-cli2|tflint|hadolint|vet)([^a-z]|$)/ || c ~ /(prettier|fmt|format)[^|;&]*--check/) kind = "lint"
    else if (c ~ /(^|[ \t\/:"=-])(test|tests|pytest|jest|vitest|rspec|phpunit|tox|ctest)([^a-z]|$)/) kind = "test"
    else if (c ~ /(^|[ \t\/:"=-])(build|compile|typecheck|type-check|tsc|webpack|bundle)([^a-z]|$)/) kind = "build"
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
