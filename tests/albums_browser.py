"""Verify cross-track grouping through the actual album browser."""
import asyncio
import os
import tempfile
from pathlib import Path

from aiohttp.test_utils import TestServer
from mutagen.id3 import TALB, TIT2, TPE1, TPE2, TRCK, TDRC
from mutagen.wave import WAVE
from playwright.sync_api import sync_playwright

from apps.server.main import LIB, create_app
from tests.test_server import sample


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        p = browser.new_page(viewport={'width': 1366, 'height': 850})
        assert p.request.post(url+'api/setup',data={'name':'Test','password':'isolated-pass'}).ok
        p.goto(url)
        p.click('#nav [data-act="albums"]')
        p.wait_for_selector('.open-album')
        assert p.locator('.open-album').count() == 2
        p.locator('.open-album').filter(has_text='Example').click()
        assert p.locator('#content .row .song b').all_text_contents() == ['First','Second','Third']
        p.click('#nav [data-act="albums"]')
        p.locator('.open-album').filter(has_text='Unrelated').click()
        assert p.locator('#content .row .song b').all_text_contents() == ['Separate']
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        for i, (title, artist, album, album_artist, location) in enumerate([
            ('First','Example','Midnight','Example','Example/Midnight'),
            ('Second','EXAMPLE feat. Guest','MIDNIGHT',None,'Example/Midnight'),
            ('Third','Guest','Midnight',None,'Example/Midnight'),
            ('Separate','Unrelated','Midnight','Unrelated','Unrelated/Midnight'),
        ], 1):
            path = root/'music'/location/f'{i}.wav'
            sample(path)
            item = WAVE(path)
            item.add_tags()
            for frame, value in [(TIT2,title),(TPE1,artist),(TALB,album),(TRCK,str(i)),(TDRC,'2021')]:
                item.tags.add(frame(text=value))
            if album_artist:
                item.tags.add(TPE2(text=album_artist))
            item.save()
        os.environ.update(DATA_DIR=str(root/'data'), MUSIC_DIRS=str(root/'music'), SCAN_INTERVAL='300', SETUP_KEY='', SECURE_COOKIE='0')
        async with TestServer(create_app()) as server:
            async with asyncio.timeout(15):
                while server.app[LIB].status['revision'] < 1:
                    await asyncio.sleep(.05)
            await asyncio.to_thread(exercise, str(server.make_url('/')))


if __name__ == '__main__':
    asyncio.run(main())
