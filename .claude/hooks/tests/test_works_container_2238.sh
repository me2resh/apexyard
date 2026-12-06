#!/bin/bash
# Offline Docker command and lifecycle fixtures for slice 4.
# shellcheck source=/dev/null
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
python3 - "$root" <<'PY'
import copy
import json
import os
from pathlib import Path
import signal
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
    (repo / 'works.Dockerfile').write_text('FROM fixture\n')
    (repo / 'escape.Dockerfile').symlink_to('/etc/passwd')
    git('add', 'works.Dockerfile')
    tree = git('write-tree')
    fixture_env = dict(os.environ, GIT_AUTHOR_NAME='Fixture', GIT_AUTHOR_EMAIL='fixture@example.test',
                       GIT_COMMITTER_NAME='Fixture', GIT_COMMITTER_EMAIL='fixture@example.test')
    sha = subprocess.check_output(['git', '-C', str(repo), 'commit-tree', tree, '-m', 'offline fixture'],
                                  env=fixture_env, text=True).strip()
    git('update-ref', 'HEAD', sha)
    stubs = base / 'stubs'
    stubs.mkdir()
    trust_file, registry, calls = (base / x for x in ('trust', 'registry', 'calls'))
    (stubs / 'gh').write_text('#!/bin/sh\ncat "$TRUST_FILE"\n')
    (stubs / 'gh').chmod(0o755)
    docker = stubs / 'docker'
    docker.write_text('''#!/usr/bin/env python3
import json, os, sys, time
from pathlib import Path
args = sys.argv[1:]
base = Path(__file__).parent.parent
options = json.loads((base / 'options').read_text())
with open(base / 'calls', 'a') as stream:
    stream.write(json.dumps({'args': args, 'qa': os.environ.get('QA_VALUE'), 'failed': options.get('RUN_FAIL'), 'env': dict(os.environ)}) + '\\n')
if args[0] == 'build':
    assert Path(args[-1], 'works.Dockerfile').is_file()
    assert Path(args[args.index('--file') + 1]).is_file()
    if options.get('BUILD_FAIL'): sys.exit(1)
    if options.get('BUILD_WAIT'): time.sleep(100)
if args[0] == 'run':
    print(os.environ.get('QA_VALUE', ''), flush=True)
    if options.get('RUN_FAIL'): sys.exit(int(options['RUN_FAIL']))
    time.sleep(100)
''')
    docker.chmod(0o755)
    curl = base / 'curl'
    curl.write_text('''#!/usr/bin/env python3
import json, sys
from pathlib import Path
# HOME is the launcher's scratch HOME. Docker writes a run record first.
state = Path(__import__('os').environ['HOME']).parent
calls = state.parent / 'calls'
records = [json.loads(line) for line in calls.read_text().splitlines()] if calls.exists() else []
if not any(r['args'][0] == 'run' and not r.get('failed') for r in records): sys.exit(7)
if (state.parent / 'not-ready').exists(): print('{"value":{"ready":false}}')
else: print('{"value":{"ready":true}}')
''')
    curl.chmod(0o755)
    launcher = base / 'launcher'
    source = (root / 'bin/apexyard-works-run').read_text()
    source = source.replace('ROOT = Path(__file__).resolve().parent.parent', 'ROOT = Path(' + repr(str(root)) + ')')
    source = source.replace("'/usr/bin/curl'", repr(str(curl)))
    launcher.write_text(source)
    launcher.chmod(0o755)
    real_git = subprocess.check_output(['which', 'git'], text=True).strip()
    probe = base / 'git-probe'
    probe.write_text('#!/bin/sh\ncase " $* " in *" checkout "*|*" worktree add "*) exit 99;; esac\nexec ' + real_git + ' "$@"\n')
    probe.chmod(0o755)
    source = source.replace("['git',", '[' + repr(str(probe)) + ',')
    launcher.write_text(source)
    original = {'head': {'sha': sha, 'repo': {'full_name': 'acme/web'}},
                'base': {'repo': {'full_name': 'acme/web'}}, 'author_association': 'MEMBER'}
    fork = copy.deepcopy(original)
    fork['head']['repo']['full_name'] = 'outside/web'
    env = dict(os.environ, PATH=str(stubs) + ':' + os.environ['PATH'], TRUST_FILE=str(trust_file),
               CALLS=str(calls), QA_VALUE='redact-container-2238', GH_TOKEN='do-not-forward', GITHUB_TOKEN='github-probe', SSH_AUTH_SOCK='socket-probe',
               AWS_SECRET_ACCESS_KEY='aws-probe', GOOGLE_TOKEN='google-probe', AZURE_TOKEN='azure-probe')
    index = 0
    def launch(kind='web', trust=fork, container=None, extra=None, **overrides):
        global index
        index += 1
        calls.write_text('')
        (base / 'options').write_text(json.dumps(extra or {}))
        trust_file.write_text(json.dumps(trust))
        cfg = dict(kind=kind, required=True, seed='echo seed; exit 0', start='echo start; sleep 100',
                   env=['QA_VALUE'], ready='http://127.0.0.1:39872/status',
                   ready_timeout_seconds=2, run_timeout_seconds=8,
                   container=container if container is not None else dict(dockerfile='works.Dockerfile', app_port=39872, webdriver_port=39872))
        cfg.update(overrides)
        registry.write_text(json.dumps({'projects': [{'repo': 'acme/web', 'works_check': cfg}]}))
        state = base / ('state' + str(index))
        args = ['--repo', 'acme/web', '--pr', '1', '--sha', sha, '--checkout', str(repo),
                '--registry', str(registry), '--state-dir', str(state)]
        proc = subprocess.Popen([str(launcher), *args], env=dict(env, **(extra or {})), stdout=subprocess.PIPE, text=True)
        return proc, state
    def records():
        return [json.loads(line) for line in calls.read_text().splitlines()]
    def finish(proc, state, reason):
        output = proc.communicate(timeout=15)[0]
        result = json.loads((state / 'result.json').read_text())
        assert result['reason'] == reason, (result, output)
        assert proc.returncode == (0 if reason == 'stopped' else 2)
        assert not (state / 'worktree').exists()
        return records()
    def ready(proc, state):
        for _ in range(160):
            if (state / 'ready.json').exists() or proc.poll() is not None: break
            time.sleep(.05)
        assert (state / 'ready.json').exists(), proc.communicate(timeout=15)[0]
        return json.loads((state / 'ready.json').read_text())
    trusts = [fork, dict(original, author_association='CONTRIBUTOR'), {},
              dict(original, author_association=None)]
    for kind, trust in [('web', t) for t in trusts] + [('desktop-webview', original)]:
        proc, state = launch(kind=kind, trust=trust)
        info = ready(proc, state)
        assert info['mode'] == 'container' and info['sha'] == sha
        (state / 'stop').touch()
        rec = finish(proc, state, 'stopped')
        build, run = (next(r for r in rec if r['args'][0] == x) for x in ('build', 'run'))
        for record in rec:
            observed = record['env']
            assert not any(k.startswith(('GH_', 'GITHUB_', 'AWS_', 'GOOGLE_', 'AZURE_')) or k == 'SSH_AUTH_SOCK' for k in observed), observed
            assert observed['HOME'] == str(state / 'home')
            assert observed['PATH'] == '/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin'
        assert build['args'][-1] == str(state / 'worktree')
        assert '--env' not in build['args'] and '--build-arg' not in build['args']
        args = run['args']
        assert args[args.index('--publish') + 1] == '127.0.0.1:39872:39872'
        assert '--env' in args and args[args.index('--env') + 1] == 'QA_VALUE'
        assert 'GH_TOKEN' not in ' '.join(args) and 'redact-container-2238' not in ' '.join(args)
        assert run['qa'] == 'redact-container-2238'
        assert args[-2:] == ['echo seed; exit 0', 'echo start; sleep 100']
        assert not any(a in args for a in ('-v', '--volume', '--mount', '--privileged', '--network'))
        assert any(r['args'][:2] == ['rm', '--force'] for r in rec)
        assert any(r['args'][:3] == ['image', 'rm', '--force'] for r in rec)
        assert '[REDACTED]' in (state / 'app.log').read_text()
    print('PASS: desktop, fork, outside author, failed trust lookup, loopback ports, environment, command order and cleanup')
    proc, state = launch(kind='desktop-webview', run_timeout_seconds=1, extra={'BUILD_WAIT': '1'})
    finish(proc, state, 'run-timeout')
    proc, state = launch(extra={'BUILD_FAIL': '1'})
    finish(proc, state, 'container-build-failed')
    proc, state = launch(extra={'RUN_FAIL': '1'})
    finish(proc, state, 'app-not-ready')
    proc, state = launch(extra={'RUN_FAIL': '76'})
    finish(proc, state, 'seed-failed')
    launcher.write_text(source.replace("shutil.which('docker')", 'None'))
    proc, state = launch()
    finish(proc, state, 'no-container-runtime')
    launcher.write_text(source)
    (stubs / 'gh').write_text('#!/bin/sh\nexit 1\n')
    proc, state = launch()
    ready(proc, state)
    (state / 'stop').touch()
    finish(proc, state, 'stopped')
    (stubs / 'gh').write_text('#!/bin/sh\ncat "$TRUST_FILE"\n')
    (base / 'not-ready').touch()
    proc, state = launch(kind='desktop-webview', ready_timeout_seconds=1)
    finish(proc, state, 'app-not-ready')
    (base / 'not-ready').unlink()
    proc, state = launch(run_timeout_seconds=2)
    ready(proc, state)
    finish(proc, state, 'run-timeout')
    proc, state = launch()
    ready(proc, state)
    proc.send_signal(signal.SIGTERM)
    finish(proc, state, 'interrupted')
    for container in ({}, {'dockerfile': '../outside', 'app_port': 39872},
                      {'dockerfile': '/etc/passwd', 'app_port': 39872},
                      {'dockerfile': 'escape.Dockerfile', 'app_port': 39872},
                      {'dockerfile': 'works.Dockerfile', 'app_port': True},
                      {'dockerfile': 'works.Dockerfile', 'app_port': 65536}):
        proc, state = launch(container=container)
        finish(proc, state, 'invalid-container-config')
        assert not any(r['args'][0] == 'run' for r in records())
    proc, state = launch(ready='http://127.0.0.1:39999/health')
    finish(proc, state, 'invalid-ready-url')
    proc, state = launch(kind='native')
    finish(proc, state, 'native-ui-not-supported')
    assert not records()
    # Reject an archive containing a symlink outside the build context.
    git('add', 'escape.Dockerfile')
    tree = git('write-tree')
    sha = subprocess.check_output(['git', '-C', str(repo), 'commit-tree', tree, '-m', 'unsafe archive fixture'],
                                  env=fixture_env, text=True).strip()
    fork['head']['sha'] = sha
    proc, state = launch(container={'dockerfile': 'escape.Dockerfile', 'app_port': 39872})
    finish(proc, state, 'invalid-container-config')
    assert not records()
    print('PASS: build failure/timeout, app exit, seed failure, missing Docker, failed forge read, false desktop readiness, whole-run timeout, signal, invalid config, native refusal')
PY
