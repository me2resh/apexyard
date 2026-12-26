#!/usr/bin/env node
// Layer check for TypeScript and JavaScript projects. It needs Node 20 or later and no package.
//
// Usage: node .github/scripts/layer-check.mjs [config file]    (default: layer-check.config.json)
// Exit:  0 clean. 1 an import breaks a rule. 2 the check cannot do its work.
//
// The rule: handbooks/architecture/clean-architecture-layers.md in ApexYard. The choice of this form: AgDR-0352.
// The settings: golden-paths/pipelines/README.md, section "Layer Check".
import { existsSync, readdirSync, readFileSync, realpathSync, statSync } from 'node:fs';
import { builtinModules } from 'node:module';
import { basename, dirname, posix, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const CODE = /\.[cm]?[jt]sx?$/;
const TEST = /\.(?:test|spec)\.[cm]?[jt]sx?$|(?:^|\/)__(?:tests|mocks)__\//;

/** The check cannot do its work. This must never look like a clean result. */
class CannotCheck extends Error {}

// ---------- 1. Read the imports of a file ----------

const TOKEN = /\s+|\/\/[^\n]*|\/\*[\s\S]*?\*\/|'(?:\\[\s\S]|[^'\\\n])*'|"(?:\\[\s\S]|[^"\\\n])*"|[\p{ID_Continue}$]+|=>|[\s\S]/uy;
const REGEX = /\/(?:\\[^\n]|\[(?:\\[^\n]|[^\]\\\n])*\]|[^/\\[\n])+\/[\p{ID_Continue}]*/uy;
const BEFORE_REGEX = /^(?:(?:return|typeof|case|in|of|delete|void|throw|new|else|do|await|yield|instanceof)$|[^\p{ID_Continue}$)\]}<'"`])/u;

