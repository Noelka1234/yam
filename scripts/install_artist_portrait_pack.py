"""Verify a curated local portrait pack, then optionally install exact-name rows.

This never uses the network. Eligibility/identity/rights require a human review;
validation only enforces provenance schema, file integrity and non-ambiguity.
"""

import argparse
import hashlib
import json
import os
import re
from pathlib import Path

from apps.server import portraits
from apps.server.albums import key

LICENSES = {
    'CC-BY-2.0': 'https://creativecommons.org/licenses/by/2.0/',
    'CC-BY-SA-2.0': 'https://creativecommons.org/licenses/by-sa/2.0/',
    'CC-BY-3.0': 'https://creativecommons.org/licenses/by/3.0/',
    'CC-BY-SA-3.0': 'https://creativecommons.org/licenses/by-sa/3.0/',
    'CC-BY-4.0': 'https://creativecommons.org/licenses/by/4.0/',
    'CC-BY-SA-4.0': 'https://creativecommons.org/licenses/by-sa/4.0/',
    'CC0-1.0': 'https://creativecommons.org/publicdomain/zero/1.0/',
}
REQUIRED = ('artist', 'wikidata', 'musicbrainz', 'file', 'sha256', 'title', 'creator',
            'source', 'thumbnail_source', 'license', 'license_url', 'changes', 'reviewed', 'review_note')


def verify(folder):
    folder = Path(folder)
    manifest_path = folder / 'manifest.json'
    if folder.is_symlink() or manifest_path.is_symlink() or manifest_path.stat().st_size > portraits.MAX_MANIFEST:
        raise ValueError('Unsafe pack manifest')
    manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
    if manifest.get('version') != 1 or not isinstance(manifest.get('entries'), list):
        raise ValueError('Unsupported portrait pack revision')
    seen_names, seen_qids, seen_mbids, seen_files, seen_digests = set(), set(), set(), set(), set()
    result = []
    for row in manifest['entries']:
        if not isinstance(row, dict) or any(not isinstance(row.get(field), str) or not row[field].strip() for field in REQUIRED):
            raise ValueError('Every entry requires complete identity and attribution metadata')
        name, qid, mbid, filename, digest = (row[field] for field in ('artist', 'wikidata', 'musicbrainz', 'file', 'sha256'))
        if len(name) > 200 or not key(name) or not re.fullmatch(r'Q[1-9][0-9]*', qid) or not re.fullmatch(r'[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}', mbid):
            raise ValueError('Invalid artist identity')
        if not re.fullmatch(r'[a-z0-9-]+\.(?:png|webp|jpg)', filename) or not re.fullmatch(r'[a-f0-9]{64}', digest):
            raise ValueError('Unsafe portrait filename or hash')
        if not row['source'].startswith('https://commons.wikimedia.org/wiki/File:') or not row['thumbnail_source'].startswith(('https://thumb.wikimedia.org/', 'https://upload.wikimedia.org/')):
            raise ValueError('Pack source must be a reviewed Commons file')
        if LICENSES.get(row['license']) != row['license_url']:
            raise ValueError('Unapproved license or mismatched license URL')
        if not re.fullmatch(r'\d{4}-\d{2}-\d{2}', row['reviewed']):
            raise ValueError('Missing review date')
        for seen, value in ((seen_names, key(name)), (seen_qids, qid), (seen_mbids, mbid), (seen_files, filename), (seen_digests, digest)):
            if value in seen:
                raise ValueError('Duplicate or ambiguous portrait mapping')
            seen.add(value)
        path = folder / filename
        if path.is_symlink() or not path.is_file() or path.stat().st_size > portraits.MAX_IMAGE:
            raise ValueError('Image missing or invalid size')
        with path.open('rb') as image:
            blob = image.read(portraits.MAX_IMAGE + 1)
        if len(blob) > portraits.MAX_IMAGE or hashlib.sha256(blob).hexdigest() != digest or '.' + portraits.image_extension(blob) != path.suffix:
            raise ValueError('Image type or content hash mismatch')
        result.append((row, path))
    return result


def install(folder, data):
    entries = verify(folder)  # Validate all rows before making changes.
    existing = portraits.manifest(data)
    installed, skipped = [], []
    for row, path in entries:
        artist = row['artist']
        if key(artist) in existing:
            skipped.append(artist)
            continue
        portraits.import_portrait(data, artist, path, creator=row['creator'], license=row['license_url'], origin=row['source'], attribution={field: row[field] for field in REQUIRED if field not in ('file', 'sha256')})
        installed.append(artist)
    return installed, skipped


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path)
    parser.add_argument('--install', action='store_true', help='Import into local DATA_DIR; preserve existing portraits')
    args = parser.parse_args()
    entries = verify(args.folder)
    print(f'Verified {len(entries)} locally stored portrait files; rights/identity reviewed per manifest.')
    if args.install:
        imported, skipped = install(args.folder, Path(os.getenv('DATA_DIR','data')))
        print('Imported:', ', '.join(imported) or 'none')
        print('Preserved existing:', ', '.join(skipped) or 'none')


if __name__ == '__main__':
    main()
