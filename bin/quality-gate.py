#!/usr/bin/env python3
"""quality-gate.py — ApexYard mechanical quality budgets (zero dependencies).

Code size and shape standards lived only as prose in .claude/rules/code-standards.md.
This gate makes them mechanical, the same way the other hooks make the workflow
mechanical. It catches the structural slop class that project linters miss when
agents write fast: size budgets, nesting depth, readability traps, debug
leftovers, unsafe builtins. See docs/agdr/AgDR-0355-mechanical-quality-budgets.md
and the feature issue on me2resh/apexyard.

Errors (fail the run):
  file-too-long     non-blank source lines > file_max_lines (default 1000)
  function-too-long non-blank lines in one function > function_max_lines (80)
  nesting-too-deep  nesting depth > max_nesting (5)
  too-many-params   function params > max_params (5)
  nested-ternary    chained conditional expressions (readability trap)
  empty-catch       `catch (...) {}` / `.catch(() => {})` / except-with-only-pass
  dangerous-eval    eval/exec/new Function without an allow directive
  shell-true        subprocess(..., shell=True)
  debug-leftover    debugger / breakpoint() / pdb.set_trace()
  allow-abuse       more than max_allows_per_file allow directives in one file

Warnings (fail only with --strict): todo-without-ticket, long-line,
console-print, commented-code, boolean-trap, bare-any.

The baseline: a committed .claude/quality-budgets-baseline.json in the scanned
repository records existing error counts per file and rule. The gate fails only
on violations above the recorded count, so a repository adopts the gate without
a big-bang cleanup. The baseline may only shrink:

  --update-baseline  rewrite the baseline with today's counts (run it in the
                     same change that cleans violations)
  --check-baseline   fail when any recorded count can go lower (a stale entry
                     hides a returning violation, so CI pins the ratchet)

Escape hatch: `apexyard: allow <rule>` on the offending line, or
`apexyard: file-allow <rule>` anywhere in the file. Directives are counted —
more than max_allows_per_file in one file is `allow-abuse`.

Budgets live in .claude/quality-budgets.json at the root of the repository
being scanned (the file's own repository in --file mode, the working directory's
repository in tree mode). A repository without a config gets the defaults and
an empty baseline:

  {"file_max_lines":1000,"function_max_lines":80,"max_nesting":5,
   "max_params":5,"line_max_chars":200,"max_allows_per_file":10,
   "todo_words":["TODO","FIXME","HACK","XXX"],"exclude_rules":[],
   "exclude_globs":[]}

Known gaps (documented, accepted): multi-line js signatures count only the
closing line's params. `.go` reuses the js scanner, so js-only patterns stay
silent on Go syntax in practice. `.sh` gets the shared checks plus
dangerous-eval only.
"""
import fnmatch
import json
import os
import re
import subprocess
import sys
from dataclasses import dataclass

# apexyard: file-allow console-print (a CLI's stdout is its interface — this gate prints its report)

CONFIG_NAME = "quality-budgets.json"
BASELINE_NAME = "quality-budgets-baseline.json"
DEFAULTS = {
    "file_max_lines": 1000,
    "function_max_lines": 80,
    "max_nesting": 5,
    "max_params": 5,
    "line_max_chars": 200,
    "max_allows_per_file": 10,
    "todo_words": ["TODO", "FIXME", "HACK", "XXX"],
    "exclude_rules": [],
    "exclude_globs": [],
}
LANG_BY_EXT = {".py": "python", ".js": "js", ".ts": "js", ".mjs": "js", ".cjs": "js",
               ".jsx": "js", ".tsx": "js", ".sh": "sh", ".bash": "sh", ".go": "js"}
SKIP_RE = re.compile(
    r"(^|/)(\.git|node_modules|\.trees|qa-artifacts|dist|build|\.venv|venv|__pycache__)(/|$)"
    r"|\.min\.(js|css)$|(package-lock|pnpm-lock|yarn\.lock|bun\.lockb?|\.env\.example)$"
    r"|\.(png|jpe?g|gif|webp|ico|woff2?|ttf|zip|gz|db|sqlite3?|md|json|ya?ml|toml|cfg|ini)$"
)
SKIP_DIRS = {".git", "node_modules", ".trees", "qa-artifacts", "dist", "build",
             ".venv", "venv", "__pycache__"}