/** The words, signs and texts of a source, without comments. A template with a `${...}` part is `computed`. */
function tokensOf(source) {
  const tokens = [];
  const add = (kind, text, at) => tokens.push({ kind, text, at });
  /** Reads code to the end, or to the `}` that closes a `${`. */
  const code = (start, inTemplate) => {
    let at = start;
    let depth = 0;
    while (at < source.length) {
      const last = tokens.at(-1);
      if (source[at] === '`') { at = template(at); continue; }
      if (source[at] === '/' && !/[/*]/.test(source[at + 1] ?? '') && (!last || (last.kind === 'code' && BEFORE_REGEX.test(last.text)))) {
        REGEX.lastIndex = at;
        const regex = REGEX.exec(source);
        if (regex) { add('regex', regex[0], at); at = REGEX.lastIndex; continue; }
      }
      TOKEN.lastIndex = at;
      const [text] = TOKEN.exec(source);
      if (inTemplate && text === '}' && depth-- === 0) return at + 1;
      if (inTemplate && text === '{') depth++;
      if (/^['"]./s.test(text)) add(text.includes('\\') ? 'computed' : 'string', text.slice(1, -1), at);
      else if (!/^(?:\s|\/[/*])/.test(text)) add('code', text, at);
      at += text.length;
    }
    if (inTemplate) throw new CannotCheck('a template text has no end');
    return at;
  };
  const template = start => {
    const place = tokens.length;
    let plain = true;
    let at = start + 1;
    while (source[at] !== '`') {
      if (at >= source.length) throw new CannotCheck(`a template text has no end. It starts on line ${lineOf(source, start)}`);
      if (source[at] === '\\') { plain = false; at += 2; }
      else if (source.startsWith('${', at)) { plain = false; at = code(at + 2, true); }
      else at++;
    }
    tokens.splice(place, 0, { kind: plain ? 'string' : 'computed', text: source.slice(start + 1, at), at: start });
    return at + 1;
  };
  code(source.startsWith('#!') ? source.indexOf('\n') >>> 0 : 0, false);
  return tokens;
}

const lineOf = (source, at) => source.slice(0, at).split('\n').length;

/**
 * Each import: `import` and `export ... from`, `import('...')` in code and in a type, and `require('...')`.
 * `name` is null when the name is not a plain text. `loads` is true when the import runs as the file loads.
 */
export function importsOf(source) {
  const tokens = tokensOf(source);
  const found = [];
  const is = (index, text) => tokens[index]?.kind === 'code' && tokens[index].text === text;
  const add = (token, loads) => found.push({ name: token.kind === 'string' ? token.text : null, line: lineOf(source, token.at), loads });
  let depth = 0;
  tokens.forEach((token, index) => {
    if (token.kind !== 'code') return;
    if (token.text === '{') depth++;
    if (token.text === '}') depth--;
    if (!['import', 'export', 'require'].includes(token.text) || is(index - 1, '.')) return;
    // import(...), import.defer(...), import.source(...) and require(...)
    const open = token.text === 'import' && is(index + 1, '.') && (is(index + 2, 'defer') || is(index + 2, 'source')) ? index + 3 : index + 1;
    if (token.text !== 'export' && is(open, '(')) {
      const name = tokens[open + 1];
      if (!name || is(open + 1, ')')) return;
      const plain = name.kind === 'string' && (is(open + 2, ')') || is(open + 2, ','));
      add(plain ? name : { kind: 'computed', at: token.at }, token.text === 'require' || (depth === 0 && is(index - 1, 'await') && !inArrow(tokens, index)));
      return;
    }
    if (token.text === 'require') return;
    if (token.text === 'import' && tokens[index + 1]?.kind === 'string') { add(tokens[index + 1], true); return; }
    // `type` is a name in `import type from 'x'` and in `import type, { a } from 'x'`.
    const typeOnly = is(index + 1, 'type') && !is(index + 2, ',') && !(is(index + 2, 'from') && tokens[index + 3]?.kind === 'string');
    if (token.text === 'export' && !is(index + (typeOnly ? 2 : 1), '{') && !is(index + (typeOnly ? 2 : 1), '*')) return;
    for (let next = index + 1, inBraces = false; next < tokens.length; next++) {
      if (is(next, 'from') && tokens[next + 1]?.kind === 'string' && !inBraces) { add(tokens[next + 1], !typeOnly); return; }
      if (is(next, '{')) inBraces = true;
      else if (is(next, '}')) {
        inBraces = false;
        if (token.text === 'export' && !is(next + 1, 'from')) return;
      } else if (!inBraces && tokens[next].kind !== 'string' && !/^(?:[\p{ID_Continue}$]+|[,*])$/u.test(tokens[next].text)) return;
    }
  });
  return found;
}

/** Is this place in the short form `() => ...` of a function? Such code runs later. */
function inArrow(tokens, index) {
  for (let at = index - 1, closed = 0; at >= 0; at--) {
    if (tokens[at].kind !== 'code') continue;
    const { text } = tokens[at];
    if (/^[)\]}]$/.test(text)) closed++;
    else if (/^[([{]$/.test(text)) closed = Math.max(0, closed - 1);
    else if (closed === 0 && text === '=>') return true;
    else if (closed === 0 && text === ';') return false;
  }
  return false;
}

// ---------- 2. Read the configuration ----------

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);
const isTexts = value => Array.isArray(value) && value.every(item => typeof item === 'string' && item !== '');

/** Refuses each unknown word, because a spelling fault must not switch a rule off. */
function readConfig(file) {
  const refuse = text => { throw new CannotCheck(`${file}: ${text}`); };
  const known = (value, names, where) => {
    if (!isObject(value)) refuse(`${where} must be an object`);
    for (const key of Object.keys(value)) if (!names.includes(key)) refuse(`${where} has the unknown key "${key}". Use: ${names.join(', ')}`);
  };
  let config;
  try { config = JSON.parse(readFileSync(file, 'utf8')); } catch (error) { refuse(`cannot read it as JSON. ${error.message}`); }
  known(config, ['layers', 'aliases'], 'the file');
  known(config.layers, Object.keys(config.layers ?? {}), '"layers"');
  const names = Object.keys(config.layers);
  for (const [name, layer] of Object.entries(config.layers)) {
    known(layer, ['folders', 'mayImport', 'packages'], `layer "${name}"`);
    if (!isTexts(layer.folders) || layer.folders.length === 0) refuse(`layer "${name}" needs "folders", a list with one folder or more`);
    for (const key of ['mayImport', 'packages']) if (layer[key] !== undefined && !isTexts(layer[key])) refuse(`"${key}" of layer "${name}" must be a list of texts`);
    for (const other of layer.mayImport ?? []) if (!names.includes(other)) refuse(`layer "${name}" may import "${other}", but no layer has this name`);
    for (const folder of layer.folders) if (folder.split('/').some(part => ['', '.', '..'].includes(part))) refuse(`write the folder "${folder}" of layer "${name}" as a path from this file, for example "src/domain"`);
    for (const folder of layer.folders) if (folder.includes('**')) refuse(`the folder "${folder}" of layer "${name}" has "**". One "*" is one folder with any name. Write one entry for each depth`);
  }
  if (!Object.values(config.layers).some(layer => layer.mayImport)) refuse('no layer has "mayImport", so the check has no rule');
  const aliases = config.aliases ?? {};
  known(aliases, Object.keys(aliases), '"aliases"');
  for (const [from, to] of Object.entries(aliases)) {
    if (typeof to !== 'string' || from.split('*').length > 2 || from.split('*').length !== to.split('*').length) refuse(`alias "${from}" needs one path, with a "*" only when the alias has one`);
  }
  return { layers: Object.entries(config.layers).map(([name, layer]) => ({ name, ...layer })), aliases: Object.entries(aliases).sort(([a], [b]) => b.length - a.length) };
}

// ---------- 3. Compare the imports with the rules ----------

const escape = text => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
/** `*` in a folder is one folder with any name: `src/*` + `/domain`. */
const inFolder = (path, folder) => new RegExp(`^${folder.split('/').map(part => part.split('*').map(escape).join('[^/]*')).join('/')}(?:/|$)`).test(path);

/** Each file below a folder, as a path from the root. */
function filesIn(root, folder) {
  if (!existsSync(resolve(root, folder))) return [];
  return readdirSync(resolve(root, folder), { withFileTypes: true }).flatMap(item => {
    const path = posix.join(folder, item.name);
    if (item.isDirectory()) return item.name === 'node_modules' || item.name === '.git' ? [] : filesIn(root, path);
    return item.isFile() ? [path] : [];
  });
}

/** Names that a package.json declares, from the folder of a file up to the project root. */
function packageNames(root, folder) {
  const names = new Set();
  for (let at = folder; ; at = posix.dirname(at)) {
    const file = resolve(root, at, 'package.json');
    if (existsSync(file)) {
      let content;
      try { content = JSON.parse(readFileSync(file, 'utf8')); } catch (error) { throw new CannotCheck(`${file}: cannot read it as JSON. ${error.message}`); }
      for (const key of ['dependencies', 'devDependencies', 'peerDependencies', 'optionalDependencies']) for (const name of Object.keys(content[key] ?? {})) names.add(name.replace(/^@types\/(?:(.+)__)?/, (_, scope) => (scope ? `@${scope}/` : '')));
    }
    if (at === '.') return names;
  }
}

export function check(configFile) {
  const root = dirname(resolve(configFile));
  const { layers, aliases } = readConfig(configFile);
  const packages = new Map();
  const sources = new Map();
  const files = new Map(layers.map(({ name }) => [name, []]));
  const layerOf = path => {
    const found = layers.filter(({ folders }) => folders.some(folder => inFolder(path, folder)));
    if (found.length > 1) throw new CannotCheck(`${configFile}: ${path} is in two layers, ${found.map(({ name }) => name).join(' and ')}`);
    return found[0];
  };

  // Read each file of each layer. A folder with no files is a fault, because then the rule protects nothing.
  for (const layer of layers) for (const folder of layer.folders) {
    const start = folder.split('/').slice(0, folder.split('/').findIndex(part => part.includes('*')) >>> 0).join('/') || '.';
    const own = filesIn(root, start).filter(path => CODE.test(path) && !TEST.test(path) && inFolder(posix.dirname(path), folder));
    if (own.length === 0) throw new CannotCheck(`${configFile}: the folder "${folder}" of layer "${layer.name}" has no TypeScript or JavaScript files. Correct the folder, or remove it`);
    own.forEach(layerOf);
    files.get(layer.name).push(...own);
  }

  /** The path of an import from the root, or null for a package. */
  const pathOf = (file, name) => {
    if (/^\.\.?(?:\/|$)/.test(name)) return posix.join(posix.dirname(file), name);
    if (name.startsWith('/')) return `..${name}`;
    for (const [from, to] of aliases) {
      const [head, tail] = from.split('*');
      if (tail === undefined ? name === from : name.length >= from.length - 1 && name.startsWith(head) && name.endsWith(tail)) return posix.normalize(tail === undefined ? to : to.replace('*', () => name.slice(head.length, name.length - tail.length)));
    }
    return null;
  };
  const isPackage = (file, name) => {
    if (name.includes(':') || builtinModules.includes(name)) return true;
    const folder = posix.dirname(file);
    if (!packages.has(folder)) packages.set(folder, packageNames(root, folder));
    return packages.get(folder).has(name.split('/').slice(0, name.startsWith('@') ? 2 : 1).join('/'));
  };
  /** The file that an import loads. TypeScript code can write `.js` for a `.ts` file. */
  const fileOf = path => [path, path.replace(/\.([cm]?)js(x?)$/, '.$1ts$2'), path.replace(/\.js$/, '.tsx'), ...['', '/index'].flatMap(end => ['.ts', '.tsx', '.mts', '.cts', '.js', '.jsx', '.mjs', '.cjs'].map(type => path + end + type))]
    .find(item => CODE.test(item) && !item.startsWith('..') && existsSync(resolve(root, item)) && statSync(resolve(root, item)).isFile());
  const importsIn = file => {
    if (!sources.has(file)) {
      try { sources.set(file, importsOf(readFileSync(resolve(root, file), 'utf8'))); } catch (error) { throw new CannotCheck(`${file}: ${error.message}`); }
    }
    return sources.get(file);
  };

  const faults = [];
  for (const layer of layers) {
    const allowed = [layer.name, ...(layer.mayImport ?? [])];
    const allowedPackages = (layer.packages ?? []).map(name => (builtinModules.includes(name) ? `node:${name}` : name));
    const rule = [
      ...(layer.mayImport ? [`The ${layer.name} layer may import only these layers: ${allowed.join(', ')}.`] : []),
      ...(layer.packages ? [`The ${layer.name} layer may import only these packages: ${layer.packages.join(', ') || 'none'}.`] : []),
      'A type import counts too.',
    ].join(' ');
    for (const file of files.get(layer.name)) for (const { name, line } of importsIn(file)) {
      const at = `${file}:${line}`;
      if (name === null) {
        if (layer.mayImport || layer.packages) faults.push(`${at} imports a computed name, so nobody can check it. ${rule}\n  Fix: write the name as one plain text.`);
        continue;
      }
      const path = pathOf(file, name);
      if (path === null) {
        const full = builtinModules.includes(name) ? `node:${name}` : name;
        if (layer.packages && !allowedPackages.some(item => full === item || full.startsWith(`${item}/`))) faults.push(`${at} imports '${name}' (a package). ${rule}\n  Fix: move this code to an outer layer, and declare an interface for it in the ${layer.name} layer.`);
        else if (!isPackage(file, name)) faults.push(`${at} imports '${name}', which is no path, no alias and no package of package.json. Nobody can check it.\n  Fix: add the alias to "aliases" in ${basename(configFile)}, or add the package to package.json.`);
      } else if (layer.mayImport) {
        const target = layerOf(path);
        if (!target || !allowed.includes(target.name)) faults.push(`${at} imports '${name}' (${target ? `the ${target.name} layer` : 'a file outside the layers'}). ${rule}\n  Fix: move the shared code or type to the ${layer.name} layer or to a layer that it may import. For a service, declare an interface there.`);
      }
    }
  }

  // Follow each import that runs when a file loads, also through files outside the layers.
  const graph = new Map();
  const queue = [...files.values()].flat();
  for (const file of queue) {
    if (graph.has(file)) continue;
    const next = importsIn(file).filter(({ name, loads }) => loads && name !== null).map(({ name }) => pathOf(file, name)).map(path => path && fileOf(path)).filter(Boolean);
    graph.set(file, next);
    queue.push(...next);
  }
  for (const circle of circles(graph)) faults.push(`These files import each other when they load: ${circle}. No circle of imports is allowed.\n  Fix: move the shared code to its own file. Write "import type" for an import that takes only types.`);
  return { faults, count: files.size, files: new Set([...files.values()].flat()).size };
}

/** The shortest circle through each file, one time: `a.ts > b.ts > a.ts`. */
function circles(graph) {
  const found = new Map();
  for (const start of [...graph.keys()].sort()) {
    const before = new Map();
    const queue = [start];
    for (let at = 0; at < queue.length && !before.has(start); at++) for (const next of graph.get(queue[at])) if (!before.has(next)) { before.set(next, queue[at]); queue.push(next); }
    if (!before.has(start)) continue;
    const way = [start];
    do way.unshift(before.get(way[0])); while (way[0] !== start);
    const key = [...new Set(way)].sort().join('\n');
    if (!found.has(key)) found.set(key, way.join(' > '));
  }
  return [...found.values()];
}

// ---------- 4. Print the result ----------

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    const { faults, count, files } = check(relative('.', resolve(process.argv[2] ?? 'layer-check.config.json')));
    if (faults.length === 0) console.log(`Layer check passed: ${files} files in ${count} layers.`);
    else {
      console.log(`Layer check failed: ${faults.length} ${faults.length === 1 ? 'fault' : 'faults'}.\n\n${faults.join('\n\n')}`);
      process.exitCode = 1;
    }
  } catch (error) {
    if (!(error instanceof CannotCheck)) throw error;
    console.log(`Layer check cannot run. ${error.message}.`);
    process.exitCode = 2;
  }
}
