---
id: AgDR-0339
timestamp: 2026-12-07T12:00:00Z
agent: tech-lead (Hisham)
model: claude-opus-5-5
session: n/a
trigger: user-prompt
status: accepted
category: integrations
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Azure DevOps adapter: the az CLI behind the tracker library, with fail-closed gates

> Context: adopters use Azure Boards and Azure Repos. Concern: the tracker library and the merge gates speak only GitHub and GitLab. Decision: add an opt-in `az` adapter to `_lib-tracker.sh`. It uses the Azure CLI, and `az devops invoke` for the gaps. Goal: governed Azure work with no change for GitHub projects. Cost: Azure adopters install a Python-based CLI, and Azure merges follow a stricter path.

## Outcome and next action

- Outcome: the owner accepted D1 to D8 and Q2 to Q6 on 2026-12-07, all as recommended.
- The Solution Architect approved revision 3 in review 6215947258.
- Next action: implement slice 1 under me2resh/apexyard#2258.
- Revision 2 (2026-12-07) answers design review 6215807253 on PR me2resh/apexyard#2253. It changes D3, D4 and D6, and it adds D8 and the alias guard.
- Revision 3 (2026-12-07) answers delta review 6215896141. The alias guard now needs positive Azure evidence and runs only when the registry parser is missing.
- Revision 4 (2026-12-07) answers code review 6216013949. It corrects the behind-count citations in the design. It adds an `az` plan for the GitHub merge-base read in `approve-merge.sh`. The decision does not change.

## Context

- The technical design is `docs/technical-designs/2138-azure-devops-adapters-technical-design.md`.
- `_lib-tracker.sh` dispatches issue operations by `tracker.issue_kind` and review operations by `tracker.review_kind` (AgDR-0033, AgDR-0072, AgDR-0146). An unknown kind falls through to the `gh` adapter.
- The merge gates read the pull request head, CI result and changed files from the server. Today they speak GitHub, and GitLab in part. `_forge_kind_for` maps every other kind to `gh`.
- The shell-text gates are guardrails for ordinary commands (AgDR-0267). A gate that cannot evaluate must block (AgDR-0104).
- Pull request and work-item IDs are unique in an Azure DevOps organization, not in a repository. Project and repository names can contain spaces.
- The high-level `az repos` and `az boards` commands do not cover PR iterations, PR threads or a completion bound to a caller-supplied head. The REST API covers them.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| A. `az` CLI with `az devops invoke` for the gaps, inside `_lib-tracker.sh` (chosen) | The CLI owns authentication. ApexYard never handles a token. One binary reaches the whole REST surface. Invoke calls pin an API version. Argv arrays stop shell injection. | Adopters install a Python-based CLI and an extension. Each call starts slowly. Two output styles exist: high-level commands and REST JSON. |
| B. `az` CLI high-level commands only | Simplest command lines. Best documented. | No iterations, no threads and no head-bound completion. AC4 and the head binding cannot be met. |
| C. REST API through `curl` with a PAT | Full surface. Versioned JSON. No Python dependency. | ApexYard must read a token and put it in a header. That adds a secret path and a transcript leak risk. Entra ID sign-in needs its own code. |
| D. `custom` kind templates only, with documentation | No library code | Fails AC2 to AC5. Templates run through `eval`. The gates get no Azure resolvers. |

## Decision

Chosen: **A, the `az` CLI with `az devops invoke` for the gaps, inside `_lib-tracker.sh`**, because it meets every acceptance criterion and keeps credentials out of ApexYard.

The decision has these parts. The design gives the full rules.

1. **D1, interface.** Use `az boards` and `az repos` where they cover the operation. Use `az devops invoke` with a pinned API version for iterations, threads, change lists and the completion request. Run each call through `apexyard_az`, with a time limit, `--only-show-errors`, `--output json` and dynamic extension install off.
2. **D2, configuration.** The outside host is `dev.azure.com`. The organization URL is `https://dev.azure.com/<organization>`. Name the context with flat, registry-only keys: `azure_organization`, `azure_project`, `azure_repository`, `azure_work_item_type` and the optional `azure_closed_states`. Pass `--org` and `--detect false` on every call. Never use CLI defaults or Git remote detection. Check the project and repository of every PR and work item that the server returns.
3. **D3, raw merge commands.** Recognize the ordinary raw Azure merge shapes and block them. The only governed Azure merge path is `/approve-merge` through `tracker_pr_merge`. The shapes are:
   - `az repos pr update` with a completed status, or with auto-complete or a policy bypass that is not `false`
   - `az repos pr create` with auto-complete or a policy bypass that is not `false`
   - every `az devops invoke` write (`POST`, `PATCH` or `PUT`) on the `pullRequests` resource

   The matcher reuses the AgDR-0214 normalization. It covers a full-path binary, global flags between the words, the `--flag=value` form, interpreter argument lists and the `apexyard_az` name.
