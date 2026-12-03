---
id: AgDR-0325
timestamp: 2026-11-21T00:00:00Z
agent: Adel (Platform Engineer)
model: claude-opus-5-5
session: feature/GH-2089-agy-harness-adapter
trigger: user-prompt
status: executed
category: integrations
---

# AgDR-0325: Antigravity CLI (agy) harness adapter

> Facing agy tool calls that reach no gate, we route every agy hook through one wrapper that runs the unmodified gates. The wrapper prints only `ask` or `deny`, and each clone generates its own `.agents/hooks.json`.

## Context

agy is the Google Antigravity CLI. It loads the fork's `AGENTS.md` and `.agents/skills/`, so it receives the rules as text. Without hook wiring, no gate runs under agy.

agy CLI 1.5.14 ships a hooks reference, `~/.gemini/antigravity-cli/builtin/skills/agy-customizations/docs/hooks.md`. This record uses that bundled contract. It states these facts:

- agy reads `<workspace>/.agents/hooks.json`. The top level is an object keyed by hook name. Each hook holds event keys.
- A PreToolUse group has a `matcher` regex on the agy tool name. A handler runs with `sh -c`, from the folder that holds `hooks.json`. Its default timeout is 30 seconds.
- Every payload has the common fields `conversationId`, `workspacePaths`, `transcriptPath`, `artifactDirectoryPath`, `modelName`, `hookEventName`, and `cwd`. `cwd` is the agent's working directory, where its commands run by default.
- The PreToolUse `decision` is `allow` ("Automatically allow the tool execution"), `ask`, `force_ask`, or `deny`.
- SessionStart steps are nested objects: `{"systemMessage":{"systemMessage":"..."}}` and `{"errorMessage":{"userMessage":"..."}}`.
- Plugins in `.agents/plugins/` are discovered automatically, and each one runs its own `hooks.json`. `.agents/plugins.json` registers plugins.

The public page `https://antigravity.google/docs/hooks.md`, fetched 2026-11-21, conflicts with the bundled file. It says `allow` delegates to the next hook or the default policy, and it lists `auto_approve`.

The agy CLI uses tool names that the public docs do not list. The contributor ran agy CLI 1.5.14 against the fork build of this adapter. Those live sessions used `write_file`, `edit_file`, `read_file`, and `manage_task`. agy's own tool list gives their argument keys.

Google's terms forbid driving agy from another agent. No agent, harness, or CI job runs agy. A person, not an agent, runs agy for every live check.

Precedents:

- AgDR-0088 generates Codex hook wiring from `.claude/settings.json`.
- AgDR-0092 has the opencode plugin read its gate list from `.claude/settings.json` at load time, so the list cannot drift.
- AgDR-0250 has adapters export `APEXYARD_SESSION_ID` and remove an inherited `CLAUDE_CODE_SESSION_ID`.
- AgDR-0228 sets `onFailure: block` and measured timeouts.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Generate one agy handler for each settings.json handler (Codex style) | Mirrors AgDR-0088. No wrapper logic at run time. | agy sends no Claude-shaped stdin and reads a decision object, not an exit code. Each generated handler would need its own translation and fail-closed mapping. |
| One wrapper that reads `.claude/settings.json` at each call, and a small generator (chosen) | The gate list cannot drift. One place does the translation, the exit mapping, and the fail-closed checks. | The wrapper is new trust-chain code, and it adds a few `jq` calls to each tool call. |
| Commit `.agents/hooks.json` | Every clone gets the gates with no install step. | The file must name the wrapper by path. A relative path depends on where agy runs the hook. |
| Keep `.agents/hooks.json` as gitignored generated output (chosen) | The file can hold an absolute wrapper path. This matches the Codex tracking policy. | Each clone must run `bin/sync-agy-adapter.sh` once. |

## Decision

Chosen: **one wrapper, `harness-adapters/agy/agy-hook.sh`, with a run-time read of `.claude/settings.json`, a small generator, and a gitignored `.agents/hooks.json`.** The wrapper is a transport. Bash owns every gate decision.

### Decisions

The wrapper prints only `ask` or `deny`. It never prints `allow`, `force_ask`, or `auto_approve`. Under the bundled reading, `allow` auto-approves the call. Under the public reading, `auto_approve` does. `ask` requests agy's own permission check under both readings and never auto-approves. An output guard turns any other output into `deny`.

Whether agy prompts for an `ask` call depends on agy's own settings, not on the hook. Those settings are `toolPermission`, `agentMode`, and the terminal sandbox. So the adapter guarantees the gate denies, and prompting is agy's job.

