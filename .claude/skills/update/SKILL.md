---
name: update
description: Update framework files by owner class on a sync branch. Use --git-merge for the history merge. Run each required migration.
argument-hint: "[--to <tag>] [--plan] [--dry-run] [--git-merge] [--from-version <tag>] [--skip-migrations] [--skip-adapter-sync]"
allowed-tools: Bash, Read, Write, Edit, AskUserQuestion
---

# Update the ops repository

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

The per-file update is the default.
It preserves adopter-owned files and needs no shared history.
Use --git-merge only when the per-file update cannot meet the requirement.

Run the shared update script from the ops repository root.
Pass each supplied argument without a change.

```bash
bash .claude/skills/update/scripts/update.sh "$@"
```

The script owns the update steps.
The agent owns operator questions.
Do not run the file engine or migration scripts separately during this skill.

In a local copy (`install.layout: local-copy`), run `apexyard update`.
It reads the portfolio pin. Use `--to vX.Y.Z` or `--latest` to select a
release and write the pin for review in the portfolio repo. It keeps local
edits and per-machine files. It refuses a remote in the local copy.
Start a new agent session after it finishes.

## Usage

Use `/update` for the stable path.
Use `/update --to vX.Y.Z-rc.N` for a candidate.
Use `/update --from-dev` for unreleased work.

## Target

A plain `/update` uses the stable path.
It never selects a candidate tag.
Use `/update --to vX.Y.Z-rc.N` to select a candidate.
Only the `-rc.N` suffix is valid.
The channel setting is outside this slice.

The hidden `--from-dev` option selects unreleased work.
It skips migrations and leaves the anchor unchanged.

## Options

| Option | Effect |
|--------|--------|
| `--from-dev` | Select unreleased work. Skip migrations and keep the anchor. |
| `--plan` | Print the file plan. Change no tracked file or branch. |
| `--dry-run` | Print commits and the migration chain. Apply no file or migration. |
| `--check` | List changes by owner class. Apply no file or migration. |
| `--git-merge` | Use the history merge instead of the file engine. |
| `--rebase` | Use rebase on the history path. |
| `--from-version <tag>` | Override the current version anchor. |
| `--skip-migrations` | Skip the scripts and print replay commands. Advance the anchor. |
| `--skip-adapter-sync` | Skip the existing adapter reconciliation steps. |
| `--yes` | Accept defaults for a human terminal or CI. Never use this flag in the agent path. |
| `--confirm-security` | Apply only after the operator explicitly approves the displayed security edits. |

## Agent decision protocol

Never supply `--yes` in the agent path.
Run the script without a terminal.
On exit 20, read the context and the single `DECISION <id> <options> <default>` line.
Use `AskUserQuestion` for every operator option menu.
Put the recommended option first.
Preserve multiple selections where the menu permits them.
Split menus with more than four options into sequential wizard questions.
Keep single yes/no and ticket confirmation prompts as written.
Use prose menus only when the harness lacks `AskUserQuestion`.

Ask only the pending decision.
Retain previous explicit answers when you repeat the command.
Before the sync branch exists, repeat the original command with the answer flag.
After the script reports saved update state, use `--continue` with the answer flag.
The state file is `apexyard-update-state` in the worktree's git directory.
The script prints its path when it starts the sync.
Do not fetch or start another sync during continuation.

