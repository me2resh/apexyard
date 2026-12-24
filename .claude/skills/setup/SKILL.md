---
name: setup
description: First-run framework bootstrap. 3 exchanges (describe stack → defaults → accept/customize) produce a configured fork.
disable-model-invocation: false
argument-hint: "[--reset] [--enable-lsp]"
effort: medium
---

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

# /setup: ApexYard First-Run Bootstrap

Configures `onboarding.yaml` for a new ApexYard fork in three exchanges instead of eight sequential questions. The "describe, propose, confirm" pattern gets most users from fork to working in under 2 minutes.

## Path resolution

Use `.claude/hooks/_lib-portfolio-paths.sh` to resolve these paths. Read the registry path with `portfolio_registry`. Read the per-project docs directory with `portfolio_projects_dir`. Read the ideas backlog with `portfolio_ideas_backlog`. Source the helper at the top of any bash block that touches those paths:

```bash
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-read-config.sh"
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-portfolio-paths.sh"
registry=$(portfolio_registry)
```

Defaults match today's single-fork layout (`./apexyard.projects.yaml`, `./projects`, `./projects/ideas-backlog.md`). Adopters in split-portfolio mode override the `portfolio.{registry, projects_dir, ideas_backlog}` keys in `.claude/project-config.json`. Do not hardcode literal `apexyard.projects.yaml` or `projects/` paths in bash blocks. The helper resolves the paths for the adopter's mode. See `docs/multi-project.md`.

## When this runs

