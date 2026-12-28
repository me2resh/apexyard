# Project Config

`.claude/project-config.defaults.json` contains the framework defaults. A fork
can create `.claude/project-config.json` to override selected keys. Both files
live in `.claude/`, so the ticket-first hook does not block these edits. See
`.claude/rules/workflow-gates.md` for the exemption.

Related: apexyard#109 introduced this scheme; apexyard#107, #111, #112, #113, #114, #115 all read from it.

## Files

| File | Who maintains | Purpose |
| --- | --- | --- |
| `.claude/project-config.defaults.json` | apexyard upstream | Shipped defaults. Do not edit in a fork: upstream syncs via `/update`. |
| `.claude/project-config.example.json` | apexyard upstream | Tracked template. Copy it to `project-config.json` to activate. Carries the framework repo's own pre-push dog-fooding as a worked example. |
| `.claude/project-config.json` | fork owner | Overrides. Optional. **Gitignored and untracked upstream**: keep it that way. |

### Why git does not track the real file (apexyard#1031)

This follows the `onboarding.example.yaml` and `onboarding.yaml` pattern.
Upstream tracks the example so it can improve it. The real file stays local.

Before #1031, the framework tracked `project-config.json` and listed it in
`.gitignore`. Git does not ignore a file that it already tracks. A checkout
could therefore overwrite a fork's local configuration. For a split portfolio,
that could remove the `portfolio` block and break path resolution. The private
content was not in git, so history could not restore the file.

**If you have an existing fork that committed this file**, run `git rm --cached .claude/project-config.json` once. It leaves the file on disk and lets the ignore entry finally apply. Back the file up first if it holds a `portfolio` block: it is not recoverable from git.

#### Resolving the `/update` conflict: use `--cached`, or you lose the file

If you sync before doing the above, the merge hits a modify/delete conflict, because upstream deleted the file while your fork modified it:

```
CONFLICT (modify/delete): .claude/project-config.json deleted in upstream
and modified in HEAD. Version HEAD of .claude/project-config.json left in tree.
```

Git leaves your version on disk, so **you have lost nothing yet**. The trap is the resolution. "Accept upstream's deletion" is the natural reading, and the obvious command for it destroys your config:

| Resolution | Effect |
|---|---|
| `git rm .claude/project-config.json` | ❌ removes it from the index **and from disk**: your `portfolio` block is gone, and it was never in git to restore from |
| `git rm --cached .claude/project-config.json` | ✅ removes it from the index only; the file stays on disk and the ignore entry now applies |

Always use `--cached` here. Back the file up first regardless: this is the same unrecoverable loss described above, reached by a different route.

### Why the framework's own `pre_push` is in the example, not the defaults

The defaults file would be the obvious home, and it is the wrong one. `_lib-read-config.sh` merges with `jq -s '.[0] * .[1]'`. Thus, an adopter who defines no `pre_push` of their own **inherits whatever the defaults file ships**. This would mean every fork running apexyard's repo-specific commands on push, including its own `test_subpack_extraction.sh`. `pre_push.commands` in the defaults therefore stays `[]`, and `.claude/hooks/tests/test_project_config_untracked.sh` guards that it stays that way.

## Merge semantics

Objects merge recursively. Override values win scalar conflicts. Arrays replace
the inherited array as a whole. An override containing only
`"portfolio": {"registry": "custom"}` keeps other object members such as
`portfolio.stale_days`. An override of `ticket.bootstrap_skills` replaces that
array. The shared config reader gets this behavior from `jq -s '.[0] * .[1]'`.

