<!--
Title format: type(TICKET): description   — e.g. feat(#42): add session refresh
Target the `dev` branch, not `main`. One ticket per PR.
The sections below are REQUIRED — the validate-pr-create hook + Rex check for them.
-->

## Summary

<!-- Use the controlled technical writing profile from .claude/rules/writing-standard.md.
     Use short complete sentences. Use active voice. State one fact in each sentence.
     Say what changed and why it matters. -->

-
-

## Decisions made for you

<!-- Required. List defaults chosen, scope cut, and conflicting requirements with their resolutions.
     Explain each choice and its reason. Use "None" only with a one-line reason.
     Rex checks specificity. This section does not add a blocking hook check. -->

-

## Approach

<!-- Optional for Standard changes. Remove this section when it does not apply.
     This section creates no file and triggers no gate.
     Heavy changes use /tech-design for a full technical design. -->

### Delta

<!-- State what changes and why. -->

### Decisions

<!-- Give each decision and the standard it follows, or "no project standard". -->

### Verification

<!-- State how checks prove the approach works. -->

## Scenarios

<!-- Copy the scenarios from the linked ticket. Format: docs/skills/shared/scenarios.md.
     Add the evidence for each scenario: a test name, a command output, or a check.
     If the ticket says "none (no behaviour change)", copy that line and the reason.
     If the ticket has no Scenarios section, remove this section.
     The PR creation hook warns when the ticket has scenarios and this section is missing.
     The warning never blocks. -->

```gherkin
Scenario: <name from the ticket>
  Given <starting state>
  When <action>
  Then <expected result>
```

Evidence: <test name, command output, or check>

Safe to deploy on merge: how? <route and one line of how>

## Testing

<!-- How a reviewer verifies this. Commands run, what passed. -->

1.

## Glossary

<!-- Define any non-obvious terms used above, so any reviewer can follow.
     Every PR is a learning opportunity — even one row helps. -->

| Term | Definition |
|------|------------|
|      |            |

<!--
Closes #<issue>   (use one Closes per PR; release PRs use the multi-close marker)
If this introduces a library / pattern / architecture choice, link an AgDR:
docs/agdr/AgDR-NNNN-<slug>.md
-->
