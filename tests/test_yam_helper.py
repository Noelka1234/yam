"""Exercise the local setup/migration CLI against a disposable fake Docker daemon."""

import json
import os
import shutil
import socket
import stat
import subprocess
import tarfile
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
import io, json, os, subprocess, sys, tarfile
from pathlib import Path
args = sys.argv[1:]
with open(os.environ['FAKE_LOG'], 'a') as log:
    log.write(json.dumps({'args': args, 'overrides': {key: os.environ.get(key) for key in ('MUSIC_PATH','SETUP_KEY','BIND_ADDRESS','MUSIC_PORT','COMPOSE_PROJECT_NAME')}})+'\\n')
if args[:2] == ['context','inspect']:
    print(os.environ.get('FAKE_ENDPOINT','unix:///var/run/docker.sock'))
elif args[:2] == ['ps','-aq']:
    print(os.environ.get('FAKE_CONTAINERS',''))
elif args[:2] == ['ps','-q']:
    print(os.environ.get('FAKE_VOLUME_USERS',''))
elif args[:3] == ['volume','ls','-q']:
    print(os.environ.get('FAKE_NAMED_VOLUMES','') if args[-1].startswith('name=') else os.environ.get('FAKE_VOLUMES',''))
elif args[0] == 'info' and os.environ.get('FAKE_INFO_FAIL'):
    sys.exit(1)
elif args[:2] == ['inspect','--format']:
    if 'State.Status' in args[2]:
        path = Path(os.environ['FAKE_STATE_FILE'])
        print(path.read_text() if path.exists() else os.environ.get('FAKE_STATE','exited'))
    elif '.Mounts' in args[2]:
        print(os.environ.get('FAKE_MOUNT','yam-test_library'))
    else:
        print(os.environ.get('FAKE_WORKDIR',''))
elif 'ps' in args and '--all' in args:
    print(os.environ.get('FAKE_EXISTING_SERVICE','test-container'))
elif 'run' in args and 'navidrome-backup.XXXXXXXX' in ' '.join(args):
    data = sys.stdin.buffer.read()
    Path(os.environ['FAKE_STREAM']).write_bytes(data)
    if os.environ.get('FAKE_STAGE'):
        sys.exit(subprocess.run(args[args.index('music')+1:], input=data).returncode)
elif 'exec' in args and 'apps.server.bootstrap' in args:
    print(args[args.index('--url')+1] + '/#yam-setup=fixture-link-not-real')
elif 'exec' in args and 'python' in args:
    if os.environ.get('FAKE_STATUS_FAIL'):
        sys.exit(1)
    print(os.environ.get('FAKE_STATUS', 'login'))
elif args == ['compose','up','--help']:
    print('old compose' if os.environ.get('FAKE_OLD_COMPOSE') else '--wait-timeout')
elif 'build' in args and os.environ.get('FAKE_BUILD_FAIL'):
    sys.exit(1)
elif 'stop' in args:
    Path(os.environ['FAKE_STATE_FILE']).write_text('exited')
elif 'start' in args:
    Path(os.environ['FAKE_STATE_FILE']).write_text('running')
elif 'run' in args and 'tar' in args:
    if os.environ.get('FAKE_BACKUP_FAIL'):
        sys.stdout.buffer.write(b'partial')
        sys.exit(1)
    with tarfile.open(fileobj=sys.stdout.buffer, mode='w|gz') as archive:
        contents = b'SQLite test data, not a real profile'
        info = tarfile.TarInfo('./library.db')
        info.size = len(contents)
        archive.addfile(info, io.BytesIO(contents))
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
               FAKE_STAGED_PATH=str(tmp_path / 'staged-path'),
               FAKE_STATE_FILE=str(tmp_path / 'service-state'))
    env.pop('DOCKER_HOST', None)
    env.pop('DOCKER_CONTEXT', None)

    def run(*args, **overrides):
        return subprocess.run(['bash', str(project / 'yam.sh'), *map(str, args)],
                              cwd=project, env=dict(env, **overrides), capture_output=True, text=True)

    def logs():
        p = Path(env['FAKE_LOG'])
        return [json.loads(line) for line in p.read_text().splitlines()] if p.exists() else []

    return project, media, run, logs, Path(env['FAKE_STREAM'])


