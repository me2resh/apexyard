---
id: AgDR-0355
timestamp: 2026-12-31T00:00:00Z
agent: platform-engineer
model: multiple
session: GH-2343
trigger: user-prompt
status: executed
category: architecture
---

# AgDR-0355: Run ApexYard gates in T3 Code providers

> In the context of coding agents that T3 Code starts in separate worktrees,
> facing missing provider configuration, untrusted hooks and tool calls that use no shell,
> I decided to keep every gate in the provider's hooks and to check Codex hook readiness before each turn,
> to achieve the same gates as in a terminal session,
> accepting that operators must select the governed provider.

## Context

T3 Code starts coding providers and can create a separate Git worktree for each thread. New worktrees may lack generated provider configuration, and Codex can skip untrusted hooks. T3's structured MCP operations can also reach the forge, tracker, and other agents without issuing a shell command.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Setup action only | No launcher to maintain | T3 Code 0.1.18 can retry a thread after a failed setup, so an untrusted turn can start |
| Setup action, governed launcher and wildcard hook | Each turn is checked, and the existing hooks stay the one policy source | Operators must select the provider. The launcher depends on the Codex app-server protocol |
| Permit all T3 MCP calls | No tool list to maintain | A structured call can merge a pull request or start an agent without a gate |

## Decision

Use T3 project actions to install the provider adapter. Keep the SDLC gates in the canonical ApexYard hooks.

- `bin/sync-t3-adapter.sh` generates the project actions and reconciles adapters in the checkout. The operator imports the actions into T3.
- Codex setup requested with `--with-codex` requires observed hook trust. `--check-codex-hooks` checks for drift and reads the Codex app server's hook configuration and trust state. The check uses Python 3 and the local Codex executable.
- The governed Codex launcher requires trusted, generated PreToolUse hooks before forwarding each turn to the app server. It checks the app server that will execute the turn. It also checks each turn that Codex starts by itself, and interrupts the turn when the check fails. It forwards only the requests that T3 Code 0.1.18 sends. It refuses direct commands, MCP tool calls and file writes, because no hook sees them.
- The wildcard hook permits named T3 read, preview, and coordination calls. It blocks mutations, automation, and other calls that would operate outside the current session's gates. The agy adapter continues to deny unrouted MCP calls.
- `limit-reviewer-writes.sh` sends a reviewer's `apply_patch` call through the patch dispatcher. A Codex reviewer can save its review body in the sanctioned folder. A patch with any other target stays blocked.
- The starter T3 Workflows record operator intent. Review, CI, and approval decisions continue to use ApexYard's existing records.

## Consequences

Operators select the governed Codex provider for development. T3 controls whether the setup action runs. The launcher checks readiness even when T3 skips the action. A turn that Codex starts by itself can run a tool call before the interrupt takes effect. A new T3 Code release can send a request that the launcher does not know. The launcher refuses that request until someone adds it to the list.

The wildcard hook covers calls that the provider delivers. Repository-host rules protect merges from paths outside the provider. Planning and QA follow the existing SDLC approval process.

A live T3 Code 0.1.18 retry started the default Codex provider without repeating failed setup. The same retry with the governed provider stopped at the readiness check. After hook trust, the live ticket-first hook blocked a source edit. The same edit path accepted a patch after the canonical ticket command validated the local fixture ticket.

## Artifacts

- Ticket: me2resh/apexyard#2343

## References

- [T3 Code setup](../harnesses/t3-code.md)
- [Codex adapter generation](AgDR-0088-codex-adapter-generation.md)
- [Workflow gates](../../.claude/rules/workflow-gates.md)
