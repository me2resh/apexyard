---
name: status
description: Project snapshot. Covers git state, open PRs + CI, recent merges, in-progress issue. Use `--briefing` for compact form.
allowed-tools: Bash, Read, Grep, Glob
---

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

# /status: Current Status Snapshot

A focused "where am I" view. Where `/inbox` shows what is waiting on you and `/projects` shows portfolio health, `/status` shows the **current state of work**: branch, dirty files, recent commits, open PRs, and the in-progress issue.

## Path resolution

Use `.claude/hooks/_lib-portfolio-paths.sh` to resolve these paths. Read the registry path with `portfolio_registry`. Read the per-project docs directory with `portfolio_projects_dir`. Read the ideas backlog with `portfolio_ideas_backlog`. Source the helper at the top of any bash block that touches those paths:

```bash
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-read-config.sh"
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-portfolio-paths.sh"
registry=$(portfolio_registry)
```

Defaults match today's single-fork layout (`./apexyard.projects.yaml`, `./projects`, `./projects/ideas-backlog.md`). Adopters in split-portfolio mode override the `portfolio.{registry, projects_dir, ideas_backlog}` keys in `.claude/project-config.json`. Do not hardcode literal `apexyard.projects.yaml` or `projects/` paths in bash blocks. The helper resolves the paths for the adopter's mode. See `docs/multi-project.md`.

## Usage

```
/status                       # full report (default)
/status --project example-app # full report scoped to one project
/status --verbose             # full report with extras
/status --briefing            # 4-line "where am I" briefing (slide 6)
/status -b                    # short form of --briefing
```

When `--briefing` (or `-b`) is passed, skip every other section and shell out to `.claude/skills/status/briefing.sh`. The full default `/status` output is unchanged for invocations without the flag.

## Scope

Iterates every project in `apexyard.projects.yaml` (the registry at the root of your ops repo), or a single project if `--project <name>` is passed.

A new portfolio has an empty list. Then print `No project is registered yet. Run /handover <repo> to add your first one.` and skip the per-project sections.

## What it shows

### A. Git state (per project)

```bash
git rev-parse --abbrev-ref HEAD                # current branch
git status --porcelain                         # dirty files
git log --oneline -10                          # last 10 commits
git fetch origin --quiet                       # silently update remote refs
git rev-list --left-right --count origin/main...HEAD  # ahead/behind
```

Output:

```
Branch: feature/GH-42-csv-export
  ↑ 3 commits ahead of origin/main, ↓ 0 behind
  Dirty: 2 files (M src/export.ts, ?? tests/export.test.ts)

Recent commits:
  abc123  feat(#42): scaffold csv writer
  def456  test(#42): csv writer happy path
  9876ab  chore: bump tsconfig target
```

### B. Open PRs in this project

```bash
gh pr list --state open --json number,title,url,headRefName,statusCheckRollup,reviewDecision
```

For each PR, show:

```
#42  feat(#42): CSV export        🟡 review pending   ✅ CI green   https://…
#41  fix(#37): timezone bug       ✅ approved         ❌ CI failed  https://…
```

CI status maps:

- All checks `SUCCESS` → `✅ CI green`
- Any `FAILURE` → `❌ CI failed`
- Any `PENDING` → `🟡 CI pending`
- No checks → `— no CI`

### C. Recently merged PRs

```bash
gh pr list --state merged --limit 5 \
  --json number,title,mergedAt,author,url
```

```
Recently merged:
  #40  chore: bump deps          merged 2h ago by octocat   https://…
  #39  fix(#36): edge case       merged 1d ago by octocat   https://…
```

### D. In-progress issue