ALLOW_RE = re.compile(r"apexyard:\s*(file-)?allow\s+([a-z-]+)")
WARN_RULES = {"todo-without-ticket", "long-line", "console-print", "commented-code",
              "boolean-trap", "bare-any"}


def strip_js(line, state):
    """Strip strings/comments/regex-literals from one js/ts line.
    state[0]: None | 'block' | 'regex' | quote char. Regex detection is heuristic:
    a `/` starts a regex when the last significant char is one of `(,=:!&|?{;[` or
    a keyword tail (return/typeof/case) — enough for gate purposes, documented."""
    out, comment, i, n = [], "", 0, len(line)
    while i < n:
        c = line[i]
        if state[0] == "block":
            if line.startswith("*/", i):
                state[0] = None; i += 2; continue
            i += 1; continue
        if state[0] == "regex":
            if c == "\\":
                i += 2; continue
            if c == "/":
                state[0] = None; out.append("R"); i += 1; continue
            i += 1; continue
        if state[0]:
            if c == "\\":
                i += 2; continue
            if c == state[0]:
                state[0] = None
            i += 1; continue
        if line.startswith("//", i):
            comment = line[i + 2:]; break
        if line.startswith("/*", i):
            state[0] = "block"; i += 2; continue
        if c in "'\"`":
            state[0] = c; out.append('"S"'); i += 1; continue
        if c == "/":
            tail = "".join(out).rstrip()
            if tail == "" or tail[-1] in "(,=:!&|?{;[" or tail.endswith("return") \
                    or tail.endswith("typeof") or tail.endswith("case") or tail.endswith("matchAll"):
                state[0] = "regex"; i += 1; continue
        out.append(c); i += 1
    return "".join(out), comment


def strip_py(line, state):
    out, comment, i, n = [], "", 0, len(line)
    while i < n:
        c = line[i]
        if state[0] == "block":
            if line.startswith(('"""', "'''"), i):
                state[0] = None; i += 3; continue
            i += 1; continue
        if state[0]:
            if c == "\\":
                i += 2; continue
            if c == state[0]:
                state[0] = None
            i += 1; continue
        if c == "#":
            comment = line[i + 1:]; break
        if line.startswith(('"""', "'''"), i):
            state[0] = "block"; out.append('"S"'); i += 3; continue
        if c in "'\"":
            state[0] = c; out.append('"S"'); i += 1; continue
        out.append(c); i += 1
    return "".join(out), comment


def strip_sh(line, state):
    out, comment, i, n = [], "", 0, len(line)
    in_s = in_d = False
    while i < n:
        c = line[i]
        if c == "\\" and i + 1 < n:
            out.append("x"); i += 2; continue
        if in_s or in_d:
            if (in_s and c == "'") or (in_d and c == '"'):
                in_s = in_d = False
            out.append("S"); i += 1; continue
        if c == "'":
            in_s = True; out.append("S"); i += 1; continue
        if c == '"':
            in_d = True; out.append("S"); i += 1; continue
        if c == "#":
            comment = line[i + 1:]; break
        out.append(c); i += 1
    return "".join(out), comment


STRIP = {"python": strip_py, "js": strip_js, "sh": strip_sh}

TERNARY_JS = re.compile(r"(?<!\?)\?(?![?.])")
TERNARY_PY = re.compile(r"\bif\b[^;\n]*\belse\b[^;\n]*\bif\b")
CATCH_EMPTY = re.compile(r"catch\s*(?:\([^)]*\))?\s*\{\s*\}")
CATCH_EMPTY_PROMISE = re.compile(r"\.catch\s*\(\s*\(\s*\)\s*=>\s*\{\s*\}\s*\)")
EVAL_PY = re.compile(r"(?<![\w.])(?:eval|exec)\s*\(")
EVAL_JS = re.compile(r"(?<![\w.])eval\s*\(|new\s+Function\s*\(")
EVAL_SH = re.compile(r"(?<![\w.-])eval\s")
DEBUG_PY = re.compile(r"(?<![\w.])breakpoint\s*\(|pdb\.set_trace\s*\(")
DEBUG_JS = re.compile(r"(?<![\w.])debugger\s*[;\n]")
BOOLISH_NAME = re.compile(r"^(is|has|should|can|do)[A-Z_]|^(force|verbose|debug|dry_run|strict)$", re.I)
JS_OPENER = re.compile(r"(function\s+\w*\s*\(|=>\s*\{|^\s*(?:async\s+)?[A-Za-z_$][\w$]*\s*\([^()]*(?:\([^()]*\)[^()]*)*\)\s*\{)")
COMMENT_CODEISH = re.compile(r"[{;=]\s*$|^\s*(?:if|for|while|return|function|const|let|var|def|class|import|export|console\.)\b")


