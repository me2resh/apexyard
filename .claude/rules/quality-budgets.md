# Quality Budgets

Use this rule when you write or review source code. The budgets are the
mechanical floor of the code standards. `bin/quality-gate.py` enforces them.
The hook `.claude/hooks/check-quality-budgets.sh` nudges the writer at edit
time. CI fails a pull request that adds violations.

## Budgets (errors)

| Budget | Limit |
|--------|-------|
| File length | 1,000 non-blank lines |
| Function length | 80 non-blank lines |
| Nesting depth | 5 levels |
| Parameters per function | 5 |

Other errors: nested ternaries, empty catches, `eval`, `exec`, `new Function`,
`shell=True`, `debugger` and `breakpoint()` leftovers.

## Warnings

Warnings do not fail a run. `--strict` promotes them to errors. The warning
list: a TODO without a ticket reference, a line over 200 characters,
`console.log` in src, commented-out code, bare `any`, boolean traps.

## The baseline

`.claude/quality-budgets-baseline.json` records existing error counts per
file and rule. The gate fails only on violations above the recorded count.
Record legacy debt instead of hiding it:

1. Run `python3 bin/quality-gate.py --update-baseline`.
2. Commit the baseline in the same change that adopts the gate.

The baseline may only shrink. When a change cleans violations, shrink the
baseline in the same change. CI runs `--check-baseline` and fails on a stale
entry, so a cleaned violation cannot return.

## The escape hatch

Write `apexyard: allow <rule>` on the offending line. Write
`apexyard: file-allow <rule>` anywhere in the file. Give the reason inside
the comment. Directives are counted. More than 10 in one file is an
`allow-abuse` error. Fix the code, not the gate.

## Where the budgets apply

The budgets cover Python, JavaScript, TypeScript, and shell files. The
configuration lives at `.claude/quality-budgets.json` in the repository being
scanned. A repository without a config gets the defaults and an empty
baseline.

Decision record: [`docs/agdr/AgDR-0352-mechanical-quality-budgets.md`](../../docs/agdr/AgDR-0352-mechanical-quality-budgets.md).
Enforced by `.claude/hooks/check-quality-budgets.sh` and
`.github/workflows/quality-budgets.yml`.
