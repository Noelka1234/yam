"""Real two-session presence regression with locally generated test tones."""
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
        browser = pw.chromium.launch(executable_path=os.getenv("YAM_CHROMIUM") or None)
        first = browser.new_context(service_workers="block")
        second = browser.new_context(viewport={"width":390,"height":844}, service_workers="block")
        a, b = first.new_page(), second.new_page()
        errors = []
        for p in (a,b):
            p.on("pageerror",lambda e: errors.append(str(e)))
        def login(page):
            page.goto(url)
            page.fill("#auth input[name=name]", "Presence tester")
            page.fill("#auth input[name=password]", "test-password")
            if page.locator("#auth input[name=key]").count():
                page.fill("#auth input[name=key]", "private-fixture-key")
            page.click("#auth .primary")
            page.wait_for_selector("#now b")
        login(a)
        a.locator("#nav [data-act=songs]").click()
        a.locator(".row [data-act=play]").nth(1).click()
        a.wait_for_function("() => document.querySelector('audio').readyState >= 3 && !document.querySelector('audio').paused")
        # A local user action produces a heartbeat. Observe another session without playing there.
        a.wait_for_timeout(800)
        login(b)
        b.wait_for_function("() => document.querySelector('#remote-presence')?.textContent.includes('Playing on another device')", timeout=20000)
        assert a.locator("#now b").inner_text() in b.locator("#remote-presence").inner_text()
        assert b.eval_on_selector("audio", "el=>el.paused")
        assert a.locator("#remote-presence").is_hidden()
        a.click("#toggle")
        a.wait_for_function("() => document.querySelector('audio').paused")
        b.wait_for_function("() => document.querySelector('#remote-presence')?.textContent.includes('Paused on another device')", timeout=20000)
        # Repeated observation must not play the target or take over the queue.
        assert b.eval_on_selector("audio", "el=>el.paused")
        assert not errors, errors
        browser.close()

async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        fixture(root/"music")
        os.environ.update(DATA_DIR=str(root/"data"), MUSIC_DIRS=str(root/"music"), SETUP_KEY="private-fixture-key", SECURE_COOKIE="0")
        async with TestServer(create_app()) as server:
            await asyncio.to_thread(exercise, str(server.make_url("/")))
    print("Presence browser check passed")

if __name__ == "__main__":
    asyncio.run(main())
