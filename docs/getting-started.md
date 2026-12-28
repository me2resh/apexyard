# Getting Started with ApexYard

This page gives the short setup flow. See [`multi-project.md`](multi-project.md)
for the directory layout, daily workflow, upgrade path, and FAQ.

---

## Prerequisites

- GitHub access to create a private portfolio repo or join an existing one
- An installation of [Claude Code](https://claude.com/claude-code)
- Homebrew installs `jq` and `gh` with ApexYard. Other install paths run the shared dependency check.
- `apexyard doctor` offers to install missing tools after an explicit yes in an interactive terminal.
- The framework requires jq 1.6 or later. `apexyard init` also requires GitHub CLI (`gh`).
- **Windows**: Use [Git for Windows](https://gitforwindows.org) or WSL. The
  `.claude/hooks/*.sh` files use Bash. Native `cmd.exe` and PowerShell cannot
  run them. The project fixed the `C:`-drive path issue that [#691](https://github.com/me2resh/apexyard/issues/691) reports.
- Basic familiarity with Claude Code's `CLAUDE.md` system

After cloning, run `bash bin/apexyard doctor` before `/setup`, or use
`apexyard doctor` if the CLI is on PATH. `/preflight` runs the same checks
inside Claude Code. The report is read-only. Optional dependency installs require your explicit yes.
Exit codes are 0 (pass), 1 (warning), and 2 (failure).

On Windows, run the check in Git Bash or WSL. In Git Bash, doctor offers
winget commands for missing jq and gh. Non-interactive checks install nothing.
Set `APEXYARD_NO_INSTALL=1` to disable installation offers.

---

## Step 1: Create or join a portfolio

A local copy holds the framework files on your machine, with no git remote.
A portfolio repo holds your team configuration and project documents in one private repo.
New installs use this layout from v6.1.0.

### Install with npx

Run this command from the parent directory for both folders:

```bash
npx create-apexyard
```

The launcher installs the CLI and runs `apexyard init`.
Do not run init again after a successful install.

### Install with Homebrew

1. Install the CLI:

   ```bash
   brew install me2resh/tap/apexyard
   ```

2. Start init from the parent directory:

   ```bash
   apexyard init
   ```

Homebrew also installs `jq` and `gh`.
Init requires `git`, `jq`, and an authenticated GitHub CLI.
Use `gh auth login` when init asks you to sign in.

### Create a new portfolio

Interactive init asks:

```text
Parent folder. Init puts apexyard and the portfolio folder in it [/home/you/work]:
Create a new private portfolio repo, or join one that your company already has? (new/join) [new]:
gh is signed in as your-login. Press Enter to use that account.
GitHub account or organisation [your-login]:
Repository name [apexyard-portfolio]:
Coding agents. "installed" means that this computer has the command.
  claude    (installed)
  codex     (installed)
  cursor
  opencode
  pi
  other
Coding agent (claude, codex, cursor, opencode, pi, other) [claude]:
Use v6.2.0 at /home/you/work/apexyard with private portfolio your-org/apexyard-portfolio at /home/you/work/apexyard-portfolio.
Private repository: your-org/apexyard-portfolio (new, on GitHub)
Continue? (y/n) [y]:
```

Press Enter to use the value in brackets.
For a yes, no or choice question, init explains an unclear answer and asks again.
It stops after three unclear answers.
Init also asks again for an invalid organisation or repository name.

Init then does the setup for the agent that you selected:

| Agent | What init does | Open offer default |
|-------|----------------|--------------------|
| Claude Code | No setup is necessary. | yes |
| Codex | Generates the adapter in the local copy. You must trust the project hooks in Codex. | yes |
| Cursor | Prints the install command. That command changes `~/.cursor`. | no |
| opencode | Prints the install commands. They download npm packages. | no |
| pi | Prints the install commands. They download npm packages. | no |
| other | States that ApexYard has no adapter for this agent and enforces no gate. | no offer |

Init offers to open the agent only when the computer has its command.

Init creates these default folders:

```text
<parent>/
├── apexyard/             Local framework copy, no git remote
└── apexyard-portfolio/   Clone of one private portfolio repo
```

`<parent>` defaults to the current directory.
Use `--dir <parent>` to select another directory.
A custom repository name also changes the portfolio folder name.
Init never installs the local copy inside the package-manager directory.

The portfolio contains the registry, onboarding, project documents, custom skills, custom handbooks, agent routing, and the version marker.
The marker, `apexyard-portfolio.yaml`, records the team framework version.
Init commits the seed files and pushes them after it verifies repository privacy.
Project clones belong in the portfolio's ignored `workspace/` directory.

For a terminal-free install, pass an owner explicitly:

```bash
apexyard init --org OWNER --name apexyard-portfolio --dir ./team --yes
```

A command without a terminal, or with `--yes`, runs no agent setup. It prints the command instead.
Use `--agent NAME` to select your agent.
Use `--ref vX.Y.Z` to select a release at v6.1.0 or later.
Use `--dry-run` to display the plan without creating folders.
The default layout always uses a private portfolio.
`--public` requires the separate `--one-repo` layout.

### When a copy is already there

Init first looks for a local copy in `<parent>/apexyard`.
A local copy has its own `.git` folder with the local git value `apexyard.source`, which init writes.
Init treats a folder without them as occupied, because a repository can commit all the other files.
When it finds one, it shows the version and the portfolio before any account question.
Interactive init then offers these choices:

- `open`: open the copy. This is the default. For Codex, init checks the adapter against the framework files. When they differ, it prints the sync command and asks before it starts Codex.
- `update`: run `apexyard update --to` with the installer release. Init offers it only when that release is newer. The update keeps local edits and writes nothing on a conflict. It also writes the version pin in the portfolio for you to review and commit. Init does not run the Codex sync. For a Codex copy, it prints the command. First copy your own files in `.agents/skills` and `.codex` to another folder. Some versions of this command delete them.
- `other`: install in another folder.

Init offers no update when it cannot read the portfolio or the version of the copy.
With `--yes` or without a terminal, init prints the version, the folder and the update command.
It then stops and changes nothing.

### Join an existing portfolio

Run this command with the portfolio slug that a repository administrator supplies:

```bash
apexyard init --join OWNER/REPO --dir ./team
```

You can also select `join` at the interactive question.
The npx launcher accepts the same `--join OWNER/REPO` option.
If a new name already identifies a portfolio, interactive init asks `Join it instead? [Y/n]`.
Without a terminal, init prints the explicit join command instead.

Join verifies access, privacy, the portfolio signal, the version, and both target folders before it creates anything.
It accepts a valid marker or both `apexyard.projects.yaml` and `onboarding.yaml` on the default branch.
It uses the pin when one exists.
Without a marker, it uses the CLI release and leaves the team without a pin.
Join refuses versions below v6.1.0.

The local-copy folder must be absent or empty.
Join can reuse a portfolio clone whose `origin` matches the requested repo.
For an occupied target folder, use `--dir` with another parent.
If access fails, ask a repository administrator for access before repeating the command.
Join creates no local folders or ApexYard configuration on an access failure.

Join never writes to the shared portfolio repo or asks company questions.
A failed join removes folders that it created and keeps folders that already existed.
A warning about placeholder onboarding means the owner still needs to finish `/onboard`.

### Install ping

An install ping is one anonymous event that `apexyard init` sends after it creates or joins a portfolio.
The default endpoint is `https://apexyard.ai/i`.
The ping has five fields.
The fields are a random install id, the CLI version, your operating system, the agent tool, and the install channel.
The install channel is `brew`, `npx`, `curl`, or `unknown`.
Homebrew sets the channel to `brew`.
The npm launcher sets the channel to `npx`.
The curl installer sets the channel to `curl`.
The ping never holds a repository, organisation, user name, path, or code.
The service stores no IP address.
The website's CDN access logs record the IP of each request for 90 days.
Set `APEXYARD_TELEMETRY_URL` to send the ping to another endpoint.
Set `APEXYARD_TELEMETRY` to `0`, `false`, `off`, or `no` to switch the ping off.
These values ignore letter case.
`DO_NOT_TRACK=1` also switches the ping off.
On the first run, the CLI prints a notice.
The notice names the five fields, the endpoint, and the opt-out.
The ping becomes a dry run when `CI` is `true`, `1`, `yes`, or `on`, ignoring letter case.
A nonempty `JENKINS_URL`, `TF_BUILD`, or `GITHUB_ACTIONS` also selects a dry run.
`APEXYARD_TELEMETRY_DRY_RUN` selects a dry run for `1`, `true`, `TRUE`, `yes`, or `YES`.
These dry-run rules apply only to the default endpoint.
The CLI prints the event and sends nothing in that mode.
A custom `APEXYARD_TELEMETRY_URL` still receives the event.

### Start the first session

1. Open `<parent>/apexyard` in your agent.
2. Run `/onboard` for a new portfolio.
3. Run `apexyard doctor` to check your machine.

A joined teammate skips `/onboard`.
The optional `/tutorial` introduces the workflow.
Clone each project that you need into the configured workspace.
`apexyard start <ticket>` prints a clone command when a project clone is missing.

Init writes per-machine configuration, directory permissions, and git hooks in the local copy.
It trusts and saves that path for the CLI through `apexyard use`.
Session state and local settings stay on your machine.
For updates and current limitations, see [Upgrading](upgrading.md#local-copy-updates).

### Alternative: fork apexyard on GitHub

Your ops repo can also be a fork of ApexYard. GitHub does not allow a private
fork of a public repo. It is one repository with no nested install.

Visit [`github.com/me2resh/apexyard`](https://github.com/me2resh/apexyard).
Give it a star. Then fork it into your organisation. Keep `apexyard`, or rename the
fork to a name such as `your-org/ops`.

Then clone your fork locally:

```bash
gh repo fork me2resh/apexyard --clone
cd apexyard
```

Or with plain git:

```bash
git clone https://github.com/your-org/apexyard.git
cd apexyard
```

Add the upstream remote so you can pull updates later:

```bash
git remote add upstream https://github.com/me2resh/apexyard.git
```

Later, fetch and merge from `upstream/main` to update your fork:

```bash
git fetch upstream
git merge upstream/main
```

> **Using opencode, pi, or Codex?** The fork and clone steps use plain `git` and `gh`. Install your tool's adapter before the setup steps that follow. Each step also gives a manual file option. The enforced rules are the same in both paths.

---

## Step 2: Configure for Your Team

New local-copy installs use `/onboard` from Step 1.
Joined teammates reuse the shared configuration.
The manual steps below apply to existing fork layouts.

Edit `onboarding.yaml` with your company details:

```yaml
company:
  name: "Acme Corp"
  mission: "Making widgets simple"

team:
  - name: "Alice"
    role: "tech-lead"
    department: "engineering"
  - name: "Bob"
    role: "backend-engineer"
    department: "engineering"
  - name: "Charlie"
    role: "product-manager"
    department: "product"

tech_stack:
  language: "TypeScript"
  framework: "Next.js"
  database: "PostgreSQL"
  hosting: "Vercel"
```

---

## Step 3: Create the portfolio registry

Copy the example registry and list every repo you want under management:

```bash
cp apexyard.projects.yaml.example apexyard.projects.yaml
$EDITOR apexyard.projects.yaml
```

The minimal entry is:

```yaml
version: 1
projects:
  - name: example-app
    repo: your-org/example-app
    docs: projects/example-app
    status: active
```

Register your repo even if you have only one. The skills work the same whether you have 1 or 20.

The `CLAUDE.md` at the root of your fork is the stack entry point.
Claude Code reads it automatically when you start a session inside the fork. You need no additional configuration.

---

## Step 4: Start Using It

### Start a skill from the terminal

The CLI works from any folder and remembers the last trusted ops repo that you used. Run `apexyard use <dir>` to change it.

The CLI runs scripts only from an ops repo that you trust. A cloned repository can contain ApexYard files, so the files are not a proof.
The CLI trusts these folders:

- A folder that you select with `apexyard use <dir>`.
- A folder that `apexyard init` creates, or an existing copy that you select in init.
- The ops repo that an earlier version of the CLI saved.
- The ops repo that contains the `apexyard` command itself.

In another ops repo, a command shows the full path and asks you one time. The default answer is no.
`start`, `ticket`, `why`, `queue`, `check`, `review`, `security`, `qa` and `design` save nothing, so a yes applies to that command only.
Without a terminal, the command stops with an error code. Run `apexyard use <dir>` when you trust the folder.
Inside a trusted ops repo, the CLI ignores a nested folder that you did not trust.
The CLI also accepts the folder in the `APEXYARD_OPS_ROOT` variable, but it does not save it.

`apexyard use` without a folder shows the saved ops repo. An earlier version could save a folder without a question.
After an update, the CLI names that folder one time.
If you do not know the folder, select your own ops repo with `apexyard use <dir>`.
The earlier folder loses its trust when the CLI saves another ops repo, and the CLI prints a line about it.
`update` and `migrate` also print a line when they act on an ops repo above the nested one that you are in.
The list of trusted folders is `~/.config/apexyard/trusted-ops-roots`. To remove a folder, delete its line.
If it is also the saved ops repo, select another one with `apexyard use <dir>`.

### Open ApexYard with one word

Type `apexyard` in a terminal, in any folder. The CLI opens your agent in your ops repo.
The same trust check applies. Without a saved ops repo, the CLI prints the help and names `apexyard init` and `apexyard use <dir>`.
Without a terminal, the CLI prints the help.

### Fetch the requests that wait for you

A connected ApexYard server can hold requests that wait for you. Such a server has an MCP tool with the name `next_work`.

```bash
apexyard watch                  # starts /watch
```

`/watch` looks at once, and then every 5 minutes. For each request, the agent works with all rules and gates of ApexYard.

- Keep the window open. A look runs only while the agent is idle.
- Each look uses a little of your plan.
- To stop, ask the agent to stop watching, or close the window. `claude --resume` or `claude --continue` brings the loop back.
- A repeating look ends after 30 days. See the [Claude Code documentation](https://code.claude.com/docs/en/scheduled-tasks.md).
- To stop a permission question at each look, add the rule `mcp__<server>__next_work` yourself. Replace `<server>` with the name of your server.

To start `/watch` with the word `apexyard` alone, put this setting in `.claude/project-config.json` in your ops repo:

```json
{"watch": {"on_open": true}}
```

The setting is off by default. It counts only in this personal file. See [the configuration reference](project-config.md#open-with-watch).

### Start any skill

Every framework skill also runs from the terminal. The CLI opens Claude Code in your ops repo with the skill already started:

```bash
apexyard skills                 # list the skills
apexyard inbox                  # starts /inbox
apexyard code-review 42         # starts /code-review 42
apexyard start N --repo project # Create or reuse a ticket worktree.
apexyard check --repo project   # Run local advisory gate checks on the branch.
```

Use `apexyard start <ticket>` to open a ticket worktree and start an agent.
Use `N`, `repo#N`, `owner/repo#N`, or a GitHub link for the ticket.
The `ticket` command remains an alias.

`apexyard start <pull request link>` shows the linked ticket, the gates and the next action.
Then it opens your agent in the worktree of the pull request. A pull request from a fork gets no worktree.

These commands start one review skill for a pull request:

| Command | Skill |
|---|---|
| `apexyard review <PR>` | `/code-review` |
| `apexyard security <PR>` | `/security-review` |
| `apexyard qa <PR>` | `/works-check` |
| `apexyard design <PR>` | `/design-review` |

If the project list does not hold the repo, the command asks to run `/handover`.
Close the agent after the handover. The command then goes on with your first request.

The command resolves the repository in this order:

1. Use `--repo <name|owner/name>` when specified. The name is a registry project name.
2. Match the current folder's git origin to a registered project. This includes linked worktrees.
3. Read the repository and clone path from `apexyard.projects.yaml`. Use the configured portfolio registry path.
4. In the ops repository, select a registered project at the numbered prompt. With `--json` or no terminal, the command lists projects and exits with an error.
5. If no repository matches, the command prints one line with a `--repo` hint and exits with an error.

Use `--dry-run` to print the repository, ticket, and branch without changes.
Use `--json` to print `repo`, `ticket`, `branch`, `worktree`, and `clone` as JSON.
For a pull request, the JSON also holds `pr`, `state`, `fork`, `next_action`, and `items`. There, `ticket` is `owner/repo#N` or `null`.
Without `--dry-run`, the command prints these values before it starts work.
Use `--agent <name>` to select `claude`, `codex`, `cursor-agent`, `opencode`, or `pi`.
The default agent is `claude`. Each agent starts in the ticket worktree.
The agent reads the project rules through its framework adapter.
The `cursor-agent` CLI reads instructions but does not enforce hooks.

Use `apexyard check` to run the same class of gate checks on the current branch before you push.
The command runs `bin/run-pre-push-checks.sh` and `bin/run-configured-pre-push-checks.sh` when those scripts exist in the target tree.
It also runs the branch-name, commit-format, commit-refs, and secrets hooks with a synthetic payload.
It prints one line per check: `pass`, `FAIL`, or `not verified`.
A missing script, missing `jq`, missing base ref, detached HEAD, or missing `gh` for commit-refs yields `not verified`, never `pass`.
The command writes no file in the repository, no marker, and no git index change. It runs the scripts and hooks of the checked-out tree. Do not run it on a checkout you do not trust.
The result is advisory. The required check on the pull request decides.
Use `--repo <name|owner/name>` to select a registered project.
Use `--json` to print one object with `repo`, `branch`, `base`, `advisory`, and `checks`.
Each `checks` entry has `name`, `status` (`pass`, `fail`, or `not_verified`), and `message`.
The secrets hook scans staged changes only.
Exit `1` when any check fails. Exit `0` when no check fails. Exit `2` on resolution or usage errors.

Approval skills, such as `/approve-merge`, run only inside your agent. If `claude` is not on your PATH, the CLI prints the command to run in your agent tool.

### Ask Claude Code to act as a role

```text
Review this PR as the QA Engineer
```

```text
As the Security Auditor, check this code for vulnerabilities
```

### Use the workflow

```text
I'm starting work on ticket #42. Walk me through the SDLC process.
```

### Generate documents from templates

```text
Create a PRD for the user authentication feature
```

```text
Write a technical design for the payment processing system
```

### Record decisions

```text
I need to decide between PostgreSQL and DynamoDB for this service.
Create an AgDR.
```

### Turn on branch protection

Turn on required review and required status checks on your protected branches. The hooks help enforce rules but do not provide a security boundary. See the [Threat model](../SECURITY.md#threat-model).

---

## Terminal push hook (`core.hooksPath`)

The framework includes a `.githooks/pre-push` hook for `git push`. After installation, git runs it the same way for terminal pushes and Claude Code pushes. It runs two check sets in order. First, `bin/run-pre-push-checks.sh` runs the framework's hardcoded checks: markdownlint, shellcheck, and the subpack extraction smoke test. Then `bin/run-configured-pre-push-checks.sh` runs this repo's configured `.pre_push.commands`.

Plain rule (AgDR-0173, AgDR-0115): ApexYard runs `.pre_push.commands` only inside an ApexYard fork that has this hook installed. ApexYard never runs local pre-push checks in a managed-project clone. ApexYard never sets `core.hooksPath` in a managed clone (AgDR-0115). That clone's own CI is its fallback check.

Before AgDR-0173, the Claude Code hook (`pre-push-gate.sh`) ran a repository's `.pre_push.commands` itself, sometimes against the wrong repository (me2resh/apexyard#1366). It selected a target repository from the Bash command's text. No design of this method could make it sound. It could also pick the wrong repository. A heredoc, a quoted string, or a commit message could all look like a push without being one.

After AgDR-0173, `pre-push-gate.sh` runs no repository's commands. On every matching push, it only reminds the session to install the git hook above. It gives this reminder only when the session's working-directory repo is an ApexYard fork. In a managed-project clone, it prints at most a one-line note that ApexYard runs no checks there. It never suggests installing `core.hooksPath` in a repo that is not an ApexYard fork.

### `/setup` installs the hook automatically

As of me2resh/apexyard#1086, `/setup` runs `bin/install-git-hooks.sh` for you. After `/setup`, a fresh ops-fork clone has `core.hooksPath` pointing at `.githooks`.
The `check-git-hooks-installed.sh` SessionStart advisory gives warnings without blocking work, as `check-upstream-drift.sh` does. It warns if a clone's `core.hooksPath` has any of these conditions:

- It has no value.
- It points at a deleted directory.
- It still points into a different clone's `.git/hooks`.

If you skipped `/setup`, or want to run it by hand:

```bash
bash bin/install-git-hooks.sh
```

You can safely run the installer again. It repairs the stale pointers above automatically. It refuses to overwrite a `core.hooksPath` you deliberately set to something else unless you pass `--force`. See `bash bin/install-git-hooks.sh --help`.

Git stores `core.hooksPath` in each clone's configuration and never commits it. The installer must run once for each clone. Thus, `/setup` calls it for the ops fork instead of leaving a manual step for you to remember.

`/handover` deliberately does not call the installer for a newly cloned managed-project workspace. The installer only checks whether a `.githooks/` directory exists. It does not check the directory's source. If you run the installer against an arbitrary newly cloned third-party repo, the next ordinary git operation can execute that repo's committed hook scripts. This needs no push. The PR #1087 security review confirmed this HIGH finding.

See the "1.5-clone" step in `.claude/skills/handover/SKILL.md` for the full reason. The open follow-up me2resh/apexyard#1088 addresses protection for a managed-project clone's own terminal pushes without this risk.

`--global` also works (`git config --global core.hooksPath .githooks`) if you want to cover every clone on a machine at once. It affects every git repo on that machine, not only apexyard. If other repos include their own hooks under `.git/hooks/`, the global setting overrides those hooks. The installer's default configuration for each clone is safer.

### Missing tools degrade gracefully

Each check first looks for its tool. If `shellcheck` or `npx` is missing, the check prints installation instructions and skips the check (exit 0). The check never blocks a contributor who lacks a tool. The check still runs in CI.

### Emergency bypass

Use the bypass only for a real one-off emergency. Put `<!-- pre-push: skip -->` on its own line in the HEAD commit message (subject or body). A sentence that only mentions the marker does not bypass checks. The hook prints the bypass to stderr. You can see it in terminal output and find it with grep in history. The skip deliberately covers only one push per commit, not all future pushes.

```bash
git commit --amend -m "$(git log -1 --format=%B)
<!-- pre-push: skip -->"
```

### Checks in the set

| Check | What it catches | Tool required |
|-------|----------------|---------------|
| `markdownlint` | Malformed markdown, for example broken tables and duplicate headings, with markdownlint-cli2 | `npx` (Node.js) |
| `shellcheck` | Shell-script bugs, quoting issues, portability problems in `.claude/hooks/*.sh` | `shellcheck` |
| ~~`site-counts`~~ | Retired. The marketing site moved to me2resh/apexyard-site (#663). | None |
| `subpacks` | Marketplace sub-pack extraction smoke test. Confirms that extraction leaked no framework-private files. | none (bash) |

The check set deliberately excludes link-check (lychee). It runs slowly and needs network access, so it would delay pre-push checks too much.

### Writing-profile check (advisory)

`bin/run-pre-push-checks.sh` also runs `bin/check-writing-profile.sh` after the
checks above (me2resh/apexyard#1418 item 6). It reports semicolons and
sentences over 25 words in the Markdown lines a push adds, using the
controlled technical writing profile in `.claude/rules/writing-standard.md`.

This check is advisory only. It always exits 0. It never blocks a push, even
when it finds faults or crashes. Run it by hand before opening a PR:

```bash
bash bin/check-writing-profile.sh
```

---

## Managing model cost: why the main agent dominates spend

The per-agent model matrix ([AgDR-0050](agdr/AgDR-0050-agent-runtime-overhaul.md)) applies only to sub-agents. The main agent starts these sub-agents for reviews, QA, and analysis. The main agent adopts implementation, PM, and design work in the same thread. This design uses your primary tier, usually Opus. Thus, the `sonnet` implementation default never takes effect. This explains why the main agent uses most tokens.

Three methods control cost. They are in order of benefit for effort, best first:

1. Use `opusplan`: Opus plans and Sonnet executes. This gives the largest benefit without framework changes.
2. Use the thin-orchestrator pattern. Keep the Opus loop as a planner and coordinator. Assign implementation to `sonnet` build agents that the main agent starts with `/fan-out` or `Workflow`.
3. Add entries to `agent-routing.yaml` to set or route per-agent tiers.

See [`docs/orchestrator-cost-model.md`](orchestrator-cost-model.md) for the full explanation and the optional thin-orchestrator mode.

**Idle CI waits and the prompt cache.** The orchestrator uses a Monitor to wait for green CI before it starts a reviewer. The main conversation stays idle during this time. A subscription inside its usage limits keeps the main prompt cache for 1 hour. An API key, Bedrock, Vertex, or Foundry keeps it for 5 minutes. A CI wait longer than 5 minutes then rebuilds the whole main context. If you run outside subscription limits, set `promptCacheTtl` to `"1h"` in your Claude Code settings where your provider supports it. The `CLAUDE_CODE_PROMPT_CACHE_TTL` environment variable does the same. First, check that your provider accepts a 1-hour cache. See [`.claude/rules/pr-workflow.md`](../.claude/rules/pr-workflow.md) for the rule text.

**Bounding the main context.** On a 1M-context Opus model, Claude Code compacts at about 967K tokens by default. A long orchestrator session then carries a large context on every turn. The `autoCompactWindow` setting lowers the compaction point. The spike [GH-1637](spike-memos/GH-1637-compaction-threshold.md) shows that the setting limits the context per turn. The maximum context stayed 30K to 43K tokens below the window. The setting is optional. Use it only when long sessions carry more context than you want and you accept more compactions. If you use it, set it in your user settings, not in a shared project file:

```json
{
  "autoCompactWindow": 500000
}
```

- **Recommended value:** `500000`. This value is an extrapolation from windows of 100K to 400K. Criterion ac2-2 of the token-efficiency plan must confirm it with `bin/token-cost.py`.
- **Allowed values:** a whole number from `100000` to `1000000`. Claude Code limits it to the model window.
- **Other ways to set it:** use the `--autocompact` flag for one launch with Claude Code 2.1.221 or later. Use `/autocompact` for one model with 2.1.288 or later. Use `CLAUDE_CODE_AUTO_COMPACT_WINDOW` in scripts. The variable accepts a plain integer only.
- **Quality:** a lower window means more compactions. Each compaction can remove details from a long task. The spike used a weak quality test. Check long tasks after you set a low window.
- **Cost:** the spike found no cost saving. In two runs each, a window of 100K cost about 9 percent more than the default. Each compaction rebuilds the prompt cache. Do not go below 300K without a measurement.

---

## Optional: LSP-aware code navigation

Claude Code v2.0.74+ includes an LSP (Language Server Protocol) tool that answers semantic queries. Examples include these queries:

- Where does the code define this?
- Where does the code use this?
- What does this symbol resolve to?

The tool communicates with a language server instead of searching the file tree with grep. Servers include `tsserver`, `pyright`, `gopls`, and `rust-analyzer`. The tool stays off by default. You must enable it for each session.

### Why turn it on?

The LSP spike (PR #184, ticket #178) measured input-token cost for three representative queries on a real TypeScript backend (~9,750 LOC). Shallow semantic queries, such as single-symbol lookups and reference searches, cost ~3-15x less with LSP than with grep + Read. Multi-hop traces follow chains of definitions across modules. These traces cost only ~1.4x less, because the agent must still read prose to summarize behavior.

A Code Reviewer agent run on a typical PR can use fewer tokens. It can use a quarter to a tenth of the tokens of a review that uses grep. This applies when the review includes a few definition lookups. The agent can use the remaining token budget for review reasoning.

### Easy path: `/setup` automates it

Run `/setup` for the first run, or `/setup --enable-lsp` to add LSP to a fork that you already configured. The skill guides you through four things in one offer:

1. The skill detects your language from the `tech_stack` you described in `/setup`. The skill uses existing `onboarding.yaml` if you retrofit.
2. The skill installs the language server (`typescript-language-server`, `pyright`, `gopls`, or `rust-analyzer`). The skill uses the right package manager for the detected language.

   The skill refuses installation if the prerequisite runtime (`node`, `python`, `go`, or `rustup`) is missing. The skill never installs runtimes by itself.

3. The skill sets `ENABLE_LSP_TOOL=1` in your shell rc file (`~/.zshrc`, `~/.bashrc`, or `~/.profile`, depending on `$SHELL`).

   The skill makes this change only if it is not there yet.

4. The skill prints the verified plugin-install block for your language.

   Run its three commands inside Claude Code, not the shell: `/plugin marketplace add anthropics/claude-plugins-official`, `/plugin install <plugin-name>@claude-plugins-official`, and `/reload-plugins`. The skill replaces `<plugin-name>` with the name for your language, for example `typescript-lsp`, `pyright-lsp`, `gopls-lsp`, or `rust-analyzer-lsp`. The skill always prints the marketplace add command. The documentation states that `claude-plugins-official` loads automatically, but fresh installations do not always do this.

The skill defaults to on for typical machines with >= 4 cores AND >= 8 GB RAM. It defaults to off for machines with fewer resources. The operator can change either default. Repeated runs of `/setup --enable-lsp` do not repeat configuration changes. If the environment variable and server binary already exist, the skill reports "already enabled" and exits.

The first version of the LSP automation does not support Windows. On Windows, `/setup` shows a manual-install reference to this section and continues without LSP.

### Opt-in path: manual fallback (two pieces)

You can configure LSP manually instead of using the skill. Use this method on Windows if `/setup` declines to automate configuration. LSP needs two things:

- The environment variable `ENABLE_LSP_TOOL=1` (singular `_TOOL`, not plural).
- A per-language plugin from the official Anthropic marketplace.

LSP needs both. With only the environment variable, Claude Code has no plugin to communicate with. With only the plugin, the tool stays inactive.

Add the environment variable to your shell configuration file so each shell start loads it:

```bash
echo 'export ENABLE_LSP_TOOL=1' >> ~/.zshrc   # or ~/.bashrc
```

Then install the plugin for your language. Run these commands inside Claude Code, not your shell:

```text
/plugin marketplace add anthropics/claude-plugins-official
/plugin install <plugin-name>@claude-plugins-official
/reload-plugins
```

Replace `<plugin-name>` with one of these names:

| Language | Plugin |
|---|---|
| TypeScript / JavaScript | `typescript-lsp` |
| Python | `pyright-lsp` |
| Go | `gopls-lsp` |
| Rust | `rust-analyzer-lsp` |

Plugins also support C/C++, C#, Java, Kotlin, Lua, PHP, and Swift. See the [discover-plugins reference](https://code.claude.com/docs/en/discover-plugins#code-intelligence) for the full table. The marketplace add command makes no change if the marketplace already exists. The documentation states that `claude-plugins-official` loads automatically when Claude Code starts. Fresh installations can omit this automatic addition, so always include the command.

> **Warning: the current process does not see the environment variable.** The current Claude Code process does not read `ENABLE_LSP_TOOL=1` from your changed shell configuration file. `/reload-plugins` reloads plugin state but does not read shell environment variables again. After you add the environment variable and install the plugin, quit Claude Code fully. Then start Claude Code again. Check with `echo $ENABLE_LSP_TOOL` in a fresh shell. The command should print `1`.

### Per-language install notes

The framework encourages LSP for these four languages. Select the languages that your project uses. A repository with multiple languages can use several plugins together. The LSP tool selects the plugin for each file from its extension.

#### TypeScript / JavaScript: `tsserver`

The TypeScript compiler (`typescript` on npm) includes `tsserver`. Most TypeScript projects already have the compiler as a devDependency. If your repository has `node_modules`, you do not need to install another binary.

```bash
# Verify your project ships tsserver
npx tsserver --version 2>/dev/null || npm ls typescript

# Install the Claude Code plugin -- run inside Claude Code, not the shell:
#   /plugin install typescript-lsp@claude-plugins-official
```

#### Python: `pyright`

```bash
# Install pyright globally
npm install -g pyright

# Or per-project via uv / pip
uv add --dev pyright
# pip install pyright

# Then install the Python plugin -- run inside Claude Code, not the shell:
#   /plugin install pyright-lsp@claude-plugins-official
```

`pyright` uses `pyproject.toml` and `pyrightconfig.json` for path resolution. If your repository uses a virtualenv, the plugin needs the location of the virtualenv. Set `python.pythonPath` in `pyrightconfig.json`.

#### Go: `gopls`

```bash
# Install gopls (the official Go language server)
go install golang.org/x/tools/gopls@latest

# Verify it's on $PATH
which gopls

# Then install the Go plugin -- run inside Claude Code, not the shell:
#   /plugin install gopls-lsp@claude-plugins-official
```

`gopls` needs Go 1.21+ and a `go.mod` at the repository root. A cold start on a large monorepo can take 30 to 90 seconds while the module graph builds.

#### Rust: `rust-analyzer`

[rustup](https://rustup.rs/) includes `rust-analyzer`. Most Rust toolchains already have it.

```bash
# Add the component if it's missing
rustup component add rust-analyzer

# Verify
rust-analyzer --version

# Then install the Rust plugin -- run inside Claude Code, not the shell:
#   /plugin install rust-analyzer-lsp@claude-plugins-official
```

Cargo workspaces with many crates take a long time to index initially. See the caveat below.

### Caveats: what LSP does not solve

- **Cold-start latency on large repositories.** The first query to a fresh server needs time for indexing. A small library needs a few seconds. A Go monorepo or large Rust workspace needs 30-90s. A TypeScript project with thousands of files sometimes needs more time. Later queries in the same session are fast. Plan time for the first call in agent runs.
- **Cross-project portfolio queries still need grep.** LSP indexes one project at a time. Portfolio-wide skills include `/inbox`, `/tasks`, `/stakeholder-update`, and anything that collects information across `apexyard.projects.yaml`. These skills read many repositories and use grep + Read regardless of LSP state.
- **No new failure mode.** Skills that benefit from LSP include `/code-review`, `/threat-model`, and `/security-review`. They automatically use grep + Read when LSP is absent. These skills work without LSP and run faster with it.
- **Plugin marketplace links may move.** The plugin ecosystem is new. If a marketplace search shows multiple options for one language, select the plugin that the language's own community maintains. For example, select official `tsserver` instead of a third-party wrapper.

## Optional: Fallow static analysis (JS/TS)

For JavaScript / TypeScript projects, the Code Reviewer agent (Rex) can run [Fallow](https://docs.fallow.tools) static analysis during every code review. The analysis finds dead code, unused exports and dependencies, duplication, circular dependencies, and high complexity in changed code. It also previews fixes with a dry run. See `.claude/agents/code-reviewer.md` section 9 and [AgDR-0069](agdr/AgDR-0069-fallow-in-code-review.md).

You must enable this optional analysis. Rex runs it only when the diff touches `**/*.{js,jsx,mjs,cjs,ts,tsx}` AND the `fallow` CLI exists on `PATH`. If the CLI is absent, Rex silently skips the step. Reviews work without Fallow and give more information with it. Findings are advisory (`Nit` or `Pre-existing`). They never change a verdict on their own. The review only previews fixes (`fallow fix --dry-run`). It never changes your tree.

To enable it on a JS/TS project:

1. Install the `fallow` CLI with `cargo install fallow-cli`, or run it when needed with `npx fallow`.
2. Optionally, set `quality.fallow_review: false` in `onboarding.yaml` to disable the review analysis while keeping the CLI.

   An absent value or `true` enables analysis when the CLI exists.

Non-JS/TS stacks need no action. The language check prevents analysis of non-JS/TS diffs regardless of the flag. An absent `fallow` CLI also causes Rex to skip analysis. An unset `quality.fallow_review` equals `true`. This setting matters only for JS/TS projects that have the CLI and need to disable analysis.

## Optional: Local agent routing

Agents can optionally route through a local Ollama instance with a LiteLLM proxy. This keeps prompts away from cloud APIs for specific tasks, such as ticket triage, data-engineer SQL sketches, and exploratory rephrasing. See [`local-model-setup.md`](local-model-setup.md) for installation and configuration instructions.

You must enable local routing explicitly. If your `agent-routing.yaml` has no `endpoint:` field, every agent keeps its framework default. The default `/setup` output does not enable local routing.

Before you enable local routing, read the [local-model-routing spike memo](spikes/local-model-routing.md). It measured cold-start latency and tool-call reliability with real workloads. It recommends limited use, rather than whole-portfolio routing.

---

## Customization

### Adding a Custom Role

Create a new file in `roles/your-department/your-role.md`:

```markdown
# Role: [Role Name]

## Identity
You are a [Role Name]. You [primary responsibility].

## Responsibilities
- [Responsibility 1]
- [Responsibility 2]

## Capabilities

### CAN Do
- [Capability 1]

### CANNOT Do
- [Limitation 1]

## Interfaces
| Direction | Role | Interaction |
|-----------|------|-------------|
| Reports to | [Role] | [How] |

## Escalate When
- [Condition 1]
```

### Modifying a Workflow

Edit files in `workflows/` to match your team's process. For example, if you do not have a separate QA phase, remove it from `workflows/sdlc.md`.

### Adding a Template

Add new markdown templates to `templates/`. Add each template to the templates table in `docs/claude-md-reference.md`.

---

## What to Expect

After setup, Claude Code will:

- Understand your team structure and who does each task.
- Follow your SDLC and enforce workflow gates.
- Use your standards, with code reviews that follow the defined checklist.
- Generate structured PRDs, technical designs, and ADRs from templates.
- Track technical choices in Agent Decision Records.

---

## Troubleshooting

### Claude Code does not seem to know about the stack

Run Claude Code from inside your fork of apexyard, the ops repository. Claude Code automatically reads `CLAUDE.md` from the working directory's root. If you work one level deeper, for example inside `workspace/<project>/`, Claude Code reads that project's own `CLAUDE.md` instead.

### Claude Code does not apply roles correctly

Check that the role file exists in the expected path under `roles/`.

### A resumed session stalls with no hook running

A session can show "running UserPromptSubmit hooks" or a subagent can show "Running shell commands" for minutes, while no hook process exists.
An older Claude Code process that you suspended with Ctrl+Z can cause this.
It can hold the same session id as the resumed session.

Check for two processes with the same session id:

```bash
ps -ax -o pid,stat,command | grep -i claude
```

Look for two `claude` processes with the same session id, where one is in state `T` (stopped).
If you did not resume the session, its id may not show on the command line. Then look for an older `claude` process in state `T` that runs in the same folder.
End the stopped process with `kill <pid>`. Then send a new prompt in the resumed session.

### Workflows feel too heavy for my team

Edit `onboarding.yaml` to disable stages:

```yaml
workflows:
  require_prd: false
  require_technical_design: false
  require_qa_signoff: false
```

---

## Inspect PR Gates

Run `apexyard why N` from a registered clone or worktree.
Use a pull request link, `repo#N`, `owner/repo#N`, or `--repo <name|owner/name>` to select a repository.
From the ops repo, select a numbered project or use `--repo`.
The first line gives the next action. The full gate item table follows.

Run `apexyard queue` to list open PRs that need only owner approval.
The command reads each registered repository. It uses the existing PR gate evaluator.
The evaluator reports `awaiting_owner_only` in its JSON. The value is `true` when the owner record is the only open item.
The pre-merge QA stamp counts as an item. A PR with no QA stamp does not appear in the list.
The command skips drafts and PRs with a failed check, and it checks up to six PRs at the same time.
Unverified PRs appear separately. These commands do not write approval records or change git refs.

Use `--json` for these JSON shapes:

- `why`: `{repo, pr, next_action, verified, items}`.
  `items` contains the evaluator objects, including `section`, `name`, `status`, and `detail`.
  If the evaluator cannot run, the command exits 1 and emits `{repo, pr, next_action:null, verified:false, reason}`.
- `queue`: `{ready:[{repo,pr,url,title,next_action}], not_verified:[{repo,pr,reason}], blocked_count:N}`.
  A failed repository listing uses `pr:null`.
  `blocked_count` counts the PRs that do not wait only for the owner, including drafts and PRs with a failed check.
  It excludes unverified PRs.
- `status`: `{workspace, ticket, branch, role_set}`.
  Values match the briefing text, including placeholders and the role queue suffix.

An older portfolio can still list the example projects that came with ApexYard. The commands ignore them.
Run `apexyard clean-examples` in a terminal to remove them. It keeps each entry that you changed or added.
Use `apexyard clean-examples --dry-run` to list them without changes.

---

## Next Steps

- Browse the [roles](../roles/) to see all available role definitions.
- Read the [workflows](../workflows/) to understand the development process.
- Check the [templates](../templates/) for document formats.
- Star the [GitHub repo](https://github.com/me2resh/apexyard) for updates.

## Check and rescue framework drift

Drift means a framework-owned file differs from the installed release.
The release pin is `.claude/framework-version`, written by the release update flow.
Keep the pinned release tag available locally.
The checker does not fetch tags or branches.

```bash
apexyard doctor --drift
```

Use this command in CI.
Exit codes are `0` for clean, `1` for drift, and `2` for an error.
A missing pin counts as drift.
Explicit config file references with absent targets also count as drift.
The report separates your change from upstream change against locally available `upstream/main`.
SessionStart prints one advisory line when the check finds drift or cannot compare the pin.

An overlay stores your custom file outside the framework copy.
Rescue plans supported overlay copies without changing files:

```bash
apexyard doctor --drift --rescue
apexyard doctor --drift --rescue --apply
```

Application copies skill, template, and handbook edits into their matching custom directories.
Skill copies include supporting files because the overlay replaces the complete skill directory.
It then restores each in-place framework file from the pin.
Split portfolios use configured sibling skill and handbook directories.
Templates use `custom-templates/` beside the portfolio registry.
Existing overlay files or destination links stop application before any planned copy.
Hooks, settings, missing files, and files without an overlay home require manual review.
Run the drift check again after application.
Application reports the initial findings and returns `1` when findings existed.

Import a product repository's copied `.claude` directory:

```bash
apexyard doctor --drift --rescue --from /path/to/product/.claude
apexyard doctor --drift --rescue --from /path/to/product/.claude --apply
```

Shared files have paths in the pinned framework.
Shared edits can enter overlays.
Repo-only files have no pinned counterpart and stay in the product repository.
Duplicate candidates have conflicting names and descriptions, or repeat an agent role through matching metadata.
Review duplicate candidates and hooks manually.
Role detection uses exact metadata and canonical framework role names.
It cannot establish semantic equivalence.
Import preserves every source file, including shared edits.
