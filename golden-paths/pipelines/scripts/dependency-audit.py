#!/usr/bin/env python3
# Shared dependency audit helper for npm and Python (AgDR-0176 / issue #1359).
# Adopters copy this file beside the workflow as .github/scripts/dependency-audit.py.
# Inventory collection is data-only for Python. Never run Poetry, uv, Pipenv,
# build backends, or checkout plugins.
"""Dependency audit: discover ecosystems, scan, normalise, report."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable, Dict, Iterable, List, Optional, Sequence, Set, Tuple

try:
    import tomllib  # Python 3.11+
except ImportError:  # pragma: no cover — CI uses 3.12+
    tomllib = None  # type: ignore[assignment]

HELPER_REVISION = "6"
HELPER_ID = "apexyard-dependency-audit"
# Revision 4 records known unsupported manifests in not_scanned.
# Exit 3 for those files only when both conditions are true.
# No supported npm or Python manifest was found.
# No --ecosystem filter was given.
# A Critical finding still exits 1.
# Every other case keeps the normal exit code.
# Revision 6 selects pnpm audit from pnpm-lock.yaml.

REQUIRED_PIP_AUDIT = "2.10.0"
REQUIRED_PACKAGING = "25.0"
# cvss==3.6 declares LGPLv3+. Restricted-licence approval is pending (AgDR-0176).
# Until approved, vector-only severity stays Unknown unless another label exists.
CVSS_APPROVED = False

OSV_QUERYBATCH = "https://api.osv.dev/v1/querybatch"
OSV_VULN = "https://api.osv.dev/v1/vulns/{id}"
# Name and version segments are percent-encoded via pypi_json_url / pypi_project_url.
PYPI_JSON_TMPL = "https://pypi.org/pypi/{name}/{version}/json"
PYPI_PROJECT_TMPL = "https://pypi.org/pypi/{name}/json"

HTTP_TIMEOUT_SEC = 30
HTTP_RETRIES = 2
HTTP_RETRY_DELAYS = (1, 2)
OSV_BATCH_SIZE = 100
SUBPROCESS_TIMEOUT_SEC = 300
OVERALL_DEADLINE_SEC = 20 * 60
# Cap each manifest / lock read. Larger inputs mark coverage incomplete (fail closed).
MAX_MANIFEST_BYTES = 10 * 1024 * 1024

# PEP 508 package name grammar (normalized form allowed in pins / URLs).
PEP508_NAME_RE = re.compile(
    r"^[A-Za-z0-9]([A-Za-z0-9._-]*[A-Za-z0-9])?$"
)
# Exact pin versions only: reject whitespace, newlines, wildcards, and ranges.
PEP440_EXACT_VERSION_RE = re.compile(
    r"^[A-Za-z0-9]+(?:[._+\-][A-Za-z0-9]+)*$"
)

PYPI_REGISTRY_HOSTS = frozenset(
    {
        "pypi.org",
        "pypi.python.org",
        "files.pythonhosted.org",
    }
)

SKIP_DIR_NAMES = {
    "node_modules",
    ".venv",
    "venv",
    "vendor",
    "dist",
    "build",
    ".next",
    "__pycache__",
    ".git",
    ".tox",
    ".mypy_cache",
    ".pytest_cache",
}

NPM_MANIFEST = "package.json"
PYTHON_MANIFEST_NAMES = {
    "pyproject.toml",
    "Pipfile",
    "Pipfile.lock",
    "poetry.lock",
    "uv.lock",
}
REQUIREMENTS_RE = re.compile(r"^(?:requirements.*|dev-requirements)\.txt$", re.IGNORECASE)

# Known manifests this helper does not scan.
# Discovery uses walk_project_files and SKIP_DIR_NAMES.
# A pattern that starts with "*." matches that file-name suffix.
# The helper does not add a runner for these ecosystems.
UNSUPPORTED_MANIFESTS: Tuple[Tuple[str, str], ...] = (
    ("*.csproj", "nuget"),
    ("*.fsproj", "nuget"),
    ("*.vbproj", "nuget"),
    ("packages.config", "nuget"),
    ("Directory.Packages.props", "nuget"),
    ("libman.json", "libman"),
    ("go.mod", "go"),
    ("Cargo.toml", "cargo"),
    ("Gemfile", "bundler"),
    ("pom.xml", "maven"),
    ("build.gradle", "gradle"),
    ("build.gradle.kts", "gradle"),
    ("composer.json", "composer"),
    ("Package.swift", "swift"),
    ("pubspec.yaml", "pub"),
    ("mix.exs", "mix"),
)
UNSUPPORTED_NOT_SCANNED_REASON = (
    "known unsupported manifest. This helper scans npm and Python only."
)
NO_MANIFEST_NOTE = "no dependency manifests found"
UNSUPPORTED_COVERAGE_NOTE = (
    "Known unsupported manifests were not scanned. "
    "Selected coverage is incomplete."
)
EXACT_PIN_RE = re.compile(
    r"^\s*([A-Za-z0-9][A-Za-z0-9._-]*)\s*==\s*([^\s\\;]+)"
)
# Match both `-r path` and `--requirement path` / `--requirement=path`.
REQ_INCLUDE_RE = re.compile(
    r"^\s*(?:-r|--requirement)(?:\s*=\s*|\s+)(\S+)"
)
ENV_MARKER_RE = re.compile(r";\s*(.+)$")
# Pip options that imply a non-default or private index / include path.
PRIVATE_OR_INDEX_OPT_RE = re.compile(
    r"(?:--index-url|--extra-index-url|--find-links|-i\b|-f\b)"
)

ALLOWED_LICENCES = frozenset(
    {
        "MIT",
        "Apache-2.0",
        "BSD-2-Clause",
        "BSD-3-Clause",
        "ISC",
        "CC0-1.0",
        "0BSD",
        "Unlicense",
    }
)

# Current SPDX identifiers for restricted copyleft (AgDR-0176 / SPDX 3.29.0).
RESTRICTED_LICENCES = frozenset(
    {
        "GPL-2.0-only",
        "GPL-2.0-or-later",
        "GPL-3.0-only",
        "GPL-3.0-or-later",
        "LGPL-2.0-only",
        "LGPL-2.0-or-later",
        "LGPL-2.1-only",
        "LGPL-2.1-or-later",
        "LGPL-3.0-only",
        "LGPL-3.0-or-later",
        "AGPL-3.0-only",
        "AGPL-3.0-or-later",
        "MPL-2.0",
        "CDDL-1.0",
        "CDDL-1.1",
    }
)

# Explicit no-grant / proprietary claims. Unknown metadata is pending review,
# not banned (AgDR-0176).
BANNED_LICENCES = frozenset({"UNLICENSED", "Proprietary"})

SEVERITY_RANK = {
    "Critical": 5,
    "High": 4,
    "Medium": 3,
    "Low": 2,
    "Unknown": 1,
}

NPM_SEVERITY_MAP = {
    "critical": "Critical",
    "high": "High",
    "moderate": "Medium",
    "low": "Low",
}

OSV_LABEL_MAP = {
    "CRITICAL": "Critical",
    "HIGH": "High",
    "MODERATE": "Medium",
    "MEDIUM": "Medium",
    "LOW": "Low",
}


@dataclass
class PackagePin:
    name: str
    version: str
    ecosystem: str
    manifest: str
    extras: Tuple[str, ...] = ()
    source: str = "pin"


@dataclass
class Finding:
    ecosystem: str
    package: str
    version: str
    advisory_id: str
    severity: str
    severity_reason: str
    manifests: List[str] = field(default_factory=list)
    aliases: List[str] = field(default_factory=list)
    raw: Dict[str, Any] = field(default_factory=dict)
    runner: str = ""


@dataclass
class LicenceFinding:
    ecosystem: str
    package: str
    version: str
    licence: str
    disposition: str  # allowed | restricted | banned | pending_review
    source: str
    manifest: str


@dataclass
class OutdatedFinding:
    ecosystem: str
    package: str
    current: str
    latest: str
    kind: str
    manifest: str


@dataclass
class NotScanned:
    path: str
    ecosystem: str
    reason: str


@dataclass
class DependencySet:
    directory: str
    ecosystem: str
    manifests: List[str]
    pins: List[PackagePin] = field(default_factory=list)
    coverage: str = "complete"  # complete | incomplete | failed | excluded | not_applicable
    coverage_reason: str = ""
    runner: str = ""
    check_status: str = "pending"


@dataclass
class AuditReport:
    project: str
    started_at: str
    helper_revision: str
    ecosystems: List[str]
    dependency_sets: List[DependencySet]
    findings: List[Finding]
    licences: List[LicenceFinding]
    outdated: List[OutdatedFinding]
    tool_versions: Dict[str, str]
    excluded_ecosystems: List[str] = field(default_factory=list)
    notes: List[str] = field(default_factory=list)
    not_scanned: List[NotScanned] = field(default_factory=list)
    # True only when not_scanned is the whole scan and no filter was set.
    unsupported_only: bool = False

    def severity_totals(self) -> Dict[str, int]:
        totals = {k: 0 for k in ("Critical", "High", "Medium", "Low", "Unknown")}
        seen: Set[Tuple[str, str, str, str]] = set()
        for f in self.findings:
            key = (f.ecosystem, f.package.lower(), f.version, f.advisory_id)
            if key in seen:
                continue
            seen.add(key)
            totals[f.severity] = totals.get(f.severity, 0) + 1
        return totals


class Deadline:
    def __init__(self, seconds: float = OVERALL_DEADLINE_SEC) -> None:
        self.deadline = time.monotonic() + seconds

    def remaining(self) -> float:
        return max(0.0, self.deadline - time.monotonic())

    def expired(self) -> bool:
        return self.remaining() <= 0


def _now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def walk_project_files(root: Path) -> Iterable[Path]:
    root = root.resolve()
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIR_NAMES]
        for name in filenames:
            yield Path(dirpath) / name


def detect_manifests(root: Path) -> Dict[str, List[Path]]:
    """Return ecosystem -> manifest paths under root."""
    found: Dict[str, List[Path]] = {"npm": [], "python": []}
    for path in walk_project_files(root):
        name = path.name
        if name == NPM_MANIFEST:
            found["npm"].append(path)
        elif name in PYTHON_MANIFEST_NAMES or REQUIREMENTS_RE.match(name):
            found["python"].append(path)
    for eco in found:
        found[eco].sort(key=lambda p: str(p))
    return found


def unsupported_ecosystem(filename: str) -> Optional[str]:
    """Return the ecosystem for a known unsupported manifest name."""
    for pattern, ecosystem in UNSUPPORTED_MANIFESTS:
        if pattern.startswith("*."):
            suffix = pattern[1:]
            if filename.endswith(suffix) and filename != suffix:
                return ecosystem
        elif filename == pattern:
            return ecosystem
    return None


def detect_unsupported_manifests(root: Path) -> List[NotScanned]:
    """List known unsupported manifests. Paths are relative to root."""
    found: List[NotScanned] = []
    for path in walk_project_files(root):
        ecosystem = unsupported_ecosystem(path.name)
        if ecosystem is None:
            continue
        found.append(
            NotScanned(
                path=_rel(root, path),
                ecosystem=ecosystem,
                reason=UNSUPPORTED_NOT_SCANNED_REASON,
            )
        )
    found.sort(key=lambda item: (item.path, item.ecosystem))
    return found


NPM_LOCK_NAMES = ("package-lock.json", "npm-shrinkwrap.json")
PNPM_LOCK_NAME = "pnpm-lock.yaml"
YARN_LOCK_NAME = "yarn.lock"
BUN_LOCK_NAMES = ("bun.lock", "bun.lockb")
PNPM_IMPORTER_RE = re.compile(r"^  (?P<key>[^\s#].*?):(?:\s*\{\})?\s*$")
# The options keep project code out, and they undo project settings that change
# what pnpm audits: another pnpm version, or production packages only.
PNPM_AUDIT_CMD = [
    "pnpm",
    "audit",
    "--json",
    "--config.ignore-pnpmfile=true",
    "--config.manage-package-manager-versions=false",
    "--config.pm-on-fail=ignore",
    "--config.production=false",
    "--config.only=",
]
PNPM_AUDIT_NOTE = (
    "pnpm audit runs with ignore-pnpmfile, and it does not switch the "
    "package manager from packageManager."
)
BOTH_JS_LOCKS_NOTE = (
    "package-lock.json or npm-shrinkwrap.json and pnpm-lock.yaml are both "
    "present. The helper keeps npm audit for this set."
)


def _dir_has_file(directory: Path, name: str) -> bool:
    path = directory / name
    return path.is_file() or path.is_symlink()


def npm_lock_in_dir(directory: Path) -> bool:
    return any(_dir_has_file(directory, name) for name in NPM_LOCK_NAMES)


def bun_lock_in_dir(directory: Path) -> bool:
    return any(_dir_has_file(directory, name) for name in BUN_LOCK_NAMES)


def pnpm_lock_importers(root: Path, lock_path: Path) -> Set[str]:
    """Return the package folders that a pnpm-lock.yaml lists, as data.

    The lock file holds them as keys with two spaces under `importers:`.
    A file that the helper cannot read, or one without that section, lists none.
    """
    text, err = read_manifest_bytes(lock_path, root)
    if err or text is None:
        return set()
    found: Set[str] = set()
    inside = False
    for line in text.splitlines():
        if line and not line[0].isspace() and not line.startswith("#"):
            inside = line.rstrip() == "importers:"
            continue
        match = PNPM_IMPORTER_RE.match(line) if inside else None
        if match:
            found.add(match.group("key").strip("'\""))
    return found


def _folders_up(root: Path, directory: Path) -> List[Path]:
    """Return directory and each folder above it, up to root."""
    own = directory.resolve()
    root_res = root.resolve()
    if own != root_res and root_res not in own.parents:
        return []
    return [f for f in (own, *own.parents) if f == root_res or root_res in f.parents]


def pick_js_lock(
    root: Path, directory: Path, importers: Dict[Path, Set[str]]
) -> Tuple[str, Optional[Path], Optional[Path]]:
    """Return the runner and the folder of the nearest lock file that can cover a package.

    npm wins when one folder has both locks. npm itself reports a package that its
    lock file does not cover. A pnpm lock file above the package counts only when it
    lists the package. The last value names a pnpm lock file that does not list it.
    """
    own = directory.resolve()
    not_listed: Optional[Path] = None
    for folder in _folders_up(root, directory):
        if npm_lock_in_dir(folder):
            return "npm", folder, None
        lock = folder / PNPM_LOCK_NAME
        if not _dir_has_file(folder, PNPM_LOCK_NAME) or ensure_inside_root(root, lock):
            continue
        if folder == own:
            return "pnpm", folder, None
        if lock not in importers:
            importers[lock] = pnpm_lock_importers(root, lock)
        if own.relative_to(folder).as_posix() in importers[lock]:
            return "pnpm", folder, None
        not_listed = not_listed or lock
    return "", None, not_listed


def unsupported_js_manager(root: Path, directory: Path) -> str:
    """Return the manager of the nearest yarn or bun lock file, or an empty string."""
    for folder in _folders_up(root, directory):
        if _dir_has_file(folder, YARN_LOCK_NAME):
            return "yarn"
        if bun_lock_in_dir(folder):
            return "bun"
    return ""


def group_dependency_sets(root: Path, manifests: Dict[str, List[Path]]) -> List[DependencySet]:
    """Group related manifests by project directory per ecosystem."""
    sets: List[DependencySet] = []
    root = root.resolve()

    npm_by_dir: Dict[Path, List[Path]] = {}
    for path in manifests.get("npm", []):
        npm_by_dir.setdefault(path.parent, []).append(path)

    pnpm_members: Dict[Path, List[Path]] = {}
    importers: Dict[Path, Set[str]] = {}
    classified: List[Tuple[Path, List[Path], str, str, str, str]] = []
    for directory, paths in sorted(npm_by_dir.items(), key=lambda x: str(x[0])):
        coverage = "complete"
        coverage_reason = ""
        check_status = "pending"
        runner, lock_dir, not_listed = pick_js_lock(root, directory, importers)
        manager = "" if runner else unsupported_js_manager(root, directory)
        if runner == "npm":
            if lock_dir == directory.resolve() and _dir_has_file(directory, PNPM_LOCK_NAME):
                coverage_reason = BOTH_JS_LOCKS_NOTE
        elif runner == "pnpm":
            if lock_dir is not None and lock_dir != directory.resolve():
                coverage = check_status = "not_applicable"
                coverage_reason = (
                    f"pnpm workspace audit at {_rel(root, lock_dir)} covers this package"
                )
                pnpm_members.setdefault(lock_dir, []).extend(paths)
        elif manager:
            runner = "unsupported"
            coverage = check_status = "failed"
            coverage_reason = f"{manager} is not supported"
        elif not_listed is not None:
            runner = "pnpm"
            coverage = check_status = "failed"
            coverage_reason = (
                f"{_rel(root, not_listed)} does not list this package, so no audit covers it"
            )
        else:
            # No lock file at all: npm reports that, as before.
            runner = "npm"
        classified.append((directory, paths, runner, coverage, coverage_reason, check_status))

    classified_dirs = {directory.resolve() for directory, *_rest in classified}
    for lock_dir, member_paths in sorted(pnpm_members.items(), key=lambda x: str(x[0])):
        if lock_dir in classified_dirs:
            continue
        classified.append((lock_dir, member_paths, "pnpm", "complete", "", "pending"))

    for directory, paths, runner, coverage, coverage_reason, check_status in classified:
        rel_dir = _rel(root, directory)
        manifest_rels = [_rel(root, p) for p in paths]
        if runner == "pnpm" and coverage != "not_applicable":
            for member_path in pnpm_members.get(directory.resolve(), []):
                rel_member = _rel(root, member_path)
                if rel_member not in manifest_rels:
                    manifest_rels.append(rel_member)
        sets.append(
            DependencySet(
                directory=rel_dir,
                ecosystem="npm",
                manifests=manifest_rels,
                coverage=coverage,
                coverage_reason=coverage_reason,
                runner=runner,
                check_status=check_status,
            )
        )

    py_by_dir: Dict[Path, List[Path]] = {}
    for path in manifests.get("python", []):
        py_by_dir.setdefault(path.parent, []).append(path)
    for directory, paths in sorted(py_by_dir.items(), key=lambda x: str(x[0])):
        rel_dir = _rel(root, directory)
        names = {p.name for p in paths}
        rels = [_rel(root, p) for p in paths]
        # Tooling-only pyproject with no dependency groups.
        if names == {"pyproject.toml"} and _pyproject_tooling_only(directory / "pyproject.toml"):
            sets.append(
                DependencySet(
                    directory=rel_dir,
                    ecosystem="python",
                    manifests=rels,
                    coverage="not_applicable",
                    coverage_reason="tooling-only pyproject.toml with no declared dependency groups",
                    runner="pip-audit",
                    check_status="not_applicable",
                )
            )
            continue
        sets.append(
            DependencySet(
                directory=rel_dir,
                ecosystem="python",
                manifests=rels,
                runner="pip-audit",
            )
        )
    return sets


def _rel(root: Path, path: Path) -> str:
    try:
        return str(path.resolve().relative_to(root.resolve()))
    except ValueError:
        return str(path)


def pypi_json_url(name: str, version: str) -> str:
    return PYPI_JSON_TMPL.format(
        name=urllib.parse.quote(name, safe=""),
        version=urllib.parse.quote(version, safe=""),
    )


def pypi_project_url(name: str) -> str:
    return PYPI_PROJECT_TMPL.format(name=urllib.parse.quote(name, safe=""))


def is_valid_pin_identity(name: str, version: str) -> bool:
    """Reject multi-line / hostile names and non-exact versions before pins or URLs."""
    if not name or not version:
        return False
    if "\n" in name or "\r" in name or "\n" in version or "\r" in version:
        return False
    if any(ch.isspace() for ch in name) or any(ch.isspace() for ch in version):
        return False
    if "*" in version or version.endswith(".*") or "," in version:
        return False
    if not PEP508_NAME_RE.match(name):
        return False
    if not PEP440_EXACT_VERSION_RE.match(version):
        return False
    return True


def ensure_inside_root(root: Path, path: Path) -> Optional[str]:
    """Return an error if path resolves outside root. Refuses external symlinks."""
    root_res = root.resolve()
    try:
        resolved = path.resolve()
        resolved.relative_to(root_res)
    except (ValueError, OSError):
        return f"path escapes project root: {path}"
    if path.is_symlink():
        try:
            path.resolve().relative_to(root_res)
        except (ValueError, OSError):
            return f"symlink target escapes project root: {path}"
    return None


def read_manifest_bytes(path: Path, root: Path) -> Tuple[Optional[str], Optional[str]]:
    """Read a manifest under size and containment checks. Fail closed on violation."""
    err = ensure_inside_root(root, path)
    if err:
        return None, err
    try:
        size = path.stat().st_size
    except OSError as exc:
        return None, f"cannot stat {path}: {exc}"
    if size > MAX_MANIFEST_BYTES:
        return None, (
            f"manifest exceeds {MAX_MANIFEST_BYTES} byte cap: {_rel(root, path)} ({size} bytes)"
        )
    try:
        return path.read_text(encoding="utf-8", errors="replace"), None
    except OSError as exc:
        return None, f"cannot read {path}: {exc}"


def load_toml_text(text: str, rel: str) -> Tuple[Optional[Dict[str, Any]], Optional[str]]:
    if tomllib is None:
        return None, f"tomllib unavailable; cannot parse {rel}"
    try:
        data = tomllib.loads(text)
    except tomllib.TOMLDecodeError as exc:
        return None, f"malformed TOML in {rel}: {exc}"
    if not isinstance(data, dict):
        return None, f"TOML root is not a table in {rel}"
    return data, None


def is_pypi_registry_url(url: str) -> bool:
    if not url or not isinstance(url, str):
        return False
    try:
        parsed = urllib.parse.urlparse(url)
    except Exception:
        return False
    host = (parsed.hostname or "").lower()
    if host in PYPI_REGISTRY_HOSTS:
        return True
    # Common simple-index paths on pypi.org
    if host.endswith(".pypi.org"):
        return True
    return False


def poetry_source_is_pypi(source: Any) -> bool:
    if source is None:
        return True
    if isinstance(source, str):
        return source.lower() in ("pypi", "")
    if not isinstance(source, dict):
        return False
    stype = str(source.get("type") or "").lower()
    if stype in ("", "pypi"):
        return True
    if stype in ("git", "directory", "file", "url", "legacy", "path"):
        return False
    url = str(source.get("url") or "")
    if stype == "legacy" or url:
        return is_pypi_registry_url(url)
    return False


def uv_source_is_pypi(source: Any) -> bool:
    if source is None:
        return True
    if not isinstance(source, dict):
        return False
    if any(k in source for k in ("editable", "git", "path", "url", "workspace", "virtual")):
        return False
    if "registry" in source:
        reg = str(source.get("registry") or "")
        try:
            parsed = urllib.parse.urlsplit(reg)
            return parsed.scheme == "https" and (parsed.hostname or "").lower() in (
                "pypi.org",
                "files.pythonhosted.org",
            )
        except ValueError:
            return False
    return False


def _pyproject_tooling_only(path: Path) -> bool:
    text = path.read_text(encoding="utf-8", errors="replace")
    # Data-only TOML scan without executing the file.
    has_deps = bool(
        re.search(
            r"(?m)^\s*(dependencies|optional-dependencies|dev-dependencies)\s*=",
            text,
        )
    )
    has_poetry = any(
        section in text
        for section in ("[tool.poetry.dependencies]", "[tool.poetry.dev-dependencies]", "[tool.poetry.group")
    )
    has_project = "[project]" in text and "dependencies" in text
    has_groups = "[dependency-groups]" in text
    return not (has_deps or has_poetry or has_project or has_groups)


# ---------------------------------------------------------------------------
# Python inventory (data-only)
# ---------------------------------------------------------------------------


def collect_python_inventory(root: Path, dep_set: DependencySet) -> None:
    directory = (root / dep_set.directory).resolve() if dep_set.directory != "." else root.resolve()
    lock_order = ("poetry.lock", "uv.lock", "Pipfile.lock")
    for lock_name in lock_order:
        lock_path = directory / lock_name
        if lock_path.is_file() or lock_path.is_symlink():
            err = ensure_inside_root(root, lock_path)
            if err:
                dep_set.pins = []
                dep_set.coverage = "incomplete"
                dep_set.coverage_reason = err
                return
            text, read_err = read_manifest_bytes(lock_path, root)
            if read_err or text is None:
                dep_set.pins = []
                dep_set.coverage = "incomplete"
                dep_set.coverage_reason = read_err or "unreadable lock"
                return
            project_name = None
            project_issue = ""
            if lock_name == "uv.lock":
                pyproject = directory / "pyproject.toml"
                if pyproject.is_file() or pyproject.is_symlink():
                    project_text, project_issue = read_manifest_bytes(pyproject, root)
                    if project_text is not None:
                        project_data, project_issue = load_toml_text(
                            project_text, _rel(root, pyproject)
                        )
                        if project_data is not None:
                            project = project_data.get("project") or {}
                            if isinstance(project, dict) and isinstance(project.get("name"), str):
                                project_name = project["name"]
            pins, incomplete, reason = parse_python_lock(
                text, _rel(root, lock_path), lock_name, project_name
            )
            if project_issue:
                incomplete = True
                reason = (reason + " | " if reason else "") + project_issue
            # Drop any pin that fails identity validation (never send to OSV/PyPI).
            safe_pins: List[PackagePin] = []
            for pin in pins:
                if is_valid_pin_identity(pin.name, pin.version):
                    safe_pins.append(pin)
                else:
                    incomplete = True
                    reason = (reason + " | " if reason else "") + (
                        f"rejected unsafe pin identity in {_rel(root, lock_path)}"
                    )
            dep_set.pins = safe_pins
            if incomplete:
                dep_set.coverage = "incomplete"
                dep_set.coverage_reason = reason
            else:
                dep_set.coverage = "complete"
                dep_set.coverage_reason = f"resolved from {lock_name}"
            return

    req_files = sorted(
        [directory / m.name for m in (directory.iterdir() if directory.is_dir() else []) if REQUIREMENTS_RE.match(m.name)],
        key=lambda p: p.name,
    )
    # Also honour manifests listed on the dependency set (nested paths).
    for rel in dep_set.manifests:
        p = root / rel
        if REQUIREMENTS_RE.match(p.name) and p.is_file() and p not in req_files:
            req_files.append(p)

    if req_files:
        pins: List[PackagePin] = []
        incomplete = False
        reasons: List[str] = []
        for req in req_files:
            part, part_incomplete, part_reason = parse_requirements_file(root, req)
            pins.extend(part)
            if part_incomplete:
                incomplete = True
                reasons.append(part_reason)
        dep_set.pins = _dedupe_pins(pins)
        if not dep_set.pins:
            dep_set.coverage = "incomplete"
            dep_set.coverage_reason = (
                " | ".join(reasons) if reasons else "requirements file contains no exact pins"
            )
        elif incomplete:
            dep_set.coverage = "incomplete"
            dep_set.coverage_reason = " | ".join(reasons)
        else:
            dep_set.coverage = "complete"
            dep_set.coverage_reason = "exact pins from requirements (declared packages only)"
        return

    pyproject = directory / "pyproject.toml"
    if pyproject.is_file() or pyproject.is_symlink():
        err = ensure_inside_root(root, pyproject)
        if err:
            dep_set.pins = []
            dep_set.coverage = "incomplete"
            dep_set.coverage_reason = err
            return
        text, read_err = read_manifest_bytes(pyproject, root)
        if read_err or text is None:
            dep_set.pins = []
            dep_set.coverage = "incomplete"
            dep_set.coverage_reason = read_err or "unreadable pyproject.toml"
            return
        pins, incomplete, reason = parse_pyproject_static(text, _rel(root, pyproject))
        safe_pins = []
        for pin in pins:
            if is_valid_pin_identity(pin.name, pin.version):
                safe_pins.append(pin)
            else:
                incomplete = True
                reason = (reason + " | " if reason else "") + "rejected unsafe pin identity"
        dep_set.pins = safe_pins
        dep_set.coverage = "incomplete" if incomplete or not safe_pins else "complete"
        dep_set.coverage_reason = reason
        return

    pipfile = directory / "Pipfile"
    if pipfile.is_file():
        dep_set.coverage = "incomplete"
        dep_set.coverage_reason = "Pipfile without Pipfile.lock cannot establish resolved versions"
        return

    dep_set.coverage = "incomplete"
    dep_set.coverage_reason = "no supported Python lock or pinned requirements found"


def _dedupe_pins(pins: Sequence[PackagePin]) -> List[PackagePin]:
    seen: Set[Tuple[str, str, str]] = set()
    out: List[PackagePin] = []
    for p in pins:
        key = (p.name.lower(), p.version, p.manifest)
        if key in seen:
            continue
        seen.add(key)
        out.append(p)
    return out


def parse_requirements_file(
    root: Path, path: Path, seen: Optional[Set[Path]] = None
) -> Tuple[List[PackagePin], bool, str]:
    if seen is None:
        seen = set()
    contain_err = ensure_inside_root(root, path)
    if contain_err:
        return [], True, contain_err
    path = path.resolve()
    if path in seen:
        return [], True, f"circular requirements include at {path}"
    seen.add(path)

    text, read_err = read_manifest_bytes(path, root)
    if read_err or text is None:
        return [], True, read_err or f"unreadable requirements: {path}"

    pins: List[PackagePin] = []
    incomplete = False
    reasons: List[str] = []
    rel = _rel(root, path)
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        include = REQ_INCLUDE_RE.match(line)
        if include:
            target = (path.parent / include.group(1)).resolve()
            try:
                target.relative_to(root.resolve())
            except ValueError:
                incomplete = True
                reasons.append(f"include outside project root: {include.group(1)}")
                continue
            if not target.is_file():
                incomplete = True
                reasons.append(f"missing include: {include.group(1)}")
                continue
            nested, nest_inc, nest_reason = parse_requirements_file(root, target, seen)
            pins.extend(nested)
            if nest_inc:
                incomplete = True
                reasons.append(nest_reason)
            continue
        if line.startswith("-"):
            # Other pip options (index-url, editable, etc.).
            if (
                PRIVATE_OR_INDEX_OPT_RE.search(line)
                or "git+" in line
                or line.startswith("-e ")
                or line.startswith("--editable")
            ):
                incomplete = True
                reasons.append(f"unsupported or private requirement line in {rel}")
            continue
        marker = None
        marker_m = ENV_MARKER_RE.search(line)
        if marker_m:
            marker = marker_m.group(1).strip()
            line = line[: marker_m.start()].strip()
        if marker and not evaluate_marker(marker):
            continue
        if re.match(r"(?:https?://|file://|(?:git|hg|svn|bzr)\+)", line) or re.match(
            r"[A-Za-z0-9][A-Za-z0-9._-]*(?:\[[^]]+\])?\s*@\s*\S+", line
        ):
            incomplete = True
            reasons.append(f"VCS or URL dependency in {rel}")
            continue
        pin_m = EXACT_PIN_RE.match(line)
        if not pin_m:
            incomplete = True
            reasons.append(f"unpinned or non-exact requirement in {rel}: {line.split()[0]}")
            continue
        name, version = pin_m.group(1), pin_m.group(2).strip()
        extras: Tuple[str, ...] = ()
        if "[" in name and name.endswith("]"):
            base, rest = name.split("[", 1)
            name = base
            extras = tuple(x.strip() for x in rest[:-1].split(",") if x.strip())
        if not is_valid_pin_identity(name, version):
            incomplete = True
            reasons.append(f"non-exact or unsafe pin in {rel}: {name}=={version}")
            continue
        pins.append(
            PackagePin(
                name=name,
                version=version,
                ecosystem="PyPI",
                manifest=rel,
                extras=extras,
                source="requirements",
            )
        )
    reason = " | ".join(reasons) if reasons else ""
    return pins, incomplete, reason


def evaluate_marker(marker: str) -> bool:
    """Evaluate an environment marker. Prefer packaging==25.0 when available."""
    packaging = _load_packaging()
    if packaging is None:
        # Conservative: keep the pin when markers cannot be evaluated.
        return True
    try:
        return bool(packaging.markers.Marker(marker).evaluate())
    except Exception:
        return True


def _load_packaging() -> Any:
    try:
        import packaging  # type: ignore
        import packaging.markers  # type: ignore
        import packaging.version  # type: ignore

        ver = getattr(packaging, "__version__", "")
        if ver != REQUIRED_PACKAGING:
            # Record mismatch elsewhere. Still usable for markers in local runs,
            # but trusted CI must pin 25.0.
            pass
        return packaging
    except Exception:
        return None


def parse_python_lock(
    text: str, rel: str, lock_name: str, project_name: Optional[str] = None
) -> Tuple[List[PackagePin], bool, str]:
    if lock_name == "Pipfile.lock":
        return _parse_pipfile_lock(text, rel)
    if lock_name == "poetry.lock":
        return _parse_poetry_lock(text, rel)
    if lock_name == "uv.lock":
        return _parse_uv_lock(text, rel, project_name)
    return [], True, f"unsupported lock file: {rel}"


def _parse_pipfile_lock(text: str, rel: str) -> Tuple[List[PackagePin], bool, str]:
    try:
        data = json.loads(text)
    except json.JSONDecodeError:
        return [], True, f"malformed Pipfile.lock: {rel}"
    if not isinstance(data, dict):
        return [], True, f"Pipfile.lock root must be an object: {rel}"
    meta = data.get("_meta")
    if meta is not None and not isinstance(meta, dict):
        return [], True, f"invalid _meta in Pipfile.lock: {rel}"
    # pipfile-spec is optional historically; when present require an integer schema we know.
    if isinstance(meta, dict) and "pipfile-spec" in meta:
        spec = meta.get("pipfile-spec")
        if not isinstance(spec, int) or spec < 0:
            return [], True, f"unsupported pipfile-spec in {rel}"
    pins: List[PackagePin] = []
    incomplete = False
    reasons: List[str] = []
    for section in ("default", "develop"):
        packages = data.get(section)
        if packages is None:
            continue
        if not isinstance(packages, dict):
            return [], True, f"Pipfile.lock section {section!r} is not an object: {rel}"
        for pkg, meta_pkg in packages.items():
            if not isinstance(meta_pkg, dict):
                incomplete = True
                reasons.append(f"non-object entry for {pkg} in {rel}")
                continue
            # VCS / path / editable entries lack a plain version pin.
            if any(k in meta_pkg for k in ("git", "path", "file", "editable", "ref", "svn", "hg")):
                incomplete = True
                reasons.append(f"non-PyPI source for {pkg} in {rel}")
                continue
            version = str(meta_pkg.get("version", "")).lstrip("=")
            if not version:
                incomplete = True
                reasons.append(f"unresolved entry without version for {pkg} in {rel}")
                continue
            idx = meta_pkg.get("index")
            if idx not in (None, "pypi", "PyPI"):
                incomplete = True
                reasons.append(f"private-index dependency {pkg} in {rel}")
                continue
            if not is_valid_pin_identity(str(pkg), version):
                incomplete = True
                reasons.append(f"unsafe pin identity for {pkg} in {rel}")
                continue
            pins.append(
                PackagePin(
                    name=str(pkg),
                    version=version,
                    ecosystem="PyPI",
                    manifest=rel,
                    source="Pipfile.lock",
                )
            )
    if not pins and not isinstance(data.get("default"), dict):
        return [], True, f"empty or unsupported Pipfile.lock: {rel}"
    reason = " | ".join(reasons)
    return pins, incomplete, reason


def _parse_poetry_lock(text: str, rel: str) -> Tuple[List[PackagePin], bool, str]:
    data, err = load_toml_text(text, rel)
    if err or data is None:
        return [], True, err or f"unreadable poetry.lock: {rel}"
    meta = data.get("metadata") or {}
    if not isinstance(meta, dict):
        return [], True, f"invalid metadata in poetry.lock: {rel}"
    meta_ver = meta.get("lock-version")
    if meta_ver is not None and str(meta_ver).split(".")[0] not in ("1", "2"):
        return [], True, f"unsupported poetry.lock schema version {meta_ver} in {rel}"

    packages = data.get("package") or []
    if not isinstance(packages, list):
        return [], True, f"poetry.lock package table is not a list: {rel}"

    pins: List[PackagePin] = []
    incomplete = False
    reasons: List[str] = []
    for pkg in packages:
        if not isinstance(pkg, dict):
            incomplete = True
            reasons.append(f"non-table package entry in {rel}")
            continue
        name = pkg.get("name")
        version = pkg.get("version")
        if not name or not version:
            incomplete = True
            reasons.append(f"package missing name/version in {rel}")
            continue
        source = pkg.get("source")
        if not poetry_source_is_pypi(source):
            incomplete = True
            reasons.append(f"non-PyPI source for {name} in poetry.lock: {rel}")
            continue
        if not is_valid_pin_identity(str(name), str(version)):
            incomplete = True
            reasons.append(f"unsafe pin identity for {name} in {rel}")
            continue
        pins.append(
            PackagePin(
                name=str(name),
                version=str(version),
                ecosystem="PyPI",
                manifest=rel,
                source="poetry.lock",
            )
        )
    if not pins and not incomplete:
        return [], True, f"no packages parsed from poetry.lock: {rel}"
    return pins, incomplete, " | ".join(reasons)


def _parse_uv_lock(
    text: str, rel: str, project_name: Optional[str] = None
) -> Tuple[List[PackagePin], bool, str]:
    data, err = load_toml_text(text, rel)
    if err or data is None:
        return [], True, err or f"unreadable uv.lock: {rel}"
    ver = data.get("version")
    if ver is not None:
        if type(ver) is not int or ver < 1 or ver > 1:
            return [], True, f"unsupported uv.lock schema version {ver!r} in {rel}"

    packages = data.get("package") or []
    if not isinstance(packages, list):
        return [], True, f"uv.lock package table is not a list: {rel}"

    pins: List[PackagePin] = []
    incomplete = False
    reasons: List[str] = []
    for pkg in packages:
        if not isinstance(pkg, dict):
            incomplete = True
            reasons.append(f"non-table package entry in {rel}")
            continue
        name = pkg.get("name")
        version = pkg.get("version")
        source = pkg.get("source")
        if not name:
            incomplete = True
            reasons.append(f"package missing name in {rel}")
            continue
        # Only the declared project itself may have an editable or virtual root.
        if (
            isinstance(source, dict)
            and len(source) == 1
            and (source.get("editable") == "." or source.get("virtual") == ".")
            and isinstance(name, str)
            and isinstance(project_name, str)
            and PEP508_NAME_RE.fullmatch(name)
            and PEP508_NAME_RE.fullmatch(project_name)
            and re.sub(r"[-_.]+", "-", name).lower()
            == re.sub(r"[-_.]+", "-", project_name).lower()
        ):
            continue
        if not uv_source_is_pypi(source):
            incomplete = True
            reasons.append(f"non-PyPI source for {name} in uv.lock: {rel}")
            continue
        if not version:
            incomplete = True
            reasons.append(f"unresolved entry without version for {name} in {rel}")
            continue
        if not is_valid_pin_identity(str(name), str(version)):
            incomplete = True
            reasons.append(f"unsafe pin identity for {name} in {rel}")
            continue
        pins.append(
            PackagePin(
                name=str(name),
                version=str(version),
                ecosystem="PyPI",
                manifest=rel,
                source="uv.lock",
            )
        )
    if not pins and not incomplete:
        return [], True, f"no packages parsed from uv.lock: {rel}"
    return pins, incomplete, " | ".join(reasons)


def parse_pyproject_static(text: str, rel: str) -> Tuple[List[PackagePin], bool, str]:
    data, err = load_toml_text(text, rel)
    if err or data is None:
        return [], True, err or f"unreadable pyproject.toml: {rel}"
    project = data.get("project") or {}
    if isinstance(project, dict):
        dynamic = project.get("dynamic") or []
        if isinstance(dynamic, list) and "dependencies" in dynamic:
            return [], True, f"dynamic dependencies in {rel} without a lockfile"

    candidates: List[str] = []
    poetry_issues: List[str] = []
    declaration_issues: List[str] = []
    if isinstance(project, dict):
        deps = project.get("dependencies") or []
        if isinstance(deps, list):
            candidates.extend(str(x) for x in deps)
        opt = project.get("optional-dependencies") or {}
        if isinstance(opt, dict):
            for group in opt.values():
                if isinstance(group, list):
                    candidates.extend(str(x) for x in group)

    groups = data.get("dependency-groups", {})
    if not isinstance(groups, dict):
        declaration_issues.append(f"invalid dependency-groups table in {rel}")
    else:
        for group_name, group in groups.items():
            if not isinstance(group, list):
                declaration_issues.append(f"invalid dependency group {group_name} in {rel}")
                continue
            for entry in group:
                if isinstance(entry, str):
                    candidates.append(entry)
                else:
                    declaration_issues.append(f"unresolved dependency group entry in {group_name}: {rel}")

    tool = data.get("tool") or {}
    if isinstance(tool, dict):
        uv = tool.get("uv", {})
        if not isinstance(uv, dict):
            declaration_issues.append(f"invalid tool.uv table in {rel}")
        elif "dev-dependencies" in uv:
            dev = uv["dev-dependencies"]
            if isinstance(dev, list):
                for entry in dev:
                    if isinstance(entry, str):
                        candidates.append(entry)
                    else:
                        declaration_issues.append(f"invalid tool.uv dev dependency in {rel}")
            else:
                declaration_issues.append(f"invalid tool.uv dev-dependencies in {rel}")
        poetry = tool.get("poetry") or {}
        if isinstance(poetry, dict):
            def add_poetry_dependencies(table: Any, label: str) -> None:
                if not isinstance(table, dict):
                    poetry_issues.append(f"invalid {label} table in {rel}")
                    return
                for name, spec in table.items():
                    if name == "python":
                        continue
                    if isinstance(spec, dict):
                        if any(key in spec for key in ("git", "path", "url", "source")):
                            poetry_issues.append(f"non-PyPI source for {name} in {label}: {rel}")
                            continue
                        spec = spec.get("version")
                    if not isinstance(spec, str):
                        poetry_issues.append(f"unresolved requirement for {name} in {label}: {rel}")
                        continue
                    version = spec[2:] if spec.startswith("==") else spec
                    if not is_valid_pin_identity(str(name), version):
                        poetry_issues.append(f"non-exact requirement for {name} in {label}: {rel}")
                        continue
                    candidates.append(f"{name}=={version}")

            if "dependencies" in poetry:
                add_poetry_dependencies(poetry["dependencies"], "tool.poetry.dependencies")
            if "dev-dependencies" in poetry:
                add_poetry_dependencies(poetry["dev-dependencies"], "tool.poetry.dev-dependencies")
            if "group" in poetry:
                groups = poetry["group"]
                if not isinstance(groups, dict):
                    poetry_issues.append(f"invalid tool.poetry.group table in {rel}")
                else:
                    for group_name, group in groups.items():
                        label = f"tool.poetry.group.{group_name}.dependencies"
                        if not isinstance(group, dict) or "dependencies" not in group:
                            poetry_issues.append(f"invalid {label} table in {rel}")
                            continue
                        add_poetry_dependencies(group["dependencies"], label)

    pins: List[PackagePin] = []
    incomplete = bool(poetry_issues or declaration_issues)
    reasons: List[str] = poetry_issues + declaration_issues
    for raw in candidates:
        line = raw.strip()
        pin_m = EXACT_PIN_RE.match(line)
        if not pin_m:
            # Ranges, markers-only, or bare names → incomplete. Never audit them.
            incomplete = True
            reasons.append(f"unpinned or non-exact requirement in {rel}: {line.split()[0] if line else '?'}")
            continue
        name, version = pin_m.group(1), pin_m.group(2).strip()
        if not is_valid_pin_identity(name, version):
            incomplete = True
            reasons.append(f"non-exact or unsafe pin in {rel}: {name}=={version}")
            continue
        pins.append(
            PackagePin(
                name=name,
                version=version,
                ecosystem="PyPI",
                manifest=rel,
                source="pyproject.toml",
            )
        )
    if pins and not incomplete:
        return pins, False, "exact pins from pyproject.toml (declared packages only)"
    if pins and incomplete:
        return pins, True, " | ".join(reasons)
    if reasons:
        return [], True, " | ".join(reasons)
    return [], True, f"pyproject.toml has no exact pins and no lockfile: {rel}"


# ---------------------------------------------------------------------------
# Severity normalisation
# ---------------------------------------------------------------------------


def map_npm_severity(raw: str) -> Tuple[str, str]:
    key = (raw or "").lower()
    if key in NPM_SEVERITY_MAP:
        return NPM_SEVERITY_MAP[key], f"npm:{key}"
    return "Unknown", f"unrecognised npm severity:{raw!r}"


def map_osv_severity(record: Dict[str, Any]) -> Tuple[str, str]:
    labels: List[Tuple[str, str]] = []
    scores: List[Tuple[float, str]] = []

    db = record.get("database_specific") or {}
    if isinstance(db, dict):
        sev = db.get("severity")
        if isinstance(sev, str):
            mapped = OSV_LABEL_MAP.get(sev.upper())
            if mapped:
                labels.append((mapped, f"database_specific.severity:{sev}"))
            else:
                labels.append(("Unknown", f"unrecognised OSV label:{sev}"))

    for item in record.get("severity") or []:
        if not isinstance(item, dict):
            continue
        if item.get("type") == "label" or "severity" in item and "score" not in item:
            raw = str(item.get("severity") or item.get("score") or "")
            mapped = OSV_LABEL_MAP.get(raw.upper())
            if mapped:
                labels.append((mapped, f"severity.label:{raw}"))
        score = item.get("score")
        if isinstance(score, (int, float)):
            scores.append((float(score), f"numeric_score:{score}"))
        vector = item.get("vector") or item.get("vector_string")
        if isinstance(vector, str) and vector:
            parsed = parse_cvss_vector(vector)
            if parsed is not None:
                scores.append((parsed, f"cvss_vector:{vector}"))
            else:
                labels.append(("Unknown", f"unparseable CVSS vector:{vector}"))

    # Prefer highest recognised label or score.
    best_label = None
    best_rank = 0
    reasons: List[str] = []
    for sev, reason in labels:
        reasons.append(reason)
        rank = SEVERITY_RANK.get(sev, 0)
        if rank > best_rank and sev != "Unknown":
            best_rank = rank
            best_label = sev
        elif best_label is None and sev == "Unknown":
            best_label = "Unknown"

    best_score_sev = None
    best_score_val = -1.0
    for score, reason in scores:
        reasons.append(reason)
        mapped = score_to_severity(score)
        if mapped == "Unknown":
            continue
        if score > best_score_val:
            best_score_val = score
            best_score_sev = mapped

    if best_label and best_score_sev:
        if SEVERITY_RANK[best_label] >= SEVERITY_RANK[best_score_sev]:
            return best_label, " | ".join(reasons)
        return best_score_sev, " | ".join(reasons) + " (score wins over label)"
    if best_label and best_label != "Unknown":
        return best_label, " | ".join(reasons) if reasons else "label"
    if best_score_sev:
        return best_score_sev, " | ".join(reasons)
    if not reasons:
        return "Unknown", "no severity evidence"
    return "Unknown", " | ".join(reasons)


def score_to_severity(score: float) -> str:
    if score >= 9.0:
        return "Critical"
    if score >= 7.0:
        return "High"
    if score >= 4.0:
        return "Medium"
    if score > 0.0:
        return "Low"
    return "Unknown"


def parse_cvss_vector(vector: str) -> Optional[float]:
    if not CVSS_APPROVED:
        # AgDR-0176: until cvss LGPLv3+ is approved, vector-only stays Unknown.
        return None
    try:
        import cvss  # type: ignore

        if vector.startswith("CVSS:4.0/"):
            return float(cvss.CVSS4(vector).scores()[0])
        if vector.startswith("CVSS:3.1/") or vector.startswith("CVSS:3.0/"):
            return float(cvss.CVSS3(vector).scores()[0])
        if vector.startswith("CVSS:2.0/") or vector.startswith("("):
            return float(cvss.CVSS2(vector).scores()[0])
    except Exception:
        return None
    return None


# ---------------------------------------------------------------------------
# Licence classification
# ---------------------------------------------------------------------------


def classify_licence(raw: Optional[str]) -> Tuple[str, str]:
    """Return (disposition, normalised_or_raw)."""
    if raw is None or str(raw).strip() == "" or str(raw).strip().upper() in {"UNKNOWN", "NONE"}:
        return "pending_review", "Unknown"
    text = str(raw).strip()
    # Compound expressions need manual review in this first pass.
    if any(op in text for op in (" AND ", " OR ", " WITH ", " and ", " or ", " with ")):
        return "pending_review", text
    if text in BANNED_LICENCES:
        return "banned", text
    if text in ALLOWED_LICENCES:
        return "allowed", text
    if text in RESTRICTED_LICENCES:
        return "restricted", text
    # Deprecated SPDX identifiers map to restricted review, not auto-allow.
    deprecated_map = {
        "GPL-2.0": "GPL-2.0-only",
        "GPL-3.0": "GPL-3.0-only",
        "LGPL-2.0": "LGPL-2.0-only",
        "LGPL-2.1": "LGPL-2.1-only",
        "LGPL-3.0": "LGPL-3.0-only",
        "AGPL-3.0": "AGPL-3.0-only",
    }
    if text in deprecated_map:
        return "restricted", deprecated_map[text]
    # Do not invent SPDX from classifiers via substring matching alone.
    return "pending_review", text


def extract_licence_from_pypi_meta(info: Dict[str, Any]) -> Tuple[str, str]:
    """Prefer License-Expression, then License, then License :: classifiers."""
    meta = info.get("info") if "info" in info else info
    if not isinstance(meta, dict):
        return "Unknown", "missing"
    expr = meta.get("license_expression") or meta.get("License-Expression")
    if expr:
        return str(expr), "license_expression"
    lic = meta.get("license") or meta.get("License")
    if lic and str(lic).strip():
        return str(lic).strip(), "license"
    for classifier in meta.get("classifiers") or []:
        if isinstance(classifier, str) and classifier.startswith("License ::"):
            # Keep the classifier text. Do not invent an SPDX id.
            return classifier, "classifier"
    return "Unknown", "missing"


# ---------------------------------------------------------------------------
# HTTP / scanner adapters (fixture-injectable for tests)
# ---------------------------------------------------------------------------


class HttpClient:
    def __init__(self, fixture_dir: Optional[Path] = None, deadline: Optional[Deadline] = None) -> None:
        self.fixture_dir = fixture_dir
        self.deadline = deadline or Deadline()

    def post_json(self, url: str, payload: Dict[str, Any]) -> Dict[str, Any]:
        if self.fixture_dir:
            return self._fixture_response("POST", url, payload)
        return self._live_request("POST", url, payload)

    def get_json(self, url: str) -> Dict[str, Any]:
        if self.fixture_dir:
            return self._fixture_response("GET", url, None)
        return self._live_request("GET", url, None)

    def _fixture_key(self, method: str, url: str, payload: Optional[Dict[str, Any]]) -> str:
        if "querybatch" in url:
            return "osv_querybatch.json"
        if "/vulns/" in url:
            vuln_id = url.rstrip("/").split("/")[-1]
            safe = re.sub(r"[^A-Za-z0-9._-]", "_", vuln_id)
            return f"osv_vuln_{safe}.json"
        if "pypi.org/pypi/" in url:
            parts = url.split("/pypi/")[-1].strip("/").split("/")
            if len(parts) >= 2 and parts[-1] == "json":
                # /pypi/{name}/{version}/json
                if len(parts) == 3:
                    return f"pypi_{parts[0]}_{parts[1]}.json"
                return f"pypi_{parts[0]}.json"
        return "http_default.json"

    def _fixture_response(
        self, method: str, url: str, payload: Optional[Dict[str, Any]]
    ) -> Dict[str, Any]:
        assert self.fixture_dir is not None
        name = self._fixture_key(method, url, payload)
        path = self.fixture_dir / name
        if not path.is_file() and name.endswith(".json"):
            alt = self.fixture_dir / (name[:-5] + ".fixture")
            if alt.is_file():
                path = alt
        if not path.is_file():
            # Allow a catch-all empty querybatch.
            if "querybatch" in url:
                queries = (payload or {}).get("queries") or []
                return {"results": [{"vulns": []} for _ in queries]}
            raise FileNotFoundError(f"missing HTTP fixture: {path}")
        return json.loads(path.read_text(encoding="utf-8"))

    def _live_request(
        self, method: str, url: str, payload: Optional[Dict[str, Any]]
    ) -> Dict[str, Any]:
        if self.deadline.expired():
            raise TimeoutError("overall audit deadline expired")
        body = None if payload is None else json.dumps(payload).encode("utf-8")
        headers = {"Content-Type": "application/json", "Accept": "application/json"}
        last_err: Optional[Exception] = None
        for attempt in range(HTTP_RETRIES + 1):
            if self.deadline.expired():
                raise TimeoutError("overall audit deadline expired")
            timeout = min(HTTP_TIMEOUT_SEC, self.deadline.remaining())
            req = urllib.request.Request(url, data=body, headers=headers, method=method)
            try:
                with urllib.request.urlopen(req, timeout=timeout) as resp:
                    raw = resp.read().decode("utf-8")
                    return json.loads(raw)
            except urllib.error.HTTPError as exc:
                last_err = exc
                if exc.code in (429, 500, 502, 503, 504) and attempt < HTTP_RETRIES:
                    time.sleep(HTTP_RETRY_DELAYS[min(attempt, len(HTTP_RETRY_DELAYS) - 1)])
                    continue
                raise
            except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
                last_err = exc
                if attempt < HTTP_RETRIES:
                    time.sleep(HTTP_RETRY_DELAYS[min(attempt, len(HTTP_RETRY_DELAYS) - 1)])
                    continue
                raise
        assert last_err is not None
        raise last_err


def _pip_audit_module_status(trusted_python: str, deadline: Deadline) -> Optional[str]:
    """Return None when pip_audit imports; otherwise an error string.

    Distinguishes missing module (OSV fallback eligible) from other import failures.
    """
    try:
        proc = subprocess.run(
            [trusted_python, "-I", "-c", "import pip_audit"],
            capture_output=True,
            text=True,
            timeout=min(60, max(1, int(deadline.remaining()))),
            env=_trusted_env(),
            check=False,
        )
    except FileNotFoundError:
        return "pip-audit not found"
    except subprocess.TimeoutExpired:
        return "pip-audit import check timed out"
    if proc.returncode == 0:
        return None
    err = (proc.stderr or proc.stdout or "").strip()
    if "No module named" in err or "ModuleNotFoundError" in err:
        return "pip-audit module not found"
    return f"pip-audit import failed: {err or f'exit {proc.returncode}'}"


def run_pip_audit(
    pins: Sequence[PackagePin],
    trusted_python: str,
    deadline: Deadline,
    pip_audit_cmd: Optional[Sequence[str]] = None,
) -> Tuple[List[Dict[str, Any]], Optional[str]]:
    """Run trusted pip-audit on synthesized exact pins. Returns (vulns, error).

    Fail closed: only a parsed JSON object with a ``dependencies`` key is a
    successful scan. Exit code alone does not distinguish vulns from tool failure.
    """
    if not pins:
        return [], None

    if not pip_audit_cmd:
        mod_err = _pip_audit_module_status(trusted_python, deadline)
        if mod_err:
            return [], mod_err

    with tempfile.TemporaryDirectory(prefix="dep-audit-") as tmp:
        req_path = Path(tmp) / "pins.txt"
        pin_lines: List[str] = []
        for p in pins:
            if not is_valid_pin_identity(p.name, p.version):
                return [], f"refusing unsafe pin identity: {p.name!r}=={p.version!r}"
            pin_lines.append(f"{p.name}=={p.version}")
        req_path.write_text("\n".join(pin_lines) + "\n", encoding="utf-8")
        if pip_audit_cmd:
            cmd = list(pip_audit_cmd) + ["-r", str(req_path)]
        else:
            cmd = [
                trusted_python,
                "-I",
                "-m",
                "pip_audit",
                "-r",
                str(req_path),
                "--no-deps",
                "--disable-pip",
                "-s",
                "osv",
                "-f",
                "json",
                "--timeout",
                "30",
            ]
        try:
            proc = subprocess.run(
                cmd,
                cwd=tmp,
                capture_output=True,
                text=True,
                timeout=min(SUBPROCESS_TIMEOUT_SEC, max(1, int(deadline.remaining()))),
                env=_trusted_env(),
                check=False,
            )
        except FileNotFoundError:
            return [], "pip-audit not found"
        except subprocess.TimeoutExpired:
            return [], "pip-audit timed out"

        raw = (proc.stdout or "").strip()
        if not raw:
            err = (proc.stderr or "").strip() or f"exit {proc.returncode}"
            # Empty stdout with non-zero: tool failed (including ModuleNotFound via -m).
            if proc.returncode != 0:
                if "No module named" in err or "ModuleNotFoundError" in err:
                    return [], "pip-audit module not found"
                return [], f"pip-audit failed: {err}"
            return [], "pip-audit returned empty stdout"

        try:
            data = json.loads(raw)
        except json.JSONDecodeError:
            return [], "pip-audit returned malformed JSON"

        # Only a dict with dependencies is a successful scan result.
        if not isinstance(data, dict) or "dependencies" not in data:
            if proc.returncode != 0:
                err = (proc.stderr or "").strip() or f"exit {proc.returncode}"
                if "No module named" in err or "ModuleNotFoundError" in err:
                    return [], "pip-audit module not found"
                return [], f"pip-audit failed: {err}"
            return [], "unrecognised pip-audit JSON shape (missing dependencies key)"

        vulns: List[Dict[str, Any]] = []
        for dep in data.get("dependencies") or []:
            if not isinstance(dep, dict):
                continue
            # skip_reason means the package was not fully audited.
            if dep.get("skip_reason"):
                return [], f"pip-audit skipped a dependency: {dep.get('name')}: {dep.get('skip_reason')}"
            for v in dep.get("vulns") or []:
                vulns.append(
                    {
                        "name": dep.get("name"),
                        "version": dep.get("version"),
                        "id": v.get("id"),
                        "aliases": v.get("aliases") or [],
                    }
                )
        # Exit codes other than 0 (clean) / 1 (vulns found) are failures even with JSON.
        if proc.returncode not in (0, 1):
            err = (proc.stderr or "").strip() or f"exit {proc.returncode}"
            return [], f"pip-audit failed: {err}"
        return vulns, None


def _trusted_env() -> Dict[str, str]:
    env = {
        "PATH": os.environ.get("PATH", ""),
        "HOME": os.environ.get("HOME", tempfile.gettempdir()),
        "LANG": "C.UTF-8",
    }
    # Never inherit PYTHONPATH or scanner service overrides from the checkout.
    for key in ("PYTHONPATH", "PIP_AUDIT_SERVICE", "PIP_INDEX_URL", "PIP_EXTRA_INDEX_URL"):
        env.pop(key, None)
    return env


def query_osv_batch(
    pins: Sequence[PackagePin], http: HttpClient, deadline: Deadline
) -> Tuple[List[Dict[str, Any]], Optional[str]]:
    results: List[Dict[str, Any]] = []
    for i in range(0, len(pins), OSV_BATCH_SIZE):
        if deadline.expired():
            return results, "overall audit deadline expired during OSV querybatch"
        chunk = pins[i : i + OSV_BATCH_SIZE]
        payload = {
            "queries": [
                {
                    "package": {"name": p.name, "ecosystem": "PyPI"},
                    "version": p.version,
                }
                for p in chunk
            ]
        }
        try:
            data = http.post_json(OSV_QUERYBATCH, payload)
        except Exception as exc:  # noqa: BLE001 — surface as failed check
            return results, f"OSV querybatch failed: {exc}"
        if not isinstance(data, dict):
            return results, "OSV querybatch returned a non-object response"
        batch_results = data.get("results")
        if not isinstance(batch_results, list) or len(batch_results) != len(chunk):
            return results, f"OSV querybatch result count mismatch: expected {len(chunk)} results"
        for pin, item in zip(chunk, batch_results):
            if not isinstance(item, dict):
                return results, "OSV querybatch returned a non-object result"
            vulns = item.get("vulns") or []
            if not isinstance(vulns, list) or any(not isinstance(v, dict) for v in vulns):
                return results, "OSV querybatch returned malformed vulnerabilities"
            for vuln in vulns:
                results.append(
                    {
                        "name": pin.name,
                        "version": pin.version,
                        "id": vuln.get("id"),
                        "aliases": vuln.get("aliases") or [],
                        "manifest": pin.manifest,
                    }
                )
            next_token = item.get("next_page_token")
            seen_tokens: Set[str] = set()
            while next_token:
                if next_token in seen_tokens:
                    return results, "repeated OSV pagination token"
                seen_tokens.add(next_token)
                if deadline.expired():
                    return results, "deadline during OSV pagination"
                page_payload = {
                    "queries": [
                        {
                            "package": {"name": pin.name, "ecosystem": "PyPI"},
                            "version": pin.version,
                            "page_token": next_token,
                        }
                    ]
                }
                try:
                    page = http.post_json(OSV_QUERYBATCH, page_payload)
                except Exception as exc:  # noqa: BLE001
                    return results, f"OSV pagination failed: {exc}"
                if not isinstance(page, dict):
                    return results, "OSV pagination returned a non-object response"
                page_results = page.get("results")
                if not isinstance(page_results, list) or len(page_results) != 1 or not isinstance(page_results[0], dict):
                    return results, "OSV pagination result count or shape mismatch"
                page_item = page_results[0]
                page_vulns = page_item.get("vulns") or []
                if not isinstance(page_vulns, list) or any(not isinstance(v, dict) for v in page_vulns):
                    return results, "OSV pagination returned malformed vulnerabilities"
                for vuln in page_vulns:
                    results.append(
                        {
                            "name": pin.name,
                            "version": pin.version,
                            "id": vuln.get("id"),
                            "aliases": vuln.get("aliases") or [],
                            "manifest": pin.manifest,
                        }
                    )
                next_token = page_item.get("next_page_token")
    return results, None


def enrich_osv_records(
    vuln_hits: Sequence[Dict[str, Any]], http: HttpClient, deadline: Deadline
) -> Tuple[List[Finding], Optional[str]]:
    findings: List[Finding] = []
    enrich_error: Optional[str] = None
    for hit in vuln_hits:
        vuln_id = hit.get("id")
        if not vuln_id:
            continue
        record: Dict[str, Any] = {}
        try:
            if deadline.expired():
                raise TimeoutError("deadline during OSV enrichment")
            record = http.get_json(OSV_VULN.format(id=vuln_id))
            severity, reason = map_osv_severity(record)
        except Exception as exc:  # noqa: BLE001
            enrich_error = f"OSV enrichment failed: {exc}"
            severity, reason = "Unknown", f"failed enrichment: {exc}"
            record = {"id": vuln_id}
        aliases = list(hit.get("aliases") or []) + list(record.get("aliases") or [])
        # Also fetch alias records when present for severity enrichment.
        for alias in list(aliases):
            if not alias or alias == vuln_id:
                continue
            try:
                alias_rec = http.get_json(OSV_VULN.format(id=alias))
                a_sev, a_reason = map_osv_severity(alias_rec)
                if SEVERITY_RANK.get(a_sev, 0) > SEVERITY_RANK.get(severity, 0):
                    severity, reason = a_sev, a_reason + f" (via alias {alias})"
                aliases.extend(alias_rec.get("aliases") or [])
            except Exception:
                continue
        findings.append(
            Finding(
                ecosystem="python",
                package=str(hit.get("name")),
                version=str(hit.get("version")),
                advisory_id=str(vuln_id),
                severity=severity,
                severity_reason=reason,
                manifests=[hit["manifest"]] if hit.get("manifest") else [],
                aliases=sorted(set(aliases)),
                raw=record,
            )
        )
    return dedupe_findings(findings), enrich_error


def dedupe_findings(findings: Sequence[Finding]) -> List[Finding]:
    """Merge alias-connected advisories for the same ecosystem package version."""
    merged: List[Finding] = []
    for f in findings:
        found = None
        f_ids = {f.advisory_id, *f.aliases}
        for existing in merged:
            if (
                existing.ecosystem != f.ecosystem
                or existing.package.lower() != f.package.lower()
                or existing.version != f.version
            ):
                continue
            e_ids = {existing.advisory_id, *existing.aliases}
            if f_ids & e_ids:
                found = existing
                break
        if found is None:
            merged.append(f)
            continue
        if SEVERITY_RANK.get(f.severity, 0) > SEVERITY_RANK.get(found.severity, 0):
            found.severity = f.severity
            found.severity_reason = f.severity_reason
        for path in f.manifests:
            if path not in found.manifests:
                found.manifests.append(path)
        found.aliases = sorted((set(found.aliases) | f_ids) - {found.advisory_id})
    return merged


# ---------------------------------------------------------------------------
# npm runners
# ---------------------------------------------------------------------------


def run_npm_audit(
    directory: Path, deadline: Deadline, npm_cmd: Optional[Sequence[str]] = None
) -> Tuple[List[Finding], Optional[str]]:
    cmd = list(npm_cmd) if npm_cmd else ["npm", "audit", "--json"]
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(directory),
            capture_output=True,
            text=True,
            timeout=min(SUBPROCESS_TIMEOUT_SEC, max(1, int(deadline.remaining()))),
            check=False,
        )
    except FileNotFoundError:
        return [], "npm not found"
    except subprocess.TimeoutExpired:
        return [], "npm audit timed out"
    raw = proc.stdout or ""
    try:
        data = json.loads(raw) if raw.strip() else {}
    except json.JSONDecodeError:
        return [], "npm audit returned malformed JSON"
    if not isinstance(data, dict):
        return [], "npm audit JSON root is not an object"
    # npm error envelope (ENOLOCK, registry outage, etc.) — never treat as clean.
    if "error" in data:
        err = data.get("error")
        if isinstance(err, dict):
            code = err.get("code") or err.get("summary") or "error"
            return [], f"npm audit error: {code}"
        return [], f"npm audit error: {err}"
    if "vulnerabilities" not in data or "metadata" not in data:
        # Unexpected shape. Fail closed rather than reporting clean.
        if proc.returncode not in (0, 1):
            return [], f"npm audit failed: exit {proc.returncode}"
        return [], "npm audit JSON missing vulnerabilities or metadata"
    # npm uses 0 (clean) / 1 (vulns). Other codes with a partial body are failures.
    if proc.returncode not in (0, 1):
        return [], f"npm audit failed: exit {proc.returncode}"
    findings: List[Finding] = []
    vulns = data.get("vulnerabilities") or {}
    if isinstance(vulns, dict):
        for name, meta in vulns.items():
            if not isinstance(meta, dict):
                continue
            sev, reason = map_npm_severity(str(meta.get("severity") or ""))
            via = meta.get("via") or []
            adv_id = name
            if isinstance(via, list) and via:
                first = via[0]
                if isinstance(first, dict) and first.get("source"):
                    adv_id = str(first.get("url") or first.get("source"))
                elif isinstance(first, str):
                    adv_id = first
            findings.append(
                Finding(
                    ecosystem="npm",
                    package=name,
                    version=str(meta.get("range") or meta.get("version") or ""),
                    advisory_id=adv_id,
                    severity=sev,
                    severity_reason=reason,
                    manifests=["package.json"],
                    raw=meta,
                    runner="npm",
                )
            )
    return findings, None


def _pnpm_advisory_id(adv: Dict[str, Any], fallback: str) -> str:
    ghsa = adv.get("github_advisory_id")
    if isinstance(ghsa, str) and ghsa.strip():
        return ghsa.strip()
    url = adv.get("url")
    if isinstance(url, str) and url.strip():
        return url.strip()
    cves = adv.get("cves")
    if isinstance(cves, list) and cves:
        first = cves[0]
        if first:
            return str(first)
    adv_id = adv.get("id")
    if adv_id is not None and str(adv_id).strip():
        return str(adv_id)
    return fallback


def _pnpm_advisory_version(adv: Dict[str, Any]) -> str:
    findings = adv.get("findings") or []
    if isinstance(findings, list):
        for item in findings:
            if isinstance(item, dict) and item.get("version"):
                return str(item.get("version"))
    return str(adv.get("vulnerable_versions") or "")


def run_pnpm_audit(
    directory: Path, deadline: Deadline, pnpm_cmd: Optional[Sequence[str]] = None
) -> Tuple[List[Finding], Optional[str], int]:
    """Return the findings, an error, and the number of advisories that the project ignores."""
    cmd = list(pnpm_cmd) if pnpm_cmd else list(PNPM_AUDIT_CMD)
    # Without this option, pnpm can read the lock file of a folder above, or the one
    # that the project configuration names, while the report names this folder.
    cmd.append(f"--config.lockfile-dir={directory.resolve()}")
    env = os.environ.copy()
    # When `pnpm` is a Corepack shim, it must not fetch the version that the project names.
    env["COREPACK_ENABLE_PROJECT_SPEC"] = "0"
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(directory),
            capture_output=True,
            text=True,
            timeout=min(SUBPROCESS_TIMEOUT_SEC, max(1, int(deadline.remaining()))),
            env=env,
            check=False,
        )
    except FileNotFoundError:
        return [], "pnpm not found", 0
    except subprocess.TimeoutExpired:
        return [], "pnpm audit timed out", 0
    raw = proc.stdout or ""
    try:
        data = json.loads(raw) if raw.strip() else {}
    except json.JSONDecodeError:
        return [], "pnpm audit returned malformed JSON", 0
    if not isinstance(data, dict):
        return [], "pnpm audit JSON root is not an object", 0
    if "error" in data:
        err = data.get("error")
        if isinstance(err, dict):
            code = err.get("code") or "error"
            return [], f"pnpm audit error: {code}", 0
        return [], f"pnpm audit error: {err}", 0
    if "advisories" not in data or "metadata" not in data:
        if proc.returncode not in (0, 1):
            return [], f"pnpm audit failed: exit {proc.returncode}", 0
        return [], "pnpm audit JSON missing advisories or metadata", 0
    if proc.returncode not in (0, 1):
        return [], f"pnpm audit failed: exit {proc.returncode}", 0
    advisories = data.get("advisories")
    if not isinstance(advisories, dict) or not all(isinstance(a, dict) for a in advisories.values()):
        return [], "pnpm audit JSON advisories is not an object of objects", 0
    metadata = data.get("metadata")
    totals = metadata.get("vulnerabilities") if isinstance(metadata, dict) else None
    if not isinstance(totals, dict) or not all(type(n) is int for n in totals.values()):
        return [], "pnpm audit JSON missing the vulnerability totals", 0
    # The totals count each advisory. The list leaves out those that the project ignores.
    hidden = max(0, sum(totals.values()) - len(advisories))
    if proc.returncode == 1 and not advisories and not hidden:
        return [], "pnpm audit failed: exit 1 without an advisory", 0
    findings: List[Finding] = []
    for key, adv in advisories.items():
        name = str(adv.get("module_name") or key)
        sev, reason = map_npm_severity(str(adv.get("severity") or ""))
        findings.append(
            Finding(
                ecosystem="npm",
                package=name,
                version=_pnpm_advisory_version(adv),
                advisory_id=_pnpm_advisory_id(adv, str(key)),
                severity=sev,
                severity_reason=reason.replace("npm:", "pnpm:", 1) if reason.startswith("npm:") else reason,
                manifests=["package.json"],
                raw=adv,
                runner="pnpm",
            )
        )
    return findings, None, hidden


def remediation_command(ecosystem: str, package: str, runner: str = "") -> str:
    if runner == "pnpm":
        return f"pnpm update {package}"
    if ecosystem == "npm":
        return f"npm update {package}"
    if ecosystem == "python":
        return (
            f"Update {package} through the project's Python lockfile workflow "
            f"(pip / poetry / uv / pipenv). Do not run npm update."
        )
    return f"Update {package} with the ecosystem package manager"


# ---------------------------------------------------------------------------
# Licence + outdated (Python)
# ---------------------------------------------------------------------------


def python_licence_and_outdated(
    pins: Sequence[PackagePin],
    http: HttpClient,
    deadline: Deadline,
) -> Tuple[List[LicenceFinding], List[OutdatedFinding], Optional[str]]:
    licences: List[LicenceFinding] = []
    outdated: List[OutdatedFinding] = []
    err: Optional[str] = None
    packaging = _load_packaging()
    for pin in pins:
        if deadline.expired():
            err = "deadline during PyPI metadata"
            break
        try:
            meta = http.get_json(pypi_json_url(pin.name, pin.version))
        except Exception as exc:  # noqa: BLE001
            err = f"PyPI metadata failed for {pin.name}=={pin.version}: {exc}"
            licences.append(
                LicenceFinding(
                    ecosystem="python",
                    package=pin.name,
                    version=pin.version,
                    licence="Unknown",
                    disposition="pending_review",
                    source="metadata_failed",
                    manifest=pin.manifest,
                )
            )
            continue
        raw_lic, src = extract_licence_from_pypi_meta(meta)
        disposition, normalised = classify_licence(raw_lic)
        licences.append(
            LicenceFinding(
                ecosystem="python",
                package=pin.name,
                version=pin.version,
                licence=normalised,
                disposition=disposition,
                source=src,
                manifest=pin.manifest,
            )
        )
        try:
            project = http.get_json(pypi_project_url(pin.name))
            latest = ((project.get("info") or {}).get("version")) or ""
            if latest and latest != pin.version:
                kind = "unknown"
                if packaging is not None:
                    try:
                        cur = packaging.version.Version(pin.version)
                        lat = packaging.version.Version(latest)
                        if lat.major != cur.major:
                            kind = "major"
                        elif lat.minor != cur.minor:
                            kind = "minor"
                        else:
                            kind = "patch"
                    except Exception:
                        kind = "unknown"
                outdated.append(
                    OutdatedFinding(
                        ecosystem="python",
                        package=pin.name,
                        current=pin.version,
                        latest=latest,
                        kind=kind,
                        manifest=pin.manifest,
                    )
                )
        except Exception as exc:  # noqa: BLE001
            err = f"PyPI project lookup failed for {pin.name}: {exc}"
    return licences, outdated, err


# ---------------------------------------------------------------------------
# Report rendering + exit codes
# ---------------------------------------------------------------------------


def choose_exit_code(report: AuditReport) -> int:
    totals = report.severity_totals()
    if totals.get("Critical", 0) > 0:
        return 1
    selected = [
        ds
        for ds in report.dependency_sets
        if ds.coverage not in ("excluded", "not_applicable")
    ]
    for ds in selected:
        # Skipped ecosystems that still have manifests are not complete.
        if ds.coverage in ("incomplete", "failed") or ds.check_status in (
            "failed",
            "incomplete",
            "skipped",
            "pending",
        ):
            return 3
    # Exit 3 for unsupported manifests only in the unsupported-only case.
    # That case has no npm or Python manifest and no ecosystem filter.
    # A Critical finding already returned 1.
    # The not_scanned list stays in the report in every case.
    if report.unsupported_only:
        return 3
    if totals.get("Unknown", 0) > 0:
        return 4
    return 0


def report_to_dict(report: AuditReport) -> Dict[str, Any]:
    return {
        "project": report.project,
        "started_at": report.started_at,
        "helper_id": HELPER_ID,
        "helper_revision": report.helper_revision,
        "ecosystems": report.ecosystems,
        "excluded_ecosystems": report.excluded_ecosystems,
        "tool_versions": report.tool_versions,
        "severity_totals": report.severity_totals(),
        "notes": report.notes,
        "not_scanned": [
            {
                "path": item.path,
                "ecosystem": item.ecosystem,
                "reason": item.reason,
            }
            for item in report.not_scanned
        ],
        "unsupported_only": report.unsupported_only,
        "dependency_sets": [
            {
                "directory": ds.directory,
                "ecosystem": ds.ecosystem,
                "manifests": ds.manifests,
                "runner": ds.runner,
                "coverage": ds.coverage,
                "coverage_reason": ds.coverage_reason,
                "check_status": ds.check_status,
                "package_count": len(ds.pins),
                "packages": [
                    {"name": p.name, "version": p.version, "manifest": p.manifest}
                    for p in ds.pins
                ],
            }
            for ds in report.dependency_sets
        ],
        "findings": [
            {
                "ecosystem": f.ecosystem,
                "package": f.package,
                "version": f.version,
                "advisory_id": f.advisory_id,
                "severity": f.severity,
                "severity_reason": f.severity_reason,
                "manifests": f.manifests,
                "aliases": f.aliases,
                "remediation": remediation_command(f.ecosystem, f.package, f.runner),
            }
            for f in report.findings
        ],
        "licences": [
            {
                "ecosystem": lic.ecosystem,
                "package": lic.package,
                "version": lic.version,
                "licence": lic.licence,
                "disposition": lic.disposition,
                "source": lic.source,
                "manifest": lic.manifest,
            }
            for lic in report.licences
        ],
        "outdated": [
            {
                "ecosystem": o.ecosystem,
                "package": o.package,
                "current": o.current,
                "latest": o.latest,
                "kind": o.kind,
                "manifest": o.manifest,
            }
            for o in report.outdated
        ],
        "exit_code_meaning": {
            "0": "Complete selected checks, no Critical or Unknown vulnerability findings",
            "1": "Known Critical vulnerability findings",
            "2": "Invalid arguments or incompatible runner override",
            "3": "Missing selected tool, failed check, or incomplete selected coverage",
            "4": "Complete selected coverage with Unknown vulnerability findings",
        },
    }


def render_markdown(report: AuditReport) -> str:
    totals = report.severity_totals()
    lines = [
        f"# Dependency audit report — {report.project}",
        "",
        f"| Field | Value |",
        f"|-------|-------|",
        f"| Date | {report.started_at} |",
        f"| Helper | {HELPER_ID} revision {report.helper_revision} |",
        f"| Ecosystems | {', '.join(report.ecosystems) or '(none)'} |",
        f"| Tools | {json.dumps(report.tool_versions)} |",
        "",
        "## Vulnerability summary",
        "",
        "| Severity | Count |",
        "|----------|-------|",
        f"| Critical | {totals.get('Critical', 0)} |",
        f"| High | {totals.get('High', 0)} |",
        f"| Medium | {totals.get('Medium', 0)} |",
        f"| Low | {totals.get('Low', 0)} |",
        f"| Unknown | {totals.get('Unknown', 0)} |",
        "",
    ]
    for eco in report.ecosystems:
        lines.append(f"## Ecosystem: {eco}")
        lines.append("")
        for ds in report.dependency_sets:
            if ds.ecosystem != eco:
                continue
            lines.append(f"### `{ds.directory}`")
            lines.append("")
            lines.append(f"- Manifests: {', '.join(f'`{m}`' for m in ds.manifests)}")
            lines.append(f"- Runner: `{ds.runner}`")
            lines.append(f"- Coverage: **{ds.coverage}** — {ds.coverage_reason or ds.check_status}")
            lines.append("")
    if report.findings:
        lines.append("## Findings")
        lines.append("")
        for f in report.findings:
            lines.append(
                f"- **{f.severity}** `{f.package}@{f.version}` ({f.ecosystem}) "
                f"— {f.advisory_id}. Fix: {remediation_command(f.ecosystem, f.package, f.runner)}"
            )
        lines.append("")
    if report.licences:
        lines.append("## Licences")
        lines.append("")
        lines.append("| Package | Licence | Disposition |")
        lines.append("|---------|---------|-------------|")
        for lic in report.licences:
            lines.append(
                f"| {lic.package}@{lic.version} | {lic.licence} | {lic.disposition} |"
            )
        lines.append("")
    if report.not_scanned:
        lines.append("## Not scanned")
        lines.append("")
        for item in report.not_scanned:
            lines.append(f"- `{item.path}` ({item.ecosystem}): {item.reason}")
        lines.append("")
    if report.notes:
        lines.append("## Notes")
        lines.append("")
        for note in report.notes:
            lines.append(f"- {note}")
        lines.append("")
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------------------
# CLI orchestration
# ---------------------------------------------------------------------------


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="ApexYard dependency audit helper (AgDR-0176)")
    p.add_argument("project", nargs="?", default=".", help="Project root to audit")
    p.add_argument("--ecosystem", choices=("npm", "python"), action="append", default=None)
    p.add_argument("--language", choices=("js", "ts", "python"), action="append", default=None)
    p.add_argument("--runner", choices=("npm", "pip-audit", "osv"), default=None)
    p.add_argument("--json-out", default=None, help="Write machine-readable JSON report")
    p.add_argument("--md-out", default=None, help="Write markdown report")
    p.add_argument(
        "--fixture-http",
        default=os.environ.get("DEPENDENCY_AUDIT_HTTP_FIXTURE_DIR"),
        help="Directory of stub HTTP responses (tests, no network)",
    )
    p.add_argument(
        "--trusted-python",
        default=os.environ.get("DEPENDENCY_AUDIT_TRUSTED_PYTHON", sys.executable),
        help="Trusted interpreter for pip-audit (-I)",
    )
    p.add_argument(
        "--skip-npm-scan",
        action="store_true",
        help="Discover npm but skip invoking npm (tests)",
    )
    p.add_argument(
        "--skip-python-scan",
        action="store_true",
        help="Collect Python inventory but skip advisory queries (tests)",
    )
    p.add_argument(
        "--pip-audit-stub",
        default=os.environ.get("DEPENDENCY_AUDIT_PIP_AUDIT_STUB"),
        help="Path to JSON stub used instead of pip-audit",
    )
    return p.parse_args(argv)


def language_to_ecosystem(lang: str) -> str:
    if lang in ("js", "ts"):
        return "npm"
    if lang == "python":
        return "python"
    raise ValueError(lang)


def resolve_ecosystem_filter(args: argparse.Namespace) -> Tuple[Optional[Set[str]], Optional[str]]:
    eco: Set[str] = set()
    if args.ecosystem:
        eco.update(args.ecosystem)
    if args.language:
        for lang in args.language:
            eco.add(language_to_ecosystem(lang))
    if args.ecosystem and args.language:
        from_lang = {language_to_ecosystem(l) for l in args.language}
        from_eco = set(args.ecosystem)
        if from_lang != from_eco:
            return None, "conflicting --ecosystem and --language filters"
    if args.runner == "npm" and eco and "npm" not in eco:
        return None, "--runner=npm requires npm ecosystem"
    if args.runner in ("pip-audit", "osv") and eco and "python" not in eco:
        return None, f"--runner={args.runner} requires python ecosystem"
    return (eco or None), None


def run_audit(args: argparse.Namespace) -> Tuple[AuditReport, int]:
    root = Path(args.project).resolve()
    if not root.is_dir():
        print(f"dependency-audit: project path not found: {root}", file=sys.stderr)
        return (
            AuditReport(
                project=str(root),
                started_at=_now_iso(),
                helper_revision=HELPER_REVISION,
                ecosystems=[],
                dependency_sets=[],
                findings=[],
                licences=[],
                outdated=[],
                tool_versions={},
            ),
            2,
        )

    eco_filter, err = resolve_ecosystem_filter(args)
    if err:
        print(f"dependency-audit: {err}", file=sys.stderr)
        return (
            AuditReport(
                project=str(root),
                started_at=_now_iso(),
                helper_revision=HELPER_REVISION,
                ecosystems=[],
                dependency_sets=[],
                findings=[],
                licences=[],
                outdated=[],
                tool_versions={},
                notes=[err],
            ),
            2,
        )

    deadline = Deadline()
    manifests = detect_manifests(root)
    unsupported = detect_unsupported_manifests(root)
    supported_found = any(manifests.values())
    detected = [e for e, paths in manifests.items() if paths]
    excluded = []
    if eco_filter is not None:
        for e in list(manifests):
            if e not in eco_filter:
                if manifests[e]:
                    excluded.append(e)
                manifests[e] = []
        for e in eco_filter:
            if e not in detected:
                pass

    dep_sets = group_dependency_sets(root, manifests)
    # Exit 3 for unsupported files only when no npm or Python dependency set
    # is selected for checks and the operator did not pass an ecosystem
    # filter. A not_applicable set (a tooling-only pyproject.toml) is not
    # checked, so it does not count.
    checkable_found = any(
        ds.coverage not in ("excluded", "not_applicable") for ds in dep_sets
    )
    unsupported_only = bool(unsupported) and not checkable_found and eco_filter is None
    report = AuditReport(
        project=root.name,
        started_at=_now_iso(),
        helper_revision=HELPER_REVISION,
        ecosystems=sorted({ds.ecosystem for ds in dep_sets if ds.coverage != "excluded"}),
        dependency_sets=dep_sets,
        findings=[],
        licences=[],
        outdated=[],
        tool_versions={
            "helper_revision": HELPER_REVISION,
            "python": sys.version.split()[0],
            "pip_audit_required": REQUIRED_PIP_AUDIT,
            "packaging_required": REQUIRED_PACKAGING,
            "cvss_approved": str(CVSS_APPROVED).lower(),
        },
        excluded_ecosystems=excluded,
        not_scanned=unsupported,
        unsupported_only=unsupported_only,
    )
    if not supported_found and not unsupported:
        report.notes.append(NO_MANIFEST_NOTE)
    if unsupported:
        report.notes.append(UNSUPPORTED_COVERAGE_NOTE)

    fixture_dir = Path(args.fixture_http).resolve() if args.fixture_http else None
    http = HttpClient(fixture_dir=fixture_dir, deadline=deadline)

    # Validate runner override early.
    if args.runner == "pip-audit":
        # Explicit selection: missing tool exits 3 (no silent OSV fallback).
        pass

    for ds in dep_sets:
        if ds.ecosystem == "python" and ds.coverage != "not_applicable":
            collect_python_inventory(root, ds)
            if args.skip_python_scan:
                ds.check_status = "skipped"
                if ds.coverage == "complete":
                    ds.coverage = "incomplete"
                    ds.coverage_reason = (
                        ds.coverage_reason + " | " if ds.coverage_reason else ""
                    ) + "python scan skipped"
                continue
            if ds.coverage == "incomplete" and not ds.pins:
                ds.check_status = "failed"
                continue
            runner = args.runner or "pip-audit"
            ds.runner = runner if runner != "npm" else "pip-audit"
            vuln_hits: List[Dict[str, Any]] = []
            scan_err: Optional[str] = None
            if ds.runner == "pip-audit":
                if args.pip_audit_stub:
                    stub = json.loads(Path(args.pip_audit_stub).read_text(encoding="utf-8"))
                    vuln_hits = stub if isinstance(stub, list) else stub.get("vulns") or []
                    for hit in vuln_hits:
                        if "manifest" not in hit and ds.pins:
                            hit["manifest"] = ds.pins[0].manifest
                else:
                    vuln_hits, scan_err = run_pip_audit(
                        ds.pins, args.trusted_python, deadline
                    )
                    missing = bool(
                        scan_err
                        and (
                            scan_err in (
                                "pip-audit module not found",
                                "pip-audit not found",
                            )
                            or "module not found" in scan_err.lower()
                        )
                    )
                    if missing:
                        if args.runner == "pip-audit":
                            ds.coverage = "failed"
                            ds.coverage_reason = scan_err or "pip-audit missing"
                            ds.check_status = "failed"
                            report.notes.append(
                                "pip-audit missing. Install pip-audit==2.10.0 in a trusted "
                                "environment. Re-run /audit-deps."
                            )
                            continue
                        # Preferred scanner absent: direct OSV fallback (AgDR-0176).
                        report.notes.append(
                            "pip-audit absent. Falling back to direct OSV for the same inventory."
                        )
                        ds.runner = "osv"
                        vuln_hits, scan_err = query_osv_batch(ds.pins, http, deadline)
            else:
                vuln_hits, scan_err = query_osv_batch(ds.pins, http, deadline)
            if scan_err:
                # Scanner failure remains failed, including a failed OSV fallback.
                ds.coverage = "failed"
                ds.coverage_reason = scan_err
                ds.check_status = "failed"
                report.notes.append(scan_err)
                continue

            findings, enrich_err = enrich_osv_records(vuln_hits, http, deadline)
            for f in findings:
                if not f.manifests:
                    f.manifests = list(ds.manifests)
            report.findings.extend(findings)
            if enrich_err:
                report.notes.append(enrich_err)
            licences, outdated, meta_err = python_licence_and_outdated(ds.pins, http, deadline)
            report.licences.extend(licences)
            report.outdated.extend(outdated)
            if meta_err:
                report.notes.append(meta_err)
            if ds.coverage == "incomplete":
                ds.check_status = "incomplete"
            else:
                ds.check_status = "complete"

        elif ds.ecosystem == "npm":
            if ds.check_status in ("not_applicable", "failed"):
                continue
            if args.skip_npm_scan or args.runner in ("pip-audit", "osv"):
                ds.check_status = "skipped"
                ds.coverage = "incomplete"
                if args.runner in ("pip-audit", "osv"):
                    ds.coverage_reason = (
                        f"npm scan skipped because --runner={args.runner} "
                        "does not cover npm; filter with --ecosystem=python or omit --runner"
                    )
                else:
                    ds.coverage_reason = "npm scan skipped"
                continue
            directory = root if ds.directory == "." else root / ds.directory
            keep_reason = ds.coverage_reason
            if ds.runner == "pnpm":
                findings, scan_err, hidden = run_pnpm_audit(directory, deadline)
                if hidden:
                    keep_reason = (
                        f"the project configuration ignores {hidden} "
                        f"{'advisory' if hidden == 1 else 'advisories'}, and pnpm does not list "
                        f"{'it' if hidden == 1 else 'them'}"
                    )
                    report.notes.append(f"{ds.directory}: {keep_reason}")
                if PNPM_AUDIT_NOTE not in report.notes:
                    report.notes.append(PNPM_AUDIT_NOTE)
            else:
                findings, scan_err = run_npm_audit(directory, deadline)
            if scan_err:
                ds.coverage = "failed"
                ds.coverage_reason = scan_err
                ds.check_status = "failed"
                report.notes.append(scan_err)
            else:
                for f in findings:
                    f.manifests = list(ds.manifests)
                    if not f.runner:
                        f.runner = ds.runner
                report.findings.extend(findings)
                ds.coverage = "complete"
                ds.check_status = "complete"
                ds.coverage_reason = keep_reason

    report.ecosystems = sorted({ds.ecosystem for ds in dep_sets})
    if excluded:
        report.notes.append(
            "Detected ecosystems excluded by filter: " + ", ".join(excluded)
        )

    code = choose_exit_code(report)
    return report, code


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv)
    report, code = run_audit(args)
    payload = report_to_dict(report)
    payload["exit_code"] = code
    text = json.dumps(payload, indent=2, sort_keys=True)
    if args.json_out:
        Path(args.json_out).write_text(text + "\n", encoding="utf-8")
    else:
        # Success path must not write to stderr (framework convention for hooks).
        # The helper prints JSON on stdout.
        sys.stdout.write(text + "\n")
    if args.md_out:
        Path(args.md_out).write_text(render_markdown(report), encoding="utf-8")
    return code


if __name__ == "__main__":
    sys.exit(main())
