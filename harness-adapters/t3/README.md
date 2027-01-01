# ApexYard T3 Code adapter

T3 Code starts provider sessions and creates worktrees. ApexYard's gates run in the provider's hooks.

## Activate Codex development

```bash
bash bin/sync-t3-adapter.sh --with-codex
```

Import `t3.json` in T3 Code under **Settings → Projects → Actions**. Add a separate Codex CLI provider with the absolute path to `codex-governed` as its command. Select it for governed work. Review and trust the generated hooks in Codex with `/hooks`. In the development checkout, run `bash bin/sync-t3-adapter.sh --check-codex-hooks` using the selected provider's Codex configuration.

## Test

```bash
bash .claude/hooks/tests/test_t3_adapter.sh
```

The suite checks setup, trust reporting, and gate decisions in a linked worktree. The [T3 Code guide](../../docs/harnesses/t3-code.md) covers live acceptance and other providers.
