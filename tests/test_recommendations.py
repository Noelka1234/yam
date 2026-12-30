"""Signal, cache and ranking tests. All fixtures are local diagnostic signals."""

import asyncio
import shutil
import wave
from datetime import datetime, timezone

import numpy as np
import pytest

from apps.server import audio
from apps.server.main import DB, LIB, create_app
from apps.server.mixes import (
    Recommendations,
    balance_daily_clusters,
    daily_mixes,
    hybrid_score,
    taste_profile,
)
from tests.test_server import ADMIN, OTHER, sample, wait_for_scan


def pulses(bpm):
    t = np.arange(audio.RATE * 12) / audio.RATE
    return (np.sin(2 * np.pi * 90 * t) * np.exp(-45 * (t % (60 / bpm)))).astype("f")


@pytest.mark.parametrize("bpm", [70, 90, 120, 128, 150, 180])
def test_tempo(bpm):
    pulse = audio.summarize([pulses(bpm)])
    assert pulse.bpm == pytest.approx(bpm, abs=1)
    assert 0.3 < pulse.pulse <= 1 and pulse.bass > 0.9


def test_spectral_features():
    t = np.arange(audio.RATE * 6) / audio.RATE

    def chord(*frequencies):
        return sum(0.1 * np.sin(2 * np.pi * f * t) for f in frequencies).astype("f")

    assert audio.summarize([chord(261.63, 329.63, 392)]).musical_key == "C major"
    assert audio.summarize([chord(220, 261.63, 329.63)]).musical_key == "A minor"
    tone = audio.summarize([chord(440)])
    assert tone.musical_key is None and tone.bpm is None
    assert tone.loudness_db == pytest.approx(-23.01, abs=0.01)
    assert tone.centroid_hz == pytest.approx(440, abs=5)
    assert audio.summarize([3 * chord(440)]).energy > tone.energy > 0
    noise = audio.summarize([np.random.default_rng(42).normal(0, 0.08, len(t))])
    assert noise.flatness > tone.flatness and noise.musical_key is None
    silence = audio.summarize([np.zeros_like(t)])
    assert silence.bpm is None and silence.musical_key is None
    assert silence.energy == 0 and silence.loudness_db == -100


@pytest.fixture
def library_dir(tmp_path, monkeypatch):
    folder = tmp_path / "music"
    folder.mkdir()
    monkeypatch.setenv("MUSIC_DIRS", str(folder))
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("SCAN_INTERVAL", "600")
    monkeypatch.setenv("SETUP_KEY", "private-fixture-key")
    monkeypatch.delenv("SECURE_COOKIE", raising=False)
    return folder


async def analyzed(client, total, after=-1):
    await wait_for_scan(client.app[LIB])
    async with asyncio.timeout(12):
        while True:
            status = client.app[LIB].status.get("analysis", {})
            if (
                status.get("done") == status.get("total") == total
                and status["revision"] > after
            ):
                return status
            await asyncio.sleep(0.02)


@pytest.mark.skipif(not shutil.which("ffmpeg"), reason="requires FFmpeg")
async def test_cache_and_backfill(library_dir, monkeypatch, aiohttp_client):
    path = library_dir / "pulse.wav"

    def write(bpm):
        with wave.open(str(path), "wb") as file:
            file.setparams((1, 2, audio.RATE, 0, "NONE", "NONE"))
            file.writeframes((pulses(bpm) * 30000).astype("<i2").tobytes())

    calls = []
    original = audio.analyze

    def counted(path, stopping):
        calls.append(path)
        return original(path, stopping)

    monkeypatch.setattr(audio, "analyze", counted)
    write(120)
    # Simulate upgrading a metadata-only database without touching its music.
    old = create_app()
    assert old[LIB].reconcile(False) == (1, 0)
    old[DB].execute("DROP TABLE audio_features")
    old[DB].close()
    c = await aiohttp_client(create_app())
    status = await analyzed(c, 1)
    assert c.app[LIB].status["changed"] == 0 and status["failed"] == 0
    await c.post("/api/setup", json=ADMIN)
    (track,) = await (await c.get("/api/tracks")).json()
    assert track["bpm"] == pytest.approx(120, abs=1)
    assert track["pulse"] > 0 and track["energy"] > 0
    assert track["analysis_failed"] == 0
    await c.post("/api/scan", json={})
    await wait_for_scan(c.app[LIB], 1)
    assert c.app[LIB].pending() == ([], 1, 0)
    await c.close()
    c = await aiohttp_client(create_app())
    await analyzed(c, 1)
    assert calls == [path]
    await c.post("/api/login", json=ADMIN)
    write(90)
    await c.post("/api/scan", json={})
    await analyzed(c, 1, after=0)
    (updated,) = await (await c.get("/api/tracks")).json()
    assert updated["id"] == track["id"] and updated["bpm"] == pytest.approx(90, abs=1)
    assert calls == [path, path]
    path.unlink()
    await c.post("/api/scan", json={})
    await analyzed(c, 0)
    assert c.app[LIB].pending() == ([], 0, 0)


