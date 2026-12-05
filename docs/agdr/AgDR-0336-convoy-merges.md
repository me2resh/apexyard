---
id: AgDR-0336
timestamp: 2026-12-05T12:00:00Z
agent: tech-lead
model: claude-opus-5-5
session: n/a
trigger: user-prompt
status: executed
category: security
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Convoy merges: test each merge state of up to 4 approved PRs in one CI round, then merge in order

> Context: several approved PRs wait to merge into one base branch. Concern: each merge starts an update and CI cycle for each other PR. Decision: test each merge state of up to 4 PRs in one parallel CI round. Then merge the unchanged approved heads in order. Goal: every base state passes CI, and every per-PR approval stays intact. Cost: one CI run for each PR in the convoy, and a new pass path in the behind-base check.

## Context

The owner made these decisions on 5 Dec 2026 for me2resh/apexyard#2193. The technical design is `docs/technical-designs/2193-convoy-merges-technical-design.md`.

Each merge makes the other open PRs fall behind their base. Each PR then needs an update, a CI run and a carry-over check (AgDR-0178, AgDR-0232, AgDR-0330). #2192 removed most review cost from that cycle. The CI and update cost remains.

Owner decisions of 1 Dec 2026 fix two limits:

- A convoy holds at most 4 PRs.
- Each PR still needs its own `/approve-merge`. One approval never covers a convoy.

Facts that shaped the options:

- The behind-base stop lives in `approve-merge.sh`, not in a hook (AgDR-0170).
- The `dev` ruleset requires one approving review and dismisses it on each push. Its strict up-to-date policy is off.
- The required checks on `dev` are `hook test suite` and `Verify Ticket ID`. `Verify Ticket ID` runs only on a pull request.
- The ticket asked for one CI run on the integration tip. It also asked that every base state passes the full CI lane. A convoy of N PRs creates N base states. A tip run tests only the last one.

## Options Considered

### D1. Which merge states does the full CI lane test?

| Option | Pros | Cons |
|--------|------|------|
| Every prefix, dispatched together in one round | Each base state passes CI before it exists. Wall time stays near one run. | One run for each PR. AC1 needs new wording. |
| The integration tip only | One run. AC1 as written. | Every state except the last reaches the base untested. AC3 refuses every PR except the last. |
| The tip first, then the other prefixes | Saves runs on a red tip. | Doubles wall time on a green convoy. |

### D2. Does the convoy update each PR branch before its merge?

| Option | Pros | Cons |
|--------|------|------|
| No update. Merge the approved head | Markers, UI approval and PR CI stay valid at the same head. | Needs a ruleset with the strict up-to-date policy off. Needs a new pass path in the behind-base check. |
| Update each branch, then merge | Follows the scope text. Uses the existing carry-over. | Each push dismisses the UI approval. Each update starts a PR CI run that the red-CI gate must wait for. |

### D3. Where does each PR's human approval happen?

| Option | Pros | Cons |
|--------|------|------|
| `/approve-merge N --no-merge` first, then the human-only `/convoy` merges | Follows the scope. Merges follow each other with no human wait. | The convoy holds a merge step. |
| `/convoy` tests only. The human runs `/approve-merge` for each PR in order | Smallest trust surface. | The base can move while the human approves each PR. |
| `/convoy` asks a per-PR menu approval at merge time | One flow. | Adds a menu path inside a long-running command. |

### D4. What is the full CI lane on a prefix commit?

| Option | Pros | Cons |
|--------|------|------|
| Configured dispatch workflows plus the base's required checks, minus PR-only checks | Covers the gate contract. Runs on a ref with no PR. | Two config keys. |
| The base's required checks only | No config. | A required check can come from a workflow with no dispatch trigger. |
| Configured workflows only | Simple. | Can miss a required check. |

### D5. What does the convoy do with a red prefix?

| Option | Pros | Cons |
|--------|------|------|
| Merge the green prefixes before it, drop that PR, start a new round for the rest, no automatic retry | The first red prefix names the failing PR. No extra run. | A flaky test drops a good PR. |
| One automatic re-run of the red prefix before the drop | Tolerates a flaky test. | Doubles cost on a real failure. |
| Stop the whole convoy | Simple. | Wastes the green results. |

### D6. Which projects and PRs can use a convoy?

| Option | Pros | Cons |
|--------|------|------|
| Opt-in per project. Refuse fork, release, sync and CI-workflow PRs, and a strict base policy | Each project confirms its secrets and push-trigger risks first. | Each project must turn it on. |
| On by default, same refusals | No setup. | A convoy ref can start an unfiltered push workflow in a project that never checked it. |
| Opt-in. Allow fork PRs after an owner prompt | Covers outside contributors. | Fork code runs with repository secrets on a convoy ref. |

