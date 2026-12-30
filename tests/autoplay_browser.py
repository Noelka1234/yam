"""Natural album completion in the real browser and local server."""
import asyncio
import os
import tempfile
import wave
from pathlib import Path

import numpy as np
from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import create_app


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("CHROMIUM"))
        p = browser.new_page(viewport={"width": 1366, "height": 900}, service_workers="block")
        p.goto(url)
        p.fill("#auth input[name=name]", "Alex")
        p.fill("#auth input[name=password]", "temporary-password")
        if p.locator("#auth input[name=key]").count():
            p.fill("#auth input[name=key]", "private-fixture-key")
        p.click("#auth .primary")
        p.wait_for_selector(".banner")
        p.get_by_role("heading", name="Recently added", exact=True).wait_for()
        p.wait_for_function("""async () => {
            const {analysis} = await (await fetch('/api/scan')).json()
            return analysis.done === 3
        }""")
        p.locator('#people [data-act="settings"]').click()
        assert p.is_checked("#autoplay")
        p.locator('#nav [data-act="albums"]').click()
        with p.expect_response(lambda r: "/api/autoplay/" in r.url and r.ok, timeout=20000) as continuation:
            p.get_by_role("button", name="Play Original", exact=True).click()
        result = continuation.value.json()
        assert len(result["tracks"]) == 1
        assert len(continuation.value.request.post_data_json["exclude"]) == 2
        p.wait_for_function("""async (id) => {
            const {playback} = await (await fetch('/api/me')).json()
            return playback.queue.length === 3 && playback.queue[playback.index] === id
        }""", arg=result["tracks"][0])
        assert p.locator('body').evaluate("(el) => el.classList.contains('playing')")
        p.locator('#people [data-act="settings"]').click()
        p.uncheck("#autoplay")
        p.reload()
        p.locator('#people [data-act="settings"]').click()
        assert not p.is_checked("#autoplay")
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        music = root / "music"
        t = np.arange(8000 * 3) / 8000
        signal = (0.25 * np.sin(2 * np.pi * 230 * t) * 32767).astype("<i2")
        for album, count in (("Original", 2), ("Similar", 1)):
            directory = music / "Artist" / album
            directory.mkdir(parents=True)
            for i in range(count):
                with wave.open(str(directory / f"{i+1} - Song {i+1}.wav"), "wb") as file:
                    file.setparams((1, 2, 8000, 0, "NONE", "NONE"))
                    file.writeframes(signal.tobytes())
        os.environ.update(DATA_DIR=str(root / "data"), MUSIC_DIRS=str(music),
                          SCAN_INTERVAL="600", SETUP_KEY="private-fixture-key", SECURE_COOKIE="0")
        async with TestServer(create_app()) as server:
            await asyncio.to_thread(exercise, str(server.make_url("/")))


if __name__ == "__main__":
    asyncio.run(main())
