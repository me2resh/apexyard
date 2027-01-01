# Harness support: T3 Code

**Status:** T3 Code 0.1.18 can retry a thread after failed setup. The governed Codex launcher checks hook readiness at every turn. See [AgDR-0355](../agdr/AgDR-0355-t3-code-adapter.md).

T3 Code (`pingdotgg/t3code`) is an orchestration control plane. It runs coding harnesses (Claude Code, Codex, opencode, Cursor, and agy) inside managed threads and isolated Git worktrees. It also injects a `t3-code` MCP server (`delegate_task`, `t3_thread_*`, `t3_worktree_*`, `pull_request_*`, `schedule_task`, and session-dependent deferred-proxy `tool_call`).

T3 Code does **not** expose a standalone `PreToolUse` hook engine. Every mechanical gate stays in `.claude/hooks/*.sh` and runs inside the underlying provider harness that T3 Code launches ([AgDR-0086](../agdr/AgDR-0086-hooks-stay-bash-not-ported.md)).

## Turn on ApexYard for Codex development in T3 Code

1. Run `bash bin/sync-t3-adapter.sh --with-codex` from the ops fork. The generated project defaults to worktree threads.
2. Import the setup action in **Settings → Projects → Actions**. Join any setup commands with `&&` so failures propagate.
3. Add a separate **Codex CLI** provider under **Settings → Providers**. Set its **Command** to the absolute path of `harness-adapters/t3/codex-governed` in a trusted, stable ApexYard checkout.
4. Select that provider for governed development. Set it as the project default where appropriate. If Codex is outside `PATH`, set `APEXYARD_T3_CODEX_BIN` for the provider and the setup action.
5. Run setup in the development worktree. Open Codex from that checkout and review and trust the generated hooks through `/hooks`. Restart the agent session if Codex uses an older configuration.
6. Check readiness with `bash bin/sync-t3-adapter.sh --check-codex-hooks`. Use the same Codex executable and configuration as the provider, including `CODEX_HOME` when configured.

