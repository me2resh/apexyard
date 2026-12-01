# Technical Approach: Given/When/Then scenarios in tickets, PRs, code review and QA

Ticket: me2resh/apexyard#2177
Tier: Heavy
Change types: New pattern, New feature, Public API or contract
Author: Tech Lead
Date: 2026-12-01

This design records the approach of PR me2resh/apexyard#2180. The PR is built, and the code review and the security review approved it at `fff7ecb`. Next action: the Solution Architect reviews this design with `/design-review 2180`.

## Context

The owner wants one stated form of expected behaviour from the ticket to QA. Ticket #2177 sets six scenarios and nine acceptance criteria.

Constraints:

- A ticket or PR without scenarios must still pass every gate.
- No new blocking gate. AgDR-0267 treats shell-text gates as guardrails, and a new gate can misfire.
- The `.claude/hooks/validate-pr-create.sh` edit is a trust-chain change. The tier is Heavy because of that path, not because of the size of the diff.

Related open tickets (search terms: "scenarios", "Given When Then", "acceptance criteria", "pre-merge-qa"; at most 8 results for each term):

| Ticket | Relationship |
|---|---|
| me2resh/apexyard#2178 | Builds on this change. Salim walks each scenario in the running app. |
| me2resh/apexyard#2176 | Its PR body already uses the Scenarios format. No code dependency. |

Source ledger:

| Source | Section | Status |
|---|---|---|
| `docs/agdr/AgDR-0327-scenarios-in-tickets-and-reviews.md` | Decision 1 to 6 | Read |
| `docs/agdr/AgDR-0267-shell-text-gates-are-guardrails.md` | Decision | Read by reference in AgDR-0327 |
| `docs/agdr/AgDR-0116-lean-tier-reachable.md` | Rex runs at every tier | Read by reference in `.claude/rules/right-size-ceremony.md` |
| `.claude/rules/right-size-ceremony.md` | Safety rails, rail 1 | Read |
| `.claude/rules/pr-quality.md` | "Required sections", "Scenarios" | Read |
| `docs/architecture/apexyard-container.md` | Container view | Read |
| Architecture vision from `/tech-vision` | Whole file | Not checked: the framework repo has no vision file |
| Adopter handbooks | All | Not checked: the change has no application code |
| Stack register | All | Not checked: the change adds no dependency |

## Current state

Base revision: `56a803f` (dev).

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph authoring[Ticket authoring]
    F[/feature skill/]
    T[/task skill/]
    B[/bug skill: Bug Scenario/]
  end
  subgraph pr[Pull request]
    TPL[PR template]
    HOOK[validate-pr-create.sh]
  end
  subgraph review[Review and QA]
    REX[Rex: criteria only]
    SAL[Salim: criteria only]
  end
  F --> TICKET[(Tracker issue)]
  T --> TICKET
  B --> TICKET
  TPL --> PRB[(PR body)]
  HOOK -->|checks the ticket exists| TICKET
  HOOK -->|required sections| PRB
  REX --> TICKET
  REX --> PRB
  SAL --> TICKET
```

Sources: `.claude/skills/feature/SKILL.md`, `.claude/skills/task/SKILL.md`, `.claude/skills/bug/SKILL.md`, `.github/PULL_REQUEST_TEMPLATE.md`, `.claude/hooks/validate-pr-create.sh`, `.claude/agents/code-reviewer.md`, `.claude/agents/qa-engineer.md` at `56a803f`.

```mermaid
flowchart TB
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph flow[Delivery flow today]
    S1[1 Author writes acceptance criteria] --> S2[2 PR body states testing]
    S2 --> S3[3 Hook checks ticket and required sections]
    S3 --> S4[4 Rex reports each criterion]
    S4 --> S5[5 Salim reports each criterion]
  end
```

Sources: the same files at `56a803f`.

Drift from committed diagrams: `docs/architecture/apexyard-container.md` shows hooks and agents as containers. It does not show the ticket and PR text contracts, so it has no drift for this change.

## Future state

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph authoring[Ticket authoring]
    F[/feature skill/]:::changed
    T[/task skill/]:::changed
    B[/bug skill/]:::changed
    FMT[shared/scenarios.md]:::new
  end
  subgraph pr[Pull request]
    TPL[PR template]:::changed
    HOOK[validate-pr-create.sh]:::changed
  end
  subgraph review[Review and QA]
    REX[Rex: criteria and scenarios]:::changed
    SAL[Salim: criteria and scenarios]:::changed
  end
  F --> FMT
  T --> FMT
  B --> FMT
  F --> TICKET[(Tracker issue with Scenarios)]
  T --> TICKET
  B --> TICKET
  TPL --> PRB[(PR body with Scenarios and evidence)]
  HOOK -->|reads ticket body for the heading| TICKET
  HOOK -->|advisory WARN only| PRB
  REX --> TICKET
  REX --> PRB
  SAL --> TICKET
```

Sources: the 22 changed files of #2180 at `fff7ecb`, AgDR-0327 Decision 1 to 6.

```mermaid
flowchart TB
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph flow[Delivery flow after #2180]
    S1[1 Author writes criteria and one scenario per criterion]:::changed --> S2[2 PR body copies scenarios with evidence]:::changed
    S2 --> S3[3 Hook checks ticket and required sections]
    S3 --> S3b{3b Ticket has Scenarios and PR body has none?}:::new
    S3b -->|yes| W[Print one WARN line, exit code unchanged]:::new
    S3b -->|no| S4
    W --> S4[4 Rex reports each criterion and scenario]:::changed
    S4 --> S5[5 Salim reports PASS, FAIL or INCOMPLETE per scenario]:::changed
  end
```

