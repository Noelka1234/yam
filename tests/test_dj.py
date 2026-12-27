"""DJ is local, profile-scoped, bounded and responsive to listening signals."""

from datetime import datetime, timezone

from apps.server import audio
from apps.server.main import DB, LIB, create_app
from apps.server.mixes import DJ_BATCH, dj_batch
from tests.test_recommendations import analyzed, library_dir
from tests.test_server import ADMIN, OTHER


async def test_dj_mood_feedback_and_profile_scope(library_dir, aiohttp_client):
    client = await aiohttp_client(create_app())
    await analyzed(client, 0)
    assert (await client.post("/api/dj", json={})).status == 401
    await client.post("/api/setup", json=ADMIN)
    await client.post("/api/users", json=OTHER)
    assert (await (await client.post("/api/dj", json={})).json())["tracks"] == []
    for invalid in (
        {"mood": "random"},
        {"discovery": "random"},
        {"discovery": ["familiar"]},
        {"seed": True},
        {"exclude": [True]},
        {"exclude": list(range(1, 1002))},
    ):
        assert (await client.post("/api/dj", json=invalid)).status == 400
    db, data = client.app[DB], client.app[LIB].data
    groups = [
        (72, 0.1, -36, "A minor", 410, 0.03, 0.22, 16, 0.10),
        (150, 0.96, -8, "Eb major", 2900, 0.25, 0.67, 9, 0.60),
        (98, 0.41, -21, "C major", 690, 0.11, 0.32, 1, 0.15),
    ]
    with db:
        for i in range(1, 19):
            db.execute(
                """INSERT INTO tracks(root,path,stamp,title,artist,genre,album,album_artist,duration,format)
                        VALUES ('root',?,'0',?,?,?,'Record','Various',180,'mp3')""",
                (str(i), f"Song {i}", f"Artist {i}", str(i)),
            )
            db.execute("INSERT INTO audio_features VALUES (?,?,0,?,?,?,?,?,?,?,?,?)",
                       (i, audio.VERSION, *groups[(i - 1) // 6]))

    chill = await (await client.post("/api/dj", json={"mood": "chill"})).json()
    workout = await (await client.post("/api/dj", json={"mood": "workout"})).json()
    assert chill["mode"] == workout["mode"] == "audio"
    assert set(chill["tracks"]) == set(range(1, 7))
    assert set(workout["tracks"]) == set(range(7, 13))
    assert len(chill["tracks"]) == DJ_BATCH
    assert set(chill["reasons"]) == {str(tid) for tid in chill["tracks"]}
    assert any("Chill mood" in reason for reasons in chill["reasons"].values() for reason in reasons)
    assert any("Workout mood" in reason for reasons in workout["reasons"].values() for reason in reasons)

    now = datetime.now(timezone.utc)
    baseline_other = dj_batch(data, 2, "auto", now=now)
    # A repeated finished track creates a positive sonic anchor; an early
    # skipped track must leave the eligible set for this profile alone.
    for _ in range(5):
        responded = await (await client.post("/api/history/1", json={})).json()
        assert (await client.put(
            f"/api/history/{responded['play']}", json={"track": 1, "outcome": "finish"}
        )).ok
    rejected = await (await client.post("/api/history/2", json={})).json()
    assert (await client.put(
        f"/api/history/{rejected['play']}", json={"track": 2, "outcome": "skip"}
    )).ok
    personalized = await (await client.post("/api/dj", json={})).json()
    assert 2 not in personalized["tracks"]
    assert sum(i in range(1, 7) for i in personalized["tracks"]) >= 4
    assert dj_batch(data, 2, "auto", now=now) == baseline_other
    next_batch = await (await client.post("/api/dj", json={
        "seed": personalized["tracks"][-1], "exclude": personalized["tracks"]
    })).json()
    assert len(next_batch["tracks"]) == DJ_BATCH
    assert not set(next_batch["tracks"]) & set(personalized["tracks"])
    assert len(set(next_batch["tracks"])) == DJ_BATCH

    exhausted = await (await client.post("/api/dj", json={
        "exclude": list(range(1, 19))
    })).json()
    assert exhausted["tracks"] == []
    with db:
        db.execute("DELETE FROM audio_features")
    fallback = await (await client.post("/api/dj", json={"mood": "focus"})).json()
    assert fallback["mode"] == "metadata"
    assert len(fallback["tracks"]) == DJ_BATCH and 2 not in fallback["tracks"]


async def test_dj_listening_styles_and_honest_local_reasons(library_dir, aiohttp_client):
    client = await aiohttp_client(create_app())
    await analyzed(client, 0)
    await client.post("/api/setup", json=ADMIN)
    await client.post("/api/users", json=OTHER)
    db, data = client.app[DB], client.app[LIB].data
    with db:
        for i in range(1, 19):
            db.execute(
                """INSERT INTO tracks(root,path,stamp,title,artist,genre,album,album_artist,duration,format)
                        VALUES ('root',?,'0',?,?,?,'Record','Various',180,'mp3')""",
                (str(i), f"Song {i}", f"Artist {i}", str(i)),
            )
        # Simulate known favorites with fresh history and untouched songs.
        for i in range(1, 7):
            db.execute("INSERT INTO likes VALUES(1,?)", (i,))
            db.execute("INSERT INTO history(user,track,outcome) VALUES(1,?,'finish')", (i,))
    familiar = await (await client.post("/api/dj", json={"discovery": "familiar"})).json()
    discover = await (await client.post("/api/dj", json={"discovery": "discover"})).json()
    default = await (await client.post("/api/dj", json={})).json()
    balanced = await (await client.post("/api/dj", json={"discovery": "balanced"})).json()
    assert familiar["discovery"] == "familiar"
    assert discover["discovery"] == "discover"
    assert default == balanced
    assert set(familiar["tracks"]) == set(range(1, 7))
    assert set(discover["tracks"]).isdisjoint(familiar["tracks"])
    for reasons in familiar["reasons"].values():
        assert "You liked this song." in reasons
        assert any("Sound measurements are unavailable" in reason for reason in reasons)
    for reasons in discover["reasons"].values():
        assert "Outside your recent listening rotation." in reasons
        assert not any("You liked" in reason or "measured sound fits" in reason for reason in reasons)
    other = dj_batch(data, 2, "auto", discovery="familiar")
    assert all("You liked this song." not in reasons for reasons in other["reasons"].values())
    assert all(any("learns your listening taste" in reason for reason in reasons)
               for reasons in other["reasons"].values())
