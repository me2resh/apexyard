#!/usr/bin/env bash
# First /onboard run in a local copy (me2resh/apexyard#2320).
# Runs the real command texts of /setup and /onboard through the hook, checks
# the block message, the empty registry, the handover append and the text order.
# root, sb and the check helpers come from the sourced fixture.
# shellcheck disable=SC1091,SC2016,SC2154
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
# shellcheck source=.claude/hooks/tests/test_local_copy_init.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/test_local_copy_init.sh"
set +e

setup_skill="$root/.claude/skills/setup/SKILL.md"
onboard_skill="$root/.claude/skills/onboard/SKILL.md"
handover_skill="$root/.claude/skills/handover/SKILL.md"
hook="$root/.claude/hooks/block-ambient-tracker-repo.sh"

init_copy || { echo 'FAIL: fixture init'; cat "$sb/init.out"; exit 1; }
copy="$sb/new/apexyard"
portfolio="$sb/new/apexyard-portfolio"
registry="$portfolio/apexyard.projects.yaml"

# --- A new portfolio starts empty -------------------------------------------
check 'registry has no project' test "$(grep -cE '^[[:space:]]*-[[:space:]]*name:' "$registry")" = 0
check 'registry has an empty list' grep -qx 'projects: \[\]' "$registry"
check 'projects key is last' test "$(grep -E '^[a-z_]+:' "$registry" | tail -1)" = 'projects: []'
check 'registry says how to add' grep -q '/handover' "$registry"
check 'examples stay in the example file' grep -q 'name: example-app' "$copy/apexyard.projects.yaml.example"
validate() (
  cd "$copy" || exit 1
  . "$root/.claude/hooks/_lib-read-config.sh"
  . "$root/.claude/hooks/_lib-portfolio-paths.sh"
  portfolio_validate >/dev/null
)
check 'portfolio_validate accepts the empty list' validate

# --- The handover and onboard appends keep a valid registry -----------------
# Extract the first bash block that appends to the registry and fill it in.
append_block() {
  awk '
    /^[[:space:]]*```bash[[:space:]]*$/ { inside=1; match($0, /^[[:space:]]*/); pad=RLENGTH; block=""; next }
    inside && /^[[:space:]]*```[[:space:]]*$/ { inside=0; if (block ~ /cat >> "\$REGISTRY"/) { printf "%s", block; exit } next }
    inside { block = block substr($0, pad + 1) "\n" }
  ' "$1" | sed -e 's/{name}/shop/g' -e 's#{owner/name}#acme/shop#g' -e 's#{owner/repo or omit}#acme/shop#g' \
    -e 's/{roles}/"tech-lead"/g'
}
registry_repo() (
  . "$root/.claude/hooks/_lib-active-ticket.sh"
  _AT_REG=$1
  _at_reg_scan "" || true
  case "$AT_REG_REPOS" in *' acme/shop '*) exit 0 ;; *) exit 1 ;; esac
)
for skill in "$handover_skill" "$onboard_skill"; do
  label=$(basename "$(dirname "$skill")")
  append_block "$skill" > "$sb/append-$label.sh"
  check "$label append block found" test -s "$sb/append-$label.sh"
  for mode in yq text; do
    cp "$registry" "$sb/registry.keep"
    if [ "$mode" = yq ]; then
      command -v yq >/dev/null 2>&1 || continue
      cp "$sb/append-$label.sh" "$sb/run.sh"
    else
      # Take the branch for a machine without yq.
      sed 's#command -v yq >/dev/null 2>&1#false#' "$sb/append-$label.sh" > "$sb/run.sh"
    fi
    (cd "$copy" && bash "$sb/run.sh") > "$sb/append.out" 2>&1
    check "$label $mode append: one entry" test "$(grep -cE '^[[:space:]]*-[[:space:]]*"?name"?:' "$registry")" = 1
    check "$label $mode append: reader sees the repo" registry_repo "$registry"
    if command -v yq >/dev/null 2>&1; then
      check "$label $mode append: valid YAML" test "$(yq eval '.projects | length' "$registry" 2>/dev/null)" = 1
    fi
    cp "$sb/registry.keep" "$registry"
  done
done
check '/projects handles an empty list' grep -q 'No project is registered yet' "$root/.claude/skills/projects/SKILL.md"
check '/status handles an empty list' grep -q 'No project is registered yet' "$root/.claude/skills/status/SKILL.md"

