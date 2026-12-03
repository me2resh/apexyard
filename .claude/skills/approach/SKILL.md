---
name: approach
description: Deprecated alias for `/tech-design`. Guides a Heavy change design, then sends decisions to /decide and the design to /design-review.
effort: high
argument-hint: "<ticket #N | owner/repo#N | PR #N>"
allowed-tools: Bash, Read, Grep, Glob, Write, AskUserQuestion, Skill
---

Writing: read docs/skills/shared/writing-rule.md before you write a durable artifact.

# /approach: Deprecated Alias for `/tech-design`

`/approach` is deprecated (me2resh/apexyard#2208). Use `/tech-design`.
This alias is removed in the next minor release.
This alias reads a file. It does not run `/tech-design`, so `Skill(approach)` is enough for the alias. The new command `/tech-design` needs `Skill(tech-design)`.

## Usage

```
/approach 42                  # same as /tech-design 42
/approach owner/repo#42       # same as /tech-design owner/repo#42
```

## Process

1. Print this note to the operator first:

   ```
   Note: /approach is renamed to /tech-design. This alias is removed in the next minor release.
   ```

2. Read the skill file `.claude/skills/tech-design/SKILL.md`. Use the ops-root path, or the path `../tech-design/SKILL.md` relative to this skill's directory.

3. Follow that file with `$ARGUMENTS`. The behaviour, markers, and paths are the same as `/tech-design`.

---

*Part of [ApexYard](https://github.com/me2resh/apexyard): multi-project SDLC framework for Claude Code · MIT.*
