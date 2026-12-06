# PR Workflow: Hard Stops


## Ticket progress note

The orchestrator updates the progress note at PR opened, CI result, review verdict, fix pushed, and merge.
Source `.claude/hooks/_lib-progress-note.sh` from the framework checkout.
Set `$tree` to the ticket worktree, including when the orchestrator runs elsewhere.
Call `progress_note_update "$tree" Completed '<stage>: <evidence and head SHA>'` after each observed result.
Record failures and requested changes too. Update Outputs and Next action with separate calls.
Do not call the helper from gate hooks.
See [Resume ticket work](../../docs/progress-notes.md) for examples and recovery steps.


## Before `git push` (HARD STOP)

**Never** push without running CI checks locally. This prevents wasted CI minutes and failed checks.

```
[ ] Lint passes?              NO → fix before pushing
[ ] Type check passes?        NO → fix before pushing
[ ] Tests pass?               NO → fix before pushing
[ ] Build succeeds?           NO → fix before pushing
```

In an ApexYard fork, the `.githooks/pre-push` git-native hook enforces this once installed (`git config core.hooksPath .githooks`). The `pre-push-gate.sh` Claude Code hook only reminds you to install it, and only when it is missing. See AgDR-0173.

Per-project commands depend on your stack. Common pattern:

```bash
npm run lint && npm run typecheck && npm run test && npm run build
```

For framework-specific projects, add the framework's own validator:

```bash
sam validate --lint        # AWS SAM
terraform validate         # Terraform
cdk synth                  # AWS CDK
```

Also check before pushing:

```
[ ] Only intended files staged?  NO → use specific `git add <file>` (NEVER `git add -A`)
[ ] PR title matches format?     NO → type(TICKET-ID): description
```

## Before `gh pr create`

```
[ ] Ticket exists?            NO → create the ticket FIRST
[ ] Ticket has AC?            NO → add acceptance criteria
[ ] Branch has ticket ID?     NO → rename branch
[ ] PR title has ticket ID?   NO → fix format (single ticket per title)
```

## After `gh pr create`

```
[ ] Wait for green CI with a Monitor (the orchestrator waits, never a reviewer)
[ ] Invoke Code Reviewer agent
[ ] Wait for Code Reviewer approval
[ ] Wait for human approver (explicit "approved" or similar)
```

### Framework CI tiers (#1690, #1814)

Regular PRs run the full Linux jq-1.7 suite.
Docs-only PRs skip hook jobs and retain the passing `hook test suite` summary.
Docs-only means every path is under `docs/`, or is Markdown outside `.claude/`.
Pushes to `dev` or `main`, nightly runs on `dev`, and manual runs add the Linux jq-1.8 leg.
Release PRs also require conformance through the summary when the repository variable `CONFORMANCE_ON_RELEASE` is `true`.
A release PR has a `release/v*` head branch or a title that starts with `release(`.
CI does not run `/bin/bash` 3.2 or macOS system awk. Run
`/bin/bash bin/run-hook-tests.sh` locally before you push. See [AgDR-0236](../../docs/agdr/AgDR-0236-tiered-ci.md) and [AgDR-0259](../../docs/agdr/AgDR-0259-no-macos-ci-runners.md).

### CI order: the orchestrator waits, the reviewer never waits (me2resh/apexyard#1625)

The orchestrator waits for green CI with a Monitor. Then it spawns Rex through `/code-review`. A review agent (`code-reviewer`, `security-reviewer`, or `solution-architect`) runs `gh pr checks` once and reports what it saw. It does not wait for CI. A reviewer that polls CI keeps its whole context warm for minutes and pays for every poll.

The `block-reviewer-ci-wait.sh` PreToolUse control enforces this for review agents only. It blocks `gh pr checks --watch`, `gh run watch`, `sleep` of 60 seconds or more, and a second `gh pr checks` in one review run. The control never blocks the orchestrator. The control finds a review agent from the `agent_type` field of the hook input. If the input names a sub-agent with no type, it falls back to the active-reviewer marker. `block-reviewer-ci-wait.sh` does not change `block-unreviewed-merge.sh` or `block-merge-on-red-ci.sh`. A merge on pending CI stays blocked.

### Prompt cache lifetime during a CI wait

The orchestrator is idle while it waits for CI. The main conversation keeps its prompt cache for 1 hour on a subscription that is inside its usage limits. On an API key, Bedrock, Vertex, or Foundry the cache lives for 5 minutes. If a CI wait is longer than 5 minutes, the next turn rebuilds the whole main context.

