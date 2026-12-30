"""Whole-song previews and transactional playlist creation, with no real media."""

from apps.server import audio
from apps.server.main import DB, create_app
from apps.server.mixes import TIMED_CANDIDATES, fit_tracks
from tests.test_recommendations import analyzed, library_dir
from tests.test_server import ADMIN, OTHER


def test_fit_tracks_prefers_close_ranked_fit_and_never_truncates():
    # Greedy would leave twenty seconds unused. Both 30s tracks fit.
    assert fit_tracks(range(3), [40, 30, 30], 60) == [1, 2]
    assert fit_tracks(range(3), [30, 29.5, 30], 60) == [0, 1]
    assert fit_tracks(range(3), [30.01, 30, 61], 60) == [0]
    assert fit_tracks(range(3), [10, 12, 8], 60) == [0, 1, 2]
    assert fit_tracks([], [], 7200) == []


def insert(db, lengths):
    with db:
        db.executemany(
            """INSERT INTO tracks(root,path,stamp,title,artist,genre,album,album_artist,duration,format)
            VALUES('root',?,'0','Song',?,'Genre','Record','Various',?,'mp3')""",
            ((str(i), f"Band {i}", length) for i, length in enumerate(lengths, 1)),
        )


async def test_timed_preview_is_private_and_moods_use_local_analysis(library_dir, aiohttp_client):
    client = await aiohttp_client(create_app())
    await analyzed(client, 0)
    endpoint = "/api/mixes/timed"
    assert (await client.post(endpoint, json={"minutes": 1})).status == 401
    await client.post("/api/setup", json=ADMIN)
    await client.post("/api/users", json=OTHER)
    for bad in (None, True, 0, 2.5, "10", 121):
        assert (await client.post(endpoint, json={"minutes": bad})).status == 400
    for bad in ([], "slow"):
        assert (await client.post(endpoint, json={"minutes": 3, "mood": bad})).status == 400

    async def preview(minutes=1, mood="auto"):
        result = await client.post(endpoint, json={"minutes": minutes, "mood": mood})
        assert result.ok
        return await result.json()

    empty = {"tracks": [], "duration": 0}
    assert await preview() == empty
    db = client.app[DB]
    insert(db, [60, 60, 0, 61])
    assert await preview(1, "focus") == empty
    await client.put("/api/likes/1", json={})
    assert await preview() == {"tracks": [1], "duration": 60}
    assert db.execute("SELECT COUNT(*) FROM history").fetchone()[0] == 0
    assert db.execute("SELECT COUNT(*) FROM playlists").fetchone()[0] == 0
    with db:
        db.executemany("INSERT INTO audio_features VALUES (?,?,0,?,?,?,?,?,?,?,?,?)", [
            (1, audio.VERSION, 74, 0.1, -35, "A minor", 410, 0.03, 0.22, 16, 0.1),
            (2, audio.VERSION, 150, 0.96, -8, "Eb major", 2900, 0.25, 0.67, 9, 0.6),
        ])
    assert (await preview(2, "chill"))["tracks"] == [1]
    assert (await preview(2, "workout"))["tracks"] == [2]
    with db:
        db.execute("INSERT INTO history(user,track,outcome) VALUES(1,2,'skip')")
    assert (await preview(120))["tracks"] == [1, 4]
    await client.post("/api/logout", json={})
    assert (await client.post("/api/login", json=OTHER)).ok
    assert (await client.put("/api/likes/2", json={})).ok
    assert (await preview())["tracks"] == [2]


async def test_save_order_and_rollback_when_a_mount_disappears(library_dir, aiohttp_client):
    client = await aiohttp_client(create_app())
    await analyzed(client, 0)
    await client.post("/api/setup", json=ADMIN)
    db = client.app[DB]
    insert(db, [20, 20, 20])
    with db:
        db.execute("INSERT INTO unavailable(track) VALUES(3)")

    async def save(tracks):
        return await client.post("/api/playlists", json={"name": "Walk", "tracks": tracks})

    for bad in (None, "1", [1, 1], [True], [-1], [2**63], [{}], list(range(1, TIMED_CANDIDATES + 2))):
        assert (await save(bad)).status == 400
    for missing in ([2, 1, 3], [2, 999]):
        assert (await save(missing)).status == 409
        assert not db.execute("SELECT * FROM playlists").fetchall()
        assert not db.execute("SELECT * FROM entries").fetchall()
    assert (await save([2, 1])).status == 201
    assert (await save([1])).status == 409
    profile = await (await client.get("/api/me")).json()
    assert [item["tracks"] for item in profile["playlists"]] == [[2, 1]]
