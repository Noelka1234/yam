import hashlib
import json
from pathlib import Path

import pytest
from apps.server import portraits
from scripts.install_artist_portrait_pack import install, verify


def make_pack(tmp_path):
    folder = tmp_path / 'pack'
    folder.mkdir()
    photo = Path('apps/web/icon-192.png').read_bytes()  # Synthetic fixture only.
    (folder / 'example.png').write_bytes(photo)
    row = {'artist': 'Example Artist', 'wikidata': 'Q12345', 'musicbrainz': 'a'*8+'-'+ 'b'*4+'-'+ 'c'*4+'-'+ 'd'*4+'-'+ 'e'*12,
           'file': 'example.png', 'sha256': hashlib.sha256(photo).hexdigest(),
           'title': 'Synthetic fixture', 'creator': 'Test', 'source': 'https://commons.wikimedia.org/wiki/File:Example.png',
           'thumbnail_source': 'https://thumb.wikimedia.org/example.png', 'license': 'CC-BY-4.0',
           'license_url': 'https://creativecommons.org/licenses/by/4.0/', 'changes': 'None',
           'reviewed': '2026-12-30', 'review_note': 'Synthetic test manifest; no remote image.'}
    (folder / 'manifest.json').write_text(json.dumps({'version': 1, 'entries': [row]}))
    return folder, row


def test_pack_verify_and_import_preserves_override(tmp_path):
    folder, row = make_pack(tmp_path)
    data = tmp_path / 'data'
    assert len(verify(folder)) == 1
    assert install(folder, data) == (['Example Artist'], [])
    saved = portraits.manifest(data)['example artist']
    assert saved['attribution']['musicbrainz'] == row['musicbrainz']
    assert saved['attribution']['changes'] == row['changes']
    assert portraits.asset_bytes(data, saved['file']) == (folder / row['file']).read_bytes()
    override = Path('apps/web/icon-512.png')
    custom = portraits.import_portrait(data, 'Example Artist', override)
    assert install(folder, data) == ([], ['Example Artist'])
    assert portraits.manifest(data)['example artist']['file'] == custom


@pytest.mark.parametrize('bad', ['sha256', 'license', 'identity', 'path', 'duplicate'])
def test_pack_rejects_bad_rows_without_writes(tmp_path, bad):
    folder, row = make_pack(tmp_path)
    if bad == 'sha256': row['sha256'] = 'a' * 64
    elif bad == 'license': row['license'] = 'all rights reserved'
    elif bad == 'identity': row['wikidata'] = 'unknown'
    elif bad == 'path': row['file'] = '../example.png'
    entries = [row] if bad != 'duplicate' else [row, dict(row)]
    (folder / 'manifest.json').write_text(json.dumps({'version': 1, 'entries': entries}))
    data = tmp_path / 'data'
    with pytest.raises(ValueError):
        install(folder, data)
    assert not data.exists()
