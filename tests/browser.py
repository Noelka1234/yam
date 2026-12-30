"""Run with python -m tests.browser after playwright install chromium."""

import asyncio
import os
import tempfile
import wave
from pathlib import Path

import numpy as np
from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import create_app
from tests import glass, transitions, albums_browser


def fixture(music):
    # Three distinct diagnostic signals, each shared across two albums.
    t = np.arange(8000 * 45) / 8000
    signals = [
        0.04 * np.sin(2 * np.pi * 230 * t),
        0.7 * np.sin(2 * np.pi * 90 * t) * np.exp(-35 * (t % 0.4)),
        0.3 * np.sin(2 * np.pi * 2100 * t),
    ]
    for i, album in enumerate(
        [
            "Tide Pools",
            "Sunset Radio",
            "Outlines",
            "Palm House",
            "Midnight Drive",
            "Soft Focus",
        ]
    ):
        path = (
            music
            / [
                "June Ellis",
                "Glass Lake",
                "The Relays",
                "North",
                "City Limit",
                "Marin",
            ][i]
            / album
        )
        path.mkdir(parents=True)
        for j, song in enumerate(["First Light", "Drifting", "Wildflowers"]):
            with wave.open(str(path / f"{j + 1} - {song}.wav"), "wb") as file:
                file.setparams((1, 2, 8000, 0, "NONE", "NONE"))
                file.writeframes((signals[i % 3] * 32767).astype("<i2").tobytes())


def exercise_editor(p, url, shot):
    def editor():
        p.locator('#people [data-act="settings"]').click()
        p.click('[data-act="customize"]')
        p.wait_for_selector("dialog.customize")

    def fit():
        assert p.evaluate("""() => {
            const dialog = document.querySelector("dialog")
            return dialog.scrollWidth <= dialog.clientWidth && document.documentElement.scrollWidth <= innerWidth
        }""")

    p.set_viewport_size({"width": 1366, "height": 900})
    p.click("#now-info")
    p.wait_for_selector(".listening")
    shot("listening")
    p.go_back()
    p.wait_for_selector(".banner")
    editor()
    p.fill("textarea", "not a CSS rule")
    p.click("#custom-preview")
    p.wait_for_selector(".error:has-text('Check your CSS')")
    p.fill("textarea", "@import 'https://example.invalid';")
    p.click("#custom-preview")
    p.wait_for_selector(".error:has-text('without imports')")
    p.fill("textarea", ":scope { --accent: #c97733; }\n#now b { letter-spacing: 3px; }")
    p.click("#custom-preview")
    p.wait_for_selector(".peek")
    assert (
        p.eval_on_selector("#now b", "el=>getComputedStyle(el).letterSpacing") == "3px"
    )
    assert (
        p.eval_on_selector(
            "#root", "el=>getComputedStyle(el).getPropertyValue('--accent').trim()"
        )
        == "#c97733"
    )
    p.click("#custom-preview")
    assert (
        p.eval_on_selector("#now b", "el=>getComputedStyle(el).letterSpacing") != "3px"
    )
    p.click("[data-tab=js]")
    p.fill("textarea", "document.title = 'unavailable'")
    p.click("#custom-preview")
    p.wait_for_selector(".error:has-text('document')")
    p.fill("textarea", "while (true) {}")
    p.click("#custom-preview")
    p.wait_for_selector(".error:has-text('one-second')")
    p.fill(
        "textarea",
        """if (yam.track) {
  yam.title('Custom ' + yam.track.title)
  yam.caption(yam.page)
  yam.css('#now b { font-style: italic }')
}""",
    )
    fit()
    shot("editor")
    p.set_viewport_size({"width": 375, "height": 812})
    fit()
    shot("mobile-editor")
    p.click("#custom-preview")
    p.wait_for_selector(".peek")
    fit()
    p.click("dialog .primary")
    p.wait_for_selector("dialog", state="hidden")
    p.wait_for_function("() => document.title.startsWith('Custom ')")
    assert (
        p.eval_on_selector("#now b", "el=>getComputedStyle(el).fontStyle") == "italic"
    )
    p.reload()
    p.wait_for_selector("#custom-caption:has-text('home')")
    p.click(".mix-index [data-act=mixes]")
    p.wait_for_selector("#custom-caption:has-text('mixes')")
    other = {"name": "Maya", "password": "another-password"}
    assert p.request.post(url + "api/users", data=other).ok
    assert p.request.post(url + "api/login", data=other).ok
    p.reload()
    p.wait_for_selector(".banner")
    assert p.title() == "Yam"
    assert (
        p.eval_on_selector("#now b", "el=>getComputedStyle(el).letterSpacing") != "3px"
    )
    assert p.request.post(
        url + "api/login", data={"name": "Alex", "password": "temporary-password"}
    ).ok
    p.goto(url + "?safe=1")
    p.wait_for_selector(".banner")
    assert p.title() == "Yam"
    assert (
        p.eval_on_selector("#now b", "el=>getComputedStyle(el).fontStyle") != "italic"
    )
    editor()
    assert "#c97733" in p.input_value("textarea")
    p.click("#custom-reset")
    p.click("#custom-reset")
    p.click("dialog .primary")
    p.wait_for_selector("dialog", state="hidden")
    assert not p.evaluate(
        "Object.keys(localStorage).some(k=>k.startsWith('yam.custom.'))"
    )
    p.set_viewport_size({"width": 1440, "height": 920})
    p.locator('#nav [data-act="songs"]').click()
    p.locator(".row [data-act=play]").first.click()
    p.wait_for_selector("body.playing")
    p.click("#shuffle")
    initial = p.locator("#now b").inner_text()
    with p.expect_response(
        lambda r: r.url.endswith("/api/playback") and r.request.method == "PATCH"
    ):
        p.click("#next")
    p.click("#prev")
    assert p.locator("#now b").inner_text() == initial
    p.click("#shuffle")
    p.click("#repeat")
    p.click("#repeat")
    assert p.locator("#repeat").get_attribute("aria-label") == "Repeat song"
    p.click("#repeat")
    p.locator(".row [data-act=more]").nth(2).click()
    p.click('[data-act="nextInQueue"]')
    p.click('.tools [data-act="queue"]')
    p.wait_for_selector(".row")
    assert p.locator(".row").count() == 19
    track = p.locator(".row").nth(1).get_attribute("data-id")
    p.locator(".row [data-act=more]").nth(1).click()
    p.click('[data-act="downQueue"]')
    assert p.locator(".row").nth(2).get_attribute("data-id") == track
    p.click('[data-act="clearQueue"]')
    p.click("dialog .primary")
    p.wait_for_selector("#toggle:disabled")
    assert p.locator("#seek").get_attribute("aria-valuetext") == "No track loaded"
    p.locator('#nav [data-act="home"]').click()


