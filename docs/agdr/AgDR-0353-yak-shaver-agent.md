---
id: AgDR-0353
timestamp: 2026-12-26T00:00:00Z
agent: platform-engineer
model: claude-opus-5-6
session: GH-2337
trigger: user-prompt
status: executed
category: architecture
---

# Add the Yak Shaver agent for side jobs and review advice

> In the context of builders who stop for side jobs and follow each point of a review,
> facing changes that become larger than their acceptance criteria,
> I decided to add one utility agent that starts only by name,
> to achieve small changes and fewer review rounds,
> accepting that the roster grows from 16 to 17 agents.

## Context

- One side job often needs a second one. Nobody has the task to stop that chain.
- A review can list good ideas that no acceptance criterion needs. A builder who follows all of them builds too much. The next review then finds points in the new code.
- `.claude/rules/right-size-ceremony.md` asks for the smallest change. No agent has the task to hold that line after a review.
- [AgDR-0301](AgDR-0301-agent-roster-15.md) made the roster smaller, because heads and practitioners held the same decisions. A new agent must not bring that overlap back.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| A new agent (chosen) | One place for the filter. It did not write the code or the review. The main thread keeps its context small. | One more agent to maintain. |
| More text in the prompts of the builders | No new agent. | The builder judges advice on its own code. Each build pays for the text. The review still reaches the builder unsorted. |
| The main thread does it | No new file. | This is the situation today. The reviews fill the main context, and each session sorts in a different way. |
| A new mode of the Contrarian | No new agent. | The Contrarian challenges an idea before the build and has no Edit or Write tool. Side jobs need these tools. Two jobs with opposite limits in one file are not clear. |

## Decision

Chosen: **a new agent**, `yak-shaver` (persona name Hallaq), because no present agent works between a review and its builder.

- It has two jobs: one small side job, and the filter for review advice.
- **The roster grows for a different reason than before.** AgDR-0301 merged agents that shared a decision. This agent takes no decision from another agent: the reviewer keeps the verdict, and the human approver accepts a risk.
- **No new hook, skill, script, config key or rule file.** The agent starts by name, so nothing must detect it. Its instructions fit in one file.
- **What it may not do.** It posts no review, writes no marker, changes no verdict, resolves no thread, merges nothing, files no ticket, and changes no gate, hook, rule or setting.
- An Important point or a security finding always stays in "Do it".
- The model is `opus`, because the filter needs judgement. The agent has `omitClaudeMd` and a short block of floor rules, as the Contrarian has.

## Consequences

- The limits are instructions. No hook enforces them for this agent. The merge gate and the reviewers do not change.
- A wrong "Skip it" can hide a real fault. The report names each skipped point and its reason, so a person can see it.
- **Remove the agent again** if one of these is true:
  - After 20 filtered reviews, points from "Skip it" came back as real faults.
  - Nobody started it for the filter in three months.

## Artifacts

- Ticket: me2resh/apexyard#2337
- Agent: `.claude/agents/yak-shaver.md`
- Tests: `.claude/agents/tests/test_agent_wrap_shape.sh`, `.claude/agents/tests/test_reviewer_floor_block.sh`, `.claude/agents/tests/test_agent_tier_map.sh`
