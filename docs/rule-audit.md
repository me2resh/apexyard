# ApexYard Rule Audit

This audit maps every **MUST / NEVER / HARD-STOP** rule from `CLAUDE.md`, `.claude/rules/*.md`, and `workflows/*.md` to its enforcement mechanism (hook, agent, prose). Each rule has a mechanized, advisory, or deferred label. Deferred rules have a follow-up ticket.

## How to use this doc

This audit is the **single view** of the governance surface ApexYard ships with. For each rule it answers three questions: *where does it appear*, *who enforces it*, and *does it impose a hard block or require self-discipline*. When you fork apexyard and start tuning the rules to your team, start here. You most likely want to promote the rows flagged `advisory` to CI checks or linter rules in your own stack. This is because the shell-harness cannot reach them.

**When to update**: whenever a rule file, workflow, or `CLAUDE.md` has a new, removed, tightened, or loosened rule. Also update when a new hook appears or its matcher changes. Update when a deferred ticket (listed below) closes and the rule moves from `deferred` to `mechanized`. The rule files themselves are the source of truth for the prose: this doc is the *index* and should not try to restate them.

**Append changelog vs write a new AgDR** (general rule from the `AgDR-0001` thinking): AgDRs are historical artefacts of a decision moment, not living documents. A small post-ship change can tweak a threshold or clarify an existing choice. Examples include "we added `.serverless/` to `architecture_paths`" and "the green-CI check now allows `no checks reported`". For such changes, append a dated changelog entry to the AgDR and mention it in this audit. A change can involve *re-opening the options table*: a new option you did not consider, a reversal of the chosen path, or a different tradeoff. For such changes, write a **new** AgDR that links back to the old one. The test is: "would a reader who only saw the new state understand *why* without re-reading the old options?" If yes, changelog entry. If no, new AgDR.

---

## Trust-chain hooks: control vs backstop

The hooks that gate merges and approval markers are **not all the same kind of thing**. Reading
them as if they were led the framework to spend four rounds patching one file. Per
[AgDR-0104](agdr/AgDR-0104-trust-chain-controls-vs-backstops.md), every trust-chain hook has a label
in its own header for one of two classes:

| Class | Decides on | Expectation | Examples |
|-------|-----------|-------------|----------|
| **Control** | **Structured state**: a file's contents, a SHA or CI conclusion reported by the forge | **Fail-closed**: if it cannot evaluate its precondition, it must block, never allow | `block-unreviewed-merge.sh`, `block-merge-on-red-ci.sh`, `require-design-review-for-ui.sh`, `require-architecture-review.sh` |
| **Backstop** | **The text of a command**: inherently ambiguous | Advisory. Warns, never blocks. The one known evasion (split path, #1026) is a documented limit, not an open bug | `warn-review-marker-write.sh` |

**The guidance, in one line:** a trust-chain hook that reads command text is a *backstop* to a
server-side gate and should warn. Only a hook reading structured state is a *control* and should
fail closed.

Why the split is load-bearing: AgDR-0104 established that regex/substring matching over bash command *text* cannot produce a sound security gate.
The ways to express a path
(`$VAR`, `$(…)`, concat, here-doc, symlink, `printf`) have no limit. A backstop tuned to block
therefore fails in *both* directions at once. It misses real writes spelled unusually. It also
blocks ordinary commands that merely *mention* a marker (a grep pattern, a commit message, a code
review, a JSON payload). [AgDR-0109](agdr/AgDR-0109-marker-write-gate-is-a-backstop.md) records the
evidence and applies the backstop label. [AgDR-0111](agdr/AgDR-0111-marker-gate-plain-advisory.md)
is the record that owns the return to plain advisory. 0109 had chosen a narrower
block-on-resolved-target design, which AgDR-0111 superseded.

Real merge integrity does not rest on the backstop. It rests on the per-PR human approval plus the
controls' comparison of marker SHAs against forge-reported HEAD. For adopters who want a gate
no local process can reach at all, integrity also rests on the forge's own server-side protection. This includes GitHub branch
protection and GitLab protected branches + MR approval rules.

**If you are about to add a pattern to a backstop so it catches one more spelling: do not.** That is
the loop this section exists to stop.

---

## Audit table

Columns:

| col | meaning |
|-----|---------|
| **rule** | short name, one-liner |
| **source** | file and section: clickable links where useful |
| **enforced by** | hook filename, agent, CI check, or `prose` |
| **mechanizable?** | `yes` / `no` / `deferred` (with follow-up ticket) |
| **proposed hook / reason advisory** | for mechanizable-not-yet rows, the candidate hook name; for `no` rows, why it stays prose |

### 1. Git mechanics

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| Never `git add -A` / `.` / `--all` | `.claude/rules/git-conventions.md § File Staging` | `block-git-add-all.sh` | yes | mechanized |
| No direct commits / pushes to `main` / `master` | `.claude/rules/git-conventions.md § No Direct Main` | `block-main-push.sh` | yes | mechanized |
| Branch name format `{type}/{TICKET-ID}-{slug}` | `.claude/rules/git-conventions.md § Branch Naming` | `validate-branch-name.sh` | yes | mechanized (warning-only today, blocker upgrade in [#20][20]) |
| PR title format `type(TICKET): description` | `.claude/rules/git-conventions.md § PR Title Format` | `validate-pr-create.sh` | yes | mechanized (warning-only today, blocker upgrade in [#20][20]) |
| One ticket ID per PR title (no `fix(#1,2,3):`) | `.claude/rules/git-conventions.md § PR Title Format` | `validate-pr-create.sh` | yes | mechanized |
| Commit subject matches conventional format (`type: …` / `type(scope): …`) | `.claude/rules/git-conventions.md § Commit Message Format` | `validate-commit-format.sh` | yes | mechanized (AgDR-0001) |
| Breaking-change marker (`feat!:` / `feat(scope)!:`) | - | - | deferred | [#23][23]: not yet in the accepted commit regex |
| `commit_types` project-config override | - | - | deferred | [#22][22]: hook uses a hardcoded type list |
| No hardcoded secrets in code | `.claude/rules/git-conventions.md § No Hardcoded Secrets` | `check-secrets.sh` | yes | mechanized |
| `Closes #N` / `Fixes #N` / `Refs #N` must resolve to a real issue | `.claude/rules/ticket-vocabulary.md § Backstop enforcement` | `verify-commit-refs.sh` | yes | mechanized |
| PR title's `#N` must resolve to a real issue in the tracker repo | `.claude/rules/ticket-vocabulary.md § Backstop enforcement` | `validate-pr-create.sh` | yes | mechanized |

### 2. Ticket-first & workflow gates

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| Ticket MUST exist before code edits begin | `.claude/rules/workflow-gates.md § Pre-Build Gate`, `workflows/sdlc.md § Phase 3 Pre-Build Gate` | `require-active-ticket.sh` | yes | mechanized (exempts `.claude/`, `docs/`, `*.md`) |
| Gate 1: PRD approved + parent epic exists before tech design | `.claude/rules/workflow-gates.md` | prose | no | requires product-doc review; not a shell-observable signal [^advisory] |
| Gate 2: design approved + story tickets exist + AgDR for key decisions before build | `.claude/rules/workflow-gates.md` | prose + `require-agdr-for-arch-changes.sh` (arch half) | partial | AgDR half mechanized on arch commits; "design approved" stays prose |
| Gate 3: ticket exists + branch created + design review if UI before starting code | `.claude/rules/workflow-gates.md` | `require-active-ticket.sh` (ticket half) + prose | partial | design-review gate fires at *merge* time via `require-design-review-for-ui.sh`, not at build start |
| Gate 4: tests pass + checks pass + >80% coverage + AgDR linked before PR | `.claude/rules/workflow-gates.md`, `.claude/rules/pr-workflow.md` | `bin/run-configured-pre-push-checks.sh` via `.githooks/pre-push` (blocking runner, #1366/AgDR-0173) + prose | partial | lint/typecheck/test/build executes + blocks via configured commands once installation of `core.hooksPath` completes. >80% coverage stays advisory: per-project CI concern [^coverage] |
| Gate 5: two reviews + CI green + commit SHA matches review before merge | `.claude/rules/workflow-gates.md`, `.claude/rules/pr-quality.md` | `block-unreviewed-merge.sh` + `block-merge-on-red-ci.sh` | yes | mechanized (two hooks together) |
| Gate 6: QA verified before ticket → Done | `.claude/rules/workflow-gates.md`, `workflows/sdlc.md § Phase 5` | prose | no | QA sign-off is a human handoff; not a shell-observable signal [^advisory] |
| One ticket at a time (one PR = one ticket) | `.claude/rules/workflow-gates.md`, `workflows/sdlc.md` | prose + `validate-pr-create.sh` (body-level single-Closes check, #114) | partial | `Closes`/`Fixes`/`Resolves #N` count in body capped at 1 via mechanical check; session-level "one ticket active" tracking stays advisory [^single-close-114] |
| Pre-Build Gate checklist (parent epic, story tickets with AC, tasks broken down) | `workflows/sdlc.md § Pre-Build Gate` | prose | no | per-ticket content check requires reading issue bodies and scoring: out of scope for shell hooks [^advisory] |
| QA state mandatory: merged PR moves to QA label, not auto-closed | `.claude/rules/workflow-gates.md § QA State`, `workflows/sdlc.md § Phase 5` | prose | no | needs integration with GitHub projects / labels; deferred to project-level automation |
| If a gate fails → STOP, complete the missing step first | `CLAUDE.md § Workflow Gates`, `.claude/rules/workflow-gates.md` | prose | no | umbrella "STOP" rule, composed of the individual gate rows above |

### 3. Code review & PR quality

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| Code review required before merge | `CLAUDE.md § Quality Rules`, `workflows/code-review.md` | `block-unreviewed-merge.sh` (Rex marker half) | yes | mechanized |
| Explicit per-PR human approval before every merge | `.claude/rules/pr-workflow.md § Plan-level "go"` | `block-unreviewed-merge.sh` (CEO marker half) + `/approve-merge` skill | yes | mechanized (AgDR-0001 precursor) |
| Plan-level "go" / "ship it" does NOT authorize a merge | `.claude/rules/pr-workflow.md § Plan-level "go" is NOT merge approval` | `block-unreviewed-merge.sh` (writing the CEO marker must use `/approve-merge`) | yes | mechanized via the marker-writing convention |
| After `gh pr create` → invoke Code Reviewer | `.claude/rules/pr-workflow.md § After gh pr create` | `auto-code-review.sh` (PostToolUse reminder) | yes | mechanized as reminder-style nudge |
| After pushing new commits to an open PR → re-invoke Code Reviewer | `.claude/rules/pr-workflow.md § After Pushing Commits` | `block-unreviewed-merge.sh` (SHA mismatch check) | yes | mechanized |
| Surface invalidated review markers at push-time, not merge-time | `.claude/rules/pr-workflow.md § After Pushing Commits` | `warn-stale-review-markers.sh` (PostToolUse on `git push`) | yes | mechanized (warning-only; `review_markers.on_stale: delete` opts into auto-delete) |
| Commit SHA matches Rex + CEO approvals at merge time | `.claude/rules/pr-quality.md § Commit SHA Verification` | `block-unreviewed-merge.sh` | yes | mechanized |
| PR description MUST contain Summary, Testing, Glossary, and a Closes or Refs line | `.claude/rules/pr-quality.md § Glossary`, `workflows/code-review.md § PR Description Format` | `validate-pr-create.sh` (blocker) + `code-reviewer` agent | yes | the shared artifact validator enforces fixed requirements; `.pr.required_sections` can add headings [^pr-sections-113] |
| Design review required when PR touches UI | `.claude/rules/pr-quality.md § Design Review`, `workflows/code-review.md` | `require-design-review-for-ui.sh` | yes | mechanized (AgDR-0001) |
| `/approve-design` skill for writing the design marker | `.claude/skills/approve-design/SKILL.md` | `/approve-design` (writes the marker) + `require-design-review-for-ui.sh` (reads it at merge) | yes | mechanized: the skill exists and writes the repo-qualified design marker at the PR head |
| Never merge with red CI: even pre-existing failures must receive fixes first | `.claude/rules/pr-quality.md § No Red CI`, `CLAUDE.md` | `block-merge-on-red-ci.sh` | yes | mechanized (AgDR-0001) |
| No merge on pending / in-progress CI (pending is not green) | `.claude/rules/pr-quality.md § No Red CI` | `block-merge-on-red-ci.sh` | yes | mechanized |
| Before `git push`: lint, typecheck, test, build must pass locally | `.claude/rules/pr-workflow.md § Before git push`, `CLAUDE.md § Quality Rules` | `bin/run-configured-pre-push-checks.sh` via `.githooks/pre-push` (blocking runner, opt-in via `core.hooksPath`) | partial | per-fork commands from `.pre_push.commands` execute against the pushed repository on each push once installed. First red blocks with exit 1. Skip marker in HEAD commit provides audited bypass. A clone without `core.hooksPath` installed relies on CI as the backstop [^pre-push-111] |
| Ticket must exist before `gh pr create` | `.claude/rules/pr-workflow.md § Before gh pr create` | `validate-pr-create.sh` (branch-ID + issue-exists checks) | yes | mechanized |
| Ticket must have acceptance criteria before `gh pr create` | `.claude/rules/pr-workflow.md § Before gh pr create` | prose | no | AC-content detection needs issue-body parsing and scoring: not a shell-hook job [^advisory] |
| Branch name has ticket ID before `gh pr create` | `.claude/rules/pr-workflow.md § Before gh pr create` | `validate-branch-name.sh` + `validate-pr-create.sh` | yes | mechanized |
| Approval requirements by change type (infra +1 platform, security +1 auditor, arch → Tariq + human approver) | `workflows/code-review.md § Approval Requirements` | prose | no | change-type detection is ambiguous (what counts as "infra"?); role activation handles the soft version |

### 4. Technical decisions (AgDR)

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| HARD STOP: run `/decide` before a **material** technical decision (architectural, hard to reverse, or cross-cutting) | `.claude/rules/agdr-decisions.md § The threshold` | prose (self-discipline) | no | the threshold is a judgment about blast radius, not a lintable chat-output phrase. Linting assistant prose faced rejection for the same reason as in `ticket-vocabulary.md` [^self-discipline]. Narrowed from "any technical decision" in [#997][997]: the blanket form manufactured the AgDR→Tech-Lead→Solution-Architect handover churn fixed in [#995][995] |
| AgDR required for architecture / infra commits | `.claude/rules/agdr-decisions.md § Enforcement` | `require-agdr-for-arch-changes.sh` | yes | mechanized (AgDR-0001); narrow default path list, project-config override via `.architecture_paths` |
| AgDR required at PR time when diff touches architecture paths OR adds a new dependency | `.claude/rules/agdr-decisions.md § Enforcement` | `require-agdr-for-arch-pr.sh` | yes | mechanized ([#112][112]); fires on `gh pr create`, config via `.agdr_trigger_paths[]` + `.agdr_trigger_dep_files[]`; skip marker `<!-- agdr: not-applicable -->` bypasses with a visible warning |
| Extend default `architecture_paths` to cover SAM / Helm / K8s / Serverless Framework | - | - | deferred | [#25][25]: default list is deliberately narrow; follow-up broadens safely |
| AgDRs stored at `{project}/docs/agdr/AgDR-NNNN-{slug}.md` | `.claude/rules/agdr-decisions.md § What /decide Does` | prose | no | path convention, not a gatekeeping rule |
| Code Reviewer flags PRs with arch changes that do not link an AgDR | `.claude/rules/agdr-decisions.md § Enforcement` | `code-reviewer` agent + `require-agdr-for-arch-changes.sh` + `require-agdr-for-arch-pr.sh` | yes | mechanized |

### 5. Ticket vocabulary

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| `Ticket`, `#N`, `blocked by #N` refer ONLY to real GitHub issues | `.claude/rules/ticket-vocabulary.md § The rule`, `CLAUDE.md § Quality Rules` | prose + downstream backstops | partial | prose is primary; `validate-pr-create.sh` and `verify-commit-refs.sh` catch the symptoms in durable artefacts [^self-discipline] |
| Never apply tracker notation to in-conversation plan items | `.claude/rules/ticket-vocabulary.md § The rule` | prose | no | chat-output rule, same class as the `/decide` triggers [^self-discipline] |
| Crossing "plan item → tracker item" requires an explicit `gh issue create` | `.claude/rules/ticket-vocabulary.md § The boundary-crossing rule` | prose | no | workflow rule, not a mechanical check |
| ORBIT Feature and Task issues need a merged slice record or a logged reason for `none` when default planning is on | `.claude/skills/orbit/SKILL.md`, AgDR-0217 | `require-orbit-slice-for-ticket.sh` | yes | PreToolUse Bash gate reads the target project's default-branch ref |

### 5a. Evidence grounding

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| Factual claims must not exceed their evidence. Observations stay scoped to their environment and time. Mutable state needs re-checking. Uncertainty stays intact. Never invent identifiers, results, or completion | `.claude/rules/evidence-grounding.md § The rule`, `CLAUDE.md § Quality Rules` | prose + human-adjudicated regression cases | no | Reasoning provenance is not observable to a shell hook. Text matching would create false blocks and false confidence; static tests verify wiring only (AgDR-0124, [#1162][1162]) [^self-discipline] |

### 5b. Proportionate work and ceremony

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| Classify a change as Lean / Standard / Heavy by path class, blast radius, and behavior surface. Run only the review chain that tier needs. Security, trust chain, and migrations never go Lean; ambiguity rounds up | `.claude/rules/right-size-ceremony.md § The tiers`, `CLAUDE.md § Quality Rules` | prose (self-discipline) + the existing Heavy gates | no | The `Agent`-spawn boundary has no `PreToolUse` matcher (AgDR-0056) and a blocking tier classifier would reintroduce the rigidity the rule removes (AgDR-0107). The Heavy gates stay mechanical. Rex runs at every tier (AgDR-0116) [^self-discipline] |
| The same tier sizes planning, implementation, and artifact creation: smallest change that meets the acceptance criteria. Reuse before adding. A demonstrated need for every new dependency, abstraction, service, or durable artifact; advice stays conversational | `.claude/rules/right-size-ceremony.md § Proportionate work`, `CLAUDE.md § Quality Rules` | prose + human-adjudicated regression cases | no | A hook can count files but cannot judge whether a new module or document was necessary. Static tests verify wiring only (AgDR-0125, [#1163][1163]) [^self-discipline] |

### 6. Code standards

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| TypeScript `strict` mode enabled in all projects | `.claude/rules/code-standards.md § TypeScript` | prose | no | lint / `tsconfig` concern, per-project [^lint] |
| No bare `any` without justification comment | `.claude/rules/code-standards.md § TypeScript` | prose | no | lint / AST concern, per-project [^lint] |
| No swallowed errors (empty `catch` blocks) | `.claude/rules/code-standards.md § TypeScript` | prose | no | lint / AST concern, per-project [^lint] |
| Always handle errors or re-throw with context | `.claude/rules/code-standards.md § TypeScript` | prose | no | lint / AST concern, per-project [^lint] |
| Domain layer has NO external dependencies (no frameworks, HTTP, DB) | `.claude/rules/code-standards.md § DDD`, `handbooks/architecture/clean-architecture-layers.md` | CI, when a project copies `golden-paths/pipelines/scripts/layer-check.mjs` and its configuration; otherwise prose | yes, per project | The check reads the imports of a TypeScript project, also type imports (AgDR-0352). It does not see I/O without an import, for example `fetch` |
| Application layer does NOT import infrastructure | `.claude/rules/code-standards.md § DDD`, `handbooks/architecture/clean-architecture-layers.md` | the same CI check; otherwise prose | yes, per project | See the row above (AgDR-0352) |
| A design names the bounded contexts that it touches | `.claude/rules/code-standards.md § DDD`, `templates/technical-design.md` | prose + design review (Tariq) | no | A border between product areas needs judgment [^advisory] |
| Commands vs queries separation | `.claude/rules/code-standards.md § DDD` | prose | no | architectural pattern, not a shell-observable signal [^advisory] |
| Repository pattern for data access | `.claude/rules/code-standards.md § DDD` | prose | no | architectural pattern [^advisory] |
| Naming conventions (examples: PascalCase components, camelCase hooks, kebab-case dirs) | `.claude/rules/code-standards.md § Naming Conventions` | prose | no | lint rule, per-project [^lint] |
| Tests test behavior not implementation, Arrange-Act-Assert | `.claude/rules/code-standards.md § Testing` | prose | no | style rule, not mechanizable [^advisory] |
| Coverage > 80% for domain logic | `.claude/rules/code-standards.md § Testing`, `.claude/rules/pr-quality.md § QA Gate`, `CLAUDE.md § Quality Rules` | prose | no | per-project coverage tooling; framework-level hook is too brittle (AgDR-0001) [^coverage] |
| Testing pyramid ~70% unit / 20% integration / 10% E2E | `.claude/rules/code-standards.md § Testing` | prose | no | advisory metric, not a threshold: see AgDR-0001 [^advisory] |
| Frontend state split (local primitive / server query-lib / global only when justified) | `.claude/rules/code-standards.md § Frontend` | prose | no | architectural preference, not a shell-observable signal [^advisory] |
| Forms must be schema-validated (e.g. Zod) | `.claude/rules/code-standards.md § Frontend` | prose | no | lint / AST concern [^lint] |
| Always export the interface for component props | `.claude/rules/code-standards.md § Frontend` | prose | no | lint / AST concern [^lint] |

### 7. Role activation & handoffs

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| Agents MUST read and adopt role files before acting in a role | `.claude/rules/role-triggers.md § Activation Protocol`, `CLAUDE.md § Roles` | prose | no | behavioral, depends on the agent reading the file before responding [^self-discipline] |
| Respect CAN / CANNOT role boundaries, hand off when you hit a CANNOT | `.claude/rules/role-triggers.md § Role Boundaries` | prose | no | behavioral [^self-discipline] |
| Role handoff artefacts (PRD, tech design, PR, test plan) are contracts | `.claude/rules/role-triggers.md § Handoff Artefacts` | prose | no | workflow, not a mechanical check [^advisory] |
| Auto-activate Security Auditor on `**/auth/**` / `**/crypto/**` / `**/secrets/**` diffs | `.claude/rules/role-triggers.md § Auto-activation`, `workflows/code-review.md` | prose | no | possible future hook: PostToolUse on `gh pr create`, diff-grep for sensitive paths, emit reminder [^future-hook] |
| Auto-activate QA Engineer when ticket enters `qa` label | `.claude/rules/role-triggers.md`, `workflows/sdlc.md § Phase 5` | prose | no | needs GitHub label webhook integration, out of scope for local hooks |

### 8. Deployment

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| Infrastructure MUST have its definition in code (no manual console changes) | `workflows/deployment.md § Infrastructure as Code` | prose | no | out-of-band rule, not a shell-observable signal [^advisory] |
| IaC version controlled + reviewed through PR process + tested in staging | `workflows/deployment.md § Infrastructure as Code` | `require-agdr-for-arch-changes.sh` (AgDR half) + prose | partial | AgDR enforced for arch-path commits; "tested in staging" stays advisory |
| Pre-deploy checklist (tests, QA sign-off, rollback plan, monitoring, team aware, DB migrations tested) | `workflows/deployment.md § Pre-Deploy Checklist` | prose | no | checklist: not a single hookable condition [^advisory] |
| Production deploy approval (staging tested, QA sign-off, no P1/P2 bugs, team available) | `workflows/deployment.md § Production Deploy Approval` | prose | no | human decision gate [^advisory] |
| "Not Friday afternoon (unless critical)" | `workflows/deployment.md § Production Deploy Approval` | prose | no | advisory: not mechanizable in a shell harness [^advisory] |

### 9. Onboarding / session bootstrapping

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| New session without `.claude/session/onboarded` → run `/onboard` | - | `onboarding-check.sh` (SessionStart) | yes | mechanized |
| `.claude/` duplication between ops-repo and apexyard upstream | - | - | deferred | [#15][15] |

### 10. Leak protection: private refs on public repos

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| Never reference a registered private project (name / repo slug / workspace path / `owner/repo#N`) in issues, PRs, or comments written to a public framework repo | `.claude/rules/leak-protection.md § The rule` | `block-private-refs-in-public-repos.sh` | yes | mechanized ([#110][110]); covers `gh issue create`, `gh pr create`, `gh issue comment`, `gh pr comment`, and `gh api .../issues\|/pulls`; skip marker `<!-- private-refs: allow -->` bypasses with a visible warning |

### 11. Ticket body shape

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| Issue body must match the schema for its bracketed title prefix. Schema mapping: (`[Feature]` → `## User Story` + `## Acceptance Criteria`; `[Chore]` / `[Refactor]` / `[Testing]` / `[CI]` → `## Driver` + `## Scope` + `## Acceptance Criteria`; `[Docs]` → `## Driver` + `## Acceptance Criteria`; `[Bug]` → `## Given / When / Then` + `## Repro`) | `.claude/skills/{feature,task,bug}/SKILL.md` templates | `validate-issue-structure.sh` | yes | mechanized ([#107][107]); reads schema from `.claude/project-config.*.json` → `.ticket.required_sections`; skip marker `<!-- validate-issue-structure: skip -->` bypasses with a visible warning |

---

### 11a. Writing standard

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| New and changed artifacts use the controlled technical writing profile. They use short complete sentences, active voice, one term for one meaning, and clear lists. They retain evidence and uncertainty. | .claude/rules/writing-standard.md, producer instructions, and review skills | reviewer checks + regression cases | partial | Static tests confirm that producers and reviewers load the profile. Reviewers assess sentence structure, meaning, and vocabulary. A checker cannot prove full dictionary compliance. See AgDR-0134 and [#1164][1164]. |
| Machine text uses one clear instruction in each sentence. Durable artifacts use the same controlled technical writing profile. | .claude/rules/writing-standard.md | reviewer checks | partial | Static checks can find missing wiring. Reviewers assess the text. The framework does not claim certified compliance. |

### 11b. Operator choices

| rule | source | enforced by | mechanizable? | proposed hook / reason advisory |
|------|--------|-------------|---------------|---------------------------------|
| Use `AskUserQuestion` for operator choices between options. Sub-agents return options to the orchestrator. | `.claude/rules/reporting-style.md § Operator choices` | prose | no | Advisory for ordinary choices. Approval menus are separate. `record-menu-approval.sh` records a matching answer. See AgDR-0234. |

## Summary

| bucket | count |
|--------|-------|
| mechanized (`yes`: hook / agent enforces it fully) | 32 |
| partially mechanized (`partial`: hook + prose combination) | 9 |
| advisory (`no`: stays prose by design) | 39 |
| deferred to a follow-up ticket (`deferred`) | 4 |
| **total rows** | **84** |
| deferred tickets referenced | 4 ([#15][15], [#22][22], [#23][23], [#25][25]) |

Each deferred row cites one ticket, so the row count and the ticket count match.

The spread confirms what AgDR-0001 set out to make true. The **high-blast-radius rules** (git add, main push, secrets, merge gate, ticket-first, commit format, arch-change AgDR, red-CI, UI design review) are hooks. The **per-project concerns** (coverage, type strictness, import-graph purity, testing pyramid) stay advisory because a framework-level shell harness cannot reach them without false-positive spam. The **self-discipline rules** (`/decide` trigger phrases, `Ticket N` vocabulary in chat, role adoption) stay advisory by design. The rule files are primary and the hooks catch only the durable-artefact symptoms.

---

## Footnotes

[^advisory]: Advisory: not mechanizable in a shell harness. Either the rule is a human decision gate (QA sign-off, "not Friday afternoon"), or it depends on reading structured content. A shell hook cannot meaningfully score that content (PRD body, issue AC text).

[^coverage]: AgDR-0001 explicitly rejected framework-level coverage-threshold enforcement. Coverage reports live in each project's CI with project-specific tooling and output formats, so a generic hook would need to know every project's toolchain. Each project enforces `>80%` in its own CI.

[^lint]: Static-analysis concern. Belongs in each project's ESLint / `tsconfig` / equivalent: not a shell hook. The rule stays in `code-standards.md` as the canonical prose; individual projects translate it into their linter config.

[^pre-push-111]: Per-fork command list lives at `.claude/project-config.json → .pre_push.commands[]` (each entry has `name` + `run` shell string). Default is an empty list (script is a no-op): projects opt in by defining their checks. `bin/run-configured-pre-push-checks.sh` runs this list. Git invokes it via `.githooks/pre-push` with the pushed repository already resolved as the working directory. Thus, the list always comes from and runs against that same repository (#1366, AgDR-0173). Fail-fast: the first non-zero exit blocks the push and reports the last 20 lines of output. Emergency escape hatch: include `<!-- pre-push: skip -->` in the HEAD commit message to bypass one push with a visible WARN. The skip marker is grep-able on purpose so bypasses are auditable. `.claude/hooks/pre-push-gate.sh` (the Claude Code PreToolUse hook) no longer runs this list itself: it only reminds a session to install `core.hooksPath` when this clone has not.

[^pr-sections-113]: Per-fork additional headings live at `.claude/project-config.json → .pr.required_sections[]`. Default is `[Testing, Glossary]`. Summary, Testing, and Glossary remain mandatory H2 headings. The body also needs a Closes or Refs line. The former section skip marker does not bypass these checks. Extended in #113 and #1343.

[^single-close-114]: The scan checks the PR body for GitHub closing keywords (`close(s/d)`, `fix(es/ed)`, `resolve(s/d)`) followed by `#N` or `owner/repo#N`. The scan counts distinct issue numbers. More than one blocks. The scan removes code fences before counting. Opt-in `pr.allow_multiple_closes: true` disables the check for teams that deliberately batch. Per-PR bypass: `<!-- multi-close: approved -->`. Added in #114.

[^self-discipline]: Chat-output rule. Hooks run on tool calls, not assistant prose. The rule file is the primary defence and the downstream artefacts (commit messages, PR titles, staged diffs) are the backstop. See `ticket-vocabulary.md § Why not lint Claude's prose output?` for the full rejection of the "lint chat output" alternative.

[^future-hook]: Candidate for a future PostToolUse reminder hook on `Bash(gh pr create *)`. If the diff touches sensitive paths, emit a reminder telling Claude to invoke the Security Reviewer. Not written yet; track as a follow-up if the trigger fires often enough to justify a hook.

[15]: https://github.com/me2resh/apexyard/issues/15

[20]: https://github.com/me2resh/apexyard/issues/20


[22]: https://github.com/me2resh/apexyard/issues/22

[23]: https://github.com/me2resh/apexyard/issues/23

[25]: https://github.com/me2resh/apexyard/issues/25

[107]: https://github.com/me2resh/apexyard/issues/107

[110]: https://github.com/me2resh/apexyard/issues/110

[112]: https://github.com/me2resh/apexyard/issues/112

[1162]: https://github.com/me2resh/apexyard/issues/1162

[1163]: https://github.com/me2resh/apexyard/issues/1163

[995]: https://github.com/me2resh/apexyard/issues/995

[997]: https://github.com/me2resh/apexyard/issues/997

[1164]: https://github.com/me2resh/apexyard/issues/1164
