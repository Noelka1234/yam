"""Private, date-bounded listening summaries computed from recorded history."""

import time
from collections import Counter
from contextlib import closing
from datetime import datetime, timezone

from .artists import artist_credits, clean
from .library import connect

DAY = 86400
PERIODS = (7, 30)
TOP = 8


def utc_date(timestamp):
    return datetime.fromtimestamp(timestamp, timezone.utc).date().isoformat()


def listening_report(data, uid, days, now=None):
    """Today plus preceding UTC dates, compared with the previous date window.

    Counts come only from timestamped history, not guessed duration/lifetime
    play counts. The current day is partial. Outcomes describe play events
    started in the window, not a separately measured listening-time metric.
    """
    if days not in PERIODS:
        raise ValueError("Choose 7 or 30 days")
    now = int(time.time() if now is None else now)
    today = now // DAY * DAY
    start, end = today - (days - 1) * DAY, now + 1
    previous = start - days * DAY

    with closing(connect(data)) as db:
        # Keep the report internally consistent while another device is playing.
        db.execute("BEGIN")
        rows = db.execute(
            """SELECT t.id,t.title,t.artist,t.album_artist_tag,t.genre,
                      EXISTS(SELECT 1 FROM available_tracks a WHERE a.id=t.id) AS available,
                      SUM(h.played>=:start) AS plays,
                      SUM(CASE WHEN h.played>=:start AND h.outcome='finish' THEN 1 ELSE 0 END) AS finished,
                      SUM(CASE WHEN h.played>=:start AND h.outcome='skip' THEN 1 ELSE 0 END) AS skipped,
                      SUM(h.played<:start) AS previous
               FROM history h JOIN tracks t ON t.id=h.track
               WHERE h.user=:uid AND h.played>=:previous AND h.played<:end
               GROUP BY t.id""",
            {"uid": uid, "start": start, "previous": previous, "end": end},
        ).fetchall()
        activity = dict(db.execute(
            """SELECT played / ? AS day,count(*) FROM history
               WHERE user=? AND played>=? AND played<? GROUP BY day""",
            (DAY, uid, start, end),
        ))
        # Preserve album-artist/collaboration conventions used in library browse.
        credits = (
            artist_credits(db.execute("SELECT DISTINCT artist,album_artist_tag FROM tracks"))
            if any(row["plays"] for row in rows) else {}
        )
        forgotten = db.execute(
            """SELECT t.id,t.title,t.artist,MAX(h.played) AS last_played,
                      COUNT(*) AS plays,
                      SUM(CASE WHEN h.outcome='finish' THEN 1 ELSE 0 END) AS finished
               FROM history h JOIN available_tracks t ON t.id=h.track
               WHERE h.user=? AND h.played<?
               GROUP BY t.id HAVING MAX(h.played)<? AND
                   SUM(CASE WHEN h.outcome IS NULL OR h.outcome='finish' THEN 1 ELSE 0 END)>0
               ORDER BY finished DESC, plays DESC,last_played ASC,t.id LIMIT ?""",
            (uid, end, start, TOP),
        ).fetchall()

    played = [row for row in rows if row["plays"]]
    total = sum(row["plays"] for row in played)
    finished = sum(row["finished"] for row in played)
    skipped = sum(row["skipped"] for row in played)
    previous_total = sum(row["previous"] for row in rows)
    artist_counts, genre_counts, previous_genres = Counter(), Counter(), Counter()
    genre_names = {}
    for row in rows:
        plays = row["plays"]
        if plays:
            for name in credits.get((row["artist"], row["album_artist_tag"]), [row["artist"]]):
                artist_counts[name] += plays
        # Treat untagged tracks as an explicit bucket, never fabricate a genre.
        name = clean(row["genre"])
        key = name.casefold() if name else None
        if key is not None:
            genre_names[key] = min(genre_names.get(key, name), name)
        genre_counts[key] += plays
        previous_genres[key] += row["previous"]

    def genre_name(key):
        return genre_names[key] if key is not None else "Untagged"

    def by_rank(counter):
        return sorted(counter, key=lambda k: (-counter[k], str(k).casefold(), str(k)))

    top_tracks = sorted(played, key=lambda r: (-r["plays"], -r["finished"], r["id"]))[:TOP]
    genre_keys = sorted(
        genre_counts.keys() | previous_genres.keys(),
        key=lambda k: (-max(genre_counts[k], previous_genres[k]), genre_name(k).casefold(), str(k)),
    )[:TOP]
    return {
        "period": days, "timezone": "UTC", "from": utc_date(start), "through": utc_date(today),
        "previousFrom": utc_date(previous), "previousThrough": utc_date(start - DAY),
        "plays": total, "finished": finished, "skipped": skipped,
        "unknown": total - finished - skipped, "previousPlays": previous_total,
        "uniqueTracks": len(played), "uniqueArtists": len(artist_counts),
        "activeDays": len(activity),
        "days": [
            {"date": utc_date(day * DAY), "plays": activity.get(day, 0)}
            for day in range(start // DAY, today // DAY + 1)
        ],
        "topTracks": [
            {k: row[k] for k in ("id", "title", "artist", "plays", "finished", "skipped")} |
            {"available": bool(row["available"])} for row in top_tracks
        ],
        "topArtists": [{"name": name, "plays": artist_counts[name]} for name in by_rank(artist_counts)[:TOP]],
        "genres": [
            {"name": genre_name(key), "tagged": key is not None,
             "plays": genre_counts[key], "previousPlays": previous_genres[key]}
            for key in genre_keys
        ],
        "rediscover": [
            {"id": row["id"], "title": row["title"], "artist": row["artist"],
             "plays": row["plays"], "lastPlayed": utc_date(row["last_played"])}
            for row in forgotten
        ],
    }
