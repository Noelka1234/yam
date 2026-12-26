"""Generate listener-specific daily sequences from local playback signals."""

from collections import Counter
from contextlib import closing
from datetime import datetime, timezone
from math import log1p
from random import Random

from .library import connect


def daily_mixes(data, uid, now=None):
    now = now or datetime.now(timezone.utc)
    day = now.date().isoformat()
    with closing(connect(data)) as db:
        tracks = {
            r["id"]: r
            for r in db.execute("SELECT id, artist, genre FROM tracks ORDER BY id")
        }
        likes = {
            r[0] for r in db.execute("SELECT track FROM likes WHERE user=?", (uid,))
        }
        history = db.execute(
            "SELECT track, played, outcome FROM history WHERE user=? ORDER BY played DESC,rowid DESC LIMIT 5000",
            (uid,),
        )
        scores, last = Counter(), {}
        for track, played, outcome in history:
            age = max(0, (now.timestamp() - played) / 86400)
            last.setdefault(track, age)
            weight = {"skip": -3, "finish": 3}.get(outcome, 0.6)
            scores[track] += weight * 0.5 ** (age / 21)
    for track in likes:
        scores[track] += 5

    artists, genres = Counter(), Counter()

    def features(t):
        return t["artist"].casefold(), (t["genre"] or "").casefold()

    for tid, t in tracks.items():
        artist, genre = features(t)
        if artist != "unknown artist":
            artists[artist] += scores[tid]
        if genre:
            genres[genre] += scores[tid]
    rng = Random(f"{uid}:{day}")
    preferred = [a for a, score in artists.most_common(5) if score > 0]
    anchor = (
        rng.choices(preferred, weights=[artists[a] for a in preferred])[0]
        if preferred
        else None
    )
    station = next((t for t in tracks.values() if features(t)[0] == anchor), None)
    titles = [
        "On rotation",
        "Deep cuts",
        station["artist"] + " radio" if station else "Artist shuffle",
    ]
    if not last and not likes:
        titles[:2] = ["Library picks", "Off the shelf"]
    rankings = [[], [], []]
    for tid, t in tracks.items():
        artist, genre = features(t)
        affinity = log1p(max(0, artists[artist])) + 0.6 * log1p(max(0, genres[genre]))
        penalty = min(0, scores[tid]) * 2
        ranks = (
            scores[tid] + affinity,
            affinity + min(1, last.get(tid, 60) / 60) * 4 - int(tid in likes) + penalty,
            5 * (artist == anchor)
            + 2 * bool(station and genre and genre == features(station)[1])
            + 0.4 * affinity
            + penalty,
        )
        for pool, rank in zip(rankings, ranks):
            pool.append((rank + rng.uniform(0, 3), tid))

    # Interleave artists and reserve different opening tracks for small libraries.
    mixes, openers = [], set()
    for title, pool in zip(titles[: len(tracks)], rankings):
        pool.sort(reverse=True)
        ids, names = [], []
        size = min(len(pool), 25, max(3, (len(pool) + 1) // 2))
        while len(ids) < size:
            index = next(
                (
                    i
                    for i, (_, tid) in enumerate(pool)
                    if (
                        tracks[tid]["artist"] != names[-1]
                        if ids
                        else tid not in openers
                    )
                ),
                0,
            )
            _, tid = pool.pop(index)
            ids.append(tid)
            names.append(tracks[tid]["artist"])
        if ids:
            openers.add(ids[0])
            mixes.append({"title": title, "tracks": ids})
    return {"day": day, "mixes": mixes}
