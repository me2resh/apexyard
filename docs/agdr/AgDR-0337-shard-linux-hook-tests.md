---
id: AgDR-0337
timestamp: 2026-12-06T09:32:29Z
agent: claude
model: claude-opus-5-5
trigger: user-prompt
status: executed
---

# Shard the Linux hook test suite into 3 parallel jobs

> In the context of the Linux hook test job running past its 45-minute limit, facing CI that no PR or dev push could pass, I decided to run each matrix label as 3 weighted shards to achieve results inside the limit with the same runner minutes, accepting about 1 minute of setup per extra job.

## Context

- The `hook tests` job ran the whole suite in one Linux job with a 45-minute limit. dev's last successful run took 43.9 minutes. The first dev run after the 6 Dec 2026 merges was cancelled at 46 minutes. Every open PR timed out the same way.
- `bin/run-hook-tests.sh` already supports `--shard I/N` and `HOOK_TEST_SHARD` / `HOOK_TEST_SHARDS`. It packs tests by weight from `bin/hook-test-weights.txt` (AgDR-0229).
- #1814 removed the macOS shards because of runner cost. Linux never used shards. macOS runners stay banned (AgDR-0259).
- The owner chose sharding on 6 Dec 2026 (#2248).

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Shard each label into 3 jobs (chosen) | Results in about a third of the time. Same total runner minutes plus about 1 minute setup per job. Uses the existing weighted runner | 3 jobs per label instead of 1 |
| Raise the limit to 60 minutes | One-line change | Each PR still waits about 45 minutes. The limit fails again as tests grow |
| Keep one job and rerun on timeout | No change | Most runs time out, so nothing merges |

## Decision

Chosen: **3 weighted shards for each matrix label**, because the runner already balances shards by measured weight and the change keeps cost flat while it removes the timeout.

- The tier step builds the matrix: each label (jq-1.7, and jq-1.8 on heavy and release tiers) gets shards 1/3, 2/3 and 3/3 on `ubuntu-latest`.
- The run step passes `HOOK_TEST_SHARD` and `HOOK_TEST_SHARDS` through its environment.
- The job limit drops to 30 minutes, which leaves room above a shard of about 15 minutes.
- The `hook test suite` summary job still requires every leg, so the dev ruleset check is unchanged.

## Consequences

- A light-tier PR runs 3 jobs. A heavy or release run runs 6 jobs.
- The union of the shards is the full test list. A local check on 6 Dec 2026 gave 145, 147 and 147 tests of 439, with an equal weight of 3998 each, as the runner counts it.
- New slow tests need a line in `bin/hook-test-weights.txt`, or the runner gives them weight 10 and the shards drift apart.

## Artifacts

- Ticket: me2resh/apexyard#2248
- Related: AgDR-0229 (weighted shards), AgDR-0259 (no macOS runners)
