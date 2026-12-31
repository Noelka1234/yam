"""Artist highlights use canonical local credits and private recorded outcomes."""
import pytest

from apps.server.main import LIB, create_app
from tests.test_server import ADMIN, OTHER, sample, wait_for_scan
from tests.wav_tags import write_wav_id3


@pytest.fixture
async def artist_server(tmp_path, monkeypatch, aiohttp_client):
    folder = tmp_path / "music"
    monkeypatch.setenv("MUSIC_DIRS", str(folder))
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("SETUP_KEY", ADMIN["key"])
    for i, (credit, album_artist, title) in enumerate([
        ("Signal", "Signal", "Morning"),
        ("Signal; Guest", "Guest", "Night"),
        ("Unrelated", "Unrelated", "Other"),
    ]):
        path = folder / f"{i}.wav"
        sample(path)
        write_wav_id3(path, {"TIT2": title, "TPE1": credit, "TPE2": album_artist,
                             "TALB": f"Release {i}", "TDRC": "2025"})
    client = await aiohttp_client(create_app())
    await wait_for_scan(client.app[LIB])
    return client


async def test_artist_stats_profile_isolation_and_collaborators(artist_server):
    c = artist_server
    endpoint = "/api/artists/stats?name=Signal"
    assert (await c.get(endpoint)).status == 401
    assert (await c.post("/api/setup", json=ADMIN)).status == 200
    assert (await c.get("/api/artists/stats")).status == 400
    assert (await c.post("/api/users", json=OTHER)).status == 201
    tracks = {t["title"]: t for t in await (await c.get("/api/tracks")).json()}
    morning, night, unrelated = (tracks[t]["id"] for t in ["Morning", "Night", "Other"])
    assert await (await c.get(endpoint)).json() == {
        "artist": "Signal", "completedPlays": 0, "topTracks": []}
    async def record(track, outcome):
        start = await (await c.post(f"/api/history/{track}", json={})).json()
        if outcome:
            assert (await c.put(f"/api/history/{start['play']}",
                json={"track": track, "outcome": outcome})).status == 200
    await record(morning, "finish")
    await record(night, "finish")
    await record(night, "finish")
    await record(night, "skip")
    await record(night, None)
    await record(unrelated, "finish")
    assert await (await c.get(endpoint)).json() == {
        "artist": "Signal", "completedPlays": 3,
        "topTracks": [{"id": night, "plays": 2}, {"id": morning, "plays": 1}]}
    guest = await(await c.get("/api/artists/stats?name=Guest")).json()
    assert guest["topTracks"] == [{"id": night, "plays": 2}]
    assert (await c.post("/api/login", json=OTHER)).status == 200
    assert (await(await c.get(endpoint)).json())["topTracks"] == []
