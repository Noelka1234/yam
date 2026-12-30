"""Offline recommendation model. Only the current listener's events enter a request."""

from collections import Counter
from contextlib import closing
from dataclasses import dataclass
from datetime import datetime, timezone
from math import ceil

import numpy as np

from .audio import NOTES
from .library import connect

# All four components are on a 0..1 scale. Tune them together here.
WEIGHTS = dict(audio=0.40, behavior=0.30, preference=0.20, discovery=0.10)
HALF_LIFE_DAYS = 21
MAX_TRACKS = 25
TIMED_CANDIDATES = 256
DAILY_BALANCE_TARGET = 10
MIN_DAILY_AFFINITY = 0.35
MAX_DAILY_REGRET = 0.20
MAX_ANCHORS = 12
DJ_MOODS = ("auto", "chill", "focus", "workout")
DJ_BATCH = 6
DJ_EXCLUSIONS = 1000
AUTOPLAY_EXCLUSIONS = 100000
AUTOPLAY_BATCH = 10
MIN_AUTOPLAY_AFFINITY = 0.35
# Keep the original ranking exactly for balanced. Familiar users get more
# weight on positive history; discovery users get more weight on novelty.
DJ_STYLES = {
    "familiar": (0.32, 0.40, 0.20, 0.04, 0.04),
    "balanced": (0.32, 0.24, 0.12, 0.24, 0.08),
    "discover": (0.24, 0.10, 0.08, 0.50, 0.08),
}


def hybrid_score(audio, behavior, preference, discovery):
    return (
        WEIGHTS["audio"] * audio
        + WEIGHTS["behavior"] * behavior
        + WEIGHTS["preference"] * preference
        + WEIGHTS["discovery"] * discovery
    )


@dataclass
class Taste:
    signal: np.ndarray
    behavior: np.ndarray
    preference: np.ndarray
    novelty: np.ndarray
    liked: np.ndarray
    last: np.ndarray
    favorite: str | None


def taste_profile(rows, history, likes, timestamp):
    """Repeated listens accumulate before saturation. Starts alone are weak evidence."""
    scores, last = Counter(), {}
    for tid, played, outcome in history:
        age = max(0, (timestamp - played) / 86400)
        last.setdefault(tid, age)
        points = {"skip": -3, "finish": 3}.get(outcome, 0.6)
        scores[tid] += points * 0.5 ** (age / HALF_LIFE_DAYS)
    for tid in likes:
        scores[tid] += 5

    artists, genres = Counter(), Counter()
    preferences = []
    for row in rows:
        artist = row["artist"].casefold()
        genre = (row["genre"] or "").casefold()
        signal = scores[row["id"]]
        if artist != "unknown artist":
            artists[artist] += signal
        if genre:
            genres[genre] += signal
        preferences.append((artist, genre))

    signal = np.array([scores[r["id"]] for r in rows], dtype=float)
    behavior = 0.5 + 0.5 * np.tanh(signal / 5)
    affinities = np.array(
        [0.65 * artists[a] + 0.35 * genres[g] for a, g in preferences]
    )
    preference = 0.5 + 0.5 * np.tanh(affinities / 9)
    liked = np.array([r["id"] in likes for r in rows], dtype=bool)
    days = np.array([last.get(r["id"], np.inf) for r in rows])
    novelty = np.minimum(days / 60, 1) * np.where(liked, 0.2, 1.0)
    best = max(artists, key=artists.get, default=None)
    favorite = next(
        (
            r["artist"]
            for r in rows
            if r["artist"].casefold() == best and artists[best] > 0
        ),
        None,
    )
    return Taste(signal, behavior, preference, novelty, liked, days, favorite)


def fifths(key):
    """Major and relative minor keys share a position on the circle of fifths."""
    if not key:
        return -1
    root, mode = key.split()
    return ((NOTES.index(root) + (3 if mode == "minor" else 0)) * 7) % 12


