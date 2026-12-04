#!/bin/bash
# Check defaults and intentional overrides in the configuration examples.
set -eu
REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
python3 - "$REPO_ROOT" <<'PY'
import copy
import json
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
defaults = json.loads((root / '.claude/project-config.defaults.json').read_text())
text = (root / 'docs/project-config.md').read_text()
# Each entry contains only the intentional overrides for that JSON example.
overrides = [
    {},
    {'branch.extra_patterns': ['^(ABC|JIRA)-[0-9]+-[a-z0-9]+(-[a-z0-9]+)*$']},
    {'branch.suggested_template': '{id}-{title_slug}'},
    {'external_contributions': ['openfga/vscode-ext', 'openfga/sdk-generator']},
    {'review_queue.limit': 2, 'review_queue.mode': 'refuse'},
    {'ticket.prefix_whitelist': defaults['ticket']['prefix_whitelist'] + ['Security']},
    {'ticket.label_priority_scheme': 'priority-p0,priority-p1,priority-p2'},
    {'github_projects.owner': 'my-org', 'github_projects.board_number': 3,
     'github_projects.enable_auto_moves': True},
]


def check(document):
    blocks = re.findall(r'^```json\n(.*?)\n```', document, re.M | re.S)
    errors = []
    if len(blocks) != len(overrides):
        return ['JSON example count differs from the test specification']
    for number, (block, changes) in enumerate(zip(blocks, overrides), 1):
        expected = copy.deepcopy(defaults)
        for path, value in changes.items():
            parts = path.split('.')
            target = expected
            for part in parts[:-1]:
                target = target[part]
            target[parts[-1]] = value
        try:
            example = json.loads(block)
        except ValueError as error:
            errors.append(f'Example {number}: invalid JSON: {error}')
            continue

        def compare(actual, reference, path=''):
            if isinstance(actual, dict) and isinstance(reference, dict):
                for key, value in actual.items():
                    name = f'{path}.{key}' if path else key
                    if key not in reference:
                        errors.append(f'Example {number}: unknown key {name}')
                    else:
                        compare(value, reference[key], name)
            elif type(actual) is not type(reference) or actual != reference:
                errors.append(f'Example {number}: {path} differs from the expected value')

        compare(example, expected)
    return errors


errors = check(text)
for error in errors:
    print(f'FAIL: {error}')
passed = 0 if errors else 1
failed = 1 if errors else 0
if not errors:
    print('PASS: All JSON examples match defaults or specified overrides')
# Change example values to confirm that the check rejects differences.
for value in ('feature', 'Slice', 'revert', 'release', 'Security', 'In progress'):
    changed = re.sub(
        r'^```json\n(.*?)\n```',
        lambda match: match[0].replace(json.dumps(value), json.dumps('STALE'), 1),
        text, flags=re.M | re.S,
    )
    if changed != text and check(changed):
        passed += 1
        print(f'PASS: Detect a changed {value} value')
    else:
        failed += 1
        print(f'FAIL: Accept a changed {value} value')
print(f'Passed: {passed}  Failed: {failed}')
sys.exit(bool(failed))
PY
