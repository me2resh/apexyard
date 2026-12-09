---
name: fan-out
description: Spawn N parallel Agent calls in one message (per-task agent type, worktree isolation, background mode).
disable-model-invocation: false
argument-hint: "<task1, task2, ...> | <path/to/tasks.md> | --from-tickets <ref1,ref2,...>"
effort: medium
---

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

# /fan-out: Parallel Agent Fan-Out

Spawns multiple specialised agents in parallel, each on its own task, optionally in its own git worktree, so independent work items progress concurrently instead of being silently serialised behind a single agent's session.

This skill is the **happy path** for parallel execution. The companion rule [`.claude/rules/parallel-work.md`](../../rules/parallel-work.md) defines **when** to *offer* fan-out proactively. Read both before invoking.

## When to use

The trigger heuristic is in [`parallel-work.md`](../../rules/parallel-work.md). The short version: use `/fan-out` when the user's request decomposes into ≥ 2 work items that are file-independent, context-independent, and individually substantial.

Do NOT use when:

- Tasks share file write targets (worktree merge-back will conflict)
- One task's output is another's input (sequential dependency)
- The work is a single indivisible task
- The decision itself is the work (architecture / AgDR-class): that needs cross-task reasoning, not concurrency

## Process

Use `AskUserQuestion` for every operator option menu in this skill. Follow `.claude/rules/reporting-style.md § Operator choices`.
Preserve multiple selections where the menu permits them. Split menus with more than four options into sequential wizard questions.
Keep single yes/no and ticket confirmation prompts as written.
The prose menus below are fallbacks only when the harness lacks `AskUserQuestion`.

### 1. Gather tasks

Accept tasks from any of these forms:

- `$ARGUMENTS` as a comma-separated list: `"audit hooks dir, audit skills dir, audit rules dir"`
- A markdown file path: `/fan-out tasks.md`, one task per line, blank lines and `#` comments ignored
- `--from-tickets <list>`: `/fan-out --from-tickets apexyard#109,apexyard#110,apexyard#111`, fetch each issue title + body via `gh issue view` and use them as task descriptions
- Interactive entry: if `$ARGUMENTS` is empty, prompt: *"Paste your tasks, one per line. Blank line to finish."*

Trim whitespace, drop empties. If the result is fewer than 2 tasks, stop: fan-out is overkill for one item.

### 2. Per-task questions: ASK ONCE per task

For each task, infer the answer from the description first, then ask only when ambiguous.

**Agent type**: default a fresh, role-appropriate spawn with a written brief (see `.claude/rules/agent-role-selection.md`). Use `AskUserQuestion` when inference cannot resolve the type.
Split the list across wizard questions. Use the options below only without the tool:

| Agent | Use for |
|-------|---------|
| `backend-engineer` | Backend / domain / APIs / schema |
| `frontend-engineer` | UI components, design-system, accessibility |
| `platform-engineer` | CI/CD, hooks, IaC, developer tooling |
| `Explore` | Read-only research, codebase questions, audits |
| `code-reviewer` | Reviewing an existing PR (read-only) |
| `security-reviewer` | Security audit of a PR (read-only) |
| `Plan` | Plan-mode: produces a plan, no edits |
| Custom | Any subagent in `.claude/agents/` |

If a task obviously needs editing (verbs like *implement*, *add*, *fix*, *refactor*, *migrate*, *write*), reject any read-only agent type and suggest a role-appropriate editing agent (for example `backend-engineer`, `frontend-engineer`, or `platform-engineer`).

**Spawn mode**: default a fresh spawn with a written brief. Fork the parent only when the facts the agent needs are not yet in a file.

**Isolation** - fan-out writers always use a `worktree`, regardless of the ops-fork setting `build.isolation`.
Step 7 creates each writer worktree from the task's source tree.
A managed-project task never gets a worktree of the ops fork.
Use `shared` only when all agents are read-only research.
Infer from the task verb.
Ask only when ambiguous.

`branch` mode applies only to a foreground build spawn when no other writer is active on that checkout.
A background build spawn always uses a worktree, regardless of `build.isolation`.
Any build spawn while another writer is active on that checkout uses a worktree, regardless of `build.isolation`.
Parallel means overlapping writers, including a build agent still working from an earlier spawn.
The orchestrator decides the mode at spawn time and tells the agent which mode to use.
`/fan-out` never follows `branch` mode for writers.
See `.claude/rules/isolated-builds.md` and AgDR-0210.

**Mode**: default `foreground` (≤ 2-minute estimated runtime); `background` if estimated > 2 minutes. Estimate from task scope (single-file edit ≈ short; cross-cutting refactor ≈ long; full audit ≈ long). Ask only when ambiguous.

### 3. Review queue check (#1995)

Before spawning any build agent, run `review_queue_check` from `_lib-review-queue.sh` against the ops root. When `review_queue.mode` is `refuse` and the queue is at or above `review_queue.limit` (default 4), stop the fan-out and tell the user to run `/approve-merge` first. When mode is `warn` (default), print the warning and continue. Unknown tracker never stops the fan-out.

### 4. Active-ticket safety check

