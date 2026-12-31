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


def test_targeted_manifest_keeps_alias_and_ambiguity_fallback(tmp_path):
    first = portraits.import_portrait(tmp_path, 'Example', Path('apps/web/icon-192.png'), creator='Test')
    second = portraits.import_portrait(tmp_path, 'Elsewhere', Path('apps/web/icon-512.png'))
    path = portraits.directory(tmp_path) / 'manifest.json'
    rows = json.loads(path.read_text())
    rows['EXAMPLE'] = dict(rows['example'], file=second)
    rows['Another Spelling'] = rows['elsewhere']
    path.write_text(json.dumps(rows))
    targeted = portraits.manifest(tmp_path, ['Example','ANOTHER SPELLING'])
    assert 'example' not in targeted  # Conflicting normalized names still fall back.
    assert portraits.get_art(targeted, ['ANOTHER SPELLING']) == {'ANOTHER SPELLING':second}
    assert portraits.get_art(targeted, ['Example']) == {}
    assert set(targeted) == {'another spelling'}


async def test_portrait_credits_match_between_paged_and_full_catalogue(server):
    from tests.test_server import sample
    from tests.wav_tags import write_wav_id3
    c = server
    await c.post('/api/setup',json=ADMIN)
    lib = c.app[LIB]
    for name in ('Example', 'Alias Artist', 'Missing Artist'):
        track = lib.roots[0] / name / 'song.wav'
        sample(track)
        write_wav_id3(track, {'TIT2':'Fixture','TPE1':name,'TALB':'Album'})
    assert lib.reconcile(False) == (3,0)
    photo = Path('apps/web/icon-192.png')
    filename = portraits.import_portrait(lib.data, 'Example', photo, creator='Fixture', license='https://creativecommons.org/licenses/by/4.0/')
    portraits.import_portrait(lib.data, 'Alias Artist', photo, creator='Fixture', license='https://creativecommons.org/licenses/by/4.0/')
    portraits.import_portrait(lib.data, 'Unused', Path('apps/web/icon-512.png'))
    full = await (await c.get('/api/tracks')).json()
    seen = []
    while True:
        query = '?limit=1' + (f"&before={seen[-1]['id']}" if seen else '')
        page = await (await c.get('/api/tracks'+query)).json()
        if not page:
            break
        seen.extend(page)
    assert seen == full
    by_name = {row['artist']:row for row in full}
    for name in ('Example','Alias Artist'):
        assert by_name[name]['artist_portraits'] == {name:filename}
        assert by_name[name]['artist_portrait_credits'][name]['creator'] == 'Fixture'
    assert 'artist_portraits' not in by_name['Missing Artist']
