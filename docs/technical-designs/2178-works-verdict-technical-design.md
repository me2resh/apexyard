# Technical Approach: A works verdict: Salim checks the change in the running app at the PR head

- Ticket: me2resh/apexyard#2178
- Tier: Heavy
- Change types: New feature, New pattern, Public API or contract, New integration, New or retired vendor or dependency, Infrastructure or CI, Auth, permissions or secrets
- Author: Tech Lead (Hisham)
- Date: 2026-12-05
- Status: Decisions resolved on 5 Dec 2026. The owner approved the AC8 departure on 6 Dec 2026. Awaits Solution Architect review.

This design proposes an opt-in works verdict. Salim starts the app from the PR head SHA, walks the PR scenarios, sweeps new controls, and posts a SHA-stamped verdict. A new merge-gate hook reads that verdict only for a project that turns the setting on. The default stays off, so no current gate changes.

The owner resolved all 13 decisions on 5 Dec 2026. The owner approved one departure from AC8 on 6 Dec 2026. [AgDR-0335](../agdr/AgDR-0335-works-verdict.md) records them. Next action: the Solution Architect reviews this design with `/design-review`. No code starts before that review.

## Context

Rex reads the diff. A diff can look correct while the feature fails at runtime. Salim's pre-merge QA (`/code-review` step 8) tests criteria at the PR head, but it is an offer. It has no standard way to start the app, it does not look for dead controls, and no merge check reads it.

