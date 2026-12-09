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
- Rex approved the current HEAD SHA.
- CI is green. Every check passes or skips, and one check at least passes.
- The branch is not behind its base.
- The PR is not a release, promotion or sync PR.
- The PR touches no excluded path.
- The command is the session's own `gh` merge, without `--auto` or `--admin`.

Any read error, malformed record or missing field blocks the merge.
The red-CI gate still runs on its own.

## Excluded paths

A window never covers a PR that touches one of these paths:

- `.claude/hooks/`, `.claude/settings*`, `.claude/rules/`, `.claude/agents/`, `.claude/skills/`, `.claude/commands/`, `.claude/project-config*` and `roles/`
- `.github/workflows/`, `.github/actions/`, `CODEOWNERS`, git hook folders, `.gitattributes` and `.gitmodules`
- Infrastructure and Terraform files and folders
- Deploy configuration, for example Dockerfiles, compose files, `deploy/`, `k8s/` and `helm/`
- Secret or credential files, for example `.env*`, keys and certificates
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
