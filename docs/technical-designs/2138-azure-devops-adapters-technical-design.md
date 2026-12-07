# Technical Approach: Support Azure DevOps alongside GitHub

Ticket: me2resh/apexyard#2138
Tier: Heavy
Change types: New integration, New feature, Auth, permissions or secrets, Public API or contract (tracker library functions)
Author: Tech Lead
Date: 2026-12-07

This design adds an opt-in `az` adapter for Azure Boards and Azure Repos to `_lib-tracker.sh`. The adapter uses the Azure CLI with the `azure-devops` extension. It uses `az devops invoke` only where the high-level commands have no matching operation. GitHub stays the default. Every existing GitHub and GitLab path stays unchanged.

The adapter fails closed. A missing credential, a missing registry key, bad CLI output or missing evidence stops the operation. The merge gates then block. A raw Azure merge command always blocks. The only governed Azure merge path is `/approve-merge` through `tracker_pr_merge`.

AgDR-0339 records the architecture choice. The decisions D1 to D7 are Tech Lead recommendations. The owner has not confirmed them yet. Next action: the owner confirms D1 to D7 and answers the open questions. Then the Solution Architect reviews this design with `/design-review`. No code exists yet.

## Context

### Goal and constraints

Teams that use Azure Boards and Azure Repos cannot use the governed workflow today without custom commands. The ticket asks for opt-in adapters through the existing tracker interfaces.

Constraints from the ticket and the standards:

- GitHub stays the default. An adopter who sets nothing sees no change.
- Existing GitHub and GitLab behavior stays the same.
- A project can use separate issue and review providers (AgDR-0146).
- The change must not weaken the review, CI, design or architecture gates.
- The scope is Azure DevOps Services only. Azure DevOps Server, Azure Pipelines generation and deployment infrastructure are out of scope.
- The ticket has no UI changes.
- The shell-text gates are guardrails, not a security boundary (AgDR-0267). New Azure shapes cover ordinary commands only.

### Acceptance criteria

The table restates the criteria of #2138 in active voice. The meaning does not change.

| ID | Acceptance criterion | Design section |
|---|---|---|
| AC1 | Document explicit organization, project and repository configuration for Azure DevOps Services. | Future state § "Configuration" |
| AC2 | Normalize the ID, state, title, URL, tags and description of an Azure Boards work item through the tracker interface. | Future state § "Issue axis" |
| AC3 | Support work-item creation and listing through the tracker interface. | Future state § "Issue axis" |
| AC4 | Support Azure Repos pull-request review operations and commit-specific evidence checks. | Future state § "Review axis", "Review evidence at a commit" |
| AC5 | Support governed pull-request operations without weakening the review, CI, design or architecture gates. | Future state § "Merge gates", "Governed merge" |
| AC6 | Fail closed when credentials, required context, CLI output or evidence are not available. | Future state § "Fail-closed rules" |
| AC7 | Keep the GitHub defaults and the existing GitHub and GitLab behavior. | Future state § "Compatibility" |
| AC8 | Test mixed-provider projects and malformed or failed provider responses. | Verification |
| AC9 | Record the architecture choice in an Agent Decision Record. | Key decisions, AgDR-0339 |
| AC10 | Include fail-before and pass-after evidence and the required contribution checks in the PR. | Delivery slices, Verification |

### Glossary

| Term | Definition |
|---|---|
| Azure Boards | The Azure DevOps service for work items. |
| Azure Repos | The Azure DevOps service for Git repositories and pull requests. |
| Work item | One Azure Boards record, for example an Issue, a User Story or a Bug. Its ID is a whole number that is unique in the organization. |
| Organization | The top-level Azure DevOps Services account. Its base URL is `https://dev.azure.com/<organization>`. |
| Project | A container in an organization. It holds boards, repositories and policies. |
| Iteration (pull request) | One version of a pull request. Each push to the source branch makes a new iteration. Each iteration names its source commit. |
| Branch policy | A server-side rule on a target branch, for example a required reviewer count or a required build. |
| Policy evaluation | The current result of one branch policy for one pull request. |
| Adapter | Code that maps one provider into the common ApexYard interfaces. |
| `az` kind | The proposed `tracker.issue_kind` or `tracker.review_kind` value for Azure DevOps. |
| Registry key | The `repo:` value of a project in `apexyard.projects.yaml`. For Azure it is an alias, not a URL. |
| Fail closed | An operation that cannot prove its result stops, and a gate that cannot evaluate blocks. |

### Related open tickets

Search scope: open issues in me2resh/apexyard for "azure", "Azure DevOps", "forge", "tracker", "adapter", "gitlab", "review_at_sha" and "mixed provider". Each search had a limit of 20 results. No search failed.

| Ticket | Relationship |
|---|---|
| me2resh/apexyard#2178 | Works verdict. `require-works-verdict.sh` blocks a non-GitHub merge when the project sets `works_check`. This design keeps that block for Azure. |
| me2resh/apexyard#2141 | Harness adapters. The word "adapter" there means a coding harness, not a tracker. No dependency. |

No other open ticket names Azure DevOps.

### Source ledger

