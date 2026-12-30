"""Local-only portrait import, authenticated serving, exact credit matching."""

import json
from pathlib import Path

import pytest
from apps.server import portraits
from apps.server.main import LIB
from tests.test_server import ADMIN, server


def test_local_import_and_fallback(tmp_path):
    data = tmp_path / 'data'
    data.mkdir()
    photo = Path('apps/web/icon-192.png')  # Synthetic product icon, not artist art.
    assert portraits.manifest(data) == {}
    filename = portraits.import_portrait(data, '  Test  Artist ', photo, creator='Fixture', license='Private test')
    assert portraits.asset_bytes(data, filename) == photo.read_bytes()
    rows = portraits.manifest(data)
    assert portraits.get_art(rows, ['TEST ARTIST', 'Test Artist & Guest', 'Unmatched']) == {'TEST ARTIST': filename}
    assert rows['test artist']['creator'] == 'Fixture'
    assert portraits.portrait_file(data, '../icon.png') is None
    portraits.portrait_file(data, filename).unlink()
    assert portraits.manifest(data) == {}


def test_manifest_corruption_and_symlink(tmp_path):
    data = tmp_path / 'data'
    folder = portraits.directory(data)
    folder.mkdir(parents=True)
    filename = 'a' * 64 + '.png'
    (folder / filename).symlink_to(Path('apps/web/icon-192.png').resolve())
    assert portraits.portrait_file(data, filename) is None
    assert portraits.asset_bytes(data, filename) is None
    (folder / 'manifest.json').write_text(json.dumps({'False match': {'file': filename}}))
    assert portraits.manifest(data) == {}
    (folder / 'manifest.json').write_text('{corrupt')
    assert portraits.manifest(data) == {}
    with pytest.raises(ValueError):
        portraits.import_portrait(data, 'Artist', Path('apps/web/icon-192.png'))
    bad = tmp_path / 'image.svg'
    bad.write_text('<svg/>')
    with pytest.raises(ValueError):
        portraits.import_portrait(data, 'Artist', bad)


def test_forged_hash_or_hardlink_rejected(tmp_path):
    folder = portraits.directory(tmp_path)
    folder.mkdir()
    name = 'a' * 64 + '.png'
    (folder / name).write_bytes(Path('apps/web/icon-192.png').read_bytes())
    assert portraits.asset_bytes(tmp_path, name) is None
    source = tmp_path / 'fixture.png'
    source.write_bytes(Path('apps/web/icon-192.png').read_bytes())
    actual = portraits.import_portrait(tmp_path, 'Example', source)
    assert portraits.asset_bytes(tmp_path, actual) == source.read_bytes()
    (folder / actual).unlink()
    (folder / actual).hardlink_to(source)
    assert portraits.asset_bytes(tmp_path, actual) is None


async def test_auth_catalogue_and_artwork(server):
    c = server
    assert (await c.post('/api/setup', json=ADMIN)).status == 200
    tracks = await (await c.get('/api/tracks')).json()
    name = tracks[0]['artist_names'][0]
    assert 'artist_portraits' not in tracks[0]
    source = Path('apps/web/icon-192.png')
    filename = portraits.import_portrait(c.app[LIB].data, name, source, creator='Fixture photographer', license='https://creativecommons.org/licenses/by/4.0/', origin='https://example.org/photo', attribution={'title': 'Fixture', 'changes': 'Resized', 'private_field': '/secret/path'})
    tracks = await (await c.get('/api/tracks')).json()
    assert tracks[0]['artist_portraits'] == {name: filename}
    credit = tracks[0]['artist_portrait_credits'][name]
    assert credit['creator'] == 'Fixture photographer' and credit['source'] == 'https://example.org/photo'
    assert credit['license_url'] == 'https://creativecommons.org/licenses/by/4.0/' and credit['changes'] == 'Resized'
    assert 'private_field' not in credit and '/secret/path' not in str(credit)
    art = await c.get('/api/art/' + filename)
    assert art.status == 200 and art.content_type == 'image/png'
    assert await art.read() == source.read_bytes()
    asset = portraits.directory(c.app[LIB].data) / filename
    asset.write_bytes(b'not an image')
    assert (await c.get('/api/art/' + filename)).status == 404
    await c.post('/api/logout', json={})
    assert (await c.get('/api/art/' + filename)).status == 401


def test_credit_does_not_expose_unrecognized_fields_or_local_source_paths(tmp_path):
    portraits.import_portrait(tmp_path, 'Example', Path('apps/web/icon-192.png'), creator='Test', origin='/home/private/photo', attribution={'title': 'Local Photo', 'private_path': '/secret', 'changes': 'x' * 1025})
    credit = portraits.get_credits(portraits.manifest(tmp_path), ['Example'])
    assert credit == {'Example': {'title': 'Local Photo', 'creator': 'Test'}}
