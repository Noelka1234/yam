"""Real two-browser-session handoff test. Run: python -m tests.handoff_browser."""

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
        browser = pw.chromium.launch(
            executable_path=os.getenv("YAM_CHROMIUM") or None,
        )
        desktop = browser.new_context(viewport={"width": 1366, "height": 900}, service_workers="block")
        phone = browser.new_context(viewport={"width": 390, "height": 844}, service_workers="block")
        source, target = desktop.new_page(), phone.new_page()
        errors = []
        for page in (source, target):
            page.on("pageerror", lambda error: errors.append(str(error)))
            page.goto(url)
            page.fill("#auth input[name=name]", "Transfer tester")
            page.fill("#auth input[name=password]", "test-password")
            if page.locator("#auth input[name=key]").count():
                page.fill("#auth input[name=key]", "private-fixture-key")
            page.click("#auth .primary")
            page.wait_for_selector("#now b")

        source.locator("#nav [data-act=songs]").click()
        source.locator(".row [data-act=play]").nth(1).click()
        source.wait_for_function("() => document.querySelector('audio').readyState >= 2 && !document.querySelector('audio').paused")
        source.evaluate("""() => {
            const slider = document.querySelector('#seek');
            slider.value = 12.375;
            slider.dispatchEvent(new Event('change'));
        }""")
        source.wait_for_function("() => document.querySelector('audio').currentTime >= 12")
        source.click("#repeat")
        source.click("#repeat")
        source.locator('#people [data-act="settings"]').click()
        source.click('[data-act="sendHandoff"]')
        source.click("dialog .primary")
        source.wait_for_selector("dialog", state="hidden")
        source.wait_for_function("() => document.querySelector('audio').paused")
        preview = source.request.get(url + "api/handoff").json()
        assert preview["pending"] and preview["position"] >= 12, preview
        assert preview["count"] == 18

        target.locator('#people [data-act="settings"]').click()
        target.click('[data-act="resumeHandoff"]')
        target.wait_for_selector("dialog:has-text('Resume playback here?')")
        assert preview["song"]["title"] in target.locator("dialog").inner_text()
        target.click("dialog .primary")
        target.wait_for_selector("dialog", state="hidden")
        target.wait_for_function("() => document.querySelector('audio').readyState >= 2 && !document.querySelector('audio').paused")
        state = target.request.get(url + "api/me").json()["playback"]
        assert state["queue"][state["index"]] == preview["song"]["id"]
        assert len(state["queue"]) == preview["count"]
        current = target.eval_on_selector("audio", "el=>el.currentTime")
        assert abs(current - preview["position"]) < 1.5, (current, preview)
        assert target.locator("#repeat").get_attribute("aria-label") == "Repeat song"
        assert source.eval_on_selector("audio", "el=>el.paused")
        assert target.request.get(url + "api/handoff").json() == {"pending": False}
        assert not errors, errors
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        fixture(root / "music")
        os.environ.update(DATA_DIR=str(root / "data"), MUSIC_DIRS=str(root / "music"), SETUP_KEY="private-fixture-key", SECURE_COOKIE="0")
        async with TestServer(create_app()) as server:
            await asyncio.to_thread(exercise, str(server.make_url("/")))
    print("Handoff browser check passed")


if __name__ == "__main__":
    asyncio.run(main())