| Source | Section | Status |
|---|---|---|
| me2resh/apexyard#2138 | Whole issue | Read |
| `.claude/hooks/_lib-tracker.sh` | Whole file: axis resolution, view, create, list, label ensure, review submit, review at SHA, merge | Read |
| `.claude/hooks/_lib-extract-pr.sh` | Header, `_forge_kind_for`, `_forge_from_command`, `is_merge_command_raw`, `prmeta_file_list`, `resolve_pr_base_ref`, `resolve_pr_base_config`, `resolve_pr_head`, `resolve_ci_status_glab` | Read |
| `.claude/hooks/dispatch-bash.sh` | Gate routing table, fail-closed runners | Read |
| `.claude/hooks/block-unreviewed-merge.sh` | Head resolution, posted-review check | Read in part |
| `.claude/hooks/block-merge-on-red-ci.sh` | Header, GitLab path | Read in part |
| `.claude/hooks/require-architecture-review.sh`, `require-design-review-for-ui.sh` | Changed-file read | Read in part |
| `.claude/hooks/require-works-verdict.sh` | Forge check | Read in part |
| `.claude/hooks/block-ambient-tracker-repo.sh` | Header | Read in part |
| `.claude/hooks/_lib-gh-timeout.sh` | Whole header | Read |
| `.claude/hooks/_lib-review-markers.sh` | `review_marker_path`, `review_validate_body` | Read in part |
| `.claude/skills/approve-merge/SKILL.md`, `scripts/approve-merge.sh` | Forge calls | Read in part |
| `.claude/project-config.defaults.json` | `tracker`, `ticket.create_command_patterns`, `review_identity`, `merge`, `require_posted_review` | Read |
| `docs/multi-project.md` | Tracker FAQ and milestone section | Read |
| `apexyard.projects.yaml.example` | Tracker comment, Example 4 | Read |
| AgDR-0033, AgDR-0072, AgDR-0093, AgDR-0104, AgDR-0112, AgDR-0146, AgDR-0149, AgDR-0256, AgDR-0267, AgDR-0336 | Decision, Consequences | Read (0033, 0146, 0149, 0267 in full, the rest through the code comments that cite them) |
| `.claude/rules/right-size-ceremony.md` | Safety rails, one ticket per trust-chain PR | Read |
| `docs/architecture/apexyard-container.md` | Container view, evolution log | Read |
| `docs/hooks-fail-closed.md` | What fails closed | Read |
| Azure DevOps Services public documentation | Azure CLI `azure-devops` extension, REST API for work items, WIQL, pull requests, iterations, threads and policy evaluations | Read from memory of the public docs. Not checked against a live organization. Slices 2 and 3 verify each behavior that a gate depends on. |
| Architecture vision from `/tech-vision` | Whole file | Not checked: the framework repository has no vision file |
| Adopter and framework handbooks | `handbooks/architecture/*` | Not checked in detail: the change adds no application code |
| Stack register | All | Not checked: the framework has no stack register. The change adds one optional adopter dependency, the Azure CLI with the `azure-devops` extension |

## Current state

Base revision: `ac699379` on `dev`.

### Container view today

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph ops["Ops fork on the operator workstation"]
    skills["Skills: approve-merge, code-review, ticket skills"]
    disp["dispatch-bash.sh"]
    gates["Merge gates: review, CI, design, architecture, works"]
    extract["_lib-extract-pr.sh"]
    tracker["_lib-tracker.sh: gh, glab, jira, linear, asana, custom, none"]
    reg[("Registry: tracker block per project")]
  end
  subgraph clis["Provider CLIs"]
    gh["gh"]
    glab["glab"]
  end
  subgraph hosted["Hosted services"]
    github["GitHub"]
    gitlab["GitLab"]
  end
  skills --> tracker
  disp --> gates
  gates --> extract
  extract --> tracker
  tracker --> reg
  tracker --> gh
  tracker --> glab
  extract --> gh
  extract --> glab
  gh --> github
  glab --> gitlab
```

Sources: `.claude/hooks/_lib-tracker.sh:15-80`, `.claude/hooks/_lib-extract-pr.sh:13-35`, `.claude/hooks/dispatch-bash.sh:186-248`, base `ac699379`.

### Interaction view: a governed GitHub merge today

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph local["Operator workstation"]
    op["Operator"]
    am["approve-merge skill"]
    disp["dispatch-bash.sh"]
    gates["Five merge gates"]
    tpm["tracker_pr_merge"]
  end
  subgraph gh_side["GitHub"]
    api["GitHub API through gh"]
  end
  op -->|"1: explicit per-PR approval"| am
  am -->|"2: read state and head"| api
  am -->|"3: run tracker_pr_merge with literal repo and PR"| disp
  disp -->|"4: wrapper shape matches"| gates
  gates -->|"5: head, checks, files, reviews"| api
  gates -->|"6: all pass"| tpm
  tpm -->|"7: merge bound to the approved head"| api
```

Sources: `.claude/skills/approve-merge/SKILL.md` steps for `tracker_pr_merge`, `.claude/hooks/_lib-tracker.sh:2131-2159`, `.claude/hooks/dispatch-bash.sh:245-248`, base `ac699379`.

### Data-flow and deployment view today

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph ws["Trust zone: operator workstation"]
    agent["Claude Code session"]
    hooks["Hooks and libraries"]
    ghcli["gh CLI"]
    ghcred[("gh credential store")]
  end
  subgraph net["Trust boundary: internet, TLS"]
    github["GitHub service"]
  end
  agent -->|"Bash command text"| hooks
  hooks -->|"argv"| ghcli
  ghcred -->|"token, read by gh only"| ghcli
  ghcli -->|"PR state, files, checks, reviews"| github
  github -->|"JSON"| ghcli
  ghcli -->|"JSON on stdout"| hooks
