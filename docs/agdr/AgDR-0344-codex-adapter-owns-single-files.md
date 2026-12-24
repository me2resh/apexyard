---
id: AgDR-0344
timestamp: 2026-12-24T12:00:00Z
agent: platform-engineer
model: claude-sonnet-5-6
session: gh-2324
trigger: user-prompt
status: executed
category: integrations
---

# The Codex adapter owns single files, not folders

> In the context of the generated Codex adapter, facing the loss of a person's files on each update, I decided to record each generated file with a hash in the adapter manifest to achieve a sync that touches only its own files, accepting a longer script and a slower first update.

## Context

`bin/sync-codex-adapter.sh` removed whole folders and then copied the generated files.
A person can add own skills, agents, rules and hooks to those folders.
Git cannot restore an untracked file.
Each present installation has an adapter with no file list.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| A list of generated files with a hash for each | Finds retired files and edited files | Older adapters have no list |
| A marker line in each generated file | No list | Changes the generated content. A symlink cannot hold a marker |
| A backup of each folder before the sync | Small change | Own files leave their place. Copies accumulate on each update |

## Decision

Chosen: **a list with hashes**, because it meets each acceptance criterion and keeps the generated content the same.

- The list is the `files` object in `.codex/apexyard-adapter.json`.
- The script removes or replaces a listed file only when its hash still matches.
- The script moves an edited file, or a colliding own file, to `.codex/apexyard-kept/<run>/`.
  The new name has no leading dot and ends in `.kept`, so Codex does not load it.
- The drift check ignores own files.

For an adapter with no list, the script generates the adapter from earlier framework revisions in git.
It uses the present generator on the older `.claude/` sources.
The revisions are the pre-update commit from `/update`, recent release tags and recent commits.
A target file that matches one of these outputs is a generated file.
Each other file stays.
The manifest names a kept generated path under `yours`, so the drift check does not fail for ever.

## Consequences

- A framework copy without git history cannot identify older files. They stay, and the output names them.
- A change in the generator logic between versions can make an older file unidentifiable. It then stays.
- A kept `.codex/hooks.json` can leave gates out of date. The script prints a warning on each run.
- The first update of an older adapter runs the generator several times. One measured upgrade from v6.1.0 took 12 seconds.
- The script does not remove `.codex/apexyard-kept/`. `--clean` removes it with the rest of `.codex/`.

## Artifacts

- me2resh/apexyard#2324
- `.claude/hooks/tests/test_codex_adapter_own_files.sh`
