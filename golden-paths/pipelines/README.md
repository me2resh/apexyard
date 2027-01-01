# CI/CD Pipeline Templates

Reusable GitHub Actions workflows that integrate ApexYard's automated agents into your project builds.

## Available Pipelines

| Pipeline | Agent | Purpose | Trigger |
|----------|-------|---------|---------|
| `pr-title-check.yml` | Governance | Enforce ticket ID in PR titles | Every PR |
| `security.yml` | Shield | Security scanning (SAST, dependencies, secrets) | Every PR, push to main |
| `dependency-audit.yml` | Guardian | Dependency vulnerabilities, outdated packages, licenses | Weekly, package changes |
| `code-quality.yml` | Rex | TypeScript, ESLint, tests, build verification | Every PR |
| `swift-ci.yml` | Rex | Swift Package Manager build + guarded test (macOS runner) | Every PR, push to default branch |
| `terraform-ci.yml` | Platform | Terraform/Terramate AWS mono-repo: fmt/validate/tflint/tfsec → per-stack plan (PR comment) → apply on main (OIDC) | Every PR, push to main |
| `macos-release.yml` | Platform | macOS desktop app: build → Developer-ID sign → notarize + staple → package `.dmg` → GitHub Release | Version tag (`v*`), manual dispatch |
| `review-check.yml` | Rex (verification) | Block merge if Rex has not reviewed the latest commit | Every PR + review event |
| `seo-check.yml` | SEO Check | SEO analysis for content files | Content changes |
| `auto-tag-on-release-pr-merge.yml` | CI | Auto-tag squash commit + create GitHub Release when a `release/v*` PR merges | PR closed (merged) |
| `refresh-ready-prs.yml` | Rex | Refresh the oldest eligible behind PR and remove stale readiness labels | Integration push, PR synchronize |
| `ci.yml` | Combined | All checks in one pipeline | Every PR |

---

## Quick Start

These pipelines live inside your fork of apexyard (the ops repo) at `golden-paths/pipelines/`. To use them in a managed project, copy them into that project's own `.github/workflows/` directory.

### Option 1: Copy individual pipelines

```bash
# From your managed project's root (e.g. inside workspace/example-app/)
mkdir -p .github/workflows

# Copy specific pipelines from your ops repo
cp ~/apexyard/golden-paths/pipelines/security.yml .github/workflows/
cp ~/apexyard/golden-paths/pipelines/code-quality.yml .github/workflows/
```

(Adjust `~/apexyard` to wherever you cloned your fork.)

### Option 2: Use the combined pipeline

```bash
cp ~/apexyard/golden-paths/pipelines/ci.yml .github/workflows/
```

---

## Pipeline Details

### PR Title Check (`pr-title-check.yml`)

**Purpose**: Governance: enforce ticket tracking.

**Checks performed**:

- Validates that the PR title contains a ticket ID
- Pattern: `[A-Z]{2,5}-\d+` (project tracker) or `#\d+` (GitHub Issues)

**Fail conditions**:

- No ticket ID found in PR title

**Valid title formats**:

- `feat(ABC-123): add new feature`
- `fix(#58): correct encryption claim`
- `ABC-123: Add new feature`

---

### Security (`security.yml`)

**Agent**: Shield (Security Scanner)

**Checks performed**:

- Semgrep SAST (OWASP Top 10, security-audit rules)
- npm audit (vulnerability scanning)
- TruffleHog (secrets detection)
- CodeQL (deep analysis on main branch)
- ESLint security plugin

**Fail conditions**:

- Critical or high severity vulnerabilities
- Exposed secrets detected

**Required secrets**:

- `SEMGREP_APP_TOKEN` (optional, for Semgrep Cloud)

---

### Dependency Audit (`dependency-audit.yml`)

**Agent**: Guardian (Dependency Auditor)

