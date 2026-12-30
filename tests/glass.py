"""Glass on a private server, including extremes of cover luminance."""

import asyncio
import os
import struct
import tempfile
import zlib
from pathlib import Path

from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import DB, LIB, create_app


def patch(value):
    """Single opaque pixel, black or white. No artwork files in the repo."""

    def chunk(key, data):
        return (
            struct.pack(">I", len(data))
            + key
            + data
            + struct.pack(">I", zlib.crc32(key + data))
        )

    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(bytes([0, value, value, value])))
        + chunk(b"IEND", b"")
    )


def exercise(url):
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        p = browser.new_page(
            color_scheme="dark", viewport={"width": 1366, "height": 850}
        )
        p.set_default_timeout(7000)
        errors = []
        p.on("pageerror", lambda e: errors.append(str(e)))
        assert p.request.post(
            url + "api/setup", data={"name": "Test", "password": "isolated-pass", "key": "private-fixture-key"}
        ).ok

        def profile():
            return p.request.get(url + "api/me").json()

        def shot(name):
            if os.getenv("SCREENSHOTS"):
                p.wait_for_timeout(350)
                p.screenshot(path=str(Path(os.environ["SCREENSHOTS"]) / ("glass-" + name + ".png")))

        def settings():
            p.click('#people [data-act="settings"]')

        def fit():
            assert p.evaluate("document.documentElement.scrollWidth <= innerWidth")
            assert p.evaluate("""() => [...document.querySelectorAll('footer button')].every(b => {
                 const r=b.getBoundingClientRect()
                 return !r.width || (r.x>=0 && r.right<=innerWidth && r.bottom<=innerHeight)
            })""")

        def select(theme):
            p.click(f'[data-glass-mode="{theme}"]')

        def save():
            with p.expect_response(
                lambda r: r.url.endswith("/api/me") and r.request.method == "PUT"
            ) as res:
                p.click("#preview-actions [data-act=saveTheme]")
            assert res.value.ok
            p.wait_for_selector("#preview-actions", state="hidden")

        ids = [t["id"] for t in p.request.get(url + "api/tracks").json()]
        assert p.request.put(
            url + "api/me", data={"playback": {"queue": ids, "position": 1, "index": 0}}
        ).ok
        assert (
            p.request.put(url + "api/me", data={"theme": "glass-invalid"}).status == 400
        )
        assert profile()["theme"] == "glass"
        p.goto(url)
        p.wait_for_selector("body[data-glass=dark]")
        p.wait_for_selector('.hero-text h1')
        assert 'MADE FOR YOU' not in p.locator('.hero-text').inner_text()
        p.wait_for_selector('.hero-text .primary')
        assert p.evaluate("""() => {
            if (!CSS.supports('backdrop-filter', 'blur(1px)')) return true
            const button = getComputedStyle(document.querySelector('.hero-text .primary'))
            const alpha = parseFloat(button.backgroundColor.split(',').pop())
            return alpha > 0 && alpha < .25 && button.backgroundImage !== 'none'
        }""")
        shot("home")
        p.locator('#query').focus()
        assert p.eval_on_selector('#query', 'el=>getComputedStyle(el).outlineStyle') == 'none'
        assert p.evaluate("""() => {
            const style = getComputedStyle(document.querySelector('header .search'))
            return style.outlineStyle === 'none' && style.boxShadow !== 'none'
        }""")
        shot("search-focus")
        assert p.evaluate("""() => {
            const plus = document.querySelector('header .quick button:first-of-type').getBoundingClientRect()
            const profile = document.querySelector('header .avatars span').getBoundingClientRect()
            return Math.abs(plus.width - profile.width) < 1 && Math.abs(plus.height - profile.height) < 1
        }""")
        p.click('header [data-act="quick"]')
        p.wait_for_selector('header .quick.expanded')
        assert p.eval_on_selector('header .quick .blob', 'el=>getComputedStyle(el).display') == 'none'
        p.wait_for_function("""() => {
            const buttons = [...document.querySelectorAll('header .quick button')]
            return buttons.every((button, i) => i === 0 || getComputedStyle(button).opacity === '1') &&
                Math.abs(buttons[0].getBoundingClientRect().x + buttons[0].getBoundingClientRect().width / 2 -
                    buttons[1].getBoundingClientRect().x - buttons[1].getBoundingClientRect().width / 2) >= 36
        }""")
        shot("quick-actions")
        p.click('header [data-act="quick"]')
        p.wait_for_selector('header .quick:not(.expanded)')
        p.click('#nav [data-act="mixes"]')
        p.wait_for_selector(".mix-section")
        shot("mixes")
        p.click('#nav [data-act="songs"]')
        p.wait_for_selector(".row")
        shot("songs")
        p.click('#nav [data-act="albums"]')
        p.wait_for_selector(".card")
        shot("albums")
        settings()
        shot("settings")
        assert p.locator('.theme').first.get_attribute('data-theme') == 'glass'
        p.click('[data-theme=paper].theme')
        p.wait_for_selector("body[data-theme=paper]")
        assert profile()["theme"] == "paper"
        p.click("[data-act=previewGlass]")
        p.wait_for_selector("body[data-glass=dark]")
        p.emulate_media(color_scheme="light")
        p.wait_for_selector("body[data-glass=light]")
        select("glass-dark")
        assert profile()["theme"] == "paper"
        p.click("#preview-actions [data-act=cancelTheme]")
        assert p.locator("#art-light").count() == 0
        assert p.locator("body").get_attribute("data-theme") == "paper"
        p.click("[data-act=previewGlass]")
        select("glass-dark")
        save()
        p.reload()
        p.wait_for_selector("body[data-glass=dark]")
        p.click("#now-info")
        p.wait_for_selector(".listening")
        assert profile()["theme"] == "glass-dark"
        shot("playing")
        # Full-screen display reuses the active queue and transport.
        original = p.locator('#now b').inner_text()
        p.click('.listening-cover')
        p.wait_for_selector('body.tv-display .tv-content')
        assert p.locator('.tv-copy h1').inner_text() == original
        assert not p.locator('header').is_visible()
        assert p.locator('#toggle').is_visible()
        p.wait_for_function("() => document.querySelector('#tv-status')?.textContent === 'PAUSED'")
        p.click('#toggle')
        p.wait_for_function("() => document.querySelector('#tv-status')?.textContent === 'NOW PLAYING'")
        p.click('#toggle')
        p.wait_for_function("() => document.querySelector('#tv-status')?.textContent === 'PAUSED'")
        assert p.locator("body.tv-display").count() == 1
        p.click('#tv-lyrics-toggle')
        p.wait_for_selector('#tv-lyrics .lyric-active')
        assert p.locator('#tv-lyrics .lyric-active').inner_text() == 'A quiet moment'
        p.locator('#seek').evaluate("el => { el.value = 12; el.dispatchEvent(new Event('change', {bubbles:true})) }")
        p.wait_for_function("() => document.querySelector('#tv-lyrics .lyric-active')?.textContent === 'A second moment'")
        shot('lyrics')
        p.locator('#seek').evaluate("el => { el.value = 1; el.dispatchEvent(new Event('change', {bubbles:true})) }")
        p.wait_for_function("() => document.querySelector('#tv-lyrics .lyric-active')?.textContent === 'A quiet moment'")
        p.click('#tv-lyrics-toggle')
        assert p.locator('#tv-lyrics').count() == 0
        p.click('#next')
        p.wait_for_function("""name => document.querySelector('.tv-copy h1').textContent !== name""", arg=original)
        p.click('#prev')
        p.wait_for_function("""name => document.querySelector('.tv-copy h1').textContent === name""", arg=original)
        p.click('#tv-exit')
        p.wait_for_selector('body:not(.tv-display) .listening')
        for theme in ("dark", "light"):
            if theme == "light":
                settings()
                select("glass-light")
                save()
                p.click("#now-info")
            p.wait_for_selector(f"body[data-glass={theme}]")
            # On browsers with backdrop compositing, the transport and sidebar
            # must actually reveal the artwork/content behind them.
            assert p.evaluate("""() => {
                if (!CSS.supports('backdrop-filter', 'blur(1px)')) return true
                return ['footer', 'aside'].every(selector => {
                    const style = getComputedStyle(document.querySelector(selector))
                    const alpha = parseFloat(style.backgroundColor.split(',').pop())
                    return style.backdropFilter.includes('blur(') && alpha > 0 && alpha < .25
                })
            }""")
            assert p.eval_on_selector('#toggle svg', 'el=>getComputedStyle(el).animationName') == 'none'
            assert p.evaluate("""() => {
                if (!CSS.supports('backdrop-filter', 'blur(1px)')) return true
                const style = getComputedStyle(document.querySelector('#toggle'))
                const alpha = parseFloat(style.backgroundColor.split(',').pop())
                const light = document.body.dataset.glass === 'light'
                return (light ? alpha >= .65 && alpha < .9 : alpha > 0 && alpha < .25)
                    && style.backgroundImage !== 'none'
            }""")
            if theme == "light":
                p.click('#nav [data-act="home"]')
                p.wait_for_selector('.hero-text .primary')
                p.wait_for_function("""() => {
                    const active = document.querySelector('#nav > button.active')
                    return active && getComputedStyle(active).color === 'rgb(255, 255, 255)'
                }""")
                # Stronger smoked controls remain translucent and readable
                # even over a white cover and the peak specular highlight.
                smoked = p.evaluate(r"""() => {
                    if (!CSS.supports('backdrop-filter', 'blur(1px)')) return true
                    const linear = v => {
                      v /= 255
                      return v <= .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4
                    }
                    const lum = rgb => rgb.reduce((s,v,i) => s + [.2126,.7152,.0722][i] * linear(v), 0)
                    return ['.hero-text .primary', '#toggle', '#nav > button.active', '.controls > button:not(#toggle)', '.tools > button'].map(selector => {
                      const el = document.querySelector(selector)
                      if (!el) return {selector, missing: true}
                      const css = getComputedStyle(el)
                      const rgba = css.backgroundColor.match(/[\d.]+/g).map(Number)
                      const fg = css.color.match(/[\d.]+/g).map(Number)
                      const bg = rgba.slice(0,3).map(v => (v * rgba[3] + 255 * (1-rgba[3])) * .87 + 255*.13)
                      return {selector, rgba, fg, ratio:(lum(fg) + .05) / (lum(bg) + .05)}
                    })
                }""")
                assert smoked is True or all(not x.get('missing') and len(x['rgba']) == 4 and .65 <= x['rgba'][3] < .9 and x['ratio'] >= 4.5 for x in smoked), smoked
                shot("light-home")
                p.click("#now-info")
                p.wait_for_selector(".listening")
                shot("light-playing")
            for pixel in (255, 0):
                p.wait_for_function(
                    """v=>Math.abs(document.querySelector('#art-light')
                  .getContext('2d').getImageData(9,9,1,1).data[0]-v)<3""",
                    arg=pixel,
                )
                # Contrast ratios against the actual sampled field.
                ratios = p.evaluate(
                    """v=>{
                  const s=getComputedStyle(document.body)
                  const read=k=>s.getPropertyValue(k).trim().slice(1).match(/../g).map(x=>parseInt(x,16))
                  const luminance=rgb=>0.05+rgb.reduce((a,x,i)=>{
                    const val=x/255
                    return a+[.2126,.7152,.0722][i]*(val<=.04045?val/12.92:((val+.055)/1.055)**2.4)
                  },0)
                  let opacity=Number(getComputedStyle(document.querySelector('#art-light')).opacity)
                  const bg=luminance(read('--bg').map(b=>b*(1-opacity)+v*opacity))
                  return ['--dim','--text','--accent'].map(key=>{
                    const fg=luminance(read(key))
                    return Math.max(fg/bg,bg/fg)
                  })
                }""",
                    pixel,
                )
                assert min(ratios) >= 4.5, (theme, pixel, ratios)
                p.click("#next" if pixel else "#prev")
        p.click("#toggle")
        p.wait_for_selector("body:not(.playing)")
        p.click("#toggle")
        p.wait_for_selector("body.playing")
        p.click("#equalizer")
        p.wait_for_selector("dialog.eq")
        p.keyboard.press("Escape")
        for width, height in [
            (1366, 850),
            (932, 430),
            (768, 1024),
            (390, 844),
            (360, 612),
            (320, 568),
        ]:
            p.set_viewport_size({"width": width, "height": height})
            p.wait_for_timeout(320)
            fit()
            if width <= 430:
                assert p.get_attribute("#query", "placeholder") == "Search library"
            p.click(".tools [data-act=queue]")
            p.wait_for_selector("#up-next .row")
            fit()
            p.locator("#up-next .row .song").nth(1).click()
            assert (
                p.locator("#up-next .row")
                .nth(1)
                .evaluate("el=>el.classList.contains('current')")
            )
            p.keyboard.press("Escape")
            p.wait_for_selector("#up-next", state="hidden")
        p.click('.listening-cover')
        p.wait_for_selector('body.tv-display .tv-content')
        fit()
        assert p.locator('#tv-exit').is_visible()
        p.click('#tv-exit')
        p.wait_for_selector('body:not(.tv-display) .listening')
        p.emulate_media(reduced_motion="reduce", contrast="more")
        p.wait_for_selector("#art-light", state="detached")
        assert (
            p.eval_on_selector("footer", "el=>getComputedStyle(el).backdropFilter")
            == "none"
        )
        assert p.eval_on_selector("#toggle", "el=>getComputedStyle(el).backgroundImage") == "none"
        assert p.eval_on_selector("#toggle", "el=>getComputedStyle(el).backgroundColor") == "rgb(57, 67, 79)"
        p.emulate_media(contrast="no-preference")
        session = p.context.new_cdp_session(p)
        session.send(
            "Emulation.setEmulatedMedia",
            {"features": [{"name": "prefers-reduced-transparency", "value": "reduce"}]},
        )
        p.wait_for_selector("#art-light", state="detached")
        settings()
        p.click("[data-act=resetTheme]")
        p.wait_for_selector("body[data-theme=glass]")
        assert profile()["theme"] == "glass"
        assert not errors, errors
        browser.close()


async def main():
    from tests.browser import fixture

    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        fixture(root / "music")
        for track in (root / 'music').rglob('*.wav'):
            track.with_suffix('.lrc').write_text('[00:00]A quiet moment\n[00:10]A second moment\n[00:20]A third moment')
        os.environ.update(
            DATA_DIR=str(root / "data"),
            MUSIC_DIRS=str(root / "music"),
            SCAN_INTERVAL="300",
            SETUP_KEY="private-fixture-key",
            SECURE_COOKIE="0",
        )
        async with TestServer(create_app()) as server:
            async with asyncio.timeout(30):
                while server.app[LIB].status["analysis"]["done"] < 18:
                    await asyncio.sleep(0.05)
            db = server.app[DB]
            with db:
                for idx, pixel in enumerate((255, 0)):
                    key = str(idx) * 64 + ".png"
                    art = root / "data" / "art"
                    art.mkdir(exist_ok=True)
                    (art / key).write_bytes(patch(pixel))
                    db.execute("UPDATE tracks SET art=? WHERE id=?", (key, 18 - idx))
            await asyncio.to_thread(exercise, str(server.make_url("/")))


if __name__ == "__main__":
    asyncio.run(main())