class Sound:
    """Compare one reference to the catalogue at a time, never an N by N matrix."""

    def __init__(self, rows):
        def column(name):
            return np.array([r[name] for r in rows], dtype=float)

        self.energy = column("energy")
        self.bpm = column("bpm")
        self.dynamics = column("dynamics_db")
        self.pulse = column("pulse")
        self.brightness = column("centroid_hz")
        self.keys = np.array([fifths(r["musical_key"]) for r in rows])
        self.valid = np.isfinite(self.energy) & (column("loudness_db") > -65)
        # Scales define meaningful differences in each dimension. Log frequency
        # makes relative changes comparable between bass and treble.
        self.features = np.array(
            [
                self.energy / 0.22,
                column("loudness_db") / 12,
                np.log1p(self.brightness / 200) / 0.65,
                column("flatness") / 0.22,
                column("bass") / 0.35,
                self.dynamics / 12,
                self.pulse / 0.35,
            ]
        )

    def similar(self, seed):
        difference = self.features - self.features[:, seed, None]
        distance = np.sum(
            np.minimum(difference**2, 4)
            * np.array([0.22, 0.12, 0.19, 0.10, 0.14, 0.10, 0.13])[:, None],
            axis=0,
        )
        if np.isfinite(self.bpm[seed]):
            delta = abs(np.log2(self.bpm / self.bpm[seed]))
            # A half-time beat is a partial match, not a fully identical tempo.
            delta = np.minimum(delta, abs(delta - 1) + 0.22)
            distance += np.nan_to_num(0.28 * np.minimum((delta / 0.32) ** 2, 4))
        if self.keys[seed] >= 0:
            interval = abs(self.keys - self.keys[seed])
            distance += np.where(
                self.keys >= 0, 0.05 * np.minimum(interval, 12 - interval), 0
            )
        return np.where(self.valid, np.exp(-distance), 0.0)

    def taste_match(self, taste):
        # Preserve multiple styles rather than averaging loud and soft favorites
        # into a single sound which the listener may never have played.
        anchors = np.flatnonzero(self.valid & (taste.signal >= 0.1))
        if not len(anchors):
            return np.full(len(self.valid), 0.5)
        anchors = anchors[
            np.argsort(-taste.signal[anchors], kind="stable")[:MAX_ANCHORS]
        ]
        weights = np.sqrt(taste.signal[anchors])
        peak = np.zeros(len(self.valid))
        average = np.zeros(len(self.valid))
        # A lone start or a long-ago play should not count like a recent finish.
        maximum = max(np.sqrt(3), weights.max())
        total = weights.sum()
        for seed, weight in zip(anchors, weights):
            match = self.similar(seed)
            peak = np.maximum(peak, match * weight / maximum)
            average += (weight / total) * match
        confidence = weights.max() / maximum
        return np.where(
            self.valid,
            0.6 * peak + 0.4 * confidence * average + 0.5 * (1 - confidence),
            0.5,
        )

    def moods(self):
        # Soft targets work across genres. Missing tempo carries neutral evidence.
        def pace(target, width):
            return np.nan_to_num(np.exp(-(((self.bpm - target) / width) ** 2)), nan=0.5)

        gentle = 1 - np.minimum(self.brightness / 3000, 1)
        steady = 1 - np.minimum(self.dynamics / 20, 1)
        yield "Chill", 0.50 * (1 - self.energy) + 0.30 * pace(78, 30) + 0.20 * gentle
        yield (
            "Workout",
            0.45 * self.energy
            + 0.35 * pace(145, 38)
            + 0.20 * np.minimum(self.pulse * 3, 1),
        )
        yield (
            "Focus",
            0.35 * steady
            + 0.25 * gentle
            + 0.20 * pace(98, 36)
            + 0.20 * (1 - abs(self.energy - 0.43)),
        )