@pytest.fixture
def free_port():
    # Developers may already have Yam or another service on 8080.
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        return str(sock.getsockname()[1])


def test_fresh_setup_preview_and_rerun(helper, free_port):
    project, media, run, logs, _ = helper
    preview = run('setup', '--music', media, '--port', '8081', '--dry-run')
    assert preview.returncode == 0, preview.stderr
    assert '127.0.0.1:8081' in preview.stdout
    assert not (project / '.env').exists()
    assert not logs()
    installed = run('setup', '--music', media, '--port', free_port,
                    MUSIC_PATH='/wrong', SETUP_KEY='unsafe', MUSIC_PORT='666',
                    BIND_ADDRESS='0.0.0.0', COMPOSE_PROJECT_NAME='other')
    assert installed.returncode == 0, installed.stderr
    envfile = project / '.env'
    initial = envfile.read_text()
    assert f"MUSIC_PATH='{media}'" in initial
    assert f'MUSIC_PORT={free_port}' in initial and 'BIND_ADDRESS=127.0.0.1' in initial
    assert stat.S_IMODE(envfile.stat().st_mode) == 0o600
    assert 'SETUP_KEY=' not in initial and initial.startswith('# Yam bootstrap v2\n')
    assert 'bash yam.sh bootstrap' in installed.stdout
    assert '#yam-setup=' not in installed.stdout
    assert f'http://127.0.0.1:{free_port}/' in installed.stdout
    up = next(entry for entry in logs() if 'up' in entry['args'] and '--help' not in entry['args'])
    assert up['args'][-6:] == ['up','--build','-d','--wait','--wait-timeout','120']
    assert all(value is None for value in up['overrides'].values())
    repeat = run('setup')
    assert repeat.returncode == 0, repeat.stderr
    assert envfile.read_text() == initial
    assert run('setup', '--music', media).returncode != 0
    assert envfile.read_text() == initial


def test_existing_config_and_docker_project_are_never_replaced(helper, free_port):
    project, media, run, logs, _ = helper
    original = 'SETUP_KEY=existing-secret\nMUSIC_PATH=/custom\n'
    (project / '.env').write_text(original)
    (project / '.env').chmod(0o600)
    result = run('setup', '--music', media, '--port', free_port)
    assert result.returncode != 0
    assert 'existing-secret' not in result.stderr
    assert (project / '.env').read_text() == original
    assert not logs()
    (project / '.env').unlink()
    assert run('setup', '--music', media, '--port', free_port, FAKE_VOLUMES='yam-test_library').returncode != 0
    assert not (project / '.env').exists()
    assert run('setup', '--music', media, '--port', free_port, FAKE_NAMED_VOLUMES='yam-test_library').returncode != 0
    assert run('setup', '--music', media, '--port', free_port, FAKE_CONTAINERS='other-container').returncode != 0
    assert not (project / '.env').exists()
    (project / 'docker-compose.override.yml').write_text('custom config')
    assert run('setup', '--music', media, '--port', free_port).returncode != 0
    assert not (project / '.env').exists()


def test_invalid_setup_preserves_safety(helper, free_port):
    project, media, run, logs, _ = helper
    assert run('setup', '--music', '/nonexistent').returncode != 0
    assert run('setup', '--music', media, '--port', '65536').returncode != 0
    assert run('setup', '--music', media, '--bind', '0.0.0.999').returncode != 0
    assert run('setup', '--music', media, '--port', free_port, FAKE_ENDPOINT='ssh://other').returncode != 0
    assert not (project / '.env').exists()
    fail = run('setup', '--music', media, '--port', free_port, FAKE_FAIL='1')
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


def commands(logs):
    return [entry['args'] for entry in logs]


