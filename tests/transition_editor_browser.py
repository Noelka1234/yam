"""Real local waveform UI, preview and actual scheduled fixed overlap."""
import asyncio
import os
import tempfile
import wave
from pathlib import Path

import numpy as np
from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import LIB, create_app
from tests.smart_transition_browser import PROBE


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("CHROMIUM"))
        p = browser.new_page(viewport={"width": 1366, "height": 850}, service_workers="block")
        p.add_init_script(PROBE)
        p.set_default_timeout(22000)
        failures, waves = [], []
        p.on("pageerror", lambda error: failures.append(str(error)))
        p.on("request", lambda request: waves.append(request.url) if "/api/waveform/" in request.url else None)
        assert p.request.get(url + "api/waveform/1?edge=intro").status == 401
        assert p.request.post(url + "api/setup", data={
            "name": "Editor test", "password": "temporary-password",
        }).ok
        tracks = sorted(p.request.get(url + "api/tracks").json(), key=lambda t: t["title"])
        assert len(tracks) == 3
        ids = [t["id"] for t in tracks]
        assert p.request.put(url + "api/me", data={
            "playback": {"queue": ids, "position": 0, "index": 0},
        }).ok
        p.goto(url)
        p.click("#now-info")
        p.emulate_media(reduced_motion="reduce")
        p.get_by_role("button", name="Edit transition").click()
        p.wait_for_function("() => document.querySelectorAll('.join-chart rect').length === 193")
        assert len(waves) == 2, waves
        assert p.locator("dialog").get_attribute("aria-labelledby") == "transition-editor-title"
        assert p.locator(".join-chart").evaluate("el=>getComputedStyle(el).animationName") == "none"
        p.locator('input[name="join-mode"][value="smart"]').check()
        assert p.locator("#join-amount").is_disabled()
        assert "Estimated auto overlap" in p.locator("#join-result").inner_text()
        p.locator('input[name="join-mode"][value="custom"]').check()
        p.locator("#join-unit").select_option("beats")
        p.locator("#join-amount").fill("5")
        assert "2.50 s" in p.locator("#join-result").inner_text()
        p.locator("#join-unit").select_option("seconds")
        p.locator("#join-amount").fill("2.5")
        if os.getenv("EDITOR_SCREENSHOT"):
            p.screenshot(path=os.environ["EDITOR_SCREENSHOT"])
        p.get_by_role("button", name="Preview transition").click()
        p.wait_for_function("() => starts.length === 2")
        preview = p.evaluate("starts.slice()")
        assert abs(preview[0][0] + preview[0][2] - preview[1][0] - 2.5) < .02, preview
        assert p.request.get(url + "api/me").json()["history"] == []
        # Changing a control closes the independent preview graph, and a
        # subsequent audition is not affected by its old completion handler.
        p.locator("#join-amount").fill("3")
        p.wait_for_function("() => renderClock.state === 'closed'")
        p.locator("#join-amount").fill("2.5")
        p.evaluate("starts=[]")
        p.get_by_role("button", name="Preview transition").click()
        p.wait_for_function("() => starts.length === 2")
        p.keyboard.press("Escape")
        p.wait_for_function("() => renderClock.state === 'closed'")
        assert not p.locator("dialog").is_visible()
        assert p.request.get(url + "api/me").json()["playback"]["queue"] == ids
        p.get_by_role("button", name="Edit transition").click()
        p.wait_for_function("() => document.querySelectorAll('.join-chart rect').length === 193")
        assert len(waves) == 2, waves  # opening again served memory cache
        p.locator('input[name="join-mode"][value="custom"]').check()
        p.locator("#join-amount").fill("2.5")
        p.get_by_role("button", name="Apply to next transition").click()
        p.wait_for_function("() => !document.querySelector('dialog').open")
        p.reload()
        p.click("#now-info")
        p.get_by_role("button", name="Edit transition").click()
        assert p.input_value("#join-amount") == "2.5"
        p.get_by_role("button", name="Close transition editor").click()
        p.evaluate("starts=[]")
        # Global settings stay Direct, but this explicitly saved adjacent pair
        # enters the actual timed engine. The third pair uses the default.
        p.click("#toggle")
        p.wait_for_function("() => starts.length >= 2")
        first, second = p.evaluate("starts.slice(0,2)")
        assert abs(first[0]+first[2]-second[0]-2.5) < .02, (first, second)
        assert first[1] == second[1] == 0
        assert first[3] == second[3] == 1
        print("Real saved pair overlap:", round(first[0]+first[2]-second[0],3))
        p.wait_for_function(
            "title => document.querySelector('#now-info b').textContent === title",
            arg=tracks[2]["title"],
        )
        # The unedited B→C join is back on the direct media element. A pair
        # override must not silently switch every subsequent track to PCM.
        p.wait_for_function(
            "id => document.querySelector('audio').src.endsWith('/api/stream/'+id)",
            arg=ids[2],
        )
        assert p.evaluate("starts.length") == 2
        p.click("#toggle")
        # A device/media-key queue change during a modal edit must not
        # save its now stale pair or replace the active track.
        p.click("#prev")
        p.click("#toggle")
        p.get_by_role("button", name="Edit transition").click()
        p.evaluate("document.getElementById('next').click()")
        p.locator('input[name="join-mode"][value="custom"]').check()
        p.locator("#join-amount").fill("1.5")
        p.get_by_role("button", name="Apply to next transition").click()
        assert "next song changed" in p.locator("dialog .error").inner_text()
        p.keyboard.press("Escape")
        assert not failures, failures
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        music = root / "music"
        music.mkdir()
        rate = 48000
        time = np.arange(rate*10)/rate
        for name, phase in [("A", .13), ("B", .34), ("C", .1)]:
            # Generated diagnostic pulses, not recordings or reconstructed music.
            signal = .3*np.sin(2*np.pi*90*time)*np.exp(-45*((time-phase)%.5))
            with wave.open(str(music / (name+".wav")), "wb") as file:
                file.setparams((1, 2, rate, 0, "NONE", "NONE"))
                file.writeframes((signal*32767).astype("<i2").tobytes())
        os.environ.update(DATA_DIR=str(root/"data"), MUSIC_DIRS=str(music),
                          SCAN_INTERVAL="600", SETUP_KEY="", SECURE_COOKIE="0")
        async with TestServer(create_app()) as server:
            for _ in range(500):
                if server.app[LIB].status.get("analysis", {}).get("done") == 3:
                    break
                await asyncio.sleep(.02)
            await asyncio.to_thread(exercise, str(server.make_url("/")))


if __name__ == "__main__":
    asyncio.run(main())
