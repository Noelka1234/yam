"""Verify track-change motion using Yam's real HTML player and temporary media.

Run: python -m tests.track_animation_browser
"""
import asyncio
import os
import tempfile
import wave
from pathlib import Path

from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import create_app


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("CHROMIUM"))
        p = browser.new_page(viewport={"width": 1366, "height": 850})
        p.set_default_timeout(10000)
        errors = []
        p.on("pageerror", lambda error: errors.append(str(error)))
        # Count actual animation starts, including short effects that may end
        # before Playwright has returned from a click.
        p.add_init_script("""window.trackMotion = [];
          document.addEventListener('animationstart', event => {
            if (event.animationName.startsWith('track-')) {
              window.trackMotion.push({name: event.animationName,
                where: event.target.closest('.tv-stage') ? 'display' :
                event.target.closest('.listening') ? 'listening' : 'mini'});
            }
          })""")
        assert p.request.post(url + "api/setup", data={
            "name": "Animation test", "password": "temporary-password", "key": "private-fixture-key"}).ok
        def catalogue():
            return p.request.get(url + "api/tracks").json()

        p.goto(url)
        p.wait_for_selector(".banner")
        p.wait_for_function(
            "async () => (await (await fetch('/api/tracks')).json()).length === 3"
        )
        songs = sorted(catalogue(), key=lambda song: song["title"])
        ids = [song["id"] for song in songs]
        titles = [song["title"] for song in songs]
        assert p.request.put(url + "api/me", data={
            "playback": {"queue": ids, "position": 0, "index": 0},
        }).ok
        p.reload()
        p.wait_for_selector("#now-info b")
        assert p.locator("#now-info b").inner_text() == titles[0]
        assert p.evaluate("window.trackMotion.length") == 0

        def reset():
            p.evaluate("window.trackMotion = []")

        def motion(where, name):
            p.wait_for_function(
                "([where, name]) => window.trackMotion.some(e => e.where === where && e.name === name)",
                arg=[where, name],
            )

        def title(index):
            p.wait_for_function(
                "title => document.querySelector('#now-info b').textContent === title",
                arg=titles[index],
            )

        # A manual next action changes artwork and information, but does not
        # postpone the media source or disable any transport controls.
        p.click("#next")
        title(1)
        motion("mini", "track-art-in")
        motion("mini", "track-copy-in")
        p.wait_for_selector("body.playing")
        assert p.locator("#toggle").is_enabled()
        assert p.locator("audio").evaluate("a => a.src.endsWith('/api/stream/' + " + str(ids[1]) + ")")
        p.wait_for_timeout(400)
        reset()
        p.click("#toggle")
        p.wait_for_selector("body:not(.playing)")
        p.click("#toggle")
        p.wait_for_selector("body.playing")
        p.wait_for_timeout(400)
        assert p.evaluate("window.trackMotion.length") == 0

        # The queue can redraw the mini player without changing its song.
        p.click("#now-info")
        p.wait_for_selector(".listening")
        p.click('.listening [data-act="enqueue"]')
        p.wait_for_function(
            "async () => (await (await fetch('/api/me')).json()).playback.queue.length === 4"
        )
        title(1)
        p.wait_for_timeout(400)
        assert p.evaluate("window.trackMotion.length") == 0

        # The real HTML media ended event advances to the next queued song.
        # Seek close to the end and let the browser finish the silent fixture.
        reset()
        p.wait_for_function("() => Number.isFinite(document.querySelector('audio').duration)")
        p.evaluate("""() => {
          const a = document.querySelector('audio');
          a.currentTime = a.duration - 0.15;
        }""")
        title(2)
        motion("mini", "track-copy-in")
        motion("listening", "track-art-in")
        motion("listening", "track-copy-in")
        p.wait_for_selector("body.playing")
        assert p.locator(".listening h1").inner_text() == titles[2]
        p.wait_for_timeout(400)

        # Full-screen Now Playing has matching artwork and text motion.
        p.click(".listening-cover")
        p.wait_for_selector(".tv-stage")
        reset()
        p.click("#prev")
        title(1)
        motion("display", "track-backdrop-in")
        motion("display", "track-art-in")
        motion("display", "track-copy-in")
        assert p.locator(".tv-copy h1").inner_text() == titles[1]
        p.click("#tv-exit")
        p.wait_for_selector(".listening")

        # Narrow web layout uses the same effects without adding overflow.
        p.set_viewport_size({"width": 390, "height": 844})
        reset()
        p.click("#next")
        title(2)
        motion("mini", "track-art-in")
        motion("listening", "track-copy-in")
        assert p.evaluate("document.documentElement.scrollWidth <= innerWidth")
        p.wait_for_timeout(400)

        # Reduced motion disables the animation, not navigation or playback.
        p.emulate_media(reduced_motion="reduce")
        reset()
        p.click("#prev")
        title(1)
        p.wait_for_selector("body.playing")
        p.wait_for_timeout(400)
        assert p.evaluate("window.trackMotion.length") == 0
        assert p.eval_on_selector("#now-info .cover", "el=>getComputedStyle(el).animationName") == "none"
        assert not errors, errors
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        # Silent diagnostic fixtures. No sampled or copyrighted music.
        for i, artist in enumerate(("North", "South", "West"), 1):
            path = root / "music" / artist / "Demo" / f"{i} - Track {i}.wav"
            path.parent.mkdir(parents=True)
            with wave.open(str(path), "wb") as file:
                file.setparams((1, 2, 8000, 0, "NONE", "NONE"))
                file.writeframes(bytes(8000 * 2 * 15))
        os.environ.update(DATA_DIR=str(root / "data"), MUSIC_DIRS=str(root / "music"),
                          SCAN_INTERVAL="600", SETUP_KEY="private-fixture-key", SECURE_COOKIE="0")
        async with TestServer(create_app()) as server:
            await asyncio.to_thread(exercise, str(server.make_url("/")))
    print("Track animations: manual skip, natural end, fullscreen, mobile layout, and reduced motion passed.")


if __name__ == "__main__":
    asyncio.run(main())
