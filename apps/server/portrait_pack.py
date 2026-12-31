"""Verify a curated local portrait pack, then optionally install exact-name rows.

This never uses the network. Eligibility/identity/rights require a human review;
validation only enforces provenance schema, file integrity and non-ambiguity.
"""

import argparse
import hashlib
import json
import os
import re
import stat
from urllib.parse import urlparse
from pathlib import Path

from apps.server import portraits
from apps.server.albums import key

LICENSES = {
    # Exact generic Creative Commons licenses. Legalcode section 3 grants
    # worldwide rights to reuse and adapt; preserve source version and credits.
    'CC-BY-1.0': 'https://creativecommons.org/licenses/by/1.0/',
    'CC-BY-SA-1.0': 'https://creativecommons.org/licenses/by-sa/1.0/',
    'CC-BY-2.5': 'https://creativecommons.org/licenses/by/2.5/',
    'CC-BY-SA-2.5': 'https://creativecommons.org/licenses/by-sa/2.5/',
    'CC-BY-2.0': 'https://creativecommons.org/licenses/by/2.0/',
    # Korea 2.0 legalcode section 3: worldwide, royalty-free use and adaptations.
    'CC-BY-2.0-KR': 'https://creativecommons.org/licenses/by/2.0/kr/',
    'CC-BY-SA-2.0': 'https://creativecommons.org/licenses/by-sa/2.0/',
    'CC-BY-3.0': 'https://creativecommons.org/licenses/by/3.0/',
    # Italy 3.0 legalcode art. 3 explicitly grants worldwide reproduction,
    # adaptation and redistribution; preserve original port and notices.
    'CC-BY-3.0-IT': 'https://creativecommons.org/licenses/by/3.0/it/',
    # Dutch 3.0 legalcode section 3 grants a worldwide license; retain this exact port.
    'CC-BY-SA-3.0-NL': 'https://creativecommons.org/licenses/by-sa/3.0/nl/',
    # Germany 3.0 legalcode section 3 grants spatially unlimited rights
    # to reproduce, adapt and redistribute; retain exact port and notices.
    'CC-BY-SA-3.0-DE': 'https://creativecommons.org/licenses/by-sa/3.0/de/',
    # Austria 3.0 legalcode section 3 grants spatially unlimited rights
    # to reproduce, adapt and redistribute; retain exact port and notices.
    'CC-BY-SA-3.0-AT': 'https://creativecommons.org/licenses/by-sa/3.0/at/',
    'CC-BY-SA-3.0': 'https://creativecommons.org/licenses/by-sa/3.0/',
    'CC-BY-4.0': 'https://creativecommons.org/licenses/by/4.0/',
    'CC-BY-SA-4.0': 'https://creativecommons.org/licenses/by-sa/4.0/',
    'CC0-1.0': 'https://creativecommons.org/publicdomain/zero/1.0/',
    # Status (not a license), accepted only with individual provenance/basis.
    'PUBLIC-DOMAIN': 'https://commons.wikimedia.org/wiki/Help:Public_domain',
}
MAX_PACK_ENTRIES = 1000
MAX_PACK_BYTES = 64 * 1024 * 1024
MAX_FIELD_LENGTH = 1024

REQUIRED = ('artist', 'wikidata', 'musicbrainz', 'file', 'sha256', 'title', 'creator',
            'source', 'thumbnail_source', 'license', 'license_url', 'changes', 'reviewed', 'review_note')



