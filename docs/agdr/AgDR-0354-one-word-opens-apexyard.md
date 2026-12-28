---
id: AgDR-0354
timestamp: 2026-12-28T00:00:00Z
agent: platform-engineer
model: claude-sonnet-5-6
session: GH-2341
trigger: user-prompt
status: executed
category: architecture
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# One word opens ApexYard, and a skill fetches the waiting requests

> In the context of requests that wait for one person on a connected ApexYard server,
> facing a paste of one line for each request or window,
> I decided to open the agent with the word `apexyard` and to fetch requests with the skill `/watch`,
> to achieve a start with no paste inside the rules of ApexYard, accepting that the window must stay open.

## Context

`apexyard <skill>` already opens the agent in the ops repo from any folder.
The word `apexyard` alone printed only the help.
A look uses the plan of the person, so the person must choose it.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| A `SessionStart` hook that starts the first look | No new word. | The Claude Code documentation says that the hook adds context before the first prompt. It names no way to start a first turn. |
| A background program that asks the server | Works with no open window. | A new program to install, update and secure. It runs work that no person sees. |
| One word, a skill and `/loop` | Small change. The person sees each look. All gates apply. | The window must stay open. A loop ends after 30 days. |

## Decision

Chosen: **one word, a skill and `/loop`**, because it uses the parts that exist and the person sees the work.

- `apexyard` alone opens the agent only when standard input and standard output are terminals. A script sees the help as before.
- The new way passes the trust check of AgDR-0351.
- The setting `watch.on_open` is off by default. Only the personal `.claude/project-config.json` of the ops repo can turn it on.
- The CLI reads that one file directly. It does not use the merged configuration.
- The CLI ignores the file when Git tracks it, when it is a symbolic link, or when `.claude` is a symbolic link, because a team can share it.
- The CLI accepts only exit code 1 of `git ls-files --error-unmatch` as "Git does not track the file". Another Git error makes the setting not count. A folder that is no Git repository still uses the setting, because the ops folder check does not require Git.
- Git cannot see a folder that another program shares, for example a cloud drive. Keep the personal file out of a shared folder.
- The loop text is `/watch --look`. It holds no text from a server.
- `/watch` starts the loop first. Then it does one look, unless `/loop` already ran that look at once.
- Closing the window does not end the loop for good. `claude --resume` or `claude --continue` brings the loop back.

## Consequences

- A person who keeps the personal settings file as a symbolic link cannot use the setting.
- A person who keeps `.claude` as a symbolic link cannot use the setting.
- A look runs only while the window is open and idle.
- With an agent that has no repeating command, `/watch` does one look.
- The person adds the permission rule `mcp__<server>__next_work`. The skill adds no permission.
- A later look is never an answer to a question that waits for the person.

## Artifacts

- `bin/apexyard`, `.claude/skills/watch/SKILL.md`
- `.claude/hooks/tests/test_apexyard_trust.sh`
- Ticket: me2resh/apexyard#2341
