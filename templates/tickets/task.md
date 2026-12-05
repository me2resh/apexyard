<!-- Source: ApexYard · templates/tickets/task.md · github.com/me2resh/apexyard · MIT -->
<!--
Required: Driver, Scope, Acceptance Criteria, Scenarios, Ship plan, Glossary.
Scenarios: write at least one scenario for each acceptance criterion. Each scenario has one Given, one When, and one Then line. And lines are allowed.
A task with no behaviour change replaces the scenarios with this line: "none (no behaviour change)", then the reason.
Conditional: Risks / Dependencies.
Delete a conditional section that has no content. Do not write "N/A". Replace every {{placeholder}} or write TBD. Delete this comment before filing.
Rule: .claude/rules/writing-standard.md. Use the controlled technical writing profile. Use short complete sentences and active voice.
-->

**[{{type}}] {{title}}**

## Driver

{{driver}}

## Scope

{{scope}}

## Ship plan

{{ship_route}}: {{ship_how}}

<!-- Route: invisible, backward-compatible, or complete. State how in one line. -->

## Acceptance Criteria

{{acceptance_criteria}}

## Scenarios

```gherkin
Scenario: {{scenario_name}}
  Given {{precondition}}
  When {{action}}
  Then {{outcome}}
```

## Risks / Dependencies

{{risks}}

## Glossary

| Term | Definition |
|------|------------|
| {{glossary_term_1}} | {{glossary_definition_1}} |
