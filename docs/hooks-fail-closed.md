# Fail-closed gates and the escape hatch

This page describes how the Bash dispatcher and the ticket-first gate fail.
It also names the hooks that fail open today, the Claude Code version you
need, and the way an operator turns hooks off.
It covers me2resh/apexyard#1623.
For the records that the gates read and write, see [Gate state contract](gate-state-contract.md).

## Terms

- A gate is a hook that decides whether a tool call may run.
- Fail closed means a gate that crashes or times out blocks the tool call.
- Fail open means a hook that crashes or times out lets the tool call run.
- `onFailure` is a Claude Code hook field. The value `block` makes a failed
  or timed-out hook block the tool call.
- The dispatcher is `.claude/hooks/dispatch-bash.sh`. It runs the Bash hooks.
- Ticket-first is `.claude/hooks/require-active-ticket.sh`.
  It blocks a code edit when no ticket is active.

## What fails closed

| Gate | Where it runs | On a crash or timeout |
|------|---------------|-----------------------|
| `dispatch-bash.sh` | Bash matcher in `.claude/settings.json` | Claude Code blocks the call (`onFailure` is `block`) |
| `require-active-ticket.sh` | Edit, Write, MultiEdit matcher in `.claude/settings.json` | Claude Code blocks the call (`onFailure` is `block`) |
| `require-active-ticket.sh` | Inside the dispatcher, for each Bash call | The dispatcher prints `BLOCKED` and exits 2 |
| The four merge gates | Inside the dispatcher, for merge commands | The dispatcher prints `BLOCKED` and exits 2 |
| `block-forged-menu-approval.sh` | Edit, Write, MultiEdit matcher in `.claude/settings.json` | Claude Code blocks the call (`onFailure` is `block`) |
| `block-forged-menu-approval.sh` | Inside the dispatcher, for each Bash call | The dispatcher prints `BLOCKED` and exits 2 |
| `limit-reviewer-writes.sh` | Edit, Write, MultiEdit matcher in `.claude/settings.json` | Claude Code blocks the call (`onFailure` is `block`), for every caller (AgDR-0266) |
| `block-protected-target-writes.sh` | Edit, Write, MultiEdit, NotebookEdit matcher in `.claude/settings.json` | Claude Code blocks the call (`onFailure` is `block`) |
| `block-protected-target-writes.sh` | Inside the dispatcher, for each Bash call | The dispatcher prints `BLOCKED` and exits 2 |
| `block-hook-disabling-config-change.sh` | ConfigChange matcher in `.claude/settings.json` | Claude Code blocks the settings change (`onFailure` is `block`) |

