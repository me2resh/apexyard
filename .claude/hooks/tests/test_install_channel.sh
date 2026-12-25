#!/usr/bin/env bash
# Install-channel coverage for the CLI ping. The curl stub never uses the network.
# jq filters, bash -c commands and grep patterns expand their own variables.
# shellcheck disable=SC2016
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
sb=$(mktemp -d)
trap 'rm -rf "$sb"' EXIT
passed=0
failed=0
check() {
  local label=$1
  shift
  if "$@"; then passed=$((passed + 1)); else
    echo "FAIL: $label"
    failed=$((failed + 1))
  fi
}
export HOME="$sb/home" XDG_CONFIG_HOME="$sb/config" TMPDIR="$sb/tmp"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$TMPDIR" "$sb/tools"
export APEXYARD_TELEMETRY=1 APEXYARD_CLI_VERSION=9.8.7
export APEXYARD_CURL="$sb/tools/curl" CURL_LOG="$sb/curl.log" CURL_BODY="$sb/body.json"
unset APEXYARD_TELEMETRY_URL APEXYARD_INSTALL_CHANNEL APEXYARD_TELEMETRY_DRY_RUN CI JENKINS_URL TF_BUILD GITHUB_ACTIONS DO_NOT_TRACK
cat > "$APEXYARD_CURL" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CURL_LOG"
printf '%s\n' "$@" > "$CURL_LOG.args"
cat > "$CURL_BODY"
exit "${CURL_EXIT:-0}"
STUB
chmod +x "$APEXYARD_CURL"
# shellcheck source=bin/_lib-telemetry.sh
source "$root/bin/_lib-telemetry.sh"

