# Update operator guidance

Preserve the operator choices when the script stops.
Use the decision protocol in SKILL.md to continue.
The script applies framework files on a sync branch.
The operator reviews and commits migration results.

## Scope and paths

Use this skill for default-branch framework updates.
Use portfolio helpers for registry, project, onboarding, workspace, and backlog paths.
Source `_lib-read-config.sh` before `_lib-portfolio-paths.sh`.
Do not hardcode portfolio paths.
Single-fork defaults and split-portfolio overrides use the same helpers.

Keep `--from-dev` absent from the public skill description.
This hidden option selects unreleased work and can introduce failures.
Print the warning before fetching or changing files.
It skips migrations and preserves the release anchor.
For recovery, inspect `origin/main` and preserve local work before restoring a supported release.
The base recovery hint is `git reset --hard origin/main`.
Explain that this command discards local changes.
Require a separate operator decision before using it.

## Preflight and preview

Stop on the first failed preflight check.
Require an upstream remote, a clean tree, and the default branch.
Report the command to add a missing upstream remote.
Ask the operator to commit pending work before retrying.
Fetch both remotes.
Stop after a network failure.
Do not continue with stale references.

Show the file plan and commit preview before asking to proceed.
Show local commits that the sync will preserve.
Limit each commit list to 20 entries.
Report the remaining count.
Treat a newer stable release as actionable.
Recommend proceeding for a new release or an explicit dev update.
Recommend declining unreleased main commits when the stable tag matches.
A candidate requires an explicit `--to` tag.
Ignore malformed tags with a warning.
Refuse a target older than the current anchor before applying files.

`--plan` prints the plan without creating a branch.
A missing plan reports the reason and exits 0.
`--dry-run` prints the preview and migration chain without applying files or migrations.
Reconciliation prints intent during a dry run.
An up-to-date or declined sync reconciles an installed Codex adapter before reporting success.
Detection belongs to the generator, regardless of the current harness.
Leave absent or partial adapters alone.

## Ticket and branch

Search for a recent open sync issue before asking for a tracking issue.
Offer to create one with `gh issue create` when none exists.
Use AskUserQuestion before creating the issue.
Pass its number through `--ticket=NUMBER` or `APEXYARD_UPDATE_TICKET`.
Use `--ticket=none` only after the operator declines a tracking issue.

Use `chore/#NUMBER-sync-upstream-apexyard` when a ticket exists.
Use `chore/sync-upstream-apexyard` otherwise.
The dev suffix is `sync-upstream-dev`.
Never apply the sync directly on the default branch.
Recommend merge because it preserves shared history.
Warn before rebasing 50 or more local commits.
Ask for confirmation after that warning.

Sync PRs must preserve upstream ancestry.
Merge each sync PR with a true merge commit through `/approve-merge` or an equivalent host command.
Use `--merge`.
Do not squash or rebase a sync PR.
The update skill does not run Rex or approve a merge.
Each merge still requires Rex and explicit approval for that PR.

## Config and split-portfolio

Treat deprecated keys as advisory.
The detector cannot distinguish custom keys from removed framework keys.
Show key names and current values on request.
Never remove a key without an explicit yes.
Create `.claude/project-config.json.bak` before removal.
Show this comparison command after removal:

```bash
diff .claude/project-config.json.bak .claude/project-config.json
```

Do not stage or commit the ignored config override.
Missing jq or a missing override skips deprecated-key detection.
Report a missing jq dependency.

Offer split-portfolio v2 only for a pre-v2 split layout.
Skip this offer for single-fork and existing v2 layouts.
Explain each operation before asking.
Copy onboarding.yaml and retain the public-fork snapshot.
The sibling copy becomes canonical.
Untrack the public-fork copy.
Ask separately before copying onboarding and moving workspace.
Show the workspace disk size before asking.
Never infer workspace permission from `--yes`.
Keep workspace/README.md in the framework fork.
Skip entries that exist in both locations with a warning.
Add ignore rules, the v2 marker, and missing portfolio config fields.
Clear the portfolio cache and validate the result.
Report the sibling repository's pending commit and push.
Each split operation must tolerate a repeated run.

## Migration chain

