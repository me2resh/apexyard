---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - "templates/**"
version: 1
status: active
paths:
  - "templates/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: templates

Standard output shapes used by skills.

- Start with `templates/README.md`. Ticket bodies live under `tickets/`. Audits live under `audits/`.
- Architecture templates cover C4, sequence, data flow, and vision. AgDR and migration templates preserve decisions.
- Resolve templates with `portfolio_resolve_template` from `_lib-portfolio-paths.sh`.
- Private `custom-templates/` uses mirrored paths and complete replacement. Do not merge template bodies.
- Keep required sections and evidence fields. A prose rewrite must not remove the review or ticket contract.
- `skills/verify/` has platform-specific verification templates. `works/` supplies container templates.
- Test template resolution with portfolio path tests. Test each skill contract with its relevant suite.

## Last verified

Last verified: 2026-12-10 at 0a6844a7.
