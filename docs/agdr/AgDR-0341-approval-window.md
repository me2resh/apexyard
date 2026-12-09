---
id: AgDR-0341
timestamp: 2026-12-09T04:30:00Z
agent: platform-engineer
model: claude-opus-5-5
session: gh2270-approve-window
trigger: user-prompt
status: executed
category: security
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# AgDR-0341: Approval windows for unattended merges

> In the context of PRs that finish while the owner is away, facing the rule that every merge needs a human approval, I decided to add a time-boxed human approval window that the merge gate checks per PR, to achieve unattended merges of low-risk PRs, accepting a text-match backstop as the only guard on the record file.

## Context

Issue me2resh/apexyard#2270 asks for unattended merges inside a window. The owner made these decisions on 9 Dec 2026:

- A window is one human approval for a batch, for a limited time, under conditions. It is not a flag that turns the gates off.
- The agent can never create, extend or widen a window.
- A window lasts at most 12 hours. It ends at a fixed absolute time.
- The human chooses the length when the window opens: 1 h, 4 h, 8 h, 12 h or a custom value. Only the menu path sets it.
- Each repo opts in through config. The default is off.
- A PR opened after the window starts is covered when it meets every condition.
- The default excluded-path list is the only list. No window or config adds to it or removes from it.

The owner added these decisions later on 9 Dec 2026, through a menu. A window merge also needs:

- Hakim's posted approval at the current head when the diff touches a Security Auditor trigger path.
- A pre-merge QA PASS from Salim at the current head when the repo's `works_check` has `required: true`.
- Rex's posted approval on the forge at the current head, in addition to the marker file.
- A merge command that is pinned to the head SHA that the gate checked.
- `CLAUDE.md`, `AGENTS.md`, `.mcp.json` and `.github/scripts/` in the default excluded paths.

When every condition passes, the window merges with no human question. When one condition fails, the gate holds the PR.

AgDR-0234 records the trust model for a menu approval. The harness runs a PostToolUse hook after `AskUserQuestion`. The hook reads the selected option from the harness payload. A PreToolUse guard blocks model writes of the record. AgDR-0104 says that guard is a text-match backstop.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| A config flag that turns off the per-PR human marker | Small change | The model can edit config. One edit removes the human from every merge. The owner rejected it |
| Host auto-merge (`gh pr merge --auto`) after a normal approval | No new gate code | The host merges later, outside the session gates. A later commit, red CI or a new excluded path is not checked again at merge time |
| A window record written by the menu hook from the harness payload, checked per PR by the merge gate | One human act covers a batch. Every merge still passes every gate. Evidence exists for each merge | The record file has the same trust level as a menu marker. The guard is a text-match backstop |
| An HMAC on the window record | The gate could reject a changed record | No file is unreadable by the model tools. A key the hook can read is a key Bash can read (AgDR-0234) |

## Decision

Chosen: **a window record written only by the menu hook, checked per PR by the merge gate**. It keeps the human approval a human act and keeps every merge inside the session gates.

### Record format and location

The record is `<ops root>/.claude/session/approval-windows/<window-id>.window`. The window id is the UTC creation time plus six random hex digits, for example `20261209T220000Z-a1b2c3`. The record holds exactly these `key=value` lines:

| Key | Value |
|-----|-------|
| `window_id` | The id. It must equal the file name and the creation time |
| `repos` | 1 to 10 unique `owner/repo` values, comma-separated |
| `expires_at` | Absolute UTC expiry, `YYYY-MM-DDTHH:MM:SSZ` |
| `created_at` | UTC time when the hook wrote the record |
| `approved_by` | `user` |
| `approval_channel` | `menu` |
| `record_version` | `1` |
| `conditions` | The fixed list of conditions the gate checks |
| `revoked_at` | Optional. UTC time when the owner ended the window |

The gate rejects a record with an unknown key, a repeated key, a missing key or a bad value. It rejects a record when `expires_at` is more than 12 hours after `created_at`. It rejects a record with a future `created_at`. It rejects a symbolic link.

### Human-menu path

The `/approve-window` skill is human-only (`disable-model-invocation: true`). It asks one question with this exact shape:

```text
Approve merge window for <owner>/<repo>[,<owner>/<repo>...]?
```

The owner chooses the window length in the answer (owner decision, 9 Dec 2026). The question carries no length or time, so the agent cannot choose, change or extend it. The answers are:

- Presets: `1 h`, `4 h`, `8 h` and `12 h`.
- Custom free text: `<N>m`, `<N>h` or `until HH:MM` in local time today.
- Decline: `Not yet`, `No` or `Cancel`. The hook writes nothing.

`record-menu-approval.sh` computes `created_at` and the absolute `expires_at` from that answer at write time. It refuses zero, more than 12 hours, an `until` time that is already past, and an unparseable value. A refusal writes nothing and prints a clear reason. A menu timeout writes nothing.

