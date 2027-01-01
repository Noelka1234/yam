"""Original diagnostic clicks/noise only, with hand-labelled timing."""
import asyncio
import math
import wave
from pathlib import Path

import numpy as np
import pytest

from apps.server import dj_cues as cues
from apps.server.main import DB, LIB, create_app
from tests.test_server import ADMIN, wait_for_scan

RATE=cues.RATE


def recording(seconds=92, interval=.5, phase=.32, boundary=60, tone=220,
              accent_offset=1, drift=0., level=1., noise=False, steady=False):
    """Known pulses and one sustained level change; not a song melody."""
    t=np.arange(round(seconds*RATE))/RATE
    rng=np.random.default_rng(42)
    if noise:
        x=rng.normal(0,.035,len(t))
    else:
        x=.018*np.sin(2*np.pi*tone*t)
        if not steady:
            beat=phase
            i=0
            k=np.arange(1000)/RATE
            while beat < seconds-.1:
                a=round(beat*RATE)
                x[a:a+len(k)]+=(.45 if (i-accent_offset)%4==0 else .03)*np.sin(2*np.pi*70*k)*np.exp(-45*k)
                x[a:a+len(k)]+=.2*np.sin(2*np.pi*1700*k)*np.exp(-100*k)
                beat+=interval*(1+drift*beat/max(1,seconds))
                i+=1
    if boundary:
        x[t>=boundary]*=.35
    return (x*level).astype("float32")


def map_for(x):
    frames,length=cues.summarize(x[i:i+cues.BLOCK] for i in range(0,len(x),cues.BLOCK))
    return cues.cue_map(frames,length)


def test_offset_meter_and_labeled_change():
    x=recording()
    frames,duration=cues.summarize([x[:123456],x[123456:]])
    grid,reason=cues.local_grid(frames,0,beginning=True)
    assert not reason
    assert abs(grid["period"]-.5)<.015
    assert grid["meter"]==4
    assert abs(((grid["downbeat"]-.82+1)%2)-1)<.07
    result=cues.cue_map(frames,duration)
    assert result["exits"]
    assert abs(result["exits"][0]["at"]-60)<3
    assert result["intros"] and result["end"]
    pair=cues.pair_plan(result,map_for(recording(boundary=None,phase=.10)))
    assert pair["candidates"]
    choice=pair["candidates"][0]
    assert 1.4<=choice["overlap"]<=4
    assert abs(choice["end"]-60)<3
    assert pair["end_control"]


def test_noise_and_steady_level_changes_do_not_authorize_early_joins():
    for kwargs in ({"noise":True},{"steady":True}):
        result=map_for(recording(**kwargs))
        assert not result["exits"], result
    no_change=map_for(recording(boundary=None))
    assert not no_change["exits"]
    assert no_change["intros"]


def test_compatible_half_double_and_bounded_drift():
    source=map_for(recording())
    half=map_for(recording(interval=1.,boundary=None))
    # Repeated accent meter at half/double may be ambiguous. The measured
    # period and aligned local pulse, not a global BPM label, decide.
    result=cues.pair_plan(source,half)
    assert result["candidates"] or result["counts"].get("meter") or result["counts"].get("tempo")
    drift=map_for(recording(drift=.035,boundary=None))
    assert drift["intros"]
    # Distant rhythm, massive level or conflicting tonal evidence never
    # permits an early handoff.
    fast=map_for(recording(interval=.37,boundary=None))
    assert not cues.pair_plan(source,fast)["candidates"]
    quiet=map_for(recording(level=.08,boundary=None))
    assert not cues.pair_plan(source,quiet)["candidates"]
    exit=source["exits"][0]
    intro=source["intros"][0]
    altered={**intro,"traits":{**intro["traits"],"key":"F# major"}}
    outgoing={**exit,"traits":{**exit["traits"],"key":"C major"}}
    assert cues.compatible(outgoing,altered)==(None,"key")


def test_long_bounded_incremental_map():
    result=map_for(recording(seconds=240,boundary=124))
    assert result["duration"]==240
    assert any(abs(e["at"]-124)<3 for e in result["exits"])