Acceptance criteria from the ticket. The [Verification](#verification) section uses the labels AC1 to AC10.

| Label | Acceptance criterion |
|---|---|
| AC1 | A project can declare a run config (kind, start command, ready check, seed step). Salim starts the app from the PR head SHA with it. |
| AC2 | `kind: web` runs in a browser. `kind: desktop-webview` runs through the shell's WebDriver bridge on Linux. |
| AC3 | `kind: native` gives `INCOMPLETE: native UI not supported yet` and never requires the check. |
| AC4 | Salim walks each scenario from the PR body and reports a result per scenario with evidence. |
| AC5 | Salim operates each new or changed control on touched pages and reports a control that has no effect. |
| AC6 | The verdict is `WORKS`, `FAIL` or `INCOMPLETE`, stamped with the full head SHA. |
| AC7 | With the per-project setting on, the merge gate requires `WORKS` at the current head SHA. A new commit resets it. |
| AC8 | With the setting off (the default), no gate behaviour changes. |
| AC9 | Rex's verdict and marker do not change. |
| AC10 | Tests cover the gate with the setting on and off, the SHA reset, and the stamp parsing. |

Constraints:

- The new check changes the merge gate when a project turns it on. The rail 1 trust-chain rule in `.claude/rules/right-size-ceremony.md` makes this change Heavy.
- AgDR-0267 freezes gate hardening and treats shell-text gates as guardrails. This design adds one opt-in gate. It changes no current gate.
- AgDR-0104 requires a control to fail closed when it cannot evaluate its precondition. This rule applies only when the setting is on.
- The tracker shows the blocker me2resh/apexyard#2177 as closed. Its PR me2resh/apexyard#2180 merged on 2026-12-01 and added the `## Scenarios` format.
- Out of scope from the ticket: visual review, load testing, native mobile apps, native desktop UI, and desktop web view apps on macOS.

Related open tickets. Search scope: me2resh/apexyard, open issues, at most 8 results for each term. Terms: "works verdict", "pre-merge QA", "run config", "webdriver", "Salim", "dead control", "browser evidence", "playwright", "QA in:title", "merge gate in:title", "container in:title". Each search returned a result list. No search failed.

| Ticket | Relationship |
|---|---|
| me2resh/apexyard#1896 | CLI epic. `apexyard why <pr>` can name a missing works verdict after this change. No code dependency. |
| me2resh/apexyard#2141 | Matched the term "run config". It protects harness adapter wiring. No dependency. |

Source ledger:

| Source | Section | Status |
|---|---|---|
| me2resh/apexyard#2178 | Scope, Scenarios, Acceptance criteria, Out of scope | Read |
| `.claude/agents/qa-engineer.md` | Pre-merge and post-merge QA, Scenarios as test cases, Browser evidence | Read |
| `roles/engineering/qa-engineer.md` | Pre-merge QA and reuse | Read |
| `.claude/skills/code-review/SKILL.md` | Step 8, "Offer pre-merge QA after APPROVED" | Read |
| `.claude/project-config.defaults.json` | `qa.pre_merge_offer`, `merge`, `review_identity` | Read |
| `.claude/hooks/block-unreviewed-merge.sh` | Whole file | Read |
| `.claude/hooks/_lib-review-markers.sh` | `review_marker_path`, function list | Read |
| `.claude/hooks/_lib-tracker.sh` | `_tracker_project_value`, `tracker_review_at_sha`, `_tracker_review_gh` | Read |
| `.claude/hooks/require-orbit-slice-for-ticket.sh` | Per-project flag resolution | Read |
| `.claude/hooks/require-architecture-review.sh` | Header | Read |
| `.claude/hooks/dispatch-bash.sh` | `APEXYARD_DISPATCH_GATE` merge lines | Read |
| `.claude/hooks/_lib-read-config.sh` | Header, config root resolution | Read |
| `bin/apexyard-pr-status` | QA evidence block, `run_gate` | Read |
| `apexyard.projects.yaml.example` | Field list, `tracker`, `orbit` | Read |
| `docs/multi-project.md` | Step 5, "Create the registry" | Read |
| `docs/project-config.md` | Build isolation note | Read |
| `docs/architecture/apexyard-container.md` | Container view, change log | Read |
| `docs/agdr/AgDR-0104-trust-chain-controls-vs-backstops.md` | Decision | Read |
| `docs/agdr/AgDR-0112-verify-posted-review-at-head.md` | Decision | Read |
| `docs/agdr/AgDR-0201-sha-bound-pre-merge-qa-reuse.md` | Whole file | Read |
| `docs/agdr/AgDR-0235-reviewer-github-app.md` | Decision | Read |
| `docs/agdr/AgDR-0267-shell-text-gates-are-guardrails.md` | Decision, threat model | Read |
| `docs/agdr/AgDR-0327-scenarios-in-tickets-and-reviews.md` | Stamp note | Read by grep |
| `docs/agdr/AgDR-0330-rebase-carry-over-and-change-fingerprint.md` | Decision | Read |
| `.claude/rules/workflow-gates.md` | Gate table | Read |
| `.claude/rules/right-size-ceremony.md` | Two safety rails | Read |
| `.claude/rules/writing-standard.md` | Whole file | Read |
| Architecture vision from `/tech-vision` | Whole file | Not checked: the framework repo has no vision file |
| Adopter handbooks | All | Not checked: a sub-agent run has no adopter handbook folder in this worktree |
| Stack register | All | Not checked: the framework repo has no stack register |
| `/agdr search` | All terms | Not checked: a sub-agent cannot run the skill. I searched `docs/agdr/` by file name and text instead. |

## Current state

Base revision: `ddc94b6f` (upstream dev).

Container view. Salim runs only on an offer. The merge gate never reads the QA stamp.

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph ops[Ops root]
    REG[("apexyard.projects.yaml")]
    CFG[("project config: qa.pre_merge_offer")]
    CR["code-review skill, step 8"]
    DISP["dispatch-bash.sh"]
    BUM["block-unreviewed-merge.sh"]
    MK[("Rex and CEO markers")]
    PRS["bin/apexyard-pr-status"]
  end
  subgraph agent[QA agent]
    SAL["Salim with Playwright MCP"]
  end
  subgraph runtime[App runtime]
    APP["Scratch checkout or test deployment"]
  end
  subgraph forge[Forge]
    HEAD[("PR head SHA")]
    CMT[("PR comments and reviews")]
  end
  CR -->|reads| CFG
  CR -->|spawns on yes or always| SAL
  SAL -.->|not verified: no standard start| APP
  CR -->|posts QA comment with PASS stamp| CMT
  DISP --> BUM
  BUM -->|reads| MK
  BUM -->|reads| HEAD
  PRS -->|reads QA stamp, advisory| CMT
  PRS -->|runs| BUM
  REG -.->|not read by QA or the merge gate| CR
```

Sources: `.claude/skills/code-review/SKILL.md` step 8, `.claude/agents/qa-engineer.md`, `.claude/hooks/block-unreviewed-merge.sh`, `.claude/hooks/dispatch-bash.sh`, `bin/apexyard-pr-status` QA evidence block, at `ddc94b6f`.

Interaction view.

```mermaid
flowchart TB
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph flow[Pre-merge QA and merge today]
    S1["1 Rex posts APPROVED"] --> S2["2 Step 8 reads qa.pre_merge_offer"]
    S2 --> S3{"3 ask, always or never"}
    S3 -->|no or never| S7
    S3 -->|yes or always| S4["4 Salim tests criteria and scenarios at the head SHA"]
    S4 --> S5["5 Orchestrator posts the comment with the pre-merge QA stamp"]
    S5 --> S6["6 FAIL or INCOMPLETE stops the handoff, no mechanical gate"]
    S6 --> S7["7 Human runs approve-merge"]
    S7 --> S8["8 Merge gate checks Rex and CEO markers against the forge head"]
  end
```

Sources: the same files at `ddc94b6f`.

Drift from committed diagrams: `docs/architecture/apexyard-container.md` shows the hooks, skills and agents containers. It does not show the QA stamp flow, so it has no drift for this change. The desktop-webview runtime has no current equivalent.

## Future state

Container view. New and changed parts carry the `new` and `changed` classes.

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph ops[Ops root]
    REG[("apexyard.projects.yaml with works_check")]:::changed
    CR["code-review skill, step 8"]:::changed
    WC["works-check skill"]:::new
    RUN["bin/apexyard-works-run"]:::new
    WD["bin/apexyard-wd"]:::new
    DISP["dispatch-bash.sh"]:::changed
    BUM["block-unreviewed-merge.sh"]
    RWV["require-works-verdict.sh"]:::new
    LIB["_lib-works-verdict.sh"]:::new
    PRS["bin/apexyard-pr-status"]:::changed
  end
  subgraph agent[QA agent]
    SAL["Salim"]:::changed
  end
  subgraph runtime[App runtime at the head SHA]
    WT["Detached worktree at the head SHA"]:::new
    WEB["Web app on 127.0.0.1"]:::new
    CTR["Linux container with WebDriver bridge"]:::new
  end
  subgraph forge[Forge]
    HEAD[("PR head SHA")]
    CMT[("PR comments and reviews with works stamp")]:::changed
  end
  CR -->|calls| WC
  WC -->|reads run config| REG
  WC -->|resolves| HEAD
  WC -->|starts and stops| RUN
  RUN --> WT
  RUN -->|kind web| WEB
  RUN -->|kind desktop-webview| CTR
  WC -->|spawns| SAL
  SAL -->|Playwright MCP| WEB
  SAL -->|Bash| WD
  WD -->|W3C WebDriver HTTP| CTR
  WC -->|posts verdict comment| CMT
  DISP --> BUM
  DISP --> RWV
  RWV --> LIB
  LIB -->|reads required flag and kind| REG
  LIB -->|reads| HEAD
  LIB -->|reads stamps| CMT
  PRS -->|runs| RWV
```

Sources: proposed decisions D1 to D9 in this design. `block-unreviewed-merge.sh` keeps its `ddc94b6f` content.

Interaction view.

```mermaid
flowchart TB
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph check[Works check]
    W1["1 Rex posts APPROVED"] --> W2["2 Step 8 calls the works-check skill"]:::changed
    W2 --> W3["3 Read the registry works_check entry for the repo"]:::new
    W3 --> W4{"4 kind"}:::new
    W4 -->|none or native| W5["5 Post INCOMPLETE with the reason"]:::new
    W4 -->|web or desktop-webview| W6["6 Resolve the head SHA from the forge"]:::new
    W6 --> W7["7 Launcher makes a detached worktree, runs seed, start and ready"]:::new
    W7 --> W8["8 Salim walks each scenario and sweeps new controls"]:::changed
    W8 --> W9["9 Launcher stops the app and removes the worktree"]:::new
    W9 --> W10["10 Post the QA comment with the works stamp"]:::changed
  end
  subgraph merge[Merge]
    M1["11 Human runs approve-merge"] --> M2["12 Dispatcher runs every merge gate"]:::changed
    M2 --> M3["13 require-works-verdict.sh decides"]:::new
  end
  W5 --> M1
  W10 --> M1
```

Sources: proposed decisions D1, D2, D4, D8 and D9.

Gate process view.

```mermaid
flowchart TB
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph gate[require-works-verdict.sh]
    G1{"Merge command?"}:::new
    G1 -->|no| OK0["Exit 0"]:::new
    G1 -->|yes| G2{"Registry text has works_check?"}:::new
    G2 -->|no| OK1["Exit 0, no forge call"]:::new
    G2 -->|yes| G2a{"Explicit merge repo or cd target origin?"}:::new
    G2a -->|no| B5["Block: ask for --repo"]:::new
    G2a -->|yes| G2b{"Text scan: slug absent, or in a supported entry with no works_check?"}:::new
    G2b -->|yes| OK1
    G2b -->|no or shape not supported| G3{"Own block parses, required true?"}:::new
    G3 -->|parse error| B0["Block: works_check unreadable"]:::new
    G3 -->|not true| OK2["Exit 0, no forge call"]:::new
    G3 -->|true| G4{"kind"}:::new
    G4 -->|native| OK3["Exit 0 with NOTE"]:::new
    G4 -->|missing or unknown| B1["Block: works_check incomplete"]:::new
    G4 -->|web or desktop-webview| G5{"Forge is GitHub?"}:::new
    G5 -->|no| B2["Block: no stamp lookup on this forge"]:::new
    G5 -->|yes| G6{"Head SHA and stamps read?"}:::new
    G6 -->|no| B3["Block: fail closed"]:::new
    G6 -->|yes| G7{"Latest trusted, unedited stamp at the head is WORKS?"}:::new
    G7 -->|yes| OK4["Exit 0 with EVIDENCE line"]:::new
    G7 -->|no| B4["Block: names the missing works verdict"]:::new
  end
```

Sources: proposed decisions D3, D5, D6 and D7. Fail-closed rules from AgDR-0104.

Deployment view for `kind: desktop-webview`.

```mermaid
flowchart LR
  classDef new fill:#d8f5df,stroke:#247a39
  classDef changed fill:#fff0c2,stroke:#936b00
  subgraph host[Operator machine]
    SAL["Salim, Bash tool"]:::changed
    WD["bin/apexyard-wd, curl client"]:::new
    RUN["bin/apexyard-works-run"]:::new
    SRC[("Detached worktree at the head SHA")]:::new
  end
  subgraph vm[Linux container runtime]
    subgraph ctr[Works container]
      XV["Xvfb display"]:::new
      DRV["Shell WebDriver server on port 4444"]:::new
      ENG["Engine driver, for example WebKitWebDriver"]:::new
      APP["App binary built from the head SHA"]:::new
    end
  end
  RUN -->|docker build and run| ctr
  SRC -->|copied into the build context| ctr
  SAL --> WD
  WD -->|HTTP on 127.0.0.1:4444| DRV
  DRV --> ENG
  ENG -->|launches and drives| APP
  APP --> XV
```

Sources: proposed decision D4. The shell names are examples. A Tauri app uses `tauri-driver` in front of `WebKitWebDriver` on Linux. The design does not verify a specific shell version.

## Delta

| Component | Today | After | Why |
|---|---|---|---|
| `apexyard.projects.yaml` entry | No run config | Optional `works_check` block | Per-project run config and opt-in flag (D1) |
| `/code-review` step 8 | Offers QA per `qa.pre_merge_offer` | Calls `/works-check` when the project has a run config | One entry point (D9) |
| `/works-check` skill | Absent | Resolves the head, runs the launcher, spawns Salim, posts the verdict | A rerun path the gate message can name (D9) |
| `bin/apexyard-works-run` | Absent | Starts and stops the app at a SHA with a scrubbed environment | Standard start from the head SHA (AC1) |
| `bin/apexyard-wd` | Absent | Fixed-verb W3C WebDriver client over curl | Drives a desktop web view on Linux (D4) |
| Salim | Tests criteria and scenarios | Also sweeps new controls and writes the works stamp in its report | AC4, AC5, AC6 |
| Pre-merge QA comment | One `apexyard-pre-merge-qa` stamp | Adds one `apexyard-works` stamp line | Gate input, old parsers unchanged (D2) |
| `require-works-verdict.sh` | Absent | Opt-in CONTROL hook on every merge shape | AC7 and AC8 (D5) |
| `_lib-works-verdict.sh` | Absent | Registry read and stamp parse, shared by the hook and `apexyard-pr-status` | One parser (D5) |
| `dispatch-bash.sh` | Five merge-gate lines for each gate | Five more lines for the new hook | Wiring (D5) |
| `review_identity` config | `app_id`, `installation_id` | Adds the optional `app_slug` | The gate needs the app login (D3) |
| `bin/apexyard-pr-status` | QA row, advisory | Adds a works row from the new gate | Shows the verdict at the head |
| `block-unreviewed-merge.sh`, `_lib-review-markers.sh`, Rex | Rex and CEO markers | No change | AC9 |

## Vision fit

Not checked. The framework repo has no architecture vision from `/tech-vision`.

The change holds to three records:

- AgDR-0267: the change adds one opt-in gate and changes no current gate.
- AgDR-0104: the new hook fails closed when the setting is on and it cannot read its inputs.
- AgDR-0201: the verdict lives on the forge, bound to the head SHA, from a trusted author.

## Key decisions

The owner resolved each decision below on 5 Dec 2026. Each choice is the option that this design recommended. The Solution Architect review of PR #2231 added rules that complete these decisions. Those rules do not change a choice. [AgDR-0335](../agdr/AgDR-0335-works-verdict.md) records the decisions, marks the review additions, and lists five departures from earlier records and the ticket.

### D1: Run config shape and location

```text
Decision: Where does a project declare its run config, and what shape does it have?
Options: A registry works_check block | B a file in the managed repo, read at the head | C required flag in the registry, commands in a repo file
Chosen: A, a works_check block in the registry entry. Owner decision, 5 Dec 2026.
Why: A keeps the gate inputs out of the PR under test. The commands call repo scripts, so they still follow the code at the head.
Standard: apexyard.projects.yaml.example "tracker" and "orbit" per-project blocks
Reversible: yes. A later repo file can add to the registry block.
```

Option B lets a PR delete its own run config. The gate would then see "no run config" and not require the check. Option C closes that gap but adds a second file format.

Shape for option A:

```yaml
projects:
  - name: example-app
    repo: your-org/example-app
    works_check:
      required: false          # true makes WORKS at the head a merge condition
      kind: web                # web | desktop-webview | native
      seed: "npm run seed:qa"  # runs before start, from the worktree root
      start: "npm run start:qa"
      ready: "http://127.0.0.1:3000/health"
      env: [QA_DATABASE_URL]   # names only, values come from the operator shell
      ready_timeout_seconds: 180   # limit for the ready check
      run_timeout_seconds: 1800    # limit for the whole works run
      container:               # desktop-webview, and web from slice 4
        dockerfile: ci/works.Dockerfile
        webdriver_port: 4444   # desktop-webview
        app_port: 3000         # web container mode, slice 4
```

Rules for the shape:

- No `works_check` block means no run config. Salim reports `INCOMPLETE: no run config`, and the gate does not apply.
- `required` defaults to `false`. Accept `true`, `yes` and `on` as true, like the ORBIT flag.
- `kind: native` never requires the check, even with `required: true`.
- `required: true` with a missing or unknown `kind` blocks the merge with a configuration message. The operator asked for the check, so the gate does not guess (AgDR-0104).
- For `desktop-webview`, `ready` is the WebDriver status URL, for example `http://127.0.0.1:4444/status`.
- The block holds no secret values. `env` lists variable names only.
- `ready_timeout_seconds` limits the ready check. The default is 180.
- `run_timeout_seconds` limits the whole works run: build, seed, start, the scenario walk, the sweep and the stop. The default is 1800. When the limit ends the run, the launcher stops the app, the container and the worktree. Salim posts `INCOMPLETE` with the reason `run-timeout`.

### D2: Where the verdict lives and how it binds to the head SHA

```text
Decision: Where does the works verdict live?
Options: A a second stamp line in Salim's pre-merge QA comment | B a new field or status in the existing apexyard-pre-merge-qa stamp | C a local session marker file
Chosen: A, a SHA-stamped apexyard-works line in Salim's QA comment. Owner decision, 5 Dec 2026.
Why: A forge record lasts across sessions and the approver can see it. The existing stamp and its parsers do not change.
Standard: AgDR-0201 Decision, AgDR-0327 stamp note, code-review SKILL.md step 8
Reversible: yes. A stamp line is plain text.
```

Proposed stamp, one line in the `## Pre-merge QA (Salim)` comment:

```text
<!-- apexyard-works: sha=<40 lowercase hex> status=WORKS kind=web -->
<!-- apexyard-works: sha=<40 lowercase hex> status=INCOMPLETE kind=native reason=native-ui-not-supported -->
```

Parse rule:

- The body's first line is `## Pre-merge QA (Salim)`. A stamp in any other body does not count. A Rex review that quotes Salim's stamp therefore does not count.
- The stamp starts at the start of a line: `^<!-- apexyard-works:` followed by one space.
- The stamp has `sha=[0-9a-f]{40}`, then `status=(WORKS|FAIL|INCOMPLETE)`, then optional `kind=` and `reason=` tokens, then one space and `-->` at the end of the line. Any other shape does not count.
- A body has at most one works stamp. A body with two or more works stamps counts as no stamp.
- The gate uses `sha` and `status` only.
- "Latest" uses the time the forge records when the item first appears: `createdAt` for a PR comment and `submittedAt` for a PR review. The gate compares comments and reviews on that one time scale.

Verdict rules, decided on 5 Dec 2026 (Q10 to Q12):

- `WORKS`: every scenario passes and the sweep finds no control without an effect.
- `FAIL`: a scenario step or a control fails on the first attempt and on one retry. Each failure states the step, the expected result and the actual result.
- `INCOMPLETE`: the check could not finish. The `reason` token names the cause, for example `no-run-config`, `native-ui-not-supported`, `no-scenarios` or `app-not-ready`.
- A step that passes on the retry counts as a pass. The report names that step as flaky.
- A PR body with `none (no behaviour change)` gets a smoke run: start, ready check and a sweep of touched pages. A pass gives `WORKS` with the note "smoke only".

Deviation: the ticket says "the existing pre-merge QA stamp records the head SHA and the status". Option A puts the works status in the same comment, on its own line. Option B would break the `apexyard-pr-status` regex, which ends at `status=(PASS|FAIL|INCOMPLETE) -->`. AgDR-0335 records this deviation.

Option C puts the verdict in a file that any agent can write with no forge trace. AgDR-0112 shows that a local marker is the weaker record.

### D3: Which stamp authors the gate trusts

```text
Decision: Which stamp authors does the gate accept?
Options: A OWNER, MEMBER or COLLABORATOR, or the Rex account, and only the reviewer app login when review_identity.kind is github_app | B any author | C only the reviewer GitHub App, always
Chosen: A, OWNER, MEMBER or COLLABORATOR or the Rex account, and the app login only on an app setup. Owner decision, 5 Dec 2026.
Why: A matches the QA reuse rule. It gives a separate identity when the adopter has the app.
Standard: AgDR-0201 Decision, AgDR-0235 Decision, AgDR-0104 point 2
Reversible: yes
```

Edited stamps. A user with write access can edit another user's comment on a PR. The author and `authorAssociation` stay the same after the edit. On an app setup, a build agent on the operator account could change the app's `status=FAIL` to `status=WORKS`. So the gate rejects a stamp whose comment or review has a non-null `lastEditedAt`. GitHub GraphQL gives `lastEditedAt` and `editor` on `IssueComment` and on `PullRequestReview`. Salim's flow posts each verdict once and never edits it. A correction is a new comment. The rule applies in every mode, and it rejects an edit by the app itself too.

`_tracker_review_gh` posts a `comment` verdict with the app token when `review_identity.kind` is `github_app`. So Salim's comment carries the app login on that setup. The `fallback: comment` path posts with the operator login, and option A rejects that stamp on an app setup. Option C forces every adopter to install an app before the check can pass.

App login. `review_identity` stores `app_id` and `installation_id`, not a login. Slice 2 adds one optional key, `review_identity.app_slug`, for the app's login. GraphQL gives a `Bot` author login without the `[bot]` suffix that REST shows. The gate removes a trailing `[bot]` from the configured value. It then compares that value with `author.login` of a node whose `author.__typename` is `Bot`. An app setup with an empty `app_slug` blocks with a configuration message (AgDR-0104).

### D4: The desktop-webview WebDriver bridge on Linux

```text
Decision: How does Salim drive a desktop web view app on Linux?
Options: A local Linux container plus a fixed-verb curl WebDriver client | B a CI job on a Linux runner that runs Salim headless | C the same container plus a third-party WebDriver MCP server
Chosen: A, a local Linux container and the fixed-command WebDriver client. Owner decision, 5 Dec 2026.
Why: A adds no framework dependency except Docker. Salim already has Bash. W3C WebDriver is HTTP with JSON bodies.
Standard: no project standard
Reversible: yes. The container stays if a later change picks C.
```

How option A works:

1. The launcher builds an image from the project's `container.dockerfile` with the worktree as the build context.
2. The container runs Xvfb, the shell's WebDriver server, and the engine driver. For Tauri on Linux, that is `tauri-driver` in front of `WebKitWebDriver`.
3. The launcher publishes the WebDriver port on `127.0.0.1` only.
4. The launcher polls the `ready` URL until `value.ready` is true or the timeout ends.
5. Salim calls `bin/apexyard-wd` verbs: `session`, `find`, `click`, `type`, `text`, `source`, `screenshot`, `watch-requests`, `requests` and `end`.
6. The launcher stops and removes the container when the run ends or fails.

The client has no free-form script verb. `watch-requests` injects one fixed framework script that records `fetch` and `XMLHttpRequest` calls. This keeps the same limit as the Playwright `browser_run_code` deny in `qa-engineer.md`. A native IPC call can bypass `fetch`. For that case, Salim uses a saved value after a reload or a visible change as the effect evidence.

On macOS, Docker runs the container in a Linux virtual machine. This matches the ticket, which limits the check to Linux. Option B needs Claude credentials in CI and an agent run for each PR. Option C adds a vendor that needs a vendor review.

### D5: How the gate reads the verdict

```text
Decision: Where does the merge gate check the works verdict?
Options: A a new CONTROL hook require-works-verdict.sh on every merge shape | B a new section in block-unreviewed-merge.sh | C a check in approve-merge only
Chosen: A, a new opt-in require-works-verdict.sh hook. The Rex gate does not change. Owner decision, 5 Dec 2026.
Why: A leaves the Rex gate file unchanged. The hook exits before any forge call when the setting is off.
Standard: AgDR-0104 control labelling, AgDR-0169 dispatcher fail closed, require-architecture-review.sh pattern
Reversible: yes. Remove five dispatcher lines.
```

Hook steps. Steps 1 to 3 are the off path. They load no library except `_lib-extract-pr.sh`, `_lib-portfolio-paths.sh` and `_lib-pr-repo.sh`, and they make no forge call.

1. Exit 0 when the command is not a merge command. Use `is_merge_command` from `_lib-extract-pr.sh`. `block-unreviewed-merge.sh` already requires this library, so a fault in it blocks every merge on dev today.
2. Resolve the registry path with `portfolio_registry`. Exit 0 when the file is absent, or when a fixed-string search finds no `works_check:` token in it.
3. Get the merge repo from an explicit form only (see "Merge repo" below). Block and ask for `--repo` when no explicit form names a repo. Then scan the registry text for the merge repo's own entry:
   - Normalise the merge repo value and each registry `repo:` and `repos:` value with the rule in "Merge repo".
   - Read each registry value as a YAML value, without its quotes or trailing comment.
   - Exit 0 when the lowercased registry text does not contain the normalised merge repo.
   - Exit 0 when each line that contains it is a supported `repo:` value or `repos:` item whose normalised value differs from the merge repo. An example is `acme/web-admin` for the merge repo `acme/web`.
   - Exit 0 when the scan places the merge repo in a supported entry that has no `works_check:` key.
   - In every other case, go to step 4.
   - Supported shapes: a block-style `- name:` entry with a `repo:` value or a block-style `repos:` list, and `works_check:` as a block key of that entry.
   - A flow-style list such as `repos: [a/b, c/d]`, an inline map, or unusual indentation goes to step 4. A malformed entry for another project does not stop the scan.
4. Load `_lib-works-verdict.sh` and parse the merge repo's own `works_check` block. A parse error blocks, because this repo's own entry names the setting.
5. Exit 0 when `required` is not true. Exit 0 with a NOTE when `kind` is `native`. A missing or unknown `kind` blocks.
6. Block when the forge is not GitHub (D7).
7. Read the head SHA with `resolve_pr_head`. It reads the dispatcher's prefetch snapshot first (AgDR-0256). A snapshot miss makes one forge call. A failure blocks.
8. Read the PR's last 100 comments and last 100 reviews in one GraphQL call through `apexyard_gh`. Read `pageInfo.hasPreviousPage` for each list.
9. Keep only stamps that pass the D2 parse rule and carry the head SHA. Drop a stamp from an untrusted author (D3). Drop a stamp with a non-null `lastEditedAt` (D3). A list with `hasPreviousPage` true has a cut-off time. For each list, the cut-off time is the `createdAt` of its oldest item read. Drop each stamp older than a cut-off time. Take the latest by `createdAt` or `submittedAt`.
10. Exit 0 with an EVIDENCE line when that stamp says `WORKS`. The line names the author and the comment URL.
11. Otherwise block. Name the missing works verdict at the head and the latest status found.

Wiring. The dispatcher runs the hook as the fifth `run_merge_gate_hook` call in `run_merge_gates`, after `require-architecture-review.sh` and before `recheck_pr_head`. The five `APEXYARD_DISPATCH_GATE` comment lines name the same merge shapes as the other merge gates.

Merge repo. The hook takes the merge repo only from these explicit forms, in this order:

1. `extract_explicit_repo_from_command`: the `--repo` or `-R` flag, the API path, or the `tracker_pr_merge` repo argument.
2. The origin of a leading `cd` target, through `pr_cmd_cd_target` and `git_origin_repo` from `_lib-pr-repo.sh`. The other merge gates use the same form for `cd <project> && gh pr merge <N>` (me2resh/apexyard#687).

The hook never calls `resolve_merge_repo` for this value. Its last fallback runs `gh pr view` on the current branch of the working directory. That fallback is a forge call, and it can name the ops fork, another project or a contributor fork. A wrong repo would make step 3 exit 0 for a required project.

Normalisation rule. The flag value is raw text, and `gh` accepts several spellings of one repo. GitHub slugs also ignore case. The hook normalises a value in these steps:

1. Remove a scheme such as `https://` or `ssh://`, and a `git@<host>:` prefix.
2. Remove a host segment such as `github.com/`, so that only `owner/name` stays.
3. Remove a trailing `.git` and a trailing `/`.
4. Change all letters to lowercase.

With this rule, `-R github.com/acme/web` and `--repo Acme/Web` both match a registry entry `acme/web`.

The `cd` form. `gh` does not always merge into the `origin` repo. It prefers an `upstream` remote, and `gh repo set-default` can select another remote. So the hook accepts the origin slug only when `origin` is the only remote of the clone. It blocks and asks for `--repo` in these cases:

- The clone has an `upstream` remote, or any remote other than `origin`.
- A `remote.<name>.gh-resolved` git config key names a remote other than `origin`.
- The `cd` target is not a git work tree.
- The merge argument is a PR URL, or the command sets `GH_REPO`. These forms need `--repo`.

These checks read local git config only (`git -C <dir> remote` and `git -C <dir> config --get-regexp`). Steps 1 to 3 still make no forge call.

When no explicit form names a repo, the hook blocks and asks for `--repo`. This block applies only when the registry text has a `works_check:` token, because step 2 exits 0 first otherwise. The same block applies when `_lib-pr-repo.sh` cannot load and the command has only a `cd` target. Later steps use the same repo value for every forge call.

Block message by slice. In slice 2, no tool posts a works stamp yet. The slice 2 message says that no works verdict exists at the head. It does not name `/works-check`. Slice 3 adds "Run `/works-check <pr>`" to the message. The slice 2 registry docs state that `required: true` has no supported use until slice 3 ships.

AC8. A merge with an explicit repo, whose own entry has no `works_check` key, gets exit 0, no output and no forge call. This holds when another entry sets `works_check`, and when another entry has a syntax fault. A registry with no `works_check:` token changes nothing for any merge command.

This design has two new blocks on the off path. Each is a departure from AC8. AgDR-0335 decision 5 records both, and the owner approved them on 6 Dec 2026:

- A merge command with no explicit repo blocks while any registry entry has a `works_check:` token. This applies even when the merge targets a project with no setting. On dev at `ddc94b6f`, that merge passes. `/approve-merge` always passes `--repo`, so this block applies only to a merge command typed without one.
- A broken install where `_lib-portfolio-paths.sh` cannot load blocks. The leak hooks and `require-orbit-slice-for-ticket.sh` load the same library.

### D6: How a new commit resets the verdict

```text
Decision: Does a works verdict carry over to a new head?
Options: A exact head SHA only | B carry over when rex_approval_carries_over returns true | C carry over for a base merge only
Chosen: A, exact head SHA only, with no carry-over. Owner decision, 5 Dec 2026.
Why: Runtime behaviour depends on the whole tree. A base update can break a feature without a change to the PR's files.
Standard: me2resh/apexyard#2178 scope item 5. AgDR-0330 Decision, deviation recorded in AgDR-0335.
Reversible: yes. Add the carry-over call later.
```

With option A, a branch update needs a new works run before merge. Option B reuses the AgDR-0330 rule that the QA PASS reuse already follows. It saves a run, but a stale verdict can then pass a broken base.

### D7: A forge with no stamp lookup

```text
Decision: What does the gate do when the setting is on and the forge is not GitHub?
Options: A block with a message | B skip with a WARN line | C build a GitLab notes lookup now
Chosen: A, block with a message. Owner decision, 5 Dec 2026.
Why: The setting is a per-project opt-in. A silent no-op makes the operator trust a check that never ran.
Standard: AgDR-0104 Decision. AgDR-0112 chose B for a global flag, deviation recorded in AgDR-0335.
Reversible: yes
```

### D8: Isolation for untrusted PR code

```text
Decision: Where does the launcher run a kind web app?
Options: A host run in a detached worktree with a scrubbed environment, and a container for a fork head or an untrusted author | B a container for every run | C host run for every PR
Chosen: A, a clean host environment, and a container for a fork head or an untrusted author. Owner decision, 5 Dec 2026.
Why: Build agents already run trusted PR code on the host for tests. A fork PR is the outside-actor case.
Standard: AgDR-0267 threat model, .claude/rules/isolated-builds.md
Reversible: yes. B is a stricter setting of the same launcher.
```

A fork head is a PR whose head repository differs from the base repository. An untrusted author is a PR author outside OWNER, MEMBER and COLLABORATOR. For such a PR, the launcher refuses a host run.

The launcher reads the head repository and the author association from the forge. When it cannot read either value, it treats the head as untrusted (AgDR-0104). It never runs fork code on the host because of a failed lookup.

Limit until slice 4. Slice 3 has no container mode for `kind: web`. Until slice 4 ships it, a fork or outside-author PR on a web project gets `INCOMPLETE` with the reason `untrusted-needs-container`. With `required: true`, the gate then blocks that PR. Slice 4 adds the web container mode next to the `desktop-webview` container. A `desktop-webview` app always runs in the container, so the limit does not apply to it.

### D9: Entry point

```text
Decision: How does a works check start?
Options: A a works-check skill that code-review step 8 calls | B only inside code-review step 8 | C an operator command only
Chosen: A, a new works-check skill that code-review step 8 calls. Owner decision, 5 Dec 2026.
Why: A gives the gate a remedy that does not rerun Rex. Step 8 stays the normal path.
Standard: code-review SKILL.md step 8
Reversible: yes
```

With option A, step 8 runs the works check without a question when `required` is true. Otherwise step 8 follows `qa.pre_merge_offer`. The works check runs only after Rex approves at the same head.

## Integrations

Contracts:

- W3C WebDriver HTTP endpoints on the container port: `/status`, `/session`, element, action, screenshot and execute calls.
- GitHub GraphQL: one query on `repository.pullRequest` for `comments(last: 100)` and `reviews(last: 100)`. Each node gives `body`, `author.login`, `author.__typename`, `authorAssociation`, `createdAt`, `lastEditedAt` and `url`. A review node also gives `submittedAt`. Each list also gives `pageInfo.hasPreviousPage`. A stamp outside the last 100 items does not count. When `hasPreviousPage` is true for a list, a stamp older than the `createdAt` of the oldest item read from that list does not count either. The gate then blocks, and a new works run is necessary.
- The stamp line in D2.

Authentication:

- The gate uses the operator's `gh` login through `apexyard_gh`. It reads only.
- The WebDriver port listens on `127.0.0.1` with no authentication. Only local processes can reach it.

Failure modes:

| Failure | Result |
|---|---|
| Forge timeout or auth failure in the gate | Block, fail closed (AgDR-0104) |
| App does not become ready before the timeout | `INCOMPLETE` with the reason and the last 50 log lines, redacted |
| Docker absent for `desktop-webview` | `INCOMPLETE: no container runtime` |
| WebDriver session fails | `INCOMPLETE` with the HTTP status and error |
| The head moves during the run | Salim discards the result, as step 8 does today |
| The whole run passes `run_timeout_seconds` | The launcher stops everything. `INCOMPLETE` with the reason `run-timeout`. |
| The trust lookup for the head fails | The launcher treats the head as untrusted (D8) |

Exit plan: remove the five dispatcher lines and the registry blocks. The QA comment keeps its PASS stamp, so post-merge reuse does not change.

## NFRs and risks

- **Verdict forgery by a build agent.** A build agent with forge access can post a comment that holds a `WORKS` stamp. In single-account mode, that comment has the same author as Salim's comment. Mitigations:
  - The gate accepts only trusted authors, and only the app login on an app setup (D3).
  - The gate rejects an edited stamp (D3). An agent cannot turn the app's `FAIL` into `WORKS` with an edit.
  - The EVIDENCE line names the author and comment URL, so the approver sees the source at `/approve-merge`.
  - The per-PR human approval stays mandatory.
  - Residual: in single-account mode the gate gives structured self-check plus an audit trail, not separation of duties (AgDR-0104 point 2). AgDR-0267 accepts this guardrail level.
- **Registry change by an agent.** An agent can set `required: false` in the local registry. The gate reads the local file. Residual: the same as the other per-project flags. The registry change shows in the portfolio repo diff.
- **Untrusted PR code on the operator machine.** The seed and start commands run code from the PR head. Mitigations:
  - The launcher starts the process with `env -i`, a fixed `PATH`, a scratch `HOME`, and only the names in `env`.
  - The forge token, cloud credentials and Claude credentials stay out of the process environment.
  - A fork head or untrusted author needs the container (D8). A failed trust lookup counts as untrusted. Until slice 4, such a PR on a required web project gets `INCOMPLETE` with the reason `untrusted-needs-container`.
  - The container gets no Docker socket and no host mount except the build context copy.
  - Residual: a host run can still read files that the operator user can read. The scrubbed environment does not stop that.
- **Secrets in seed steps.** The registry holds variable names only. The launcher redacts each declared value from captured logs before Salim reads them. Salim's report does not print variable values. The `check-secrets` hook still scans a registry commit. Seed data must be synthetic, because screenshots go into PR comments.
- **Flaky apps.** A ready timeout gives `INCOMPLETE`, not `FAIL`. Salim retries a failed step once after a fresh page load (Q12). A failure on both attempts is `FAIL`. A pass on the retry is `WORKS`, and the report names the flaky step.
- **Prompt injection.** Scenario text and page text are data. `qa-engineer.md` already states this for scenario text. Salim's instructions extend the same sentence to page content.
- **Availability and performance.** With the setting off, the gate reads one file and makes no forge call. With the setting on, the gate makes at most two forge calls: the head SHA on a snapshot miss, and one GraphQL read. The hook sets `APEXYARD_GH_CALL_TIMEOUT` to 10 s for its own calls.
- **Gate time budget.** The settings entry for the dispatcher has a 75 s timeout. The new hook's worst case is 20 s, or 10 s when the prefetch snapshot holds the head. This design did not measure the worst case of the four current merge gates. Slice 2 runs the full merge route with a `gh` stub that stalls on every call, and records the total time. The route must block within 75 s. If the settings timeout ends the route first, the call still blocks, but the gate message does not show.
- **Cost.** Each works run is one Salim run plus an app start. A `desktop-webview` image build can take several minutes on the first run. The design adds no CI runner.
- **Process cleanup.** The launcher traps exit and stops the app, the container and the worktree. A stale process on the port makes the next start fail with a clear message.
- **Observability.** The gate prints an EVIDENCE or BLOCKED line. `apexyard-pr-status` shows a works row from the gate.

## Delivery slices

1. This design. Then an AgDR from the owner's answers.
2. Config, stamp and gate. Add `_lib-works-verdict.sh`, `require-works-verdict.sh`, the dispatcher lines, the `apexyard-pr-status` row, the registry docs and the gate tests. The default is off, so this slice ships alone.
3. `kind: web` on the host. Add `bin/apexyard-works-run`, `/works-check`, the step 8 call, Salim's sweep and stamp line, the clean environment and the fork rule. Add the run time limit and the `/works-check <pr>` remedy in the gate message.
4. Container mode. Add the launcher's container mode for `kind: desktop-webview` and for `kind: web`. Add `bin/apexyard-wd` and a reference Dockerfile template for each kind.
   - Web container mode: the app runs in the container. The launcher publishes `container.app_port` on `127.0.0.1`. Playwright on the host opens that port.
   - Add a live run on a sandbox desktop project and a live run of a fork PR on a sandbox web project.

The owner decided on 5 Dec 2026 that slices 2 to 4 each get one ticket and one PR (Q13). Each slice touches the trust chain.

## Verification

| Criterion | Check |
|---|---|
| AC1 | `test_works_run_config_2178.sh`: registry fixtures parse into kind, start, ready, seed, env and both time limits. The launcher refuses a worktree whose HEAD differs from the given SHA. A fixture app shows seed, start and ready in that order. Slice 3 launcher cases: a fork head refuses a host run. A failed head-repository or author-association lookup refuses a host run and gives `untrusted-needs-container`. A run past `run_timeout_seconds` gives `run-timeout` and leaves no process. |
| AC2 | Live run on a sandbox web project with Playwright MCP evidence. Live run on a sandbox desktop web view project in the Linux container. `test_apexyard_wd_2178.sh` checks each client verb against a stub WebDriver server. |
| AC3 | Gate case: `kind: native` with `required: true` exits 0 with a NOTE. Text check: Salim's instructions give `INCOMPLETE: native UI not supported yet`. |
| AC4 | Live run on a fixture PR with two scenarios. The report has one row per scenario with evidence. |
| AC5 | Live run on a fixture app with a save button that sends no request and changes nothing. The verdict is `FAIL` and names the button, the expected effect and the actual result. |
| AC6 | Parse cases for the stamp shape: a valid stamp, a short SHA, an uppercase SHA, an unknown status and extra text. Body cases: a stamp that does not start a line, no Salim heading, two stamps, and a quoted stamp in a Rex review. Only the valid stamp counts. |
| AC7 | Gate cases with the setting on: `WORKS` at the head allows. No stamp blocks. `WORKS` at an older SHA blocks. A later `FAIL` at the head blocks, with comment and review stamps in `createdAt` and `submittedAt` order. An edited stamp at the head blocks. An untrusted author blocks. A forge failure blocks. A non-GitHub forge blocks. A `gh` stub that stalls makes the hook block within 20 s. Repo cases: `cd <required project> && gh pr merge <N>` resolves that project and blocks with no stamp. A merge with no repo, run from a directory whose current-branch PR belongs to another repo, blocks with zero recorded `gh` calls. `-R github.com/<owner>/<repo>` for a required project blocks with no stamp. A `--repo` value with different capitals for a required project blocks with no stamp. A `cd` into a clone with `origin` on a fork and `upstream` on the required repo blocks and asks for `--repo`. Window case: a cut-off comment list drops an older `WORKS` review stamp. App case: a GraphQL `Bot` author that matches `app_slug` allows. A quoted `repo:` value with a trailing comment still requires the verdict. Registry shape cases: a flow-style `repos:` list member and a block-style `repos:` list member with `required: true` each need the verdict. |
| AC8 | Gate cases with no registry, no `works_check`, and `required: false`. A mixed registry: another entry has `required: true` and this repo has no block. A mixed, malformed registry: the same case with a malformed entry for the other project. A merge with no repo and no `works_check:` token anywhere. A merge for `acme/web` with no entry, while `acme/web-admin` sets `required: true`. Each case gives exit 0, empty output, and a stub `gh` that records zero calls. The current merge-gate suites pass unchanged. |
| AC9 | The diff has no change to `block-unreviewed-merge.sh`, `_lib-review-markers.sh` or the Rex marker text. The Rex suites pass. |
| AC10 | The new test files run in `bin/run-hook-tests.sh` and have entries in `bin/hook-test-weights.txt`. |

Project commands: `bin/run-hook-tests.sh`, `node bin/docs-lint.mjs --strict`, `bash .claude/skills/_lib-mermaid-lint.sh <design>`.

Limit: AC2, AC4 and AC5 depend on agent behaviour. Static tests cannot prove them. The live runs supply the evidence.

## Open questions

No owner decision stays open. The owner resolved every item below on 5 Dec 2026, each as recommended. On 6 Dec 2026 the owner approved the AC8 departure that the review added (D5, AgDR-0335 decision 5).

| ID | Question | Decision, 5 Dec 2026 |
|---|---|---|
| D1 | Where does the run config live? | A `works_check` block in the registry entry |
| D2 | Where does the verdict live? | A SHA-stamped `apexyard-works` line in Salim's QA comment |
| D3 | Which stamp authors count? | OWNER, MEMBER or COLLABORATOR or the Rex account, and the app login only on an app setup |
| D4 | How does Salim drive a desktop web view on Linux? | A local Linux container and the fixed-command curl WebDriver client |
| D5 | Where does the gate read the verdict? | A new opt-in hook, `require-works-verdict.sh`. The Rex gate does not change. |
| D6 | Does a verdict carry over to a new head? | No. Exact head SHA only. |
| D7 | What happens on a forge with no stamp lookup? | Block with a message |
| D8 | Where does a web app run? | A clean host environment, and a container for a fork head or an untrusted author |
| D9 | How does a works check start? | A new `/works-check` skill that `/code-review` step 8 calls |
| Q10 | What verdict does a PR with `none (no behaviour change)` get? | A smoke run (start, ready check, sweep of touched pages) that posts `WORKS` with the note "smoke only" |
| Q11 | What verdict does a PR with no Scenarios section get? | `INCOMPLETE` with the reason `no-scenarios` |
| Q12 | How does Salim treat a flaky step? | One retry after a fresh page load. A failure on both attempts is `FAIL`. A pass on the retry is `WORKS`, and the report names the flaky step. |
| Q13 | Do slices 2 to 4 get their own tickets? | Yes. One ticket and one PR for each slice. |

Missing evidence. Owner: the Tech Lead, in slice 4.

- The design did not run a WebDriver session against a desktop web view shell. A spike in slice 4 must confirm the `tauri-driver` and `WebKitWebDriver` setup in a container.
- The design did not check whether a native IPC call in a desktop shell passes through `fetch`.

Next owner: the Solution Architect, through `/design-review`.