| Topic | Decision | Reason |
|-------|----------|--------|
| Routing | `.agents/hooks.json` has one catch-all PreToolUse matcher, `.*`, and one SessionStart entry. | A per-tool list misses tools that agy adds. A per-tool entry next to the catch-all would run the gates twice. |
| Gated tools | `run_command` maps to `Bash`. `write_file` and `write_to_file` map to `Write`. `edit_file` and `replace_file_content` map to `Edit`. `multi_replace_file_content` maps to `MultiEdit`. | These tools run commands or write files. `edit_file` replaces every match, so it maps with `replace_all=true`. |
| Read-only tools | `read_file`, `view_file`, `list_dir`, `find_by_name`, `search_web`, `read_url_content`, `command_status`, `read_terminal`, `ask_question`, `ask_permission`, and `list_permissions` get `ask` after the `permissions.deny` `Read(...)` check, and before the fork, gate, and session-snapshot checks. `grep_search` is not on the list, so it gets the not-routed `deny`. | They reach no gate, so those checks cannot change their result. A broken fork still lets agy read under its own permission check. `search_web` and `read_url_content` are allowed for parity with Claude Code, where no gate covers `WebSearch` or `WebFetch`. The `Read(...)` rules close the main exfiltration source, the reads of `.env` files, private keys, and `.mcp.json`. Each allowed tool reads only what the `Read(...)` check can see. `read_file` and `view_file` read the one path they name. `command_status` and `read_terminal` read the output of a command that the gates already judged. `find_by_name` and `list_dir` return file names, not content. `grep_search` reads the content of every file under a folder, `.env` files included, and a path rule sees only the folder. agy CLI 1.5.14 does not declare it. |
| permissions.deny | The wrapper applies the `permissions.deny` rules of `.claude/settings.json` literally, read at run time. `Read(<glob>)` covers every string argument of a read-only tool. `Edit(<glob>)` and `Write(<glob>)` cover the file path of the write tools. `Bash(<cmd>)` is an exact match on the trimmed `CommandLine`, with each run of spaces and tabs collapsed to one space. `Bash(<prefix>:*)` also matches `<prefix>` and a space. The reason quotes the rule. | agy does not read these rules, and agy showed no prompt for an `ask` call. Without them, a `read_file` of `.env` could pass, and `read_url_content` could then send the data out. The repo enforces the rules, not agy. |
| Keystrokes | `send_command_input`, and `manage_task` with `Action` `send_input`, always get `deny`. `manage_task` with `list`, `kill`, or `status` gets `ask`. Any other `Action` gets `deny`. | No gate can inspect keystrokes typed into a running shell. agy must still be able to stop its own background tasks. |
| Not routed | Every other tool gets `deny`, with a reason that names the tool. This covers the subagent, schedule, browser, and `mcp_*` tools. | Fail closed. A subagent tool stays denied until a check shows that the subagent's own `run_command` reaches the hook. The 2026-11-28 #2168 amendment routes the four subagent tools. |
| Argument shape | A duplicate key in any payload object, a case-variant key in `toolCall` or its args, and an args key outside the tool's key list get `deny`. | jq keeps the last duplicate and matches case exactly. agy's Go JSON decoder matches keys case-insensitively. So the wrapper and agy could read different values. |
| Strings | jq checks every string that decides a policy class, and every path field, before a shell substitution sees it. A path with a control character gets `deny`. | A shell substitution drops trailing newlines, so `"list\n"` could pass as `list`. |
| Protected roots | The gates get `CLAUDE_PROJECT_DIR` set to the fork root, and run in the workspace. | No ops-root pin exists under agy, so `_lib-protected-state.sh` protects only `CLAUDE_PROJECT_DIR`. With the workspace there, agy opened in `<fork>/docs` could write `<fork>/.claude/settings.json`. |
| Session snapshot | A session snapshot whose `project_dir` is not the fork root gets `deny`. | The snapshot fixes the protected root for the conversation. |
| Fork check | The wrapper applies the settings.json resolver's walk from the workspace. A walk that finds no fork, or another fork, gets `deny`. | The resolver exits 0 when it finds no fork. A nested anchor would run another fork's gates. |
| Existing terminals | A `run_command` with `RequestedTerminalID`, or with a `RunPersistent` other than `false`, gets `deny`. | Such a command runs in an existing terminal. Its directory can differ from the gated `Cwd`, for example after an earlier `cd`, so the gates would judge the wrong folder. agy CLI 1.5.14 does not declare these keys. |
| Nested `.agents/` config | On every PreToolUse and SessionStart call, the wrapper checks each folder from agy's directory up to, but not including, the fork root. It starts at the top-level `cwd` and at `workspacePaths[0]`, in lexical and physical form. A `.agents/hooks.json`, `.agents/plugins.json`, or `.agents/plugins/` there gets `deny` for every tool, and an error step at SessionStart: "a nested .agents hook or plugin config at <dir> can override the fork's hooks. A person must remove it from the live fork, because the gates block an agent's removal". | agy reads `.agents/` config in the folders between its directory and the fork root, so a nested file could override the fork's hooks. The wiring protection below stops a write through the gates that creates such a file. This check catches a file that already exists, for example one that a person or another tool made. The walk checks only the ancestors on the path, so its cost stays small. The fork root's own `.agents/` is the real wiring. A linked worktree is its own fork root. A sibling folder, or a managed project under `workspace/` while agy runs in the fork root, is not on the path. |
| Terminal sandbox | A `run_command` with a `BypassSandbox` other than absent or JSON `false` gets `deny`: it "asks agy to run outside its terminal sandbox; ApexYard does not allow agy to drop its sandbox". `IsDaemon` stays allowed, and its `CommandLine` still goes through the gates. | The repo enforces the policy, not agy. agy's sandbox is a second layer under the gates, and a call must not remove it. The cost: in a linked worktree, agy's git can fail inside the sandbox with "not a git repository: (null)", and agy may retry with `BypassSandbox`. That retry is now denied, so git inside a worktree may not work under agy. The fork root is not affected. The 2026-11-28 amendment reverses this deny. |
| Run directory | A `run_command` runs in `args.Cwd`, else in the top-level `cwd`, else in the workspace. The value must be an existing directory. A top-level `cwd` outside the fork gets `deny`. | agy runs commands in its `cwd`. An explicit `args.Cwd` outside the fork is one command's choice, and the gates judge it there. |
| Relative paths | When the top-level `cwd` differs from the workspace, a relative `Path`, `TargetFile`, or `args.Cwd` gets `deny`. | The contract does not say which folder a relative path uses. A guess could let a gate judge the wrong file. |
| SessionStart | The wrapper prints the nested `systemMessage` and `errorMessage` shapes. | agy ignores a plain string. |
| Failures | A gate exit 2, a wrapper timeout, an exit 126 or 127, an `onFailure: block` failure, malformed stdin, a missing `jq`, and any wrapper error get `deny`. The wrapper always exits 0. | agy's behaviour on a non-zero exit, a crash, or invalid JSON is not documented. A watchdog stops each gate before agy's own timeout. |
| Decision log | An opt-in log writes one JSON line for each call. The payload reaches `jq` on stdin, never as a process argument. | A `--arg` value shows in `ps`, and a large write can fail with `E2BIG`. |
| Wiring protection | `.agents/hooks.json`, `.agents/plugins/`, `.agents/plugins.json`, and `harness-adapters/agy/` are protected targets in a live ApexYard fork root (a root with `.claude/hooks` and `.apexyard-fork` or `onboarding.yaml`), through `PT_ADAPTER_WIRING` in `_lib-protected-state.sh`. Non-fork project roots and the no-root fallback do not apply the agy wiring forms. `bin/sync-agy-adapter.sh` is outside the list, so ordinary `bin/` commands pass in every root. A nested `.agents/hooks.json`, `.agents/plugins.json`, or anything under `.agents/plugins/` is protected at any depth under the fork root, without case, except under `workspace/`. Under `.claude/worktrees/<name>/`, that worktree's own root wiring and `workspace/` subtree stay editable, because a linked worktree is its own fork root. A nested form deeper inside the worktree is protected. The nested forms match directly, with no ancestor check. A nested `.agents` folder (outside `workspace/`) is also protected as the target of a recursive copy, a link, a removal, or a move onto a target that is not an existing directory. A move, a link, or a recursive copy into an existing folder is judged at its new path, `<folder>/<name>`. The folder itself is judged against the core state only, so a copy or link into `harness-adapters/` or `.agents/` still passes. A contents copy, or a source that can land at another name, is judged against the folder in full. That covers flags such as `-T`, `--parents` and `--relative`, and a glob, a brace or a variable in a recursive copy. A plain copy or move with a glob or a variable judges each protected name as a direct child of the folder. A move with a dot glob judges `.agents` and `.claude` as children only when the destination is the live fork root itself. The worktree exemption goes by the path, so a folder there that is not a real worktree is exempt too. A plain `mkdir` of it stays allowed. Moving, copying, or extracting a tree that already contains an `.agents/` config is not caught (AgDR-0267). | Each path can switch the gates off under agy, or run another hook beside them. agy executes only `.agents/hooks.json` and `harness-adapters/agy/agy-hook.sh`, so protecting `bin/sync-agy-adapter.sh` is not needed and caused false blocks on `bin/`. Managed-project clones under `workspace/` stay editable, because they are not on agy's path from the fork root and `check_nested_agents` denies every call if agy starts in them. Deleting a nested config is the remedy, and an ancestor check for the nested forms would need a file-system scan. A worktree's root wiring stays editable by design, as its `.claude/hooks/` is, so the gates under agy are only as strong as the wiring of the folder that the person starts agy in. |
| Codex co-existence | `bin/sync-codex-adapter.sh --clean` removes only `.agents/skills/` and `.codex/`. | A full `.agents/` removal deleted `.agents/hooks.json`. |