```

Sources: `.claude/hooks/_lib-gh-timeout.sh:1-20`, `docs/architecture/apexyard-container.md` relation "hooks to github", base `ac699379`.

### Observations from the current code

- `tracker_issue_kind` and `tracker_review_kind` resolve two independent axes. A missing axis falls back to `tracker.kind`, then to `gh` (`_lib-tracker.sh:293-335`).
- Per-project values come from the registry entry that the target repo selects. The reader takes a flat key under `tracker:` (`_lib-tracker.sh:237-285`).
- An unknown kind falls through to the `gh` adapter in view, create, list, review submit and merge (`_lib-tracker.sh:701-704`, `:1002`, `:1379`, `:1967`, `:2339`). A new kind must have explicit arms, or it runs `gh`.
- `tracker_review_at_sha` supports `gh` only. Other kinds return 3, and the gate skips with a warning (`_lib-tracker.sh:2002-2036`).
- `tracker_pr_merge` accepts a head SHA. The `gh` adapter binds the merge to it. `glab` and `custom` refuse a head SHA (`_lib-tracker.sh:2263-2340`).
- `_forge_kind_for` returns `glab` or `gh`. Every other kind becomes `gh` (`_lib-extract-pr.sh:172-178`).
- The design and architecture gates read the changed files from the GitHub API only (`require-design-review-for-ui.sh:271-277`, `require-architecture-review.sh:245-251`).
- `resolve_pr_base_config` returns empty for `glab`. The gates then use the built-in path lists with no exclusions (`_lib-extract-pr.sh:2031-2040`).
- `require-works-verdict.sh` blocks every non-GitHub merge when the project sets `works_check`.
- `approve-merge.sh` reads the PR state with `gh pr view` only (`scripts/approve-merge.sh:18`).
- The PR-create checks `validate-pr-create.sh` and `require-agdr-for-arch-pr.sh` match `gh pr create` only. They do not match `glab mr create`.
- The dispatcher routes merge gates by command shape: `gh pr merge`, `gh api`, `glab mr merge`, `glab api` and `tracker_pr_merge` (`dispatch-bash.sh:186-248`).

### Drift

- `docs/architecture/apexyard-container.md` shows only the relation from hooks to GitHub. The GitLab path is not in the view.
- `apexyard.projects.yaml.example` lists the kinds `gh | linear | jira | asana | custom | none`. It omits `glab`, `issue_kind` and `review_kind`.
- From the code, a GitLab merge through `/approve-merge` appears to stop at the GitHub-only reads in `approve-merge.sh`, the design gate and the architecture gate. A gate that cannot read blocks, so this is closed, not open. Not verified with a live GitLab run.

## Future state

### Container view after the change

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph ops["Ops fork on the operator workstation"]
    skills["Skills: approve-merge, code-review, ticket skills"]:::changed
    disp["dispatch-bash.sh: Azure merge shapes routed"]:::changed
    gates["Merge gates: az branches"]:::changed
    extract["_lib-extract-pr.sh: az resolvers"]:::changed
    tracker["_lib-tracker.sh: az adapter arms"]:::changed
    aztime["apexyard_az: time limit and safe env"]:::new
    reg[("Registry: azure_* keys per project")]:::changed
  end
  subgraph clis["Provider CLIs"]
    gh["gh"]
    glab["glab"]
    az["az with azure-devops extension"]:::new
  end
  subgraph hosted["Hosted services"]
    github["GitHub"]
    gitlab["GitLab"]
    ado["Azure DevOps Services: Boards and Repos"]:::new
  end
  skills --> tracker
  disp --> gates
  gates --> extract
  extract --> tracker
  tracker --> reg
  tracker --> gh
  tracker --> glab
  tracker --> aztime
  extract --> gh
  extract --> glab
  extract --> aztime
  aztime --> az
  gh --> github
  glab --> gitlab
  az --> ado
```

Sources: proposed decisions D1, D2 and D3.

### Interaction view: a governed Azure Repos merge

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph local["Operator workstation"]
    op["Operator"]
    am["approve-merge skill"]:::changed
    disp["dispatch-bash.sh"]:::changed
    rev["Review gate"]:::changed
    ci["CI gate"]:::changed
    da["Design and architecture gates"]:::changed
    wk["Works gate"]
    tpm["tracker_pr_merge az arm"]:::new
  end
  subgraph ado["Azure DevOps Services"]
    pr["Pull request, iterations, threads"]:::new
    pol["Policy evaluations"]:::new
  end
  op -->|"1: explicit per-PR approval"| am
  am -->|"2: read state, head and behind count"| pr
  am -->|"3: run tracker_pr_merge with registry key, PR and head"| disp
  disp -->|"4: wrapper shape matches"| rev
  rev -->|"5: head from latest iteration, identity check"| pr
  disp -->|"6"| ci
  ci -->|"7: read evaluations"| pol
  disp -->|"8"| da
  da -->|"9: read changed files of the latest iteration"| pr
  disp -->|"10: blocks if works_check is set"| wk
  disp -->|"11: all gates pass"| tpm
  tpm -.->|"12: complete PR bound to the approved head, not verified"| pr
  tpm -->|"13: poll until completed, read merge commit"| pr
```

Sources: proposed decisions D3, D4, D5 and D6. Edge 12 is dashed because the head binding needs a live check in slice 3.

A raw `az repos pr update --status completed` reaches the review gate through step 4. The review gate blocks it at once (D3).

### Data-flow and deployment view after the change

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph ws["Trust zone: operator workstation"]
    agent["Claude Code session"]
    hooks["Hooks and libraries"]:::changed
    reg[("Registry: azure_organization, azure_project, azure_repository")]:::changed
    azcli["az CLI and azure-devops extension"]:::new
    azcred[("az credential source: az login, keyring PAT or AZURE_DEVOPS_EXT_PAT")]:::new
    tmp[("Request body file, mode 0600, removed after use")]:::new
  end
  subgraph net["Trust boundary: internet, TLS"]
    ado["Azure DevOps Services"]:::new
  end
  agent -->|"Bash command text"| hooks
  reg -->|"explicit context"| hooks
  hooks -->|"argv with --org, --project, --detect false"| azcli
  hooks -->|"JSON body built with jq"| tmp
  tmp --> azcli
  azcred -.->|"token, read by az only, not verified per source"| azcli
  azcli -->|"work items, PR, iterations, threads, evaluations"| ado
  ado -->|"JSON"| azcli
  azcli -->|"JSON on stdout, errors on stderr"| hooks
```

Sources: proposed decisions D1 and D2. The credential edge is dashed because each credential source needs a live check.

The hooks never read, store, print or pass an Azure token. The `az` CLI owns authentication, as `gh` and `glab` do today.

### Configuration

The registry holds the Azure context for each project. The keys are flat, under the project's `tracker:` block. The existing per-project reader reads flat keys, so it needs no change.

