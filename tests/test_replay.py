"""Private Replay API and calendar-bound history aggregates."""

import time

from apps.server.main import DB, LIB
from apps.server.replay import DAY, listening_report, utc_date
from tests.test_server import ADMIN, OTHER, sample, server  # noqa: F401


async def test_replay_profile_dates_and_outcomes(server):
    c = server
    assert (await c.get("/api/replay")).status == 401
    assert (await c.post("/api/setup", json=ADMIN)).status == 200
    assert (await c.post("/api/users", json=OTHER)).status == 201
    empty = await (await c.get("/api/replay")).json()
    assert empty["plays"] == empty["uniqueTracks"] == 0
    assert len(empty["days"]) == 7 and all(day["plays"] == 0 for day in empty["days"])
    assert empty["rediscover"] == empty["topArtists"] == []
    for value in ("0", "999", "week", "7.0"):
        assert (await c.get("/api/replay?days=" + value)).status == 400
    assert (await c.get("/api/replay", headers={"Origin": "https://wrong.invalid"})).status == 403
    lib = c.app[LIB]
    for index in range(2, 6):
        sample(lib.roots[0] / "Synthetic" / "Signals" / f"0{index} - Tone {index}.wav")
    lib.reconcile(False)
    db = c.app[DB]
    now = int(time.time())
    today = now // DAY * DAY
    start = today - 6 * DAY
    with db:
        tracks = [r["id"] for r in db.execute("SELECT id FROM tracks ORDER BY id")]
        a, b, old, forgotten, skipped = tracks
        for tid, title, artist, genre in (
            (a, "Pulse one", "Example feat. Guest", "Jazz"),
            (b, "Pulse two", "Example", "jazz"),
            (old, "Old signal", "Past", "Rock"),
            (forgotten, "Forgotten signal", "Past", None),
            (skipped, "Noise", "Noise", "Noise"),
        ):
            db.execute("UPDATE tracks SET title=?,artist=?,genre=? WHERE id=?", (title, artist, genre, tid))
        events = [
            (a, start, "finish"), (a, today, "skip"), (a, now, None),
            (b, today - DAY, "finish"),
            (old, start - 1, None), (old, start - DAY, "finish"),
            (forgotten, today - 60 * DAY, "finish"),
            (skipped, today - 70 * DAY, "skip"),
            (b, now + 3600, "finish"),
        ]
        db.executemany("INSERT INTO history(user,track,played,outcome) VALUES(1,?,?,?)", events)
        db.execute("INSERT INTO history(user,track,played,outcome) VALUES(2,?,?,?)", (old, now, "finish"))
        db.execute("INSERT INTO unavailable(track) VALUES(?)", (b,))
    report = listening_report(lib.data, 1, 7, now)
    assert report["from"] == utc_date(start)
    assert report["through"] == utc_date(today)
    assert report["previousFrom"] == utc_date(start - 7 * DAY)
    assert report["plays"] == 4 and report["previousPlays"] == 2
    assert (report["finished"], report["skipped"], report["unknown"]) == (2, 1, 1)
    assert report["uniqueTracks"] == 2 and report["uniqueArtists"] == 2
    assert report["activeDays"] == 3
    assert sum(day["plays"] for day in report["days"]) == 4
    assert report["days"][0]["plays"] == 1
    assert [row["id"] for row in report["topTracks"]] == [a, b]
    assert report["topTracks"][1]["available"] is False
    assert report["topArtists"] == [{"name": "Example", "plays": 4}, {"name": "Guest", "plays": 3}]
    assert [(g["name"], g["plays"], g["previousPlays"]) for g in report["genres"]] == [
        ("Jazz", 4, 0), ("Rock", 0, 2),
    ]
    assert [row["id"] for row in report["rediscover"]] == [old, forgotten]
    assert report["rediscover"][0]["lastPlayed"] == utc_date(start - 1)
    response = await c.get("/api/replay?days=30")
    assert response.status == 200 and "no-store" in response.headers["Cache-Control"]
    monthly = await response.json()
    assert len(monthly["days"]) == 30
    assert monthly["plays"] == 6 and monthly["previousPlays"] == 0
    assert [row["id"] for row in monthly["rediscover"]] == [forgotten]

    # Different authenticated profiles see their own plays only.
    old_key = (await (await c.get("/api/me")).json())["profileKey"]
    await c.post("/api/login", json=OTHER)
    assert (await c.get("/api/replay", headers={"X-Yam-Profile": old_key})).status == 409
    other = await (await c.get("/api/replay")).json()
    assert other["plays"] == 1 and other["topTracks"][0]["id"] == old
    assert other["rediscover"] == []
