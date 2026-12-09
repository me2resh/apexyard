# What Is Inside ApexYard

This page lists the ApexYard components. It covers the directory layout, roles,
workflow documents, templates, and the runnable `.claude/` layer.

The [README](../README.md) gives the short version. This page is the detailed
reference. The files use plain Markdown and shell. Claude Code reads them from
the repository root. Hooks run when you use `git` or `gh`.

## Marketing site

The site that was previously bundled in this repository has moved to
[me2resh/apexyard-site](https://github.com/me2resh/apexyard-site). It deploys
independently at [apexyard.ai](https://apexyard.ai).

## More ways ApexYard differs

The README keeps five headline rows. These extra rows complete the comparison:

| Area | Without ApexYard | With ApexYard |
|---|---|---|
| Database migrations | High-risk edits | Migrations require a migration ticket and rollback plan. |
| Architecture | Scattered notes | C4 templates and the `/c4` skill create a shared model. |
| Portfolio view | Several GitHub tabs | `/inbox`, `/status`, and `/tasks` read one registry. |
| Upstream updates | Easy to forget | `/update` reports drift and guides the sync. |
| Roles | Repeated context | Role files activate from clear triggers. |
| Onboarding | Manual setup | `/setup` collects the required configuration. |

## Directory layout

```
apexyard/
├── CLAUDE.md              # Stack entry point -- Claude Code reads this first
├── onboarding.yaml        # Your company config -- fill this in to adopt the stack
│
├── roles/                 # AI agent role definitions (12 across 6 departments, AgDR-0301)
│   ├── engineering/       # Tech Lead, Backend, Frontend, QA, Platform, SRE
│   ├── architecture/      # Solution Architect (Tariq)
│   ├── product/           # Product Manager
│   ├── design/            # UI Designer
│   ├── security/          # Security Auditor, Penetration Tester
│   └── data/              # Data Engineer
│
├── workflows/             # Development lifecycle processes
│   ├── sdlc.md            # Full SDLC including the database-migration sub-workflow
│   ├── code-review.md     # Code review process and standards
│   └── deployment.md      # Environment promotion, rollback, IaC patterns
│
├── templates/             # Reusable document templates
│   ├── prd.md             # Product Requirements Document
│   ├── technical-design.md # Technical design document
│   ├── adr.md             # Architecture Decision Record
│   ├── agdr.md            # Agent Decision Record (AI-specific)
│   ├── agdr-migration.md  # Migration-specific AgDR (rollback, downtime, consumers)
│   └── architecture/      # C4 diagram templates: Context (L1) + Container (L2), Mermaid
│
├── .claude/               # Claude Code primitives (the runnable layer)
│   ├── settings.json      # Hook wiring (PreToolUse, PostToolUse, SessionStart)
│   ├── hooks/             # 55 shell scripts: ticket-first, ORBIT slice gate, migration gate, two-marker merge gate, red-CI block, secrets scan, branch/PR validation, leak protection, upstream-drift banner
│   ├── rules/             # 23 modular rule files. CLAUDE.md indexes them by name.
│   ├── agents/            # 16 sub-agents: Rex (Code Reviewer), Hakim (Security Auditor), Tariq (Solution Architect), the engineering / product / design / data / security personas, plus utility agents (dependency auditor, The Contrarian, bulk reader)
│   └── skills/            # 80 slash commands (includes 4 deprecated aliases): see docs/claude-md-reference.md for the full list
│
├── workspace/             # Live local clones of managed projects: gitignored
├── projects/              # Per-project committed docs (README, roadmap, AgDRs, updates)
├── apexyard.projects.yaml.example  # Portfolio registry template
│
├── golden-paths/          # Reusable infra & ops templates
│   └── pipelines/         # Drop-in GitHub Actions workflows (CI, code quality, Swift CI, security, dependency audit, PR title check, review check, SEO check)
│
└── docs/                  # Documentation
    ├── getting-started.md # Setup guide
    ├── multi-project.md   # Full setup guide (fork flow, directory layout, daily workflow, FAQ)
    └── whats-inside.md    # This file: the full component breakdown
```

## Roles

ApexYard includes 12 software-development roles across 6 departments. A role
activates when its trigger matches the work. For example, a pull request that
touches `**/auth/**` activates the Security Auditor. A ticket labelled `qa`
activates the QA Engineer. See [`.claude/rules/role-triggers.md`](../.claude/rules/role-triggers.md)
for the full trigger table.

The main thread also carries a persona name, like Rex (the Code Reviewer) and
Hakim (the Security Auditor). ApexYard names it Hadi, the guide. Hadi routes
work to the roles and returns the results. A role marker names Hadi only on
a hand-off, for example `▸ Hadi routes #42 to Rex (Code Reviewer)`. An
ordinary reply stays unnamed. An adopter can rename Hadi, the same way it
can rename any other persona. See
[AgDR-0018](agdr/AgDR-0018-persona-naming-convention.md) for the naming
convention.

There are no department-head roles. Each former head and specialist role merged
into one receiver, and head-level approvals go to the human approver. See
[AgDR-0301](agdr/AgDR-0301-agent-roster-15.md).

### Engineering (6 roles)

- **Tech Lead** -- Feature design, code review, team coordination, architecture principles, stack standards
- **Backend Engineer** -- Domain logic, APIs, infrastructure
- **Frontend Engineer** -- UI components, design system, accessibility
- **QA Engineer** -- Test strategy, automation, quality gates
- **Platform Engineer** -- CI/CD, infrastructure as code, developer tooling
- **Site Reliability Engineer** -- Monitoring, incidents, SLOs

### Architecture (1 role)

- **Solution Architect** (Tariq) -- Independent design review before Build: NFRs, patterns, tech-debt, risk, traceability: the non-code analog of the Code Reviewer

### Product (1 role)

- **Product Manager** -- Roadmap, prioritization, feasibility, market research, PRDs, user stories, acceptance criteria

### Design (1 role)

- **UI Designer** -- Design system, UX principles, user flows, information architecture, visual design tokens, component specifications

### Security (2 roles)

- **Security Auditor** -- Static analysis, vulnerability detection, OWASP, security strategy, threat modeling, compliance (read-only)
- **Penetration Tester** -- Active testing, exploit discovery, API security

### Data (1 role)

- **Data Engineer** -- ETL pipelines, data modeling, data quality, analytics strategy, data governance, SQL, dashboards, A/B testing

## Workflows

### Software Development Lifecycle (SDLC)

```
Planning --> Design --> Build --> Review --> QA --> Deploy --> Monitor
```

Each phase has entry criteria, activities, exit criteria, and quality gates.
See [`workflows/sdlc.md`](../workflows/sdlc.md) for the full flow.

### Code Review Process

The review process defines:

- Author responsibilities and PR description format
- Reviewer checklist (architecture, security, testing, performance)
- Feedback severity levels (blocking, suggestion, question)
- Response time targets
- Rex, the Code Reviewer agent, runs on every pull request. A human reviewer
  joins when a role trigger requires one.

See [`workflows/code-review.md`](../workflows/code-review.md).

### Deployment Process

- Infrastructure as Code patterns
- CI/CD pipeline stages
- Environment promotion (staging → production)
- Rollback procedures

See [`workflows/deployment.md`](../workflows/deployment.md) for the full flow.

### Database Migration Sub-Workflow

Migrations can affect many users and services. They have their own gate
(workflow gate 3a). An edit to a migration path requires:

1. A labelled `migration` ticket
2. A matching migration AgDR that documents rollback, estimated downtime, cross-service consumers, data volume, testing plan, observability

The `/migration` skill creates both artefacts in one guided flow; the `require-migration-ticket.sh` hook blocks edits to migration paths until they exist.

## Templates

| Template | Purpose |
|----------|---------|
| PRD | Product Requirements Document with user stories, acceptance criteria |
| Technical Design | Architecture, domain model, API design, implementation plan |
| ADR | Architecture Decision Record for significant technical decisions |
| AgDR | Agent Decision Record: AI-specific decision tracking |
| Migration AgDR | Migration-specific AgDR: rollback plan, downtime estimate, consumers, observability |
| C4 Context (L1) | System context Mermaid diagram: external actors + system boundary |
| C4 Container (L2) | Container Mermaid diagram: deployable units inside the system |

## The `.claude/` layer: the runnable primitives

The `.claude/` directory turns the documents into an enforced workflow. Claude
Code loads it when it is at the repository root.

| Layer | Path | What it is |
|-------|------|------------|
| **Hooks** | `.claude/hooks/` | 55 shell scripts that mechanically enforce SDLC rules. These cover ticket-first edits (Edit/Write/Bash), ORBIT slice before Feature/Task issues, migration-ticket-first, auto code review, merge gates (Rex + CEO + design + architecture review). They also cover red-CI block, commit-format, AgDR-for-arch-changes, branch/PR-title validation, secrets scanning, private-ref leak protection, upstream-drift banner |
| **Rules** | `.claude/rules/` | 23 modular rule files. CLAUDE.md indexes them by name. |
| **Agents** | `.claude/agents/` | 16 sub-agents: the department personas plus utility agents |
| **Skills** | `.claude/skills/` | 80 slash commands, including 4 deprecated aliases: `/spike-close`, `/prototype-close`, `/tickets-batch`, `/approach`. |
| **Settings** | `.claude/settings.json` | Wires hooks to `PreToolUse`, `PostToolUse`, and `SessionStart` events |

### The 23 rule files

`agdr-decisions`, `agent-role-selection`, `build-handbook-discovery`, `code-standards`, `evidence-grounding`, `external-write-retry`, `git-conventions`, `glossary-lookup`, `isolated-builds`, `leak-protection`, `loop-mode`, `parallel-work`, `plan-mode`, `pr-quality`, `pr-workflow`, `reconcile-before-build`, `reporting-style`, `right-size-ceremony`, `role-triggers`, `skill-first`, `ticket-vocabulary`, `workflow-gates`, `writing-standard`.

### The 16 sub-agents

Utility and review agents: **Rex** (`code-reviewer`), **Hakim** (`security-reviewer`), **Tariq** (`solution-architect`), **Naqid** (`contrarian`), plus **Munir** (`dependency-auditor`) and **Sami** (`bulk-reader`). The remaining 10 are the department-role agents: `tech-lead`, `backend-engineer`, `frontend-engineer`, `qa-engineer`, `platform-engineer`, `sre`, `product-manager`, `ui-designer`, `penetration-tester` and `data-engineer`. AgDR-0301 records the move from 23 agents to 15.

### The 80 skills

The full skill list, with one line for each skill, is in [`docs/claude-md-reference.md`](claude-md-reference.md) under "Available skills". Highlights by category:

- **Bootstrap & sync**: `/setup`, `/handover`, `/harness-map`, `/update`, `/split-portfolio`
- **Planning & tickets**: `/scaffold`, `/write-spec`, `/plan-initiative`, `/feature`, `/bug`, `/task` (and `/task --batch`), `/spike` (and `/spike --close`), `/prototype` (and `/prototype --close`), `/walking-skeleton`, `/migration`, `/investigation`, `/idea`
- **Review & decisions**: `/decide`, `/agdr`, `/code-review`, `/security-review`, `/design-review`, `/challenge`, `/approve-merge`, `/approve-window`, `/explain-pr`, `/approve-design`, `/approve-architecture`
- **Audits**: `/launch-check`, `/threat-model`, `/accessibility-audit`, `/compliance-check`, `/analytics-audit`, `/seo-audit`, `/geo-audit`, `/performance-audit`, `/monitoring-audit`, `/docs-audit`, `/mutation-test`, `/audit-deps`
- **Architecture & diagrams**: `/c4`, `/dfd`, `/tech-design`, `/tech-vision`, `/journey`, `/feature-diagram`, `/extract-features`, `/process`
- **Portfolio**: `/projects`, `/inbox`, `/status`, `/tasks`, `/roadmap`, `/stakeholder-update`, `/fan-out`

## CI/CD pipelines

Reusable GitHub Actions workflows live at `golden-paths/pipelines/`:

| Pipeline | Purpose |
|----------|---------|
| `ci.yml` | Combined pipeline (code quality + security + dependencies) |
| `code-quality.yml` | TypeScript, ESLint, tests, build |
| `swift-ci.yml` | Swift Package Manager build + guarded test (macOS) |
| `security.yml` | Semgrep SAST + npm audit + secrets detection |
| `dependency-audit.yml` | Weekly vulnerability + license scan |
| `pr-title-check.yml` | Enforce ticket ID in PR titles |
| `review-check.yml` | Block merge if Code Reviewer has not reviewed the latest commit |
| `seo-check.yml` | SEO analysis for content files |

Copy whichever you need into your project's `.github/workflows/`. Full details in `golden-paths/pipelines/README.md`.

---

*Part of [ApexYard](https://github.com/me2resh/apexyard): multi-project SDLC framework for Claude Code · MIT.*
