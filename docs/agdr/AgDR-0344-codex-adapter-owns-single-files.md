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

### Gate files

A gate file must not stay in force in an old or edited version.

| File | Rule |
|------|------|
| `.codex/hooks.json` | The generated file is always installed. The script moves an unidentified version to the kept folder. It ignores a `yours` entry for the file |
| `.codex/agents/*.toml` at a generated path, which includes the review agents | The same rule as `hooks.json` |
| `.codex/agents/*.toml` that the framework does not ship now | Removed when identified. Otherwise it stays, and the output says that Codex can still load it |
| `.codex/hooks/*` and `.codex/rules/*` | No present release generates them, and the generated `hooks.json` does not use them. They stay, and the output says so |
| `.codex/config.toml` | No release generates it. The script does not touch it |
| `.agents/skills/*` | Scenario 4 applies: an unidentified file stays, and the output names it |

### Older adapters

For an adapter with no list, the script runs itself on the `.claude/` sources of earlier framework revisions.

| Question | Answer |
|----------|--------|
| Where does the code come from | Only the present script runs. Git history supplies data, never code |
| Which history | Only the history of the framework copy, when that copy is the top of its own repository. The script ignores `GIT_DIR` and `GIT_WORK_TREE` |
| Folder | Sources and output are inside the temporary folder of the run |
| Environment | The inner run inherits the environment of the update |
| Writes | Only to temporary folders. The script removes its folder on exit |
| Failure | The script skips that revision without a message. A file that stays unidentified follows the rules above |
| Duration | No time limit. At most eight revisions, one generation each |

The present generator reproduces the skills and agents of v5.0.0, v5.6.0, v5.10.1, v6.0.0 and v6.1.0.
The `hooks.json` of v5 differs, so an update names it and keeps a copy.
Running older generators would remove that one line, but nothing can confine their code to a temporary folder.

The revisions are the pre-update commit from `/update`, recent release tags and recent commits.
A target file that matches one of these outputs is a generated file.
Each other file stays.
The manifest names a kept generated path under `yours`, so the drift check does not fail for ever.

## Consequences

- A framework copy without git history cannot identify older files. They stay, and the output names them.
- An unedited v5 `hooks.json` is replaced, named, and copied to the kept folder.
- A person who added a hook entry to `hooks.json` must add it again from the kept copy.
- A kept skill file can be out of date. The output names it on each run.
- Git ignores `.codex/apexyard-kept/` in the framework repository.
- The first update of an older adapter runs the generator several times. One measured upgrade from v6.1.0 took 12 seconds.
- The script does not remove `.codex/apexyard-kept/`. `--clean` removes it with the rest of `.codex/`.

## Artifacts

- me2resh/apexyard#2324
- `.claude/hooks/tests/test_codex_adapter_own_files.sh`
