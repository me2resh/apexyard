# Upgrading ApexYard

Use the update path for your layout.
Local copies follow the portfolio pin.
Fork, fork-plus-sibling, and one-repo installs keep their existing update path below.
No update changes your layout.

## Local-copy updates

A version pin selects the framework release for the team.
The portfolio repo commits that pin in its root `apexyard-portfolio.yaml`:

```yaml
schema: 1
framework_version: v6.1.0
```

Use an installed CLI at the pin version or later.
For Homebrew, run `brew upgrade me2resh/tap/apexyard` before updating an older CLI.
For npx installations, refresh the CLI without creating another portfolio:

```bash
npx create-apexyard@latest --org OWNER --name apexyard-portfolio --dir ./unused-parent --dry-run
```

Use an unoccupied parent directory for this preview.
A v6.0.x CLI prints an old hint to add an `upstream` remote.
Do not follow that hint in the local-copy layout.
Keep the local copy free of all git remotes.

### Follow the team pin

1. Synchronize your portfolio clone with its reviewed default branch.
2. Open the local `apexyard` directory.
3. Run the update:

   ```bash
   apexyard update
   ```

4. Start a new agent session after success.

Update reads the marker from the portfolio working tree.
It prints the marker path and the portfolio commit.
It fetches the portfolio remote to compare the default-branch pin.
A different remote pin produces a warning.
The fetch never changes your working-tree pin.
SessionStart also warns when the installed version differs from the pin.
That warning does not update the local copy.

Without a marker, plain `apexyard update` keeps the current version and exits successfully.
It prints the latest release and suggests `apexyard update --latest`.
The team stays without a pin until someone explicitly selects a release.

### Select a release and propose a pin bump

Use one of these commands from the local copy:

```bash
apexyard update --to vX.Y.Z
apexyard update --latest
```

Replace `vX.Y.Z` with the release tag you intend to review.
`--latest` selects the latest release and skips release candidates.
Both options update the local copy and write the portfolio marker.
They create the marker when it does not exist.
They do not commit, push, or create a pull request (PR).

1. Create a ticket branch in the portfolio repo before selecting the release.
2. Run the selected update command from the local copy.
3. Review the marker diff in the portfolio repo.
4. Stage only `apexyard-portfolio.yaml`.
5. Commit the pin change under the portfolio's review rules.
6. Push the portfolio branch.
7. Open a PR in the portfolio repo.
8. Request the required reviews and human approval.

Update prints staging, commit, and explicit-repository PR commands for the portfolio.
Those commands do not replace the branch and push steps.
Enable branch protection on the portfolio default branch to require reviews before a pin change merges.
Branch protection helps the team review each shared version change.
The framework does not enforce that protection.
After merge, each teammate synchronizes the portfolio clone and runs plain `apexyard update`.

### What update preserves

Update fetches one framework tag from the local git setting `apexyard.source`.
It adds no git remote.
The file engine merges framework changes while preserving per-machine files, custom overlays, and local edits.
Per-machine files include local settings, session state, and local configuration.
Local edit backups remain under `.claude/session/update-backup/`.
An edited gate file requires security confirmation before update preserves that edit.
Review the change before using `--confirm-security`.

Only a successful file-engine run moves HEAD to the target release tag.
Local edits remain visible as modifications.
A conflict or missing security confirmation leaves HEAD unchanged and applies no file-engine writes.
A new session reapplies agent routing and custom-skill links.

Update refuses a target below v6.1.0.
It also refuses a version transition that requires a migration script.
From v6.2.0, it passes a script that says it changes nothing.
It refuses any remote in the local copy or a defined `GH_REPO` variable.
Remove the named local-copy remote or unset `GH_REPO` before repeating the command.
Do not remove the portfolio clone's `origin`.

### Repository guards

