#!/bin/bash
# Instruction wiring checks. Live browser evidence remains an orchestrator check.
# shellcheck source=/dev/null
. "$(dirname "$0")/_test-session-isolation.sh"
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
python3 - "$root" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
skill = (root / '.claude/skills/works-check/SKILL.md').read_text()
for term in ('invalid-container-config', 'no-scenarios', 'smoke only', 'run-timeout',
             'tracker_review_submit', 'ready.json', 'result.json', '$state/stop',
             'Discard the result if the head moved', 'Never edit a posted verdict'):
    assert term in skill, term
for term in ('container.app_port', 'container.webdriver_port', '127.0.0.1', 'value.ready',
             'no-container-runtime', 'bin/apexyard-wd', 'native UI not supported yet'):
    assert term in skill, term
assert 'untrusted-needs-container' not in skill
assert 'container-mode-not-supported' not in skill
assert 'whose HEAD equals' not in skill
assert skill.index('Read forge trust metadata') < skill.index('Fetch the PR head ref')
assert 'without checkout' in skill
assert 'git -c core.hooksPath=/dev/null fetch' in skill
assert "first checkout" in skill
review = (root / '.claude/skills/code-review/SKILL.md').read_text()
assert 'With `required: true`, call it without a question, regardless of `qa.pre_merge_offer`.' in review
assert 'calling `/works-check` on yes or always' in review
for file in ('.claude/agents/qa-engineer.md', 'roles/engineering/qa-engineer.md'):
    text = (root / file).read_text()
    assert 'Stay on the ready URL origin. Make no forge writes except the verdict stamp.' in text
    for term in ('## Works verdict', 'fresh page load', 'flaky', 'control table',
                 'expected effect, actual effect, and evidence', 'one PASS, FAIL, or INCOMPLETE row per scenario',
                 'status=WORKS kind=web', 'no-scenarios', 'watch-requests', 'Native IPC', 'End the WebDriver session', 'smoke only', 'Never carry a works verdict'):
        assert term in text, (file, term)
print('PASS: entry point, required and optional routing, scenario walk, control sweep, retry, stamp and cleanup instructions')
PY
