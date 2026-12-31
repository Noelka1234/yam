"""Exercise local portraits and initials fallback in an actual browser."""
import asyncio
import os
import tempfile
from pathlib import Path

from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server import portraits
from apps.server.main import LIB, create_app
from tests.test_server import sample
from tests.wav_tags import write_wav_id3


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv('CHROMIUM_EXECUTABLE'))
        page = browser.new_page(viewport={'width': 1366, 'height': 850})
        assert page.request.post(url+'api/setup',data={'name':'Test','password':'isolated-pass','key':'private-fixture-key'}).ok
        requests = []
        page.on('request', lambda request: requests.append(request.url))
        page.goto(url)
        page.click('#nav [data-act="artists"]')
        page.wait_for_selector('.card.artist')
        # A bundled Hungarian portrait appears automatically on a clean server.
        bundled = page.locator('.card.artist').filter(has_text='Azahriah')
        assert bundled.locator('.artist-portrait').count() == 1
        bundled.locator('.artist-portrait').evaluate('(img) => img.decode()')
        bundled.click()
        page.locator('.collection .artist-portrait').evaluate('(img) => img.decode()')
        page.locator('.artist-photo-credit summary').click()
        assert 'creativecommons.org' in page.locator('.artist-photo-credit').inner_text()
        page.click('#nav [data-act="artists"]')
        page.wait_for_selector('.card.artist')
        matched = page.locator('.card.artist').filter(has_text='Example')
        unmatched = page.locator('.card.artist').filter(has_text='Guest')
        assert matched.locator('.artist-portrait').count() == 1
        matched.locator('.artist-portrait').evaluate('(img) => img.decode()')
        assert unmatched.locator('.artist-portrait').count() == 0
        assert unmatched.locator('.artist-avatar').inner_text() == 'G'
        matched.click()
        page.locator('.collection .artist-portrait').evaluate('(img) => img.decode()')
        page.locator('.artist-photo-credit summary').click()
        credit = page.locator('.artist-photo-credit').inner_text()
        assert 'Fixture creator <script>' in credit and 'https://example.org/photo' in credit and 'https://creativecommons.org/licenses/by/4.0/' in credit
        assert page.locator('.artist-photo-credit script').count() == 0
        # Force a real image load failure; the initials stay in place.
        page.route('**/api/art/**', lambda route: route.abort())
        page.reload()
        page.click('#nav [data-act="artists"]')
        matched.locator('.artist-avatar').wait_for()
        matched.locator('.artist-portrait').wait_for(state='detached')
        assert matched.locator('.artist-avatar').inner_text() == 'E'
        assert all(item.startswith(url) for item in requests if item.startswith(('http:', 'https:')))
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        for i, artist in enumerate(['Example', 'Guest', 'Azahriah']):
            path = root/'music'/artist/f'{i}.wav'
            sample(path)
            write_wav_id3(path, {'TIT2': f'Track {i}', 'TPE1': artist, 'TALB': 'Album'})
        portraits.import_portrait(root/'data', 'Example', Path('apps/web/icon-192.png'), creator='Fixture creator <script>', license='https://creativecommons.org/licenses/by/4.0/', origin='https://example.org/photo', attribution={'changes': 'Resized'})
        os.environ.update(DATA_DIR=str(root/'data'), MUSIC_DIRS=str(root/'music'), SCAN_INTERVAL='300', SETUP_KEY='private-fixture-key', SECURE_COOKIE='0')
        async with TestServer(create_app()) as server:
            async with asyncio.timeout(15):
                while server.app[LIB].status['revision'] < 1:
                    await asyncio.sleep(.05)
            await asyncio.to_thread(exercise, str(server.make_url('/')))


if __name__ == '__main__':
    asyncio.run(main())