The [approved design](agdr/AgDR-0342-local-framework-copy.md#i-ops-repo-resolution) defines guards for the local-copy layout.
Ops-level tickets, PRs, and comments target the portfolio repo through explicit repository selection.
The resolver stops for missing configuration, a mismatched portfolio clone, or a public framework target.
It also stops when the local copy has a remote or `GH_REPO` exists.

In that unsafe state, SessionStart warns and doctor fails.
The shell guard blocks repository-implicit `gh` commands at the local-copy root when that copy has a remote.
A defined `GH_REPO` extends that block to every directory in the local-copy session.
Use `--repo OWNER/REPO` or `-R OWNER/REPO` to state the target.
Authentication, help, and version commands remain available.
`gh api` requires no implicit repository placeholders to qualify for its exception.
Placeholders include brace forms, colon forms, and field values.

Work without `gh` continues.
These text guards catch mistakes and do not form a security boundary.
The leak checks always include the public framework source, even with a configured public list.

## Known gaps

- The migration tool, `apexyard migrate --to local-copy`, ships in the next minor release after launch.
- Teams cannot yet share rule or hook overrides through the portfolio repo.
  Local framework edits stay per machine and survive updates.
- Windows custom-skill linking remains unavailable.
  Copy custom skills manually on that platform.
- Fork and one-repo layouts still contain 18 workflows without repository guards.
  New local-copy installs publish no framework workflows, and the portfolio seed contains no workflow.
- Team memory remains per machine in `.claude/memory/MEMORY.md`.
- The portfolio marker cannot select a framework mirror URL.
  A shared mirror setting still needs a trust check.
- Update does not yet verify release-tag signatures or attestations.
- The private-name scan list does not yet automatically include the portfolio repo slug.
- Local-copy update cannot yet run migration scripts against the portfolio repo.

### Interim join for fork-plus-sibling users

Use this path when your existing private sibling contains the registry and onboarding files:

```bash
apexyard init --join OWNER/REPO --dir <new-parent>
```

Choose a new parent directory.
Join leaves the old fork untouched and does not move local edits or workspace clones.
Run `apexyard doctor --drift` in the old folder to list local edits.
A sibling without a marker has no team pin.
Each machine keeps its joined version until someone selects `--to` or `--latest`.
Run `apexyard update --latest` in the new local copy to create a marker for a normal portfolio PR.
This interim path does not replace the future migration tool.

## Existing-layout updates

The remaining sections describe forks and the earlier one-repo layout.
Their `upstream` instructions do not apply to a local copy.

`/update` is the single entry point for bringing framework releases into your fork. Since v1.4.0 it walks the **per-version migration chain**, so a fork that is three releases behind runs the three required migrations in order.

This doc covers:

- The TL;DR flow
- The version anchor file (`.claude/framework-version`)
- What each migration does (table)
- Common scenarios (multi-hop, missing anchor, skip-migrations, dry-run)
- **When `/update` is not enough: re-forking and keeping your data**
- Authoring a new migration (framework maintainers only)

For the daily-sync UX, see `.claude/skills/update/SKILL.md`. For the design rationale, see [`docs/agdr/AgDR-0032-update-chain-migrations.md`](agdr/AgDR-0032-update-chain-migrations.md).

---

## TL;DR

```bash
cd ~/ops/apexyard          # your fork
/update                    # interactive sync: walks intermediate-release migrations
```

On a fork that is three releases behind, `/update`:

1. Fetches `upstream/main`.
2. Detects your current framework version from `.claude/framework-version` (or prompts you once if the file is missing).
3. Builds the migration chain: e.g. v1.0.0 → v1.1.0 → v1.2.0 → v1.3.0.
4. Offers each migration with `[Y / n / show-diff / skip-all]`.
5. Stages all changes; you commit + push on a sync branch.
6. Advances `.claude/framework-version` to the new latest tag.

One `/update` run can apply every migration required by the release gap, even after a long period without an upgrade.

---

## The version anchor

```text
.claude/framework-version    # one line, e.g. "v1.4.0"
```

This file records the framework version your fork last synced against. `/update` reads it, walks the chain to the new release tag, and writes the new value at the end. Forks created **before v1.4.0** do not have the file; `/update` prompts once to create it.

The anchor is a separate file rather than a value derived from git tags or stored in `project-config.json` because:

- Adopters rewrite history routinely (squash-merge, rebase, `/update --rebase`). A derived signal would silently drift.
- `project-config.json` mixes configured values with measured values; keeping the anchor separate lets each one have a single owner.
- It is one line, one job: easy to read, easy to write, easy to debug.

If you need to override it after a rollback, an older fork restore, or accidental deletion:

```bash
/update --from-version v1.2.0
```

The override applies once. After a successful sync, the anchor is rewritten from the override.

---

## What each migration does

| Migration | Adds / changes | Affects |
|-----------|---------------|---------|
| `v1.2.0-to-v1.3.0.sh` | Moves `onboarding.yaml` and `workspace/<name>/` from the public fork to the private sibling repo (split-portfolio v2). Writes the `.apexyard-fork` anchor. Adds the `portfolio.{onboarding,workspace_dir}` keys to `.claude/project-config.json`. Updates `.gitignore`. | Split-portfolio adopters on the v1 layout. No-op for single-fork adopters. |
| `v4.4.0-to-v5.0.0.sh` | No-op placeholder: v5.0.0's major bump carried no per-adopter file/config migration. Backfilled by #1105. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.0.0-to-v5.1.0.sh` | No-op placeholder. Backfilled by #1105. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.1.0-to-v5.2.0.sh` | No-op placeholder. Backfilled by #1105. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.2.0-to-v5.3.0.sh` | No-op placeholder. Backfilled by #1105. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.3.0-to-v5.4.0.sh` | **Real migration.** Untracks `.claude/project-config.json` (`git rm --cached`, working-tree file and its content preserved, untrack staged not committed) so the long-inert `.gitignore` entry finally applies. Closes the #1065 data-loss window. While git tracked the file, a plain `git checkout` could silently overwrite it and destroy a split-portfolio adopter's private `portfolio` block. That block was never in git to restore from. Idempotent: no-op if git no longer tracks the file; defers to the operator (exit 1) rather than force past an unexpected staged state. | Every adopter whose fork still tracks `.claude/project-config.json` (anyone upgrading from ≤ v5.3.0). No-op once untracked. |
| `v5.4.0-to-v5.5.0.sh` | No-op placeholder: v5.5.0 has no per-adopter file or configuration migration. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.5.0-to-v5.5.1.sh` | No-op placeholder: v5.5.1 has no per-adopter file or configuration migration. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.5.1-to-v5.5.2.sh` | No-op placeholder: v5.5.2 has no per-adopter file or configuration migration. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.5.2-to-v5.6.0.sh` | No-op placeholder. Backfilled by #1298 after v5.6.0 shipped with no pair script. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.6.0-to-v5.6.1.sh` | No-op placeholder. Backfilled by #1298 after v5.6.1 shipped with no pair script. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.6.1-to-v5.6.2.sh` | No-op placeholder. Backfilled by #1298 after v5.6.2 shipped with no pair script. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.6.2-to-v5.6.3.sh` | No file move. Prints the Cursor overlay reinstall commands. A leftover full `~/.cursor/hooks.json` can lock the IDE (AgDR-0151). | Cursor adopters who installed the old generated adapter. |
| `v5.6.3-to-v5.7.0.sh` | No file move. Prints how to turn off the new behind-base check in `/approve-merge` (#1406) with `merge.require_up_to_date: false`. | Adopters who do not want `/approve-merge` to stop on a PR that is behind its base. |
| `v5.7.0-to-v5.8.0.sh` | No file move. Reports unused `mcp_search` config keys left after removal of the search MCP integration (#1537). Notes that edits under `.claude/worktrees/` now need an active ticket (#1531). | Adopters who set `mcp_search`, or who edit files in agent worktrees. |
| `v5.8.0-to-v5.9.0.sh` | No file move. Notes that `/start-ticket` writes a second marker into the git dir and that each linked worktree needs its own `/start-ticket` (#1576). Notes that the dispatcher and the ticket gate fail closed and need Claude Code 2.1.295 or later for `onFailure` (#1623). | Adopters who use linked worktrees, or who run Claude Code older than 2.1.295. |
| `v5.9.0-to-v5.10.0.sh` | No-op placeholder. v5.10.0 has no per-adopter file or configuration migration. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.10.0-to-v5.10.1.sh` | No-op placeholder. v5.10.1 has no per-adopter file or configuration migration. | Nobody (no-op); exists so the chain walks past this hop. |
| `v5.10.1-to-v6.0.0.sh` | Reports removed agent references, opencode reinstall requirements, and ownership manifest findings. Prints the [v6 guide](#upgrading-to-v600). Changes no files. | Adopters upgrading to v6.0.0. |
| `v6.0.0-to-v6.0.1.sh` | No-op placeholder. v6.0.1 has no per-adopter file or configuration migration. | Nobody (no-op); exists so the chain walks past this hop. |
| `v6.0.1-to-v6.1.0.sh` | Reports the file and line of each use of the four removed skill aliases. Prints the [v6.1.0 guide](#upgrading-to-v610). Changes no files. | Adopters who use `/tickets-batch`, `/spike-close`, `/prototype-close`, or `/approach`. |
| `v6.1.0-to-v6.2.0.sh` | No-op placeholder. v6.2.0 has no per-adopter file or configuration migration. See the [v6.2.0 guide](#upgrading-to-v620) for the trusted folder question. | Nobody (no-op); exists so the chain walks past this hop. |

When a future release adds a migration, this table is the source of truth. The release PR template requires a new row here.

> **Known residual gap (#1105).** The chain between `v1.3.0` and `v4.4.0` (roughly 15 releases, including the v2.x and v3.x majors) still has no migration scripts. It has the same silent-skip failure that this table's `v4.4.0`+ rows fixed. Backfilling has not yet addressed this range. An adopter anchored in that range hits the same "chain refuses, anchor still advances" edge case described above. Backfilling it accurately means checking each release's actual changes rather than assuming no-op. Thus, it remains follow-up work rather than part of #1105's fix.
>
> Also note: `v1.3.0-to-v1.4.0.sh` no longer exists. `v1.4.0` never had a tag. v2.0.0 shipped in its place, so that script was an orphan pointing at a version the chain could never reach. That script is now gone, not renamed. See `.claude/migrations/README.md` § "Orphaned hop scripts" for why.

---

## Upgrading to v6.0.0

v6.0.0 requires four upgrade actions. Review this guide before you update.
The migration reports action items. It does not delete or rewrite user data.

### Before you update

1. Save your local changes.
2. Review the [agent receiver map](#agent-roster-23-to-15).
3. Review custom skills and `agent-routing.yaml` for removed agent names.
4. Check local edits to removed agent and role files.
5. Record your current adapter versions and CI checks.

### How to update from v5.10.1

Run `/update` with the installed v5.10.1 skill first.
That first run uses the v5.10.1 update behavior, not the new default.
The updated files include `v5.10.1-to-v6.0.0.sh` before the migration step runs.
The chain walker matches exact version pairs. It does not map patch versions to minor versions.
The existing `v5.10.0-to-v5.10.1.sh` also connects older installs to this link.

Subsequent `/update` runs use `bin/update-files.sh` and `.claude/ownership-manifest.yaml`.
The manifest assigns an owner class to each file.
Run `/update --plan` to preview those file decisions.
Use `/update --git-merge` for the history merge.
Use `/update --git-merge --rebase` for a history rebase.
`--rebase` alone does not select the history path.

### Agent roster

Eight agent names have no alias. Spawns with these names fail.
Routing keys for those names have no effect.
Use the receivers in [Agent roster: 23 to 15](#agent-roster-23-to-15).
That section also explains conflicts in locally edited agent and role files.

### New CI checks in your repo

These workflows can fail after an update.
A red CI check blocks a merge through `block-merge-on-red-ci.sh`.
Disabling a workflow does not disable that merge gate.
Remove its required-check entry from branch protection when you disable it.
Otherwise, branch protection can wait for a check that no longer runs.

#### Ownership manifest

`.github/workflows/ownership-manifest.yml` runs `bash bin/check-ownership-manifest.sh`.
It fails when a tracked path matches no entry in `.claude/ownership-manifest.yaml`.

Put custom skills in `custom-skills/` and custom handbooks in `custom-handbooks/`.
Put project documents in `projects/`.
These directories already have adopter ownership entries.
For other custom paths, add a narrow glob with `owner: adopter` to the manifest.
Place it before a broader matching glob because the first match wins.
Keep this local manifest edit for future updates.
Run the check again before you open a PR.

To disable this check, disable the ownership manifest workflow in the repository Actions settings.
You can also remove `.github/workflows/ownership-manifest.yml` from your fork.
Future updates can restore a removed workflow. Review each update plan.

#### Docs lint in strict mode

`.github/workflows/docs-lint.yml` runs `node bin/docs-lint.mjs --strict` with Node 22.
Any finding in the selected documents fails the check.
The scope includes README, selected `docs/` pages, roles, and handbooks.
`docs/docs-lint-scope.json` defines the exact scope.

Run the command locally. Correct each reported finding.
For documents outside your published documentation, adjust the `include` or `exclude` patterns in `docs/docs-lint-scope.json`.
See [Docs lint](docs-lint.md) for the rules.

To disable this check, disable the docs lint workflow in Actions settings.
You can also remove `.github/workflows/docs-lint.yml` from your fork.

#### Agent tier map

`.github/workflows/agent-tier-map.yml` runs `bash bin/sync-agent-tiers.sh --check`.
It checks agent and skill declarations against `.claude/harness-models.json`.
An in-place `model:` edit to a framework agent can fail this check.

Restore framework declarations to the tier map values.
Put local model overrides in `agent-routing.yaml` instead.
Move overrides for removed agents to their receiver keys.
Run the check again.

To disable this check, disable the agent tier map workflow in Actions settings.
You can also remove `.github/workflows/agent-tier-map.yml` from your fork.

### Harness adapters

The opencode adapter now uses `.opencode/plugins/apexyard.ts` and `.opencode/apexyard/`.
Run `bash bin/install-opencode-adapter.sh` again.
Restart opencode after installation. The minimum opencode version is 1.3.4.

Gates also cover Cursor shell calls, Codex `apply_patch`, agy tool calls, and omp evaluation.
A command that bypasses a gate in an older adapter can now stop.
Follow the gate's stated remedy.

### Permission deny rules

The permission rules deny reads of `.env*`, private keys, and `.mcp.json`.
They also deny `gh auth token`, `printenv`, and `env` token exposure paths.
Use the documented secrets workflow in [Security](../SECURITY.md).
These rules require no action unless your workflow depends on a denied operation.

### Agent tool limits

Agent `tools:` lists now apply.
A custom workflow cannot assume that every agent has every tool.
Choose the agent whose role permits the operation.
Review custom agent declarations when an operation stops.

### Gates that now block more

- The staging gate recognizes `git add -A` in more command positions.
- Architecture and UI gates read narrowing configuration from the PR base branch.
- Sibling overlay configuration can tighten gates but cannot loosen them.
- Review blocker closure needs a failing regression check.
- Review bodies distinguish new findings from pre-existing findings.
- Overdue security remediation issues block `/release` under the configured security SLA.

SLA means service-level agreement. Here it sets the remediation deadline for a security finding.
These checks need no migration when your workflow already follows the rules.

### New optional configuration keys

Existing overrides remain valid. New keys have defaults.
Review [Project configuration](project-config.md) before you add an override.

- `checks.baseline_*` records base branch health.
- `review_queue` sets queue warnings.
- `merge.approval_quiz` enables approval questions.
- `merge.dependents` declares paths that depend on other paths.
- `merge.rebase_carry_over` controls approval reuse after a verified clean rebase.
- `branch.suggested_template` and `branch.extra_patterns` support custom branch names.
- `disk_budget` controls disk reports and cleanup proposals.
- `security.remediation_sla_days` sets security remediation deadlines.

The tracker registry also accepts an optional milestone.
The old ticket marker location remains readable.

### Deprecated aliases and removal schedule

The following aliases shipped deprecated in v6.0.0. v6.1.0 removed them. See [Upgrading to v6.1.0](#upgrading-to-v610).

| Alias | Replacement |
|-------|-------------|
| `/tickets-batch` | `/task --batch` |
| `/spike-close` | `/spike --close` |
| `/prototype-close` | `/prototype --close` |
| `/approach` | `/tech-design` |

Update custom instructions and skill permissions before v6.1.0.
The replacements need `Skill(task)`, `Skill(spike)`, `Skill(prototype)`, or `Skill(tech-design)` as applicable.

### New CLI (optional)

Existing forks can keep their layout.
Use `apexyard migrate --path keep` to opt into the CLI without moving the fork.
New installs can use the CLI install paths in [Getting started](getting-started.md).

### Platform and tool requirements

The core tools remain git, Bash 3.2 or later, jq 1.6 or later, and gh.
HTML diagram export requires Python 3.9 or later.
The CI docs lint check requires Node 22.
macOS remains supported. Each release requires a manual macOS smoke run.
See [Release smoke](release-process.md#release-smoke-before-the-cut).

---

## Upgrading to v6.1.0

v6.1.0 removes the four deprecated skill aliases that shipped in v6.0.0.
The skill count is now 76.
The migration reports where your files use the old names. It changes no files.

| Removed alias | Replacement |
|---------------|-------------|
| `/tickets-batch` | `/task --batch` |
| `/spike-close` | `/spike --close` |
| `/prototype-close` | `/prototype --close` |
| `/approach` | `/tech-design` |

### What to do

1. Run `/update`. The migration prints the file and line of each old name.
2. Replace each old name with its replacement command.
3. Add `Skill(task)`, `Skill(spike)`, `Skill(prototype)`, or `Skill(tech-design)` to your skill permissions as needed.
4. If you override `/spike`, `/prototype`, or `/task` in `custom-skills`, copy the Modes section from the framework skill into your override. Without it, `--close` and `--batch` do not route.

The migration checks your agent routing files, `custom-skills`, `CLAUDE.md`, and your Claude settings files.
In split-portfolio mode, it also checks the custom-skills folder and the agent routing file that `.claude/project-config.json` names.
It prints locations only, because custom lines can hold private data.

---

## Upgrading to v6.2.0

v6.2.0 has no migration.
The CLI now runs scripts only from an ops repo that you trust.

### What to do

1. Upgrade the CLI first. For Homebrew, run `brew upgrade me2resh/tap/apexyard`. For npx, use the command in [Local-copy updates](#local-copy-updates).
2. In a fork, run `/update`.
3. In a local copy, run `apexyard update --latest` in your terminal. Do not run `/update` from v6.1.0: the older updater refuses this release with `cannot run migration`. When a teammate already committed the new version pin, run `apexyard update` without `--latest`.
4. If you use more than one ApexYard folder, run `apexyard use --trust <dir>` one time for each folder. Include the folder that you used last. Without this step, the first folder can lose its trust when you use the second one. Trust only a folder that you know: the CLI runs its scripts.

The CLI trusts the ops repo that you used last, so most people see no question.
If the CLI names a saved folder that you do not know, run `apexyard use <dir>` with your own ops repo.
In another ApexYard folder, the CLI shows the path and asks you. `start`, `ticket`, `why`, `queue` and `check` ask each time until you do step 4 for that folder.
A script cannot answer. It stops with an error code until you do step 4 for that folder.
See [Start a skill from the terminal](getting-started.md#start-a-skill-from-the-terminal).

---

## Agent roster: 23 to 15

v6.0.0 reduces the agent roster from 23 agents to 15 ([AgDR-0301](agdr/AgDR-0301-agent-roster-15.md), [#2027](https://github.com/me2resh/apexyard/issues/2027)).
[AgDR-0334](agdr/AgDR-0334-bulk-reader-agent.md) adds Sami, the bulk reader.
[AgDR-0353](agdr/AgDR-0353-yak-shaver-agent.md) adds Hallaq, the Yak Shaver, for a current total of 17 agents.
This release does two different things to the eight removed agents:

- It **removes** the eight agent files under `.claude/agents/`. There is no deprecation window for an agent file. A spawn of a removed slug fails from this release.
- It **replaces** the eight role files under `roles/` with redirect stubs. Each stub names its receiver. The release after this one removes the stubs.

No per-version migration script is necessary for an unedited fork. `/update` deletes the removed agent files and writes the stubs.
A fork that edited one of these 16 files must act before `/update`. See § "If your fork edited a removed agent or role file".
The roster map in [AgDR-0301](agdr/AgDR-0301-agent-roster-15.md) § "Roster map" shows where each removed agent went. Rows 16 to 23 name the receiver and the receiver section that holds the moved expertise.

| Removed agent (persona) | Receiver agent (persona) |
|-------------------------|--------------------------|
| `head-of-engineering` (Khalid) | `tech-lead` (Hisham) |
| `head-of-product` (Omar) | `product-manager` (Mariam) |
| `product-analyst` (Hanan) | `product-manager` (Mariam) |
| `head-of-security` (Faisal) | `security-reviewer` (Hakim) |
| `head-of-design` (Maha) | `ui-designer` (Nour) |
| `ux-designer` (Iman) | `ui-designer` (Nour) |
| `head-of-data` (Khalil) | `data-engineer` (Anwar) |
| `data-analyst` (Nadia) | `data-engineer` (Anwar) |

What changes for an adopter:

1. A spawn with `subagent_type` set to a removed slug fails. Use the receiver slug.
2. `agent-routing.yaml` ignores an entry for a removed agent. Move the entry to the receiver.
3. A head-level approval goes to the human approver: the person who records the per-PR merge approval. `.review_markers.human_approver_title` only sets the printed title (default `CEO`). Record each head-level decision in an AgDR or a PR approval comment. No agent approves its own work.
4. "Act as the Head of Product" and the other old titles still activate the receiver.
5. Each removed role file is a redirect stub for one release. The release after it removes the stubs.
   Change any custom link to a removed role file before then.
6. Rex, Hakim, and Tariq keep their review gates. Naqid stays advisory. Hakim keeps read-only tools.

### If your fork edited a removed agent or role file

`/update` stops on these files. Do the steps below before you run it.

**What conflicts.** These 16 paths can conflict:

- `.claude/agents/<slug>.md` for each of the 8 removed slugs. Upstream deletes the file. A local edit plus an upstream delete is a `conflict` in `bin/update-files.sh`.
- `roles/<department>/<slug>.md` for each of the 8 removed roles. Upstream replaces the whole file with a stub. A three-way merge of your edit and the stub does not merge cleanly, so the status is `conflict`.

**What `/update` does.** One conflict stops the whole update. `/update --plan` lists each conflict path. `/update` (and `bin/update-files.sh --apply`) exits 1 and writes nothing. You lose no local edit.
The suggestion that the engine prints for these paths does not apply. It can tell you to set the model in `agent-routing.yaml`, but the routing hook skips a key for an agent file that does not exist. It can tell you to set an option in `.claude/project-config.json`, but no option replaces a role file.
With `/update --git-merge`, the same paths show as modify/delete or content conflicts in the history merge.

**How to resolve.** For each conflict path, choose one of two options:

1. **Keep your edits.** Find the receiver in the table above, or in AgDR-0301 § "Roster map" (rows 16 to 23). Copy your edit into the receiver file. Role content goes into the receiver role file. A `tools`, `model` or wrapper change goes into the receiver agent file. Put role content under the receiver section that the roster map names, for example § "Security posture" in `roles/security/security-auditor.md`. Then do option 2 for the old file.
2. **Accept the removal.** Restore the old file to the last-synced framework version, so that it has no local edit:

   ```bash
   base=$(cat .claude/framework-version)
   git checkout "$base" -- .claude/agents/head-of-security.md   # one path at a time
   ```

   The tag in `.claude/framework-version` is the last-synced framework release. Fetch upstream tags first if the tag is not local. For a removed agent file only, you can delete the file instead. The engine then sees the same state as upstream. Do not delete a removed role file: a missing local file against the new stub is also a conflict.

When no conflict path remains, commit the result and run `/update` again. Then check the receivers:

- Move each `agent-routing.yaml` key for a removed slug to the receiver key. The routing hook does not warn on a removed slug.
- Change each custom link to a removed role file to the receiver before the stubs go.

---

## Common scenarios

### Multi-hop sync (the original motivation)

You forked v1.0.0 six months ago, latest is v1.4.0:

```bash
/update
# → Detects v1.0.0 in the anchor (or prompts you to confirm)
# → Builds chain: v1.0.0→v1.1.0, v1.1.0→v1.2.0, v1.2.0→v1.3.0, v1.3.0→v1.4.0
# → Offers each migration with [Y/n/show-diff/skip-all]
# → Stages all changes
# → Hands you the commit
```

Approve all of them and the chain runs end-to-end. The fork lands on v1.4.0 with every migration applied.

### Missing anchor file (pre-v1.4.0 fork)

If `.claude/framework-version` does not exist, `/update` prompts:

```text
No .claude/framework-version anchor in this fork.
Which release was this fork last aligned with?

  [a] v1.0.0
  [b] v1.1.0
  [c] v1.2.0
  [d] v1.3.0  ← default (most recent before target)
  [e] skip migrations
  [f] abort

Choose [d]:
```

Pick the version you believe your fork is on. If you are not sure: when did you last run `/update`? Check `git log --grep='sync.*upstream' --oneline` for the date and match to a release tag.

If you genuinely do not know, picking `[e] skip migrations` advances the anchor without running any chain steps. That is safe, but you can replay any individual migration later with `bash .claude/migrations/<pair>.sh`.

### Skip migrations (files-only sync)

```bash
/update --skip-migrations
```

Syncs the framework files (merge / rebase as usual) but does NOT run any per-version migration. The anchor file DOES still advance to the new tag, so subsequent runs do not re-offer the same migrations.

Why this exists:

- You want to inspect the new files before running migrations.
- You are in a low-trust environment and do not want shell scripts running.
- You are cherry-picking specific framework files and do not want the wider migration footprint.

Replay later:

```bash
bash .claude/migrations/v1.2.0-to-v1.3.0.sh
```

Each migration is idempotent: safe to re-run any number of times.

### Dry-run (preview)

```bash
/update --dry-run
```

Prints the commit delta AND the planned migration chain. No fetch-after-preview, no migrations executed, no anchor advanced. Use to scope the work before committing.

### One step exits 1 (conflict)

If a migration script reports a conflict (exit code 1), the chain pauses. The anchor does NOT advance. Resolve the conflict manually, usually by hand-editing the file the migration wanted to move/edit. Then re-run `/update`. The chain picks up where it left off.

### `--from-dev` (pre-release sync)

When you use `--from-dev` to pull from `upstream/dev`, the update automatically skips the migration chain. Pre-release work has no release tag to anchor against. The anchor file does NOT advance; `--from-dev` is the only path that leaves the anchor untouched.

---

## When `/update` is not enough: re-forking & keeping your data

Most of the time `/update` is enough. If the fork has drifted so far that the
upgrade produces conflicts across most of the framework, re-fork it. In either
case, protect **your own work**.

One idea makes this easy: everything in your fork is either **the framework** or
**your data**.

- **The framework**: `.claude/`, `workflows/`, `templates/`, `docs/`. Upstream
  owns it; upgrades overwrite it. Let them.
- **Your data**: your registry (`apexyard.projects.yaml`), `onboarding.yaml`,
  `projects/`, `workspace/`, `handbooks/`, and any custom skills. This is what
  must survive.

### Upgrade or re-fork?

Run `/update --dry-run`. A clean or small merge means `/update` is enough.
Conflicts across most of `.claude/`, or a fork PR that touches the whole
framework tree, indicate that the base has drifted too far; re-fork it.

### Re-forking without losing anything

Keep your data somewhere a re-fork cannot reach. **Split-portfolio mode does
exactly that**: `/split-portfolio` moves your data into a separate private repo.
The framework fork thus becomes throwaway: re-fork or upgrade it anytime and your
data never moves.

```bash
/split-portfolio            # one-time migration: every step asks first
/split-portfolio --dry-run  # preview the steps without running them
```

Not split yet? Do it by hand: copy your data out, re-fork `me2resh/apexyard`,
copy it back, then re-add the upstream remote:

```bash
git remote add upstream https://github.com/me2resh/apexyard.git
```

### Seeing your project's tickets show up here?

If `/feature`, `/bug`, or `/task` file tickets against `me2resh/apexyard` instead
of your own repo, your fork predates per-project tracker routing. Run `/update`.
It fixes the routing and turns on leak-protection so private names stay out of
public trackers.

---

## Move an existing fork to the init layout

`apexyard migrate` helps an existing fork adopt the current init layout. It
detects whether the repo is a fork, whether `upstream` exists, and which
version `.claude/framework-version` records. It never deletes, archives, or
force-pushes.

Run it from the fork root:

```bash
apexyard migrate                  # detect + print both paths (no prompt)
apexyard migrate --dry-run        # print actions; change nothing
```

### Path keep: install the CLI only

Use this when the fork stays where it is and you only want the `apexyard` CLI
on your PATH. The repo files do not change. Later updates run through
`apexyard update`.

```bash
apexyard migrate --path keep
# optional: APEXYARD_BIN_DIR=~/.local/bin apexyard migrate --path keep
```

This creates a symlink `${APEXYARD_BIN_DIR:-$HOME/.local/bin}/apexyard` →
`bin/apexyard` when that name is free or already points here. It refuses to
overwrite any other file.

### Path move: new repo, full history, keep upstream

Use this when you want a new empty GitHub repo and a push of every branch
(local and old-fork) and tag. You archive the old fork yourself afterward. The script never archives
or deletes the old remote.

```bash
apexyard migrate --path move --new-repo OWNER/NAME
apexyard migrate --path move --new-repo OWNER/NAME --public   # default is private
```

What it does:

1. Refuses if `OWNER/NAME` already exists.
2. Creates the repo with `gh repo create` (no `--source`, no `--push`).
3. Renames `origin` → `old-fork`, adds the new URL as `origin`.
4. Keeps an existing `upstream`, or adds it from the fork parent.
5. Runs `git push origin --all` (local branches), then pushes each branch that
   exists only on the old fork (`refs/remotes/old-fork/<name>` to
   `refs/heads/<name>`), then `git push origin --tags`. It never uses
   `--force`, `--mirror`, or `--delete`. A remote branch is only as current as
   your last `git fetch` of the old fork.
6. Prints hand-archive steps for the old fork.

### Migration chain

After a path (or with no `--path`), the command prints the chain from the
recorded version to `--target` (or the highest pair in `.claude/migrations`).
Add `--run-migrations` to run each pair in order and write the version anchor.
If the recorded version is `unknown`, set `.claude/framework-version` first.

```bash
apexyard migrate --target v5.7.0
apexyard migrate --path keep --target v5.7.0 --run-migrations
```

---

## Authoring a new migration (framework maintainers)

When cutting a release that introduces a per-adopter change:

1. Create `.claude/migrations/v<current>-to-v<next>.sh`. Use `v1.2.0-to-v1.3.0.sh` as a template. Note the env knobs (`APEXYARD_MIGRATION_PROMPT`, `APEXYARD_MIGRATION_QUIET`), the four-exit-code contract, and the staging-not-committing stance.
2. `chmod +x` the script.
3. Add a row to the "What each migration does" table above.
4. Update `CHANGELOG.md` with a one-line callout that the migration exists.

**Every release ships a migration script: real OR no-op placeholder.** The chain walker refuses to traverse a gap; skipping the placeholder means a v<N-1> adopter cannot reach v<N+1>. The `/release` skill PR template has a checkbox for this.

The contract a migration script honours:

| Requirement | Why |
|-------------|-----|
| Idempotent | Re-running is safe. Guard each mutation on "source present AND target absent". |
| Stages changes, does not commit | Operator owns the commit message. |
| Per-file-class confirmable when touching multiple file types | Matches `/split-portfolio` UX; lets adopters opt in/out at a fine grain. |
| Exit codes 0/1/2 | The chain walker reads them to decide continue / pause / abort. |
| Quiet mode via `APEXYARD_MIGRATION_QUIET=1` | Lets tests suppress chatter. |

What does NOT belong in a migration script:

- Anything needing human judgement on the diff (use the `_lib-detect-deprecated-config.sh` y/n/s offer instead).
- Anything crossing repo boundaries beyond the sibling private repo.
- Anything irreversible without an explicit operator-confirmation prompt.

---

## Related

- `.claude/skills/update/SKILL.md`: the `/update` skill spec.
- `.claude/hooks/_lib-migration-chain.sh`: the chain-walking helper library.
- `.claude/migrations/README.md`: convention reference for migration scripts.
- `docs/agdr/AgDR-0032-update-chain-migrations.md`: design rationale.
- `docs/agdr/AgDR-0007-release-cut-branch-model.md`: the release-cut model the chain depends on.
- `docs/multi-project.md` § "Upgrades: pulling from upstream": the wider sync flow.
