# Scenarios

A scenario states one expected behaviour as Given, When, and Then lines.
Tickets, PR bodies, code reviews, and QA reports use the same format. AgDR-0327 records the decision.

## Format

Put the scenarios under a `## Scenarios` heading. Use one fenced `gherkin` block.

```gherkin
Scenario: <short name>
  Given <the starting state>
  When <the action>
  Then <the expected result>
```

1. Write at least one scenario for each acceptance criterion.
2. Give each scenario one `Given` line, one `When` line, and one `Then` line.
3. Add `And` lines after a `Given`, `When`, or `Then` line when a step needs more detail.
4. Write a `Then` line that a person or a test can check.
5. Use the words of the acceptance criterion.

## No behaviour change

A task with no behaviour change has no scenario. A dependency bump is an example.
Write this line under the `## Scenarios` heading, then the reason:

```text
none (no behaviour change). Reason: <why no behaviour changes>
```

## Where each role uses the scenarios

| Role | Use |
|------|-----|
| Ticket author | Writes the scenarios in the ticket |
| PR author | Copies the scenarios into the PR body and adds evidence for each scenario |
| Code reviewer (Rex) | Reports each scenario as Met, Not met, or Not verifiable, with evidence |
| QA engineer (Salim) | Uses each scenario as a test case and reports PASS, FAIL, or INCOMPLETE, with evidence |

Scenarios are plain text. No tool runs them as tests.
