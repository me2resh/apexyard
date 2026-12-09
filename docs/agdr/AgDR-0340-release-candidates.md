---
id: AgDR-0340
timestamp: 2026-12-07T05:12:00Z
agent: claude (Hisham, Tech Lead)
model: claude-opus-5-5
trigger: user-prompt
status: accepted
category: architecture
---

# Release candidates before every framework release

> To test each release first, the owner chose candidate tags on the release branch and promotion with an identical tree, accepting a longer cycle.

## Context

The owner gave this brief on 7 Dec 2026:

> "we want to have a release candidate process too so we can test it before we do actual release. and path to update to it with all what is needed".

The owner decided two points on the same day:

1. Release candidates come before every real release. Each release is cut first as a candidate, tested in real projects, then promoted to the final release without a rebuild of the content.
2. Ops repositories need a supported way to update to a candidate and to back off it. That path runs every migration the candidate needs: the update chain (AgDR-0032), hooks, the settings merge, the Codex adapter reconcile and the sub-packs.

In this record, a **candidate** is a release candidate. A **final release** is the release that a candidate promotes to. The **stable channel** is the set of final releases.

These facts come from dev `ac699379` and the remote state on 7 Dec 2026:

- The release flow cuts `release/vX.Y.Z` from dev, squash-merges it to main, and tags the squash commit (AgDR-0007, AgDR-0076). No candidate step exists.
- `auto-tag-on-release-pr-merge.yml` accepts only `^v[0-9]+\.[0-9]+\.[0-9]+$`. It then calls `release-cli.yml` for the CLI assets.
- `bin/release-smoke.sh` runs on release PRs. Its upgrade stage runs the file update engine in one direction only. It runs no migration chain, no adapter reconcile and no back-off.
- `/update` targets the newest tag on `upstream/main`, or `upstream/dev` with the hidden `--from-dev` flag. `--from-dev` skips the migration chain and leaves the anchor unchanged.
- The anchor, the chain library and `bin/update-files.sh` accept only `vMAJOR.MINOR.PATCH`. `_lib-migration-chain.sh` states that candidate suffixes are out of scope.
- `sort -V` ranks `6.0.0-rc.1` after `6.0.0` on the test machine. The drift hook and the chain library use `sort -V` for version order.
- The npm publish job already sends a version with a hyphen to the `next` dist-tag. The branch validators accept `release/vX.Y.Z-rcN` with no dot.
- The v5.10.1 release has no assets, because `release-cli.yml` came later. The npm package is not on the registry. The tap repository is empty. Thus v6.0.0 is the first release that runs the CLI asset path.
- `extract-subpacks-on-release.yml` starts on a tag push. A tag that CI pushes with `GITHUB_TOKEN` starts no workflow. The last push runs were for v3.2.0 on 17 Jun 2026 and for a hand-pushed `v5.11.0-rc.1` tag on 5 Nov 2026. That tag is no longer on the remote.
- `marketplace/**` is framework-owned, so the update engine copies it into each ops repository. A fresh extraction at `ac699379` differs from the committed bundle in 34 files.

## Options Considered

The main choice is where a candidate lives and how promotion keeps the content.

| Option | Pros | Cons |
|--------|------|------|
| A. Tag each candidate on the release branch tip. Promote with the squash merge of the same branch. Check that the final tree equals the last candidate tree. | Main stays release-only (AgDR-0007). Each candidate is an immutable tag. The tree check proves "no rebuild". Stable users do not see the candidate, because the tag is not on main. | The final tag is on a new commit with the same tree, not on the candidate commit. The release branch stays open during the test period. |
| B. Merge the candidate to main and tag it there. Add the final tag to the same commit at promotion. | One commit carries both tags. No tree check is necessary. | Main carries untested content. The drift hook reads tags on main, so stable users see the candidate. This reverses AgDR-0007. |
| C. Keep a long-lived `rc` branch as a separate channel. | Adopters follow one branch name. | The branch moves, so a candidate has no fixed identity. It adds one more sync branch and more divergence. |
| D. Use `/update --from-dev` as the test path. | It exists today. | Dev moves. The path skips migrations and the anchor. The owner cannot promote what the test ran. |

## Decision