A synchronous setup failure stops the initial T3 turn. T3 0.1.18 lets later messages reach the provider without rerunning setup. The governed launcher checks the current Codex thread before it forwards each turn request, including these retries. T3 can also skip setup for agent-initiated worktrees below Full access. [T3 action behavior](https://t3.codes/docs/t3-json)

Codex can also start turns by itself, for example for a goal or a subagent. The launcher checks each turn that Codex reports as started. When the check fails, it interrupts the turn and pauses the goal. A tool call can run before the interrupt takes effect.

The launcher forwards only the requests that T3 Code 0.1.18 sends. It refuses every other request, including direct commands, direct MCP tool calls and direct file writes. No hook sees those requests. A newer T3 Code release can need a new entry in `codex-governed`. The error message names the refused request.

Use the governed provider for these checks. For installations that require every developer to use it, lock provider selection through managed configuration. The launcher currently supports local Codex app-server sessions at the root of an ApexYard ops checkout. Follow the [workflow gates](../../.claude/rules/workflow-gates.md) for planning, design review, implementation, PR checks, merge approval, and QA.

## Enforcement vs advisory today

Enforcement inside T3 Code depends on which underlying harness runs the thread:

| Provider in T3 Code | Enforces ApexYard Bash/file gates? | T3-specific notes |
|---------------------|------------------------------------|-------------------|
| **Claude Code** | Yes (native `.claude/settings.json`) | Full Bash/file gate support by default. |
| **Codex** | Yes, with enabled and trusted hooks | Select the governed launcher to require readiness on every turn. Approve new or changed hooks through `/hooks`. |
| **opencode** | Yes (`.opencode/plugins/apexyard.ts`) | Run with `--auto` so commands reach the hooks. Reconciled via `--worktree-setup`. |
| **pi** | Yes (`.pi/extensions/apexyard/`) | Headless runs require `-a`/`--approve`. Reconciled via `--worktree-setup`. |
| **Cursor** | IDE only (`.cursor/hooks.json`) | `cursor-agent` CLI ignores hooks. |
| **agy** (Antigravity CLI) | Yes (`.agents/hooks.json`) | `agy-hook.sh` intentionally denies all `mcp_*` tools, including `mcp_t3-code_*` (see [Security boundary](#security-boundary-mcp_t3-code_)). |

ApexYard routes native shell and patch calls through its existing checks. When Codex or Claude Code sends a T3 MCP call to the wildcard hook, ApexYard permits named read, preview, and coordination tools. It blocks direct PR mutations, tracker state changes, delegation, automation, and the deferred tool proxy. Use the established ApexYard commands for those SDLC operations. Run independent review in a separately verified checkout with trusted hooks.

T3's own UI, other agents, and actions outside provider hooks operate outside that hook boundary. Enforce merge requirements at the repository host with protected branches, required CI, independent review, and limited merge permissions. PRD approval, pre-build design review, and QA sign-off still follow the ApexYard workflow and require their normal records. The existing design and architecture merge gates check reviewed PR revisions where applicable.

## How it works

### 1. Project config (`t3.json`) and worktree lifecycle

```bash
bash bin/sync-t3-adapter.sh                    # generate t3.json
bash bin/sync-t3-adapter.sh --check            # file-only drift check
bash bin/sync-t3-adapter.sh --clean            # remove unmodified generated t3.json
```

`bin/sync-t3-adapter.sh` writes `t3.json` with repo-relative commands only:

- **`ApexYard Setup Worktree`** (`runOnWorktreeCreate: true`, `async: false`) runs `bash bin/sync-t3-adapter.sh --worktree-setup`.
- **`ApexYard Check Providers`** runs `bash bin/sync-t3-adapter.sh --check-providers`.
- The generator adds these optional project scripts when `$ROOT` contains them: `ApexYard Hook Tests`, `ApexYard Docs Lint`, `ApexYard Ownership Check`, and `ApexYard Status`.

The ownership manifest (`.claude/ownership-manifest.yaml`) classifies root `t3.json` as `owner: adopter`. Sync and `--clean` keep a `t3.json` file that differs from generated output. They compare all 16 `--with-*` flag combinations. Pass `--force` to override this check.

`--worktree-setup` uses `git worktree list --porcelain -z` (with scrubbed Git env vars) to locate the primary non-bare worktree root. It reconciles adapters already installed in the current or primary checkout, plus any explicit `--with-agy`, `--with-codex`, `--with-opencode`, or `--with-pi` flags. For Codex, it runs a full install into a fresh worktree and reconciles only when a Codex install already exists. It rejects symlinks at every relevant path component and fails if any requested installer or expected output is missing.

### 2. Provider compatibility check

```bash
bash bin/sync-t3-adapter.sh --check-providers
```

Prints a read-only status separating `verified`, `present`, `drifted`, `unsafe`, and `missing` across `t3.json` and all six underlying harnesses. This inventory reports files. Use `--check-codex-hooks` for Codex runtime trust. The governed launcher checks the same hook definitions in the app server that will run the turn. Codex can load an identical trusted hook configuration from the main Git checkout.

### 3. Durable T3 Workflows (opt-in, Labs feature)

Starter templates live under `harness-adapters/t3/workflows/`:

- `apexyard-checks.ts`: records a supplied check summary and asks for operator confirmation before continuing. It does not run repository checks itself.
- `apexyard-pr-review.ts`: records operator intent for PR review and merge handoff (`authoritativeGateVerified: false`). It does not verify Rex/CI/SHA markers or authorize merges.

Workflows is a **Labs feature** in T3 Code and is **off by default**. Enable it in T3 Code settings before running installed workflows. Install only the two allowlisted templates opt-in:

```bash
bash bin/sync-t3-adapter.sh --install-workflows
# honors T3CODE_WORKFLOWS, else ${T3CODE_HOME:-$HOME/.t3}/workflows
# or pass an explicit directory:
bash bin/sync-t3-adapter.sh --install-workflows --workflows-dir /path/to/workflows
```

Both templates use erasable TypeScript with zero `effect` imports, matching T3 Code's injected globals (`T3`, `Effect`, `Schema`, `Option`).

### 4. T3 orchestration and `t3-code` MCP bridge

| T3 Code tool / action | ApexYard rule |
|-----------------------|---------------|
| `delegate_task`, `t3_thread_launch`, `t3_thread_send` | The wildcard hook blocks these agent calls. Prepare and verify any new development or review checkout before sending work to it. |
| Independent reviews (`/code-review`, `/security-review`, `/design-review`) | Use a separate reviewer context and follow the corresponding review skill. |
| `pull_request_merge`, PR mutations, tracker state changes | Use ApexYard's review and approval commands. The wildcard hook rejects these T3 MCP calls. |
| `schedule_task`, `tool_call` | The wildcard hook blocks these calls because they can initiate work outside the checked provider session. |

## Security boundary: `mcp_t3-code_*`

`harness-adapters/agy/agy-hook.sh` denies every `mcp_*` tool by default ([AgDR-0325](../agdr/AgDR-0325-agy-harness-adapter.md)). This adapter keeps that policy unchanged:

- `mcp_t3-code_delegate_task` can start a child agent on another provider or in a separate `isolation: "worktree"` checkout that omits the gitignored `.agents/hooks.json`.
- `mcp_t3-code_tool_call` (session-dependent deferred proxy) can invoke arbitrary T3 tools, including server-configuration updates and thread creation.

Allowlisting `mcp_t3-code_*` in `agy-hook.sh` would weaken the fail-closed trust chain. Any future `agy` + T3 MCP delegation support requires its own audited AgDR.

## Live startup and retry test

In a disposable landing-page project, T3 Code 0.1.18 created a worktree and ran setup. Setup installed the generated hooks and T3 stopped the initial turn when readiness failed. The default Codex provider then started on retry.

After selecting the governed provider, the same thread rejected an untrusted retry before the model ran. Once the fixture hooks had trust, Codex rejected a native patch before ticket declaration. The same thread declared an open ticket through the local tracker and created the landing page. It rejected a later turn after hook drift and resumed after the operator restored the generated file. A live call to `t3_thread_configure` also reached the ApexYard tool gate and returned a denial.

## Local acceptance before rollout

Start a fresh T3 worktree for a landing page. Record the approved PRD, design and UI review, and an open ticket with acceptance criteria and a ship plan. Confirm the imported setup action runs and passes the Codex trust check. Verify the running T3 session blocks a source edit before ticket declaration, permits the edit after `/start-ticket`, and refuses direct PR mutations through T3 MCP. Run the normal PR checks, independent review, per-PR human approval, and browser QA, and retain the gate outcomes and elapsed times.

Retry the failed thread with the governed provider selected and confirm it refuses the turn before you trust the hooks. Starter Workflows record operator intent. Live Workflow loading remains a separate acceptance check.

## Related AgDRs

- [AgDR-0355](../agdr/AgDR-0355-t3-code-adapter.md): T3 Code orchestrator adapter
- [AgDR-0086](../agdr/AgDR-0086-hooks-stay-bash-not-ported.md): hooks stay bash
- [AgDR-0088](../agdr/AgDR-0088-codex-adapter-generation.md): Codex adapter generation
- [AgDR-0092](../agdr/AgDR-0092-opencode-gate-adapter.md): opencode gate adapter
- [AgDR-0151](../agdr/AgDR-0151-native-first-cursor-overlay.md): native-first Cursor overlay
- [AgDR-0250](../agdr/AgDR-0250-session-keyed-exemption-markers.md): session-keyed markers
- [AgDR-0325](../agdr/AgDR-0325-agy-harness-adapter.md): agy harness adapter
