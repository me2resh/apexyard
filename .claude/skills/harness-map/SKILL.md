---
name: harness-map
description: Write and refresh the repo map that agents read before they change code. Scan a portfolio for missing and stale maps.
argument-hint: "scan [--org <org>] | map <project-or-path> | refresh <project-or-path>"
allowed-tools: Bash, Read, Grep, Glob, Write, AskUserQuestion
effort: medium
---

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

# /harness-map: repo maps for agents

This skill gives each repo a short, current map of its code, commands and rules.
An agent reads the map before it adds code, and reuses code that already exists.
`/harness-map` is the only skill that writes `AGENTS.md` into a target repo.
`/handover` step 8.5 runs `/harness-map map`.
Design record: [AgDR-0326](../../../docs/agdr/AgDR-0326-harness-map.md).
Operator guide: [docs/harness-map.md](../../../docs/harness-map.md).

## Operations

| Operation | Writes | Result |
|-----------|--------|--------|
| `scan [--org <org>]` | Nothing | A report that puts each repo in one of five groups |
| `map <project-or-path>` | The map files in the target repo | One PR in the target repo |
| `refresh <project-or-path>` | The parts of the map that drifted | One PR in the target repo |

## Files in the target repo

| File | Owner | Content |
|------|-------|---------|
| `AGENTS.md` | Marked section only | What the repo is, rules before you build, CI commands, layout, conventions, known traps, "Keep this map current" |
| `CLAUDE.md` | Written only when absent | The single line `@AGENTS.md` |
| `docs/harness-map/architecture.md` | `/harness-map` | Features and tests, building blocks, rules that apply everywhere, concern index, `Last verified` |
| `docs/harness-map/decision-rules.md` | `/harness-map` | Decision rules and their sources |
| `docs/harness-map/areas/<area>.md` | `/harness-map` | One area of a large repo, with a `paths:` list |
| `.claude/rules/harness-map-<area>.md` | Generated | Only when the repo has a `.claude/` folder |
| `.cursor/rules/harness-map-<area>.mdc` | Generated | Only when the repo has a `.cursor/` folder |

The marked section starts at `<!-- harness-map:begin -->` and ends at `<!-- harness-map:end -->`.
Text outside the markers belongs to people. The skill never changes it.
Each file under `docs/harness-map/` has the AgDR-0273 front matter: `owner`, `verified_by`, `verified_on`, `stale_after`, `sources`, `version`, `status`.
The map default for `stale_after` is `verified_on` plus 30 days.

## Scripts

The agent writes the prose parts. The scripts write every part that comes from the repo itself.
All scripts are in `.claude/skills/harness-map/scripts/`.

| Script | Job |
|--------|-----|
| `scan.sh [--org <org>] [--tsv]` | Sort the registry repos, or the repos of one org, into the five groups. Read-only. |
| `repo-facts.sh <repo>` | Print the facts: head commit, size, harness folders, CI commands, decision records, and the drift after `Last verified`. Read-only. |
| `write-map.sh <repo> --notes <dir> [--refresh]` | Write the map from the notes and the repo facts. Print each changed path. |
| `ci-commands.sh <repo>` | Print the build, test and lint commands that `.github/workflows/` runs, else `unknown`. |
| `decision-rules.sh <repo>` | Print one rule for each AgDR or ADR, with its rule id. |
| `merge-section.sh <file> <content>` | Replace or add the marked section. Never change text outside the markers. |
| `rule-files.sh <repo>` | Generate the harness rule files from the area `paths:` lists. |

Resolve the ops root and the scripts folder at the top of each Bash block:

