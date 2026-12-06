---
name: convoy
description: Build approved PR integration states locally. Slice 2 performs a dry run only.
disable-model-invocation: true
argument-hint: "<owner/repo> <pr> [pr ...] | --cleanup <owner/repo>"
---

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

# /convoy

This slice builds prefix commits locally and reports their trees. A prefix commit integrates each preceding PR in order.
It dispatches no CI run and merges no PR. Only a human invokes this skill (AgDR-0336).

Read `.claude/rules/writing-standard.md` before writing the report.

## Prerequisites

Require Git 2.38 or later, jq, and the GitHub tracker.
Resolve the workspace clone and the ops marker home through the existing portfolio helpers.
Read configuration from the ops marker home.
Require each PR's existing `/approve-merge N --no-merge` approval.
Write no approval marker.

Before enabling convoys, inspect every push-triggered workflow.
Confirm that a convoy ref cannot start an unintended deployment or expose secrets.
Enable `merge.convoy.enabled` only after this check.
Configure a nonempty `merge.convoy.workflows` list.
Add this pattern to the project's existing `branch.extra_patterns` list:

```text
^convoy/[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}-p[1-4]$
```

## Process

1. Parse the repository and ordered PR numbers. Accept `--cleanup` without PR numbers.
2. Source `_lib-read-config.sh` and `_lib-convoy.sh` from the ops marker home.
3. Call `convoy_preflight <repository> <PRs...>` unless cleanup was requested.
   Preserve its JSON plan. Stop on any refusal. This step writes nothing.
4. Call `convoy_sweep_plan <repository> <clone>` before taking any lock.
   Preserve its JSON output. Stop if the scan fails.
5. Delete each listed ref through the literal deletion path below.
   Call `convoy_finish_sweep <clone> <sweep-plan>` after every deletion succeeds.
   On failure, print the remaining ref names and preserve the metadata.
6. For `--cleanup`, report the sweep result and stop. Preserve every live lock and its refs.
7. Generate a convoy ID with the UTC timestamp and six random hexadecimal characters.
   Use the shape `20261205T101500Z-3f9a1c`.
8. Resolve `convoy_lock_path <repository> <base>`.
   Call `convoy_lock <path> <convoy-id> <session-id>`.
   Stop if a live lock remains. Exclusive creation prevents concurrent runs.
9. Call `convoy_build <clone> <preflight-plan>`.
   Preserve the returned prefix SHAs and tree IDs. A conflict stops this dry run.
10. Report each PR, prefix SHA, tree ID, and build result.
    State that this dry run provides no CI evidence and authorizes no merge.
11. On every reached exit after lock creation, call `convoy_unlock <path> <convoy-id>`.
    This dry run creates no evidence record and publishes no prefix ref.
    After an interruption, the next invocation sweeps stale state.

## Literal ref path

Slice 2 does not publish prefix refs during a dry run.
The publication path for later orchestration uses the following command shape.
Replace every example value with a resolved literal value before execution.
Use one Bash call for each command. Never place these commands inside a function or script.
Never combine refspecs. Never execute a generated command through `eval`.

```bash
git -C /path/to/workspace/clone push origin 0123456789abcdef0123456789abcdef01234567:refs/heads/convoy/20261205T101500Z-3f9a1c-p1
```

For sweep and cleanup, use this deletion shape:

```bash
git -C /path/to/workspace/clone push origin :refs/heads/convoy/20261205T101500Z-3f9a1c-p1
```

Delete each run ref on every reached exit after publication.
After successful deletion, remove that run's evidence record and release its owned lock.
On deletion failure, report the ref names and preserve state for the next sweep.
A stale limit equals `max_age_minutes` plus `ci_timeout_minutes`.
The library lists stale refs. It never publishes or deletes them.

## Glossary

| Term | Definition |
| --- | --- |
| Prefix | The base integrated with PRs 1 through k. |
| Sweep | Delete stale convoy refs before removing their records and locks. |
| Dry run | Build local objects without publishing refs, dispatching CI, or merging PRs. |
