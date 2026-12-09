<!-- Source: ApexYard · templates/prd.md · github.com/me2resh/apexyard · MIT -->
<!--
Required: Summary; Overview (Problem Statement, Target User, Goals, Non-Goals, Success Metrics); User Stories; Requirements (Functional Requirements); Approvals.
Conditional: Edge Cases (under User Stories); Non-Functional Requirements (under Requirements); Design; Technical Notes; Launch Plan; Open Questions; Timeline.
Delete a conditional section that has no content. Do not write "N/A". Replace every [placeholder] or write TBD. Delete this comment before the PRD leaves Draft.
Rule: .claude/rules/writing-standard.md. Use the controlled technical writing profile. Use short complete sentences and active voice.
-->

# PRD: [Feature/Product Name]

**Status**: Draft | In Review | Approved | In Development | Complete
**Author**: [Product Manager]
**Created**: YYYY-MM-DD
**Last Updated**: YYYY-MM-DD

---

## Summary

[Two to five sentences a reader can act on without reading further. Outcome: what this delivers. Reason: why it matters. Decision: what was chosen, if a choice was made. Next action: what the reader must do now.]

---

## Overview

### Problem Statement

[What problem are we solving? Why does it matter?]

### Target User

**Primary**: [User type and description]
**Secondary**: [User type and description] (if applicable)

### Goals

1. [Goal 1 -- measurable]
2. [Goal 2 -- measurable]

### Non-Goals (Out of Scope)

- [What we are explicitly NOT doing]
- [Feature/scope we're deferring]

### Success Metrics

| Metric | Target | How Measured |
|--------|--------|--------------|
| [Metric 1] | [Target value] | [Analytics/survey/etc] |
| [Metric 2] | [Target value] | [How measured] |

---

## User Stories

### US-1: [Title]
>
> As a [user type], I want to [action], so that [benefit].

**Acceptance Criteria**:

- [ ] [Criterion 1]
- [ ] [Criterion 2]
- [ ] [Criterion 3]

**Scenarios** (at least one for each criterion, format in `docs/skills/shared/scenarios.md`):

```gherkin
Scenario: [Scenario for criterion 1]
  Given [starting state]
  When [action]
  Then [expected result]
```

---

### US-2: [Title]
>
> As a [user type], I want to [action], so that [benefit].

**Acceptance Criteria**:

- [ ] [Criterion 1]
- [ ] [Criterion 2]

**Scenarios** (at least one for each criterion, format in `docs/skills/shared/scenarios.md`):

```gherkin
Scenario: [Scenario for criterion 1]
  Given [starting state]
  When [action]
  Then [expected result]
```

---

### Edge Cases

| Scenario | Expected Behavior |
|----------|-------------------|
| [Edge case 1] | [What should happen] |
| [Edge case 2] | [What should happen] |

---

## Requirements

### Functional Requirements

| ID | Requirement | Serves | Priority | Notes |
|----|-------------|--------|----------|-------|
| FR-1 | [Requirement description] | US-1 | Must | |
| FR-2 | [Requirement description] | US-1 | Should | |
| FR-3 | [Requirement description] | US-2 | Could | |

**Priority Key**: Must (required for launch) | Should (important) | Could (nice to have)

**Serves**: List the user stories (`US-n`) that each requirement delivers. Every user story needs at least one requirement. `bin/check-traceability.sh` checks both rules.

### Non-Functional Requirements

| Category | Requirement | Target |
|----------|-------------|--------|
| Performance | [e.g., Page load time] | [e.g., < 2 seconds] |
| Security | [e.g., Authentication] | [e.g., OAuth 2.0] |
| Accessibility | [e.g., WCAG compliance] | [e.g., Level AA] |

### Traceability

Use this table only when the project plans its work with ORBIT. Map each user story to the ORBIT acceptance criteria (`acN-M`) that deliver it. `bin/check-traceability.sh --orbit` checks that each listed criterion is in an ORBIT slice.

| Story | ORBIT criteria |
|-------|----------------|
| US-1 | ac1-1, ac1-2 |
| US-2 | ac2-1 |

---

## Design

### User Flow

```
[Start]
    |
    v
[Step 1: User action]
    |
    v
[Step 2: System response]
    |
    +---> [Success path]
    |
    +---> [Error path]
```

### Wireframes / Mockups

[Attach images or link to design files]

---

## Technical Notes

### Dependencies

| Dependency | Type | Status | Owner |
|------------|------|--------|-------|
| [Dependency 1] | Internal/External | Ready/Blocked | [Team] |

### Technical Constraints

- [Constraint 1]
- [Constraint 2]

---

## Launch Plan

### Rollout Strategy

- [ ] All users at once
- [ ] Phased rollout
- [ ] Beta program first

---

## Open Questions

| Question | Owner | Status | Resolution |
|----------|-------|--------|------------|
| [Question 1] | [Who decides] | Open | |

---

## Timeline

| Milestone | Target Date | Status |
|-----------|-------------|--------|
| PRD Approved | YYYY-MM-DD | |
| Design Complete | YYYY-MM-DD | |
| Dev Complete | YYYY-MM-DD | |
| QA Complete | YYYY-MM-DD | |
| Launch | YYYY-MM-DD | |

---

## Approvals

| Role | Name | Date | Status |
|------|------|------|--------|
| Product Manager | | | Author |
| Human approver (product) | | | Pending |
| Tech Lead | | | Pending |
| UI Designer | | | Pending |