### Interaction with current hooks

The wildcard PreToolUse group, `dispatch-bash.sh --shell-alias-only`, runs for every routed call, as under Claude Code. It passes a `Bash`, `Write`, or `Edit` call at once. Its 75 second timeout adds to each tool's budget. So the catch-all timeout is larger than the 30 second default.

The `permissions.deny` rules in `.claude/settings.json` are Claude Code permission rules, not hooks. agy does not read them, so the wrapper applies them literally. With the current rules, agy gets `deny` for reads of `.env` and `.env.*` files, `gh auth token`, `printenv`, a bare `env`, private-key reads, and `.mcp.json` reads.

Glob rules: a leading `//` is an absolute path, `~/` is the home folder, and a leading `/` is the fork root. A pattern with neither matches anywhere under the fork. `**` is any depth, including none, `*` is one path segment, and `?` is one character. A path matches in its given, lexical, or symlink-resolved form, without case. The resolved form follows the whole symlink chain, up to 40 links. A loop, a longer chain, or an unreadable link gets `deny`. A dangling link resolves to its missing target, which the rules then judge. Over-matching is acceptable, because it fails closed. When the rules cannot be read, a call that names a path or a command gets `deny`.

The match is literal. Before it, the wrapper trims the command and collapses each run of spaces and tabs to one space, which can only add denies. A rule never matches a word in the middle of a command, so a search for the word passes. Pipes, chains, wrapped commands, and absolute command paths are not caught. This is the AgDR-0267 limit of the shell-text gates. A full match would need Claude Code's command parsing, which the gates do not reimplement. Rule types other than `Read`, `Edit`, `Write`, and `Bash`, such as `WebFetch(...)`, are not applied. The other adapters (Codex, opencode, pi, and Cursor) do not apply these rules yet. The only other reader is `bin/secrets-selftest.sh`.