The last three rows are the tamper controls of AgDR-0261 § B (me2resh/apexyard#1806).
They apply to every caller and have no hatch.
The operator recovery path is the launch flag in the escape-hatch section below.

The dispatcher has one path for fail-closed gates, `run_fail_closed_hook`.
The merge gates (`run_merge_gate_hook`), ticket-first, and the menu-record guard use it.
Any exit code other than 0 or 2 blocks. That includes exit 1, exit 127, and a
kill signal.
A Bash syntax error in a gate already exits 2, so it blocks too.

The dispatcher sets no timer of its own.
The `timeout` on the dispatcher entry ends a gate that hangs.
`onFailure` set to `block` then blocks the call.
Timeout values come from a recorded profile.
See `docs/perf/hook-fail-closed-profile-2026-10.md`.

| Entry | Timeout | Basis |
|-------|---------|-------|
| `dispatch-bash.sh` | 75 seconds | 5 x the slowest route p95 (9661 ms, full merge route on a slow network) is 48.3 seconds. `.claude/settings.json` sets 75 seconds, which leaves headroom above that |
| `require-active-ticket.sh` | 10 seconds | 5 x p95 (207 ms) is under the 10 second floor |
| `block-protected-target-writes.sh` (edit channel) | 10 seconds | 5 x p95 (73 ms) is under the 10 second floor |
| `block-hook-disabling-config-change.sh` | 10 seconds | 5 x p95 (141 ms) is under the 10 second floor |
| `limit-reviewer-writes.sh` | 10 seconds | 5 x p95 (80 ms, measured 2026-10-21 on macOS, /bin/bash 3.2, 40 runs) is under the 10 second floor |

The two new rows have measurements from 2026-10-19 on macOS, /bin/bash 3.2, 40 runs each.
The Bash channel of `block-protected-target-writes.sh` runs inside the
dispatcher entry and its 75 second timeout. A short command such as
`git status && ls` measured p95 125 ms.

### What fails open today

Most Bash hooks fail open.
The dispatcher runs them with `run_hook` in `.claude/hooks/dispatch-bash.sh`.
`run_hook` blocks only on exit 2.
Any other exit code, such as exit 1, exit 127 or a kill signal, prints `WARN` and lets the dispatcher continue.
The call then runs, and the check did not happen.

This is the state today.
This page plans no change.
Do not rely on these hooks to block when they crash.

The table lists every hook that `run_hook` calls.
The route column shows which Bash commands run the hook.

| Route | Hooks that fail open |
|-------|----------------------|
| Every Bash call | `block-ambient-tracker-repo.sh`, `block-privileged-escalation.sh`, `require-skill-for-issue-create.sh`, `require-orbit-slice-for-ticket.sh`, `require-migration-ticket.sh`, `warn-review-marker-write.sh`, `warn-isolated-build-risk.sh`, `block-reviewer-repo-mutation.sh`, `block-reviewer-ci-wait.sh` (a cost guard, see the next section), `block-git-add-all.sh` |
| `git push` | `block-main-push.sh`, `validate-branch-name.sh`, `pre-push-gate.sh`, `block-agent-routing-drift.sh` |
| `git commit` | `check-secrets.sh`, `block-onboarding-in-git.sh`, `verify-commit-refs.sh`, `validate-commit-format.sh`, `require-agdr-for-arch-changes.sh`, `block-agent-routing-drift.sh`, `warn-bootstrap-scope.sh` |
| `gh issue create` | `suggest-ticket-template.sh`, `validate-issue-structure.sh`, `block-private-refs-in-public-repos.sh` |
| `gh pr create` | `validate-pr-create.sh`, `block-private-refs-in-public-repos.sh`, `require-agdr-for-arch-pr.sh`, `nudge-control-adversarial-test.sh`, `warn-stale-harness-map.sh` |
| `gh issue comment`, `gh pr comment`, `gh pr review`, `gh api`, `gh pr merge` | `block-private-refs-in-public-repos.sh` |
| `gh issue edit` | `detect-role-trigger.sh` |

The safety gates in that list are:

- `block-privileged-escalation.sh` (sudo, `--admin` merge, force push, `--no-verify`).
- `check-secrets.sh` (the secrets scan on commit).
- `block-private-refs-in-public-repos.sh` (the leak scan for public repos).
- `require-migration-ticket.sh` (the migration gate).
- `block-reviewer-repo-mutation.sh` (the reviewer mutation lock).
- `block-git-add-all.sh` (the add-all guard).
- `block-main-push.sh`, `validate-branch-name.sh`, `pre-push-gate.sh`, `validate-commit-format.sh` and `require-agdr-for-arch-changes.sh` (push and commit checks).

One more case: `block-privileged-escalation.sh` reads the command with `jq`.
When `jq` is missing, the command text is empty and the hook exits 0.
So it allows every command until `jq` is back.

The Edit, Write and MultiEdit entries in `.claude/settings.json` that have no `onFailure` field also fail open.
Claude Code lets the call run when such a hook exits with a code other than 2.
These entries are `require-migration-ticket.sh`, `detect-role-trigger.sh` and the Write entry of `warn-review-marker-write.sh`.
The migration gate therefore has no fail-closed path on either route.

The dispatcher entry itself is different.
It has `onFailure` set to `block`, so a crash or timeout of the dispatcher script blocks the call.
That does not help here.
`run_hook` catches the crash of a single hook inside the dispatcher, so the dispatcher still exits 0.

### The fail-open cost guard

`block-reviewer-ci-wait.sh` fails open on purpose.
It is a cost guard (me2resh/apexyard#1625). It stops a review agent from
polling CI. If it crashes, the reviewer pays for a CI poll. The crash loses
no safety property.
A crash in it must not block a whole review run.
So the dispatcher runs it with `run_cost_guard_hook`.
A crash prints `WARN` and the dispatcher continues.
The hook's own exit 2 still blocks.
`test_dispatch_bash.sh` tests both behaviors.

Do not move this hook to `run_fail_closed_hook`.

### What stays the same

- No other hook entry sets `onFailure`. The entries that set it are the settings rows in the first table, including `limit-reviewer-writes.sh` (AgDR-0266), and the wildcard shell-alias entry of the dispatcher.
- The `exit 0` in the settings wrapper stays.
  It runs when no `.claude/hooks` directory exists.
  That is deliberate for directories that are not ApexYard forks.
  `onFailure` does not change a hook that exits 0.

## Minimum Claude Code version for `onFailure`

`onFailure` needs Claude Code 2.1.295 or later.

Test of 2026-10-11, with two npm-installed versions and a probe project.
The probe hook was a PreToolUse Bash hook with `onFailure` set to `block`.
It either ran `sleep 4` with `timeout` 1, or exited 1.

| Claude Code | Hook timeout | Hook exit 1 |
|-------------|--------------|-------------|
| 2.1.295 | Tool call blocked. Log: `command hook timed out; blocking (onFailure: "block")` | Tool call blocked. Log: `command hook failed; blocking (onFailure: "block")` |
| 2.1.294 | Tool call ran. Log: `timed out after 1000ms`, no block | Tool call ran |

An older client does not reject the field and prints no warning.
It ignores `onFailure`.
The hook then fails open, as it did before this change.
The `timeout` field is older, so an older client still ends a slow hook.
The tool call then runs.
A fork that uses Claude Code older than 2.1.295 gets no fail-closed
protection from the settings file.
The dispatcher still blocks a crashed ticket-first or merge gate on any version,
because that code is in the shell script.

## Review agent detection needs `agent_type`

The reviewer lock finds a review agent by the `agent_type` field in the hook
input (me2resh/apexyard#1649, AgDR-0145 amendment).
Claude Code sets this field on every tool call that a sub-agent makes.
A call from the main thread has no `agent_type` and no `agent_id`.

You need a Claude Code build that sends `agent_type` in hook input.
We verified this on Claude Code 2.1.296 (`claude --version`).
We did not test older builds, so we state no earliest version.

On a build that sends neither field, a review agent looks like the main thread.
The lock then does not block it.
The merge gates do not depend on this field and stay in force.
A hook cannot read the Claude Code version cheaply: the hook input has no
version field, and `CLAUDE_CODE_EXECPATH` can name the parent process.
So the framework gives no version warning at session start.

The `/code-review`, `/security-review` and `/design-review` skills spawn the
reviewer with its own agent type: `code-reviewer`, `security-reviewer` or
`solution-architect`. Do not spawn a review with `general-purpose`.

### Add your own review agent types

Set `review_markers.extra_review_agents` in `.claude/project-config.json` to an array of exact type names.
Do not use patterns.
The config can only add types.
You cannot remove built-in types.
A malformed or missing value leaves the built-in list unchanged.
The helper skips entries with disallowed characters.
The first character must be a letter or digit.
Other characters can be letters, digits, `.`, `_`, `:`, or `-`.
The fallback knows only built-in types when the library is missing.

```json
{
  "review_markers": {
    "extra_review_agents": ["acme-reviewer", "plugin:code-reviewer"]
  }
}
```

**Warning:** A name shared with a build agent locks that build agent during an active review.
`limit-reviewer-writes.sh` also limits the Edit, Write and MultiEdit tools of a listed type at all times, with no active review. That type may write only under `.claude/session/reviews/bodies/` (AgDR-0266).

## Permission rules and hooks

The hooks read command text. They catch honest mistakes, but they are not a security boundary (AgDR-0267).

The tracked `.claude/settings.json` has these deny rules:

| Rule | Effect |
|------|--------|
| `Read(//**/.env)` | The Read tool cannot read a `.env` file in any folder. |
| `Read(//**/.env.*)` | The Read tool cannot read `.env.local`, `.env.production` and similar files in any folder. This also covers `.env.example`. |
| `Bash(gh auth token)` | Block the bare token command. |
| `Bash(gh auth token:*)` | Block the token command with arguments. |
| `Bash(printenv)` | Block the bare environment print command. |
| `Bash(printenv:*)` | Block the environment print command with arguments. |
| `Bash(env)` | Block bare `env`. Permit `env FOO=bar cmd`. |
| `Read(//**/*.private-key.pem)` | Block reads of the generic private key file pattern. |
| `Read(//**/.config/apexyard/*.pem)` | Block reads of `.pem` files in `~/.config/apexyard`. |
| `Read(//**/.mcp.json)` | Block reads of MCP config files that can contain client tokens. |

The default `review_identity.private_key_path` is empty.
The reviewer guide uses `$HOME/.config/apexyard/reviewer.pem`.

With the Claude Code sandbox on, Read deny rules also join the sandbox read-deny list.
On macOS, a sandboxed Bash command then cannot read a key that these rules cover.
So a sandboxed review step on macOS cannot sign the reviewer GitHub App token.
Keep the key outside the covered paths, or run the review step outside the sandbox.
On Linux and WSL2, the sandbox can ignore glob paths such as `**/*.pem` in that list.
There, do not rely on these rules to stop a sandboxed command from reading a key.
The repository has no configured MCP file or documented user-level token config path.
The MCP rule uses only the generic `.mcp.json` pattern.
It does not cover `~/.claude.json`, where Claude Code keeps user-level MCP config.

Use `bin/apexyard-gh-as <gh-user> <subcommand> [args...]` for one command as a named GitHub user.
The subcommand must be one of `api`, `issue`, `label`, `pr`, `release`, `repo`, `run` or `workflow`.
The wrapper refuses gh global flags before the subcommand.
The wrapper reads the token inside the script.
It sets `GH_TOKEN` for one `gh` process.
It refuses any argument that is `auth`, `-t`, `--show-token`, `--jq` or `-q`, because gh can print the token for them.
So `gh api -t` (the template flag) and `--jq` filters do not work through the wrapper.
It sets the gh pager to `cat` and the gh browser and editor to no-ops.
It removes `PAGER`, `BROWSER`, `EDITOR`, `VISUAL` and `GH_FORCE_TTY` before it runs gh.
It exits 2 when the user has no login.
The allowlist refuses gh extensions and aliases.

The wrapper stops accidental prints of the token.
It does not stop a caller who wants the token.
The token is in the gh process environment, so a determined caller can still reach it.
It supports `gh` commands only.
The repository has no existing `gh` credential helper pattern for `git push`.

Run `bash bin/secrets-selftest.sh` for the 13 Nov bypass self-test.
It checks each deny rule, secret scan output, and the wrapper with a fake `gh`.
It prints one PASS or FAIL line per check.
Any failed check causes exit 1.
The script prints a note that the premium Cockpit owns its run environment check.

Deny rules match command text.
A run can still read a file through another command.
Known gaps include shell built-ins that list exported variables and `env` with an option and no command.
They also include `gh` called by its absolute path, and the `gh` credential store itself.
These rules catch honest mistakes.
They are not a security boundary.
They do not provide complete protection.

A rule that starts with `//` matches from the filesystem root. A rule that starts with `**/` matches only under the folder the session runs in. It would miss the workspace clones and a split-portfolio sibling repo.

What the rules cover:

- The Read tool, in every folder.
- Shell commands too, but only when the Claude Code Bash sandbox is on. The sandbox adds the deny rules to its own list.
- Only sessions that load this settings file. A session started in a workspace clone loads that clone's settings, not these.

Review markers have no permission rule. The approval skills and the reviewer write markers with shell helpers. With the sandbox on, an `Edit(...)` deny rule on the markers would block those helpers too. The hooks still protect the markers.

`/permissions` shows the rules that a session loaded.

See [Secrets and the agent](secrets-and-the-agent.md) for live controls and their limits.

## Operator escape hatch

If a gate blocks all work, for example after a bad hook edit, start Claude
Code with hooks off:

```bash
claude --settings '{"disableAllHooks": true}'
```

`disableAllHooks` turns off all hooks for the session.
Claude Code documents that the same setting also turns off a custom status
line and a custom `@` file suggestion command.
The flag applies to that launch only. The launch writes nothing to a settings file.

Rules for the escape hatch:

- Use it to repair the hooks, then restart without it.
- With hooks off, no ApexYard gate runs.
  That includes the merge gates and ticket-first.
  Do not merge or push in that session.
- There is no environment variable for it. A new variable would be a new way
  for an agent to turn off the gates. The launch flag needs the operator
  to start the session.
- Do not set `disableAllHooks` to `true` in a tracked settings file.

`bin/check-escape-hatch.sh` tests the hatch against the real CLI.
It starts Claude Code twice in the repository with a fake API key.
The first run must log a hook run, which proves hooks are on by default.
The second run uses the override and must log no hook run.
The `claude plugin validate` workflow runs it with the pinned version.

## Plugin marketplace validation

The workflow `.github/workflows/claude-plugin-validate.yml` installs a pinned
Claude Code version and runs:

```bash
claude plugin validate --strict .claude-plugin/marketplace.json
```

`--strict` treats a warning as an error.
A marketplace without a `description` fails this check.
The workflow also validates each plugin that the marketplace lists with a local path.
A plugin from a GitHub source gets its validation in its own repository, not in this workflow.
To change the pinned version, edit `CLAUDE_CODE_VERSION` in the workflow.