### Opt-in

`merge.approval_window.repos` in `.claude/project-config.json` lists the opted-in repos. The default is `[]`. The opt-in is necessary but not sufficient. A repo must be in the config and in an active human window. The opt-in cannot create, extend or widen a window.

### Excluded paths

The floor is code in `_lib-approval-window.sh`. No config key and no window field changes it. The list covers these classes:

- `.claude/hooks/`, `.claude/settings*`, `.claude/rules/`, `.claude/agents/`, `.claude/skills/`, `.claude/commands/`, `.claude/project-config*` and `roles/`
- `.github/workflows/`, `.github/actions/`, `CODEOWNERS`, `.githooks/`, `.husky/`, `.gitattributes` and `.gitmodules`
- Infrastructure and Terraform: `infra/`, `infrastructure/`, `terraform/`, `terragrunt/`, `*.tf`, `*.tfvars`, `*.hcl` and Terramate files
- Deploy configuration: `deploy/`, `k8s/`, `helm/`, `charts/`, Dockerfiles, compose files and host deploy files
- Secret or credential files: `.env*`, keys, certificates, keystores, files with `secret` or `credential` in the name, and every file in a `secrets/` folder at any depth
- Agent and tool instructions: `CLAUDE.md` and `AGENTS.md` at any depth, and `.mcp.json`
- CI helpers and CI files of other forges: `.github/scripts/`, `.github/dependabot.yml`, `.gitlab-ci.yml`, `.gitlab/`, `.circleci/`, `azure-pipelines*.yml`, `bitbucket-pipelines.yml` and `Jenkinsfile*`
- `apexyard.projects.yaml` and `onboarding.yaml`

The agent and tool instruction files change what an agent does in every later session. A CI helper script runs with the CI token. Rex's review of #2275 found the `secrets/` folder and the other-forge CI gaps.

The match ignores letter case. The gate checks the current name and the previous name of a renamed file.

### Gate branch

`block-unreviewed-merge.sh` calls `approval_window_gate` only when no per-PR human marker exists. The branch runs after the Rex marker check and the posted-review check. It allows the merge only when all of these hold:

1. An active window exists for this exact repo. Any invalid window record blocks every window merge.
2. The repo is in `merge.approval_window.repos`.
3. The command is a `gh` merge without `--auto` or `--admin`.
4. The command carries `--match-head-commit <sha>` with the checked HEAD SHA.
5. Rex's marker equals the current HEAD. The carry-over rules of AgDR-0330 do not apply.
6. The forge reports the PR open at that HEAD.
7. The PR is not a release, promotion or sync PR.
8. The forge file list is complete and has no excluded path.
9. `is_pr_behind_base` returns `false`.
10. `gh pr checks` exits 0, every row passes or skips, and one row at least passes. The gate reads the state from the second tab-separated field.
11. Rex's posted review at HEAD has an **APPROVED** verdict.
12. When a changed file is a Security Auditor trigger path, Hakim's posted review at HEAD has an **APPROVED** verdict.
13. When the repo's `works_check` has `required: true`, a pre-merge QA PASS is stamped at HEAD.

`block-merge-on-red-ci.sh` still runs as its own gate. Any read error, timeout or bad response blocks.

### Forge evidence

The gate makes one GraphQL read for conditions 11 to 13. The read returns the viewer login, the PR head, the last 100 reviews and the last 100 comments. A failed read, a GraphQL error, a missing list or a changed head holds the PR.

**Rex at the head (condition 11).** The gate reads the posted review, not only the marker. An agent can write a marker file. A posted review has an author that the forge records. The gate selects the latest review that meets all of these rules:

- The review commit is the current HEAD.
- The review is not edited.
- The author is the reviewer identity. With `review_identity.kind: github_app`, the author is the app bot (`review_identity.app_slug`). Otherwise the author is the operator login, which is the GraphQL viewer. This is the identity that `tracker_review_submit` uses (AgDR-0235). An empty `review_identity.kind` read holds the PR.
- The body has the line `## Code Review: PR #<pr>` and the footer `Reviewed by Rex (Code Reviewer Agent)`.

That latest review must have the line ``Reviewed commit: `<head>` `` and a `**APPROVED**` line in its Verdict block. The state must not be `CHANGES_REQUESTED`. The verdict lives in the body (AgDR-0075). GitHub refuses an APPROVE state on the operator's own PR, so a `COMMENTED` review with an approving body counts. These are the same body rules that `review_write_rex_approved` applies before it writes the marker.

In operator mode, the session and Rex post with the same login. The forge check then proves that a Rex review exists at the head on the forge. It does not prove a second identity. Only `github_app` mode adds a second identity.

