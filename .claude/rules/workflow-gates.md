# Workflow Gates

| Gate | Before | Verify |
|------|--------|--------|
| 1 | PRD → Tech Design | PRD approved, parent epic exists |
| 2 | Tech Design → Build | Design approved, story tickets exist, **AgDR for key decisions** |
| 3 | Starting code | Ticket exists, branch created, design review if UI work |
| 3a | Starting a **migration** edit | Active ticket has the `migration` label **and** its body references a migration AgDR at `docs/agdr/AgDR-\d+-.*migration.*\.md`. Enforced by `require-migration-ticket.sh`. Use `/migration` to produce both artefacts in one flow. |
| 3b | Design → Build (merging a **design-artifact** PR) | A PR carrying a technical design / migration AgDR / feature spec has a Solution Architect (Tariq) sign-off marker at `.claude/session/reviews/<owner>__<repo>__<pr>-architecture.approved` with a matching HEAD SHA. Enforced by `require-architecture-review.sh`. Produce the sign-off via `/design-review` (Tariq writes it on APPROVED) or `/approve-architecture`. |
| 4 | Creating PR | Tests pass, checks pass, **> 80% coverage**, **AgDR linked if decisions made** |
| 5 | Merging PR | 2 reviews (agent + human), CI green, **commit SHA matches review** |
| 6 | Ticket → Done | QA verified, signed off |

**If a gate fails → STOP. Complete the missing step first.**

This table is the one source for gate numbers. `CLAUDE.md` and `AGENTS.md` link here.
[Gate state contract](../../docs/gate-state-contract.md) lists the records that the gates read and write.

## Safe to deploy on merge

Each ticket must be safe to deploy to production on merge.
Record one route and one line of how in the ticket's `## Ship plan` section:

- **invisible**: hide unfinished work behind a flag, an unlinked entry point, or an admin-only path.
- **backward-compatible**: expand first, contract later for schema and API changes.
- **complete**: deliver the whole user-visible change in one ticket.

Expand adds the new shape while the running version still works.
Contract removes the old shape after consumers stop using it.
An unlinked route qualifies only when users cannot reach unfinished work directly.
See [Shipping dark](../../docs/how-to/shipping-dark.md) for examples.
This rule adds no gate or marker check.

## One Ticket at a Time

Work on **one** ticket at a time. Complete it fully before starting the next. Each PR = one ticket only.

```
WRONG:
  Start ticket A → Start ticket B → Start ticket C → PR with all 3

RIGHT:
  Start A → PR → Review → QA → Done
  Start B → PR → Review → QA → Done
  Start C → PR → Review → QA → Done
```

## Pre-Build Gate

Do not start coding until **all** of these exist in your ticket tracker:

- Parent epic / feature ticket (with link to the PRD)
- User story tickets (sub-issues)
- Each story has acceptance criteria
- Technical tasks broken down
- Tickets moved to "Todo" or "In Progress"

### Bootstrap-skill exemption

`require-active-ticket.sh` mechanically enforces the pre-build gate. It fires on `Edit`, `Write`, `MultiEdit`, **and** `Bash`. The Bash matcher uses `_lib-detect-bash-write.sh` to detect `>` redirection, `tee`, `sed -i`, `python -c '…write…'`, `node -e '…writeFile…'`, among other writes. This closes the bypass surface from me2resh/apexyard#151.

A small set of **bootstrap-class skills** runs before any portfolio configuration, before any project registration, and therefore before any tracker tickets can exist. For these, the gate is exempt:

