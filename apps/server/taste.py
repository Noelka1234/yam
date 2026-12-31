"""User-controlled offline taste seeds, independent of Yam plays and likes.

Only music names and bounded aggregate weights are accepted. Source archives,
account information, full play events and timestamps never belong in the DB.
"""

from collections import Counter, defaultdict
from contextlib import closing
import math
import unicodedata

from .artists import artist_credits
from .library import connect

MAX_MANUAL = 50
MAX_IMPORT = 1000
MAX_TEXT = 180


def clean(value, *, optional=False):
    if not isinstance(value, str) or len(value) > MAX_TEXT:
        raise ValueError('Invalid music name')
    value = ' '.join(unicodedata.normalize('NFKC', value).split())
    if len(value) > MAX_TEXT or any(unicodedata.category(c) in ('Cc', 'Cs') for c in value):
        raise ValueError('Invalid music name')
    if not value and not optional:
        raise ValueError('Missing music name')
    return value


def key(value):
    return ' '.join(unicodedata.normalize('NFKC', value or '').split()).casefold()


def normalize_manual(body):
    if set(body) != {'artists', 'genres'}:
        raise ValueError('Choose artist and genre preferences')
    result = {}
    for kind in ('artists', 'genres'):
        values = body[kind]
        if not isinstance(values, list) or len(values) > MAX_MANUAL:
            raise ValueError('Choose at most 50 artists or genres')
        unique = {}
        for value in values:
            value = clean(value)
            unique.setdefault(key(value), value)
        result[kind] = list(unique.values())
    return result


def normalize_import(body):
    if set(body) != {'entries'} or not isinstance(body['entries'], list):
        raise ValueError('Import a music taste summary')
    entries = body['entries']
    if not 1 <= len(entries) <= MAX_IMPORT:
        raise ValueError('Import between 1 and 1000 music tracks')
    result = {}
    for entry in entries:
        if not isinstance(entry, dict) or set(entry) != {'artist', 'title', 'album', 'weight'}:
            raise ValueError('Only artist, title, album and weight are accepted')
        artist = clean(entry['artist'])
        title = clean(entry['title'])
        album = clean(entry['album'], optional=True)
        weight = entry['weight']
        if type(weight) not in (int, float) or not math.isfinite(weight) or not 0 < weight <= 4:
            raise ValueError('Invalid listening preference weight')
        identity = (key(artist), key(title), key(album))
        prior = result.get(identity)
        if prior is None or weight > prior[-1]:
            result[identity] = (artist, title, album, float(weight))
    return list(result.values())


def manual_preferences(db, uid):
    result = {'artists': [], 'genres': []}
    for row in db.execute('SELECT kind,value FROM taste_manual WHERE user=? ORDER BY kind,value', (uid,)):
        result[row['kind']].append(row['value'])
    return result


def imported_preferences(db, uid):
    return [tuple(row) for row in db.execute(
        'SELECT artist,title,album,weight FROM taste_import WHERE user=? ORDER BY artist,title,album', (uid,))]


def resolve(rows, manual, imported):
    """Map the imported catalog identities without guessing a recording/version.

    If the album is absent, only a unique title+artist match is accepted. A
    multiple match or missing recording can still inform *artist* affinity.
    Re-resolve on each request so future local-library changes are respected.
    """
    if not any(manual.values()) and not imported:
        return {}, {}, {}, {'tracks': 0, 'matched': 0, 'ambiguous': 0, 'unmatched': 0, 'artists': 0}
    pairs = [(r['artist'], r['album_artist_tag']) for r in rows]
    credits = artist_credits(pairs)
    artists = {}
    index = defaultdict(set)
    local_artists = set()
    for row, pair in zip(rows, pairs):
        tid = row['id']
        names = {key(v) for v in credits[pair]} | {key(row['artist'])}
        names -= {'', 'unknown artist'}
        artists[tid] = names
        local_artists.update(names)
        for name in names:
            index[(name, key(row['title']))].add(tid)
    albums = {r['id']: key(r['album']) for r in rows}
    imported_artists = Counter()
    track_seeds = {}
    matched, ambiguous = 0, 0
    for artist, title, album, weight in imported:
        a, t, b = key(artist), key(title), key(album)
        if a in local_artists:
            imported_artists[a] = min(4, imported_artists[a] + weight)
        candidates = index[(a, t)]
        if b:
            candidates = {tid for tid in candidates if albums[tid] == b}
        if len(candidates) == 1:
            tid = next(iter(candidates))
            track_seeds[tid] = max(track_seeds.get(tid, 0), weight)
            matched += 1
        elif len(candidates) > 1:
            ambiguous += 1
    favorites = {key(x) for x in manual['artists']}
    genres = {key(x) for x in manual['genres']}
    manual_weight, artist_weight = {}, {}
    for row in rows:
        tid = row['id']
        manual_weight[tid] = (2.5 if favorites & artists[tid] else 0) + (
            1.5 if key(row['genre']) in genres else 0)
        artist_weight[tid] = max((imported_artists[a] for a in artists[tid]), default=0)
    return track_seeds, manual_weight, artist_weight, {
        'tracks': len(imported), 'matched': matched, 'ambiguous': ambiguous,
        'unmatched': len(imported) - matched - ambiguous, 'artists': len(imported_artists),
    }


