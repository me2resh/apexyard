# Merge PRs unattended inside an approval window

An approval window lets the merge gate accept qualifying PRs without a per-PR human approval.
One owner answer opens the window for named repos until a fixed UTC time, at most 12 hours away.
Every merge still passes every gate. A PR that touches an excluded path always needs `/approve-merge`.
Design: [AgDR-0341](../agdr/AgDR-0341-approval-window.md).

## Get the feature

The feature ships in the framework release that includes me2resh/apexyard#2270.
Update each workspace to that release or a later one:

1. Run `apexyard update` from the ops fork. It starts `/update`.
2. Or run `/update` in a session in the ops fork.
3. Merge the sync PR that `/update` opens.

Before the release, a maintainer can test the change with `/update --from-dev`.
The feature stays off after the update until you opt in.

## Opt in a repo

Add the repo to `merge.approval_window.repos` in `.claude/project-config.json`:

```json
{
  "merge": {
    "approval_window": {
      "repos": ["your-org/your-repo"]
    }
  }
}
```

The default is `[]`. With the default, the gate never accepts a window.
The opt-in does not open a window. Only the owner's menu answer opens one.

## Open a window

1. Type `/approve-window your-org/your-repo`.
2. The session asks one menu question, for example `Approve merge window for your-org/your-repo?`.
3. Select the length: `1 h`, `4 h`, `8 h` or `12 h`.
4. For a custom length, type it as the free-text answer: `90m`, `6h` or `until 18:30` (local time today).
5. The hook writes the record with an absolute expiry and prints the window id and the expiry in UTC.

The hook refuses zero, more than 12 hours, an `until` time that is already past, and an unparseable value. It writes nothing and prints the reason.
Type `Not yet` to write nothing. The skill is human-only. The agent cannot start it, and the agent cannot choose, change or extend the length.

## What the gate checks

For each merge without a per-PR human marker, the gate allows the merge only when all of these hold:

- An active window covers this exact repo.
- The repo config turns the window on.
- Rex approved the current HEAD SHA in the marker file.
- Rex's posted review on the PR approves the current HEAD SHA.
- When the PR touches a security trigger path, Hakim's posted review approves the current HEAD SHA.
- When the repo's `works_check` has `required: true`, Salim's pre-merge QA stamps PASS at the current HEAD SHA.
- CI is green. Every check passes or skips, and one check at least passes.
- The branch is not behind its base.
- The PR is not a release, promotion or sync PR.
- The PR touches no excluded path.
- The command is the session's own `gh` merge, without `--auto` or `--admin`.
- The command pins the head with `--match-head-commit <full head SHA>`.

When every condition holds, the PR merges with no question to you.
When one condition fails, the gate holds the PR and writes the reason in the evidence file.
Any read error, malformed record or missing field blocks the merge.
The red-CI gate and the works gate still run on their own.

### Posted reviews

The gate reads the reviews on the forge, not only the local marker.
A review counts when it is on the current HEAD commit, nobody edited it, and its Verdict block says `**APPROVED**`.
The author must be the reviewer identity: the app bot when `review_identity.kind` is `github_app`, or else your operator login.
A Rex review starts with `## Code Review: PR #<number>`. A Hakim review starts with `## Security Review: PR #<number>`.
The latest review from that reviewer at HEAD decides.

### Security trigger paths

The list comes from the Security Auditor rows in `.claude/rules/role-triggers.md`.
It includes `auth/`, `crypto/`, `secrets/`, `.env*` and the trust chain.
The code is `.claude/hooks/_lib-security-paths.sh`.

### Pre-merge QA

Salim posts the result through `/code-review` step 8.
The comment starts with `## Pre-merge QA (Salim)` and holds one stamp line:

```text
<!-- apexyard-pre-merge-qa: sha=<full head SHA> status=PASS -->
```

The author must be an owner, a member or a collaborator of the repo, or the Rex account.
A later `FAIL` or `INCOMPLETE` stamp at the same HEAD replaces an earlier `PASS`.
When the gate cannot read the registry, it holds the PR.

### Pinned merge command

Use this command shape for a window merge:

```bash
gh pr merge 42 --repo your-org/your-repo --squash --match-head-commit <full head SHA>
```

GitHub refuses the merge when a push moves the head after the gate checks it.
The gate holds a command without the pin, with a different SHA, or with the SHA in a shell variable.

## Excluded paths

A window never covers a PR that touches one of these paths:

- `.claude/hooks/`, `.claude/settings*`, `.claude/rules/`, `.claude/agents/`, `.claude/skills/`, `.claude/commands/`, `.claude/project-config*` and `roles/`
- `.github/workflows/`, `.github/actions/`, `CODEOWNERS`, git hook folders, `.gitattributes` and `.gitmodules`
- Infrastructure and Terraform files and folders
- Deploy configuration, for example Dockerfiles, compose files, `deploy/`, `k8s/` and `helm/`
- Secret or credential files, for example `.env*`, keys, certificates and every file in a `secrets/` folder
- Agent and tool instructions: `CLAUDE.md`, `AGENTS.md` and `.mcp.json`
- CI helper scripts in `.github/scripts/`, `.github/dependabot.yml`, and CI files of other forges: `.gitlab-ci.yml`, `.gitlab/`, `.circleci/`, `azure-pipelines.yml`, `bitbucket-pipelines.yml` and `Jenkinsfile`
- `apexyard.projects.yaml` and `onboarding.yaml`

The list is code in `.claude/hooks/_lib-approval-window.sh`. No config key and no window changes it.

## End a window early

1. Type `/approve-window end`.
2. Select the window when the session asks.
3. Select `End merge window` in the menu.

No further merge uses that window.

## Read the report

Type `/approve-window report` to see each window, its status, the merged PRs and the held PRs.
Each held PR shows the reason.
The gate writes one evidence line for each decision in `.claude/session/approval-windows/<window-id>.evidence.jsonl`.

## Glossary

| Term | Definition |
|------|------------|
| Approval window | A human-approved period in which the merge gate accepts qualifying PRs without a per-PR human approval |
| Excluded path | A path that a window can never cover, so a PR that touches it always needs a per-PR human approval |
| Fail closed | On any error, block the action |
| Hold | The gate blocks one PR and records the reason, while the window stays open for other PRs |
| Pinned merge | A merge command that names the head SHA, so the forge refuses it after a new push |
