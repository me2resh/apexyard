# Harness map

`/harness-map` gives each repo a short, current map of its code, commands and rules.
An agent reads the map before it adds code. The map tells the agent what already exists, so the agent reuses it.

Decision record: [AgDR-0326](agdr/AgDR-0326-harness-map.md). Skill: `.claude/skills/harness-map/SKILL.md`.

## Operations

| Command | What it does |
| --- | --- |
| `/harness-map scan` | Sorts the registry repos into five groups. Writes nothing. |
| `/harness-map scan --org <org>` | Sorts the repos of one GitHub organisation. Writes nothing. |
| `/harness-map map <project>` | Writes the map and opens one PR in the target repo. |
| `/harness-map refresh <project>` | Updates the parts that drifted and opens one PR. |

The five scan groups are:

1. Map current.
2. Map stale: the map is past its `stale_after` date.
3. No map, active: 10 or more commits in the last 30 days.
4. No map, quiet: fewer than 10 commits in the last 30 days.
5. Archived.

## Files in the target repo

| File | Rule |
| --- | --- |
| `AGENTS.md` | The skill writes only the section between `<!-- harness-map:begin -->` and `<!-- harness-map:end -->`. Text outside the markers never changes. |
| `CLAUDE.md` | The skill writes the line `@AGENTS.md` only when the file does not exist. |
| `docs/harness-map/architecture.md` | Features and tests, building blocks, rules, the concern index and `Last verified`. |
| `docs/harness-map/decision-rules.md` | Decision rules and their sources. |
| `docs/harness-map/areas/<area>.md` | One file for each area of a repo with more than 500 source files. Each has a `paths:` list. |
| `.claude/rules/harness-map-<area>.md` | Generated from the area `paths:` list, only when the repo has a `.claude/` folder. |
| `.cursor/rules/harness-map-<area>.mdc` | Generated from the area `paths:` list, only when the repo has a `.cursor/` folder. |

Every other harness reads `AGENTS.md`.

## Facts and unknowns

- The build, test and lint commands come from the `run:` steps in `.github/workflows/`.
- A command that the CI configuration does not run reads `unknown`.
- A part that the agent cannot find in the repo reads `unknown`.
- Each AgDR or ADR becomes one rule line with `rule-id: <record path without .md>`. A review finding can name the rule that it breaks.

## Front matter

Each file under `docs/harness-map/` uses the handbook front matter from [the knowledge base page](knowledge-base.md).

| Field | Map value |
| --- | --- |
| `owner` | The owner of the map. A refresh keeps it. |
| `verified_by` | The person who ran the last map or refresh. |
| `verified_on` | The date of the last map or refresh. |
| `stale_after` | `verified_on` plus 30 days. |
| `sources` | The files that the facts come from. An area map lists its globs. |
| `version` | `1` |
| `status` | `active` |

`AGENTS.md` has no front matter, because a front matter block would change text that a person wrote. Its marked section shows the same `Last verified` line as the architecture map.

## Check script

`bin/harness-map-check` reports a missing or stale map. It reads the front matter through `bin/_lib-kb.sh`.

```bash
bin/harness-map-check --root workspace/<project>
```

- Exit 0: the map is current.
- Exit 1: the map is missing, or a map file is past `stale_after`. The output names each file.
- Exit 2: a usage error.

`--changed <base>` is the advisory mode. It prints one line for each stale area map that the change touches. It always exits 0, so it never blocks a change.

```bash
bin/harness-map-check --root workspace/<project> --changed origin/main
```

`/launch-check` runs the check in its readiness row and reports a missing or stale map as WARN.

### Run the check in CI

The framework ships the reusable workflow `.github/workflows/harness-map-check.yml`. Call it from the target repo with one `uses:` line. Pin it to a release tag.

```yaml
jobs:
  harness-map:
    uses: me2resh/apexyard/.github/workflows/harness-map-check.yml@<release tag>
```

The workflow has these properties:

- It runs on `ubuntu-latest` with `permissions: contents: read` only.
- It checks out the calling repo and the framework `bin/` folder at the same commit as the workflow.
- A missing or stale map is a warning. Set `fail-on-stale: true` under `with:` to fail the job instead.
- `base-ref` sets the base branch for the advisory `--changed` check. The default is the PR base branch.

## Keep the map current

- Change the map in the same PR as the code that it describes.
- Run `/harness-map refresh` when the check reports a stale map.
- A moved decision record changes its rule id. `refresh` writes the new id.

## Compact maps

`docs/harness-map/decision-rules.md` contains the decision rules and their sources.
Search the rule files with grep by rule id, area or keyword.
Do not read the rule files whole.
The script reads commands from every workflow except release, deploy, publish, stale, labeler, dependabot and auto-merge workflows.
The script still reads a workflow whose name also has a build, test or CI word.
The script strips leading environment assignments, then keeps build, test and lint commands.
It skips checkout, cache, install-only steps and shell setup.
Typecheck commands use the Build row.

Record human-rule references in `references.tsv` in the notes directory.
Use one section heading, a tab, and a human rule reference per line.
For example, use `Conventions<TAB>rule 3`, with a literal tab in place of `<TAB>`.
Supported headings are What this repo is, Layout, Conventions, Known traps, Commands, Rules before you build, and Keep this map current.
The generated section points to that human rule instead of repeating its text.
Check the human text before you record a reference.
Use `Commands<TAB>omit` to omit the Commands section.
The generated section stores these choices in reference comments.
Refresh keeps the choices without the notes directory.
Supply a new references.tsv to replace all choices.
Supply an empty references.tsv to restore the defaults.
Decision rules always remain in their separate file.
