#!/usr/bin/env bash
# Stub scripts, bash -c commands, and jq filters expand their own variables.
# shellcheck disable=SC2016
# Test install events with local repositories and a curl stub.
# shellcheck disable=SC1091,SC2154
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
source "$(dirname "${BASH_SOURCE[0]}")/_lib-apexyard-cli.sh"
export APEXYARD_TELEMETRY=1 APEXYARD_CURL="$sb/tools/curl" CURL_LOG="$sb/curl.log" CURL_BODY="$sb/body.json"
unset APEXYARD_TELEMETRY_URL
# Tests never contact the default endpoint (#2121).
export APEXYARD_TELEMETRY_DRY_RUN=1
cat > "$APEXYARD_CURL" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CURL_LOG"
cat > "$CURL_BODY"
exit "${CURL_EXIT:-0}"
STUB
chmod +x "$APEXYARD_CURL"
run_init() {
  local label=$1
  shift
  FAKE_REMOTE="$sb/$label.git" /bin/bash "$CLI" init --one-repo --org private-org --name private-repo \
    --dir "$sb/$label" "$@" > "$sb/$label.out" 2>&1
}
check 'default init succeeds' run_init default
check 'default dry run message' grep -q 'Install ping (dry run, nothing sent):' "$sb/default.out"
check 'default does not call curl' test ! -e "$CURL_LOG"
id=$(cat "$XDG_CONFIG_HOME/apexyard/install-id")
check 'id format' /bin/bash -c '[[ "$1" =~ ^[0-9a-f]{32}$ ]]' _ "$id"
mode=$(stat -c '%a' "$XDG_CONFIG_HOME/apexyard/install-id" 2>/dev/null || stat -f '%Lp' "$XDG_CONFIG_HOME/apexyard/install-id")
check 'id permissions' test "$mode" = 600
check 'dry-run notice' grep -q 'this run sends nothing. The ping is a dry run.' "$sb/default.out"
check 'dry-run notice off switch' grep -q 'set APEXYARD_TELEMETRY=0' "$sb/default.out"
check 'dry-run notice has no send claim' /bin/bash -c '! grep -q "sends one anonymous" "$1"' _ "$sb/default.out"
export APEXYARD_TELEMETRY_URL=http://test.invalid/x
# The dry-run notice marker from the default run must not hide the endpoint notice.
check 'dry-run marker exists before endpoint' test -e "$XDG_CONFIG_HOME/apexyard/telemetry-notice-shown"
check 'stub init succeeds' run_init sent --agent codex
check 'endpoint notice' grep -q 'The endpoint is http://test.invalid/x.' "$sb/sent.out"
check 'endpoint notice fields' grep -q 'a random install id, the CLI version, your operating system, the agent tool, and the install channel' "$sb/sent.out"
check 'endpoint notice off switch' grep -q 'set APEXYARD_TELEMETRY=0' "$sb/sent.out"
check 'one request' test "$(wc -l < "$CURL_LOG" | tr -d ' ')" = 1
check 'curl options' grep -q -- '-fsS --max-time 3 -H Content-Type: application/json --data-binary @- -- http://test.invalid/x' "$CURL_LOG"
check 'exact fields' test "$(jq -c keys "$CURL_BODY")" = '["agent","channel","cli_version","install_id","os"]'
# shellcheck source=bin/_lib-telemetry.sh
source "$(dirname "$CLI")/_lib-telemetry.sh"
check 'default endpoint' test "$(telemetry_default_endpoint)" = https://apexyard.ai/i
check 'accepted payload values' jq -e '
  (.install_id | test("^[0-9a-f]{32}$")) and
  (.cli_version | test("^[A-Za-z0-9.+-]{1,32}$")) and
  (.os | IN("darwin", "linux", "windows", "mingw", "msys", "cygwin", "freebsd", "other")) and
  (.agent | IN("claude", "codex", "cursor", "opencode", "pi", "other")) and
  (.channel | IN("brew", "npx", "curl", "unknown"))
