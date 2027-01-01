#!/usr/bin/env bash
# Hermetic tests for the T3 Code orchestrator adapter (AgDR-0355):
#   bin/sync-t3-adapter.sh
#   harness-adapters/t3/workflows/*.ts
#   real Codex/opencode/pi linked-worktree reconciliation
#   ownership manifest classification for root t3.json
#   fail-closed mcp_t3-code_* check against harness-adapters/agy/agy-hook.sh
#
# No test requires a live T3 Code server or network access.

set -u

# shellcheck disable=SC1007  # Intentionally empty CDPATH keeps cd silent.
TMPDIR=$(CDPATH= cd -- "${TMPDIR:-/tmp}" && pwd -P) || exit 1
export TMPDIR

# Isolate from live Claude Code session pin/cache (me2resh/apexyard#1549).
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"

# shellcheck disable=SC1007
ROOT="$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd -P)" || exit 1
SYNC_SRC="$ROOT/bin/sync-t3-adapter.sh"
WF_SRC="$ROOT/harness-adapters/t3/workflows"
AGY_WRAPPER="$ROOT/harness-adapters/agy/agy-hook.sh"

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE

PASS=0
FAIL=0
FAILED=""
ok() { echo "  ok   $1"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL $1: $2" >&2; FAIL=$((FAIL + 1)); FAILED="$FAILED|$1"; }
die() { echo "FATAL: $1" >&2; exit 1; }

TMPROOT=$(mktemp -d "$TMPDIR/t3-adapter-test.XXXXXX") || die "mktemp failed"
[ -n "$TMPROOT" ] && [ -d "$TMPROOT" ] || die "invalid TMPROOT"
trap 'rm -rf "$TMPROOT"' EXIT

assert_contains() {
  local name="$1" haystack="$2" needle="$3"
  case "$haystack" in
    *"$needle"*) ok "$name" ;;
    *) bad "$name" "expected output to contain [$needle], got: $haystack" ;;
  esac
}

assert_not_contains() {
  local name="$1" haystack="$2" needle="$3"
  case "$haystack" in
    *"$needle"*) bad "$name" "did not expect output to contain [$needle]" ;;
    *) ok "$name" ;;
  esac
}

# --- 1. Basic t3.json generation, import note, and --check ------------------
echo "[1] t3.json generation, import instructions, and --check"
FORK="$TMPROOT/fork with spaces"
mkdir -p "$FORK/bin" "$FORK/.claude" || die "mkdir FORK failed"
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"true"}]}]}}\n' > "$FORK/.claude/settings.json"
touch "$FORK/.apexyard-fork"
touch "$FORK/bin/run-hook-tests.sh" "$FORK/bin/docs-lint.mjs" "$FORK/bin/check-ownership-manifest.sh" "$FORK/bin/apexyard"

out=$(CDPATH="$TMPROOT" bash "$SYNC_SRC" --root "$FORK" 2>&1)
rc=$?
if [ "$rc" -eq 0 ] && [ -f "$FORK/t3.json" ]; then
  ok "generates t3.json in root with spaces and nonempty CDPATH"
else
  bad "generates t3.json" "rc=$rc out=$out"
fi
assert_contains "prints Settings -> Projects -> Actions import note" "$out" "Import from t3.json"

if jq -e '
  ."$schema" == "https://t3.codes/schema/t3.json"
  and (.scripts | type == "array" and length == 6)
  and (has("defaultThreadEnvMode") | not)
  and (.scripts[0].name == "ApexYard Setup Worktree")
  and (.scripts[0].runOnWorktreeCreate == true)
  and (.scripts[0].async == false)
  and (.scripts | all(.command | test("^/") | not))
' "$FORK/t3.json" >/dev/null 2>&1; then
  ok "t3.json matches schema, has runOnWorktreeCreate, and uses repo-relative commands"
else
  bad "t3.json schema check" "unexpected JSON: $(cat "$FORK/t3.json")"
fi

