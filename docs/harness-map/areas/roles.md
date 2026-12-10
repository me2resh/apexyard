---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - "roles/**"
  - "workflows/**"
version: 1
status: active
paths:
  - "roles/**"
  - "workflows/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: roles

Role identity, authority, and delivery handoffs.

- Read the matching role file before role work. Read `.claude/rules/role-triggers.md` for activation conditions.
- `workflows/sdlc.md`, `code-review.md`, and `deployment.md` define process handoffs.
- Agent wrappers live in `.claude/agents/`. Reuse them rather than copying role authority into a new prompt.
- Some role files are redirect stubs after roster consolidation. Follow the receiver file.
- Review agents must remain independent from build work. Human approval remains a separate authority.
- Read `.claude/rules/workflow-gates.md` for gate numbers. Do not copy an old numbered table.
- The per-ticket progress note carries a checkable done condition. Build completion does not itself close QA.

## Last verified

Last verified: 2026-12-10 at 0a6844a7.
