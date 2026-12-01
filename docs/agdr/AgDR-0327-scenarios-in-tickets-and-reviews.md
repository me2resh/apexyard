---
id: AgDR-0327
timestamp: 2026-12-01T12:00:00Z
agent: platform-engineer
model: claude-opus-5-5
session: gh-2177
trigger: user-prompt
status: executed
category: patterns
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Scenarios in tickets, PRs, code review and QA

> In the context of tickets, PRs, reviews and QA reports, facing no shared and testable form of expected behaviour, I decided to add one `## Scenarios` section in Given/When/Then lines to all four, to achieve one behaviour check from ticket to QA, accepting an advisory PR check instead of a blocking one.

## Context

Ticket me2resh/apexyard#2177 asks for one form of expected behaviour across the delivery flow.
`/bug` already had a Given/When/Then scenario under a `## Bug Scenario` heading. `/feature` and `/task` had none.
The PR template had no place for scenarios. Rex and Salim checked acceptance criteria in free text.
The framework already has many gates. AgDR-0267 treats gates as guardrails, and a new gate can misfire.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| `## Scenarios` section, Rex blocks on Not met, advisory PR check | Uses the existing acceptance-criterion rule. Old tickets and PRs pass every gate | An author can open a PR without scenarios |
| `## Scenarios` as a required PR section in `.pr.required_sections` | Each PR carries the scenarios | Blocks old PRs and PRs for tickets without scenarios. Adds a gate |
| A tool that runs Gherkin as tests | Scenarios become executable | New dependency. Most framework changes are text and hooks, not application code |

## Decision

Chosen: **a `## Scenarios` section with an advisory PR check**, because it gives one behaviour check without a new blocking gate.

1. **Heading and format.** Tickets and PR bodies use the `## Scenarios` heading and one fenced `gherkin` block.
   Each scenario has one `Given`, one `When`, and one `Then` line. `And` lines are allowed.
   `docs/skills/shared/scenarios.md` holds the format. The skills, templates and agents link to it.
2. **One scenario per criterion.** `/feature` and `/task` write at least one scenario for each acceptance criterion.
   `/bug` uses the same heading. Its `Then` line states the correct behaviour. An `Actual:` line states the broken behaviour.
3. **No behaviour change.** A `/task` with no behaviour change writes `none (no behaviour change)` and the reason.
   A dependency bump is an example.
4. **Advisory PR check.** `validate-pr-create.sh` already reads the linked ticket to check that it exists.
   When that ticket body has a `## Scenarios` heading and the PR body has none, the hook prints one `WARN:` line.
   The line never changes the exit code. A blocking check would fail old PRs and adds a gate that AgDR-0267 advises against.
5. **Rex.** Rex reports each scenario as Met, Not met, or Not verifiable, with evidence, next to the acceptance criteria.
   A Not met scenario is a failed acceptance criterion. It blocks under the existing rule: CHANGES REQUESTED and no approval marker.
   A ticket without scenarios gives "No scenarios in #N", which does not block.
6. **Salim.** Salim uses each scenario as a test case. Salim reports PASS, FAIL, or INCOMPLETE with evidence for each.
   The `apexyard-pre-merge-qa` stamp format does not change.

## Consequences

- Existing tickets and PRs without scenarios pass every gate. No blocking gate changes.
- The `[Bug]` entry in `.ticket.required_sections` still requires a `Given / When / Then` heading.
  `/task --batch` keeps that heading for Bug bodies and writes the scenario in the same format under it.
  The interactive `/bug` skill writes `## Scenarios`. A later ticket can add `Scenarios` as an accepted heading for Bug.
- Scenarios are plain text. No tool runs them.
- A Not met scenario blocks a merge through Rex. This is not a new gate. It is the existing acceptance-criterion rule.

## Artifacts

- me2resh/apexyard#2177
- `docs/skills/shared/scenarios.md`
- `.claude/hooks/validate-pr-create.sh` (advisory line)
- `.claude/agents/code-reviewer.md` § "Acceptance Criteria" steps 8 to 10
