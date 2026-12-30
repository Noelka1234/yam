"""Exercise a timed playlist on a narrow screen. Run with python -m tests.timed_mix_browser."""

import asyncio
import os
import tempfile
from pathlib import Path

from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import create_app
from tests.browser import fixture


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("CHROMIUM"))
        p = browser.new_page(viewport={"width": 360, "height": 740}, reduced_motion="reduce")
        errors = []
        p.on("pageerror", lambda error: errors.append(str(error)))
        p.goto(url)
        p.fill("#auth input[name=name]", "Alex")
        p.fill("#auth input[name=password]", "temporary-password")
        if p.locator("#auth input[name=key]").count():
            p.fill("#auth input[name=key]", "private-fixture-key")
        p.click("#auth .primary")
        p.wait_for_selector("#nav [data-act=mixes]", state="attached")
        p.wait_for_function("""async () =>
            (await (await fetch('/api/scan')).json()).analysis.done === 18
        """, timeout=60000, polling=500)
        p.get_by_role("button", name="Navigation", exact=True).click()
        p.click("#nav [data-act=mixes]")
        before = p.request.get(url + "api/me").json()
        p.locator("[data-act=timedMix]").press("Enter")
        dialog = p.locator("dialog[open]")
        minutes = dialog.get_by_role("spinbutton", name="Minutes")
        assert minutes.input_value() == "30"
        minutes.fill("3")
        with p.expect_response("**/api/mixes/timed") as preview:
            dialog.get_by_role("button", name="Preview", exact=True).press("Enter")
        assert preview.value.ok
        tracks = preview.value.json()["tracks"]
        # All fixture tracks last 45 seconds. Four whole songs fit exactly.
        assert len(tracks) == len(set(tracks)) == 4
        dialog.locator("#timedPreview li").first.wait_for()
        assert dialog.locator("#timedPreview li").count() == len(tracks)
        assert dialog.evaluate("el => el.scrollWidth <= el.clientWidth")
        after = p.request.get(url + "api/me").json()
        for key in ("playlists", "history", "playback"):
            assert after[key] == before[key], key
        assert not p.locator("body.playing").count()

        name = "Walk <3 & home"
        dialog.get_by_role("textbox", name="Playlist name").fill(name)
        dialog.get_by_role("button", name="Save playlist", exact=True).click()
        p.get_by_role("heading", name=name, exact=True).wait_for()
        assert p.locator(".row").evaluate_all("rows => rows.map(r => +r.dataset.id)") == tracks
        saved = p.request.get(url + "api/me").json()["playlists"]
        assert len(saved) == 1 and saved[0]["tracks"] == tracks
        with p.expect_response(lambda r: "/api/history/" in r.url and r.request.method == "POST") as heard:
            p.get_by_role("button", name="Play all", exact=True).click()
        assert heard.value.ok
        p.wait_for_function("""async tracks =>
            JSON.stringify((await (await fetch('/api/me')).json()).playback.queue)
                === JSON.stringify(tracks)
        """, arg=tracks)
        assert not errors, errors
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        music = root / "music"
        fixture(music)
        os.environ.update(DATA_DIR=str(root / "data"), MUSIC_DIRS=str(music),
                          SCAN_INTERVAL="600", SETUP_KEY="private-fixture-key", SECURE_COOKIE="0")
        async with TestServer(create_app()) as server:
            await asyncio.to_thread(exercise, str(server.make_url("/")))


if __name__ == "__main__":
    asyncio.run(main())
