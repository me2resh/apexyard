/** me2resh/apexyard#2335, AgDR-0352. test_layer_check.sh runs this file. */
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../../..');
const SCRIPTS = join(ROOT, 'golden-paths/pipelines/scripts');
const text = path => readFileSync(join(ROOT, path), 'utf8');
const { importsOf } = await import(join(SCRIPTS, 'layer-check.mjs'));
const folders = [];
after(() => folders.forEach(folder => rmSync(folder, { recursive: true, force: true })));

const CLEAN = {
  'package.json': JSON.stringify({ dependencies: { zod: '1', pg: '1' }, devDependencies: { '@types/aws-lambda': '1', '@types/acme__db': '1' } }),
  'src/domain/order.ts': "import { z } from 'zod';\nexport interface Order { id: string }\nexport const order = z;\n",
  'src/application/place-order.ts': "import type { Order } from '../domain/order.js';\nimport { order } from '../domain/order.js';\nexport const place = (o: Order) => [o, order];\n",
  'src/infrastructure/db.ts': "import type { Order } from '../domain/order.js';\nimport { place } from '../application/place-order.js';\nimport pg from 'pg';\nimport type { Handler } from 'aws-lambda';\nimport { settings } from '../settings.js';\nexport const save = (o: Order) => pg(place(o), settings);\n",
  'src/settings.ts': 'export const settings = 1;\n',
};
const CONFIG = JSON.parse(readFileSync(join(SCRIPTS, 'layer-check.config.json'), 'utf8'));

function project(files = {}, config = CONFIG) {
  const root = mkdtempSync(join(tmpdir(), 'layer-check-'));
  folders.push(root);
  const all = { ...CLEAN, ...files, ...(config === null ? {} : { 'layer-check.config.json': typeof config === 'string' ? config : JSON.stringify(config) }) };
  for (const [name, content] of Object.entries(all)) {
    if (content === null) continue;
    mkdirSync(dirname(join(root, name)), { recursive: true });
    writeFileSync(join(root, name), content);
  }
  return root;
}
function run(files, config) {
  const { status, stdout, stderr } = spawnSync(process.execPath, [join(SCRIPTS, 'layer-check.mjs')], { cwd: project(files, config), encoding: 'utf8' });
  assert.equal(stderr, '');
  return { status, out: stdout };
}
const passes = (files, config) => { const { status, out } = run(files, config); assert.equal(status, 0, out); assert.match(out, /^Layer check passed: \d+ files in \d+ layers\.\n$/); };
const fails = (files, pattern, config) => { const { status, out } = run(files, config); assert.equal(status, 1, out); assert.match(out, pattern); return out; };
const refuses = (files, pattern, config) => { const { status, out } = run(files, config); assert.equal(status, 2, out); assert.match(out, /^Layer check cannot run\. /); assert.match(out, pattern); };

test('AC1: the clean project passes with the configuration that we ship', () => passes());

test('AC1: a wrong import fails, and the text names the file, the import, the rule and the fix', () => {
  const out = fails({ 'src/domain/a.ts': "// first line\nimport { save } from '../infrastructure/db.js';\n" }, /^Layer check failed: 1 fault\.$/m);
  assert.ok(out.includes("src/domain/a.ts:2 imports '../infrastructure/db.js' (the infrastructure layer). The domain layer may import only these layers: domain."), out);
  assert.match(out, /\n {2}Fix: move the shared code or type to the domain layer/);
});

test('AC1: each rule has a failing case', () => {
  fails({ 'src/domain/a.ts': "import '../application/place-order.js';" }, /a\.ts:1 .*\(the application layer\)/);
  fails({ 'src/domain/a.ts': "import '../settings.js';" }, /a\.ts:1 .*\(a file outside the layers\)/);
  fails({ 'src/domain/a.ts': "import '../../../other/x.js';" }, /outside the layers/);
  fails({ 'src/domain/a.ts': "import pg from 'pg';" }, /a\.ts:1 imports 'pg' \(a package\).*only these packages: date-fns, zod/);
  fails({ 'src/domain/a.ts': "import 'node:fs';" }, /imports 'node:fs' \(a package\)/);
  fails({ 'src/domain/a.ts': "import 'zod-extra';" }, /imports 'zod-extra' \(a package\)/);
  fails({ 'src/application/a.ts': "import { save } from '../infrastructure/db.js';" }, /src\/application\/a\.ts:1 .*\(the infrastructure layer\).*only these layers: application, domain/);
  fails({ 'src/application/b.ts': "export { a } from './a.js';", 'src/application/a.ts': "import { b } from './b.js';\nexport const a = () => b;" },
    /import each other when they load: src\/application\/a\.ts > src\/application\/b\.ts > src\/application\/a\.ts\./);
});

