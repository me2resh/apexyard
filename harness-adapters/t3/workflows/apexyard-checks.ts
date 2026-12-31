// ApexYard starter T3 Code Workflow: record a supplied check summary and ask
// before continuing. This template does NOT execute repository checks itself;
// pass the summary produced by your check step.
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
//   - Durable step results are stored by T3 Code and replayed on restart.
//
// Note: starter template — verify against your installed T3 Code Workflows
// version before relying on it in production.

const { workflow, step, ask, stop, title } = T3;

export default workflow(
  "apexyard-checks",
  {
    version: 1,
    payload: Schema.Struct({
      label: Schema.String,
      summary: Schema.String,
    }),
  },
  Effect.fn(function* (payload) {
    yield* title(`ApexYard Checks: ${payload.label}`);

    const report = yield* step(
      "record-summary",
      { returns: Schema.String },
      Effect.succeed(payload.summary),
    );

    const decision = yield* ask("proceed", {
      title: `Supplied check summary for ${payload.label}: ${report}. Continue?`,
      choices: ["Continue", "Stop"],
    });

    if (Option.isNone(decision) || decision.value.choice !== "Continue") {
      return yield* stop("Stopped by operator");
    }

    return {
      label: payload.label,
      operatorIntent: "continue",
    };
  }),
);
