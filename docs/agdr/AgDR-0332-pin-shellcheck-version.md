---
id: AgDR-0332
timestamp: 2026-12-03T05:40:00Z
agent: hadi
model: claude-opus-5-5
session: orchestrator
trigger: user-prompt
status: executed
category: patterns
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Pin the ShellCheck binary version in CI

> In the context of the ShellCheck workflow, facing a new ShellCheck release that failed every PR on 3 Dec 2026, I decided to pin the ShellCheck binary to v0.11.0 through the action's `version` input to achieve a CI result that changes only when the code changes, accepting that CI misses the new 0.12.0 checks until a follow-up PR fixes the new warnings (7 in the ticket, 12 in the full scan) and moves the pin.

## Context

- `.github/workflows/shellcheck.yml` pins the action by commit SHA (`ludeeus/action-shellcheck` 2.0.0), but not the ShellCheck binary. With no `version` input, the action downloads the latest stable release.
- On 3 Dec 2026 the latest release moved from 0.11.0 to 0.12.0. It reports new warnings (7 in the ticket, 12 in the full scan) (SC2336, SC2337, SC2115, SC2209) in hook files that no open PR changes.
- Every PR then failed the "shellcheck .claude/hooks" job, including me2resh/apexyard#2205, which changes none of those files.
- The owner chose the pin on 3 Dec 2026 (ticket me2resh/apexyard#2206).

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Pin `version: v0.11.0` now, fix the warnings later, then move the pin | Unblocks every PR at once. CI changes only when a person changes the pin | CI misses the 0.12.0 checks until the follow-up |
| Fix the 7 warnings and keep the latest release | Uses the newest checks at once | Slower. The next ShellCheck release can break every PR again |
| Lower the severity to `error` | One-line change | Hides real warnings in the hooks. Weakens the gate |

## Decision

Chosen: **pin `version: v0.11.0`**, because a lint tool must not change under open PRs. A version bump is a deliberate change with its own PR, like the action SHA pins and the markdownlint-cli2 pin (#2203).

## Consequences

- The ShellCheck job runs v0.11.0 until a PR moves the pin.
- Step 2 of #2206 fixes the warnings and moves the pin to v0.12.0. Step 2 is done: the pin is v0.12.0 and the job reports 0 warnings.
- Dependabot does not track the binary version. A person moves the pin.
