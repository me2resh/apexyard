# AGENTS.md

Entry point for AI coding agents (Cursor, Claude Code, Aider, Cline, **pi**, etc.) working inside this repository. This file now serves **two audiences** — read the section that matches what you're doing:

| You are… | Read |
|----------|------|
| An agent operating *inside an apexyard ops fork* on behalf of an adopter — governing a portfolio, working a ticket, opening a PR — **and you don't auto-load `CLAUDE.md`** (this is the normal case for **pi** and most non-Claude-Code harnesses) | **"Operator governance bridge"** below, first |
| An agent extending apexyard's *own* source (hooks, skills, rules, agents) — i.e. contributing to the framework itself | **"Framework repo orientation"** further down |
| Claude Code | Neither — `CLAUDE.md` is auto-loaded at session start and already covers the governance bridge in full; skim "Framework repo orientation" only if you're also touching the framework's own internals |
| Cursor (third-party configs on) | `CLAUDE.md` and `.claude/settings.json` load natively. Mechanical gates fire. Read **"Cursor overlay"** below for the session-pin gap, then follow the same rules as Claude Code |

Why two audiences in one file: `CLAUDE.md` is the framework-level instruction set Claude Code auto-loads inside an ops fork. Harnesses that don't recognise `CLAUDE.md` — pi chief among them — auto-load `AGENTS.md` instead (from cwd, or `~/.pi/agent/`). Before this section existed, a pi user landing in an apexyard ops fork got only the framework-contributor orientation below — useful if you're hacking on apexyard's hooks, useless if you're trying to run the SDLC it governs. This section closes that gap.

---

## Operator governance bridge (pi and other non-Claude-Code harnesses)

> **Advisory by default — mechanical enforcement is opt-in for pi.** Everything below is delivered as *instructions*; Claude Code's governance additionally runs as shell hooks (`.claude/hooks/*.sh`, wired via `.claude/settings.json`) that mechanically block bad commands — the two-marker merge gate, the ticket-first edit block, the secrets scanner, the AgDR-required check. Those hooks fire on Claude Code's `PreToolUse` / `PostToolUse` events. pi doesn't expose that event surface directly, but as of me2resh/apexyard#815 a dispatcher extension (`harness-adapters/pi/`) shells out to the SAME unmodified hooks via pi's own `tool_call` event — install it (`harness-adapters/pi/README.md`) and pi gets real mechanical enforcement, not just prose. **Without that extension installed, nothing in this file will stop a tool call for you** — follow these rules because they're the governance model apexyard is built on, not because a hook will catch you if you don't. See `docs/harnesses/pi.md` for the current mechanically-enforced-vs-advisory-only breakdown.

### You are the Chief of Staff

If you're operating inside an apexyard ops fork, you're running a portfolio of projects under a strict SDLC — not just editing files. Read `onboarding.yaml` (company config) and `apexyard.projects.yaml` (the registry of every repo under management) before doing anything else. Every project ships production-ready MVPs; processes are followed; work moves from idea to production through defined gates.

### The SDLC, in brief

```
Planning --> Design --> Build --> Review --> QA --> Deploy --> Monitor
```

The gate table is in `.claude/rules/workflow-gates.md`. It is the one source for gate numbers.

**If a gate fails, stop.** Complete the missing step first — there's no hook here to stop you, so this is on you.

### Roles

`roles/{department}/*.md` define 12 role identities (Backend/Frontend/Platform Engineer, Tech Lead, QA, Product Manager, Security Auditor, etc.) with CAN/CANNOT boundaries. They activate on specific triggers (a diff touching `**/auth/**` → Security Auditor; a PR carrying a technical design → Solution Architect review), not on every session. Full trigger table: `.claude/rules/role-triggers.md`. When you adopt a role, read its file and stay in it until the task completes.

### Load-bearing conventions

Read the named file in the table below when the work matches. Do not restate
the full rule body here.

- Branch `{type}/{TICKET-ID}-{description}`. PR title `type(TICKET): description`.
- Never `git add -A`. Never push directly to `main`.
- One ticket at a time. Each PR is one ticket.
- Every merge needs an explicit per-PR human nod.
- No hardcoded secrets.

