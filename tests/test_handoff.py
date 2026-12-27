"""Profile isolation and explicit, single-use cross-device playback moves."""

import aiohttp

from apps.server.main import DB, HANDOFF_TTL
from tests.test_server import ADMIN, OTHER, server  # noqa: F401


async def test_handoff_freezes_queue_and_cursor(server):
    c = server
    assert (await c.get("/api/handoff")).status == 401
    assert (await c.post("/api/setup", json=ADMIN)).status == 200
    assert (await c.post("/api/users", json=OTHER)).status == 201
    original = {"queue": [1], "index": 0, "position": 0.1}
    older = await (await c.put("/api/me", json={"playback": original})).json()
    sent = {"queue": [1, 1, 1], "index": 1, "position": 0.375, "repeat": 2}
    assert (await c.put("/api/handoff", json=sent)).status == 200
    assert (await (await c.get("/api/me")).json())["playback"] == original
    # Another passive checkpoint must never replace a prepared move.
    assert (await c.patch("/api/playback", json={
        "revision": older["revision"], "index": 0, "position": 0.8,
    })).status == 200
    preview = await (await c.get("/api/handoff")).json()
    assert preview["pending"] and preview["position"] == 0.375
    assert preview["count"] == 3 and preview["song"]["id"] == 1

    async with aiohttp.ClientSession(cookie_jar=aiohttp.CookieJar(unsafe=True)) as phone:
        url = c.make_url
        assert (await phone.post(url("/api/login"), json=OTHER)).status == 200
        assert await (await phone.get(url("/api/handoff"))).json() == {"pending": False}
        assert (await phone.post(url("/api/handoff/claim"), json={"token": preview["token"]})).status == 409
        assert (await phone.post(url("/api/login"), json=ADMIN)).status == 200
        response = await phone.post(url("/api/handoff/claim"), json={"token": preview["token"]})
        assert response.status == 200
        claimed = await response.json()
        assert claimed["playback"] == sent
        assert claimed["revision"] != older["revision"]
        assert (await phone.post(url("/api/handoff/claim"), json={"token": preview["token"]})).status == 409
        assert (await phone.patch(url("/api/playback"), json={
            "revision": claimed["revision"], "index": 2, "position": 0.5,
        })).status == 200

    assert (await c.patch("/api/playback", json={
        "revision": older["revision"], "index": 0, "position": 0.1,
    })).status == 409
    assert await (await c.get("/api/handoff")).json() == {"pending": False}
    state = await (await c.get("/api/me")).json()
    assert state["playback"] == {"queue": sent["queue"], "index": 2, "position": 0.5}


async def test_handoff_stale_preview_expiry_and_validation(server):
    c = server
    await c.post("/api/setup", json=ADMIN)
    sent = {"queue": [1], "index": 0, "position": 0.5, "repeat": 0}
    assert (await c.put("/api/handoff", json=sent, headers={"Origin": "https://wrong.invalid"})).status == 403
    for changes in ({"queue": []}, {"index": -1}, {"repeat": True}, {"position": -1}, {"queue": [True]}):
        assert (await c.put("/api/handoff", json={**sent, **changes})).status == 400
    assert (await c.put("/api/handoff", json={**sent, "queue": [999]})).status == 404
    assert (await c.put("/api/handoff", json=sent)).status == 200
    first = await (await c.get("/api/handoff")).json()
    assert (await c.put("/api/handoff", json={**sent, "position": 100})).status == 200
    second = await (await c.get("/api/handoff")).json()
    assert second["position"] == 1  # Actual duration from the indexed file.
    assert first["token"] != second["token"]
    assert (await c.post("/api/handoff/claim", json={"token": first["token"]})).status == 409
    db = c.app[DB]
    with db:
        db.execute("UPDATE playback_handoffs SET created=unixepoch()-?", (HANDOFF_TTL,))
    assert await (await c.get("/api/handoff")).json() == {"pending": False}
    assert (await c.post("/api/handoff/claim", json={"token": second["token"]})).status == 409