def balance_daily_clusters(affinity, valid, seeds):
    """Fill small clusters with still-related tracks from larger clusters.

    Keep the closest-seed assignment by default. Move only a non-seed track
    whose donor can spare it, whose audio affinity to the receiving seed is
    meaningful, and whose loss of affinity is small. A cluster may honestly
    remain short if the catalogue does not contain suitable alternatives.
    At most three clusters and ten moves per cluster keep the work linear in
    the catalogue size, without pairwise song comparisons.
    """
    affinity = np.asarray(affinity)
    assigned = np.argmax(affinity, axis=0)
    eligible = np.flatnonzero(valid)
    sizes = np.bincount(assigned[eligible], minlength=len(affinity))
    target = min(DAILY_BALANCE_TARGET, len(eligible) // len(affinity))
    if sizes.min() >= target:
        return assigned
    # A seed defines its mix and must never be reassigned to another.
    movable = valid.copy()
    movable[seeds] = False
    closest = affinity[assigned, np.arange(len(assigned))]
    for i in np.argsort(sizes, kind="stable"):
        if sizes[i] >= target:
            continue
        loss = closest - affinity[i]
        while sizes[i] < target:
            candidates = (
                movable
                & (assigned != i)
                & (sizes[assigned] > target)
                & (affinity[i] >= MIN_DAILY_AFFINITY)
                & (loss <= MAX_DAILY_REGRET)
            )
            if not candidates.any():
                break
            # Prefer the smallest loss of fit; ties prefer the more related
            # track, then catalogue/track ID order for deterministic mixes.
            minimum = np.min(loss[candidates])
            pick = np.argmax(np.where(candidates & (loss == minimum), affinity[i], -1))
            sizes[assigned[pick]] -= 1
            assigned[pick] = i
            sizes[i] += 1
            movable[pick] = False
    return assigned


def fit_tracks(ranked, durations, seconds):
    """Fit whole songs from a bounded shortlist, preserving preference order.

    Bit n is set when some subset fits exactly n tenths of a second. Round
    up per track so a preview cannot run over its budget. Stop as soon as
    the strongest prefix gets close, instead of padding with weaker picks.
    """
    budget = seconds * 10
    mask = (1 << (budget + 1)) - 1
    tolerance = min(120, budget // 100)
    history = [1]
    choices = []
    for index in ranked:
        ticks = ceil(durations[index] * 10)
        if not 0 < ticks <= budget:
            continue
        previous = history[-1]
        history.append(previous | ((previous << ticks) & mask))
        choices.append((index, ticks))
        if history[-1].bit_length() - 1 >= budget - tolerance:
            break
    remaining = history[-1].bit_length() - 1
    selected = []
    for (index, ticks), previous in zip(reversed(choices), reversed(history[:-1])):
        # Skip a lower-ranked track if an earlier combination already fits.
        if not (previous >> remaining) & 1:
            selected.append(index)
            remaining -= ticks
    return selected[::-1]


class Recommendations:
    def __init__(self, data, uid, now):
        self.day = now.date().isoformat()
        with closing(connect(data)) as db:
            db.execute("BEGIN")
            self.rows = db.execute("""
                SELECT t.id,t.duration,artist,genre,album,album_artist,bpm,energy,loudness_db,
                       musical_key,centroid_hz,flatness,bass,dynamics_db,pulse
                FROM available_tracks t LEFT JOIN audio_features f ON t.id=f.track
                ORDER BY t.id
            """).fetchall()
            likes = {
                r[0] for r in db.execute("SELECT track FROM likes WHERE user=?", (uid,))
            }
            history = db.execute(
                """SELECT track,played,outcome FROM history WHERE user=?
                                ORDER BY played DESC,rowid DESC LIMIT 5000""",
                (uid,),
            )
            self.taste = taste_profile(self.rows, history, likes, now.timestamp())
        self.sound = Sound(self.rows)
        self.ids = np.array([r["id"] for r in self.rows], dtype=int)
        self.artists = np.array(
            [r["artist"].casefold() for r in self.rows], dtype=object
        )
        self.albums = np.array(
            [(r["album_artist"] + "\n" + r["album"]).casefold() for r in self.rows],
            dtype=object,
        )
        self.eligible = self.taste.signal > -1
        self.limit = min(MAX_TRACKS, max(3, (len(self.rows) + 1) // 2))
        rng = np.random.default_rng([uid, now.date().toordinal()])
        self.discovery = 0.5 * self.taste.novelty + 0.3 * rng.random(len(self.rows))
        self.match = self.sound.taste_match(self.taste)

    def score(self, audio):
        return hybrid_score(
            audio, self.taste.behavior, self.taste.preference, self.discovery
        )

    def sequence(self, score, mask, limit=None):
        """Spend the remaining 20% of discovery on artist and album variety."""
        candidates = np.flatnonzero(mask & self.eligible)
        # Only candidates within the variety bonus of the top results can enter.
        limit = limit or self.limit
        bonus = 0.2 * WEIGHTS["discovery"]
        if len(candidates) > limit:
            values = score[candidates]
            floor = np.partition(values, -limit)[-limit] - bonus
            candidates = candidates[values >= floor]
        ranks = score[candidates].copy()
        ids = []
        for _ in range(min(limit, len(candidates))):
            i = ranks.argmax()
            picked = candidates[i]
            ids.append(int(self.ids[picked]))
            ranks[i] = -np.inf
            different = (self.artists[candidates] != self.artists[picked]).astype(float)
            other_album = (self.albums[candidates] != self.albums[picked]).astype(float)
            ranks = np.where(
                np.isfinite(ranks),
                score[candidates] + bonus * (0.65 * different + 0.35 * other_album),
                -np.inf,
            )
        return ids

    def timed(self, minutes, mood):
        seconds = minutes * 60
        durations = np.array([row["duration"] for row in self.rows], dtype=float)
        usable = self.eligible & (durations > 0) & (durations <= seconds)
        scores = self.score(self.match)
        if mood != "auto":
            match = dict(self.sound.moods())[mood.title()]
            usable &= self.sound.valid & np.isfinite(match)
            if usable.any():
                # Use the same relative mood cutoff as the daily mood mixes.
                cutoff = max(np.median(match[usable]), match[usable].max() - 0.22)
                usable &= match >= cutoff
                scores = 0.48 * scores + 0.52 * match
        candidates = np.flatnonzero(usable)
        ranked = candidates[np.argsort(-scores[candidates], kind="stable")[:TIMED_CANDIDATES]]
        chosen = fit_tracks(ranked, durations, seconds)
        mask = np.zeros(len(self.ids), dtype=bool)
        mask[chosen] = True
        return {
            "tracks": self.sequence(scores, mask, TIMED_CANDIDATES),
            "duration": float(durations[chosen].sum()),
        }

    def clusters(self):
        """Seed with a favorite, then choose distant, high-affinity exemplars."""
        valid = self.sound.valid & self.eligible
        count = min(3, (int(valid.sum()) + 4) // 5)
        if not count:
            return []
        base = self.score(self.match)
        affinity = []
        seeds = []
        nearest = np.zeros(len(valid))
        for _ in range(count):
            priority = (0.18 + base) * (1 - nearest)
            seed = np.argmax(np.where(valid, priority, -1))
            if nearest[seed] > 0.86:
                break
            match = self.sound.similar(seed)
            seeds.append(seed)
            affinity.append(match)
            nearest = np.maximum(nearest, match)
        # Each song belongs to one cluster. Small or uneven groups can grow
        # with related songs, but never by padding them with unrelated tracks.
        assigned = balance_daily_clusters(affinity, valid, seeds)
        mixes = []
        for i, similarity in enumerate(affinity):
            mask = valid & (assigned == i)
            ids = self.sequence(
                self.score(0.7 * similarity + 0.3 * self.match), mask, MAX_TRACKS
            )
            mixes.append({"title": f"Daily mix {i + 1:02}", "tracks": ids})
        return mixes

    def collections(self):
        profile = self.taste
        score = self.score(self.match)
        favorites = profile.signal >= 0.5
        # Keep a usable queue on small/new libraries, with favorites first.
        rotation = self.sequence(score, favorites)
        if len(rotation) < self.limit:
            rotation += self.sequence(score, ~favorites, self.limit - len(rotation))
        # Reserve Discover for tracks outside recent rotation and saved songs.
        discover = self.sequence(score, (profile.last >= 14) & ~profile.liked)
        if not self.eligible.any():
            return []
        station = profile.favorite
        artist_match = (
            (self.artists == station.casefold()) if station else np.zeros(len(self.ids))
        )
        radio = self.sequence(
            self.score(0.6 * self.match + 0.4 * artist_match), self.eligible
        )
        return [
            {
                "title": "On Rotation" if favorites.any() else "Library picks",
                "tracks": rotation,
            },
            {"title": "Discover", "tracks": discover},
            {
                "title": station + " radio" if station else "Artist shuffle",
                "tracks": radio,
            },
        ][: len(self.rows)]

    def mood_mixes(self):
        usable = self.sound.valid & self.eligible
        if not usable.any():
            return []
        result = []
        for title, match in self.sound.moods():
            cutoff = max(np.median(match[usable]), match[usable].max() - 0.22)
            mask = usable & (match >= cutoff)
            result.append(
                {"title": title, "tracks": self.sequence(self.score(match), mask)}
            )
        return result

    def dj(self, mood, seed=None, exclude=(), discovery="balanced"):
        """A small, fresh session queue using the latest profile history.

        Keep both a taste and a local musical-flow signal: repeatedly choosing
        the nearest neighbour alone can get stuck on one album. Exclusions
        include the already scheduled songs, not the listener's entire history.
        """
        remaining = self.eligible & (self.ids != seed) & ~np.isin(self.ids, list(exclude))
        if not remaining.any():
            return {"mood": mood, "mode": "metadata", "tracks": [],
                    "discovery": discovery, "reasons": {}}
        sound = self.sound
        mood_match = np.full(len(self.ids), 0.5)
        if mood != "auto":
            mood_match = np.nan_to_num(dict(sound.moods())[mood.title()], nan=0.5)
        # Match positive anchors but softly steer away from recently rejected
        # sounds. A dislike of one track must not blacklist its entire genre.
        rejected = np.flatnonzero(sound.valid & (self.taste.signal < -1))
        rejected = rejected[np.argsort(self.taste.signal[rejected])[:6]]
        aversion = np.zeros(len(self.ids))
        for index in rejected:
            aversion = np.maximum(aversion, np.nan_to_num(sound.similar(index)) *
                                  min(1.0, -self.taste.signal[index] / 5))
        taste = np.nan_to_num(self.match, nan=0.5)
        sound_weight, history_weight, preference_weight, novelty_weight, random_weight = DJ_STYLES[discovery]
        base = (sound_weight * taste + history_weight * self.taste.behavior
                + preference_weight * self.taste.preference + novelty_weight * self.taste.novelty
                + random_weight * self.discovery - 0.18 * aversion)
        if mood != "auto":
            base = 0.48 * base + 0.52 * mood_match
        # Start from the requested continuation seed, if it is still known.
        previous = np.flatnonzero(self.ids == seed)
        previous = int(previous[0]) if len(previous) else None
        artists, albums = Counter(), Counter()
        selected, reasons = [], {}
        analyzed = False
        has_positive_anchor = bool(np.any(sound.valid & (self.taste.signal >= 0.1)))
        has_history = bool(np.any(np.isfinite(self.taste.last) | self.taste.liked))
        personal_scale = 1.0 if mood == "auto" else 0.48
        for _ in range(min(DJ_BATCH, int(remaining.sum()))):
            flow = np.full(len(self.ids), 0.5)
            if previous is not None and sound.valid[previous]:
                flow = np.where(sound.valid, np.nan_to_num(sound.similar(previous)), 0.5)
            # Favor a smooth sequence, but keep the listener's requested mood
            # and taste dominant. Encourage variety across the batch.
            penalty = np.array([0.06 * artists[a] + 0.04 * albums[b]
                                for a, b in zip(self.artists, self.albums)])
            score = 0.84 * base + 0.16 * flow - penalty
            picked = int(np.argmax(np.where(remaining, score, -np.inf)))
            tid = int(self.ids[picked])
            selected.append(tid)
            # Explain only evidence available to this ranking, using actual
            # positive contributions above neutral (not generated claims).
            evidence = []
            if self.taste.liked[picked]:
                evidence.append((personal_scale * history_weight * self.taste.behavior[picked],
                                 "You liked this song."))
            elif self.taste.signal[picked] >= 0.6:
                evidence.append((personal_scale * history_weight * (self.taste.behavior[picked] - 0.5),
                                 "Your listening history favors this track."))
            if has_positive_anchor and sound.valid[picked] and taste[picked] > 0.6:
                evidence.append((personal_scale * sound_weight * (taste[picked] - 0.5),
                                 "Its sound matches music you have enjoyed."))
            if self.taste.preference[picked] > 0.6:
                evidence.append((personal_scale * preference_weight * (self.taste.preference[picked] - 0.5),
                                 "Its artist or genre fits your listening habits."))
            if has_history and self.taste.novelty[picked] >= 0.35:
                evidence.append((personal_scale * novelty_weight * self.taste.novelty[picked],
                                 "Outside your recent listening rotation."))
            if mood != "auto" and sound.valid[picked] and mood_match[picked] > 0.6:
                evidence.append((0.52 * (mood_match[picked] - 0.5),
                                 f"Its measured sound fits the {mood.title()} mood."))
            if previous is not None and sound.valid[previous] and sound.valid[picked] and flow[picked] > 0.7:
                evidence.append(((0.16 / 0.84) * (flow[picked] - 0.5),
                                 "Its sound fits the preceding track."))
            explanation = [reason for _, reason in sorted(evidence, reverse=True)[:2]]
            if not explanation:
                explanation.append("A library pick while Yam learns your listening taste."
                                   if not has_history else
                                   "A library pick with no strong individual signal in this ranking.")
            if not sound.valid[picked]:
                explanation.append("Sound measurements are unavailable or unsuitable for ranking; selected using local library and listening data.")
            reasons[str(tid)] = explanation
            remaining[picked] = False
            analyzed |= bool(sound.valid[picked])
            artists[self.artists[picked]] += 1
            albums[self.albums[picked]] += 1
            previous = picked
        return {"mood": mood, "mode": "audio" if analyzed else "metadata",
                "tracks": selected, "discovery": discovery, "reasons": reasons}

    def radio(self, tid, exclude=(), continuation=False):
        indices = np.flatnonzero(self.ids == tid)
        if not len(indices):
            return None
        index = indices[0]
        others = (self.ids != tid) & self.eligible
        if continuation:
            # Exclude existing queue AND the seed's album, even when the
            # user finished only some tracks from the album. Never pad with
            # irrelevant candidates when the available library is exhausted.
            others &= ~np.isin(self.ids, exclude)
            if self.rows[index]["album"].casefold() not in ("unknown album", ""):
                others &= self.albums != self.albums[index]
        analyzed = others & self.sound.valid
        if self.sound.valid[index] and analyzed.any():
            match = self.sound.similar(index)
            # Do not let a popular but sonically unrelated song displace a neighbor.
            floor = 0.75 * match[analyzed].max()
            if continuation:
                floor = max(floor, MIN_AUTOPLAY_AFFINITY)
            mask = analyzed & (match >= floor)
            mode = "audio"
        if not (self.sound.valid[index] and analyzed.any()) or (continuation and not mask.any()):
            seed = self.rows[index]
            match = np.zeros(len(self.rows))
            if self.artists[index] != "unknown artist":
                match += 0.45 * (self.artists == self.artists[index])
            if seed["genre"]:
                genre = seed["genre"].casefold()
                match += 0.35 * np.array(
                    [(r["genre"] or "").casefold() == genre for r in self.rows]
                )
            if seed["album"].casefold() != "unknown album":
                match += 0.2 * (self.albums == self.albums[index])
            mask = others & (match > 0)
            if continuation and self.sound.valid[index]:
                # Known unrelated audio must not become eligible simply
                # because it has the same broad genre tag.
                mask &= ~self.sound.valid
            mode = "metadata"
        return {
            "seed": tid,
            "mode": mode,
            "tracks": self.sequence(self.score(match), mask, AUTOPLAY_BATCH if continuation else MAX_TRACKS),
        }


def daily_mixes(data, uid, now=None):
    model = Recommendations(data, uid, now or datetime.now(timezone.utc))
    return {
        "day": model.day,
        "mixes": model.collections(),
        "daily": model.clusters(),
        "moods": model.mood_mixes(),
    }


def timed_mix(data, uid, minutes, mood):
    return Recommendations(data, uid, datetime.now(timezone.utc)).timed(minutes, mood)


def song_radio(data, uid, tid):
    return Recommendations(data, uid, datetime.now(timezone.utc)).radio(tid)


def dj_batch(data, uid, mood, seed=None, exclude=(), now=None, discovery="balanced"):
    return Recommendations(data, uid, now or datetime.now(timezone.utc)).dj(
        mood, seed, exclude, discovery
    )


def autoplay_batch(data, uid, tid, exclude=()):
    return Recommendations(data, uid, datetime.now(timezone.utc)).radio(
        tid, exclude, continuation=True
    )
