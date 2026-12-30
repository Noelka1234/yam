"""Measure browser playback against a private collection of diagnostic signals."""

import asyncio
import os
import subprocess
import tempfile
import wave
from pathlib import Path

import numpy as np
from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import DB, LIB, create_app


# Observe the real render graph without changing Yam. Capture the post-EQ
# output in 512-frame blocks and log the requested sample boundaries.
PROBE = """
window.starts = []
window.samples = []
const start = AudioBufferSourceNode.prototype.start
AudioBufferSourceNode.prototype.start = function(at, offset, duration) {
  const hz = this.context.sampleRate
  starts.push([at, offset, duration, this.buffer.length, hz])
  return start.apply(this, arguments)
}
const connect = AudioNode.prototype.connect
AudioNode.prototype.connect = function(to) {
  if (to === this.context.destination && this instanceof BiquadFilterNode) {
    const probe = this.context.createScriptProcessor(512, 2, 1)
    window.probe = probe
    probe.onaudioprocess = e => {
      const channels = [0,1].map(i => {
        let power = 0
        for (const x of e.inputBuffer.getChannelData(i)) power += x*x
        return Math.sqrt(power/512)
      })
      samples.push(channels)
    }
    connect.call(this, probe)
    connect.call(probe, to)
  }
  return connect.apply(this, arguments)
}
"""


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        p = browser.new_page(service_workers="block")
        p.set_default_timeout(10000)
        p.add_init_script(PROBE)
        errors = []
        p.on("pageerror", lambda err: errors.append(str(err)))
        assert p.request.post(
            url + "api/setup", data={"name": "Test", "password": "test-profile", "key": "private-fixture-key"}
        ).ok
        assert p.request.put(
            url + "api/me",
            data={"eq": {"enabled": True, "bands": [0, 0, 0, 0, 3, 0, 0, 0, 0, 0]}},
        ).ok
        p.goto(url)
        p.wait_for_selector("#equalizer[aria-pressed=true]")

        def settings(mode, mp3=False):
            p.click('#people [data-act="settings"]')
            p.select_option("#transition", mode)
            if p.is_checked("#convert") != mp3:
                p.click(".box")
            if mode == "crossfade":
                p.eval_on_selector(
                    "#fade",
                    """el => {
                  el.value = 1
                  el.dispatchEvent(new Event('input'))
                  el.dispatchEvent(new Event('change'))
                }""",
                )
                assert p.inner_text("#fade-setting output") == "1 s"

        def play(index=0):
            p.click('#nav [data-act="songs"]')
            p.select_option("#library-sort", "title")
            p.locator(".row [data-act=play]").nth(index).click()
            p.wait_for_selector("body.playing")

        def reset():
            p.evaluate("() => { starts.length = 0; samples.length = 0 }")

        for mode, mp3 in [("gapless", False), ("crossfade", True)]:
            settings(mode, mp3)
            reset()
            play()
            p.wait_for_function("() => starts.length >= 2")
            first, second = p.evaluate("starts.slice(0,2)")
            delay = 1 if mp3 else 0
            assert abs(first[0] + first[2] - second[0] - delay) * first[4] < 0.01, (
                first,
                second,
            )
            assert abs(first[2] - 3) < 1 / first[4], first
            p.wait_for_selector('#now b:has-text("B signal")')
            if mp3:
                # A pause freezes both decks, even if the EQ opens.
                p.click("#toggle")
                p.wait_for_function("() => probe.context.state === 'suspended'")
                frozen = p.evaluate("probe.context.currentTime")
                p.click("#equalizer")
                p.click('dialog [data-act="dismiss"]')
                assert p.evaluate("probe.context.currentTime") == frozen
                p.click("#toggle")
            p.wait_for_function("() => samples.some(([l,r]) => l < .01 && r > .06)")
            if mp3:
                # The outgoing song remains active until its actual end.
                p.wait_for_function(
                    "() => probe.context.currentTime > starts[0][0]+starts[0][2]+0.1"
                )
            p.click("#toggle")
            samples = np.array(p.evaluate("samples"))
            left = np.flatnonzero(samples[:, 0] > 0.06)
            right = np.flatnonzero(samples[:, 1] > 0.06)
            assert left.size and right.size
            total = samples[left[0] : right[-1] + 1].sum(axis=1)
            assert np.min(total) > 0.04, (mode, np.min(total))
            both = np.sum((samples[:, 0] > 0.025) & (samples[:, 1] > 0.025))
            if mp3:
                assert both > 35, both
            else:
                assert both < 3, both
            print(
                mode,
                "join verified",
                first,
                second,
                "overlap blocks",
                int(both),
                flush=True,
            )
            p.wait_for_selector("body:not(.playing)")
        p.reload()
        p.click('#people [data-act="settings"]')
        assert p.input_value("#transition") == "crossfade"
        assert p.input_value("#fade") == "1"
        assert p.is_checked("#convert")

        def screenshot(name):
            if os.getenv("SCREENSHOTS"):
                p.wait_for_timeout(400)  # Responsive sidebar finishes closing.
                p.eval_on_selector(
                    "#transition",
                    "el=>el.scrollIntoView({block:'center', behavior:'instant'})",
                )
                p.screenshot(path=str(Path(os.environ["SCREENSHOTS"]) / name))

        screenshot("transitions.png")
        p.set_viewport_size({"width": 360, "height": 740})
        screenshot("transitions-mobile.png")
        assert p.evaluate("document.documentElement.scrollWidth <= innerWidth")
        p.set_viewport_size({"width": 1260, "height": 860})
        settings("gapless")
        reset()
        play()
        p.wait_for_function("() => starts.length >= 2")
        p.click("#repeat")
        p.click("#repeat")
        p.wait_for_function("() => starts.length >= 3")
        p.wait_for_function("() => probe.context.currentTime > starts[2][0]+0.12")
        assert "A signal" in p.inner_text("#now b")
        p.click("#repeat")
        p.click("#shuffle")
        p.click("#now-info")
        next_title = p.inner_text(".glass-next b")
        p.wait_for_selector(f'#now b:has-text("{next_title}")')
        p.click("#shuffle")
        p.click("#toggle")
        reset()
        play(2)
        p.eval_on_selector(
            "#seek",
            """el => {
            el.value = 15
            el.dispatchEvent(new Event('change'))
        }""",
        )
        p.wait_for_function("() => starts.some(s=>s[1]===15) && starts.at(-1)[1]===1")
        last = p.evaluate("starts.slice(-2)")
        assert abs(last[0][0] + last[0][2] - last[1][0]) < 1e-8, last
        p.wait_for_selector("body:not(.playing)")
        assert "C signal" in p.inner_text("#now b")
        # A queued B was already decoded. Play Next must cancel that source,
        # schedule C instead, and retain B and the second copy of C.
        reset()
        play()
        p.wait_for_function("() => starts.length === 2")
        p.locator(".row [data-act=more]").nth(2).click()
        p.click('[data-act="nextInQueue"]')
        p.wait_for_selector('#now b:has-text("C signal")')
        p.click("#toggle")
        p.click('.tools [data-act="queue"]')
        assert p.locator("#up-next .row .song b").all_text_contents() == [
            "A signal",
            "C signal",
            "B signal",
            "C signal",
        ]
        # Wrap to the first song from the last position in Repeat queue.
        p.click("#repeat")
        play(2)
        p.eval_on_selector(
            "#seek",
            """el => {
            el.value = 16
            el.dispatchEvent(new Event('change'))
        }""",
        )
        p.wait_for_selector('#now b:has-text("A signal")')
        p.click("#toggle")
        p.click("#repeat")
        # A failed active window must retry through the range-based player.
        p.route("**/api/stream/*?part=*", lambda route: route.fulfill(status=503))
        play()
        p.wait_for_function("() => !document.querySelector('audio').paused")
        assert "A signal" in p.inner_text("#now b")
        p.click("#toggle")
        assert not errors, errors
        browser.close()


