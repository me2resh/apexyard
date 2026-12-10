---
owner: "me2resh"
verified_by: "me2resh"
verified_on: 2026-12-10
stale_after: 2027-01-09
sources:
  - ".claude/**"
version: 1
status: active
paths:
  - ".claude/**"
---

<!-- Written by /harness-map. Run /harness-map refresh to update this file. -->

# Area: claude

Canonical governance layer.

- `.claude/settings.json` registers hooks. `.claude/skills/<name>/SKILL.md` defines each skill.
- `dispatch-bash.sh` and `dispatch-session-start.sh` reduce repeated hook setup.
- Reuse `_lib-read-config.sh`, `_lib-portfolio-paths.sh`, `_lib-ops-root.sh`, and `_lib-tracker.sh`.
- Reuse `_lib-git-global.sh`, `_lib-strip-heredoc.sh`, and `_lib-command-scrub.sh` for shell routing.
- Reuse marker, approval, worktree, audit-history, and exclusive-directory libraries.
- Tests live under hooks, skills, and agents. Hook suites source `_test-session-isolation.sh`.
- A missing jq parser or malformed JSON must not silently allow a security-critical action.
- Review and build agents have different write authority. The code-edit gate requires an authorized build subagent.
- Session exemptions must use session-keyed markers. Worktree tickets must use validated git directories.
- Model and effort declarations come from `.claude/harness-models.json`. Check generated declarations with `bin/sync-agent-tiers.sh --check`.
- Keep private customization outside shipped defaults. Overlay policy may tighten protected controls.

## Last verified

Last verified: 2026-12-10 at 0a6844a7.
