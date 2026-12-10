---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - "docs/**"
version: 1
status: active
paths:
  - "docs/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: docs

User guidance, architecture, decisions, and recorded evidence.

- Start at `getting-started.md`, `multi-project.md`, and `project-config.md`.
- `architecture/` contains C4 and data-flow diagrams. The framework has no runtime server of its own.
- `agdr/` holds decision history. Read later amendments and current code before adopting an old decision.
- `harnesses/` records runtime-specific proof and limits. A scripted check does not prove a live model turn.
- `docs-lint-rules.json` defines shared document checks. Run `node bin/docs-lint.mjs --strict`.
- Reuse `templates/agdr.md` for new decisions. Do not rewrite historical records as current behavior.
- `docs/quality-regression/` and `docs/eval-agents/` hold evidence and evaluation guidance.
- AgDR-0013 removes pause voice prompts. AgDR-0211 removes the shipped search integration. Do not restore them from older records.
- AgDR-0340 defines release-candidate policy. The record alone does not prove that all release slices shipped.

## Last verified

Last verified: 2026-12-10 at 0a6844a7.