def test_upgrade_builds_then_backs_up_original_data_before_restarting(helper, free_port):
    project, media, run, logs, _ = helper
    assert run('upgrade').returncode != 0
    assert not logs()
    assert run('setup', '--music', media, '--port', free_port).returncode == 0
    original = (project / '.env').read_bytes()
    before = len(logs())
    assert run('upgrade', '--dry-run').returncode == 0
    assert len(logs()) == before
    assert not (project / 'backups').exists()
    result = run('upgrade', FAKE_STATE='running', FAKE_CONTAINERS='test-container', FAKE_WORKDIR=str(project))
    assert result.returncode == 0, result.stderr
    actual = [args for args in commands(logs())[before:] if '--help' not in args]
    build = next(i for i, args in enumerate(actual) if 'build' in args)
    stop = next(i for i, args in enumerate(actual) if 'stop' in args)
    backup = next(i for i, args in enumerate(actual) if 'tar' in args)
    up = next(i for i, args in enumerate(actual) if 'up' in args)
    assert build < stop < backup < up and '--no-build' in actual[up]
    assert not any('down' in args or 'rm' in args for args in actual)
    assert (project / '.env').read_bytes() == original
    archives = list((project / 'backups').glob('*.tar.gz'))
    assert len(archives) == 1
    assert stat.S_IMODE(archives[0].stat().st_mode) == 0o600
    assert stat.S_IMODE(archives[0].parent.stat().st_mode) == 0o700
    with tarfile.open(archives[0]) as archive:
        assert archive.extractfile(archive.getmembers()[0]).read().startswith(b'SQLite test data')
    assert 'SETUP_KEY=' not in result.stderr


def test_failed_upgrade_never_replaces_old_container_without_backup(helper, free_port):
    project, media, run, logs, _ = helper
    result = run('setup', '--music', media, '--port', free_port, FAKE_INFO_FAIL='1')
    assert result.returncode != 0 and 'Cannot reach the local Docker engine' in result.stderr
    assert not (project / '.env').exists()
    result = run('setup', '--music', media, '--port', free_port, FAKE_OLD_COMPOSE='1')
    assert result.returncode != 0 and 'too old' in result.stderr
    assert not (project / '.env').exists()
    assert run('setup', '--music', media, '--port', free_port).returncode == 0
    options = dict(FAKE_STATE='running', FAKE_CONTAINERS='test-container', FAKE_WORKDIR=str(project))
    before = len(logs())
    result = run('upgrade', FAKE_BUILD_FAIL='1', **options)
    assert result.returncode != 0
    actual = [args for args in commands(logs())[before:] if '--help' not in args]
    assert not any('stop' in args or 'up' in args for args in actual)
    assert not list((project / 'backups').iterdir())
    before = len(logs())
    result = run('upgrade', FAKE_VOLUME_USERS='other-container', **options)
    assert result.returncode != 0 and 'Another running container' in result.stderr
    assert not any('tar' in args for args in commands(logs())[before:])
    before = len(logs())
    result = run('upgrade', FAKE_BACKUP_FAIL='1', **options)
    assert result.returncode != 0
    actual = [args for args in commands(logs())[before:] if '--help' not in args]
    assert any('stop' in args for args in actual) and any('start' in args for args in actual)
    assert not any('up' in args for args in actual)
    assert not list((project / 'backups').iterdir())
    before = len(logs())
    result = run('upgrade', FAKE_FAIL='1', **options)
    assert result.returncode != 0
    actual = [args for args in commands(logs())[before:] if '--help' not in args]
    assert any('up' in args for args in actual) and not any('start' in args for args in actual)
    assert len(list((project / 'backups').glob('*.tar.gz'))) == 1


def test_port_conflict_stops_before_writing_first_config(helper):
    project, media, run, logs, _ = helper
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        listener.listen()
        port = str(listener.getsockname()[1])
        failure = run('setup', '--music', media, '--port', port)
        assert failure.returncode != 0
        assert 'in use' in failure.stderr and '--port' in failure.stderr
        assert not (project / '.env').exists()
        assert not any('up' in args and '--help' not in args for args in commands(logs()))
    retry = run('setup', '--music', media, '--port', port)
    assert retry.returncode == 0, retry.stderr
    assert f'127.0.0.1:{port}:127.0.0.1:{port} user@server' in retry.stdout
    # Reusing a managed project must not reject the running project's own port.
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', int(port)))
        listener.listen()
        assert run('setup').returncode == 0


