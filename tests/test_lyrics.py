from pathlib import Path

from mutagen.id3 import USLT
from mutagen.wave import WAVE

from apps.server.lyrics import parse_lyrics, read_lyrics, MAX_BYTES
from tests.test_server import ADMIN, server, sample


def test_parse_timestamps():
    lyrics = parse_lyrics('[ar:Demo]\n[00:03.5][00:01.25]First\n[00:05]Second\n[00:06]\n[offset:-250]')
    assert lyrics == {'synced': True, 'lines': [
        {'time_ms': 1000, 'text': 'First'}, {'time_ms': 3250, 'text': 'First'},
        {'time_ms': 4750, 'text': 'Second'}, {'time_ms': 5750, 'text': ''},
    ]}
    assert parse_lyrics('[ti:Demo]\nplain text\n\nnext line') == {
        'synced': False, 'lines': [{'text': 'plain text'}, {'text': 'next line'}]}
    assert not parse_lyrics('[00:99]invalid')['lines']
    assert not parse_lyrics('x' * (MAX_BYTES + 1))['lines']


def test_local_sources(tmp_path):
    track = tmp_path / 'demo.wav'
    sample(track, tagged=True)
    audio = WAVE(track)
    audio.tags.add(USLT(lang='eng', desc='', text='Embedded example'))
    audio.save()
    assert read_lyrics(track)['lines'] == [{'text': 'Embedded example'}]
    track.with_suffix('.txt').write_text('Plain example')
    assert read_lyrics(track)['lines'] == [{'text': 'Plain example'}]
    track.with_suffix('.lrc').write_bytes('[00:01]Timed example'.encode('utf-16'))
    assert read_lyrics(track)['synced']
    track.with_suffix('.lrc').unlink()
    track.with_suffix('.txt').unlink()
    other = tmp_path / 'secret.txt'
    other.write_text('Do not return this')
    track.with_suffix('.lrc').symlink_to(other)
    assert read_lyrics(track)['lines'] == [{'text': 'Embedded example'}]


async def test_lyrics_api(server):
    client = server
    assert (await client.get('/api/lyrics/1')).status == 401
    await client.post('/api/setup', json=ADMIN)
    assert (await client.get('/api/lyrics/999')).status == 404
    result = await client.get('/api/lyrics/1')
    assert result.status == 200 and result.headers['Cache-Control'] == 'private, no-store'
    assert await result.json() == {'synced': False, 'lines': []}
    from apps.server.main import LIB
    root = client.app[LIB].roots[0]
    track = next(Path(root).rglob('*.wav'))
    track.with_suffix('.lrc').write_text('[00:00.10]A local example\n[00:00.90]Another line')
    data = await (await client.get('/api/lyrics/1')).json()
    assert data == {'synced': True, 'lines': [{'time_ms': 100, 'text': 'A local example'}, {'time_ms': 900, 'text': 'Another line'}]}
