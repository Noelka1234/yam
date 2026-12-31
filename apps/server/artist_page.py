"""Private artist-page highlights from completed, recorded local plays."""

from contextlib import closing

from .artists import artist_credits
from .library import connect


def artist_stats(data, uid, name):
    """Rank available credited tracks by recorded completions for this profile.

    Use the same canonical identities as the catalogue. Unknown outcomes,
    skips, undated counts, and imported taste are not completed Yam plays.
    """
    with closing(connect(data)) as db:
        db.execute("BEGIN")
        credits = artist_credits(db.execute(
            "SELECT DISTINCT artist,album_artist_tag FROM available_tracks"
        ))
        rows = db.execute(
            """SELECT t.id,t.artist,t.album_artist_tag,count(*) AS plays
               FROM history h JOIN available_tracks t ON t.id=h.track
               WHERE h.user=? AND h.outcome='finish'
               GROUP BY t.id ORDER BY plays DESC,t.id""", (uid,)
        )
        ranked = [
            {"id": row["id"], "plays": row["plays"]}
            for row in rows
            if name in credits.get((row["artist"], row["album_artist_tag"]), [row["artist"]])
        ]
    return {"artist": name, "completedPlays": sum(item["plays"] for item in ranked),
            "topTracks": ranked[:5]}
