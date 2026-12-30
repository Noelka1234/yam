#!/usr/bin/env bash
# Disposable integration test for the *actual* one-file Compose install.
# Only use on a dedicated test host with Docker; this creates/removes its own project.
set -euo pipefail
[[ ${YAM_TEST_INSTALL:-} == 1 ]] || { echo 'Set YAM_TEST_INSTALL=1 only on a dedicated test host.' >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/yam-source-ci.XXXXXXXX")
project="yam-source-ci-$(basename "$work" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9')"
export COMPOSE_PROJECT_NAME="$project"
# Do not inherit host application settings or Compose file overrides.
unset MUSIC_PATH SETUP_KEY MUSIC_PORT BIND_ADDRESS SCAN_INTERVAL SECURE_COOKIE COMPOSE_FILE COMPOSE_ENV_FILES
cp "$root/compose.source.yml" "$work/compose.yaml"
cd "$work"
compose() { docker compose -p "$project" -f "$work/compose.yaml" "$@"; }
cleanup() {
  # This is a newly generated, test-only name, never a caller-selected project.
  if [[ -f .env ]]; then compose down -v --remove-orphans >/dev/null 2>&1 || true; fi
  rm -rf -- "$work"
}
trap cleanup EXIT

# Make each required input independently fail closed.
if MUSIC_PATH=/nonexistent compose config -q >/dev/null 2>&1; then
  echo 'Missing setup key did not fail Compose config' >&2; exit 1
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
    env.write(f'SETUP_KEY={secrets.token_hex(32)}\nMUSIC_PORT={port}\n')
PY
before=$(sha256sum 'music/Fixture Artist - Fixture Track.wav')
compose config -q
compose up --build -d --wait --wait-timeout 120
container=$(compose ps -q music)
[[ -n "$container" ]]
docker inspect --format '{{.Config.User}}' "$container" | grep -qx listener
docker inspect --format '{{.HostConfig.ReadonlyRootfs}}' "$container" | grep -qx true
docker inspect --format '{{range .Mounts}}{{if eq .Destination "/music"}}{{.RW}}{{end}}{{end}}' "$container" | grep -qx false
# Verify actual immutable revision and absence of unexpected build sources.
expected=$(sed -n 's/.*\.git#\([a-f0-9]\{40\}\)"$/\1/p' compose.yaml)
[[ ${#expected} == 40 ]]
docker inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$container" | grep -Fxq "$expected"

python3 - <<'PY'
import http.cookiejar, json, time, urllib.request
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
assert status['setup'] is True and status['keyRequired'] is True
request('/api/setup', {'name': 'Fixture Admin', 'password': 'fixture-test-password', 'key': config['SETUP_KEY']})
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
echo 'Pinned remote-source Compose installation passed'
