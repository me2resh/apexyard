#!/usr/bin/env bash
# Offline fixtures shared by the local-copy suites.
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_test-session-isolation.sh"
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
sb=$(mktemp -d)
sb=$(cd "$sb" && pwd -P)
trap 'rm -rf "$sb"' EXIT
export HOME="$sb/home" XDG_CONFIG_HOME="$sb/config" TMPDIR="$sb/tmp"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid GIT_TERMINAL_PROMPT=0
export APEXYARD_TELEMETRY=0
unset APEXYARD_OPS_ROOT APEXYARD_PORTFOLIO_ROOT APEXYARD_FRAMEWORK_REF GH_REPO GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
mkdir -p "$HOME" "$sb/tools" "$TMPDIR" "$sb/framework"
# Materialize committed framework assets, then add this track's current scripts.
git -C "$root" archive HEAD | tar -xf - -C "$sb/framework"
for file in bin/_lib-local-copy.sh bin/apexyard-copy-update.sh bin/apexyard-init-local.sh bin/update-files.sh .claude/skills/update/scripts/update.sh; do cp "$root/$file" "$sb/framework/$file"; done
mkdir -p "$sb/framework/.claude/skills"
git -C "$sb/framework" init -q
printf 'first\nsecond\nthird\n' > "$sb/framework/.claude/skills/update/local-copy-test.txt"
git -C "$sb/framework" add -- .
git -C "$sb/framework" -c core.hooksPath=/dev/null commit -qm fixture
git -C "$sb/framework" tag v6.1.0
export APEXYARD_FRAMEWORK_URL="file://$sb/framework.git" APEXYARD_GH="$sb/tools/gh"
export FAKE_ROOT="$sb" FAKE_GH_LOG="$sb/gh.log"
git clone -q --bare "$sb/framework" "$sb/framework.git"
# Git's URL rewrite keeps clone and push local while origins name the real slug.
printf '[url "%s/"]\n\tinsteadOf = https://github.com/acme/\n' "$sb" > "$sb/gitconfig"
export GIT_CONFIG_GLOBAL="$sb/gitconfig"
cat > "$APEXYARD_GH" <<'STUB'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
case "$1 $2" in
  'auth status') exit 0 ;;
  'api user') echo alice; exit 0 ;;
  'repo view')
    [ "${NO_ACCESS:-0}" != 1 ] || exit 1
    [ -d "$FAKE_ROOT/${3#*/}.git" ] || exit 1
    printf '{"nameWithOwner":"%s","isPrivate":%s,"defaultBranchRef":{"name":"main"}}\n' "$3" "${PRIVATE:-true}"
    exit 0 ;;
  'repo create') git init -q --bare "$FAKE_ROOT/${3#*/}.git"; git -C "$FAKE_ROOT/${3#*/}.git" symbolic-ref HEAD refs/heads/main; exit 0 ;;
  'repo clone') git clone -q "https://github.com/$3.git" "$4"; exit $? ;;
esac
if [ "$1" = api ]; then
  repo=${2#repos/}; repo=${repo%%/contents/*}; file=${2#*/contents/}
  git --git-dir="$FAKE_ROOT/${repo#*/}.git" show "HEAD:$file" 2>/dev/null
  exit $?
fi
exit 2
STUB
chmod +x "$APEXYARD_GH"
passed=0 failed=0
check() {
  local label=$1; shift
  if "$@"; then passed=$((passed + 1)); else echo "FAIL: $label"; failed=$((failed + 1)); fi
}
finish() { printf '%s passed, %s failed\n' "$passed" "$failed"; [ "$failed" -eq 0 ]; }
init_copy() {
  bash "$root/bin/apexyard" init --org acme --ref v6.1.0 --dir "$sb/new" "$@" > "$sb/init.out" 2>&1
}
if [ "${BASH_SOURCE[0]}" != "$0" ]; then return 0; fi
check 'init succeeds' init_copy
copy="$sb/new/apexyard"; portfolio="$sb/new/apexyard-portfolio"
check 'no remote' test -z "$(git -C "$copy" remote)"
check source test "$(git -C "$copy" config apexyard.source)" = "$APEXYARD_FRAMEWORK_URL"
check 'one private repo' test "$(grep -c '^repo create acme/apexyard-portfolio --private$' "$FAKE_GH_LOG")" = 1
check 'no source flag' test "$(grep -c -- '--source' "$FAKE_GH_LOG" || true)" = 0
check 'nine seed files' test "$(git -C "$portfolio" ls-tree -r --name-only HEAD | wc -l | tr -d ' ')" = 9
check 'pin committed' test "$(git -C "$portfolio" show HEAD:apexyard-portfolio.yaml | tail -1)" = 'framework_version: v6.1.0'
check 'layout and slug' jq -e '.install.layout == "local-copy" and .portfolio.repo == "acme/apexyard-portfolio"' "$copy/.claude/project-config.json" >/dev/null
check 'directory permission' grep -Fq "$portfolio" "$copy/.claude/settings.local.json"
check 'saved copy' test "$(cat "$XDG_CONFIG_HOME/apexyard/ops-root")" = "$copy"
check 'fresh state' grep -q 'Portfolio state: fresh' "$sb/init.out"
check 'framework anchor excluded' git -C "$copy" check-ignore -q .claude/framework-version
check 'hooks installed' test "$(git -C "$copy" config core.hooksPath)" = .githooks
finish