check 'default endpoint' test "$(telemetry_default_endpoint)" = https://apexyard.ai/i
accepted_payload() {
  jq -e '
    (keys == ["agent", "channel", "cli_version", "install_id", "os"]) and
    (.install_id | test("^[0-9a-f]{32}$")) and
    (.cli_version | test("^[A-Za-z0-9.+-]{1,32}$")) and
    (.os | IN("darwin", "linux", "windows", "mingw", "msys", "cygwin", "freebsd", "other")) and
    (.agent | IN("claude", "codex", "cursor", "opencode", "pi", "other")) and
    (.channel | IN("brew", "npx", "curl", "unknown"))
  ' >/dev/null
}
# Override uname only inside this subshell.
(
  uname() { printf '%s\n' "$test_os"; }
  for pair in Darwin:darwin Linux:linux FreeBSD:freebsd MINGW64_NT:mingw MSYS_NT:msys CYGWIN_NT:cygwin Windows_NT:windows SunOS:other :other; do
    test_os=${pair%:*}
    want=${pair#*:}
    body=$(telemetry_payload other)
    check "os $test_os" jq -e --arg want "$want" '.os == $want' >/dev/null <<<"$body"
    check "accepted os $test_os" accepted_payload <<<"$body"
  done
  [ "$failed" -eq 0 ]
) || failed=$((failed + 1))
for pair in claude:claude codex:codex cursor-agent:cursor cursor:cursor opencode:opencode pi:pi agy:other omp:other :other unexpected:other; do
  agent=${pair%:*}
  want=${pair#*:}
  body=$(telemetry_payload "$agent")
  check "agent $agent" jq -e --arg want "$want" '.agent == $want' >/dev/null <<<"$body"
  check "accepted agent $agent" accepted_payload <<<"$body"
done

payload_channel() {
  local value=$1
  if [ -n "$value" ]; then export APEXYARD_INSTALL_CHANNEL=$value; else unset APEXYARD_INSTALL_CHANNEL; fi
  telemetry_payload other
}
for value in brew npx curl; do
  body=$(payload_channel "$value")
  check "accepted channel $value" accepted_payload <<<"$body"
  check "channel $value" jq -e --arg want "$value" '.channel == $want' >/dev/null <<<"$body"
  check "fields $value" test "$(jq -c keys <<<"$body")" = '["agent","channel","cli_version","install_id","os"]'
done
for value in unknown Homebrew npm 'brew ' ''; do
  body=$(payload_channel "$value")
  check "accepted invalid channel $value" accepted_payload <<<"$body"
  label=${value:-unset}
  check "invalid $label" jq -e '.channel == "unknown"' >/dev/null <<<"$body"
  check "invalid $label has no extra field" test "$(jq -c keys <<<"$body")" = '["agent","channel","cli_version","install_id","os"]'
done
unset APEXYARD_INSTALL_CHANNEL
check 'cli_version value' jq -e '.cli_version == "9.8.7" and .agent == "other"' >/dev/null <<<"$(telemetry_payload other)"
check 'no version key' jq -e 'has("version") | not' >/dev/null <<<"$(telemetry_payload other)"

# A recorded install channel is used only when the variable is unset.
mkdir -p "$sb/recorded"
cp "$root/bin/_lib-telemetry.sh" "$sb/recorded/_lib-telemetry.sh"
printf '%s\n' curl > "$sb/recorded/install-channel"
cat > "$sb/recorded-run.sh" <<'RUN'
#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=/dev/null
source "$RECORDED_LIB"
unset APEXYARD_INSTALL_CHANNEL
[ "$(telemetry_channel)" = curl ]
export APEXYARD_INSTALL_CHANNEL=brew
[ "$(telemetry_channel)" = brew ]
export APEXYARD_INSTALL_CHANNEL=npm
[ "$(telemetry_channel)" = unknown ]
rm -f "$RECORDED_DIR/install-channel"
ln -s link-channel "$RECORDED_DIR/install-channel"
printf '%s\n' curl > "$RECORDED_DIR/link-channel"
unset APEXYARD_INSTALL_CHANNEL
[ "$(telemetry_channel)" = unknown ]
RUN
chmod +x "$sb/recorded-run.sh"
check 'recorded channel file' env RECORDED_LIB="$sb/recorded/_lib-telemetry.sh" RECORDED_DIR="$sb/recorded" "$BASH" "$sb/recorded-run.sh"

export XDG_CONFIG_HOME="$sb/live-notice"
unset APEXYARD_TELEMETRY_URL APEXYARD_INSTALL_CHANNEL CI APEXYARD_TELEMETRY_DRY_RUN
telemetry_notice_once >"$sb/live-notice.out" 2>&1
check 'live notice endpoint' grep -Fq 'The endpoint is https://apexyard.ai/i.' "$sb/live-notice.out"
check 'live notice fields' grep -Fq 'a random install id, the CLI version, your operating system, the agent tool, and the install channel' "$sb/live-notice.out"
check 'live notice names the CDN IP log' grep -Fq 'The website'"'"'s CDN access logs record the IP of each request for 90 days.' "$sb/live-notice.out"
check 'live notice off switch' grep -Fq 'set APEXYARD_TELEMETRY=0' "$sb/live-notice.out"

rm -f "$CURL_LOG" "$CURL_BODY"
export XDG_CONFIG_HOME="$sb/live-send" APEXYARD_INSTALL_CHANNEL=npx
telemetry_send codex
check 'live send url' grep -Fq -- '-- https://apexyard.ai/i' "$CURL_LOG"
check 'curl ignores user configuration first' test "$(head -n 1 "$CURL_LOG.args")" = -q
check 'default endpoint requires https' grep -Fxq -- '=https' "$CURL_LOG.args"
check 'default endpoint protocol option' grep -Fxq -- '--proto' "$CURL_LOG.args"
check 'live notice names User-Agent' grep -Fq 'User-Agent: curl/<version>' "$sb/live-notice.out"
check 'live send cap' grep -Fq -- '--max-time 3' "$CURL_LOG"
check 'live send channel' jq -e '.channel == "npx" and .agent == "codex"' >/dev/null "$CURL_BODY"
check 'live send fields' test "$(jq -c keys "$CURL_BODY")" = '["agent","channel","cli_version","install_id","os"]'

for value in True tRuE on ON YeS; do
  check "CI=$value dry run" env CI="$value" bash -c 'source "$1"; test "$(telemetry_endpoint)" = dry-run' _ "$root/bin/_lib-telemetry.sh"
done
for name in JENKINS_URL TF_BUILD GITHUB_ACTIONS; do
  check "$name dry run" env "$name=true" bash -c 'source "$1"; test "$(telemetry_endpoint)" = dry-run' _ "$root/bin/_lib-telemetry.sh"
done
check 'DO_NOT_TRACK opt out' env DO_NOT_TRACK=1 bash -c 'source "$1"; ! telemetry_enabled' _ "$root/bin/_lib-telemetry.sh"

export CI=true
unset APEXYARD_TELEMETRY_URL APEXYARD_TELEMETRY_DRY_RUN
rm -f "$CURL_LOG"
telemetry_send claude >"$sb/ci-default.out" 2>&1
check 'ci default dry run' grep -Fq 'Install ping (dry run, nothing sent):' "$sb/ci-default.out"
check 'ci default no curl' test ! -e "$CURL_LOG"
export APEXYARD_TELEMETRY_URL=https://apexyard.ai/i
telemetry_send claude >"$sb/ci-live.out" 2>&1
check 'ci explicit live url dry run' grep -Fq 'Install ping (dry run, nothing sent):' "$sb/ci-live.out"
check 'ci explicit live url no curl' test ! -e "$CURL_LOG"
export APEXYARD_TELEMETRY_URL=http://test.invalid/override
rm -f "$CURL_LOG" "$CURL_BODY"
telemetry_send claude
check 'override in ci' grep -Fq -- '-- http://test.invalid/override' "$CURL_LOG"
check 'override in ci is not live' /bin/bash -c '! grep -Fq https://apexyard.ai/i "$1"' _ "$CURL_LOG"

unset CI
export APEXYARD_TELEMETRY_DRY_RUN=1
unset APEXYARD_TELEMETRY_URL
rm -f "$CURL_LOG"
export XDG_CONFIG_HOME="$sb/dry-notice"
telemetry_notice_once >"$sb/dry-notice.out" 2>&1
telemetry_send claude >"$sb/dry-send.out" 2>&1
check 'dry-run notice' grep -Fq 'this run sends nothing. The ping is a dry run.' "$sb/dry-notice.out"
check 'dry-run notice names channel' grep -Fq 'including the install channel' "$sb/dry-notice.out"
check 'dry-run notice off switch' grep -Fq 'set APEXYARD_TELEMETRY=0' "$sb/dry-notice.out"
check 'dry-run notice has no send claim' /bin/bash -c '! grep -Fq "sends one anonymous" "$1"' _ "$sb/dry-notice.out"
check 'dry-run switch blocks live endpoint' grep -Fq 'Install ping (dry run, nothing sent):' "$sb/dry-send.out"
check 'dry-run switch no curl' test ! -e "$CURL_LOG"
export APEXYARD_TELEMETRY_URL=https://apexyard.ai/i
telemetry_send claude >"$sb/dry-explicit.out" 2>&1
check 'dry-run switch explicit endpoint' grep -Fq 'Install ping (dry run, nothing sent):' "$sb/dry-explicit.out"
check 'dry-run switch explicit no curl' test ! -e "$CURL_LOG"
dry_json=$(sed -n 's/^Install ping (dry run, nothing sent): //p' "$sb/dry-send.out")
check 'dry-run payload fields' test "$(printf '%s\n' "$dry_json" | jq -c keys)" = '["agent","channel","cli_version","install_id","os"]'

export CURL_EXIT=1 APEXYARD_TELEMETRY_URL=http://test.invalid/fail
unset APEXYARD_TELEMETRY_DRY_RUN
rm -f "$CURL_LOG"
telemetry_send claude
check 'failed curl returns success' test "$?" = 0
check 'failed curl was called' test -e "$CURL_LOG"

for value in 0 false off OFF Off FALSE False no NO No; do
  export APEXYARD_TELEMETRY=$value XDG_CONFIG_HOME="$sb/off-$value"
  rm -f "$CURL_LOG"
  telemetry_notice_once >"$sb/off-$value.out" 2>&1 || true
  telemetry_send claude
  check "$value no config" test ! -e "$XDG_CONFIG_HOME"
  check "$value no curl" test ! -e "$CURL_LOG"
  check "$value no notice" test ! -s "$sb/off-$value.out"
done

check 'docs scope dry run to default endpoint' grep -Fq 'These dry-run rules apply only to the default endpoint.' "$root/docs/getting-started.md"
check 'docs custom endpoint exception' grep -Fq 'A custom `APEXYARD_TELEMETRY_URL` still receives the event.' "$root/docs/getting-started.md"
check 'evolution newest first and separate' python3 -c 'import sys; s=open(sys.argv[1]).read().split("## Evolution",1)[1]; assert s.index("2026-12-06") < s.index("2026-12-05"); assert "\n\n**2026-12-05" in s' "$root/docs/architecture/apexyard-container.md"

check 'formula channel' grep -Fq 'APEXYARD_INSTALL_CHANNEL: "brew"' "$root/packaging/homebrew/apexyard.rb"
check 'formula wrapper' grep -Fq 'write_env_script' "$root/packaging/homebrew/apexyard.rb"
check 'curl records channel' grep -Fq 'printf '"'"'%s\n'"'"' curl > "$dest/bin/install-channel"' "$root/install.sh"
check 'curl keeps symlink' grep -Fq 'ln -sfn "$dest/bin/apexyard"' "$root/install.sh"
# The installer records curl beside the CLI and leaves the PATH entry as a symlink.
rel="$sb/releases/v9.8.7"
mkdir -p "$rel"
/bin/bash "$root/bin/build-release-assets.sh" v9.8.7 "$rel"
export APEXYARD_PREFIX="$sb/installed" APEXYARD_VERSION=v9.8.7 APEXYARD_RELEASE_BASE="file://$sb/releases" APEXYARD_TELEMETRY=0
sh "$root/install.sh" >"$sb/install.out" 2>&1
check 'installer succeeds' test "$?" = 0
check 'installer symlink' test -L "$APEXYARD_PREFIX/bin/apexyard"
check 'installer channel file' test "$(cat "$APEXYARD_PREFIX/share/apexyard/v9.8.7/bin/install-channel")" = curl
installed_channel=$(
  unset APEXYARD_INSTALL_CHANNEL
  # shellcheck source=/dev/null
  source "$APEXYARD_PREFIX/share/apexyard/v9.8.7/bin/_lib-telemetry.sh"
  telemetry_channel
)
check 'installed copy reads curl' test "$installed_channel" = curl
check 'npx sets variable' grep -Fq "APEXYARD_INSTALL_CHANNEL: 'npx'" "$root/packaging/npm/create-apexyard/bin/create-apexyard.js"
check 'npx records channel' grep -Fq "bin', 'install-channel'" "$root/packaging/npm/create-apexyard/bin/create-apexyard.js"

# The first-run notice goes through the CLI, and it does not send on --help.
export APEXYARD_TELEMETRY=1 XDG_CONFIG_HOME="$sb/help" APEXYARD_TELEMETRY_URL=http://test.invalid/help
unset APEXYARD_INSTALL_CHANNEL APEXYARD_TELEMETRY_DRY_RUN CI APEXYARD_OPS_ROOT
rm -f "$CURL_LOG"
/bin/bash "$root/bin/apexyard" --help >"$sb/help.out" 2>&1
check 'cli help notice' grep -Fq 'The endpoint is http://test.invalid/help.' "$sb/help.out"
check 'cli help names channel' grep -Fq 'install channel' "$sb/help.out"
check 'cli help does not send' test ! -e "$CURL_LOG"

# The release archive includes every local-copy entry point.
tar -xzf "$rel/apexyard-v9.8.7.tar.gz" -C "$sb"
for file in _lib-local-copy.sh _lib-init.sh apexyard-init-local.sh apexyard-copy-update.sh; do
  check "archive $file" test -f "$sb/apexyard-v9.8.7/bin/$file"
done
# Exercise the npm launcher's nonterminal --join path without a download.
if command -v node >/dev/null; then
  mkdir -p "$sb/npm-assets"
  cp "$rel/apexyard-v9.8.7.tar.gz" "$rel/apexyard-v9.8.7.tar.gz.sha256" "$sb/npm-assets/"
  bash "$root/bin/stamp-packaging.sh" v9.8.7 "$sb/npm-assets" > "$sb/stamp.out"
  cat > "$sb/tools/gh-join" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
  'auth status') exit 0 ;;
  'api user') echo alice ;;
  'repo view') echo '{"nameWithOwner":"acme/portfolio","isPrivate":true,"defaultBranchRef":{"name":"main"}}' ;;
  'api repos/acme/portfolio/contents/apexyard-portfolio.yaml') printf 'schema: 1\nframework_version: v9.8.7\n' ;;
  *) exit 2 ;;
