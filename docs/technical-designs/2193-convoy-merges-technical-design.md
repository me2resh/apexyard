# Technical Approach: Convoy merges: test up to 4 approved PRs together, then merge in order

Ticket: me2resh/apexyard#2193
Tier: Heavy
Change types: New feature, New pattern, Infrastructure or CI, Auth (merge-gate trust chain)
Author: Tech Lead
Date: 2026-12-05

This design proposes a human-only `/convoy` command. The command tests each merge state of up to 4 approved PRs on temporary integration branches. Then it merges the PRs in order through the unchanged merge gates. Only one existing check gets a new pass path: the behind-base check in `approve-merge.sh`. That check accepts forge-verified evidence that CI tested the exact tree that the merge will produce.

The owner decided D1 to D7 on 5 Dec 2026. AgDR-0336 records D1 to D6. Next action: the Solution Architect reviews this design with `/design-review`. No code exists yet.

## Context

### Goal and constraints

Several approved PRs often wait at the same time. Today each merge makes the other PRs fall behind their base. Each PR then needs an update, a CI run and a carry-over check before its own merge. #2192 removed most review cost from that cycle. The CI and update cost remains.

Owner decisions of 1 Dec 2026 (fixed, from the ticket):

- A convoy holds at most 4 PRs.
- Each PR still needs its own `/approve-merge`. One approval never covers a convoy.

Constraints from the ticket and the standards:

- No change to the human approval rule, the security review or the self-test pass mark.
- Do not use the host's own merge queue feature.
- Every state of the base branch must pass the full CI lane.
- The behind-base check accepts a PR only when the recorded run tested its exact integrated tree.
- The design adds no new blocking hook gate (AgDR-0267). It changes no hook gate logic.

### Acceptance criteria

The table restates the criteria of #2193 in active voice. The meaning does not change, except AC1. The owner approved the AC1 rewording on 5 Dec 2026 (D1).

| ID | Acceptance criterion |
|---|---|
| AC1 | A green convoy of up to 4 approved PRs merges them in order, with one CI round on the integration states. |
| AC2 | A red convoy finds and removes the failing PR and merges the others after a green run. |
| AC3 | The behind-base check accepts a PR only when the recorded convoy run tested its exact integrated tree. |
| AC4 | Each PR in a convoy needs its own human approval. Without it, that PR does not merge. |
| AC5 | The command refuses a convoy of more than 4 PRs. |
| AC6 | The command removes the integration branch after each run. |
| AC7 | Tests cover each criterion. |

### Conflict in the ticket text

AC1 asks for one CI run on the integration tip. The scope also asks that every state of the base branch passes the full CI lane. AC3 asks that the behind-base check accepts only an exactly tested tree.

The convoy merges PRs one at a time, so the base branch passes through one state for each PR. With base `B0` and PRs A, B and C, the states are `B0+A`, `B0+A+B` and `B0+A+B+C`. A run on the tip tests only the last state. Then PR A and PR B have no exactly tested tree, and AC3 refuses them.

Decision D1 resolves this conflict. On 5 Dec 2026 the owner chose to test each state in one parallel CI round. The owner also approved the new AC1 wording: "one CI round" in place of "one full CI run on the integration tip".

### Glossary

| Term | Definition |
|---|---|
| Convoy | An ordered group of 1 to 4 approved PRs in one repository, tested together and merged in order. |
| Integration branch | A temporary branch `convoy/<convoy-id>-p<k>` in the PR repository. Its tip is prefix commit k. |
| Prefix commit | Commit `I_k`. Its tree is the base tip merged with PR 1 to PR k in order. Its parents are `I_(k-1)` and the head of PR k. |
| Integrated tree | Tree `T_k` of prefix commit k. It is the tree that the base branch will have after PR k merges. |
| Convoy round | One build of prefix commits and one CI dispatch for each of them. A red result starts a new round without the failing PR. |
| Evidence record | A local JSON file that names the forge objects of one convoy round. It holds pointers, not proof. |
| Full CI lane | The workflows in `merge.convoy.workflows` plus every required status check of the base branch, minus PR-scoped checks. |