Use `.claude/framework-version` as the persistent release anchor.
Use `--from-version` when an anchor is missing or wrong.
Reject malformed overrides before fetching.
For an unknown anchor, list known releases.
Recommend the second-newest release.
Offer skip migrations and abort as alternatives.
Resolve this choice before applying files.
An abort leaves the original branch unchanged.

Print the complete planned chain before running migrations.
Check each link against the target tree before committing framework files.
A missing link is a framework bug.
Stop before applying files and report the missing chain endpoints.
Do not advance the anchor after that failure.
This early stop replaces the base's contradictory instruction to advance after a missing link.

Show each migration's pair, script path, and line count.
Offer apply, skip, show-diff, and skip-all.
Recommend apply first.
Show the script before a secondary apply confirmation.
Do not repeat the show choice in the secondary menu.
Run each script in the repository root.
Record its hash only after success.
Candidate updates repeat changed scripts and skip unchanged scripts.

A skipped script receives no completion entry.
Print its exact replay command.
Advance the anchor after a completed chain even when the operator skipped scripts.
Commit the migration state with the anchor after review.
On migration exit 1, pause for conflict resolution.
On exit 2, report the hard error.
Preserve the old anchor on either failure.
Use `--continue` after resolving the failure.
Never report a failed chain as complete.

## Topology and adapters

Run topology checks after the migration chain.
Compare each project's topology version with its framework bundle version.
Warn when the named bundle is missing.
Recommend keeping project files.
Offer a project preview and a separate choice for each file.
Show diffs for handbooks, golden paths, and templates.
Offer copy, keep, show diff, and skip project.
Advance the topology version only after the project file pass finishes.
A declined project retains drift.
Report `/handover --topology NAME` as the full regeneration alternative.

Reconcile Codex after framework files and migrations settle.
Reconcile installed opencode command wrappers from the same final state.
`--skip-adapter-sync` skips generated adapters and portfolio harness adapters.
Reconcile portfolio harness adapters after the sync.
Use the portfolio helper's paths and its existing credential rules.
Record origin public proof after reconciliation.
A private origin clears the earlier exemption.
A proof failure must not claim a public exemption.

A generator failure makes the update fail.
Print the direct retry command:

```bash
bash bin/sync-codex-adapter.sh --reconcile-installed
```

For opencode, print this retry command:

```bash
bash bin/sync-opencode-commands.sh --root "$(git rev-parse --show-toplevel)"
```

SessionStart may report adapter drift but must not regenerate files.
The explicit update or manual reconcile command owns regeneration.

## Final report and cleanup

Report the selected ref, commit SHA, branch, commit count, and changed-file count.
Report resolved conflicts and remaining topology drift.
Distinguish skipped work from successful work.
Print the next review commands:

```bash
git status
git diff
git log -n 5 --oneline
```

Prepare a PR body with Summary, Commits pulled in, Testing, and Glossary sections.
Define ops fork and upstream sync in the Glossary.
Include only the real tracking issue reference.
Describe resolved conflicts and tests accurately.
Give the operator the push and PR commands for the actual branch.
Do not execute them during this skill.
After the approved merge, update the default branch with `git pull --ff-only`.

Clear the bootstrap marker after success or cancellation.
Retain it while a history conflict requires framework-file edits.
SessionStart clears an interrupted session's marker.
Remove saved update state only after success or cancellation.

## Per-file plan and apply contract

Step 2a computes the plan with `bin/update-files.sh --plan --target REF`.
Use `--base TAG` when the operator supplies `--from-version`.
The base normally comes from `.claude/framework-version`.
The engine reads owner classes from `.claude/ownership-manifest.yaml`.
It applies local edits with a three-way merge.
It also supports repositories created from templates without shared history.

Show both plan header lines and every plan entry.
The headers explain the default mode, history escape hatch, and absence of writes.
Each entry contains status, owner class, and path, separated by tabs.
Statuses are `unchanged`, `updated`, `kept`, `merged`, and `conflict`.
Entries can include `security`, `overlay`, `unclassified`, or `directory` notes.
Show the final status counts.
A routed agent's `model:` line is not a local edit.
SessionStart applies agent routing again after the update.
Use `apexyard doctor --drift` to inspect local framework edits without an update.