### Full detail — read on demand

Pi does not auto-import rule files. `Read` a named file under `.claude/rules/` when you need the exact wording, an edge case, or the rationale:

| File | Covers |
|------|--------|
| `.claude/rules/git-conventions.md` | Branch naming, PR titles, commit format, no `git add -A`, no direct `main` |
| `.claude/rules/ticket-vocabulary.md` | Reserved tracker terms, safe planning vocabulary |
| `.claude/rules/evidence-grounding.md` | Evidence scope, mutable-state checks, inference honesty, preserved uncertainty, no invented facts |
| `.claude/rules/workflow-gates.md` | The 6 gates (PRD→Done), pre-build gate, migration gate, architecture-review gate, spike exemptions |
| `.claude/rules/pr-workflow.md` | Pre-push checklist, merge-gate mechanics, build-agents-cannot-self-review |
| `.claude/rules/pr-quality.md` | Glossary requirement, narrative summary bullets, QA checklist, no red CI |
| `.claude/rules/writing-standard.md` | controlled technical writing profile for new and changed artifacts and machine text |
| `.claude/rules/agdr-decisions.md` | When an AgDR is required, trigger patterns |
| `.claude/rules/plan-mode.md` | When to plan before executing |
| `.claude/rules/loop-mode.md` | When a repetitive build→verify cycle should be looped, with guardrails |
| `.claude/rules/parallel-work.md` | When to split independent work across parallel agents |
| `.claude/rules/isolated-builds.md` | Safe multi-repo git (worktrees, not `/tmp`; guarded `cd`) |
| `.claude/rules/agent-role-selection.md` | Picking the role-appropriate sub-agent when spawning build work |
| `.claude/rules/reporting-style.md` | How to narrate status back to the operator |
| `.claude/rules/right-size-ceremony.md` | Lean / Standard / Heavy tiers for review ceremony and for planning, implementation, and artifact creation |
| `.claude/rules/skill-first.md` | Ticket, audit, spec, or diagram work |
| `.claude/rules/reconcile-before-build.md` | Spawning a build agent for a ticket |
| `.claude/rules/glossary-lookup.md` | An adopter asks what a core SDLC term means |
| `.claude/rules/code-standards.md` | Writing application code |
| `.claude/rules/build-handbook-discovery.md` | Starting Build-phase implementation |
| `.claude/rules/leak-protection.md` | Never leak private project names/repos into public framework issues |
| `.claude/rules/role-triggers.md` | Full role-activation table + handoff artefacts |

### Skills, without the slash-command runner

`.claude/skills/<name>/SKILL.md` contains one skill prompt for each skill.
Use `/scaffold` for an owner interview, a validated spec, and project floor generation.
Other skills file tickets, run audits, and cut releases.
Claude Code exposes these skills as slash commands.
In pi, read the required `SKILL.md` and follow its steps.
Both tools use the same skill content.

### What's NOT bridged yet

Being upfront about the gap: this section gives you the rules as *instructions* by default. As of me2resh/apexyard#815, mechanical enforcement is available too — but only if you install it (it isn't auto-loaded the way `AGENTS.md` itself is):

- **Mechanical gate enforcement** — the two-marker merge gate, ticket-first edit blocking, secrets scanning, AgDR-required checks, red-CI merge blocking. `harness-adapters/pi/` shells out to the SAME Claude-Code-specific bash hooks via a pi `tool_call` extension — install it (see `harness-adapters/pi/README.md`) to get real blocking under pi. Until installed, none of it fires. See me2resh/apexyard#804 (the spike that proved this viable) and #815 (the shipped adapter).
- **Role-trigger advisory banners** — Claude Code gets a `PreToolUse` banner nudging "this diff touches `**/auth/**`, consider the Security Auditor"; pi gets no such nudge. Self-check the role-triggers table manually.

See `docs/harnesses/pi.md` for the full today-vs-not-yet breakdown and the install shape.

### Cursor overlay

