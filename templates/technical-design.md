<!-- Source: ApexYard · templates/technical-design.md · github.com/me2resh/apexyard · MIT -->
<!--
Required: Overview, Bounded contexts, Architecture, Implementation Plan, Risks & Mitigations, Security Considerations, Testing Strategy, Approvals.
Conditional: Domain Model, API Design, Data Model, Open Questions.
Delete a conditional section that has no content. Do not write "N/A". Replace every [placeholder] or write TBD. Delete this comment before the design leaves Draft.
Rule: .claude/rules/writing-standard.md. Use the controlled technical writing profile. Use short complete sentences and active voice.
-->

# Technical Design: [Feature Name]

**Status**: Draft | In Review | Approved
**Author**: [Tech Lead / Engineer]
**Date**: YYYY-MM-DD
**PRD**: [Link to PRD]
**PRD version**: [Short commit SHA of the PRD on the base branch that this design covers, from `git log -1 --format=%h origin/<base-branch> -- <prd-path>`]

---

## Overview

### Summary

[Two to five sentences a reader can act on without reading further. Outcome: what we are building. Reason: why. Decision: the approach chosen over the alternatives. Next action: what happens after approval.]

### Goals

- [Goal 1]
- [Goal 2]

### Non-Goals

- [What we're explicitly not doing]

---

## Bounded contexts

[A small change that touches one product area writes only this line, and deletes the rest of this section: "One context: <name>".]

| Context | Change | Data that it owns |
|---------|--------|-------------------|
| [Context name] | [What this design changes in it] | [Data that no other context writes] |

- **Words with two meanings**: [A word, and its meaning in each context. Write "none" when each word has one meaning.]
- **Public interface**: [The functions, events or APIs that one context offers to another. Code in one context uses nothing else of the other.]

---

## Domain Model

### Entities

```
[Entity Name]
├── id: EntityId
├── field1: Type
├── field2: Type
└── Methods:
    ├── create()
    └── businessMethod()
```

### Value Objects

| Value Object | Fields | Purpose |
|--------------|--------|---------|
| [Name] | [fields] | [purpose] |

### Domain Events

| Event | Trigger | Data |
|-------|---------|------|
| [EventName] | [When raised] | [What data] |

---

## Architecture

### Component Diagram

For anything beyond a trivial design, prefer one of the dedicated architecture templates over an ad-hoc ASCII sketch — they're index-aware (`templates/architecture/README.md`) and render as Mermaid on GitHub:

- **As-is system context**: copy [`architecture/c4-context.md`](architecture/c4-context.md) (C4 L1).
- **As-is container topology**: copy [`architecture/c4-container.md`](architecture/c4-container.md) (C4 L2).
- **Limits, principles and reuse**: cite the project's [`architecture/vision.md`](architecture/vision.md). For a target state and migration path, use the Target state and Migration path sections of its optional [`vision-appendix.md`](architecture/vision-appendix.md).
- **Trust boundaries + data flows** (input to a STRIDE threat model): copy [`architecture/dfd.md`](architecture/dfd.md).
- **Time-ordered request flow** (auth handshake, payment flow, webhook callback): copy [`architecture/sequence.md`](architecture/sequence.md).

For a trivial design where one of those is overkill, the ASCII fallback below is fine.

```
[Draw your architecture here using text/ASCII]
```

### Data Flow

[Describe how data flows through the system. For non-trivial flows, link a [`architecture/dfd.md`](architecture/dfd.md) (data flow + trust boundaries) and/or a [`architecture/sequence.md`](architecture/sequence.md) (time-ordered walkthrough) instead of describing it inline.]

---

## API Design

### Endpoints

| Method | Path | Purpose | Auth |
|--------|------|---------|------|
| POST | /api/resource | Create resource | Required |
| GET | /api/resource/:id | Get resource | Required |
| PUT | /api/resource/:id | Update resource | Required |
| DELETE | /api/resource/:id | Delete resource | Required |

### Request/Response Examples

**POST /api/resource**

Request:

```json
{
  "field1": "value",
  "field2": 123
}
```

Response:

```json
{
  "id": "resource_123",
  "field1": "value",
  "field2": 123,
  "createdAt": "2026-01-21T00:00:00Z"
}
```

### Error Responses

| Status | Code | When |
|--------|------|------|
| 400 | INVALID_INPUT | Validation failed |
| 401 | UNAUTHORIZED | Not authenticated |
| 403 | FORBIDDEN | Not authorized |
| 404 | NOT_FOUND | Resource doesn't exist |
| 500 | INTERNAL_ERROR | Server error |

---

## Data Model

### Database Schema

| Field | Type | Key | Purpose |
|-------|------|-----|---------|
| id | UUID | Primary | Unique identifier |
| [field] | [type] | - | [purpose] |
| created_at | Timestamp | - | Record creation time |

### Access Patterns

| Access Pattern | Query |
|----------------|-------|
| Get by ID | Primary key lookup |
| List by user | Index on user_id |
| List by status | Index on status |

---

## Implementation Plan

### Tasks

| # | Task | Serves | Estimate | Dependencies |
|---|------|--------|----------|--------------|
| 1 | Create domain entities | US-1, FR-1 | 2h | - |
| 2 | Implement use cases | US-1, FR-1, FR-2 | 4h | 1 |
| 3 | Create API handlers | US-2, FR-3 | 2h | 2 |
| 4 | Set up database | FR-1 | 1h | - |
| 5 | Implement repository | FR-1 | 2h | 1, 4 |
| 6 | Write unit tests | US-1, US-2 | 3h | 1, 2 |
| 7 | Write integration tests | US-1, US-2 | 2h | all |

**Total Estimate**: X hours

**Serves**: List the PRD user stories (`US-n`) and requirements (`FR-n`) that each task delivers. `/design-review` runs `bin/check-traceability.sh`, which reports each story or requirement that no task serves. It also compares **PRD version** with the PRD on the base branch.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
|------|------------|--------|------------|
| [Risk 1] | Med | High | [How to mitigate] |
| [Risk 2] | Low | Med | [How to mitigate] |

---

## Security Considerations

- [ ] Authentication required on all endpoints
- [ ] Authorization checked for resource access
- [ ] Input validation at boundaries
- [ ] Sensitive data encrypted
- [ ] No PII in logs

---

## Testing Strategy

| Type | Coverage | Notes |
|------|----------|-------|
| Unit | Domain logic, 90%+ | All business rules |
| Integration | Use cases | Happy path + errors |
| E2E | Critical flows | If applicable |

---

## Open Questions

| Question | Owner | Status |
|----------|-------|--------|
| [Question 1] | [name] | Open |

---

## Approvals

| Role | Name | Date | Status |
|------|------|------|--------|
| Tech Lead | | | Author |
| Solution Architect (review) | | | Pending |
| Human approver (major designs) | | | Pending |
| Security (if needed) | | | Pending |