If the engine or anchor prevents planning, show the error.
Recommend stopping to repair the error or supply `--from-version`.
Offer the history merge only as a separate explicit choice.
Warn that history merges can change adopter-owned files and do not preview gate edits first.
Never select that fallback silently.
`--git-merge` explicitly selects history mode.
Skip the strategy question and history conflict flow in file mode.
`--rebase` applies only to explicit or approved fallback history mode.
`--plan` changes no tracked file, branch, or anchor.
Remote fetches can update remote-tracking references.

Step 6 calls the same engine with `--apply` and the same target and base.
Use this engine exit-code contract:

| Exit | Meaning | Required action |
|------|---------|-----------------|
| 0 | Files written. Adopter paths preserved. Local edits saved in `.claude/session/update-backup/`. | Stage changed paths from the saved plan by name. |
| 1 | Conflict. Nothing written. | Show local edits, upstream changes, and overlay advice. Stop without manual merging. |
| 2 | Usage or environment error. | Show the error and stop. |
| 3 | Local gate edit. Nothing written. | Show every diff. Recommend stop. Require explicit approval before `--confirm-security`. |

For exit 1, ask the operator to move the edit to the suggested overlay.
Then request a new `/update` run.
Overlay options include `custom_skills_dir`, `custom_handbooks_dir`, `agent-routing.yaml`, and `.claude/project-config.json`.
For a failed apply, return to the default branch and delete only the empty sync branch.
For exit 3, repeat the original command with `--confirm-security` only after approval.

Use the saved step 2a plan after exit 0.
Do not compute another plan for staging. Written files would appear unchanged.
Stage each `updated` and `merged` path with `git add -- PATH`.
For a deleted path, use `git rm --cached -- PATH`.
Never use `git add -A` or `git add .`.
Stage the version anchor by name.
Commit framework file changes on the sync branch only when the index has changes.
Include the ticket number only when one exists. Never write `chore(#)`.
Skip history conflict handling after file apply.

## Additional base rules

Deprecated-key detection checks top-level keys only.
Sub-key renames are outside this detection.
It excludes underscore metadata and defaults-listed `_override_only_keys`.
Skip detection when defaults are absent.
Keep a colliding hand-written opencode command unchanged and report the collision.
A private origin removes stale public proof.
A failed origin check preserves only an earlier matching proof and writes no new proof.
Show the helper output. Skip origin proof during dry-run.

The split marker `.apexyard-fork` depends only on file presence.
Preserve existing portfolio configuration values when adding missing fields.
Keep a public onboarding snapshot for legacy path discovery and recovery.
The sibling copy becomes the source used by setup and handover.
A dry-run prints proposed split operations without executing them.
Report validation failures for manual repair.

Run all intermediate release migrations in order, including no-op scripts.
The legacy split offer precedes the chain and covers forks without an anchor.
An empty chain at the same version needs no migration.
Report the old and new anchor values after completion.
List skipped pairs with their replay commands.
Topology handling is advisory and follows the chain even when the legacy split offer does not apply.
Only inspect projects with both topology name and version anchors.
Report drift counts and affected projects in the final report.

If `upstream/dev` is absent, exit 1 without a fallback to main.
Suggest `git ls-remote upstream dev` to check the configured remote.
`--from-dev --dry-run` prints the warning before its dev preview and applies nothing.
`--from-dev --git-merge --rebase` retains the warning and dev branch convention.
Dry-run previews commits and migrations. It never simulates a staged merge.
The file anchor remains valid after squash merges, rebases, and local history rewrites.
Per-pair scripts permit replay and fault isolation.
Each release needs a migration script or a no-op placeholder.

Related references: `docs/multi-project.md`, `docs/upgrading.md`, and `.claude/rules/pr-workflow.md`.
See `.claude/hooks/_lib-migration-chain.sh` for chain detection and execution.
See AgDR-0021, AgDR-0032, AgDR-0274, and AgDR-0275 for the design decisions.

Use the default branch from `origin/HEAD`, with `main` as the fallback.
An unsupported feature-branch sync is outside this skill's scope.
The framework commits happen on the sync branch because default-branch commits and pushes are blocked.
The update stops at the review handoff. It never runs Rex or approves its own PR.
For a dry-run, do not use `git merge --no-commit --no-ff`.

## Glossary

An ops fork is the user's fork of `me2resh/apexyard` that serves as the operations repository.
An upstream sync applies new framework changes from `me2resh/apexyard` to that fork.
