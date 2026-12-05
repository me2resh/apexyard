---
id: AgDR-0326
timestamp: 2026-12-01T04:00:00Z
agent: hadi
model: claude-opus-5-5
session: n/a
trigger: user-prompt
status: executed
category: architecture
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Harness Map owns the repo maps that agents read

> In the context of agents that add duplicate code because they do not know what a repo already has, facing two possible writers of `AGENTS.md`, I decided that one skill, `/harness-map`, writes and refreshes every repo map with the existing handbook front matter, to achieve one current map per repo, accepting a change to how `/handover` treats an existing `AGENTS.md`.

## Context

- Ticket #2176 asks for a skill that writes a short map of a repo, keeps it current, and reports stale maps.
- `/handover` step 8.5 already writes `AGENTS.md` into a target repo through a PR (AgDR-0073). It skips the repo when `AGENTS.md` exists.
- AgDR-0273 already defines front matter for handbooks: `owner`, `verified_by`, `verified_on`, `stale_after`, `sources`, `version`, `status`. `bin/_lib-kb.sh` reads it.
- Rex findings already carry `rule-id: <repo-relative path without .md>` (code-reviewer agent).
- Every supported harness reads `AGENTS.md`. Only path-scoped rule files differ by harness.

## Options Considered

### Who writes `AGENTS.md`

| Option | Pros | Cons |
|--------|------|------|
| **`/harness-map` owns the writer, and `/handover` calls it** | One writer. One overwrite rule. `/scaffold` can call it later. | `/handover` step 8.5 changes. |
| A shared library with two callers | Each skill keeps its flow | Two places decide what the map holds |
| Two separate writers | Fastest to build | The duplicate that this skill exists to prevent |

### Map metadata

| Option | Pros | Cons |
|--------|------|------|
| **The AgDR-0273 front matter on each map file** | Existing schema and library. No new format. | Map files need a shorter `stale_after` default than handbooks. |
| A new map-only schema | Free to shape | A second schema for the same idea |

### Rule ids for decision records

| Option | Pros | Cons |
|--------|------|------|
| **The decision record's own repo-relative path without `.md`** | Same format Rex already uses. No new file per rule. | The id changes if the record moves. |
| One generated rule file per record | Stable folder | Many small files that duplicate the record |

### Merge into a file that a person wrote

