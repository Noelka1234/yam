#!/usr/bin/env bash
# Disposable integration test for the *actual* one-file Compose install.
# Only use on a dedicated test host with Docker; this creates/removes its own project.
set -euo pipefail
[[ ${YAM_TEST_INSTALL:-} == 1 ]] || { echo 'Set YAM_TEST_INSTALL=1 only on a dedicated test host.' >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
mode=${1:-legacy}
[[ "$mode" == legacy || "$mode" == next || "$mode" == pinned-link ]] || { echo 'Usage: check_source_compose.sh [legacy|next|pinned-link]' >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/yam-source-ci.XXXXXXXX")
project="yam-source-ci-$(basename "$work" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9')"
export COMPOSE_PROJECT_NAME="$project"
# Do not inherit host application settings or Compose file overrides.
unset MUSIC_PATH SETUP_KEY MUSIC_PORT BIND_ADDRESS SCAN_INTERVAL SECURE_COOKIE COMPOSE_FILE COMPOSE_ENV_FILES
if [[ "$mode" == next ]]; then
  compose_file="$root/compose.source.next.yml"
else
  cp "$root/compose.source.yml" "$work/compose.yaml"
  compose_file="$work/compose.yaml"
fi
cd "$work"
export YAM_INSTALL_MODE="$mode" YAM_COMPOSE_TEST_FILE="$compose_file"
compose() {
  local -a env_file=(--env-file /dev/null)
  [[ ! -f "$work/.env" ]] || env_file=(--env-file "$work/.env")
  docker compose -p "$project" "${env_file[@]}" -f "$compose_file" "$@"
}
cleanup() {
  # This is a newly generated, test-only name, never a caller-selected project.
  if [[ -f .env ]]; then compose down -v --remove-orphans >/dev/null 2>&1 || true; fi
  rm -rf -- "$work"
}
trap cleanup EXIT

# Make each required input independently fail closed.
if [[ "$mode" == legacy ]]; then
  if MUSIC_PATH=/nonexistent compose config -q >/dev/null 2>&1; then
    echo 'Missing setup key did not fail Compose config' >&2; exit 1
  fi
else
  MUSIC_PATH=/nonexistent compose config -q
fi
if SETUP_KEY=unused-test-only compose config -q >/dev/null 2>&1; then
  echo 'Missing music path did not fail Compose config' >&2; exit 1
fi

mkdir music
chmod 755 "$work" music
# Silent synthetic fixture, no copied media.
python3 - <<'PY'
import os, secrets, socket, wave
from pathlib import Path
with wave.open('music/Fixture Artist - Fixture Track.wav', 'wb') as out:
    out.setparams((1, 2, 8000, 0, 'NONE', 'not compressed'))
    out.writeframes(b'\0\0' * 8000)
with socket.socket() as sock:
    sock.bind(('127.0.0.1', 0))
    port = sock.getsockname()[1]
with os.fdopen(os.open('.env', os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), 'w') as env:
    env.write(f'MUSIC_PATH={Path("music").resolve()}\n')
    if os.environ['YAM_INSTALL_MODE'] == 'legacy':
        env.write(f'SETUP_KEY={secrets.token_hex(32)}\n')
    env.write(f'MUSIC_PORT={port}\n')
PY
before=$(sha256sum 'music/Fixture Artist - Fixture Track.wav')
compose config -q
compose up --build -d --wait --wait-timeout 120
container=$(compose ps -q music)
[[ -n "$container" ]]
docker inspect --format '{{.Config.User}}' "$container" | grep -qx listener
docker inspect --format '{{.HostConfig.ReadonlyRootfs}}' "$container" | grep -qx true
docker inspect --format '{{range .Mounts}}{{if eq .Destination "/music"}}{{.RW}}{{end}}{{end}}' "$container" | grep -qx false
# Verify an immutable revision on both pinned-release routes. The next
# template deliberately uses this exact local checkout before pinning it.
if [[ "$mode" != next ]]; then
  expected=$(sed -n 's/.*\.git#\([a-f0-9]\{40\}\)"$/\1/p' "$compose_file")
  [[ ${#expected} == 40 ]]
  docker inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$container" | grep -Fxq "$expected"
fi

python3 - <<'PY'
import http.cookiejar, json, os, subprocess, time, urllib.error, urllib.request
from urllib.parse import urlsplit
from pathlib import Path
config = dict(line.split('=', 1) for line in Path('.env').read_text().splitlines())
url = 'http://127.0.0.1:' + config['MUSIC_PORT']
client = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
def request(path, data=None):
    req = urllib.request.Request(url+path, data=json.dumps(data).encode() if data is not None else None,
                                 headers={'Content-Type':'application/json'})
    with client.open(req, timeout=5) as res:
        return json.load(res)
status = request('/api/status')
assert status['setup'] is True
credentials = {'name': 'Fixture Admin', 'password': 'fixture-test-password'}
if os.environ['YAM_INSTALL_MODE'] == 'legacy':
    assert status['keyRequired'] is True
    credentials['key'] = config['SETUP_KEY']
else:
    assert status['keyRequired'] is False and status['localSetupRequired'] is True
    try:
        request('/api/setup', credentials)
    except urllib.error.HTTPError as error:
        assert error.code == 403
    else:
        raise AssertionError('Fresh network-facing setup was not protected')
    issued = subprocess.check_output([
        'docker', 'compose', '-p', os.environ['COMPOSE_PROJECT_NAME'],
        '--env-file', str(Path('.env').resolve()), '-f', os.environ['YAM_COMPOSE_TEST_FILE'],
        'exec', '-T', 'music', 'python', '-m', 'apps.server.bootstrap', '--url', url,
    ], text=True)
    link = next(line for line in issued.splitlines() if line.startswith('http:'))
    credentials['setupToken'] = urlsplit(link).fragment.removeprefix('yam-setup=')
request('/api/setup', credentials)
for attempt in range(60):
    tracks = request('/api/tracks')
    if len(tracks) == 1:
        break
    time.sleep(1)
else:
    raise SystemExit('Synthetic WAV was not indexed')
track = tracks[0]
with client.open(url + f'/api/stream/{track["id"]}', timeout=5) as res:
    assert res.read(4) == b'RIFF'
print('Fresh setup, scan and local WAV stream passed')
PY
# Replace only this disposable project's container; persistent volume must survive.
compose up -d --force-recreate --no-build --wait --wait-timeout 120
python3 - <<'PY'
import http.cookiejar, json, urllib.request
from pathlib import Path
config = dict(line.split('=', 1) for line in Path('.env').read_text().splitlines())
url = 'http://127.0.0.1:' + config['MUSIC_PORT']
client = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
with client.open(url + '/api/status', timeout=5) as res:
    assert json.load(res)['setup'] is False
req = urllib.request.Request(url + '/api/login', data=json.dumps({'name':'Fixture Admin','password':'fixture-test-password'}).encode(),headers={'Content-Type':'application/json'})
with client.open(req, timeout=5) as res:
    assert res.status == 200
with client.open(url + '/api/tracks', timeout=5) as res:
    assert len(json.load(res)) == 1
print('Container recreation preserved the account and indexed track')
PY
[[ "$before" == "$(sha256sum 'music/Fixture Artist - Fixture Track.wav')" ]]
if [[ "$mode" == next ]]; then
  echo 'Next release local Compose template and private setup passed'
else
  echo 'Pinned remote-source Compose installation passed'
fi