def top_level_items(s):
    """Split a parameter list on top-level commas; returns the item count."""
    depth = 0; count = 1; in_str = None
    i = 0
    while i < len(s):
        c = s[i]
        if in_str:
            if c == "\\":
                i += 2; continue
            if c == in_str:
                in_str = None
            i += 1; continue
        if c in "'\"`":
            in_str = c; i += 1; continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            count += 1
        i += 1
    return count


def continuation_flags(code_lines):
    """True per line when the line continues an unclosed bracket from a previous line.
    Alignment on a continuation line is not nesting, so the depth check skips it."""
    flags = []
    depth = 0
    for code in code_lines:
        flags.append(depth > 0)
        depth += code.count("(") + code.count("[") + code.count("{")
        depth -= code.count(")") + code.count("]") + code.count("}")
        if depth < 0:
            depth = 0
    return flags


def py_blocks(raw, code_lines):
    """Yield (def_line, indent, param_count, body_lines) for every python function."""
    cont = continuation_flags(code_lines)
    defs = []
    for i, code in enumerate(code_lines):
        m = re.match(r"^(\s*)(?:async\s+)?def\s+\w+\s*\(", code)
        if not m:
            continue
        indent = len(m.group(1).replace("\t", "    "))
        # accumulate the signature until parens balance
        sig, j = code[code.index("(") + 1:], i
        while sig.count("(") > sig.count(")") and j + 1 < len(raw):
            j += 1
            sig += code_lines[j]
        sig = sig[:sig.rindex(")")] if ")" in sig else sig
        # body: following non-blank lines with indent > def indent
        body = []
        for k in range(i + 1, len(raw)):
            code_k = code_lines[k]
            if not code_k.strip():
                continue
            ind_k = len(raw[k]) - len(raw[k].lstrip(" \t"))
            if ind_k <= indent:
                break
            if not cont[k]:
                body.append((k + 1, ind_k))
        defs.append((i + 1, indent, top_level_items(sig), body))
    return defs


@dataclass
class Ctx:
    """Per-file scan context: keeps the scanner signatures inside the param budget."""

    rep: "Rep"
    raw: list
    code: list
    comment: list
    cfg: dict
    emit: object


def check_shared(ctx):
    """Language-independent checks: long lines, ticketless TODOs, commented-out code."""
    todo_re = re.compile(r"\b(" + "|".join(map(re.escape, ctx.cfg["todo_words"])) + r")\b(?!\s*\S*#\d+)")
    run = 0
    for no, (code, comment) in enumerate(zip(ctx.code, ctx.comment), start=1):
        if not blocked(ctx.rep, "long-line", no) and len(code) > ctx.cfg["line_max_chars"]:
            ctx.emit("long-line", no, "%d chars (budget %d)" % (len(code), ctx.cfg["line_max_chars"]))
        if not blocked(ctx.rep, "todo-without-ticket", no) and todo_re.search(code + comment):
            ctx.emit("todo-without-ticket", no, "TODO/FIXME/HACK without a ticket reference")
        cl = comment.strip()
        if cl and COMMENT_CODEISH.search(cl):
            run += 1
        else:
            if run >= 6 and not blocked(ctx.rep, "commented-code", no - run):
                ctx.emit("commented-code", no - run, "%d consecutive commented-out code lines" % run)
            run = 0
    if run >= 6 and not blocked(ctx.rep, "commented-code", len(ctx.raw)):
        ctx.emit("commented-code", len(ctx.raw) - run, "%d consecutive commented-out code lines" % run)


