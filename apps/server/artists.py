"""Derive artist browsing identities without modifying the original credits."""

import re
import unicodedata
from collections import Counter, defaultdict

from .albums import key

FEATURE = re.compile(r"\s+(?:[([]\s*)?(?:feat(?:uring)?|ft)\.?\s+", re.I)
SLASH = re.compile(r"\s*/\s*")


def clean(value):
    return ' '.join(unicodedata.normalize('NFKC', str(value or '')).split())


def explicit_parts(value):
    # Semicolon tags conventionally list separate performers; featuring is
    # explicit. Ampersands, commas and 'x' may belong to a real band name.
    feature = FEATURE.split(value)
    if len(feature) > 1:
        feature[-1] = feature[-1].rstrip(')]').strip()
    return [part.strip() for v in feature for part in v.split(';') if part.strip()]


def artist_credits(pairs):
    """Return canonical artist-name lists for (track credit, explicit album artist).

    Slashes are ambiguous: split only when a standalone primary artist or
    matching explicit album artist corroborates the credit. An explicitly
    named complete album artist protects names such as AC/DC.
    """
    pairs = list(pairs)
    album_names = {key(tag) for _, tag in pairs if tag}
    solo = defaultdict(Counter)
    for value, _ in pairs:
        name = clean(value)
        if name and len(explicit_parts(name)) == 1 and '/' not in name:
            solo[key(name)][name] += 1
    names = defaultdict(Counter)
    memberships = {}
    for value, album in pairs:
        original = clean(value) or 'Unknown artist'
        result = []
        for part in explicit_parts(original):
            parts = [v for v in SLASH.split(part) if v]
            # Require evidence for slash-separated collaborators. Do not split
            # an artist name independently supplied as a full album artist.
            if (len(parts) > 1 and key(part) not in album_names
                    and (key(parts[0]) == key(album)
                         or len(parts[0]) > 2 and key(parts[0]) in solo)):
                result.extend(parts)
            else:
                result.append(part)
        if not result:
            result = [original]
        keys = []
        for name in result:
            k = key(name)
            if k and k not in keys:
                keys.append(k)
                names[k][name] += 1
        memberships[(value, album)] = keys
    # Prefer the capitalization from solo tracks over collaboration variants.
    def display(k):
        choices = solo.get(k) or names[k]
        return min(choices, key=lambda n: (-choices[n], n.isupper(), n.casefold(), n))
    return {pair: [display(k) for k in keys] for pair, keys in memberships.items()}
