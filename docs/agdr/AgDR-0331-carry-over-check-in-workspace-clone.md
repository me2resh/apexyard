---
id: AgDR-0331
timestamp: 2026-12-02T12:00:00Z
agent: platform-engineer
model: claude-opus-5-5
session: n/a
trigger: user-prompt
status: executed
category: security
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Run the carry-over check in the managed project's workspace clone

> In the context of the approval carry-over check, facing a private managed repository whose objects the ops fork does not have, I decided to read objects from the registered workspace clone and to fetch a missing object through that clone's own `origin`, to make the merge gate and `/approve-merge` agree with a check in the clone, accepting that this one fetch uses the operator's normal git configuration.

## Context

`rex_approval_carries_over` (AgDR-0178, AgDR-0232, AgDR-0330) decides if an approval at an earlier head is valid at the new head.
It needs the commit objects of the PR head, its parents and the base tip.

The merge gate (`block-unreviewed-merge.sh`) and `approve-merge.sh` run from the ops fork.
In split-portfolio mode the ops fork has none of a managed project's objects.
The check then fetches each object from `https://github.com/<owner>/<repo>.git` with `_rex_carry_git`.
That wrapper sets `GIT_CONFIG_GLOBAL=/dev/null` and `GIT_TERMINAL_PROMPT=0`, so no credential helper is available.
A fetch from a private repository fails, and the check returns `unknown`.
Each branch update then needs a new Rex review and a new human approval (me2resh/apexyard#2195).

The isolation has a reason. me2resh/apexyard#1456 (security review finding A1) showed that local git state can change a result:

- A replace object (`refs/replace/`) can swap one commit for another.
- A merge driver or attributes file can change a merge result.
- A grafts entry or commit-graph can invent an ancestor.

The fix kept the forge as the source of parents, trees and the base tip.
It moved every computation into `_rex_carry_git_isolated`: an empty `GIT_DIR`, objects through `GIT_ALTERNATE_OBJECT_DIRECTORIES` only, `env -i`, no replace objects, no system or global config, and `core.commitGraph=false`.
The fetch wrapper ignored the global config so that it could not hang on a prompt or read a changed `url.insteadOf`.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Read objects from the registered workspace clone, and fetch a missing object through the clone's `origin` | The clone usually holds every object already. One resolver serves both call sites. The isolated computation does not change. | A missing object needs a fetch that reads the operator's git configuration. |
| Give the anonymous fetch a credential helper (`gh auth git-credential`) | No change to where objects live. | Each check fetches into the ops fork. It adds a token path to the hook and needs `gh` login at the right account. |
| Fetch with `gh api` (archive or object download) | Uses the existing forge login. | GitHub has no API for a raw commit object with its history. A large rewrite of the check. |
| Each call site changes directory itself | Small change at each site. | Two copies of the same logic. The owner asked for one shared resolution. |

## Decision

Chosen: **read objects from the registered workspace clone**.
The new resolver `rex_carry_repo_dir <owner/repo>` in `_lib-merge-behind.sh` picks the checkout.
`rex_approval_carries_over` calls it, so the merge gate (Rex and human markers) and `approve-merge.sh` share one path.

The resolver uses these rules, in this order:

1. When the current checkout's `origin` is `<owner/repo>`, it keeps the current directory. This is the single-repo case. Behaviour does not change.
2. When a registered project declares `<owner/repo>` (in `repo:` or `repos:`), it looks for a valid clone. It finds the project folder with `mrt_workspace_for`, then the `workspace:` value relative to the registry folder, then `<workspace_dir>/<name>`. It tries that folder, then `<folder>/<repo name>` for a multi-repo project with one clone for each repository.
3. In all other cases it keeps the current directory, as before.

A clone must pass validation:

- It is a git work tree, and its top level is the clone folder itself.
- Its `origin`, after `url.insteadOf` rewrites (`git ls-remote --get-url origin`), is `https://github.com/<owner/repo>`, `ssh://git@github.com/<owner/repo>` or `git@github.com:<owner/repo>`, with an optional `.git`.
- A bare `owner/repo` or `github.com/owner/repo` fails, because git reads it as a local path.

When no folder passes validation, the check keeps the current directory.
This is the path from before #2195. It reads only content-addressed objects and forge data, so it cannot give a false `true`.
Thus a public repository in a multi-repo project, whose project folder is another repository's clone, still carries over through the anonymous fetch.
A private repository in the same case gives `unknown`, as before #2195.

Git calls that read the clone drop the caller's `GIT_DIR`, `GIT_WORK_TREE` and other location variables.
These calls (`rev-parse`, `ls-remote --get-url`, `cat-file -e`) read the clone's local, global and system config, as plain `git` did before.
They make no network access.
A missing object comes from `git fetch --no-tags --no-recurse-submodules origin <sha>` in the clone.
Only this fetch uses the operator's credentials. It runs with these settings:

- `GIT_NO_REPLACE_OBJECTS=1`.
- `GIT_CONFIG_NOSYSTEM=1`. The fetch reads the local and global config only, so a credential helper in the global config works.
- `-c maintenance.auto=false -c gc.auto=0 -c core.hooksPath=/dev/null`. The fetch runs no automatic maintenance and no hooks.
- `GIT_TERMINAL_PROMPT=0` and `GCM_INTERACTIVE=never`.
- `GIT_SSH_COMMAND="ssh -o BatchMode=yes"` when the operator has set neither `GIT_SSH_COMMAND` nor `core.sshCommand`. SSH then cannot wait for a passphrase or a host-key answer. A command that the operator set stays unchanged.

A credential helper in the system config only (for example the Apple git `osxkeychain` default) is not used. The fetch then fails, and the check gives `unknown` for a missing object. The clone usually holds every object already.

Each protection from #1456 stays for the computation:

- The forge GraphQL chain still gives every parent, tree and the base tip.
- `merge-base`, `merge-tree`, `diff` and `patch-id` still run in `_rex_carry_git_isolated`.
- The isolated run still ignores replace objects, system and global config, grafts, merge drivers and the commit-graph.

A fetch only adds objects. An object ID is a hash of its content, so a changed URL rewrite cannot change what an ID names.
The clone's local config was already in use before this change: the old fetch ran in the current checkout with its local config.
The public-repository path with no registered clone keeps the anonymous fetch with the global config ignored.

## Consequences

- With a private managed repository in split-portfolio mode, the merge gate, `/approve-merge` and a check in the clone agree.
- A clean update keeps the Rex and human approvals. A conflict-fixed update still gives `false`, and the gate blocks.
- A registered public repository also reads its clone. The result is the same, because the forge data and the isolated computation decide it.
- Each check parses the registry once more. The cost is small next to the forge call.
- A clone whose `origin` points somewhere else gives the result from before #2195. For a private repository that is `unknown`. The operator must fix the clone or request a new review.

## Artifacts

- me2resh/apexyard#2195
- `.claude/hooks/_lib-merge-behind.sh`: `rex_carry_repo_dir`, `_rex_carry_local_git`, `_rex_carry_fetch_commit`
- `.claude/hooks/tests/test_private_repo_carry_over.sh`
- `.claude/rules/pr-workflow.md` § "Private managed repositories"