chk_out=$(bash "$SYNC_SRC" --root "$FORK" --check 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then
  assert_contains "--check clarifies file-only validation" "$chk_out" "file check only"
else
  bad "--check passes when in sync" "rc=$rc out=$chk_out"
fi

# Drift check on modification and missing file
printf '{"$schema":"https://t3.codes/schema/t3.json","scripts":[]}\n' > "$FORK/t3.json"
out=$(bash "$SYNC_SRC" --root "$FORK" --check 2>&1)
rc=$?
if [ "$rc" -ne 0 ]; then
  assert_contains "--check detects drift" "$out" "DRIFT:"
else
  bad "--check detects drift" "expected non-zero exit"
fi

rm -f "$FORK/t3.json"
out=$(bash "$SYNC_SRC" --root "$FORK" --check 2>&1)
rc=$?
if [ "$rc" -ne 0 ]; then
  assert_contains "--check detects missing t3.json" "$out" "DRIFT:"
else
  bad "--check detects missing t3.json" "expected non-zero exit"
fi

# Minimal adopter fork with --with-* flags and clean
MINFORK="$TMPROOT/minfork"
mkdir -p "$MINFORK/.claude" || die "mkdir MINFORK failed"
printf '{}\n' > "$MINFORK/.claude/settings.json"
bash "$SYNC_SRC" --root "$MINFORK" --with-agy --with-codex >/dev/null 2>&1 || die "minfork sync failed"
if jq -e '
  (.scripts | length == 2)
  and (.defaultThreadEnvMode == "worktree")
  and (.scripts[0].command == "bash bin/sync-t3-adapter.sh --worktree-setup --with-agy --with-codex")
' "$MINFORK/t3.json" >/dev/null 2>&1; then
  ok "explicit Codex config defaults to worktrees and preserves --with-* flags"
else
  bad "minimal fork scripts" "unexpected JSON: $(cat "$MINFORK/t3.json")"
fi
if bash "$SYNC_SRC" --root "$MINFORK" --clean >/dev/null 2>&1 && [ ! -e "$MINFORK/t3.json" ]; then
  ok "--clean removes exact --with-* generated t3.json"
else
  bad "--clean exact --with-* variant" "failed to remove exact variant"
fi

# --- 2. Strict ownership checks, non-regular & symlink guards ---------------
echo "[2] Strict ownership, non-regular targets, and symlink protection"
CUSTOM="$TMPROOT/custom"
mkdir -p "$CUSTOM" || die "mkdir CUSTOM failed"

# 2a. Custom iconPath added to otherwise generated t3.json
bash "$SYNC_SRC" --root "$CUSTOM" >/dev/null 2>&1 || die "custom seed failed"
jq '. + {iconPath: "assets/logo.svg"}' "$CUSTOM/t3.json" > "$CUSTOM/t3.json.new" && mv "$CUSTOM/t3.json.new" "$CUSTOM/t3.json"
if bash "$SYNC_SRC" --root "$CUSTOM" >/dev/null 2>&1; then
  bad "rejects sync overwrite with custom iconPath" "expected failure"
else
  ok "refuses to overwrite t3.json with custom iconPath"
fi
if bash "$SYNC_SRC" --root "$CUSTOM" --clean >/dev/null 2>&1; then
  bad "rejects clean with custom iconPath" "expected failure"
else
  ok "refuses to delete t3.json with custom iconPath"
fi

# 2b. Changed command inside ApexYard Setup Worktree
bash "$SYNC_SRC" --root "$CUSTOM" --force >/dev/null 2>&1 || die "custom reset failed"
jq '.scripts[0].command = "npm install && bash bin/sync-t3-adapter.sh --worktree-setup"' "$CUSTOM/t3.json" > "$CUSTOM/t3.json.new" && mv "$CUSTOM/t3.json.new" "$CUSTOM/t3.json"
if bash "$SYNC_SRC" --root "$CUSTOM" --clean >/dev/null 2>&1; then
  bad "rejects clean with changed command" "expected failure"
else
  ok "refuses to delete t3.json with modified setup command"
fi

# 2c. Extra ApexYard-prefixed script
bash "$SYNC_SRC" --root "$CUSTOM" --force >/dev/null 2>&1 || die "custom reset 2 failed"
jq '.scripts += [{name: "ApexYard Custom", command: "echo hi"}]' "$CUSTOM/t3.json" > "$CUSTOM/t3.json.new" && mv "$CUSTOM/t3.json.new" "$CUSTOM/t3.json"
if bash "$SYNC_SRC" --root "$CUSTOM" >/dev/null 2>&1; then
  bad "rejects sync with prefixed foreign script" "expected failure"
else
  ok "refuses to overwrite t3.json with prefixed foreign script"
fi

# 2d. Symlink and directory at t3.json
SYMDIR="$TMPROOT/symdir"
mkdir -p "$SYMDIR" || die "mkdir SYMDIR failed"
printf '{"keep":true}\n' > "$TMPROOT/target.json"
ln -s "$TMPROOT/target.json" "$SYMDIR/t3.json"

if bash "$SYNC_SRC" --root "$SYMDIR" >/dev/null 2>&1; then bad "symlink sync" "should fail"; else ok "refuses symlinked t3.json on sync"; fi
if bash "$SYNC_SRC" --root "$SYMDIR" --check >/dev/null 2>&1; then bad "symlink check" "should fail"; else ok "refuses symlinked t3.json on --check"; fi
if bash "$SYNC_SRC" --root "$SYMDIR" --clean >/dev/null 2>&1; then bad "symlink clean" "should fail"; else ok "refuses symlinked t3.json on --clean"; fi

DIRTGT="$TMPROOT/dirtgt"
mkdir -p "$DIRTGT/t3.json" || die "mkdir DIRTGT failed"
if bash "$SYNC_SRC" --root "$DIRTGT" >/dev/null 2>&1; then bad "dir sync" "should fail"; else ok "refuses directory at t3.json on sync"; fi
if bash "$SYNC_SRC" --root "$DIRTGT" --check >/dev/null 2>&1; then bad "dir check" "should fail"; else ok "refuses directory at t3.json on --check"; fi
if bash "$SYNC_SRC" --root "$DIRTGT" --clean >/dev/null 2>&1; then bad "dir clean" "should fail"; else ok "refuses directory at t3.json on --clean"; fi

# --- 3. Explicit --with-* failures and nested symlink guards ----------------
echo "[3] Explicit --with-* error guards and nested symlinks"
ERRROOT="$TMPROOT/errroot"
mkdir -p "$ERRROOT/bin" || die "mkdir ERRROOT failed"

# Missing installer
if bash "$SYNC_SRC" --root "$ERRROOT" --worktree-setup --with-codex >/dev/null 2>&1; then
  bad "--with-codex missing installer" "should fail"
else
  ok "--with-codex fails when sync-codex-adapter.sh is missing"
fi
if bash "$SYNC_SRC" --root "$ERRROOT" --worktree-setup --with-agy >/dev/null 2>&1; then
  bad "--with-agy missing installer" "should fail"
else
  ok "--with-agy fails when sync-agy-adapter.sh is missing"
fi

# Installer exits 0 but produces no output
cat > "$ERRROOT/bin/sync-agy-adapter.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$ERRROOT/bin/sync-agy-adapter.sh"
if bash "$SYNC_SRC" --root "$ERRROOT" --worktree-setup --with-agy >/dev/null 2>&1; then
  bad "--with-agy no-output installer" "should fail"
else
  ok "--with-agy fails when installer exits 0 without creating .agents/hooks.json"
fi

# Installer fails
cat > "$ERRROOT/bin/sync-agy-adapter.sh" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$ERRROOT/bin/sync-agy-adapter.sh"
if bash "$SYNC_SRC" --root "$ERRROOT" --worktree-setup --with-agy >/dev/null 2>&1; then
  bad "--with-agy failing installer" "should fail"
else
  ok "--with-agy fails when installer exits non-zero"
fi

# Directory at opencode helper module (gate-dispatcher.ts) must fail with exact diagnostic
OPDIR="$TMPROOT/opdir"
mkdir -p "$OPDIR/.opencode/apexyard/gate-dispatcher.ts" "$OPDIR/bin" || die "mkdir OPDIR failed"
printf '#!/usr/bin/env bash\nexit 0\n' > "$OPDIR/bin/install-opencode-adapter.sh"
chmod +x "$OPDIR/bin/install-opencode-adapter.sh"
op_out=$(bash "$SYNC_SRC" --root "$OPDIR" --worktree-setup --with-opencode 2>&1)
op_rc=$?
if [ "$op_rc" -ne 0 ]; then
  assert_contains "--worktree-setup refuses directory at .opencode/apexyard/gate-dispatcher.ts" "$op_out" "refusing to operate on non-regular .opencode/apexyard/gate-dispatcher.ts"
else
  bad "opencode helper dir guard" "should fail"
fi

# Codex manifest-only installer (exits 0 without hooks.json) must fail
CODEXSTUB="$TMPROOT/codexstub"
mkdir -p "$CODEXSTUB/bin" || die "mkdir CODEXSTUB failed"
cat > "$CODEXSTUB/bin/sync-codex-adapter.sh" <<'EOF'
#!/usr/bin/env bash
set -eu
target=""
while [ "$#" -gt 0 ]; do
  case "$1" in --target-root) target="$2"; shift ;; esac
  shift
