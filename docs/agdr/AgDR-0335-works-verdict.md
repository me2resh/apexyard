---
id: AgDR-0335
timestamp: 2026-12-05T12:00:00Z
agent: tech-lead
model: claude-opus-5-5
session: n/a
trigger: user-prompt
status: accepted
category: security
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# A works verdict at the PR head, with an opt-in merge gate

> In the context of PRs that fail at runtime, facing a QA step that no merge check reads, I decided on an opt-in works gate. The gate requires a SHA-stamped `WORKS` verdict from Salim at the exact head SHA. The goal is to stop approval of a change that does not work for a user. I accept one more forge read per merge on opted-in projects and a new works run after each head change.

## Context

Ticket me2resh/apexyard#2178 asks Salim to start the app from the PR head SHA and walk the PR scenarios. Salim also operates each new or changed control and posts `WORKS`, `FAIL` or `INCOMPLETE`. A per-project setting makes `WORKS` at the current head a merge condition. The default is off.

The design is `docs/technical-designs/2178-works-verdict-technical-design.md`. The owner resolved its 13 decisions on 5 Dec 2026, each as the design recommended. This record covers all of them. It names the five points where the decisions depart from earlier records or from the ticket text:

1. The ticket text puts the works status in the existing pre-merge QA stamp.
2. AgDR-0330 lets a QA PASS carry over to a new head.
3. AgDR-0112 skips a forge check with a warning on a forge that it cannot verify.
4. AgDR-0267 freezes gate hardening and treats shell-text gates as guardrails.
5. The ticket's AC8 says that no gate behaviour changes with the setting off. Decision 5 adds two blocks that apply with the setting off. The owner approved this departure on 6 Dec 2026.

The merge gate changes only for a project that turns the setting on. That makes this a trust-chain change under rail 1 of `.claude/rules/right-size-ceremony.md`.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Works status as a new field or status in the existing `apexyard-pre-merge-qa` stamp | Matches the ticket wording. One stamp line. | Breaks the `apexyard-pr-status` regex and the QA reuse rule, which expect `status=(PASS\|FAIL\|INCOMPLETE) -->`. |
| A separate `apexyard-works` stamp line in the same Salim comment | The existing stamp and its parsers do not change. One comment holds both results. | Departs from the ticket wording. A second parser to keep. |
| A local session marker for the verdict | No forge read at merge time. | Any agent can write the file with no trace. AgDR-0112 shows that a local marker is the weaker record. |
| Works verdict carries over through `rex_approval_carries_over` (AgDR-0330) | Saves a works run after a clean branch update. | A base update can break a working feature without a change to the PR's own files. A stale verdict can then pass. |
| Works verdict counts only at the exact head SHA | Matches the ticket: a new commit resets the verdict. Runtime evidence matches the tree that merges. | One more works run after each branch update. |
| Skip with a warning on a forge with no stamp lookup (AgDR-0112) | Does not stop GitLab or custom-forge adopters. | The operator turned the check on for that project. A silent no-op makes the operator trust a check that never ran. |
| Block with a message on a forge with no stamp lookup | Fails closed (AgDR-0104). The message says that the check needs GitHub today. | An adopter on another forge cannot turn the check on until a later change adds a lookup. |
| No new gate, the verdict stays advisory | Holds the AgDR-0267 freeze in full. | Does not meet the ticket's opt-in merge check. |
| A new opt-in CONTROL hook, `require-works-verdict.sh` | The Rex gate does not change. With the setting off, the hook reads one file and makes no forge call. | One more hook on every merge shape. |

## Decision

Chosen: **a SHA-stamped works verdict at the exact head, read by a new opt-in CONTROL hook**, because it changes no current gate.

Each numbered decision below is an owner decision of 5 Dec 2026. Each choice is the option that the design recommended.

A sub-item marked "Review addition" came from the Solution Architect review of PR #2231, rounds 1 to 3. A review addition completes an owner decision and does not change its choice. The owner approved the review additions in decision 5 (the AC8 departure) on 6 Dec 2026. The owner sees the other review additions at the per-PR human approval of PR #2231.

1. **Run config.** A project declares a `works_check` block in its registry entry in `apexyard.projects.yaml`. The block holds `required`, `kind`, `seed`, `start`, `ready`, `env` names and `container`. `required` defaults to `false`. The PR under test cannot change the block.
   - Review addition: `ready_timeout_seconds` (default 180) limits the ready check. `run_timeout_seconds` (default 1800) limits the whole works run.
2. **Verdict stamp.** Salim's `## Pre-merge QA (Salim)` comment carries one more line: `<!-- apexyard-works: sha=<40 lowercase hex> status=WORKS|FAIL|INCOMPLETE kind=<kind> reason=<token> -->`. The `apexyard-pre-merge-qa` stamp does not change. This departs from the ticket wording, which put the status in the existing stamp.
3. **Trusted authors.** The gate accepts a stamp from OWNER, MEMBER or COLLABORATOR, or the Rex account. When `review_identity.kind` is `github_app`, the gate accepts only the app login.
   - Review addition: a new optional key, `review_identity.app_slug`, holds the app login. The gate compares it, with no `[bot]` suffix, to the GraphQL `Bot` author login.
   - Review addition: the gate rejects a stamp whose comment or review has a non-null `lastEditedAt`. A user with write access can edit another user's comment, and the author stays the same. Salim posts each verdict once and never edits it.
