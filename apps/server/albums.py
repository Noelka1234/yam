"""Conservative release identity from local tags, artwork and directory layout.

Track IDs and source files remain untouched. Only the derived catalogue uses
these groups; neither file paths nor raw release metadata leave the server.
"""

import hashlib
import json
import re
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path


DISC = re.compile(r"^(?:cd|disc|disk)[\s._-]*(\d{1,2})$", re.I)
FEATURE = re.compile(r"\s+(?:[([]\s*)?(?:feat(?:uring)?|ft)\.?\s+", re.I)
RELEASE = re.compile(r"^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$", re.I)


def key(value):
    value = unicodedata.normalize("NFKC", str(value or ""))
    return " ".join(value.split()).casefold()


def lead(value):
    # Featured performers aren't the release artist. Don't split ordinary
    # collaborations (ampersands, commas, slashes or artist names containing x).
    return FEATURE.split(str(value or ""), maxsplit=1)[0].strip()


def directory(path):
    parent = Path(path).parent
    match = DISC.fullmatch(parent.name)
    return (parent.parent, int(match[1])) if match else (parent, None)


def release_id(value):
    value = key(value)
    return value if RELEASE.fullmatch(value) else None


def album_identity(rows):
    """Return (track, album_id, display title, display artist) for available tracks."""
    records = []
    for raw in rows:
        t = dict(raw)
        folder, disc = directory(t['path'])
        t['folder'] = str(folder)
        t['album_name'] = key(t['album'])
        t['explicit'] = lead(t.get('album_artist_tag'))
        t['credit'] = t['explicit'] or lead(t['album_artist'] or t['artist']) or 'Unknown artist'
        if t.get('compilation'):
            t['credit'] = t['explicit'] or 'Various Artists'
        t['artist_key'] = key(t['credit'])
        t['release'] = release_id(t.get('release_id'))
        t['date_key'] = key(t.get('year'))[:4] if re.match(r'^\d{4}', key(t.get('year'))) else ''
        t['slot'] = (t.get('disc_number') or disc or 1, t.get('track_number') or 0)
        records.append(t)

    def confidence(items, folder_match=False, cover_match=False):
        explicit = {key(t['explicit']): t['explicit'] for t in items if t['explicit']}
        years = {t['date_key'] for t in items if t['date_key']}
        releases = {t['release'] for t in items if t['release']}
        if len(explicit) > 1 or len(years) > 1 or len(releases) > 1:
            return
        if explicit:
            name = next(iter(explicit.values()))
        elif all(t['artist_key'] == items[0]['artist_key'] for t in items):
            name = items[0]['credit']
        else:
            # A folder explicitly named for the release with non-conflicting
            # track positions provides stronger evidence than title alone.
            slots = [t['slot'] for t in items if t['slot'][1]]
            consistent_slots = len(slots) >= 2 and len(set(slots)) == len(slots)
            generic = re.search(r'^(?:the )?(?:greatest hits|best of|live|singles|collection|unknown album)$', items[0]['album_name'])
            if not (consistent_slots and (folder_match or cover_match and not generic)) and not any(t.get('compilation') for t in items):
                return
            parents = {key(Path(t['folder']).parent.name) for t in items}
            credits = Counter(t['artist_key'] for t in items)
            most = min(credits, key=lambda x: (-credits[x], x))
            if len(parents) == 1 and (parent := next(iter(parents))) in credits:
                most = parent
            elif credits[most] * 2 <= len(items):
                most = ''
            name = next((t['credit'] for t in items if t['artist_key'] == most), 'Various Artists')
        for t in items:
            if not t['explicit']:
                t['credit'], t['artist_key'] = name, key(name)

    folders, art = defaultdict(list), defaultdict(list)
    for t in records:
        # Generic missing-album labels are not evidence of a shared release.
        if t['album_name'] in ('', 'unknown album'):
            continue
        folders[(t['root'], t['folder'], t['album_name'])].append(t)
        if t.get('art'):
            art[(t['album_name'], t['art'])].append(t)
    for items in folders.values():
        if len(items) > 1:
            match = key(Path(items[0]['folder']).name) == items[0]['album_name']
            if match or len({t.get('art') for t in items}) == 1 and items[0].get('art'):
                confidence(items, folder_match=match)
    for items in art.values():
        if len(items) > 1:
            confidence(items, cover_match=True)

    grouped, known = defaultdict(list), defaultdict(set)
    for t in records:
        if t['release']:
            group = ('release', t['release'])
            grouped[group].append(t)
            known[(t['album_name'], t['artist_key'])].add(group)

    unnamed = defaultdict(list)
    for t in records:
        if t['release']:
            continue
        album = (t['album_name'], t['artist_key'])
        if t['album_name'] in ('', 'unknown album'):
            grouped[('unknown', t['root'], t['folder'], t['artist_key'])].append(t)
            continue
        candidates = [g for g in sorted(known[album]) if not t['date_key'] or not any(x['date_key'] and x['date_key'] != t['date_key'] for x in grouped[g])]
        if len(candidates) > 1:
            candidates = [g for g in candidates if any(x['folder'] == t['folder'] or t.get('art') and x.get('art') == t['art'] for x in grouped[g])]
        if len(candidates) == 1:
            grouped[candidates[0]].append(t)
        else:
            unnamed[album].append(t)

    for album, items in unnamed.items():
        dated = defaultdict(list)
        for t in items:
            if t['date_key']:
                dated[t['date_key']].append(t)
        for t in items:
            if not t['date_key']:
                candidates = [year for year, tracks in dated.items() if year and any(x['folder'] == t['folder'] or t.get('art') and x.get('art') == t['art'] for x in tracks)]
                if not candidates and len([y for y in dated if y]) == 1:
                    candidates = [y for y in dated if y]
                dated[candidates[0] if len(candidates) == 1 else ''].append(t)
        for year, tracks in dated.items():
            slots = defaultdict(set)
            for t in tracks:
                if t['slot'][1]:
                    slots[t['slot']].add(key(t['title']))
            # Conflicting titles at the same disc/track position in separately
            # stored editions are a reason to keep their folders separate.
            split = any(len(names) > 1 for names in slots.values()) and len({t['folder'] for t in tracks}) > 1
            for t in tracks:
                group = ('tags', *album, year, t['folder'] if split else '')
                grouped[group].append(t)

    def most_common(values):
        counts = Counter(values)
        return min(counts, key=lambda x: (-counts[x], key(x), x))

    result = []
    for group, items in grouped.items():
        identity = hashlib.sha256(json.dumps(group, ensure_ascii=False).encode()).hexdigest()
        title = most_common(t['album'] for t in items)
        artist = most_common([t['explicit'] for t in items if t['explicit']] or [t['credit'] for t in items])
        result.extend((t['id'], identity, title, artist) for t in items)
    return result


def rebuild(db):
    rows = db.execute('''SELECT id,root,path,title,album,artist,album_artist,album_artist_tag,
                         release_id,compilation,year,art,disc_number,track_number
                         FROM available_tracks ORDER BY id''').fetchall()
    groups = album_identity(rows)
    with db:
        db.execute('DELETE FROM album_members')
        db.executemany('INSERT INTO album_members(track,album_id,album_title,album_artist) VALUES(?,?,?,?)', groups)
