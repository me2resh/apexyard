# Hook timeout profile: December 2026

## Scope and method

This profile supports me2resh/apexyard#2300.
It sets the `timeout` value for each command hook entry in `.claude/settings.json` that had none.
It also records the one entry that had a timeout under 10 seconds.
Claude Code uses a default timeout of 600 seconds for a command hook with no `timeout`.
The `timeout` field is in seconds.

The host is macOS on arm64, with `/bin/bash` 3.2.
All times are in milliseconds.
n is 20 runs for each route.
p50 is the median. p95 is the 95th percentile, by nearest rank: the value at rank ceil(0.95 x n) of the sorted samples.
For n = 20 this is the 19th value.

Each run pipes one realistic payload into the exact wrapper command from `.claude/settings.json`.
The run uses the worktree as the working directory and a 90 second hard limit for each call.
No call reached the limit.
The method matches the "faithful harness" in `docs/perf/hook-fail-closed-profile-2026-10.md`.
It does not include the time that Claude Code spends to start the hook.
The harness used no session id and a scratch pin directory, so no pin state was written.

## Results

| Hook | Event | Route measured | n | p50 | p95 | max |
|------|-------|----------------|---|-----|-----|-----|
| `block-forged-menu-approval.sh` | PreToolUse | Write, in-tree path | 20 | 21 | 29 | 212 |
| `require-migration-ticket.sh` | PreToolUse | Write, in-tree path | 20 | 130 | 142 | 269 |
| `require-migration-ticket.sh` | PreToolUse | Write, migration path | 20 | 1584 | 1802 | 1847 |
| `detect-role-trigger.sh` | PreToolUse | Write, in-tree path | 20 | 33 | 39 | 191 |
| `warn-review-marker-write.sh` | PreToolUse | Write, in-tree path | 20 | 27 | 55 | 161 |
| `warn-review-marker-write.sh` | PreToolUse | Write, review marker path | 20 | 124 | 146 | 168 |
| `detect-role-trigger.sh` | UserPromptSubmit | prompt | 20 | 20 | 23 | 26 |
| `detect-skill-intent.sh` | UserPromptSubmit | prompt | 20 | 11 | 19 | 203 |
| `record-menu-approval.sh` | PostToolUse | AskUserQuestion | 20 | 58 | 65 | 241 |
| `auto-code-review.sh` | PostToolUse | Bash, `git status` | 20 | 30 | 33 | 165 |
| `auto-code-review.sh` | PostToolUse | Bash, `gh pr create` output | 20 | 101 | 110 | 110 |
| `warn-stale-review-markers.sh` | PostToolUse | Bash, `git status` | 20 | 38 | 43 | 159 |
| `warn-stale-review-markers.sh` | PostToolUse | Bash, `git push` | 20 | 107 | 115 | 119 |
| `warn-unqualified-review-marker.sh` | PostToolUse | Bash, `git status` | 20 | 17 | 22 | 150 |
| `maintain-docs-index.sh` | PostToolUse | Write, non-docs path | 20 | 54 | 67 | 185 |
| `maintain-docs-index.sh` | PostToolUse | Write, docs path | 20 | 52 | 65 | 131 |
| `inject-project-context.sh` | PostToolUse | Read, in-tree path | 20 | 25 | 29 | 167 |
| `inject-project-context.sh` | PostToolUse | Grep | 20 | 20 | 21 | 22 |
| `dispatch-session-start.sh` | SessionStart | startup | 20 | 754 | 873 | 1509 |

`warn-unqualified-review-marker.sh` has two PostToolUse entries (Bash matcher and Write matcher).
Both entries run the same script. The table records the Bash route.
The script reads the payload and exits when no review marker is involved, so the Write route is not slower.

## Timeout rule and chosen values

The rule is the one in `test_settings_fail_closed.sh`:
timeout >= 5 x p95, and never under 10 seconds.
The slowest route p95 of the entry sets the value.
A timeout is rounded up to a tidy value.

| Entry | Slowest p95 | 5 x p95 | Floor | Chosen timeout |
|-------|-------------|---------|-------|----------------|
| PreToolUse `block-forged-menu-approval.sh` | 29 | 145 | 10000 | 10 seconds |
| PreToolUse `require-migration-ticket.sh` | 1802 | 9010 | 10000 | 60 seconds (network) |
| PreToolUse `detect-role-trigger.sh` | 39 | 195 | 10000 | 10 seconds |
| PreToolUse `warn-review-marker-write.sh` | 146 | 730 | 10000 | 10 seconds |
| UserPromptSubmit `detect-role-trigger.sh` | 23 | 115 | 10000 | 10 seconds |
| UserPromptSubmit `detect-skill-intent.sh` | 19 | 95 | 10000 | 10 seconds |
| PostToolUse `record-menu-approval.sh` | 65 | 325 | 10000 | 10 seconds |
| PostToolUse `auto-code-review.sh` | 110 | 550 | 10000 | 10 seconds |
| PostToolUse `warn-stale-review-markers.sh` | 115 | 575 | 10000 | 30 seconds (network) |
| PostToolUse `warn-unqualified-review-marker.sh` (2 entries) | 22 | 110 | 10000 | 10 seconds |
| PostToolUse `maintain-docs-index.sh` | 67 | 335 | 10000 | 10 seconds |
| PostToolUse `inject-project-context.sh` (was 3 seconds) | 29 | 145 | 10000 | 10 seconds |
| SessionStart `dispatch-session-start.sh` | 873 | 4365 | 10000 | 30 seconds |

### Network hooks

Three hooks of these can use the network. Each gets more than the 10 second floor.

- `require-migration-ticket.sh` looks up the active ticket in the tracker (`_lib-tracker.sh`) when the target is a migration file. The lookup has no time limit of its own. This hook has no `onFailure`, so a timeout lets the write through. The 60 second value gives a slow tracker time to answer, so the gate can still block. It is still far below the 600 second default.
- `warn-stale-review-markers.sh` looks up the PR on the forge after a push. It is advisory. The value is 30 seconds.
- `dispatch-session-start.sh` is described below.

It runs `check-upstream-drift.sh`, which calls `git fetch` under a 3 second watchdog.
The measured p95 is for a run where the fetch was cached or fast.
A slow network adds up to the watchdog limit to the wall time of the dispatcher.
The dispatcher runs its sub-hooks in parallel, so one slow fetch does not add up.
The chosen value of 30 seconds leaves room for a slow fetch and is still far below the 600 second default.
Every other hook in the table reads local files only, so the 10 second floor applies.

### The `inject-project-context.sh` entry

This entry already had a `timeout` of 3 seconds.
The #2300 acceptance criteria require 10 seconds or more for every entry.
The new value is 10 seconds. The measured p95 of 29 ms is far under it.

### No `onFailure` change

No entry gets an `onFailure` field.
On a timeout, a hook that has no `onFailure` does not block the tool call.
`test_settings_fail_closed.sh` still lists the only entries that set `onFailure`.

### Other hook files

- `.cursor/hooks.json` has one command, `cursor-session-pin.sh`. It is left as it is. See the PR body for the reason.
- The `hooks/hooks.json` files of the plugins have no command hooks.
- `marketplace/safety-hooks/.claude/settings.snippet.json` is a hand-written example for adopters. It is not generated from `.claude/settings.json`. It is left as it is.
