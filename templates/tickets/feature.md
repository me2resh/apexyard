<!-- Source: ApexYard · templates/tickets/feature.md · github.com/me2resh/apexyard · MIT -->
<!--
Required: User Story, Acceptance Criteria, Scenarios, Ship plan, Glossary.
Scenarios: write at least one scenario for each acceptance criterion. Each scenario has one Given, one When, and one Then line. And lines are allowed.
Conditional: Design Notes, Out of Scope, Effort Estimate.
Delete a conditional section that has no content. Do not write "N/A". Replace every {{placeholder}} or write TBD. Delete this comment before filing.
Rule: .claude/rules/writing-standard.md. Use the controlled technical writing profile. Use short complete sentences and active voice.
-->

**[Feature] {{title}}**

## User Story

As a {{persona}}, I want {{goal}} so that {{benefit}}.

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

## Design Notes

{{design_notes}}

## Out of Scope

{{out_of_scope}}

## Effort Estimate

TBD

## Glossary

| Term | Definition |
|------|------------|
| {{glossary_term_1}} | {{glossary_definition_1}} |
