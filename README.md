<p align="center">
  <a href="https://apexyard.ai"><img src="https://apexyard.ai/brand/apexyard-avatar-512.png" alt="ApexYard" width="88"></a>
</p>

<h1 align="center">ApexYard</h1>

<p align="center">
  <strong>Your agents write the code. Your process decides what merges.</strong>
</p>

<p align="center">
  <a href="https://github.com/me2resh/apexyard/releases"><img src="https://img.shields.io/github/v/release/me2resh/apexyard?color=2F6DF6&label=release" alt="Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow.svg" alt="License: MIT"></a>
  <a href="https://apexyard.ai"><img src="https://img.shields.io/badge/site-apexyard.ai-2F6DF6" alt="Site"></a>
  <a href="https://github.com/me2resh/apexyard/stargazers"><img src="https://img.shields.io/github/stars/me2resh/apexyard?style=social" alt="Stars"></a>
</p>

ApexYard gives your agents a team's process: tickets, plans, reviews, and your
rules. Then it checks every pull request, and merge stays closed until a named
person approves the exact commit.

me2resh created ApexYard and maintains it.

- **Before the code:** a ticket, a plan, and the rules guide the agent.
- **After the code:** an independent review runs, and merge stays closed until a
  named person approves the exact commit.
- **When something slips through:** the miss becomes a rule. Next time the rule
  guides the agent and the gate checks for it.

The framework runs in your repo as plain Markdown and shell. You create your own
ops repo from it, register your projects in one registry, and work across the portfolio from that
ops repo. Claude Code is the default driver. Other coding tools can use the same
rules through a small adapter.

<!-- DEMO_GIF: short demo recording goes here when available. Do not invent an image. -->

```mermaid
flowchart LR
  ticket[Ticket] --> agent[Agent]
  agent --> review[Review]
  review --> person[Named person]
  person --> merge[Merge]
  miss[Miss] --> rule[Becomes a rule]
  rule -.-> ticket
```

## At a glance

The [SDLC at a glance](docs/sdlc-at-a-glance.md) page shows the seven stages from Plan to Operate in one diagram.
For each stage, it names the agent, the skill or gate, and the human checkpoint.
It marks each part as built, in progress or not built.

## Contents

