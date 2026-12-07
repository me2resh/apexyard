---
name: update
description: Sync framework files on a sync branch. Run each required migration.
argument-hint: "[--to <tag>] [--plan] [--dry-run] [--git-merge] [--from-version <tag>] [--skip-migrations] [--skip-adapter-sync]"
allowed-tools: Bash, Read
---

# Update the ops repository

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

Run the shared update script from the ops repository root.
Pass each supplied argument without a change.

```bash
bash .claude/skills/update/scripts/update.sh "$@"
```

The script owns the update steps and operator prompts.
Do not run the file engine or migration scripts separately during this skill.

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
| `--yes` | Accept each prompt default. This option does not approve security edits. |
| `--confirm-security` | Apply only after the operator explicitly approves the displayed security edits. |

## Process

1. Check the upstream remote, clean tree, and default branch.
2. Fetch the remotes and resolve the target.
3. Show the file plan and commit preview.
4. Ask the operator to continue.
5. Create a sync branch and apply the file plan or history merge.
6. Offer config cleanup and the legacy split-portfolio migration.
7. Run the migration chain in order.
8. Check topology drift against each project version. Offer updates with a separate choice for each file.
9. Run the existing adapter reconciliation and origin-proof steps.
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
