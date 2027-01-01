#!/bin/bash
# SessionStart hook: shows a one-line banner when a new tagged release
# exists on upstream me2resh/apexyard that the fork doesn't yet have.
#
# Tag-based drift (new in v1.1.0): small main commits (README typos, CI
# tweaks, docs-only PRs) do NOT fire the banner. Only a new upstream tag
# does. This keeps the signal actionable and avoids training fork owners
# to tune out the banner over time.
#
# Fallback: if upstream has NEVER been tagged (brand-new project, pre-
# release), or the fork has never merged any upstream tag, fall back to
# commit-count drift so newly-forked users still get useful guidance.
#
# Silent exit paths (no output, no error):
#   - Not a git repo
#   - No `upstream` remote configured (this is the upstream repo itself,
#     or the fork hasn't set up `upstream` yet — /setup reminds them)
#   - Fetch fails (offline, git hosting down, permission)
#   - Fork is up-to-date on the latest upstream tag
#   - No upstream tags AND no commit drift
#
# Banner emits only when there's something actionable: a new upstream tag
# the fork hasn't merged, OR (in fallback mode) commits behind main.
#
# Fetch caching: the hook hits the network at most once per 10 minutes per
# clone. A tight-loop of sessions (IDE restarts, `claude --resume`) doesn't
# hammer origin. Cache lives at .claude/session/last-upstream-fetch — session
# state, already gitignored.
#
# Runtime: < 200ms on cache hit, 1-3s on cache miss (depends on fetch latency).

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null)
if [ -z "$REPO_ROOT" ]; then
  exit 0
fi

cd "$REPO_ROOT" || exit 0

# Warn (never mutate) when an installed Codex adapter looks stale. SessionStart
# is a boot-time hook that runs on every session, so it must never write to
# the tree itself — reconciliation is a deliberate, explicit action owned by
# `/update` (via `bin/sync-codex-adapter.sh --reconcile-installed`) or a manual
# operator run. This hook only runs the generator's read-only
# `--check-installed` mode (no writes, ever) and prints a one-line advisory
# nudge on drift. The generator owns installation detection and is a silent
# no-op for uninstalled adapters. Startup stays advisory: warn on drift or
# failure, but never block the session or modify installed adapter files.
# Only the comparison cache under the gitignored .claude/session is written.
CODEX_RECONCILER="$REPO_ROOT/bin/sync-codex-adapter.sh"
HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=/dev/null
. "$HOOK_DIR/_lib-gh-timeout.sh"
if [ -f "$CODEX_RECONCILER" ]; then
  # shellcheck source=/dev/null
  . "$HOOK_DIR/_lib-adapter-check-cache.sh"
  adapter_check_cached
fi

# Bail if no upstream remote — either this IS the upstream repo, or the fork
# owner hasn't run `git remote add upstream …` yet. Either case: silent.
if ! git remote | grep -qx upstream; then
  exit 0
fi

# Default branch (usually `main`, sometimes `master`). Resolve from origin's HEAD.
DEFAULT_BRANCH=$(git symbolic-ref refs/remotes/origin/HEAD --short 2>/dev/null | sed 's|origin/||')
DEFAULT_BRANCH=${DEFAULT_BRANCH:-main}

# Fetch cache: skip the network call if we fetched within the last 10 minutes.
CACHE_DIR="${REPO_ROOT}/.claude/session"
CACHE_FILE="${CACHE_DIR}/last-upstream-fetch"
TTL_SECONDS=600
NOW=$(date +%s)

SHOULD_FETCH=1
if [ -f "$CACHE_FILE" ]; then
  LAST=$(cat "$CACHE_FILE" 2>/dev/null)
  if [ -n "$LAST" ] && [ "$((NOW - LAST))" -lt "$TTL_SECONDS" ]; then
    SHOULD_FETCH=0
  fi
fi

if [ "$SHOULD_FETCH" = "1" ]; then
  # A timed-out fetch leaves local release data usable. Retry next session.
  # Other fetch failures remain silent. Only success updates the fetch stamp.
  FETCH_RC=0
  GIT_TERMINAL_PROMPT=0 _apexyard_gh_watchdog 3 git fetch upstream --tags --prune-tags --quiet 2>/dev/null || FETCH_RC=$?
  if [ "$FETCH_RC" -eq 0 ]; then
    mkdir -p "$CACHE_DIR"
    echo "$NOW" > "$CACHE_FILE"
  elif [ "$FETCH_RC" -ne 124 ]; then
    exit 0
  fi
fi