## Decision

Chosen: the first option of each decision, by the owner on 5 Dec 2026.

1. **D1: test every prefix in one parallel CI round.** Only this option tests each base state. The owner approved the AC1 rewording to "one CI round".
2. **D2: merge each approved head with no update.** An update would dismiss the UI approval and start a PR CI run on each new head.
3. **D3: `/approve-merge N --no-merge` for each PR, then the human-only `/convoy` merges.** Each merge is a bare top-level merge statement, so both merge gate hooks check that PR's own markers.
4. **D4: configured dispatch workflows plus the base's required checks, minus a PR-only list.** Keys: `merge.convoy.workflows` and `merge.convoy.pr_scoped_checks`. An empty workflow list refuses the convoy and fails the evidence check.
5. **D5: merge the green prefixes before the first red one.** Drop that PR. Start a new round for the rest, with no automatic retry.
6. **D6: opt-in with `merge.convoy.enabled`, default false.** Preflight refuses fork, release, sync and CI-workflow PRs. It also refuses a base branch with the strict up-to-date policy on.

### Definitions for D5 and D6

- A red prefix has a recorded run with conclusion `failure`, or a failed required check in a recorded suite.
- A cancelled, timed-out, skipped, neutral or missing run makes the prefix incomplete. A CI wait over `ci_timeout_minutes` does the same.
- An incomplete prefix fails closed. It and every later prefix do not merge. The convoy drops no PR and starts no new round.
- A fork PR has a head repository that differs from the base repository.
- A release PR or a sync PR is a PR for which `merge_classify_pr` gives `release_class` true or a strategy other than `squash`. `approve-merge.sh` uses the same function.
- A CI-workflow PR is a PR whose diff adds, changes, deletes or renames any path under `.github/workflows/`.
- Preflight and the merge step both apply the release and sync rule.

### Evidence check

The behind-base check in `approve-merge.sh` accepts a behind PR when `convoy_evidence_accepts` returns `true`. That function reads every fact from the forge or from an isolated `git merge-tree`. It returns `true` only when all of these conditions hold:

- `merge.convoy.enabled` is `true`, and `merge.convoy.workflows` is not empty.
- The forge tree of the tested prefix commit equals the merge of the PR head and the current base tip.
- That tree and the base tip have the same `.github/workflows` tree.
- Each configured workflow has a successful `workflow_dispatch` run on that commit, and at least one run exists.
- Each run has the recorded `run_attempt` and `check_suite_id`.
- Each required check outside the PR-only list succeeded on that commit, in a recorded check suite.

The local evidence record holds pointers only. An empty lane, or a base branch with no required checks, never accepts a tree.

### Convoy refs

Each project that opts in adds the convoy ref pattern to its existing `.branch.extra_patterns` list (#2083). The logic of `validate-branch-name.sh` does not change. Each ref push and each ref deletion is one literal top-level command with one refspec, so that gate reads it. No library function pushes a ref.

### Delivery

The owner also decided that each delivery slice gets one ticket and one PR, because each slice touches the trust chain.

## Consequences

- Every base state that a convoy creates passed the full CI lane before the merge.
- The convoy writes no review or approval marker. No hook gate changes its logic. `block-unreviewed-merge.sh` and `block-merge-on-red-ci.sh` keep their checks.
- The behind-base check gets one new pass path. Any `unknown`, `timeout` or `false` result falls back to the current rule.
- A convoy of N PRs costs N dispatch runs for each configured workflow in each round. A private project pays for those runs.
- A convoy needs a base branch with the strict up-to-date policy off. Preflight refuses the convoy otherwise.
- A manual re-run of a convoy run changes its attempt number. The evidence check then gives `false`.
- `/approve-merge --no-merge` still runs the behind check. A PR that is already behind with an overlap must update before approval.
- A base change between the check and the merge leaves an untested base state. The post-merge check reads the returned merge commit. It stops the convoy when the tree or the first parent differs.
- The squash tree must equal the `git merge-tree` tree. Slice 1 confirms this before it merges, because slice 1 makes the pass path live.

## Artifacts

- me2resh/apexyard#2193 (parent ticket) and me2resh/apexyard#2192 (blocker, closed)
- `docs/technical-designs/2193-convoy-merges-technical-design.md`
- Design review: PR #2232 at `118344d2`, Tariq, CHANGES REQUESTED, findings 1 to 3 fixed in this revision
- Related records: AgDR-0170, AgDR-0178, AgDR-0232, AgDR-0234, AgDR-0267, AgDR-0330, AgDR-0331
