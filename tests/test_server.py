import asyncio
import shutil
import subprocess
import tempfile
import wave
from pathlib import Path

import pytest
from mutagen.id3 import APIC, TALB, TCON, TDRC, TIT2, TPE1, TPE2, TRCK, TXXX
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
    assert (await (await c.get("/api/me")).json())["theme"] == "glass"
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
    assert profile["theme"] == "glass"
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
    # Background analysis can also report progress between metadata events.
    async with asyncio.timeout(3):
        while not (event := await ws.receive_json()).get("manual"):
            pass
        assert event["scanning"]
        while (event := await ws.receive_json())["scanning"]:
            pass
        assert event["changed"] == 1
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
        window = await c.get(f"/api/stream/{t['id']}?part=0&rate=48000")
        assert window.status == 200 and window.content_type == "audio/wav"
        assert 47_000 <= int(window.headers["X-Yam-Frames"]) <= 52_000
        await window.read()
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


async def test_eq_and_listening_outcomes_are_private(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    await c.post("/api/users", json=OTHER)
    eq = {"enabled": True, "bands": [6, 4, 2, 1, 0, 0, 0, 0, 0, -1]}
    assert (await c.put("/api/me", json={"eq": eq})).status == 200
    for invalid in ([1], [13] * 10, [False] * 10):
        assert (
            await c.put("/api/me", json={"eq": {"enabled": True, "bands": invalid}})
        ).status == 400
    result = await (await c.post("/api/history/1", json={})).json()
    url = f"/api/history/{result['play']}"
    data = {"track": 1, "outcome": "finish"}
    await c.post("/api/login", json=OTHER)
    assert (await c.put(url, json=data)).status == 404
    assert not (await (await c.get("/api/me")).json())["eq"]["enabled"]
    assert (await (await c.get("/api/mixes")).json())["mixes"][0][
        "title"
    ] == "Library picks"
    await c.post("/api/login", json=ADMIN)
    assert (await c.put(url, json=data)).status == 200
    assert (await c.put(url, json=data)).status == 404
    assert (await (await c.get("/api/me")).json())["eq"] == eq


async def test_daily_mixes_adapt_and_rotate(server):
    from datetime import datetime, timedelta, timezone
    from apps.server.mixes import daily_mixes
    from apps.server.main import DB

    c = server
    await c.post("/api/setup", json=ADMIN)
    db = c.app[DB]
    path = c.app[LIB].data
    today = datetime.now(timezone.utc)
    with db:
        for i in range(2, 61):
            db.execute(
                """INSERT INTO tracks(root,path,stamp,title,artist,album,album_artist,duration,format)
                          VALUES ('root',?,'0',?,?,'Record','Various',180,'mp3')""",
                (str(i), f"Song {i}", f"Artist {i % 8}"),
            )
    cold = daily_mixes(path, 1, today)
    assert cold == daily_mixes(path, 1, today)
    assert cold["mixes"] != daily_mixes(path, 1, today + timedelta(days=1))["mixes"]
    with db:
        db.executemany(
            "INSERT INTO history(user,track,outcome) VALUES(1,?,?)",
            [(5, "finish"), (6, "skip")] * 4,
        )
    warm = await (await c.get("/api/mixes")).json()
    rotation, deep, radio = warm["mixes"]
    assert rotation["tracks"][0] == 5
    assert radio["title"] == "Artist 5 radio"
    assert 5 not in deep["tracks"]
    for mix in warm["mixes"]:
        assert len(set(mix["tracks"])) == len(mix["tracks"]) == 25
        assert 6 not in mix["tracks"]
    await c.put("/api/likes/7", json={})
    assert 7 in daily_mixes(path, 1, today)["mixes"][0]["tracks"]


async def test_upgrade_preserves_profile_and_history(server):
    from apps.server.main import DB

    await server.post("/api/setup", json=ADMIN)
    await server.post("/api/history/1", json={})
    db = server.app[DB]
    with db:
        db.execute("ALTER TABLE history DROP COLUMN outcome")
    upgraded = create_app()
    try:
        assert (
            upgraded[DB].execute("SELECT name FROM users").fetchone()[0]
            == ADMIN["name"]
        )
        assert tuple(
            upgraded[DB].execute("SELECT track,outcome FROM history").fetchone()
        ) == (1, None)
    finally:
        upgraded[DB].close()


async def test_empty_mount_and_removed_root_keep_library_links(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    await c.put("/api/likes/1", json={})
    await c.post("/api/playlists", json={"name": "Keep"})
    await c.put("/api/playlists/1/tracks/1", json={})
    await c.post("/api/history/1", json={})
    lib = c.app[LIB]
    root = lib.roots[0]
    backup = root.rename(root.with_name("disconnected"))
    root.mkdir()
    assert lib.reconcile(False) == (1, 0)
    assert lib.status["unavailable"] == 1
    assert lib.reconcile(True) == (0, 0)
    assert not await (await c.get("/api/tracks")).json()
    assert not (await (await c.get("/api/mixes")).json())["mixes"]
    assert (await c.get("/api/radio/1")).status == 404
    assert (await c.put("/api/likes/1", json={})).status == 404
    profile = await (await c.get("/api/me")).json()
    assert not profile["playlists"][0]["tracks"] and not profile["history"]
    root.rmdir()
    backup.rename(root)
    assert lib.reconcile(False) == (1, 0)
    assert lib.status["unavailable"] == 0
    other = root.with_name("other")
    other.mkdir()
    lib.roots = [other]
    assert lib.reconcile(False) == (1, 0)
    assert not await (await c.get("/api/tracks")).json()
    lib.roots = [root]
    assert lib.reconcile(False) == (1, 0)
    restored = await (await c.get("/api/me")).json()
    assert restored["likes"] == restored["playlists"][0]["tracks"] == [1]
    assert restored["history"][0]["track"] == 1


async def test_checkpoint_competing_devices_and_tabs(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    await c.post("/api/users", json=OTHER)
    profile = await (await c.get("/api/me")).json()
    original = {"queue": [1] * 10000, "position": 0.1, "index": 0}
    endpoint = "/api/playback"
    revision = (await (await c.put("/api/me", json={"playback": original})).json())[
        "revision"
    ]
    patch = dict(revision=revision, index=9999, position=0.9)
    assert (await c.patch(endpoint, json=patch)).status == 200
    assert (await c.patch(endpoint, json={**patch, "index": 10000})).status == 409
    updated = await (await c.get("/api/me")).json()
    assert updated["playback"] == {**original, "index": 9999, "position": 0.9}
    assert updated["playbackRevision"] == revision
    await c.put("/api/me", json={"playback": original})
    assert (await c.patch(endpoint, json=patch)).status == 409
    assert (await (await c.get("/api/me")).json())["playback"] == original
    await c.post("/api/login", json=OTHER)
    assert (await c.patch(endpoint, json=patch)).status == 409
    stale = {"X-Yam-Profile": profile["profileKey"]}
    assert (
        await c.put("/api/me", json={"playback": original}, headers=stale)
    ).status == 409
    assert not (await (await c.get("/api/me")).json())["playback"]


async def test_paged_catalogue(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    lib = c.app[LIB]
    for i in range(20):
        sample(lib.roots[0] / f"Sample {i}.wav")
    assert lib.reconcile(False) == (20, 0)
    single = await (await c.get("/api/tracks")).json()
    pages = []
    url = "/api/tracks?limit=7"
    while True:
        page = await (
            await c.get(url + (f"&before={pages[-1]['id']}" if pages else ""))
        ).json()
        if not page:
            break
        assert len(page) == 7
        pages.extend(page)
    assert len(single) == 21 and pages == single
    for bad in ["?limit=5001", "?limit=-1", "?limit=0", "?before=no"]:
        assert (await c.get("/api/tracks" + bad)).status == 400


async def test_device_signout_and_password_change(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    first = c.session.cookie_jar.filter_cookies(c.make_url("/"))["session"].value
    c.session.cookie_jar.clear()
    await c.post("/api/login", json=ADMIN)
    assert (await (await c.get("/api/me")).json())["sessions"] == 2
    assert (await c.post("/api/me/signout-others", json={})).status == 200
    assert (await (await c.get("/api/me")).json())["sessions"] == 1
    assert (await c.get("/api/me", cookies={"session": first})).status == 401
    second = c.session.cookie_jar.filter_cookies(c.make_url("/"))["session"].value
    c.session.cookie_jar.clear()
    await c.post("/api/login", json=ADMIN)
    change = "/api/me/password"
    new = {"name": ADMIN["name"], "password": "another-passphrase"}
    assert (
        await c.put(change, json={**new, "current": "wrong-password"})
    ).status == 403
    assert (
        await c.put(change, json={**new, "current": ADMIN["password"]})
    ).status == 200
    assert (await c.get("/api/me", cookies={"session": second})).status == 401
    assert (await c.get("/api/me")).status == 200
    await c.post("/api/logout", json={})
    assert (await c.post("/api/login", json=ADMIN)).status == 401
    assert (await c.post("/api/login", json=new)).status == 200


@pytest.mark.skipif(not shutil.which("ffmpeg"), reason="requires FFmpeg")
async def test_transition_windows(server):
    import io

    import numpy as np

    from apps.server.main import WINDOW

    c = server
    url = "/api/stream/1?part="
    assert (await c.get(url + "0")).status == 401
    await c.post("/api/setup", json=ADMIN)
    for invalid in ("-1", "abc", "0&format=raw", "0&rate=999999"):
        assert (await c.get(url + invalid)).status == 400
    target = next(c.app[LIB].roots[0].rglob("*.wav"))
    rate = 44100
    frames = WINDOW * rate + 7633
    # A non-periodic signal exposes a single duplicated or missing sample.
    signal = np.random.default_rng(42).integers(-8000, 8000, (frames, 2), dtype="<i2")
    with wave.open(str(target), "wb") as file:
        file.setparams((2, 2, rate, 0, "NONE", "NONE"))
        file.writeframes(signal.tobytes())
    for fmt in ("wav", "mp3"):
        pieces = []
        total = 0
        for part in (0, 1):
            res = await c.get(f"{url}{part}&rate={rate}&format={fmt}")
            assert res.status == 200
            body = io.BytesIO(await res.read())
            lead = int(res.headers["X-Yam-Lead"])
            size = int(res.headers["X-Yam-Window"])
            decoded = int(res.headers["X-Yam-Frames"])
            take = min(size, decoded - lead)
            total += take
            assert lead == part * rate and size == WINDOW * rate
            if fmt == "wav":
                with wave.open(body, "rb") as f:
                    assert f.getnframes() == decoded
                    f.setpos(lead)
                    pieces.append(f.readframes(take))
            else:
                # Decode a seekable file independently of the server parser.
                with tempfile.NamedTemporaryFile(suffix=".mp3") as tmp:
                    tmp.write(body.getvalue())
                    tmp.flush()
                    pcm = subprocess.check_output(
                        [
                            "ffmpeg",
                            "-v",
                            "error",
                            "-i",
                            tmp.name,
                            "-f",
                            "s16le",
                            "pipe:1",
                        ]
                    )
                    assert len(pcm) == decoded * 4
        assert total == frames
        if fmt == "wav":
            assert b"".join(pieces) == signal.tobytes()
    assert (await c.get(url + "3")).status == 416
    assert (await c.get("/api/stream/1", headers={"Range": "bytes=0-3"})).status == 206


async def test_album_grouping_with_real_metadata_and_pagination(server):
    c = server
    await c.post('/api/setup', json=ADMIN)
    lib = c.app[LIB]
    root = lib.roots[0]
    album = root / 'Example' / 'Midnight'
    a = '41acb018-a569-4b69-88b6-4d72e77e1111'
    b = '41acb018-a569-4b69-88b6-4d72e77e2222'
    def tagged(path, title, artist, name, number, album_artist=None, release=None):
        sample(path)
        audio = WAVE(path)
        audio.add_tags()
        for frame, value in [(TIT2,title),(TPE1,artist),(TALB,name),(TDRC,'2021'),(TRCK,str(number))]:
            audio.tags.add(frame(text=value))
        if album_artist:
            audio.tags.add(TPE2(text=album_artist))
        if release:
            audio.tags.add(TXXX(desc='MusicBrainz Album Id',text=release))
        audio.save()
    paths = [album/'01 - One.wav',album/'Disc 2'/'02 - Two.wav',root/'Example'/'Other edition'/'01 - Other.wav']
    tagged(paths[0],'One','Example','Midnight',1,'Example',a)
    tagged(paths[1],'Two','EXAMPLE feat. Guest','midnight',2)
    tagged(paths[2],'Other','Example','Midnight',1,'Example',b)
    before = [p.read_bytes() for p in paths]
    assert lib.reconcile(False) == (3,0)
    tracks = (await (await c.get('/api/tracks')).json())
    by_title = {t['title']:t for t in tracks}
    assert by_title['One']['album_id'] == by_title['Two']['album_id']
    assert by_title['One']['album_id'] != by_title['Other']['album_id']
    assert by_title['Two']['album_display_artist'] == 'Example'
    assert by_title['Two']['artist_names'] == ['Example', 'Guest']
    assert by_title['Two']['artist'] == 'EXAMPLE feat. Guest'
    assert by_title['Two']['disc_number'] == 2
    assert 'path' not in by_title['One'] and 'release_id' not in by_title['One']
    seen = []
    while True:
        query = '?limit=1' + (f"&before={seen[-1]['id']}" if seen else '')
        page = await (await c.get('/api/tracks'+query)).json()
        if not page: break
        seen.extend(page)
    assert [t['album_id'] for t in seen] == [t['album_id'] for t in tracks]
    assert [t['artist_names'] for t in seen] == [t['artist_names'] for t in tracks]
    assert [p.read_bytes() for p in paths] == before
    # Force the new-tag migration path without changing music or track IDs.
    from apps.server.library import connect
    from contextlib import closing
    with closing(connect(lib.data)) as db, db:
        db.execute('UPDATE tracks SET album_tag_version=0')
    lib.reconcile(False)
    again = await (await c.get('/api/tracks')).json()
    assert [(t['id'],t['album_id']) for t in again] == [(t['id'],t['album_id']) for t in tracks]