Cursor 3.10.20 can load `.claude/settings.json` when **Settings → Rules, Skills, Subagents → Include third-party Plugins, Skills, and other configs** is on. Native Write has been observed to exec `require-active-ticket.sh` (2026-09-16). The generated `.cursor/hooks.json` is a thin overlay. It maps Cursor `session_id` onto `CLAUDE_CODE_SESSION_ID`. It does not copy the Claude Code gates.

A leftover full adapter in `~/.cursor/hooks.json` can fail-closed-block every Shell and Write call. Replace it with `bin/install-cursor-adapter.sh`. Details: `docs/harnesses/cursor.md` and [AgDR-0151](docs/agdr/AgDR-0151-native-first-cursor-overlay.md).

The `cursor-agent` CLI ignores `hooks.json`. It is not covered by this overlay.

### T3 Code overlay

T3 Code uses the selected provider's ApexYard hooks. For Codex development, generate the setup action with `bash bin/sync-t3-adapter.sh --with-codex` and import it under **Settings → Projects → Actions**. Select the [governed Codex provider](docs/harnesses/t3-code.md) to enforce hook readiness on every turn.

- Before editing, verify hook trust in the target checkout with `bash bin/sync-t3-adapter.sh --check-codex-hooks` using the T3 provider's Codex configuration. Run the normal [workflow gates](.claude/rules/workflow-gates.md), including `/start-ticket`.
- Use ApexYard's ticket, review, and merge commands. When the provider sends a structured T3 MCP call to the wildcard hook, the hook blocks PR mutations, ticket state changes, delegation, and automation.
- Keep one ticket per PR/worktree. Use an independent reviewer context with verified hooks.
- Under `agy`, [the adapter keeps T3 MCP calls blocked](docs/agdr/AgDR-0325-agy-harness-adapter.md). See the [T3 Code guide](docs/harnesses/t3-code.md) for trust checks, setup limits, and Workflow templates.

---

## Framework repo orientation (contributing to apexyard's own source)

The rest of this file is for an agent extending **apexyard itself** — its hooks, skills, rules, agents, or docs — as opposed to an agent operating an ops fork built from it (see above).

`AGENTS.md` is **distinct from `CLAUDE.md`** — `CLAUDE.md` is the framework-level instruction set the apexyard framework loads when an adopter runs Claude Code inside their ops fork. This section of `AGENTS.md` is the universal coding-agent convention (one entry doc per repo, regardless of which agent is driving) that points a visiting agent at structure, key files, and constraints for hacking on the framework's own codebase.

### Project structure

- `.claude/` — framework hooks, agents, rules, skills, settings.json
  - `.claude/hooks/` — shell scripts and shared libraries (wired in `.claude/settings.json` to the PreToolUse, PostToolUse, SessionStart, UserPromptSubmit and ConfigChange events)
  - `.claude/skills/` — slash commands (one dir per skill, each with `SKILL.md`)
  - `.claude/agents/` — 17 sub-agents: 6 utility (Rex code-reviewer, Hakim security-reviewer/auditor, Munir dep-auditor, Naqid contrarian, Sami bulk-reader, Hazem yak-shaver) + Tariq solution-architect + 10 department agents across engineering / product / design / security / data. AgDR-0301 merged the five department heads, the Product Analyst, the UX Designer and the Data Analyst into receivers. AgDR-0105 retired the pr-manager and ticket-manager lifecycle agents.
  - `.claude/rules/` — 23 modular rule files. CLAUDE.md indexes them by name. Load a file when the work needs it. Claude Code excludes this tree from auto-load via per-clone `claudeMdExcludes` in `.claude/settings.local.json` (AgDR-0233).
  - `.claude/settings.json` — hook wiring. `/setup` and SessionStart write per-clone `claudeMdExcludes` into gitignored `.claude/settings.local.json`.