done
mkdir -p "$target/.codex"
printf '{"adapter":"apexyard-codex"}\n' > "$target/.codex/apexyard-adapter.json"
EOF
chmod +x "$CODEXSTUB/bin/sync-codex-adapter.sh"
if bash "$SYNC_SRC" --root "$CODEXSTUB" --worktree-setup --with-codex >/dev/null 2>&1; then
  bad "codex manifest-only guard" "should fail"
else
  ok "--with-codex fails when installer writes manifest without hooks.json"
fi

# Flagged --with-* t3.json: --check-providers reports in sync (no false drift)
FLAGROOT="$TMPROOT/flagroot"
mkdir -p "$FLAGROOT/.claude" || die "mkdir FLAGROOT failed"
printf '{}\n' > "$FLAGROOT/.claude/settings.json"
bash "$SYNC_SRC" --root "$FLAGROOT" --with-agy --with-codex >/dev/null 2>&1 || die "flagroot sync failed"
FLAGPROV=$(bash "$SYNC_SRC" --root "$FLAGROOT" --check-providers 2>&1)
assert_contains "--check-providers reports in sync for --with-* t3.json" "$FLAGPROV" "t3.json: in sync"

# Nested symlinks (.pi/extensions and .opencode/plugins)
NESTED="$TMPROOT/nested"
mkdir -p "$NESTED/.pi" "$NESTED/.opencode" "$TMPROOT/escape" || die "mkdir NESTED failed"
ln -s "$TMPROOT/escape" "$NESTED/.pi/extensions"
if bash "$SYNC_SRC" --root "$NESTED" --worktree-setup >/dev/null 2>&1; then
  bad "nested .pi/extensions symlink" "should fail"
else
  ok "--worktree-setup refuses symlinked .pi/extensions"
fi
rm -f "$NESTED/.pi/extensions"
ln -s "$TMPROOT/escape" "$NESTED/.opencode/plugins"
if bash "$SYNC_SRC" --root "$NESTED" --worktree-setup >/dev/null 2>&1; then
  bad "nested .opencode/plugins symlink" "should fail"
else
  ok "--worktree-setup refuses symlinked .opencode/plugins"
fi