| Decision ID | Explicit flag | AskUserQuestion wording and choices |
|-------------|---------------|-------------------------------------|
| `proceed` | `--proceed` or `--proceed=no` | New release: "Proceed with merge?" Yes (recommended), No. Equal release: "Sync anyway?" No (recommended), Yes. |
| `history-merge` | `--history-merge=y` or `n` | "Use the history merge?" No (recommended), Yes. Show the file-plan error first. |
| `strategy` | `--strategy=merge` or `rebase` | "Sync strategy:" Merge (recommended), Rebase. Merge preserves local history. Rebase rewrites local SHAs. |
| `ticket` | `--ticket=NUMBER` or `none` | Reuse a recent open sync issue (recommended). Create a tracking issue. Continue without one. |
| `deprecated` | `--deprecated=n`, `y`, or `s` | "Remove the listed keys?" No, leave them alone (recommended). Yes, remove. Show keys and current values. |
| `deprecated-confirm` | `--decision deprecated-confirm=y` or `n` | "Remove these keys?" No (recommended), Yes. |
| `split-portfolio` | `--split-portfolio=Y`, `n`, or `dry-run` | "Migrate now?" Yes (recommended). No. Dry-run: show commands, do not execute. |
| `onboarding-copy` | `--onboarding-copy=Y` or `n` | "Copy onboarding.yaml to sibling private repo?" Yes (recommended), No. |
| `workspace-move` | `--workspace-move=yes` or `no` | "Move workspace/?" Yes (recommended), No. Show `du -sh workspace` first. |
| `base-version` | `--base-version=TAG`, `skip`, or `abort` | "Which release was this fork last aligned with?" Second-newest release (recommended). Other releases. Skip migrations. Abort sync. |
| `migration:PAIR` | `--migration PAIR=run`, `skip`, `show`, or `skip-all` | "Step N/M - PAIR" Apply (recommended). Skip this step. Show-diff. Skip-all remaining steps. |
| `migration-confirm:PAIR` | `--decision migration-confirm:PAIR=run` or `skip` | "Apply?" Yes (recommended), No. |
| `topology:PROJECT` | `--topology PROJECT=n`, `y`, or `dry-run` | "Re-instantiate now?" No (recommended). Yes. Dry-run. |
| `topology-file:PROJECT/PATH` | `--topology-file PROJECT/PATH=n`, `y`, `d`, or `s` | Keep project copy (recommended). Copy framework version. Show diff. Skip project. |
| `topology-confirm:PROJECT/PATH` | `--decision topology-confirm:PROJECT/PATH=n`, `y`, or `s` | Keep project copy (recommended). Copy framework version. Skip project. |

`--decision ID=VALUE` also accepts any listed decision ID.
`--yes` never answers `workspace-move`.
Require `--workspace-move=yes` before moving workspace entries.
`--confirm-security` requires separate operator approval of the displayed gate edits.
Exit 3 requests that approval.
Ask whether to stop or continue with the displayed gate edits.
Recommend stop first.
Repeat the original command with `--confirm-security` only after approval.
Exit 1 reports a conflict or operational failure.
Exit 2 reports invalid input or a safety stop.

## History conflicts

Show each conflicted file and summarize the local and upstream changes.
Use `AskUserQuestion` for each file.
Recommend "Open in editor" first.
Offer "Keep mine" and "Accept upstream" as the other choices.
Pause for editor resolution when selected.
Apply only the selected resolution.
Stage each resolved file by name.
Commit the merge with `git commit --no-edit`.
For rebase, use `git rebase --continue` until the rebase finishes.
Then run `bash .claude/skills/update/scripts/update.sh --continue`.
Continuation runs config offers, migrations, anchor, topology, adapters, and origin proof.
The script retains the bootstrap marker during a history conflict.

If the operator cancels, abort the merge or rebase.
Return to the original default branch.
Delete only the sync branch after the operator confirms cancellation.
Remove the saved update state and bootstrap marker after cancellation.

## Operator guidance

Read [operator guidance](operator-guidance.md) for preflight, reports, and recovery rules.

## Process

1. Check the upstream remote, clean tree, and default branch.
2. Fetch the remotes and resolve the target.
3. Show the file plan and commit preview.
4. Ask the operator to continue.
5. Create a sync branch and apply the file plan or history merge.
6. Offer config cleanup and the legacy split-portfolio migration.
7. Run the migration chain in order.
8. Check topology drift against each project version. Offer updates with a separate choice for each file.
9. Run the existing adapter reconciliation and origin-proof steps. Relay each adapter line that starts with `KEPT:`, `YOURS:`, `LEFT IN PLACE:` or `WARNING:`. These lines name files of the operator.
10. Print the branch for review. Push nothing.

A file conflict stops the update before the engine writes files.
A local security edit requires separate approval.
The engine preserves adopter-owned files.
The operator owns migration commits and the sync review.
Resolve a history conflict on the sync branch before you continue.

## Candidate migration state

The update records successful migration script hashes in `.claude/migration-state.tsv`.
Commit this adopter-owned file with the version anchor.
A candidate update repeats a changed script and skips an unchanged script.
A failed or skipped script receives no completion entry.
AgDR-0340 defines the state format and the compatibility rule for candidates without state.

## Local release smoke

The release smoke calls the same script with local references.
`--repo`, `--offline`, and `--target-ref` select its fixture and commit.
These options use the same file, settings, hook, and migration steps.
The smoke does not create a remote repository.

## Related

- [Update chain design](../../../docs/agdr/AgDR-0032-update-chain-migrations.md).
- [Candidate design](../../../docs/agdr/AgDR-0340-release-candidates.md).
- [Migration contract](../../migrations/README.md).
