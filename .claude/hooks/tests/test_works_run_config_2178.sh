#!/bin/bash
# Offline run-config contract for #2237 / AgDR-0335.
# shellcheck source=/dev/null
. "$(dirname "${BASH_SOURCE[0]:-$0}")/_test-session-isolation.sh"
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
# shellcheck source=/dev/null
. "$root/.claude/hooks/_lib-works-verdict.sh"
config=$(works_config 'projects:
  - name: web
    repo: acme/web
    works_check:
      kind: web
      start: ./start
      ready: http://127.0.0.1:3000/health
      seed: ./seed
      env: [QA_DATABASE_URL]
      ready_timeout_seconds: 12
      run_timeout_seconds: 34' acme/web)
printf '%s' "$config" | jq -e '.kind == "web" and .start == "./start" and .seed == "./seed" and .ready == "http://127.0.0.1:3000/health" and .env == ["QA_DATABASE_URL"] and .ready_timeout_seconds == 12 and .run_timeout_seconds == 34' >/dev/null
config=$(works_config 'projects: [{repo: acme/web, works_check: {kind: web}}]' acme/web)
printf '%s' "$config" | jq -e '.seed == "" and .env == [] and .ready_timeout_seconds == 180 and .run_timeout_seconds == 1800' >/dev/null
printf 'PASS: run config fields and defaults\n'
