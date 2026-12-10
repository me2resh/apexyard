---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - "topologies/**"
version: 1
status: active
paths:
  - "topologies/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: topologies

Stack bundles and the runnable Next.js scaffold floor.

- The three bundles are `typescript-nextjs`, `python-fastapi`, and `go-data-pipeline`.
- Each bundle supplies VERSION, handbooks, templates, and golden-path CI. Only the Next.js tree has this runnable starter.
- Next.js routes enter at starter `src/app/api/health/route.ts` and `src/app/api/items/route.ts`.
- Reuse item validation in `src/domain/item.ts` and item operations in `src/application/items.ts`.
- Reuse `src/infrastructure/problem.ts` for stable problem responses. Non-JSON state changes return 415.
- Reuse `src/infrastructure/db.mjs` for migration, seed, reset, and item persistence. The store uses Drizzle and sql.js.
- The default database path is `data/app.db`. Tests override DATA_DIR. The seed name is seed-item.
- Reuse `sessionCookieHeader`. Only the exact COOKIE_SECURE value true adds Secure.
- The starter has no demonstrated complete login flow. Do not infer authentication from the cookie helper.
- Run scripts/run-gate.sh for lint, typecheck, build, coverage, and audit. Keep dependency pins exact.
- CI applies fault patches to prove that each gate rejects its target defect.
- Starter tests cover routes, item validation, cookies, and database lifecycle. Vitest runs files sequentially with an 80% line threshold.

## Last verified

Last verified: 2026-12-10 at 0a6844a7.