def scan_python(ctx):
    check_shared(ctx)
    unit = 4
    for fno, findent, params, body in py_blocks(ctx.raw, ctx.code):
        if not blocked(ctx.rep, "too-many-params", fno) and params > ctx.cfg["max_params"]:
            ctx.emit("too-many-params", fno, "%d params (budget %d)" % (params, ctx.cfg["max_params"]))
        maxnest = 0
        for _, ind in body:
            maxnest = max(maxnest, round((ind - findent) / unit))
        if not blocked(ctx.rep, "nesting-too-deep", fno) and maxnest > ctx.cfg["max_nesting"]:
            ctx.emit("nesting-too-deep", fno, "nesting depth %d (budget %d)" % (maxnest, ctx.cfg["max_nesting"]))
        if not blocked(ctx.rep, "function-too-long", fno) and len(body) > ctx.cfg["function_max_lines"]:
            ctx.emit("function-too-long", fno, "%d non-blank lines (budget %d)" % (len(body), ctx.cfg["function_max_lines"]))
    for no, code in enumerate(ctx.code, start=1):
        if not code.strip():
            continue
        if not blocked(ctx.rep, "nested-ternary", no) and TERNARY_PY.search(code):
            ctx.emit("nested-ternary", no)
        if not blocked(ctx.rep, "dangerous-eval", no) and EVAL_PY.search(code):
            ctx.emit("dangerous-eval", no)
        if not blocked(ctx.rep, "shell-true", no) and re.search(r"shell\s*=\s*True", code):
            ctx.emit("shell-true", no)
        if not blocked(ctx.rep, "debug-leftover", no) and DEBUG_PY.search(code):
            ctx.emit("debug-leftover", no)
        if not blocked(ctx.rep, "console-print", no) and re.search(r"(?<![\w.])print\s*\(", code) \
                and "test" not in ctx.rep.path and "/scripts/" not in ctx.rep.path:
            ctx.emit("console-print", no)
    # empty except blocks: header followed by only pass until dedent
    for i, code in enumerate(ctx.code):
        if not re.match(r"^\s*except\b[^:]*:\s*(pass\s*)?$", code):
            continue
        body = []
        for k in range(i + 1, len(ctx.code)):
            if not ctx.code[k].strip():
                continue
            deeper = len(ctx.raw[k]) - len(ctx.raw[k].lstrip(" \t")) > (len(ctx.raw[i]) - len(ctx.raw[i].lstrip(" \t")))
            if deeper:
                body.append(ctx.code[k].strip())
            else:
                break
        if all(b == "pass" for b in body) and not blocked(ctx.rep, "empty-catch", i + 1):
            ctx.emit("empty-catch", i + 1, "except block with only pass")


def scan_js(ctx):
    check_shared(ctx)
    depth = 0
    stack = []  # [start_line, depth_at_open, body_lines]
    for no, code in enumerate(ctx.code, start=1):
        if not code.strip():
            continue
        if not blocked(ctx.rep, "nested-ternary", no) and len(TERNARY_JS.findall(code)) >= 2:
            ctx.emit("nested-ternary", no)
        if not blocked(ctx.rep, "empty-catch", no) and (CATCH_EMPTY.search(code) or CATCH_EMPTY_PROMISE.search(code)):
            ctx.emit("empty-catch", no)
        if not blocked(ctx.rep, "dangerous-eval", no) and EVAL_JS.search(code):
            ctx.emit("dangerous-eval", no)
        if not blocked(ctx.rep, "debug-leftover", no) and DEBUG_JS.search(code):
            ctx.emit("debug-leftover", no)
        if not blocked(ctx.rep, "console-print", no) and re.search(r"console\.log\s*\(", code) \
                and "test" not in ctx.rep.path and "qa-shots" not in ctx.rep.path:
            ctx.emit("console-print", no)
        if not blocked(ctx.rep, "bare-any", no) and ctx.rep.path.endswith((".ts", ".tsx")) \
                and re.search(r":\s*any\b|\bas\s+any\b", code):
            ctx.emit("bare-any", no)
        prev = depth
        depth += code.count("{") - code.count("}")
        for f in stack:
            if no > f[0]:
                f[2] += 1
        if JS_OPENER.search(code) and code.rstrip().endswith("{"):
            head = code[: code.rindex("{")]
            p0 = head.find("(")
            if not blocked(ctx.rep, "too-many-params", no) and p0 >= 0:
                params = top_level_items(head[p0 + 1:])
                if params > ctx.cfg["max_params"]:
                    ctx.emit("too-many-params", no, "%d params (budget %d)" % (params, ctx.cfg["max_params"]))
            if not blocked(ctx.rep, "boolean-trap", no):
                bools = sum(1 for a in re.findall(r"[A-Za-z_$][\w$]*", head) if BOOLISH_NAME.match(a))
                if bools >= 3:
                    ctx.emit("boolean-trap", no, "%d boolean-ish identifiers in one signature" % bools)
            stack.append([no, prev, 0])
        while stack and depth <= stack[-1][1]:
            f = stack.pop()
            if not blocked(ctx.rep, "function-too-long", f[0]) and f[2] > ctx.cfg["function_max_lines"]:
                ctx.emit("function-too-long", f[0], "%d non-blank lines (budget %d)" % (f[2], ctx.cfg["function_max_lines"]))