- `/setup`: first-run framework bootstrap on a fresh fork
- `/handover`: adopting an external project (registry / `projects/<name>/` writes happen before the project's own tracker has working connections)
- `/update`: upstream sync (touches framework files; the only "ticket" for this work is the sync itself)
- `/split-portfolio`: destructive migration to split-portfolio mode (rewriting fork-root files; redaction of existing private-name tickets *as the work proceeds*)

The list lives at `.claude/project-config.defaults.json` → `ticket.bootstrap_skills`. Adopters replace this array via `.claude/project-config.json` if they have custom bootstrap skills. Config objects merge recursively, while arrays replace the inherited array wholesale, so retain the shipped entries explicitly when extending the list.

**Mechanism:** each bootstrap skill writes its name to the session path from `active_bootstrap_marker_path` on entry and removes the file on completion. The hook reads the marker and exempts skills on the configured list. The `clear-bootstrap-marker.sh` SessionStart hook clears the current session's marker so a crashed / killed skill cannot leave the exemption open forever.

### Out-of-repo exemption (apexyard#883)

The pre-build gate exists to protect **governed content**: the ops fork itself and every registered `workspace/<project>` clone. A write target entirely outside those trees, and not inside any git repository at all, is outside the gate's jurisdiction. Examples include a home dotfile like `~/.zshrc`, `/etc`-style machine config, and `/tmp` scratch files. There is nothing here for a ticket to track. Also, on a fork with GitHub Issues disabled, there would otherwise be no legitimate way to satisfy the gate for routine machine setup.

`require-active-ticket.sh` resolves the write target's real (symlink-free) path and exempts it only when **all three** of the following hold:

- outside the ops fork
- outside every registered `workspace/<project>`
- not inside any git repository at all

This is deliberately narrower than "not inside a *registered* repo". Being inside some unrelated, unregistered git repository does **not** exempt a write: only a target with no git repository anywhere in its ancestry qualifies. Any symlink in the target path prevents the exemption, including a dangling link at the final component. An unresolvable or ambiguous target (an unextractable Bash write-target, in particular) never qualifies for exemption here. It falls straight through to the ticket gate, unchanged. See `require-active-ticket.sh`'s "Out-of-governance exemption" comment block for the full fail-closed reasoning, and `.claude/hooks/tests/test_require_active_ticket_bash.sh` cases 31–38 for the test coverage.

**Reviewer scratch clone exception (#1402):** A sanctioned reviewer can write inside a standalone git clone under a temporary directory. The clone must have an origin remote. The hook requires this session's active-reviewer marker for Rex, Security, or Architecture review. It checks every write target against the ops fork and managed workspace before allowing the write. Any symlink in the target path prevents the exemption, including a dangling link or a link within the clone. Linked `git worktree add` checkouts and unresolved targets remain gated. See [AgDR-0188](../../docs/agdr/AgDR-0188-reviewer-scratch-clone-ticket-gate.md).

**Reviewer scratchpad exception (#1417):** A sanctioned reviewer can write under this session's scratchpad without a ticket. The hook reads `scratchpad_dir` when the harness sends it. The path must contain this session id as a path segment. It must sit under `/tmp`, `/var/tmp`, `TMPDIR`, or `CLAUDE_CODE_TMPDIR`. It must not be the ops fork or a registered workspace. A `..` segment or a symlink keeps the gate closed. When `scratchpad_dir` is absent, only a temp path that contains this session id as a path segment qualifies. A present value that fails a check does not use that wider rule. See [AgDR-0231](../../docs/agdr/AgDR-0231-reviewer-scratchpad-ticket-gate.md).

See AgDR-0011 + me2resh/apexyard#150 for the full design rationale.

## Migration Gate (3a): dedicated ticket + AgDR

Any edit to a file that matches the migration-path patterns (configurable via `.claude/project-config.json` → `migration_paths`) requires:

1. An OPEN tracker issue with the `migration` label (default, overridable via `migration_label`)
2. The issue body contains a reference to a migration AgDR at `docs/agdr/AgDR-\d+-.*migration.*\.md`

Default migration paths:

- `**/migrate-*.{ts,js,py,sql}`: one-off migration scripts
- `**/migrations/**`: any file under a migrations/ directory
- `prisma/schema.prisma`, `prisma/migrations/**`: Prisma
- `src/migrations/*.{ts,js}`: TypeORM
- `alembic/versions/*.py`: Alembic
- `db/migrate/*.rb`: Rails

**Enforcement**: `require-migration-ticket.sh` fires on PreToolUse for Edit / Write / MultiEdit. Runs BEFORE `require-active-ticket.sh` in the hook chain: if the path is not a migration path, it is a no-op and the normal active-ticket check applies.

**How to satisfy**: run `/migration`. It asks for migration type, affected tables, rollback plan, downtime estimate, cross-service consumers, data volume, testing plan, and observability. It then creates the labelled issue AND writes the AgDR in one flow.

## Architecture Review Gate (3b): Solution Architect sign-off before Build

In the ApexYard SDLC a technical design lands as a **committed document**. This document can be a technical design doc, a migration AgDR, or a feature spec / PRD. Its merge occurs *before* the team builds against it. The Tech Lead (Hisham) **authors** that design; the Solution Architect (Tariq) **independently reviews** it. The two roles are deliberately split: an author reviewing their own design is the gap this gate closes. Tariq is "Rex for the non-code design artifacts".

Any merge of a PR whose diff carries a design artifact requires:

1. A Solution Architect sign-off marker at `.claude/session/reviews/<owner>__<repo>__<pr>-architecture.approved` (repo-qualified, AgDR-0060: no gate reads the bare-number form)
2. Whose SHA matches the PR's HEAD on GitHub

Default design-artifact patterns (configurable via `.claude/project-config.json` → `design_paths` to REPLACE, `design_paths_exclude` to additively carve out):

- `*technical-design*.md`, `*tech-design*.md`: technical design docs
- `**/designs/**`: design docs
- `**/prds/**`, `*prd*.md`, `*feature-spec*.md`: product requirements / feature specs
- `docs/agdr/*migration*.md`: migration AgDRs

**Enforcement**: `require-architecture-review.sh` fires on PreToolUse for both merge shapes (`gh pr merge` and `gh api .../pulls/<N>/merge`). If the PR carries no design artifact, it is a no-op and the merge proceeds.

**How to satisfy**: run `/design-review <pr>`. The Solution Architect (Tariq) reviews the design against the architecture review lens plus adopter handbooks. The lens covers quality attributes / NFRs, design patterns, technical debt, AgDR linkage, risk, trade-off analysis, requirements traceability, and migration safety. Tariq writes the marker on an APPROVED verdict. A human architect can instead record it with `/approve-architecture <pr>`. New commits after sign-off invalidate the marker (SHA mismatch): re-review.

## Spike work: exempt from a defined subset of these gates

Spike tickets (prefix `[Spike]`, label `spike`) are hypothesis-driven, time-boxed, throw-away exploration. The full production SDLC is the wrong bar: author avoidance is the failure mode. The exemption set below is **surgical, not blanket**:

> **Prototype work shares this exemption.** Prototype tickets (prefix `[Prototype]`, label `prototype`, branch `prototype/...`, PR type `prototype(...)`) are the throw-away **UX/demo** sibling of spikes. They have the same disposable lifecycle, but a different question ("what should it look/feel like?" vs "will it work?"). The AgDR + coverage exemptions in the table below apply to prototype work identically; substitute `/prototype` for `/spike` and `/prototype --close` for `/spike --close`. The **walking skeleton** (`/walking-skeleton`) is the deliberate opposite: a **kept** thin end-to-end slice held to the FULL SDLC with **no** exemptions. See `.claude/skills/{spike,prototype,walking-skeleton}/SKILL.md`.

| Gate | Production work | Spike work |
|------|----------------|------------|
| Pre-Build (parent epic, story tickets, ACs, design review) | Required | Skipped: the spike ticket IS the unit |
| AgDR for technical decisions (`require-agdr-for-arch-pr.sh`, `require-agdr-for-arch-changes.sh`) | Required | Skipped: ship a memo on `/spike --close --discard` instead |
| Test coverage > 80% | Required | Skipped: coverage is irrelevant for throw-away code |
| Code Reviewer agent (Rex) | Required on every PR | **Required**: even throw-away code gets a sanity check |
| Security Auditor (auth/crypto/secrets diff) | Required | **Required**: security gates fire regardless of intent |
| Glossary in PR body | Required | **Required**: spike PRs explain WHAT THE SPIKE TAUGHT, which is the artefact |
| QA Engineer verification | Required (AC verification) | **Required** (Hypothesis verification: did we answer the question?) |
| Disposition decision before close | N/A | **Required**: operator must declare PROMOTE or DISCARD via `/spike --close` |

**Detection.** AgDR-required hooks detect a spike (or prototype) PR via:

1. PR title carries `spike(...)` or `prototype(...)` as the conventional-commit type
2. Active ticket marker references a `[Spike]`- or `[Prototype]`-prefixed ticket
3. Branch name starts with `spike/` or `prototype/`

Any one match exempts the gate; otherwise the production rule applies. See `.claude/skills/spike/SKILL.md`, `.claude/skills/_lib-modes/spike-close.md`, `.claude/skills/prototype/SKILL.md`, `.claude/skills/_lib-modes/prototype-close.md`, and `docs/agdr/AgDR-0017-spike-skill-schema-and-exemptions.md`.

## QA State is Mandatory

A merged PR moves the ticket to **QA** state, **not** Done. A QA Engineer manually verifies the acceptance criteria, then moves the ticket to Done.

```
In Progress → In Review → QA → Done
                          ^
                    MANDATORY STOP
                    QA must verify
```

### What counts as QA evidence

If the ticket touches a rendered surface, the QA record must state, per acceptance criterion, whether someone verified it in a browser. The not-verified list is mandatory: a QA agent that could not boot the surface must name the affected criteria rather than stay silent. A database query, a source read, or a green test suite is not evidence that a rendered criterion is met. **Reject a PASS whose evidence does not match the criterion.**

A ticket with no rendered surface needs no browser evidence. Full requirement and sign-off shape: `roles/engineering/qa-engineer.md` § "Browser Evidence (rendered surfaces only)"; the design-gate equivalent is `roles/design/ui-designer.md` § "Browser evidence is a named deliverable". No hook enforces this. A `PreToolUse` hook cannot see whether a sub-agent opened a browser, so the orchestrator must reject a report that skips the breakdown.

---

*Part of [ApexYard](https://github.com/me2resh/apexyard): multi-project SDLC framework for Claude Code · MIT.*
