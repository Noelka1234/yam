import hashlib
import json
from pathlib import Path

import pytest
from apps.server import portraits
from scripts.install_artist_portrait_pack import install, verify, verify_bundle
from apps.server import portrait_pack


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


def test_large_pack_preflights_and_installs_1000_plus_50_credited_portraits(tmp_path, monkeypatch):
    import struct, zlib
    folder, proto = make_pack(tmp_path)
    def chunk(tag, payload):
        return struct.pack('!I', len(payload)) + tag + payload + struct.pack('!I', zlib.crc32(tag + payload))
    def image(n):
        raw = bytes([0, (n >> 8) & 255, n & 255, 0])
        return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('!2I5B', 1, 1, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')
    entries = []
    for i in range(1, 1001):
        filename = f'fixture-{i}.png'
        blob = image(i)
        (folder / filename).write_bytes(blob)
        entries.append(dict(proto, artist=f'Artist {i}', wikidata=f'Q{i}', musicbrainz=f'{i:08x}-bbbb-cccc-dddd-eeeeeeeeeeee',
                            file=filename, sha256=hashlib.sha256(blob).hexdigest(), review_note='Synthetic fixture. ' * 35))
    (folder / 'manifest.json').write_text(json.dumps({'version': 1, 'entries': entries}, indent=2))
    assert (folder / 'manifest.json').stat().st_size > 1024 * 1024
    regional = tmp_path / 'regional-50'
    regional.mkdir()
    extra = []
    for i in range(1001,1051):
        filename=f'fixture-{i}.png'; blob=image(i); (regional/filename).write_bytes(blob)
        extra.append(dict(proto,artist=f'Regional Artist {i}',wikidata=f'Q{i}',musicbrainz=f'{i:08x}-bbbb-cccc-dddd-eeeeeeeeeeee',file=filename,sha256=hashlib.sha256(blob).hexdigest(),review_note='Synthetic fixture. '*35))
    (regional/'manifest.json').write_text(json.dumps({'version':1,'entries':extra},indent=2))
    assert len(verify_bundle(folder,regional)) == 1050
    data = tmp_path / 'data'
    installed, skipped = install(folder, data, regional)
    assert len(installed) == 1050 and not skipped
    rows = portraits.manifest(data)
    assert len(rows) == 1050
    assert all(portraits.asset_bytes(data, row['file']) for row in rows.values())
    assert install(folder, data, regional) == ([], installed)
    overflow=image(1051); (regional/'fixture-1051.png').write_bytes(overflow)
    extra.append(dict(proto,artist='Regional Artist 1051',wikidata='Q1051',musicbrainz=f'{1051:08x}-bbbb-cccc-dddd-eeeeeeeeeeee',file='fixture-1051.png',sha256=hashlib.sha256(overflow).hexdigest()))
    (regional/'manifest.json').write_text(json.dumps({'version':1,'entries':extra}))
    with pytest.raises(ValueError): verify_bundle(folder,regional)
    # A two-name catalogue page must not stat all one thousand images.
    checks = []
    original = portraits.portrait_file
    def counted(data, filename):
        checks.append(filename)
        return original(data, filename)
    monkeypatch.setattr(portraits, 'portrait_file', counted)
    targeted = portraits.manifest(data, ['ARTIST 2', 'Artist 999', 'Unmatched'])
    assert set(targeted) == {'artist 2','artist 999'}
    assert len(checks) == 2
    assert portraits.get_art(targeted, ['ARTIST 2','Unmatched']) == {'ARTIST 2': rows['artist 2']['file']}
    assert portraits.get_credits(targeted, ['Artist 999'])['Artist 999']['creator'] == 'Test'
    assert portraits.manifest(data, []) == {}
    assert len(checks) == 2


def test_preserve_missing_override_and_fail_preflight_before_writes(tmp_path, monkeypatch):
    folder, row = make_pack(tmp_path)
    data = tmp_path / 'data'
    portraits.import_portrait(data, 'Example Artist', Path('apps/web/icon-512.png'))
    old = portraits.directory(data) / 'manifest.json'
    before = old.read_bytes()
    photo = portraits.manifest(data)['example artist']['file']
    (portraits.directory(data) / photo).unlink()
    assert install(folder, data) == ([], ['Example Artist'])
    assert old.read_bytes() == before
    new_data = tmp_path / 'new_data'
    # Manifest would fit input budget but not expanded installed metadata.
    monkeypatch.setattr(portraits, 'MAX_MANIFEST', (folder / 'manifest.json').stat().st_size + 30)
    with pytest.raises(ValueError):
        install(folder, new_data)
    assert not new_data.exists()


def test_verified_aliases_share_image_and_preserve_admin_overrides(tmp_path):
    folder, row = make_pack(tmp_path)
    row['aliases'] = ['Other Spelling', 'Older Name']
    row['alias_source'] = f"https://musicbrainz.org/artist/{row['musicbrainz']}/aliases"
    (folder / 'manifest.json').write_text(json.dumps({'version':1,'entries':[row]}))
    data = tmp_path / 'data'
    custom = portraits.import_portrait(data, 'Other Spelling', Path('apps/web/icon-512.png'))
    assert install(folder,data) == (['Example Artist','Older Name'],['Other Spelling'])
    current = portraits.manifest(data)
    assert current['other spelling']['file'] == custom
    assert current['example artist']['file'] == current['older name']['file']
    assert len(verify(folder)) == 1
    row['aliases'] = ['EXAMPLE ARTIST']
    (folder / 'manifest.json').write_text(json.dumps({'version':1,'entries':[row]}))
    with pytest.raises(ValueError): install(folder,tmp_path/'invalid')
    row['aliases'] = ['Older Name']; row['alias_source'] = f"https://musicbrainz.org/artist/{row['musicbrainz']}"
    (folder / 'manifest.json').write_text(json.dumps({'version':1,'entries':[row]}))
    assert len(verify(folder)) == 1
    row['alias_source'] = 'https://musicbrainz.org/artist/unrelated/aliases'
    (folder / 'manifest.json').write_text(json.dumps({'version':1,'entries':[row]}))
    with pytest.raises(ValueError): verify(folder)


def test_regional_supplement_is_verified_and_published_with_core(tmp_path):
    core, first = make_pack(tmp_path)
    regional = tmp_path / 'regional'
    regional.mkdir()
    blob = Path('apps/web/icon-512.png').read_bytes()  # Synthetic fixture.
    (regional / 'example.png').write_bytes(blob)
    second = dict(first, artist='Regional Artist', wikidata='Q23456',
                  musicbrainz='bbbbbbbb-cccc-dddd-eeee-ffffffffffff',
                  sha256=hashlib.sha256(blob).hexdigest())
    manifest_path = regional / 'manifest.json'
    def manifest(row):
        manifest_path.write_text(json.dumps({'version':1, 'entries':[row]}))
    manifest(second)
    assert len(verify_bundle(core, regional)) == 2
    data = tmp_path / 'data'
    assert install(core, data, regional) == (['Example Artist','Regional Artist'], [])
    current = portraits.manifest(data)
    assert current['example artist']['file'] != current['regional artist']['file']
    assert install(core, data, regional) == ([], ['Example Artist','Regional Artist'])
    # An overlapping QID, canonical name or alias must fail the full preflight
    # (not silently count the same artist twice in two regional groups).
    for bad in (dict(second, wikidata=first['wikidata']),
                dict(second, artist='EXAMPLE ARTIST'),
                dict(second, aliases=['Example Artist'], alias_source=f"https://musicbrainz.org/artist/{second['musicbrainz']}/aliases"),
                dict(second, sha256='0'*64)):
        manifest(bad)
        with pytest.raises(ValueError):
            install(core, tmp_path/'invalid', regional)
        assert not (tmp_path/'invalid').exists()

def test_docker_visible_module_matches_existing_host_wrapper(tmp_path):
    folder, _ = make_pack(tmp_path)
    assert portrait_pack.verify(folder) == verify(folder)
    assert portrait_pack.install(folder, tmp_path/'data') == (['Example Artist'], [])


@pytest.mark.parametrize('kind', ['image_symlink','image_hardlink','manifest_symlink','manifest_hardlink','image_fifo'])
def test_local_pack_rejects_source_links_and_nonregular_files(tmp_path, kind):
    import os
    folder, _ = make_pack(tmp_path)
    path = folder / ('manifest.json' if kind.startswith('manifest') else 'example.png')
    target = tmp_path / 'outside'
    target.write_bytes(path.read_bytes())
    path.unlink()
    if kind.endswith('symlink'):
        path.symlink_to(target)
    elif kind.endswith('hardlink'):
        path.hardlink_to(target)
    elif kind.endswith('fifo'):
        os.mkfifo(path)
    with pytest.raises(ValueError):
        install(folder, tmp_path/'invalid')
    assert not (tmp_path/'invalid').exists()
    assert target.is_file()
