"""Use the real player and server to verify a DJ session's adaptive continuation.

Run: python -m tests.dj_browser
"""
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
            executable_path=os.getenv("CHROMIUM")
        )
        p = browser.new_page(viewport={"width": 1366, "height": 900})
        p.set_default_timeout(10000)
        errors = []
        p.on("pageerror", lambda error: errors.append(str(error)))
        requests = []
        p.on("request", lambda r: requests.append(r.post_data_json) if r.url.endswith("/api/dj") else None)
        p.goto(url)
        p.fill("#auth input[name=name]", "Alex")
        p.fill("#auth input[name=password]", "temporary-password")
        if p.locator("#auth input[name=key]").count():
            p.fill("#auth input[name=key]", "private-fixture-key")
        p.click("#auth .primary")
        p.get_by_role("heading", name="Recently added", exact=True).wait_for()
        assert p.locator(".dj-section").count() == 0
        p.wait_for_function("""async () => {
            const response = await fetch('/api/scan');
            const {analysis} = await response.json();
            return analysis.done === 18 && !analysis.failed
        }""", timeout=60000, polling=500)
        assert not requests, "Opening Home must not request a DJ preview"
        p.locator('#nav [data-act="mixes"]').click()
        p.wait_for_selector(".dj-section")
        # Planning is read-only. Changing a selector requests a preview;
        # Play DJ starts exactly the displayed batch, without another plan.
        p.get_by_text("Your first tracks", exact=True).wait_for()
        p.get_by_role("button", name="Play DJ", exact=True).wait_for()

        def glass_shot(name, *, mobile=False):
            if not os.getenv("DJ_SCREENSHOTS"):
                return
            p.wait_for_selector("#toast.open", state="detached")
            viewport = p.viewport_size
            # Keep the actual narrow layout but use a tall viewport for a
            # full-card capture so the fixed player doesn't obscure it.
            if mobile:
                p.set_viewport_size({"width": viewport["width"], "height": 1240})
            p.locator(".dj-section").evaluate("el => el.scrollIntoView({block: 'center'})")
            p.locator(".dj-section").screenshot(path=str(Path(os.environ["DJ_SCREENSHOTS"]) / f"{name}.png"))
            if mobile:
                p.set_viewport_size(viewport)

        def check_glass(mode):
            p.emulate_media(color_scheme=mode, contrast="no-preference")
            p.wait_for_selector(f"body[data-glass={mode}]")
            assert p.get_by_role("heading", name="Yam DJ", exact=True).count() == 1
            assert p.get_by_text("YOUR LIBRARY, IN THE MIX", exact=True).count() == 0
            assert p.locator(".dj-mark, .dj-kicker").count() == 0
            assert p.evaluate("""() => {
                const panel = getComputedStyle(document.querySelector('.dj-section'))
                const hero = getComputedStyle(document.querySelector('.dj-hero'))
                const alpha = parseFloat(panel.backgroundColor.split(',').pop())
                return panel.backgroundColor.startsWith('rgba(') && alpha > 0 && alpha < .25 &&
                    panel.backgroundImage !== 'none' && panel.backdropFilter === 'none' &&
                    hero.backgroundColor === 'rgba(0, 0, 0, 0)' && hero.backgroundImage === 'none'
            }""")

        for mode in ('light', 'dark'):
            check_glass(mode)
            glass_shot(f"dj-glass-desktop-{mode}")
        p.emulate_media(contrast="more")
        assert p.evaluate("""() => {
            const panel = getComputedStyle(document.querySelector('.dj-section'))
            return panel.backgroundColor === 'rgb(32, 35, 42)' && panel.backgroundImage === 'none'
                && panel.boxShadow === 'none' && panel.backdropFilter === 'none'
        }""")
        p.emulate_media(contrast="no-preference")
        original = p.request.get(url + "api/me").json()
        with p.expect_response(lambda r: r.url.endswith("/api/dj") and r.ok) as initial:
            p.get_by_label("Listening style for the next session").select_option("discover")
        plan = initial.value.json()
        first = plan["tracks"]
        assert plan["discovery"] == "discover"
        assert requests[-1]["discovery"] == "discover"
        assert len(first) == 6
        p.get_by_text("See all 6 tracks", exact=True).click()
        assert p.locator(".dj-tracks li").count() == 6
        if os.getenv("DJ_SCREENSHOTS"):
            p.locator(".dj-section").screenshot(path=str(Path(os.environ["DJ_SCREENSHOTS"]) / "dj-preview.png"))
        assert p.request.get(url + "api/me").json()["playback"] == original["playback"]
        assert p.request.get(url + "api/me").json()["history"] == original["history"]
        calls = len(requests)
        p.get_by_role("button", name="Play DJ", exact=True).click()
        p.get_by_text("In this session", exact=True).wait_for()
        assert len(requests) == calls
        assert p.locator(".dj-tracks li").count() >= 3
        p.wait_for_selector("body.playing")
        p.wait_for_function("""async () => (await (await fetch('/api/me')).json()).history.length >= 1""")
        p.locator("#now-info b").click()
        p.get_by_text("Why this song?", exact=True).click()
        assert p.locator(".dj-reason li").first.inner_text() in plan["reasons"][str(first[0])]
        for i in range(3):
            with p.expect_response(lambda r: "/api/history/" in r.url and r.request.method == "POST" and r.ok):
                p.click("#next")
        # A fresh batch is requested from the server with the already queued
        # songs excluded. The normal player continues through its own queue.
        p.wait_for_function("""async () => {
            const {playback} = await (await fetch('/api/me')).json();
            return playback.queue.length > 6 && playback.index >= 3;
        }""")
        assert requests[-1]["seed"] in first, "Refill seed remains an already selected song"
        assert requests[-1]["discovery"] == "discover"
        assert set(requests[-1]["exclude"]) == set(first)
        state = p.request.get(url + "api/me").json()["playback"]
        assert set(first) <= set(state["queue"]), "Uncommitted order may adapt; preview membership remains"
        assert state["queue"][0] == first[0], "Already-started track must remain committed"
        p.locator('#nav [data-act="home"]').click()
        p.get_by_role("heading", name="Recently added", exact=True).wait_for()
        assert p.locator(".dj-section").count() == 0
        assert p.locator('body').evaluate("el => el.classList.contains('playing')")
        after = p.request.get(url + "api/me").json()["playback"]
        assert after["queue"][:state["index"]+1] == state["queue"][:state["index"]+1]
        assert set(state["queue"]) <= set(after["queue"]), "Navigation never discards the DJ session"
        p.locator('#nav [data-act="mixes"]').click()
        p.get_by_text("In this session", exact=True).wait_for()
        assert p.locator(".dj-tracks li").count() >= 2
        assert p.locator(".dj-current i").inner_text() == "Current"
        p.click("#toggle")
        p.get_by_text("DJ session paused", exact=True).wait_for()
        p.click("#toggle")
        p.get_by_text("DJ session playing", exact=True).wait_for()
        if os.getenv("DJ_SCREENSHOTS"):
            p.locator(".dj-section").screenshot(path=str(Path(os.environ["DJ_SCREENSHOTS"]) / "dj-active.png"))
        assert len(state["queue"]) == len(set(state["queue"]))

        # Leaving DJ for ordinary browsing resets the adaptive session.
        p.locator('#nav [data-act="songs"]').click()
        p.locator('.row [data-act="play"]').first.click()
        p.wait_for_function("""async () => (await (await fetch('/api/me')).json()).playback.queue.length === 18""")
        calls = len(requests)
        with p.expect_response(lambda r: "/api/history/" in r.url and r.request.method == "POST" and r.ok):
            p.click("#next")
        # No adaptive continuation for an ordinary queue.
        assert len(requests) == calls
        p.set_viewport_size({"width": 375, "height": 812})
        # The narrow navigation is an offscreen drawer; :visible alone
        # can match its button even when it cannot be clicked.
        p.get_by_role("button", name="Navigation", exact=True).click()
        p.locator('#nav [data-act="home"]').click()
        p.get_by_role("heading", name="Recently added", exact=True).wait_for()
        assert p.locator(".dj-section").count() == 0
        p.get_by_role("button", name="Navigation", exact=True).click()
        p.locator('#nav [data-act="mixes"]').click()
        p.wait_for_selector(".dj-section")
        assert p.evaluate("document.documentElement.scrollWidth <= innerWidth")
        for mode in ('light', 'dark'):
            check_glass(mode)
            assert p.evaluate("document.documentElement.scrollWidth <= innerWidth")
            glass_shot(f"dj-glass-mobile-{mode}", mobile=True)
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
