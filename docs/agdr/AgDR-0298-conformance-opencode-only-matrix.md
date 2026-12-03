# AgDR-0298: Conformance matrix runs opencode only

> The owner chose to remove pi and codex from the Conformance matrix until their keys are funded, and to move the opencode pin to 1.18.35.

## Context

This record amends [AgDR-0278](AgDR-0278-conformance-zero-cost-schedule.md) for [#2057](https://github.com/me2resh/apexyard/issues/2057).
AgDR-0278 kept pi and codex in the dispatch and `workflow_call` matrix.
Neither provider secret exists in the repository.
Every pi and codex job therefore fails closed, and any run that includes them is red.
The owner decided on 12 Nov 2026 to remove both harnesses until the owner funds their keys.

## Options Considered

| Option | Pros | Cons |
| --- | --- | --- |
| Keep pi and codex in the dispatch matrix | No workflow change. | Every dispatch and `workflow_call` run is red. |
| Remove them from the matrix, keep the steps | Runs are green when opencode passes. Re-adding is one line. | pi and codex have no CI coverage until keyed. |
| Delete the pi and codex steps | Smaller file. | Re-adding needs a larger change. |

## Decision

Chosen: **remove pi and codex from the matrix and keep their steps**.
The matrix is `["opencode"]` for every trigger.
A workflow comment lists how to re-add each harness and which secret it needs:
`CONFORMANCE_ANTHROPIC_API_KEY` for pi and `CONFORMANCE_OPENAI_API_KEY` for codex.
The opencode pin moves from `1.19.4` to `1.18.35`.
Version 1.18.35 is published on npm and is newer than the 1.18.0 free-tier minimum.
No assertion changes.
The fail-closed credential check stays for any harness that is re-added.

## Amendment 2026-12-03: bound the opencode turn (#2212)

The opencode job hung on `dev`.
The free model service stalled on the request.
opencode 1.18.35 waits 300 s for response headers and 300 s between chunks, then retries and never exits.
The job printed the model banner and then sat silent until the 10-minute job limit cancelled it.

The owner decided on 3 Dec 2026 to add limits and no retry loop.

- **Step time limit:** the drive step runs `timeout -k 15 480 opencode run ...`.
  The job limit is 12 minutes, so the step limit stays inside it.
  A first run showed opencode needs up to 256 s to start, so 300 s was too tight.
  The step uses `shell: bash`, so `pipefail` makes a timeout fail the step.
  opencode can ignore SIGTERM, so `-k 15` sends SIGKILL 15 s later.
- **Provider timeouts:** the scratch repo has `.opencode/opencode.json` with `headerTimeout` 60000, `chunkTimeout` 60000 and `timeout` 180000 for the `opencode` provider.
  A stalled provider now fails with a named error in about one minute after startup.
- **Output routing:** the turn keeps `2>&1 | tee turn.log`.
  opencode 1.18.35 prints tool results, including the hook's BLOCKED text, on stderr.
  The assert step reads `turn.log`, so stderr must stay in it.
  The turn does not use `--print-logs`, so no debug lines enter `turn.log`.
- **Debug log:** a step copies opencode's own log from its XDG data directory to `opencode-debug.log`.
  The artifact upload includes it with `turn.log`.
- **Fail-fast:** a stalled provider fails the job inside the step limit, and the reason is in `opencode-debug.log`.
  A healthy run keeps the same routing, so the assert step sees the same text as before.