### Live check

The contributor ran agy CLI 1.5.14 against the fork build of this adapter on 2026-11-21. In the fork root, agy loaded `.agents/hooks.json` with no trust step. A parent folder was already trusted. `git add -A` got `deny` from `dispatch-bash.sh`, and nothing was staged. A `write_file` and an `edit_file` to `.claude/settings.json` got `deny` from `block-protected-target-writes.sh`. Ordinary `write_file`, `edit_file`, and `read_file` calls got `ask` and succeeded. agy quoted the SessionStart text. Calls that passed got `ask`, and no permission prompt appeared for them under the contributor's agy settings. In the fork root, an `edit_file` on `.agents/hooks.json` and a `run_command` of `rm .agents/hooks.json` both got `deny`. The fork build protects the agy wiring through a wider list that also covers other adapters. This port protects only the agy wiring, so the same deny comes from different code here.

On 2026-11-22, the contributor ran agy CLI 1.5.14 against this port, in a linked worktree that `bin/sync-agy-adapter.sh` wired. `git add -A` got `deny` from `dispatch-bash.sh`. An `edit_file` on `.claude/settings.json` and a `write_file` of a nested `.agents/hooks.json` got `deny` from `block-protected-target-writes.sh`. A `read_file` of a test file named `*.private-key.pem` got `deny` from a `permissions.deny` rule. A `run_command` with `BypassSandbox: true` got `deny`. Ordinary calls got `ask` and succeeded, and agy quoted the SessionStart text. On this port, an edit of the root `.agents/hooks.json` and the persistent-terminal deny are not live-checked. Neither are the `Bash` rules of `permissions.deny` or the nested `.agents/` walk with an existing nested config. agy CLI 1.5.14 did not offer `grep_search`, so its deny cannot run live.