4. **D4, review evidence.** A review at a commit is a PR thread comment with the line `ApexYard-Reviewed-Commit: <sha>`. The reference iteration is the earliest iteration whose source commit is that SHA. The comment must be published at or after that iteration. An edited comment never counts.
5. **D5, merge.** Complete the PR with a PATCH that names the approved head as the last merge source commit. Never set auto-complete or a policy bypass. Read the PR until it is completed, or return a failure.
6. **D6, CI status.** Use the policy evaluations of the PR and the PR statuses of the latest iteration. A failed or errored status is a failure, even with no status policy. An expired build is pending. The result is `none` only when the PR has no policy evaluation and no PR status.
7. **D7, state.** Normalize work-item state to `OPEN` or `CLOSED` from a closed-state set that a project can override.
8. **D8, mixed providers.** An `az` review project cannot use the `gh` or `glab` issue axis. Those adapters pass the registry key as the repository. Each issue call for that pair returns 1 with a message that names the limit. The rejected alternative is a new registry key for the issue repository. It would change the `gh` issue path, which AC7 protects.

Every public function gets an explicit `az` arm. No `az` call falls through to the `gh` adapter.

Kind resolution can still fall back to the global kind when no registry parser exists. An alias guard closes that case for Azure projects only:

- The guard runs only when the registry parser is missing.
- It needs positive Azure evidence. A scan of the registry text without a parser must find an explicit `az` kind in that project's block. Comment lines do not count.
- The key shape is never evidence. A GitLab nested-group key such as `grp/sub/repo` has the same shape and keeps its current result.
- With evidence, a tracker function or a merge gate that gets a non-`az` kind fails closed.

A guard that ran on every missing parser without evidence would still refuse a GitLab nested-group project on a host with no parser. That would break the compatibility criterion.

## Owner decisions, 2026-12-07

The owner accepted D1 to D8 as recommended in the technical design.
The numbered D1 to D8 rules above are the accepted decisions.

- Q2: create a free sandbox organization before filing the slice-2 ticket. This approval does not prove that a sandbox exists.
- Q3: keep parity with GitLab for PR creation. Do not add optional slice 4.
- Q4: accept the raw Azure merge block. Use `/approve-merge` for governed Azure merges.
- Q5: require Rex and approver markers at the exact head. A base merge or rebase requires another review and approval.
- Q6: use `az` as the adapter kind, to match the CLI name.

Slice 1 distinguishes registry parse errors from missing parsers.
Positive Azure evidence blocks either failure. A comment or key shape does not count as evidence.
GitHub and GitLab keep their existing fallback when no Azure evidence exists.

## Consequences

- GitHub stays the default. The `gh` and `glab` command lines do not change.
- Azure projects can use Azure Boards, Azure Repos or both, with the provider combinations that D8 permits.
- The merge gates gain `az` resolvers. A missing credential, missing key, bad output or missing evidence blocks.
- Azure merges are stricter than GitHub merges. A raw Azure merge command always blocks. Rex and approver carry-over over a base merge or rebase are not supported. The gate skips both carry-over calls for `az` by an explicit kind check. The works gate keeps blocking Azure merges for projects that set `works_check`.
- The marker and approval path gets `az` arms in slice 3: `pr_base_repo`, the marker head source and the behind count. `merge_refresh_required` always asks for a refresh for `az`. Convoy evidence is never accepted for `az`, and `/convoy` refuses Azure projects.
- `tracker_review_submit` gains an optional reviewed-SHA argument. The `az` arm requires it.
- Exotic merge shapes such as `curl` to the REST endpoint stay open. Azure branch policies are the real control for that case (AgDR-0267).
- The Azure behaviors come from the public documentation. Live checks L1 to L8 in the design verify each behavior that a gate depends on. Each check has a stop rule that keeps the operation failing closed. A sandbox organization is a precondition of slice 2.
- To remove the adapter, delete the `az` arms and shapes. No data migration exists.

## Artifacts

- Issue: me2resh/apexyard#2138
- Design: `docs/technical-designs/2138-azure-devops-adapters-technical-design.md`
- Related records: AgDR-0033, AgDR-0072, AgDR-0104, AgDR-0112, AgDR-0146, AgDR-0149, AgDR-0214, AgDR-0256, AgDR-0267, AgDR-0336
- Design reviews on PR me2resh/apexyard#2253:
  - review 6215807253: changes requested, answered in revision 2
  - review 6215896141: changes requested, answered in revision 3
  - review 6215947258: approved revision 3
- Code review: review 6216013949 on PR me2resh/apexyard#2253, changes requested, answered in revision 4