Do this for every task that involves code edits, not pure research. Find the working tree the task belongs to, and verify that the tree has a ticket marker:

- A task on a managed project uses its clone as its **source tree**: `<ops_root>/workspace/<name>/`, or the `workspace:` path of its registry entry.
- A task on the ops fork uses `<ops_root>` as its source tree.
- The marker lives in the source tree's git dir (AgDR-0222). During the move, an old-layout marker under `.claude/session/` also counts. Check both with `active_ticket_lookup <source-tree>` from `.claude/hooks/_lib-active-ticket.sh`. With `--from-tickets`, the task's own ticket is used instead.

If a source tree has no marker, **refuse the entire fan-out** and tell the user:

```
Cannot fan out: task "<task>" needs an active ticket in <source tree>. Run, from that tree:
  /start-ticket <ref>
…then re-run /fan-out.
```

The `require-active-ticket.sh` hook would block edits anyway. Failing fast at fan-out time is kinder UX than letting 3 of 5 agents start, then 2 fail mid-run.

### 5. File-collision guard

Heuristically detect tasks that target the same file paths. Compare file paths mentioned in each task description (literal paths, glob patterns, or implied file scope).

If two or more tasks share write targets, **refuse parallel** and recommend serial:

```
Cannot fan out: these tasks share write targets:
  - Task 2: edits .claude/hooks/pre-push-gate.sh
  - Task 4: edits .claude/hooks/pre-push-gate.sh

Run them serially, or split task boundaries so each owns distinct files.
```

The alternative is `git` worktree merge conflicts on merge-back, recoverable but always painful.

### 6. Show the plan and confirm

Print a table:

```
| # | Task | Agent | Isolation | Mode |
|---|------|-------|-----------|------|
| 1 | …    | backend-engineer | worktree | foreground |
| 2 | …    | Explore | shared | foreground |
…
```

Wait for the user's `yes` / `confirm` / `go` before spawning. Edits to the plan in this step are fine: re-print the table and re-ask.

### 7. Prepare the writer worktrees, then spawn

For every task with `isolation: worktree`, create the worktree and its marker **before** the spawn, with the helper `.claude/skills/fan-out/prepare-worktree.sh`:

```bash
.claude/skills/fan-out/prepare-worktree.sh "<source-tree>" "<ops_root>/.claude/worktrees/<type>-<ticket>-<slug>" "<branch>"
```

- The ticket gates check source writes under `<ops_root>/.claude/worktrees/` (AgDR-0219). A writer there needs the markers that the helper writes.
- The helper runs `git -C <source-tree> worktree add <path> -b <branch>`. A managed-project task therefore gets a worktree of its own clone, not of the ops fork.
- The helper writes `apexyard-ticket` into the git dir of the new worktree, with the ticket of the source tree. The ticket's repo must belong to that clone's registry entry. Otherwise only the old-layout marker is written. It also writes the old-layout per-worktree marker, so the hooks from before the move see the ticket. When the new worktree fails validation, it writes only the old marker and prints a note. Pass the ticket fields as extra arguments to give a task its own ticket (`--from-tickets`).
- The helper also records the worktree's owner and lease in the worktree's git dir (AgDR-0284).
- Preparation can succeed with the "has no owner record" note, and the orchestrator then spawns the task as usual.
- Keep the orchestrating session identity for release in step 10.
- The default lease lasts one hour, and expiry never permits takeover, so long tasks need no renewal step.
- The helper never uses `--force`. If it writes no marker at all, it removes the worktree and branch it created. Stop the whole fan-out and report its message.
- Do not pass `isolation: worktree` to the `Agent` call for these tasks. The worktree exists already. Tell the agent to work only under the worktree path and to run `git` and every edit there.
- If the spawn itself fails, remove each worktree this step created with `git -C <source-tree> worktree remove <path>` (no `--force`).

### 8. Spawn - ALL CALLS IN A SINGLE ASSISTANT MESSAGE

This is the only step where parallelism actually happens. Emit a SINGLE assistant message containing N `Agent` tool calls (one per task). Looping `Agent` invocations across multiple messages serialises them: the second agent will not start until the first returns.

```
Spawning 4 agents in parallel…
[Agent call 1]
[Agent call 2]
[Agent call 3]
[Agent call 4]
```

Each agent's prompt must be **self-contained**: sub-agents do not inherit the parent's conversation context. Include in each prompt:

- The task description verbatim
- Any reference paths the agent needs to read
- The expected output format (what to return to the parent)
- The command note in `.claude/rules/agent-role-selection.md` § "Command text in briefs"
- For build tasks: use [the build-agent format](../../../docs/skills/build-agent-hand-back.md), including `## Decisions made for you`
- The isolation mode selected by the orchestrator at spawn time
- Constraints inherited from the parent (e.g. "don't push", "use specific git add")
- For a writer: include the worktree path and branch from step 7. Instruct the writer to edit only under that path.
- Base check instructions for each builder:
  Read `<tree git dir>/apexyard-progress.md` before you report a check failure as your own.
  Compare the check name with the recorded base result and base SHA.
  Report missing evidence as unknown.
  Run the full project check command before you push.
  Do not run only the new tests.