test('AC1: an allowed import passes', () => passes({
  'src/domain/deep/a.ts': "import '../order.js';\nimport 'zod/v4';\nimport { b } from './b';\n", 'src/domain/deep/b.ts': 'export const b = 1;',
  'src/application/a.ts': "import 'node:crypto';\nimport 'fs';\nimport pg from 'pg';\nimport '@acme/db';\n",
}));

test('AC2: a type import counts from an inner layer to an outer layer, in each form', () => {
  for (const line of [
    "import type { P } from '../application/place-order.js';", "import { type P } from '../application/place-order.js';", "import type P from '../application/place-order.js';",
    "import type * as P from '../application/place-order.js';", "export type { P } from '../application/place-order.js';", "export type * from '../application/place-order.js';",
    "type P = import('../application/place-order.js').P;", "type P = typeof import('../application/place-order.js');", "import type P = require('../application/place-order.js');",
  ]) fails({ 'src/domain/a.ts': line }, /src\/domain\/a\.ts:1 imports '\.\.\/application\/place-order\.js'.*A type import counts too\./);
});

test('AC2: a type import from an outer layer to an inner layer passes', () => passes({
  'src/infrastructure/a.ts': "import type { Order } from '../domain/order.js';\nexport type { Order };", 'src/application/a.ts': "export type { Order } from '../domain/order.js';",
}));

test('the reader finds each form of an import with its line, and no import in a comment or a text', () => {
  const names = source => importsOf(source).map(({ name }) => name);
  for (const line of [
    "import x from 'n'", "import x, { y } from 'n'", "import * as x from 'n'", "import 'n'", 'import{x}from"n"', "import {\n  x, // from 'other'\n  y,\n} from 'n'", "import { 'a-b' as c } from 'n'",
    "import type from 'n'", "import type, { a } from 'n'", "import from from 'n'", "import { from } from 'n'", "import x from 'n' with { type: 'json' }",
    "export { x } from 'n'", "export * from 'n'", "export * as x from 'n'", "export * as 'a-b' from 'n'", "export { x as 'a-b' } from 'n'", "x = require('n')", 'x = import(`n`)', "import.defer('n')",
    "`${await import('n')}`", "const p = <p>Don't</p>;\nimport('n')", "const r = /['\"`]/;\nimport('n')", "a = b / c; import('n'); d = e / f", "#!/usr/bin/env node\nimport 'n'",
  ]) assert.deepEqual(names(line), ['n'], line);
  for (const line of [
    "// import 'n'", "/* import ('n') */", '"import(\'n\')"', "`import('n')`", 'import.meta.url', 'x.import(y)', "x.require('n')", "export const from = 'n'", 'export type A = B', 'export { a };\nconst from = 1;',
  ]) assert.deepEqual(names(line), [], line);
  assert.equal(importsOf("\n/*\n*/ import {\n a } from 'n'")[0].line, 4);
});

test('a computed name fails, because nobody can check it', () => {
  for (const line of ["import('./' + x)", 'import(x)', 'import(`../${x}.js`)', "require('./' + x)", "import('\\x2e/a')"]) {
    fails({ 'src/domain/a.ts': line }, /src\/domain\/a\.ts:1 imports a computed name.*\n {2}Fix: write the name as one plain text/);
  }
  passes({ 'src/domain/a.ts': '// You can import (or export) this.' });
  passes({ 'src/infrastructure/a.ts': 'import(x)' });
});

test('an alias follows the same rules, and an unknown name fails', () => {
  const aliases = { ...CONFIG, aliases: { '@/*': 'src/*', '#order': 'src/domain/order.ts' } };
  fails({ 'src/application/a.ts': "import type { S } from '@/infrastructure/db';" }, /imports '@\/infrastructure\/db' \(the infrastructure layer\)/, aliases);
  passes({ 'src/application/a.ts': "import '@/domain/order';\nimport '#order';" }, aliases);
  fails({ 'src/infrastructure/a.ts': "import '@/b';\nexport const a = 1;", 'src/b.ts': "import '#a';" }, /src\/b\.ts > src\/infrastructure\/a\.ts > src\/b\.ts/,
    { ...aliases, aliases: { ...aliases.aliases, '#a': 'src/infrastructure/a.ts' } });
  fails({ 'src/application/a.ts': "import '@/infrastructure/db';" }, /no path, no alias and no package of package\.json.*\n {2}Fix: add the alias to "aliases" in layer-check\.config\.json/);
});