"Integration push" in `.claude/rules/pr-workflow.md` and AgDR-0236 means a push to `dev` or `main`. That is a different item. See "Drift".

### Related open tickets

Search scope: open issues in me2resh/apexyard for "convoy", "merge queue", "batch merge", "integration branch", "behind base" and "refresh-ready", at most 20 results for each term.

| Ticket | Relationship |
|---|---|
| me2resh/apexyard#2162 | Merge candidate rule: update a PR only when it is next. The convoy is the batch path. #2162 is the one-at-a-time path. The two must not conflict. A PR in an active convoy is never the merge candidate. |
| me2resh/apexyard#2160 | Slices safe to deploy on merge. A deploy on each base push makes untested intermediate states a production risk. This supports option A of D1. |
| me2resh/apexyard#1896 | Epic for CLI subcommands. A later `apexyard convoy` subcommand can reuse `_lib-convoy.sh`. Out of scope here. |

Closed blocker me2resh/apexyard#2192 (PR #2194, merged as `053e284`) delivered rebase carry-over and the change fingerprint (AgDR-0330).

### Source ledger

| Source | Section | Status |
|---|---|---|
| me2resh/apexyard#2193 | Whole issue, including "Owner decisions (1 Dec 2026)" | Read |
| me2resh/apexyard#2192 and PR #2194 | Body, comments, file list, "Decisions made for you" | Read |
| `.claude/rules/pr-workflow.md` | "Before gh pr merge", "Carry-over check after a refresh", "The approval skills are human-only", "Both merge shapes go through the gates" | Read |
| `.claude/skills/approve-merge/SKILL.md` | Steps 1 to 9 | Read |
| `.claude/skills/approve-merge/scripts/approve-merge.sh` | Whole file | Read |
| `.claude/hooks/_lib-merge-behind.sh` | `is_pr_behind_base`, `rex_approval_carries_over`, `_rex_carry_try_rebase`, `_rex_carry_finish_true`, `_rex_carry_git_isolated` | Read |
| `.claude/hooks/block-unreviewed-merge.sh` | Header, carry-over blocks, behind note | Read |
| `.claude/hooks/block-merge-on-red-ci.sh` | Header and GH path | Read |
| `.claude/hooks/_lib-tracker.sh` | `tracker_pr_merge`, `_tracker_merge_gh` | Read |
| `.claude/project-config.defaults.json` | `merge` block | Read |
| `.github/workflows/*.yml` | `on:` triggers of all 24 workflows, `tests.yml` jobs | Read |
| me2resh/apexyard `dev` ruleset | `gh api repos/me2resh/apexyard/rules/branches/dev` on 2026-12-05 | Read |
| AgDR-0170, AgDR-0178, AgDR-0232, AgDR-0330, AgDR-0331 | Decision, Consequences | Read |
| AgDR-0236 (tiered CI), AgDR-0234 (menu approval), AgDR-0267 (gates are guardrails) | Decision | Read |
| `.claude/rules/right-size-ceremony.md` | Safety rails, one ticket per trust-chain PR | Read |
| `docs/architecture/apexyard-container.md` | Container view, evolution log | Read |
| Architecture vision from `/tech-vision` | Whole file | Not checked: the framework repo has no vision file |
| Adopter and framework handbooks | All | Not checked: the change has no application code |
| Stack register | All | Not checked: the change adds no dependency. It uses `git` 2.38 or later, `gh` and `jq`, which the carry-over check already needs |
| GitHub merge engine | Tree of a squash merge against `git merge-tree --write-tree` | Not verified: no public contract. The post-merge tree check is the control |

## Current state

Base revision: `ddc94b6f` (dev).

### Process view: three approved PRs today

