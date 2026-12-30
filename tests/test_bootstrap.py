"""Private first-run browser link and legacy setup compatibility."""
import asyncio
import hashlib
import os
import subprocess
import sys
import threading
from urllib.parse import urlsplit

import pytest

from apps.server import bootstrap
from apps.server.main import DB, create_app


ADMIN = {"name": "First admin", "password": "private-fixture-password"}


@pytest.fixture
async def first_run(tmp_path, monkeypatch, aiohttp_client):
    music = tmp_path / "music"
    music.mkdir()
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("MUSIC_DIRS", str(music))
    monkeypatch.delenv("SETUP_KEY", raising=False)
    monkeypatch.delenv("SECURE_COOKIE", raising=False)
    return await aiohttp_client(create_app())


def local_link(*args):
    return subprocess.run(
        [sys.executable, "-m", "apps.server.bootstrap", *args],
        capture_output=True, text=True, timeout=15, env=os.environ,
    )


async def test_unconfigured_public_port_never_allows_keyless_setup(first_run):
    c = first_run
    status = await (await c.get("/api/status")).json()
    assert status["setup"] is True and status["localSetupRequired"] is True
    assert status["keyRequired"] is False
    # Actual socket peer is loopback, as it would be behind a local proxy.
    # Neither a LAN nor public caller can assert local identity via headers.
    for host in ("127.0.0.1:8080", "192.168.1.20:8080", "music.example.test"):
        headers = {
            "Host": host, "Origin": f"http://{host}",
            "X-Forwarded-For": "127.0.0.1", "X-Real-IP": "127.0.0.1",
            "X-Forwarded-Host": "localhost", "X-Forwarded-Proto": "http",
            "Forwarded": "for=127.0.0.1;host=localhost",
        }
        for details in (ADMIN, {**ADMIN, "key": ""}, {**ADMIN, "setupToken": "A" * 43}):
            assert (await c.post("/api/setup", json=details, headers=headers)).status == 403
    assert (await c.post("/api/bootstrap", json={})).status != 200
    assert c.app[DB].execute("SELECT count(*) FROM users").fetchone()[0] == 0
    assert c.app[DB].execute("SELECT count(*) FROM bootstrap_token").fetchone()[0] == 0


async def test_local_shell_issues_private_fragment_and_one_use(first_run):
    c = first_run
    result = local_link("--url", "http://127.0.0.1:8040")
    assert result.returncode == 0, result.stderr
    url = next(line for line in result.stdout.splitlines() if line.startswith("http:"))
    parsed = urlsplit(url)
    assert parsed.netloc == "127.0.0.1:8040" and not parsed.query
    token = parsed.fragment.removeprefix("yam-setup=")
    row = c.app[DB].execute("SELECT digest,expires FROM bootstrap_token").fetchone()
    assert row["digest"] == hashlib.sha256(token.encode()).digest()
    assert token not in str(row["digest"])
    status = await (await c.get("/api/status")).json()
    assert token not in str(status)
    assert (await c.post("/api/setup", json=ADMIN)).status == 403
    details = {**ADMIN, "setupToken": token}
    assert (await c.post("/api/setup", json=details, headers={"Origin": "https://other.invalid"})).status == 403
    assert (await c.post("/api/setup", json=details)).status == 200
    assert (await (await c.get("/api/me")).json())["admin"] == 1
    assert (await c.post("/api/setup", json=details)).status == 409
    assert c.app[DB].execute("SELECT count(*) FROM bootstrap_token").fetchone()[0] == 0
    assert local_link().returncode != 0
    assert (await c.post("/api/logout", json={})).status == 200
    assert (await c.post("/api/login", json=ADMIN)).status == 200


async def test_rotation_timeout_and_concurrent_first_admin(first_run):
    c = first_run
    db = c.app[DB]
    old = bootstrap.issue_token(db)
    new = bootstrap.issue_token(db)
    assert (await c.post("/api/setup", json={**ADMIN, "setupToken": old})).status == 403
    with db:
        db.execute("UPDATE bootstrap_token SET expires=unixepoch()-1")
    assert (await c.post("/api/setup", json={**ADMIN, "setupToken": new})).status == 403
    token = bootstrap.issue_token(db)
    responses = await asyncio.gather(
        c.post("/api/setup", json={**ADMIN, "setupToken": token}),
        c.post("/api/setup", json={**ADMIN, "name": "Other admin", "setupToken": token}),
    )
    assert sorted(response.status for response in responses) == [200, 409]
    assert db.execute("SELECT count(*),sum(admin) FROM users").fetchone()[:] == (1, 1)
    assert db.execute("SELECT count(*) FROM bootstrap_token").fetchone()[0] == 0


async def test_explicit_legacy_key_is_never_bypassed(first_run, monkeypatch):
    c = first_run
    issued = bootstrap.issue_token(c.app[DB])
    monkeypatch.setenv("SETUP_KEY", "existing-private-key")
    status = await (await c.get("/api/status")).json()
    assert status["keyRequired"] and not status["localSetupRequired"]
    assert local_link().returncode != 0
    assert (await c.post("/api/setup", json={**ADMIN, "setupToken": issued})).status == 403
    assert (await c.post("/api/setup", json={**ADMIN, "key": "existing-private-key"})).status == 200
    assert c.app[DB].execute("SELECT count(*) FROM bootstrap_token").fetchone()[0] == 0


async def test_link_cli_refuses_insecure_remote_or_embedded_secrets(first_run):
    for url in (
        "http://example.test", "https://name:password@example.test",
        "https://example.test/?query=secret", "http://localhost:99999",
    ):
        result = local_link("--url", url)
        assert result.returncode != 0 and "#yam-setup=" not in result.stdout
    assert first_run.app[DB].execute("SELECT count(*) FROM bootstrap_token").fetchone()[0] == 0

async def test_rotation_during_password_hash_rejects_stale_link(first_run, monkeypatch):
    from apps.server import main

    c = first_run
    old = bootstrap.issue_token(c.app[DB])
    started, release = threading.Event(), threading.Event()
    real_derive = main.derive

    def slow_derive(password, salt):
        started.set()
        if not release.wait(5):
            raise RuntimeError("Hash test release timed out")
        return real_derive(password, salt)

    monkeypatch.setattr(main, "derive", slow_derive)
    pending = asyncio.create_task(c.post("/api/setup", json={**ADMIN, "setupToken": old}))
    try:
        assert await asyncio.to_thread(started.wait, 5)
        fresh = bootstrap.issue_token(c.app[DB])
    finally:
        release.set()
    assert (await pending).status == 403
    assert (await c.post("/api/setup", json={**ADMIN, "setupToken": fresh})).status == 200