async def test_file_changes_mid_analysis(library_dir, monkeypatch, aiohttp_client):
    path = library_dir / "changed.wav"
    sample(path)

    def replace_before_commit(path, stopping):
        sample(path, tagged=True)
        return audio.summarize([pulses(120)])

    monkeypatch.setattr(audio, "analyze", replace_before_commit)
    app = create_app()
    lib = app[LIB]
    assert lib.reconcile(False) == (1, 0)
    pending, _, _ = lib.pending()
    assert lib.analyze_track(pending[0]) is None
    assert lib.pending() == (pending, 0, 0)
    monkeypatch.setattr(audio, "analyze", lambda *_: audio.summarize([pulses(90)]))
    c = await aiohttp_client(app)
    await c.post("/api/setup", json=ADMIN)
    await analyzed(c, 1)
    (track,) = await (await c.get("/api/tracks")).json()
    assert track["title"] == "Ember" and track["bpm"] == pytest.approx(90, abs=1)


async def test_failure_does_not_block_stream_or_loop(
    library_dir, monkeypatch, aiohttp_client
):
    path = library_dir / "silent.wav"
    sample(path)

    def fail(*args):
        raise ValueError("unreadable")

    monkeypatch.setattr(audio, "analyze", fail)
    c = await aiohttp_client(create_app())
    status = await analyzed(c, 1)
    assert status["failed"] == 1
    await c.post("/api/setup", json=ADMIN)
    assert (await c.get("/api/stream/1")).status == 200
    assert (await (await c.get("/api/tracks")).json())[0]["analysis_failed"] == 1
    lib = c.app[LIB]
    assert lib.reconcile(False) == (0, 0)
    assert lib.pending() == ([], 1, 1)
    monkeypatch.setattr(audio, "analyze", lambda *_: audio.summarize([np.zeros(500)]))
    await c.post("/api/scan", json={})
    assert (await analyzed(c, 1, after=status["revision"]))["failed"] == 0
    assert (await (await c.get("/api/mixes")).json())["moods"] == []


def test_weights_decay_and_repeats():
    assert [hybrid_score(*values) for values in np.eye(4)] == [0.4, 0.3, 0.2, 0.1]
    rows = [dict(id=i, artist=str(i), genre=None) for i in range(6)]
    history = [
        (0, 0, "finish"),
        (1, -21 * 86400, "finish"),
        (2, 0, "skip"),
        (3, 0, "finish"),
        (3, 0, "finish"),
        (4, 0, None),
    ]
    taste = taste_profile(rows, history, {5}, 0)
    assert list(taste.signal) == [3, 1.5, -3, 6, 0.6, 5]
    assert list(taste.behavior.argsort()) == [2, 4, 1, 0, 5, 3]