test('a circle counts only when the files import each other as they load', () => {
  const circle = source => ({ 'src/application/a.ts': source, 'src/application/b.ts': "import { a } from './a.js';\nexport const b = () => a;" });
  passes(circle("import type { b } from './b.js';\nexport const a = 1;"));
  passes(circle("export const a = async () => (await import('./b.js')).b;"));
  passes(circle("export async function a() { return await import('./b.js'); }"));
  fails(circle("export const a = 1;\nconst x = [1].map(i => i);\nawait import('./b.js');"), /import each other when they load/);
  fails(circle("import { type b } from './b.js';\nexport const a = 1;"), /Write "import type"/);
  fails({ 'src/infrastructure/a.ts': "import '../main';\nexport const a = 1;", 'src/main/index.ts': "import '../infrastructure/a.js';" }, /src\/infrastructure\/a\.ts > src\/main\/index\.ts > src\/infrastructure\/a\.ts/);
});

test('a project can name its own folders, also one folder for each context', () => {
  const config = { layers: { core: { folders: ['modules/*/core'], mayImport: [], packages: [] }, adapters: { folders: ['modules/*/adapters', 'lib'] } } };
  const files = { 'modules/sales/core/a.ts': "import '../../billing/core/b.js';", 'modules/billing/core/b.ts': '', 'modules/billing/adapters/c.ts': "import '../core/b.js';", 'lib/d.ts': '' };
  passes(files, config);
  fails({ ...files, 'modules/sales/core/a.ts': "import '../../billing/adapters/c.js';" }, /modules\/sales\/core\/a\.ts:1 .*\(the adapters layer\)/, config);
  fails({ ...files, 'modules/sales/core/a.ts': "import 'zod';" }, /only these packages: none/, config);
});

test('a test file is not checked', () => passes({ 'src/domain/order.test.ts': "import '../infrastructure/db.js';", 'src/domain/__tests__/x.ts': "import 'pg';" }));

test('a check that cannot do its work fails, and says why', () => {
  const layers = change => ({ ...CONFIG, layers: { ...CONFIG.layers, ...change } });
  refuses({}, /layer-check\.config\.json: cannot read it as JSON/, null);
  refuses({}, /cannot read it as JSON/, '{ "layers": ');
  refuses({}, /the file must be an object/, '[]');
  refuses({}, /"layers" must be an object/, '{}');
  refuses({}, /the file has the unknown key "layer"/, { layer: {} });
  refuses({}, /layer "domain" has the unknown key "package"/, layers({ domain: { folders: ['src/domain'], package: [] } }));
  refuses({}, /layer "domain" needs "folders"/, layers({ domain: { mayImport: [] } }));
  refuses({}, /"mayImport" of layer "domain" must be a list of texts/, layers({ domain: { folders: ['src/domain'], mayImport: 'application' } }));
  refuses({}, /layer "domain" may import "aplication", but no layer has this name/, layers({ domain: { folders: ['src/domain'], mayImport: ['aplication'] } }));
  refuses({}, /write the folder "\.\/src\/domain"/, layers({ domain: { folders: ['./src/domain'], mayImport: [] } }));
  refuses({}, /the folder "src\/\*\*\/domain" of layer "domain" has "\*\*"/, layers({ domain: { folders: ['src/**/domain'], mayImport: [] } }));
  refuses({}, /no layer has "mayImport"/, { layers: { domain: { folders: ['src/domain'] } } });
  refuses({}, /alias "@\/\*" needs one path/, { ...CONFIG, aliases: { '@/*': 'src' } });
  refuses({}, /src\/domain\/order\.ts is in two layers, domain and application/, layers({ application: { folders: ['src/*'], mayImport: ['domain'] } }));
  refuses({ 'src/domain/order.ts': null, 'src/application/place-order.ts': '', 'src/infrastructure/db.ts': '' }, /the folder "src\/domain" of layer "domain" has no TypeScript or JavaScript files/);
  refuses({ 'src/domain/order.ts': null, 'src/domain/order.test.ts': '' }, /the folder "src\/domain" of layer "domain" has no/);
  refuses({}, /the folder "src\/domian" of layer "domain" has no/, layers({ domain: { folders: ['src/domian'], mayImport: [] } }));
  refuses({ 'src/domain/a.ts': 'const a = 1;\nconst b = `no end;\n' }, /src\/domain\/a\.ts: a template text has no end\. It starts on line 2/);
  refuses({ 'package.json': '{' }, /package\.json: cannot read it as JSON/);
});

