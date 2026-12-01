# ApexYard rules for Antigravity CLI (agy)

This file supplements `AGENTS.md` for `agy` sessions in this fork.
Read `docs/harnesses/agy.md` for the full adapter tool policy and limits.

## Independent reviews under agy

`agy` subagents inherit `.agents/hooks.json`.
Use `define_subagent` and `invoke_subagent` to run independent reviewers (`/code-review`, `/security-review`, `/design-review`).
Never self-review in the author context.

Follow these steps for every review skill under `agy`:

1. Read your `Conversation ID` from `<user_information>`.
2. Start the step-0 marker shell command with these two lines:

   ```bash
   unset CLAUDE_CODE_SESSION_ID
   export APEXYARD_SESSION_ID=<Conversation ID>
   ```

   Clearing `CLAUDE_CODE_SESSION_ID` avoids inheriting a parent Claude Code session id.
   Setting `APEXYARD_SESSION_ID` keys the active-reviewer marker to your `agy` session.
3. Read `.claude/agents/<name>.md` and register the reviewer with `define_subagent`:
   - `Name`: exact slug (`code-reviewer` for Rex, `security-reviewer` for Hakim, or `solution-architect` for Tariq).
   - `SystemPrompt`: the verbatim content of `.claude/agents/<name>.md` (with or without its leading YAML frontmatter). Do not summarize or edit it. `agy-hook.sh` denies any mismatch.
   - `EnableWriteTools`: `true` (required so the reviewer can run `gh`, post the review, and write to `.claude/session/reviews/bodies/`).
   - `EnableMCPTools`: `false`.
   - `EnableSubagentTools`: `false`.
4. Spawn the reviewer with `invoke_subagent` in the same conversation as step 3.
   A reviewer from a saved or file-based agy agent definition gets `deny`, because `agy-hook.sh` cannot check its prompt.
   Use these arguments:
   - `TypeName`: the exact slug from step 3.
   - `Role`: `"Code Reviewer"`, `"Security Reviewer"`, or `"Solution Architect"`.
   - `Workspace`: `"inherit"`.
   - Never pass a literal approval marker path in `Prompt`.
5. Wait for the reviewer's `send_message` report.
6. Clear the active-reviewer marker using the same `unset CLAUDE_CODE_SESSION_ID` and `export APEXYARD_SESSION_ID=<Conversation ID>` lines.

## Subagent safety boundaries

- Always pass `Workspace: "inherit"` on `invoke_subagent`. The adapter denies `branch` and `share` workspaces because they omit `.agents/hooks.json`.
- Always pass `EnableMCPTools: false` and `EnableSubagentTools: false` on `define_subagent`.
- Start subagents only from the main session. The adapter denies nested spawns: any subagent gets `deny` on `define_subagent`, `invoke_subagent`, and `manage_subagents` with an `Action` other than `list`.
- Review-class subagents (`code-reviewer`, `security-reviewer`, `solution-architect`) are read-only in the repository.
  `limit-reviewer-writes.sh` restricts their file writes to `.claude/session/reviews/bodies/`.
  `block-reviewer-repo-mutation.sh` blocks mutating `git` commands.
  `block-reviewer-ci-wait.sh` blocks CI polling.
  Review-class subagents may call `send_message` only to their parent conversation.
  The adapter blocks review-class subagents from calling `define_subagent`, `invoke_subagent`, `manage_subagents`, or `agy-hook.sh PostToolUse`.
