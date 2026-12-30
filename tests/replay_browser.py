"""Actual signed-in Yam Replay screen, private fixture only."""
import asyncio
import os
import tempfile
import time
from pathlib import Path

from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.library import connect
from apps.server.main import create_app
from apps.server.replay import DAY
from tests.browser import fixture


def exercise(url, data):
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("YAM_CHROMIUM") or None)
        page = browser.new_page(viewport={"width": 1366, "height": 900}, service_workers="block")
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        assert page.request.post(url + "api/setup", data={"name": "Replay tester", "password": "isolated-pass", "key": "private-fixture-key"}).ok
        page.goto(url)
        page.wait_for_selector("#now b")
        page.wait_for_function("""async () =>
            (await (await fetch('/api/tracks')).json()).length === 18
        """)
        today = int(time.time()) // DAY * DAY
        db = connect(data)
        try:
            a, b = [row["id"] for row in db.execute("SELECT id FROM tracks ORDER BY id LIMIT 2")]
            with db:
                db.executemany("INSERT INTO history(user,track,played,outcome) VALUES(1,?,?,?)", [
                    (a, today, "finish"), (a, today - 2 * DAY, None),
                    (b, today - 10 * DAY, "finish"),
                    (b, today - 50 * DAY, "finish"),
                ])
        finally:
            db.close()
        page.click('#nav [data-act="replay"]')
        page.wait_for_selector(".replay-metrics")
        assert page.locator(".replay h1").inner_text() == "Yam Replay"
        assert page.locator(".replay-metrics b").first.inner_text() == "2"
        assert page.locator(".replay-day").count() == 7
        assert page.locator('[data-act="replayRediscover"]').count() == 1
        page.click('[data-act="replayPeriod"][data-id="30"]')
        page.wait_for_selector(".replay-metrics")
        assert page.locator(".replay-metrics b").first.inner_text() == "3"
        assert page.locator(".replay-day").count() == 30
        assert page.locator('[data-act="replayRediscover"]').count() == 0
        page.click('[data-act="replayPeriod"][data-id="7"]')
        page.wait_for_selector(".replay-metrics")
        page.click('[data-act="replayRediscover"]')
        page.wait_for_function("(id) => document.querySelector('audio').src.includes('/api/stream/' + id)", arg=b)
        page.wait_for_function("""async () =>
            (await (await fetch('/api/replay')).json()).plays === 3
        """)
        page.click('[data-act="replayRefresh"]')
        page.wait_for_selector(".replay-metrics")
        assert page.locator(".replay-metrics b").first.inner_text() == "3"
        assert page.locator('[data-act="replayRediscover"]').count() == 0
        page.set_viewport_size({"width": 390, "height": 844})
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        assert not errors, errors
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        fixture(root / "music")
        os.environ.update(DATA_DIR=str(root / "data"), MUSIC_DIRS=str(root / "music"), SETUP_KEY="private-fixture-key", SECURE_COOKIE="0")
        async with TestServer(create_app()) as server:
            await asyncio.to_thread(exercise, str(server.make_url("/")), root / "data")
    print("Replay browser check passed")


if __name__ == "__main__":
    asyncio.run(main())