Open questions from the issue:

- Crash or timeout: the wrapper's own watchdog and output guard fail closed, and the wrapper always exits 0 with one decision. A crash of the wrapper process itself under agy has not been observed live.
- Workspace trust: agy keeps trusted folders in `trustedWorkspaces` in its user settings. In the fork root, agy loaded `.agents/hooks.json` with no trust step. A parent folder was already in that list. That entry did not cover a new linked worktree under the same parent. agy asked the person to trust the worktree first, and then added it to the list. agy's bundled docs do not describe workspace trust, and a refused trust prompt was not tested.
- `agy -p`: the hooks run in non-interactive mode. Against the fork build, SessionStart injected the context, and an `edit_file` on `.agents/hooks.json` in the fork root got `deny` from `block-protected-target-writes.sh` ("the edit target is live hook state. Use an isolated worktree."). Against this port, SessionStart injected the context, and agy itself denied a `read_file` that got `ask`, because headless mode cannot prompt. So under `agy -p`, an `ask` call runs only when agy's own settings allow it.

## Consequences

- PreToolUse gates for `Bash`, `Write`, and `Edit` are live-checked under agy CLI 1.5.14 on the fork build and on this port. The `MultiEdit` gates run by construction only.
- The wrapper never auto-approves a call. agy's permission settings decide whether agy prompts.
- The `permissions.deny` rules apply literally, and the wrapper reads gates and rules only from `.claude/settings.json` (not `.claude/settings.local.json` or user settings). Pipes, chains, wrapped commands, and absolute command paths are not caught.
- agy cannot drop its terminal sandbox. So git inside a linked worktree may fail under agy. The fork root is not affected. The 2026-11-28 amendment replaces this consequence.
- agy cannot use `grep_search` in the fork. It can search with `run_command`, which the gates judge.
- PostToolUse, UserPromptSubmit, and ConfigChange handlers do not run under agy.
- agy cannot use the subagent, schedule, browser, or MCP tools in the fork until each gets a mapping and a live check. The 2026-11-28 #2168 amendment routes the subagent tools.
- agy's `run_command` shell does not receive `APEXYARD_SESSION_ID`, because a PreToolUse hook cannot change the command. Under the #2168 amendment, `GEMINI.md` tells agy to export it in the review-skill marker commands.
- A nested `.agents/` hook or plugin config between agy's directory and the fork root makes every call fail closed, until a person removes it.
- The Codex, opencode, and pi wiring is not a protected target yet. That work is a separate change.
- Each clone must run `bash bin/sync-agy-adapter.sh` once. A moved clone must run it again. `--check` reports the stale path as drift.
- The bundled contract can change with each agy release. This record names agy CLI 1.5.14.

## Artifacts

- Issue: me2resh/apexyard#2089.
- `harness-adapters/agy/agy-hook.sh` and `bin/sync-agy-adapter.sh`
- `.claude/hooks/_lib-protected-state.sh` (`PT_ADAPTER_WIRING`)
- `bin/sync-codex-adapter.sh` (`--clean` scope)
- `.claude/hooks/tests/test_agy_adapter.sh`, `.claude/hooks/tests/test_protected_agy_wiring.sh`, and `.claude/hooks/tests/fixtures/agy-payloads/`
- `docs/harnesses/agy.md`

## Amendment — 2026-11-28, #2089

The wrapper now allows a boolean `BypassSandbox` on `run_command`. This reverses the "Terminal sandbox" deny in the Decision table. Two changes land with it: a `Read(...)` check of each shell word, and the `NotificationTimeoutSeconds` key.

### Terminal sandbox: deny reversed

In agy CLI 1.5.7 and later, `agentMode` is `auto` by default. Auto mode turns the terminal sandbox on even when `enableTerminalSandbox` is `false`. agy also removes `"enableTerminalSandbox": false` from `settings.json` at startup. Inside the sandbox, these commands fail:

- git in a linked worktree,
- `gh`,
- network calls.

agy then retries the command with `BypassSandbox: true`. The original deny refused that retry, so these commands could not run under agy at all. A person could not turn the sandbox off to work around it.

The new rule:

- A boolean `BypassSandbox` is allowed. A value that is not a boolean gets `deny`.
- The `CommandLine` still goes through the argument-shape checks, the existing-terminal checks, `permissions.deny`, and every gate.

`BypassSandbox: true` is still acceptable for these reasons:

