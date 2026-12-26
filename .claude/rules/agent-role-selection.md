# Agent Role Selection — Spawn the Role-Appropriate Sub-Agent

[`role-triggers.md`](role-triggers.md) governs role activation for **in-thread edits**. A diff touching `**/auth/**` fires the Security Auditor, a diff under `.github/workflows/**` fires the Platform Engineer, and so on. That coverage stops at the edit boundary. It says nothing about the **other** place a role gets chosen: the moment an orchestrator calls the `Agent` tool and picks `subagent_type` for a fan-out task, a `/fan-out` item, or a `Workflow` stage.

This is a real gap, not a hypothetical one. Handing build/coding/design work to `general-purpose` (or the catch-all `claude`) instead of the role-appropriate sub-agent silently discards everything that agent wrapper carries: the role's identity, its CAN/CANNOT boundaries, its tool restrictions, and its SDLC handoff semantics (see [`pr-workflow.md`](pr-workflow.md) § "Build agents cannot self-review" for one concrete consequence of losing that identity). A `general-purpose` agent building an API endpoint can still produce working code. But it is not bound by `backend-engineer`'s clean-architecture CANNOTs. It is not primed with the domain-layer conventions. It reports back without the role framing a human reviewer expects.

## The mapping

When spawning substantive build/coding/design work via the `Agent` tool, pick `subagent_type` from the work, the same way `role-triggers.md` picks a role from a diff:

| Work is about… | `subagent_type` |
|-----------------|------------------|
| Backend / domain / application logic, APIs, database schema | `backend-engineer` |
| UI components, design-system integration, accessibility | `frontend-engineer` |
| CI/CD pipelines, hooks, IaC, developer tooling, golden-path templates | `platform-engineer` |
| Technical design docs, architecture principles, stack standards, task breakdown | `tech-lead` (author) / `solution-architect` (independent reviewer) |
| PRDs, user stories, acceptance criteria, roadmap, feasibility, market research | `product-manager` |
| ETL, data modelling, warehouse schema, data quality, SQL analysis, dashboards, data governance | `data-engineer` |
| Visual design, component specs, design tokens, design system, user flows, information architecture, usability | `ui-designer` |
| Code review of a diff | `code-reviewer` |
| Security / OWASP / SAST review, threat models, security posture (read-only) | `security-reviewer` |
| Genuine research or code search with no role home: "where is X defined", "how do libraries A/B/C compare" | `general-purpose` or `Explore` |

The last row is the escape valve, not the default. `general-purpose` is for work that does not decompose into a role at all: open-ended investigation, multi-location search, or a question with no single owning discipline. It is not a shortcut for "I don't want to look up which role fits."

The roster holds 17 agents (AgDR-0301, AgDR-0334, AgDR-0353). There is no department-head agent. Spawn the receiver for strategy work: `tech-lead`, `product-manager`, `ui-designer`, `security-reviewer`, or `data-engineer`. A head-level approval goes to the human approver, not to an agent.

## When to apply this (proactively)

Heuristic: before every `Agent` tool call, and before every `/fan-out` task list, check whether the task is substantive build/coding/design work with a role home in the table above. If yes, use that `subagent_type`. This applies whether the call is a single spawn, a `/fan-out` batch, or a `Workflow` fleet stage. The mapping is the same regardless of which primitive does the spawning.

## When NOT to bother

- **Genuine research/search with no role home**: a cross-repo grep, "how does library X handle pagination", open-ended discovery. `general-purpose` / `Explore` is correct here, not a compromise.
- **Utility agents that are not department roles**: `code-reviewer` (Rex), `security-reviewer` (Hakim), `solution-architect` (Tariq), `contrarian` (Naqid), `yak-shaver` (Hallaq) are already the right pick for their specific jobs. This rule does not ask you to route around them.
- **A task genuinely spans multiple roles inseparably**: a single spawn would need to be both `backend-engineer` and `frontend-engineer` at once. That is a sign the task should be split into per-role spawns (see [`parallel-work.md`](parallel-work.md)). It is not a reason to fall back to `general-purpose`.

## Self-check before spawning

Before emitting an `Agent` tool call (or a `/fan-out` task list), scan the task for:

```
[ ] Does this task's work fall into a row of the mapping table above?
[ ] If yes, does my subagent_type match that row — not general-purpose/claude by default?
[ ] If I picked general-purpose/Explore, is this genuinely research/search with no role home?
[ ] For a multi-task fan-out, did I pick a subagent_type per task, not one generic type for all?
```

If the first box is checked and the second is not, fix `subagent_type` before spawning, not after the sub-agent reports back with role-less output.

## Build briefs and hand-back

Use [the build-agent format](../../docs/skills/build-agent-hand-back.md) for every build spawn.
The brief requires `## Decisions made for you` in the returned hand-back.
Include known defaults, scope cuts, and requirement conflicts in the brief.
The agent records additional choices and reasons in the same list.
The orchestrator copies the returned list into the PR body before requesting review.
When the brief fixes a Rex blocker that carries a `Regression check:` field, the
agent adds the named test or handbook rule in the same fix commit and shows the
test failing on the old commit, per [`pr-workflow.md`](pr-workflow.md#add-the-regression-test-in-the-fix-commit-me2reshapexyard2091).

## Command text in briefs

Include this note in every build brief and every review brief.
Use literal paths in commands.
Do not pipe `git commit`.
Do not use a shell variable as a redirect target.

## Verify before a PR

Before opening a PR, run the target project's `.claude/skills/verify/SKILL.md` against the final changes.
Include the result in the build hand-back.
Paste the evidence into the PR body under `## Verify evidence`.
Record commands, exit codes, exercised flows, and screenshot paths or response excerpts.
State which acceptance criteria remain unverified.

If verify cannot run, state `Verify could not run` and the concrete reason in the PR body.
Name missing tools, unavailable devices, or startup failures.
If the skill is absent, report that absence and the checks actually performed.
Do not claim verification from a planned command or CI results.

## Backstop

This rule is **primarily self-discipline**, the same shape as [`parallel-work.md`](parallel-work.md) and [`plan-mode.md`](plan-mode.md). Mechanical enforcement at the spawn boundary is not currently shipped. Unlike `Edit`/`Write`/`Bash`, the `Agent`/`Task` tool call has no existing `PreToolUse` matcher anywhere in this framework's 40+ hooks. [AgDR-0056](../../docs/agdr/AgDR-0056-subagent-mcp-first.md) already documents a closely related finding: the current hook plumbing cannot reliably see into a sub-agent boundary. An advisory guard was evaluated for this rule and deferred rather than shipped speculatively; see the tracking issue for the spawn-payload investigation before attempting one.

The cost of checking the mapping table before a spawn is one glance. A `general-purpose` agent can quietly ship backend code with none of `backend-engineer`'s constraints. The cost is a PR that reads like nobody was driving. Someone catches this late, usually a human reviewer who notices the report does not sound like the role it should have been.

---

*Part of [ApexYard](https://github.com/me2resh/apexyard): multi-project SDLC framework for Claude Code · MIT.*
