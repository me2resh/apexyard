---
id: AgDR-0343
timestamp: 2026-12-24T00:00:00Z
agent: platform-engineer
model: claude-sonnet-5-6
session: GH-2319
trigger: user-prompt
status: executed
category: patterns
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Init agent setup and existing local copy

> In the context of the first run of `apexyard init`,
> facing agent setups with different effects and an existing copy,
> I decided to run only the setup inside the new copy and to update with `apexyard update --to`,
> to achieve a truthful first run, accepting one more command for some agents.

## Context

Claude Code needs no setup. The other agents need an adapter.
The Codex adapter writes only inside the local copy.
The Cursor adapter writes in the home folder. The opencode and pi adapters need npm packages from the network.
A plain `apexyard update` follows the portfolio pin. It does not move a copy to the installer release.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Run every adapter installer | No extra command | Init changes the home folder and downloads packages without consent |
| Print every command | Init changes nothing extra | Codex needs a command that init can run safely |
| Run Codex only, print the others | No change outside the new copy | Agents behave differently |
| Update with plain `apexyard update` | No pin change | A copy at its pin does not move |
| Update with `apexyard update --to` | Uses the one updater and reaches the installer release | The portfolio pin changes in the working tree |

## Decision

Chosen: **run Codex only, print the others**, because init then changes nothing outside the new copy.
Chosen: **`apexyard update --to`**, because the ticket offers the update only for a newer installer release.

## Consequences

- A terminal-free run does no adapter setup. It prints the command.
- Init never runs the Codex generator over an existing copy. Init prints the command with this warning: "First copy your own files in .agents/skills and .codex to another folder. Some versions of this command delete them."
- Init treats a folder as a copy only when it has its own `.git` folder and the local git value `apexyard.source`. A repository can commit every other marker file, and init starts an agent in a copy. Every release that makes local copies writes this value (v6.1.0).
- For an existing Codex adapter, init runs the read-only `--check-installed` of the copy. When it fails, init prints the sync command and asks before the start, with "no" as the default.
- The person reviews and commits the pin change in the portfolio.
- A new adapter needs a new case in `agent_setup`.

## Artifacts

- me2resh/apexyard#2319
