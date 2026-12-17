---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - "plugins/**"
  - ".claude-plugin/**"
version: 1
status: active
paths:
  - "plugins/**"
  - ".claude-plugin/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: plugins

Local harness UI for approval, explanation, status, and training.

- Each plugin declares hook wiring and enters through `hooks/register.tsx`.
- `apexyard-approve/hooks/approve.ts` implements the approval UI behavior. The canonical menu hook records human answers.
- `apexyard-explainer/hooks/explain.ts` supplies PR explanations.
- `apexyard-status/hooks/band.ts` and `orbit.ts` build status views.
- `apexyard-bootcamp/content/` supplies course modules. `scripts/build-content.mjs` generates `hooks/content.generated.ts`.
- Reuse existing hook types and registration patterns. Tests sit beside hook code.
- Do not edit generated training content directly. Rebuild it from module files.
- The marketplace validation workflow pins Claude Code and checks the operator escape hatch.
- Do not treat displayed status or an explanation as merge approval.

## Last verified

Last verified: 2026-12-10 at eeb6806e.