```mermaid
flowchart TB
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph human[Human approver]
    S0["Approved PRs A, B and C on base B0"]
    AMA["/approve-merge A"]
    AMB["/approve-merge B"]
  end
  subgraph check[approve-merge.sh]
    BEH{"Behind base?"}
    OVL{"Base touched a PR file, shared pattern or dependent?"}
    X10["Exit 10: update required"]
  end
  subgraph cycle[Update cycle for each later PR]
    UPD["Update branch, new head"]
    PCI["PR CI on new head"]
    CO{"Carry-over true?"}
    RR["Rex delta review"]
  end
  subgraph gates[Merge gates, unchanged by this design]
    G["block-unreviewed-merge.sh and block-merge-on-red-ci.sh"]
    M["Forge merge"]
  end
  S0 --> AMA --> BEH
  BEH -->|no| G
  AMB --> BEH
  BEH -->|yes| OVL
  OVL -->|no| U1["Merge without update. Combined tree untested before merge"]
  U1 --> G
  OVL -->|yes| X10 --> UPD --> PCI --> CO
  CO -->|yes| AMB
  CO -->|no| RR --> AMB
  G --> M
  M -->|"base moves, next PR falls behind"| AMB
```

Sources: `.claude/skills/approve-merge/SKILL.md` step 4, `.claude/skills/approve-merge/scripts/approve-merge.sh`, `.claude/rules/pr-workflow.md` "Carry-over check after a refresh", at `ddc94b6f`.

### Data-flow view: trust boundaries of the merge path today

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph local[Ops fork session state: agent-writable]
    RM["Rex marker: bare SHA"]
    CM["CEO marker: sha, approved_by, skill_version"]
  end
  subgraph shell[Agent shell]
    AMS["approve-merge.sh: behind check, Rex check, strategy"]
    LMB["_lib-merge-behind.sh: carry-over and refresh rule"]
    ISO["Isolated GIT_DIR: merge-tree, merge-base, patch-id"]
    BUM["block-unreviewed-merge.sh"]
    BRC["block-merge-on-red-ci.sh"]
    TPM["tracker_pr_merge"]
  end
  subgraph forge[GitHub forge: source of truth]
    PRH["PR head and base ref"]
    CMP["Compare API: behind_by and files"]
    CHK["Check runs on PR head"]
    MRG["Merge API"]
    RS["Ruleset: 1 approving review, required checks"]
  end
  AMS --> LMB
  LMB --> ISO
  LMB --> CMP
  LMB --> PRH
  AMS --> RM
  BUM --> RM
  BUM --> CM
  BUM --> PRH
  BRC --> CHK
  TPM --> MRG
  RS --> MRG