def test_status_is_read_only_and_distinguishes_setup_from_login(helper, free_port):
    project, media, run, logs, _ = helper
    assert run('status').returncode != 0
    assert not logs()
    assert run('setup', '--music', media, '--port', free_port).returncode == 0
    before = len(logs())
    envfile = project / '.env'
    initial = envfile.read_text()
    assert 'SETUP_KEY=' not in initial
    assert run('status', '--port', '1234').returncode != 0
    setup = run('status', FAKE_STATUS='setup', MUSIC_PORT='8888')
    assert setup.returncode == 0 and 'bash yam.sh bootstrap' in setup.stdout
    ready = run('status')
    assert ready.returncode == 0 and 'bash yam.sh bootstrap' not in ready.stdout
    for result in (setup, ready):
        assert f'http://127.0.0.1:{free_port}/' in result.stdout
        assert str(media) not in result.stdout
        assert '#yam-setup=' not in result.stdout + result.stderr
    stopped = run('status', FAKE_STATUS_FAIL='1')
    assert stopped.returncode != 0 and 'docker compose ps' in stopped.stderr
    assert '#yam-setup=' not in stopped.stdout + stopped.stderr
    assert envfile.read_text() == initial
    assert not any(set(args) & {'up', 'build', 'stop', 'run', 'start'} for args in commands(logs())[before:])
    assert run('status', FAKE_ENDPOINT='ssh://other').returncode != 0


def test_relative_music_path_ignores_shell_cdpath(helper):
    project, _, run, _, _ = helper
    music = project / 'media'
    music.mkdir()
    (project.parent / 'media').mkdir()
    result = run('setup', '--music', 'media', '--dry-run', CDPATH=str(project.parent))
    assert result.returncode == 0, result.stderr
    assert f'Music (read only): {music}' in result.stdout


def test_status_checks_ownership_and_handles_missing_media(helper, free_port):
    project, media, run, logs, _ = helper
    assert run('setup', '--music', media, '--port', free_port).returncode == 0
    before = len(logs())
    wrong = run('status', FAKE_CONTAINERS='other-container', FAKE_WORKDIR='/other')
    assert wrong.returncode != 0 and 'Another checkout' in wrong.stderr
    assert not any('exec' in args for args in commands(logs())[before:])

    media.rmdir()
    result = run('status', FAKE_CONTAINERS='our-container', FAKE_WORKDIR=str(project))
    assert result.returncode == 0, result.stderr
    assert 'music folder' in result.stderr.lower()
    assert str(media) not in result.stderr + result.stdout
    assert f'http://127.0.0.1:{free_port}/' in result.stdout
    assert run('setup').returncode != 0
    assert run('upgrade').returncode != 0

def test_bootstrap_link_and_legacy_config(helper, free_port):
    project, media, run, logs, _ = helper
    assert run('setup', '--music', media, '--port', free_port).returncode == 0
    config = project / '.env'
    initial = config.read_text()
    result = run('bootstrap')
    assert result.returncode == 0, result.stderr
    assert f'http://127.0.0.1:{free_port}/#yam-setup=' in result.stdout
    assert config.read_text() == initial
    legacy = initial.replace('# Yam bootstrap v2', '# Yam bootstrap v1').replace(
        'COMPOSE_PROJECT_NAME=', 'SETUP_KEY=' + 'a' * 64 + '\nCOMPOSE_PROJECT_NAME=')
    config.write_text(legacy)
    assert run('setup').returncode == 0
    assert config.read_text() == legacy
    status = run('status', FAKE_STATUS='setup')
    assert status.returncode == 0 and 'SETUP_KEY' in status.stdout
    assert 'a' * 64 not in status.stdout
    assert run('bootstrap').returncode != 0
