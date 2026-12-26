import asyncio
import shutil
import subprocess
import wave
from pathlib import Path

import pytest
from mutagen.id3 import APIC, TALB, TCON, TDRC, TIT2, TPE1, TRCK
from mutagen.wave import WAVE

from apps.server.main import LIB, create_app

ADMIN = {"name": "Alex", "password": "test-passphrase"}
OTHER = {"name": "Jay", "password": "different-passphrase"}


def sample(path, tagged=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as file:
        file.setparams((1, 2, 16000, 0, "NONE", "NONE"))
        file.writeframes(bytes(32000))
    if tagged:
        track = WAVE(path)
        track.add_tags()
        for frame, value in [
            (TIT2, "Ember"),
            (TPE1, "The Lakes"),
            (TALB, "Dawn"),
            (TDRC, "2024-01-02"),
            (TRCK, "3/9"),
            (TCON, "Rock"),
        ]:
            track.tags.add(frame(text=value))
        track.tags.add(
            APIC(mime="image/png", data=Path("apps/web/icon-192.png").read_bytes())
        )
        track.save()


async def wait_for_scan(library, after=0):
    async with asyncio.timeout(6):
        while library.status["revision"] <= after:
            await asyncio.sleep(0.02)


@pytest.fixture
async def server(tmp_path, monkeypatch, aiohttp_client):
    folder = tmp_path / "music"
    monkeypatch.setenv("MUSIC_DIRS", str(folder))
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.delenv("SETUP_KEY", raising=False)
    monkeypatch.delenv("SECURE_COOKIE", raising=False)
    sample(folder / "Artist" / "Album" / "01 - Tune.wav")
    client = await aiohttp_client(create_app())
    await wait_for_scan(client.app[LIB])
    return client


async def test_auth(server):
    c = server
    assert (await c.get("/")).status == 200
    assert (await c.get("/api/tracks")).status == 401
    assert (await c.get("/api/stream/1")).status == 401
    assert (
        await c.post(
            "/api/setup", json=ADMIN, headers={"Origin": "https://other.invalid"}
        )
    ).status == 403
    assert (await c.post("/api/setup", json=ADMIN)).status == 200
    assert (await c.post("/api/setup", json=OTHER)).status == 409
    assert (await c.post("/api/logout", json={})).status == 200
    assert (await c.get("/api/me")).status == 401
    assert (await c.post("/api/login", json=OTHER)).status == 401
    assert (await c.post("/api/login", json=ADMIN)).status == 200


async def test_profiles(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    assert (await c.post("/api/users", json=OTHER)).status == 201
    assert (await c.post("/api/playlists", json={"name": "Work"})).status == 201
    assert (await c.put("/api/playlists/1/tracks/1", json={})).status == 200
    assert (await c.put("/api/likes/1", json={})).status == 200
    assert (await c.post("/api/history/1", json={})).status == 200
    state = {"queue": [1], "position": 0.3, "index": 0}
    assert (
        await c.put("/api/me", json={"theme": "paper", "playback": state})
    ).status == 200
    await c.post("/api/login", json=OTHER)
    profile = await (await c.get("/api/me")).json()
    assert all(
        not profile[k] for k in ("admin", "likes", "history", "playlists", "playback")
    )
    assert (await c.delete("/api/playlists/1")).status == 404
    assert (await c.put("/api/playlists/1/tracks/1", json={})).status == 404
    assert (await c.post("/api/scan", json={})).status == 403
    assert (await c.post("/api/users", json=ADMIN)).status == 403
    await c.post("/api/login", json=ADMIN)
    profile = await (await c.get("/api/me")).json()
    assert profile["playback"] == state and profile["theme"] == "paper"
    assert profile["likes"] == profile["playlists"][0]["tracks"] == [1]
    assert profile["history"][0]["track"] == 1


async def test_changes(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    lib = c.app[LIB]
    path = lib.roots[0] / "Artist/Album/01 - Tune.wav"
    (t,) = await (await c.get("/api/tracks")).json()
    assert (t["title"], t["artist"], t["album"], t["track_number"]) == (
        "Tune",
        "Artist",
        "Album",
        1,
    )
    assert "path" not in t
    await c.put("/api/likes/1", json={})
    sample(path, tagged=True)
    ws = await c.ws_connect("/api/events")
    await ws.receive_json()
    await c.post("/api/scan", json={})
    assert (await ws.receive_json(timeout=3))["scanning"]
    assert (await ws.receive_json(timeout=3))["changed"] == 1
    await ws.close()
    (t,) = await (await c.get("/api/tracks")).json()
    assert (t["id"], t["title"], t["year"], t["track_number"], t["genre"]) == (
        1,
        "Ember",
        "2024",
        3,
        "Rock",
    )
    assert (
        await (await c.get("/api/art/" + t["art"])).read()
        == Path("apps/web/icon-192.png").read_bytes()
    )
    assert lib.reconcile(False) == (0, 0)
    path.unlink()
    assert lib.reconcile(False) == (1, 0)
    assert not (await (await c.get("/api/me")).json())["likes"]
    assert (await c.get("/api/stream/1")).status == 404
    sample(path)
    assert lib.reconcile(False) == (1, 0)


async def test_range(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    url = "/api/stream/1"
    assert (await c.head(url)).headers["Accept-Ranges"] == "bytes"
    res = await c.get(url, headers={"Range": "bytes=0-3"})
    assert res.status == 206 and await res.read() == b"RIFF"
    assert res.headers["Content-Range"] == "bytes 0-3/32044"
    assert len(await (await c.get(url, headers={"Range": "bytes=-100"})).read()) == 100
    assert (await c.get(url, headers={"Range": "bytes=99999-"})).status == 416


@pytest.mark.skipif(not shutil.which("ffmpeg"), reason="requires FFmpeg")
async def test_transcode_and_formats(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    res = await c.get("/api/stream/1?format=mp3&start=0.1")
    assert res.status == 200 and res.content_type == "audio/mpeg"
    assert (await res.read()).startswith(b"ID3")
    lib = c.app[LIB]
    root = lib.roots[0]
    for ext in ["mp3", "flac", "m4a", "opus", "ogg"]:
        subprocess.run(
            [
                "ffmpeg",
                "-v",
                "error",
                "-i",
                str(next(root.rglob("*.wav"))),
                "-metadata",
                "artist=Sunset",
                "-metadata",
                "title=Cloud",
                "-metadata",
                "track=4/5",
                "-metadata",
                "date=2020",
                str(root / ("sample." + ext)),
            ],
            check=True,
        )
    assert lib.reconcile(False) == (5, 0)
    data = await (await c.get("/api/tracks")).json()
    for t in data[:-1]:
        assert (t["artist"], t["title"], t["track_number"], t["year"]) == (
            "Sunset",
            "Cloud",
            4,
            "2020",
        ), t


async def test_setup_key(server, monkeypatch):
    monkeypatch.setenv("SETUP_KEY", "private")
    assert (await server.post("/api/setup", json=ADMIN)).status == 403
    assert (
        await server.post("/api/setup", json={**ADMIN, "key": "private"})
    ).status == 200


async def test_offline_root_and_symlink(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    lib = c.app[LIB]
    root = lib.roots[0]
    old = next(root.rglob("*.wav"))
    backup = root.rename(root.with_name("disconnected"))
    assert lib.reconcile(False) == (0, 1)
    assert len(await (await c.get("/api/tracks")).json()) == 1
    old.parent.mkdir(parents=True)
    old.symlink_to(next(backup.rglob("*.wav")))
    assert (await c.get("/api/stream/1")).status == 404
    assert lib.reconcile(False) == (1, 0)