**A warning names the entries that an array override drops (#1369).**
An override array that omits entries the matching default array carries
merges exactly as documented above. The override still wins, unchanged.
`_lib-read-config.sh` also prints one advisory `WARN:` line to stderr. It
prints the line on the first read of that override in a session. The line
names the key and every dropped entry. Without a session ID, the cross-process cache has no key
to read or write, so the warning prints again in every new process. This
never blocks and never changes the merged value. It only makes an
otherwise-silent drop visible. It applies only to a key that has a default
array in `.claude/project-config.defaults.json`.
`migration_paths`, `migration_label`, `ui_paths`, `ui_paths_exclude`,
`design_paths`, `design_paths_exclude`, and `architecture_paths` have no
entry in `.claude/project-config.defaults.json` at all: their hook holds
the built-in default in code, not JSON. A drop against one of those produces
no advisory drop warning from the shared reader. The scoped gate guards below
reject loosening values independently. See AgDR-0167 and #1401 for the reader gap.

### Path keys in a PR that changes the config (AgDR-0310)

The merge gates for UI and design artifacts read `ui_paths`, `ui_paths_exclude`,
`design_paths` and `design_paths_exclude` from your local config. This stays
true for a PR that does not change `.claude/project-config.json`.

A PR may change that file. The gates then read the narrowing settings from the
base branch copy, not from the PR. The base copy sets the exclusions and the
path lists. A `ui_paths` or `design_paths` list in the PR can only add
patterns.

If the base copy is absent or unreadable, the gate uses the built-in default
paths with no exclusions. It prints one `NOTE:` line to stderr.
The sibling overlay restrictions below apply after the gate resolves the base copy.

GitLab: the gates do not read the base copy for a GitLab merge request. A
merge request that changes the config uses the built-in default paths with no
exclusions.

### Sibling overlay gate settings can only tighten (#2127)

Project configuration keeps its existing replacement and exclusion behavior.
The optional sibling overlay file is `<overlay root>/.claude/project-config.json`.
The overlay root is the private portfolio repo that holds `custom-templates/`,
resolved as the parent of `portfolio_registry`. An in-fork registry is not an overlay.
Single-fork adopters have no overlay layer.

First resolve defaults and project configuration as before. Then compare each
scoped overlay value with that resolved project value. Apply tightening values.
Ignore a loosening value in full and print one stderr line that names the
setting and overlay file. Missing overlay values preserve the project value.
All other configuration keys ignore the overlay in this change.

| Setting | Safe direction in the overlay layer only |
| --- | --- |
| `design_paths` | Keep every resolved project entry and add covered patterns. |
| `design_paths_exclude` | Remove entries from the resolved project exclusion list. |
| `ui_paths` | Keep every resolved project entry and add covered patterns. |
| `ui_paths_exclude` | Remove entries from the resolved project exclusion list. |
| `gates.<name>.mode` | Raise or retain the resolved project mode: `off` < `observe` < `enforce`. |

Comparisons use literal array entries. Equivalent regex patterns do not replace
an existing entry. A rejected overlay value leaves the resolved project value intact.
The architecture hook reads `design_paths`; it does not read `architecture_paths`.
Production gates remain outside the mode allowlist until code registers them.

When a PR changes project configuration, the gate still reads the base copy as
described above. Head path lists can still add coverage. The overlay file is
outside the PR repo, so the gate always reads it from disk. The overlay comparison uses
that resolved base value, including any added head coverage.
See [AgDR-0315](agdr/AgDR-0315-overlay-tighten-only.md).

## Schema (v1)

This example shows selected defaults. Later examples show overrides.

```json
{
  "_schema_version": 1,

  "ticket": {
    "prefix_whitelist": ["Feature", "Slice", "Bug", "Chore", "Refactor", "Testing", "CI", "Docs", "Spike", "Prototype", "Investigation", "Migration", "Idea"],
    "label_priority_scheme": "P0,P1,P2,P3"
  },

  "branch": {
    "type_whitelist": ["feature", "fix", "refactor", "chore", "docs", "test", "spike", "prototype", "ci", "build", "perf", "sync"],
    "extra_patterns": [],
    "suggested_template": ""
  },

  "commit": {
    "type_whitelist": ["feat", "fix", "refactor", "test", "docs", "chore", "style", "perf", "build", "ci", "revert", "spike", "prototype", "sync"]
  },

  "pr": {
    "title_type_whitelist": ["feat", "fix", "docs", "style", "refactor", "perf", "test", "build", "ci", "chore", "revert", "release", "spike", "prototype", "sync"]
  },

  "qa": {
    "pre_merge_offer": "ask"
  }
}
```

### Key meanings

| Key | Used by | Purpose |
| --- | --- | --- |
| `ticket.prefix_whitelist` | `/feature`, `/task`, `/bug`, (future) validate-issue-structure.sh | Bracketed title prefixes accepted for tickets (`[Feature]`, `[Chore]`, …). |
| `ticket.label_priority_scheme` | `/feature`, `/bug`, `/task`, (future) batch skill | Comma-separated priority label scheme. Teams using `P0/P1/P2/P3` vs. `priority-p0/priority-p1/…` configure here. |
| `branch.type_whitelist` | `validate-branch-name.sh` | Acceptable branch-name prefixes (`feature/`, `fix/`, …). |
| `branch.extra_patterns` | `validate-branch-name.sh` | Extra whole-name shapes the branch gate accepts. The default list is empty. A project that turns on convoys adds the convoy ref shape (AgDR-0336). See [Tracker-native branch names](#tracker-native-branch-names-branchextra_patterns). |
| `branch.suggested_template` | `/start-ticket` (`_lib-branch-suggest.sh`) | Template for the branch name `/start-ticket` suggests. Empty by default (today's `<type>/<TICKET-ID>-<slug>` shape). Tokens: `{type}`, `{id}`, `{title_slug}`. See [Suggested branch template](#suggested-branch-template-branchsuggested_template). |
| `commit.type_whitelist` | `validate-commit-format.sh` | Conventional-commit types for commit subjects. |
| `pr.title_type_whitelist` | `validate-pr-create.sh`, `pr-title-check.yml` (CI) | Conventional-commit types for PR titles. |
| `external_contributions` | `validate-pr-create.sh` | Repositories you contribute to but do **not** govern. See below. |
| `build.isolation` | `.claude/rules/isolated-builds.md`, `/fan-out`, build agents | Selects build isolation for the whole ops fork. Default: `worktree`. See [Build isolation](#build-isolation-buildisolation) and [AgDR-0210](agdr/AgDR-0210-build-isolation-setting.md). |
| `review_identity` | `tracker_review_submit` in `_lib-tracker.sh` | Opt-in GitHub App identity for `gh` reviews. Default `kind` is `operator`. See [Reviewer GitHub App](#reviewer-github-app-review_identity) and [AgDR-0235](agdr/AgDR-0235-reviewer-github-app.md). |
| `review_markers.extra_review_agents` | `_lib-review-markers.sh` (`review_caller_class`), `block-reviewer-repo-mutation.sh`, `block-reviewer-ci-wait.sh`, `warn-review-marker-write.sh`, `require-active-ticket.sh`, `auto-code-review.sh`, `limit-reviewer-writes.sh` | Adds exact review types. See [Add your own review agent types](hooks-fail-closed.md#add-your-own-review-agent-types). |
| `qa.pre_merge_offer` | `/code-review` | Controls the advisory pre-merge QA offer after Rex approves. Default: `ask`. |
| `merge.rebase_carry_over` | `block-unreviewed-merge.sh`, `/approve-merge` (`rex_approval_carries_over`) | When `true`, a clean rebase carries the Rex and human approval markers over. Default: `true`. Set `false` to accept only base-merge carry-over. See [AgDR-0330](agdr/AgDR-0330-rebase-carry-over-and-change-fingerprint.md). |
| `merge.dependents` | `/approve-merge` (`merge_refresh_required`) | Optional map from a path glob to the globs that depend on it. A base change on one side of a pair, with a PR file on the other side, requires the branch update. Default: `{}`. |
| `merge.approval_quiz` | `/approve-merge` | When `true`, runs the opt-in comprehension check before the CEO marker write. Default: `false`. Pass `--quiz` for one run. See [Approval quiz](#approval-quiz-mergeapproval_quiz). |
| `merge.convoy.enabled` | `/approve-merge` (`convoy_evidence_accepts`) | When `true`, the behind check can accept convoy evidence. Default: `false`. The pass path stays closed. |
| `merge.convoy.workflows` | `/approve-merge` (`convoy_evidence_accepts`) | Workflow file names in the full CI lane. Default: `[]`. An empty list never accepts evidence. |
| `merge.convoy.pr_scoped_checks` | `/approve-merge` (`convoy_evidence_accepts`) | Required check names that run only on a pull request. The evidence check skips them. Default: `[]`. |
| `merge.convoy.max_age_minutes` | `/approve-merge` (`convoy_evidence_accepts`) | Maximum age of an evidence record, in minutes. Default: `180`. An older record does not accept. |
| `merge.convoy.ci_timeout_minutes` | Convoy CI wait | Maximum wait for one convoy CI round, in minutes. Default: `90`. |
| `merge.approval_window.repos` | `block-unreviewed-merge.sh` (`approval_window_gate`), `/approve-window` | Repos that an approval window can cover. Default: `[]`. The opt-in cannot open a window. See [Approval window](how-to/approval-window.md) and [AgDR-0341](agdr/AgDR-0341-approval-window.md). |
| `leak_protection.public_framework_repos` | `check-private-refs-*.sh`, `block-private-refs-in-public-repos.sh` | Known-public `owner/repo` slugs. Origin identity is exempt when origin matches an entry. |
| `leak_protection.origin_verified_public` | `check-private-refs-staged.sh`, `check-private-refs-runtime.sh` | Exact origin `owner/repo` slug recorded by `/setup` or `/update` after `gh` confirms visibility is PUBLIC. Hooks stay offline and fail closed when this key is missing or does not match origin. See AgDR-0190. |

### Tracker-native branch names (`branch.extra_patterns`)

Some trackers name branches themselves. Jira's **Create branch** action
produces `<KEY>-<number>-<summary-slug>` with no `type/` prefix. Jira uses
that exact name to link the branch (and its PR) back to the ticket. Renaming
it to `{type}/{TICKET-ID}-{description}` breaks the link, so the adopter either
loses the integration or works around the hook.

`branch.extra_patterns` holds extra shapes the gate accepts:

```json
{
  "branch": {
    "extra_patterns": ["^(ABC|JIRA)-[0-9]+-[a-z0-9]+(-[a-z0-9]+)*$"]
  }
}
```

- Each entry is an extended regex (ERE) matched against the **whole** branch
  name, not a substring.
- A match passes the gate. No match falls through to the normal
  `type/` rule, unchanged.
- The default list is empty.
- A project that turns on convoys adds the convoy ref shape (AgDR-0336). `/convoy` refuses to run until it does.
- The hook checks every entry before it matches any. A bad entry fails
  **closed**: the hook blocks and names it. An entry is bad when it is an
  invalid regex, is not a string, or holds a newline. A value that is not an
  array is bad too. A malformed list never widens the gate by accident.
- Write portable POSIX ERE, such as `[0-9]`. Do not use `\d` or backreferences.
  The hook uses the grep on the machine, and BSD grep (macOS) and GNU grep
  (Linux) differ on those. A backreference pattern can also run for a long
  time on BSD grep. The hook ignores an empty-string entry.
- A broad pattern such as `.*` turns off the branch-name check for every branch
  that reaches this key. That choice belongs to the adopter. Protected-branch
  rules, trunk names and `orbit/` records checks still apply first.
- The gate reads this key only from the ops fork's `.claude/project-config.json`.
  It applies to every managed project that session pushes to. A pattern for one
  project's tracker also accepts that shape in the others.
- The array replaces the default array.
- A project that turns on convoys includes the convoy pattern in its own array.

This key relaxes the branch-**name** check only. Every other gate still
applies: ticket first, secrets, commit format, PR title, review and merge
approval. See me2resh/apexyard#2083.

### Suggested branch template (`branch.suggested_template`)

`/start-ticket` writes a `suggested_branch` into the ticket marker. By default
it is `<type>/<TICKET-ID>-<slug>`, with the slug capped at 40 characters.
Some trackers name branches themselves: Jira's **Create branch** action
produces `<KEY>-<number>-<summary-slug>`, and that exact name is what keeps the
branch linked to the ticket. Set a template to suggest that shape instead:

```json
{
  "branch": {
    "suggested_template": "{id}-{title_slug}"
  }
}
```

Tokens:

| Token | Value |
| --- | --- |
| `{type}` | Branch type, guessed from the title prefix. `[Feature]` and `[Feat]` give `feature`. `[Bug]` and `[Fix]` give `fix`. `[Test]` and `[Testing]` give `test`. `[Docs]`, `[Chore]`, `[Refactor]`, `[CI]`, `[Spike]`, `[Prototype]` and `[Perf]` give the lowercase word. Any other prefix gives `feature`. |
| `{id}` | The TICKET-ID the skill resolved (`GH-123`, `ABC-123`, …). |
| `{title_slug}` | Kebab-case slug of the **full** title, stopwords trimmed from the edges, no length cap. |

- The key is empty by default, so the built-in shape stays the same.
- Both routes use the same builder. `bin/apexyard-start-ticket` builds the
  suggestion on the headless route. `active_ticket_write_from_file` builds it
  on the Write fallback when the fields file leaves `suggested_branch` out.
- `{title_slug}` has no length cap. The 40-character cap belongs to the built-in
  default only, because the point of a tracker-native name is to match the
  tracker's own slug.
- An unknown token, or a rendered name that is not a valid git ref, makes the
  helper write a warning to stderr. The helper then returns the built-in shape.
  `suggested_branch` is a suggestion, not a gate, so a template typo must not
  stop a ticket from starting.
- A template that produces a tracker-native shape also needs a matching
  `.branch.extra_patterns` entry, or `validate-branch-name.sh` blocks the push.

See me2resh/apexyard#2083.

### `external_contributions`: repos you contribute to but do not govern

An upstream open-source project you send PRs to has its own `CONTRIBUTING.md`
and its own tracker. Applying this framework's PR-title convention to a PR
aimed at it refuses a PR that is correct for its destination. Before
me2resh/apexyard#1448, there was no way to say so.

List those repositories as `owner/name` slugs:

```json
{
  "external_contributions": ["openfga/vscode-ext", "openfga/sdk-generator"]
}
```

For a listed repository, `validate-pr-create.sh` does not apply the
`type(TICKET): description` title convention, and prints a one-line note
saying why.
It also skips the branch ticket ID, required body sections, and Closes/Refs requirement for external contributions.
All other checks still apply.

Three properties worth knowing:

- **Empty by default.** The exemption is opt-in. A fork that never sets the key
  behaves exactly as it did before.
- **The registry wins.** If a listed repository is also a managed project, the
  exemption does not apply. Otherwise adding a governed repo to this list would
  quietly disable title validation for work that the framework intends to govern.
- **Convention only.** This relaxes a *convention* check. Leak protection,
  secret scanning, and every security control stay unchanged. They arguably
  matter more here, since these repositories are usually public.

### Open with watch

Set `watch.on_open` to `true` to start `/watch` when you type `apexyard` alone. The default is `false`.

Each look uses a little of your plan. Thus, only your own `.claude/project-config.json` in the ops repo can turn the setting on.
The CLI ignores the value in each of these places:

- `.claude/project-config.defaults.json`.
- The file `.claude/project-config.json` in the private portfolio repo.
- A personal file that Git tracks, or that is a symbolic link. The CLI prints a line about it.
- A `.claude` folder that is a symbolic link. The CLI prints a line about it.

Git cannot see a folder that another program shares, for example a cloud drive. Keep the personal file out of a shared folder.

See [AgDR-0354](agdr/AgDR-0354-one-word-opens-apexyard.md).

### Pre-merge QA offer

Set `qa.pre_merge_offer` in `.claude/project-config.json` to one of these values:

| Value | After Rex approves |
| --- | --- |
| `ask` | Ask whether Salim should verify the PR before merge. This is the default. |
| `always` | Run Salim on the PR branch before requesting merge approval. |
| `never` | Skip the offer. Run QA after merge through the existing `qa` label. |

With `ask`, a `no` answer keeps the existing post-merge QA flow. An invalid value falls back to `ask`.
With `always`, a ticket with no acceptance criteria produces INCOMPLETE and stops before merge approval.
A Rex re-review after a branch update offers QA again according to this setting.

The offer does not grant merge approval or create a merge gate. Only the human-invoked `/approve-merge` records approval and merges.
Salim posts a SHA-stamped result on the PR with evidence for every acceptance criterion.

Reuse a complete pre-merge QA PASS only when its stamped SHA matches the merged PR's final head SHA, or carries over to it.
This is the PR head commit when it merged (the MR head SHA on GitLab).
A PASS stamped with an earlier head counts only when `rex_approval_carries_over` returns `true` from that head to the final head (AgDR-0330).
Accept reports only from the repository owner, a member or a collaborator, or the account that posted the Rex review.
On GitHub, verify `author_association` of `OWNER`, `MEMBER` or `COLLABORATOR`, or the Rex account match.
Otherwise, run post-merge QA as usual.

### Approval quiz (`merge.approval_quiz`)

Set `merge.approval_quiz` to `true` to run a three-question comprehension check before `/approve-merge` writes the CEO marker.

Default is `false`. Pass `--quiz` on one `/approve-merge` run to turn the check on without changing config.
The quiz uses `AskUserQuestion`. Questions name files and lines from the PR diff and stay inside the diff and PR body.
A wrong answer shows the packed lines and asks again. The marker format and merge gates stay unchanged.
See [docs/skills/approval-quiz.md](skills/approval-quiz.md) and `/explain-pr` for a read-only walkthrough that can end with the same quiz.

## Build isolation (`build.isolation`)

The setting applies to the whole ops fork, not per project.
`worktree` creates `.claude/worktrees/<type>-<ticket>-<short-slug>` or uses the harness worktree.
`branch` creates a ticket branch in the local copy.
A managed project's `workspace/<name>` clone counts as the local copy for that project.

Any value other than `branch`, including an empty result, means `worktree`.
An empty result can occur when the config library cannot load from inside a `workspace/<name>` clone.

`branch` mode applies only to a foreground build spawn when no other writer is active on that checkout.
A background build spawn always uses a worktree, regardless of `build.isolation`.
Any build spawn while another writer is active on that checkout uses a worktree, regardless of `build.isolation`.
Parallel means overlapping writers, including a build agent still working from an earlier spawn.
The orchestrator decides the mode at spawn time and tells the agent which mode to use.
Work in another repository and risky destructive git also require a worktree.

In `branch` mode, run `git status --porcelain --untracked-files=no` before switching branches.
Dirty means tracked files with uncommitted changes or staged changes. Untracked files do not count.
Refuse to switch branches when dirty and say why.
Before each commit in `branch` mode, check that HEAD is still your ticket branch with `git branch --show-current`.
Stop if HEAD is no longer your ticket branch.
After merge in `branch` mode, return to the base branch and delete the local ticket branch.
Always tell the user the branch name.

## Reviewer GitHub App (`review_identity`)

`tracker_review_submit` posts GitHub reviews with the operator `gh` login by default.
Set `review_identity.kind` to `github_app` to post those reviews as a GitHub App.
The app token applies to that one `gh pr review` command.
`tracker_pr_merge` and `/approve-merge` keep the operator login.

The private key path must be outside every git work tree and outside `.claude/`.
`fallback` value `comment` posts an operator comment when the app path fails.
Any other value fails closed and posts nothing.

Create the app, store the key, and set the override with the how-to:
[Use a GitHub App for agent reviews](how-to/reviewer-github-app.md).
The decision record is [AgDR-0235](agdr/AgDR-0235-reviewer-github-app.md).

## Human review queue (`review_queue`)

`review_queue` controls when spawn points warn or refuse because too many
Rex-approved PRs are waiting for human (`/approve-merge`) sign-off.

| Key | Default | Meaning |
|-----|---------|---------|
| `limit` | `4` | Queue depth that triggers the warn or refuse action. |
| `mode` | `"warn"` | `"warn"` prints a message and continues. `"refuse"` stops the spawn. |

An unknown tracker count (non-gh tracker kind, CLI failure) always degrades to
no-op - it never refuses.

The queue count appears on the Role set line of `apexyard status` and at the
top of `/inbox`. The same `review_queue_check` runs in `bin/apexyard-start-ticket`.
`/fan-out` and `isolated-builds.md` tell build-agent spawns to run it.

Override example (opt-in refuse mode with a tighter limit):

```json
{
  "review_queue": {
    "limit": 2,
    "mode": "refuse"
  }
}
```

Decision record: [AgDR-0292](agdr/AgDR-0292-human-review-queue.md).

## Disk budget (`disk_budget`)

`disk_budget` sets the limits for the folders that ApexYard owns.
At SessionStart, `check-disk-budget.sh` measures these folders and the free disk space.
When usage exceeds a limit, it proposes a sweep. It never removes anything.

| Key | Default | Meaning |
|-----|---------|---------|
| `enabled` | `true` | Set to `false` to turn the SessionStart check off. |
| `max_owned_gb` | `10` | Propose a sweep when the owned folders use more than this size. |
| `min_free_percent` | `10` | Propose a sweep when the disk has less free space than this. |
| `sweep_min_age_days` | `7` | A sweep lists only copies of this age or older. |
| `measure_timeout_seconds` | `3` | Time limit for the SessionStart measurement. A slower disk skips the size check. |
| `review_copy_roots` | `[]` | More folders that hold review copies. The sweep always includes the `review-copy.sh` root. A sweep looks at their direct children. |
| `extra_paths` | `[]` | More folders to measure, for example a shared build cache. A sweep never removes them. |

Owned folders: `.claude/worktrees`, `<workspace>/*.worktrees`, `<workspace>/*/.claude/worktrees`, `.claude/session`, the `review-copy.sh` root (`$APEXYARD_REVIEW_COPY_ROOT`, else `<TMPDIR>/apexyard-review-copies`), `review_copy_roots` and `extra_paths`.
A review-copy clone needs its record `.git/apexyard-review-copy.json` (AgDR-0305). A sweep keeps a copy with no record.

Run the sweep from the ops root:

1. Run `bin/apexyard-disk-sweep.sh` for a dry run. It lists what it removes and what it keeps, with the reason.
2. Show the list to the user.
3. After the user says yes, run `bin/apexyard-disk-sweep.sh --apply <plan-id>`.

`--apply` checks each item again. It keeps an item that has changes, unpushed commits, an open PR or a live owner.
It logs each result to `.claude/session/disk-sweep/removed.log`.
`bin/apexyard-disk-sweep.sh --measure` prints the size of each owned folder with no time limit.

Decision record: [AgDR-0306](agdr/AgDR-0306-disk-budget-at-session-start.md).

## Extending the defaults

### Add a new ticket prefix (e.g. `[Security]`)

```json
{
  "ticket": {
    "prefix_whitelist": ["Feature", "Slice", "Bug", "Chore", "Refactor", "Testing", "CI", "Docs", "Spike", "Prototype", "Investigation", "Migration", "Idea", "Security"],
    "label_priority_scheme": "P0,P1,P2,P3"
  }
}
```

Every consumer (skills + validator) picks this up on next invocation: no framework edits needed.

### Use a different priority label scheme

```json
{
  "ticket": {
    "prefix_whitelist": ["Feature", "Slice", "Bug", "Chore", "Refactor", "Testing", "CI", "Docs", "Spike", "Prototype", "Investigation", "Migration", "Idea"],
    "label_priority_scheme": "priority-p0,priority-p1,priority-p2"
  }
}
```

## Reading the config from a hook

```bash
REPO_ROOT=$(git rev-parse --show-toplevel)
. "$REPO_ROOT/.claude/hooks/_lib-read-config.sh"

# Get a list of values
types=$(config_get '.branch.type_whitelist[]' | paste -sd'|' -)

# Get a single value with a fallback
scheme=$(config_get_or '.ticket.label_priority_scheme' 'P0,P1,P2,P3')
```

The reader uses `jq` for merging and path lookups. If `jq` is unavailable, the reader emits `{}` (quiet fallback) and prints a one-time warning on stderr. Callers should apply their own safety nets.

## GitHub Projects board auto-move (opt-in, `github_projects`)

ApexYard can auto-move board cards at three SDLC lifecycle moments:

| Trigger | Status key | Default option label |
|---------|------------|----------------------|
| `/start-ticket` | `in_progress` | "In progress" |
| `gh pr create` (auto-code-review hook) | `review` | "In review" |
| `/approve-merge` | `measurement` | "Measurement" |

This is **opt-in**: the default config has `enable_auto_moves: false`. To enable:

```json
{
  "github_projects": {
    "owner": "my-org",
    "board_number": 3,
    "enable_auto_moves": true,
    "status_field_name": "Status",
    "status_map": {
      "in_progress": "In progress",
      "review":      "In review",
      "measurement": "Measurement"
    }
  }
}
```

- `owner`: GitHub organisation or user that owns the board.
- `board_number`: the numeric ID shown in the board URL (`/projects/<N>`).
- `status_field_name`: the name of the single-select field on your board. Default: `"Status"`.
- `status_map`: maps the three SDLC keys to the exact option label strings on your board. Adjust these to match your board's column names if they differ from the defaults.

### Graceful degrade

Any failure emits a `WARN` to stderr and returns 0. Failures include board not found, item not on the board, missing `project` scope in `gh` auth, and misconfigured owner/number. Failures never block the lifecycle action that triggered the move: starting a ticket, creating a PR, merging.

### GitHub-native Workflows for the remaining transitions

For the "closed → Done" and "merged → Done" hops that happen outside the three
attach-points above, use GitHub Projects' built-in **Workflows** (open your board →
Settings → Workflows):

- **"Item added to project"**: auto-add issues/PRs when they open.
- **"Item closed"**: move a card to Done when its linked issue closes.
- **"Pull request merged"**: move a card to Done when the linked PR merges.

These are free, built-in, and require no configuration here. Enable them in the
GitHub UI and your board will reflect the full lifecycle without additional hook wiring.

The lib that implements board moves lives at `.claude/hooks/_lib-project-board.sh`.

## Backward compatibility

`validate-commit-format.sh` previously read a flat `commit_types` top-level key from `.claude/project-config.json`. The framework still honours that reader as a fallback, so forks that customised commit types before apexyard#109 keep working without edits. New customisations should use the nested `commit.type_whitelist` form.

For machine readers, run `bin/apexyard-disk-sweep.sh --json` or `--dry-run --json`.
The output schema is `apexyard.disk-sweep-plan/1`.
It contains `plan_id`, `items`, and `kept`.
Each item contains `path`, `kind`, `bytes` (integer or null), and `reason`.
Kinds use the existing sweep classification, including `worktree` and `clone`.
Each kept entry contains `path` and `reason`.
An empty JSON plan still has a saved, applicable `plan_id`.

Run `bin/apexyard-disk-sweep.sh --apply <plan-id> --json` after approval.
The output schema is `apexyard.disk-sweep-apply/1`.
It contains `removed` and `skipped` arrays with `path` and `reason` entries.
Skipped entries include failed removals. Exit codes match text mode.
Apply checks only saved paths again and retains dirty worktrees.
The schema string changes its version number only on a breaking change.

## Bulk read

`bulk_read.enabled` defaults to `false`.
Set it to `true` to enable `/bulk-reader`.
`bulk_read.min_lines` defaults to `350`.
The skill delegates summaries for files or diffs above that line count, or questions across at least three files.
It reports that bulk read is off when disabled.
It adds no hook.
Reviewers need the full text to judge correctness, so they never delegate reads.

## Works verdict identity

A works verdict records runtime QA at one full PR head SHA.
The optional `review_identity.app_slug` sets the trusted GitHub App login for this verdict.
Set it when `review_identity.kind` is `github_app`.
The gate removes a trailing `[bot]` suffix before comparing the GraphQL `Bot` login.
An empty app slug blocks a required works check.
Operator mode accepts OWNER, MEMBER or COLLABORATOR stamps, or the operator account that posts Rex reviews.
The gate rejects edited comments and reviews in every mode.
See [the registry configuration](multi-project.md#works-verdict-configuration) for the opt-in flag.