# --- 4. Real linked-worktree reconciliation (Codex, opencode, pi, agy) ------
echo "[4] Real Codex, opencode, pi, and agy worktree reconciliation"
REALREPO="$TMPROOT/real repo"
mkdir -p "$REALREPO" || die "mkdir REALREPO failed"
# Copy the real framework files needed by the real installers (keeps $ROOT untouched).
for rel in bin harness-adapters .claude/settings.json .claude/harness-models.json \
  .claude/project-config.defaults.json .claude/skills .claude/agents .claude/hooks .apexyard-fork; do
  parent="$(dirname "$rel")"
  mkdir -p "$REALREPO/$parent" || die "mkdir $parent failed"
  cp -R "$ROOT/$rel" "$REALREPO/$rel" || die "cp $rel failed"
done
# Exclude runtime session/worktrees if any exist in source
rm -rf "$REALREPO/.claude/session" "$REALREPO/.claude/worktrees"

git -C "$REALREPO" init -q -b main || die "git init REALREPO failed"
git -C "$REALREPO" add bin harness-adapters .claude .apexyard-fork || die "git add REALREPO failed"
git -C "$REALREPO" commit -q -m "fixture" || die "git commit REALREPO failed"

# Install Codex, opencode, pi, and agy into main repo root using the REAL scripts.
bash "$REALREPO/bin/sync-codex-adapter.sh" --root "$REALREPO" --target-root "$REALREPO" >/dev/null 2>&1 || die "main codex install failed"
bash "$REALREPO/bin/install-opencode-adapter.sh" --target-dir "$REALREPO/.opencode/plugins" --root "$REALREPO" >/dev/null 2>&1 || die "main opencode install failed"
bash "$REALREPO/bin/install-pi-adapter.sh" --target-dir "$REALREPO/.pi/extensions" --root "$REALREPO" >/dev/null 2>&1 || die "main pi install failed"
bash "$REALREPO/bin/sync-agy-adapter.sh" --root "$REALREPO" >/dev/null 2>&1 || die "main agy install failed"

REALWT="$TMPROOT/real wt"
git -C "$REALREPO" worktree add -q -b wt-real "$REALWT" main || die "git worktree add REALWT failed"