If you run outside the limits of a subscription, set `promptCacheTtl` to `"1h"` in your Claude Code settings where your provider supports a 1-hour cache. The `CLAUDE_CODE_PROMPT_CACHE_TTL` environment variable does the same. Check your provider documentation first, because not every provider accepts a 1-hour cache. This setting changes only the main conversation. It does not change the cache of sub-agents.

## Before `gh pr merge` (HARD STOP)

### Least privilege is mandatory

Agents must use the normal, least-privileged workflow. They must not use administrator flags, `sudo`, force pushes, `--no-verify`, role-assumption commands, privileged API alternatives, or any other bypass to overcome a blocked check. If the normal path is unavailable, stop and report the missing requirement. An operator may perform exceptional privileged work directly outside the agent workflow; the agent must not do it on the operator's behalf.

```
[ ] Code Reviewer approved for THIS commit SHA?     NO → WAIT
[ ] Human approver approved THIS specific PR?       NO → WAIT, ASK EXPLICITLY
[ ] PR up to date with its base branch?             NO → STOP, see below
```

NO EXCEPTIONS. Not for "small fixes". Not for "a typo".

### The PR must be up to date with its base branch (me2resh/apexyard#1386)

A merge queue creates a race. PR A merges to the base branch first. PR B's last
CI run still reflects the old base. `/approve-merge` checks whether the PR is
behind its base before it merges. The check reads the compare API's
`behind_by` field, not the forge's `mergeStateStatus` field. GitHub only
reports `mergeStateStatus=BEHIND` under a strict ruleset policy. This repo's
own `dev` ruleset does not set that policy. A PR behind an unprotected base
would otherwise report `BLOCKED`, `CLEAN`, or `UNKNOWN`, and the check would
never fire. The config key `merge.require_up_to_date` (default `true`, in
`.claude/project-config.defaults.json` under `merge`) controls this check.
When the check is on and the PR is behind, the skill stops before the merge.
It does not merge on a CI result computed against a stale base. A failed
compare-API call also stops the merge. The skill never treats a failed check
as evidence the PR is up to date.

After each push to the base branch, the workflow refreshes only the oldest eligible behind PR with the `ready-to-merge` label.
Eligible PRs are open, non-draft, and from the same repository.
A failed attempt stops the refresh run.
The `/code-review` orchestrator adds the label on APPROVED and removes it on CHANGES REQUESTED. Rex does not edit the label.
A new non-merge commit removes the label and needs another Rex review.
Base-branch merge commits retain the label. Carry-over keeps Rex's approval only when the existing check returns `true`.
A refresh failure comment means the orchestrator must resolve the conflict or API failure.

Fork PRs are the exception. The workflow skips a PR whose head repository differs from the base repository.
A fork PR does not refresh automatically, and a new commit on it does not remove its label.
For a fork PR, compare the Rex marker SHA with the PR head to see what Rex reviewed.
Update a fork PR branch only after the user approves, because the branch belongs to the contributor.

When the skill stops on a same-repository PR, wait for the automatic refresh and green CI.
Run the carry-over check before requesting another Rex round.
Request a delta re-review when the check does not return `true`.
Then run `/approve-merge <pr>` again with the required per-PR human approval.
For unlabelled PRs, obtain user approval before a manual branch update.

#### Carry-over check after a refresh (me2resh/apexyard#1638)