Chosen: **Option A**, because it keeps main release-only, gives each candidate a fixed identity and proves the content with a tree check. The owner accepted this record on 7 Dec 2026. The owner also decided D1 to D5 below.

### Cut

1. `/release` gets a candidate mode. It cuts `release/vX.Y.Z` from dev as today, with the `Released-From` trailer and the changelog section.
2. CI tags the release branch tip with the candidate tag (D1). The tag never moves.
3. CI creates a GitHub pre-release for the candidate. The latest stable release stays "latest".
4. CI calls `release-cli.yml` for the candidate tag. The npm job publishes to `next` only.
5. The release branch commits a fresh sub-pack extraction before the tag. CI runs the leak smoke test for the candidate tag. The extraction workflow gets a `workflow_call` trigger, so the final release also runs it.
6. The release PR stays a draft during the test period.

### Fix and next candidate

A fix lands on dev through a normal PR. Dev then merges into the release branch, with no force push. The next candidate number tags the new tip. A withdrawn candidate keeps its tag, and its pre-release says "withdrawn".

### Promote

1. The owner checks the promotion criteria (D3) and records the result in the release PR.
2. The release PR merges as today. The tag workflow checks that `vX.Y.Z^{tree}` equals the last candidate's tree. The workflow fails closed when the trees differ.
3. `release-cli.yml` builds the final assets from the same tree. Only the version stamp differs.
4. `/release-sync` runs as today.

### Update path

`/update` gets an explicit target (`--to <tag>`) and the D2 opt-in. The same steps run in both directions:

1. The file update engine runs with base = the anchor tag and target = the new tag. It updates framework files and hooks. It merges `.claude/settings.json` three ways with the security confirmation. It keeps every adopter-owned file.
2. The migration chain runs to the target's core version. For a candidate anchor, the chain base is the `from` side of the pair in the candidate tree whose `to` side is the candidate's core version. This rule also covers a withdrawn candidate.
3. Between two candidates of one version, the chain runs the last pair again only when its script changed. The script contract already requires idempotent scripts.
4. The anchor gets the exact target tag. The engine needs the exact tree as its next base.
5. The update reconciles the Codex adapter, the opencode command wrappers and the declared portfolio adapters. It records the origin proof as today.
6. A self-check runs: hooks parse, the hook wiring is present and `apexyard doctor` exits 0 or 1.

A back-off uses the same steps with the stable tag as the target. Forward migrations do not reverse by default. Each migration that a candidate adds must be safe to leave applied, or it ships a revert script. The back-off runs the revert scripts.

The orchestration moves from the skill text into one script. `/update`, `apexyard update` and the release smoke then run the same steps, and tests can run both directions.

### Update: migration state (ac3-8, 7 Dec 2026)

The update stores each completed migration pair and its script hash in
`.claude/migration-state.tsv` in the ops repository.
A script hash identifies the exact script content.
The file contains one pair name and one content hash per line, separated by a tab.
The update uses the repository content-hash command to calculate each hash.

This file is adopter-owned state. The operator commits it with the version anchor.
It survives a session cleanup and a sync merge.
The version anchor stays one line and keeps its existing purpose.
A session file would lose the evidence between update runs.
A local configuration key would not travel with the sync branch.

Before each migration, the update compares the current script hash with the stored hash.
A matching hash prevents a second run.
A different hash, or a missing entry for a required pair, causes the update to offer the script again.
The update records a hash only after the script exits zero.
It writes the state through a temporary file and a rename.
A skipped or failed script does not receive a completion entry.

For a candidate anchor, resolve the base pair from the anchor tree before the file update.
Use the pair whose destination equals the candidate core version.
Use its source version as the chain base, even when the candidate is withdrawn.
After the file update, compare the required scripts with the saved completion entries.
For an older candidate without state, compare with its anchor tree.
An unchanged script from that tree counts as complete.
A changed script runs again.
This compatibility rule applies only to scripts that end at or before the candidate core version.

The default stable update keeps its existing migration choices.
The new state file records successful scripts for later candidate comparisons.
This slice does not add a revert script or a back-off path.

### Version order

One shared helper compares versions with semantic-versioning precedence. A candidate ranks below its final release. The drift hook, the chain library, the engine, the CLI and the workflows use the helper instead of `sort -V`.

### Owner decisions

The owner decided D1 to D5 on 7 Dec 2026, through the approval menu. Each decision is the recommended default.