# --- Every /setup command of the local-copy path passes the hook -------------
# Step 2b is the split-portfolio walk. A local copy skips it.
rm -rf "$sb/blocks"
mkdir -p "$sb/blocks"
awk -v out="$sb/blocks" '
  /^### Step 2b:/ { skip=1 }
  /^### Step 2c:/ { skip=0 }
  /^[[:space:]]*```bash[[:space:]]*$/ { inside=1; match($0, /^[[:space:]]*/); pad=RLENGTH; block=""; next }
  inside && /^[[:space:]]*```[[:space:]]*$/ {
    inside=0
    if (!skip && block !~ /^# layout: not local-copy/) { n++; f=sprintf("%s/%02d.sh", out, n); printf "%s", block > f; close(f) }
    next
  }
  inside { block = block substr($0, pad + 1) "\n" }
' "$setup_skill"
# The one repository-creating command of /onboard.
printf 'gh repo create acme/shop --private\n' > "$sb/blocks/onboard-create.sh"

run_hook() { # cwd, command file, extra env assignments
  local dir=$1 file=$2
  shift 2
  jq -n --rawfile c "$file" '{tool_input:{command:$c}}' |
    (cd "$dir" && env "$@" bash "$hook" > "$sb/hook.out" 2>&1)
}
ran=0
for file in "$sb"/blocks/*.sh; do
  sed -e 's#<owner>/<name>#acme/apexyard-portfolio#g' "$file" > "$sb/command.sh"
  run_hook "$copy" "$sb/command.sh" APEXYARD_UNUSED=1
  check "normal run passes: $(basename "$file")" test "$?" = 0
  ran=$((ran + 1))
  # Reads and settings writes name the repository, so they also pass when a
  # flag or an api path is the only accepted form.
  if grep -qE '(^|[^[:alnum:]_-])gh[[:space:]]' "$file" && [ "$(basename "$file")" != onboard-create.sh ]; then
    run_hook "$copy" "$sb/command.sh" GH_REPO=x/y
    check "GH_REPO set still passes: $(basename "$file")" test "$?" = 0
  fi
done
check 'setup command blocks found' test "$ran" -gt 5
check 'no guessing repo read on the local-copy path' \
  test "$(grep -lE 'gh repo (view|edit)' "$sb"/blocks/*.sh | wc -l | tr -d ' ')" = 0
check 'the portfolio settings write is in the local-copy path' \
  grep -q 'gh api -X PATCH "repos/<owner>/<name>"' "$sb"/blocks/*.sh
check 'the issues check names the portfolio repo' grep -q 'tracker_check_issues "\$PORTFOLIO_REPO"' "$sb"/blocks/*.sh
layout_line=$(grep -n '^### Step 0.4: Read the install layout' "$setup_skill" | cut -d: -f1)
first_gh=$(grep -nE '(^|`)gh (repo|api|issue|pr) ' "$setup_skill" | head -1 | cut -d: -f1)
check 'layout is decided before any gh command' test "${layout_line:-99999}" -lt "${first_gh:-0}"

# --- The block message: one cause that applies, one action -------------------
printf 'gh release list\n' > "$sb/command.sh"
message() { # label, expected cause, env assignments
  local label=$1 cause=$2
  shift 2
  run_hook "$copy" "$sb/command.sh" "$@"
  check "$label: blocked" test "$?" = 2
  check "$label: cause" grep -qF -- "$cause" "$sb/hook.out"
  check "$label: one action" test "$(grep -o 'Action:' "$sb/hook.out" | wc -l | tr -d ' ')" = 1
  check "$label: names the portfolio repo" grep -qF 'acme/apexyard-portfolio' "$sb/hook.out"
}
message 'GH_REPO' 'GH_REPO is set' GH_REPO=x/y
check 'GH_REPO: no advice about remotes' test "$(grep -ci 'remote' "$sb/hook.out")" = 0
git -C "$copy" remote add upstream https://github.com/x/y.git
message 'remote' 'has a git remote' APEXYARD_UNUSED=1
check 'remote: no advice about GH_REPO' test "$(grep -c 'GH_REPO' "$sb/hook.out")" = 0
git -C "$copy" remote remove upstream
printf 'cd "$SOMEWHERE" && gh release list\n' > "$sb/command.sh"
message 'unreadable command' 'cannot read this command' APEXYARD_UNUSED=1
check 'unreadable command: no advice about remotes' test "$(grep -ci 'remote' "$sb/hook.out")" = 0
cp "$copy/.claude/project-config.json" "$sb/config.keep"
printf 'invalid\n' >> "$copy/.claude/project-config.json"
printf 'gh release list\n' > "$sb/command.sh"
run_hook "$copy" "$sb/command.sh" APEXYARD_UNUSED=1
check 'bad config: blocked' test "$?" = 2
check 'bad config: cause' grep -qF 'cannot be read as a JSON object' "$sb/hook.out"
check 'bad config: one action' test "$(grep -o 'Action:' "$sb/hook.out" | wc -l | tr -d ' ')" = 1
cp "$sb/config.keep" "$copy/.claude/project-config.json"

# --- Text: first question early, quiet checks, any coding agent --------------
check 'onboard starts with a welcome' grep -q '^### 2. Welcome, then the first question' "$onboard_skill"
check 'onboard offers the tour' grep -q 'Say "tour" at any time' "$onboard_skill"
check 'onboard does not put the tour first' \
  test "$(grep -c 'Before we configure anything, a 60-second tour' "$onboard_skill")" = 0
check 'passed checks are quiet' grep -q 'A check that passes is silent' "$setup_skill"
check 'onboard keeps checks quiet' grep -q 'A check that passes is silent' "$onboard_skill"
check 'company example is one plain sentence' \
  grep -qF 'For example: "We are a small team that builds a booking app for local shops."' "$setup_skill"
check 'tour footer fits each coding agent' \
  test "$(grep -c 'Claude' "$root/docs/onboarding/capability-tour.md")" = 0

finish
