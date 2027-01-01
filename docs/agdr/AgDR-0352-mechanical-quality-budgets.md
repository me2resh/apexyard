---
id: AgDR-0352
timestamp: 2027-01-02T12:00:00Z
agent: abedmohamed258
model: zai/glm-5.3
session: z.ai-sandbox
trigger: user-prompt
status: executed
category: patterns
---

<!-- This artifact uses the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Mechanical quality budgets

> In the context of agent-written code, facing unmeasured code size and shape, I decided to add a deterministic quality-budgets gate with a shrinking baseline, to hold the mechanical floor before review, accepting grandfathered legacy violations as recorded debt.

## Context

Code standards lived as prose in `.claude/rules/code-standards.md`. Nothing
measured file length, function length, nesting, or ternary chains. The
framework tree carried 158 budget violations across 81 files at measurement.

Review attention is the scarce resource. A 1,200-line file can merge when
review attention lands elsewhere. The framework already treats process rules
as hooks, not prose. Quality budgets were the remaining prose-only standard.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| Keep the prose-only standards | No new machinery | Nothing measures the budgets. Violations merge when review misses them. |
| Per-topology linter configs | Precise per language | Needs node and per-stack setup. Covers only that stack. No shell or python coverage by default. |
| Hard gate with no baseline | Strict from day one | Blocks adoption on legacy code. Forces a big-bang cleanup before any value. |
| Budget gate with a shrinking baseline | Adopts today. Records debt. Ratchets down. Cleaned violations cannot return. | One more committed file per repository. |

## Decision

Chosen: **a budget gate with a shrinking baseline**, because adoption must
work on a brownfield tree and the ratchet must be mechanical.

- `bin/quality-gate.py` scans with zero dependencies beyond python3.
- `.claude/quality-budgets-baseline.json` records error counts per file and
  rule.
- The gate fails only on violations above the recorded count.
- `--check-baseline` fails when a recorded count can go lower, so the
  baseline only shrinks.
- `.claude/hooks/check-quality-budgets.sh` nudges the agent after each write
  (PostToolUse, exit 2).
- `.github/workflows/quality-budgets.yml` runs the tree scan and the ratchet
  check on every pull request.

## Consequences

- The 158 pre-existing violations are recorded debt, not hidden. The count
  can only fall.
- A change that cleans violations must shrink the baseline in the same
  change.
- The hook degrades open: a missing python3 skips the check with a note. Red
  CI remains the hard enforcement. Governance gates fail closed. Quality
  feedback fails open. The asymmetry is deliberate.
- The escape hatch is counted. More than 10 `apexyard: allow` directives in
  one file is an error.
- Scope: python, js, ts, and shell files today. Other languages get the
  shared line checks.
- Generated trees stay outside the budgets: `marketplace/**` is extraction
  output and `workspace/**` holds registered clones with their own
  repositories.

## Artifacts

- Feature issue: me2resh/apexyard#2346
- Pull request: the branch feature/GH-2346-quality-budgets (linked in the issue)
- `.claude/rules/quality-budgets.md`
