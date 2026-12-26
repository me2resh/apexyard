---
id: AgDR-0352
timestamp: 2026-12-26T00:00:00Z
agent: platform-engineer
model: claude-opus-5-6
session: GH-2335
trigger: user-prompt
status: executed
category: architecture
---

<!-- When this template creates an artifact, use the controlled technical writing profile in .claude/rules/writing-standard.md. -->

# Check the layer rules with one script that needs no package

> In the context of layer rules that only a handbook described,
> facing imports in the wrong direction that passed CI and review,
> I decided to ship one Node script and one configuration file that a project copies,
> to achieve the same check with each TypeScript version and no new package,
> accepting that the framework maintains a small reader of imports.

## Context

- The handbook said that type-only imports across layers are fine. It did not name a direction.
- In a managed project, domain files then imported from the application layer. CI and the reviews passed.
- The slice `slice-harness-o5-ddd-boundaries` planned a configuration for dependency-cruiser, with an exemption for all type-only imports.
- The current version of TypeScript is 7.1.2. Its main entry has no `createSourceFile`. Versions 5.9.3 and 6.0.3 have it.
- A managed project already uses a check of its own for the same rules. This decision makes that solution general.

## Options Considered

I ran dependency-cruiser on a small project with one type-only import from the domain to the application layer. The facts are from 2026-12-26.

| Option | License | New packages | Type-only imports | Circles at run time | Cons |
|--------|---------|--------------|-------------------|---------------------|------|
| **Own script with its own reader of imports** | MIT, as the framework | 0 | Yes | Yes | The framework maintains about 300 lines. |
| Own script on the TypeScript compiler of the project | MIT | 0 | Yes | Yes | It cannot use one interface for TypeScript 5, 6 and 7. A new project gets version 7. |
| dependency-cruiser 18.9.1 | MIT | 43 | Yes, with `tsPreCompilationDeps` | Yes | It ended with code 0 for a folder with no files. With TypeScript 7.0 it reads 0 files, prints a warning, and ends with code 0. It works with the current version 7.1.2. It did not report `import('./' + x)`. It needs a second script for these cases. |
| eslint-plugin-boundaries 7.4.5 and eslint-plugin-import-x 4.20.4 | MIT | Two plugins and their packages, plus the TypeScript parser of ESLint | Yes | Yes | The project must use ESLint with that parser. The rules join the ESLint settings of the project, so we cannot ship them as one file. |

## Decision

Chosen: **an own script with its own reader of imports**, because it is the only option with no new package, one behaviour for each TypeScript version, and no silent pass. The 43 packages and the silent pass for an empty folder are the reasons against dependency-cruiser. Its fault with TypeScript 7.0 is not a reason, because version 7.1 corrects it.

1. **Two files.** `layer-check.mjs` has the check. `layer-check.config.json` has the folders, the allowed packages and the aliases. A project can then replace the script and keep its settings.
2. **The rule has a direction.** An import counts in each form: a value, a type, `export ... from`, `import()` and `require()`. The handbook has the only statement of the rule.
3. **No silent pass.** The check fails for an unknown key, a wrong layer name, a layer folder with no files, and a file that it cannot read. It also fails for a computed name and for a name that is no path, no alias and no package.
4. **Circles.** An import that runs when a file loads counts. An `import type`, and an `import()` inside a function, do not count.
5. **Off by default.** The workflows look for the configuration. Without it, they print one notice and pass.

## Evidence

The TypeScript 6.0.3 parser and the reader of the script read the same files.

- In 12,255 files of published packages, the parser found 37,194 imports. The reader missed none.
- In 7 of these files, the reader reported extra names. They are methods with the name `import` or `require`. The script reports them as a computed name.
- In the code of a managed project and of the adapters in this repository, the two results were equal.

## Consequences

- A project that turns the check on can see old faults. It must move the code or the type. The check has no list of exceptions.
- The check does not see I/O without an import, such as `fetch`. The review still looks for it.
- An import of a type without `import type` counts for the circles. The fix is to write `import type`.
- The Plan of the slice still names dependency-cruiser. The next revision of the Plan must change these words.
- Look at dependency-cruiser again when the check must do more than layers and circles. A second script must then stop a run that reads 0 files.

## Artifacts

- Ticket: me2resh/apexyard#2335
- Check: `golden-paths/pipelines/scripts/layer-check.mjs`, `golden-paths/pipelines/scripts/layer-check.config.json`
- Tests: `.claude/agents/tests/test_layer_check.sh`
