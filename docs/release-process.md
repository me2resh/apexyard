# apexyard release process

ApexYard uses a **release-cut** branch model for the framework repository. This document explains the release steps and the checks behind them. The `/release` skill at `.claude/skills/release/SKILL.md` automates most of the work; this page is the manual fallback and the reference for how the process fits together.

**Framework only.** This model applies to `me2resh/apexyard`, not to managed projects. Managed projects remain trunk-based and merge PRs to `main`; only the framework uses `dev`, `main`, and release tags. See `docs/multi-project.md` for the reason.

Decision records: [`docs/agdr/AgDR-0007-release-cut-branch-model.md`](agdr/AgDR-0007-release-cut-branch-model.md) · [`docs/agdr/AgDR-0076-release-automation.md`](agdr/AgDR-0076-release-automation.md).

## Branch model

```
dev  ──●──●──●──●──●──●──────●──●──────●──●──────  (daily work; PRs land here)
        \                    /          /
         \                  /          /
main ─────●────────────────●──────────●──────────────  (released only; tagged on each merge)
          v1.1.0           v1.2.0    v1.2.1
```

- **`dev`**: every feature/fix/chore PR targets here. All hooks + review gates apply unchanged.
- **`main`**: only receives merges from `dev`, via release PRs. Every merge to `main` gets a semver tag. Direct pushes blocked by `block-main-push.sh`.
- Releases are `dev → main` squash-merges, tagged `vX.Y.Z` automatically by CI after merge.
- No `release/*` branches (no stabilisation window needed for docs+hooks).
- No `hotfix/*` branches (no multi-version support; forks always run latest).

## When to cut a release

Use judgment. Cut a release when `dev` contains a meaningful batch that adopters should receive. These are guidelines:

- **Patch (`vX.Y.Z+1`)**: bug fixes only. Cut whenever there are ≥ 1 fix and adopters would benefit.
- **Minor (`vX.Y+1.0`)**: new features (additive). Cut every 1–2 weeks if there has been net-new feature work.
- **Major (`vX+1.0.0`)**: breaking changes. Coordinate with adopters first; release notes call out migrations.

Before cutting a release, run and review the cross-harness regression: `bin/quality-regression.sh --harness all` (see `docs/quality-regression/README.md`). A high-severity failure on any supported harness that ran stops the release until a fix corrects the failure. Record the result in `docs/quality-regression/runs/<date>/README.md`.

If `dev` is ahead and nothing has broken, you can wait. Adopters stay on the previous tag, and the drift banner tells them about the new tag after release.

## Release smoke before the cut

The [Release smoke workflow](../.github/workflows/release-smoke.yml) runs on every release PR into `main`.
It uses the latest release tag on `main` as the upgrade base.
To run it on another PR, add the `release-smoke` label.
To choose another base, run the workflow by hand and set `base_ref`.
Run `bash bin/release-smoke.sh all` once on macOS at the same candidate.
Link the workflow log and the macOS log in the release PR.
Stop the release if either run fails.
The upgrade stage uses `bin/update-files.sh`, the file update engine used by `/update`.
The GitHub CLI uses local test data. The smoke creates no GitHub repository.

## Cutting a release: happy path (automated)

Run `/release` for the full guided, automated flow:

```
/release             # auto-detect bump from conventional commits
/release v1.2.0      # explicit version
/release --dry-run   # preview changelog + PR body without writing any files
```

The skill:

