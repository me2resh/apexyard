#!/bin/bash
# Test root selection and explicit in-fork portfolio paths.
set -u

HERE=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)
# shellcheck source=/dev/null
. "$HERE/_test-session-isolation.sh"
LIB_DIR=${PORTFOLIO_TEST_LIB_DIR:-$(cd "$HERE/.." && pwd)}
DEFAULTS="$HERE/../../project-config.defaults.json"
SB=$(mktemp -d)
trap 'rm -rf "$SB"' EXIT
SB=$(cd "$SB" && pwd -P)
PASS=0
FAIL=0

check() {
  local name=$1
  shift
  if ( "$@" ); then
    echo "PASS: $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL: $name"
    FAIL=$((FAIL + 1))
  fi
}

make_fork() {
  local root=$1
  mkdir -p "$root/.claude/hooks" "$root/projects" "$root/templates"
  git init -q "$root"
  cp "$LIB_DIR"/_lib-*.sh "$root/.claude/hooks/"
  cp "$DEFAULTS" "$root/.claude/project-config.defaults.json"
  : > "$root/.apexyard-fork"
  : > "$root/onboarding.yaml"
  printf 'projects: []\n' > "$root/apexyard.projects.yaml"
  : > "$root/templates/prd.md"
}

load_fork() {
  cd "$1" || return 1
  # shellcheck source=/dev/null
  . .claude/hooks/_lib-read-config.sh
  # shellcheck source=/dev/null
  . .claude/hooks/_lib-portfolio-paths.sh
}

root_is() {
  load_fork "$1"
  [ "$(resolve_ops_root_walk "$2")" = "$1" ]
}

make_fork "$SB/single"
check 'single fork' root_is "$SB/single" "$SB/single"
rm "$SB/single/.apexyard-fork"
check 'legacy single fork' root_is "$SB/single" "$SB/single"

make_fork "$SB/outer/fork"
git init -q "$SB/outer"
mkdir -p "$SB/outer/portfolio/projects" "$SB/outer/portfolio/workspace"
: > "$SB/outer/portfolio/onboarding.yaml"
printf 'projects: []\n' > "$SB/outer/portfolio/apexyard.projects.yaml"
cat > "$SB/outer/fork/.claude/project-config.json" <<'JSON'
{"portfolio":{"registry":"../portfolio/apexyard.projects.yaml","projects_dir":"../portfolio/projects","ideas_backlog":"../portfolio/projects/ideas.md","onboarding":"../portfolio/onboarding.yaml","workspace_dir":"../portfolio/workspace"}}
JSON
check 'sibling portfolio' root_is "$SB/outer/fork" "$SB/outer/fork"
check 'caller above fork' root_is "$SB/outer/fork" "$SB/outer"
validate_at() { load_fork "$1"; portfolio_validate; }
check 'sibling validation' validate_at "$SB/outer/fork"

make_fork "$SB/subfolder"
mkdir -p "$SB/subfolder/portfolio/projects" "$SB/subfolder/portfolio/workspace"
mv "$SB/subfolder/onboarding.yaml" "$SB/subfolder/apexyard.projects.yaml" "$SB/subfolder/portfolio/"
cat > "$SB/subfolder/.claude/project-config.json" <<'JSON'
{"portfolio":{"registry":"./portfolio/apexyard.projects.yaml","projects_dir":"./portfolio/projects","ideas_backlog":"./portfolio/projects/ideas.md","onboarding":"./portfolio/onboarding.yaml"}}
JSON
check 'start marker before child legacy anchor' root_is "$SB/subfolder" "$SB/subfolder"
paths_are_correct() {
  load_fork "$SB/subfolder"
  [ "$(_portfolio_root)" = "$SB/subfolder" ] &&
    [ "$(portfolio_workspace_dir)" = "$SB/subfolder/workspace" ] &&
    [ "$(portfolio_resolve_template prd.md)" = "$SB/subfolder/templates/prd.md" ]
}
check 'subfolder paths and framework template' paths_are_correct

# Isolate validation from root selection so each defect has its own test.
validate_dirs() {
  local projects=$1 workspace=$2 expected=$3
  load_fork "$SB/subfolder"
  # The library calls these test functions indirectly.
  # shellcheck disable=SC2329
  _portfolio_root() { printf '%s\n' "$SB/subfolder"; }
  # shellcheck disable=SC2329
  config_get_or() {
    case "$1" in
      .portfolio.registry) echo './portfolio/apexyard.projects.yaml' ;;
      .portfolio.projects_dir) echo "$projects" ;;
      .portfolio.workspace_dir) echo "$workspace" ;;
      .portfolio.ideas_backlog) echo './portfolio/projects/ideas.md' ;;
      .portfolio.onboarding) echo './portfolio/onboarding.yaml' ;;
      *) echo "$2" ;;
    esac
  }
  local rc=0
  portfolio_validate >/dev/null || rc=$?
  [ "$rc" -eq "$expected" ]
}
check 'existing explicit projects directory' validate_dirs './portfolio/projects' './workspace' 0
check 'existing explicit workspace directory' validate_dirs './projects' './portfolio/workspace' 0
check 'missing explicit workspace directory' validate_dirs './projects' './portfolio/absent' 1
check 'missing explicit projects directory' validate_dirs './portfolio/absent' './workspace' 1
check 'missing ../ in projects path' validate_dirs 'portfolio/projects' './workspace' 1
check 'missing ../ in workspace path' validate_dirs './projects' 'portfolio/workspace' 1
check 'ambiguous parent traversal' validate_dirs './portfolio/../portfolio/projects' './workspace' 1

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