**Hakim for security paths (condition 12).** The trigger list is the Security Auditor "Diff/path" rows in `.claude/rules/role-triggers.md`: `auth/`, `crypto/`, `secrets/`, `.env*` and the trust chain. That list was inline in `detect-role-trigger.sh`. It now lives in one helper, `_lib-security-paths.sh`. `detect-role-trigger.sh` and the window gate both call it. The window gate lowercases the path first, so a case change cannot skip Hakim. The role table also names user data. The source list has no path pattern for it, so the helper adds none. Hakim's review must meet the Rex rules above, with the heading `## Security Review: PR #<pr>` and the footer `Reviewed by Hakim (Security Auditor)`. Many trigger paths, for example `.env*` and the trust chain, are also excluded paths. The gate holds those PRs before it reads the forge.

**QA when required (condition 13).** The gate reads `works_check` the same way as `/code-review` step 8 and `require-works-verdict.sh`: `portfolio_registry`, then `works_config`. With no registry file, or no `works_check` text in it, QA is not required. An unreadable or unparseable registry holds the PR. With `required: true`, the gate applies the step 8 rules. The comment or review starts with `## Pre-merge QA (Salim)`. It is not edited. It holds one line `<!-- apexyard-pre-merge-qa: sha=<full head sha> status=PASS -->`. The author is `OWNER`, `MEMBER` or `COLLABORATOR`, or the Rex account. The latest stamp at the head decides, so a later FAIL replaces an earlier PASS. The window does not use the carry-over rule of step 8, because condition 5 already needs Rex at the exact head. `require-works-verdict.sh` still runs as its own gate.

### Pinned merge

Options for condition 4:

| Option | Pros | Cons |
|--------|------|------|
| The gate rewrites the merge command to add the pin | The session types less | A PreToolUse gate in this framework blocks or allows. It does not change a command. A rewrite makes the gate a second command builder |
| The gate holds an unpinned command | The command text the gate checks is the command that runs. The rule is one regular expression | The session must type the pin |

Chosen: **hold an unpinned command**. A window merge already supports `gh` commands only. The gate holds `tracker_pr_merge` and `glab` because their command text does not show the final `gh` arguments. `tracker_pr_merge` adds `--match-head-commit` only when the caller passes its seventh argument, so the gate cannot prove the pin from the call text. For a direct `gh pr merge`, `--match-head-commit <sha>` makes GitHub refuse the merge when a push moves the head after the check. Every pin value must equal the checked head. A value in a shell variable is not a pin, because the gate cannot read it.

### Evidence, revoke and report

The gate appends one JSON line to `<window-id>.evidence.jsonl` for each window decision. The line holds the PR, the SHA, the time, the window id, the decision, the reason and the conditions checked. The gate blocks an allowed merge when it cannot write the line.

The owner ends a window through the same menu path. The question is `End merge window <window-id>?` and the option is `End merge window`. The hook adds `revoked_at`. The gate then treats the window as ended.

`/approve-window report` lists each window with its merged and held PRs and a reason for each. When a merge attempt finds an ended window for its repo, the gate prints the report command.

### Guard

`block-forged-menu-approval.sh` blocks a Write, Edit or MultiEdit to `.claude/session/approval-windows/`. It blocks a Bash command that names that directory and writes, deletes, copies, moves or links. It blocks a Bash command that names a window writer function.

## Consequences

- One human menu answer can cover many PRs for at most 12 hours.
- A PR that touches an excluded path always needs a per-PR human approval.
- No environment variable and no config key can create, extend or widen a window. The gate reads the clock from `date`, not from an override.
- The guard is a text-match backstop (AgDR-0104). A hidden spelling of the directory name can still write a record. This is the same limit that AgDR-0234 accepts for menu markers.
- A malformed window record blocks all window merges until the owner removes it.
- A convoy check that runs the merge gate can write an `allowed` line without a merge. The report shows that PR as `allowed, not merged`.
- Window merges support GitHub only. A GitLab or wrapper merge command is held.
- A window merge costs one more GraphQL read for each PR.
- A Rex or Hakim review with an edited body does not count. The reviewer must post a new review.
- With `review_identity.fallback: comment`, a failed app post goes out with the operator login. The window then holds that PR, because the author is not the app bot.
- Each window record lists the new conditions. A record with the earlier list is invalid, so it blocks window merges until the owner removes it.

## Artifacts

- Issue: me2resh/apexyard#2270
- Trust model: AgDR-0234
- Backstop limit: AgDR-0104
- Library: `.claude/hooks/_lib-approval-window.sh`
- Security trigger list: `.claude/hooks/_lib-security-paths.sh`
- Works config reader: `.claude/hooks/_lib-works-verdict.sh` (AgDR-0335)
- Reviewer identity: AgDR-0235. Verdict in the body: AgDR-0075
- Recorder: `.claude/hooks/record-menu-approval.sh`
- Guard: `.claude/hooks/block-forged-menu-approval.sh`
- Gate: `.claude/hooks/block-unreviewed-merge.sh`
- Skill: `.claude/skills/approve-window/SKILL.md`
