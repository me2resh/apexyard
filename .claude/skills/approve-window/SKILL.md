---
name: approve-window
description: Open, end, or report a time-boxed human approval window for unattended merges. Human-only.
disable-model-invocation: true
argument-hint: "<owner/repo>[,<owner/repo>...] | end [<window-id>] | report [<window-id>]"
effort: low
---

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

# /approve-window: time-boxed approval for unattended merges

An approval window lets the merge gate accept qualifying PRs without a per-PR human approval.
The window covers named repos until a fixed UTC time, at most 12 hours away.
Design and conditions: `docs/agdr/AgDR-0341-approval-window.md`.

## The one rule you must not break

Only the owner's menu selection creates or ends a window.
Never write, copy, move, edit or delete a file in `.claude/session/approval-windows/`.
`record-menu-approval.sh` writes the record from the harness answer. A guard blocks every other writer.
Only the human can invoke this skill.

## Subcommands

Parse `$ARGUMENTS`:

- `<repos>`: open a window. The owner chooses the length in the menu.
- `end [<window-id>]`: end a window early.
- `report [<window-id>]`: list merged and held PRs.

Stop and ask when the subcommand is unclear.

## Open a window

1. Read the repo list. Use `owner/repo` values, comma-separated, 1 to 10 repos, no spaces.
2. Check each repo against `merge.approval_window.repos`:

   ```bash
   source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-read-config.sh"
   config_get '.merge.approval_window.repos[]?'
   ```

   Tell the owner about each repo that is not opted in. The gate holds every PR in that repo.
3. Do not choose, suggest a default for, or change the window length. The owner chooses it in the menu (owner decision, 9 Dec 2026).
4. Show the conditions in one short list:
   - Rex approved at the current HEAD, in the marker and in a posted review.
   - Hakim's posted review approves the current HEAD when the PR touches a security trigger path.
   - A pre-merge QA PASS is stamped at the current HEAD when the repo's `works_check` is required.
   - CI is green.
   - The branch is not behind its base.
   - The PR is not a release or sync PR.
   - The PR touches no excluded path (hooks, settings, rules, agents, skills, workflows, CI files, CLAUDE.md, AGENTS.md, .mcp.json, infrastructure, deploy, secrets).
   - The merge command pins the head SHA.
5. Ask one AskUserQuestion with this exact question text, on one line:

   ```text
   Approve merge window for <owner>/<repo>[,<owner>/<repo>...]?
   ```

   Use exactly four options: `1 h`, `4 h`, `8 h` and `12 h`.
   Tell the owner to use the free-text answer for a custom length (`90m`, `6h` or `until HH:MM` local time) or to decline with `Not yet`.
6. Report the hook result. The hook computes the absolute expiry and prints the window id and the expiry in UTC.
   The hook refuses zero, more than 12 hours, an `until` time that is already past, or an unparseable value. It writes nothing and prints the reason.

Do not put a length, a time or a PR number in the question. Do not ask again with a longer length when the owner did not ask for it.

## End a window

1. List active windows:

   ```bash
   bash .claude/skills/approve-window/scripts/report.sh
   ```

2. Pick the window id that the owner named. Ask when more than one window is active.
3. Ask one AskUserQuestion with this exact question text:

   ```text
   End merge window <window-id>?
   ```

   Use exactly two options: `End merge window` and `Keep it`.
4. After the hook ends the window, run the report for that id.

## Report

Run the read-only report:

```bash
bash .claude/skills/approve-window/scripts/report.sh [<window-id>]
```

The report shows each window, its status, merged PRs, and held PRs with the reason for each.
Run it when a window expires or ends.
The merge gate prints the report command when a merge attempt finds an ended window.

## During a window

The session merges a qualifying PR with its own literal command, for example `gh pr merge 42 --repo owner/repo --squash --match-head-commit <full head SHA>`.
Read the head SHA from the forge. Write it as a literal, not a shell variable.
The gate holds a command without the pin or with another SHA.
Do not use `--auto` or `--admin`. The gate holds those commands.
Do not use `tracker_pr_merge` or `glab`. The gate holds those commands too.
When every condition holds, merge without a question to the owner.
When the gate holds a PR, do not retry with another command shape. Report the reason, or fix the condition (for example, run `/code-review`, `/security-review` or the pre-merge QA at the new HEAD).
The gate writes an evidence line for each decision. Do not write evidence yourself.
