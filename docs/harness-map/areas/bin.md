---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - "bin/**"
  - "install.sh"
  - "packaging/**"
version: 1
status: active
paths:
  - "bin/**"
  - "install.sh"
  - "packaging/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: bin

CLI entry points and repository maintenance tools.

- `bin/apexyard` dispatches commands. `apexyard-init.sh`, `apexyard-start-ticket`, and `apexyard-update.sh` own fixed operations.
- Reuse `_lib-version.sh`, `_lib-repo-resolve.sh`, `_lib-ownership.sh`, and `_lib-update-chain.sh`.
- `_lib-reference.sh` is the only reader of links and `owner/repo#N` text. It also opens pull requests and review skills (AgDR-0350).
- `update-files.sh` updates files by ownership class. Do not replace it with an unrestricted copy.
- `run-hook-tests.sh` discovers suites and supports file lists and weighted shards. New slow suites need measured weights.
- `run-pre-push-checks.sh` runs framework checks. `release-smoke.sh` checks release artifacts.
- `build-release-assets.sh` and `stamp-packaging.sh` create stamped distribution files. Source placeholders are intentional.
- The npm launcher checks the bundled archive against its stamped SHA-256. It requires Node 22 or later.
- Init can create remote state. The installer and telemetry helper can send network requests. Do not use them for read-only inspection.
- `harness-map-check` checks map files. `kb-index` manages handbook indexes. Preserve generated ownership metadata.

## Last verified

Last verified: 2026-12-10 at eeb6806e.