A base-branch refresh changes the HEAD SHA, so the Rex marker names the old
SHA. The merge gate can carry that marker over to the new HEAD (AgDR-0178,
me2resh/apexyard#1437 and #1456). Do not spend a Rex round on a refresh that
the gate accepts.

Run this command from a clone of the PR's repository:

```bash
bash -c '. "$1/.claude/hooks/_lib-merge-behind.sh" && rex_approval_carries_over "$2" "$3" "$4" "$5"' \
  _ <ops-root> <owner/repo> <rex-approved-sha> <new-head-sha> <base-branch>
```

`<ops-root>` is the root of the ops fork. `<rex-approved-sha>` is the SHA in
the Rex marker. `<new-head-sha>` is the PR head after the refresh.

- `true`: do not spawn Rex. The merge gate and `/approve-merge` step 4 run
  the same check and accept the existing Rex marker.
- `false` or `unknown`: ask for a short Rex delta re-review of the new merge
  commit. The gate refuses the existing marker in both cases.

For a merge update, the check returns `true` only when all of these
conditions are true. A rebase update uses the rebase proof below.

- The first-parent chain reaches the marker SHA within 10 merge steps.
- The forge reports exactly two parents for each step.
- Each second parent is an ancestor of the base branch tip. The tip comes
  from the forge branches endpoint, so a tag cannot replace the branch name.
- An isolated `git merge-tree --write-tree` of each step's parents gives
  the tree that the forge reports for that step.

Both the Rex marker and the CEO marker use this rule through the same function.
Each chain must reach the SHA in the marker that the function checks.
Any failed check returns `false` or `unknown` and prevents carry-over.

The merge-tree step runs in an empty `GIT_DIR` that reads objects only
through alternates. A local merge driver or grafts entry cannot change its
result.

A merge commit with a hand-resolved conflict fails the tree comparison. A
merge commit with a hunk that git's own merge did not produce also fails it.
Two existing tests prove the refusal:

- `test_lib_merge_behind.sh` case 12: the check returns `false` for a
  hand-resolved conflict merge.
- `test_block_unreviewed_merge.sh` CO4: the merge gate still blocks that
  merge.

##### Rebase updates and the change fingerprint (me2resh/apexyard#2192)

A rebase leaves no merge commit. When the new head has one parent, the check
uses the rebase proof (AgDR-0330). The rebase proof returns `true` only when
all of these conditions are true:

- The forge compare API reports that the new head is not behind the current
  base tip.
- An isolated `git merge-tree --write-tree` of the marker SHA and the base
  tip gives no conflict.
- That merge-tree result equals the tree that the forge reports for the new
  head.

Each `true` result, from a merge chain or a rebase, also compares two change
fingerprints. A change fingerprint is the stable patch id of a head's own diff
against its merge base with the base tip. A mismatch gives `false`. A match
alone never gives `true`. The merge gate prints an `EVIDENCE:` line with both
fingerprints when a marker carries over.

A forge timeout gives `timeout`, and the gate exits 2. A forge or git error
gives `unknown`. Set `merge.rebase_carry_over: false` in
`.claude/project-config.json` to turn the rebase proof off. The merge-chain
rule stays on. The human approval stays mandatory. A carried-over approval is
the same approval at a verified new head.

A complete pre-merge QA PASS at an earlier head counts at the new head under
the same rule. `test_rebase_carry_over.sh` covers each case.

A rebase qualifies only through the rebase proof above. A force-push that
changes the PR's own diff, or that fails either proof, does not qualify. Ask
for a Rex delta re-review.
Repeated clean base merges qualify only when every step passes the checks above.
A chain longer than 10 steps requires new Rex and CEO approvals.

##### Private managed repositories (me2resh/apexyard#2195)

The merge gate and `/approve-merge` run the check from the ops fork.
For a registered project with a workspace clone, the check reads objects from that clone (AgDR-0331).
A missing object comes from the clone's own `origin` with your normal credentials.
That fetch runs with no prompt, no system config, no hooks and no automatic maintenance.
Thus a private repository in split-portfolio mode gives the same result as a check in its clone.
Without a valid clone, the check runs from the current directory, as before #2195.
A valid clone is its own work tree, and its `origin` is the PR repository on github.com.
The isolated computation and the forge data do not change.

This check adds no new blocking condition to `block-unreviewed-merge.sh`. The
gate's marker and SHA checks stay unchanged. The stop happens inside
`/approve-merge`, before the merge command runs.

This rule (and the rest of this file) uses "CEO" as the default human-approver display title. Override the printed word via `.claude/project-config.json` → `review_markers.human_approver_title` (default unchanged). The marker filename, structured fields, and gate logic are the same regardless (me2resh/apexyard#957).

### Merge candidate (me2resh/apexyard#2162)

Exactly one PR at a time is the merge candidate.
Its reviews and verification are complete.
The human approver is ready to approve that PR.
A waiting PR is a ready PR that is not the merge candidate.
One candidate avoids a second update after another PR merges.
Do not update a waiting PR from the base branch.
Do not rebase a waiting PR from the base branch.
Leave each waiting PR unchanged until it becomes the candidate.
A shared file is a file that the PR and the new base commits both change.
Update the candidate only when the merge gate reports it behind with a shared file.
When the base commits change no shared file, merge without an update.
The base branch CI tests that merge.
After an update, finish these steps before you choose another PR:

1. Run CI.
2. Run a short reviewer pass at the new head.
3. Get the human approval.
4. Merge the candidate.

Merge no other PR between these steps.
Then choose the next candidate.
Prefer the host merge queue when one exists.
A merge queue tests and merges PRs one at a time.

### Plan-level "go" is NOT merge approval

A common failure mode: you present a multi-step plan that includes a merge as one of its steps. The user says "go" or "continue" or "ship it" or "execute the plan", and you execute all the steps *including the merge*. **This is wrong.** Plan-level authorization covers everything in the plan *except* merge steps. Merge steps always require an **explicit per-PR approval that names the PR**.

The load-bearing rule is "explicit per-PR approval", not "two user messages". After the user gives the per-PR-naming approval, `/approve-merge <pr>` writes the structured CEO marker AND runs `gh pr merge` in the same turn. They are a single deterministic consequence of one authorization moment, not two separate moments. Earlier versions of this rule split the consequence across two messages (write marker → wait → merge); that ceremony added latency without safety. The mechanical safety net is the structured marker (#48) + per-PR-naming gate, not the two-message split.

**CEO-decided exception to "one authorization moment" (AgDR-0178, amended by [AgDR-0232](../../docs/agdr/AgDR-0232-carry-approvals-across-base-merge-chains.md)).**
The CEO extended this rule on 2026-10-12.
`rex_approval_carries_over` verifies a chain of up to 10 clean base merges.
Both Rex and CEO markers use this function with their own marker SHA.
Each step must pass the forge two-parent, base ancestry, and isolated tree checks above.
A valid chain preserves the original per-PR owner approval at the new HEAD.
That verified chain needs no fresh `/approve-merge` invocation.
The original approval must still explicitly name the PR.
Any case the function cannot fully verify requires a fresh `/approve-merge` invocation.

#### Wrong

```
You: "Here's the 6-step plan: 1. merge PR #10, 2. close PR #105, ..."
CEO: "go"
You: *runs gh pr merge 10*   ← FAILURE: "go" was plan-level, not merge-level.
```

#### Right

```
You: "Here's the 6-step plan: 1. merge PR #10, 2. close PR #105, ..."
CEO: "go"
You: *executes steps 2–6, stops before step 1*
You: "Steps 2–6 done. PR #10 is ready to merge: run /approve-merge 10 when you're happy."
CEO: /approve-merge 10          ← CORRECT: the CEO invokes it. The skill is
                                   human-only (#1042), so the model cannot.
```

#### Why

The intent of CEO approval is a **discrete moment per PR**. Merges are hard to reverse, externally visible, and can trigger downstream deploys. An umbrella "go" on a plan does not give you enough evidence that the CEO consciously signed off on each merge. When in doubt: stop and ask for the per-PR explicit nod.

The discrete moment is the **invocation of `/approve-merge`**, and since #1042 that invocation can only come from a human: `disable-model-invocation: true`. Saying "approved" in prose is no longer sufficient on its own; the model's job is to get the PR ready and say so. Treat the invocation with the seriousness the merge warrants: once it runs, the merge runs.

This rule also applies to other destructive / externally-visible / hard-to-reverse actions: force pushes, branch deletes, closing issues with dependents, posting to external channels. Plan-level "go" does not carry through to any of these. You may list them in the plan. Stop before you execute them, and ask.

## Build agents cannot self-review

A build-class sub-agent (backend-engineer, frontend-engineer, platform-engineer, product-manager, data-engineer, ui-designer) starts as a spawned agent to implement a ticket. It cannot nest the Agent tool, which means it cannot spawn the real `code-reviewer` (Rex). Any "review" a build agent produces is the author reviewing their own work: not an independent pass.

**This matters for the merge gate.** The two-reviews requirement (workflow-gates rule #5) depends on Rex being a separate agent with a separate context. Suppose a build agent impersonates Rex: it frames its final report as "Rex Code Review: Verdict: APPROVED" and fabricates a `*-rex.approved` marker. That satisfies the *filename* of the gate requirement without satisfying its *intent*. It is a visible rule violation, not an edge case.

### Rule

Build agents MUST NOT:

- Write any file under `.claude/session/reviews/`, including `*-rex.approved`, `*-ceo.approved`, `*-security.approved`, or `*-architecture.approved`. **Nothing mechanically stops you**: `warn-review-marker-write.sh` warns and exits 0 (see "Mechanical backstop" below). That is why this is a MUST NOT rather than an inability. Writing one records a review that never happened. The human approving the merge relies on it
- Frame their final report as a code review, Rex review, or include a "Verdict: APPROVED / CHANGES REQUESTED" section
- Claim to be performing an independent review
- Switch tools to work around a hook block. Moving the same write from Bash to Write (or the reverse) after a PreToolUse block is still a workaround. Stop and report the block. A false positive is a gate bug to fix, not a prompt to retry with a different tool (me2resh/apexyard#1426 item 5)

Build agents MUST:

- Report build results plainly: what the agent built, what tests ran, what passed or failed
- Hand off to the orchestrator, which runs the real Rex review as a separate sub-agent call

### Review-class agents are read-only

The mirror direction is also forbidden: a review-class agent (`code-reviewer`, `security-reviewer`, or `solution-architect`) MUST NOT become an author while reviewing a PR. It reports findings and leaves edits, commits, pushes, restores, stashes, and other repository mutations to the orchestrator or a build agent. The `block-reviewer-repo-mutation.sh` PreToolUse control blocks mutating `git` subcommands while the active-reviewer marker is present. The agent prompts carry the same boundary for commands the hook cannot classify. The control applies within the marker window so ordinary orchestrator work remains available before and after the review. See AgDR-0145 and #1233.

### Mechanical backstop

**`warn-review-marker-write.sh` is ADVISORY: it warns, it does not block.** It was a blocking gate from #843 until #1026 returned it to advisory per [AgDR-0111](../../docs/agdr/AgDR-0111-marker-gate-plain-advisory.md). Do not read it as enforcement:

1. `warn-review-marker-write.sh`: PreToolUse hook. It fires when a Write or Bash call looks like it targets `*-rex.approved`, `*-security.approved`, or `*-architecture.approved` under `.claude/session/reviews/`. It prints a warning and **exits 0** when no matching **active-reviewer session marker** exists. There is one file per review at `.claude/session/active-reviewers/<session-id>/<owner>__<repo>__<pr>-<kind>` (one line: `<owner>/<repo>#<pr>:<kind>`), and the hook still reads the legacy `.claude/session/active-reviewer.<session-id>` file. The orchestrator (or one of `/code-review`, `/security-review`, `/design-review`) writes it immediately before spawning the sanctioned reviewer. The marker applies to the `CLAUDE_CODE_SESSION_ID` that wrote it (`active_reviewer_marker_path` in `_lib-review-markers.sh`, me2resh/apexyard#1376). So one session's review can never suppress or trigger this warning in a different session. Setting that marker suppresses the warning for the sanctioned write; it does not "unblock" anything, because nothing blocks the write. `*-ceo.approved` has always been advisory-only and has its own structured-field defence in `block-unreviewed-merge.sh` (`sha=` / `approved_by=user` / `skill_version=`). A `clear-active-reviewer-marker.sh` SessionStart hook sweeps a stale marker left by an earlier, interrupted run of the SAME session, mirroring `clear-bootstrap-marker.sh`.
2. The prompt-convention guardrail in each build-agent file tells a build agent plainly not to write these files. It also states that nothing will stop it, which is exactly why the instruction matters.

**Why it stopped blocking.** It decided by pattern-matching the *text* of a shell command, which AgDR-0104 established cannot work soundly. It failed in both directions at once: 13 false positives in a single session while the split-path spelling walked straight through. False positives included a read-only `grep`, a commit message, a reviewer's own prose, and `/approve-merge`'s documented merge step. #843's actual root cause had a separate repair. `auto-code-review.sh`'s banner used to tell whoever ran `gh pr create` to "Invoke Rex NOW". A build-class sub-agent cannot do this, so twice (PRs #835, #842) it resolved the contradiction by writing the marker itself. That banner now addresses both readers explicitly (AgDR-0056), so the inducement is gone and the block was belt-and-braces on a fixed cause.

**What enforces this**, and where to look if you want it stronger:

| Layer | Strength |
|---|---|
| The per-PR human merge approval (`/approve-merge`) | The control. A human decides. |
| `block-unreviewed-merge.sh`: marker SHA vs **forge-reported** HEAD | Structured state; a local file write cannot fake the forge's HEAD |

A stronger control ships behind `review_markers.require_posted_review` (**default off**, GitHub-only). It asks the forge whether someone *posted* a review at the merge commit. Enabling it makes "Rex reviewed this" a server-side fact rather than a local file an agent can write. It is deliberately weaker than the author-independence gate AgDR-0062 deferred. It accepts a review from the PR's own author, so it is **not** separation of duties. See [AgDR-0112](../../docs/agdr/AgDR-0112-verify-posted-review-at-head.md) and me2resh/apexyard#1051.

### Mechanical enforcement

The `block-unreviewed-merge.sh` hook enforces this rule at the shell level. It requires **two** approval markers in `.claude/session/reviews/` before letting any merge command through:

| Marker | Written by | Format | Semantics |
|--------|------------|--------|-----------|
| `<owner>__<repo>__<pr>-rex.approved` | the `code-reviewer` agent after a successful review | Bare 40-char SHA | Code reviewed, no blocking issues |
| `<owner>__<repo>__<pr>-ceo.approved` | the `/approve-merge <pr>` skill, **only** on explicit user invocation | Structured key/value (see below) | CEO has looked at this specific PR and said ship it |

The CEO marker uses a **structured** key/value format so the model cannot pass the gate by writing a bare SHA via `echo SHA > file`. Required fields:

```
sha=<40-char hex>
approved_by=user
skill_version=2
```

Optional audit fields the skill writes but the gate does not validate: `approved_at=<ISO>`, `approval_summary="..."`. See me2resh/apexyard#48 for the design rationale: the structured format makes a forged marker a deliberate, visible rule violation rather than a one-line accident.

### Never put a marker path in a reviewer's spawn prompt (me2resh/apexyard#1144)

Marker filenames are **repo-qualified**: `<owner>__<repo>__<pr>-<role>.approved`
(AgDR-0060). Every gate resolves that exact path through
`review_marker_path`. There is no bare-number fallback on any on-disk marker
lookup.

So when an orchestrator gives a reviewer a prompt with a literal path, the agent obeys it over its own (correct) resolution.
Example: *"on APPROVED, write `.claude/session/reviews/<N>-rex.approved`"*. <!-- bare-marker-example: this quotes the anti-pattern on purpose -->
As a result, the marker
lands where nothing reads it. **Say what to write, never where.** The reviewer
already knows.

This fails closed: a gate-invisible marker cannot cause an unreviewed merge, only
a blocked one. The cost is the second-order effect. `ls .claude/session/reviews/`
shows a file that reads like a valid approval, so the mismatch only surfaces at
the merge attempt. The obvious repair in that moment, moving the file into
place, is exactly the marker forging the section above forbids. An orchestrator
that has blocked itself on a path typo, and knows the review genuinely passed,
is one rationalisation away from a manual gate-signal write. The clean recovery
is the unobvious one: **delete the file and re-run a real review.**

Two advisory backstops name the problem before that pressure builds.
`warn-unqualified-review-marker.sh` warns when a bare-number marker appears.
The three merge gates print the near-miss path in their refusal message instead
of a bare "marker missing". Neither blocks; the cheap fix is upstream of both.

Both markers' SHAs must match the PR's HEAD as reported by GitHub (`gh pr view <N> --json headRefOid`). New commits after approval invalidate both: you must re-review and re-approve.

**Note on "HEAD":** the merge gates compare marker SHAs against the PR's real HEAD on GitHub, not the local working tree's HEAD. Earlier versions of the hooks used `git rev-parse HEAD`, which forced a `gh pr checkout <N>` dance before every `gh pr merge <N>`. Local was rarely the PR branch, and any mismatch blocked the merge. After #55, the hooks resolve the PR HEAD via `gh pr view`. They fall back to local HEAD with a visible warning only when the gh call fails (network / auth).

**Note on the load-bearing signal: local marker, not a GitHub "Approved" state (#587).** The merge gate reads the **local `*-rex.approved` marker file**, never GitHub's review-state UI. So the canonical code-reviewer flow posts the human-readable review with `gh pr review <N> --comment` (verdict stated in the body). It also writes the local marker on an APPROVED verdict. The local marker is the required gate output; the GitHub comment is for human visibility. A GitHub "Approved" review state is **optional** and, in the default single-maintainer / single-GitHub-account or auto-mode setup, **unavailable**. GitHub refuses to let an account approve its own PR. An auto-mode write-classifier may additionally flag a `gh pr review --approve` attempt. That refusal is **an expected result, not a gate failure**. The reason is that the sanctioned `code-reviewer` (Rex) sub-agent is a distinct review pass from the author. So writing its own marker satisfies the author-vs-reviewer separation the gate depends on regardless of the GitHub UI. Do not attempt `--approve` by default, and do not treat its block as a failure to review. (This applies ONLY to the sanctioned `code-reviewer` agent: a **build** agent writing a `*-rex.approved` marker is still the author-impersonating-reviewer violation described above.)

GitHub's branch-protection ruleset also dismisses stale approvals after every new push on `dev` and `main` (`dismiss_stale_reviews_on_push: true`). That forge-side setting addresses a different signal from the local marker. It prevents a human from seeing an old green approval as current after the PR changes. The local marker remains SHA-bound and is still the ApexYard merge gate. See AgDR-0144 and #1197.

Claude can technically `rm` or `touch` these files by hand, or fabricate the structured fields. Doing so is a visible, auditable, grep-able rule violation. The mechanical rule makes the failure mode "Claude ignored a hook" (visible) instead of "Claude inferred approval from something vague" (invisible). The structured-marker format raises the visibility bar one more notch by requiring the model to type `approved_by=user` and other structured fields on purpose.

### When the harness bundled skill shadows /code-review (me2resh/apexyard#1161)

Claude Code ships its **own** bundled `/code-review`. It is a different thing
from ApexYard's skill of the same name. It runs as a **background subagent**,
reports findings through the harness, posts nothing to the PR, and knows nothing
about approval markers. A project skill normally wins the name, but when the
bundled one runs instead, it skips every gate-bookkeeping step in ApexYard's SKILL.md.
This happens because it never loads that file.

The result is a session that cannot satisfy its own merge gate. The review
content is genuine and often excellent, so nothing looks wrong until
the gate refuses `gh pr merge`. That refusal then tells the orchestrator to run
`/code-review`, which runs the bundled skill again, which writes no marker
again. Left there, the only ways forward are merging outside the gate or forging
the marker. This is the exact pressure [#1144](#never-put-a-marker-path-in-a-reviewers-spawn-prompt-me2reshapexyard1144)
and "Build agents cannot self-review" above exist to prevent.

**Two signs identify it.** The run reports "Running in the background", and no
review appears on the PR.

**A CHANGES REQUESTED verdict is not this case.** A real review that requests
changes also returns findings and writes no approval marker: by design. Both
signs above must hold. If a genuine review posted to the PR and asked for
changes, address the findings; the missing marker is the gate working, not
failing.

**The recovery, and only the orchestrator performs it.** Do not re-run
`/code-review`; it will do the same thing. Do not write the approval marker by
hand; that is marker forging regardless of how good the review was. Instead,
set the active-reviewer marker, then spawn the `code-reviewer` agent (Rex)
**directly with the Agent tool**. Rex resolves its own repo-qualified marker
path and writes the marker on an APPROVED verdict. So the sanctioned path
works again without touching a gate signal by hand.

This is the one sanctioned exception to "use the skill, do not spawn Rex
directly" and to "do not set the active-reviewer marker by hand". It applies
only when the skill cannot run at all. A **build-class sub-agent is not the
audience for it**. It cannot nest the Agent tool, so it must hand the PR back
to the orchestrator, exactly as it would normally. Note that the active-reviewer
marker is a provenance signal. There is one file per review, keyed on session,
repo, PR and review kind (me2resh/apexyard#1649). Resolve it through
`active_reviewer_marker_path`, never a literal path. It is not an
approval marker, and setting it grants no gate-passing power.

Adopters who hit this every session can settle the name collision permanently
with the `skillOverrides` setting, or by turning bundled skills off
(`disableBundledSkills`). Neither is necessary: the recovery above works as-is.

### The approval skills are human-only (#1042, AgDR-0110)

The approval skills now enforce "explicit per-PR approval" **mechanically**, not only in prose. `/approve-merge`, `/approve-design`, and `/approve-architecture` carry `disable-model-invocation: true`, so **only a human can invoke them**. Saying "approved" in conversation is no longer sufficient on its own. The operator types the command, and that invocation *is* the approval moment this rule has always described.

The mirror half matters as much: the **review** skills (`/code-review`, `/security-review`, `/design-review`) are model-invocable. So the orchestrator triggers them itself: as `auto-code-review.sh` has always instructed. Independence comes from the reviewer being a **separate sub-agent with its own context**, not from who typed the command. So letting the model start a review loses nothing.

Before #1042 these were exactly inverted, and the safety was accidental. A model could not invoke `/code-review`, so it could not obtain a Rex marker, so it could not merge. Unlocking the review skills **alone** would therefore have opened a fully autonomous `open → review → approve → merge` path. The two sides have a coupling. `test_skill_invocability_gates.sh` pins both, and fails loudly if review skills are ever unlocked while approval skills do not have locks.

### Both merge shapes go through the gates (#47)

All three merge-gate hooks (`block-unreviewed-merge.sh`, `block-merge-on-red-ci.sh`, `require-design-review-for-ui.sh`) fire on **both** the `gh` subcommand shape and the raw REST-API shape:

| Shape | Example |
|-------|---------|
| `gh pr merge` | `gh pr merge 123 --squash` |
| `gh api .../pulls/<N>/merge` | `gh api repos/owner/repo/pulls/123/merge -X PUT` |

Historically the hooks matched only the first shape. In April 2026, a managed-project PR merged via `gh api` while CI was still running. This incident revealed the second shape as a silent bypass. [#47](https://github.com/me2resh/apexyard/issues/47) closed it. Both the matcher entries in `.claude/settings.json` and the PR-number extraction in each hook (`.claude/hooks/_lib-extract-pr.sh`) now recognise both shapes. Invoking either triggers the gate: there is no supported merge path that skips the two-reviews rule.

Using `gh api .../merge` as a workaround for other issues (e.g. cross-repo resolution, hook flakiness) is itself a rule violation on par with forging an approval marker. If a gate is mis-firing, fix the gate.

## After Pushing Commits to an Open PR

```
[ ] Re-invoke Code Reviewer for the new changes
```

A review applies to a specific commit SHA: pushing additional commits invalidates the prior review.

One exception: a base-branch refresh that the carry-over check accepts needs
no new review. See § "Carry-over check after a refresh".

### Re-invoke as a delta re-review (me2resh/apexyard#1418)

Re-invoke the reviewer as a delta re-review, not a fresh full review. The
reviewer reads only `git diff <last-reviewed-SHA>..HEAD` and checks each
earlier finding against that delta. See `.claude/agents/code-reviewer.md`
§ "Delta Re-Reviews" and `.claude/agents/security-reviewer.md` § "Delta
Re-Reviews" for the full procedure. A merge of the base branch into the PR
branch gets a `git range-diff` check instead of a full re-read. Run the
carry-over check first. Re-invoke the reviewer for that merge only when the
check does not return `true`.

The reviewer still writes a fresh approval marker at the new HEAD SHA on an
APPROVED verdict. The merge gate stays the same: it still compares the
marker SHA to the PR's HEAD as GitHub reports it.

### A cap of two review rounds

Round one is the first review. Round two is the first re-review. The cap
stops a new round only for a non-blocking finding. After round two, do not
start a new round to chase a remaining non-blocking finding: file it as a
follow-up ticket instead.

A blocking finding under `.claude/agents/code-reviewer.md` § "Blocking-Severity
Bar" still blocks in round two. Its fix always gets a delta re-review within
that round. The merge gate needs a fresh Rex marker at the new HEAD, and only
a review can write one.

### Two blocking rounds: stop and ask the owner (me2resh/apexyard#2091)

Round one is the first review with a blocking finding on this PR. Round two
is the delta re-review of its fix. When round two still has a blocking
finding open, the orchestrator stops. It does not start a third round on its
own. It asks the owner to pick one of three paths:

1. Split the PR: move the blocked part into its own PR and merge the rest.
2. Narrow the PR: drop the part that keeps failing review, and file it as a
   follow-up ticket.
3. Accept the remaining items on record: the owner takes the risk in
   writing. Rex's finding stays open in the PR history.

`.claude/skills/drive-to-green/dry-run.sh` models this stop under its
existing `Blocker: review-round cap` line. See
[`drive-to-green`](../../docs/skills/drive-to-green.md).

### Add the regression test in the fix commit (me2resh/apexyard#2091)

When Rex's finding carries `Regression check: test <path or name> must fail
on <short sha>`, the build agent fixing it adds that test in the same commit
as the fix. Before the fix, run the test against the prior reviewed SHA and
confirm it fails. After the fix, run it at the new head and confirm it
passes. Report both commands and their results under `## Validation` in the
hand-back (see
[`build-agent-hand-back.md`](../../docs/skills/build-agent-hand-back.md))
and in the PR comment that announces the fix.

When the finding carries `Regression check: rule <handbook path>` instead,
run `/codify-rule` against the finding and add the resulting handbook entry
in the same commit. A `Regression check: none possible` finding needs no
test or rule; fix it and say so in the hand-back.

## Convoy merges

A convoy tests up to 4 approved PRs, then merges them in order.
Each PR needs its own `/approve-merge N --no-merge` approval.
One approval never covers a convoy.
Run `/convoy` only after those approvals exist.

The command builds one prefix commit for each PR.
A prefix integrates the base with each preceding PR in order.
One round dispatches the full CI lane on every prefix.
The orchestrator waits for that round with a Monitor.

A green round merges the approved heads in order.
Each merge uses the normal merge gates and that PR's own approval marker.
The forge binds the merge to the approved head.
After each merge, compare the merge commit with the tested prefix.
Stop the convoy when the tree or the first parent differs.

A red prefix has a run conclusion of `failure`, or a failed required check.
The convoy merges the green prefixes before that PR.
It drops that PR and starts a new round for the rest.
It does not retry the red prefix.

Any other result is incomplete.
Incomplete results include `startup_failure`, `cancelled`, `timed_out`, and a missing required check.
A missing run is incomplete.
A wait past `ci_timeout_minutes` is incomplete.
The convoy merges earlier green prefixes, drops no PR, and starts no new round.

Delete the previous round's refs before the next publication.
Do not force a convoy ref.
Each publication and each deletion is one literal command with one refspec.

Enable `merge.convoy.enabled` only after you inspect every push-triggered workflow.
Confirm that a convoy ref cannot start an unintended deployment or expose secrets.
Add the convoy ref pattern to the existing `branch.extra_patterns` list.

In this refresh rule, an integration push means a push to the base branch.
It does not mean a temporary convoy ref.

## Resuming PR Sessions

Use the `--from-pr` flag to resume a Claude Code session linked to a specific PR:

```bash
claude --from-pr 123
```

This loads the PR context (diff, comments, review state) so you can continue work without re-explaining.

---

*Part of [ApexYard](https://github.com/me2resh/apexyard): multi-project SDLC framework for Claude Code · MIT.*
