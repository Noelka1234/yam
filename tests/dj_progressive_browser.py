"""Actual DJ UI + localhost server + WebAudio render clock with original fixtures."""
import asyncio
import hashlib
import os
import tempfile
import time
import wave
from pathlib import Path

from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import DB, LIB, create_app
from tests.smart_transition_browser import PROBE
from tests.test_dj_cues import recording, RATE


def exercise(url):
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=os.getenv("CHROMIUM"))
        p=browser.new_page(service_workers="block",viewport={"width":1366,"height":850})
        p.add_init_script(PROBE)
        p.set_default_timeout(30000)
        errors=[]
        p.on("pageerror",lambda e: errors.append(str(e)))
        assert p.request.post(url+"api/setup",data={"name":"DJ Test","password":"temporary-password","key":"private-fixture-key"}).ok
        tracks={t["title"]:t["id"] for t in p.request.get(url+"api/tracks").json()}
        src,weak,good=[tracks[n] for n in ("A outgoing","B different tempo","C compatible")]
        # Real endpoint analysis is warmed before the timed actual browser join.
        body={"current":src,"choices":[weak,good],"sections":True}
        p.goto(url)
        for _ in range(60):
            result=p.request.post(url+"api/dj/plan",data=body).json()
            if len(result["ranked"])==2 and all(r["sourceStatus"]==r["targetStatus"]=="ready" for r in result["ranked"]):
                break
            time.sleep(.5)
        else:
            raise AssertionError(result)
        plans={row["id"]:row["candidates"] for row in result["ranked"]}
        assert not plans[weak] and plans[good],result
        cue=plans[good][0]
        print("Fixed weak successor has no early join; compatible alternative:",cue,flush=True)
        # The real user-facing opt-in preview reports measured preparation
        # availability from the authenticated endpoint, not promised cuts.
        p.locator('#nav [data-act="mixes"]').click()
        p.get_by_role("button",name="Play DJ",exact=True).wait_for()
        p.check("#dj-early")
        p.get_by_text("3 of 3 tracks analyzed for section joins.",exact=False).wait_for()
        natural=p.locator('.dj-track b').all_text_contents()
        assert natural[:2]==["A outgoing","C compatible"],natural
        print("Actual opt-in preview selects a compatible journey:",natural,flush=True)
        p.uncheck("#dj-early")
        # Pin only the *preview* fixture queue to exercise the exact user
        # entrypoint with deterministic order. The actual adaptive plan,
        # source versions, streaming and history remain real server requests.
        previews=[]
        def preview(route):
            previews.append(route.request.post_data_json)
            route.fulfill(json={"tracks":[src,weak,good],"mood":"auto","mode":"audio",
                 "discovery":"balanced","reasons":{str(t):["Synthetic diagnostic fixture"] for t in (src,weak,good)}})
        p.route("**/api/dj",preview)
        p.goto(url)
        p.locator('#nav [data-act="mixes"]').click()
        p.get_by_role("button",name="Play DJ",exact=True).wait_for()
        p.check("#dj-early")
        p.get_by_role("button",name="Play DJ",exact=True).wait_for()
        p.wait_for_function("() => !document.querySelector('[data-act=startDj]')?.disabled")
        p.click('[data-act="startDj"]')
        p.wait_for_selector("body.playing")
        assert previews[-1].get("sections") is True, previews
        p.wait_for_function("() => starts.length > 0")
        # Seek before the measured change, still with generous preparation
        # lead. The fixture is 220s, which must use segmented decoded windows.
        seek=max(0,cue["start"]-13)
        p.evaluate("""at=>{starts=[];const s=document.querySelector('#seek');s.value=at;s.dispatchEvent(new Event('change',{bubbles:true}))}""",seek)
        p.wait_for_function("() => starts.length>0")
        p.wait_for_function("""() => document.querySelector('#now-info b').textContent==='C compatible'""",timeout=35000)
        starts=p.evaluate("starts")
        # All original frames use playbackRate 1; incoming starts at its
        # actual beginning on the render clock before 220s EOF.
        assert all(abs(entry[3]-1)<1e-6 for entry in starts), starts
        first=starts[0]
        incoming=starts[-1]
        assert abs(incoming[1])<.001, starts
        # Render timeline origin (seek slider rounds to its representable step).
        actual=seek+incoming[0]-first[0]
        assert abs(actual-cue["start"])<1.10,(actual,cue,starts)
        assert actual<200
        assert not errors,errors
        print("Actual segmented WebAudio join at",round(actual,3),"planned",cue["start"],
              "end",cue["end"],"overlap",cue["overlap"],"source duration 220s, rate=1",flush=True)
        p.click("#toggle")
        browser.close()


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root=Path(folder);music=root/"music";music.mkdir()
        for name,seconds,interval,phase,boundary in (
            ("A outgoing",220,.5,.32,116),
            ("B different tempo",92,.37,.11,None),
            ("C compatible",92,.5,.1,None)):
            x=recording(seconds=seconds,interval=interval,phase=phase,boundary=boundary)
            with wave.open(str(music/f"{name}.wav"),"wb") as w:
                w.setparams((1,2,RATE,0,"NONE","NONE"))
                w.writeframes((x*32767).astype("<i2").tobytes())
        before={p.name:hashlib.sha256(p.read_bytes()).digest() for p in music.iterdir()}
        os.environ.update(MUSIC_DIRS=str(music),DATA_DIR=str(root/"data"),SETUP_KEY="private-fixture-key")
        async with TestServer(create_app()) as server:
            for _ in range(300):
                if server.app[LIB].status["revision"]:
                    break
                await asyncio.sleep(.05)
            await asyncio.to_thread(exercise,str(server.make_url("/")))
            rows=server.app[DB].execute("SELECT track,outcome FROM history").fetchall()
            assert rows and all(row["outcome"] not in ("skip","finish") for row in rows),[tuple(row) for row in rows]
        assert before=={p.name:hashlib.sha256(p.read_bytes()).digest() for p in music.iterdir()}


if __name__=="__main__":
    asyncio.run(main())
