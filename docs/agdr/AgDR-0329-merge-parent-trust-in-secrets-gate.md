---
id: AgDR-0329
timestamp: 2026-12-01T18:00:00Z
agent: platform-engineer
model: claude-opus-5-5
session: gh-2169
trigger: user-prompt
status: executed
category: security
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Merge-parent trust in the secrets gate

> In the context of the commit-time secrets gate, facing merges that bring in secret-shaped fixture lines from a branch already on the remote, I decided to keep (block) a matched line only when it is added against `HEAD` and against every merge parent that a remote-tracking ref contains, to achieve no block on lines the merge only brings in, accepting that any local `refs/remotes/*` ref counts as the trust anchor.

## Context

Issue me2resh/apexyard#2169 reports the problem.
`check-secrets.sh` scans the staged diff against `HEAD`.
A merge of `main` into a feature branch stages every line that `main` added.
The gate blocked such a merge when `main` held a secret-shaped test fixture.
The author did not type that line, and the remote already holds it.

The gate also had a fail-open path.
When `git diff --cached` failed, the scan saw an empty diff and the commit passed.

Threat model: the gate stops an agent from committing a secret that the agent typed or pasted.
The gate is not a boundary against content that is already on a remote.
Rail 1 of `.claude/rules/agdr-decisions.md` makes any change to a secrets control material.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Keep the `HEAD`-only scan | No new trust rule | Every merge of a branch with a fixture blocks. Agents learn to work around the gate |
| Skip the scan for any commit with a `MERGE_HEAD` | Simple | `MERGE_HEAD` is a plain file. Anyone can write it. A secret typed during conflict resolution passes |
| Trust each `MERGE_HEAD` commit, compare by `file:line` location | No remote lookup | A hand-made commit (`commit-tree`) that holds the new secret hides it |
| Trust a `MERGE_HEAD` commit only when a `refs/remotes/*` ref contains it, compare by `file:line` location | Lines from a published parent pass. A typed line still blocks. A local-only or hand-made parent keeps the strict scan | Any local ref under `refs/remotes/` counts. One extra git call for each parent |
| Compare by line content instead of location | Simple set test | A copy of the parent's secret into a new file passes. Content comparison needs the secret text in memory and in a pattern file |

## Decision

Chosen: **remote-ref trust with a location comparison**, because every typed line stays blocked.
Only the lines that a published parent already holds drop out.

1. **Merge rule.** When `MERGE_HEAD` exists, the gate keeps a matched location only when it is an added secret-shaped row against `HEAD` and against every `MERGE_HEAD` parent.
2. **Parent trust.** A parent counts only when it passes all of these checks:
   - It is a full 40-character or 64-character hex SHA.
   - It resolves to a commit (`^{commit}`).
   - `git for-each-ref --contains <sha> refs/remotes` names at least one ref.
3. **Fail closed.** Any doubt keeps the `HEAD`-only result. Doubt includes a missing, empty, symlinked or unreadable `MERGE_HEAD`. It also includes a malformed line, a missing commit, a tree, a local-only parent, a failed git call, and a matched row with no location. For each parent diff, these also keep the `HEAD`-only result:
   - The match, the location map or the location comparison exits with an error. A `grep` exit status of 1 (no match) is not an error.
   - The parent diff has a different number of matched rows and locations.
