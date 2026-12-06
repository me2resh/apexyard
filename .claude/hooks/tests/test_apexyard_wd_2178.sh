#!/bin/bash
# Recorded curl request fixtures. No socket, browser, container, or network.
# shellcheck source=/dev/null
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/_test-session-isolation.sh"
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
[ -x "$root/bin/apexyard-wd" ]
python3 - "$root" <<'PY'
import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(sys.argv[1])
with tempfile.TemporaryDirectory() as temp:
    path = Path(temp)
    curl = path / 'curl'
    curl.write_text('''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
body = json.loads(sys.stdin.read()) if '--data-binary' in args else None
Path(os.environ['RECORD']).write_text(json.dumps({'args': args, 'body': body}))
print(json.dumps({'value': json.loads(os.environ['VALUE'])}))
print(os.environ.get('STATUS', '200'), end='')
''')
    curl.chmod(0o755)
    record = path / 'record'
    env = dict(os.environ, PATH=str(path) + ':' + os.environ['PATH'], RECORD=str(record))
    def run(verb, *args, value=None, status='200', success=True, session=True):
        record.unlink(missing_ok=True)
        result = subprocess.run([str(root / 'bin/apexyard-wd'), '--url', 'http://127.0.0.1:4444'] +
                                (['--session', 'sid-1'] if session else []) + [verb, *args],
                                text=True, capture_output=True,
                                env=dict(env, VALUE=json.dumps(value), STATUS=status))
        assert (result.returncode == 0) == success, (verb, result.stdout, result.stderr)
        return result, json.loads(record.read_text()) if record.exists() else None
    def check(record, method, endpoint, body):
        args = record['args']
        assert args[args.index('--request') + 1] == method, record
        assert 'http://127.0.0.1:4444' + endpoint in args, record
        assert record['body'] == body, record
        assert '--noproxy' in args and '--location' not in args
    result, rec = run('session', '{"tauri:options":{"application":"/app/test"}}',
                      value={'sessionId': 'sid-1', 'capabilities': {}}, session=False)
    check(rec, 'POST', '/session', {'capabilities': {'alwaysMatch': {'tauri:options': {'application': '/app/test'}}}})
    assert result.stdout.strip() == 'sid-1'
    result, rec = run('find', '#save"\\', value={'element-6066-11e4-a52e-4f735466cecf': 'element-1'})
    check(rec, 'POST', '/session/sid-1/element', {'using': 'css selector', 'value': '#save"\\'})
    assert result.stdout.strip() == 'element-1'
    _, rec = run('click', 'element-1')
    check(rec, 'POST', '/session/sid-1/element/element-1/click', {})
    text = 'héllo "\\\n🌍'
    _, rec = run('type', 'element-1', text)
    check(rec, 'POST', '/session/sid-1/element/element-1/value', {'text': text, 'value': list(text)})
    for verb, endpoint, value in [('text', '/element/element-1/text', 'saved'), ('source', '/source', '<html/>')]:
        result, rec = run(verb, *(['element-1'] if verb == 'text' else []), value=value)
        check(rec, 'GET', '/session/sid-1' + endpoint, None)
        assert result.stdout.strip() == value
    png = b'\x89PNG\r\n\x1a\nfixture'
    _, rec = run('screenshot', str(path / 'evidence.png'), value=base64.b64encode(png).decode())
    check(rec, 'GET', '/session/sid-1/screenshot', None)
    assert (path / 'evidence.png').read_bytes() == png
    _, rec = run('watch-requests', value=True)
    script = rec['body']['script']
    check(rec, 'POST', '/session/sid-1/execute/sync', {'script': script, 'args': []})
    assert 'window.fetch' in script and 'XMLHttpRequest.prototype' in script and '1000' in script
    value = [{'method': 'POST', 'url': '/save', 'status': 200}]
    result, rec = run('requests', value=value)
    check(rec, 'POST', '/session/sid-1/execute/sync', {'script': 'return window.__apexyardRequests || [];', 'args': []})
    assert json.loads(result.stdout) == value
    _, rec = run('end')
    check(rec, 'DELETE', '/session/sid-1', None)
    result, _ = run('source', value={'error': 'invalid session id', 'message': 'expired'}, status='404', success=False)
    assert 'HTTP 404' in result.stderr and 'invalid session id' in result.stderr
    for verb, args in [('execute', ('alert(1)',)), ('watch-requests', ('alert(1)',)),
                       ('click', ('../execute',)), ('session', ('[]',))]:
        _, rec = run(verb, *args, success=False)
        assert rec is None
    result, rec = run('source', success=False, session=False)
    assert rec is None
    print('PASS: all ten verbs, JSON escaping, W3C IDs, PNG decoding, HTTP errors, script and path rejection')
PY