```yaml
projects:
  - name: shop-api
    repo: contoso/shop/shop-api        # registry key, an alias only
    tracker:
      issue_kind: az
      review_kind: az
      id_pattern: "^(AB#[0-9]+|#[0-9]+|AB-[0-9]+)$"
      azure_organization: contoso
      azure_project: "Shop Platform"
      azure_repository: shop-api
      azure_work_item_type: Issue
      # azure_closed_states: "Done,Closed,Removed,Shipped"   # optional
```

Rules:

1. The `azure_*` keys are registry-only. The library ignores them in `project-config.json`. One project's context can then not leak into another project.
2. The issue axis needs `azure_organization` and `azure_project`. `tracker_create` also needs `azure_work_item_type`.
3. The review axis needs `azure_organization`, `azure_project` and `azure_repository`.
4. `azure_organization` is the organization name only. The adapter builds `https://dev.azure.com/<organization>`. A URL, a host name or a value outside `[A-Za-z0-9-]` fails the check. This rule also keeps Azure DevOps Server out of scope.
5. The registry key for an Azure review project must match `<a>/<b>/<c>` with each part in `[A-Za-z0-9._-]`. `tracker_pr_merge` already accepts only that character set. The key names the marker files.
6. Project and repository names can contain spaces. The adapter passes them as single argv values. For REST route parameters, the adapter resolves the project and repository IDs first and passes those GUIDs.
7. The adapter never uses `az devops configure` defaults or Git remote detection. Each call passes `--org`, and `--project` and `--repository` where the command takes them. Each call passes `--detect false`.

Mixed-provider examples:

| Issue axis | Review axis | Registry key | Needed `azure_*` keys |
|---|---|---|---|
| `az` | `az` | `contoso/shop/shop-api` | organization, project, repository, work item type |
| `az` | `gh` | `your-org/web` (GitHub slug) | organization, project, work item type |
| `gh` | `az` | `contoso/shop/shop-api` | organization, project, repository |
| `jira` | `az` | `contoso/shop/shop-api` | organization, project, repository |

For Azure Boards with GitHub code, use `AB#123` in commit and PR text. On a GitHub repository, `Closes #123` closes GitHub issue 123, not the work item. `docs/multi-project.md` states this rule.

### The `apexyard_az` wrapper

The wrapper runs `az` under the same per-call time limit as `apexyard_gh`. It reuses the watchdog in `_lib-gh-timeout.sh`. Exit 124 means the limit fired.

The wrapper sets these values for the one call only:

- `--only-show-errors` and `--output json` on each command.
- `AZURE_EXTENSION_USE_DYNAMIC_INSTALL=no`, so a missing extension fails instead of a prompt.
- `AZURE_CORE_NO_COLOR=true`, so stdout stays plain JSON.

The wrapper never passes `--debug` or `--verbose`. Those flags can print request details to stderr. The wrapper does not change the operator's telemetry setting. `docs/multi-project.md` names that setting.

### Issue axis (Azure Boards)

| Function | Command | Normalized result |
|---|---|---|
| `tracker_view <id> <key>` | `az boards work-item show --id <n>` | `{state, title, url, labels, body}` |
| `tracker_state` | Through `tracker_view` | `state` only |
| `tracker_create <key> <title> [body] [labels] [milestone]` | `az boards work-item create --type <type> --title <title>` | `{ref, url}` |
| `tracker_list <key> [filters]` | `az boards query --wiql <query>` | Array of `{ref, number, state, title, url, labels, updatedAt}` |
| `tracker_label_ensure` | None | No-op, as for jira, linear and asana |

ID rules:

- The adapter accepts `AB#<n>`, `#<n>`, `AB-<n>` and `<n>`. It passes only the digits to `az`.
- Any other ID shape returns 1 with no call.

View normalization:

- `title` comes from `System.Title`.
- `url` is `https://dev.azure.com/<organization>/<project>/_workitems/edit/<id>`, with the project name URL-encoded.
- `labels` comes from `System.Tags`. The adapter splits on `;` and trims each tag.
- `state` is `CLOSED` when `System.State` is in the closed set. Otherwise it is `OPEN`. The default closed set is `Done, Closed, Removed, Resolved, Completed, Cancelled, Canceled`. `azure_closed_states` replaces it. This matches the `OPEN` and `CLOSED` values of the `gh` and `glab` adapters.
- `body` comes from `System.Description`. That field holds HTML. The adapter changes `<br>`, `</p>`, `</div>` and `</li>` to new lines. It removes the other tags. It decodes `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&#39;` and `&nbsp;`. The migration gate can then find an AgDR link in the text.
- The adapter checks that `System.TeamProject` equals `azure_project`, without case. A work item from another project in the same organization returns 1.

Create rules:

- The adapter escapes `&`, `<` and `>` in the body file. It changes each new line to `<br/>`. The view strip then gives back the original text.
- Labels become `System.Tags`, joined with a semicolon and a space.
- The milestone becomes the iteration path (`--iteration`). An unknown path makes `az` fail, and nothing is filed.
- The existing private-reference check runs before the call.
- `ref` is the work item ID as a string. A failed create returns 1. The adapter does not try the `gh` recovery path.
- `ticket.create_command_patterns` gains `az boards work-item create`. The skill-first gate then applies to raw creation too.

List rules:

- The adapter builds one WIQL query. It always adds `[System.TeamProject] = @project`.
- `state=open` excludes the closed set. `state=closed` selects it. `state=all` adds no clause.
- `assignee=@me` maps to `@Me`. `assignee=none` maps to an empty `System.AssignedTo`. `author` maps to `System.CreatedBy`. Each label adds a `System.Tags CONTAINS` clause. `search` maps to `System.Title CONTAINS`. `since` maps to `System.ChangedDate >=`.
- The query orders by `System.ChangedDate` descending.
- Each user value goes into a WIQL string literal. The adapter doubles each single quote. It rejects a value with a control character. It rejects a `since` value that is not an ISO date.
- `az boards query` has no result limit. The adapter counts the full server result first. Then it keeps the first `limit` items. `TRACKER_LIST_STATUS` is `TRUNCATED` when the server result is longer than the limit.

