"""Exercise the actual artist UI with synthetic WAV fixtures and local artwork."""
import asyncio
import os
import tempfile
import struct
import zlib
from pathlib import Path

from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import LIB, create_app
from apps.server.portraits import import_portrait
from tests.test_server import sample, wait_for_scan
from tests.wav_tags import write_wav_id3


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("CHROMIUM_EXECUTABLE"))
        page = browser.new_page(viewport={"width": 1366, "height": 900}, color_scheme="dark", reduced_motion="reduce")
        assert page.request.post(url + "api/setup", data={
            "name": "Test", "password": "isolated-pass", "key": "private-fixture-key"}).ok
        tracks = {t["title"]: t for t in page.request.get(url + "api/tracks").json()}
        for title in ["Morning", "Night", "Night"]:
            tid = tracks[title]["id"]
            play = page.request.post(url + f"api/history/{tid}", data={}).json()["play"]
            assert page.request.put(url + f"api/history/{play}", data={"track": tid, "outcome": "finish"}).ok
        requests, errors = [], []
        page.on("request", lambda request: requests.append(request.url))
        page.on("pageerror", lambda error: errors.append(str(error)))
        page.goto(url)
        page.click('#nav [data-act="artists"]')
        page.locator('.card.artist').filter(has_text='Signal').click()
        page.locator(".artist-profile-hero").wait_for()
        page.locator(".artist-top-track").first.wait_for()
        assert page.locator(".artist-top-track").count() == 2
        assert "Night" in page.locator(".artist-top-track").first.inner_text()
        assert "2 plays" in page.locator(".artist-top-track").first.inner_text()
        assert "3 songs" in page.locator(".artist-profile-copy").inner_text()
        assert "3 releases" in page.locator(".artist-profile-copy").inner_text()
        assert page.locator(".artist-release").count() == 3
        assert page.get_by_role("heading", name="Appears on", exact=True).count() == 1
        assert page.locator(".artist-collaborators button").filter(has_text="Guest").count() == 1
        assert page.locator(".artist-photo-credit").count() == 1
        if os.getenv("ARTIST_SCREENSHOTS"):
            page.screenshot(path=os.path.join(os.environ["ARTIST_SCREENSHOTS"], "artist-desktop.png"))
            page.locator(".artist-release").first.scroll_into_view_if_needed()
            page.screenshot(path=os.path.join(os.environ["ARTIST_SCREENSHOTS"], "artist-desktop-releases.png"))
            page.evaluate("window.scrollTo(0,0)")
        page.set_viewport_size({"width": 390, "height": 844})
        page.wait_for_timeout(500)
        page.evaluate("window.scrollTo(0,0)")
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        if os.getenv("ARTIST_SCREENSHOTS"):
            page.screenshot(path=os.path.join(os.environ["ARTIST_SCREENSHOTS"], "artist-mobile.png"))
        page.locator(".artist-top-track").first.click()
        page.locator(".row.current").first.wait_for()
        assert "Night" in page.locator(".row.current").first.inner_text()
        page.locator(".artist-collaborators button").filter(has_text="Guest").click()
        page.locator(".artist-profile-copy h1").wait_for()
        assert page.locator(".artist-profile-copy h1").inner_text() == "Guest"
        assert not errors, errors
        assert all(item.startswith(url) for item in requests if item.startswith(("http:", "https:")))
        browser.close()


def fixture_cover(index):
    """Three distinct original, abstract PNGs; no fetched album art."""
    colors = [(208, 104, 55), (48, 113, 150), (142, 83, 163)]
    red, green, blue = colors[index]
    width = 128
    pixels = bytes(v for y in range(width)
                   for v in [0] + [int(c * (0.28 + .72 * ((x ^ y) / 127)))
                                  for x in range(width) for c in (red, green, blue)])
    def chunk(tag, payload):
        return struct.pack('>I', len(payload)) + tag + payload + struct.pack('>I', zlib.crc32(tag+payload))
    return (b'\x89PNG\r\n\x1a\n'
            + chunk(b'IHDR', struct.pack('>IIBBBBB',width,width,8,2,0,0,0))
            + chunk(b'IDAT', zlib.compress(pixels)) + chunk(b'IEND', b''))


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        for i, (credit, album_artist, title, album, year) in enumerate([
            ("Signal", "Signal", "Morning", "Dawn", "2024"),
            ("Signal; Guest", "Guest", "Night", "After Hours", "2025"),
            ("Signal", "Signal", "Horizon", "Horizon", "2026"),
        ]):
            path = root / "music" / f"{i}.wav"
            sample(path)
            write_wav_id3(path, {"TIT2": title, "TPE1": credit, "TPE2": album_artist,
                "TALB": album, "TDRC": year}, cover=fixture_cover(i))
        import_portrait(root/"data", "Signal", Path("apps/web/icon-192.png"),
            creator="Fixture creator", license="https://creativecommons.org/licenses/by/4.0/",
            origin="https://example.org/photo", attribution={"changes": "Fixture"})
        os.environ.update(DATA_DIR=str(root/"data"), MUSIC_DIRS=str(root/"music"),
                          SCAN_INTERVAL="300", SETUP_KEY="private-fixture-key", SECURE_COOKIE="0")
        async with TestServer(create_app()) as server:
            await wait_for_scan(server.app[LIB])
            await asyncio.to_thread(exercise, str(server.make_url("/")))


if __name__ == "__main__":
    asyncio.run(main())
