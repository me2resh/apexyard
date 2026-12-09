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
- Secret or credential files: `.env*`, keys, certificates, keystores and files with `secret` or `credential` in the name
- `apexyard.projects.yaml` and `onboarding.yaml`

The match ignores letter case. The gate checks the current name and the previous name of a renamed file.

### Gate branch

`block-unreviewed-merge.sh` calls `approval_window_gate` only when no per-PR human marker exists. The branch runs after the Rex marker check and the posted-review check. It allows the merge only when all of these hold:

1. An active window exists for this exact repo. Any invalid window record blocks every window merge.
2. The repo is in `merge.approval_window.repos`.
3. The command is a `gh` merge without `--auto` or `--admin`.
4. Rex's marker equals the current HEAD. The carry-over rules of AgDR-0330 do not apply.
5. The forge reports the PR open at that HEAD.
6. The PR is not a release, promotion or sync PR.
7. The forge file list is complete and has no excluded path.
8. `is_pr_behind_base` returns `false`.
9. `gh pr checks` exits 0, every row passes or skips, and one row at least passes.

`block-merge-on-red-ci.sh` still runs as its own gate. Any read error, timeout or bad response blocks.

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

## Artifacts

- Issue: me2resh/apexyard#2270
- Trust model: AgDR-0234
- Backstop limit: AgDR-0104
- Library: `.claude/hooks/_lib-approval-window.sh`
- Recorder: `.claude/hooks/record-menu-approval.sh`
- Guard: `.claude/hooks/block-forged-menu-approval.sh`
- Gate: `.claude/hooks/block-unreviewed-merge.sh`
- Skill: `.claude/skills/approve-window/SKILL.md`