### Review axis (Azure Repos)

| Function | Operation |
|---|---|
| `tracker_review_submit <key> <pr> <verdict> [body] [sha]` | Post one PR thread with the body and a reviewed-commit line. `approve` also sets the vote `approve`. `request-changes` also sets the vote `wait-for-author`. `comment` sets no vote. |
| `tracker_review_at_sha <key> <pr> <sha>` | See "Review evidence at a commit". |
| `tracker_pr_merge <key> <pr> <strategy> <delete> [subject] [body] <head>` | See "Governed merge". The head SHA is required for `az`. |
| `tracker_open_pr_heads <key>` | `az repos pr list --status active`, mapped to `[{number, head}]`. |

`tracker_review_submit` gains an optional fifth argument, the reviewed commit SHA. The `gh` and `glab` adapters ignore it. The `az` adapter requires a full 40-character SHA and returns 1 without it. The adapter must not take the current head at submit time. A push after the review would then make the comment claim a review of code that the reviewer did not see.

Before each PR operation, the adapter reads the PR. It checks that `repository.name` equals `azure_repository` and that `repository.project.name` equals `azure_project`, without case. Pull request IDs are unique in the whole organization. Without this check, a correct ID from another repository could pass.

### Review evidence at a commit

`tracker_review_at_sha` for `az` returns 0 only when all of these are true:

1. The PR has an iteration whose source commit equals the SHA.
2. The PR has a thread comment that is not deleted. Its text holds the exact line `ApexYard-Reviewed-Commit: <sha>`.
3. The comment was published at or after the creation time of that iteration.

Exit codes stay the same as for `gh`:

- 0: a review exists at the SHA.
- 1: the query worked, and no review matches.
- 2: a query failed, timed out or gave output that the adapter cannot parse.

The `az` arm never returns 3. This proves the same narrow fact as AgDR-0112: a review exists on the server at that commit. It does not prove separation of duties.

### Governed merge

The `az` arm of `tracker_pr_merge` works in this order:

1. Refuse when the head SHA is empty or not 40 lowercase hex characters.
2. Read the PR. Run the identity check. Refuse when the PR is not active, is a draft, or has a merge status other than succeeded.
3. Refuse when the latest iteration's source commit is not the head SHA.
4. Build the completion request with `jq`. Set the status to completed and the last merge source commit to the head SHA. Set the merge strategy and the delete-branch option. Never set a policy bypass. Never set auto-complete.
5. Send the request with `az devops invoke` as a PATCH on the pull request, with a pinned API version.
6. Read the PR again until its status is completed or the time limit ends. A PR that is not completed in time returns 1 with the message "merge not confirmed".
7. Emit `{"sha": <merge commit>}`.

| ApexYard strategy | Azure merge strategy |
|---|---|
| `squash` | `squash` |
| `merge` | `noFastForward` |
| `rebase` | `rebase` |

The subject and body file become the merge commit message. Branch policies on the server still apply. A required build or reviewer that fails makes Azure refuse the completion. The adapter then returns 1.

### Merge gates

The gates read the review axis kind, as today. This design adds an `az` branch to each forge read. The `gh` and `glab` code stays byte-for-byte the same.

| Gate read | `az` source | Fail-closed result |
|---|---|---|
| PR head (`resolve_pr_head`) | Latest iteration source commit. It must equal the PR's last merge source commit. | Empty, and the gate blocks |
| Head branch (`resolve_pr_head_branch`) | Source ref name without `refs/heads/` | Empty |
| Base branch (`resolve_pr_base_ref`) | Target ref name without `refs/heads/` | Empty |
| Base config (`resolve_pr_base_config`) | Not read. Returns empty, as for `glab`. The gates use the built-in lists with no exclusions. | Stricter than `gh` |
| CI status (`resolve_ci_status_az`) | Policy evaluations of the PR | See below |
| Changed files (`resolve_pr_files_az`) | Changes of the latest iteration, compared with the target | Empty, and the gate blocks |
| Posted review (`tracker_review_at_sha`) | See above | Exit 2 blocks |
| Rex carry-over over a base merge or rebase | Not supported for `az` | No carry-over. An exact-head marker is needed. |

CI status rules:

- The adapter reads the policy evaluations of enabled build and status policies.
- `rejected` or `broken` gives `failure`.
- `queued` or `running` gives `pending`.
- An expired build evaluation gives `pending`.
- All `approved` or `notApplicable` gives `success`.
- No build or status evaluation gives `none`. The CI gate allows `none`, as for the `glab` "no pipeline" case and the `gh` "no checks" case.
- Empty output, output that is not JSON, or a failed call gives an empty status. The gate blocks.

Changed-file rules:

- The adapter reads every page of the change list.
- For a rename it emits both the old path and the new path. The path gates then see both.
- More than 3,000 paths gives an empty result, as the `gh` path refuses more than 3,000 files.

Raw command shapes:

- `is_merge_command` gains these ordinary Azure shapes:
  - `az repos pr update` with `--status completed`
  - `az repos pr update` with `--auto-complete` set to any value except `false`
  - `az repos pr update` with `--bypass-policy`
  - `az devops invoke` with the `pullRequests` resource and the `PATCH` method
- The dispatcher routes `az repos pr update *` and `az devops invoke *` to the five merge gates.
- `block-unreviewed-merge.sh` blocks each raw Azure shape at once. The message tells the operator to use `/approve-merge`.
- Other shapes, for example `curl` or `az rest` to the REST endpoint, are exotic shape classes. They go into epic me2resh/apexyard#1846 (AgDR-0267). Azure branch policies are the real control for that case.

Ambient context guard:

- `block-ambient-tracker-repo.sh` gains one rule. A raw `az boards` or `az repos` command must name `--org` when an active ticket belongs to an `az` project.

### Fail-closed rules