async def test_cache_source_change_and_single_worker(tmp_path):
    p=tmp_path/"a"
    p.write_text("a")
    calls=[]
    def analyzer(path,stopping):
        calls.append(path)
        path.write_text("changed")
        return {"counts":{}}
    cache=cues.CueCache(lambda p:p.read_text(),analyzer)
    assert cache.request(1,p,"a")["status"]=="pending"
    assert cache.request(1,p,"a")["status"]=="pending"
    await cache.worker
    assert cache.request(1,p,"a")["status"]=="unavailable"
    assert len(calls)==1
    await cache.close()


async def test_authenticated_plan_and_source_version(tmp_path,monkeypatch,aiohttp_client):
    folder=tmp_path/"music"
    folder.mkdir()
    for i,phase in enumerate((.32,.1,.42),1):
        with wave.open(str(folder/f"Track {i}.wav"),"wb") as w:
            x=recording(seconds=92,phase=phase,boundary=60 if i==1 else None)
            w.setparams((1,2,RATE,0,"NONE","NONE"))
            w.writeframes((x*32767).astype("<i2").tobytes())
    monkeypatch.setenv("MUSIC_DIRS",str(folder))
    monkeypatch.setenv("DATA_DIR",str(tmp_path/"data"))
    monkeypatch.setenv("SETUP_KEY","private-fixture-key")
    c=await aiohttp_client(create_app())
    await wait_for_scan(c.app[LIB])
    body={"current":1,"choices":[2,3],"sections":True}
    assert (await c.post("/api/dj/plan",json=body)).status==401
    assert (await c.post("/api/setup",json=ADMIN)).ok
    for _ in range(80):
        result=await (await c.post("/api/dj/plan",json=body)).json()
        if result["ranked"] and all(row["sourceStatus"]==row["targetStatus"]=="ready" for row in result["ranked"]):
            break
        await asyncio.sleep(.2)
    assert result["ranked"] and all(row["sourceStatus"]==row["targetStatus"]=="ready" for row in result["ranked"]),result
    assert any(row["candidates"] for row in result["ranked"]),result
    version=result["ranked"][0]["sourceVersion"]
    response=await c.get("/api/stream/1?part=0&rate=48000&format=wav")
    assert response.ok
    assert response.headers["X-Yam-Source-Version"]==version
    raw=await c.get("/api/stream/1",headers={"Range":"bytes=0-127"})
    assert raw.status==206
    assert raw.headers["X-Yam-Source-Version"]==version
    assert raw.headers["ETag"]==result["ranked"][0]["sourceETag"]
    assert (await c.post("/api/dj/plan",json={**body,"choices":[2,2]})).status==400
    assert (await c.post("/api/dj/plan",json={**body,"choices":[1]})).status==400
    assert str(folder) not in str(result)


async def test_persistent_opt_in_cache_and_foreground_priority(tmp_path):
    value=map_for(recording())
    assert cues.valid_stored_map(value)
    store=cues.CueStore(tmp_path/'cue-index.db')
    calls=[]
    def analyze(path, stopping):
        calls.append(path.name)
        assert not stopping()
        return value
    cache=cues.CueCache(lambda p:p.read_text(),analyze,store)
    assert not store.path.exists()
    await cache.restore()
    if __import__("os").name == "posix":
        assert store.path.stat().st_mode & 0o777 == 0o600
    files=[]
    for i in range(cues.MAX_PREPARATION+2):
        path=tmp_path/f'{i}.wav';path.write_text('v1');files.append(path)
    for i,path in enumerate(files[:cues.MAX_PREPARATION]):
        assert cache.request(i,path,'v1',background=True)['status']=='pending'
    assert cache.request(99,files[-1],'v1',background=True)['status']=='busy'
    # Foreground work jumps the optional backlog before a decoder starts.
    assert cache.request(2,files[2],'v1')['status']=='pending'
    await cache.worker
    assert calls[0]=='2.wav' and len(calls)==cues.MAX_PREPARATION
    await cache.close()
    restarted=cues.CueCache(lambda p:p.read_text(),analyze,store)
    await restarted.restore()
    before=len(calls)
    assert restarted.request(2,files[2],'v1')['status']=='ready'
    assert len(calls)==before
    files[2].write_text('v2')
    assert restarted.request(2,files[2],'v2')['status']=='pending'
    await restarted.worker
    assert len(calls)==before+1
    await restarted.close()
    third=cues.CueCache(lambda p:p.read_text(),analyze,store)
    await third.restore()
    assert (2,str(files[2]),'v1') not in third.snapshot()
    assert (2,str(files[2]),'v2') in third.snapshot()
    # Closing drops pending optional jobs rather than completing a scan.
    assert third.request(99,files[-1],'v1',background=True)['status']=='pending'
    await third.close()
    assert not third.preparation and not third.pending
    assert len(calls)==before+1


