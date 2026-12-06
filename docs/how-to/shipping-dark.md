# Shipping dark

Each ticket must be safe to deploy to production on merge.
Shipping dark deploys code that users cannot reach yet.
Record the route and one line of how in the ticket's Ship plan.

## Flags

A flag controls whether users can reach a change.
Keep the flag off while a screen needs more work.
Test both flag states before enabling the change.
Name the owner and the condition for enabling the flag.
Remove the flag after the complete change works in production.

Example Ship plan: `invisible: behind a flag`.

## Expand and contract

Expand adds a compatible schema or API shape.
Contract removes the old shape after consumers stop using it.
Use separate expand and contract tickets by default.

For a column rename:

1. Add the new column without removing the old column.
2. Copy existing values to the new column.
3. Keep writes compatible while consumers change.
4. Verify that all consumers use the new column.
5. Remove the old column in the contract ticket.

Record rollback steps and consumer checks in each ticket.
Justify any single-step migration in its AgDR, the Agent Decision Record.

## Dark launches

A dark launch deploys a change before users can reach it.
Use an unlinked entry point only when direct access cannot expose unfinished work.
Use an admin-only path when authorized administrators need to verify the change.
Keep access checks on the server for restricted paths.
Verify the hidden change in production before exposing it.

Use `complete` when one ticket delivers the whole user-visible change.
See the [deployment rule](../../.claude/rules/workflow-gates.md#safe-to-deploy-on-merge) for all three routes.
