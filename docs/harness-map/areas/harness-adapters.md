---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - "harness-adapters/**"
version: 1
status: active
paths:
  - "harness-adapters/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: harness-adapters

Transport canonical hooks into other coding harnesses.

- opencode and pi enter through `src/index.ts` and `src/gate-dispatcher.ts`.
- Reuse `_shared/derive-gates-core.ts`. It derives gate definitions from `.claude/settings.json`.
- Each runtime owns tool-name mapping, payload conversion, root resolution, and result translation. Keep approval logic in Bash.
- The packages use strict TypeScript, NodeNext, and Node 22 or later. Run npm test in each package.
- Tests cover derivation, dispatch, sessions, root resolution, and installer layout. Shared derivation has its own test file.
- opencode uses `.opencode/plugins/apexyard.ts` as a shim. Code lives beside the discovery directory.
- pi uses one extension directory with `index.ts`. Flat helper copies can break discovery.
- `bin/sync-t3-adapter.sh` prepares T3 worktrees. `t3/codex_hook_readiness.py` checks native Codex hook trust. `t3/codex-governed` requires it before each turn.
- `dispatch-bash.sh --shell-alias-only` guards structured T3 calls that the provider sends to the wildcard hook.
- `agy/agy-hook.sh` emits ask or deny. It does not emit allow or automatic approval.
- Read-tool mappings have runtime-specific limits. Do not invent a payload for an unverified tool.
- The opencode README has a stale pi comparison. Current pi code and README describe settings-derived gates.

## Last verified

Last verified: 2026-12-10 at eeb6806e.
