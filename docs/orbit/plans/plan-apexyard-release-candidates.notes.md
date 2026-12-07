# Notes for plan-apexyard-release-candidates (current: revision 1)

These notes sit beside the initiative record. The ORBIT v0.1 schema has no fields for constraints, decisions, dependencies or proof. The record stays valid ORBIT. The file names keep the `plan-` prefix (AgDR-0226).

The owner saved revision 1 on 7 Dec 2026. The design is in AgDR-0340, status accepted. The first slice record is `slice-rc-update-path`. No issue exists yet.

In these notes, a **candidate** is a release candidate. A **final release** is the release that a candidate promotes to. The **stable channel** is the set of final releases.

## Interview

The owner gave the brief and the two decisions on 7 Dec 2026. The Chief of Staff relayed them to Hisham (Tech Lead). Hisham drafted q3 to q5. The owner confirmed the draft through the approval menu on the same day.

- 2026-12-07, q1-outcome: Owner brief: "we want to have a release candidate process too so we can test it before we do actual release. and path to update to it with all what is needed".
- 2026-12-07, q2-intent: Owner decisions, relayed. Each release is cut first as a candidate, tested in real projects, then promoted without a rebuild. Projects get a supported way to update to a candidate and back off it.
- 2026-12-07, q3-outcomes: Owner-confirmed. Seven outcomes: the cut, promotion, update to a candidate, back-off, signals, install paths and the release smoke matrix.
- 2026-12-07, q4-acceptance: Owner-confirmed. The criteria include tests of the update path both ways, and from an older release straight to a candidate.
- 2026-12-07, q5-constraints: Owner-confirmed. Controlled technical writing, no outside product names or prices, and clean room. C1 to C9 below apply.
- 2026-12-07, q6-save: Saved as revision 1, with D1 to D5 decided as recommended.

## Owner decisions

Decided on 7 Dec 2026:

1. Candidates come before every real release. Each release is cut first as a candidate, tested in real projects, then promoted to the final release without a rebuild of the content.
2. Ops repositories get a supported way to update to a candidate and back off it. That path runs every migration the candidate needs: the update chain (AgDR-0032), hooks, the settings merge, the Codex adapter reconcile and the sub-packs.

### D1 to D5

The owner decided D1 to D5 on 7 Dec 2026, through the approval menu. Each decision is the recommended default. AgDR-0340 gives the options and the trade-offs.

| ID | Question | Owner decision | Options not chosen |
|----|----------|----------------|--------------------|
| D1 | Tag and channel naming | `vX.Y.Z-rc.N` tags with GitHub pre-releases. The dot makes `rc.10` rank after `rc.9`. | `vX.Y.Z-rcN` with no dot, which the validators accept today. A separate channel branch or remote. |
| D2 | Who gets candidates | Opt-in for each ops repository, through an adopter-owned channel setting or an explicit target. The owner opts in his own repositories once. | The owner's repositories automatically. A banner for everyone, with an opt-in install. |
| D3 | Promotion criteria | Standard: 72 hours on the last candidate, two real ops repositories, one back-off drill, release smoke in CI plus a manual macOS run. Also: hook suite green, doctor 0 or 1, no open `rc-blocker`. | Light: smoke green and 24 hours on one repository. Heavy: 7 days on three repositories. |
| D4 | Changelog | One final section, written at the first candidate and updated for each candidate. Per-candidate notes go in the pre-release body. | A section for each candidate, merged at promotion. This changes the tree and breaks the tree check. Keep both. |
| D5 | Rollback | Automatic restore inside a failed run. A manual one-command back-off after the sync PR merges. | No automatic rollback, only the printed command. An automatic back-off at session start. |

## Constraints

- **C1. Governance wins.** Each slice has a ticket, a Rex review and a per-PR human approval. The release PR keeps its approval gate.
- **C2. One slice, one ticket, one PR.** A bug found inside a slice is a step in that slice.
- **C3. Main stays release-only (AgDR-0007).** No candidate content reaches main before promotion.
- **C4. The stable channel does not change** for an ops repository that has not opted in.
- **C5. The anchor stays one line (AgDR-0032).** Its value is the exact tag that the framework tree matches.
- **C6. No macOS GitHub runners.** The macOS smoke runs on a local machine, as today.
- **C7. Clean room.** Records, docs and tickets name no outside product and no price.
- **C8. Gates are guardrails, not a security boundary.** The tree check and the release approval are the controls.
- **C9. Controlled technical writing** for every record, ticket and PR body.