async def test_real_opt_in_preview_prepares_local_tracks_and_refreshes(tmp_path,monkeypatch,aiohttp_client):
    from apps.server.main import DJ_CUES
    folder=tmp_path/'music';folder.mkdir()
    for i,interval in enumerate((.5,.37,.5,.75),1):
        x=recording(seconds=92,interval=interval,boundary=60)
        with wave.open(str(folder/f'Track {i}.wav'),'wb') as w:
            w.setparams((1,2,RATE,0,'NONE','NONE'))
            w.writeframes((x*32767).astype('<i2').tobytes())
    monkeypatch.setenv('MUSIC_DIRS',str(folder))
    monkeypatch.setenv('DATA_DIR',str(tmp_path/'data'))
    monkeypatch.setenv('SETUP_KEY','private-fixture-key')
    client=await aiohttp_client(create_app())
    await wait_for_scan(client.app[LIB])
    assert (await client.post('/api/setup',json=ADMIN)).ok
    cache=client.app[DJ_CUES]
    plain=await (await client.post('/api/dj',json={})).json()
    assert 'preparation' not in plain and not cache.store.path.exists()
    assert not cache.worker
    preview=await (await client.post('/api/dj',json={'sections':True})).json()
    assert preview['preparation']['total']==4
    assert preview['preparation']['pending']==4
    assert preview['preparation']['ready']==0
    assert '_prepare' not in preview and str(folder) not in str(preview)
    await cache.worker
    again=await (await client.post('/api/dj',json={'sections':True})).json()
    assert again['preparation']=={'ready':4,'pending':0,'total':4}
    # The persisted metadata is reusable and safe source versions remain
    # required by the existing authenticated playback planner.
    restored=cues.CueCache(cache.stamp,store=cache.store)
    await restored.restore()
    assert len(restored.snapshot())==4
    assert restored.worker is None
    await restored.close()
    source=next(tid for tid,_,_ in restored.snapshot())
    choices=[i for i in again['tracks'] if i!=source]
    result=await (await client.post('/api/dj/plan',json={'current':source,'choices':choices,'sections':True})).json()
    assert all(r['sourceStatus']==r['targetStatus']=='ready' for r in result['ranked'])


async def test_active_warm_decode_yields_to_foreground(tmp_path):
    import threading
    import time
    warmed=tmp_path/'warm.wav';warmed.write_text('v1')
    active=tmp_path/'active.wav';active.write_text('v1')
    started=threading.Event();calls=[];value=map_for(recording())
    def analyze(path,stopping):
        calls.append(path.name)
        if path==warmed:
            started.set()
            until=time.monotonic()+2
            while not stopping() and time.monotonic()<until:
                time.sleep(.005)
            assert stopping(), 'Foreground request did not interrupt optional decode'
            raise InterruptedError()
        return value
    cache=cues.CueCache(lambda p:p.read_text(),analyze)
    cache.request(1,warmed,'v1',background=True)
    assert await asyncio.to_thread(started.wait,1)
    cache.request(2,active,'v1')
    await cache.worker
    assert calls==['warm.wav','active.wav']
    assert (1,str(warmed),'v1') not in cache.ready
    assert cache.request(2,active,'v1')['status']=='ready'
    await cache.close()
