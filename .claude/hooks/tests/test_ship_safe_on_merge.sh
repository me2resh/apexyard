#!/bin/bash
# Check #2160 guidance and required template sections.
set -eu
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
python3 - "$ROOT" <<'PY'
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
checks = []


def require(path, *phrases):
    for phrase in phrases:
        checks.append((path, phrase))


for name in ('task', 'feature'):
    require(f'templates/tickets/{name}.md', '## Ship plan',
            '{{ship_route}}: {{ship_how}}', 'invisible, backward-compatible, or complete')
    require(f'.claude/skills/{name}/SKILL.md',
            'How does this ship safely on merge?',
            'Record the answer in `## Ship plan` as a route and one line of how.',
            '## Ship plan\n{route}: {one line of how}',
            'invisible: behind a flag', 'adopter overrides, and inline fallbacks')
require('.claude/skills/plan-initiative/SKILL.md',
        'How does this ship safely on merge?',
        'Record the answer in `## Ship plan` as a route and one line of how.',
        'Resolve `tickets/feature.md` through `portfolio_resolve_template`',
        'File the resolved Feature template body, including its Scenarios and Glossary sections.',
        'Use the inline body below only when the resolver returns no template.',
        '## Ship plan\n{route}: {one line of how}')
require('.claude/skills/orbit/SKILL.md',
        'How does this ship safely on merge?',
        'Record the route and one line of how in `docs/orbit/plans/<plan-id>.notes.md`.',
        'Use the heading `## Ship plan: <slice-id>`.',
        'Keep the ORBIT record schema unchanged.')
require('templates/tickets/migration.md', '## Ship plan',
        'backward-compatible: {{ship_how}}')
require('.claude/skills/migration/SKILL.md',
        'Default to two tickets: expand then contract.',
        'A single-step migration needs a reason in its AgDR.',
        'Apply steps 3 through 6 to both tickets by default.',
        'File expand first.', 'File contract second with a dependency on expand.',
        'Link both ticket references in the shared AgDR.',
        'Create expand and contract tickets + AgDR?',
        'For a column rename, add the new column first.',
        'contract_ticket: <owner/repo>#${contract_ref}',
        'run /start-ticket <owner/repo>#${expand_ref} for the expand ticket first')
require('.claude/rules/workflow-gates.md',
        'Each ticket must be safe to deploy to production on merge.',
        '**invisible**', '**backward-compatible**', '**complete**',
        'flag, an unlinked entry point, or an admin-only path',
        'expand first, contract later for schema and API changes',
        'whole user-visible change in one ticket',
        '../../docs/how-to/shipping-dark.md')
require('.github/PULL_REQUEST_TEMPLATE.md', 'Safe to deploy on merge: how?')
for path in ('.claude/agents/code-reviewer.md', 'workflows/code-review.md'):
    require(path, "Read the linked ticket's Ship plan.",
            'Report an advisory `Nit` when users can reach a new entry point with no flag and no Ship plan.',
            'This check is never blocking, even when the entry point looks half-built.',
            'Do not change the verdict, merge eligibility, gates, or approval markers for this Nit alone.',
            'If the ticket is unavailable, report the check as Unverified.')
require('docs/how-to/shipping-dark.md', '# Shipping dark', '## Flags',
        '## Expand and contract', '## Dark launches',
        'invisible: behind a flag', 'contract ticket')

passed = 0
for path, phrase in checks:
    text = (root / path).read_text()

    if phrase not in text:
        sys.exit(f'FAIL: {path}: missing {phrase}')
    print(f'PASS: {path}: {phrase.splitlines()[0]}')
    passed += 1

# Check section contents, so an empty heading cannot satisfy the template check.
for name in ('task', 'feature'):
    text = (root / f'templates/tickets/{name}.md').read_text()
    section = re.search(r'^## Ship plan\n(.*?)(?=^## |\Z)', text, re.M | re.S)
    if not section or '{{ship_route}}: {{ship_how}}' not in section[1]:
        sys.exit(f'FAIL: {name}: Ship plan lacks route and how')
print(f'PASS: {passed} content checks, plus template section checks')
PY
