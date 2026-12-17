#!/bin/bash
# Prove the local-copy resolver and guards without network access.
# Variables in bash -c scripts expand in the child shell.
# shellcheck disable=SC2016
set -u
# shellcheck source=/dev/null
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
PASS=0 FAIL=0
mkdir -p "$tmp/stubs"
printf '#!/bin/bash\nexit 1\n' > "$tmp/stubs/gh"
chmod +x "$tmp/stubs/gh"
export APEXYARD_GH="$tmp/stubs/gh"
export PATH="$tmp/stubs:$PATH"
ops="$tmp/apexyard"
portfolio="$tmp/portfolio"
mkdir -p "$ops/.claude" "$ops/sub" "$portfolio" "$tmp/outside"
cp -R "$ROOT/.claude/hooks" "$ops/.claude/"
cp "$ROOT/.claude/project-config.defaults.json" "$ops/.claude/"
mkdir -p "$ops/.claude/skills/preflight" "$ops/bin"
cp "$ROOT/.claude/skills/preflight/preflight.sh" "$ops/.claude/skills/preflight/"
cp "$ROOT/bin/"*.sh "$ops/bin/"
touch "$ops/.apexyard-fork"
git init -q "$ops"
git init -q "$portfolio"
git init -q --bare "$tmp/framework.git"
git -C "$ops" config apexyard.source "$tmp/framework.git"
git -C "$portfolio" remote add origin https://github.com/acme/portfolio.git
printf 'projects:\n  - name: secretwidget\n    repo: acme/secretwidget\n    workspace: workspace/secretwidget\n' > "$portfolio/apexyard.projects.yaml"
printf 'framework_version: v6.1.0\n' > "$portfolio/apexyard-portfolio.yaml"
printf 'v6.1.0\n' > "$ops/.claude/framework-version"
config() {
  printf '{"install":{"layout":"local-copy"},"portfolio":{"repo":"%s","registry":"../portfolio/apexyard.projects.yaml"},"leak_protection":{"public_framework_repos":["custom/framework"]}}\n' "$1" > "$ops/.claude/project-config.json"
}
config acme/portfolio
check() {
  local label=$1 expected=$2
  shift 2
  [ ! -f "$tmp/output" ] || cp "$tmp/output" "$tmp/last"
  rc=0
  "$@" > "$tmp/output" 2>&1 || rc=$?
  if [ "$rc" -eq "$expected" ]; then
    echo "PASS: $label"; PASS=$((PASS + 1))
  else
    echo "FAIL: $label ($rc, expected $expected)"; cat "$tmp/output"; FAIL=$((FAIL + 1))
  fi
}
resolve() { (cd "$tmp/outside" && bash -c '. "$1/.claude/hooks/_lib-ops-repo.sh"; ops_repo "$1"' _ "$ops"); }
hook() {
  local command=$1 dir=${2:-$ops}
  (cd "$dir" && jq -n --arg c "$command" '{tool_input:{command:$c}}' | bash "$ops/.claude/hooks/block-ambient-tracker-repo.sh")
}
check 'resolver portfolio' 0 resolve
check 'resolver prints only slug' 0 bash -c '[ "$(cat "$1")" = acme/portfolio ]' _ "$tmp/last"
config ''
check 'resolver missing portfolio.repo' 1 resolve
check 'resolver error is one line' 0 bash -c '[ "$(wc -l < "$1")" -eq 1 ]' _ "$tmp/last"
config acme/other
check 'resolver mismatched clone' 1 resolve
config custom/framework
git -C "$portfolio" remote set-url origin https://github.com/custom/framework.git
check 'resolver public framework' 1 resolve
config me2resh/apexyard
jq 'del(.leak_protection.public_framework_repos)' "$ops/.claude/project-config.json" > "$tmp/config"
mv "$tmp/config" "$ops/.claude/project-config.json"
git -C "$portfolio" remote set-url origin https://github.com/me2resh/apexyard.git
check 'resolver default public framework' 1 resolve
config acme/portfolio
git -C "$portfolio" remote set-url origin https://github.com/acme/portfolio.git
check 'resolver set empty GH_REPO' 1 env GH_REPO= bash -c '. "$1/.claude/hooks/_lib-ops-repo.sh"; ops_repo "$1"' _ "$ops"
git -C "$ops" remote add upstream "$tmp/framework.git"
check 'resolver remote' 1 resolve
for command in 'gh issue create' 'gh label create' 'gh release list' 'gh api repos/{owner}/{repo}/labels' 'gh api repos/:owner/:repo/issues -f title=x' 'gh api graphql -F owner={owner} -f query=x' 'gh api graphql --raw-field value={other}' 'gh issue list --repo' 'gh issue list --repo=' 'gh issue list --repo ""' 'gh issue list --body "--repo x/y"' 'gh issue list --repo -x' 'gh api graphql --field "owner={owner}"' 'gh api graphql -f "owner={custom}"'; do
  check "blocks $command" 2 hook "$command"
done
for command in 'gh auth status' 'gh help' 'gh version' 'gh --version' 'gh issue create --repo acme/portfolio' 'gh label list -R acme/portfolio' 'gh label list -Racme/portfolio' 'gh issue list --repo="acme/portfolio"' 'gh issue list --repo "acme/portfolio"' 'gh api user'; do
  check "allows $command" 0 hook "$command"
