---
name: bulk-reader
description: Delegate large read-only summaries when bulk_read is on.
argument-hint: "<files or diff artifact> <question>"
allowed-tools: Bash, Read, Grep, Glob, Agent
---

# /bulk-reader

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

Check configuration before you inspect the requested files or delegate work.
Use the existing configuration helper:

```bash
source "$(git rev-parse --show-toplevel)/.claude/hooks/_lib-read-config.sh"
bulk_enabled=$(config_get_or '.bulk_read.enabled' 'false')
if [ "$bulk_enabled" != "true" ]; then
  printf '%s\n' 'Bulk read is off.'
else
  bulk_min_lines=$(config_get_or '.bulk_read.min_lines' '350')
fi
```

If `bulk_enabled` is not `true`, tell the user: "Bulk read is off."
Stop there.
Do not inspect targets, count lines, or spawn an agent while disabled.

## Eligible work

Delegate to `bulk-reader` only for a read-only summary that meets one condition:

- A supplied file exceeds `bulk_min_lines` lines.
- A question spans 3 or more supplied files.
- A supplied diff exceeds `bulk_min_lines` lines and needs a summary.

Validate `bulk_min_lines` as a positive integer before counting lines.
Use `350` if that value is invalid.
Give the agent explicit paths and a focused question.
For a diff summary, supply an existing local diff artifact and its comparison scope.
Require source-prefixed bullets, limits, and unread items.
Preserve those limits when you report the result.
Use direct reads when no condition applies.

## Exclusions

Do not delegate an edit, a debug session, a code review, or a security decision.
Reviewers need the full text to judge correctness, so they never delegate reads.
Rex, Hakim, Tariq, and Naqid read full files.
Never substitute this summary for their full-file reads.
This skill is advisory.
It installs no hook and enforces no read restriction.