def exercise_preload(url):
    """Interrupt original downloads and test the HTML media fallback."""
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        for precise in (True, False):
            p = browser.new_page(service_workers="block")
            p.set_default_timeout(10000)
            errors = []
            p.on("pageerror", lambda e: errors.append(str(e)))
            streams = []

            def intercept(route):
                streams.append(route.request.url)
                if precise and len(streams) == 1:
                    route.abort("connectionreset")
                else:
                    route.continue_()

            p.add_init_script(
                PROBE
                if precise
                else """
                window.AudioContext = window.webkitAudioContext = undefined
                window.decks = []
                const Media = Audio
                window.Audio = class extends Media {
                    constructor(){ super(); decks.push(this) }
                }
            """
            )
            assert p.request.post(
                url + "api/" + ("setup" if precise else "login"),
                data={"name": "Test", "password": "test-profile", "key": "private-fixture-key"},
            ).ok
            ids = [
                t["id"]
                for t in sorted(
                    p.request.get(url + "api/tracks").json(), key=lambda t: t["title"]
                )
            ]
            assert p.request.put(
                url + "api/me",
                data={"playback": {"queue": ids, "position": 0, "index": 0}},
            ).ok
            p.goto(url)
            p.click('#people [data-act="settings"]')
            p.select_option("#transition", "crossfade")
            p.eval_on_selector(
                "#fade", "e=>{e.value=1;e.dispatchEvent(new Event('change'))}"
            )
            p.route("**/api/stream/**", intercept)
            p.click("#toggle")
            if precise:
                p.wait_for_function("() => starts.length===2")
                assert len(streams) == 3 and streams[0] == streams[1], streams
                assert all("?" not in s for s in streams), streams
                p.context.set_offline(True)
                p.wait_for_selector('#now b:has-text("B signal")')
                p.wait_for_function("() => samples.some(([l,r])=>l>.02 && r>.02)")
                p.context.set_offline(False)
            else:
                p.wait_for_function(
                    "() => decks.filter(d=>!d.paused && d.volume>0 && d.volume<1).length===2"
                )
                p.click("#toggle")
                assert p.evaluate("decks.every(d=>d.paused)")
                p.click("#toggle")
                p.wait_for_selector('#now b:has-text("B signal")')
                p.click("#repeat")
                p.click("#repeat")
                p.select_option("#transition", "gapless")
                p.wait_for_function(
                    "() => decks.length>=3 && decks.at(-1).readyState>=2"
                )
                assert p.evaluate("decks.at(-1).src===decks[1].src")
                p.wait_for_function("() => !decks.at(-1).paused || decks.length>3")
                assert "B signal" in p.inner_text("#now b")
            p.click("#toggle")
            assert not errors, errors
            p.context.close()
        browser.close()


