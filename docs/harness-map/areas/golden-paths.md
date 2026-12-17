---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - "golden-paths/**"
version: 1
status: active
paths:
  - "golden-paths/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: golden-paths

CI templates and dependency tooling for adopter projects.

- `pipelines/README.md` explains reusable CI. Templates cover common quality, security, review, dependency, and release checks.
- `pipelines/scripts/dependency-audit.py` inventories supported manifests and dispatches ecosystem audits.
- Reuse the dependency tool input, lock JSON, and hash-pinned requirements. Keep them consistent.
- Framework dependency CI installs trusted audit tooling separately from the target checkout.
- Security templates use gitleaks and Semgrep. Semgrep ERROR findings fail the gate.
- Do not assume repository CI runs every adopter template. Check the workflow that calls it.
- Dependency and pipeline regression tests live under `.claude/hooks/tests/`.

## Last verified

Last verified: 2026-12-10 at eeb6806e.