```bash
ops_root=$(p="${APEXYARD_OPS_PIN_DIR:-$HOME/.claude/apexyard}/ops-root-${CLAUDE_CODE_SESSION_ID:-}"; r=""; [ -z "${APEXYARD_OPS_DISABLE_PIN:-}" ] && [ -f "$p" ] && IFS= read -r r < "$p"; [ -f "$r/.claude/hooks/_lib-ops-root.sh" ] || { r="$PWD"; while [ -n "$r" ] && [ ! -f "$r/.claude/hooks/_lib-ops-root.sh" ]; do r=${r%/*}; done; }; [ -f "$r/.claude/hooks/_lib-ops-root.sh" ] && . "$r/.claude/hooks/_lib-ops-root.sh" && resolve_ops_root) && [ -n "$ops_root" ] || { echo "No ops root. See docs/skills/shared/ops-root.md." >&2; exit 1; }
HM="$ops_root/.claude/skills/harness-map/scripts"
```

## scan

1. Run the scan. Use `--org <org>` to scan the repos of one GitHub organisation instead of the registry.

   ```bash
   bash "$HM/scan.sh"
   ```

2. Show the report to the operator. Each repo is in exactly one group:
   - **Map current**: the map has not passed `stale_after`.
   - **Map stale**: the map is past `stale_after`, or has no `stale_after`.
   - **No map, active**: 10 or more commits in the last 30 days.
   - **No map, quiet**: fewer than 10 commits in the last 30 days.
   - **Archived**: the forge marks the repo as archived.
3. Recommend `map` for each active repo with no map. Recommend `refresh` for each stale map.

`scan` reads a local clone when the registry names one. It reads any other repo through the forge CLI.
`scan` writes no file in any repo and no file in the ops fork.

## map

1. Resolve the clone. For a registered project, use its workspace clone:

   ```bash
   source "$ops_root/.claude/hooks/_lib-read-config.sh"
   source "$ops_root/.claude/hooks/_lib-portfolio-paths.sh"
   source "$ops_root/.claude/hooks/_lib-multi-repo-trace.sh"
   REPO=$(cd "$ops_root" && mrt_workspace_for "<project>") || { echo "No clone. Clone the repo into workspace/<project>/ first." >&2; exit 1; }
   ```

   For a path argument, use the path. Stop when the repo has no local clone.
2. Pick the branch:
   - Under `/handover`, use `docs/agents-md` exactly. The branch-name hook exempts this literal name (AgDR-0129).
   - Otherwise, start a ticket for the map in the target repo with `/start-ticket`. Use the ticket branch.
3. Confirm with the operator before any write. Use `AskUserQuestion`. Recommend **Skip** when the operator did not ask for the map. Name what the PR changes:
   - `AGENTS.md`: a new file, or a new marked section in the file that a person wrote.
   - `CLAUDE.md`: a one-line pointer, only when no `CLAUDE.md` exists.
   - `docs/harness-map/`: the architecture map and any area maps.
   - Harness rule files, only for harness folders that the repo already has.
4. Read the facts:

   ```bash
   bash "$HM/repo-facts.sh" "$REPO"
   ```

5. Read the repo. Read the README, the manifests, the top-level folders, the tests, the CI files and each decision record.
6. Write the notes in a scratch folder outside the repo. Use one file for each part:

   | Note | Part |
   |------|------|
   | `summary.md` | What the repo is, in one to three sentences |
   | `layout.md` | The main folders and what each holds |
   | `conventions.md` | How code looks here: types, lint, module boundaries, test style |
   | `traps.md` | Known traps that an agent must know before it builds |
   | `features.md` | Each feature, and the test file that covers it |
   | `blocks.md` | The main building blocks: services, modules, jobs, stores |
   | `everywhere.md` | Rules that apply to every change |
   | `concerns.md` | Where each concern lives: config, logging, auth, errors, HTTP, data access, test fixtures |
   | `sources.txt` | Each file that a note takes a fact from, one path per line |

   Obey these rules in every note:
   - Take each fact from the repo: code, CI configuration and docs.
   - Write `unknown` for a fact that the repo does not show. Do not guess.
   - Use the controlled writing profile in `.claude/rules/writing-standard.md`.
   - Keep `AGENTS.md` short. The script stops at 200 lines in the marked section.