## Reconcile against the code

Checked on 7 Dec 2026 against dev `ac699379`, main `fa691107` (v5.10.1) and the remote state. Each row says what exists and what is missing for the outcome.

### o1-rc-cut

Supported today:

- `/release` cuts `release/vX.Y.Z` from dev with the changelog section and the `Released-From` trailer.
- `bin/build-release-assets.sh` and `bin/stamp-packaging.sh` accept a tag with a hyphen. The archive build is repeatable: fixed file times, sorted input and `gzip -n`.
- The npm job in `release-cli.yml` already sends a version with a hyphen to the `next` dist-tag.
- The branch validators accept `release/vX.Y.Z-rcN`.
- `bin/extract-subpacks.sh` is idempotent and has a leak smoke test.

Missing:

- `/release` has no candidate mode.
- `auto-tag-on-release-pr-merge.yml` accepts only `vX.Y.Z` and tags only after a merge to main. It creates no pre-release.
- Only the auto-tag workflow calls `release-cli.yml`.
- `extract-subpacks-on-release.yml` has no `workflow_call` trigger. A tag that CI pushes starts no workflow. The last tag-push runs were v3.2.0 (17 Jun 2026) and a hand-pushed `v5.11.0-rc.1` (5 Nov 2026). That tag is gone from the remote.
- A fresh extraction at `ac699379` differs from the committed `marketplace/` bundle in 34 files.
- The validators use `-rcN` with no dot. D1 decides the form.
- No withdrawal procedure exists for a candidate.
- `docs/release-process.md` says "No `release/*` branches". The release skill uses `release/vX.Y.Z` branches, so that line is out of date.

### o2-promote-unchanged

Supported today:

- The squash merge, the `Released-From` trailer check, the ancestry guard and `/release-sync`.
- The repeatable archive build. Final assets can differ from candidate assets only in the version stamps.

Missing:

- A tree check between the final tag and the last candidate tag.
- A record of the promotion criteria in the release PR.
- A changelog rule for candidates (D4). `bin/release-changelog.sh` emits one `## [VERSION]` section.
- A link from the candidate pre-release to the final release.

### o3-update-to-rc

Supported today:

- `bin/update-files.sh` takes any `--base` and `--target` ref. It merges per file by owner class and keeps adopter-owned files.
- `.claude/settings.json` is shared and security-marked, so the engine merges it three ways and asks for confirmation of a local gate edit.
- The engine saves each local edit under `.claude/session/update-backup/`.
- The chain library walks per-pair scripts. `v5.10.1-to-v6.0.0.sh` exists.
- `/update` reconciles the Codex adapter and the opencode wrappers (steps 1d, 1e and 8d), the portfolio adapters, and the origin proof (step 8e).

Missing:

- `/update` targets only the newest tag on `upstream/main`, or `upstream/dev` with `--from-dev`. It has no explicit target.
- Step 8b sets `TARGET_VERSION` from the newest tag on `upstream/main`. With a candidate target, the anchor would get the stable tag.
- The engine writes the anchor only for a `vX.Y.Z` tag. For a candidate it prints "The target is not a release tag".
- `migration_current_version`, `migration_write_anchor`, `--from-version` and the engine's `semver()` reject a suffix.
- `sort -V` ranks `6.0.0-rc.1` above `6.0.0`. No shared version helper exists.
- No chain-base rule exists for a candidate anchor.
- The update steps live in the skill text. `test_update_from_dev.sh` and `test_update_codex_adapter_reconcile.sh` pin recipe text, not a script.
- `test_update_chain.sh` has 11 cases, all with core versions.
- No step checks the sub-pack bundles after an update.

### o4-back-off

Supported today:

- The engine computes a three-way merge for any base and target, so an older target works at file level.

Missing:

- `migration_chain` returns nothing for a backward walk, so a back-off runs no migration step.
- The migration contract has no revert script.
- No automatic restore exists for a failed run (D5).
- The `--from-dev` banner says "Revert with: git reset --hard origin/main". That is not a supported back-off.
- No test moves an ops repository in both directions.

