---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - ".github/**"
  - ".githooks/**"
version: 1
status: active
paths:
  - ".github/**"
  - ".githooks/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: github

Repository automation and contribution metadata.

- `tests.yml` selects a PR tier and runs weighted Linux hook shards. The summary check requires every matrix leg.
- `adapter-tests.yml` runs offline opencode and pi unit tests with npm ci. It differs from credentialed conformance.
- `scaffold-starter-gates.yml` checks both good starter code and injected faults.
- Other workflows check Markdown, documents, ShellCheck, ownership, maps, model tiers, ORBIT records, and dependencies.
- ShellCheck currently pins v0.12.0. Do not copy the older AgDR pin.
- CodeQL currently scans Actions. Its older comments mention a removed JavaScript matrix.
- `conformance.yml` keeps opencode in the active matrix. Remaining pi and Codex steps do not prove active matrix coverage.
- Release smoke runs on release PRs and explicit labels. Some schedules run only in the canonical repository.
- `.githooks/pre-commit` and `pre-push` provide native Git checks. Reuse their delegated runners.
- Do not weaken base policy by reading a gate-narrowing config change only from the PR head.

## Last verified

Last verified: 2026-12-10 at eeb6806e.