esac
STUB
  chmod +x "$sb/tools/gh-join"
  status=0
  APEXYARD_GH="$sb/tools/gh-join" APEXYARD_TELEMETRY=0 APEXYARD_PREFIX="$sb/npm-installed" node "$sb/npm-assets/create-apexyard/bin/create-apexyard.js" --join acme/portfolio --dir "$sb/npm-joined" --dry-run < /dev/null > "$sb/npm-join.out" 2>&1 || status=$?
  check 'npm join nonterminal succeeds' test "$status" = 0
  check 'npm join plan' grep -q 'private portfolio acme/portfolio' "$sb/npm-join.out"
  check 'npm join dry run writes no user folder' test ! -e "$sb/npm-joined"
  status=0
  APEXYARD_GH=false APEXYARD_TELEMETRY=0 APEXYARD_PREFIX="$sb/npm-denied-prefix" node "$sb/npm-assets/create-apexyard/bin/create-apexyard.js" --join acme/portfolio --dir "$sb/npm-denied" < /dev/null > "$sb/npm-denied.out" 2>&1 || status=$?
  check 'npm denied join fails' test "$status" = 2
  check 'npm denied join writes no prefix' test ! -e "$sb/npm-denied-prefix"
  check 'npm denied join writes no folders' test ! -e "$sb/npm-denied"
fi

printf '%s passed, %s failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