### o5-rc-aware-signals

Supported today:

- `check-upstream-drift.sh` compares tags on `upstream/main` with tags on the fork's default branch.
- `apexyard --version` prints the anchor value. `apexyard doctor --drift` lists local edits.

Missing:

- The drift hook does not read the anchor. A fork after a per-file update has no tag in its history, so the hook falls back to the changelog.
- D4 keeps one final changelog section. A candidate tree therefore holds the final `## [X.Y.Z]` heading. The changelog fallback then reports the final release as absorbed.
- The drift hook and the chain library use `sort -V`.
- No channel setting exists. Doctor does not know candidates.

### o6-install-rc

Supported today:

- `install.sh --version` accepts a hyphen and builds the tag `v<version>`.
- The npm launcher pins its tag and passes `--ref <tag>` to `apexyard init`.
- `apexyard init --ref` clones the ref and writes the exact tag to the anchor.

Missing:

- The npm package is not on the registry (404 on 7 Dec 2026).
- The tap repository is empty.
- The v5.10.1 release has no assets. No install path has run on a real release yet.
- `apexyard init --ref vX.Y.Z-rc.N` writes a candidate anchor that the engine rejects later.

### o7-release-smoke-matrix

Supported today:

- `bin/release-smoke.sh` has install, upgrade and lifecycle stages on local test data.
- The workflow runs on release PRs and takes a `base_ref`.
- The base-lookup filter in `bin/release-smoke.sh:84` skips tags with a suffix.

Missing:

- The upgrade stage runs one direction only. It runs no chain, no adapter reconcile and no back-off.
- No stage covers older stable to candidate, or candidate to final.
- No trigger exists for a candidate tag, and no result goes on a pre-release.
- The install stage uses only the npm tarball. It does not run the curl installer.

## Order

1. o3, the update foundation. It needs D1 only. Without it, no ops repository can use a candidate through a supported path.
2. o1, the candidate cut. It needs D1 and D4.
3. o4, the back-off. It needs D5.
4. o7, the release smoke matrix. It reuses the update script from step 1.
5. o2, promotion. It needs D3 and D4.
6. o5, the signals. It needs D2.
7. o6, the install paths. It depends on the npm environment and the tap.

The first real candidate is `v6.0.0-rc.1`. It needs steps 1 and 2. Steps 3 and 4 should merge before the owner tests it in real use.

## First slice

The record is `docs/orbit/slices/slice-rc-update-path.json`. It is based on revision 1 and `reconciliation-plan-apexyard-release-candidates-20261207T060035Z`. The current scope is in that record.

On 7 Dec 2026, the owner adopted the Naqid changes through the approval menu. The record differs from the proposal in these points:

- The first build step moves the update steps into one script with no behaviour change. A test proves that the default path is unchanged.
- `/update`, `apexyard update` and the release smoke all run that script, so the slice claims ac3-9 fully.
- A test proves that a plain `/update` never selects a candidate. The slice claims ac3-1 in part. The D2 opt-in stays excluded.
- The build PR writes the ac3-8 migration-state design into AgDR-0340 before any ac3-8 code. The entry states what is stored, where, and how a changed script is detected.
- The slice does not claim ac3-6, because ac3-6 checks adapters and the slice does not claim ac3-5. The stable to candidate test stays in scope without adapter checks.

### Original proposal

- **Outcome:** o3-update-to-rc.
- **Objective:** an ops repository moves from a stable release to a named candidate through one supported update script, with tests.
- **Advances:** ac3-2, ac3-4, ac3-6, ac3-7, ac3-8 and ac3-9.
- **Included:** a shared version helper with candidate order, and candidate anchors in the chain library and the engine. Also the chain-base rule, the update script, `/update --to <tag>` and fixture tests.
- **Excluded:** the opt-in setting (D2), the release cut, the back-off, the drift banner and the install paths.
- **Ship route:** backward-compatible. The default `/update` path does not change.

## Ship plan: slice-rc-update-path

- Route: backward-compatible. `/update` without `--to` keeps its current target and behaviour. A candidate target is used only when the operator names it.
- Order: the build PR moves the update steps into the script first, with the parity test. Candidate support comes after that step.

