#!/usr/bin/env bash
# shellcheck disable=SC2016  # Backticks in the expected Markdown are literal.
# /harness-map refresh on a fixture repo (me2resh/apexyard#2176, AgDR-0326).
# Scenario: "refresh after drift".

# shellcheck disable=SC1091
. "$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_helpers.sh"

R="$SB/app"
make_repo "$R"
write_ci "$R" 'make test'
mkdir -p "$R/docs/agdr"
printf '# AgDR-0001: Use Postgres\n' > "$R/docs/agdr/AgDR-0001-use-postgres.md"
commit_all "$R" init 2026-10-20T12:00:00
old_sha=$(git -C "$R" rev-parse --short HEAD)

# A map verified 40 days ago.
mkdir -p "$SB/notes"
printf 'Checkout flow, tested in `test/checkout.test.js`.\n' > "$SB/notes/features.md"
printf 'One HTTP server and one job runner.\n' > "$SB/notes/blocks.md"
printf 'Money is stored in cents.\n' > "$SB/notes/everywhere.md"
printf 'An app that sells shoes.\n' > "$SB/notes/summary.md"
HARNESS_MAP_TODAY=2026-10-22 "$SCRIPTS/write-map.sh" "$R" --notes "$SB/notes" > /dev/null 2>&1
commit_all "$R" 'docs: add map' 2026-10-22T12:00:00
A="$R/docs/harness-map/architecture.md"
check 'old map was verified 40 days before today' grep -qx "Last verified: 2026-10-22 at $old_sha." "$A"
check 'old map is stale today' test "$("$CHECK" --root "$R" > /dev/null 2>&1; echo $?)" = 1

# Drift: a new decision record and a changed CI test command.
printf '# AgDR-0002: Use a queue for email\n' > "$R/docs/agdr/AgDR-0002-email-queue.md"
write_ci "$R" 'npm test'
commit_all "$R" 'feat: email queue' 2026-11-20T12:00:00
head=$(git -C "$R" rev-parse --short HEAD)

"$SCRIPTS/repo-facts.sh" "$R" > "$SB/facts"
check 'facts list the record added after Last verified' grep -qx 'new_record: docs/agdr/AgDR-0002-email-queue.md' "$SB/facts"
check 'facts count the files changed after Last verified' grep -qx 'changes_since_verified: 2 files' "$SB/facts"

blocks_before=$(awk '/^## Building blocks$/{f=1;next} /^## /{f=0} f' "$A")
summary_before=$(awk '/^## What this repo is$/{f=1;next} /^## /{f=0} f' "$R/AGENTS.md")

# The agent found that only the feature list drifted.
mkdir -p "$SB/refresh-notes"
printf 'Checkout flow, tested in `test/checkout.test.js`.\nEmail queue, tested in `test/email.test.js`.\n' > "$SB/refresh-notes/features.md"
"$SCRIPTS/write-map.sh" "$R" --refresh --notes "$SB/refresh-notes" > "$SB/changed" 2> "$SB/err"
check 'refresh exits 0' test "$?" = 0
check 'the map gains the new rule' grep -qF 'rule-id: docs/agdr/AgDR-0002-email-queue' "$R/docs/harness-map/decision-rules.md"
check 'the old rule stays' grep -qF 'rule-id: docs/agdr/AgDR-0001-use-postgres' "$R/docs/harness-map/decision-rules.md"
check 'the drifted feature list changes' grep -qF 'Email queue, tested in' "$A"
check 'the drifted test command changes' grep -qF -- '- Test: `npm test`' "$R/AGENTS.md"
check 'the old test command is gone' test -z "$(grep -F 'make test' "$R/AGENTS.md")"
check 'Last verified shows today and the head commit' grep -qx "Last verified: 2026-12-01 at $head." "$A"
check 'AGENTS.md shows the same Last verified line' grep -qF "Last verified: 2026-12-01 at $head." "$R/AGENTS.md"
check 'verified_on moves to today' grep -qx 'verified_on: 2026-12-01' "$A"
check 'stale_after moves to today plus 30 days' grep -qx 'stale_after: 2026-12-31' "$A"
check 'sources gain the new record' grep -qx '  - "docs/agdr/AgDR-0002-email-queue.md"' "$R/docs/harness-map/decision-rules.md"
check 'a part with no drift keeps its text (building blocks)' \
  test "$(awk '/^## Building blocks$/{f=1;next} /^## /{f=0} f' "$A")" = "$blocks_before"
check 'a part with no drift keeps its text (rules that apply everywhere)' grep -qx 'Money is stored in cents.' "$A"
check 'a part with no drift keeps its text (AGENTS.md summary)' \
  test "$(awk '/^## What this repo is$/{f=1;next} /^## /{f=0} f' "$R/AGENTS.md")" = "$summary_before"
check 'the map is current after refresh' "$CHECK" --root "$R"

# Refresh needs an existing map.
E="$SB/empty"
make_repo "$E"
"$SCRIPTS/write-map.sh" "$E" --refresh > /dev/null 2>&1
check 'refresh without a map exits 2' test "$?" = 2
check 'refresh without a map writes nothing' test ! -e "$E/AGENTS.md"

finish