4. **Desktop web view.** A local Linux container runs Xvfb, the shell's WebDriver server and the app. The container publishes its port on `127.0.0.1` only. Salim drives it through `bin/apexyard-wd`, a curl client with fixed commands and no free-form script command.
5. **Gate.** A new CONTROL hook, `require-works-verdict.sh`, runs on every merge shape. It exits 0 with no forge call when `required` is not true. `kind: native` never requires the check. `block-unreviewed-merge.sh`, the Rex marker and the CEO marker do not change.
   - Review addition: the hook exits 0 with no forge call when the merge repo's own registry entry has no `works_check` key. A setting or a malformed entry for another project does not change this result.
   - Review addition: the hook takes the merge repo only from an explicit form. The forms are the `--repo` flag, the API path, the `tracker_pr_merge` argument, and the origin of a leading `cd` target. The hook never uses the `gh pr view` fallback of `resolve_merge_repo`.
   - Review addition: the hook normalises the merge repo and each registry value. It removes a scheme, a host and `.git`, and changes the letters to lowercase.
   - Review addition: the hook accepts a `cd` target's origin only when `origin` is the clone's only remote and no `gh-resolved` key names another remote. Otherwise it blocks and asks for `--repo`.
   - Review addition, owner-approved on 6 Dec 2026: two blocks apply with the setting off. Each is a departure from the ticket's AC8.
     - A merge command with no explicit repo blocks while any registry entry has a `works_check:` token. This applies even when the merge targets a project with no setting. On dev at `ddc94b6f`, that merge passes. `/approve-merge` always passes `--repo`, so this block applies only to a merge command typed without one.
     - A broken install where `_lib-portfolio-paths.sh` cannot load blocks every merge. The leak hooks and `require-orbit-slice-for-ticket.sh` load the same library.
6. **Reset.** A stamp counts only when its `sha` equals the forge head SHA. No carry-over applies. This departs from AgDR-0330, which lets a QA PASS carry over.
7. **Other forges.** With the setting on and a forge that is not GitHub, the gate blocks with a message. This departs from AgDR-0112, which skips with a warning. The difference is the scope: AgDR-0112 covers a global flag, and this setting is a per-project opt-in.
8. **Isolation.** The launcher runs a `web` app on the host in a detached worktree. The process gets a clean environment: `env -i`, a fixed `PATH`, a scratch `HOME` and the declared `env` names. A PR from a fork, or from an author outside OWNER, MEMBER and COLLABORATOR, needs the container.
   - Review addition: when the launcher cannot read the head repository or the author association, it treats the head as untrusted (AgDR-0104).
   - Review addition: slice 4 adds a web container mode. Until then, such a PR on a web project gets `INCOMPLETE` with the reason `untrusted-needs-container`.
9. **Entry point.** A new `/works-check <pr>` skill runs the check. `/code-review` step 8 calls it without a question when `required` is true. Otherwise step 8 follows `qa.pre_merge_offer`.
10. **No behaviour change.** A PR body with `none (no behaviour change)` gets a smoke run. A pass gives `WORKS` with the note "smoke only".
11. **No scenarios.** A PR body with no Scenarios section gives `INCOMPLETE` with the reason `no-scenarios`.
12. **Flaky steps.** Salim retries a failed step once after a fresh page load. A failure on both attempts is `FAIL`. A pass on the retry counts, and the report names the flaky step.
13. **Delivery.** Each delivery slice gets one ticket and one PR.

The new gate stays inside AgDR-0267. It is opt-in and it changes no current gate. With no `works_check:` token in the registry, it blocks no command on a working install. It does not claim to stop a hostile actor. In single-account mode the verdict is a structured self-check with an audit trail, not separation of duties (AgDR-0104).

## Consequences

- With no `works_check:` token in the registry, every merge gate behaves as it does on dev at `ddc94b6f`.
- With the setting on, a merge needs `WORKS` at the current head from a trusted author. A new commit or a branch update needs a new works run.
- A forge read failure blocks the merge (AgDR-0104). A forge other than GitHub blocks the merge until a later change adds a stamp lookup for it.
- `apexyard-pr-status` gets a works row from the new gate. Post-merge QA reuse keeps the AgDR-0201 and AgDR-0330 rules for the PASS stamp.
- A build agent in single-account mode can post a forged stamp. The gate's EVIDENCE line names the stamp author and comment URL, so the human approver can see the source. The per-PR human approval stays mandatory.
- An agent can set `required: false` in the local registry. This residual matches the other per-project flags.
- Until slice 4 adds the web container mode, a fork or outside-author PR on a web project with `required: true` cannot merge. The gate blocks it, because its verdict is `INCOMPLETE` with the reason `untrusted-needs-container`.
- An agent cannot turn the app's `FAIL` stamp into `WORKS` with an edit, because the gate rejects an edited stamp.
- When any registry entry sets `works_check`, a merge command typed with no explicit repo blocks for every project. The operator adds `--repo` to continue.
- `desktop-webview` needs Docker on the operator machine. macOS desktop web view apps stay out of scope.
- A slice 4 spike must confirm the WebDriver setup in a container, and whether native IPC calls pass through `fetch`.

## Artifacts

- Ticket me2resh/apexyard#2178
- `docs/technical-designs/2178-works-verdict-technical-design.md`
- AgDR-0104, AgDR-0112, AgDR-0201, AgDR-0235, AgDR-0267, AgDR-0330
- Planned: `.claude/hooks/require-works-verdict.sh`, `.claude/hooks/_lib-works-verdict.sh`, `bin/apexyard-works-run`, `bin/apexyard-wd`, `.claude/skills/works-check/SKILL.md`