For each build agent, include the ticket acceptance criteria and this done condition:
PR open, CI green at the head SHA, progress note current.
A build agent cannot run Rex. The orchestrator runs Rex after CI is green at that head.
Set a limit of 20 turns. At that limit, stop and report the blocker with evidence.
Build agents hand results to the orchestrator for independent review.
See [Resume ticket work](../../../docs/progress-notes.md) for the note update procedure.

For tasks with `isolation: worktree`, put the prepared worktree path in the prompt.
Leave `isolation` unset because step 7 created the worktree.
For long-running tasks with `mode: background`, pass `run_in_background: true`.

### 9. Collect results

Foreground tasks return inline: wait for all of them. Background tasks return asynchronously: note their IDs and tell the user how to check on them later.

For each returned result, capture:

- Task ID
- Status (success / failure / partial)
- Branch name for every writer
- Summary of what the agent did
- Any follow-ups the agent flagged

For build results, require the decision list and its reasons in every hand-back.
Copy these lists into `## Decisions made for you` in the PR body before requesting review.

### 10. Worktree merge-back

If any agents used `worktree` isolation, list the branches they created. Then offer to sequence the merge-back:

```
Worktree branches to merge:
  1. feature/#117-add-fan-out-skill        (agent 1)
  2. feature/#118-add-parallel-rule        (agent 2)
  3. fix/#120-bug-in-X                     (agent 3)

Merge back in order? [y/n/select]
```

For each branch in turn:

1. Switch to the branch (`git checkout`)
2. Rebase onto the latest base if needed
3. Optionally cherry-pick into the user's working branch
4. **Pause on conflict**: ask the user to resolve interactively. Do not auto-resolve.

Each project owns one merge-back attempt. If the user wants to skip a branch (e.g. open as its own PR instead), record that and continue.

After collecting results and resolving merge-back decisions, release each successful writer's owner record.
Run the helper once per eligible writer worktree prepared in step 7:

```bash
.claude/skills/fan-out/release-worktree-owner.sh "<absolute-worktree-path>"
```

Use absolute worktree paths.
Use the same orchestrating session identity that ran step 7.
Identity matching includes any recorded harness, PID, process-start time, and boot ID.
Do not release writers whose tasks failed, returned partial results, or still run.
An unresolved merge conflict also postpones release.

When a background writer later returns success, run the helper for that writer worktree.
Capture each helper output line.

Include all `refused` lines in the step 11 report.
The helper exits zero for `released`, `already released`, and `no owner record`.
It exits one for `refused` and reports the owner library's current status.
Malformed records report `unknown` through the owner library.

A released worktree remains on disk. `/approve-merge` offers to remove the worktree when its branch merges as a PR head branch. Otherwise the user removes it.

### 11. Final report

```
Fan-out complete (N tasks, M succeeded, K background still running).

| # | Task | Status | Branch | Follow-ups |
|---|------|--------|--------|------------|
| 1 | …    | done   | …      | …          |
…

Background tasks running: <ids>. They'll surface results when done.

Owner release refusals: <each refused line, or none>.

Owners kept active: <path and reason, or none>.
```

## Rules

1. **All `Agent` tool calls for a single fan-out MUST be in the SAME assistant message.** Multi-message loops do not get concurrency. They serialise. This is the most important rule in this skill.
2. **Give every writer its own worktree, created from its source tree by `prepare-worktree.sh`.** This prevents file-level races between agents that share one working directory. It also gives each writer its own ticket marker. This overrides `build.isolation`: even when the ops fork sets `"build": {"isolation": "branch"}`, fan-out writers still get worktrees.
3. **Refuse fan-out when tasks share file write targets.** Serialise instead: the merge-back conflict cost outweighs any concurrency win.
4. **Refuse fan-out when tasks have sequential dependencies.** If task B reads task A's output, they cannot run in parallel.
5. **Cap at 5 concurrent agents per invocation.** If the user wants more, ask them to split into batches. Beyond 5, returns diminish (review fatigue, merge-back queue) and risk grows (rate limits, context dilution).
6. **Each agent's prompt must be self-contained**: sub-agents do not see the parent conversation. Include task description, reference paths, expected output format, and any inherited constraints inline.
7. **Background mode only for >2-minute estimated work.** For short tasks, foreground is faster end-to-end (no async overhead).
8. **Refuse a read-only agent type for an editing task. Default to a fresh role-appropriate spawn with a written brief.** `Explore`, `code-reviewer`, `security-reviewer`, and `Plan` cannot write. If the task verb says "implement" / "fix" / "add" / "refactor", suggest a role-appropriate editing agent (for example `backend-engineer`, `frontend-engineer`, or `platform-engineer`). Fork the parent only when the facts the agent needs are not yet in a file.
9. **Active-ticket check happens at step 4, before step 8.** Failing at plan-time is kinder than failing mid-spawn.
10. **Pause on merge-back conflict: never auto-resolve.** The user owns the merge.

---

*Part of [ApexYard](https://github.com/me2resh/apexyard), multi-project SDLC framework for Claude Code · MIT.*
