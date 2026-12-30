"""Verify actual queue Auto controls and fixed list overlap in Chromium."""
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
        p.set_default_timeout(12000)
        errors = []
        p.on("pageerror", lambda error: errors.append(str(error)))
        assert p.request.post(url + "api/setup", data={"name": "Smart controls", "password": "temporary-password", "key": "private-fixture-key"}).ok
        tracks = sorted(p.request.get(url + "api/tracks").json(), key=lambda t: t["title"])
        ids = [t["id"] for t in tracks]
        assert p.request.put(url + "api/me", data={"playback": {"queue": ids, "position": 0, "index": 0}}).ok
        p.goto(url)
        p.click('#people [data-act="settings"]')
        assert p.locator('#smart-strength').count() == 0
        p.click('#now-info')
        p.click('[data-act=transitionEditor]')
        p.check('[name=join-mode][value=smart]')
        assert p.input_value("#smart-strength") == "balanced"
        assert p.input_value("#smart-cap") == "6"

        def choose(strength, cap):
            if not p.is_visible("dialog"):
                p.click('[data-act=transitionEditor]')
            p.select_option("#smart-strength", strength)
            p.eval_on_selector("#smart-cap", f"e=>{{e.value={cap};e.dispatchEvent(new Event('input'));e.dispatchEvent(new Event('change'))}}")

            p.click('.transition-editor [type=submit]')

        def measured():
            # The real player schedules both decoded diagnostic tracks; no
            # synthetic overlap report is injected into the app.
            p.evaluate("starts=[]")
            p.click("#toggle")
            p.wait_for_function("() => starts.length >= 2")
            first, second = p.evaluate("starts.slice(0,2)")
            assert first[1] == second[1] == 0 and first[3] == second[3] == 1
            overlap = first[0]+first[2]-second[0]
            p.click("#toggle")
            p.wait_for_function("() => renderClock.state === 'suspended'")
            p.eval_on_selector("#seek", "e=>{e.value=0;e.dispatchEvent(new Event('change'))}")
            return overlap

        choose("gentle", 10)
        assert abs(measured() - 1) < .02
        choose("strong", 10)
        # Compatible diagnostic pulse grids permit longer overlap; optional
        # phase refinement can shift it by one beat in either direction.
        strong = measured()
        assert 3.5 <= strong <= 4.5, strong
        choose("strong", 1)
        p.reload()
        p.click('#people [data-act="settings"]')
        p.click('#now-info')
        p.click('[data-act=transitionEditor]')
        assert p.input_value("#smart-strength") == "strong"
        assert p.input_value("#smart-cap") == "1"
        p.click("#join-close")
        assert abs(measured() - 1) < .02
        p.get_by_role("button", name="Edit transition").click()
        p.locator('input[name="join-mode"][value="smart"]').check()
        assert "1.00 s" in p.locator("#join-result").inner_text()  # Auto retains the queue cap
        p.locator('input[name="join-mode"][value="custom"]').check()
        p.locator("#join-amount").fill("2.5")
        p.get_by_role("button", name="Apply to entire queue").click()
        assert abs(measured() - 2.5) < .02  # fixed overlaps ignore the Auto cap
        print("Smart settings actual overlaps: Gentle 1s, Strong", round(strong,3), "s, cap 1s, fixed list 2.5s")
        assert not errors, errors
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        music = root / "music"
        music.mkdir()
        rate = 48000
        time = np.arange(rate*12)/rate
        for name, phase in [("A", .13), ("B", .34)]:
            # Generated diagnostic pulses only.
            signal = .3*np.sin(2*np.pi*90*time)*np.exp(-45*((time-phase)%.5))
            with wave.open(str(music / (name+".wav")), "wb") as file:
                file.setparams((1, 2, rate, 0, "NONE", "NONE"))
                file.writeframes((signal*32767).astype("<i2").tobytes())
        os.environ.update(DATA_DIR=str(root/"data"), MUSIC_DIRS=str(music),
                          SCAN_INTERVAL="600", SETUP_KEY="private-fixture-key", SECURE_COOKIE="0")
        async with TestServer(create_app()) as server:
            for _ in range(500):
                if server.app[LIB].status.get("analysis", {}).get("done") == 2:
                    break
                await asyncio.sleep(.02)
            await asyncio.to_thread(exercise, str(server.make_url("/")))


if __name__ == "__main__":
    asyncio.run(main())
