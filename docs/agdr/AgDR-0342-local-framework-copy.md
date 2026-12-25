---
id: AgDR-0342
timestamp: 2026-12-10T18:00:00Z
agent: tech-lead
model: claude-opus-5-5
session: gh2288-local-framework-copy
trigger: user-prompt
status: accepted
category: architecture
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Install the framework as a local copy with one private portfolio repo

> In the context of the 14 Dec 2026 launch, facing an install that puts the whole framework in a repo in the user's account, I decided that `apexyard init` creates a local framework copy with no git remote and one private portfolio repo, and that a teammate joins that portfolio repo with `apexyard init --join`, to achieve a two-repo layout without a fork, accepting that the migration command ships one release later and that team-wide rule and hook overrides wait for a later release.

## Outcome and next action

- Outcome: this record gives one answer to each question in me2resh/apexyard#2288 and the two scope changes of 10 Dec. The scope changes add the join flow, compatibility with three existing layouts, and a migration design.
- Revision 2 answers the architecture review of 10 Dec. It widens the remote guard, defines `update` with no pin, adds the readers outside the grep, and records four owner decisions of 10 Dec 2026: the remote guard, the migration timing, the overrun rule and the rollback rule.
- Next action: build the one PR in § "Build plan". The owner approved the architecture and the eight decisions in § "Decisions for owner approval" on 10 Dec 2026, after two rounds of architecture review.
- Evidence marks: **(O)** means Observed. The author read the code or ran the command at `dev` 0a6844a7. **(I)** means Inferred. A test or a manual run must prove it.

## Glossary

