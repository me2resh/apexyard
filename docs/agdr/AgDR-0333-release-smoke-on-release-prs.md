---
id: AgDR-0333
timestamp: 2026-12-04T07:12:32Z
agent: claude
model: claude-opus-5-5
trigger: user-prompt
status: executed
---

# Run the release smoke on release PRs and on labelled PRs only

> In the context of a release with 1,033 commits since the last tag, facing no end-to-end check of install, upgrade and one governed change, I decided to run a release smoke on Linux for every release PR into `main` and for PRs with the `release-smoke` label, plus one manual macOS run before the cut, to achieve a tested candidate before each release, accepting that ordinary PRs do not run the smoke.

## Context

- The hook suite tests each gate on its own. No test installs the packed `create-apexyard`, upgrades a fork from the last release tag, or runs one governed change through the dispatchers in order (#2220).
- GitHub offers `workflow_dispatch` only for a workflow file that is on the default branch. The default branch of this repository is `main`. A dispatch-only workflow cannot run on the first release candidate that adds it.
- The owner keeps CI cost low. macOS runners are not used (AgDR-0259).
- The owner chose a release smoke before the v5.11.0 cut on 4 Dec 2026.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| A. `pull_request` trigger with a job condition: release PRs into `main`, PRs with the `release-smoke` label, and manual runs | Runs on every release candidate. Any PR can opt in. Other PRs skip the job and use no runner time. | A risky PR that nobody labels does not run the smoke before it merges to `dev`. |
| B. Manual trigger only | Simplest. No PR cost. | Cannot run until the file is on `main`, so not on the first candidate. Depends on someone remembering to start it. |
| C. Run on every PR | Finds a break at the PR that causes it. | About 10 minutes of Linux time on every PR, for checks that rarely change. Against the CI cost rule. |
| D. `paths` filter on the smoke files | Runs when the smoke itself changes. | Misses release-relevant changes in other files, which are the changes the smoke exists to catch. |

## Decision

Chosen: **Option A, plus one manual macOS run of `bin/release-smoke.sh all` before the cut**, because it runs on every release candidate without a manual step, lets a risky PR opt in, and adds no cost to ordinary PRs. The macOS run covers bash 3.2 and BSD tools without a macOS runner (AgDR-0259).

## Consequences

- Every release PR into `main` runs the smoke. A failed smoke stops the release (`docs/release-process.md`).
- The release PR links the workflow log and the macOS log.
- A PR author can add the `release-smoke` label to run the smoke before merge to `dev`.
- Other PRs show a skipped `smoke` job.
- The smoke runs offline on the runner, except the checkout. It uses no secrets.

## Artifacts

- Ticket: me2resh/apexyard#2220
- Workflow: `.github/workflows/release-smoke.yml`
- Script: `bin/release-smoke.sh`
- Related: AgDR-0259 (no macOS runners)