# ---------------------------------------------------------------------------
# Helper: does the fork's CHANGELOG.md mention the given upstream version?
#
# Squash-merge breaks the `--merged main` tag-reachability check because a
# squash collapses upstream commits into a synthetic commit with no ancestor
# link to the upstream tag's target SHA. The CHANGELOG content survives the
# squash, so a `## [X.Y.Z]` heading on the fork's default branch is a
# reliable secondary signal that the release was absorbed.
#
# The heading has one of two forms. apexyard used the first form up to 3.2.0
# and uses the second form since v3.3.0 (#2345):
#   ## [1.1.0] — 2026-04-19
#   ## [v3.3.0] — 2026-06-22
# The tag can have a leading `v` too, so the function removes it and accepts
# both forms. It compares the version as plain text. A dot matches only a dot,
# and `[v1.1.0-rc1]` or `[v11.1.0]` does not count as v1.1.0.
#
# A missing CHANGELOG.md returns 1, and the banner appears.
#
# See AgDR-0008 + apexyard#106.
changelog_has_version() {
  local tag="$1"
  local version="${tag#v}"
  # `git show <branch>:CHANGELOG.md` fetches the file at the branch tip
  # without affecting the working tree. Falls back silently if the file
  # doesn't exist on that branch.
  git show "${DEFAULT_BRANCH}:CHANGELOG.md" 2>/dev/null \
    | awk -v plain="[${version}]" -v prefixed="[v${version}]" '
        /^##[ \t]/ && (index($2, plain) == 1 || index($2, prefixed) == 1) { found = 1; exit }
        END { exit !found }
      '
}

# ---------------------------------------------------------------------------
# Tag-based drift (primary signal)
# ---------------------------------------------------------------------------
# Latest upstream tag reachable from upstream's default branch, sorted by
# semver descending. We use --merged upstream/<branch> so a tag on a release
# branch we haven't fetched doesn't count.
UPSTREAM_TAG=$(git tag --list --sort=-v:refname --merged "upstream/${DEFAULT_BRANCH}" 2>/dev/null | head -n 1)

# Latest tag the fork has actually merged into its default branch. If the
# fork is up to date on v1.0.0 and upstream is now on v1.1.0, LOCAL_TAG is
# v1.0.0 and UPSTREAM_TAG is v1.1.0.
LOCAL_TAG=$(git tag --list --sort=-v:refname --merged "${DEFAULT_BRANCH}" 2>/dev/null | head -n 1)

if [ -n "$UPSTREAM_TAG" ]; then
  # Upstream has at least one tag. Steady-state path.

  if [ -z "$LOCAL_TAG" ]; then
    # Fork has never merged any tag (tag-reachable). Fall back to the
    # CHANGELOG check — squash-merged sync PRs leave no reachable tag but
    # do absorb the release-notes content.
    if changelog_has_version "$UPSTREAM_TAG"; then
      exit 0
    fi
    # Genuinely behind. First release sync is due.
    cat <<MSG
ApexYard: ${UPSTREAM_TAG} available. Run /update to sync.
MSG
    exit 0
  fi

  if [ "$UPSTREAM_TAG" = "$LOCAL_TAG" ]; then
    # Same release. Silent even if upstream/main has unreleased commits.
    exit 0
  fi

  # Both tags exist and differ. Decide which is newer by semver. Naive `!=`
  # would fire when a fork owner tagged their own main past upstream (e.g.
  # a private v2.0.0-acme on the fork while upstream is still v1.1.0), which
  # would nag them about an older upstream release they don't want.
  # `sort -V` does a version-aware sort; the last line is the newer tag.
  NEWER=$(printf '%s\n%s\n' "$UPSTREAM_TAG" "$LOCAL_TAG" | sort -V | tail -n 1)

  if [ "$NEWER" = "$UPSTREAM_TAG" ]; then
    # Upstream looks strictly newer by tag. Before nagging, check the
    # CHANGELOG fallback — the fork might have squash-merged the release
    # without inheriting the tag SHA reachability.
    if changelog_has_version "$UPSTREAM_TAG"; then
      exit 0
    fi
    # Genuinely behind.
    cat <<MSG
ApexYard: ${UPSTREAM_TAG} available. Run /update to sync.
MSG
  fi
  # Local is strictly newer (fork has its own tag ahead of upstream's
  # latest release). Silent — not our business.
  exit 0
fi

# ---------------------------------------------------------------------------
# Fallback: no upstream tags at all.
# ---------------------------------------------------------------------------
# Honour the old commit-count behaviour so a freshly-forked project without
# any tag history still gets a useful banner. Once upstream cuts its first
# tag, subsequent sessions flow through the tag-based path above.
BEHIND=$(git rev-list --count "${DEFAULT_BRANCH}..upstream/${DEFAULT_BRANCH}" 2>/dev/null)

if [ -z "$BEHIND" ] || [ "$BEHIND" = "0" ]; then
  exit 0
fi

if [ "$BEHIND" = "1" ]; then
  SUFFIX="commit"
else
  SUFFIX="commits"
fi

cat <<MSG
ApexYard: ${BEHIND} ${SUFFIX} behind upstream/${DEFAULT_BRANCH} (no tags yet). Run /update to sync.
MSG

exit 0