## Proof

One bullet for each criterion. Record observed results in the Reconciliation evidence.

- ac1-1: `/release` candidate run log, and `git rev-parse <candidate>^{commit}` equal to the release branch tip.
- ac1-2: `gh release view <candidate> --json isPrerelease` returns true. `releases/latest` still names the stable tag.
- ac1-3: the asset list on the candidate pre-release.
- ac1-4: the extraction and leak smoke run for the candidate tag and for the next final tag.
- ac1-5: main, the stable tags, `dist-tags.latest` and the formula before and after a candidate cut.
- ac1-6: the PR that carries a fix, and the next candidate tag on a new commit.
- ac1-7: the changed sections of the release process document and the release skill.
- ac1-8: AgDR-0340 with each decision recorded and its date.
- ac2-1: a tag workflow run that passes on equal trees, and a test that fails on different trees.
- ac2-2: `git diff <candidate> <final> --stat` is empty. The asset diff shows only version stamps.
- ac2-3: the release PR body with one result for each D3 criterion.
- ac2-4: the final changelog section compared with the last candidate's notes.
- ac2-5: the candidate pre-release body links to the final release. The sync PR merged.
- ac3-1: a test that `/update` without a target or opt-in never selects a candidate.
- ac3-2: helper tests for candidate, final and older-release order. Anchor and engine tests with a candidate value.
- ac3-3: a fixture test with an adopter permission in `settings.json` and an adopter-owned file.
- ac3-4: a fixture test that checks the chain log and the anchor value.
- ac3-5: a fixture test with an installed Codex adapter, opencode wrappers and a declared portfolio adapter.
- ac3-6: the stable-to-candidate fixture test.
- ac3-7: the older-stable-to-candidate fixture test, with a migration log in version order.
- ac3-8: the candidate-to-candidate fixture test with one changed and one unchanged script.
- ac3-9: the three callers read the same script path. A test fails when a caller skips it.
- ac3-10: `diff -r` between the ops repository `marketplace/` and the candidate extraction.
- ac4-1: the stable-to-candidate-to-stable fixture test, with an adopter edit kept.
- ac4-2: the migration README contract and a test that runs a revert script.
- ac4-3: a fixture test that backs off, then updates to a candidate again.
- ac4-4: a fixture test that forces a failed step and checks the state and the message.
- ac4-5: the both-ways fixture test, comparing files, `settings.json`, hook wiring and the anchor.
- ac4-6: the candidate-to-final fixture test.
- ac4-7: the withdrawn-candidate fixture test.
- ac5-1: drift hook tests for a newer candidate, a final release and a withdrawal.
- ac5-2: a drift hook test for an ops repository that has not opted in.
- ac5-3: CLI tests for `--version` and `doctor` on a candidate anchor.
- ac5-4: a search that finds no `sort -V` version comparison outside the helper, and the helper tests.
- ac6-1: install tests for each path with a named candidate, checking the anchor.
- ac6-2: install tests with no version, and the npm job's dist-tag for a candidate.
- ac6-3: the formula on the tap after a candidate cut, and the getting-started section.
- ac7-1: the release smoke log with four update stages.
- ac7-2: the release smoke log with one install stage for each live install path.
- ac7-3: the release smoke run for a candidate tag and its result on the pre-release.
- ac7-4: the smoke log and the CI time in the slice PR.

## Dependencies

- me2resh/apexyard#2233 prepared v6.0.0 and is closed. v6.0.0 is not released yet. It ships first as `v6.0.0-rc.1`, after steps 1 and 2.
- v6.0.0 is the first release that runs `release-cli.yml`. A candidate gives that path its first real run.
- o6 depends on the npm publish environment and on a published tap.

## Answers to the open questions

1. Owner answer, 7 Dec 2026: v6.0.0 is the first candidate, as `v6.0.0-rc.1`. v6.0.0 waits for the candidate slices.
2. Owner answer, 7 Dec 2026: "sub-packs" in the update path means the framework-owned `marketplace/` bundle.
3. Not asked. The default is the recommendation: the account that opens release PRs today cuts a candidate, with the owner's approval in the UI. This default is not an owner decision.