test('a copy with another file name still runs the check', () => {
  const root = project({ 'src/domain/a.ts': "import '../infrastructure/db.js';" });
  copyFileSync(join(SCRIPTS, 'layer-check.mjs'), join(root, 'layers.mjs'));
  const { status, stdout } = spawnSync(process.execPath, ['layers.mjs'], { cwd: root, encoding: 'utf8' });
  assert.equal(status, 1);
  assert.match(stdout, /^Layer check failed: 1 fault\./);
});

for (const [file, failCode] of [['code-quality.yml', 0], ['ci.yml', 1]]) test(`AC3, AC6: the step of ${file}`, () => {
  const [, block] = text(`golden-paths/pipelines/${file}`).match(/ {6}- name: Layer Check\n {8}id: layers\n {8}run: \|\n((?: {10}.*\n)+)/);
  const step = (files, config, withScript) => {
    const root = project(files, config);
    if (withScript) {
      mkdirSync(join(root, '.github/scripts'), { recursive: true });
      copyFileSync(join(SCRIPTS, 'layer-check.mjs'), join(root, '.github/scripts/layer-check.mjs'));
    }
    const env = { PATH: `${dirname(process.execPath)}:${process.env.PATH}`, GITHUB_OUTPUT: join(root, 'output') };
    const { status, stdout } = spawnSync('bash', ['-e', '-o', 'pipefail', '-c', block.replace(/^ {10}/gm, '')], { cwd: root, encoding: 'utf8', env });
    return { status, stdout, output: readFileSync(join(root, 'output'), 'utf8') };
  };
  const wrong = { 'src/domain/a.ts': "import '../infrastructure/db.js';" };
  const skipped = step(wrong, null, false);
  assert.deepEqual([skipped.status, skipped.output], [0, 'status=skipped\n']);
  assert.match(skipped.stdout, /^::notice::Layer check skipped: this project has no layer-check\.config\.json\..*\n$/);
  const good = step({}, CONFIG, true);
  assert.deepEqual([good.status, good.output], [0, 'status=pass\n']);
  // A wrong import, a broken configuration, and a configuration without the script.
  for (const result of [step(wrong, CONFIG, true), step({}, '{', true), step({}, CONFIG, false)]) {
    assert.deepEqual([result.status, result.output], [failCode, 'status=fail\n']);
    assert.match(result.stdout, /::error::The layer check failed/);
  }
});

test('AC3: a failed or missing result fails code-quality.yml at the end', () => {
  const [, condition] = text('golden-paths/pipelines/code-quality.yml').match(/- name: Check Pass\/Fail\n {8}if: \|\n([\s\S]*?) {8}run:/);
  assert.ok(condition.includes("(steps.layers.outputs.status != 'pass' && steps.layers.outputs.status != 'skipped') ||"));
});

test('AC4: one document states the rule, and the others link to it', () => {
  const rule = 'An import from an inner layer to an outer layer is wrong, also when it takes only a type.';
  assert.ok(text('handbooks/architecture/clean-architecture-layers.md').includes(rule));
  for (const file of [
    '.claude/rules/code-standards.md', '.claude/agents/code-reviewer.md', '.claude/skills/code-review/SKILL.md', '.claude/agents/solution-architect.md', 'golden-paths/pipelines/README.md',
    'topologies/typescript-nextjs/handbooks/architecture/clean-architecture-layers.md',
  ]) {
    const content = text(file);
    assert.ok(content.includes('clean-architecture-layers.md'), `${file} has no link`);
    assert.ok(!content.includes(rule), `${file} repeats the rule`);
  }
});

test('AC5: a design names its bounded contexts, and one line is enough for a small change', () => {
  for (const file of ['templates/technical-design.md', '.claude/skills/tech-design/SKILL.md']) {
    const content = text(file);
    for (const part of [/^## Bounded contexts$/m, /One context: <name>/, /words with two meanings/i, /data that (?:it|each context) owns/i, /public interface/i]) assert.match(content, part, file);
  }
  assert.match(text('.claude/agents/solution-architect.md'), /bounded contexts/);
});