The "current" issue is the one whose number matches the current branch (`feature/GH-42-…` → issue #42):

```bash
ISSUE=$(git rev-parse --abbrev-ref HEAD | grep -oE 'GH-[0-9]+|[A-Z]+-[0-9]+' | head -1 | grep -oE '[0-9]+')
gh issue view $ISSUE --json number,title,state,assignees,labels,url
```

Show:

```
In progress: #42 — Add CSV export
  Assigned: @octocat
  Labels:   feature, priority-high
  State:    open
  URL:      https://…
```

If the branch does not carry an issue ID, say so and suggest:

```
No issue ID in the current branch name.
Convention: feature/GH-42-description (or APE-42, ENG-42, etc.)
```

### E. AgDR check

```bash
ls docs/agdr/ 2>/dev/null | tail -3
```

```
Recent AgDRs:
  AgDR-0007-csv-format-choice.md
  AgDR-0006-job-runner.md
```

### F. Workspace warnings

Surface anything unusual:

- Untracked critical files (`.env`, `*.pem`, `*.key`)
- Branch is `main`/`master` but has local commits (you should be on a feature branch)
- More than 20 dirty files (probably forgot to commit)
- Branch is more than 5 commits behind `origin/main` (rebase recommended)

### G. Worktrees

Run the helper once for each locally cloned project in scope.
Also run it once for the ops repo.
Use the helper from the ops repo, passing the clone directory as its argument:

```bash
bash "$ops_root/.claude/skills/status/worktree-report.sh" "$repo_dir"
```

Capture stdout, stderr, and the exit status separately.
The helper prints tab-separated fields with a header: `path`, `branch`, `owner`, `work`, and `ticket`.
Render the rows as a table with Path, Branch, Owner, Work, and Ticket columns.
The helper omits the main working tree.
After exit 0 with only a header, show `Worktrees: none` for that repo.
After exit 2, show `Worktrees: report failed — <stderr>`.
Mark an uncloned project's section as `(workspace not cloned)`.

Owner values are `alive`, `dead`, `unknown`, `none`, or `released`.
Work values are `dirty`, `unpushed`, `preserved`, or `unknown:<reason>`.
`preserved` means every HEAD commit exists on a local remote-tracking ref.
The report does not fetch those refs or check whether a PR merged.
An unknown value preserves uncertainty about the worktree.
Treat a `none` owner as unknown evidence, even when work is `preserved`.

Split indexes report `unknown:split index` and skip status inspection.
The helper detects the setting or shared-index files without opening the index through Git.

This section is read-only.
A `dead` or `none` owner with `dirty` or `unpushed` work needs a human decision.
Never remove, release, or relaunch a worktree from this section.

### H. Disk use

Run the helper once for the whole portfolio and print its one line at the end of the output:

```bash
bash "$ops_root/.claude/skills/status/disk-usage.sh"
```

Example: `ApexYard is using 12.3 GB; 9.1 GB can be reclaimed`.
The helper measures only folders that ApexYard owns: worktrees under `workspace/*.worktrees`, review-copy folders, `.claude/session`, and build output in the project clones.
A worktree or review copy is reclaimable only if all these conditions apply. Its age exceeds `disk_budget.sweep_min_age_days` (default 7). It has no uncommitted, untracked, or stashed work. All its commits are on a remote. Its PR is merged or closed. Review copies come from `review-copy.sh`'s root (`APEXYARD_REVIEW_COPY_ROOT` or `<temp dir>/apexyard-review-copies`) and every folder in `disk_budget.review_copy_roots`. Configured roots ADD to the step-3 root. They never replace it. The age comes from the copy record. The record must identify the repo as `owner/name`; older records without an owner are not reclaimable. Copies with extra worktrees are kept. Review roots must be real directories owned by the current user, without group or world write permission.
When a check is blocked (for example a detached HEAD), the line says `at least X can be reclaimed`.
When the total is above `disk_budget.max_owned_gb` (default 10), the line ends with `(over the N GB budget)`. Step 4 owns the `disk_budget` keys; this helper reads them with built-in defaults.
The helper has a time box of `disk_budget.measure_timeout_seconds` (default 6 when the key is absent). A timeout prints `ApexYard disk use is unknown`. Briefing mode does not run it.
This section is read-only. It never removes anything. Step 4 of me2resh/apexyard#2070 owns the sweep.

## Portfolio output

Run sections A–D and G for each project in the registry.
Include section G for the ops repo under its own header.
Use a per-project header:

```
═══════════════════════════════════════
PROJECT: example-app  (active)
═══════════════════════════════════════

Branch: main
  ↑ 0 ahead, ↓ 0 behind
  Dirty: 0 files

Open PRs: 2
  …

Recently merged: 3
  …

Worktrees:
  | Path | Branch | Owner | Work | Ticket |
  |------|--------|-------|------|--------|
  | … | … | … | … | … |

═══════════════════════════════════════
PROJECT: billing-api  (handover)
═══════════════════════════════════════
…
```

If a project's workspace is not cloned locally, show GitHub data only and mark git sections as `(workspace not cloned)`.

## Verbose mode

`--verbose` adds:

- Full diff stats (`git diff --stat`)
- All open PRs (not just summary)
- All AgDRs from the last 30 days
- CI run history for the current branch

## Output format (one-project view with `--project <name>`)

```
STATUS — example-app — 2026-04-06 09:14
========================================

Git:
  Branch: feature/GH-42-csv-export
  ↑ 3 ahead · ↓ 0 behind · 2 dirty files

Open PRs (1):
  #42  feat(#42): CSV export    🟡 review pending  ✅ CI green   https://…

Recently merged (3):
  #41  fix(#37): timezone bug   merged 2h ago
  #40  chore: bump deps         merged 1d ago
  #39  feat(#35): jwt rotation  merged 2d ago

In progress: #42 — Add CSV export   priority-high   https://…

Recent AgDRs:
  AgDR-0007-csv-format-choice.md

Warnings:
  ⚠ 1 untracked .env.local file (don't commit it)

Worktrees:
  | Path | Branch | Owner | Work | Ticket |
  |------|--------|-------|------|--------|
  | … | … | … | … | … |
```

## Briefing mode (`--briefing` / `-b`)

A compact 4-line "where am I" snapshot: workspace, ticket, branch, role. Designed to answer the orientation question in 2 seconds at the top of a session, instead of running 3 skills (`/projects`, `/inbox`, `/status`). This is the same output produced by `bin/apexyard status` (the CLI shim. See below), so the on-screen view in Claude Code and the shell view stay identical.

Output shape (me2resh/apexyard#182, me2resh/apexyard#1995):

```
Active workspace:  example-app
Active ticket:     #42 — Add CSV export
Branch:            feature/GH-42-csv-export
Role set:          backend ; Waiting on you: 2 PRs, the oldest 3 hours
```

The Role set line appends the human review queue status (me2resh/apexyard#1995). When the tracker is unavailable the suffix reads `; Waiting on you: unknown`. When no PR waits, the suffix reads `; Nothing is waiting for you`. The briefing stays exactly 4 lines. A project list without a project adds the text "No project is registered yet." and the command that registers one. The shipped example projects do not count. The briefing does not show the disk use line, because the measurement is too slow for the briefing.

Behaviour:

| Field | Source |
|-------|--------|
| Active workspace | cwd: `<ops_root>/workspace/<name>/...` → `<name>`; `<ops_root>` exactly → `(ops)`; anywhere else → `(unknown)` |
| Active ticket | The marker of the working tree the cwd is in (`apexyard-ticket` in its git dir, resolved by `.claude/hooks/_lib-active-ticket.sh`). A cwd outside the ops fork and its registered clones has no marker. Format: `#<number> — <title>`. No marker → `(none)` |
| Branch | `git branch --show-current`, run inside the inferred workspace dir (or cwd if no workspace). Detached HEAD or no git repo → `(no branch)` |
| Role set | Active ticket's labels - first match against the canonical list (`backend`, `frontend`, `qa`, `security`, `platform`, `sre`, `data`, `ux`, `ui`, `product`, `tech-lead`, plus the `-engineer` / `-auditor` / `-designer` / `-manager` / `-lead` long forms). No match (or no ticket) -> `<none - inferred per task>`. Followed by `; Waiting on you: N PRs, the oldest X hours` from `_lib-review-queue.sh`. |

Implementation: the logic lives in `.claude/skills/status/briefing.sh` so it is testable in isolation and runnable from a plain shell (no Claude Code dependency). Smoke tests at `.claude/hooks/tests/test_status_briefing.sh`.

When invoked from inside Claude Code as `/status --briefing`, run the helper:

```bash
bash .claude/skills/status/briefing.sh
```

When invoked from a shell as `apexyard status`, the same helper runs via `bin/apexyard` (see § "CLI shim" below).

### Role inference scope

V1 ships **label-based inference only**: (a) on the trigger list in #182. The (b) recent-edits and (c) prompt-history strategies are explicit non-goals for v1. They land in a follow-up ticket if the basic version proves useful.

### CLI shim: `apexyard status`

`bin/apexyard` is a small bash script that exposes briefing mode at the shell:

```bash
# Install (one-time)
ln -s "$(pwd)/bin/apexyard" ~/.local/bin/apexyard

# Use from anywhere inside the fork or any workspace/<name>/ clone
apexyard status
```

The shim searches upward from `$PWD` for the apexyard fork root. It identifies the root from `.apexyard-fork` (split-portfolio v2) OR the legacy `onboarding.yaml` + `apexyard.projects.yaml` pair (v1). Then it runs the same briefing helper. No PATH-shadowing of the `claude` binary, no recursion into Claude Code: pure `bash` end-to-end.

## Rules

1. **Read-only**. Never modify state from this skill
2. **Always show branch + dirty count**: even if everything is clean
3. **Map branch → issue automatically**: saves the user from looking it up
4. **Do not print empty sections**: except git and `Worktrees: none`, which always appear
5. **Multi-project iterates the registry**: not "all repos in the org"
6. **Never fail noisily**: if `gh` is unavailable, show git data and a warning
7. **Always include warnings section if there are any**: silence on dirty `.env` is dangerous

## Related skills

- `/inbox`: what is waiting on you across projects
- `/tasks`: actionable TODOs with URLs
- `/projects`: portfolio table view

---

*Part of [ApexYard](https://github.com/me2resh/apexyard): multi-project SDLC framework for Claude Code · MIT.*

Machine readers can run `disk-usage.sh --json` for one JSON object.
The schema is `apexyard.disk-usage/1`.
Fields are `used_bytes`, `reclaimable_bytes`, `reclaimable_is_lower_bound`, `timed_out`, and `max_owned_bytes`.
Byte counts are integers. Unavailable measurements have null used and reclaimable counts.
The lower-bound flag matches “at least” in text output. The timeout flag matches “measurement timed out”.
The schema string changes its version number only on a breaking change.
