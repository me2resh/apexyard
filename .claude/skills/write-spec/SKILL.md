---
name: write-spec
description: Write a feature spec or PRD from a problem statement or feature idea. Use when creating product requirements documents.
argument-hint: "<feature or problem statement>"
---

# /write-spec: Feature Specification

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

Write a feature specification or product requirements document (PRD).

## Activated role

When `/write-spec` runs, activate the **[Product Manager](../../../roles/product/product-manager.md)** role. They own PRD creation, user stories, and acceptance criteria. For roadmap-level prioritisation calls, escalate to the **human approver** (AgDR-0301).

Design-heavy features should also involve the **[UI Designer](../../../roles/design/ui-designer.md)** (for user flows and component specs) once the PRD has a problem statement. Technical feasibility review happens at the Tech Design phase, not here: the `/write-spec` output hands off to the [Tech Lead](../../../roles/engineering/tech-lead.md) who activates for Phase 2.

See [`.claude/rules/role-triggers.md`](../../rules/role-triggers.md) for the full activation protocol.

## Usage

```
/write-spec SSO support for enterprise
/write-spec Users want to export data as CSV
/write-spec We need better onboarding
```

## Workflow

### 1. Understand the Feature

Accept any of: a feature name, a problem statement, a user request, or a vague idea.

### 2. Gather Context

Ask conversationally:

- **User problem**: what problem does this solve? Who experiences it?
- **Target users**: which user segment(s)?
- **Success metrics**: how will we know this worked?
- **Constraints**: technical, timeline, dependencies?
- **Prior art**: has this been attempted before?

### 3. Pull Context from Connected Tools

If the project has integrations available:

- **GitHub Issues** (the default tracker): search for related issues, epics, or features in the project's repo. Teams using other trackers (Linear, Jira) can substitute the equivalent search.
- **Notion / Confluence**: search for related research, specs, or design docs
- **Figma**: pull related mockups or wireframes

### 4. Generate the PRD

Resolve the PRD template via the portfolio helper so adopter overrides win when present:

```bash
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-read-config.sh"
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-portfolio-paths.sh"
template=$(portfolio_resolve_template prd.md)   # → custom-templates/prd.md if present, else templates/prd.md
```

Single-fork adopters (no `portfolio` block) and adopters with no override fall straight through to `templates/prd.md`. Adopters who want a customised PRD shape drop their version at `<private_repo>/custom-templates/prd.md`. See `templates/README.md` for the path-mirroring convention.

Read `.claude/rules/writing-standard.md` before drafting. Treat the resolved template as the source of truth: keep required sections, remove empty conditional sections, replace unknown required values with `TBD`, and delete the guidance comment before filing.

The PRD should include:

```markdown
# {Feature Name} — PRD

## Problem Statement
## Goals
   3–5 specific, measurable outcomes

## Non-Goals
   3–5 things explicitly out of scope

## User Stories
   As a [user type], I want [capability] so that [benefit]

## Requirements
### Must-Have (P0)
### Nice-to-Have (P1)
### Future (P2)

## Success Metrics
### Leading Indicators (days–weeks)
### Lagging Indicators (weeks–months)

## Open Questions
## Timeline
```

The list above is illustrative. Use the resolved template's Required and Conditional guidance. Do not add an empty conditional section only because it appears in this example.

### 5. Check Traceability

Run the PRD-only traceability check after you save the draft. Resolve the ApexYard ops fork first, as `docs/skills/shared/ops-root.md` describes. A managed-project clone has no `bin/` folder, so do not use the current repository root:

```bash
ops_root=$(p="${APEXYARD_OPS_PIN_DIR:-$HOME/.claude/apexyard}/ops-root-${CLAUDE_CODE_SESSION_ID:-}"; r=""; [ -z "${APEXYARD_OPS_DISABLE_PIN:-}" ] && [ -f "$p" ] && IFS= read -r r < "$p"; [ -f "$r/.claude/hooks/_lib-ops-root.sh" ] || { r="$PWD"; while [ -n "$r" ] && [ ! -f "$r/.claude/hooks/_lib-ops-root.sh" ]; do r=${r%/*}; done; }; [ -f "$r/.claude/hooks/_lib-ops-root.sh" ] && . "$r/.claude/hooks/_lib-ops-root.sh" && resolve_ops_root) && [ -n "$ops_root" ] || { echo "No ops root. See docs/skills/shared/ops-root.md." >&2; exit 1; }
"$ops_root/bin/check-traceability.sh" --prd '<prd-path>'
```

The check confirms that every user story has a requirement and that every requirement serves a user story. Report each `BLOCK` line to the author as a gap to fix. Report each `WARN` line as advice. The check is advisory. Continue the skill when it exits non-zero. See me2resh/apexyard#1749.

### 6. Review and Iterate

After generating the draft: ask if sections need adjustment, offer follow-ups.

### 7. Create the Tracking Ticket

Offer to create an epic / feature ticket in the team's tracker with the PRD content.

### 8. ORBIT next step

Read the project's `orbit.default_planning` registry value. When it is not set, use `config_get '.orbit.default_planning'`. When ORBIT default planning is on, end by saying: link the spec to an ORBIT outcome, then run `/orbit slice` for the next slice. When ORBIT default planning is off, this step does not apply and nothing changes.

---

*Part of [ApexYard](https://github.com/me2resh/apexyard): multi-project SDLC framework for Claude Code · MIT.*