def scan_sh(ctx):
    check_shared(ctx)
    for no, code in enumerate(ctx.code, start=1):
        if not code.strip():
            continue
        if not blocked(ctx.rep, "dangerous-eval", no) and EVAL_SH.search(code):
            ctx.emit("dangerous-eval", no)


SCANNERS = {"python": scan_python, "js": scan_js, "sh": scan_sh}


def blocked(rep, rule, no):
    return rule in rep.excluded or rule in rep.file_allow or (no, rule) in rep.line_allow


class Rep:
    def __init__(self, path, excluded):
        self.path = path
        self.excluded = excluded
        self.file_allow = set()
        self.line_allow = set()


def scan_file(path, display, lang, cfg, out):
    """Scan one file. Appends (line_no, rule, severity, text) tuples to out.
    path is opened; display names the file in output and baseline keys."""
    rep = Rep(display, cfg["exclude_rules"])
    try:
        raw = open(path, encoding="utf-8", errors="replace").read().splitlines()
    except OSError as e:
        out.append((0, "unreadable", "error", "%s: %s" % (display, e)))
        return rep
    strip = STRIP[lang]
    state = [None]
    code_lines, comment_lines = [], []
    for line in raw:
        code, comment = strip(line, state)
        code_lines.append(code)
        comment_lines.append(comment)
    for idx, line in enumerate(raw, start=1):
        for m in ALLOW_RE.finditer(line):
            rule = m.group(2)
            if m.group(1):
                rep.file_allow.add(rule)
            else:
                rep.line_allow.add((idx, rule))
    n_directives = len(rep.file_allow) + len(rep.line_allow)
    if n_directives > cfg["max_allows_per_file"]:
        out.append((1, "allow-abuse", "error",
                    "%s:1  %d allow directives (cap %d) — fix the code, not the gate"
                    % (display, n_directives, cfg["max_allows_per_file"])))
    nonblank = sum(1 for c in code_lines if c.strip())
    if not blocked(rep, "file-too-long", 1) and nonblank > cfg["file_max_lines"]:
        out.append((0, "file-too-long", "error",
                    "%s:0  %d non-blank lines (budget %d)" % (display, nonblank, cfg["file_max_lines"])))

    def emit(rule, no, snippet=""):
        sev = "warn" if rule in WARN_RULES else "error"
        loc = "%s:%d" % (display, no)
        out.append((no, rule, sev, ("%-46s %s" % (loc, snippet)).rstrip()))

    ctx = Ctx(rep, raw, code_lines, comment_lines, cfg, emit)
    SCANNERS[lang](ctx)
    return rep


# --- repository resolution: budgets live in the repository being scanned --------


def git_root(start):
    """Repo root of the tree holding start, or '' when start is ungoverned."""
    try:
        root = subprocess.run(["git", "-C", start, "rev-parse", "--show-toplevel"],
                              capture_output=True, text=True).stdout.strip()
        return root or ""
    except OSError:
        return ""


