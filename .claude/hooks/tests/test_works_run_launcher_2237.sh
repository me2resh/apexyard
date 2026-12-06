#!/bin/bash
# Offline launcher refusals and lifecycle fixtures. No live forge or HTTP calls.
# shellcheck source=/dev/null
. "$(dirname "$0")/_test-session-isolation.sh"
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
[ -x "$root/bin/apexyard-works-run" ]
python3 - "$root" <<'PY'
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

root = Path(sys.argv[1])
with tempfile.TemporaryDirectory() as temp:
    base = Path(temp).resolve()
    repo = base / 'repo'
    repo.mkdir()
    def git(*args):
        return subprocess.check_output(['git', '-C', str(repo), *args], text=True).strip()
    git('init', '-q')
    (repo / 'seed').write_text('printf "seed\\n" > order\nprintenv > environment\necho "$QA_VALUE"\n')
    (repo / 'start').write_text('echo start >> order\nsleep 100 &\necho $! > child\nwait\n')
    git('add', 'seed', 'start')
    tree = git('write-tree')
    fixture_env = dict(os.environ, GIT_AUTHOR_NAME='Fixture', GIT_AUTHOR_EMAIL='fixture@example.test',
                       GIT_COMMITTER_NAME='Fixture', GIT_COMMITTER_EMAIL='fixture@example.test')
    sha = subprocess.check_output(['git', '-C', str(repo), 'commit-tree', tree, '-m', 'offline fixture'],
                                  env=fixture_env, text=True).strip()
    git('update-ref', 'HEAD', sha)
    stubs = base / 'stubs'
    stubs.mkdir()
    (stubs / 'gh').write_text('#!/bin/sh\ncat "$TRUST_FILE"\n')
    (stubs / 'gh').chmod(0o755)
    trust_file = base / 'trust.json'
    registry = base / 'registry.yaml'
    env = dict(os.environ, PATH=str(stubs) + ':' + os.environ['PATH'], TRUST_FILE=str(trust_file),
               QA_VALUE='redact-me-2237', GH_TOKEN='must-not-inherit', BASH_ENV='/nonexistent')
    original = {'head': {'sha': sha, 'repo': {'full_name': 'acme/web'}},
                'base': {'repo': {'full_name': 'acme/web'}}, 'author_association': 'MEMBER'}
    def config(**overrides):
        value = dict(kind='web', start='/bin/bash start', seed='/bin/bash seed',
                     ready='http://127.0.0.1:39871/health', env=['QA_VALUE'],
                     ready_timeout_seconds=1, run_timeout_seconds=3)
        value.update(overrides)
        registry.write_text(json.dumps({'projects': [{'repo': 'acme/web', 'works_check': value}]}))
    # Stub curl through a fixture copy, preserving production's fixed absolute curl path.
    # This avoids socket use while exercising seed/start/ready and timeout cleanup.
    launcher = base / 'launcher'
    source = (root / 'bin/apexyard-works-run').read_text()
    curl = base / 'curl'
    curl.write_text('#!/bin/sh\ngrep -qx start "$HOME/../worktree/order" 2>/dev/null || exit 7\necho ready >> "$HOME/../worktree/order"\nexit 0\n')
    curl.chmod(0o755)
    source = source.replace("ROOT = Path(__file__).resolve().parent.parent", 'ROOT = Path(' + repr(str(root)) + ')')
    source = source.replace("'/usr/bin/curl'", repr(str(curl)))
    launcher.write_text(source)
    launcher.chmod(0o755)
    # Use the same launch routine with the fixture launcher.
    saved = root
    class FixtureRoot:
        def __truediv__(self, _other):
            return launcher
    root = FixtureRoot()
    curl.write_text("#!/bin/sh\nexit 7\n")
    index = 0
    def launch(trust=None, **options):
        global index
        index += 1
        trust_file.write_text(json.dumps(original if trust is None else trust))
        state = base / ('state' + str(index))
        args = dict(repo='acme/web', pr='1', sha=sha, checkout=str(repo), registry=str(registry),
                    **{'state-dir': str(state)})
        args.update(options)
        proc = subprocess.Popen([str(root / 'bin/apexyard-works-run')] +
                                [item for key, value in args.items() for item in ('--' + key, value)],
                                env=env, stdout=subprocess.PIPE, text=True)
        return proc, state
    def expect(reason, trust=None, **options):
        proc, state = launch(trust, **options)
        output = proc.communicate(timeout=25)[0]
        assert proc.returncode == 2, output
        result = json.loads((state / 'result.json').read_text())
        assert result['reason'] == reason, result
        assert not (state / 'worktree').exists()
        print('PASS:', reason)
    config()
    fork = json.loads(json.dumps(original))
    fork['head']['repo']['full_name'] = 'outside/web'
    expect('untrusted-needs-container', fork)
    for field in ('head', 'author_association'):
        missing = dict(original)
        del missing[field]
        expect('untrusted-needs-container', missing)
    malformed = json.loads(json.dumps(original))
    malformed['head']['repo']['full_name'] = None
    expect('untrusted-needs-container', malformed)
    outside = dict(original, author_association='CONTRIBUTOR')
    expect('untrusted-needs-container', outside)
    (stubs / 'gh').write_text('#!/bin/sh\nexit 1\n')
    expect('untrusted-needs-container')
    (stubs / 'gh').write_text('#!/bin/sh\ncat "$TRUST_FILE"\n')
    expect('invalid-sha', sha='123')
    expect('head-sha-mismatch', sha='a' * 40)
    different = json.loads(json.dumps(original))
    different['head']['sha'] = 'b' * 40
    expect('worktree-sha-mismatch', different, sha='b' * 40)
    config(run_timeout_seconds=0)
    expect('invalid-run-config')
    config(env=['BASH_ENV'])
    expect('unsafe-env-name')
    config(kind='native')
    expect('native-ui-not-supported')
    config(ready='https://example.test/health')
    expect('invalid-ready-url')
    config(kind='desktop-webview')
    expect('container-mode-not-supported')
    config()
    expect('app-not-ready')
    curl.write_text('#!/bin/sh\ngrep -qx start "$HOME/../worktree/order" 2>/dev/null || exit 7\necho ready >> "$HOME/../worktree/order"\nexit 0\n')
    config(seed='sleep 100', run_timeout_seconds=1)
    expect('run-timeout')
    curl.write_text('#!/bin/sh\nexit 0\n')
    config()
    expect('ready-port-in-use')
    curl.write_text('#!/bin/sh\ngrep -qx start "$HOME/../worktree/order" 2>/dev/null || exit 7\necho ready >> "$HOME/../worktree/order"\nexit 0\n')
    config(run_timeout_seconds=5)
    proc, state = launch()
    for _ in range(150):
        if (state / 'ready.json').exists() or proc.poll() is not None:
            break
        time.sleep(.05)
    assert (state / 'ready.json').exists(), proc.communicate()[0]
    wt = state / 'worktree'
    assert git('worktree', 'list', '--porcelain').find('detached') >= 0
    assert (wt / 'order').read_text().splitlines()[:3] == ['seed', 'start', 'ready']
    child = int((wt / 'child').read_text())
    environment = (wt / 'environment').read_text()
    assert 'GH_TOKEN=' not in environment and 'BASH_ENV=' not in environment
    assert 'QA_VALUE=redact-me-2237' in environment
    assert 'HOME=' + str(state / 'home') in environment
    proc.communicate(timeout=10)
    assert json.loads((state / 'result.json').read_text())['reason'] == 'run-timeout'
    assert 'redact-me-2237' not in (state / 'app.log').read_text()
    assert '[REDACTED]' in (state / 'app.log').read_text()
    assert not wt.exists()
    try:
        os.kill(child, 0)
    except ProcessLookupError:
        pass
    else:
        # A reaped process or a transient zombie cannot serve the app.
        ps = subprocess.run(['ps', '-o', 'stat=', '-p', str(child)], text=True, capture_output=True)
        assert not ps.stdout.strip() or ps.stdout.strip().startswith('Z'), ps.stdout
    print('PASS: seed/start/ready, clean environment, redaction, run-timeout, process and worktree cleanup')
    config(run_timeout_seconds=10)
    proc, state = launch()
    for _ in range(150):
        if (state / 'ready.json').exists() or proc.poll() is not None:
            break
        time.sleep(.05)
    assert (state / 'ready.json').exists()
    (state / 'stop').touch()
    proc.communicate(timeout=10)
    assert proc.returncode == 0
    assert json.loads((state / 'result.json').read_text())['reason'] == 'stopped'
    assert not (state / 'worktree').exists()
    print('PASS: explicit stop cleanup')
PY
