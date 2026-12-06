---
name: convoy
description: Test each merge state of up to 4 approved PRs, then merge them in order.
disable-model-invocation: true
argument-hint: "<owner/repo> <pr> [pr ...] | --cleanup <owner/repo>"
---

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

# /convoy

This command tests each merge state of up to 4 approved PRs in one CI round.
It then merges the approved heads in order.
Only a human invokes this skill (AgDR-0336).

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
9. Repeat the round below until the decision action is `merge` with no later PR, or the action is `stop`, or a merge check fails.
10. On every reached exit after lock creation, delete this run's refs through the literal deletion path.
    Remove the evidence record after every deletion succeeds.
    Call `convoy_unlock <path> <convoy-id>` only after those deletions succeed.
    On deletion failure, print the ref names and preserve the record and the lock.

### One round

1. Call `convoy_build <clone> <plan>`. A conflict stops the convoy. Publish no ref.
2. Call `convoy_previous_refs <clone> <convoy-id>`.
   Delete each listed ref through the literal deletion path before any new publication.
   Do not force a convoy ref.
3. Publish each new prefix with the literal publication path. One command, one refspec.
   The prefix index is the position in this round, from 1 to 4.
4. Call `convoy_refresh_lock <path> <convoy-id>`.
5. Call `convoy_dispatch_round <repository> <convoy-id> <built-plan> <round>`.
   One dispatch covers every prefix in this round. Stop if dispatch fails.
6. Call `convoy_collect_round <repository> <base> <convoy-id> <built-plan> <started-epoch>`.
   When the state is `waiting`, wait with a Monitor, then call it again.
   Stop the wait when the state is `ready` or the age exceeds `ci_timeout_minutes`.
   A review agent does not wait.
7. Read the decision.
   `merge` means every prefix is green.
   `drop` means the first prefix that is not green is red. Report that PR and its run link.
   `stop` means that prefix is incomplete. Report the cause. Drop no PR.
   Incomplete includes `startup_failure`, `cancelled`, `timed_out`, a missing run, and a missing required check.
8. When the decision lists PRs to merge, call `convoy_evidence_entries` on the collect JSON.
   Call `convoy_write_evidence` with that array before the first merge in the round.
9. Run the merge block below once for each PR in `decision.merge`, in order.
   Stop the convoy on any non-zero exit. Do not merge a later PR.
10. When the action is `drop` and `next` is not empty, call `convoy_continue_plan` with the merged tip and the `next` PRs.
    The merged tip is the merge commit SHA from the last successful merge.
    Start the next round with that plan. Do not retry the dropped PR.
11. When the action is `stop`, or `next` is empty, leave the round loop and clean up.

## Merge block

Run this block once for each PR. Substitute every placeholder with a literal value before execution.
`tracker_pr_merge` MUST be invoked as a bare top-level statement.
Read the merge commit from the forge in a separate call after that statement.
Never wrap the merge call in `$(...)` or a pipe.
A release class or a strategy other than `squash` stops the convoy before the merge.
The tree and the first parent of the merge commit must match the tested prefix and the base tip from the evidence check.
Stop the convoy when they differ.

```bash
MARKER_HOME="<marker_home>"
REPO="<repo>"
PR="<pr>"
HEAD="<head_sha>"
BASE="<base_branch>"
TREE="<tree>"
cd "$MARKER_HOME" || exit 1
# shellcheck source=/dev/null
. "$MARKER_HOME/.claude/hooks/_lib-convoy.sh" || exit 1
# shellcheck source=/dev/null
. "$MARKER_HOME/.claude/hooks/_lib-tracker.sh" || exit 1
CHECK_JSON=$(bash "$MARKER_HOME/.claude/skills/approve-merge/scripts/approve-merge.sh" "$PR" "$REPO" "$MARKER_HOME") || exit 1
PR_HOST_REPO=$(printf '%s' "$CHECK_JSON" | jq -r '.pr_host_repo') || exit 1
MERGE_STRATEGY=$(printf '%s' "$CHECK_JSON" | jq -r '.strategy') || exit 1
RELEASE_CLASS=$(printf '%s' "$CHECK_JSON" | jq -r '.release_class') || exit 1
[ "$PR_HOST_REPO" = "$REPO" ] || exit 1
[ "$MERGE_STRATEGY" = squash ] || exit 1
[ "$RELEASE_CLASS" = false ] || exit 1
HEAD_CHECK=$(printf '%s' "$CHECK_JSON" | jq -r '.head_sha') || exit 1
[ "$HEAD_CHECK" = "$HEAD" ] || exit 1
VERDICT_FILE=$(mktemp) || exit 1
convoy_evidence_accepts "$REPO" "$PR" "$HEAD" "$BASE" > "$VERDICT_FILE" || exit 1
[ "$(cat "$VERDICT_FILE")" = true ] || exit 1
rm -f "$VERDICT_FILE"
[ -n "${CONVOY_EVIDENCE_BASE_TIP:-}" ] || exit 1
MERGE_RESULT_FILE=$(mktemp) || exit 1
tracker_pr_merge "<repo>" "<pr>" squash true "" "" "<head_sha>" > "$MERGE_RESULT_FILE"
MERGE_RC=$?
[ "$MERGE_RC" -eq 0 ] || exit "$MERGE_RC"
MERGE_SHA=$(gh pr view "<pr>" --repo "<repo>" --json mergeCommit --jq '.mergeCommit.oid') || exit 1
COMMIT_JSON=$(gh api "repos/<repo>/commits/${MERGE_SHA}" --jq '{tree:.commit.tree.sha,parent:.parents[0].sha}') || exit 1
GOT_TREE=$(printf '%s' "$COMMIT_JSON" | jq -r '.tree') || exit 1
GOT_PARENT=$(printf '%s' "$COMMIT_JSON" | jq -r '.parent') || exit 1
convoy_commit_matches "$GOT_TREE" "$GOT_PARENT" "$TREE" "$CONVOY_EVIDENCE_BASE_TIP" || exit 1
printf '%s\n' "$MERGE_SHA"
```

## Literal ref path

Replace every example value with a resolved literal value before execution.
Use one Bash call for each command. Never place these commands inside a function or script.
Never combine refspecs. Never execute a generated command through `eval`.
Never add `--force`.

```bash
git -C /path/to/workspace/clone push origin 0123456789abcdef0123456789abcdef01234567:refs/heads/convoy/20261205T101500Z-3f9a1c-p1
```

For sweep, cleanup, and the previous round, use this deletion shape:

```bash
git -C /path/to/workspace/clone push origin :refs/heads/convoy/20261205T101500Z-3f9a1c-p1
```

Delete each run ref on every reached exit after publication.
After successful deletion, remove that run's evidence record and release its owned lock.
On deletion failure, report the ref names and preserve state for the next sweep.
A stale limit equals `max_age_minutes` plus `ci_timeout_minutes`.
The library lists stale refs. It never publishes or deletes them.

## Report

Print one row for each PR: the PR number, the result, and the run link or the reason.
State that a green row merged through the existing gates.
State that a dropped row did not merge.
State that an incomplete round merged only the earlier green PRs and dropped none.
This command authorizes no merge except the merges the block above completed.

## Glossary

| Term | Definition |
| --- | --- |
| Prefix | The base integrated with PRs 1 through k. |
| Round | One build of the current prefixes and one CI dispatch for each of them. |
| Red | A run conclusion of failure, or a failed required check in a recorded suite. |
| Incomplete | A result that is neither green nor red. The convoy drops no PR. |
| Sweep | Delete stale convoy refs before removing their records and locks. |