done
check 'allows continued explicit repo' 0 hook $'gh issue list \\\n --repo acme/portfolio'
cp "$ops/.claude/project-config.json" "$tmp/good-config"
printf 'invalid\n' >> "$ops/.claude/project-config.json"
check 'unreadable config blocks' 2 hook 'gh auth status'
check 'unreadable config resolver refuses' 1 resolve
cp "$tmp/good-config" "$ops/.claude/project-config.json"
check 'remote blocks subdirectory' 2 hook 'gh release list' "$ops/sub"
check 'cd prefix enters local copy' 2 hook "cd '$ops/sub' && gh release list" "$tmp/outside"
check 'cd prefix leaves local copy' 0 hook "cd '$tmp/outside' && gh release list"
check 'session remote warns' 0 bash "$ops/.claude/hooks/check-framework-drift.sh"
check 'session names remote fix' 0 grep -q 'remote remove' "$tmp/last"
check 'doctor fails unsafe' 2 bash "$ops/.claude/skills/preflight/preflight.sh" --path "$ops"
git -C "$ops" remote remove upstream
check 'GH_REPO inline outside root' 2 hook 'GH_REPO=x/y gh label list' "$ops/sub"
check 'GH_REPO export outside root' 2 hook "export GH_REPO=x/y; cd '$tmp/outside'; gh release list"
check 'GH_REPO environment outside root' 2 env GH_REPO=x/y APEXYARD_OPS_DISABLE_PIN= CLAUDE_CODE_SESSION_ID=local-copy-test APEXYARD_OPS_PIN_DIR="$tmp/pins" bash -c 'mkdir -p "$4"; printf "%s\n" "$1" > "$4/ops-root-local-copy-test"; cd "$2"; jq -n '\''{tool_input:{command:"gh release list"}}'\'' | bash "$3"' _ "$ops" "$tmp/outside" "$ops/.claude/hooks/block-ambient-tracker-repo.sh" "$tmp/pins"
# The legacy ticket check still applies in a managed clone in this session.
managed="$ops/workspace/secretwidget"
mkdir -p "$managed"
git init -q --template= "$managed"
git -C "$managed" remote add origin https://github.com/acme/other.git
printf 'repo=acme/secretwidget\n' > "$managed/.git/apexyard-ticket"
check 'local-copy managed clone blocks mismatched ticket repo' 2 hook 'gh pr create' "$managed"
check 'legacy ticket check names explicit repo' 0 grep -q 'active ticket' "$tmp/last"
check 'session GH_REPO warns' 0 env GH_REPO= bash "$ops/.claude/hooks/check-framework-drift.sh"
check 'session names GH_REPO fix' 0 grep -q 'Unset GH_REPO' "$tmp/last"
printf 'v6.0.1\n' > "$ops/.claude/framework-version"
check 'session pin mismatch warns' 0 bash "$ops/.claude/hooks/check-framework-drift.sh"
check 'session names update' 0 grep -q 'apexyard update' "$tmp/last"
# A local-copy warning must not skip the existing file-drift check.
cp "$ops/bin/update-files.sh" "$tmp/update-files.sh"
printf '#!/bin/bash\necho drift-check-ran >&2\nexit 1\n' > "$ops/bin/update-files.sh"
check 'session runs existing drift check' 0 bash "$ops/.claude/hooks/check-framework-drift.sh"
check 'session reports existing drift failure' 0 grep -q 'framework drift or unavailable pin' "$tmp/last"
cp "$tmp/update-files.sh" "$ops/bin/update-files.sh"
# The configured public list must never remove the framework source.
for list in configured default; do
config acme/portfolio
if [ "$list" = default ]; then
  jq 'del(.leak_protection.public_framework_repos)' "$ops/.claude/project-config.json" > "$tmp/config"
  mv "$tmp/config" "$ops/.claude/project-config.json"
fi
for source in https://github.com/me2resh/apexyard.git git@github.com:custom/source.git invalid ''; do
  if [ -n "$source" ]; then git -C "$ops" config apexyard.source "$source"; else git -C "$ops" config --unset apexyard.source; fi
  target=me2resh/apexyard
  [ "$source" != git@github.com:custom/source.git ] || target=custom/source
  check "runtime scans source $source" 2 bash "$ops/.claude/hooks/check-private-refs-runtime.sh" "$target" secretwidget ''
  check "public write scans source $source" 2 bash -c 'cd "$1"; jq -n --arg c "gh issue create --repo $2 --title secretwidget --body secretwidget" '\''{tool_input:{command:$c}}'\'' | bash .claude/hooks/block-private-refs-in-public-repos.sh' _ "$ops" "$target"
  check "remote visibility source $source" 0 bash -c 'cd "$1"; . .claude/hooks/_lib-leak-remote-visibility.sh; _leak_slug_is_public_class "$2"' _ "$ops" "$target"
  git -C "$ops" remote add origin "https://github.com/$target.git"
  check "matcher classifies source $list $source" 0 bash -c 'cd "$1"; . .claude/hooks/_lib-private-refs-match.sh; private_refs_match_init; [ "$PRIVATE_REFS_ORIGIN_IDENTITY_EXEMPT" = 1 ]' _ "$ops"
  git -C "$ops" remote remove origin
done
done
printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