1. Pre-flights the repo (clean tree, dev branch, non-empty delta)
2. Auto-detects the semver bump from conventional commits (or accepts explicit version)
3. Calls `bin/release-changelog.sh` to generate the CHANGELOG section (independently testable helper). A `Closes #N` line appears only when the real PR body (fetched via `gh pr view`) closes `#N`. On a fetch failure, the script falls back to a scoped-title close and warns (AgDR-0197 / #1490)
4. Lists every line the release tip removes from `main` via `bin/release-list-removed-lines.sh`. Asks before continuing when the list is non-empty (#1490)
5. Shows the draft for review / editing
6. Writes `CHANGELOG.md` (prepends the new section)
7. Creates the release branch `release/vX.Y.Z` from dev, commits, and pushes
8. Opens the release PR (dev→main) with the CHANGELOG section as body
9. Stops at PR creation: CEO approval gate remains the sole human gate

After the PR merges, the `auto-tag-on-release-pr-merge.yml` CI workflow fires and:

- Tags the squash commit on `main` (using `github.sha`: always the correct commit, never the branch HEAD)
- Runs the ancestry guard (`git merge-base --is-ancestor <sha> main`)
- Creates a GitHub Release entry from the CHANGELOG section in the PR body. Uses the same job: a tag pushed via GITHUB_TOKEN does not trigger a secondary release workflow
- Starts `release-cli.yml` for the new tag as its own run. See [CLI assets and npm publish](#cli-assets-and-npm-publish)

Then run `/release-sync vX.Y.Z` to sync main→dev and prevent squash-divergence accumulation. The skill merges main into dev with a plain merge, not a blind `-X ours`. It stops and asks on every conflict, including one caused only by the release squash commit. See `.claude/skills/release-sync/SKILL.md` § "Merge main with a plain merge" and AgDR-0170.

## Local conformance evidence before merge

Before the release PR merges, the owner records local pi and codex conformance evidence.
First, confirm that each provider's terms allow scripted use of a subscription login.
This document does not confirm that permission.
Until that check is complete, use dedicated API keys with spending caps, or record the step as not run.

1. Install the agent CLIs and their ApexYard adapters on a local machine.
2. Run one gated turn with each CLI in a scratch repository, as described in [Conformance CI](conformance-ci.md).
3. Save each turn's transcript.
4. Confirm that `git diff --cached --name-only` returns no files in each scratch repository.
5. Run `bin/conformance-assert-block-message.sh --check <transcript>` for each transcript.
6. Paste each result into the release PR as evidence.

Record the CLI versions, the assertion exit codes, and any step that did not run.
Pi and codex have no daily scheduled check, so this release step detects adapter drift for those harnesses.
The optional CI release tier still uses fail-closed API credentials and the `CONFORMANCE_ON_RELEASE` variable.

## Cutting a release: manual steps (fallback)

If `/release` is unavailable or if you need to debug a release, run the steps manually:

```bash
# 1. Verify pre-conditions
git fetch upstream
git rev-parse upstream/main upstream/dev    # both should resolve
git log upstream/main..upstream/dev --oneline | head    # should be non-empty

# 2. Pick the version
PREV_TAG=$(git describe --tags --abbrev=0 upstream/main)
# e.g. PREV_TAG=v3.2.0, so next is v3.3.0 (minor bump because of feat: commits)
VERSION=v3.3.0

# 3. Generate the CHANGELOG section: capture stderr too: it carries the
#    exact commit range the script used (trailer-anchored, or the #737
#    sync-boundary fallback). The count-mismatch guard below needs it (#1002)
#   : DO NOT substitute `git rev-list --count upstream/main..upstream/dev`;
#    under the release-cut squash model that range only ever grows and always
#    false-positives the guard (v5.2.0 cut: 402 raw commits vs. ~1 real entry).
PREV_TAG="$PREV_TAG" HEAD_REF="upstream/dev" VERSION="$VERSION" DATE="$(date +%F)" \
  bash bin/release-changelog.sh > /tmp/changelog-section.md 2>/tmp/release-changelog-range.txt
LOG_RANGE=$(grep -oE 'RELEASE_CHANGELOG_RANGE=.*' /tmp/release-changelog-range.txt | cut -d= -f2-)
# Review and edit /tmp/changelog-section.md

# #1017: fail CLOSED on a missing/unparseable range instead of letting an
# empty $LOG_RANGE silently flow into `git rev-list --count ""` below (its
# stderr never reaches $RAW_COUNT, so the guard would otherwise read a
# "0 commits" pass: AgDR-0104: a gate that can't evaluate its precondition
# must block, not allow).
if [ -z "$LOG_RANGE" ]; then
  echo "ERROR: RELEASE_CHANGELOG_RANGE missing from /tmp/release-changelog-range.txt: the count-mismatch guard has nothing to check. Do not proceed." >&2
  exit 1
fi
RAW_COUNT=$(git rev-list --count "$LOG_RANGE") || {
  echo "ERROR: 'git rev-list --count $LOG_RANGE' failed: cannot evaluate the count-mismatch guard. Do not proceed." >&2
  exit 1
}
ENTRY_COUNT=$(grep -E '^- ' /tmp/changelog-section.md | grep -vcE '^- Closes ' || true)
[ -n "$ENTRY_COUNT" ] || ENTRY_COUNT=0
GAP=$(( RAW_COUNT - ENTRY_COUNT ))
if [ "$GAP" -gt 5 ]; then
  # #1017: RAW_COUNT and ENTRY_COUNT both derive from $LOG_RANGE now, so this
  # gap means commits genuinely inside the range aren't classifying into
  # changelog entries: not a truncated range (that failure mode is closed at
  # the trailer-anchoring source; see AgDR-0094 and step 7b below).
  echo "WARNING: $LOG_RANGE has $RAW_COUNT commits but the changelog lists only $ENTRY_COUNT entries (some commits inside the range didn't classify into an entry)." >&2
fi

# 4. Prepend to CHANGELOG.md
cat /tmp/changelog-section.md CHANGELOG.md > /tmp/cl_new.md
mv /tmp/cl_new.md CHANGELOG.md

# 5. Cut release branch from dev: the Released-From trailer goes in THIS
#    commit message, as its own final paragraph. It is the sole commit on
#    the branch, so it is what a squash merge carries forward (see step 7).
DEV_SHA=$(git rev-parse upstream/dev)
git checkout -b "release/$VERSION" upstream/dev
git add CHANGELOG.md
git commit -m "chore: release $VERSION

Refs #<release-ticket>

Released-From: $DEV_SHA"
git push upstream "release/$VERSION"

# 6. Open release PR: the PR body ALSO carries the trailer as its own final
#    line (human visibility on the PR page), matching the commit above.
gh pr create \
  --repo me2resh/apexyard \
  --base main \
  --head "release/$VERSION" \
  --title "release(#<ticket>): $VERSION" \
  --body-file /tmp/release-pr-body.md
# Add <!-- multi-close: approved --> to the body

# 7. Run normal review flow on the PR
#    - /code-review
#    - /approve-merge <pr>
#    - Merge with an EXPLICIT subject + body: never a bare `gh pr merge
#      --squash` (#1004). This repo has squash_merge_commit_message=
#      COMMIT_MESSAGES, which builds the squash body from the branch's own
#      commits, not the PR body: so relying on the PR body alone silently
#      drops the trailer. Passing --body-file guarantees the merged commit
#      matches exactly what was reviewed, independent of that repo setting:
gh pr merge <pr> --repo me2resh/apexyard --squash \
  --subject "release(#<ticket>): $VERSION" \
  --body-file /tmp/release-pr-body.md

# 7b. Verify the trailer landed: do not skip, do not proceed to step 9 if empty:
git fetch upstream main
TRAILER=$(git log -1 --pretty=format:'%(trailers:key=Released-From,valueonly)' upstream/main)
[ -n "$TRAILER" ] || { echo "ERROR: Released-From trailer missing on main." >&2; exit 1; }

# 8. After merge: CI auto-tags (auto-tag-on-release-pr-merge.yml)
#    If CI fails, tag manually:
git fetch upstream main
git tag "$VERSION" upstream/main
if ! git merge-base --is-ancestor "$VERSION" upstream/main; then
  echo "ERROR: tag is mis-placed" >&2; exit 1
fi
# Use --tags not the bare tag name (avoids branch-name validator hook misfiring)
git push upstream --tags
#    Then start the CLI release run and approve npm-publish in it:
gh workflow run release-cli.yml --repo me2resh/apexyard --ref "$VERSION" -f tag="$VERSION"

# 9. Run release-sync
# /release-sync $VERSION
```

## After the release

Do these steps after `/release-sync` merges. They are advisory. No hook enforces them.

1. Update the README contributor credits for new PR authors and new issue authors since the previous release.
2. Comment on each closed issue that an outside reporter opened. Name the version, link the release, and thank the reporter.
3. Add a "Thanks" section to the GitHub release notes. Name the same reporters.
4. Update the website through the site's own sync process (`me2resh/apexyard-site`, plan `plan-release-sync`).

## Release PR caveats

The release PR's body legitimately contains many `Closes #N` references: every ticket that landed on `dev` since the last release. The single-Closes-per-PR check from #114 will block the open. Add the skip marker to the body:

```
<!-- multi-close: approved -->
```

The marker is grep-able on purpose; release PRs are exactly the umbrella case it serves.

## Auto-tag workflow

The `.github/workflows/auto-tag-on-release-pr-merge.yml` workflow fires when any PR with a `release/v*` head branch merges to `main`. It:

- Extracts the version from the head branch name
- Uses `github.sha` (the squash commit SHA): always the correct commit, never the release-branch HEAD (which the squash discarded)
- Runs `git merge-base --is-ancestor <sha> main` before tagging
- Tags and pushes with `git push origin --tags` (not the bare tag name: avoids the branch-name validator hook misfiring)
- Creates a GitHub Release entry in the same job. A tag pushed via GITHUB_TOKEN does not trigger a secondary release workflow (confirmed in a private downstream project)

- Starts `release-cli.yml` for the new tag with `gh workflow run`. The `cli-assets` job has `actions: write` only. It does not wait for the npm approval

This closes the v2.3.0 incident where the tag pointed to the release-branch HEAD rather than the squash commit.

## CLI assets and npm publish

The auto-tag workflow starts `release-cli.yml` as a separate run:

```bash
gh workflow run release-cli.yml --repo me2resh/apexyard --ref vX.Y.Z -f tag=vX.Y.Z
```

A `workflow_dispatch` from `GITHUB_TOKEN` starts a run. The job summary of the auto-tag run links to the new run.

Do not call `release-cli.yml` with `uses:`. A called workflow runs inside the caller's run, and its OIDC token names the caller workflow. npm trusted publishing then refuses the publish. In v6.0.0, the `npm-publish` job skipped on that path (#2280).

The `release-cli.yml` run has two jobs:

1. `release` builds the CLI assets and packs and tests the `create-apexyard` tarball. It uploads only the assets that the release does not have yet. A re-run keeps the asset IDs and download counts.
2. `npm-publish` waits for the `npm-publish` environment approval. This is the one owner approval in the flow. After the approval, the job:
   - skips with a notice if `create-apexyard@X.Y.Z` is already on npm
   - downloads the release tarball and checks its SHA-256 against the tarball that the `release` job tested
   - publishes through npm trusted publishing (OIDC) with provenance. It uses no npm token

npm trusts the workflow `release-cli.yml` and the environment `npm-publish` in `me2resh/apexyard`. The repository variable `NPM_TRUSTED_PUBLISHING` must be `true`. Otherwise the job skips the publish with a notice.

To approve: open the `release-cli.yml` run for the tag, select **Review deployments**, select `npm-publish`, and approve.

To run again for an existing tag, use the same `gh workflow run` command. The run uploads no duplicate assets and does not publish an existing npm version again.

A golden-path copy lives at `golden-paths/pipelines/auto-tag-on-release-pr-merge.yml` for adopters who want the same pattern on managed projects.

## Changelog generation

The `bin/release-changelog.sh` helper encapsulates the changelog-from-commits logic:

```bash
PREV_TAG=v3.2.0 HEAD_REF=upstream/dev VERSION=v3.3.0 DATE=$(date +%F) \
  bash bin/release-changelog.sh
```

Input: `PREV_TAG`, `HEAD_REF`, `VERSION`, `DATE` env vars.
Optional: `RELEASE_GH` (default `gh`), `REPO_REMOTE`, `PR_LOOKUP_REPO`, `PR_LOOKUP_TIMEOUT` (default 10) for the PR-body close check (AgDR-0197 / AgDR-0208).
Output: markdown CHANGELOG section to stdout.
Never writes files; callers decide where to write the output.
If `CHANGELOG.md` already contains the target version, use that section as the edited draft.
Compare its PR references with the generated draft.
Replace the existing section instead of prepending a duplicate.
Tests: `.claude/hooks/tests/test_release_changelog.sh`.

## Drift banner behaviour

After a release tag push, every fork's `check-upstream-drift.sh` hook (tag-based since v1.1.0) prints a banner on next session:

```
ApexYard: v1.2.0 available. Run /update to sync.
```

`/update` pulls `upstream/main` into the fork's main, which now contains only the released content.

## Hotfix path (not implemented; revisit if needed)

apexyard does NOT have a hotfix flow today. If a critical bug ships in `vX.Y.Z` and adopters need a fix without waiting for the next normal release, the workaround:

1. Cut a normal `dev → main` release with only the fix (a `vX.Y.Z+1` patch).
2. Release within hours rather than days; cadence is the only difference.

If multi-version maintenance becomes a real need (e.g. some adopters cannot upgrade past `v1.x.x`), revisit AgDR-0007 with a new options table. Full git flow's `hotfix/*` and `support/*` patterns become relevant.

## Branch protection (manual GitHub setting)

For maintainers of `me2resh/apexyard`, configure GitHub branch protection on `main`:

- Require pull request before merging
- Require approvals: 1
- Dismiss stale approvals after new commit pushes
- Require status checks to pass before merging (markdownlint, lychee, shellcheck, Verify Ticket ID)
- Restrict who can push to matching branches (only repo admins, for the rare manual tag-fix case)

Branch protection on `dev` matches the prior `main` setup: required reviews + required checks.

## Related

- `AgDR-0007`: the original release-cut branch model decision record
- `AgDR-0076`: the release-automation design record
- `AgDR-0170`: the decision to replace `-X ours` with a plain merge that stops and asks on every conflict in `/release-sync`. The decision also adds a behind-base check to `/approve-merge`
- `AgDR-0197`: close changelog issues only from the PR body via `gh pr view` (scoped-title fallback + warning on fetch failure). Also list lines a release removes from main (#1490)
- `.claude/skills/release/SKILL.md`: the automated flow (this doc is the manual fallback)
- `bin/release-changelog.sh`: the changelog generation helper
- `bin/release-list-removed-lines.sh`: lists lines the release tip deletes from main
- `.github/workflows/auto-tag-on-release-pr-merge.yml`: the auto-tag CI workflow
- `golden-paths/pipelines/auto-tag-on-release-pr-merge.yml`: the reusable golden-path copy
- `.claude/skills/update/SKILL.md`: the inverse skill, for adopters pulling new releases
- `.claude/skills/release-sync/SKILL.md`: the mandatory main→dev sync after every release
- `docs/multi-project.md § "Upgrades: pulling from upstream"`: adopter side of the relationship