async def test_personalization_and_song_radio(library_dir, aiohttp_client):
    c = await aiohttp_client(create_app())
    await analyzed(c, 0)
    assert (await c.get("/api/radio/1")).status == 401
    await c.post("/api/setup", json=ADMIN)
    await c.post("/api/users", json=OTHER)
    assert (await (await c.get("/api/mixes")).json())["daily"] == []
    db, data = c.app[DB], c.app[LIB].data
    sounds = [
        (72, 0.1, -36, "A minor", 410, 0.03, 0.22, 16, 0.10),
        (150, 0.96, -8, "Eb major", 2900, 0.25, 0.67, 9, 0.60),
        (98, 0.41, -21, "C major", 690, 0.11, 0.32, 1, 0.15),
    ]
    with db:
        for i in range(1, 19):
            # Tracks 1 and 7 share tags but have opposing audio characteristics.
            tag = 1 if i == 7 else i
            db.execute(
                """INSERT INTO tracks(root,path,stamp,title,artist,genre,album,album_artist,duration,format)
                        VALUES ('root',?,'0',?,?,?,'Record','Various',180,'mp3')""",
                (str(i), f"Song {i}", f"Artist {tag}", str(tag)),
            )
            db.execute(
                "INSERT INTO audio_features VALUES (?,?,0,?,?,?,?,?,?,?,?,?)",
                (i, audio.VERSION, *sounds[(i - 1) // 6]),
            )
    now = datetime.now(timezone.utc)
    cold = daily_mixes(data, 1, now)
    assert cold == daily_mixes(data, 1, now)
    assert [m["title"] for m in cold["moods"]] == ["Chill", "Workout", "Focus"]
    groups = [set(range(i, i + 6)) for i in (1, 7, 13)]
    for mix, group in zip(cold["moods"], groups):
        assert set(mix["tracks"][:6]) == group
    assert sorted(sorted(m["tracks"]) for m in cold["daily"]) == [
        sorted(g) for g in groups
    ]
    await c.put("/api/likes/1", json={})
    with db:
        db.execute("INSERT INTO history(user,track,outcome) VALUES(1,2,'skip')")
        db.execute("INSERT INTO history(user,track,outcome) VALUES(2,7,'finish')")
    alex = daily_mixes(data, 1, now)
    jay = daily_mixes(data, 2, now)
    assert alex["daily"][0]["tracks"][0] == 1 and jay["daily"][0]["tracks"][0] == 7
    assert alex["mixes"][0]["tracks"][0] == 1 and jay["mixes"][0]["tracks"][0] == 7
    assert set(alex["mixes"][1]["tracks"][:4]) == {3, 4, 5, 6}
    assert 1 not in alex["mixes"][1]["tracks"]
    for key in ("daily", "mixes", "moods"):
        assert not any(2 in m["tracks"] for m in alex[key])
    assert (await c.get("/api/radio/99")).status == 404
    radio = await (await c.get("/api/radio/1")).json()
    assert radio["mode"] == "audio" and set(radio["tracks"]) == {3, 4, 5, 6}
    assert set(Recommendations(data, 2, now).radio(1)["tracks"]) == {2, 3, 4, 5, 6}
    with db:
        db.execute("DELETE FROM audio_features WHERE track=1")
    fallback = await (await c.get("/api/radio/1")).json()
    assert fallback["mode"] == "metadata" and fallback["tracks"][0] == 7



def test_daily_balance_never_forces_unrelated_or_ineligible_tracks():
    # Three well-separated audio seeds: the third has only itself and two
    # followers and the large first cluster has several weakly related songs.
    # Absolute affinity and relative-loss gates forbid misleading padding.
    affinity = np.array([
        [1, *([.95] * 6), .44, .6, .95, *([.05] * 8), .04, .04, .04],
        [*([.04] * 7), .05, .05, .05, 1, *([.95] * 7), .04, .04, .04],
        [*([.04] * 7), .30, .38, .82, *([.04] * 8), 1, .95, .95],
    ])
    valid = np.ones(21, dtype=bool)
    # This otherwise good candidate is excluded by listener eligibility.
    valid[9] = False
    original = affinity.argmax(axis=0)
    assigned = balance_daily_clusters(affinity, valid, [0, 10, 18])
    assert np.array_equal(assigned, original)
    assert np.bincount(assigned[valid], minlength=3).tolist() == [9, 8, 3]


async def test_daily_mixes_rebalance_related_tracks(library_dir, aiohttp_client):
    c = await aiohttp_client(create_app())
    await analyzed(c, 0)
    await c.post("/api/setup", json=ADMIN)
    db, data = c.app[DB], c.app[LIB].data
    a = (72, .10, -36, "A minor", 410, .03, .22, 16, .10)
    b = (150, .96, -8, "Eb major", 2900, .25, .67, 9, .60)
    c_sound = (98, .41, -21, "C major", 690, .11, .32, 1, .15)
    bridge = tuple(
        x if isinstance(x, str) else .6 * x + .4 * y for x, y in zip(a, c_sound)
    )
    # Seed A/B each attracts many tracks, seed C only three. The intermediate
    # bridge tracks are closest to A, but also plausibly fit C. Move only
    # eligible bridge tracks, not pure A/B tracks or unanalyzed music.
    sounds = [a] * 12 + [b] * 12 + [c_sound] * 3 + [bridge] * 8 + [None]
    with db:
        for i, sound in enumerate(sounds, 1):
            db.execute(
                """INSERT INTO tracks(root,path,stamp,title,artist,genre,album,album_artist,duration,format)
                        VALUES ('root',?,'0',?,?,?,'Record','Various',180,'mp3')""",
                (str(i), f"Song {i}", f"Artist {i}", str(i)),
            )
            if sound:
                db.execute(
                    "INSERT INTO audio_features VALUES (?,?,0,?,?,?,?,?,?,?,?,?)",
                    (i, audio.VERSION, *sound),
                )
        db.execute("INSERT INTO likes(user,track) VALUES(1,1)")
        db.execute("INSERT INTO history(user,track,outcome) VALUES(1,35,'skip')")
    now = datetime.now(timezone.utc)
    daily = daily_mixes(data, 1, now)["daily"]
    assert daily == daily_mixes(data, 1, now)["daily"]
    assert len(daily) == 3
    assert min(len(mix["tracks"]) for mix in daily) >= 10
    assert max(len(mix["tracks"]) for mix in daily) <= 25
    by_group = [set(mix["tracks"]) for mix in daily]
    third = next(mix for mix in by_group if 25 in mix)
    assert third == set(range(25, 35))
    assert set(range(13, 25)) in by_group
    assert daily[0]["tracks"][0] == 1
    assert set.union(*by_group) == set(range(1, 35))
    assert sum(map(len, by_group)) == len(set.union(*by_group))
    response = await (await c.get("/api/mixes")).json()
    assert len(response["daily"]) == 3
    assert min(len(mix["tracks"]) for mix in response["daily"]) >= 10
