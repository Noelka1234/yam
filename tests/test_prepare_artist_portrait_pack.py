"""Synthetic offline testing only: no external image or account access."""
import io
import json
from pathlib import Path

import pytest
from scripts.prepare_artist_portrait_pack import (
    archive, build, candidate_metadata, regional_chart_coverage, credit_markdown_text, digest, license_matches, rank_rows, resolve, sha, source_title, wider_thumbnail_if_needed, write_json,
)
from scripts.install_artist_portrait_pack import verify


def fixture(license='CC BY-SA 4.0', license_url='https://creativecommons.org/licenses/by-sa/4.0/', restrictions=''):
    rank = {'rank': 1, 'wikidata': 'Q123', 'sitelinks': 100, 'artist': 'Example Artist',
            'musicbrainz': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee', 'commons_title': 'File:Example.jpg'}
    page = {'title': 'File:Example.jpg', 'pageid': 42, 'ns': 6, 'imagerepository': 'local', 'imageinfo': [{
        'mime': 'image/jpeg', 'sha1': 'c' * 40, 'timestamp': '2025-01-01T00:00:00Z', 'thumbwidth': 500, 'thumbheight': 400,
        'thumburl': 'https://thumb.wikimedia.org/example.jpg?utm_source=commons',
        'descriptionurl': 'https://commons.wikimedia.org/wiki/File:Example.jpg',
        'extmetadata': {k: {'value': v} for k, v in {'Artist': '<a href="https://commons.wikimedia.org/wiki/User:Example">Example Photographer</a>',
            'LicenseShortName': license, 'LicenseUrl': license_url, 'Restrictions': restrictions,
            'ImageDescription': '<p>Synthetic test photo</p>'}.items()}}]}
    return rank, page


@pytest.mark.parametrize('bad', ['name', 'license_url', 'license', 'restrictions', 'host', 'mime', 'creator', 'copyright_dispute', 'license_review', 'size'])
def test_candidate_rejects_bad_attribution_and_source(bad):
    row, page = fixture()
    info = page['imageinfo'][0]
    metadata = info['extmetadata']
    if bad == 'name': page['title'] = 'File:Wrong.jpg'
    elif bad == 'license_url': metadata['LicenseUrl']['value'] = 'https://creativecommons.org/licenses/by/4.0/'
    elif bad == 'license': metadata['LicenseShortName']['value'] = 'CC BY-NC 4.0'
    elif bad == 'restrictions': metadata['Restrictions']['value'] = 'commercial reuse restricted'
    elif bad == 'host': info['thumburl'] = 'https://thumb.wikimedia.org.evil.example/photo.jpg'
    elif bad == 'mime': info['mime'] = 'image/svg+xml'
    elif bad == 'creator': metadata['Artist']['value'] = 'Unknown'
    elif bad == 'copyright_dispute': metadata['Categories'] = {'value': 'Copyright violation'}
    elif bad == 'license_review': metadata['Categories'] = {'value': 'ExampleUploader uploads needing license review'}
    elif bad == 'size': info['thumbwidth'] = 40
    with pytest.raises(ValueError): candidate_metadata(row, page)


def test_rank_is_strict_and_source_file_title_keeps_identity():
    item = {'artist': {'value': 'http://www.wikidata.org/entity/Q123'}, 'sitelinks': {'value': '42'}}
    assert rank_rows([item]) == [{'rank': 1, 'wikidata': 'Q123', 'sitelinks': 42}]
    with pytest.raises(ValueError): rank_rows([item, item])
    assert source_title('http://commons.wikimedia.org/wiki/Special:FilePath/Example%20Photo.jpg') == 'File:Example Photo.jpg'
    assert source_title('https://example.com/wiki/Special:FilePath/Example.jpg') is None


def test_only_hash_bound_review_builds_pack(tmp_path):
    Image = pytest.importorskip('PIL.Image')
    row, page = fixture(restrictions='personality rights')
    candidate = candidate_metadata(row, page)
    assert candidate['creator'] == 'Example Photographer'
    assert candidate['thumbnail_source'] == 'https://thumb.wikimedia.org/example.jpg'
    assert candidate['restrictions'] == 'personality rights'
    file = io.BytesIO(); exif=Image.Exif(); exif[315]='Example Photographer'; exif[33432]='Copyright Example Photographer'; exif[306]='2026:12:31 12:00:00'; Image.new('RGB', (500, 400), 'green').save(file, format='JPEG',exif=exif)
    folder = tmp_path / 'candidates'; folder.mkdir()
    blob = file.getvalue(); (folder / 'Q123.image').write_bytes(blob)
    candidate['image_sha256'] = sha(blob)
    d = digest(candidate)
    write_json(folder / 'Q123.json', {'status': 'needs_review', 'candidate': candidate, 'metadata_sha256': d})
    review = {'wikidata': 'Q123', 'metadata_sha256': d, 'image_sha256': sha(blob), 'crop': [50, 0, 400, 400],
              'review_note': 'Synthetic fixture only; no likeness or external media.', 'reviewed': '2026-12-31',
              'identity_confirmed': True, 'license_confirmed': True, 'noncopyright_rights_reviewed': True}
    approvals = tmp_path / 'approved.json'
    write_json(approvals, {'approved': [dict(review, image_sha256='0'*64)]})
    out = tmp_path / 'out'
    with pytest.raises(ValueError): build(tmp_path, approvals, out)
    assert not out.exists()
    write_json(approvals, {'approved': [dict(review, noncopyright_rights_reviewed=False)]})
    with pytest.raises(ValueError): build(tmp_path, approvals, out)
    assert not out.exists()
    write_json(approvals, {'approved': [dict(review, identity_confirmed='false')]})
    with pytest.raises(ValueError): build(tmp_path, approvals, out)
    assert not out.exists()
    write_json(approvals, {'approved': [dict(review, additional_credit='X'*513)]})
    with pytest.raises(ValueError): build(tmp_path, approvals, out)
    assert not out.exists()
    # Retain exact original-file links and required creator attribution, not
    # truncating a long but bounded credit.
    long_credit='Named Photographer; original https://commons.wikimedia.org/wiki/File:' + ('long_source_title_'*12) + '.jpg'
    assert 200 < len(long_credit) <= 512
    write_json(approvals, {'approved': [dict(review, additional_credit=long_credit)]})
    build(tmp_path, approvals, out)
    [(entry, photo)] = verify(out)
    assert entry['creator'] == 'Example Photographer; ' + long_credit and 'CC-BY-SA-4.0' in entry['changes']
    records = json.loads((out/'ACQUISITION-REVIEW.json').read_text())['entries']
    assert len(records)==1 and records[0]['metadata_sha256']==d and records[0]['approval']['image_sha256']==sha(blob) and records[0]['asset_sha256']==entry['sha256']
    with Image.open(photo) as img:
        assert img.size == (256, 256) and img.format == 'WEBP'
        assert dict(img.getexif()) == {315:'Example Photographer',33432:'Copyright Example Photographer'}
    assert 'Original embedded Artist/Copyright notice fields retained' in entry['changes']
    import zipfile
    bundle1, bundle2 = tmp_path/'first.zip', tmp_path/'second.zip'
    archive(out, bundle1)
    archive(out, bundle2)
    assert bundle1.read_bytes() == bundle2.read_bytes()
    with zipfile.ZipFile(bundle1) as bundle:
        assert bundle.testzip() is None
        assert set(bundle.namelist()) == {'README.md', 'core/manifest.json', 'core/CREDITS.md', 'core/ACQUISITION-REVIEW.json', 'core/q123.webp'}
    # An unreviewed download cannot hitch a ride in a distributable archive.
    (out/'extra.image').write_bytes(blob)
    with pytest.raises(ValueError):
        archive(out, tmp_path/'invalid.zip')
    (out/'extra.image').unlink()
    records[0]['asset_sha256'] = '0'*64
    write_json(out/'ACQUISITION-REVIEW.json', {'version':1, 'entries':records})
    with pytest.raises(ValueError):
        archive(out, tmp_path/'invalid.zip')
    group=dict(review,fit='group-crop',crop=[50,0,400,300]); write_json(approvals,{'approved':[group]}); group_out=tmp_path/'group'; build(tmp_path,approvals,group_out)
    [(group_entry,group_photo)]=verify(group_out)
    assert 'Cropped group rectangle 400×300 at (50, 0)' in group_entry['changes']
    with Image.open(group_photo) as im: assert im.size==(256,256) and im.getpixel((128,0))[0]<50
    write_json(approvals,{'approved':[dict(group,crop=[50,0,600,300])]})
    with pytest.raises(ValueError):build(tmp_path,approvals,tmp_path/'bad-group')
    contain = dict(review, fit='contain'); contain.pop('crop')
    write_json(approvals, {'approved': [contain]})
    out2 = tmp_path / 'letterbox'
    build(tmp_path, approvals, out2)
    [(entry2, photo2)] = verify(out2)
    assert 'Entire 500×400 source retained' in entry2['changes']
    with Image.open(photo2) as img: assert img.size == (256, 256) and img.format == 'WEBP'


def test_documented_restriction_keyword_array_and_deletion_warning():
    row, page = fixture(restrictions=['personality'])
    result = candidate_metadata(row, page)
    assert result['restrictions'] == 'personality'
    row, page = fixture(restrictions=['personality', 'trademarked'])
    with pytest.raises(ValueError): candidate_metadata(row, page)
    row, page = fixture()
    page['imageinfo'][0]['extmetadata']['DeletionReason'] = {'value': 'Copyright concern'}
    with pytest.raises(ValueError): candidate_metadata(row, page)


def test_license_deed_localization_normalizes_only_exact_license():
    assert license_matches('CC-BY-SA-3.0-NL','https://creativecommons.org/licenses/by-sa/3.0/nl/deed.en')
    assert license_matches('CC-BY-SA-3.0-DE','https://creativecommons.org/licenses/by-sa/3.0/de/deed.en')
    assert not license_matches('CC-BY-SA-3.0-DE','https://creativecommons.org/licenses/by-sa/3.0/nl/')
    assert not license_matches('CC-BY-SA-3.0-DE','https://creativecommons.org/licenses/by-sa/3.0/deed.en')
    assert license_matches('CC-BY-SA-3.0-AT','https://creativecommons.org/licenses/by-sa/3.0/at/deed.de')
    assert not license_matches('CC-BY-SA-3.0-AT','https://creativecommons.org/licenses/by-sa/3.0/de/')
    assert not license_matches('CC-BY-SA-3.0-AT','https://creativecommons.org/licenses/by-sa/3.0/deed.en')
    assert license_matches('CC-BY-3.0-IT','https://creativecommons.org/licenses/by/3.0/it/deed.it')
    assert not license_matches('CC-BY-3.0-IT','https://creativecommons.org/licenses/by/3.0/')
    assert not license_matches('CC-BY-3.0-IT','https://creativecommons.org/licenses/by-sa/3.0/it/')
    assert license_matches('CC-BY-2.0-KR','https://creativecommons.org/licenses/by/2.0/kr/deed.en')
    assert license_matches('CC-BY-2.0-KR','https://creativecommons.org/licenses/by/2.0/kr/legalcode')
    assert not license_matches('CC-BY-2.0-KR','https://creativecommons.org/licenses/by/2.0/')
    assert not license_matches('CC-BY-2.0-KR','https://creativecommons.org/licenses/by-nc/2.0/kr/')
    assert not license_matches('CC-BY-SA-3.0-NL','https://creativecommons.org/licenses/by-sa/3.0/deed.en')
    assert license_matches('CC0-1.0', 'http://creativecommons.org/publicdomain/zero/1.0/deed.en')
    assert license_matches('CC-BY-SA-4.0','https://creativecommons.org/licenses/by-sa/4.0/deed.hu')
    assert not license_matches('CC-BY-SA-4.0','https://creativecommons.org/licenses/by-sa/3.0/deed.hu')
    assert not license_matches('CC-BY-SA-4.0','https://creativecommons.org/licenses/by-sa/4.0/deed.en?foo=bar')
    assert not license_matches('CC-BY-SA-4.0','https://creativecommons.org.evil.example/licenses/by-sa/4.0/deed.en')


def test_public_domain_metadata_is_only_candidate_not_review(tmp_path):
    row, page = fixture(license='Public domain', license_url='')
    with pytest.raises(ValueError): candidate_metadata(row, page)
    page['imageinfo'][0]['extmetadata']['Copyrighted'] = {'value': 'False'}
    candidate = candidate_metadata(row, page)
    assert candidate['license'] == 'PUBLIC-DOMAIN'
    Image = pytest.importorskip('PIL.Image')
    file = io.BytesIO(); Image.new('RGB', (500, 400), 'green').save(file, format='JPEG')
    folder = tmp_path / 'candidates'; folder.mkdir()
    blob = file.getvalue(); (folder / 'Q123.image').write_bytes(blob)
    candidate['image_sha256'] = sha(blob); d = digest(candidate)
    write_json(folder / 'Q123.json', {'status':'needs_review','candidate':candidate,'metadata_sha256':d})
    review = {'wikidata':'Q123','metadata_sha256':d,'image_sha256':sha(blob),'crop':[0,0,400,400],
              'review_note':'Synthetic test only', 'reviewed':'2026-12-31','identity_confirmed':True,
              'license_confirmed':True,'noncopyright_rights_reviewed':True}
    approvals = tmp_path / 'approved.json'
    write_json(approvals, {'approved':[review]})
    with pytest.raises(ValueError): build(tmp_path, approvals, tmp_path/'out')
    synthetic_basis = 'Synthetic test fixture: no third-party source or rights.'
    write_json(approvals, {'approved':[dict(review, public_domain_basis=synthetic_basis)]})
    build(tmp_path, approvals, tmp_path/'out')
    [(entry, image)] = verify(tmp_path/'out')
    assert entry['public_domain_basis'] == synthetic_basis and synthetic_basis in entry['changes']


def test_explicit_alternate_keeps_wikidata_musicbrainz_identity():
    class MockClient:
        def sparql(self, query):
            return [dict(artist={'value':'http://www.wikidata.org/entity/Q123'}, artistLabel={'value':'Test Artist'},
                         mbid={'value':'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'},
                         file={'value':'http://commons.wikimedia.org/wiki/Special:FilePath/Original.jpg'})]
    [result] = resolve(MockClient(), [{'rank':1,'wikidata':'Q123','sitelinks':30}], {'Q123':'File:Reviewed Alternative.jpg'})
    row, error = result
    assert error is None and row['commons_title']=='File:Reviewed Alternative.jpg'
    assert row['artist']=='Test Artist' and row['musicbrainz']=='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'


def test_exact_linked_article_title_fallback_without_label():
    class MockClient:
        def sparql(self, query):
            assert 'schema:about ?artist' in query
            return [dict(artist={'value':'http://www.wikidata.org/entity/Q123'}, artistLabel={'value':'Q123'},
                         pageTitle={'value':'Test Artist'}, mbid={'value':'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'},
                         file={'value':'http://commons.wikimedia.org/wiki/Special:FilePath/Original.jpg'})]
    [(row, error)] = resolve(MockClient(), [{'rank':1,'wikidata':'Q123','sitelinks':30}])
    assert error is None and row['artist']=='Test Artist'

def test_explicit_stage_identity_must_be_an_exact_linked_name_and_mbid():
    class MockClient:
        def sparql(self, query):
            return [dict(artist={'value':'http://www.wikidata.org/entity/Q123'}, artistLabel={'value':'Test Artist'},
                         mbid={'value':mbid}, file={'value':'http://commons.wikimedia.org/wiki/Special:FilePath/Original.jpg'})
                    for mbid in ['aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee','11111111-bbbb-cccc-dddd-eeeeeeeeeeee']]
    rows = [{'rank':1,'wikidata':'Q123','sitelinks':30}]
    [(_,error)] = resolve(MockClient(), rows)
    assert error
    identity = {'artist':'Test Artist','musicbrainz':'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                'source':'https://musicbrainz.org/artist/aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'}
    [(row,error)] = resolve(MockClient(), rows, identity_map={'Q123':identity})
    assert error is None and row['musicbrainz']==identity['musicbrainz']
    assert len(row['linked_musicbrainz_ids']) == 2 and row['musicbrainz_identity_review']==identity
    [(_,error)] = resolve(MockClient(), rows, identity_map={'Q123':dict(identity, artist='Somebody else')})
    assert error
    [(_,error)] = resolve(MockClient(), rows, identity_map={'Q123':dict(identity, musicbrainz='22222222-bbbb-cccc-dddd-eeeeeeeeeeee')})
    assert error


def test_archival_16_bit_grayscale_photo_preserves_tonal_range():
    from PIL import Image
    from scripts.prepare_artist_portrait_pack import display_rgb
    original = Image.new('I;16',(3,1))
    original.putpixel((0,0),0)
    original.putpixel((1,0),32768)
    original.putpixel((2,0),65535)
    rgb=display_rgb(original)
    assert rgb.getpixel((0,0)) == (0,0,0)
    assert rgb.getpixel((1,0)) == (127,127,127) or rgb.getpixel((1,0)) == (128,128,128)
    assert rgb.getpixel((2,0)) == (255,255,255)


def test_exact_linked_hungarian_title_fallback_without_english_label():
    class MockClient:
        def sparql(self, query):
            assert 'https://hu.wikipedia.org/' in query
            return [dict(artist={'value':'http://www.wikidata.org/entity/Q123'}, artistLabel={'value':'Q123'},
                         huTitle={'value':'Zenei Előadó'}, mbid={'value':'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'},
                         file={'value':'http://commons.wikimedia.org/wiki/Special:FilePath/Original.jpg'})]
    [(row, error)] = resolve(MockClient(), [{'rank':None,'wikidata':'Q123','editorial_order':1}])
    assert error is None and row['artist']=='Zenei Előadó'


@pytest.mark.parametrize('version', ['1.0','2.5'])
@pytest.mark.parametrize('kind', ['by','by-sa'])
def test_exact_older_generic_reuse_license_retains_version(version, kind):
    url = f'https://creativecommons.org/licenses/{kind}/{version}/'
    license_name = f'CC-{kind.upper()}-{version}'
    assert license_matches(license_name, url)
    assert not license_matches(license_name, url + 'de/')
    assert not license_matches(license_name, f'https://creativecommons.org/licenses/{kind}-nc/{version}/')
    candidate = candidate_metadata(*fixture(license=f'CC {kind.upper()} {version}', license_url=url))
    assert candidate['license_url'] == url and candidate['license'] == license_name


def test_wide_group_thumbnail_can_be_bounded_but_not_invented():
    _, page=fixture(); info=page['imageinfo'][0]
    info.update(width=2000,height=744,thumbwidth=500,thumbheight=186)
    assert wider_thumbnail_if_needed(page)==861
    info.update(width=8000,height=1000,thumbwidth=500,thumbheight=62)
    assert wider_thumbnail_if_needed(page) is None
    info.update(width=600,height=180,thumbwidth=500,thumbheight=150)
    assert wider_thumbnail_if_needed(page) is None
    info.update(width=1000,height=800,thumbwidth=500,thumbheight=400)
    assert wider_thumbnail_if_needed(page) is None


def test_source_credit_markdown_is_literal():
    value='![untrusted](https://outside.example/image) <script>\n# title'
    escaped=credit_markdown_text(value)
    assert escaped.startswith(r'\!\[untrusted\]') and r'\<script\>' in escaped
    assert '\n' not in escaped and r'\# title' in escaped


def test_regional_chart_coverage_distinguishes_exact_and_editorial_identity():
    roster = {'artists': [{'artist': f'Artist {i}', 'wikidata': f'Q{i+1000}', 'musicbrainz': f'identity{i}'} for i in range(50)]}
    reviewed = [({'artist': 'Exact Name', 'wikidata': 'Q1000', 'musicbrainz': 'different'}, None),
                ({'artist': 'Exact MBID', 'wikidata': 'Q2000', 'musicbrainz': 'identity1'}, None),
                ({'artist': 'Artist 3', 'wikidata': 'Q3000', 'musicbrainz': 'not-chart'}, None)]
    result = regional_chart_coverage(reviewed, roster)
    assert result['original_chart_verified'] == ['Exact Name', 'Exact MBID']
    assert result['editorial_additional_verified'] == ['Artist 3']
    with pytest.raises(ValueError):
        regional_chart_coverage(reviewed, {'artists': roster['artists'][:-1]})