| Option | Pros | Cons |
|--------|------|------|
| **A marked section, `<!-- harness-map:begin -->` to `<!-- harness-map:end -->`** | Human text never changes. Refresh replaces only the section. | The file holds two voices. |
| Skip the file (today's `/handover` rule) | Simple | The repo never gets a map |
| Overwrite | Always fresh | Destroys human work |

## Decision

1. **Owner.** `/harness-map` is the only skill that writes `AGENTS.md`, the pointer file and the architecture map into a target repo. `/handover` step 8.5 runs `/harness-map map`. This record supersedes the delivery part of AgDR-0073. Its never-overwrite rule stays.
2. **Files in the target repo.**
   - `AGENTS.md` at the root, at most 200 lines.
   - `CLAUDE.md` with the single line `@AGENTS.md`, only when no `CLAUDE.md` exists.
   - `docs/harness-map/architecture.md`: features with their tests, building blocks, rules that apply everywhere, the concern index, and `Last verified: <date> at <commit>`.
   - For a repo with more than 500 tracked source files: `docs/harness-map/areas/<area>.md`, one per top-level area, each with a `paths:` list of globs.
3. **Front matter.** Each map file uses the AgDR-0273 fields. The map default for `stale_after` is `verified_on` plus 30 days, because code drifts faster than handbooks. `sources` lists the files that each fact comes from.
4. **Rules.** Each AgDR or ADR in the target repo becomes one rule line in `docs/harness-map/decision-rules.md`, with `rule-id: <record path without .md>`.
5. **Merge.** When `AGENTS.md` exists, `map` adds or replaces only the marked section. It never changes text outside the markers.
6. **Facts.** Build, test and lint commands come from the CI configuration that runs. A fact that the skill cannot find in the repo is written as `unknown`.
7. **Harness-specific rule files.** The `paths:` lists in the area files are the neutral source. The skill generates path-scoped rule files only for the harnesses that the repo already uses, detected by their config folders. All other harnesses read `AGENTS.md`.
8. **Scan.** `scan` sorts repos into: map current, map stale, no map and active (10 or more commits in 30 days), no map and quiet, archived. It writes nothing.
9. **Check script.** `bin/harness-map-check` reads the front matter through `bin/_lib-kb.sh`. It exits non-zero for a missing or stale map. `--changed <base>` prints an advisory line for each changed path whose area map is past `stale_after`, and always exits 0.
10. **Gate.** The stale-map warning is advisory. No existing gate check changes.
    - `.claude/hooks/warn-stale-harness-map.sh` runs on `gh pr create` through `run_hook` in `dispatch-bash.sh`, after the PR gates. `run_hook` is the fail-open path.
    - The hook exits 0 on every path. A missing, failing or hung check script prints nothing. Only lines that start with `harness-map: advisory:` reach stderr.
    - It cannot block, because a stale map is a reason to run `refresh`, not a defect in the change.

## Build clarifications

The build made these points exact. Each one keeps the decision above.

1. **Front matter files.** The AgDR-0273 front matter is on each file under `docs/harness-map/`. `AGENTS.md` has no front matter, because a block at the top would change text that a person wrote. The marked section holds the same `Last verified` line instead.
2. **Harness folders.** The skill generates rule files for two config folders: `.claude/` (a `.claude/rules/*.md` file with `paths:`) and `.cursor/` (a `.cursor/rules/*.mdc` file with `globs:`). Every other harness reads `AGENTS.md`.
3. **Branch.** Under `/handover`, the map PR uses the exempt branch `docs/agents-md`. A standalone run uses a ticket branch in the target repo. No branch-name check changes.
4. **Advisory line.** `--changed` prints one line for each stale area that the change touches, not one line for each path. This matches the ticket scenario.
5. **Gate wiring.** `warn-stale-harness-map.sh` calls `bin/harness-map-check --changed` on the PR-create command. `dispatch-bash.sh` runs it through `run_hook`, the fail-open path. Decision item 10 gives the details.
6. **CI.** Managed projects call the reusable workflow `.github/workflows/harness-map-check.yml`. It has `contents: read` only and runs on `ubuntu-latest`. A stale map warns unless the caller sets `fail-on-stale: true`. The job checks out only the calling repo. It fetches the framework's `bin/` with a shallow, credential-free `git fetch` of `github.job_workflow_sha`, after it checks that the value is a 40-character SHA. The fetch folder is under `$RUNNER_TEMP`, outside the checkout of the calling repo. A second `actions/checkout` with a custom ref would look like an untrusted pull request checkout to code scanning.
7. **Archived state.** `scan` reads the archived state from the forge CLI. A registry `status:` field does not mark a repo as archived.
8. **Symlinks.** The target repo is untrusted. Before each write, `mkdir` or `rm`, the writers refuse a target when it, or an existing folder on its path, is a symlink, or when its physical folder is outside the physical repo root. The readers skip such a file. One check, `kb_path_inside` in `bin/_lib-kb.sh`, serves the skill scripts and the check script.

## Consequences

- `/handover` no longer skips a repo that has `AGENTS.md`. It proposes a PR that adds the marked section. The operator still confirms each PR.
- One threshold, `stale_after`, drives both the check script and the advisory warning.
- The skill reaches every harness through the existing adapter sync scripts.
- A moved decision record changes its rule id. `refresh` rewrites the id.

## Artifacts

- Ticket: #2176
- Supersedes in part: AgDR-0073 (delivery of `AGENTS.md`)
- Reuses: AgDR-0273 (front matter), `bin/_lib-kb.sh`
- Files: `.claude/skills/harness-map/`, `bin/harness-map-check`, `.github/workflows/harness-map-check.yml`, `docs/harness-map.md`

## Compact output correction (#2191)

Decision rules and their sources use `docs/harness-map/decision-rules.md`.
The architecture map contains no per-record lines.
Agents search rule files with grep by rule id, area or keyword.
They do not read rule files whole.
A name allowlist dropped starter workflows such as Go, Rust and Python application.
The command reader reads every workflow.
It skips release, deploy, publish, stale, labeler, dependabot and auto-merge workflows.
It still reads such a workflow when its name also has a build, test or CI word.
It judges that purpose by the file name and the workflow name.
It keeps a build, test or lint command from every other workflow.
It strips leading environment assignments before it classifies a line.
It skips assignments, install-only steps, checkout, cache and shell setup.
Typecheck commands use the Build row.
The notes can record human-rule references and omit the Commands section in `references.tsv`.
The generated section stores these choices in comments for refresh.
An empty references.tsv restores the defaults.
These choices change map text only. They change no gate.
