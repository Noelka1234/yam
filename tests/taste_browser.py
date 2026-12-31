"""Run the real player and server to verify the offline taste import workflow."""

import asyncio
import json
import os
import tempfile
from datetime import datetime, timezone
from pathlib import Path

from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import LIB, create_app
from tests.test_server import sample


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv('CHROMIUM'))
        page = browser.new_page(viewport={'width': 1366, 'height': 850})
        errors, bodies, external = [], [], []
        page.on('pageerror', lambda e: errors.append(str(e)))
        def observe(request):
            if not request.url.startswith(url):
                external.append(request.url)
            if '/api/taste/spotify' in request.url and request.method in ('PUT','POST'):
                bodies.append(request.post_data_json)
        page.on('request', observe)
        page.goto(url)
        page.fill('#auth input[name=name]', 'Tester')
        page.fill('#auth input[name=password]', 'temporary-password')
        page.fill('#auth input[name=key]', 'private-fixture-key')
        page.click('#auth .primary')
        page.get_by_role('heading', name='Recently added', exact=True).wait_for()
        tracks = page.request.get(url + 'api/tracks').json()
        assert len(tracks) == 4
        target = next(track for track in tracks if track['artist'] == 'The Lakes')
        page.locator('#nav [data-act="mixes"]').click()
        page.locator('[data-act="tasteProfile"]').click()
        page.wait_for_selector('dialog .taste-profile')
        page.fill('#taste-manual [name=artists]', 'The Lakes')
        with page.expect_response(lambda r:r.url.endswith('/api/taste/manual') and r.ok):
            page.get_by_role('button',name='Save favorites').click()
        page.wait_for_selector('dialog', state='hidden')
        assert page.request.get(url+'api/taste').json()['manual']['artists'] == ['The Lakes']
        page.locator('[data-act="tasteProfile"]').click()
        page.wait_for_selector('dialog .taste-profile')
        row = dict(ts=datetime.now(timezone.utc).isoformat(), ms_played=100000,
            master_metadata_album_artist_name=target['artist'],
            master_metadata_track_name=target['title'],
            master_metadata_album_album_name=target['album'],
            ip_addr='private ip', username='private username', platform='private device')
        page.locator('#taste-import input[type=file]').set_input_files({
            'name':'Streaming_History_Audio_0.json','mimeType':'application/json',
            'buffer':json.dumps([row]).encode()})
        page.get_by_role('button',name='Preview import').click()
        page.wait_for_selector('#taste-preview-result:has-text("1 matched")')
        assert page.request.get(url+'api/taste').json()['spotify']['tracks'] == 0
        assert all(set(body.keys()) == {'entries'} and set(body['entries'][0].keys()) == {'artist','title','album','weight'} for body in bodies)
        page.get_by_role('button',name='Replace imported taste').click()
        page.wait_for_selector('dialog', state='hidden')
        info = page.request.get(url+'api/taste').json()
        assert info['spotify']['matched'] == 1
        page.get_by_text('Taste picks', exact=True).wait_for()
        page.get_by_text('Taste picks', exact=True).click()
        page.wait_for_selector('.mix-track-reason')
        page.locator('.mix-track-reason:has-text("imported Spotify taste")').first.wait_for()
        assert page.request.get(url+'api/me').json()['history'] == []
        page.locator('#nav [data-act="mixes"]').click()
        page.set_viewport_size({'width':375, 'height':812})
        page.locator('[data-act="tasteProfile"]').click()
        page.wait_for_selector('dialog .taste-profile')
        assert page.evaluate('() => document.documentElement.scrollWidth <= innerWidth && document.querySelector("dialog").scrollWidth <= document.querySelector("dialog").clientWidth')
        page.get_by_role('button',name='Remove import').click()
        page.wait_for_selector('dialog', state='hidden')
        assert page.request.get(url+'api/taste').json()['spotify']['tracks'] == 0
        assert page.request.get(url+'api/taste').json()['manual']['artists'] == ['The Lakes']
        page.set_viewport_size({'width':1366, 'height':850})
        page.locator('#nav [data-act="likes"]').click()
        # Seed an existing genuine local like through the normal API.
        prior = next(track for track in tracks if track['id'] != target['id'])
        assert page.request.put(url + f"api/likes/{prior['id']}", data={}).ok
        page.reload()
        page.locator('#nav [data-act="likes"]').click()
        page.get_by_role('heading', name='Liked songs', exact=True).wait_for()
        page.get_by_role('button', name='Import Spotify liked songs').click()
        saved = dict(artist=target['artist'], track=target['title'], album=target['album'],
                     uri='spotify:track:'+'A'*22)
        source = {'tracks':[saved, dict(saved, track='Missing song'), dict(saved, uri='spotify:episode:'+'B'*22)],
                  'username':'private account','artists':[{'artist':'private favorite'}]}
        page.locator('#spotify-likes input[type=file]').set_input_files({
            'name':'YourLibrary.json','mimeType':'application/json','buffer':json.dumps(source).encode()})
        add = page.get_by_role('button', name='Add matched songs to Liked Songs')
        assert add.is_disabled()
        page.get_by_role('button', name='Preview saved songs').click()
        page.wait_for_selector('#spotify-likes-preview:has-text("1 to add")')
        assert '1 unmatched' in page.locator('#spotify-likes-preview').inner_text()
        assert '1 unsupported' in page.locator('#spotify-likes-preview').inner_text()
        assert page.request.get(url+'api/me').json()['likes'] == [prior['id']]
        assert all(set(entry) == {'artist','title','album'} for entry in bodies[-1]['entries'])
        add.click()
        page.wait_for_selector('dialog', state='hidden')
        page.get_by_role('heading', name='Liked songs', exact=True).wait_for()
        assert set(page.request.get(url+'api/me').json()['likes']) == {prior['id'],target['id']}
        assert set(bodies[-1]) == {'entries','matches'}
        assert bodies[-1]['matches'] == [target['id']]
        page.locator('#nav [data-act="mixes"]').click()
        page.set_viewport_size({'width':375, 'height':812})
        page.locator('[data-act="tasteProfile"]').click()
        page.wait_for_selector('dialog .taste-profile')
        page.get_by_role('button', name='Import Spotify liked songs').click()
        assert page.evaluate('() => document.documentElement.scrollWidth <= innerWidth && document.querySelector("dialog").scrollWidth <= document.querySelector("dialog").clientWidth')
        page.locator('#spotify-likes input[type=file]').set_input_files({
            'name':'YourLibrary.json','mimeType':'application/json','buffer':json.dumps(source).encode()})
        page.get_by_role('button', name='Preview saved songs').click()
        page.wait_for_selector('#spotify-likes-preview:has-text("1 already liked")')
        assert add.is_disabled()
        page.get_by_role('button',name='Close', exact=True).click()
        assert page.request.get(url+'api/me').json()['history'] == []
        assert not errors, errors
        assert not external, external
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        music = root / 'music'
        for artist in ['The Lakes', 'Other Artist']:
            for i in range(2):
                sample(music / artist / 'Record' / f'{i + 1} - Tune {i + 1}.wav')
        os.environ.update(DATA_DIR=str(root/'data'), MUSIC_DIRS=str(music),
            SCAN_INTERVAL='600', SETUP_KEY='private-fixture-key', SECURE_COOKIE='0')
        async with TestServer(create_app()) as server:
            async with asyncio.timeout(10):
                while server.app[LIB].status['revision'] == 0:
                    await asyncio.sleep(.05)
            await asyncio.to_thread(exercise, str(server.make_url('/')))


if __name__ == '__main__':
    asyncio.run(main())
