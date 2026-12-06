#!/bin/bash
set -eu
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
SB=$(mktemp -d)
SB=$(cd -P "$SB" && pwd)
trap 'rm -rf "$SB"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export APEXYARD_OPS_DISABLE_PIN=1 APEXYARD_DISABLE_RESOLUTION_CACHE=1
mkdir -p "$SB/repo/.claude" "$SB/stubs"
cp -R "$ROOT/.claude/hooks" "$SB/repo/.claude/"
cp "$ROOT/.claude/project-config.defaults.json" "$SB/repo/.claude/"
mkdir -p "$SB/repo/.claude/skills/approve-merge"
cp "$ROOT/.claude/skills/approve-merge/remove-worktree.sh" "$SB/repo/.claude/skills/approve-merge/"
mkdir "$SB/repo/bin"
cp "$ROOT/bin/sweep-worktrees.sh" "$SB/repo/bin/"
cd "$SB/repo"
git init -q
: > .apexyard-fork
: > onboarding.yaml
printf 'projects: []\n' > apexyard.projects.yaml
printf 'target/\nnode_modules/\n.terraform/\n.env\n' > .gitignore
git add .apexyard-fork onboarding.yaml apexyard.projects.yaml .gitignore
git commit -qm init
export FINAL_HEAD
FINAL_HEAD=$(git rev-parse HEAD)
cat > "$SB/stubs/gh" <<'STUB'
#!/bin/bash
case "$*" in
  *no-pr*) echo '[]' ;;
  *closed*) printf '[{"state":"CLOSED","headRefOid":"%s"}]\n' "$FINAL_HEAD" ;;
  *open*) printf '[{"state":"OPEN","headRefOid":"%s"}]\n' "$FINAL_HEAD" ;;
  *) printf '[{"state":"MERGED","headRefOid":"%s"}]\n' "$FINAL_HEAD" ;;
esac
STUB
chmod +x "$SB/stubs/gh"
export PATH="$SB/stubs:$PATH"
for name in clean session dirty unpushed no-pr open env locked; do
  git worktree add -qb "$name" "$SB/repo.worktrees/$name"
done
git worktree add -qb closed "$SB/repo/.claude/worktrees/closed"
git worktree lock "$SB/repo.worktrees/locked"
git worktree add -q --detach "$SB/repo.worktrees/detached"
printf work > "$SB/repo.worktrees/dirty/file"
git -C "$SB/repo.worktrees/unpushed" commit -q --allow-empty -m private
mkdir -p "$SB/repo.worktrees/session/.claude/session"
printf state > "$SB/repo.worktrees/session/.claude/session/state"
printf secret > "$SB/repo.worktrees/env/.env"
mkdir -p "$SB/repo.worktrees/clean/target"
printf output > "$SB/repo.worktrees/clean/target/blob"
find "$SB/repo.worktrees/clean/target" -exec touch -t 202001010000 {} +
git worktree add -qb folders "$SB/folders"
mkdir -p "$SB/folders/target" "$SB/folders/.terraform" "$SB/folders/node_modules"
printf old > "$SB/folders/target/blob"
printf tracked > "$SB/folders/node_modules/tracked"
git -C "$SB/folders" add -f node_modules/tracked
git -C "$SB/folders" commit -qm tracked
git update-ref refs/remotes/origin/folders "$(git -C "$SB/folders" rev-parse HEAD)"
find "$SB/folders/target" "$SB/folders/node_modules" -exec touch -t 202001010000 {} +
bash bin/sweep-worktrees.sh > "$SB/dry"
for name in clean session dirty unpushed no-pr open env locked detached; do test -d "$SB/repo.worktrees/$name"; done
test -f "$SB/repo.worktrees/clean/target/blob"
grep -q 'idle generated folder' "$SB/dry"
grep -q 'KiB' "$SB/dry"
bash bin/sweep-worktrees.sh --apply > "$SB/applied"
test ! -e "$SB/repo/.claude/worktrees/closed"
test ! -e "$SB/folders/target"
test -d "$SB/folders/.terraform"
test -f "$SB/folders/node_modules/tracked"
test ! -e "$SB/repo.worktrees/clean"
test ! -e "$SB/repo.worktrees/session"
for name in dirty unpushed no-pr open env locked detached; do test -d "$SB/repo.worktrees/$name"; done
for reason in 'uncommitted changes' 'unpushed commits' 'no unique PR' 'open PR' 'detached HEAD' 'main worktree' 'locked'; do grep -q "$reason" "$SB/applied"; done
# Direct merge cleanup also ignores disposable session state.
git worktree add -qb direct "$SB/repo.worktrees/direct"
mkdir -p "$SB/repo.worktrees/direct/.claude/session"
: > "$SB/repo.worktrees/direct/.claude/session/state"
bash .claude/skills/approve-merge/remove-worktree.sh remove "$PWD" "$SB/repo.worktrees/direct" direct --merged-head "$FINAL_HEAD"
test ! -e "$SB/repo.worktrees/direct"
echo 'PASS worktree cleanup #2251'