4. **Location comparison.** The staged index is the new side of each diff. One `file:line` location names the same staged line in every diff. The gate compares locations only and never handles the secret text.
5. **Full diff for each comparison.** Every scan uses `git diff --cached --text --diff-filter=ACMRT`. A parent can hold the path as a binary file, a symlink or a submodule. Without `--text`, git prints only "Binary files differ". Without `T`, git drops a type change. In both cases a typed line has no row, and the gate dropped it. The same flags apply to the `HEAD` scan, so a secret typed over a binary file or a symlink in `HEAD` also blocks.
6. **Failed scan blocks.** When the staged diff or the match on it fails, the gate blocks with a static message. The message tells the user to run `git init` in a separate call when the same command creates the repository.
7. **The user's git config does not change the rows.** Each scan adds `--no-ext-diff`, `--no-textconv`, `--no-color` and `-M`. An external diff tool or `color.diff=always` changes the patch format, and the parser then finds no rows or no locations. With `diff.renames=copies`, an exact copy of a file shows as a copy with no added rows. `-M` sets rename detection without copy detection, the same as the git default. The hook does not use `--no-renames`, because then an ordinary rename of a fixture file would block. Each scan also adds `--no-relative`, `--src-prefix=a/`, `--dst-prefix=b/` and `--inter-hunk-context=0`. With `diff.relative=true`, a commit from a subdirectory showed only that subdirectory. `diff.noprefix` and `diff.mnemonicPrefix` changed the `+++ b/` header that the location map reads. With `diff.suppressBlankEmpty=true`, git prints a blank context row as an empty line when `GIT_DIFF_OPTS` or `diff.interHunkContext` adds context. `--inter-hunk-context=0` keeps `-U0` free of context rows when `diff.interHunkContext` is set. The location map also counts an empty row inside a hunk as context, so empty context rows cannot shift a location.
8. **Byte matching.** Each `grep` in the match runs with `LC_ALL=C`. In a UTF-8 locale, some `grep` builds (for example the macOS `/usr/bin/grep`) match no line that holds a byte that is not valid UTF-8. `--text` passes such bytes from binary files.

## Consequences

- A merge that only brings in a line from a published parent no longer blocks.
- A line typed or edited while the user resolves the merge still blocks.
- A copy of a parent's secret line into a new file blocks, because the location is new.
- A secret typed over a path that `HEAD` or a parent holds as a binary file, a symlink or a submodule blocks.
- The gate now scans a staged binary file as text. A binary file with a secret-shaped assignment blocks. The hook silences the shell warning about NUL bytes in that diff.
- A one-command `git init x && git -C x commit` now blocks. The user runs `git init` in a separate call first.
- Known limit: any local ref under `refs/remotes/` counts as the trust anchor. A local `git update-ref`, or a fetch from any remote, makes a commit trusted. To use this, an actor must first make a commit that holds the secret. Each way to do that (`commit-tree`, `stash`, a clean `git merge`) already skips this gate. AgDR-0172 and AgDR-0267 classify such a self-bypass as advisory.
- Known limit: "a remote holds it" means some remote, not the push target. A merge can carry a line from one remote into a branch for another remote. A clean `git merge` already skips the commit gate, so this is not a regression.
- A secret-shaped line on a line that holds a byte that is not valid UTF-8 blocks in every locale.
- A user's external diff tool, `color.diff=always`, `diff.renames=copies`, `diff.relative`, `diff.noprefix` or `diff.mnemonicPrefix` no longer hides a staged line or changes its location.
- The location map counts an empty row inside a hunk as context. A setting that prints empty context rows (`diff.suppressBlankEmpty` with `GIT_DIFF_OPTS` or `diff.interHunkContext`) cannot shift a location.
- Git 2.28 added both `diff.relative` and `--no-relative`. Older git rejects the flag with exit 129, and it has no `diff.relative` to override. The hook passes `--no-relative` unless `git version` reads as older than 2.28. A version that does not parse keeps the flag, so the scan fails closed. The hook does not use `-c diff.relative=false`, because `git_target` adds `-c core.fsmonitor=false`, `--no-ext-diff` and `--no-textconv` only when `diff` is the first argument.
- A failed location map for the `HEAD` diff blocks with the scan-failed message.
- Known limit: git can add the line above a hunk to the hunk header (`@@ ... @@ <line>`). When that line is secret-shaped, the header row matches and has no location. The gate then blocks with no location in the report. This is a false positive, not a pass, and it predates this decision.
- Change trigger: if the gate must bind to the push target, check only the upstream of the current branch.

## Artifacts

- Issue: me2resh/apexyard#2169
- PR: me2resh/apexyard#2170
- Hook: `.claude/hooks/check-secrets.sh`
- Tests: `.claude/hooks/tests/test_check_secrets_merge_2169.sh`