async def preload():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        music = root / "music"
        music.mkdir()
        for side, name in enumerate(("A", "B")):
            signal = "0.25*sin(2*PI*440*t)"
            channels = f"{signal}|0" if side == 0 else f"0|{signal}"
            subprocess.run(
                [
                    "ffmpeg",
                    "-loglevel",
                    "error",
                    "-f",
                    "lavfi",
                    "-i",
                    f"aevalsrc={channels}:s=48000:d=3",
                    str(music / f"{name} signal.flac"),
                ],
                check=True,
            )
        os.environ.update(
            DATA_DIR=str(root / "data"),
            MUSIC_DIRS=str(music),
            SCAN_INTERVAL="300",
            SETUP_KEY="private-fixture-key",
            SECURE_COOKIE="0",
        )
        async with TestServer(create_app()) as server:
            async with asyncio.timeout(30):
                while server.app[LIB].status["analysis"]["done"] < 2:
                    await asyncio.sleep(0.05)
            await asyncio.to_thread(exercise_preload, str(server.make_url("/")))


async def main():
    await preload()
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        music = root / "music"
        music.mkdir()
        for name, rate, length, side in [
            ("A", 44100, 3, 0),
            ("B", 48000, 3, 1),
            ("C", 32000, 17, 0),
        ]:
            values = np.zeros((rate * length, 2), dtype="<i2")
            values[:, side] = 9000 * np.sin(
                2 * np.pi * 440 * np.arange(len(values)) / rate
            )
            with wave.open(str(music / f"{name} signal.wav"), "wb") as target:
                target.setparams((2, 2, rate, 0, "NONE", "NONE"))
                target.writeframes(values.tobytes())
        os.environ.update(
            DATA_DIR=str(root / "data"),
            MUSIC_DIRS=str(music),
            SCAN_INTERVAL="300",
            SETUP_KEY="private-fixture-key",
            SECURE_COOKIE="0",
        )
        async with TestServer(create_app()) as server:
            async with asyncio.timeout(30):
                while server.app[LIB].status["analysis"]["done"] < 3:
                    await asyncio.sleep(0.05)
            await asyncio.to_thread(exercise, str(server.make_url("/")))
            outcomes = [
                r[0]
                for r in server.app[DB].execute(
                    "SELECT outcome FROM history ORDER BY rowid"
                )
            ]
            # Starting the second run manually skips B. Reloading after it
            # pauses B has no outcome. Lookahead never creates a play.
            assert outcomes[:4] == ["finish", "skip", "finish", None], outcomes


if __name__ == "__main__":
    asyncio.run(main())