| Missing or bad input | Detection | Result |
|---|---|---|
| `az` not installed | Command lookup fails | Adapter returns 1, or 2 for evidence checks. Gates block. |
| Extension not installed | `az` exits non-zero. Dynamic install is off. | Same as above |
| No credential, expired token or wrong organization | `az` exits non-zero | Same as above |
| A required `azure_*` key is absent or has a bad value | Registry read before any call | Return 1 with a stderr line that names the key |
| No registry parser (`yq` or PyYAML) | The key read fails | Same as above. There is no global fallback for `azure_*` keys. |
| `az` times out | Exit 124 from the wrapper | Return 1 or 2. Gates block. |
| Empty stdout, output that is not JSON, `null`, or a missing field | `jq -e` checks on the required fields | Return 1 or 2 |
| A PR or work item from another project or repository | Identity check | Return 1 or 2 |
| Iteration head differs from the last merge source commit | Head resolver | Empty head. Gate blocks with "server state is still updating, retry". |
| Missing reviewed SHA on review submit | Argument check | Return 1. Nothing is posted. |
| Missing head SHA on merge | Argument check | Return 1. Nothing is merged. |
| A change list page fails | Page loop | Empty result. Gate blocks. |
| Merge not completed in time | Poll loop | Return 1 with "merge not confirmed" |

A failure never falls through to the `gh` adapter. Each public function gets an explicit `az` arm in slice 1. Until slice 3 lands, the review and merge arms return 1 with a message that names the missing slice.

### Compatibility

- `tracker.kind` stays `gh` in `project-config.defaults.json`.
- No `gh` or `glab` command line changes. The existing suites pin those command lines.
- `tracker_review_submit` gets an optional fifth argument. Existing callers pass four arguments and keep their behavior.
- `tracker_pr_merge` keeps its signature. Only the `az` arm requires the head SHA.
- `_forge_kind_for` returns `az` for an `az` review kind. All other kinds keep their current result.

## Delta

| Component | Today | After | Why |
|---|---|---|---|
| `_lib-tracker.sh` | Adapters for gh, glab, jira, linear, asana, custom, none. An unknown kind runs `gh`. | Explicit `az` arms in every public function. Registry-only `azure_*` keys. | AC1 to AC4, AC6 |
| `_lib-gh-timeout.sh` | `apexyard_gh` only | Also `apexyard_az` | AC6 |
| `_lib-extract-pr.sh` | Forge kinds `gh` and `glab`. Merge shapes for `gh`, `glab` and the wrapper. | `az` resolvers for head, branch, base, CI and files. Raw Azure merge shapes. | AC5, AC6 |
| Five merge gates | GitHub reads, plus GitLab reads in two gates | An `az` branch before each GitHub read. Raw Azure shapes block. | AC5 |
| `dispatch-bash.sh` | Routes gh, glab and wrapper merge shapes | Also routes `az repos pr update` and `az devops invoke` | AC5 |
| `block-ambient-tracker-repo.sh` | `gh issue` and `gh pr` only | Also `az boards` and `az repos` without `--org` | AC6 |
| `approve-merge.sh` and skill | GitHub reads | `az` branch for state, head and the behind count | AC5 |
| Reviewer instructions | `gh` diff and review | Azure diff from fetched refs. Pass the reviewed SHA to `tracker_review_submit`. | AC4 |
| `project-config.defaults.json` | No Azure pattern | `az boards work-item create` in `ticket.create_command_patterns` | AC3 |
| `docs/multi-project.md`, `apexyard.projects.yaml.example` | No Azure section | Azure configuration, credentials, `AB#` rule, known limits | AC1 |
| `docs/architecture/apexyard-container.md` | GitHub relation only | Evolution entry for the Azure adapter | Drift fix |

## Vision fit

Not checked: the framework repository has no architecture vision file. The change holds to the existing pattern of AgDR-0033, AgDR-0072 and AgDR-0146. One library dispatches by kind. Each adapter maps its provider into one common shape. Consumers stay provider-blind.

## Key decisions

The decisions below are Tech Lead recommendations. This run had no channel for owner questions. Each decision is in Open questions for owner confirmation. AgDR-0339 records D1 as the architecture choice, with D2 to D7 as its parts.

```text
Decision D1: Which interface does the adapter use to reach Azure DevOps?
Options: az CLI with az devops invoke for gaps | az CLI high-level commands only | REST API through curl with a PAT | custom templates only
Chosen: az CLI with az devops invoke for gaps
Why: The CLI owns authentication, so ApexYard never handles a token. Invoke reaches the iteration, thread and head-bound completion operations that the high-level commands lack.
Standard: AgDR-0033 (one library, CLI-owned authentication), AgDR-0072
Reversible: yes. The arms are internal. A later change can replace a call without a contract change.
```

```text
Decision D2: How does a project name its Azure context?
Options: flat registry-only azure_* keys | a nested azure_devops block | parse the registry key
Chosen: flat registry-only azure_* keys
Why: The existing reader takes flat keys. Registry-only keys stop one project's context from reaching another project.
Standard: AgDR-0072 per-project tracker config, milestone precedent in docs/multi-project.md
Reversible: yes, with a key migration note.
```

```text
Decision D3: How do the gates treat a raw Azure merge command?
Options: block every raw Azure merge shape | fully gate raw shapes | do not recognize raw shapes
Chosen: block every raw Azure merge shape
Why: A raw command names an organization and an ID, not a registry key. Full gating needs a new parser. Blocking is stricter and needs only shape recognition.
Standard: AgDR-0267 (ordinary shapes only), AgDR-0104 (fail closed)
Reversible: yes. A later change can gate raw shapes instead.
```

```text
Decision D4: What proves that a review was posted at a commit?
Options: thread with a reviewed-commit line plus an iteration check | PR status bound to an iteration | reviewer vote only
Chosen: thread with a reviewed-commit line plus an iteration check
Why: Humans see the thread. The iteration check ties the SHA to a real push. A vote has no commit and can reset on a push.
Standard: AgDR-0112
Reversible: yes. The check is inside tracker_review_at_sha.
```