| Term | Meaning in this record |
|------|------------------------|
| Local copy | The framework files on the user's disk, at one release tag. The local copy is a git work tree with no git remote. The user's account holds no copy. |
| Portfolio repo | The user's one private repo. It holds the registry, onboarding, project docs, custom skills, custom handbooks, custom templates, agent routing and the portfolio marker file. |
| Portfolio marker file | `apexyard-portfolio.yaml`, committed at the root of the portfolio repo. It marks the repo as a portfolio repo and holds the version pin. |
| Version pin | The `framework_version` value in the portfolio marker file. Every machine of the team uses this release. |
| Per-machine file | A file that belongs to one machine and never goes to a remote: session state, `.claude/project-config.json`, `.claude/settings.local.json`, custom-skill links, routed agent lines. |
| Ops repo | The repo that receives ops-level tickets, PRs and comments. In the local-copy layout, the ops repo is the portfolio repo. |
| Layout | One of four install shapes: fork, fork plus sibling, one-repo (today's `init`), local copy (new). |
| `origin` reader | Code that finds the current repo from the git `origin` remote. |

## Context

### Owner direction (10 Dec 2026)

- Keep two repos, so that a team can add skills, handbooks and project files without a change to the framework.
- Keep the framework local. Update it locally. Create one private repo for the portfolio only. The sibling layout is the default from now on.
- Install with npx or Homebrew, and update from the same channels.
- Keep the architecture on the website, without a fork. The live page `apexyard.ai/architecture` names five layers: governance, capability, framework defaults, customisation overlay and per-project data. It adds an optional private sibling repo **(O, read on 10 Dec 2026)**. In this record, the local copy holds the governance, capability and framework-defaults layers. The portfolio repo holds the customisation overlay and the per-project data. The layer model does not change. The page text "your-org/apexyard, the public fork you clone" changes in the site repo, which is out of scope.
- A teammate on a new machine links to the company portfolio repo at once, with no setup or onboarding questions.
- Existing fork users keep working. A safe migration path exists.

### Verified facts

| # | Fact | Mark |
|---|------|------|
| 1 | `bin/apexyard-init.sh` (305 lines) clones the framework, renames `origin` to `upstream`, commits `.claude/framework-version`, and runs `gh repo create "$org/$name" "$visibility" --source=. --remote=origin --push`. The default visibility is `--private`. | (O) |
| 2 | `bin/build-release-assets.sh` packs the CLI scripts, `update.sh`, `update-files.sh`, `preflight.sh`, `.claude/hooks/_lib-*.sh` and `VERSION`. It packs no other framework file. | (O) |
| 3 | `npx create-apexyard` installs the CLI under `~/.local/share/apexyard/<tag>/`, links `~/.local/bin/apexyard`, and runs `apexyard init`. With no terminal, it requires `--org` and `--name`. The Homebrew formula installs `bin` and `.claude` under `libexec`. | (O) |
| 4 | `/setup` Step 2a asks the privacy question and reads no repo state. Its option text says that a paid plan allows a private fork of a public repo. `docs/multi-project.md` lines 23 and 39 and `.claude/skills/split-portfolio/SKILL.md` line 44 say the same. That claim is false. | (O) |
| 5 | `/setup` Step 2b seeds eight files in the sibling repo, prints the commit and push command for the operator, and writes the `portfolio` block. Its resume table has a "Reuse `<owner>/<name>`" row. That row runs only after Step 2 and Step 2a. | (O) |
| 6 | `.claude/hooks/_lib-portfolio-paths.sh` resolves the registry, projects, ideas backlog, onboarding, workspace, custom skills, custom handbooks and agent routing from `portfolio.*` keys. `portfolio_resolve_template` reads `custom-templates/` beside the registry. | (O) |
| 7 | `bin/update-files.sh` needs no shared history. It reads blobs from a base ref and a target ref, does a three-way merge for each shipped path, keeps adopter paths and symlink overlays, takes upstream's routed `model:` line, saves local edits under `.claude/session/update-backup/`, and writes the target tag to `.claude/framework-version`. | (O) |
| 8 | `.claude/skills/update/scripts/update.sh` (868 lines) exits when no `upstream` remote exists, exits on a dirty tree, creates a sync branch, and prints "open a sync PR". It does not open the PR itself. | (O) |
| 9 | `apply-agent-routing.sh` rewrites tracked agent files in place. The tree is often dirty after a session start. | (O) |
| 10 | `.gitignore` ignores `onboarding.yaml`, `/agent-routing.yaml`, `.claude/project-config.json`, `.claude/settings.local.json` and `.claude/session/`. It does not ignore `.claude/framework-version`, `.claude/migration-state.tsv` or custom-skill links. | (O) |
| 11 | `.apexyard-fork` is a tracked file in the framework repo. A local copy is an ops-root anchor with no extra step. | (O) |
| 12 | No resolver exists for rule or hook overrides from the portfolio repo. | (O) |
| 13 | `link-custom-skills.sh` declines on `msys*`, `cygwin*` and `win32*`. | (O) |
| 14 | 18 of 24 workflow files have no `github.repository` guard. `auto-tag-on-release-pr-merge.yml` names `github.repository` but does not guard with it. | (O) |
| 15 | 32 files under `.claude` and `bin` match `git grep -l -E 'remote get-url origin\|remote\.origin\.url\|ORIGIN_REPO'`. Six are tests. | (O) |
| 16 | `warn-stale-review-markers.sh` states that gh's ambient default prefers a remote named `upstream` over `origin`. | (O) |
| 17 | `preflight.sh` (`apexyard doctor`) tells the user to run `git remote add upstream https://github.com/me2resh/apexyard.git` when no `upstream` remote exists. | (O) |
| 18 | `_lib-fresh-fork.sh` reads onboarding through `portfolio_onboarding_path`. A real `company.name` gives the state `configured`. A joined machine with a configured portfolio repo skips first-run setup. | (O) |
| 19 | `docs/multi-project.md` § "What this mode trades off" says that cross-machine setup is two clones. `.claude/project-config.json` is gitignored, so each machine writes the `portfolio` block again. | (O) |
| 20 | The last migration script is `.claude/migrations/v5.9.0-to-v5.10.0.sh`. The last release is v6.0.1. | (O) |
| 21 | `bin/_lib-migrate.sh` states "Never deletes, archives, or force-pushes". Its `move` path renames the old `origin` to `old-fork`. | (O) |
| 22 | The CLI `update` command resolves the ops root without the `skills` test. From inside a portfolio clone, it can select the portfolio repo as the ops root. | (O) |
| 23 | The CLI `update` command runs the `update.sh` that ships with the CLI, not the one in the ops root. A v6.0.x CLI runs a v6.0.x `update.sh`, which prints `git remote add upstream` when no `upstream` remote exists. | (O) |
| 24 | `update-files.sh` error text says "Run git fetch upstream --tags". `/report-apexyard-bug` and `/request-apexyard-feature` say "prefer the configured `upstream` remote". | (O) |
| 25 | `block-ambient-tracker-repo.sh` matches only `gh issue` and `gh pr` (its `TRACKER_PATTERN`). `gh api`, `gh label` and `gh release` do not match. | (O) |
| 26 | With zero remotes, gh fails with "no git remotes found". The `GH_REPO` environment variable overrides remote resolution. | (I: the architecture review read `pkg/cmd/factory/remote_resolver.go` in gh 2.46. The owner's manual run step 3 proves it.) |
| 27 | A configured `leak_protection.public_framework_repos` list replaces the shipped default `me2resh/apexyard`. It does not add to it. `block-private-refs-in-public-repos.sh`, `_lib-private-refs-match.sh` and `_lib-leak-remote-visibility.sh` all do this. `auto_detect_upstream` adds the `upstream` slug only when that remote exists. | (O) |

Fact 16, fact 17 and fact 26 together make the main hazard. A local copy with a remote, or a shell with `GH_REPO`, sends an ambient `gh` write to a repo that the user did not name. If that remote is `upstream`, the write goes to the public framework repo. Today's doctor and a v6.0.x `update` tell the user to add that remote.

## Options Considered

### a. Where the local copy sits and where the agent opens

| Option | Pros | Cons |
|--------|------|------|
| **`<parent>/apexyard` beside `<parent>/apexyard-portfolio`. The agent opens in the local copy. The portfolio is an additional directory.** | Same shape as today's fork plus sibling. `.claude/settings.json` hooks load. `write-rule-excludes.sh` already adds the portfolio directory permission (O). | Two folders on disk. |
| Agent opens in the portfolio repo | One folder to open | Framework hooks do not load from `.claude/settings.json`. Every hook path changes. |
| Local copy inside the package-manager prefix | One copy for all users of the machine | A CLI upgrade replaces the prefix and wipes per-machine files. Homebrew owns that folder. |

### b. Where per-machine files live

| Option | Pros | Cons |
|--------|------|------|
| **Inside the local copy, ignored by `.gitignore` or by the copy's `.git/info/exclude`** | Existing hooks read these paths today (O). No path change. | Each machine writes them once. Join does that. |
| A per-user config folder outside the local copy | Survives a delete of the local copy | Every hook and skill path changes. Too large for the launch. |

### c. One framework version per team

| Option | Pros | Cons |
|--------|------|------|
| **Version pin in the committed portfolio marker file** | One reviewed change moves the team. A joiner reads it. | Each machine runs `apexyard update` after the pin moves. |
| No pin. Each machine follows the latest release. | No file | Two teammates can run different gates on the same PR. |
| Pin in a per-machine file | Simple | The team cannot see or review it. |

### d. What `apexyard update` does with no framework repo

| Option | Pros | Cons |
|--------|------|------|
| **Fetch the target tag from the framework URL, run the existing file engine (`update-files.sh --apply`), then move HEAD to the tag with `git reset --mixed`** | Reuses the tested three-way engine (fact 7). Keeps local edits, overlays, routed agents and per-machine files. HEAD names the release. | One new script of about 120 lines. |
| `git stash`, `git checkout <tag>`, `git stash pop` | Short | No ownership classes. No security confirmation for gate files. A conflict leaves a stash that a new user cannot read. |
| Re-download the whole release and copy files | No git needed | Loses local edits with no merge. |

### e. Overriding rules and hooks

| Option | Pros | Cons |
|--------|------|------|
| **Post-launch. For the launch, a local edit in the local copy stays per machine. The file engine keeps it, and it asks for confirmation on a gate file.** | No new resolver. The engine already does this (O). | An override is not shared with the team. |
| A `custom-rules/` and `custom-hooks/` resolver in the launch | Team-wide override | Touches the trust chain of every hook. Not safe in two days. |

### f. How a teammate joins

| Option | Pros | Cons |
|--------|------|------|
| **In the launch: `apexyard init --join <owner/repo>`, an early "new or join" question, and a join offer when the typed name is an existing portfolio repo** | Owner requirement. Reuses the init plumbing. Asks no company questions. | About half a day of build and tests. |
| Out of the launch. A teammate runs two clones and `/setup`. | No build | `/setup` asks company questions again (fact 5, fact 19). The owner rejected this. |

### g. Migration from the three existing layouts

| Option | Pros | Cons |
|--------|------|------|
| **Design now, build `apexyard migrate --to local-copy` in the next minor release** | Keeps the launch path small. Existing installs keep working (§ h). | A fork user waits one release for the tool. |
| Build the migration tool in the launch PR | One release | Adds about two days and a second security review. It does not fit before 13 Dec. |

### h. Does the one-repo layout stay

| Option | Pros | Cons |
|--------|------|------|
| **Yes, behind `apexyard init --one-repo`. The fork layout stays documented and supported.** | No existing user breaks. The old tests stay valid with one flag. | Three layouts stay supported. |
| Remove it | Less code | Breaks scripts and docs that call `init` today. |

### i. Where ops-level tickets live and how `origin` readers resolve the ops repo

| Option | Pros | Cons |
|--------|------|------|
| **The local copy has no git remote. The framework URL is in local git config (`apexyard.source`). The ops repo is the portfolio repo, from one resolver `ops_repo`. The layout comes from the config key `install.layout`.** | gh finds no remote in the local copy, so an ambient write fails (I). The gates see an empty `origin` and fall to their strict branch (audit below). No gate logic changes for the three old layouts. | A skill must pass `--repo` for an ops ticket. Today some skills rely on ambient gh. |
| Keep an `upstream` remote in the local copy, as init does today | `update.sh` works unchanged | gh prefers `upstream` (fact 16). An ambient write goes to the public framework repo. Rejected. |
| Name the portfolio repo as the local copy's `origin`, push disabled | All 32 readers resolve the portfolio with no change | A remote whose history does not match the tree. `git fetch origin` pulls unrelated history. Drift and default-branch logic can misread it. Rejected. |
| Set `GH_REPO` to the portfolio repo in the agent environment | Every ambient gh call goes to the portfolio | Also overrides gh inside `workspace/<project>` clones. A PR for a project goes to the portfolio. Rejected. |
| Layout from a marker file, or from "no remote" | No config key | A marker file cannot carry the slug. "No remote" also matches a broken fork. Rejected. |

### j. Custom skills on Windows

| Option | Pros | Cons |
|--------|------|------|
| **Post-launch. Today's decline message stays (fact 13).** | No change | A Windows user copies a custom skill by hand. |
| Copy instead of link on Windows in the launch | Works on Windows | Copies go stale. Needs a sync design. |

## Decision

### a. Local copy location and agent start

Chosen: **`<parent>/apexyard` (local copy) beside `<parent>/apexyard-portfolio` (portfolio clone)**. `<parent>` defaults to the current directory. `--dir` changes it. The agent opens in the local copy. `write-rule-excludes.sh` adds the portfolio directory to `.claude/settings.local.json`. This is the fork-plus-sibling shape without the fork.

### b. Per-machine files

Chosen: **inside the local copy, never committed, never in the package-manager prefix**.

- `.claude/project-config.json` (gitignored) holds `install.layout: "local-copy"`, the `portfolio.*` paths and `portfolio.repo: "<owner>/<name>"`.
- `.claude/settings.local.json` and `.claude/session/` stay gitignored.
- Init writes `.git/info/exclude` in the local copy for `.claude/framework-version`, `.claude/migration-state.tsv`, `.claude/memory/MEMORY.md`, and each custom-skill link name. A per-clone exclude does not change the shared `.gitignore`, so a fork can still commit `.claude/framework-version`.
- Git config `apexyard.source` in the local copy holds the framework URL. The default is `https://github.com/me2resh/apexyard.git`. The existing `APEXYARD_FRAMEWORK_URL` environment variable overrides it for tests.
- The CLI saves the local copy path with the existing `apexyard use` store (`~/.config/apexyard/ops-root`).

A CLI upgrade replaces only the prefix. It never touches the local copy **(I, from fact 3)**.

### c. Version pin

Chosen: **the portfolio marker file**. Init writes it. Join reads it. Update reads it and, on request, writes it.

```yaml
# ApexYard portfolio marker. Commit this file. Put no secrets here.
schema: 1
framework_version: v6.1.0
```

- The minimum pin for the local-copy layout is the first release that ships this design (expected v6.1.0). An older release has no `install.layout` support in its hooks. Init, join and update refuse a lower pin with a clear message.
- The file holds no framework URL. A file in a shared repo must not redirect where every machine downloads its gates from. A mirror is a post-launch item.
- A SessionStart warning (in `check-framework-drift.sh`, which `dispatch-session-start.sh` runs) names a mismatch between `.claude/framework-version` and the pin. It does not move the local copy.
- A portfolio repo can have no marker file. Example: a repo made by `/setup` Step 2b before this release. Then the team has no pin. Each machine keeps its current version until a person runs `apexyard update --to` or `--latest`. That command creates the marker file (§ d).
- A pin bump is a normal PR in the portfolio repo, under that repo's own review gates. The docs recommend branch protection on the portfolio repo. The framework does not enforce it.

### d. `apexyard update` in the local-copy layout

Chosen: **a new script `bin/apexyard-copy-update.sh`**. The CLI `update` command and the top of `update.sh` hand off to it when `install.layout` is `local-copy`. `update.sh` keeps its fork and one-repo path unchanged.

1. Resolve the local copy with the `skills` test (fixes fact 22).
2. Refuse when the local copy has any git remote. Print the `git remote remove` command. Never print `git remote add`.
3. Read the pin from the portfolio clone's working tree. Print the path and the commit. Run `git -C <portfolio> fetch --quiet origin`. Warn when the marker file on the remote default branch names another version than the working tree. The fetch does not change the working tree.
4. Select the target:
   - With a pin and no flag, the target is the pin.
   - With no marker file and no flag, the target is the current version. The command prints the latest release and the `--latest` command, then exits 0.
   - `--to vX.Y.Z` and `--latest` select another release. They write the pin, and create the marker file when it is absent.
5. Stop when the target is lower than the minimum pin. Stop when a migration script exists between the two versions. None exists after v5.10.0 (fact 20).
   - Revision for v6.2.0 (me2resh/apexyard#2330): a script with the exact line `# migration-kind: no-op` does not stop the update. A fork needs a script for each release, so a stop on each script would block every local copy.
6. Fetch the target tag only: `git fetch --depth 1 --no-tags <apexyard.source> +refs/tags/T:refs/tags/T`.
7. Run `update-files.sh --apply --repo <copy> --target refs/tags/T`. The engine keeps per-machine files, overlays and local edits. It asks before it keeps a local edit to a gate file.
8. Only when the engine exits 0, run `git reset -q --mixed refs/tags/T`. HEAD names the release. The work tree is unchanged. A local edit shows as a modification. Engine exit 1 (conflict) and exit 3 (security confirmation missing) write nothing **(O: engine header)**. The command stops and leaves HEAD where it was.
9. When step 4 wrote the pin, print the commit and PR commands for the portfolio repo. Do not commit or push. The review of a framework upgrade is that pin-bump PR.
10. Tell the user to start a new agent session. SessionStart applies agent routing and custom-skill links again **(O: the engine header says so)**.

Text fixes in the local-copy layout. No message tells the user to add a remote:

- `update.sh` hands off to `apexyard-copy-update.sh` before its `upstream` check.
- The `update-files.sh` error text says "run `apexyard update`" when `install.layout` is `local-copy`.
- `/report-apexyard-bug` and `/request-apexyard-feature` read the slug from `apexyard.source` when `install.layout` is `local-copy`. They still target the public framework repo with an explicit `--repo`, which is their purpose.

A shipped v6.0.x CLI cannot change (fact 23). Its `update` prints the old hint. The SessionStart check and the `gh` block in § i cover a user who follows it. The docs say to use a CLI at the pin or later.

Discovery of the latest release uses `git ls-remote --tags --refs` and the existing version sort in `bin/_lib-version.sh`. Release candidates are skipped.

### e. Rule and hook overrides

Chosen: **post-launch**. Known gap: a team cannot share a rule or hook override from the portfolio repo. A per-machine local edit works and survives an update.

### f. Join (required for launch)

Chosen: **`apexyard init --join <owner/repo>`**, plus an early question in interactive init: "Create a new private portfolio repo, or join one that your company already has?".

Join steps. Steps 1 to 6 only read. Nothing is written before step 7.

1. Check tools and the GitHub login (`gh auth status`).
2. Check access: `gh repo view <owner/repo> --json nameWithOwner,isPrivate,defaultBranchRef`. On failure, print the message below and exit 2.
3. Stop when `isPrivate` is false. A public portfolio repo exposes project names.
4. Check the portfolio signal: `gh api repos/<owner/repo>/contents/apexyard-portfolio.yaml`. Fallback for a portfolio repo made before this release: both `apexyard.projects.yaml` and `onboarding.yaml` exist on the default branch. Stop when neither signal exists.
5. Select the version: the pin, or the CLI's own release when the fallback signal matched. Stop when the version is lower than the minimum pin. Warn when the CLI is older than the pin, and print the upgrade command.
6. Check both target folders:
   - `<parent>/apexyard` must be absent, or empty. Otherwise stop and name `--dir`.
   - `<parent>/<repo-name>` must be absent, empty, or a clone whose `origin` names the same repo. Otherwise stop and name `--dir`.
7. Clone the portfolio repo to `<parent>/<repo-name>`, or reuse the matching clone.
8. Create the local copy at `<parent>/apexyard` at the selected tag, with no remote.
9. Write the per-machine files in § b. Run `write-rule-excludes.sh` and `bin/install-git-hooks.sh` in the local copy.
10. Verify. `portfolio_validate` must pass. `fresh_fork_state` should print `configured`. When it prints `fresh`, the portfolio repo still has placeholder onboarding values. Join then warns that the owner has not finished `/onboard`, and continues. This is a warning, not a failure.
11. Open the agent in the local copy with no `/onboard`.

Cleanup when step 7, 8, 9 or 10 fails:

- Remove each folder that this run created. Keep each folder that existed before the run.
- Remove the saved ops-root entry only when this run wrote it.
- Never change the portfolio repo on GitHub.
- Print the step that failed and the command to run again.

Join never writes to the portfolio repo and never asks company or onboarding questions.

No-access message (exit 2). "Nothing was created" covers the user's folders and ApexYard config. The npx package cache is outside that promise.

```text
apexyard init: cannot read <owner/repo> as <login>.
The repo does not exist, or your GitHub account has no access to it.
Ask a repo admin to add <login>, then run the same command again.
Nothing was created.
```

Existing-name offer. When the typed new-repo name already exists and has the portfolio signal, interactive init asks "Join it instead? [Y/n]". With no terminal, init exits 2 and prints the `--join <owner/repo>` command. When the repo exists without the signal, today's "already exists" message stays.

After a join, only personal steps remain: `apexyard doctor` for the login check, the optional `/tutorial`, and a clone of each project the person works on. `apexyard start <ticket>` already prints the clone command when a clone is missing (O).

### g. Migration (design now, build next release)

Chosen: **`apexyard migrate --to local-copy`, built and released in the next minor release after the launch**. **Owner decision, 10 Dec 2026.** The migration criterion moves off #2288. No ticket is filed now. The design below is binding on that build.

"Safe" means all of these rules. The owner's proposal is confirmed with three corrections, marked "Correction".

1. The owner starts it. Nothing runs it on its own.
2. `--dry-run` is the default. The dry run prints what it creates, copies, moves and leaves alone. `--apply` runs the plan.
3. It never deletes, archives, force-pushes or rewrites history. Correction: it also never writes inside the old install. It does not rename remotes, change git config, or commit there. The `move` path of today's `_lib-migrate.sh` renames `origin` (fact 21), so the new path does not reuse that step.
4. Portfolio data goes only to a repo that the tool checked as private, just before the first push.
5. Local edits: it runs `update-files.sh --drift` in the old install. It carries a skill or agent edit into an overlay with the existing `--rescue` plan. It applies every other edit (a rule or hook edit) to the new local copy as a per-machine edit and lists it as "not shared with the team". It saves every edit as a patch under the new local copy's `.claude/session/migration-backup/`. Nothing drops without a line in the report.
6. Work in flight: it refuses on a dirty tree (other than routed agent lines), an active-ticket marker, a review or approval marker, or an unpushed branch in a workspace clone. It names each item.
7. Correction: it requires the old install to be at the CLI's release first. It tells the user to run `apexyard update` in the old install. Then each local edit applies to the same base.
8. A stop part-way leaves the old install working and untouched. Going back means opening the old folder again. The tool records each finished step in `.claude/session/migration-progress` in the new local copy. A re-run reads that file and checks each finished step before it skips it:
   - A created portfolio repo must still exist and be private. The re-run reuses it.
   - A portfolio clone must have an `origin` that names that repo. The re-run reuses it.
   - A data commit that is already on the remote is not pushed again.
   - A step whose check fails stops the re-run with the step name. The re-run never deletes a result of an earlier run.
9. Correction: workspace clones stay in the old install. The tool does not move a git repo with worktrees. The verify step lists each registered project that has no clone yet in the new layout.
10. Verify: the registry, projects, onboarding, workspace directory, custom skills, custom handbooks, custom templates and agent routing resolve. `portfolio_validate` passes. `fresh_fork_state` prints `configured`.
11. Tests: one from each starting layout (fork, fork plus sibling, one-repo), on Linux CI.
12. Not done: the tool does not clean the history of a public fork that already holds private names. `/split-portfolio` rewrites history by design and stays a separate, explicit step.

Per starting layout:

| Start | Portfolio repo | Data step |
|-------|----------------|-----------|
| Fork | New private repo, or an existing one checked private | Copy adopter-owned paths from the ownership manifest into the portfolio clone. Commit. Push after the private check. |
| Fork plus sibling | The existing sibling repo | No data copy. Add the portfolio marker file and print the commit command. |
| One-repo | New private repo, or an existing one checked private | Same as fork. The old private repo stays as it is. |

Interim path for the launch. A fork-plus-sibling user can run `apexyard init --join <owner>/<sibling> --dir <new-parent>` (I). The join fallback signal matches that sibling. The sibling has no marker file, so the team has no pin. Each machine stays at its joined version until a person runs `apexyard update --latest`. That command creates the marker file in the portfolio working tree for a normal PR (§ d step 4). The old fork folder stays untouched. Local edits do not move. `apexyard doctor --drift` in the old folder lists them.

### h. Old layouts

Chosen: **the fork, fork-plus-sibling and one-repo layouts stay supported**. `apexyard init --one-repo [--private|--public]` keeps today's behaviour. `--public` is valid only with `--one-repo`. No update changes a layout. Nothing forces a move. The fork path stays documented (#1885).

### i. Ops repo resolution

Chosen: **no remote in the local copy, plus one resolver**.

Layout detection: the key `install.layout` in `.claude/project-config.json`. Value `local-copy` selects the new layout. An absent key means one of the three old layouts. Init and join write the key. Add `install` to `_override_only_keys` in `.claude/project-config.defaults.json`.

Resolver: `ops_repo` in a new `.claude/hooks/_lib-ops-repo.sh`. Hooks source libraries from `.claude/hooks/`, and the release archive already packs `.claude/hooks/_lib-*.sh` (fact 2). `bin/_lib-repo-resolve.sh` sources it.

```text
ops_repo [<ops_root>]
  install.layout != local-copy:
    print the origin slug of <ops_root>        (today's behaviour)
    return 1 when no origin exists
  install.layout == local-copy:
    the local copy has any git remote          return 1
    GH_REPO is set                             return 1
    slug := .portfolio.repo                    return 1 when empty
    root := dirname(portfolio_registry)
    origin of root must name slug              return 1 when it does not
    slug in leak_protection.public_framework_repos
      (default me2resh/apexyard)               return 1
    print slug
```

Each return 1 prints one line that names the key or the path to fix. No caller falls back to ambient gh after a return 1.

Ops tickets: in the local-copy layout, ops-level tickets, PRs and comments go to the portfolio repo. A skill that files an ops ticket passes `--repo "$(ops_repo)"`. A skill that cannot resolve it stops and asks.

Unsafe state: in the local-copy layout, the local copy has a git remote, or `GH_REPO` is set. With zero remotes and no `GH_REPO`, gh itself fails on an ambient command (fact 26).

Hard guards for the launch. **Owner decision, 10 Dec 2026:** block `gh` without a repo, SessionStart warns, doctor fails. Work that does not use gh continues.

1. `gh` block. `block-ambient-tracker-repo.sh` gets a new branch that runs before its `gh issue|pr` filter (fact 25). It blocks every `gh` command with no `--repo` or `-R` in these cases:
   - The local copy has a git remote, and the command runs at the local-copy root.
   - `GH_REPO` is set, in the hook environment or in the command text, and the command runs in any directory of a local-copy session.

   The message names `--repo <portfolio.repo>` and the fix (remove the remote, or unset `GH_REPO`). Only these commands pass without a repo:
   - `gh auth`, `gh help`, `gh version` and `gh --version`.
   - `gh api`, only when no placeholder token appears anywhere in the command text, in the path or in a `-f`, `-F`, `--field` or `--raw-field` value. gh 2.46 fills both placeholder forms (`placeholderRE` in `pkg/cmd/api/api.go`, read by the architecture review). Each of these tokens blocks: `{owner}`, `{repo}`, `{branch}`, `:owner`, `:repo`, `:branch`, and any other `{name}` token.

   Guard 1 reads only the command text. A shell alias, a shell function, a variable such as `$GH`, a script, or a gh extension that ignores `--repo` can get past it. The backstops are `ops_repo` (guard 2) and the SessionStart check (guard 3). This is the framework's guardrail model: a guard catches honest mistakes. It is not a security boundary.
2. `ops_repo` returns 1 in the unsafe state (resolver above).
3. SessionStart. `check-framework-drift.sh` warns in the unsafe state and names the fix.
4. Doctor. `preflight.sh` (`apexyard doctor`) in the local-copy layout checks `apexyard.source` instead of `upstream`. It fails in the unsafe state and prints the fix. It never suggests `git remote add upstream` in this layout (fact 17).
5. Update. `apexyard-copy-update.sh` refuses in the unsafe state (§ d step 2).
6. Public list. The three leak-check readers (fact 27) always add the slug from `apexyard.source` to the public list. They do this whether or not a configured list exists. The framework repo then stays public-class in the local copy, where no `upstream` remote exists.

#### Audit of the 32 `origin` readers

Columns:

- "Local copy today" is the behaviour of today's code when the checkout has no `origin`.
- "Old layouts" covers fork, fork plus sibling and one-repo. Each of those has an `origin` remote, so the no-origin branch never runs there.

| # | File | Uses `origin` for | Local copy today | Change | Fail-closed in local copy | Old layouts |
|---|------|-------------------|------------------|--------|---------------------------|-------------|
| 1 | `.claude/agents/code-reviewer.md` | PR repo when the skill passes no `{repo}` | `REPO` empty. `pr_base_repo` returns 1 (O). | None | Yes | Unchanged |
| 2 | `.claude/agents/security-reviewer.md` | Same as 1 | Same as 1 (I: same snippet) | None | Yes | Unchanged |
| 3 | `.claude/agents/solution-architect.md` | Same as 1 | Same as 1 (I: same snippet) | None | Yes | Unchanged |
| 4 | `.claude/hooks/_lib-extract-pr.sh` | Scope `gh pr view` to the checkout's repo | Falls to ambient `gh pr view`. gh finds no remote and returns empty (I). | None | Yes (I) | Unchanged |
| 5 | `.claude/hooks/_lib-pr-repo.sh` | `git_origin_repo` slug for the cross-repo guard | Returns 1 (O) | None | Yes. `validate-pr-create.sh` then drops the upstream fallback (O). | Unchanged |
| 6 | `.claude/hooks/_lib-private-refs-match.sh` | Origin identity exemption | No exemption. Upstream empty. A configured public list replaces the default (fact 27). | Always add the `apexyard.source` slug to the public list (guard 6) | Yes, stricter | Unchanged. Only the local copy has `apexyard.source`. |
| 7 | `.claude/hooks/block-ambient-tracker-repo.sh` | Allow ambient gh when the ticket repo equals `origin` | Blocks only `gh issue` and `gh pr`, and only with an active ticket (O) | Add guard 1 | Yes after change | Unchanged. The branch runs only for `local-copy`. |
| 8 | `.claude/hooks/check-framework-drift.sh` | Skip the notice in the framework source clone | Runs the drift check (O) | Add the pin-mismatch warning and guard 3 for `local-copy` | Not a gate (warn only, owner decision) | Unchanged |
| 9 | `.claude/hooks/check-private-refs-runtime.sh` | Origin identity exemption, upstream in the public list | No exemption (O) | Always add the `apexyard.source` slug to the public list (guard 6) | Yes, stricter | Unchanged |
| 10 | `.claude/hooks/require-active-ticket.sh` | Review scratch-clone exemption needs an `origin` | Applies only to temp clones, not the local copy (O) | None | Yes | Unchanged |
| 11 | `.claude/hooks/require-orbit-slice-for-ticket.sh` | Ticket target when no `--repo` | `repo` empty, exit 0 (O) | None. Reader 7 blocks the ambient command first. | Yes, through reader 7 | Unchanged |
| 12 | `.claude/hooks/validate-pr-create.sh` | Tracker repo fallback, cross-repo guard | Tracker repo empty, ticket lookup skipped (O). `gh pr create` has no remote to use (I). | None | Yes (I). The local copy has no branch to push. | Unchanged |
| 13 | `.claude/hooks/verify-commit-refs.sh` | Tracker repo for commit references | Warns and skips (O) | None | No (warn and skip). A commit in the local copy cannot reach a remote. | Unchanged |
| 14 | `.claude/hooks/warn-stale-review-markers.sh` | PR lookup | Skips (O) | None | Not a gate (warn only) | Unchanged |
| 15 | `.claude/skills/approve-architecture/SKILL.md` | PR repo fallback | `pr_base_repo` returns 1 (O) | None | Yes | Unchanged |
| 16 | `.claude/skills/approve-design/SKILL.md` | PR repo fallback | Same as 15 (I: same snippet) | None | Yes | Unchanged |
| 17 | `.claude/skills/approve-merge/SKILL.md` | PR repo fallback | Text says "parse origin". It does not say what to do with no origin (O). | Add: with no `origin`, stop and ask. Never use ambient gh. | Yes after change | Text only. No behaviour change, because `origin` exists. |
| 18 | `.claude/skills/explain-pr/SKILL.md` | Repo for a read-only explanation | No repo. Read-only. | None | Not a write | Unchanged |
| 19 | `.claude/skills/setup/SKILL.md` | Check the sibling clone's `origin` | Reads the portfolio clone, which has an `origin` (O) | Step 2a reads repo state first (§ Build plan step 7) | Yes | Step 2a asks once, after it reads the state |
| 20 | `.claude/skills/start-ticket/SKILL.md` | Bare ticket number resolves against `origin` | "If there is no origin, stop and ask" (O) | Add: in `local-copy`, offer `ops_repo` as the default answer | Yes | Unchanged |
| 21 | `bin/_lib-migrate.sh` | Rename `origin` when it moves a fork | Not reached | Refuse `apexyard migrate --path` in `local-copy` | Yes after change | Unchanged |
| 22 | `bin/_lib-repo-resolve.sh` | Match a registry entry by `origin` | No match. Prompts for a project (O). | Source `_lib-ops-repo.sh` | Yes | Unchanged |
| 23 | `bin/apexyard-check.sh` | Prefer the current tree | Uses the registry clone (O) | None | Yes | Unchanged |
| 24 | `bin/apexyard-disk-sweep.sh` | Owner of a project worktree | Reads project clones, not the local copy (O) | None | Not a write to a tracker | Unchanged |
| 25 | `bin/apexyard-init.sh` | Cleanup check for the new repo | One-repo path only (O) | Becomes the `--one-repo` path. New default in a new script. | Not reached | Unchanged behind `--one-repo` |
| 26 | `bin/record-origin-verified-public.sh` | Prove a public `origin` for the exemption | Prints "exemption is OFF", exit 1 (O) | Skip it in `local-copy` (setup Step 7c and update) | Yes, stricter | Unchanged |
| 27 | `.claude/hooks/tests/test_apexyard_init.sh` | Test fixture | Not applicable | Add `--one-repo` to existing calls | Not applicable | Proves the one-repo layout |
| 28 | `.claude/hooks/tests/test_block_reviewer_repo_mutation.sh` | Test fixture | Not applicable | None | Not applicable | Proves no regression |
| 29 | `.claude/hooks/tests/test_check_private_refs_push.sh` | Test fixture | Not applicable | None | Not applicable | Proves no regression |
| 30 | `.claude/hooks/tests/test_extract_repo_fork_scoping.sh` | Test fixture | Not applicable | None | Not applicable | Proves the fork layout |
| 31 | `.claude/hooks/tests/test_review_copy.sh` | Test fixture | Not applicable | None | Not applicable | Proves no regression |
| 32 | `.claude/hooks/tests/test_verify_commit_refs_cwd.sh` | Test fixture | Not applicable | None | Not applicable | Proves no regression |

#### Readers outside the grep

The audit above covers only what the fact 15 pattern finds. Two more searches found more readers: `git grep -l 'remote get-url upstream'` and `git grep -l 'gh repo view --json nameWithOwner'`.

| File | Reads | Local copy today | Change | Fail-closed in local copy | Old layouts |
|------|-------|------------------|--------|---------------------------|-------------|
| `.claude/hooks/block-private-refs-in-public-repos.sh` | `upstream` slug, added when `auto_detect_upstream` is true | Adds nothing, so a configured list can drop the framework repo (fact 27) | Guard 6 | Yes after change | Unchanged |
| `.claude/hooks/_lib-leak-remote-visibility.sh` | `upstream` slug as public-class | Same as above (O) | Guard 6 | Yes after change | Unchanged |
| `.claude/hooks/block-agent-routing-drift.sh` | `@{upstream}`, then `upstream/main`, then `HEAD` as the baseline | Falls to `HEAD`, which is the release tag (O: header lines 21 and 22) | None | Yes | Unchanged |
| `.claude/hooks/validate-pr-create.sh`, `.claude/hooks/verify-commit-refs.sh` | `upstream` ticket fallback | No fallback (O) | None | Yes | Unchanged |
| `.claude/hooks/_lib-hook-drift.sh` | `upstream` presence | Returns 0 (O) | None | Not a gate | Unchanged |
| `.claude/skills/preflight/preflight.sh` | `upstream` URL | Tells the user to add `upstream` (fact 17) | Guard 4 | Yes after change | Unchanged |
| `.claude/skills/update/scripts/update.sh` | `upstream` remote | Exits with the add hint (fact 8) | Hand-off before the check (§ d) | Yes after change | Unchanged |
| `bin/update-files.sh` | Error text only | Says "git fetch upstream" (fact 24) | Layout-aware text (§ d) | Not a gate | Unchanged |
| `.claude/skills/report-apexyard-bug/SKILL.md`, `.claude/skills/request-apexyard-feature/SKILL.md` | `upstream` slug, canonical fallback | Falls back to `me2resh/apexyard` with an explicit `--repo` (O) | Read `apexyard.source` in `local-copy` (§ d) | Yes. The public target is their purpose. | Unchanged |
| `.claude/hooks/block-merge-on-red-ci.sh` | Ambient `gh repo view` when no `--repo` | gh fails, so the gate blocks (I: the architecture review read it) | None | Yes | Unchanged |
| `.claude/skills/pr-status/SKILL.md` | Ambient `gh repo view` for a bare number | gh fails (fact 26). Read-only. | Add: in `local-copy`, ask for `owner/repo#N` | Not a write | Text only |
| `.claude/skills/codify-rule/SKILL.md` | Ambient `gh repo view` for `--pr <N>` | gh fails (fact 26). Read-only. | Add: in `local-copy`, ask for `owner/repo` | Not a write | Text only |

In the unsafe state, guard 1 blocks every ambient `gh repo view` above before gh runs.

Private-name checks: an ops write goes to the portfolio repo. That repo is not in the public list, so the check does not treat it as public (O, readers 6 and 9). A write to the public framework repo is still scanned. Join and init refuse a public portfolio repo, so "private" stays true.

Old-layout compatibility summary. Each changed reader adds a branch that runs only when `install.layout` is `local-copy`, or adds text for the no-`origin` case. The old layouts always have `origin`. The existing suites for the fork, one-repo and private-name tests stay unchanged, except the `--one-repo` flag in reader 27. `/onboard` writes onboarding through `portfolio_onboarding_path` in every layout (O).

### j. Custom skills on Windows

Chosen: **post-launch**. Known gap. The decline message stays.

### Release packaging

- `bin/build-release-assets.sh` adds `apexyard-init-local.sh`, `apexyard-copy-update.sh` and `_lib-local-copy.sh` to the archive list. `.claude/hooks/_lib-ops-repo.sh` is packed by the existing glob.
- `packaging/npm/create-apexyard/bin/create-apexyard.js` accepts `--join` in place of `--org` and `--name` in its no-terminal check.
- The archive does not carry the framework. Init and update fetch the framework tag with git from the framework URL. Archive size stays the same.
- The Homebrew formula needs no change (I).

### Workflows (fact 14)

In the local-copy layout, no framework file goes to the user's account. The 18 unguarded workflows do not run there. The portfolio seed holds no workflow. The risk is gone for new installs. It stays for fork and one-repo installs, as today. A guard sweep is on the post-launch list.

## Consequences

- A new user gets one private repo and a local copy. Nothing of the framework goes to the user's account.
- A teammate joins in one command and answers no company questions.
- Ops tickets go to the portfolio repo. A skill that relied on ambient gh in the ops folder now stops and asks in the local-copy layout. That is safer, but some flows gain one question.
- In the unsafe state (a remote in the local copy, or `GH_REPO`), every gh command without a repo is blocked. Work that does not use gh continues.
- An upgrade is one reviewed PR in the portfolio repo (the pin bump), then `apexyard update` on each machine.
- A local edit to a framework file stays on one machine. Team-wide overrides wait for the post-launch resolver.
- Team memory (`.claude/memory/MEMORY.md`) stays per machine in the local copy. It is not shared through the portfolio repo yet.
- Existing installs keep working. A fork user waits one release for the migration tool.

## Build plan (one PR, about three days)

Every step adds tests in the same step. The PR closes #2288 only after the owner's approval in the UI.

| Step | Work | Files | Size |
|------|------|-------|------|
| 1 | Ops-repo resolver and layout read | `.claude/hooks/_lib-ops-repo.sh` (new), `bin/_lib-repo-resolve.sh`, `.claude/project-config.defaults.json` | 0.25 day |
| 2 | Shared local-copy library: create the local copy at a tag with no remote, set `apexyard.source`, write `.git/info/exclude`, write per-machine config, read and write the pin, check the portfolio signal | `bin/_lib-local-copy.sh` (new) | 0.5 day |
| 3 | New default init: "new or join" question, create path (private repo, nine seed files including the marker, commit and push by the user's CLI after a private check), existing-name join offer | `bin/apexyard-init-local.sh` (new), `bin/apexyard` (dispatch, usage text, `update` with the `skills` test), `bin/apexyard-init.sh` (`--one-repo` entry only) | 0.5 day |
| 4 | Join path (§ f), with all checks before the first write and the cleanup rules | `bin/apexyard-init-local.sh` | 0.35 day |
| 5 | Local-copy update (§ d): remote refusal, no-pin behaviour, behind-remote warning, reset only on engine exit 0, hand-off, layout-aware text | `bin/apexyard-copy-update.sh` (new), `.claude/skills/update/scripts/update.sh` (hand-off at the top), `.claude/skills/update/SKILL.md`, `bin/update-files.sh` (error text only) | 0.35 day |
| 6 | Guards 1 to 6 (§ i), refuse old migrate, skip origin proof | `.claude/hooks/block-ambient-tracker-repo.sh`, `.claude/hooks/check-framework-drift.sh`, `.claude/skills/preflight/preflight.sh`, `.claude/hooks/block-private-refs-in-public-repos.sh`, `.claude/hooks/_lib-private-refs-match.sh`, `.claude/hooks/check-private-refs-runtime.sh`, `.claude/hooks/_lib-leak-remote-visibility.sh`, `bin/_lib-migrate.sh`, `bin/record-origin-verified-public.sh` call sites | 0.5 day |
| 7 | `/setup` Step 2a reads state first: skip the question in `local-copy`, read `gh repo view --json visibility,isFork` in a fork or one-repo. Fix the private-fork claim. | `.claude/skills/setup/SKILL.md`, `.claude/skills/split-portfolio/SKILL.md`, `docs/multi-project.md` | 0.1 day |
| 8 | Skill text: ops tickets use `ops_repo`, approve-merge stops with no `origin`, start-ticket offers `ops_repo`, pr-status and codify-rule ask for the repo, framework-issue skills read `apexyard.source` | `.claude/skills/start-ticket/SKILL.md`, `.claude/skills/approve-merge/SKILL.md`, `.claude/skills/pr-status/SKILL.md`, `.claude/skills/codify-rule/SKILL.md`, `.claude/skills/report-apexyard-bug/SKILL.md`, `.claude/skills/request-apexyard-feature/SKILL.md`, the shared "Resolve the target repo" text in `feature`, `task`, `bug`, `idea` | 0.15 day |
| 9 | Packaging | `bin/build-release-assets.sh`, `packaging/npm/create-apexyard/bin/create-apexyard.js` | 0.1 day |
| 10 | Docs: install, layouts, join, update, pin bumps with branch protection, known gaps | `docs/getting-started.md`, `docs/multi-project.md`, `docs/upgrading.md`, `docs/architecture/apexyard-container.md`, `README.md` install section | 0.25 day |

Total: about 3.0 working days of build for one engineer.

Overrun rule. **Owner decision, 10 Dec 2026:**

1. First cut the existing-name join offer (§ f) and trim step 10 to the install and join pages. `init --join` and the new-or-join question stay.
2. If the build is still late, the launch uses the v6.0.x install.

### Tests (Linux CI only)

All tests use a local bare repo as the framework URL and the existing `APEXYARD_GH` stub. No test calls the network. No macOS runner runs.

| Test file (new unless named) | Proves |
|------------------------------|--------|
| `test_local_copy_init.sh` | The local copy has no remote. `apexyard.source` is set. gh log holds one `repo create <org>/apexyard-portfolio --private` and no `--source`. Nine seed files are committed. Config keys and the directory permission exist. State is `fresh`. |
| `test_local_copy_join.sh` | Happy path asks no onboarding question and ends `configured`. Placeholder onboarding ends with a warning, not a failure. No access exits 2 and creates no folder. Public repo, non-portfolio repo, low pin and an occupied `<parent>/apexyard` each refuse before any write. A failure at step 8 removes only the folders that the run created. The existing-name offer prints `--join` with no terminal. |
| `test_local_copy_update.sh` | Per-machine files have the same hash before and after. A routed agent line and a local edit survive. HEAD is at the target tag. With no marker file and no flag, the version stays and the command exits 0. `--latest` with no marker file creates it and does not commit. A low target refuses. A remote in the local copy refuses. An engine conflict leaves HEAD where it was. A stale local pin prints the behind-remote warning. |
| `test_local_copy_gates.sh` | `ops_repo` returns the portfolio slug. It returns 1 for a missing key, a mismatched clone, the public framework slug, a remote in the local copy and a set `GH_REPO`. In the unsafe state, guard 1 blocks `gh issue create`, `gh label create` and `gh release list` with no repo, and lets `gh auth status` and an explicit `--repo` pass. Three `gh api` cases block: the brace form in the path (`gh api repos/{owner}/{repo}/labels`), the colon form in the path (`gh api repos/:owner/:repo/issues -f title=x`), and a placeholder in a field value (`gh api graphql -F owner={owner} -f query=x`). A `gh api user` call with no placeholder passes. `GH_REPO` blocks from a directory other than the local-copy root. With a configured public list, a write to the framework repo that names a registered private project is still blocked (guard 6). SessionStart warns and doctor fails in the unsafe state. |
| `test_apexyard_init.sh` (changed) | Today's one-repo layout, behind `--one-repo` |
| `test_install_channel.sh` (changed) | The archive holds the new files. The npm launcher accepts `--join` with no terminal. |
| Existing fork, sibling and private-name suites | Old layouts are unchanged |

Manual macOS proof by the owner, on a clean user account:

1. `npx create-apexyard`, then create. Check that the account has one new private repo.
2. Homebrew install, then `apexyard init --join` with a second GitHub account.
3. `gh issue create` with no `--repo` in the local copy fails with "no git remotes found" (proves fact 26). Then `GH_REPO=x/y gh issue list` in the local copy is blocked by guard 1.
4. `apexyard update --latest` against a test tag.

## Sequencing decision

**Owner decision, 10 Dec 2026: the launch release holds the new install, join and old-layout compatibility. The migration tool ships in the next minor release after the launch.** The migration criterion moves off #2288. No ticket is filed now.

- A new user on 14 Dec needs the new install. An existing user keeps working with no move.
- The migration tool needs about 2 days of build and 1 day of review, including a security review. It writes to a new repo and reads local edits from the old install.
- The launch docs name the interim join path for fork-plus-sibling users (§ g).

## Rollback after publish

**Owner decision, 10 Dec 2026: fix forward.**

- New installs go back to the last good release. The owner moves the npm `latest` dist-tag. We revert the Homebrew tap formula.
- Users who already installed get a fixed patch release.
- The v6.0.x fallback in the overrun rule applies only before the npm publish. After the publish, this rollback rule applies.

## Post-launch list

1. `apexyard migrate --to local-copy` (§ g).
2. Team-wide rule and hook overrides from the portfolio repo.
3. Custom skills on Windows.
4. `github.repository` guards on the 18 unguarded workflows, for fork and one-repo installs.
5. Team memory in the portfolio repo.
6. A framework mirror URL in the portfolio marker file, with a trust check.
7. Signature or attestation check of the fetched release tag (follows the AgDR-0276 follow-up).
8. Add the portfolio repo slug to the private-name scan list.
9. Migration scripts that run against the portfolio repo, for a future release that ships one.

## Decisions for owner approval

The owner approved all eight decisions on 10 Dec 2026.

1. The local copy sits at `<parent>/apexyard` beside `<parent>/apexyard-portfolio`, with no git remote. The agent opens in the local copy.
2. Per-machine files stay in the local copy, gitignored or excluded. The local copy is never in the package-manager prefix.
3. A committed portfolio marker file holds the team's version pin. A framework upgrade is a pin-bump PR in the portfolio repo.
4. `apexyard update` in the new layout fetches one tag and runs the existing three-way file engine.
5. The ops repo is the portfolio repo, from `ops_repo`. The layout comes from `install.layout`. In the unsafe state (a remote in the local copy, or `GH_REPO`), every gh command without a repo is blocked, SessionStart warns and doctor fails. The guard part is an owner decision of 10 Dec 2026.
6. Join is in the launch: `apexyard init --join`, the early question, and the existing-name offer. The existing-name offer is the first cut on overrun (owner decision, 10 Dec 2026).
7. Fork, fork-plus-sibling and one-repo stay supported. One-repo moves behind `--one-repo`.
8. The migration tool follows the safety rules in § g and ships in the next minor release after the launch (owner decision, 10 Dec 2026).

## Risks

- Riskiest: ops-write safety in the local copy. With no remote and no `GH_REPO`, gh fails by itself (fact 26). In the unsafe state, guard 1 blocks every gh command without a repo, and SessionStart and doctor name the fix. A user can still bypass a shell-text guard on purpose. The guards stop honest mistakes. The owner's manual run step 3 proves fact 26.
- A shipped v6.0.x CLI prints the old `upstream` hint (fact 23). It cannot change. The guards cover a user who follows it.
- Schedule: one PR touches install, update, seven hooks and libraries, and doctor. It needs Rex and a security review. More than one blocking round moves the release past 13 Dec. Then the overrun rule applies. The v6.0.x fallback works only before the npm publish.
- The file engine has run only on forks and one-repo installs. A shallow local copy is a new input (I). `test_local_copy_update.sh` covers it.

## Artifacts

- Ticket: me2resh/apexyard#2288
- Related records: AgDR-0021, AgDR-0190, AgDR-0252, AgDR-0274, AgDR-0275, AgDR-0276
