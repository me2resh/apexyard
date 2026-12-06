#!/bin/bash
# Offline launcher refusals and lifecycle fixtures. No live forge or HTTP calls.
# shellcheck source=/dev/null
. "$(dirname "$0")/_test-session-isolation.sh"
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
[ -x "$root/bin/apexyard-works-run" ]
if [ -z "${WORKS_REGRESSION:-}" ]; then
    for regression in git-isolation head-independent missing-commit slow-add credential-names api-inputs sighup; do
        WORKS_REGRESSION=$regression /bin/bash "$0"
    done
fi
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
    # Each regression can run independently against the archived base.
    regression = os.environ.get('WORKS_REGRESSION')
    if regression:
        import signal
        config()
        if regression == 'git-isolation':
            hooks = repo / '.githooks'
            hooks.mkdir()
            leak = base / 'hook-env'
            hook = hooks / 'post-checkout'
            hook.write_text('#!/bin/sh\nprintenv > ' + str(leak) + '\n')
            hook.chmod(0o755)
            git('add', '.githooks')
            tree = git('write-tree')
            sha = subprocess.check_output(['git', '-C', str(repo), 'commit-tree', tree, '-m', 'hook fixture'],
                                          env=fixture_env, text=True).strip()
            git('update-ref', 'HEAD', sha)
            original['head']['sha'] = sha
            git('config', 'core.hooksPath', '.githooks')
            real_git = subprocess.check_output(['which', 'git'], text=True).strip()
            audit = base / 'git-env'
            wrapper = base / 'git-probe'
            wrapper.write_text('#!/bin/sh\nprintenv >> ' + str(audit) + '\nexec ' + real_git + ' "$@"\n')
            wrapper.chmod(0o755)
            launcher.write_text(source.replace("['git',", '[' + repr(str(wrapper)) + ','))
            env.update(SSH_AUTH_SOCK='socket-probe', AWS_SECRET_ACCESS_KEY='aws-probe',
                       GOOGLE_TOKEN='google-probe', AZURE_TOKEN='azure-probe', GITHUB_TOKEN='github-probe')
            expect('app-not-ready')
            assert not leak.exists(), 'post-checkout hook ran'
            observed = audit.read_text()
            for name in ('GH_TOKEN', 'GITHUB_TOKEN', 'SSH_AUTH_SOCK', 'AWS_SECRET_ACCESS_KEY',
                         'GOOGLE_TOKEN', 'AZURE_TOKEN', 'BASH_ENV', 'QA_VALUE'):
                assert name + '=' not in observed, name
            assert 'HOME=' + env['HOME'] + '\n' not in observed
            assert 'PATH=/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin' in observed
        elif regression == 'head-independent':
            git('update-ref', 'HEAD', '0' * 40, sha)
            expect('app-not-ready')
        elif regression == 'missing-commit':
            missing = json.loads(json.dumps(original))
            missing['head']['sha'] = 'b' * 40
            expect('missing-commit', missing, sha='b' * 40)
        elif regression == 'slow-add':
            real_git = subprocess.check_output(['which', 'git'], text=True).strip()
            wrapper = base / 'slow-git'
            wrapper.write_text('#!/bin/sh\n' + real_git + ' "$@"\nstatus=$?\ncase " $* " in *" worktree add "*) exec sleep 30;; esac\nexit "$status"\n')
            wrapper.chmod(0o755)
            launcher.write_text(source.replace("['git',", '[' + repr(str(wrapper)) + ','))
            config(run_timeout_seconds=1)
            before = time.monotonic()
            proc, state = launch()
            proc.communicate(timeout=24)
            assert not (state / 'worktree').exists(), 'partial add survived'
            assert json.loads((state / 'result.json').read_text())['reason'] == 'run-timeout'
            assert time.monotonic() - before < 5, 'add ignored run deadline'
            assert str(state / 'worktree') not in git('worktree', 'list', '--porcelain')
        elif regression == 'credential-names':
            for name in ('GH_TOKEN', 'GITHUB_TOKEN', 'GH_CUSTOM', 'GITHUB_CUSTOM',
                         'SSH_AUTH_SOCK', 'AWS_SECRET_ACCESS_KEY', 'GOOGLE_TOKEN', 'AZURE_TOKEN'):
                config(env=[name])
                expect('unsafe-env-name')
        elif regression == 'api-inputs':
            expect('invalid-pr', pr='../1')
            expect('invalid-repo', repo='acme/web/pulls')
        elif regression == 'sighup':
            curl.write_text('#!/bin/sh\ngrep -qx start "$HOME/../worktree/order" 2>/dev/null || exit 7\nexit 0\n')
            config(run_timeout_seconds=10)
            proc, state = launch()
            for _ in range(150):
                if (state / 'ready.json').exists() or proc.poll() is not None:
                    break
                time.sleep(.05)
            assert (state / 'ready.json').exists()
            proc.send_signal(signal.SIGHUP)
            proc.communicate(timeout=5)
            try:
                assert not (state / 'worktree').exists()
                assert json.loads((state / 'result.json').read_text())['reason'] == 'interrupted'
            finally:
                # The base has no HUP cleanup. Reap its fixture process and worktree.
                child_file = state / 'worktree' / 'child'
                if child_file.exists():
                    child = int(child_file.read_text())
                    try:
                        os.killpg(os.getpgid(child), signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                    git('worktree', 'remove', '--force', str(state / 'worktree'))
        else:
            raise AssertionError(regression)
        print('PASS regression:', regression)
        sys.exit(0)
    config()
    fork = json.loads(json.dumps(original))
    fork['head']['repo']['full_name'] = 'outside/web'
    expect('invalid-container-config', fork)
    for field in ('head', 'author_association'):
        missing = dict(original)
        del missing[field]
        expect('invalid-container-config', missing)
    malformed = json.loads(json.dumps(original))
    malformed['head']['repo']['full_name'] = None
    expect('invalid-container-config', malformed)
    outside = dict(original, author_association='CONTRIBUTOR')
    expect('invalid-container-config', outside)
    (stubs / 'gh').write_text('#!/bin/sh\nexit 1\n')
    expect('invalid-container-config')
    (stubs / 'gh').write_text('#!/bin/sh\ncat "$TRUST_FILE"\n')
    expect('invalid-sha', sha='123')
    expect('head-sha-mismatch', sha='a' * 40)
    different = json.loads(json.dumps(original))
    different['head']['sha'] = 'b' * 40
    expect('missing-commit', different, sha='b' * 40)
    config(run_timeout_seconds=0)
    expect('invalid-run-config')
    config(env=['BASH_ENV'])
    expect('unsafe-env-name')
    config(kind='native')
    expect('native-ui-not-supported')
    config(ready='https://example.test/health')
    expect('invalid-ready-url')
    config(kind='desktop-webview')
    expect('invalid-container-config')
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
