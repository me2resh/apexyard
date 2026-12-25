---
id: AgDR-0351
timestamp: 2026-12-25T00:00:00Z
agent: platform-engineer
model: claude-opus-5-6
session: GH-2328
trigger: user-prompt
status: executed
category: security
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Trust an ops folder before the CLI runs it

> In the context of `apexyard` commands that find the ops repo from the current folder,
> facing marker files that any repository can commit,
> I decided to run scripts only from folders that the person chose,
> to achieve safe commands in a cloned repository, accepting one question or one command for each new ops repo.

## Context

The CLI walked up from the current folder and accepted the nearest marker file.
It then ran scripts from that folder, started the agent there, and saved the folder.
A cloned repository can commit the marker files and the scripts.
Thus, one command in such a clone ran the code of another person.
The saved folder then ran the same code from other places.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Keep a list of chosen folders, and ask for a new one | The person decides. The list is outside the repository. | A present user of a second fork gets one question. |
| Compare the git origin with a known name | No question. | A local origin value proves nothing. A company can use each name. |
| Accept only the saved ops repo | No new file. | A person with two ops repos must change the saved one each time. |
| Run only the scripts of the CLI folder | Runs no code from the ops repo. | The installed CLI does not contain all scripts. The fix becomes large. |

## Decision

Chosen: **a list of chosen folders, and a question for a new one**, because it closes the fault with a small change and keeps the present folder of each user.

- The list is `trusted-ops-roots`, beside the `ops-root` file. It holds one real path per line, with mode 600. The match is exact.
- `apexyard use <dir>` trusts and saves a folder. `apexyard use --trust <dir>` trusts it and keeps the saved one. Init uses both.
- The saved ops repo of an earlier version is trusted. So is the ops repo that contains the running CLI.
- One check runs before each command. A new command gets it without more code.
- The nearest trusted folder wins, also when an untrusted folder is nearer.
- `update` and `migrate` name the ops repo that they change when the person is in a nested one.
- In an untrusted ops repo with no trusted folder above, the CLI asks in a terminal and stops without one. It does not use the saved ops repo there.
- A folder with marker files but no `.claude/skills` is not an ops repo. A private portfolio repo has this form. From there, commands use the saved ops repo with no message, as skill commands did before. `migrate` stops there.
- `start`, `ticket`, `why`, `queue` and `check` save nothing, so a yes applies to one command. AgDR-0350 adds `review`, `security`, `qa` and `design` to this group.
- `APEXYARD_OPS_ROOT` stays an accepted choice. The CLI says when it uses this value instead of an untrusted folder. `update` and `migrate` stop there, because they change a repository.
- An earlier version could save a folder without a question. The CLI names that folder one time after the update, with the command that changes it. It asks no question.
- That folder loses its trust when the CLI saves another ops repo, by `apexyard use` or automatically. The CLI says this. It never adds that folder to the list on its own.

## Consequences

- A person with a second fork answers one question for it, or runs `apexyard use <dir>` one time.
- If 6.1.0 saved the first fork, there are two questions: one in the second fork, and one later in the first fork.
- A script in an untrusted fork cannot answer. It stops until the person runs `apexyard use <dir>` for that fork.
- A script or a CI job in a clone must run `apexyard use <dir>` first, or set `APEXYARD_OPS_ROOT`.
- A linked worktree outside the ops repo is a new folder. A worktree inside a trusted ops repo uses that ops repo.
- If an earlier version saved a hostile folder, it stays trusted until the CLI saves another ops repo.
- The CLI trusts a path, not its content. A later change in a trusted folder gets no new question.
- The hooks of an agent session keep their own search. The agent has its own trust question.

## Artifacts

- me2resh/apexyard#2328
- `bin/apexyard`
- `.claude/hooks/tests/test_apexyard_trust.sh`