- The gates, not agy's sandbox, are the ApexYard control. Claude Code runs commands with no sandbox under the same gates.
- The wrapper prints `ask` when every gate passes, never `allow`. agy's bundled `hooks.md` defines `ask` as "Prompt the user for permission (respects "Always Allow" cache)". So agy prompts the person for the command, unless that person put the command prefix on agy's own Always Allow list. The live checks found that agy's own permission settings also decide whether a prompt appears (see [`ask` and agy's permission check](../harnesses/agy.md#ask-and-agys-permission-check)).
- The new `Read(...)` check of each shell word covers the main loss, the shell read of a protected file.

The cost: for such a command, the sandbox is no longer a second layer under the gates.

### `Read(...)` rules for shell commands

Without the sandbox, agy could read a protected file with a shell command, such as `cat .env`. Claude Code refuses such a command. The wrapper now does the same:

1. It splits the `CommandLine` into words on white space and the characters `|`, `;`, `&`, `<`, `>`, `(`, `)`, and the backtick.
2. It removes quote characters. It removes each backslash and keeps the next character.
3. For a word with `=`, it keeps only the text after the first `=`.
4. It resolves a word only when the last path segment of the word matches the last segment of a `Read(...)` rule.
5. It judges the resolved path as for a read-only tool.

Accepted over-match: the check does not know which words a command reads. So a protected name used only as text also gets `deny`. Examples are an `echo` of the name into `.gitignore`, a `grep` pattern, a commit message given with `-m`, and `cp .env.example .env`. This over-match fails closed, as Claude Code does. `docs/harnesses/agy.md` lists the workarounds.

Known limits: the check has no shell parser (AgDR-0267). These shape classes stay `ask` and reach the gates:

- a glob, a brace expansion, a command substitution, or a variable,
- a recursive read of a folder, such as a recursive `grep`. Claude Code has the same gap.
- a symlink with an ordinary name that points at a protected file,
- ANSI-C or locale quoting (`$'...'` and `$"..."`), which can hide a protected name,
- a `cd` or `pushd` earlier in the same `CommandLine`, because the check resolves a relative word against the directory of the call,
- a `~user` path, because the check expands only `~/`.

An automated review named the last three classes. They stay advisory under AgDR-0267, which rejects a shell parser in the gates.

### `NotificationTimeoutSeconds`

agy CLI 1.5.17 sends `NotificationTimeoutSeconds` with `run_command`. The first version denied it as a key outside the key list. The key is now on the `run_command` key list. Only a non-negative integer is allowed, so the key carries no other data. Any other value gets `deny`.

### Evidence

- `.claude/hooks/tests/test_agy_adapter.sh` passes 401/401. On the adapter at 7a600be4, 40 of the new or changed cases fail.
- No live agy run checked this amendment on this port. The `BypassSandbox: true` retries come from agy CLI 1.5.14 sessions in auto mode on the contributor's fork build. The `NotificationTimeoutSeconds` key comes from agy CLI 1.5.17 sessions on that build.

## Amendment — 2026-11-28, #2168

The wrapper now routes the four agy subagent tools. An agy session can run the independent review agents (Rex, Hakim, and Tariq) as agy subagents. The reviewer locks then apply to those subagents as under Claude Code. This reverses the "Not routed" row of the Decision table for `define_subagent`, `invoke_subagent`, `send_message`, and `manage_subagents`.

### Problem

Three gaps kept the review agents out of agy:

- The reviewer locks key on Claude Code's `agent_type` field. agy sends no such field. Each agy subagent gets its own `conversationId`, and the payload does not name the parent.
- agy's `run_command` shell gets no session ID. So the review skills could not key their active-reviewer markers.
- Nothing tied an agy subagent to the reviewer definition that it claims.

### Options considered

| Option | Pros | Cons |
|--------|------|------|
| Keep the subagent tools denied | No new trust-chain code. | An agy session cannot run an independent review. The two-review merge gate then needs a Claude Code session. |
| Trust the `TypeName` of each `invoke_subagent` call, with no binding | Small change. | A child call names no parent and no type. So the gates could not tell a reviewer child from the main session. |
| Bind each child to its parent and type in a protected store, and check the reviewer prompt (chosen) | The unmodified reviewer locks apply. A child that cannot be identified fails closed. | It reads two agy file layouts that agy does not document. A layout change can lock sessions until the adapter follows it. |

### Decision

| Topic | Decision | Reason |
|-------|----------|--------|
| Routing | `define_subagent`, `invoke_subagent`, `send_message`, and `manage_subagents` each have a strict args key list. The wrapper checks them after the fork, session, snapshot, and identity checks. | A live check showed that a subagent's tool calls run the hooks in `.agents/hooks.json`. |
| Unsafe options | `define_subagent` with `EnableMCPTools: true` gets `deny`. `define_subagent` with `EnableSubagentTools: true` gets `deny` in every conversation, the main session included. `invoke_subagent` with a `Workspace` other than absent, empty, or `inherit` gets `deny`. `TypeName: "image-generator"` gets `deny`. | MCP and image tools are not routed. A type with subagent tools exists only to start nested spawns, which the wrapper denies. A `branch` or `share` workspace omits the gitignored `.agents/hooks.json`, so no gate would run there. |
| Reviewer prompt | For `code-reviewer`, `security-reviewer`, `solution-architect`, and each configured `extra_review_agents` type, `define_subagent` gets `deny` unless `SystemPrompt` matches `.claude/agents/<slug>.md`. The match accepts the full file or its body without the leading YAML frontmatter, after line-end and edge-space normalization. A missing or symlinked agent file gets `deny`. | A caller could otherwise define a "reviewer" that always approves. Caller-supplied frontmatter is never removed, so it cannot hide instructions. |
| Saved definitions | A review-class `invoke_subagent` gets `deny` unless the same conversation passed the reviewer-prompt check for that type. The wrapper records each passed check under `<pin dir>/agy-subagents/defined/`. | The prompt check covers only `define_subagent`. agy can also start a type from a saved or file-based agent definition, which the wrapper cannot see. |
| Identity binding | PreToolUse on `invoke_subagent` writes a pending spawn record. A PostToolUse entry on `invoke_subagent` reads the child `conversationId` from the parent transcript and writes a bound record. The bound record is create-only. Both live under `<pin dir>/agy-subagents/`, which `_lib-protected-state.sh` protects. | The bound record gives each later child call its parent and `agent_type`. The wrapper adds both to the gate payload, so the unmodified reviewer locks apply. |
| Race fallback | When a child calls before PostToolUse ran, the wrapper reads the child's `.system_generated/messages/` folder for the "Message from Parent Agent" file. | agy can start the child before the parent's PostToolUse hook finishes. |
| Fail closed | A child that cannot prove its parent while another conversation in the fork has a pending review spawn counts as a reviewer. So does a confirmed child with no bound or pending record. A record from another fork, a malformed record, and a symlink in the store get `deny`. | An unidentified child must never run as the main session. |
| Reviewer limits | A review-class subagent cannot call `define_subagent`, `invoke_subagent`, or `manage_subagents`, or run `agy-hook.sh` directly. Without a parent active-reviewer marker, the wrapper arms a per-call lock for the child and removes it on exit. | A reviewer must stay read-only and must not start a writer. |
| Nested spawns and child messaging | Every recognised child conversation gets `deny` on `define_subagent` and `invoke_subagent`, review-class or not. A child also gets `deny` on `manage_subagents` with any `Action` except `list`. Any recognised child can call `send_message` only to its own parent conversation. jq compares the exact `Recipient` string, and an unknown parent gets `deny`. The main session keeps all four tools. | A grandchild has no parent binding, so the reviewer locks could not follow it. A child cannot start children, so `kill` and `kill_all` have no target of its own. A sibling `kill` or `send_message` could stop or steer a running review. A child keeps `manage_subagents` `list` and `send_message` to its own parent. |
| Session ID | The review-marker hooks read `APEXYARD_SESSION_ID` after `CLAUDE_CODE_SESSION_ID`. `GEMINI.md` tells an agy session to export `APEXYARD_SESSION_ID=<Conversation ID>` in the review-skill marker commands. | A PreToolUse hook cannot set an environment variable in agy's shell. The pi and opencode adapters gain the same fallback. |
| Child SessionStart | A child's SessionStart runs on the child's own `conversationId`. | Otherwise `clear-active-reviewer-marker.sh` in the child would clear the parent's markers. |
| Layout check | `bin/sync-agy-adapter.sh --check-subagent-layout` reads the agy transcripts and message files under the agy brain folder. It prints `OK`, `NO_DATA`, or `DRIFT`, and writes nothing. | The binding reads two agy file layouts that agy does not document. A person runs this check after an agy upgrade. |

### Risks and limits

- **Accepted limit: unrecognised child (S5j).** The wrapper cannot tell a child with no binding, no parent message, and no pending review spawn apart from the main session. It runs with main-session rights, without the reviewer locks, nested-spawn deny, or child `send_message` limit. The maintainer accepts this limit for #2168, and the S5j tests pin it. agy sends no `agent_type` or parent field, and subagents also fire SessionStart, so no cheap rule separates them.
- **Undocumented layouts.** The binding parses the parent transcript text "Created the following subagent:" and the child message title "Message from Parent Agent". An agy release can change either, and `--check-subagent-layout` then reports `DRIFT`. After such a change, the wrapper locks an unrecognised child as a reviewer only while a pending review spawn exists in this fork. A pending record expires after one day, or when a person removes it. Without one, the accepted S5j limit above applies. Run `--check-subagent-layout` after every agy upgrade.
- **Prompt check scope.** The `SystemPrompt` check covers only `define_subagent`. A review type from a saved or file-based agy agent definition gets `deny` at `invoke_subagent`, because no passed check exists for it. The wrapper writes the definition record at PreToolUse. If the person rejects that `define_subagent` call at agy's prompt, the record still exists. A saved definition of the same name could then run in that conversation. The wrapper cannot see which definition agy picks.
- **Stale pending records.** A pending review spawn that never got its PostToolUse binding stays for up to one day. During that time, an unbound conversation in the same fork that cannot prove its parent fails closed as a reviewer. A person clears it from a terminal outside agy. The person removes the stale files under `${APEXYARD_OPS_PIN_DIR:-$HOME/.claude/apexyard}/agy-subagents/pending/`. An agent cannot do this, because the gates protect the store. `docs/harnesses/agy.md` gives the steps.
- **Direct adapter runs.** The rule that stops a reviewer from running `agy-hook.sh` matches the command text only. It has no shell parser (AgDR-0267). It does not see a copy under another name, a path built at run time, or a run through another interpreter. The binding store does not depend on it. PostToolUse binds only from a PreToolUse pending record, a bound record is create-only, and the store is a protected target.
- **Shared fork state.** The pending and bound records live in the pin directory, which all sessions of the user share. The records carry the fork root, and the wrapper ignores records from another fork.

### Evidence

- A fork build of this change ran on agy CLI 1.5.14 to 1.5.17.
- In a person's live check on agy CLI 1.5.14, a custom `code-reviewer` subagent and a built-in `self` subagent both ran SessionStart and PreToolUse from `.agents/hooks.json`. Each subagent's `git add -A` got `deny` from `dispatch-bash.sh`. A `.env` read got `deny` from a `permissions.deny` rule. The `code-reviewer` subagent's `edit_file` of `.claude/settings.json` got `deny` from `block-protected-target-writes.sh`. Its `read_file` of `README.md` got `ask`.
- On the fork build, agy reviewer subagents posted real reviews and wrote valid review markers.
- No live agy run checked this port, or the saved-definition rule.
- Unit tests pass: `test_agy_subagents.sh` 112/112, `test_agy_adapter.sh` 404/404, `test_protected_agy_wiring.sh` 266/266, and `test_review_agent_detection.sh` 48/48. The subagent cases are a separate suite, so that each suite stays under the per-suite time cap.
- The nested-spawn cases (S4j) came from the code review. On the wrapper before that fix (fd7a7985), the seven deny cases fail: S4j1 to S4j5, S4j10, and S4j13. They got `ask`. S5j0 also fails there, because the allowed nested `invoke_subagent` calls leave pending records. The six cases that keep `list`, `send_message`, and the main session's calls pass on both versions.
- A second review found that a child's `Action` was read through a shell substitution, which drops a trailing newline. The wrapper now compares `.Action == "list"` inside jq. On 09a6fa3c, S4j6b (`"list\n"` from a bound child) fails with the generic argument reason. S5j2 and S5j3 pin the known limit for nested spawns: an unrecognised child's `invoke_subagent` and `define_subagent` get `ask`. They pass on 09a6fa3c and after.
- A security review found that a non-review child could call `send_message` to a reviewer sibling. The wrapper now checks `.Recipient == $pid` inside jq for every recognised child. Before the fix, S4j10b and S4j14 got `ask`, and S4j16 failed with the generic argument reason.
- On the adapter before this change (1532f42b), 99 of the new or changed cases fail. That count is 84 in `test_agy_subagents.sh` (the 14 S4j cases, S5j2, and S5j3 among them), 8 in `test_agy_adapter.sh`, 5 in `test_protected_agy_wiring.sh`, and 2 in `test_review_agent_detection.sh`. S5j0 and S5j pass on both versions. S5j2 and S5j3 fail there, because that adapter denies every subagent tool as unrouted.