| ID | Question | Options | Owner decision |
|----|----------|---------|----------------|
| D1 | Tag and channel naming | (a) `vX.Y.Z-rc.N` tags with GitHub pre-releases. (b) `vX.Y.Z-rcN` with no dot, which the branch validators accept today. (c) A separate channel branch or remote. | (a): `vX.Y.Z-rc.N` tags, published as GitHub pre-releases. The dot makes `rc.10` rank after `rc.9` under semantic versioning. Align the validators to the dot form. |
| D2 | Who gets candidates | (a) Opt-in for each ops repository, through an adopter-owned channel setting or an explicit `--to`. (b) The owner's ops repositories automatically. (c) A banner for everyone, with an opt-in install. | (a): opt-in for each ops repository, through the channel setting or an explicit `--to`. The owner opts in his own ops repositories once. No framework file names a private repository. |
| D3 | Promotion criteria | (a) Light: release smoke green and 24 hours on one ops repository. (b) Standard: the list below. (c) Heavy: 7 days on three ops repositories. | (b): the standard set in the list below. |
| D4 | Changelog | (a) One final section, written at the first candidate and updated for each candidate. Per-candidate notes go in the pre-release body. (b) A changelog section for each candidate, merged at promotion. (c) Keep both. | (a): one final section, written at rc.1 and updated for each candidate. Option (b) changes the tree at promotion and breaks the tree check. The section date is the cut date of the last candidate. |
| D5 | Rollback | (a) No automatic rollback. The update prints the back-off command. (b) Automatic restore inside the failed run, and a manual one-command back-off after the sync PR merges. (c) Automatic back-off at session start when a check fails. | (b): automatic restore inside a failed run, and a one-command manual back-off. A failed run leaves the last good state and no sync branch. A background downgrade would change governance files without a yes. |

D3 option (b), the standard promotion criteria that the owner chose:

1. The last candidate runs for at least 72 hours. A new candidate starts the 72 hours again.
2. At least two real ops repositories run the last candidate. One uses split-portfolio mode. One has an installed Codex adapter.
3. Each of these repositories updates from stable to the candidate through `/update`. One of them also does a back-off and returns to the candidate.
4. The release smoke passes in CI, and a manual macOS run passes, at the candidate tag.
5. The hook test suite passes in each repository. `apexyard doctor` exits 0 or 1 in each repository.
6. The cross-harness regression has no high-severity failure.
7. No issue with the `rc-blocker` label is open.

### Other answers

The owner answered these questions on 7 Dec 2026:

1. v6.0.0 is the first candidate, as `v6.0.0-rc.1`. v6.0.0 waits for the candidate slices.
2. "Sub-packs" in the update path means the framework-owned `marketplace/` bundle.

The owner was not asked which account cuts a candidate. The default is the recommendation: the account that opens release PRs today, with the owner's approval in the UI. This default is not an owner decision.

## Consequences

- The release flow gets one more step and a test period. Each release takes at least the D3 period longer.
- Main stays release-only. Stable users see no candidate, because candidate tags are not on main.
- The tree check makes "no rebuild" a fail-closed gate. A hotfix on main that dev does not carry now stops a promotion, which is the correct result.
- The anchor format changes from `vX.Y.Z` to `vX.Y.Z` or `vX.Y.Z-rc.N`. An older `/update` refuses a candidate anchor. Only an opted-in repository can get that anchor, so the risk is small.
- The migration contract gains one rule: a candidate's migration is safe to leave applied, or it ships a revert script.
- The sub-pack extraction runs for each final release again. Today a CI tag push does not start it.
- The candidate path gives the CLI asset, npm and installer path its first real run before v6.0.0 ships.
- v6.0.0 does not ship until the update-foundation slice and the candidate-cut slice merge and `v6.0.0-rc.1` passes D3.
- This record does not change the managed-project flow. Managed projects stay trunk-based.

## Artifacts

- Initiative: `docs/orbit/plans/plan-apexyard-release-candidates.r1.json`
- Notes, interview and reconcile: `docs/orbit/plans/plan-apexyard-release-candidates.notes.md`
- Related: AgDR-0007, AgDR-0032, AgDR-0076, AgDR-0094, AgDR-0274, AgDR-0275, AgDR-0276, AgDR-0300
