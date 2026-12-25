---
id: AgDR-0350
timestamp: 2026-12-24T12:00:00Z
agent: platform-engineer
model: claude-opus-5-6
session: gh2325-start-from-any-link
trigger: user-prompt
status: accepted
category: architecture
---

# Start from any reference, and keep the first request

> In the context of the `apexyard` command, facing refusals that give no next step, I decided that one strict reader accepts links and short references, and that the command stays the parent process of the handover, to achieve one request from the shell to the finished step, accepting that the person must close the agent after the handover.

## Context

- me2resh/apexyard#2325 asks for links, pull requests, four review commands, and a next step in each message.
- A link, a title, a branch name and a repo name are untrusted text. A pull request from a fork is untrusted code.
- The handover is a skill. It runs inside the agent, with a conversation that can take a long time.
- Before this change, `apexyard` replaced itself with the agent through `exec`. No process stayed to do the first request.
- Older versions of `apexyard init` copied the example project list as the real list.

## Options considered

### How the first request goes on after the handover

| Option | Pros | Cons |
|--------|------|------|
| Parent process waits for the agent | No saved state. An interrupted handover returns to the same command. The project list proves the result. | The person must close the agent. |
| Give the agent one prompt with both steps | One session. | A long handover can lose the second step. The step then depends on the model, not on code. |
| Save the request in a file and read it later | It survives a closed terminal. | Old requests stay behind and start work that nobody expects. It needs a new file, a clean-up rule and a security review. |

### How to recognise a shipped example

| Option | Pros | Cons |
|--------|------|------|
| Compare the full text with each version that a release shipped | One changed line keeps the entry. It needs no git history. | A change to the example file needs a new copy in the library. A test finds a missing copy. |
| Compare the name or the owner `your-org` | Short. | It can remove an entry that a person changed. |
| Mark examples in the example file | Simple for new portfolios. | It does not help portfolios that already hold the examples. |

### Where a pull request opens

| Option | Pros | Cons |
|--------|------|------|
| Own branch: normal worktree. Branch of another person: detached worktree. Fork: no worktree | No command moves the branch of another person. No code from a fork reaches the disk or the agent settings. | An agent for a fork works from the diff only. |
| One worktree for each pull request, also for a fork | One rule. | The agent reads hooks and instructions from its folder. Code from a fork could run. |

## Decision

1. **One reader.** `ref_parse` in `bin/_lib-reference.sh` accepts a `github.com` link, `owner/repo#N`, `repo#N` and `N`. It gives a repo, a number and a kind. A strict pattern refuses all other text. The refusal never prints the refused text.
2. **Fixed prompts.** A prompt holds fixed text, a registered repo name and numbers. The number of the linked ticket is the only value that comes from the pull request.
3. **The parent process waits.** After a yes, `apexyard` starts the agent as a child process with `/handover <name> <link>`. It ignores an interrupt while the agent runs. When the agent ends without an error, the command reads the project list again. A registered repo makes the first request go on. In each other case, the command prints the request to run again and exits with code 2. No request is saved on disk.
4. **Questions only in a terminal.** Input, output and error output must be a terminal. `--json` and `--dry-run` ask nothing.
5. **Pull requests.** A worktree that already holds the branch is used as it is. A new worktree never runs a checkout hook. A fork gets no worktree, and its agent opens in the ops repo. An unknown fork state counts as a fork. A branch in the same repo counts as trusted code, also when another person wrote it, because it needs write access to the repo. The agent opens in that worktree and can run the code. The command says so for a detached worktree. For an older worktree, the command prints the git command that updates it.
6. **Review commands.** `review`, `security`, `qa` and `design` start `/code-review`, `/security-review`, `/works-check` and `/design-review`. If the ops repo has a skill with one of these names, that skill keeps the name.
7. **Examples.** `.claude/hooks/_lib-registry-examples.sh` holds the text of each shipped example entry. The commands ignore an equal entry. `apexyard clean-examples` removes equal entries after a yes. With `--dry-run` it only lists them. The other commands offer the same step one time. After a "no", they print only the command. The file `examples-kept` in the ApexYard config folder records the "no". Comments between two entries stay. A comment inside an equal entry is part of the example.
8. **Empty queue text.** `review_queue_line` prints "Nothing is waiting for you" for a count of 0. This changes the text of AgDR-0292. The count and the exit code stay the same.
9. **Trust check.** Each command passes the trust check of [AgDR-0351](AgDR-0351-trusted-ops-folders.md) before it loads a file of the ops repo. `review`, `security`, `qa` and `design` save nothing, so a yes applies to one command. `clean-examples` changes the project list, so a yes trusts the folder from then on. A link, a pull request, `--repo` or a repo name selects a project of the trusted ops repo. It never selects the ops repo.

No new command records an approval or merges.

## Consequences

- A person can paste the link that they have.
- The person must close the agent after the handover. The command says so before the agent opens.
- When a person closes the agent after the registration but before the end of the assessment, the first request goes on. The project list is the only proof.
- A closed terminal loses the first request. The same command starts it again.
- A project on another forge can use the review commands with a short reference. `start` with a pull request reads GitHub only.
- A script that searched for "0 PRs, the oldest 0 hours" must use the new text. No reader in this repo parsed it, except a test.
- A change to `apexyard.projects.yaml.example` must also add the new entry text to the library.

## Artifacts

- `bin/_lib-reference.sh`, `bin/_lib-repo-resolve.sh`, `bin/_lib-why-queue.sh`, `bin/apexyard`
- `.claude/hooks/_lib-registry-examples.sh`, `.claude/hooks/_lib-review-queue.sh`
- `.claude/hooks/tests/test_apexyard_reference.sh`, `.claude/hooks/tests/test_apexyard_trust.sh`
- me2resh/apexyard#2325