- `roles/` — 12 role definitions across Engineering, Product, Design, Security, Data, Architecture (plus 8 redirect stubs for one release, AgDR-0301)
- `workflows/` — SDLC, code-review, deployment workflow docs
- `templates/` — PRD, ADR, AgDR (Agent Decision Record), migration AgDR, C4 L1/L2, vision, sequence, DFD, audit templates, ticket templates
- `handbooks/` — adopter-authored Rex-consumed standards (architecture / general / language buckets, path-convention discovery)
- `docs/` — adopter docs (`getting-started.md`, `multi-project.md`, `release-process.md`, `agdr/`, `harnesses/`)
- `projects/<name>/` — per-managed-project docs (committed to the ops fork)
- `workspace/<name>/` — managed-project clones (gitignored — each project has its own remote)
- `site/` — **moved** to [me2resh/apexyard-site](https://github.com/me2resh/apexyard-site); live at apexyard.ai
- `golden-paths/pipelines/` — reusable GitHub Actions workflows for adopter projects
- `bin/` — small CLI shims (e.g. `bin/apexyard` for the `apexyard status` briefing)

### Key files

- `CLAUDE.md` — framework-level instructions for Claude Code adopters (always loaded by Claude Code at session start)
- `AGENTS.md` — this file (universal coding-agent entry doc; AI-agent-agnostic; see "Operator governance bridge" above for the pi-facing half)
- `onboarding.yaml` — company / team / tech-stack config (adopter customises)
- `apexyard.projects.yaml` — portfolio registry listing every repo under management
- `.claude/settings.json` — hook wiring (which scripts fire on which tool events)
- `.claude/project-config.defaults.json` — framework defaults (immutable from the framework's side; adopters override via `.claude/project-config.json`)
- `README.md` — public-facing project description + Quick Start
- `LICENSE` — MIT

### Sandbox & test environments

- `.claude/hooks/tests/` — hook test suite (bash test files; run via `bash .claude/hooks/tests/test_<name>.sh`)
- `.claude/skills/<name>/tests/` — per-skill smoke tests where applicable
- Test runner: plain bash test scripts. No JS / npm dependency required to run the hook tests.
- No CI/CD smoke env in this repo — the framework itself ships CI templates under `golden-paths/pipelines/` for adopter projects, but the framework's own CI is light (markdownlint, link-check, shellcheck where available)

### MCP servers

- **None ships with the framework by default.** Custom MCP servers can be wired into adopter forks via `.claude/settings.json` and per-agent configuration.
- No required external services. The framework runs offline once the fork is cloned; `gh` CLI is the only mandatory external dependency for ticket / PR operations.

### Rate limits / constraints

- **Two-marker merge gate** — every merge requires Rex (code-reviewer agent) AND explicit per-PR CEO approval. Plan-level "go" does NOT authorize a merge. Mechanically enforced by `block-unreviewed-merge.sh`.
- **Ticket-first hook** — code edits are blocked unless the working tree holds a ticket marker (`apexyard-ticket` in the tree's git dir, written by `/start-ticket`). Bootstrap-class skills (`/setup`, `/handover`, `/update`, `/split-portfolio`) are exempt.
- **AgDR required for architectural decisions** — `require-agdr-for-arch-changes.sh` and `require-agdr-for-arch-pr.sh` block PRs that touch architecture without a matching `docs/agdr/AgDR-NNNN-*.md` reference.
- **No direct pushes to `main`** — every change goes through a PR. Enforced by `block-main-push.sh`.
- **No `git add -A`** — staging must be explicit. Enforced by `block-git-add-all.sh`.
- **Secrets scanning** — `check-secrets.sh` runs on commit; blocks API keys, passwords, tokens.
- **Workflow gates** — documented in `.claude/rules/workflow-gates.md`. Six gates from PRD → Done; each gate has a mechanical check or an advisory reminder.
- **Branch model (framework only)** — daily PRs merge to `dev`; releases cut to `main` via `/release`. Managed projects under apexyard governance stay trunk-based on `main`.
- **The above mechanical enforcement is Claude-Code-specific.** It doesn't fire for pi or other harnesses without equivalent hook plumbing — see "Operator governance bridge" above and `docs/harnesses/pi.md`.

### Conventions

- **Branch naming**: `{type}/{TICKET-ID}-{description}` (e.g. `feature/GH-42-csv-export`, `fix/#58-login-bug`)
- **PR title**: `type(TICKET): description` (e.g. `feat(#42): add CSV export`). Enforced by `validate-pr-create.sh`.
- **Commit message**: `type: subject` body with `Closes #N` / `Refs #N`. Enforced by `validate-commit-message.sh`.
- **AgDR convention**: body-H1 only, no YAML frontmatter (the live convention has drifted from `templates/agdr.md`; AgDR files use plain `# Title` at the top).
- **Glossary section required in every PR body** — enforced by Rex during code review.
- **One ticket per PR** — multi-ticket PRs are blocked at PR-create time; the `<!-- multi-close: approved -->` marker is the explicit escape hatch for legitimate multi-ticket bundles.
- **Plan mode for ≥ 4 dependent steps** — see `.claude/rules/plan-mode.md`.
- **Fan-out for ≥ 2 independent items** — see `.claude/rules/parallel-work.md`.

### Quick orientation for visiting agents

If you're an AI agent landing in this repo for the first time:

1. If you're operating an ops fork on an adopter's behalf (not Claude Code), read "Operator governance bridge" above first. Otherwise, read `CLAUDE.md` (framework spec — even if you're not Claude Code, the rules transfer)
2. Skim `docs/multi-project.md` (full setup guide, directory layout, daily workflow)
3. Browse `.claude/skills/` for the slash commands (each `SKILL.md` is one capability)
4. Browse `roles/` to understand the role-activation model
5. Browse `templates/` for the standard document shapes
6. Check `.claude/rules/` for the mechanical rules (ticket vocabulary, PR workflow, plan mode, parallel work, leak protection, etc.)

The framework is plain markdown + shell — no build step, no SaaS, no lock-in. MIT licensed.

### Related entry-point conventions

- **[apexyard.ai/skill.md](https://apexyard.ai/skill.md)** — capability manifest for AI coding agents (served from me2resh/apexyard-site)
- **[apexyard.ai/llms.txt](https://apexyard.ai/llms.txt)** — llmstxt.org manifest; index for AI crawlers (served from me2resh/apexyard-site)
- **[apexyard.ai/llms-full.txt](https://apexyard.ai/llms-full.txt)** — full content concatenation for one-shot LLM consumption (served from me2resh/apexyard-site)
- **`README.md`** — public-facing intro (humans + agents)
- **`SYSTEM.md`** — optional custom system prompt pi reads alongside `AGENTS.md`; a short operating-posture primer, not a duplicate of this file
- **`docs/harnesses/pi.md`** — what works / doesn't yet for pi specifically

<!-- harness-map:begin -->
<!-- Written by /harness-map. Run /harness-map refresh to update the text between the markers. People own the text outside the markers. -->

## What this repo is

ApexYard is a repository-based framework for software delivery across a portfolio of projects. Markdown files define roles, skills, workflows, and rules. Shell hooks check tickets, reviews, tests, and human approval before changes proceed.

## Rules before you build

1. Search the code for an existing helper, config reader or test fixture before you add one.
2. Reuse existing code before you add new code. The concern index in `docs/harness-map/architecture.md` shows where each concern lives.
Use grep to search the rule files by rule id, area or keyword: `docs/harness-map/architecture.md` and `docs/harness-map/decision-rules.md`.
Do not read the rule files whole. Apply the rules that match the change.

## Layout

See AGENTS.md: Framework repo orientation (above).

## Conventions

See AGENTS.md: Framework repo orientation (above).

## Known traps

- CI checks: `bash bin/run-hook-tests.sh`, `node bin/docs-lint.mjs --strict`. Each job is in `.github/workflows/`.
- Hooks are guardrails against mistakes, not a security boundary.
- Keep controls fail-closed. A hook crash, timeout or missing evidence is not success.
- Read config and portfolio paths through the shared helpers. Split portfolios keep files outside the fork.
- CI runs hook tests on Linux. Check Bash 3.2 before push.
- Full list: "Known traps (full list)" in `docs/harness-map/architecture.md`.

## Keep this map current

- Change this section and `docs/harness-map/` in the same PR as the code that they describe.
- Run `/harness-map refresh` when a map file is past its `stale_after` date.
- Last verified: 2026-12-10 at eeb6806e.

<!-- harness-map:reference Layout	Framework repo orientation (above) -->

<!-- harness-map:reference Conventions	Framework repo orientation (above) -->

<!-- harness-map:reference Commands	omit -->
<!-- harness-map:end -->
