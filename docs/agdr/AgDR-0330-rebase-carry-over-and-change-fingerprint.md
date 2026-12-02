---
id: AgDR-0330
timestamp: 2026-12-01T12:00:00Z
agent: platform-engineer
model: claude-opus-5-5
session: n/a
trigger: user-prompt
status: executed
category: security
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Approvals carry over a clean rebase, with a change fingerprint

> In the context of the merge gate's approval carry-over, facing parallel PRs that each lose their approvals when a rebase updates them from the base branch, I decided to accept a rebased head when its tree equals an isolated merge-tree of the approved head and the base tip, and to require equal change fingerprints for every carry-over, to keep reviews valid when the PR's own change does not change, accepting one more forge call and a few local git calls per check.

## Context

The merge gate carries the Rex marker and the human approval marker over a clean merge from the base branch (AgDR-0178, AgDR-0232).
A rebase leaves no merge commit. The first-parent walk finds a one-parent head and returns `false`.
Each merge on the base then sends every rebased PR back through review and approval.
The owner decided on 1 Dec 2026 that rebase carry-over is on by default (me2resh/apexyard#2192).
The human approval stays mandatory. A carried-over approval is the same approval at a verified new head.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Rebase proof by tree equality: the new head descends from the base tip, and its forge tree equals an isolated `git merge-tree --write-tree <approved> <base tip>` | Reuses the isolated merge-tree sandbox of the merge path. Content proof. Constant cost. | The new head must sit on the current base tip. A base change after the rebase needs another update. |
| Range-diff of the old and new commit series | Shows per-commit changes. | Output is text. A text comparison is easier to fool than a tree ID. No isolated tree proof. |
| Patch-id match only | Cheap. | A patch id ignores context and line numbers. Two different trees can share one patch id. Not a proof on its own. |
| Store a fingerprint in each marker file | The marker records the reviewed change. | Changes the marker format and every reader. The fingerprint follows from the marker SHA, so the gate can compute it. |

## Decision

Chosen: **rebase proof by tree equality, with a change fingerprint as a second check**.
The tree ID is the only value that proves the content is the same.

The rebase proof runs only when the new head has one parent. Every other walk result stays as before.
The proof returns `true` only when all of these conditions are true:

1. The forge compare API reports `behind_by == 0` for the new head against the current base tip.
2. An isolated `git merge-tree --write-tree <approved> <base tip>` exits 0.
3. That tree ID equals the tree that the forge GraphQL chain reports for the new head.

A merge-tree conflict or a tree mismatch gives `false`. A forge or git error gives `unknown`. A forge timeout gives `timeout`, and the gate exits 2.
`merge.rebase_carry_over: false` turns the rebase proof off. The default is `true`. When the config reader cannot load, the rebase proof stays off.

The change fingerprint is the stable patch id (`git patch-id --stable`) of a head's own diff against its merge base with the base tip.
The diff uses zero context lines and no rename detection, so a base change near a hunk does not change the fingerprint.
Every `true` result, from the merge chain or the rebase proof, computes the fingerprint of the approved head and of the new head.
A mismatch, or an empty diff on either side, gives `false`. A match alone never gives `true`.
The gate prints both fingerprints in an `EVIDENCE:` line on stderr. The gate computes the fingerprint from the marker SHA, so the marker format does not change.

A complete pre-merge QA PASS at an earlier head counts at the new head when the same check returns `true`.
This amends AgDR-0201. QA has no merge gate. `apexyard-pr-status` and the QA reuse text apply the rule.

An optional `merge.dependents` map links a path glob to the globs that depend on it.
`merge_refresh_required` requires the refresh when the base touched a path on one side of a pair and the PR touches a path on the other side.
A malformed map requires the refresh. An absent or empty map keeps the rule unchanged.

## Consequences

- A clean rebase keeps the Rex and human approvals. The operator sees the fingerprint evidence at merge time.
- A rebase that resolves a conflict, adds a change, or loses part of the PR's diff resets every approval.
- A base change after the rebase gives `false`. The PR then needs another update.
- The merge path now also needs equal fingerprints. A base merge that already contains part of the PR's change no longer carries over. This fails closed.
- Each rebase check adds one forge compare call. The Rex and CEO checks share it in one gate process.
- The security reviewer flow, the self-test pass mark, and every other gate stay the same.

## Artifacts

- me2resh/apexyard#2192
- `.claude/hooks/_lib-merge-behind.sh`: `_rex_carry_try_rebase`, `_rex_carry_finish_true`, `_rex_carry_fingerprint`, `merge_refresh_required`
- `.claude/hooks/tests/test_rebase_carry_over.sh`
