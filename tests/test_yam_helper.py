"""Exercise the local setup/migration CLI against a disposable fake Docker daemon."""

import json
import os
import shutil
import stat
import subprocess
from pathlib import Path

import pytest


@pytest.fixture
def helper(tmp_path):
    root = Path(__file__).resolve().parents[1]
    project = tmp_path / 'yam-test'
    project.mkdir()
    for name in ('yam.sh', 'Dockerfile', 'docker-compose.yml'):
        shutil.copy2(root / name, project / name)
    media = tmp_path / 'Music # $ and spaces'
    media.mkdir()
    fake = tmp_path / 'bin'
    fake.mkdir()
    docker = fake / 'docker'
    docker.write_text('''#!/usr/bin/env python3
import json, os, subprocess, sys
from pathlib import Path
args = sys.argv[1:]
with open(os.environ['FAKE_LOG'], 'a') as log:
    log.write(json.dumps({'args': args, 'overrides': {key: os.environ.get(key) for key in ('MUSIC_PATH','SETUP_KEY','BIND_ADDRESS','MUSIC_PORT','COMPOSE_PROJECT_NAME')}})+'\\n')
if args[:2] == ['context','inspect']:
    print(os.environ.get('FAKE_ENDPOINT','unix:///var/run/docker.sock'))
elif args[:2] == ['ps','-aq']:
    print(os.environ.get('FAKE_CONTAINERS',''))
elif args[:3] == ['volume','ls','-q']:
    print(os.environ.get('FAKE_NAMED_VOLUMES','') if args[-1].startswith('name=') else os.environ.get('FAKE_VOLUMES',''))
elif args[:2] == ['inspect','--format']:
    print(os.environ.get('FAKE_STATE','exited') if 'State.Status' in args[2] else os.environ.get('FAKE_WORKDIR',''))
elif args[:3] == ['compose','ps','--all']:
    print(os.environ.get('FAKE_EXISTING_SERVICE','test-container'))
elif 'run' in args and 'navidrome-backup.XXXXXXXX' in ' '.join(args):
    data = sys.stdin.buffer.read()
    Path(os.environ['FAKE_STREAM']).write_bytes(data)
    if os.environ.get('FAKE_STAGE'):
        sys.exit(subprocess.run(args[args.index('music')+1:], input=data).returncode)
elif 'up' in args and os.environ.get('FAKE_FAIL'):
    sys.exit(1)
''')
    docker.chmod(0o755)
    python = fake / 'python'
    python.write_text('''#!/usr/bin/env python3
import json, os, stat, sys
from pathlib import Path
backup = Path(sys.argv[sys.argv.index('--backup')+1])
assert stat.S_IMODE(backup.stat().st_mode) == 0o600
assert backup.read_bytes() == Path(os.environ['FAKE_STREAM']).read_bytes()
Path(os.environ['FAKE_STAGED_PATH']).write_text(str(backup))
''')
    python.chmod(0o755)
    env = dict(os.environ, PATH=str(fake) + ':' + os.environ['PATH'],
               FAKE_LOG=str(tmp_path / 'docker.log'), FAKE_STREAM=str(tmp_path / 'streamed'),
               FAKE_STAGED_PATH=str(tmp_path / 'staged-path'))
    env.pop('DOCKER_HOST', None)
    env.pop('DOCKER_CONTEXT', None)

    def run(*args, **overrides):
        return subprocess.run(['bash', str(project / 'yam.sh'), *map(str, args)],
                              cwd=project, env=dict(env, **overrides), capture_output=True, text=True)

    def logs():
        p = Path(env['FAKE_LOG'])
        return [json.loads(line) for line in p.read_text().splitlines()] if p.exists() else []

    return project, media, run, logs, Path(env['FAKE_STREAM'])