**Ecosystems** (AgDR-0176 / issue #1359): npm and Python via a finite runner map. Other ecosystems stay out of scope for this first pass. Helper revision 4 lists known unsupported manifests in `not_scanned`. The helper exits 3 for those files only under both conditions: no selected npm or Python dependency set, and no `--ecosystem` filter. A Critical finding still exits 1. Every other case keeps the normal exit code.

**Checks performed**:

- Shared helper: `scripts/dependency-audit.py` (copy to `.github/scripts/dependency-audit.py`)
- npm: `npm audit`, outdated checks, licence metadata from an `--ignore-scripts` install
- pnpm: run the helper directly or use `/audit-deps`. The npm job of this workflow expects an npm lock file in the root folder.
- Python: data-only inventory from locks / exact pins. Prefer `pip-audit==2.10.0` (`-s osv --no-deps --disable-pip`). Fall back to OSV when the trusted scanner is absent. Licence and outdated checks use version-specific PyPI metadata.
- Severity totals include Critical, High, Medium, Low, and Unknown
- Unknown licence metadata is pending review (not banned). It still blocks clearance.

**Copy / refresh procedure**:

```bash
mkdir -p .github/workflows .github/scripts
cp golden-paths/pipelines/dependency-audit.yml .github/workflows/
cp golden-paths/pipelines/scripts/dependency-audit.py .github/scripts/
cp golden-paths/pipelines/scripts/dependency-audit-tools.requirements.txt .github/scripts/
# Optional metadata companion (not required by the workflow install step):
# cp golden-paths/pipelines/scripts/dependency-audit-tools.lock.json .github/scripts/
# Compare helper_revision in the JSON report when refreshing after a framework upgrade.
# The framework helper revision is 6.
# dependency-audit-tools.requirements.txt is a hashed lock (#1478, AgDR-0194).
# Regenerate it after changing a pin with the command below.
```

From the framework repository root, with network access and `uv` installed:

```bash
uv pip compile --python-version 3.12 --python-platform x86_64-unknown-linux-gnu \
  --generate-hashes --no-header \
  -o golden-paths/pipelines/scripts/dependency-audit-tools.requirements.txt \
  golden-paths/pipelines/scripts/dependency-audit-tools.in
```

**Automated actions**:

- Uploads per-ecosystem evidence and a combined report
- On the default branch, opens or updates a triage issue for Critical / High / Unknown findings
- Weekly scheduled audit (Monday 9 AM UTC)

**Fail conditions**:

- Critical vulnerabilities found
- Incomplete selected coverage (default). Set repository variable `DEPENDENCY_AUDIT_FAIL_ON_INCOMPLETE=false` to warn instead. Never treat incomplete coverage as clean.
- Unknown severity emits a warning and a triage issue. It does not use the Critical threshold alone.

---

### Code Quality (`code-quality.yml`)

**Agent**: Rex (Code Reviewer)

**Checks performed**:

- TypeScript type checking (`npm run typecheck`)
- ESLint (`npm run lint`)
- Prettier formatting
- Tests (`npm run test`)
- Build verification
- Layer rules, only when the project has `layer-check.config.json` (see [Layer Check](#layer-check-layer-checkmjs))

**Fail conditions**:

- TypeScript errors
- ESLint errors (warnings allowed)
- Test failures
- Build failures
- A layer check that fails or cannot run

---

### Layer Check (`layer-check.mjs`)

**For**: TypeScript and JavaScript projects with domain, application and infrastructure code. The check is **off** until the project has `layer-check.config.json`. Then `code-quality.yml` and `ci.yml` run it. Without the configuration they print one notice.

**The rule**: see [`handbooks/architecture/clean-architecture-layers.md`](../../handbooks/architecture/clean-architecture-layers.md). The reasons for this form: [AgDR-0352](../../docs/agdr/AgDR-0352-layer-check.md).

**To turn it on**, copy the script and the configuration from the root of your project. The script needs Node 20 or later and no package:

```bash
mkdir -p .github/scripts
cp ~/apexyard/golden-paths/pipelines/scripts/layer-check.mjs .github/scripts/
cp ~/apexyard/golden-paths/pipelines/scripts/layer-check.config.json .
node .github/scripts/layer-check.mjs
```

If your workflow file is older than this check, copy `code-quality.yml` or `ci.yml` again too.

**Configuration** (paths start at the folder of the configuration file):

| Key | Meaning |
|-----|---------|
| `layers.<name>.folders` | The folders of the layer. `*` is one folder with any name. For example, `src/*/domain` finds the domain of each context. |
| `layers.<name>.mayImport` | The other layers that this layer may import. `[]` means only its own layer. Without this key, the layer may import each file. |
| `layers.<name>.packages` | The only packages that this layer may import, also Node modules such as `node:crypto`. Without this key, each package is allowed. |
| `aliases` | Your import aliases, in the form of `paths` in `tsconfig.json` with one target: `"@/*": "src/*"`. |

**Fail conditions**:

- An import that `mayImport` or `packages` does not allow. A type import counts.
- An import with a computed name, such as `import('./' + name)`, in a layer that has a rule
- An import that is no path, no alias, and no package of `package.json`
- Files that import each other in a circle when they load. An `import type` and an `import()` inside a function make no circle.
- A configuration with a fault, a layer folder with no files, or a file that the script cannot read

**Limits**:

- The check does not read test files (`*.test.*`, `*.spec.*`, `__tests__/`, `__mocks__/`).
- The check reads imports only. It does not see `fetch`, `process.env`, or a file that another tool loads.
- Without `import type`, an import of a type counts for the circles, because the check does not know what each name is.
- A top-level `await import()` inside a block, such as `if` or `try`, does not count for the circles.
- The shipped configuration does not limit the packages of the application layer. The handbook forbids drivers and SDKs there. Add `packages` to that layer to enforce this.
- The shipped configuration refuses Node modules such as `node:crypto` in the domain. The handbook permits the standard library. Add the module to `packages` when you need it.
- The script does not see these rare forms: `...require('x')`, a type in a JSDoc comment, `/// <reference path>`, a path with an escape sign, and a symbolic link in a layer folder.
- An import of another package of the same workspace counts only as a package.

---

### Review Check (`review-check.yml`)

**Agent**: Rex (verification)

**Purpose**: prevent merging code that an author pushed *after* Rex's last review.

**Checks performed**:

- Verifies that Rex has reviewed the latest commit on the PR
- Compares commit SHAs from Rex's review against the current HEAD

**Fail conditions**:

- No Rex review found
- Rex's last review SHA does not match the current HEAD

---

### SEO Check (`seo-check.yml`)

**Pipeline**: SEO Check (no agent, CI workflow only)

**Checks performed**:

- H1 title presence and uniqueness
- Meta description in frontmatter
- Content length (1000+ words recommended)
- Heading hierarchy (H1 → H2 → H3)
- Image alt text
- Internal links (3+ recommended)
- External links to authoritative sources

**Scores**:

| Score | Status |
|-------|--------|
| 90–100 | Excellent |
| 70–89 | Good |
| 50–69 | Needs work |
| 0–49 | Poor |

**Fail conditions**: none by default (warning only). Uncomment the threshold check to fail hard.

---

### Terraform CI (`terraform-ci.yml`)

**Role**: Platform Engineer (Adel)

**For**: an AWS Terraform mono-repo orchestrated with [Terramate](https://terramate.io/), with per-stack remote state and keyless OIDC auth to AWS. It is a **copy-and-customize** template. Unlike the Node pipelines, it has `# CUSTOMIZE` markers. Edit these before you run it.

**Pipeline shape**:

```
fmt -check ─┐
validate    ├─► detect changed stacks ─► PLAN (matrix per stack) ─► APPLY (matrix per stack)
tflint      │     (Terramate)              • comments plan on PR     • main branch only
tfsec       ┘                              • plan-only on branches   • OIDC, retry-on-lock
```

**Checks performed**:

- `terraform fmt -check -recursive`
- `terraform validate` on changed stacks (`terramate run --changed`)
- `tflint` on changed stacks
- `tfsec` on changed stacks (soft-fail by default, see customize note)
- Change-detection via `terramate list --changed`, fanned out to a per-stack plan/apply matrix with isolated state + retry-on-lock-contention

**Branch behaviour**:

- **Feature branches / PRs**: plan only. The workflow posts the rendered plan as a PR comment per stack. It applies no changes.
- **`main`**: plan, then `terraform apply -auto-approve` per changed stack.

**Required secrets / vars** (set in the consuming repo):

| Name | What |
|------|------|
| `AWS_CI_ROLE_ARN` (secret) | Full ARN of the IAM role GitHub Actions assumes via OIDC. **Never hardcode an account ID in the workflow.** |
| `AWS_REGION` (env in file) | Your AWS region. Edit the `env:` block. |
| Provider tokens (secrets) | Any provider/`TF_VAR_*` your stacks need (e.g. a DNS provider token). Add them to the commented `env:` of the plan/apply steps. |

**Prerequisites (NOT provisioned by this template)**:

- The OIDC IAM role itself must already exist in your AWS account, with a trust policy scoped to your repo. The pipeline *assumes* the role. It does not create it.
- A Terraform backend (e.g. S3 + DynamoDB lock) configured per stack.
- Terramate stacks defined in the repo.

**`# CUSTOMIZE` points** (search the file):

- Tool versions (`TERRAMATE_VERSION`, `TF_VERSION`), `AWS_REGION`, `AWS_CI_ROLE_ARN`.
- The matrix-JSON `jq` block: adjust to your stack-path layout (the default assumes `<root>/<environment>/<account-slug>/<stack>`).
- The optional **stack-exclusion** filter in `detect-stacks` (`EXCLUDE` grep pattern).
- The optional **pre-plan/apply build hook** (e.g. building Lambda bundles) appears in comments. Delete it if unused.
- `tfsec --soft-fail`: remove the flag to make security findings block.

---

### macOS Release (`macos-release.yml`)

**Role**: Platform Engineer (Adel)

**For**: shipping a signed, notarized macOS desktop app. It is the **release** half of the macOS golden path. Pair it with `swift-ci.yml`, which builds and tests PRs. Copy-and-customize (it has `# CUSTOMIZE` markers you must edit before it runs).

**Pipeline shape**:

```
tag v* ─► import Developer-ID cert (ephemeral keychain) ─► build .app ─► codesign
          (hardened runtime) ─► notarize + staple (notarytool) ─► package .dmg ─► GitHub Release
```

**Trigger**: a version tag push (`v*`). Also supports `workflow_dispatch` with a `publish` toggle to build without releasing, for example to smoke-test signing.

**Required secrets** (set in the consuming repo):

| Name | What |
|------|------|
| `MACOS_CERTIFICATE_P12_BASE64` | base64 of your **Developer ID Application** cert exported as `.p12`. |
| `MACOS_CERTIFICATE_PASSWORD` | the `.p12` export password. |
| `KEYCHAIN_PASSWORD` | Any random string for the ephemeral keychain's password. |
| `AC_API_KEY_ID` / `AC_API_ISSUER_ID` / `AC_API_KEY_P8_BASE64` | App Store Connect **API key** used by `notarytool` (Key ID, Issuer ID, and base64 of the `.p8`). The app-specific-password path is the documented alternative. |

**Prerequisites (NOT provisioned by this template)**:

- An **Apple Developer Program** membership.
- A **Developer ID Application** certificate (exported `.p12`).
- An **App Store Connect API key** (`.p8` + Issuer ID + Key ID) with access to notarization.

**`# CUSTOMIZE` points** (search the file):

- `APP_NAME` / `SCHEME` / `BUNDLE_ID` / `CONFIGURATION` / `XCODE_VERSION`.
- The **build step**: `xcodebuild` (shown) vs `swift build` + assembling a `.app`.
- The **packaging step**: `.dmg` via `create-dmg` (shown) vs a plain `.zip`.
- The release-tag pattern in `on.push.tags`.

**Security notes**: the workflow imports the signing identity into an **ephemeral keychain**. An `always()` cleanup step deletes the keychain. The workflow never echoes secrets. `permissions:` is `contents: read` except for the release step, which gets `contents: write`. Out of scope (documented extension points): Sparkle auto-update feeds, Mac App Store submission, and DMG background/layout design.

---

## Customisation

### Changing fail thresholds

In `security.yml`:

```yaml
env:
  FAIL_ON_SEVERITY: high  # change to: critical, high, medium, or low
```

### Adjusting schedules

In `dependency-audit.yml`:

```yaml
on:
  schedule:
    - cron: '0 9 * * 1'  # change cron expression
```

### Adding custom ESLint rules

In `code-quality.yml`, add rules to the eslint command:

```yaml
- name: Run ESLint with security plugin
  run: |
    npx eslint . --ext .ts,.tsx \
      --rule 'your-custom-rule: error'
```

---

## Required npm Scripts

Ensure your `package.json` has these scripts:

```json
{
  "scripts": {
    "typecheck": "tsc --noEmit",
    "lint": "eslint . --ext .ts,.tsx",
    "test": "vitest run",
    "build": "your-build-command"
  }
}
```

---

## Best Practices

1. **Start with `code-quality.yml`** for basic quality gates.
2. **Add `security.yml` early** to detect vulnerabilities before production.
3. **Enable `dependency-audit.yml`** for weekly health checks.
4. **Add `review-check.yml`** once agents review your PRs.
5. **Add `seo-check.yml` for content sites** to improve discoverability.

### Refresh Ready PRs (`refresh-ready-prs.yml`)

Copy this workflow into `.github/workflows/`. Create the `ready-to-merge` repository label before the `/code-review` orchestrator uses it.
Set `INTEGRATION_BRANCHES` to `main` for projects without `dev`. The default is `dev`.
For other branches, also change the static `on.push.branches` list. GitHub does not expand environment variables in event filters.

Each integration push attempts only the oldest open, non-draft, same-repository labelled PR that is behind.
The workflow orders PRs by creation time and stops after one attempt, including a failed attempt.
It never merges or force-pushes. Conflict comments repeat only when the head changes.

Configure `APEXYARD_BOT_TOKEN` with repository contents and pull-request write access to start CI after branch updates.
Without this secret, the workflow uses `GITHUB_TOKEN` and logs the CI limitation.
GitHub suppresses new workflow runs for pushes made with `GITHUB_TOKEN`.
Refresh failures produce one comment per head SHA. The orchestrator resolves conflicts.
The workflow skips fork PRs because a fork run has a read-only token. It does not refresh them. It does not remove their label after a new commit.
Treat the Rex marker SHA as the reviewed head for a fork PR. Update a fork branch only with the user's approval.
The workflow never grants merge approval. Existing carry-over checks and per-PR human approval still apply.

### Framework hook-test tiers

The framework's `tests.yml` uses a light PR tier, a heavy tier, and a release tier.
Regular PRs run the full Linux jq-1.7 suite.
Docs-only PRs skip hook jobs and retain the required `hook test suite` summary.
Pushes to `dev` and `main`, nightly runs on `dev`, and manual runs add the Linux jq-1.8 leg.
Release PRs also require the reusable conformance workflow through the summary when the repository variable `CONFORMANCE_ON_RELEASE` is `true`.
CI does not run `/bin/bash` 3.2 or macOS system awk. Run `/bin/bash bin/run-hook-tests.sh` locally before you push.
See [AgDR-0236](../../docs/agdr/AgDR-0236-tiered-ci.md) and [AgDR-0259](../../docs/agdr/AgDR-0259-no-macos-ci-runners.md) for selection rules and risks.
