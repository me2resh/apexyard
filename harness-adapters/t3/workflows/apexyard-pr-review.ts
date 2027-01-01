// ApexYard starter T3 Code Workflow: record operator intent for a PR review
// and merge handoff.
//
// IMPORTANT — NOT AN AUTHORITATIVE MERGE GATE:
//   - This template does NOT verify a Rex review marker, reviewed HEAD SHA,
//     CI check status, or ApexYard approval record.
//   - It does NOT run `gh pr merge` or authorize a merge mechanically.
//   - Governed merges must still pass ApexYard's established review and
//     approval path (block-unreviewed-merge.sh, CI, and per-PR human nod).
//
// Install opt-in via:
//   bash bin/sync-t3-adapter.sh --install-workflows
//
// Prerequisite: Workflows is a Labs feature in T3 Code (disabled by default).
// Enable it in T3 Code settings before running this workflow.
//
// Rules for T3 Code Workflows (erasable TypeScript, Node type stripping):
//   - Do NOT import from "effect". T3 Code injects T3, Effect, Schema, Option.
//   - Avoid enum, namespace, and constructor parameter properties.

const { workflow, step, ask, stop, title } = T3;

export default workflow(
  "apexyard-pr-review",
  {
    version: 1,
    payload: Schema.Struct({
      prUrl: Schema.String,
      ticket: Schema.String,
      reviewSummary: Schema.String,
    }),
  },
  Effect.fn(function* (payload) {
    yield* title(`ApexYard PR Intent: ${payload.ticket}`);

    const gateNote = yield* step(
      "record-review-summary",
      { returns: Schema.String },
      Effect.succeed(
        `Ticket ${payload.ticket} | PR ${payload.prUrl} | Supplied summary: ${payload.reviewSummary}`,
      ),
    );

    const reviewDecision = yield* ask("confirm-independent-review", {
      title: `Confirm independent review completed (not author context; unverified by this workflow). ${gateNote}`,
      choices: ["Confirmed", "Hold"],
    });

    if (Option.isNone(reviewDecision) || reviewDecision.value.choice !== "Confirmed") {
      return yield* stop(`Held before merge handoff: ${payload.ticket}`);
    }

    const mergeIntent = yield* ask("record-merge-intent", {
      title: `Record operator intent to merge ${payload.prUrl} (${payload.ticket}) via ApexYard's merge gate?`,
      choices: ["Proceed to gate", "Hold"],
    });

    if (Option.isNone(mergeIntent) || mergeIntent.value.choice !== "Proceed to gate") {
      return yield* stop(`Merge handoff held: ${payload.ticket}`);
    }

    return {
      prUrl: payload.prUrl,
      ticket: payload.ticket,
      operatorIntent: "proceed-to-apexyard-merge-gate",
      authoritativeGateVerified: false,
    };
  }),
);