def load_json(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return None


def repo_policy(root):
    """Config and baseline for the repository at root. Defaults when no config."""
    cfg = dict(DEFAULTS)
    cfg_path = os.path.join(root, ".claude", CONFIG_NAME)
    found = load_json(cfg_path)
    if isinstance(found, dict):
        cfg.update(found)
    cfg["exclude_rules"] = set(cfg.get("exclude_rules", []))
    baseline = load_json(os.path.join(root, ".claude", BASELINE_NAME))
    if not isinstance(baseline, dict):
        baseline = {}
    return cfg, baseline


def collect_files(root):
    """Tracked files under root (git ls-files), or a walk fallback without git."""
    files = []
    # A git worktree or submodule carries .git as a FILE, not a directory.
    # Both shapes mean the same thing here: git owns the tree, so ls-files
    # is the file list. Only a root without .git at all takes the walk.
    dot_git = os.path.join(root, ".git")
    if os.path.isdir(dot_git) or os.path.isfile(dot_git):
        files = subprocess.run(["git", "-C", root, "ls-files"],
                               capture_output=True, text=True).stdout.splitlines()
    if not files:
        for dp, dn, fn in os.walk(root):
            dn[:] = [d for d in dn if d not in SKIP_DIRS]
            files += [os.path.join(dp, f) for f in fn]
    return files


def scan_targets(files, cfg, root):
    """Scan every scannable file. Returns (findings, per-file error-rule counts)."""
    out = []
    counts = {}
    scanned = 0
    for f in sorted(set(files)):
        rel = os.path.relpath(f, root).replace("\\", "/")
        if SKIP_RE.search(rel) or any(fnmatch.fnmatch(rel, g) for g in cfg.get("exclude_globs", [])):
            continue
        lang = LANG_BY_EXT.get(os.path.splitext(f)[1].lower())
        if not lang:
            continue
        scanned += 1
        before = len(out)
        scan_file(f, rel, lang, cfg, out)
        for no, rule, sev, _text in out[before:]:
            if sev == "error":
                counts.setdefault(rel, {}).setdefault(rule, 0)
                counts[rel][rule] += 1
    return out, counts, scanned


def new_violations(out, counts, baseline):
    """Split live violations into new (above baseline) and baselined.

    Baselined counts min(live, allowed) per file and rule, so the printed
    baselined + new always equals the live total. Pairs entirely inside the
    baseline and pairs with a new share both contribute their allowed part.
    """
    new_rules = {}
    for rel, rules in counts.items():
        allowed = baseline.get(rel, {})
        for rule, live in rules.items():
            if live > allowed.get(rule, 0):
                new_rules.setdefault(rel, {})[rule] = (live, allowed.get(rule, 0))
    new_details = []
    for no, rule, sev, text in out:
        if sev != "error" or rule == "unreadable":
            continue
        rel = text.split(":")[0]
        if rel in new_rules and rule in new_rules[rel]:
            new_details.append((no, rule, sev, text))
    baselined = sum(min(live, baseline.get(rel, {}).get(rule, 0))
                    for rel, rules in counts.items()
                    for rule, live in rules.items())
    return new_rules, new_details, baselined


def usage_error(msg):
    print("quality-gate: %s" % msg, file=sys.stderr)
    print("usage: quality-gate.py [--file PATH] [--update-baseline] [--check-baseline]"
          " [--strict] [--config PATH] [--help]", file=sys.stderr)
    return 2


def parse_args(argv):
    """Return (mode, file_arg, update, check, strict, config_override). Exits on bad input."""
    mode = "tree"
    file_arg = ""
    update = check = strict = False
    config_override = ""
    for a in argv:
        if a == "--file":
            mode = "file"
        elif a.startswith("--file="):
            mode = "file"
            file_arg = a.split("=", 1)[1]
        elif a == "--update-baseline":
            update = True
        elif a == "--check-baseline":
            check = True
        elif a == "--strict":
            strict = True
        elif a.startswith("--config="):
            config_override = a.split("=", 1)[1]
        elif a in ("-h", "--help"):
            print(__doc__)
            sys.exit(0)
        elif file_arg == "" and mode == "file":
            file_arg = a
        elif mode == "tree" and os.path.exists(a):
            mode = "file"  # a bare path argument scans that one file
            file_arg = a
        else:
            sys.exit(usage_error("unknown argument: %s" % a))
    if mode == "file" and not file_arg:
        sys.exit(usage_error("--file needs a path"))
    if update and check:
        sys.exit(usage_error("--update-baseline and --check-baseline are separate runs"))
    return mode, file_arg, update, check, strict, config_override


def resolve_root_and_files(mode, file_arg):
    """Return (root, files) for the scan, or ("", None) when the path is ungoverned."""
    if mode == "file":
        if not os.path.isfile(file_arg):
            print("quality-gate: not a file: %s" % file_arg, file=sys.stderr)
            sys.exit(2)
        start = os.path.dirname(os.path.abspath(file_arg)) or "."
        files = [os.path.abspath(file_arg)]
    else:
        start = os.getcwd()
        files = None
    root = git_root(start)
    if not root:
        return "", None
    if files is None:
        tracked = collect_files(root)
        files = [f if os.path.isabs(f) else os.path.join(root, f) for f in tracked]
    return root, files


def write_baseline(root, counts):
    """Write today's counts as the new baseline. Returns the exit code."""
    path = os.path.join(root, ".claude", BASELINE_NAME)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(counts, fh, indent=2, sort_keys=True)
        fh.write("\n")
    total = sum(r for rules in counts.values() for r in rules.values())
    print("quality-budgets baseline updated: %d files, %d violations recorded (%s)"
          % (len(counts), total, path))
    return 0


def find_stale(counts, baseline):
    """Baseline entries whose live count went lower. Each hides a returning violation."""
    stale = []
    for rel, rules in baseline.items():
        for rule, recorded in rules.items():
            live = counts.get(rel, {}).get(rule, 0)
            if live < recorded:
                stale.append((rel, rule, recorded, live))
    return stale


def print_report(new_rules, new_details, warnings, stale):
    """Print new violations first, then warnings, then stale baseline entries."""
    for no, rule, sev, text in sorted(new_details, key=lambda x: (x[3], x[0])):
        print("✗ " + rule.ljust(20) + " " + text)
    for rel, rules in sorted(new_rules.items()):
        for rule, (live, allowed) in sorted(rules.items()):
            print("✗ %s: %s — %d violation(s), baseline allows %d. "
                  "Fix them, or add an apexyard: allow directive, or update the baseline."
                  % (rel, rule, live, allowed))
    for no, rule, sev, text in sorted(warnings, key=lambda x: (x[3], x[0])):
        print("! " + rule.ljust(20) + " " + text)
    for rel, rule, recorded, live in sorted(stale):
        print("✗ stale-baseline     %s: %s records %d, live count is %d — "
              "run --update-baseline and commit the smaller baseline"
              % (rel, rule, recorded, live))


def main(argv):
    mode, file_arg, update, check, strict, config_override = parse_args(argv)
    root, files = resolve_root_and_files(mode, file_arg)
    if not root:
        # An ungoverned path (no git repository) is outside the gate's jurisdiction.
        print("quality-gate: %s is not inside a git repository — nothing to scan"
              % (file_arg or os.getcwd()))
        return 0
    cfg, baseline = repo_policy(root)
    if config_override:
        found = load_json(config_override)
        if not isinstance(found, dict):
            return usage_error("cannot read config: %s" % config_override)
        cfg.update(found)
        cfg["exclude_rules"] = set(cfg.get("exclude_rules", []))
    if not files:
        print("quality-budgets: nothing to scan")
        return 0
    out, counts, scanned = scan_targets(files, cfg, root)
    if update:
        return write_baseline(root, counts)
    new_rules, new_details, baselined = new_violations(out, counts, baseline)
    warnings = [x for x in out if x[2] == "warn"]
    stale = find_stale(counts, baseline) if check else []
    print_report(new_rules, new_details, warnings, stale)
    n_new = sum(v[0] - v[1] for rules in new_rules.values() for v in rules.values())
    print("quality-budgets: scanned %d files · %d new violation(s) · %d baselined · %d warning(s)"
          % (scanned, n_new, baselined, len(warnings)))
    failed = bool(new_rules) or bool(stale) or (strict and warnings)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