def summary(db, uid, imported=None):
    manual = manual_preferences(db, uid)
    if imported is None:
        imported = imported_preferences(db, uid)
    rows = db.execute('SELECT id,title,artist,album,genre,album_artist_tag FROM available_tracks').fetchall()
    *_, stats = resolve(rows, manual, imported)
    return {'manual': manual, 'spotify': stats}


def summary_for_data(data, uid, imported=None):
    with closing(connect(data)) as db:
        db.execute('BEGIN')
        return summary(db, uid, imported)


def replace_manual(db, uid, values):
    with db:
        db.execute('DELETE FROM taste_manual WHERE user=?', (uid,))
        db.executemany('INSERT INTO taste_manual(user,kind,value) VALUES(?,?,?)', (
            (uid, kind, value) for kind, choices in values.items() for value in choices))


def replace_import(db, uid, entries):
    with db:
        db.execute('DELETE FROM taste_import WHERE user=?', (uid,))
        db.executemany('INSERT INTO taste_import(user,artist,title,album,weight) VALUES(?,?,?,?,?)', (
            (uid, *entry) for entry in entries))


MAX_LIKES = 5000


def normalize_likes(body, apply=False):
    expected_fields = {'entries', 'matches'} if apply else {'entries'}
    if set(body) != expected_fields or not isinstance(body['entries'], list):
        raise ValueError('Choose saved Spotify tracks')
    if not 1 <= len(body['entries']) <= MAX_LIKES:
        raise ValueError('Import between 1 and 5000 saved songs')
    identities = set()
    for entry in body['entries']:
        if not isinstance(entry, dict) or set(entry) != {'artist', 'title', 'album'}:
            raise ValueError('Only artist, title and album are accepted')
        identities.add(tuple(key(clean(entry[field])) for field in ('artist', 'title', 'album')))
    expected = None
    if apply:
        matches = body['matches']
        if not isinstance(matches, list) or not 1 <= len(matches) <= MAX_LIKES or any(
                type(tid) is not int or tid <= 0 for tid in matches) or len(set(matches)) != len(matches):
            raise ValueError('Preview saved songs before importing')
        expected = set(matches)
    return identities, expected


def saved_likes(data, uid, identities, expected=None):
    """Match complete track tags only, not album artist or inferred credits.

    Recheck matches atomically at confirmation; never delete existing likes.
    Returned match IDs are local only and the imported source metadata is not
    retained. Unavailable tracks are excluded.
    """
    with closing(connect(data)) as db, db:
        db.execute('BEGIN IMMEDIATE' if expected is not None else 'BEGIN')
        index = defaultdict(set)
        for row in db.execute('SELECT id,artist,title,album FROM available_tracks'):
            identity = tuple(key(row[field]) for field in ('artist', 'title', 'album'))
            if identity in identities:
                index[identity].add(row['id'])
        matches = {next(iter(ids)) for ids in index.values() if len(ids) == 1}
        ambiguous = sum(len(ids) > 1 for ids in index.values())
        existing = {row['track'] for row in db.execute('SELECT track FROM likes WHERE user=?', (uid,))}
        new = matches - existing
        if expected is not None:
            if matches != expected:
                return None
            db.executemany('INSERT OR IGNORE INTO likes(user,track) VALUES(?,?)',
                           ((uid, tid) for tid in sorted(new)))
        return {'tracks': len(identities), 'matched': len(matches), 'ambiguous': ambiguous,
                'unmatched': len(identities) - len(matches) - ambiguous,
                'already_liked': len(matches & existing), 'new': len(new), 'matches': sorted(matches)}