def exercise(url, music):
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        p = browser.new_page(viewport={"width": 1440, "height": 920})
        p.set_default_timeout(4500)
        errors = []
        p.on("pageerror", lambda error: errors.append(str(error)))
        p.on(
            "response",
            lambda r: (
                errors.append((r.url, r.status))
                if r.status >= 400
                and not (r.url.endswith("/api/users") and r.status == 409)
                else None
            ),
        )
        p.add_init_script("""
          window.effects = []
          window.filters = []
          const makeFilter = AudioContext.prototype.createBiquadFilter
          AudioContext.prototype.createBiquadFilter = function() {
            const filter=makeFilter.call(this)
            filters.push(filter)
            return filter
          }
          document.addEventListener('animationstart', e=>effects.push(e.animationName))
          document.addEventListener('transitionstart', e=>effects.push(e.target.id+':'+e.propertyName))
          const original = Element.prototype.animate
          Element.prototype.animate = function(...args) {
            effects.push('animate:'+this.id+':'+this.className)
            return original.apply(this,args)
          }
        """)

        def click(action):
            p.locator(f'[data-act="{action}"]:visible').first.click()

        def shot(name):
            if os.getenv("SCREENSHOTS"):
                p.wait_for_timeout(500)
                p.screenshot(
                    path=str(Path(os.environ["SCREENSHOTS"]) / (name + ".png"))
                )

        def fit():
            assert p.evaluate("document.documentElement.scrollWidth <= innerWidth")

        def animation(selector, name):
            # Resolve and inspect the live node atomically: playback status
            # replaces .swap during asynchronous media event updates.
            p.wait_for_function(
                """([selector, name]) => {
                    const el = document.querySelector(selector);
                    return el && getComputedStyle(el).animationName.includes(name);
                }""",
                arg=[selector, name],
            )

        p.goto(url)
        p.wait_for_selector("#auth")
        shot("auth")
        p.fill("#auth input[name=name]", "Alex")
        p.fill("#auth input[name=password]", "temporary-password")
        with p.expect_response("**/api/tracks?*") as result:
            p.click("#auth .primary")
        assert result.value.ok
        p.wait_for_selector("body[data-theme=glass] .stack")
        # The legacy interactions below deliberately exercise the original theme.
        assert p.request.put(url + "api/me", data={"theme": "paper"}).ok
        p.reload()
        p.wait_for_selector("body[data-theme=paper] .stack")
        p.wait_for_function(
            """async () => {
                const {analysis} = await (await fetch('/api/scan')).json()
                return analysis.done === 18 && !analysis.failed
            }""",
            polling=200,
            timeout=30000,
        )
        p.wait_for_selector("h1:has-text('Daily mix 01')")
        p.wait_for_selector("#connection", state="hidden")
        assert p.locator('[data-act="selectMix"]').count() == 3
        shot("home")
        animation(".grid", "rise")
        animation(".glow", "drift")
        animation("sup", "pop")
        p.locator(".card").first.hover(position={"x": 30, "y": 30})
        assert p.locator(".card").first.evaluate(
            "el=>el.style.transform.includes('rotateY')"
        )
        assert p.locator(".stack").first.evaluate(
            "el=>getComputedStyle(el,'::before').transform!='none'"
        )
        p.locator(".learn").first.hover()
        p.wait_for_timeout(300)
        assert p.eval_on_selector(
            ".learn",
            "el=>getComputedStyle(el,'::after').transform.startsWith('matrix(1,')",
        )
        assert p.title() == "Yam"
        p.locator(".mix-index button").nth(1).click()
        # The play event sets body.playing before media is decoded and heard.
        # An early skip is meaningful only after an actual listening event
        # has been posted. Wait for that event, rather than a UI intent flag.
        with p.expect_response(
            lambda r: "/api/history/" in r.url and r.request.method == "POST",
            timeout=15000,
        ) as heard:
            click("playMix")
        assert heard.value.ok
        play_id = heard.value.json()["play"]
        p.wait_for_selector("body.playing")
        # A low slider position must attenuate the media, not just its UI.
        p.eval_on_selector("#volume", "el=>{el.value=.1;el.dispatchEvent(new Event('input'))}")
        assert abs(p.evaluate("document.querySelector('audio').volume") - .01) < .000001
        assert p.locator("#volume").input_value() == "0.1"
        assert p.locator("#volume").get_attribute("aria-valuetext") == "10%"
        p.click("#mute")
        assert p.evaluate("document.querySelector('audio').muted")
        assert p.locator("#volume").get_attribute("aria-valuetext") == "Muted, 10% when unmuted"
        p.click("#mute")
        assert p.locator("#volume").input_value() == "0.1"
        assert p.locator("#volume").get_attribute("aria-valuetext") == "10%"
        # The slider percentage is reported, not the squared audio gain.
        p.eval_on_selector("#volume", "el=>{el.value=.5;el.dispatchEvent(new Event('input'))}")
        assert abs(p.evaluate("document.querySelector('audio').volume") - .25) < .000001
        assert p.locator("#volume").get_attribute("aria-valuetext") == "50%"
        p.eval_on_selector("#volume", "el=>{el.value=1;el.dispatchEvent(new Event('input'))}")
        assert p.locator("#volume").get_attribute("aria-valuetext") == "100%"
        # Keyboard seeking updates the readable elapsed/total value.
        p.locator("#seek").focus()
        p.keyboard.press("Home")
        for _ in range(10):
            p.keyboard.press("ArrowRight")
        seek_text = p.locator("#seek").get_attribute("aria-valuetext")
        assert seek_text.endswith(" of 45 seconds") and "second" in seek_text, seek_text
        click("daily")
        assert p.locator(".row").count() == 6
        with p.expect_response(
            lambda r: r.url.endswith(f"/api/history/{play_id}")
            and r.request.method == "PUT",
        ) as skipped:
            p.click("#next")
        assert skipped.value.ok
        assert skipped.value.request.post_data_json["outcome"] == "skip"
        # A track change refreshes the seek value for the new track.
        assert p.locator("#seek").get_attribute("aria-valuetext").endswith(" of 45 seconds")
        click("eq")
        p.click(".presets button:has-text('Bass')")
        p.locator(".bands input").first.press("ArrowUp")
        shot("eq")
        p.wait_for_timeout(200)
        assert p.evaluate("""() => {
          const gain=new Float32Array(2)
          const frequencies=new Float32Array([32,1000])
          filters[0].getFrequencyResponse(frequencies,gain,new Float32Array(2))
          return filters.length===10 && gain[0]>2 && gain[1]<1.1
        }""")
        p.click("dialog .primary")
        p.wait_for_selector("#equalizer[aria-pressed=true]")
        click("mixes")
        p.wait_for_selector(".mix-row:has-text('On Rotation')")
        assert p.locator("[data-act=openMix][data-group=moods]").count() == 3
        shot("mixes")
        fit()
        p.locator('[data-act=openMix]:has-text("Workout")').click()
        p.wait_for_selector("h1:has-text('Workout')")
        seed = p.locator(".row").first.get_attribute("data-id")
        click("more")
        p.wait_for_selector("#menu p:has-text('energy')")
        click("radio")
        p.wait_for_selector("h1:has-text('Song Radio')")
        assert "Similar sound" in p.locator(".collection").inner_text()
        assert p.locator(".row").count() >= 4
        assert not p.locator(f'.row[data-id="{seed}"]').count()
        click("play")
        p.wait_for_selector("body.playing")
        click("home")
        p.wait_for_selector(".stack")
        click("playAlbum")
        p.wait_for_selector("sup:has-text('3')")
        click("mix")
        p.wait_for_selector("body.playing")
        animation("#play-status", "sweep")
        animation(".swap", "rise")
        # Track text now animates only on a real track identity change.
        # The dedicated track_animation_browser test checks skips, natural
        # endings, and absence of animation on same-track redraws.
        assert p.locator("#now .now-copy b").inner_text()
        p.click("#mute")
        p.wait_for_selector("#mute[aria-label=Unmute]")
        animation("#mute svg", "flip")
        p.click("#mute")
        # An acknowledged like refreshes the Home mixes without replacing the active queue.
        p.wait_for_timeout(850)
        now = p.locator("#now b").inner_text()
        queue_size = p.locator(".tools [data-act=queue] sup").inner_text()
        with p.expect_response(lambda r: r.url.endswith("/api/mixes") and r.ok):
            click("like")
            p.wait_for_selector("[data-act=like][aria-pressed=true]")
            animation("[data-act=like][aria-pressed=true] svg", "pop")
        assert p.locator("#now b").inner_text() == now
        assert p.locator(".tools [data-act=queue] sup").inner_text() == queue_size
        click("more")
        animation("#menu", "morph")
        p.wait_for_function("() => window.effects.includes('morph')")
        click("choose")
        p.fill("dialog input", "Road trip")
        p.click("dialog .primary")
        p.wait_for_selector(".collection")
        p.wait_for_selector(".confetti", state="attached")
        p.wait_for_selector("#toast.open path")
        shot("playlist")
        click("quick")
        p.wait_for_selector(".expanded")
        assert p.eval_on_selector(
            ".blob", "el=>getComputedStyle(el).filter.includes('goo')"
        )
        p.locator(".quick [data-act=scan]").click()
        p.wait_for_selector("#toast:has-text('Scan complete')")
        p.fill("#query", "glass")
        assert p.locator(".row").count() == 3
        p.select_option("#library-sort", "title")
        titles = p.locator(".row .song b").all_text_contents()
        assert len(titles) == 3 and titles == sorted(titles, key=str.casefold)
        p.select_option("#library-sort", "default")
        p.select_option("#library-genre", "missing")
        assert p.locator(".row").count() == 3
        p.select_option("#library-genre", "")
        p.evaluate("document.activeElement.blur()")
        p.keyboard.press("/")
        assert p.locator("#query").evaluate("el => el === document.activeElement")
        click("clear")
        p.wait_for_selector(".banner")
        click("settings")
        click("user")
        p.fill("dialog input[name=name]", "Alex")
        p.fill("dialog input[name=password]", "test-passphrase")
        p.click("dialog .primary")
        p.wait_for_selector(".shake")
        p.fill("dialog input[name=name]", "Jamie")
        p.click("dialog .primary")
        p.wait_for_selector("#people .avatars span:nth-child(2)")
        p.hover("#people .avatars")
        p.wait_for_timeout(320)
        assert p.eval_on_selector(
            "#people .avatars span", "el=>getComputedStyle(el).transform!='none'"
        )
        p.click(".box")
        assert p.is_checked("#convert")
        p.wait_for_timeout(400)
        assert p.eval_on_selector(
            ".box path", "el=>getComputedStyle(el).strokeDashoffset=='0px'"
        )
        p.click(".box")
        p.click("[data-theme=lagoon]")
        p.wait_for_selector("body[data-theme=lagoon]")
        p.locator("#nav [data-act=home]").click()
        p.set_viewport_size({"width": 390, "height": 844})
        shot("mobile")
        p.locator("#people .avatars").click()
        p.wait_for_selector("h1:has-text('Profiles & settings')")
        fit()
        p.go_back()
        p.wait_for_selector(".banner")
        click("eq")
        shot("mobile-eq")
        assert p.locator(".bands input").first.input_value() == "7"
        p.click(".bypass")
        p.click("dialog [data-act=dismiss]")
        fit()
        effects = p.evaluate("window.effects")
        for effect in [
            "sweep",
            "rise",
            "drift",
            "pop",
            "shake",
            "morph",
            "flip",
            "toast:opacity",
            "animate:query:",
            "animate::spark",
            "animate::confetti",
        ]:
            assert effect in effects, (effect, effects)
        p.emulate_media(reduced_motion="reduce")
        animation(".grid", "none")
        p.locator(".mix-index [data-act=mixes]").click()
        p.wait_for_selector(".mix-section")
        shot("mobile-mixes")
        fit()
        p.locator('[data-act=openMix]:has-text("Focus")').click()
        p.wait_for_selector("h1:has-text('Focus')")
        fit()
        click("queue")
        fit()
        p.reload()
        p.wait_for_selector("#now b")
        p.wait_for_selector("#equalizer[aria-pressed=true]")
        assert p.locator("#now b").inner_text() != "Nothing playing"
        assert p.evaluate("navigator.serviceWorker.ready.then(r=>!!r.active)")
        exercise_editor(p, url, shot)
        # Simulate browsers whose native media volume property ignores writes.
        fallback_context = browser.new_context(storage_state=p.context.storage_state(), service_workers="block")
        fallback = fallback_context.new_page()
        fallback.add_init_script("""
          Object.defineProperty(HTMLMediaElement.prototype, 'volume', {
            get() { return 1 }, set(_) {}, configurable: true
          })
          const connect = MediaElementAudioSourceNode.prototype.connect
          MediaElementAudioSourceNode.prototype.connect = function(node) {
            window.mediaVolumeGain = node
            return connect.apply(this, arguments)
          }
        """)
        fallback.goto(url)
        fallback.wait_for_selector("#volume", state="attached")
        fallback.eval_on_selector("#volume", "el=>{el.value=.1;el.dispatchEvent(new Event('input'))}")
        assert fallback.evaluate("document.querySelector('audio').volume") == 1
        fallback.wait_for_function("() => Math.abs(mediaVolumeGain.gain.value - .01) < .000001")
        assert fallback.locator("#volume").input_value() == "0.1"
        fallback_context.close()
        for f in music.rglob("*.wav"):
            f.unlink()
        p.wait_for_selector("text=Your library is empty", timeout=7000)
        shot("empty")
        assert not errors, errors
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        music = root / "music"
        fixture(music)
        os.environ.update(
            DATA_DIR=str(root / "data"),
            MUSIC_DIRS=str(music),
            SCAN_INTERVAL="2",
            SETUP_KEY="",
            SECURE_COOKIE="0",
        )
        async with TestServer(create_app()) as server:
            await asyncio.to_thread(exercise, str(server.make_url("/")), music)
    await transitions.main()
    await glass.main()
    await albums_browser.main()


if __name__ == "__main__":
    asyncio.run(main())
