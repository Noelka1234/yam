"""Natural album continuation uses the authenticated listener's own library."""
from apps.server import audio
from apps.server.main import DB, create_app
from tests.test_recommendations import analyzed, library_dir
from tests.test_server import ADMIN


async def test_autoplay(library_dir, aiohttp_client):
    client = await aiohttp_client(create_app())
    await analyzed(client, 0)
    assert (await client.post("/api/autoplay/1", json={})).status == 401
    await client.post("/api/setup", json=ADMIN)
    db = client.app[DB]
    near = (98, 0.41, -21, "C major", 690, 0.11, 0.32, 1, 0.15)
    far = (150, 0.96, -8, "Eb major", 2900, 0.25, 0.67, 9, 0.60)
    with db:
        for i in range(1, 8):
            db.execute(
                """INSERT INTO tracks(root,path,stamp,title,artist,genre,album,album_artist,duration,format)
                        VALUES ('root',?,'0',?,'Artist',?,?, 'Artist',180,'mp3')""",
                (str(i), f"Song {i}", "Rock" if i != 5 else "Jazz", "Record A" if i < 3 else f"Record {i}"),
            )
            if i != 7:
                db.execute("INSERT INTO audio_features VALUES (?,?,0,?,?,?,?,?,?,?,?,?)",
                           (i, audio.VERSION, *(far if i == 5 else near)))
    # Song 4 skipped, song 2 same album, 3 already queued, only 6 related.
    play = await (await client.post("/api/history/4", json={})).json()
    await client.put(f"/api/history/{play['play']}", json={"track": 4, "outcome": "skip"})
    response = await (await client.post("/api/autoplay/1", json={"exclude": [1, 3]})).json()
    assert response["mode"] == "audio"
    assert response["tracks"] == [6]
    fallback = await (await client.post("/api/autoplay/1", json={"exclude": [1, 3, 6]})).json()
    assert fallback["mode"] == "metadata"
    assert fallback["tracks"] == [7]
    empty = await (await client.post("/api/autoplay/1", json={"exclude": [1, 3, 6, 7]})).json()
    assert empty["tracks"] == []
    assert (await client.post("/api/autoplay/999", json={})).status == 404
    assert (await client.post("/api/autoplay/1", json={"exclude": [True]})).status == 400
    assert (await client.post("/api/autoplay/1", json={"exclude": list(range(1, 100002))})).status == 400
    with db:
        assert db.execute("SELECT COUNT(*) FROM history").fetchone()[0] == 1
