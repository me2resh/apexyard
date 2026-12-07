---
id: AgDR-0339
timestamp: 2026-12-07T12:00:00Z
agent: tech-lead (Hisham)
model: claude-opus-5-5
session: n/a
trigger: user-prompt
status: proposed
category: integrations
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Azure DevOps adapter: the az CLI behind the tracker library, with fail-closed gates

> Context: adopters use Azure Boards and Azure Repos. Concern: the tracker library and the merge gates speak only GitHub and GitLab. Decision: add an opt-in `az` adapter to `_lib-tracker.sh`. It uses the Azure CLI, and `az devops invoke` for the gaps. Goal: governed Azure work with no change for GitHub projects. Cost: Azure adopters install a Python-based CLI, and Azure merges follow a stricter path.

## Outcome and next action

- Outcome: the Tech Lead proposes this decision for me2resh/apexyard#2138. The owner has not confirmed it. The status stays `proposed` until the owner confirms it.
- Next action: the owner confirms D1 to D7 of the technical design. Then the Solution Architect reviews the design with `/design-review`.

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
2. **D2, configuration.** Name the context with flat, registry-only keys: `azure_organization`, `azure_project`, `azure_repository`, `azure_work_item_type` and the optional `azure_closed_states`. Pass `--org` and `--detect false` on every call. Never use CLI defaults or Git remote detection. Check the project and repository of every PR and work item that the server returns.
3. **D3, raw merge commands.** Recognize the ordinary raw Azure merge shapes and block them. The only governed Azure merge path is `/approve-merge` through `tracker_pr_merge`.
4. **D4, review evidence.** A review at a commit is a PR thread comment with the line `ApexYard-Reviewed-Commit: <sha>`. The comment must be published at or after the iteration whose source commit is that SHA.
5. **D5, merge.** Complete the PR with a PATCH that names the approved head as the last merge source commit. Never set auto-complete or a policy bypass. Read the PR until it is completed, or return a failure.
6. **D6, CI status.** Use the policy evaluations of the PR. An expired build is pending. No build or status policy gives `none`, as for GitHub and GitLab.
7. **D7, state.** Normalize work-item state to `OPEN` or `CLOSED` from a closed-state set that a project can override.

Every public function gets an explicit `az` arm. No `az` call falls through to the `gh` adapter.

## Consequences

- GitHub stays the default. The `gh` and `glab` command lines do not change.
- Azure projects can use Azure Boards, Azure Repos or both, with any supported provider on the other axis.
- The merge gates gain `az` resolvers. A missing credential, missing key, bad output or missing evidence blocks.
- Azure merges are stricter than GitHub merges. A raw Azure merge command always blocks. Rex carry-over over a base merge or rebase is not supported. The works gate keeps blocking Azure merges for projects that set `works_check`.
- `tracker_review_submit` gains an optional reviewed-SHA argument. The `az` arm requires it.
- Exotic merge shapes such as `curl` to the REST endpoint stay open. Azure branch policies are the real control for that case (AgDR-0267).
- The Azure behaviors come from the public documentation. Slices 2 and 3 verify the behaviors that a gate depends on against a live organization before merge.
- To remove the adapter, delete the `az` arms and shapes. No data migration exists.

## Artifacts

- Issue: me2resh/apexyard#2138
- Design: `docs/technical-designs/2138-azure-devops-adapters-technical-design.md`
- Related records: AgDR-0033, AgDR-0072, AgDR-0104, AgDR-0112, AgDR-0146, AgDR-0149, AgDR-0256, AgDR-0267, AgDR-0336
