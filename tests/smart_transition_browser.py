"""Measure Smart transitions in Yam's actual web playback scheduler.

Run: python -m tests.smart_transition_browser
"""
import asyncio
import os
import tempfile
import wave
from pathlib import Path

import numpy as np
from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import LIB, create_app


PROBE = """
window.starts = [];
window.trackMotion = [];
document.addEventListener('animationstart', event => {
  if (event.animationName.startsWith('track-')) trackMotion.push(event.animationName);
});
const start = AudioBufferSourceNode.prototype.start;
AudioBufferSourceNode.prototype.start = function(at, offset, duration) {
  window.renderClock = this.context;
  starts.push([at, offset, duration, this.playbackRate.value, this.context.sampleRate]);
  return start.apply(this, arguments);
};
"""


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("CHROMIUM"))
        p = browser.new_page(viewport={"width": 1366, "height": 850}, service_workers="block")
        p.add_init_script(PROBE)
        p.set_default_timeout(12000)
        errors = []
        p.on("pageerror", lambda error: errors.append(str(error)))
        calls = []
        p.on("request", lambda request: calls.append(request.url) if "/api/stream/" in request.url else None)
        assert p.request.post(url + "api/setup", data={
            "name": "Smart test", "password": "temporary-password", "key": "private-fixture-key"}).ok
        tracks = sorted(p.request.get(url + "api/tracks").json(), key=lambda t: t["title"])
        a, b, c = tracks
        assert abs(a["bpm"] - 120) < 1 and abs(b["bpm"] - 120) < 1
        assert min(a["pulse"], b["pulse"]) >= .25 and c["bpm"] is None
        print("Cached pulse estimates:", [(song["bpm"], song["pulse"]) for song in tracks], flush=True)
        assert p.request.put(url + "api/me", data={
            "playback": {"queue": [song["id"] for song in tracks], "position": 0, "index": 0},
        }).ok
        p.goto(url)
        p.wait_for_selector("#now-info b")
        p.click('#people [data-act="settings"]')
        assert p.locator('#transition option[value=smart]').count() == 0
        p.click('#now-info')
        p.click('[data-act=transitionEditor]')
        p.check('[name=join-mode][value=smart]')
        p.click('.transition-editor [type=submit]')
        p.reload()
        p.click("#now-info")
        p.click('[data-act=transitionEditor]')
        assert p.is_checked('[name=join-mode][value=smart]')
        p.click('#join-close')
        p.wait_for_function("() => !document.querySelector('dialog').open")
        p.wait_for_timeout(250)
        calls.clear()

        # Start actual timed playback. The two 10s WAVs require exactly their
        # normal single PCM-window decode each. No analysis endpoint is called.
        p.click("#toggle")
        p.wait_for_function("() => starts.length >= 2")
        first, second = p.evaluate("starts.slice(0,2)")
        assert len(calls) == 2, calls
        assert all("/api/stream/" in call and "part=0" in call for call in calls)
        actual = first[0] + first[2] - second[0]
        if abs(actual - 2.21) >= .045:
            # An unusually busy or cold browser can hit the bounded phase
            # measurement deadline and correctly choose the 2s adaptive fade.
            # Retry once now that the real graph and planner have warmed.
            assert abs(actual - 2) < .02, actual
            p.click("#toggle")
            p.wait_for_function("() => renderClock.state === 'suspended'")
            p.eval_on_selector("#seek", "e=>{e.value=0;e.dispatchEvent(new Event('change'))}")
            p.evaluate("starts = []")
            calls.clear()
            p.click("#toggle")
            p.wait_for_function("() => starts.length >= 2")
            first, second = p.evaluate("starts.slice(0,2)")
            actual = first[0] + first[2] - second[0]
            assert len(calls) == 2, calls
        # Phase offset of the pulses was intentionally changed from 0.13s
        # to 0.34s. A 2.21s overlap aligns the two 120bpm click grids.
        assert abs(actual - 2.21) < .045, (first, second, actual)
        assert abs(first[2] - 10) < 1 / first[4]
        assert abs(second[2] - 10) < 1 / second[4]
        assert first[1] == second[1] == 0 and first[3] == second[3] == 1
        print("Real Web Audio phase-adjusted overlap:", round(actual, 4), "seconds", flush=True)

        # Let the automatic join cross, then pause while both decks overlap.
        p.wait_for_selector(".listening")
        p.wait_for_function("name => document.querySelector('#now-info b').textContent === name", arg=b["title"])
        p.click("#toggle")
        p.wait_for_function("() => renderClock.state === 'suspended'")
        frozen = p.evaluate("renderClock.currentTime")
        p.wait_for_timeout(300)
        assert p.evaluate("renderClock.currentTime") == frozen
        p.click("#toggle")
        p.wait_for_function("() => renderClock.state === 'running'")
        p.wait_for_function("() => starts.length >= 3")
        third = p.evaluate("starts[2]")
        # C is silent and has no reliable pulse. Use a gentle one-second fade.
        assert abs(second[0] + second[2] - third[0] - 1) < .0001
        assert third[1] == 0 and third[2] == 10 and third[3] == 1
        assert len(calls) == 3, calls
        print("Missing-rhythm fallback overlap: 1 second", flush=True)
        # A manual next remains immediate and does not wait for the planned join.
        p.emulate_media(reduced_motion="reduce")
        p.evaluate("trackMotion = []")
        p.click("#next")
        p.wait_for_function("name => document.querySelector('#now-info b').textContent === name", arg=c["title"])
        p.wait_for_timeout(350)
        assert p.evaluate("trackMotion.length") == 0
        assert p.locator("#toggle").is_enabled()
        p.click("#toggle")
        assert not errors, errors
        p.context.close()

        # Browser without Web Audio keeps the adaptive fade on two media
        # elements, but never claims measured onset alignment.
        q = browser.new_page(service_workers="block")
        q.add_init_script("""
          window.AudioContext = window.webkitAudioContext = undefined;
          window.decks = [];
          const Media = Audio;
          window.Audio = class extends Media {
            constructor(){ super(); decks.push(this); }
          };
        """)
        q.set_default_timeout(15000)
        assert q.request.post(url + "api/login", data={
            "name": "Smart test", "password": "temporary-password",
        }).ok
        assert q.request.put(url + "api/me", data={
            "playback": {"queue": [a["id"], b["id"]], "position": 0, "index": 0},
        }).ok
        q.goto(url)
        q.click('#people [data-act="settings"]')
        q.click('#now-info')
        q.click('[data-act=transitionEditor]')
        q.check('[name=join-mode][value=smart]')
        q.click('.transition-editor [type=submit]')
        q.click("#toggle")
        q.wait_for_function("() => decks.length === 2 && decks[1].readyState >= 3")
        q.evaluate("decks[0].currentTime = 8.5")
        q.wait_for_function("() => decks.filter(d=>!d.paused && d.volume>0 && d.volume<1).length===2")
        q.click("#toggle")
        assert q.evaluate("decks.every(d=>d.paused)")
        q.click("#toggle")
        q.wait_for_function("name => document.querySelector('#now-info b').textContent === name", arg=b["title"])
        q.click("#toggle")
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        music = root / "music"
        music.mkdir()
        rate = 48000
        time = np.arange(rate * 10) / rate
        for name, phase in [("A", .13), ("B", .34), ("C", None)]:
            # Percussive diagnostics with a known phase, and one silent source.
            if phase is None:
                signal = np.zeros_like(time)
            else:
                t = time - phase
                signal = .7 * np.sin(2 * np.pi * 90 * t) * np.exp(-45 * (t % .5))
                signal[t < 0] = 0
            values = np.column_stack((signal, signal))
            with wave.open(str(music / f"{name} signal.wav"), "wb") as file:
                file.setparams((2, 2, rate, 0, "NONE", "NONE"))
                file.writeframes((values * 32767).astype("<i2").tobytes())
        os.environ.update(DATA_DIR=str(root / "data"), MUSIC_DIRS=str(music),
                          SCAN_INTERVAL="600", SETUP_KEY="private-fixture-key", SECURE_COOKIE="0")
        async with TestServer(create_app()) as server:
            async with asyncio.timeout(30):
                while server.app[LIB].status["analysis"]["done"] < 3:
                    await asyncio.sleep(.05)
            await asyncio.to_thread(exercise, str(server.make_url("/")))
    print("Smart transitions: measured join, original speed and samples, fallback, pause/resume, skip, reduced motion and media fallback passed.")


if __name__ == "__main__":
    asyncio.run(main())