```text
Decision D5: How does the adapter complete a pull request?
Options: invoke PATCH with the approved head as last merge source commit | az repos pr update --status completed | auto-complete
Chosen: invoke PATCH with the approved head as last merge source commit
Why: The request names the approved head, so a later push makes the completion fail. Auto-complete merges after the gates ran.
Standard: AgDR-0336 head binding for gh
Reversible: yes.
```

```text
Decision D6: Which server data gives the CI status?
Options: policy evaluations | PR statuses | builds for the source commit
Chosen: policy evaluations
Why: They are the server's own merge requirements for the target branch. They mark a stale build as expired.
Standard: no project standard. The glab mapping in block-merge-on-red-ci.sh is the pattern.
Reversible: yes.
```

```text
Decision D7: How does the adapter normalize work-item state?
Options: OPEN or CLOSED from a closed-state set | raw state name | state category from the type definition
Chosen: OPEN or CLOSED from a closed-state set
Why: It matches the gh and glab values. It needs no extra call. A project can override the set for a custom process.
Standard: AgDR-0033 closed-state vocabulary
Reversible: yes.
```

## Integrations

### Contracts

- The public functions of `_lib-tracker.sh` keep their output shapes. See the tables in Future state.
- Each REST call through `az devops invoke` pins one API version. The adapter reads only named fields with `jq -e`.
- The high-level `az boards` and `az repos` commands return JSON with no version pin. The adapter reads only named fields and fails on a missing field.

### Authentication

- The operator signs in with one of the sources that the CLI supports: `az login` with Microsoft Entra ID, `az devops login` with a PAT, or `AZURE_DEVOPS_EXT_PAT`.
- `docs/multi-project.md` recommends the smallest PAT scope: Work Items read and write, and Code read and write. It recommends a short expiry.
- ApexYard stores no Azure credential in the registry, the config or a marker. The existing secrets check covers commits.

### Retries and idempotency

- Reads do not retry. A failed read fails closed. The operator runs the command again.
- Work-item creation does not retry. A retry could file the item twice. The operator checks the board first. See `.claude/rules/external-write-retry.md`.
- The merge request is safe to repeat. A completed PR refuses a second completion, and the head binding refuses a moved head.

### Failure modes

See "Fail-closed rules".

### Exit plan

The adapter is opt-in. To remove it, delete the `az` arms and the Azure shapes. Projects then move to `custom` or `none`. No data migration exists.

## NFRs and risks

### Threats

| Threat | Mitigation |
|---|---|
| Merge without gates through a raw Azure command | D3 blocks the ordinary shapes. Azure branch policies are the real control for exotic shapes (AgDR-0267). |
| Merge of a head that nobody reviewed | The review gate compares the marker with the iteration head. D5 binds the completion to the approved head. |
| Merge after the gates ran | Auto-complete is never set. The raw auto-complete shape blocks. |
| Policy bypass | The adapter never sets a bypass. The raw `--bypass-policy` shape blocks. |
| Wrong repository or project with a correct ID | Identity checks on every PR and work-item read |
| Ambient defaults point at another organization | Explicit `--org` and `--detect false` on every adapter call. The ambient guard covers raw commands. |
| Token leak into the transcript | `az` owns the token. No `--debug` or `--verbose`. No token in argv or environment set by ApexYard. |
| WIQL injection through a search value | Quote doubling, control-character refusal, date check |
| Shell injection through a title, body or name | Argv arrays only. No `eval` in the `az` arms. Request bodies come from `jq --arg`. |
| Self-review counts as independent review | Not claimed. Same limit as AgDR-0112. |

### Other requirements