def test_fresh_setup_preview_and_rerun(helper):
    project, media, run, logs, _ = helper
    preview = run('setup', '--music', media, '--port', '8081', '--dry-run')
    assert preview.returncode == 0, preview.stderr
    assert '127.0.0.1:8081' in preview.stdout
    assert not (project / '.env').exists()
    assert not logs()
    installed = run('setup', '--music', media, '--port', '8081',
                    MUSIC_PATH='/wrong', SETUP_KEY='unsafe', MUSIC_PORT='666',
                    BIND_ADDRESS='0.0.0.0', COMPOSE_PROJECT_NAME='other')
    assert installed.returncode == 0, installed.stderr
    envfile = project / '.env'
    initial = envfile.read_text()
    assert f"MUSIC_PATH='{media}'" in initial
    assert 'MUSIC_PORT=8081' in initial and 'BIND_ADDRESS=127.0.0.1' in initial
    assert stat.S_IMODE(envfile.stat().st_mode) == 0o600
    key = next(line.split('=',1)[1] for line in initial.splitlines() if line.startswith('SETUP_KEY='))
    assert len(key) == 64 and key not in installed.stdout + installed.stderr
    assert 'http://127.0.0.1:8081/' in installed.stdout
    up = next(entry for entry in logs() if 'up' in entry['args'])
    assert up['args'][-6:] == ['up','--build','-d','--wait','--wait-timeout','120']
    assert all(value is None for value in up['overrides'].values())
    repeat = run('setup')
    assert repeat.returncode == 0, repeat.stderr
    assert envfile.read_text() == initial
    assert run('setup', '--music', media).returncode != 0
    assert envfile.read_text() == initial


def test_existing_config_and_docker_project_are_never_replaced(helper):
    project, media, run, logs, _ = helper
    original = 'SETUP_KEY=existing-secret\nMUSIC_PATH=/custom\n'
    (project / '.env').write_text(original)
    (project / '.env').chmod(0o600)
    result = run('setup', '--music', media)
    assert result.returncode != 0
    assert 'existing-secret' not in result.stderr
    assert (project / '.env').read_text() == original
    assert not logs()
    (project / '.env').unlink()
    assert run('setup', '--music', media, FAKE_VOLUMES='yam-test_library').returncode != 0
    assert not (project / '.env').exists()
    assert run('setup', '--music', media, FAKE_NAMED_VOLUMES='yam-test_library').returncode != 0
    assert run('setup', '--music', media, FAKE_CONTAINERS='other-container').returncode != 0
    assert not (project / '.env').exists()
    (project / 'docker-compose.override.yml').write_text('custom config')
    assert run('setup', '--music', media).returncode != 0
    assert not (project / '.env').exists()


def test_invalid_setup_preserves_safety(helper):
    project, media, run, logs, _ = helper
    assert run('setup', '--music', '/nonexistent').returncode != 0
    assert run('setup', '--music', media, '--port', '65536').returncode != 0
    assert run('setup', '--music', media, '--bind', '0.0.0.999').returncode != 0
    assert run('setup', '--music', media, FAKE_ENDPOINT='ssh://other').returncode != 0
    assert not (project / '.env').exists()
    fail = run('setup', '--music', media, FAKE_FAIL='1')
    assert fail.returncode != 0
    assert (project / '.env').exists()
    original = (project / '.env').read_text()
    assert run('setup').returncode == 0
    assert (project / '.env').read_text() == original


def test_migration_streams_local_backup_in_dry_run_and_requires_stopped_apply(helper):
    project, _, run, logs, streamed = helper
    backup = project / 'private backup.db'
    binary = b'SQLite format 3\x00fixture\xff\x00'
    backup.write_bytes(binary)
    backup.chmod(0o600)
    args = ('migrate','--backup',backup,'--source-user','Alice','--target-user','Yam profile')
    result = run(*args, FAKE_STAGE='1')
    assert result.returncode == 0, result.stderr
    assert streamed.read_bytes() == binary
    staged_path = Path((streamed.parent / 'staged-path').read_text())
    assert not staged_path.exists()  # shell EXIT trap removed the private temporary copy
    assert backup.read_bytes() == binary
    assert stat.S_IMODE(backup.stat().st_mode) == 0o600
    command = next(entry['args'] for entry in logs() if 'run' in entry['args'])
    assert '--apply' not in command and 'Yam profile' in command
    assert '-T' in command and '--rm' in command and '--no-deps' in command
    result = run(*args, '--apply', FAKE_STATE='running')
    assert result.returncode != 0 and 'Stop Yam' in result.stderr
    assert run(*args, FAKE_EXISTING_SERVICE='').returncode != 0
    result = run(*args, '--apply')
    assert result.returncode == 0, result.stderr
    command = [entry['args'] for entry in logs() if 'run' in entry['args']][-1]
    assert '--apply' in command
    assert run(*args, FAKE_ENDPOINT='tcp://remote:2376').returncode != 0
    Path(str(backup)+'-wal').touch()
    assert run(*args).returncode != 0