```

Sources: `.claude/hooks/block-unreviewed-merge.sh` header, `.claude/hooks/block-merge-on-red-ci.sh` header, `.claude/hooks/_lib-merge-behind.sh`, `dev` ruleset read on 2026-12-05.

### Observations from the current code

- The behind-base stop lives in `approve-merge.sh`, not in a hook (AgDR-0170). `block-unreviewed-merge.sh` only prints a behind note on a blocked path.
- The skippable path of `merge_refresh_required` merges a behind PR with no update. The base then holds a tree that no CI run tested before the merge. The convoy closes this gap for convoy PRs.
- The `dev` ruleset requires one approving review and sets `dismiss_stale_reviews_on_push: true`. Any push to a PR branch dismisses the owner's UI approval. `strict_required_status_checks_policy` is `false`, so the forge merges a behind PR.
- The required status checks on `dev` are `hook test suite` and `Verify Ticket ID`. `tests.yml` produces the first check on `workflow_dispatch`. `pr-title-check.yml` runs only on `pull_request`, so `Verify Ticket ID` is PR-scoped.
- No framework workflow runs on a push to an arbitrary branch. A push to a `convoy/*` ref starts no workflow.
- `_tracker_merge_gh` does not pass `--match-head-commit`. The forge does not bind the merge to the head SHA that the gate checked.

### Drift

- `.claude/rules/pr-workflow.md` says the refresh workflow runs "after each integration-branch push". Since AgDR-0259, `refresh-ready-prs.yml` runs on `workflow_dispatch` only. The same text uses "integration-branch" for `dev` and `main`. The ticket uses "integration branch" for the temporary convoy branch. The build must reword the old sentence to "push to the base branch".
- `docs/architecture/apexyard-container.md` does not show the merge path at this level. It needs only an evolution-log entry.

## Future state

### Process view: one convoy run

```mermaid
flowchart TB
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph human[Human approver]
    AP["/approve-merge N --no-merge for each PR"]
    CV["/convoy owner/repo A B C"]:::new
  end
  subgraph pre[Preflight: read only]
    LIM{"More than 4 PRs?"}:::new
    REF["Refuse and name the limit of 4"]:::new
    PF{"Each PR eligible and approved at head?"}:::new
    RFP["Refuse and name the PR and reason"]:::new
  end
  subgraph round[Convoy round]
    BLD["Build prefix commits I1 to In with isolated merge-tree"]:::new
    CFL["Conflict at PR k: drop PR k and report"]:::new
    PUSH["Push convoy refs, write evidence record"]:::new
    DSP["Dispatch the full CI lane on every prefix"]:::new
    WT["Orchestrator waits with a Monitor"]:::new
    RED{"First red prefix k?"}:::new
    DROP["Drop PR k, report run link"]:::new
    LEFT{"PRs left after k?"}:::new
  end
  subgraph merge[Merge loop, one Bash call for each PR]
    CHK["approve-merge.sh with convoy evidence check"]:::changed
    GT["Unchanged gates: Rex, CEO, red CI"]
    MG["Forge merge bound to head SHA"]:::changed
    PT{"Base tip tree equals T_k?"}:::new
    STOP["Stop and report later PRs as not merged"]:::new
  end
  CLN["Cleanup always: delete refs, record and lock"]:::new
  AP --> CV --> LIM
  LIM -->|yes| REF
  LIM -->|no| PF
  PF -->|no| RFP
  PF -->|yes| BLD
  BLD --> CFL --> PUSH
  BLD --> PUSH --> DSP --> WT --> RED
  RED -->|none| CHK
  RED -->|k| DROP
  DROP -->|"merge PRs before k"| CHK
  DROP --> LEFT
  LEFT -->|yes| BLD
  LEFT -->|no| CLN
  CHK --> GT
  GT -->|blocked| STOP
  GT -->|pass| MG --> PT
  PT -->|no| STOP
  PT -->|"yes, next PR"| CHK
  PT -->|"yes, last PR"| CLN
  STOP --> CLN
```

Sources: decisions D1 to D6, option A of each, decided 5 Dec 2026 (AgDR-0336).

### Data-flow view: trust boundaries with the convoy

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph local[Ops fork session state: agent-writable]
    RM["Rex marker"]
    CM["CEO marker"]
    EV["Evidence record: pointers only"]:::new
    LK["Convoy lock"]:::new
  end
  subgraph shell[Agent shell]
    CVS["/convoy skill, human-only"]:::new
    LCV["_lib-convoy.sh: build, dispatch, evidence check"]:::new
    AMS["approve-merge.sh"]:::changed
    ISO["Isolated GIT_DIR"]
    BUM["block-unreviewed-merge.sh"]
    BRC["block-merge-on-red-ci.sh"]
    TPM["tracker_pr_merge with head binding"]:::changed
    VBN["validate-branch-name.sh: convoy ref exemption"]:::changed
  end
  subgraph forge[GitHub forge: source of truth]
    PRH["PR head and base ref"]
    CRF["convoy refs and prefix commits"]:::new
    RUN["workflow_dispatch runs and check runs"]:::new
    RS["Ruleset: required checks, strict flag"]
    MRG["Merge API"]
  end
  CVS -->|"1 build"| LCV
  LCV -->|"2 merge-tree, commit-tree"| ISO
  LCV -->|"3 push"| CRF
  LCV -->|"4 dispatch"| RUN
  LCV -->|"5 write"| EV
  CVS -->|"6 one call for each PR"| AMS
  AMS -->|"7 read pointer"| EV
  AMS -->|"8 verify run, tree, checks"| RUN
  AMS --> CRF
  AMS --> RS
  AMS --> ISO
  CVS -->|"9 bare merge statement"| TPM
  BUM --> RM
  BUM --> CM
  BUM --> PRH
  BRC --> PRH
  TPM --> MRG
  LCV --> LK
  VBN -.->|not verified| CRF
```

Sources: decisions D1 to D6 in AgDR-0336. The dashed edge marks a hook path that the build must confirm. The two merge gate hooks keep their current logic.

### How the evidence check works

`convoy_evidence_accepts <owner/repo> <pr> <head_sha> <base_branch>` in the new `.claude/hooks/_lib-convoy.sh` echoes `true`, `false`, `unknown` or `timeout`. On `true` it sets one evidence line. It returns `true` only when all of these conditions are true:

1. An evidence record younger than `merge.convoy.max_age_minutes` has an entry for this PR and this exact head SHA.
2. The forge GraphQL ref gives the current base tip. A local ref never counts.
3. An isolated `git merge-tree --write-tree <head_sha> <base tip>` exits 0. Its tree is `X`.
4. The forge reports that the recorded prefix commit has tree `X`.
5. Each workflow in `merge.convoy.workflows` has a forge run with the recorded run ID. That run has `head_sha` equal to the prefix commit, event `workflow_dispatch`, status `completed` and conclusion `success`.
6. Each required status check of the base branch has a successful check run on the prefix commit. Names in `merge.convoy.pr_scoped_checks` are the exception.

A forge or git error gives `unknown`. A forge timeout gives `timeout`. Every other failed condition gives `false`. The function reuses `_rex_carry_git_isolated`, `rex_carry_repo_dir` and `apexyard_gh` from `_lib-merge-behind.sh`.

The evidence record is a pointer file. The check reads every fact from the forge or from the isolated computation. A forged record can only point to a real green run on a real commit with the right tree. Such a record states the truth.

### Evidence record

Path: `.claude/session/convoys/<owner>__<repo>__<convoy-id>.json` under the marker home. Git ignores this session-state file.

```json
{
  "schema": 1,
  "convoy_id": "20261205T101500Z-3f9a1c",
  "repo": "me2resh/apexyard",
  "base_branch": "dev",
  "round": 1,
  "created_at": "2026-12-05T10:15:00Z",
  "entries": [
    {
      "pr": 101,
      "head_sha": "<40 hex>",
      "prefix_sha": "<40 hex>",
      "tree": "<40 hex>",
      "runs": [{ "workflow": "tests.yml", "run_id": 123456789 }]
    }
  ]
}
```

### Merge step for one PR

The skill runs one Bash call for each PR, in order. The call holds literal values, as in `/approve-merge` step 6:

1. Run `approve-merge.sh <pr> <repo> <marker_home>`. The behind check now accepts convoy evidence.
2. Require `convoy_evidence_accepts` to return `true`, also when the PR is not behind.
3. Run `tracker_pr_merge "<repo>" "<pr>" "<strategy>" true "" "" "<head_sha>"` as a bare top-level statement.
4. After the merge, read the base tip tree from the forge. Compare it with `T_k`.

The PreToolUse merge gates read the raw command text. A merge inside a sourced script would not reach them. So no file under `_lib-convoy.sh` or the skill scripts contains a merge command. A static test enforces this rule.

## Delta

| Component | Today | After | Why |
|---|---|---|---|
| `.claude/skills/convoy/SKILL.md` | Absent | New human-only skill: `disable-model-invocation: true` | A convoy merges PRs. Only a human starts it. |
| `.claude/hooks/_lib-convoy.sh` | Absent | Preflight, build, ref push, dispatch, evidence record, `convoy_evidence_accepts`, cleanup, lock | One library for the skill and for `approve-merge.sh` |
| `approve-merge.sh` behind branch | Exit 10 when behind with overlap | Accept when `convoy_evidence_accepts` is `true`, with an `EVIDENCE:` line. Else unchanged | AC3. The only new pass path |
| `block-unreviewed-merge.sh` | Rex and CEO markers at head or carry-over | No change | Per-PR approval stays as it is |
| `block-merge-on-red-ci.sh` | PR head CI must be green | No change | The approved head keeps its CI result |
| `_tracker_merge_gh` | No head binding | Optional seventh argument adds `--match-head-commit <sha>` | The forge refuses a merge at a different head |
| `validate-branch-name.sh` | No convoy names | Exact exemption for `^convoy/[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}-p[1-4]$` | The convoy pushes refs with no ticket ID |
| `.claude/project-config.defaults.json` | No convoy keys | `merge.convoy.enabled` (false), `workflows` ([]), `pr_scoped_checks` ([]), `max_age_minutes` (180), `ci_timeout_minutes` (90) | Opt-in and a fail-closed lane definition |
| Framework `.claude/project-config.json` | No convoy keys | `enabled: true`, `workflows: ["tests.yml"]`, `pr_scoped_checks: ["Verify Ticket ID"]` | The framework uses the convoy first |
| `.claude/rules/pr-workflow.md` | No convoy section | New "Convoy merges" section, drift fix | Operators need the rule in one place |
| `test_skill_invocability_gates.sh` | Pins approval skills | Also pins `/convoy` as human-only | Keeps the coupling from #1042 |
| AgDR-0336 | Absent | Records D1 to D6. It ships with this design | The ticket requires an AgDR |
| `docs/architecture/apexyard-container.md` | No entry | Evolution-log entry | The skills and hooks containers change inside |

## Vision fit

Not checked. The framework repo has no architecture vision from `/tech-vision`.

The design holds to these records:

- AgDR-0267: it adds no blocking hook gate and changes no hook gate logic.
- AgDR-0170: the behind-base stop stays in the skill script.
- AgDR-0178, AgDR-0232 and AgDR-0330: the convoy uses the same isolated merge-tree and forge-first rules.

## Key decisions

The owner decided D1 to D7 on 5 Dec 2026. [AgDR-0336](../agdr/AgDR-0336-convoy-merges.md) records D1 to D6. Each block names the chosen option first.

```text
Decision: D1. Which merge states does the full CI lane test?
Options: A every prefix, dispatched together in one round | B the integration tip only | C the tip first, then the other prefixes
Chosen: A. Owner decision, 5 Dec 2026.
Why: Each merge creates one base state. Only A tests each state, as the scope and AC3 require. Wall time stays near one run.
Standard: .claude/rules/pr-workflow.md "The PR must be up to date with its base branch"
Reversible: yes. One function selects the prefixes to dispatch.
Note: The owner approved the AC1 rewording from "one full CI run on the integration tip" to "one CI round".
```

```text
Decision: D2. Does the convoy update each PR branch before its merge?
Options: A no update, merge the approved head | B update each branch, then merge
Chosen: A. Owner decision, 5 Dec 2026.
Why: The dev ruleset dismisses the UI approval on every push. An update also starts a PR CI run that the red-CI gate must wait for.
Standard: .claude/rules/pr-workflow.md "Carry-over check after a refresh", dev ruleset
Reversible: yes. B adds an update step and needs no evidence path in approve-merge.sh.
Note: A replaces the scope text "it updates and merges each PR". A needs a ruleset with the strict up-to-date policy off.
```

```text
Decision: D3. Where does each PR's human approval happen?
Options: A /approve-merge N --no-merge before the convoy, then the human-only /convoy merges | B /convoy tests only, then the human runs /approve-merge for each PR in order | C /convoy asks a per-PR menu approval at merge time
Chosen: A. Owner decision, 5 Dec 2026.
Why: A follows the scope: the convoy takes approved PRs and merges them. Merges follow each other with no human wait, so the base has less time to move.
Standard: .claude/rules/pr-workflow.md "The approval skills are human-only", AgDR-0234
Reversible: yes. B removes the merge loop from the skill.
Note: The convoy keeps a merge step. Each merge still passes both merge gate hooks with that PR's own markers.
```

```text
Decision: D4. What is the full CI lane on a prefix commit?
Options: A configured dispatch workflows plus the base's required checks minus a PR-scoped list | B the base's required checks only | C configured workflows only
Chosen: A. Owner decision, 5 Dec 2026.
Why: Required checks name the gate contract. Configured workflows make the forge run them on a ref with no PR. Title checks only run on a PR.
Standard: no project standard
Reversible: yes. Configuration only.
```

```text
Decision: D5. What does the convoy do with a red prefix?
Options: A merge the green prefixes before it, drop that PR, start a new round for the rest, no automatic retry | B one automatic re-run of the red prefix before the drop | C stop the whole convoy
Chosen: A. Owner decision, 5 Dec 2026.
Why: The first red prefix names the PR that made it red. A re-run doubles cost on a real failure.
Standard: no project standard
Reversible: yes. B adds one dispatch.
```

```text
Decision: D6. Which projects and PRs can use a convoy?
Options: A opt-in per project, and refuse fork, release, sync and CI-workflow PRs | B on by default, same refusals | C opt-in, fork PRs allowed after an owner prompt
Chosen: A. Owner decision, 5 Dec 2026.
Why: A convoy runs PR code with repository secrets. A push trigger with no branch filter can deploy a convoy ref. Each project must confirm both risks first.
Standard: .claude/rules/pr-workflow.md "Fork PRs are the exception"
Reversible: yes. One config default.
```

```text
Decision: D7. How does the build ship?
Options: A one PR with four ordered steps | B one ticket and one PR for each slice
Chosen: B, as the owner changed it on 5 Dec 2026.
Why: Each slice touches the trust chain. A trust-chain PR carries one ticket, and each slice gets its own reviews and approval.
Standard: .claude/rules/right-size-ceremony.md "One ticket per trust-chain PR"
Reversible: yes. Slices can merge in sequence or wait.
```

## NFRs and risks

### Threats

| Threat | Control | Residual |
|---|---|---|
| The convoy merges a PR without that PR's human approval | The convoy writes no Rex or CEO marker. Preflight refuses a PR without both approvals at head. Each merge is a bare `tracker_pr_merge` statement, so both PreToolUse merge gates run for each PR. `/convoy` is human-only. | A hostile agent can still write a marker by hand. That residual exists today (AgDR-0267). |
| A script merges inside one Bash call, so the gates never see the merge | No convoy file contains a merge command. A static test fails on `gh pr merge`, `pulls/<N>/merge` or `tracker_pr_merge` in those files. | None known |
| CI tests one tree and the forge merges another | The check recomputes `merge-tree(head, current base tip)` in an isolated `GIT_DIR`. It compares that tree with the forge tree of the tested prefix commit. `--match-head-commit` binds the head. After each merge, the skill compares the base tip tree with `T_k`. | A base change in the seconds between the check and the merge. The post-merge check detects it, and the convoy stops. The same window exists today. |
| A forged evidence record claims a green run | The check reads run status, conclusion, event, workflow path, head SHA and trees from the forge. The record holds only pointers. | None known |
| An old record lets a later merge skip the update | Each record lives at most `max_age_minutes`. The skill deletes it at the end of the run. The check also needs the exact head and the exact tree. | A reused record proves an identical tree, so the test result still applies. |
| A convoy PR weakens the CI lane by a workflow edit | Preflight refuses a PR that changes a file in `merge.convoy.workflows`. That PR takes the normal path. | A change to a script that the workflow calls. PR CI has the same exposure today. |
| Fork PR code runs with repository secrets on a convoy ref | Preflight refuses a PR whose head repository differs from the base repository. | None known |
| A convoy ref starts a deploy workflow | `merge.convoy.enabled` is false by default. The skill documents the push-trigger check that a project must pass before it opts in. | A project can opt in with an unfiltered push trigger. That is the operator's choice. |
| Intermediate base states never passed CI | D1 tests each prefix in one round. | None known |
| Two convoys or a manual merge race on one base | A lock per repository and base branch allows one convoy. A manual merge changes the base tip, so the tree check fails and the convoy stops. | None known |

### Other requirements

- **Availability.** Every check fails closed. `unknown` and `timeout` send the PR to the normal path. A failed cleanup prints the ref names, and the next run deletes refs older than `max_age_minutes`.
- **Performance.** `convoy_evidence_accepts` makes about five forge calls. Each call uses the 20-second limit of `apexyard_gh`. The check runs in `approve-merge.sh`, outside the hook dispatcher budget.
- **Cost.** One round dispatches one run for each prefix and each workflow. Up to 4 PRs give up to 4 runs. Today a queue of 4 overlapping PRs needs 3 update runs. A queue on the skippable path needs no update runs. Public repositories use free Linux runners. A private managed project pays for each run.
- **Observability.** Each convoy merge prints an `EVIDENCE:` line with the convoy ID, run ID and tree ID. The skill prints one result table: PR, result, run link or reason.
- **Privacy.** Convoy refs live in the PR's own repository. The design sends no data to a new service.
- **Known limit.** `/approve-merge --no-merge` still runs the behind check (D3). A PR that is already behind with an overlap must update before approval, as today.

## Delivery slices

The owner decided on 5 Dec 2026 to use one ticket and one PR for each slice. Each slice touches the trust chain. Each slice gets its own Rex review, security review and owner approval. #2193 stays the parent ticket. This design PR carries the design and AgDR-0336 only. The orchestrator files one ticket for each slice after the design review.

1. **Slice 1: evidence check.** Add `_lib-convoy.sh` with `convoy_evidence_accepts` and the `merge.convoy.*` config keys. Add the pass path in `approve-merge.sh` and the `project-config.md` entry. Covers AC3. Ships no command. Depends on nothing.
2. **Slice 2: preflight, build and cleanup.** Add the human-only `/convoy` skill as a dry run. It checks the size limit and eligibility. It builds and pushes prefix refs, holds the lock and cleans up. Add the `validate-branch-name.sh` exemption. Covers AC5 and AC6. Depends on slice 1.
3. **Slice 3: dispatch, wait, red handling and merge loop.** Add the CI dispatch, the Monitor wait and the round logic. Add the merge step, the head binding in `_tracker_merge_gh` and the post-merge tree check. Add the `pr-workflow.md` section, the drift fix and the container evolution entry. Covers AC1, AC2 and AC4. Depends on slice 2.

Each slice adds the tests for its own criteria. AC7 holds when all three slices merge.

## Verification

Each test uses the stub forge and local git repositories, with no network. Each new test must fail on the base commit of its slice.

| Criterion | Slice | Check |
|---|---|---|
| AC1 | 3 | `test_convoy.sh` "green convoy": three PRs give three prefix dispatches in one round. The stub records merges A, B and C in that order. |
| AC2 | 3 | `test_convoy.sh` "red convoy": prefix 2 fails. A merges. The convoy drops B, and the report names B with the run link. Round 2 tests the new base plus C, and C merges. |
| AC3 | 1 | `test_lib_convoy.sh`: an equal tree gives `true` with an `EVIDENCE:` line. Each of these cases gives a value other than `true`: a changed head, a moved base, a failed run and a wrong `head_sha`. The same holds for a wrong event, a wrong workflow, a missing required check and a forge timeout. `test_approve_merge_script.sh`: exit 10 stays for each of those cases. |
| AC4 | 3 | `test_convoy.sh` "missing approval": preflight refuses a PR with no CEO marker. A second case deletes C's marker after preflight. The real `block-unreviewed-merge.sh` blocks C, and nothing merges after C. `test_skill_invocability_gates.sh` pins `/convoy` as human-only. A static test finds no marker write and no merge command in the convoy files. |
| AC5 | 2 | `test_convoy.sh` "too many PRs": five PRs give a refusal that names the limit of 4. The stub records no forge call. |
| AC6 | 2 | `test_convoy.sh`: after a green run, a red run, a dispatch error and an interrupt, the stub remote has no `refs/heads/convoy/*`. A stale-ref case checks the sweep. |
| AC7 | 1 to 3 | The rows above. CI runs them in the hook test suite. |

Scenario mapping: "green convoy" is AC1. "red convoy" is AC2. "missing approval" is AC4. "exact tree only" is AC3. "too many PRs" is AC5.

Project commands: `bash bin/run-hook-tests.sh`, `/bin/bash bin/run-hook-tests.sh` for bash 3.2, `shellcheck -S warning` on each changed script, and `node bin/docs-lint.mjs --strict`.

## Open questions

The owner resolved D1 to D7 on 5 Dec 2026. No owner decision stays open.

The build must confirm these points:

- GitHub's squash merge tree equals `git merge-tree --write-tree` for a clean merge. No one has verified this. The post-merge tree check stops the convoy on a mismatch. Owner: slice 3.
- `validate-branch-name.sh` reads the pushed ref name on a `<sha>:refs/heads/<name>` push. No one has verified this. The build must test the push path. Owner: slice 2.
- `gh workflow run --ref <branch>` starts the run at the branch tip. The check verifies `head_sha` for each run, so a wrong tip gives `false`. Owner: slice 3.

Next owner: the Solution Architect reviews the design with `/design-review`. Then the orchestrator files the three slice tickets.
