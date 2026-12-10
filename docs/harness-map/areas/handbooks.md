---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - "handbooks/**"
  - "rule-tests/**"
version: 1
status: active
paths:
  - "handbooks/**"
  - "rule-tests/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: handbooks

Reusable standards selected by path and language.

- Read architecture and general handbooks for all applicable reviews. Read language and domain handbooks when their selectors match.
- Private custom-handbooks add a second standards layer. Resolve it through portfolio path helpers.
- Domain handbooks declare path globs. Preserve the front matter and generated indexes.
- Reuse `bin/kb-index` and `bin/kb-migrate` for handbook metadata operations.
- Reliability items use a heading plus Trigger, Check, and Source lines. Use the existing loader format.
- A handbook rule case mirrors its handbook path under `rule-tests/`. It requires a rule field and Must flag fenced sample.
- Must not flag is optional. Static format checks do not prove that an agent understands a rule.
- Tests include test_kb_index.sh, test_kb_migrate.sh, and test_kb_rule_tests.sh under `.claude/hooks/tests/`.

## Last verified

Last verified: 2026-12-10 at eeb6806e.