The `onboarding-check.sh` SessionStart hook prompts the user to run `/setup` when the fork is not configured. This means either no real `onboarding.yaml` exists, or it still has the `company.name: "Your Company Name"` placeholder. A fresh clone ships only the tracked `onboarding.example.yaml` placeholder. After `/setup` fills in real values, the hook goes silent on this machine. Note (#517): in single-fork mode, `onboarding.yaml` is GITIGNORED. Real config stays local. Thus, each fresh clone runs `/setup` once to copy the example and complete it. In split-portfolio v2 mode the real config is committed in the private sibling repo, so it carries across clones.

Re-running `/setup` on an already-configured fork shows the current config and asks what to update. Use `--reset` to clear everything and start from scratch.

## Process

Use `AskUserQuestion` for every operator option menu in this skill. Follow `.claude/rules/reporting-style.md § Operator choices`.
Preserve multiple selections where the menu permits them. Split menus with more than four options into sequential wizard questions.
Keep single yes/no and ticket confirmation prompts as written.
The prose menus below are fallbacks only when the harness lacks `AskUserQuestion`.

> **Tip for the agent driving setup**: `docs/multi-project.md` is the canonical reference for portfolio modes, v1→v2 migration, custom-templates path-mirroring, the FAQ, and trade-offs. As of #372 it is **not** auto-imported into the session context (the 70k-char file was loading ~18k tokens into every session, even for adopters who never re-run setup). The steps below are self-contained for the mechanical setup. If a first-timer asks a question mid-setup that this SKILL does not answer directly, `Read docs/multi-project.md` on demand rather than guessing.

**Checks are quiet.** A check that passes is silent. Do not report that `jq` is present, that the git hooks or rule excludes are in order, or which install layout you read. A check that fails shows its error and what the user must do. Steps −1 to 1 need no narration, so the first thing the user reads is the Step 2 question. Do not add checks of your own.

### Step −1: Pre-flight: refuse if `jq` is missing (REQUIRED)

`/setup` (and every framework hook that reads `.claude/project-config.json` overrides) depends on `jq`. Without it, override reads silently use defaults. The adopter's `.ui_paths`, `.tracker.*`, `.migration_paths`, and similar keys have zero effect. No error identifies the problem. Refuse to proceed until jq is on PATH so the operator never sees the silently-degraded state.

Run this **before any other tool call** in the skill:

```bash
if ! command -v jq >/dev/null 2>&1; then
  cat <<'MSG'
✗ ApexYard requires `jq` for reading project-config overrides, but it's not installed.

Install instructions:
  macOS:   brew install jq
  Debian:  apt-get install jq
  Fedora:  dnf install jq
  Other:   https://jqlang.org/download/

Once installed, re-run /setup.
MSG
  exit 1
fi
```

The sibling `check-jq-installed.sh` SessionStart hook surfaces the same gap as a one-line banner outside `/setup` so a fork that is already configured (and never re-runs `/setup`) still sees the warning. See AgDR-0038 for the design rationale.

### Step 0: Mark this session as bootstrap (REQUIRED)

`/setup` runs BEFORE any portfolio is configured, so no project tickets can exist yet. The `require-active-ticket.sh` PreToolUse hook would otherwise block every Edit / Write / Bash-write the skill needs to make. To stay coherent with the ticket-first rule without forcing adopters to file a placeholder ticket against nothing, the skill writes a one-line marker at the path from `active_bootstrap_marker_path` containing the skill name. The hook reads the marker and exempts skills listed in `ticket.bootstrap_skills` (in `.claude/project-config.defaults.json`: `setup` is on the default list).

Run this **before any tool calls that edit files**:

```bash
marker_home="$(git rev-parse --show-toplevel)"
. "$marker_home/.claude/hooks/_lib-session-markers.sh"
skill_marker=$(active_bootstrap_marker_path "$marker_home") || { echo "A session id is required. Restart through the harness adapter." >&2; exit 2; }
mkdir -p "$marker_home/.claude/session" && echo "setup" > "$skill_marker"
```

The marker is cleared in Step 8 below (and on the next SessionStart by `clear-bootstrap-marker.sh`, in case this skill is interrupted).

See AgDR-0011 + me2resh/apexyard#150 for the design rationale.

### Step 0.4: Read the install layout (REQUIRED, before any gh command)

```bash
jq -r '.install.layout // "fork"' "$(git rev-parse --show-toplevel)/.claude/project-config.json" 2>/dev/null || echo fork
```

When the result is `local-copy`, the framework folder has no GitHub repository of its own:

- Run no gh command that guesses a repository, also not as an extra check.
- Skip Step 2a, Step 2b and Step 7c.
- To read or change GitHub, name the portfolio repository (`portfolio.repo` in `.claude/project-config.json`) in the api path: `repos/<owner>/<name>`. A framework hook accepts that form in a local copy.

### Step 0.5: Install the tracked git hooks (REQUIRED)

`core.hooksPath` is a **per-clone** git config value. It lives in `.git/config`, never committed, so every fresh clone of the ops fork starts unset regardless of how many sibling clones already have it configured. Left unset, `.githooks/pre-push` (tracked, but inert without this) never runs: not on a terminal `git push`, and not on a Claude Code-driven one either, since git invokes the same hook the same way regardless of which process ran the push. There is no equivalent Claude Code path anymore: `pre-push-gate.sh` only reminds a session to install this hook when a clone has not (#1366, AgDR-0173). It does not run this repo's configured `.pre_push.commands` itself. Run the installer once per fork, here, so a fresh `/setup` always leaves the clone actually protected:

```bash
bash bin/install-git-hooks.sh
```

Idempotent: a re-run on an already-configured clone reports "no change" and exits 0. If it exits 1 (a real, different `core.hooksPath` the operator configured on purpose), report that plainly and move on without `--force`: overriding a deliberate adopter choice is not this step's call to make silently. **If it exits 4, treat this as a hard failure of the step, not a warning**: exit 4 means the `git config core.hooksPath` write did not take effect (a stale `.git/config.lock`, a multi-valued key) and the installer is refusing to report success on an unverified write. This clone is **NOT** protected. Show the operator the installer's own error output verbatim and ask them to retry (`bash bin/install-git-hooks.sh`) before continuing `/setup`. Do not silently proceed as if the clone were covered. See `bin/install-git-hooks.sh --help` and me2resh/apexyard#1086 for the full state machine (fresh / idempotent / stale-repair / deliberate-third-party / write-failed).

### Step 0.6: Write this clone's rule exclude (REQUIRED)

Ensure the presence-only ops marker exists before resolving a fresh clone without `onboarding.yaml`.
Run the advisory writer once from the ops fork:

```bash
[ -f .apexyard-fork ] || touch .apexyard-fork
bash .claude/hooks/write-rule-excludes.sh
```

The writer updates `claudeMdExcludes` and split-portfolio `permissions.additionalDirectories` in gitignored `.claude/settings.local.json`.
A warning does not block setup. Restart the session after setup to apply the exclude.
SessionStart repairs missing or relocated entries. See AgDR-0233.

### Step 1: Check current state

Read `onboarding.yaml`. Four modes:

- **First run** (`onboarding.yaml` absent, or placeholder values detected): proceed to Step 2. The real file is gitignored (#517), so an absent `onboarding.yaml` with a present `onboarding.example.yaml` is the normal fresh-fork state: Step 6 copies the example before editing.
- **Already configured** (real values): show a summary of the current config and ask "What would you like to update?": then jump to the specific section. Do not re-ask everything.
- **`--reset` flag**: restore `onboarding.yaml` to the template defaults (`cp onboarding.example.yaml onboarding.yaml`) and proceed as first run.
- **`--enable-lsp` flag** (retrofit mode): skip Steps 2 / 2a / 2b / 3-7 entirely and jump straight to Step 2c (LSP enablement). Use this when an existing adopter has a fully-configured fork and only wants to turn on LSP without re-running the whole bootstrap. The flag honours the same idempotence rules as a first-run pass through Step 2c: if LSP is already enabled, the step reports "already enabled" and exits cleanly. Step 0 (bootstrap marker) and Step 8 (clear marker) still run so the ticket gate stays coherent.

Detection: `[ ! -f onboarding.yaml ]` (fresh fork: only the example is present) OR `grep -q '"Your Company Name"' onboarding.yaml` (file present but still a template) → treat as first run.

### Step 2: One question: describe your world

Ask a single open-ended question:

```
Tell me about your company and tech stack in a few sentences.
For example: "We are a small team that builds a booking app for local shops."
```

**Do NOT ask sequential questions.** The whole point of this skill is to collapse the discovery into one natural-language exchange. The user describes their world; you parse it.

### Step 2a: Privacy gate: read the repo state first

Read the repo state before you ask. Ask the privacy question once, and only when the state does not already answer it. GitHub does not allow a private fork of a public repo.

1. When `install.layout` in `.claude/project-config.json` is `local-copy`, skip this question and skip Step 2b. The portfolio repo is already private. Continue with the rest of setup.
2. Otherwise run `gh repo view "$(git remote get-url origin)" --json visibility`. Pass the `origin` URL. With no argument, gh reads the `upstream` remote first, and `apexyard init` adds an `upstream` remote.
3. When `visibility` is `PRIVATE`, skip the question and stay in single-fork mode. A private repo already keeps registered names off the public internet. This is true for a private one-repo install.
4. When `visibility` is `PUBLIC`, or when the read fails, ask once. A public fork and a public one-repo both show registered names. A public fork cannot be made private.

```
Are any of the projects you will manage private?

A public repo shows every registered project name. GitHub does not
allow a private fork of a public repo. If any project is private, I
will walk you through split-portfolio mode: a separate private repo
for the registry.

[y / n]
```

Branch on the answer:

- **n** (all projects public) → continue with **single-fork mode** (default; the rest of this skill applies as-is).
- **y** (any private project) → switch to **split-portfolio mode** (Step 2b below).

Detection of an existing setup. Either form counts as "already in split-portfolio mode". Skip Step 2b:

- `.claude/project-config.json` has a `portfolio:` block pointing at a sibling repo (config-block mode, recommended; introduced #145), OR
- `apexyard.projects.yaml` is a symlink (`test -L apexyard.projects.yaml`; legacy mode, framework-version < #145).

### Step 2b: Walk through split-portfolio mode (only if Step 2a triggered)

The full setup lives in `docs/multi-project.md` § "Split-portfolio mode: public framework + private portfolio". This skill walks through it interactively. The recommended path uses the **`portfolio:` config block** (introduced in #145) rather than symlinks. Both work, but the config block is the first-class option:

1. **Confirm the layout**: "Two repos in your account: `your-org/apexyard` (public, this fork) + `your-org/<private-name>` (new private repo for the portfolio). Both clones sit side-by-side on disk. OK?"
2. **Pick the private repo name**: default suggestion **`your-org/<fork>-portfolio`** (for example, `your-org/apexyard-portfolio` if you kept the fork name; `your-org/cos-portfolio` if you renamed the fork to `cos`). Compute the `<fork>` part from the public-fork repo name (`gh repo view --json name -q .name`) so the suggestion is correct even when the fork was renamed. Operator confirms or overrides: any name works, the framework only cares about the local path.

Record `<owner>` and `<name>` when the operator confirms the name. Later checks use that pair. Do not derive `<owner>/<name>` from the remote URL. The reuse path skips item 3 and still uses this pair.

On every run of Step 2b, apply these resume checks in order. Skip a row when its state does not match. Each check is read-only. Record `<fork-root>` before a check that uses `<abs-path>`. [AgDR-0252](../../../docs/agdr/AgDR-0252-portfolio-first-push.md) records the decision. Do not change any hook. The agent never commits on the portfolio repository. The agent never pushes to it.

| State | Check | Action |
|-------|-------|--------|
| The chosen repo exists on the forge | `gh repo view <owner>/<name> --json isPrivate,isEmpty` | Stop when `isPrivate` is false. Otherwise ask one `AskUserQuestion`: "Reuse `<owner>/<name>`", "Pick another name", "Stop here". Skip item 3 only on "Reuse". |
| The repo is not empty, and no sibling clone exists | `isEmpty` is false, and `gh api repos/<owner>/<name>/contents/apexyard.projects.yaml` fails on the default branch | Stop. Report that the repo is not empty and is not a portfolio repo. When the file exists, continue with item 4. |
| The sibling directory exists | `git -C "<abs-path>" remote get-url origin` names `<owner>/<name>` | Skip item 4. Stop when the directory is not a repo or `origin` names another repo. |
| HEAD is unborn | `git -C "<abs-path>" rev-parse --verify -q HEAD` fails | Create only the seed files that are missing. Do not overwrite a file. Then apply the stage, print, ask, and verify rules in item 5. |
| HEAD has a commit | `git -C "<abs-path>" ls-tree -r --name-only HEAD -- apexyard.projects.yaml projects/.gitkeep workspace/.gitkeep onboarding.yaml custom-skills/README.md custom-handbooks/README.md agent-routing.yaml .gitignore` lists all 8 paths | Stop when a path is missing. Report the missing paths. Do not seed on the protected branch. Otherwise apply the next three rows. |
| HEAD has a commit, and the remote and forge SHAs equal HEAD | The verify commands in item 5 | Skip the commit and the push. Continue with item 6. |
| HEAD has a commit, and the branch is absent on the remote and the forge | The verify commands in item 5 | Print only the push command. Then ask and verify, as in item 5. |
| HEAD has a commit, and the remote or forge SHA differs from HEAD | The verify commands in item 5 | Stop. Report both SHAs. Do not offer a force push. |

When `gh repo view` fails because the repo does not exist, continue with item 3. Stop on any other error from that command.

3. **Create the private repo.** Run `gh repo create your-org/<name> --private --description "..."`. Confirm before you run it. Skip this item only when the operator chooses "Reuse `<owner>/<name>`".

Before item 4, run `git rev-parse --show-toplevel` in the ops fork. Record the printed path as `<fork-root>`. A later Bash call does not keep the shell directory from `cd ..`. When `<fork-root>/../<name>` already exists, run `git -C "<fork-root>/../<name>" rev-parse --show-toplevel` before the clone. Record that path as `<abs-path>`. Then apply the sibling-directory row.

4. **Clone the sibling, then record its root.** Clone with `cd .. && gh repo clone your-org/<name>`. Pass no second argument. The clone directory uses the repo name. Example: `your-org/apexyard-portfolio` clones into `apexyard-portfolio/`.

   After the clone, run `git -C "<fork-root>/../<name>" rev-parse --show-toplevel`. Record that path as `<abs-path>`. Use `<fork-root>` and `<abs-path>` as literal text in later commands. On Git for Windows, `rev-parse` prints the `C:/dir` form. Quote that form in every command. That form works in Git Bash, PowerShell, and cmd.

   When the sibling directory already exists, run `git -C "<abs-path>" remote get-url origin`. Skip the clone when `origin` names `<owner>/<name>`. Stop when the directory is not a repo. Stop when `origin` names another repo.

5. **Initialise the portfolio (v2 layout).** Create these files under `<abs-path>`:
   - `apexyard.projects.yaml` with `version: 1`, `defaults: {status: active, ticket_prefix: GH}`, and `projects: []` as the last key
   - empty `projects/` dir (with a `.gitkeep` so the dir survives the initial commit)
   - empty `workspace/` dir (with a `.gitkeep`): managed-project clones land here
   - **`onboarding.yaml`** seeded from the framework template: split-portfolio v2 (#242) moves company/team/stack config to the private repo too, so the public fork stays slim
   - empty **`custom-skills/`** dir + a one-paragraph `custom-skills/README.md` explaining the convention. Company-specific proprietary skills (`/file-internal-bug`, `/check-policy`, etc.) live as `custom-skills/<name>/SKILL.md` here; the public fork's `link-custom-skills.sh` SessionStart hook symlinks each into `.claude/skills/<name>/` so Claude Code discovers them. Custom skill names override framework skills of the same name (warning printed at SessionStart). See `docs/multi-project.md` § "Private custom skills + handbooks" for the full convention. (Added in #243.)
   - empty **`custom-handbooks/`** dir + a one-paragraph `custom-handbooks/README.md` explaining the convention. Company-confidential coding standards live as `custom-handbooks/{architecture,general,language/<lang>}/*.md` here, mirroring the public `handbooks/` path-convention. Rex consumes both layers during code review (advisory by default, blocking with `ENFORCEMENT: blocking` at the top of the file). See `handbooks/README.md` for the format. (Added in #243.)
   - **`agent-routing.yaml`** seeded from `<fork>/agent-routing.yaml.example` (the framework's worked-examples file). This is the adopter-routing source-of-truth for split-portfolio mode: every adopter override (per-agent model, endpoint, env, timeout) lives here. The seeded file starts as the framework example so adopters see a working shape; the empty `agents: {}` block at the top means zero overrides until edited. The SessionStart sync hook (`apply-agent-routing.sh`, #357) reads it on every session start. See `docs/multi-project.md` § "Centralised agent routing: `agent-routing.yaml`" for the schema. (Added in #351 PR 3.)
   - `.gitignore` with `workspace/*/` so the inner clones do not get double-tracked in the private repo either

   The eight seed paths are `apexyard.projects.yaml`, `projects/.gitkeep`, `workspace/.gitkeep`, `onboarding.yaml`, `custom-skills/README.md`, `custom-handbooks/README.md`, `agent-routing.yaml`, and `.gitignore`.

   **Stage by name.** The agent stages those eight files with one command. Never run `git add -A`. Never run `git add .`. Never run `git add --all`.

   ```bash
   git -C "<abs-path>" add -- apexyard.projects.yaml projects/.gitkeep workspace/.gitkeep \
     onboarding.yaml custom-skills/README.md custom-handbooks/README.md agent-routing.yaml .gitignore
   ```

   Print the staged names with `git -C "<abs-path>" diff --cached --name-only`.

   When `git add` exits 128 and reports `pathspec '<path>' did not match any files`, Git staged nothing. Re-create the missing seed file from the list above. Run the same `git add` command again.

   **Print the operator command. Do not run it.** The commit gate blocks the commit. The push gate blocks the push. Never suggest `--no-verify`. Never add `--no-verify`, `-c`, or a force option to the printed command.

   Substitute the recorded `<abs-path>`. Quote the path. Use the `C:/dir` form from `git rev-parse --show-toplevel`.

   Print the Claude Code form first. The `!` prefix runs outside the agent Bash tool. `&&` runs the push only when the commit succeeds:

   ```text
   ! git -C "<abs-path>" commit -m "chore: initialise portfolio" && git -C "<abs-path>" push -u origin HEAD
   ```

   Then print this note: "In any other harness, run these two commands in a terminal. Run the second command only when the first one succeeds."

   Print the plain terminal form next. Use this form in PowerShell, in cmd, and in every harness other than Claude Code:

   ```text
   git -C "<abs-path>" commit -m "chore: initialise portfolio"
   git -C "<abs-path>" push -u origin HEAD
   ```

   Both forms use `push -u origin HEAD`. Do not write a literal branch name. Read the branch later with `git symbolic-ref --short HEAD`. The clone branch depends on the server and on `init.defaultBranch`.

   When the resume row says to print only the push, omit the commit line in both forms. Print `! git -C "<abs-path>" push -u origin HEAD` and `git -C "<abs-path>" push -u origin HEAD`.

   **Ask the operator.** Use one `AskUserQuestion`. Put these options in this order:

   - "Done"
   - "Commit or push failed (paste the error)"
   - "Stop here"

   When the harness has no `AskUserQuestion`, ask the same three options as a numbered list.

   On "Stop here", stop. Print: "Run /setup again to continue. Nothing reached the forge." Leave the staged files in place.

   **Verify on "Done".** Use these read-only commands. `<owner>/<name>` is the recorded pair. `BR` comes from `symbolic-ref`, not from a literal `main`.

   ```bash
   P="<abs-path>"
   BR=$(git -C "$P" symbolic-ref --short HEAD)
   LOCAL=$(git -C "$P" rev-parse --verify HEAD)
   REMOTE=$(git -C "$P" ls-remote origin "refs/heads/$BR" | awk -v r="refs/heads/$BR" '$2 == r { print $1 }')
   FORGE_ERR=$(mktemp)
   FORGE=$(gh api "repos/<owner>/<name>/branches/$BR" --jq .commit.sha 2>"$FORGE_ERR") || FORGE=""
   [ -n "$LOCAL" ] && [ "$LOCAL" = "$REMOTE" ] && [ "$LOCAL" = "$FORGE" ]
   ```

   The `awk` filter compares the ref name exactly (`$2 == r`). An `ls-remote` pattern can match the tail of another ref. Do not pass `--heads` to `ls-remote`. Do not pass `--branches` to `ls-remote`. `ls-remote` reads the fetch URL. The forge SHA covers a push that `pushurl` or `pushInsteadOf` sends to another URL.

   When `FORGE` is empty, show the contents of `$FORGE_ERR` to the operator. Then remove the temp file (`rm -f "$FORGE_ERR"`). Keep `|| FORGE=""`. An empty `FORGE` never matches `LOCAL`. Map the error text to a forge failure row below.

   When `LOCAL`, `REMOTE`, and `FORGE` match, continue with item 6. When a value differs, apply the failure actions below.

   **Failure actions.**

   | Failure | Action |
   |---------|--------|
   | The operator pastes a commit error, for example no git identity | Show the git message. Ask the operator to fix it. Print the command again. |
   | A git-native hook blocks the commit, through a global `core.hooksPath` | Show the hook message. Ask the operator how to continue. Never suggest `--no-verify`. |
   | The push fails on authentication | Suggest `gh auth status` and `gh auth setup-git`. Print the push command again. The agent does not run the push. |
   | The push fails as non-fast-forward | Stop. Do not offer a force push. The remote has commits that `/setup` did not make. |
   | The operator picks "Done" but did not run the command | HEAD is unborn, or the remote has no branch. Report that result. Print the command again. |
   | The forge branch is absent (HTTP 404, or "Branch not found") | Show `$FORGE_ERR`. Report that the branch is absent on the forge. Print the push command again. |
   | The forge check fails on authentication (HTTP 401 or 403, or "auth" in the error) | Show `$FORGE_ERR`. Suggest `gh auth status` and `gh auth login`. Do not treat this as a missing branch. |
   | The forge check fails on a network or other error | Show `$FORGE_ERR`. Ask the operator to fix the network or the `gh` setup. Do not treat this as a missing branch. |
   | The push went to another URL, for example through a global `pushurl` or `pushInsteadOf` | `REMOTE` matches `LOCAL`, and the forge error is HTTP 404 or "Branch not found". Stop. Show `git -C "<abs-path>" remote get-url --push --all origin`. Ask the operator to fix the config. |
   | The operator runs the command in another directory, or edits the path | Report the value that differs. Print the command again. `git -C` uses an absolute path, so the shell directory does not matter. |
   | The session ends during the pause | The next run applies the resume table. `clear-bootstrap-marker.sh` clears the bootstrap marker at SessionStart. Step 0 writes it again. |
   | No operator is present | Not supported. Step 2 and item 3 already wait for an answer. |

   After two failed checks in one run, stop. Print: "Run /setup again to continue. Nothing reached the forge."

6. **Configure path resolution in the fork** (recommended: v2 config-block mode). Continue here only when item 5 reports that LOCAL, REMOTE, and FORGE match, or when a resume row skips the commit and the push.
   - Append `.gitignore` lines for `apexyard.projects.yaml`, `projects`, and `onboarding.yaml`. Keep the framework's `workspace/*` + `!workspace/README.md` pair: it ignores every adopter workspace entry while leaving the committed convention README visible and re-includable. Do not add a broad `workspace` rule; Git cannot re-include the README when its parent directory is excluded.
   - Untrack the upstream framework's tracked `projects/README.md` and `onboarding.yaml`: `git rm --cached -r projects onboarding.yaml 2>/dev/null || true`. **Do not untrack `workspace/README.md`**. It is a public framework artefact and stays in the fork per AgDR-0021 § G.
   - Write `.claude/project-config.json` with the v2 `portfolio:` block pointing at the sibling repo. Substitute the actual sibling-dir name the operator chose for `apexyard-portfolio` below:

     ```json
     {
       "portfolio": {
         "registry": "../apexyard-portfolio/apexyard.projects.yaml",
         "projects_dir": "../apexyard-portfolio/projects",
         "ideas_backlog": "../apexyard-portfolio/projects/ideas-backlog.md",
         "onboarding": "../apexyard-portfolio/onboarding.yaml",
         "workspace_dir": "../apexyard-portfolio/workspace",
         "custom_skills_dir": "../apexyard-portfolio/custom-skills",
         "custom_handbooks_dir": "../apexyard-portfolio/custom-handbooks",
         "agent_routing": "../apexyard-portfolio/agent-routing.yaml"
       }
     }
     ```

     The two `custom_*_dir` keys are optional — defaults match `./custom-skills` and `./custom-handbooks` resolved against the ops-fork root. The `agent_routing` key is similarly optional — its default resolves to `./agent-routing.yaml` against the ops-fork root, so single-fork adopters who keep the file at the fork root don't need to set it explicitly. Setting all three explicitly here is the v2 split-portfolio shape and matches what step 5 just created in the private repo.

   - **Write the `.apexyard-fork` marker** at the public-fork root. This is the v2 ops-fork anchor: `_lib-ops-root.sh` and every hook that walks up to find the ops fork looks for this marker first (with the legacy `onboarding.yaml + apexyard.projects.yaml` pair as fallback). **Spec: presence-only: readers MUST ignore content; only file presence matters.** Writers MAY include a single explanatory line so `head .apexyard-fork` is informative for operators encountering it the first time. See [AgDR-0021](../../../docs/agdr/AgDR-0021-split-portfolio-v2-path-resolution.md) § B for the rationale.

     ```bash
     # Either form is valid — both are presence-only as far as readers are concerned:
     echo "# This file marks the directory as an ApexYard ops fork (split-portfolio v2)." > .apexyard-fork
     # OR (strictly empty, also valid):
     # touch .apexyard-fork
     ```

   - Stage `.gitignore` and `.apexyard-fork` for commit. Both are per-fork, not per-machine. **Do NOT stage `.claude/project-config.json`** (me2resh/apexyard#1031). It is gitignored and untracked upstream, so `git add` on it exits 1 and the commit step that follows never runs. It is also the wrong thing to commit: in split-portfolio mode its `portfolio` block names the private sibling repo's path, and the ops fork may be public. Do not reach for `git add -f`; that recreates the exact bug #1031 fixed, where a tracked copy is overwritten by any later `git checkout` and the adopter's private config is lost with no way to restore it.
   - **Legacy fallback (framework-version < #145)**: if the adopter's framework predates the `portfolio:` config block, fall back to creating symlinks pointing at `../<sibling-dir>/apexyard.projects.yaml` and `../<sibling-dir>/projects`. The helper resolves either way. V2 (`onboarding` / `workspace_dir` / `.apexyard-fork`) requires framework ≥ #242: older forks should run `/update` first to pick up the v2 plumbing before going through this branch.
7. **Verify**: source `.claude/hooks/_lib-portfolio-paths.sh` and call `portfolio_validate`. Skill MUST refuse to declare success if validate fails: surface the specific failure and ask the operator to fix it before re-running.

   ```bash
   source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-read-config.sh"
   source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-portfolio-paths.sh"
   if ! portfolio_validate; then
     echo "Setup not complete — fix the issue above and re-run /setup"
     exit 1
   fi
   ```

Run `bash .claude/hooks/write-rule-excludes.sh` again after the split-portfolio config exists.
This adds the portfolio directory permission for the next session.

Then proceed to Step 2c with the user's earlier description, configuring `onboarding.yaml` as normal. The rest of the skill is unchanged: the only difference between modes is where the registry physically lives.

**Do NOT auto-migrate** an adopter who is already in single-fork mode with private project names already pushed. Direct them to the migration guide in `docs/multi-project.md` § "Migrating from single-fork to split-portfolio". That flow involves a force-push history rewrite, redacting GitHub Issue / PR bodies, and a backup-branch dance, and is destructive enough to warrant a deliberate, eyes-open run rather than a `/setup` side-effect.

### Step 2c: LSP enablement (recommended)

Background. Claude Code v2.0.74+ ships a built-in LSP (Language Server Protocol) tool that answers semantic queries: "where is this defined?", "find references", "what does this symbol resolve to?": by talking to a language server (`tsserver`, `pyright`, `gopls`, `rust-analyzer`) instead of grepping the file tree. The LSP spike (PR #184) measured **~3-15× cheaper** input-token cost on shallow semantic queries used by `/code-review`, `/threat-model`, `/security-review`, and `/handover` deep-dives. The framework's encouraged default is **on**.

The manual opt-in path (still documented in `docs/getting-started.md` § "Optional: LSP-aware code navigation") is three steps spread across env-var + binary install + plugin install. This step bakes those three into one offer so the typical adopter gets LSP working out of the box.

#### Step 2c.1: Machine-spec heuristic for the default

LSP servers are non-trivial: a cold `gopls` or `rust-analyzer` index on a large repo can spike RAM by 1-4 GB. On constrained machines, LSP is more friction than benefit. Compute a default answer **before** prompting:

```bash
# Cores
CORES=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 0)

# RAM (GB) — try /proc/meminfo on Linux, sysctl on macOS, fall back to 0
RAM_GB=$(awk '/MemTotal/ {print int($2/1024/1024)}' /proc/meminfo 2>/dev/null \
       || sysctl -n hw.memsize 2>/dev/null | awk '{print int($1/1024/1024/1024)}' \
       || echo 0)

if [ "$CORES" -lt 4 ] || [ "$RAM_GB" -lt 8 ]; then
  LSP_DEFAULT="n"
  LSP_DEFAULT_REASON="constrained hardware (cores=$CORES, ram_gb=$RAM_GB)"
else
  LSP_DEFAULT="y"
  LSP_DEFAULT_REASON="recommended on this machine (cores=$CORES, ram_gb=$RAM_GB)"
fi
```

Use `LSP_DEFAULT` as the highlighted choice in the prompt below. The operator can still pick the other option, but the default reflects what the machine can comfortably run.

#### Step 2c.2: Idempotence check (skip if already enabled)

Before prompting, detect whether LSP is already fully enabled on this machine. If both conditions hold, **skip the prompt** and report "already enabled":

1. **Env var already set in shell rc.** Pick the right rc file from `$SHELL`:

   ```bash
   case "$SHELL" in
     */zsh)  RC_FILE="$HOME/.zshrc" ;;
     */bash) RC_FILE="$HOME/.bashrc" ;;
     *)      RC_FILE="$HOME/.profile" ;;
   esac

   ENV_VAR_SET=0
   if [ -f "$RC_FILE" ] && grep -q 'ENABLE_LSP_TOOL=1' "$RC_FILE"; then
     ENV_VAR_SET=1
   fi
   ```

2. **Language-server binary on PATH.** Map the detected language to its binary (see Step 2c.3 below) and `command -v` for it:

   ```bash
   # Example for TypeScript — substitute the binary that matches the detected language
   SERVER_INSTALLED=0
   if command -v typescript-language-server >/dev/null 2>&1; then
     SERVER_INSTALLED=1
   fi
   ```

If `ENV_VAR_SET=1` and `SERVER_INSTALLED=1`, print:

```
LSP already enabled on this machine (env var set in <rc-file>, <server-binary>
on PATH). Skipping install. Next Claude Code session will use LSP.
```

…and continue to Step 3 without prompting. This is the path that retrofit-flag (`/setup --enable-lsp`) re-runs hit on the second invocation. The skill stays silent rather than re-installing.

#### Step 2c.3: Detect the language from the user's description

Map signals from the `tech_stack` description the operator gave in Step 2 (or read from the existing `onboarding.yaml` in retrofit mode). The mapping table:

| Signals in description / `tech_stack.language` / `tech_stack.framework` | Detected language | Server binary | Install command (preferred) |
|---|---|---|---|
| "TypeScript", "JavaScript", "React", "Next", "Node", "Vue", "Svelte", "Express", "Fastify", "NestJS" | `typescript` | `typescript-language-server` | `npm install -g typescript typescript-language-server` |
| "Python", "Django", "FastAPI", "Flask" | `python` | `pyright` | `pipx install pyright` (fallback: `pip install --user pyright`) |
| "Go", "Golang" | `go` | `gopls` | `go install golang.org/x/tools/gopls@latest` |
| "Rust", "Cargo", "rustup" | `rust` | `rust-analyzer` | `rustup component add rust-analyzer` |

If the description mentions **multiple** matching languages (for example, "TypeScript frontend + Python backend"), pick the language used by the primary application code: that is, Whichever language the operator is most likely to run `/code-review` against. When ambiguous, ask one explicit clarifying question:

```
Your stack mentions TypeScript and Python — which one should LSP target
first? (You can install the other server later by re-running /setup --enable-lsp.)
```

If no language matches the table, default to `typescript` (the LSP spike's baseline) and tell the operator they can install another server manually later. Do not silently install anything they did not ask for.

#### Step 2c.4: Ask the operator (with the computed default)

Present the offer as a single block, with the heuristic default highlighted:

```
LSP enablement (recommended)

LSP-aware code navigation makes /code-review, /threat-model,
/security-review, and /handover deep-dives 3-15× cheaper in token cost
on semantic queries (measured on a real TypeScript backend; see
docs/getting-started.md § "Optional: LSP-aware code navigation" for the
spike summary).

Enable LSP now? This will:
  - Install the language server for {detected-language} ({install-command})
  - Set ENABLE_LSP_TOOL=1 in your shell rc ({rc-file})
  - Install the Claude Code LSP plugin for {detected-language} (or print
    the manual install command if the marketplace command shape isn't
    supported on your harness yet)

Default for this machine: {LSP_DEFAULT}  ({LSP_DEFAULT_REASON})

[y / n / "y, but ask before each install step"]
```

Branch on the answer:

- **y** (or operator pressed enter with `LSP_DEFAULT=y`) → proceed to Step 2c.5 and run all three installs without further prompting (unless one fails: see Step 2c.6).
- **n** (or operator pressed enter with `LSP_DEFAULT=n`) → skip Steps 2c.5–2c.7 entirely. Print: *"LSP skipped. You can enable it later via `/setup --enable-lsp` or by following the manual steps in `docs/getting-started.md` § "Optional: LSP-aware code navigation"."* Continue to Step 3.
- **"ask before each"** (any phrasing: "step through", "one at a time", etc.) → run Step 2c.5 with `INTERACTIVE=1` so each sub-step asks for confirmation before mutating state.

#### Step 2c.5: Run the three install steps

Each sub-step is **independent and idempotent**: a failure in one does not roll back the others, and re-running on a machine where one is already done is a no-op. Print a one-line result for each.

##### (a) Refuse on Windows for v1

If the harness is Windows (detect via `$OSTYPE` containing "msys", "cygwin", or "win32", or `uname -s` starting with "MINGW" / "CYGWIN" / "Windows"), do NOT attempt any installs. Print:

```
LSP automation on Windows is not supported in this release. Follow the
manual steps in docs/getting-started.md § "Optional: LSP-aware code
navigation" — the same three pieces (env var, language-server install,
plugin install), just executed by hand. Continuing without LSP.
```

…and skip the rest of Step 2c. Continue to Step 3.

##### (b) Install the language server

For each detected language, the install command and its prerequisite check:

| Language | Prerequisite check | Install command |
|---|---|---|
| `typescript` | `command -v npm` | `npm install -g typescript typescript-language-server` |
| `python` | `command -v pipx \|\| command -v pip3` | `pipx install pyright` (or `pip3 install --user pyright`) |
| `go` | `command -v go` | `go install golang.org/x/tools/gopls@latest` |
| `rust` | `command -v rustup` | `rustup component add rust-analyzer` |

If the prerequisite is missing, refuse gracefully. Do NOT attempt to auto-install Node, Python, Go, or Rust runtimes (that is out of scope, and silently installing language runtimes is the wrong shape). Example refusal for TypeScript:

```bash
if ! command -v npm >/dev/null 2>&1; then
  echo "✗ npm not found on PATH. Install Node.js first (https://nodejs.org/), then re-run /setup --enable-lsp."
  LSP_SERVER_INSTALLED=0
else
  npm install -g typescript typescript-language-server
  if command -v typescript-language-server >/dev/null 2>&1; then
    echo "✓ typescript-language-server installed."
    LSP_SERVER_INSTALLED=1
  else
    echo "✗ install succeeded but binary not on PATH. Check your npm global bin (npm config get prefix)."
    LSP_SERVER_INSTALLED=0
  fi
fi
```

The other three languages follow the same shape: prerequisite check → install → verify-on-PATH → report. **Do not** continue to (c) or (d) if (b) fails on its own prerequisite; the env var and plugin without a server is dead weight. Tell the operator what is missing and move on.

##### (c) Set the env var idempotently in the shell rc

```bash
case "$SHELL" in
  */zsh)  RC_FILE="$HOME/.zshrc" ;;
  */bash) RC_FILE="$HOME/.bashrc" ;;
  *)      RC_FILE="$HOME/.profile" ;;
esac

if ! grep -q 'ENABLE_LSP_TOOL=1' "$RC_FILE" 2>/dev/null; then
  {
    echo ""
    echo "# ApexYard: enable Claude Code LSP (added by /setup)"
    echo "export ENABLE_LSP_TOOL=1"
  } >> "$RC_FILE"
  echo "✓ ENABLE_LSP_TOOL=1 added to $RC_FILE"
else
  echo "✓ ENABLE_LSP_TOOL=1 already present in $RC_FILE (no change)"
fi
```

Tell the operator they need to either open a new shell or `source "$RC_FILE"` for the env var to take effect in the **current** shell: `/setup` cannot mutate the parent shell's environment from its own subshell.

##### (d) Print the verified plugin-install commands

The Claude Code plugin-marketplace command shape (`/plugin marketplace add`, `/plugin install <name>@<marketplace>`, `/reload-plugins`) is empirically stable as of Claude Code 2.1.138: verified end-to-end during me2resh/apexyard#215. The official Anthropic marketplace is `claude-plugins-official`; per-language plugin names come from the verified table at [code.claude.com/docs/en/discover-plugins](https://code.claude.com/docs/en/discover-plugins#code-intelligence).

The skill does **not** invoke these commands directly: `/plugin` is a Claude Code UI built-in, not a shell command, so a Bash call to it would silently no-op. The skill prints a copy-paste block for the operator to run inside Claude Code. Use the language → plugin map:

| Detected language | Plugin name |
|---|---|
| `typescript` | `typescript-lsp` |
| `python` | `pyright-lsp` |
| `go` | `gopls-lsp` |
| `rust` | `rust-analyzer-lsp` |

Print this block to the operator, substituting `{plugin-name}` for the detected language:

```
Final step — copy-paste these three commands into Claude Code (not the shell):

  /plugin marketplace add anthropics/claude-plugins-official
  /plugin install {plugin-name}@claude-plugins-official
  /reload-plugins

Then fully QUIT and RELAUNCH Claude Code (don't just /reload-plugins) so the
new shell inherits ENABLE_LSP_TOOL=1 from your rc file. /reload-plugins
reloads plugin state but does NOT re-read shell env, so the current Claude
Code process won't see the env var until you restart.

Verify after restart with `echo $ENABLE_LSP_TOOL` (should print 1).
```

**Always emit the `marketplace add` line.** The Anthropic docs claim `claude-plugins-official` is auto-loaded when Claude Code starts, but in practice the auto-add can be missing on a fresh install: operators who skip the `add` and run only `/plugin install` hit "Marketplace not found" and have to debug it themselves. The `add` is a no-op when the marketplace is already registered, so there is no downside to emitting it every time. **Do not** try to optimise it away based on a presumed-already-loaded check.

If a future Claude Code release changes the command shape, update the printed block here AND keep the docs URL above so a stale skill is recoverable from the link alone.

#### Step 2c.6: Smoke test

After Steps 2c.5 (b)–(d), run a single smoke test that confirms the server binary is on PATH and reports next-session behaviour:

```bash
case "$DETECTED_LANG" in
  typescript) BIN=typescript-language-server ;;
  python)     BIN=pyright ;;
  go)         BIN=gopls ;;
  rust)       BIN=rust-analyzer ;;
esac

if command -v "$BIN" >/dev/null 2>&1; then
  echo "✓ $BIN installed at $(command -v $BIN)"
else
  echo "✗ $BIN not on PATH after install — see install errors above"
fi

echo "ℹ Next Claude Code session (with ENABLE_LSP_TOOL=1 in your shell environment) will use LSP."
```

The smoke test is **diagnostic only**. It does NOT block Step 3. If the server is not on PATH, the operator gets a clear message and can fix it later; `/setup` should not refuse to finish the bootstrap over an LSP install hiccup.

#### Step 2c.7: Final summary line for this step

End Step 2c with a single status line capturing the outcome: used by Step 4's proposed-config summary so the operator can see at-a-glance what the skill changed:

```
LSP: server + env var configured ({detected-language} via {server-binary}, env var in {rc-file}); plugin-install commands printed for operator
LSP: already enabled on this machine — no changes
LSP: skipped (operator declined)
LSP: skipped (Windows — manual install required, see getting-started.md)
LSP: partial — server install or env var step failed (see above)
```

The "plugin-install commands printed" wording is accurate even after the empirically-verified copy-paste from Step 2c.5(d). The skill prints the three `/plugin …` commands but cannot invoke them itself (they are Claude Code UI built-ins, not shell commands), so the operator's copy-paste is the final piece.

Pick the line that matches the actual outcome. Do not claim "enabled" if any of (b)–(d) failed.

### Step 2d: Harness selection (skippable)

Use `AskUserQuestion` for harness selection. Recommend Claude Code first.
Preserve multiple selections and split the six options across wizard questions.
Use the numbered prompt below only when the harness lacks the tool.

Background. As of 2026-07-09 the framework's mechanical gates (merge gate, ticket-first, secrets scanning, red-CI block) reach beyond Claude Code through thin per-harness adapters. See `docs/harnesses/README.md`, the single source of truth for the support matrix. This step surfaces that matrix at onboarding time so a non-Claude-Code adopter does not have to discover `docs/harnesses/` on their own. It is deliberately light: Claude Code adopters (the default) answer one question and move on.

Ask:

```
Which harness(es) do you run ApexYard with?
  [1] Claude Code (default — the native, full experience)
  [2] opencode
  [3] pi (pi.dev)
  [4] Codex
  [5] Cursor
  [6] Other / not sure

[1-6, comma-separated for more than one — default 1]
```

**Branch on the answer:**

- **1 / default / empty** → print nothing further, continue straight to Step 3. This is the zero-friction path: most adopters are on Claude Code and should not see any more text.
- **6** → print one line: *"No adapter for that harness yet. The mechanical gates (`.claude/hooks/*.sh`) are portable bash; see `docs/harnesses/README.md` § 'Adapter-authoring pattern for future harnesses' if you want to write one."*: then continue to Step 3.
- **2 / 3 / 4 / 5 (one or more)** → for each selected harness, print its install command + its one precondition, sourced from `docs/harnesses/README.md` (read it fresh rather than hardcoding: the matrix is the single source of truth and does change). Snapshot below. Refresh from the doc before printing:

  | Harness | Install | Precondition | Tier |
  |---------|---------|---------------|------|
  | opencode | `bash bin/install-opencode-adapter.sh` | run opencode headless with `--auto` | ✅ tested in a real run |
  | pi | `bash bin/install-pi-adapter.sh` | run pi headless with `-a` / `--approve` | ✅ tested in a real run |
  | Codex | `bash bin/sync-codex-adapter.sh` | grant hook-trust: `/hooks` interactively, `--dangerously-bypass-hook-trust` for a one-off headless run, or a user-level `~/.codex/hooks.json` | ✅ tested in a real run |
  | Cursor | `bash bin/install-cursor-adapter.sh` | enable third-party configs; leftover full adapter must be replaced | ✅ native in the IDE (2026-09-16). CLI ignores hooks. Not in conformance CI |

  **Honesty is load-bearing here. Never round a harness's tier up.** Print the current row from `docs/harnesses/README.md`. For Cursor, say native in the IDE, the `cursor-agent` CLI ignores hooks, a leftover full adapter can lock the session, and conformance CI has no headless path. Do not restore the retired failClosed-only claim.

  For each selected harness, link the per-harness page for the full workflow: `docs/harnesses/<harness>.md` (e.g. `docs/harnesses/opencode.md`).

**Do not run the install command yourself.** This step is informational. Print the command and the precondition, do not execute `bin/install-*-adapter.sh` on the operator's behalf. They run it when they are ready; onboarding should not silently mutate a harness config the operator has not confirmed they want touched.

Record the pick (comma-separated list, or `claude-code` if 1/default) as `$SELECTED_HARNESSES` for the Step 4 summary line.

### Step 2e: Status band (optional, Claude Code only)

Skip this step when `$SELECTED_HARNESSES` does not include `claude-code`.

Use `AskUserQuestion` with one yes/no question. Recommend "n" first. Use this prompt only when the harness lacks the tool:

```
Show the ApexYard status band above the prompt? (y/n)
```

- **"n" or empty** → continue to Step 3.
- **"y"** → run these two commands from the ops-fork root, then continue to Step 3:

  ```bash
  claude plugin marketplace add ./ --scope local
  claude plugin install apexyard-status@apexyard --scope local
  ```

  `local` scope writes only to the uncommitted `.claude/settings.local.json`. Do not enable the plugin in `.claude/settings.json`. If a command fails, print the error and the two commands, then continue. The band is optional.

Record the answer as `$STATUS_BAND` (`on` or `off`) for the Step 4 summary line, for example `Status band: on (local scope)`. See `plugins/apexyard-status/README.md` and AgDR-0227.

### Step 3: Parse and map to defaults

From the user's description, extract:

| Field | Parse from | Default if not mentioned |
|-------|-----------|------------------------|
| `company.name` | Company name in the description | Ask explicitly: this one's required |
| `company.mission` | What they are building | `""` (leave blank, user fills later) |
| `tech_stack.language` | "TypeScript", "Python", "Go", etc. | `"TypeScript"` |
| `tech_stack.framework` | "React", "Vue", "Svelte", etc. | `""` (no frontend) |
| `tech_stack.backend` | "Express", "FastAPI", "SAM", etc. | Inferred from language |
| `tech_stack.database` | "PostgreSQL", "DynamoDB", "MongoDB", etc. | `""` |
| `tech_stack.hosting` | "AWS", "GCP", "Azure", "Vercel", etc. | `"AWS"` |
| `project_management.tool` | "GitHub Issues", "Linear", "Jira" | `"GitHub Issues"` |
| `quality.required_checks` | Inferred from stack | `[lint, typecheck, test, build]` |
| `team` | Team size / roles mentioned | Minimal default (1 tech lead) |

Also infer non-obvious settings:

- If they mention "SAM" → `tech_stack.iac: "AWS SAM"` and add `sam validate --lint` to implied checks
- If they mention "Terraform" → `tech_stack.iac: "Terraform"` and add `terraform validate`
- If they mention "no frontend" or do not mention a framework → `workflows.require_design_review: false` (no UI = no design gate)
- If they mention "solo" or "1 person" → simplify team to just them, `required_reviews: 0`

### Step 4: Present the proposed config

Show a clean summary (NOT raw YAML: a formatted table or bulleted list):

```
Based on your description, here's how I'd configure your fork:

Company: Example Labs
Stack: TypeScript + React (frontend), AWS SAM + DynamoDB (backend)
Hosting: AWS
CI checks: npm run lint, npm run typecheck, npm run test, npm run build, sam validate --lint
Tracker: GitHub Issues, 1-week sprints
Reviewers: Rex (code-reviewer agent) + you
Quality: 80% coverage target, thorough review style
Team: 1 tech lead (you)

Design review gate: ON (React = UI work)
AgDR gate: ON (default architecture paths)
Commit types: framework defaults (feat, fix, refactor, test, docs, chore, style, perf, build, ci, revert)
LSP: enabled (typescript via typescript-language-server, env var in ~/.zshrc, plugin: manual)
Harness: Claude Code (native — no adapter needed)
Status band: off

Use these defaults, or customize?
```

The Harness line reflects `$SELECTED_HARNESSES` from Step 2d: for a non-Claude-Code pick it reads for example, `Harness: opencode (adapter install command printed above — see docs/harnesses/opencode.md)`.

Include the Step 2c.7 status line verbatim if Step 2c ran. If `/setup --enable-lsp` was invoked (retrofit mode), the summary is just the single LSP status line: no other proposed-config fields, since those are already configured.

### Step 5: Confirm or customize

- **"yes" / "looks good" / "use defaults"** → proceed to Step 6.
- **"customize X"** → ask about the specific field, update, re-show the summary with the change highlighted, re-confirm.
- **"no, actually we use Y"** → re-parse, re-propose.

Do not loop more than twice. If the user keeps correcting, switch to "tell me exactly what to change" direct-edit mode.

### Step 6: Write onboarding.yaml + the .apexyard-fork marker

**First, ensure a real `onboarding.yaml` exists to edit (#517).** The real config is now GITIGNORED; a fresh fork ships only the tracked `onboarding.example.yaml` placeholder template. So if `onboarding.yaml` is absent, copy the example to it before editing:

```bash
ONBOARDING=$(portfolio_onboarding_path)
EXAMPLE="$(dirname "$ONBOARDING")/onboarding.example.yaml"
[ -f "$ONBOARDING" ] || cp "$EXAMPLE" "$ONBOARDING"
```

Then read `onboarding.yaml` (single-fork: fork root; v2 split-portfolio: the private sibling repo, resolved via `portfolio_onboarding_path`), replace placeholder values with the confirmed config, and write back. Preserve the file's structure and comments: the comments are documentation for future readers.

**Important:** use `Edit` tool to modify in-place, not `Write` to overwrite. This preserves comments and structure that the user did not touch.

In **single-fork mode** also write the `.apexyard-fork` marker at the fork root if it does not already exist (idempotent: content is ignored, presence is the signal):

```bash
if [ ! -f .apexyard-fork ]; then
  echo "# This file marks the directory as an ApexYard ops fork." > .apexyard-fork
  git add .apexyard-fork
fi
```

The marker is the v2 ops-fork anchor: every hook that walks up to find the ops fork looks for it first. Single-fork adopters benefit from the same anchor (cheaper presence test, and consistency with v2 split-portfolio adopters). The legacy `onboarding.yaml + apexyard.projects.yaml` walk remains as a fallback for un-migrated forks (so existing tests + un-migrated single-fork installs keep working without a migration).

In **split-portfolio v2 mode** the marker was already written in Step 2b. Skip the bash above.

After writing:

```bash
# #517: onboarding.yaml is GITIGNORED in single-fork mode — it stays LOCAL and
# must NOT be staged/committed (the block-onboarding-in-git.sh guard backstops
# this). In v2 mode the real config lives in the PRIVATE sibling repo, where it
# is committed (the sibling is private), so staging there is fine.
ONBOARDING=$(portfolio_onboarding_path)
case "$ONBOARDING" in
  "$(git rev-parse --show-toplevel)"/*)
    : # single-fork — do NOT stage onboarding.yaml; it's gitignored, kept local
    ;;
  *)
    # v2 mode — onboarding lives in the PRIVATE sibling repo. Stage it there
    # so the user can `git -C ../<sibling> diff --cached` before committing.
    sibling_root=$(git -C "$(dirname "$ONBOARDING")" rev-parse --show-toplevel 2>/dev/null)
    if [ -n "$sibling_root" ]; then
      (cd "$sibling_root" && git add onboarding.yaml)
    fi
    ;;
esac
```

In **single-fork mode** the config is intentionally NOT committed: tell the user:

```
onboarding.yaml written locally (it's gitignored — your real config stays on
this machine and is never published to the public fork or an upstream PR).
Nothing to commit. If a teammate needs the config SHAPE, edit and commit
onboarding.example.yaml instead.
```

In **v2 split-portfolio mode** the real config is committed in the private sibling repo: point the user there for the diff + commit:

```
onboarding.yaml updated and staged in the private portfolio repo. Review with
`git -C ../<sibling> diff --cached` and commit when you're happy.
```

### Step 7: Optionally seed the project registry

If the user mentioned a specific project in their description, offer to add it:

```
You mentioned a property management SaaS. Want me to register it as
your first managed project in apexyard.projects.yaml?
I'll need: repo name (owner/repo) and a short project name.
```

If yes → append to `apexyard.projects.yaml`, stage alongside `onboarding.yaml`.
If no → skip. They can add projects later with `/handover`.

### Step 7a: Single-fork agent-routing seeding (advisory)

For **single-fork mode** only: split-portfolio adopters already got `agent-routing.yaml` seeded into the private repo in Step 5.

The framework ships `<fork>/agent-routing.yaml.example` as the worked-examples file, and `.gitignore` already has `/agent-routing.yaml` excluded so adopters can edit locally without leaking overrides to the public fork. By default `/setup` does NOT auto-copy the example to `agent-routing.yaml`: single-fork adopters' overrides should not accumulate before they have made any. Mention the path explicitly so the operator knows where to start when they want to customise:

```
Agent routing (model + endpoint per agent) is in agent-routing.yaml at the
fork root. The framework ships `agent-routing.yaml.example` as a template;
`.gitignore` already excludes the working `agent-routing.yaml` file so
your overrides never leak to the public fork. When you're ready to
customise, run:

  cp agent-routing.yaml.example agent-routing.yaml
  $EDITOR agent-routing.yaml

The SessionStart sync hook (apply-agent-routing.sh) reads it on every
session start. See docs/multi-project.md § "Centralised agent routing".
```

No file writes here: purely informational. Added in #351 PR 3.

### Step 7b: Check GitHub Issues is enabled (github tracker only: #653)

GitHub disables **Issues on forks by default**, so a fresh fork that tracks via GitHub Issues will fail every issue-creating skill (`/feature`, `/bug`, `/task`, `/idea`, `/migration`, …) with a cryptic `the '<owner>/<repo>' repository has disabled issues` error. Catch it here, at first-run, instead.

This step is **gated on `tracker.kind`**: for `linear` / `jira` / `none` adopters, GitHub Issues being off is correct, so the probe is a silent no-op. Which repository to probe depends on the layout from Step 0.4. A passed probe is silent.

**When the layout is `local-copy`**, the issues live in the portfolio repository. Name it from config:

```bash
# layout: local-copy
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-read-config.sh"
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-tracker.sh"
PORTFOLIO_REPO=$(config_get '.portfolio.repo // empty')
if [ -z "$PORTFOLIO_REPO" ]; then
  echo 'portfolio.repo is not set in .claude/project-config.json. Set it to owner/name, then run /setup again.' >&2
elif ! tracker_check_issues "$PORTFOLIO_REPO"; then
  : # warning already shown; offer to enable below
fi
```

To enable issues there after a **y** to the offer below, run this command with the portfolio repository filled in:

```bash
# layout: local-copy
gh api -X PATCH "repos/<owner>/<name>" -F has_issues=true
```

**In every other layout**, probe the ops fork's repo:

```bash
# layout: not local-copy
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-read-config.sh"
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-tracker.sh"
FORK_REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null)
# tracker_check_issues prints a warning + the enable hint to stderr and returns
# 1 ONLY when this is a github tracker AND issues are confirmed disabled.
if [ -n "$FORK_REPO" ] && ! tracker_check_issues "$FORK_REPO"; then
  : # warning already shown — offer to enable below
fi
```

If `tracker_check_issues` reported disabled, **offer** (do not auto-run) to enable it:

```
GitHub Issues is off on <owner/repo> and your tracker is GitHub Issues.
Enable it now? (needs admin on the repo)
  [y] enable it now
  [n] skip — I'll print the command for later
```

On **y**, run the command for the layout and confirm: the `repos/` API command above in a local copy, or `gh repo edit <FORK_REPO> --enable-issues` otherwise. On **n**, print the one-liner and move on. Never enable silently. It is an externally-visible repo-settings change requiring admin scope, and the adopter may intend to track elsewhere. (In a split-portfolio **fork**, the issue-hosting repo is the public fork: probe the fork, which is what `gh repo view` returns. A local copy has no fork, so it probes the portfolio repository.)

### Step 7c: Record origin public proof for leak-hook exemption (#1477)

The staged and runtime leak hooks stay offline. They exempt origin identity only when local proof names origin itself (AgDR-0190). One proof path is `leak_protection.origin_verified_public` in `.claude/project-config.json`.

When `install.layout` is `local-copy`, skip this step. The local copy has no origin to prove. Do not run the helper.

Otherwise, run the helper once while network access is available:

```bash
bash bin/record-origin-verified-public.sh
```

The helper:

1. Parses the `origin` remote into an `owner/repo` slug.
2. Runs `gh repo view <slug> --json visibility,isFork`.
3. Writes `leak_protection.origin_verified_public` only when visibility is `PUBLIC`.
4. Removes an earlier key when GitHub reports the repo is not `PUBLIC`, for example after the repo was made private. Prints why the origin exemption is off.
5. Keeps an earlier matching key when the check itself fails (no `gh`, no network, no auth), and says so. Writes no new key in that case.

Show the helper's stdout to the operator. Do not invent a key by hand. Do not stage `.claude/project-config.json` (gitignored; see #1031). A private ops origin is expected and fine; the exemption simply stays off.

### Step 8: Clear the bootstrap marker (REQUIRED)

```bash
marker_home="$(git rev-parse --show-toplevel)"
. "$marker_home/.claude/hooks/_lib-session-markers.sh"
skill_marker=$(active_bootstrap_marker_path "$marker_home") || { echo "A session id is required. Restart through the harness adapter." >&2; exit 2; }
rm -f "$skill_marker"
```

Always remove the marker on a clean exit so subsequent edits in the same session go through the normal ticket gate. If `/setup` is interrupted before this step, `clear-bootstrap-marker.sh` (SessionStart hook) clears the marker when the same session restarts.

## Rules

1. **One question to start.** Do not ask about company, then stack, then team, then tools separately. One open-ended prompt, one natural-language response, one proposed config.
2. **Propose, do not interrogate.** Show the full config with sensible defaults and let the user correct. Most fields have obvious defaults from the description.
3. **Stage, do not commit.** The user should see the diff before it is committed. `/setup` stages; the user commits.
4. **Preserve structure.** `onboarding.yaml` has comments that explain each section. Do not blow them away: edit in place.
5. **Idempotent.** Running `/setup` again shows current config and asks what to update. Running with `--reset` clears and re-asks. Running with `--enable-lsp` retrofits the LSP step on an already-configured fork; if LSP is already enabled it is a no-op.
6. **Project-config is narrow.** `/setup` configures the FRAMEWORK (`onboarding.yaml`). Do not invent broad `.claude/project-config.json` policy by hand. Allowed writes: the split-portfolio `portfolio:` block (Step 2b) and `leak_protection.origin_verified_public` via `bin/record-origin-verified-public.sh` (Step 7c). Per-project config otherwise stays with `/handover` and `/idea`.
7. **Never auto-install language runtimes.** Step 2c installs LSP servers (e.g. `typescript-language-server`, `pyright`, `gopls`, `rust-analyzer`) but never the underlying runtime (`node`, `python`, `go`, `rustup`). If a runtime is missing, refuse the LSP install gracefully and tell the operator what to install.
8. **Print plugin-install commands. Never invoke them.** The Claude Code plugin marketplace command shape (`/plugin marketplace add`, `/plugin install`, `/reload-plugins`) is empirically stable: Step 2c.5(d) prints a copy-paste block for the operator. But `/plugin` is a Claude Code UI built-in, not a shell command, so the skill never runs the commands itself. It prints them. Always emit the `marketplace add` line. It is idempotent and recovers the case where the docs' auto-load claim does not fire on a fresh install.
9. **`docs/harnesses/README.md` is the single source of truth for harness support.** Step 2d summarises and links it. It never copies the capability matrix inline as a maintained duplicate. When printing a harness's install command / precondition / tier, read the doc fresh rather than trusting a stale table baked into this skill; the matrix changes as adapters move through live-verification. Never round a harness's tier up. Do not restore the retired failClosed-only claim for Cursor.

---

*Part of [ApexYard](https://github.com/me2resh/apexyard): multi-project SDLC framework for Claude Code · MIT.*