' "$CURL_BODY" >/dev/null
cli_version=$(/bin/bash "$CLI" --version)
check 'field values' jq -e --arg id "$id" --arg version "$cli_version" --arg os "$(telemetry_os)" \
  '.install_id == $id and .cli_version == $version and .os == $os and .agent == "codex"' "$CURL_BODY" > /dev/null
for secret in private-org private-repo "$sb" "$(id -un)"; do
  check 'no private value' /bin/bash -c '! grep -Fq -- "$1" "$2"' _ "$secret" "$CURL_BODY"
done
check 'stable id' test "$(cat "$XDG_CONFIG_HOME/apexyard/install-id")" = "$id"
run_init sent2 --agent codex
check 'notice only once' /bin/bash -c '! grep -q "ApexYard sends one anonymous" "$1"' _ "$sb/sent2.out"
rm -f "$CURL_LOG"
export XDG_CONFIG_HOME="$sb/disabled" APEXYARD_TELEMETRY=0
check 'disabled init succeeds' run_init disabled
check 'disabled no notice or ping' /bin/bash -c '! grep -Eq "ApexYard sends|ApexYard install ping|Install ping" "$1"' _ "$sb/disabled.out"
check 'disabled no id' test ! -e "$XDG_CONFIG_HOME/apexyard/install-id"
check 'disabled no marker' test ! -e "$XDG_CONFIG_HOME/apexyard/telemetry-notice-shown"
check 'disabled no endpoint marker' test ! -e "$XDG_CONFIG_HOME/apexyard/telemetry-notice-endpoint-shown"
check 'disabled no request' test ! -e "$CURL_LOG"
check 'disabled endpoint no notice' /bin/bash -c '! grep -q "ApexYard sends" "$1"' _ "$sb/disabled.out"
export APEXYARD_TELEMETRY=1 XDG_CONFIG_HOME="$sb/config"
if run_init invalid --agent invalid; then rc=0; else rc=$?; fi
check 'invalid agent rejected' test "$rc" = 2
check 'dry init succeeds' run_init dry --dry-run
check 'dry init no request' test ! -e "$CURL_LOG"
mkdir -p "$sb/default/.claude/skills/status" "$sb/default/.claude/skills/preflight"
printf 'exit 0\n' > "$sb/default/.claude/skills/status/briefing.sh"
printf 'exit 0\n' > "$sb/default/.claude/skills/preflight/preflight.sh"
export APEXYARD_AGENT_CMD="$sb/tools/absent-agent"
# Update now executes the shared runner. Use its read-only path in this
# telemetry fixture, which has untracked status and doctor stubs.
for cmd in update status doctor; do
  args=()
  [ "$cmd" != update ] || args=(--check)
  (cd "$sb/default" && /bin/bash "$CLI" "$cmd" ${args[@]+"${args[@]}"}) > "$sb/$cmd.out" 2>&1
  check "$cmd succeeds" test "$?" = 0
  check "$cmd no request" test ! -e "$CURL_LOG"
done
export CURL_EXIT=1
check 'curl failure does not fail init' run_init failure --agent other
check 'failed curl called once' test "$(wc -l < "$CURL_LOG" | tr -d ' ')" = 1
# Test the notice on a command that does not send an event.
export XDG_CONFIG_HOME="$sb/help-config"
/bin/bash "$CLI" --help > "$sb/help.out" 2>&1
check 'help notice' grep -q 'The endpoint is http://test.invalid/x' "$sb/help.out"
check 'help creates no id' test ! -e "$XDG_CONFIG_HOME/apexyard/install-id"
# Test all documented disable values directly.
# shellcheck source=bin/_lib-telemetry.sh
source "$(dirname "$CLI")/_lib-telemetry.sh"
for value in 0 false off; do
  export APEXYARD_TELEMETRY="$value" XDG_CONFIG_HOME="$sb/off-$value"
  telemetry_notice_once
  telemetry_send claude
  check "$value no config" test ! -e "$XDG_CONFIG_HOME"
done
finish
