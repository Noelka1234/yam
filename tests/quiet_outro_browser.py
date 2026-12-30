"""Synthetic PCM integration checks for quiet-outro policy and render timing."""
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
        browser = pw.chromium.launch(executable_path=os.getenv('CHROMIUM'))
        page = browser.new_page(service_workers='block')
        page.add_init_script(PROBE)
        errors = []
        page.on('pageerror', lambda error: errors.append(str(error)))
        page.set_default_timeout(20000)
        assert page.request.post(url + 'api/setup', data={
            'name': 'Quiet tail test', 'password': 'temporary-password', 'key': 'private-fixture-key'}).ok
        songs = {t['title']: t for t in page.request.get(url + 'api/tracks').json()}
        outgoing, incoming, faint = songs['A silent tail'], songs['B incoming'], songs['C faint tail']
        print('Synthetic durations:', [(t['title'],t['duration'],t['bpm']) for t in songs.values()], flush=True)

        def join(a, mode, preset):
            assert page.request.put(url + 'api/me', data={
                'playback': {'queue':[a['id'], incoming['id']], 'position':0,'index':0}}).ok
            page.goto(url)
            page.wait_for_selector('#now-info b')
            page.click('#people [data-act="settings"]')
            page.select_option('#transition',mode)
            page.click('#now-info')
            page.click('[data-act=transitionEditor]')
            page.check(f'[name=join-mode][value={preset}]')
            page.click('.transition-editor [type=submit]')
            page.evaluate('starts=[]')
            page.click('#toggle')
            # The 20s source is split at 16s. The second scheduled node
            # is its final four-second block; the third is incoming PCM.
            page.wait_for_function('() => starts.length >= 3')
            first, final, successor = page.evaluate('starts.slice(0,3)')
            assert abs(first[0]+first[2]-final[0]) < .02,(first,final)
            assert abs(first[2] + final[2] - 20) < .02, (first,final)
            early = final[0]+final[2]-successor[0]
            page.click('#toggle')
            return early

        # No beat grid: the ordinary Auto plan is conservative. The exact
        # fixture contains seven seconds of true silence.
        original = join(outgoing, 'direct', 'smart')
        assert original <= 6.05, original
        # A cold CPU can hit the safety deadline. Retry the positive case
        # once with the decoder and JS warmed, but never accept false cuts.
        trimmed = join(outgoing,'gapless','smart')
        if trimmed < 7.3:
            trimmed = join(outgoing,'gapless','smart')
        assert 7.3 <= trimmed <= 12.51, trimmed
        fixed = join(outgoing,'gapless','fade')
        assert abs(fixed-4) < .03, fixed
        faint_join = join(faint,'gapless','smart')
        assert faint_join <= 6.05, faint_join
        assert not errors, errors
        print(f'Actual render clock: regular Auto {original:.2f}s early; Auto + Gapless {trimmed:.2f}s early; fixed Fade {fixed:.2f}s; faint tail {faint_join:.2f}s.',flush=True)
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root=Path(folder)
        music=root/'music';music.mkdir()
        rate=48000
        t=np.arange(rate*20)/rate
        for name, tail in [('A silent tail',0),('B incoming',None),('C faint tail',.001)]:
            left=.25*np.sin(2*np.pi*123*t)
            right=left.copy()
            if tail is not None:
                left[t>=13]=0
                right[t>=13]=tail*np.sin(2*np.pi*201*t[t>=13])
            with wave.open(str(music/f'{name}.wav'),'wb') as file:
                file.setparams((2,2,rate,0,'NONE','NONE'))
                file.writeframes((np.column_stack((left,right))*32767).astype('<i2').tobytes())
        os.environ.update(DATA_DIR=str(root/'data'), MUSIC_DIRS=str(music),SCAN_INTERVAL='600',SETUP_KEY='private-fixture-key',SECURE_COOKIE='0')
        async with TestServer(create_app()) as server:
            async with asyncio.timeout(30):
                while server.app[LIB].status['analysis']['done']<3:
                    await asyncio.sleep(.05)
            await asyncio.to_thread(exercise,str(server.make_url('/')))
    print('Quiet outro browser regression passed.')


if __name__ == '__main__':
    asyncio.run(main())