- Performance: `az` starts a Python process for each call. Each call is likely slower than a `gh` call. Not measured. Slice 3 measures the wall time of a full Azure merge-gate run on a live organization. If the run uses more than half of the 75 s dispatcher limit, slice 3 adds an `az` branch to the AgDR-0256 prefetch.
- The ordinary-command cost stays within the 2 s target of AgDR-0267. Shape recognition is text-only and makes no call.
- Cost: no new CI runner. Tests use a stub `az` on Linux. No macOS runner.
- Observability: each failure prints one stderr line that names the cause. `az` error text passes through, as for `gh` (#1332).
- Privacy: the adapter sends only the data that the operation needs. It does not change the CLI telemetry setting.
- Usability cost: Azure merges need an exact-head Rex marker, because carry-over is not supported. The works gate blocks Azure merges for projects that set `works_check`.

### Known limits

- `validate-pr-create.sh` and `require-agdr-for-arch-pr.sh` do not check `az repos pr create`. GitLab has the same limit today. The commit-time AgDR gate and the merge-time architecture gate still apply. See Open question 3.
- The per-PR file list does not read the base config. The gates use the built-in path lists.

## Delivery slices

Each slice touches the trust chain. Each slice gets one ticket, one PR, a Rex review, a Security Auditor review and an owner approval. #2138 stays the parent ticket. This design PR carries the design and AgDR-0339 only. The orchestrator files one ticket for each slice after the design review.

1. **Slice 1: configuration and the Azure Boards issue axis.**
   - Add `apexyard_az`, the `azure_*` key reader with checks, and the ID rules.
   - Add the `az` arms of `tracker_view`, `tracker_state`, `tracker_create`, `tracker_list` and `tracker_label_ensure`.
   - Add `az` arms to the review and merge functions that return 1 until slice 3.
   - Add the create pattern, the `docs/multi-project.md` Azure section and the registry example.
   - Covers AC1, AC2, AC3, AC6 for the issue axis, AC7 and AC8 for the issue axis.
   - Depends on nothing.
2. **Slice 2: Azure Repos reads and the merge gates.**
   - Add the `az` resolvers in `_lib-extract-pr.sh` and `_forge_kind_for`.
   - Add the `az` branches in the five merge gates.
   - Add the raw Azure shapes, the dispatcher routes and the ambient guard rule.
   - Add `tracker_open_pr_heads` for `az`.
   - Covers AC5 for the gates, AC6 for reads and AC8 for reads.
   - Depends on slice 1.
   - Before merge, confirm the iteration, policy-evaluation and change-list fields on a live organization.
3. **Slice 3: Azure Repos writes and the governed merge.**
   - Add the `az` arms of `tracker_review_submit`, `tracker_review_at_sha` and `tracker_pr_merge`.
   - Add the `az` branch in `approve-merge.sh` and the skill text.
   - Update the reviewer instructions for Azure diffs and the reviewed SHA.
   - Add the container evolution entry and fix the drift items.
   - Covers AC4, AC5 for the merge, AC6 for writes and AC8 for writes.
   - Depends on slice 2.
   - Before merge, run one full governed merge on a live organization. Record the head binding, the policy refusal and the gate wall time in the PR.

AC9 holds with this design PR. AC10 holds for each slice PR: each new test fails on the slice's base commit and passes on its head.

Optional slice 4 exists only if the owner chooses it in Open question 3. It routes `az repos pr create` through `validate-pr-create.sh` and `require-agdr-for-arch-pr.sh`.

### Test strategy

- A stub `az` on `PATH` replays JSON fixtures and logs its argv. The fixtures follow the field names in the public API docs.
- Each test asserts the argv: `--org`, `--detect false`, `--only-show-errors`, `--output json`, and the project and repository values.
- Malformed and failed responses for each function: non-zero exit, empty stdout, text that is not JSON, an HTML error page, `null`, a missing field, a timeout, and a project or repository mismatch.
- Mixed-provider matrix: one registry with four projects (`gh` and `gh`, `az` and `az`, `az` and `gh`, `jira` and `az`). Each function must call only the CLI of its axis. A call to the wrong CLI fails the test.
- GitHub and GitLab regression: the existing suites run unchanged. They pin the `gh` and `glab` argv.
- Gate tests run the real gate scripts with the stub. Each fail-closed row has one case that must block.
- Static tests: no `eval` in an `az` arm, and no `--debug` or `--verbose` in any `az` call.
- Live checks on a sandbox organization run by hand in slices 2 and 3. CI has no Azure credential.

## Verification

Each automated check runs in the hook test suite with the stub `az` and no network. Each new test must fail on the base commit of its slice.

| Criterion | Slice | Check |
|---|---|---|
| AC1 | 1 | Key-reader tests: each missing or bad `azure_*` key returns 1 with a message that names the key. A global `azure_organization` in `project-config.json` has no effect. `docs-lint` passes on the new docs section. |
| AC2 | 1 | `test_tracker_az.sh`: view fixtures for Basic, Agile and Scrum states give `OPEN` or `CLOSED`. Tags split. The HTML body round-trips with an AgDR link intact. The URL has an encoded project. A wrong-project item returns 1. |
| AC3 | 1 | Create gives `{ref, url}`. Labels and milestone reach the argv. The private-reference check runs first. List gives the common array. The WIQL text has escaped quotes. A long result gives `TRUNCATED`. |
| AC4 | 3 | Review submit without a SHA posts nothing. The thread body holds the reviewed-commit line. `tracker_review_at_sha` returns 0, 1 and 2 for a match, no match and a failed read. A comment published before the iteration does not count. |
| AC5 | 2, 3 | Gate tests: a raw `az repos pr update --status completed` blocks. The wrapper for an `az` project runs all five gates. A stale marker, red policy, pending policy and design path each block. The merge request names the approved head and never sets a bypass or auto-complete. |
| AC6 | 1 to 3 | One blocking case for each row of "Fail-closed rules". No case falls through to `gh`. |
| AC7 | 1 to 3 | The existing tracker, forge and gate suites pass unchanged. A default config resolves `gh`. |
| AC8 | 1 to 3 | The mixed-provider matrix and the malformed-response cases above. |
| AC9 | Design PR | AgDR-0339 passes `review_validate_body agdr`. |
| AC10 | 1 to 3 | Each slice PR shows the new tests failing on its base commit and passing on its head. It shows the project commands below. |

Scenarios for the slice tickets:

- Given an `az` project with no `azure_project`, when an agent runs `tracker_view 12 <key>`, then the call returns 1 and names the missing key.
- Given an approved Rex marker at SHA A and a push of SHA B, when the operator runs `/approve-merge`, then the review gate blocks.
- Given a raw `az repos pr update --id 7 --status completed`, when the dispatcher reads it, then the review gate blocks and names `/approve-merge`.
- Given a project with Azure Boards issues and GitHub code, when `tracker_pr_merge` runs, then only `gh` receives the merge.

Project commands: `bash bin/run-hook-tests.sh`, `/bin/bash bin/run-hook-tests.sh` for bash 3.2, `shellcheck -S warning` on each changed script, and `node bin/docs-lint.mjs --strict`.

## Open questions

Owner: the human approver. Next owner after the answers: the Solution Architect through `/design-review`.

1. Confirm D1 to D7, or choose another option for any of them. The recommendation for each is in Key decisions.
2. Is there an Azure DevOps Services organization for live checks? Slices 2 and 3 need one project with one repository, one branch policy with a build, and a PAT. Without it, slice 3 cannot claim the head binding or the review-at-commit check. Recommendation: create a free sandbox organization before slice 2.
3. Should `az repos pr create` go through the PR-create checks? Recommendation: keep parity with GitLab now. The merge gates and the commit-time AgDR gate still apply. Add slice 4 only if you want the stricter path.
4. D3 makes raw Azure merges always block. Operators must use `/approve-merge`. This is stricter than GitHub, where a raw `gh pr merge` runs the gates. Confirm this is acceptable.
5. Azure merges need an exact-head Rex marker. A base merge or rebase after the review needs a new review. Confirm this is acceptable for the first release.
6. Confirm the kind name `az`. The alternative is `azdo`. The recommendation follows the `gh` and `glab` rule: the kind names the CLI.

Missing evidence: the Azure DevOps behaviors in this design come from the public documentation, not from a live organization. The dashed edges in the future-state diagrams mark the behaviors that a gate depends on. Slices 2 and 3 verify them.