# Poison inherited GIT_DIR to confirm resolver scrubs it.
setup_out=$(GIT_DIR="$TMPROOT/bogus.git" bash "$REALWT/bin/sync-t3-adapter.sh" --root "$REALWT" --worktree-setup 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "real --worktree-setup exits 0 with spaces and poisoned GIT_DIR"
else
  bad "real --worktree-setup" "rc=$rc out=$setup_out"
fi

if [ -f "$REALWT/.codex/hooks.json" ] && [ -f "$REALWT/.codex/apexyard-adapter.json" ]; then
  ok "real Codex full-installs into fresh linked worktree"
else
  bad "real Codex fresh worktree" "missing .codex/hooks.json or manifest"
fi

if [ -f "$REALWT/.opencode/plugins/apexyard.ts" ] && [ -f "$REALWT/.opencode/apexyard/index.ts" ]; then
  ok "real opencode installs shim and entry into fresh linked worktree"
else
  bad "real opencode fresh worktree" "missing shim or entry"
fi

if [ -f "$REALWT/.pi/extensions/apexyard/index.ts" ]; then
  ok "real pi installs extension into fresh linked worktree"
else
  bad "real pi fresh worktree" "missing .pi/extensions/apexyard/index.ts"
fi

if [ -f "$REALWT/.agents/hooks.json" ]; then
  ok "real agy generates .agents/hooks.json in fresh linked worktree"
else
  bad "real agy fresh worktree" "missing .agents/hooks.json"
fi

# Re-running --worktree-setup in already-wired worktree reconciles cleanly
if bash "$REALWT/bin/sync-t3-adapter.sh" --root "$REALWT" --worktree-setup >/dev/null 2>&1; then
  ok "real --worktree-setup is idempotent on re-run"
else
  bad "real --worktree-setup idempotent" "failed on second run"
fi

# Run the generated Codex wildcard hook, not a separate mock dispatcher.
codex_hook=$(jq -er '.hooks.PreToolUse[] | select(.matcher == "*") | .hooks[].command' "$REALWT/.codex/hooks.json")
for tool in mcp__t3-code-direct__pull_request_merge mcp__t3-code__tool_call \
  mcp__t3-code-direct__delegate_task mcp__t3_code__set_issue_state \
  mcp__t3-code__unknown__pull_request_read; do
  payload=$(jq -cn --arg t "$tool" --arg cwd "$REALWT" '{tool_name:$t,cwd:$cwd,tool_input:{number:1}}')
  out=$(cd "$REALWT" && bash -c "$codex_hook" <<<"$payload" 2>&1)
  rc=$?
  if [ "$rc" -eq 2 ]; then
    assert_contains "Codex blocks $tool" "$out" "BLOCKED: T3 Code"
  else
    bad "Codex blocks $tool" "rc=$rc out=$out"
  fi
done
payload=$(jq -cn --arg cwd "$REALWT" '{tool_name:"mcp__t3-code-direct__pull_request_read",cwd:$cwd,tool_input:{number:1}}')
if (cd "$REALWT" && bash -c "$codex_hook" <<<"$payload"); then
  ok "Codex allows T3 PR reads"
else
  bad "Codex allows T3 PR reads" "read was blocked"
fi

out=$(cd "$REALWT" && bash -c "$codex_hook" <<<'{"tool_name":"mcp__t3-code__pull_request_merge",' 2>&1)
rc=$?
if [ "$rc" -eq 2 ]; then
  assert_contains "Malformed T3 tool payload fails closed" "$out" "T3 Code tool payload could not be checked"
else
  bad "Malformed T3 tool payload fails closed" "rc=$rc out=$out"
fi

# Exercise the landing-page edit through the generated Codex hook before and
# after the canonical ticket command validates a tracker response.
git -C "$REALREPO" remote add origin https://github.com/example/demo-app.git
git -C "$REALWT" branch -m feature/GH-1-landing-page
mkdir -p "$REALWT/src"
printf 'projects: []\n' > "$REALWT/apexyard.projects.yaml"
cat > "$REALWT/.claude/hooks/_lib-tracker.sh" <<'EOF'
tracker_view() {
  [ "$1" = 1 ] && [ "$2" = example/demo-app ] || return 1
  printf '%s\n' '{"title":"Landing page","url":"https://example.test/issues/1","state":"OPEN","labels":["request","ready"]}'
}
EOF
patch=$'*** Begin Patch\n*** Add File: src/index.html\n+<h1>Landing page</h1>\n*** End Patch'
payload=$(jq -cn --arg cwd "$REALWT" --arg patch "$patch" '{
  session_id:"t3-ticket-fixture",tool_name:"apply_patch",cwd:$cwd,tool_input:{command:$patch}
}')
out=$(cd "$REALWT" && bash -c "$codex_hook" <<<"$payload" 2>&1)
rc=$?
if [ "$rc" -eq 2 ]; then
  assert_contains "Codex blocks landing-page edits before ticket declaration" "$out" "No active ticket set"
else
  bad "Codex blocks landing-page edits before ticket declaration" "rc=$rc out=$out"
fi
if (cd "$REALWT" && APEXYARD_SESSION_ID=t3-ticket-fixture bash bin/apexyard-start-ticket example/demo-app#1); then
  ok "ApexYard declares the open, ready landing-page ticket in the linked worktree"
else
  bad "ApexYard declares the landing-page ticket" "start-ticket failed"
fi
out=$(cd "$REALWT" && bash -c "$codex_hook" <<<"$payload" 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "Codex allows the landing-page edit after valid ticket declaration"
else
  bad "Codex allows the landing-page edit after valid ticket declaration" "rc=$rc out=$out"
fi

# The probe speaks the Codex app-server protocol. The test controls trust
# responses without altering user configuration or starting a model.
CODEX_SERVER="$TMPROOT/codex-test-server"
cat > "$CODEX_SERVER" <<'EOF'
#!/usr/bin/env python3
import json
import os
from pathlib import Path
import sys

cwd = Path.cwd()
source = cwd / ".codex" / "hooks.json"
groups = json.loads(source.read_text())["hooks"]["PreToolUse"]
state_file = os.environ.get("TEST_HOOK_STATE_FILE")
for line in sys.stdin:
    message = json.loads(line)
    if "id" not in message:
        continue
    state = Path(state_file).read_text().strip() if state_file else os.environ["TEST_HOOK_STATE"]
    source_path = os.environ.get("TEST_HOOK_SOURCE", str(source))
    hooks = [
        {"sourcePath": source_path, "command": item["command"], "matcher": group["matcher"],
         "eventName": "preToolUse", "handlerType": "command", "enabled": state != "disabled",
         "trustStatus": "modified" if state == "modified" else "trusted"}
        for group in groups for item in group["hooks"]
    ]
    results = {
        "initialize": {},
        "config/read": {"config": {"features": {"hooks": state != "off"}}},
        "hooks/list": {"data": [{"cwd": str(cwd), "hooks": [] if state == "unloaded" else hooks, "errors": []}]},
        "turn/start": {"forwarded": True},
    }
    result = results.get(message["method"], {"forwarded": True})
    print(json.dumps({"id": message["id"], "result": result}), flush=True)
    # A goal lets Codex start a turn that no client request announced.
    params = message.get("params") or {}
    if params.get("objective") == "drift then start":
        Path(state_file).write_text("modified")
    if str(params.get("objective", "")).endswith("start"):
        print(json.dumps({"method": "turn/started", "params": {
            "threadId": "fixture", "turn": {"id": "self-started"}}}), flush=True)
    if message["method"] in ("turn/interrupt", "thread/goal/set"):
        print(json.dumps({"method": "test/received", "params": [message["method"], params]}), flush=True)
EOF
chmod +x "$CODEX_SERVER"

for state in unloaded modified disabled off trusted; do
  out=$(TEST_HOOK_STATE="$state" APEXYARD_T3_CODEX_BIN="$CODEX_SERVER" \
    bash "$REALWT/bin/sync-t3-adapter.sh" --check-codex-hooks 2>&1)
  rc=$?
  if [ "$state" = trusted ] && [ "$rc" -eq 0 ]; then
    assert_contains "Codex readiness accepts loaded, enabled, trusted hooks" "$out" "trusted"
  elif [ "$state" != trusted ] && [ "$rc" -eq 1 ]; then
    assert_contains "Codex readiness rejects $state hooks" "$out" "Codex hook readiness"
  else
    bad "Codex readiness for $state" "rc=$rc out=$out"
  fi
done
out=$(TEST_HOOK_STATE=unloaded APEXYARD_T3_CODEX_BIN="$CODEX_SERVER" \
  bash "$REALWT/bin/sync-t3-adapter.sh" --worktree-setup --with-codex 2>&1)
rc=$?
if [ "$rc" -eq 1 ]; then
  assert_contains "explicit Codex setup fails when runtime hooks are missing" "$out" "Codex hook readiness"
else
  bad "explicit Codex setup requires runtime hooks" "rc=$rc out=$out"
fi

# Keep one server alive across an untrusted start, retry, trust, and drift.
if APEXYARD_T3_CODEX_BIN="$CODEX_SERVER" TEST_HOOK_SOURCE="$REALREPO/.codex/hooks.json" \
    python3 - "$REALWT" "$ROOT/harness-adapters/t3/codex-governed" "$TMPROOT/hook-state" <<'PYTEST'
import json
import os
from pathlib import Path
import subprocess
import sys
import time

root, launcher, state_file = map(Path, sys.argv[1:])
state_file.write_text("unloaded")
env = dict(os.environ, TEST_HOOK_STATE_FILE=str(state_file))
with subprocess.Popen([str(launcher), "app-server"], cwd=root, env=env,
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as server:
    events = []

    def read_until(match):
        while True:
            line = server.stdout.readline()
            assert line, "the launcher closed its output"
            message = json.loads(line)
            if match(message):
                return message
            events.append(message)

    def call(request_id, method, params):
        server.stdin.write(json.dumps({"id": request_id, "method": method, "params": params}) + "\n")
        server.stdin.flush()
        return read_until(lambda message: message.get("id") == request_id)

    def received(method):
        return lambda message: message.get("method") == "test/received" and message["params"][0] == method

    assert call(1, "initialize", {})["result"] == {}
    for request_id in (2, 3):
        blocked = call(request_id, "turn/start", {"threadId": "fixture"})
        assert "Required PreToolUse hooks" in blocked["error"]["message"], blocked
    state_file.write_text("trusted")
    assert call(4, "turn/start", {"threadId": "fixture"})["result"]["forwarded"]
    state_file.write_text("modified")
    blocked = call(5, "turn/start", {"threadId": "fixture"})
    assert "Required PreToolUse hooks" in blocked["error"]["message"], blocked
    # A pause stops work, so it must pass while the hooks are untrusted.
    paused = {"threadId": "fixture", "status": "paused"}
    assert call("pause", "thread/goal/set", paused)["result"]["forwarded"]
    # Every other request that can start agent work needs the same check.
    starters = ("turn/steer", "review/start", "thread/goal/set")
    for method in starters:
        blocked = call(method, method, {"threadId": "fixture"})
        assert "Required PreToolUse hooks" in blocked.get("error", {}).get("message", ""), (method, blocked)
    state_file.write_text("trusted")
    for method in starters:
        assert call(method, method, {"threadId": "fixture"})["result"]["forwarded"], method
    # Direct execution reaches no hook, so trusted hooks do not permit it. A
    # method that the launcher does not know is refused for the same reason.
    for method in ("command/exec", "process/spawn", "thread/shellCommand", "mcpServer/tool/call",
                   "fs/writeFile", "config/value/write", "thread/queue/add", "future/method"):
        blocked = call(method, method, {"threadId": "fixture"})
        assert "outside the governed" in blocked.get("error", {}).get("message", ""), (method, blocked)
    assert call("list", "thread/list", {})["result"]["forwarded"]

    # Codex starts goal turns by itself. A ready turn continues.
    events.clear()
    assert call("goal", "thread/goal/set", {"threadId": "fixture", "objective": "start"})["result"]["forwarded"]
    time.sleep(2)
    assert call("after", "thread/list", {})["result"]["forwarded"]
    assert any(e.get("method") == "turn/started" for e in events), events
    assert not any(received("turn/interrupt")(e) for e in events), events
    # A turn that starts after drift is interrupted, and its goal is paused.
    call("drift", "thread/goal/set", {"threadId": "fixture", "objective": "drift then start"})
    interrupt = read_until(received("turn/interrupt"))
    assert interrupt["params"][1] == {"threadId": "fixture", "turnId": "self-started"}, interrupt
    pause = read_until(received("thread/goal/set"))
    assert pause["params"][1] == paused, pause
    state_file.write_text("trusted")
    hook_file = root / ".codex" / "hooks.json"
    original = hook_file.read_bytes()
    try:
        hook_file.write_bytes(original + b" ")
        blocked = call(7, "turn/start", {"threadId": "fixture"})
        assert "Generated hooks have drifted" in blocked["error"]["message"], blocked
    finally:
        hook_file.write_bytes(original)
    server.stdin.close()
    assert server.wait(timeout=4) == 0
PYTEST
then
  ok "governed Codex checks every turn and rejects retries, drift, and direct execution"
else
  bad "governed Codex per-turn readiness" "launcher protocol test failed"
fi

# --- 5. --check-providers accuracy (verified/present/drifted/unsafe) --------
echo "[5] --check-providers status distinctions"
prov_out=$(bash "$REALWT/bin/sync-t3-adapter.sh" --root "$REALWT" --check-providers 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then ok "--check-providers exits 0 on real worktree"; else bad "--check-providers exit" "rc=$rc"; fi
assert_contains "claude-code verified" "$prov_out" "[claude-code] verified"
assert_contains "codex verified" "$prov_out" "[codex] verified"
assert_contains "opencode verified" "$prov_out" "[opencode] verified"
assert_contains "pi verified" "$prov_out" "[pi] verified"
assert_contains "agy verified with mcp policy" "$prov_out" "[agy] verified (in sync)"
assert_contains "agy mentions mcp_t3-code_*" "$prov_out" "mcp_t3-code_*"
assert_contains "notes runtime trust unverified" "$prov_out" "trust unverified"

# Cursor hook description spoofing must NOT verify as overlay
CURSPOOF="$TMPROOT/curspoof"
mkdir -p "$CURSPOOF/.cursor" || die "mkdir CURSPOOF failed"
printf '{"version":1,"hooks":{"sessionStart":[{"command":"true","description":"cursor-session-pin.sh"}]}}\n' > "$CURSPOOF/.cursor/hooks.json"
cur_out=$(bash "$SYNC_SRC" --root "$CURSPOOF" --check-providers 2>&1)
assert_contains "cursor spoofed description is not verified" "$cur_out" "[cursor] present"

# Empty settings.json reports present, not verified
EMPTYROOT="$TMPROOT/emptyroot"
mkdir -p "$EMPTYROOT/.claude" "$EMPTYROOT/.opencode/plugins/apexyard" || die "mkdir EMPTYROOT failed"
printf '{}\n' > "$EMPTYROOT/.claude/settings.json"
printf 'export default {};\n' > "$EMPTYROOT/.opencode/plugins/apexyard/index.ts"
ln -s "$TMPROOT/escape" "$EMPTYROOT/.pi"
empty_prov=$(bash "$SYNC_SRC" --root "$EMPTYROOT" --check-providers 2>&1)
assert_contains "empty settings.json reported as present" "$empty_prov" "[claude-code] present"
assert_contains "legacy opencode layout reported as drifted" "$empty_prov" "[opencode] drifted (legacy in-tree layout"
assert_contains "symlinked .pi reported as unsafe" "$empty_prov" "[pi] unsafe"

# Bare repo discovery does not treat bare dir as a worktree root
BAREDIR="$TMPROOT/repo.git"
git init -q --bare "$BAREDIR" || die "git init bare failed"
bare_out=$(bash "$SYNC_SRC" --root "$BAREDIR" --check-providers 2>&1)
assert_contains "bare repo handled explicitly" "$bare_out" "bare repository"

# --- 6. Workflow allowlist, semantics, T3CODE_HOME, and guards --------------
echo "[6] Workflow templates, allowlist, T3CODE_HOME, and guards"
for wf in "$WF_SRC"/*.ts; do
  [ -f "$wf" ] || continue
  base=$(basename "$wf")
  wf_code=$(grep -v '^[[:space:]]*//' "$wf")
  if printf '%s\n' "$wf_code" | grep -qE 'from[[:space:]]+["'\'']effect'; then
    bad "workflow $base no effect import" "must not import from effect"
  else
    ok "workflow $base has no effect import"
  fi
  if printf '%s\n' "$wf_code" | grep -qE '(^|[^A-Za-z0-9_])(enum|namespace)([^A-Za-z0-9_]|$)'; then
    bad "workflow $base erasable TS" "contains non-erasable enum/namespace"
  else
    ok "workflow $base uses erasable TS"
  fi
  assert_contains "workflow $base uses T3 global" "$wf_code" "= T3;"
done

pr_wf_code=$(grep -v '^[[:space:]]*//' "$WF_SRC/apexyard-pr-review.ts")
assert_not_contains "pr-review workflow does not return mergeApproved: true" "$pr_wf_code" "mergeApproved: true"
assert_contains "pr-review workflow sets authoritativeGateVerified: false" "$pr_wf_code" "authoritativeGateVerified: false"

# Allowlist ignores stray .ts files
WFROOT="$TMPROOT/wfroot"
mkdir -p "$WFROOT/harness-adapters/t3/workflows" || die "mkdir WFROOT failed"
cp "$WF_SRC/apexyard-checks.ts" "$WF_SRC/apexyard-pr-review.ts" "$WFROOT/harness-adapters/t3/workflows/" || die "cp wf failed"
printf 'export default 1;\n' > "$WFROOT/harness-adapters/t3/workflows/unintended.ts"

T3HOME="$TMPROOT/custom-t3-home"
wf_out=$(unset T3CODE_WORKFLOWS; T3CODE_HOME="$T3HOME" bash "$SYNC_SRC" --root "$WFROOT" --install-workflows 2>&1)
rc=$?
if [ "$rc" -eq 0 ] \
  && [ -f "$T3HOME/workflows/apexyard-checks.ts" ] \
  && [ -f "$T3HOME/workflows/apexyard-pr-review.ts" ] \
  && [ ! -e "$T3HOME/workflows/unintended.ts" ]; then
  ok "--install-workflows honors T3CODE_HOME and installs allowlist only"
else
  bad "--install-workflows allowlist/T3CODE_HOME" "rc=$rc out=$wf_out"
fi
assert_contains "prints Labs prerequisite" "$wf_out" "Labs feature"

# Idempotency, modified refusal, --force, symlink target & dir
wf_out2=$(unset T3CODE_WORKFLOWS; T3CODE_HOME="$T3HOME" bash "$SYNC_SRC" --root "$WFROOT" --install-workflows 2>&1)
assert_contains "--install-workflows is idempotent" "$wf_out2" "[unchanged]"

printf '// modified\n' >> "$T3HOME/workflows/apexyard-checks.ts"
if (unset T3CODE_WORKFLOWS; T3CODE_HOME="$T3HOME" bash "$SYNC_SRC" --root "$WFROOT" --install-workflows >/dev/null 2>&1); then
  bad "workflow overwrite guard" "should fail"
else
  ok "--install-workflows refuses modified file without --force"
fi

if (unset T3CODE_WORKFLOWS; T3CODE_HOME="$T3HOME" bash "$SYNC_SRC" --root "$WFROOT" --install-workflows --force >/dev/null 2>&1) \
  && cmp -s "$WF_SRC/apexyard-checks.ts" "$T3HOME/workflows/apexyard-checks.ts"; then
  ok "--install-workflows --force replaces modified file"
else
  bad "--install-workflows --force" "file not restored"
fi

# Symlinked SECOND workflow target file must abort Pass 1 before writing FIRST
WFSYMFILE="$TMPROOT/wf-symfile"
mkdir -p "$WFSYMFILE" || die "mkdir WFSYMFILE failed"
ln -s "$TMPROOT/target.json" "$WFSYMFILE/apexyard-pr-review.ts"
if bash "$SYNC_SRC" --root "$WFROOT" --install-workflows --workflows-dir "$WFSYMFILE" >/dev/null 2>&1; then
  bad "workflow symlink target guard" "should fail"
else
  ok "--install-workflows refuses symlinked second workflow target file"
fi
if [ ! -e "$WFSYMFILE/apexyard-checks.ts" ]; then
  ok "--install-workflows validates all targets before writing first file"
else
  bad "--install-workflows two-pass validation" "wrote first file despite second failing"
fi

WFSYMDIR="$TMPROOT/wf-symdir"
ln -s "$T3HOME/workflows" "$WFSYMDIR"
if bash "$SYNC_SRC" --root "$WFROOT" --install-workflows --workflows-dir "$WFSYMDIR" >/dev/null 2>&1; then
  bad "workflow symlink dir guard" "should fail"
else
  ok "--install-workflows refuses symlinked destination directory"
fi

# --- 7. Ownership manifest classifies root t3.json as adopter ---------------
echo "[7] Ownership manifest classification for t3.json"
if [ -f "$ROOT/bin/_lib-ownership.sh" ]; then
  t3_owner=$(OWNERSHIP_MANIFEST="$ROOT/.claude/ownership-manifest.yaml" bash -c '. "$1"; ownership_class "t3.json"' _ "$ROOT/bin/_lib-ownership.sh" 2>&1)
  if [ "$t3_owner" = "adopter" ]; then
    ok "ownership manifest classifies root t3.json as adopter"
  else
    bad "ownership manifest t3.json" "expected adopter, got: $t3_owner"
  fi
else
  bad "ownership lib present" "missing $ROOT/bin/_lib-ownership.sh"
fi

# --- 8. Fail-closed verification: agy-hook.sh denies mcp_t3-code_* ----------
echo "[8] Fail-closed agy-hook.sh check on mcp_t3-code_* tools"
if [ -f "$AGY_WRAPPER" ]; then
  for mcp_tool in mcp_t3-code_delegate_task mcp_t3-code_tool_call; do
    payload=$(jq -cn --arg t "$mcp_tool" --arg ws "$ROOT" '{
      toolCall: {name: $t, args: {toolSummary: "t3 test"}},
      conversationId: "0b6c5e1a-7f0e-4c39-9d0e-3c1f5a2b9e11",
      workspacePaths: [$ws],
      cwd: $ws
    }')
    resp=$(printf '%s' "$payload" | bash "$AGY_WRAPPER" PreToolUse 2>&1)
    rc=$?
    if [ "$rc" -eq 0 ] \
      && printf '%s' "$resp" | jq -e --arg t "$mcp_tool" '
        .decision == "deny"
        and (.reason | contains("is not routed by the ApexYard adapter"))
        and (.reason | contains($t))
      ' >/dev/null 2>&1; then
      ok "agy-hook.sh denies $mcp_tool with unrouted-tool reason"
    else
      bad "agy-hook.sh denies $mcp_tool" "rc=$rc resp=$resp"
    fi
  done
else
  bad "agy-hook.sh present" "missing $AGY_WRAPPER"
fi

echo ""
echo "Summary: $PASS passed, $FAIL failed"
if [ "$FAIL" -ne 0 ]; then
  echo "Failed cases:$FAILED" >&2
  exit 1
fi
exit 0
