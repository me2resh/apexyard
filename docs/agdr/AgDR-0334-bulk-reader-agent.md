# AgDR-0334: Bulk Reader Agent

- Status: executed
- Date: 2026-12-05
- Trigger: #2029, part 1

We chose an advisory agent and skill for optional read summaries.
We accept that this path provides no enforcement.

## Context

Large reads can consume substantial context before the main thread answers a focused question.
Part 1 permits an opt-in summary path during the gate freeze.
Reviewers need the full text to judge correctness, so they never delegate reads.
AgDR-0087 sets a frontier-model floor for reasoning agents.
AgDR-0301 established the previous roster of 15 agents.
This change adds Sami as the sixteenth agent.

## Options Considered

| Option | Pros | Cons |
| --- | --- | --- |
| A: Advisory agent and skill now, hook later | Supports optional summaries without changing gates. | Provides no enforcement yet. |
| B: Blocking hook now | Enforces delegation. | Violates the gate freeze and requires a security review. |
| C: Nothing | Adds no maintenance. | Leaves large read costs unchanged. |

## Decision

Chosen: **A**, because an opt-in summary path satisfies part 1 without changing gates.
The default configuration disables bulk read.
The agent uses read-only tools.
The skill excludes edits, debugging, reviews, and security decisions.
Rex, Hakim, Tariq, and Naqid continue to read full files.

## Consequences

- No enforcement exists yet.
- The blocking hook waits for the gate freeze to lift and a security review.
- Summaries identify sources and unread material.
- Adopters can select a smaller model through agent routing.
- The current roster contains 16 agents.

## Artifacts

- `.claude/agents/bulk-reader.md`
- `.claude/skills/bulk-reader/SKILL.md`
- `.claude/hooks/tests/test_bulk_reader.sh`
- `agent-routing.yaml.example`
