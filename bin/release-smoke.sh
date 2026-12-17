#!/usr/bin/env bash
# Check release paths in temporary repositories.
set -u
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
usage() { echo 'Usage: bin/release-smoke.sh install|upgrade|lifecycle|all [--base-ref REF]'; }
stage=${1:-}
case "$stage" in -h|--help) usage; exit 0 ;; install|upgrade|lifecycle|all) shift ;; *) usage >&2; exit 2 ;; esac
base=''
if [ "${1:-}" = --base-ref ] && [ "$#" -eq 2 ] && [ -n "$2" ]; then base=$2; shift 2; fi
[ "$#" -eq 0 ] || { usage >&2; exit 2; }
# Reuse the CLI sandbox, local repository stub, and cleanup contract.
# shellcheck disable=SC1091,SC2154
source "$root/.claude/hooks/tests/_lib-apexyard-cli.sh"
check() {
  local label=$1
  local sb=${sb:?Missing sandbox}
  shift
  if "$@" > "$sb/check.log" 2>&1; then
    printf 'PASS: %s\n' "$label"
  else
    printf 'FAIL: %s\n' "$label"
    cat "$sb/check.log"
    return 1
  fi
}
export TMPDIR="$sb" npm_config_cache="$sb/npm-cache"
export APEXYARD_PREFIX="$sb/prefix" APEXYARD_OPS_PIN_DIR="$sb/pins"
export APEXYARD_OPS_DISABLE_PIN=1 APEXYARD_DISABLE_RESOLUTION_CACHE=1
unset CLAUDE_CODE_SESSION_ID APEXYARD_SESSION_ID
export PATH="$sb/tools:$PATH"
setup_candidate() {
  git clone -q --no-hardlinks "$root" "$sb/candidate" || return 1
  # CI checks out a detached commit. A clone copies only refs, so fetch the
  # exact HEAD commit and give it a fixed branch name for apexyard init.
  git -C "$sb/candidate" fetch -q "$root" HEAD || return 1
  git -C "$sb/candidate" checkout -q -B smoke-candidate FETCH_HEAD || return 1
  export APEXYARD_FRAMEWORK_URL="$sb/candidate"
  export APEXYARD_FRAMEWORK_REF=smoke-candidate
}
install_stage() {
  check 'install: build assets' bash "$root/bin/build-release-assets.sh" v0.0.0-smoke "$sb/dist" || return 1
  check 'install: stamp package' bash "$root/bin/stamp-packaging.sh" v0.0.0-smoke "$sb/dist" || return 1
  check 'install: pack tarball' pack || return 1
  check 'install: install local tarball offline' npm install --offline --ignore-scripts --no-audit --no-fund --prefix "$sb/npm" "$sb/dist/create-apexyard-0.0.0-smoke.tgz" || return 1
  # The default init is the local-copy layout (#2288), which has its own
  # tests. This smoke checks the single-repo layout, so ask for it.
  check 'install: run packed launcher' "$sb/npm/node_modules/.bin/create-apexyard" --one-repo --org example-org --name ops --dir "$sb/ops" --ref "$APEXYARD_FRAMEWORK_REF" --yes || return 1
  check 'install: expected files' expected_files || return 1
  check 'install: version stamp' test "$(cat "$sb/ops/.claude/framework-version")" = "$(git -C "$sb/candidate" describe --tags --always)" || return 1
  check 'install: hook wiring' wiring "$sb/ops" || return 1
  check 'install: health' health "$sb/ops"
}
# Run the full doctor inside the installed project. Exit 1 means warnings
# only. Exit 2 means a failed check, so the smoke fails.
health() {
  local rc=0
  (cd "$1" && bash "$APEXYARD_PREFIX/bin/apexyard" doctor) || rc=$?
  [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ]
}
pack() { (cd "$sb/dist/create-apexyard" && npm pack --offline --ignore-scripts --pack-destination ..); }
expected_files() {
  local path
  for path in CLAUDE.md AGENTS.md onboarding.yaml apexyard.projects.yaml .claude/hooks/dispatch-bash.sh; do
    [ -f "$sb/ops/$path" ] || return 1
  done
}
wiring() {
  jq -e '.hooks.PreToolUse | tostring | contains("dispatch-bash.sh")' "$1/.claude/settings.json"
}
upgrade_stage() {
  check 'upgrade: resolve release base' resolve_base || return 1
  check 'upgrade: create release checkout' git clone -q --no-hardlinks --branch "$base" "$root" "$sb/upgrade" || return 1
  git -C "$sb/upgrade" switch -q -c main || return 1
  git -C "$sb/upgrade" remote add upstream "$root" || return 1
  git -C "$sb/upgrade" fetch -q upstream HEAD:refs/remotes/upstream/main || return 1
  git -C "$sb/upgrade" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main || return 1
  mkdir -p "$sb/upgrade/.claude/skills/adopter-smoke"
  printf 'Adopter skill.\n' > "$sb/upgrade/.claude/skills/adopter-smoke/SKILL.md"
  printf 'company:\n  name: Smoke adopter\n' > "$sb/upgrade/onboarding.yaml"
  cp "$sb/upgrade/onboarding.yaml" "$sb/onboarding.before"
  cp "$sb/upgrade/.claude/skills/adopter-smoke/SKILL.md" "$sb/skill.before"
  git -C "$sb/upgrade" add -- .claude/skills/adopter-smoke/SKILL.md || return 1
  git -C "$sb/upgrade" commit -q -m 'chore: prepare smoke adopter' || return 1
  check 'upgrade: apply shared update' bash "$root/.claude/skills/update/scripts/update.sh" \
    --repo "$sb/upgrade" --from-version "$base" --target-ref "$(git -C "$root" rev-parse HEAD)" \
    --offline --yes --confirm-security --skip-adapter-sync || return 1
  check 'upgrade: candidate framework files' framework_matches || return 1
  check 'upgrade: keep onboarding' cmp "$sb/onboarding.before" "$sb/upgrade/onboarding.yaml" || return 1
  check 'upgrade: keep custom skill' cmp "$sb/skill.before" "$sb/upgrade/.claude/skills/adopter-smoke/SKILL.md" || return 1
  check 'upgrade: hook wiring' wiring "$sb/upgrade" || return 1
  check 'upgrade: hooks parse and run' parse_hooks
}
resolve_base() {
  if [ -z "$base" ]; then base=$(git -C "$root" tag --list --sort=-version:refname | LC_ALL=C grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -1) || return 1; fi
  git -C "$root" rev-parse --verify "$base^{commit}"
}
framework_matches() {
  local path
  for path in bin/apexyard .claude/settings.json .claude/hooks/dispatch-bash.sh; do
    git -C "$root" show "HEAD:$path" > "$sb/expected" || return 1
    cmp "$sb/expected" "$sb/upgrade/$path" || return 1
  done
}
parse_hooks() {
  local path
  for path in "$sb/upgrade/.claude/hooks/"*.sh; do bash -n "$path" || return 1; done
  (cd "$sb/upgrade" && printf '%s' '{"tool_name":"Bash","tool_input":{"command":"git status"}}' | bash .claude/hooks/dispatch-bash.sh)
}
lifecycle_stage() {
  [ -d "$sb/ops" ] || install_stage || return 1
  check 'lifecycle: prepare tracker data' lifecycle_data || return 1
  check 'lifecycle: edit without ticket blocked' dispatch 2 'printf change > smoke.txt' || return 1
  check 'lifecycle: start ticket helper' start_ticket || return 1
  check 'lifecycle: edit with ticket allowed' dispatch 0 'printf change > smoke.txt' || return 1
  check 'lifecycle: bulk staging blocked' dispatch 2 'git add -A' || return 1
  check 'lifecycle: valid branch' git -C "$sb/ops" checkout -q -b chore/GH-2220-release-smoke || return 1
  check 'lifecycle: commit allowed' dispatch 0 "git commit -m 'chore: check release smoke' -m 'Refs #2220'" || return 1
  check 'lifecycle: create commit' create_commit || return 1
  check 'lifecycle: merge without approvals blocked' dispatch 2 'gh pr merge 77 --repo example-org/ops --squash' || return 1
  check 'lifecycle: record approvals' approvals || return 1
  check 'lifecycle: merge with approvals allowed' dispatch 0 'gh pr merge 77 --repo example-org/ops --squash'
}
create_commit() {
  printf 'Release smoke.\n' > "$sb/ops/smoke.txt"
  git -C "$sb/ops" add -- smoke.txt || return 1
  git -C "$sb/ops" commit -q -m 'chore: check release smoke' -m 'Refs #2220' || return 1
  SMOKE_HEAD=$(git -C "$sb/ops" rev-parse HEAD)
  export SMOKE_HEAD
}
dispatch() {
  local want=$1 command=$2 rc=0
  (cd "$sb/ops" && jq -nc --arg c "$command" '{tool_name:"Bash",tool_input:{command:$c}}' | bash .claude/hooks/dispatch-bash.sh) || rc=$?
  [ "$rc" -eq "$want" ]
}
start_ticket() { (cd "$sb/ops" && bash bin/apexyard-start-ticket 'example-org/ops#2220'); }
lifecycle_data() {
  git -C "$sb/ops" remote set-url origin https://github.com/example-org/ops.git || return 1
  export SMOKE_HEAD
  SMOKE_HEAD=$(git -C "$sb/ops" rev-parse HEAD)
  cat > "$sb/tools/gh" <<'SH'
#!/usr/bin/env bash
set -u
case "$*" in
  'issue view '*) echo '{"number":2220,"title":"Release smoke","state":"OPEN","url":"https://github.com/example-org/ops/issues/2220","labels":[],"body":""}' ;;
  *contents/.claude/project-config.json*) exit 1 ;;
  *pulls/77/files*) echo smoke.txt ;;
  *changed_files*) echo 1 ;;
  *headRefOid*) echo "$SMOKE_HEAD" ;;
  *headRefName*) echo chore/GH-2220-release-smoke ;;
  *baseRefName*) echo main ;;
  *headRepository*|*nameWithOwner*) echo example-org/ops ;;
  'pr checks '*) printf 'smoke\tpass\t1s\thttps://example.invalid/check\n' ;;
  *actions/runs*) echo '{"total_count":0,"workflow_runs":[]}' ;;
  *statusCheckRollup*) echo '[]' ;;
  *'--json number'*) echo 77 ;;
  *) echo "Unsupported offline gh call: $*" >&2; exit 1 ;;
esac
SH
  chmod +x "$sb/tools/gh"
}
approvals() {
  # Use the marker path library used by the hook tests.
  # shellcheck disable=SC1091
  source "$root/.claude/hooks/_lib-review-markers.sh"
  mkdir -p "$sb/ops/.claude/session/reviews"
  printf '%s\n' "$SMOKE_HEAD" > "$(review_marker_path example-org/ops 77 rex "$sb/ops")"
  printf 'sha=%s\napproved_by=user\napproved_at=2026-12-04T00:00:00Z\nskill_version=2\napproval_summary="Smoke fixture approval"\n' "$SMOKE_HEAD" > "$(review_marker_path example-org/ops 77 ceo "$sb/ops")"
}
check 'candidate: prepare local source' setup_candidate || exit 1
case "$stage" in
  install) install_stage ;;
  upgrade) upgrade_stage ;;
  lifecycle) lifecycle_stage ;;
  all) install_stage && upgrade_stage && lifecycle_stage ;;
esac
