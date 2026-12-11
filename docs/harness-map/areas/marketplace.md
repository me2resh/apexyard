---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - "marketplace/**"
version: 1
status: active
paths:
  - "marketplace/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: marketplace

Generated standalone audit and safety packages.

- `audit-pack/` supplies readiness audits. `safety-hooks/` supplies selected Git safety hooks.
- `bin/extract-subpacks.sh` generates package trees from canonical framework files.
- Reuse canonical hooks and skills. Do not implement a second policy inside an extracted package.
- `.github/workflows/extract-subpacks-on-release.yml` runs extraction and the smoke test.
- `.claude/hooks/tests/test_subpack_extraction.sh` checks generated output.
- README component counts can differ within a file. Check current generated contents before reporting a count.

## Last verified

Last verified: 2026-12-10 at eeb6806e.