def bounded_pack_file(path, limit):
    """Read only a bounded regular unlinked pack file without following links."""
    path = Path(path)
    try:
        if path.parent.is_symlink() or path.is_symlink():
            raise ValueError('Unsafe pack file')
        flags = os.O_RDONLY | getattr(os, 'O_NOFOLLOW', 0) | getattr(os, 'O_NONBLOCK', 0)
        if os.open in os.supports_dir_fd and hasattr(os, 'O_DIRECTORY'):
            parent = os.open(path.parent, flags | os.O_DIRECTORY)
            try:
                fd = os.open(path.name, flags, dir_fd=parent)
            finally:
                os.close(parent)
        else:
            fd = os.open(path, flags)
        with os.fdopen(fd, 'rb') as file:
            info = os.fstat(file.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or not 0 < info.st_size <= limit:
                raise ValueError('Unsafe pack file or size')
            content = file.read(limit + 1)
        if not 0 < len(content) <= limit:
            raise ValueError('Unsafe pack file or size')
        return content
    except OSError as error:
        raise ValueError('Unsafe or missing pack file') from error


def verify(folder):
    folder = Path(folder)
    manifest_path = folder / 'manifest.json'
    manifest = json.loads(bounded_pack_file(manifest_path, portraits.MAX_MANIFEST).decode('utf-8'))
    if not isinstance(manifest, dict) or manifest.get('version') != 1 or not isinstance(manifest.get('entries'), list):
        raise ValueError('Unsupported portrait pack revision')
    if not 1 <= len(manifest['entries']) <= MAX_PACK_ENTRIES:
        raise ValueError(f'Pack must contain 1–{MAX_PACK_ENTRIES} entries')
    total_bytes = 0
    seen_names, seen_qids, seen_mbids, seen_files, seen_digests = set(), set(), set(), set(), set()
    result = []
    for row in manifest['entries']:
        if not isinstance(row, dict) or any(not isinstance(row.get(field), str) or not row[field].strip() or len(row[field]) > MAX_FIELD_LENGTH for field in REQUIRED):
            raise ValueError('Every entry requires complete identity and attribution metadata')
        name, qid, mbid, filename, digest = (row[field] for field in ('artist', 'wikidata', 'musicbrainz', 'file', 'sha256'))
        if len(name) > 200 or not key(name) or not re.fullmatch(r'Q[1-9][0-9]*', qid) or not re.fullmatch(r'[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}', mbid):
            raise ValueError('Invalid artist identity')
        if not re.fullmatch(r'[a-z0-9-]+\.(?:png|webp|jpg)', filename) or not re.fullmatch(r'[a-f0-9]{64}', digest):
            raise ValueError('Unsafe portrait filename or hash')
        source = urlparse(row['source'])
        thumb = urlparse(row['thumbnail_source'])
        if source.scheme != 'https' or source.netloc != 'commons.wikimedia.org' or not source.path.startswith('/wiki/File:') or thumb.scheme != 'https' or thumb.netloc not in ('thumb.wikimedia.org', 'upload.wikimedia.org'):
            raise ValueError('Pack source must be a reviewed Commons file')
        if LICENSES.get(row['license']) != row['license_url']:
            raise ValueError('Unapproved license or mismatched license URL')
        if row['license'] == 'PUBLIC-DOMAIN' and (not isinstance(row.get('public_domain_basis'), str) or not row['public_domain_basis'].strip() or len(row['public_domain_basis']) > MAX_FIELD_LENGTH):
            raise ValueError('Public domain status requires a reviewed jurisdiction and rights basis')
        if not re.fullmatch(r'\d{4}-\d{2}-\d{2}', row['reviewed']):
            raise ValueError('Missing review date')
        aliases = row.get('aliases', [])
        if (not isinstance(aliases, list) or len(aliases) > 4
                or any(not isinstance(alias, str) or not key(alias) or len(alias) > 200 for alias in aliases)):
            raise ValueError('Invalid reviewed artist aliases')
        if aliases and row.get('alias_source') not in (f'https://musicbrainz.org/artist/{mbid}/aliases', f'https://musicbrainz.org/artist/{mbid}'):
            raise ValueError('Artist aliases must cite the exact MusicBrainz artist identity')
        for seen, value in ([(seen_names, key(alias)) for alias in [name, *aliases]] +
                            [(seen_qids, qid), (seen_mbids, mbid), (seen_files, filename), (seen_digests, digest)]):
            if value in seen:
                raise ValueError('Duplicate or ambiguous portrait mapping')
            seen.add(value)
        path = folder / filename
        blob = bounded_pack_file(path, portraits.MAX_IMAGE)
        if len(blob) > portraits.MAX_IMAGE or hashlib.sha256(blob).hexdigest() != digest or '.' + portraits.image_extension(blob) != path.suffix:
            raise ValueError('Image type or content hash mismatch')
        total_bytes += len(blob)
        if total_bytes > MAX_PACK_BYTES:
            raise ValueError('Total portrait pack size exceeds 64 MiB')
        result.append((row, path))
    return result


def verify_bundle(folder, supplement=None):
    """Preflight one core and, optionally, one regional pack with no overlap."""
    entries = verify(folder)
    if supplement is None:
        return entries
    extra = verify(supplement)
    if len(extra) > 50:
        raise ValueError('Regional supplement must contain at most 50 portraits')
    seen = set()
    for row, _ in entries + extra:
        tokens = ([('name', key(name)) for name in [row['artist'], *row.get('aliases', [])]]
                  + [(field, row[field]) for field in ('wikidata', 'musicbrainz', 'sha256')])
        for token in tokens:
            if token in seen:
                raise ValueError('Core and regional packs contain overlapping artist identities')
            seen.add(token)
    return entries + extra


def install(folder, data, supplement=None):
    entries = verify_bundle(folder, supplement)  # Validate both packs before making changes.
    folder = portraits.directory(data)
    manifest_path = folder / 'manifest.json'
    if folder.is_symlink():
        raise ValueError('Unsafe portrait directory')
    if manifest_path.exists() or manifest_path.is_symlink():
        if manifest_path.is_symlink() or not manifest_path.is_file() or manifest_path.stat().st_size > portraits.MAX_MANIFEST:
            raise ValueError('Invalid portrait manifest; repair it before importing')
        existing = json.loads(bounded_pack_file(manifest_path, portraits.MAX_MANIFEST).decode('utf-8'))
        if not isinstance(existing, dict):
            raise ValueError('Invalid portrait manifest; repair it before importing')
    else:
        existing = {}
    # Preflight the complete pack and preserve every existing name, including
    # administrator overrides whose image might currently be missing.
    existing_names = {key(name) for name in existing}
    installed, skipped, pending = [], [], []
    for row, path in entries:
        artists = [row['artist'], *row.get('aliases', [])]
        missing = [artist for artist in artists if key(artist) not in existing_names]
        skipped.extend(artist for artist in artists if key(artist) in existing_names)
        if not missing:
            continue
        blob = bounded_pack_file(path, portraits.MAX_IMAGE)
        if len(blob) > portraits.MAX_IMAGE or hashlib.sha256(blob).hexdigest() != row['sha256']:
            raise ValueError('Pack changed during validation')
        filename = row['sha256'] + '.' + portraits.image_extension(blob)
        # Exact, individually reviewed aliases share one immutable image;
        # existing administrator mappings are always left intact.
        for artist in missing:
            existing[key(artist)] = {'file': filename, 'artist': artist,
                'creator': row['creator'], 'license': row['license_url'], 'source': row['source'],
                'attribution': {field: row[field] for field in REQUIRED if field not in ('file', 'sha256')}}
            installed.append(artist)
        pending.append((filename, blob))
    manifest_bytes = json.dumps(existing, ensure_ascii=False, indent=2).encode()
    if len(manifest_bytes) > portraits.MAX_MANIFEST:
        raise ValueError('Portrait manifest would exceed its size limit')
    if pending:
        folder.mkdir(parents=True, exist_ok=True)
        if folder.is_symlink():
            raise ValueError('Unsafe portrait directory')
        # Publish exactly one manifest after all assets are in place, rather
        # than partially installing rows if validation or an earlier write fails.
        for filename, blob in pending:
            target = folder / filename
            if portraits.asset_bytes(data, filename) != blob:
                portraits.atomic_write(target, blob)
        portraits.atomic_write(manifest_path, manifest_bytes)
    return installed, skipped


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path)
    parser.add_argument('--supplement', type=Path, help='Optional separate regional pack (up to 50 additional unique portraits)')
    parser.add_argument('--install', action='store_true', help='Import into local DATA_DIR; preserve existing portraits')
    args = parser.parse_args()
    entries = verify_bundle(args.folder, args.supplement)
    print(f'Verified {len(entries)} locally stored portrait files; rights/identity reviewed per manifest.')
    if args.install:
        imported, skipped = install(args.folder, Path(os.getenv('DATA_DIR','data')), args.supplement)
        print('Imported:', ', '.join(imported) or 'none')
        print('Preserved existing:', ', '.join(skipped) or 'none')


if __name__ == '__main__':
    main()