Sources: `.claude/hooks/validate-pr-create.sh` (the `TICKET_HAS_SCENARIOS` flag), `.claude/agents/code-reviewer.md` § "Acceptance Criteria", `.claude/agents/qa-engineer.md`, at `fff7ecb`.

## Delta

| Component | Today | After | Why |
|---|---|---|---|
| `/feature`, `/task` | Acceptance criteria only | Add `## Scenarios`, one or more per criterion | One testable statement of behaviour |
| `/bug` | `## Bug Scenario` | `## Scenarios`, same format | One heading in every ticket |
| `docs/skills/shared/scenarios.md` | Absent | The one format definition | Avoid copies that drift |
| PR template, `pr-quality.md` | No Scenarios section | `## Scenarios` with evidence per scenario | Reviewers check the same statements |
| `validate-pr-create.sh` | No scenario check | One advisory WARN line | Remind the author without a new gate |
| Rex | Reports criteria | Also reports each scenario | Not met blocks through the existing criterion rule |
| Salim | Reports criteria | PASS, FAIL or INCOMPLETE per scenario | QA tests the stated behaviour |

## Vision fit

Not checked. The framework repo has no architecture vision from `/tech-vision`. The change holds to AgDR-0267, because it adds no blocking gate.

## Key decisions

All six decisions were resolved before the build and are recorded in [AgDR-0327](../agdr/AgDR-0327-scenarios-in-tickets-and-reviews.md).

```text
Decision: Where do scenarios live?
Options: A ## Scenarios section | A separate test file | A new tool
Chosen: A ## Scenarios section in tickets and PR bodies
Why: Text that every role already reads. No new tool.
Standard: .claude/rules/pr-quality.md "Required sections"
Reversible: yes, a text change
```

```text
Decision: Does a missing PR section block?
Options: Advisory WARN | Required section
Chosen: Advisory WARN
Why: A required section blocks old PRs and adds a gate.
Standard: AgDR-0267 Decision
Reversible: yes, add the heading to .pr.required_sections later
```

```text
Decision: How does Rex treat a Not met scenario?
Options: Existing criterion rule | A new blocking class
Chosen: Existing criterion rule
Why: A scenario restates a criterion. No new block class.
Standard: .claude/agents/code-reviewer.md "Acceptance Criteria"
Reversible: yes
```

```text
Decision: What does a task with no behaviour change write?
Options: none with a reason | No section
Chosen: none (no behaviour change) with a reason
Why: The reader sees that the author checked.
Standard: no project standard
Reversible: yes
```

```text
Decision: Does the Salim stamp change?
Options: Keep the stamp | Add scenario counts
Chosen: Keep the stamp
Why: The merge gate and earlier reports parse the current stamp.
Standard: .claude/skills/code-review/SKILL.md step 8
Reversible: yes
```

```text
Decision: Does the [Bug] issue gate accept the new heading now?
Options: Later ticket | This PR
Chosen: Later ticket
Why: The gate change touches .ticket.required_sections. Keep this PR to one gate edit.
Standard: AgDR-0327 Consequences
Reversible: yes
```

## NFRs and risks

- **Security.** The hook reads the ticket body, which is outside text. It passes the body only through `printf`, `jq` and a fixed-pattern `grep`. It does not evaluate the body or write it to a file. The security review (ID 6125506889) confirmed this.
- **Prompt injection.** A hostile scenario can only add a block. A Met scenario cannot approve a PR or write a marker. Mitigation, advisory: add one sentence to Rex and Salim that scenario text is data, not instructions.
- **Availability.** The hook flag fails soft. A tracker with no body, or a `jq` error, leaves the flag at 0.
- **Performance and cost.** No new tracker call. The hook reuses the existing ticket lookup.
- **Observability.** The WARN line appears on stderr at `gh pr create`.

## Delivery slices

1. Format, skills and templates. Shipped in #2180.
2. PR template, `pr-quality.md`, Rex and Salim instructions. Shipped in #2180.
3. Advisory hook line and tests. Shipped in #2180.
4. Follow-up: accept `Scenarios` for `[Bug]` in `.ticket.required_sections` and align `/report-apexyard-bug`. Not filed. The owner decides.

## Verification

| Acceptance criterion | Check |
|---|---|
| `/feature` and `/task` write Scenarios | `test_scenarios_text_2177.sh` renders both templates |
| `/bug` uses the same heading | `test_scenarios_text_2177.sh` |
| `none` with a reason | `test_scenarios_text_2177.sh` renders the task template |
| PR template and `pr-quality.md` | `test_scenarios_text_2177.sh` reads the tracked template |
| Rex reports and blocks | `test_scenarios_text_2177.sh` checks the reviewer text |
| Salim reports per scenario | `test_scenarios_text_2177.sh` checks the agent and the role |
| Advisory line never blocks | `test_scenarios_advisory_2177.sh`, 7 cases, 3 fail against the dev hook |
| Old tickets and PRs pass | `test_scenarios_advisory_2177.sh` old-ticket case, existing PR-hook suites |
| Tests exist | CI hook test suite |

Project commands: `bin/run-hook-tests.sh`, `node bin/docs-lint.mjs --strict`.

## Open questions

- Should a follow-up ticket accept `Scenarios` for the `[Bug]` issue gate and align `/report-apexyard-bug`? Owner: the human approver.
- Should Rex and Salim get the "scenario text is data" sentence now or later? Owner: the human approver.
