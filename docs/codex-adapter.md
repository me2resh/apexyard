# Codex Adapter

ApexYard's source of truth remains `.claude/`. It contains the skills, agents,
hooks, rules, and hook wiring. The generator creates the Codex adapter from
those files.
This keeps the two agent surfaces aligned.

Decision record: [`AgDR-0088`](agdr/AgDR-0088-codex-adapter-generation.md). For where Codex sits among all supported harnesses (and the shared-core architecture behind every adapter), see the [harness support index](harnesses/README.md).

## Generate The Adapter

```bash
bin/sync-codex-adapter.sh
```

The command generates:

- `.claude/skills/` to `.agents/skills/`
- `.claude/agents/*.md` to `.codex/agents/*.toml`
- `.claude/settings.json` to `.codex/hooks.json`
- adapter ownership metadata to `.codex/apexyard-adapter.json`

The command does **not** copy `.claude/hooks/` into `.codex/hooks/`. The
generated `hooks.json` runs the original `.claude/hooks/*.sh` scripts. Gate
decisions, session markers, review markers, and trust-chain checks stay in the
same audited Bash files that Claude Code uses.

Codex loads project hooks from `.codex/hooks.json`. Trusted hooks run from the
session working directory. A `PreToolUse` hook can block by exiting `2`
([Codex hooks docs](https://developers.openai.com/codex/hooks)). The adapter
test checks the generated command, input, and exit-code contract. Live coverage
still depends on Codex hook loading and trust settings.

Claude Code's handler-level `if` predicates are not part of Codex's documented
hook handler shape. During generation, the generator compiles those predicates
into the generated shell command as a preflight filter. It omits the unsupported `if`
field from `.codex/hooks.json`.

The generator translates agent model labels to Codex-native equivalents:

| Claude label | Codex label |
|--------------|-------------|
| `opus` | `gpt-5.5` |
| `sonnet` | `gpt-5.4` |
| `haiku` | `gpt-5.4-mini` |

## Drift Check

```bash
bin/sync-codex-adapter.sh --check
```

Use `--check` when generated adapter files are present and you want to verify
they still match `.claude/`. It exits non-zero on drift and prints the files that
need regeneration.

## Update Reconciliation

```bash
bin/sync-codex-adapter.sh --reconcile-installed
```

This mode refreshes and verifies an existing ApexYard Codex adapter, but is a
silent no-op on forks that never had a Codex support installation. This mode
identifies new installations by `.codex/apexyard-adapter.json`. It recognises
adapters from before that manifest only when all three generated surfaces
exist: `.agents/skills/`, `.codex/agents/`, and `.codex/hooks.json`. Drift
detection (here and in `--check` / `--check-installed`) only ever compares the
adapter's generated files. A hand-authored file living alongside the generated
output under `.agents/` or `.codex/` stays unchanged.

## Your Own Files

`.codex/apexyard-adapter.json` lists each generated file with a hash. The script
removes or replaces only a listed file that you did not change. See
[AgDR-0344](agdr/AgDR-0344-codex-adapter-owns-single-files.md).

| Output line | Meaning | What you can do |
|-------------|---------|-----------------|
| `KEPT:` | You changed a generated file, or your file sat where a new generated file must go. The script moved your copy to `.codex/apexyard-kept/`. | Compare the copy with the new file. Delete the copy when you do not need it. |
| `YOURS:` | The script left a skill file that it cannot identify at a generated path. The drift check does not report it. | To take the generated file, move or delete the file, then run the script again. |
| `LEFT IN PLACE:` | An older adapter holds a file that the script cannot identify. | Keep it, or delete it. |

The generated `.codex/hooks.json` and the generated agents are always the ones
in force. The script moves another version to the kept folder. If you added a
hook entry to `hooks.json`, copy it again from the kept file. An agent that
ApexYard does not ship now can stay. Codex can still load it, so delete it if
you did not write it.

Codex does not load skills, agents or hooks from `.codex/apexyard-kept/`. The
framework repository ignores this folder in git.

When an adapter comes from a release without the list, the script compares it
with earlier framework versions in git. A framework copy without git history cannot do this. In that
case each changed skill file gets a `YOURS:` line. Delete those files, or use
`--clean`, to take the generated files. The gates and the generated agents are
current in both cases.

`/update` runs this reconciliation automatically before every successful exit,
including the already-current path. Use `--skip-adapter-sync` only as a
troubleshooting escape hatch.

Some pre-manifest installs have an old generated `$update` skill that
cannot yet contain that instruction. For these installs, the already-delegated
`check-upstream-drift.sh` SessionStart hook runs a **read-only**
`bin/sync-codex-adapter.sh
--check-installed` on every session. It prints an advisory nudge if the
installed adapter has drifted. This hook never writes to the tree. It only
tells the operator to run the command above (or `/update`). It does not block
session startup.

## Clean Regeneration

```bash
bin/sync-codex-adapter.sh --clean
```

Use `--clean` when you want to remove any existing generated `.agents/skills/`
and `.codex/` trees before regenerating them. **This removes your own files in
those trees too.** The script names each file before it removes it. Other files
under `.agents/` stay in place, for example the agy adapter's
`.agents/hooks.json` ([AgDR-0325](agdr/AgDR-0325-agy-harness-adapter.md)).
`--clean` also removes the `.codex/hooks/`, `.codex/rules/`,
`.codex/migrations/`, and `.codex/registries/` directories that earlier adapter
versions generated.

## Tracking Policy

The first-pass Codex migration output from an editor or assistant should not
go directly into commits. It may contain absolute paths, stale casing, or other
machine-local details. For local exploration, add those generated directories to
`.git/info/exclude` in your clone:

```gitignore
.agents/
.codex/
```

The durable upstream contribution is the generator and its tests. If an adopter
wants to treat Codex as an enforced governance surface, review and trust the
generated `.codex/hooks.json` explicitly. In that case, consider tracking the
generated adapter plus enforcing `--check` in CI.

## Design Notes

- `.claude/` remains the source of truth.
- Generated files must not contain absolute paths to the local clone.
- Skill references to `.claude/skills/...` are rewritten to `.agents/skills/...`.
- Hook, rule, session, and review-marker references stay pointed at `.claude/...`
  because those files remain canonical and audited.
- The generator is intentionally plain Bash plus `jq`, matching the rest of the
  framework's hook/test toolchain.