7. When `repo-facts.sh` prints `large: yes`, write one area note for each top-level area:
   - `areas/<area>.md`: the area's purpose, entry points, helpers to reuse, and traps.
   - `areas/<area>.paths`: the globs of the area, one per line, for example `src/billing/**`.
8. Write the map:

   ```bash
   bash "$HM/write-map.sh" "$REPO" --notes "<notes-dir>"
   ```

   The script prints each changed path. Exit 3 means that a person wrote a file that the map needs. Stop and report the file. Exit 4 means that the `AGENTS.md` section is too long. Shorten the notes and run it again.
9. Read the diff with `git -C "$REPO" diff` and `git -C "$REPO" status --short`. Check each command and each rule against the repo.
10. Commit and open one PR. Stage only the paths that `write-map.sh` printed, by name. Never use `git add -A` or `git add .`.

    ```bash
    cd "$REPO" || exit 1
    git add AGENTS.md CLAUDE.md docs/harness-map/architecture.md docs/harness-map/decision-rules.md   # only the printed paths
    git commit -m "docs: add the harness map (AGENTS.md and docs/harness-map)"
    git push -u origin <branch>
    gh pr create --base <default-branch> --head <branch> \
      --title "docs: add the harness map" \
      --body "Adds the harness map that agents read before they change code. Check each command and rule against the repo. Generated by /harness-map."
    ```

    The PR goes through the target repo's own review. `/harness-map` does not merge it.
    On a push or PR failure, report the error and the branch name. Do not retry.

## refresh

1. Resolve the clone and the branch as in `map` steps 1 and 2.
2. Read the drift:

   ```bash
   bash "$HM/repo-facts.sh" "$REPO"
   ```

   The output lists `changed:` files and `new_record:` decision records after the `Last verified` commit.
3. Check each part of the map against the code. Write a note only for each part that drifted. A part with no note keeps its current text.
4. Run the refresh:

   ```bash
   bash "$HM/write-map.sh" "$REPO" --refresh --notes "<notes-dir>"
   ```

   The script recomputes CI commands unless the notes record a Commands choice. It always updates decision rules and verification metadata.
5. Commit, push and open one PR as in `map` step 10.

## Check script

`bin/harness-map-check` reads the front matter through `bin/_lib-kb.sh`.

- `bin/harness-map-check --root <repo>` exits 1 and names each missing or stale map file. It exits 0 when the map is current.
- `bin/harness-map-check --root <repo> --changed <base>` prints one advisory line for each stale area that the change touches. It always exits 0.

`/launch-check` runs the check for its readiness row. Managed projects call the reusable workflow `.github/workflows/harness-map-check.yml` in CI.
No gate blocks on the check. The `--changed` warning is advisory only.

## Rules

1. **One writer.** Only `/harness-map` writes `AGENTS.md`, the pointer file and the map files into a target repo.
2. **Never overwrite text that a person wrote.** Change only the marked section of `AGENTS.md`. Keep an existing `CLAUDE.md`. Stop on a map or rule file that has no generator note.
3. **Facts come from the repo.** Commands come from the CI configuration that runs. A fact that the repo does not show reads `unknown`.
4. **Decision records are rules.** Each AgDR or ADR gets one rule line with `rule-id: <record path without .md>`.
5. **The same PR updates the map.** An agent that changes the code updates the map in the same PR.
6. **One PR for each run.** `map` and `refresh` deliver through a branch and a PR, never through a direct commit to the default branch.
7. **Advisory only.** The stale-map warning never blocks a change.

## Harness compatibility

- `AGENTS.md` is the one source of truth. Every supported harness reads it.
- `CLAUDE.md` is only a pointer. It holds no content of its own.
- The area `paths:` lists are the neutral source for path-scoped rules. `rule-files.sh` generates harness rule files only for the harness folders that the repo already has.
- This skill has the same shape as the other framework skills. The adapter sync scripts pick it up with no adapter change.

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