- [What makes it different](#what-makes-it-different)
- [What is inside](#what-is-inside)
- [Quick start](#quick-start)
- [Using another AI coding tool?](#using-another-ai-coding-tool)
- [Further reading](#further-reading)
- [Customization](#customization)
- [Contributing](#contributing)
- [Contributors](#contributors)
- [License](#license)

## What makes it different

| Area | Without ApexYard | With ApexYard |
|---|---|---|
| Code review | Ad-hoc prompts | Rex reviews every pull request. |
| Technical decisions | Lost in chat | Agent Decision Records preserve them. |
| Quality gates | Manual memory | Shell hooks block unsafe actions. |
| Merge approval | Informal LGTM | Rex and a named person approve the exact commit. |
| Misses | The same miss repeats | The miss becomes a rule the agent and the gate both use. |

More rows (migrations, architecture, portfolio view, upstream sync, roles,
onboarding): [`docs/whats-inside.md`](docs/whats-inside.md#more-ways-apexyard-differs).

### Who approves a merge

The human half of the merge gate never reads approvals from the forge. A bot or app approval on the PR never counts as the human approval.
The human half reads only one approval record. `/approve-merge` or the approval menu writes it after a person approves that PR at its head commit (`.claude/hooks/block-unreviewed-merge.sh` lines 20-46, `.claude/skills/approve-merge/SKILL.md`, `.claude/hooks/record-menu-approval.sh`, AgDR-0234).
The hook checks the `approved_by=user` field and the head SHA (`.claude/hooks/block-unreviewed-merge.sh` lines 702-736).
The optional `review_markers.require_posted_review` setting reads posted forge reviews for the agent-review half only (`.claude/hooks/block-unreviewed-merge.sh` lines 496-606, `.claude/hooks/_lib-tracker.sh` lines 2041-2049).
ApexYard runs with Claude Code, and with other coding agents through an adapter. Proof and limits for each agent are in [`docs/harnesses/`](docs/harnesses/). It runs next to any review agent. See [Run ApexYard next to another PR agent](docs/running-next-to-another-pr-agent.md).
The approval record is a local file. Its write gate is a backstop, not a security boundary (`docs/agdr/AgDR-0109-marker-write-gate-is-a-backstop.md`). Server-side branch protection is the hard control (`SECURITY.md` line 46).

## What is inside

Roles, hooks, skills, sub-agents, rules, workflows, and templates. Full
directory layout and component list:
[`docs/whats-inside.md`](docs/whats-inside.md).

## Quick start

Create or join a portfolio with npx:

```bash
npx create-apexyard
```

Or install with Homebrew:

```bash
brew install me2resh/tap/apexyard
apexyard init
```

Init asks whether to create a new private portfolio repo or join an existing one.
The default folders are `<parent>/apexyard` and `<parent>/apexyard-portfolio`.
The first holds the local framework copy with no git remote.
The second holds the team configuration and project documents in one private repo.
In a terminal, init asks for the parent directory and your coding agent.
Use `--dir <parent>` to select the directory without a question.
When the directory already holds a copy, init offers to open it, update it, or use another directory.

To join directly, use the portfolio slug from a repository administrator:

```bash
apexyard init --join OWNER/REPO
```

Join reads the team version pin and asks no company questions.
Open the local `apexyard` folder in your agent.
Run `/onboard` for a new portfolio.
Joined teammates skip onboarding.
After configuration, `/inbox` lists work across the portfolio.

Existing fork layouts keep their update path.
`apexyard init --one-repo` retains the previous single-repo install.
See [Getting started](docs/getting-started.md) for install options and the first session.
See [Upgrading](docs/upgrading.md) for local updates and portfolio pin review.
See [Multi-project setup](docs/multi-project.md) for layouts and daily work.

### Run a skill from the terminal

Run `apexyard skills` to list skills. Run `apexyard inbox` to start `/inbox`.

The CLI runs scripts only from an ops repo that you trust.
`apexyard init` trusts the repo that it creates. For your own clone or fork, run `apexyard use <dir>` one time.
In any other folder with ApexYard files, the CLI asks you in a terminal. Without a terminal, it stops.

The CLI works from any folder and remembers the last ops repo you used. Run `apexyard use <dir>` to change it.
Use `apexyard start <link>` with a GitHub issue or pull request link to open its worktree. `owner/repo#N` also works.
Use `apexyard review <link>` to start `/code-review` for a pull request.
Human approval skills must run inside your agent.

## Using another AI coding tool?

Claude Code is the default driver. The same rules reach other tools through a
small adapter. Dated proof and limits live in
[`docs/harnesses/`](docs/harnesses/).

| Tool | Status | Setup |
|------|--------|-------|
| Claude Code | Native | Nothing extra. Run `/setup`. |
| opencode | Proven | `bash bin/install-opencode-adapter.sh` |
| pi | Proven | `bash bin/install-pi-adapter.sh` |
| Codex | Proven | `bash bin/sync-codex-adapter.sh` |
| Cursor | Native in the IDE | Enable third-party configs, then `bash bin/install-cursor-adapter.sh` |
| agy (Antigravity CLI) | Live-checked by a person | `bash bin/sync-agy-adapter.sh` |
| omp (oh my pi) | Tested with a scripted model | `bash bin/install-pi-adapter.sh --target-dir <project>/.omp/extensions` |
| T3 Code (orchestrator) | Provider hooks, with Codex trust checks | [T3 Code setup](docs/harnesses/t3-code.md) |

## Further reading

- Agent authority and human gates: [Escalation pattern](docs/escalation-pattern.md)
- Run next to another review agent: [Run ApexYard next to another PR agent](docs/running-next-to-another-pr-agent.md)
- Site move note: [`docs/whats-inside.md`](docs/whats-inside.md#marketing-site)
- Roles, workflows, and templates: [`docs/whats-inside.md`](docs/whats-inside.md#roles)
- Project badges: [`docs/badges.md`](docs/badges.md)
- Status band above the prompt: [`docs/status-band.md`](docs/status-band.md)
- Unattended merges for a set time: [Approval windows](docs/how-to/approval-window.md)
- For AI coding agents: [`AGENTS.md`](AGENTS.md)

Built on two open standards: [AgDR](https://agdr.dev) and
[ORBIT](https://orbitspec.dev).

## Customization

Edit roles under `roles/`, workflows under `workflows/`, and templates under
`templates/`. The stack is Markdown files. Change what you need.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) for the fork, branch, PR, and review flow.
Open a Bug report or Feature request issue.
The [Code of Conduct](CODE_OF_CONDUCT.md) applies to all participation.
Report security issues in [SECURITY.md](SECURITY.md). Do not open a public issue for those.

## Contributors

Thanks to everyone who contributes code, documentation, bug reports, ideas, and feedback.

<p>
<a href="https://github.com/me2resh" title="me2resh"><img src="https://github.com/me2resh.png?size=100" width="64" height="64" alt="me2resh"></a>
<a href="https://github.com/AbdElrahmaN31" title="AbdElrahmaN31"><img src="https://github.com/AbdElrahmaN31.png?size=100" width="64" height="64" alt="AbdElrahmaN31"></a>
<a href="https://github.com/HishamM1" title="HishamM1"><img src="https://github.com/HishamM1.png?size=100" width="64" height="64" alt="HishamM1"></a>
<a href="https://github.com/tifa64" title="tifa64"><img src="https://github.com/tifa64.png?size=100" width="64" height="64" alt="tifa64"></a>
<a href="https://github.com/hossam-96" title="hossam-96"><img src="https://github.com/hossam-96.png?size=100" width="64" height="64" alt="hossam-96"></a>
<a href="https://github.com/aniketshukla1" title="aniketshukla1"><img src="https://github.com/aniketshukla1.png?size=100" width="64" height="64" alt="aniketshukla1"></a>
<a href="https://github.com/ahmedashraffcih" title="ahmedashraffcih"><img src="https://github.com/ahmedashraffcih.png?size=100" width="64" height="64" alt="ahmedashraffcih"></a>
<a href="https://github.com/ahmedk20" title="ahmedk20"><img src="https://github.com/ahmedk20.png?size=100" width="64" height="64" alt="ahmedk20"></a>
<a href="https://github.com/moussaws" title="moussaws"><img src="https://github.com/moussaws.png?size=100" width="64" height="64" alt="moussaws"></a>
<a href="https://github.com/a-abdellatif98" title="a-abdellatif98"><img src="https://github.com/a-abdellatif98.png?size=100" width="64" height="64" alt="a-abdellatif98"></a>
<a href="https://github.com/AhmedTheGeek" title="AhmedTheGeek"><img src="https://github.com/AhmedTheGeek.png?size=100" width="64" height="64" alt="AhmedTheGeek"></a>
<a href="https://github.com/MohammedEl-sayedAhmed" title="MohammedEl-sayedAhmed"><img src="https://github.com/MohammedEl-sayedAhmed.png?size=100" width="64" height="64" alt="MohammedEl-sayedAhmed"></a>
<a href="https://github.com/NagyWesley" title="NagyWesley"><img src="https://github.com/NagyWesley.png?size=100" width="64" height="64" alt="NagyWesley"></a>
<a href="https://github.com/sudanese" title="sudanese"><img src="https://github.com/sudanese.png?size=100" width="64" height="64" alt="sudanese"></a>
<a href="https://github.com/ahmed-bermawy" title="ahmed-bermawy"><img src="https://github.com/ahmed-bermawy.png?size=100" width="64" height="64" alt="ahmed-bermawy"></a>
<a href="https://github.com/Amal-ZM" title="Amal-ZM"><img src="https://github.com/Amal-ZM.png?size=100" width="64" height="64" alt="Amal-ZM"></a>
<a href="https://github.com/samahali" title="samahali"><img src="https://github.com/samahali.png?size=100" width="64" height="64" alt="samahali"></a>
<a href="https://github.com/bermawy-damlag" title="bermawy-damlag"><img src="https://github.com/bermawy-damlag.png?size=100" width="64" height="64" alt="bermawy-damlag"></a>
</p>

### Issue contributors

Thank you to everyone who opened issues, including bug reports, feature requests, questions, and documentation feedback.

<p>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aa-abdellatif98" title="a-abdellatif98"><img src="https://github.com/a-abdellatif98.png?size=100" width="64" height="64" alt="a-abdellatif98"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aa-elnemr" title="a-elnemr"><img src="https://github.com/a-elnemr.png?size=100" width="64" height="64" alt="a-elnemr"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aabbaseya" title="abbaseya"><img src="https://github.com/abbaseya.png?size=100" width="64" height="64" alt="abbaseya"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AAbdelrahman-Shahda" title="Abdelrahman-Shahda"><img src="https://github.com/Abdelrahman-Shahda.png?size=100" width="64" height="64" alt="Abdelrahman-Shahda"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AAbdElrahmaN31" title="AbdElrahmaN31"><img src="https://github.com/AbdElrahmaN31.png?size=100" width="64" height="64" alt="AbdElrahmaN31"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aabdoo303" title="abdoo303"><img src="https://github.com/abdoo303.png?size=100" width="64" height="64" alt="abdoo303"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aaelnemr" title="aelnemr"><img src="https://github.com/aelnemr.png?size=100" width="64" height="64" alt="aelnemr"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aahmedashraffcih" title="ahmedashraffcih"><img src="https://github.com/ahmedashraffcih.png?size=100" width="64" height="64" alt="ahmedashraffcih"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aahmedgemi" title="ahmedgemi"><img src="https://github.com/ahmedgemi.png?size=100" width="64" height="64" alt="ahmedgemi"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AAhmedTheGeek" title="AhmedTheGeek"><img src="https://github.com/AhmedTheGeek.png?size=100" width="64" height="64" alt="AhmedTheGeek"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aahmedwael216" title="ahmedwael216"><img src="https://github.com/ahmedwael216.png?size=100" width="64" height="64" alt="ahmedwael216"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aalalm3i" title="alalm3i"><img src="https://github.com/alalm3i.png?size=100" width="64" height="64" alt="alalm3i"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AAmal-ZM" title="Amal-ZM"><img src="https://github.com/Amal-ZM.png?size=100" width="64" height="64" alt="Amal-ZM"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aandrewa28" title="andrewa28"><img src="https://github.com/andrewa28.png?size=100" width="64" height="64" alt="andrewa28"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aasami-me" title="asami-me"><img src="https://github.com/asami-me.png?size=100" width="64" height="64" alt="asami-me"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aatlas-apex" title="atlas-apex"><img src="https://github.com/atlas-apex.png?size=100" width="64" height="64" alt="atlas-apex"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aaureyia" title="aureyia"><img src="https://github.com/aureyia.png?size=100" width="64" height="64" alt="aureyia"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Abaratsamara" title="baratsamara"><img src="https://github.com/baratsamara.png?size=100" width="64" height="64" alt="baratsamara"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Abatout" title="batout"><img src="https://github.com/batout.png?size=100" width="64" height="64" alt="batout"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Abermawy-damlag" title="bermawy-damlag"><img src="https://github.com/bermawy-damlag.png?size=100" width="64" height="64" alt="bermawy-damlag"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Abitwhispererrr" title="bitwhispererrr"><img src="https://github.com/bitwhispererrr.png?size=100" width="64" height="64" alt="bitwhispererrr"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aborzoj" title="borzoj"><img src="https://github.com/borzoj.png?size=100" width="64" height="64" alt="borzoj"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3ADr-kersho" title="Dr-kersho"><img src="https://github.com/Dr-kersho.png?size=100" width="64" height="64" alt="Dr-kersho"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Adrmas" title="drmas"><img src="https://github.com/drmas.png?size=100" width="64" height="64" alt="drmas"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aeibrahim95" title="eibrahim95"><img src="https://github.com/eibrahim95.png?size=100" width="64" height="64" alt="eibrahim95"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AEmanMamdouhWaed" title="EmanMamdouhWaed"><img src="https://github.com/EmanMamdouhWaed.png?size=100" width="64" height="64" alt="EmanMamdouhWaed"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aengnaruto" title="engnaruto"><img src="https://github.com/engnaruto.png?size=100" width="64" height="64" alt="engnaruto"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Ahamoda-dev" title="hamoda-dev"><img src="https://github.com/hamoda-dev.png?size=100" width="64" height="64" alt="hamoda-dev"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Ahazemahmedx0" title="hazemahmedx0"><img src="https://github.com/hazemahmedx0.png?size=100" width="64" height="64" alt="hazemahmedx0"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AHC12026" title="HC12026"><img src="https://github.com/HC12026.png?size=100" width="64" height="64" alt="HC12026"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AHishamM1" title="HishamM1"><img src="https://github.com/HishamM1.png?size=100" width="64" height="64" alt="HishamM1"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AHOSS11H" title="HOSS11H"><img src="https://github.com/HOSS11H.png?size=100" width="64" height="64" alt="HOSS11H"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Ahossam-96" title="hossam-96"><img src="https://github.com/hossam-96.png?size=100" width="64" height="64" alt="hossam-96"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aibrahim-gad" title="ibrahim-gad"><img src="https://github.com/ibrahim-gad.png?size=100" width="64" height="64" alt="ibrahim-gad"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Ajafarguzman666-ops" title="jafarguzman666-ops"><img src="https://github.com/jafarguzman666-ops.png?size=100" width="64" height="64" alt="jafarguzman666-ops"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AKarimEbrahemAbdelaziz" title="KarimEbrahemAbdelaziz"><img src="https://github.com/KarimEbrahemAbdelaziz.png?size=100" width="64" height="64" alt="KarimEbrahemAbdelaziz"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Akhaledmedra" title="khaledmedra"><img src="https://github.com/khaledmedra.png?size=100" width="64" height="64" alt="khaledmedra"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Amabdelaziz77" title="mabdelaziz77"><img src="https://github.com/mabdelaziz77.png?size=100" width="64" height="64" alt="mabdelaziz77"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AMahmoudELSharawy" title="MahmoudELSharawy"><img src="https://github.com/MahmoudELSharawy.png?size=100" width="64" height="64" alt="MahmoudELSharawy"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Amahmoudsobhy74" title="mahmoudsobhy74"><img src="https://github.com/mahmoudsobhy74.png?size=100" width="64" height="64" alt="mahmoudsobhy74"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AManito2z" title="Manito2z"><img src="https://github.com/Manito2z.png?size=100" width="64" height="64" alt="Manito2z"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AMedNewton" title="MedNewton"><img src="https://github.com/MedNewton.png?size=100" width="64" height="64" alt="MedNewton"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AMeDoTarek73" title="MeDoTarek73"><img src="https://github.com/MeDoTarek73.png?size=100" width="64" height="64" alt="MeDoTarek73"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AMina4lfy" title="Mina4lfy"><img src="https://github.com/Mina4lfy.png?size=100" width="64" height="64" alt="Mina4lfy"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AmohamedELamine" title="mohamedELamine"><img src="https://github.com/mohamedELamine.png?size=100" width="64" height="64" alt="mohamedELamine"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AMohammedEl-sayedAhmed" title="MohammedEl-sayedAhmed"><img src="https://github.com/MohammedEl-sayedAhmed.png?size=100" width="64" height="64" alt="MohammedEl-sayedAhmed"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Amosta7il" title="mosta7il"><img src="https://github.com/mosta7il.png?size=100" width="64" height="64" alt="mosta7il"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Amostiwheelietravel" title="mostiwheelietravel"><img src="https://github.com/mostiwheelietravel.png?size=100" width="64" height="64" alt="mostiwheelietravel"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Amoussaws" title="moussaws"><img src="https://github.com/moussaws.png?size=100" width="64" height="64" alt="moussaws"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Amuhammadattia95" title="muhammadattia95"><img src="https://github.com/muhammadattia95.png?size=100" width="64" height="64" alt="muhammadattia95"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3ANagyWesley" title="NagyWesley"><img src="https://github.com/NagyWesley.png?size=100" width="64" height="64" alt="NagyWesley"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Anickyreinert" title="nickyreinert"><img src="https://github.com/nickyreinert.png?size=100" width="64" height="64" alt="nickyreinert"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AnLoops" title="nLoops"><img src="https://github.com/nLoops.png?size=100" width="64" height="64" alt="nLoops"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AOmar-Elhorbity" title="Omar-Elhorbity"><img src="https://github.com/Omar-Elhorbity.png?size=100" width="64" height="64" alt="Omar-Elhorbity"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AOmarEhab007" title="OmarEhab007"><img src="https://github.com/OmarEhab007.png?size=100" width="64" height="64" alt="OmarEhab007"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AOmarElaraby26" title="OmarElaraby26"><img src="https://github.com/OmarElaraby26.png?size=100" width="64" height="64" alt="OmarElaraby26"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Aosama-abu-baker" title="osama-abu-baker"><img src="https://github.com/osama-abu-baker.png?size=100" width="64" height="64" alt="osama-abu-baker"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AOsamaAlSabry" title="OsamaAlSabry"><img src="https://github.com/OsamaAlSabry.png?size=100" width="64" height="64" alt="OsamaAlSabry"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Apsmend" title="psmend"><img src="https://github.com/psmend.png?size=100" width="64" height="64" alt="psmend"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Arafik-wahid-cubeish" title="rafik-wahid-cubeish"><img src="https://github.com/rafik-wahid-cubeish.png?size=100" width="64" height="64" alt="rafik-wahid-cubeish"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3ARef34t" title="Ref34t"><img src="https://github.com/Ref34t.png?size=100" width="64" height="64" alt="Ref34t"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Asamahali" title="samahali"><img src="https://github.com/samahali.png?size=100" width="64" height="64" alt="samahali"></a>
<a href="https://github.com/SecFathy" title="SecFathy"><img src="https://github.com/SecFathy.png?size=100" width="64" height="64" alt="SecFathy"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Asts1078" title="sts1078"><img src="https://github.com/sts1078.png?size=100" width="64" height="64" alt="sts1078"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Asudanese" title="sudanese"><img src="https://github.com/sudanese.png?size=100" width="64" height="64" alt="sudanese"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Atifa64" title="tifa64"><img src="https://github.com/tifa64.png?size=100" width="64" height="64" alt="tifa64"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Avjcv26" title="vjcv26"><img src="https://github.com/vjcv26.png?size=100" width="64" height="64" alt="vjcv26"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Ayahyakerba" title="yahyakerba"><img src="https://github.com/yahyakerba.png?size=100" width="64" height="64" alt="yahyakerba"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Ayehiagamalx" title="yehiagamalx"><img src="https://github.com/yehiagamalx.png?size=100" width="64" height="64" alt="yehiagamalx"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AYOoOUNiieeSS" title="YOoOUNiieeSS"><img src="https://github.com/YOoOUNiieeSS.png?size=100" width="64" height="64" alt="YOoOUNiieeSS"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AYoussef-AhmedX" title="Youssef-AhmedX"><img src="https://github.com/Youssef-AhmedX.png?size=100" width="64" height="64" alt="Youssef-AhmedX"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3Azeyadsleem" title="zeyadsleem"><img src="https://github.com/zeyadsleem.png?size=100" width="64" height="64" alt="zeyadsleem"></a>
<a href="https://github.com/me2resh/apexyard/issues?q=is%3Aissue%20author%3AZiadHosny" title="ZiadHosny"><img src="https://github.com/ZiadHosny.png?size=100" width="64" height="64" alt="ZiadHosny"></a>
</p>

When updating these credits, include new issue authors as well as pull-request contributors.
Use public GitHub handles and links. Describe each contribution accurately.

## License

MIT License. See [LICENSE](LICENSE) for details.
