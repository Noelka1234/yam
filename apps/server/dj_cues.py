"""Local beat-grid and sustained-section evidence for opt-in DJ joins.

This is not a verse/chorus classifier. A cue is a measured local rhythmic
window adjoining a sustained texture/level change. Unsupported sections never
authorize truncation. No source audio, path or per-user data enters the result.
"""
from collections import Counter, OrderedDict
import asyncio
import hashlib
import json
import math
import os
import sqlite3
import stat
from contextlib import closing
import subprocess
import threading
import time

import numpy as np

from . import audio
from numpy.lib.stride_tricks import sliding_window_view

VERSION = 2
RATE = 12000
HZ = 50
HOP = RATE // HZ
FRAME = 480
BLOCK = RATE * 16
MAX_SECONDS = 1800
# First 8s and last 8s are controls rather than early exits. Minimum useful
# song listening time is 45s, and at least 18s must remain after an early join.
MIN_ELAPSED = 45
MIN_REMAINING = 18
WINDOW = 14
WINDOW_FN = np.hanning(FRAME)
FREQS = np.fft.rfftfreq(FRAME, 1 / RATE)
CHROMA_BINS = np.flatnonzero((FREQS >= 100) & (FREQS <= 2100))
PITCH = np.rint(69 + 12 * np.log2(FREQS[CHROMA_BINS] / 440)).astype(int) % 12


def summarize(blocks):
    """Fixed 50 frames/s, 19 float32 values/frame (bounded ~6.8 MB/30m)."""
    carry = np.empty(0, dtype=np.float32)
    previous = None
    summaries = []
    count = 0
    for chunk in blocks:
        if not len(chunk):
            continue
        count += len(chunk)
        if count > RATE * MAX_SECONDS or not np.isfinite(chunk).all():
            raise ValueError("Invalid or oversized DJ source")
        chunk = np.concatenate((carry, chunk))
        if len(chunk) < FRAME:
            carry = chunk
            continue
        windows = sliding_window_view(chunk, FRAME)[::HOP]
        carry = chunk[len(windows)*HOP:].copy()
        power = np.square(windows).mean(axis=1)
        spec = np.abs(np.fft.rfft(windows * WINDOW_FN, axis=1))
        band = np.stack([spec[:, (FREQS >= a) & (FREQS < b)].sum(axis=1)
                         for a, b in ((30,140),(140,400),(400,1400),(1400,6001))], axis=1)
        log_band = np.log1p(band)
        prior = log_band[0] if previous is None else previous
        delta = np.maximum(0, np.diff(log_band, axis=0, prepend=prior[None,:]))
        previous = log_band[-1]
        chroma = np.zeros((len(windows),12))
        for index in range(12):
            chroma[:,index] = spec[:,CHROMA_BINS[PITCH==index]].sum(axis=1)
        chroma /= np.maximum(1e-8, chroma.sum(axis=1, keepdims=True))
        rms = 10*np.log10(np.maximum(1e-10,power))
        summaries.append(np.column_stack((rms,log_band,delta.sum(axis=1),delta[:,0],chroma)).astype(np.float32))
    if not summaries:
        raise ValueError("No DJ audio frames")
    return np.concatenate(summaries), count/RATE


def local_grid(frames, t, *, beginning=False):
    """Fit actual local onsets, not catalogue-wide BPM; estimate accent only
    when repeated pulse groups support it. Insufficient evidence stays unknown."""
    start = max(0, round((t if beginning else t-WINDOW)*HZ))
    stop = min(len(frames), start+WINDOW*HZ)
    if stop-start < 8*HZ:
        return None, "short_window"
    f = frames[start:stop]
    if np.median(f[:,0]) < -57:
        return None, "quiet_window"
    onset = f[:,5].astype(float)
    onset = np.maximum(0, onset - np.convolve(onset, np.ones(13)/13, "same"))
    onset = np.convolve(onset,[.18,.64,.18],"same")
    peak = max(np.percentile(onset,95), .3*np.percentile(onset,99))
    if peak < .035 or np.max(onset) < .15:
        return None, "no_onsets"
    signal = onset-onset.mean()
    corr = np.correlate(signal,signal,"full")[len(signal)-1:]
    if corr[0] <= 1e-8:
        return None,"no_onsets"
    corr /= corr[0]
    lags = np.arange(14,61)
    choices = [int(lag) for lag in lags if corr[lag] >= corr[lag-1] and corr[lag]>corr[lag+1] and corr[lag] >= .13]
    choices.sort(key=lambda lag: (-float(corr[lag]+.25*corr[2*lag]),lag))
    best = None
    # Sub-frame interpolation and fractional periods accommodate real tempo
    # drift. Verify phase support independently across the whole local window.
    for lag in choices[:7]:
        a,b,c = corr[lag-1:lag+2]
        period = lag + float(np.clip(.5*(a-c)/min(-1e-9,a-2*b+c),-.5,.5))
        for candidate in (period-.2,period,period+.2):
            for phase in np.arange(0,candidate,1.0):
                beats = np.arange(phase,len(f),candidate)
                beats = beats[(beats>=3)&(beats<len(f)-3)]
                if len(beats)<8:
                    continue
                bins=np.rint(beats).astype(int)
                strengths=np.max(np.stack([onset[bins+d] for d in (-2,-1,0,1,2)]),axis=0)
                hit = strengths >= max(.045,peak*.65)
                coverage=float(hit.mean())
                if coverage<.62 or min(hit[:len(hit)//2].mean(),hit[len(hit)//2:].mean())<.52:
                    continue
                if beginning and (beats.max()<3*HZ or hit[beats<3*HZ].mean()<.60):
                    continue
                distance=np.abs(((np.arange(len(f))-phase+candidate/2)%candidate)-candidate/2)
                mass=float(onset[distance<=3].sum()/max(1e-8,onset.sum()))
                if mass<.21:
                    continue
                score=.48*coverage+.32*mass+.2*float(corr[lag])
                if best is None or score>best[0]:
                    best=(score,candidate,phase,beats,coverage,mass)
    if best is None:
        return None,"phase_weak"
    score,period,phase,beats,coverage,mass=best
    if score<.46:
        return None,"rhythm_weak"
    # Low-frequency accents can establish a repeating meter only if group
    # contrast is consistent. Otherwise beat phase remains useful, but we
    # never claim a downbeat / bar-aware cut.
    bins=np.rint(beats).astype(int)
    accents=np.max(np.stack([f[bins+d,6] for d in (-2,-1,0,1,2)]),axis=0)
    meter=None
    anchor=None
    meter_conf=0.
    for m in (3,4):
        if len(accents)<m*3:
            continue
        means=np.array([accents[i::m].mean() for i in range(m)])
        first=int(np.argmax(means))
        others=np.delete(means,first)
        contrast=float((means[first]-np.mean(others))/max(1e-6,means[first]))
        groups=[]
        for j in range(0,len(accents)-m+1,m):
            group=accents[j:j+m]
            groups.append(int(group.argmax())==first and group[first]>max(.08,1.3*np.mean(np.delete(group,first))))
        stability=float(np.mean(groups))
        confidence=contrast*stability
        if contrast>=.30 and stability>=.67 and confidence>meter_conf:
            meter_conf=confidence
            meter=m
            anchor=float((start+beats[first])*1/HZ)
    # Frames represent center t+20ms. Cue timestamps use actual PCM time.
    phase_t=(start+phase)/HZ+FRAME/(2*RATE)
    return {"period":round(period/HZ,5),"bpm":round(60*HZ/period,2),
            "phase":round(float(phase_t),5),"confidence":round(score,3),
            "coverage":round(coverage,3),"meter":meter,
            "downbeat":round(anchor+FRAME/(2*RATE),5) if anchor is not None else None,
            "meter_confidence":round(meter_conf,3)}, None


def traits(frames, a, b):
    section=frames[max(0,round(a*HZ)):min(len(frames),round(b*HZ))]
    if not len(section):
        return None
    means=np.median(section[:,:5],axis=0)
    chroma=np.mean(section[:,7:],axis=0)
    chroma /= max(1e-8,chroma.sum())
    # Relative spectral shape removes changes caused solely by volume.
    shape=means[1:]-means[1:].mean()
    return {"level":round(float(means[0]),2),
            "texture":[round(float(v),3) for v in shape],
            "chroma":[round(float(v),4) for v in chroma],
            "key":audio.musical_key(chroma)}


def section_contrast(left,right):
    if left is None or right is None:
        return 0.
    level=abs(left["level"]-right["level"])/9
    texture=float(np.linalg.norm(np.array(left["texture"])-right["texture"]))/1.8
    drift=float(np.linalg.norm(np.array(left["chroma"])-right["chroma"]))*2
    return max(level,texture,drift)


def snap(t,grid,bar=False):
    step=grid["period"]*(grid["meter"] if bar and grid["meter"] else 1)
    phase=grid["downbeat"] if bar and grid["meter"] else grid["phase"]
    return float(phase+round((t-phase)/step)*step)


def cue_map(frames,duration):
    counts=Counter()
    # Several initial local windows, including delayed rhythm. Incoming audio
    # always starts at its true beginning; a distant rhythmic entrance is
    # not a compatible short blend.
    intros=[]
    for start in (0,):
        grid,reason=local_grid(frames,start,beginning=True)
        if not grid:
            counts["intro_"+reason]+=1
            continue
        # Find the beat phase at true start (not just where the window began).
        zero=snap(0,grid)
        if abs(zero)>grid["period"]/2+.02:
            continue
        info=traits(frames,0,8)
        if info and info["level"]>-55:
            intros.append({"grid":grid,"traits":info,"offset":start})
    intros.sort(key=lambda i:-i["grid"]["confidence"])
    # Coarse sustained-section candidates, evaluated against actual local
    # rhythm. Distinct changes compete rather than accepting every beat.
    raw=[]
    for t in range(MIN_ELAPSED,int(duration-MIN_REMAINING)+1,2):
        before=traits(frames,t-8,t-1)
        after=traits(frames,t+1,t+8)
        contrast=section_contrast(before,after)
        if contrast>=.66 and before and after and before["level"]>-52 and after["level"]>-55:
            raw.append((contrast,t,before))
    counts["contrast_candidates"]=len(raw)
    exits=[]
    selected=[]
    for contrast,t,before in sorted(raw,reverse=True):
        if any(abs(t-prior)<12 for prior in selected):
            continue
        selected.append(t)
        counts["sections"]+=1
        grid,reason=local_grid(frames,t)
        if not grid:
            counts["exit_"+reason]+=1
            continue
        # For a strong measured bar, prefer the nearby accent; otherwise the
        # closest confident beat. Never shift more than a second just to cut.
        at=snap(t,grid,True)
        if abs(at-t)>1:
            at=snap(t,grid)
        if abs(at-t)>1 or at<MIN_ELAPSED or duration-at<MIN_REMAINING:
            counts["exit_boundary"]+=1
            continue
        exits.append({"at":round(at,4),"contrast":round(contrast,3),
                      "grid":grid,"traits":before})
        if len(exits)>=16:
            break
    # End-of-track control uses same rhythm and compatibility logic.
    end_grid,reason=local_grid(frames,max(0,duration-.1))
    end={"at":round(duration,4),"grid":end_grid,"traits":traits(frames,duration-8,duration)} if end_grid else None
    if reason:
        counts["end_"+reason]+=1
    counts["confident_exits"]=len(exits)
    counts["confident_intros"]=len(intros)
    counts["end_control"]=int(end is not None)
    return {"version":VERSION,"duration":round(duration,4),"intros":intros[:3],
            "exits":sorted(exits,key=lambda e:e["at"]),"end":end,"counts":dict(counts)}


def analyze(path, stopping=lambda:False):
    command=["ffmpeg","-nostdin","-v","error","-threads","1",
             "-protocol_whitelist","file","-i",str(path),"-t",str(MAX_SECONDS+.01),
             "-map","0:a:0","-vn","-ac","1","-ar",str(RATE),"-f","f32le","pipe:1"]
    with subprocess.Popen(command,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL) as proc:
        finished=threading.Event()
        last=time.monotonic()
        begin=last
        def watchdog():
            while not finished.wait(.5):
                if stopping() or time.monotonic()-last>20 or time.monotonic()-begin>120:
                    proc.kill()
                    return
        thread=threading.Thread(target=watchdog,daemon=True)
        thread.start()
        def blocks():
            nonlocal last
            while chunk:=proc.stdout.read(BLOCK*4):
                last=time.monotonic()
                yield np.frombuffer(chunk,dtype="<f4")
            if proc.wait()!=0:
                raise ValueError("DJ decoder failed")
        try:
            frames,duration=summarize(blocks())
            return cue_map(frames,duration)
        finally:
            finished.set()
            if proc.poll() is None:
                proc.kill()
            thread.join()


def compatible(exit,intro):
    """Return a measured fade plan, or named conservative rejection."""
    a,b=exit["grid"],intro["grid"]
    ratio=a["period"]/b["period"]
    multiplier=min((.5,1,2),key=lambda x:abs(ratio/x-1))
    if abs(ratio/multiplier-1)>.035:
        return None,"tempo"
    x,y=exit["traits"],intro["traits"]
    if x is None or y is None or abs(x["level"]-y["level"])>12:
        return None,"level"
    texture=float(np.linalg.norm(np.array(x["texture"])-y["texture"]))
    if texture>3.2:
        return None,"texture"
    harmonic=float(np.dot(x["chroma"],y["chroma"])/(max(1e-8,np.linalg.norm(x["chroma"])*np.linalg.norm(y["chroma"]))))
    # Chroma distribution is not an authoritative key; distinct strong
    # tonal distributions should not be layered even with matching BPM.
    if max(x["chroma"])>.22 and max(y["chroma"])>.22 and harmonic<.65:
        return None,"harmony"
    if x["key"] and y["key"] and x["key"]!=y["key"]:
        # Relative major/minor and immediate fifth-neighbours are broadly
        # compatible, but reject distant known tonal centres. No pitch shifting.
        xr,xm=x["key"].split()
        yr,ym=y["key"].split()
        interval=(audio.NOTES.index(yr)-audio.NOTES.index(xr))%12
        if not (xm==ym and interval in (0,5,7) or xm!=ym and
                interval==(9 if xm=="major" else 3)):
            return None,"key"

    if a["meter"] and b["meter"] and a["meter"]!=b["meter"]:
        return None,"meter"
    period=a["period"]
    # Preserve the incoming track beginning, aligning its beat phase by
    # selecting an outgoing fade start close to the measured section cue.
    target=2.5
    start=exit["at"]-target
    offset=b["phase"] % (period if multiplier>=1 else period*2)
    if multiplier<1:
        offset%=period
    start=snap(start+offset,a)-offset
    overlap=exit["at"]-start
    if not 1.4<=overlap<=4:
        return None,"overlap"
    # Drift over the entire overlap must remain below 90ms. There is no
    # hidden tempo shift or time stretch in this first measured path.
    drift=abs(ratio/multiplier-1)*overlap
    if drift>.09:
        return None,"drift"
    return {"start":round(start,4),"end":round(exit["at"],4),
            "overlap":round(overlap,4),"score":round(min(a["confidence"],b["confidence"])*.65+
                .20*max(0,1-abs(x["level"]-y["level"])/12)+.15*harmonic,4),
            "tempo_ratio":round(ratio,4),
            "reason":"Measured local rhythm and compatible sustained section change"},None


def pair_plan(outgoing,incoming,after=0):
    counts=Counter()
    candidates=[]
    for edge in outgoing["exits"]:
        if edge["at"]<after+8:
            counts["too_late"]+=1
            continue
        for intro in incoming["intros"]:
            plan,reason=compatible(edge,intro)
            if plan:
                candidates.append(plan)
                counts["accepted"]+=1
            else:
                counts[reason]+=1
    # Preference for a musically credible earlier section without choosing
    # an arbitrarily distant boundary solely because it scored slightly better.
    candidates.sort(key=lambda p:(-p["score"],p["end"]))
    candidates=list({(p["start"],p["end"]):p for p in candidates}.values())
    control=0
    if outgoing["end"]:
        for intro in incoming["intros"]:
            plan,reason=compatible(outgoing["end"],intro)
            control+=int(plan is not None)
            if reason:
                counts["control_"+reason]+=1
    return {"candidates":candidates[:5],"end_control":control,"counts":dict(counts)}

def source_etag(stamp):
    mtime,size,_=stamp.split(":")
    return f'"{int(mtime):x}-{int(size):x}"'


def source_version(tid,stamp):
    return hashlib.sha256(f"{VERSION}:{tid}:{stamp}".encode()).hexdigest()


MAX_CACHED_MAPS = 512
MAX_MAP_BYTES = 65536
MAX_PREPARATION = 12


def valid_stored_map(value):
    """Corrupt/old derived metadata must fail closed, not crash playback."""
    def number(v,lo,hi):
        return type(v) in (float,int) and math.isfinite(v) and lo<=v<=hi
    def series(v,n,lo,hi):
        return isinstance(v,list) and len(v)==n and all(number(x,lo,hi) for x in v)
    def edge(v,at):
        if not isinstance(v,dict) or not isinstance(v.get("grid"),dict):
            return False
        g,t=v["grid"],v.get("traits")
        if not (number(g.get("period"),.2,2) and number(g.get("phase"),0,MAX_SECONDS+2)
                and number(g.get("confidence"),0,2) and g.get("meter") in (None,0,3,4)):
            return False
        if at and not number(v.get("at"),0,MAX_SECONDS):
            return False
        if t is None:
            return at
        if not isinstance(t,dict):
            return False
        return (number(t.get("level"),-200,100) and series(t.get("texture"),4,-100,100)
                and series(t.get("chroma"),12,0,1) and
                (t.get("key") is None or t.get("key") in
                    [f"{note} {mode}" for note in audio.NOTES for mode in ("major","minor")]))
    return (isinstance(value,dict) and value.get("version")==VERSION
            and number(value.get("duration"),0,MAX_SECONDS) and isinstance(value.get("counts"),dict)
            and isinstance(value.get("exits"),list) and len(value["exits"])<=16
            and all(edge(x,True) for x in value["exits"])
            and isinstance(value.get("intros"),list) and len(value["intros"])<=3
            and all(edge(x,False) for x in value["intros"])
            and "end" in value and (value["end"] is None or edge(value["end"],True)))


class CueStore:
    """Optional private, disposable index; no audio or listening history."""
    def __init__(self, path):
        self.path = path

    def connect(self):
        # The derived index includes local path/stamp identity, so it is
        # private to the server even when the data directory is group-readable.
        if self.path.is_symlink():
            raise OSError("Invalid derived cache path")
        fd=os.open(self.path,os.O_CREAT|os.O_RDWR|getattr(os,"O_NOFOLLOW",0)|
                   getattr(os,"O_NONBLOCK",0),0o600)
        try:
            if not stat.S_ISREG(os.fstat(fd).st_mode):
                raise OSError("Invalid derived cache file")
            if hasattr(os,"fchmod"):
                os.fchmod(fd,0o600)
        finally:
            os.close(fd)
        db = sqlite3.connect(self.path, timeout=1)
        db.execute("""CREATE TABLE IF NOT EXISTS cue_maps (
            tid INTEGER PRIMARY KEY, path TEXT NOT NULL, stamp TEXT NOT NULL,
            version INTEGER NOT NULL, payload TEXT NOT NULL, saved INTEGER NOT NULL)""")
        return db

    def read(self):
        try:
            with closing(self.connect()) as db, db:
                db.execute("DELETE FROM cue_maps WHERE version != ?", (VERSION,))
                rows = db.execute("""SELECT tid,path,stamp,payload FROM cue_maps
                    WHERE length(payload)<=? ORDER BY saved DESC LIMIT ?""",
                    (MAX_MAP_BYTES, MAX_CACHED_MAPS)).fetchall()
            result = {}
            for tid,path,stamp,payload in reversed(rows):
                try:
                    value = json.loads(payload)
                    if valid_stored_map(value):
                        result[(tid,path,stamp)] = {"status":"ready","map":value}
                except (ValueError,TypeError,AttributeError,RecursionError):
                    continue
            return result
        except (sqlite3.Error,OSError):
            return {}

    def write(self, key, value):
        try:
            if not valid_stored_map(value):
                return
            payload = json.dumps(value, separators=(",",":"), allow_nan=False)
            if len(payload.encode()) > MAX_MAP_BYTES:
                return
            with closing(self.connect()) as db, db:
                db.execute("INSERT OR REPLACE INTO cue_maps VALUES (?,?,?,?,?,?)",
                           (*key, VERSION, payload, time.time_ns()))
                db.execute("""DELETE FROM cue_maps WHERE tid NOT IN
                    (SELECT tid FROM cue_maps ORDER BY saved DESC LIMIT ?)""",(MAX_CACHED_MAPS,))
        except (sqlite3.Error,OSError,ValueError,TypeError):
            pass


class CueCache:
    """One decoder, foreground plans first, bounded opt-in preparation.

    Stored maps are disposable and must still pass live source/version checks
    and pair planning before a client can authorize any early transition.
    """
    def __init__(self, stamp, analyzer=analyze, store=None):
        self.stamp=stamp
        self.analyzer=analyzer
        self.store=store
        self.ready=OrderedDict()
        self.pending=OrderedDict()
        self.preparation=OrderedDict()
        self.running=None
        self.running_background=False
        self.interrupt_warm=threading.Event()
        self.promote_warm=threading.Event()
        self.worker=None
        self.restore_task=None
        self.stop_event=threading.Event()

    async def restore(self):
        # Never touch the index at ordinary server startup or playback.
        if self.store is None:
            return
        if self.restore_task is None:
            async def load():
                saved=await asyncio.to_thread(self.store.read)
                for key,value in saved.items():
                    self.ready.setdefault(key,value)
                self._trim()
            self.restore_task=asyncio.create_task(load())
        await asyncio.shield(self.restore_task)

    def _trim(self):
        while len(self.ready)>MAX_CACHED_MAPS:
            self.ready.popitem(last=False)

    def snapshot(self):
        return {key: value["map"] for key,value in self.ready.items()
                if value["status"]=="ready" and value["map"].get("version")==VERSION}

    def request(self,tid,path,stamp,*,background=False):
        key=(tid,str(path),stamp)
        if key in self.ready:
            self.ready.move_to_end(key)
            return self.ready[key]
        if self.stop_event.is_set():
            return {"status":"unavailable"}
        if key==self.running:
            if not background and self.running_background:
                if self.interrupt_warm.is_set() and not self.promote_warm.is_set():
                    if len(self.pending)>=6 and key not in self.pending:
                        return {"status":"busy"}
                    self.pending[key]=path
                else:
                    self.promote_warm.set()
            return {"status":"pending"}
        if key in self.pending:
            return {"status":"pending"}
        if background:
            if key in self.preparation:
                return {"status":"pending"}
            if len(self.preparation)>=MAX_PREPARATION:
                return {"status":"busy"}
            self.preparation[key]=path
        else:
            if len(self.pending)>=6:
                return {"status":"busy"}
            self.preparation.pop(key,None)
            self.pending[key]=path
            if self.running_background and not self.promote_warm.is_set():
                self.interrupt_warm.set()
        if not self.worker or self.worker.done():
            self.worker=asyncio.create_task(self._run())
        return {"status":"pending"}

    async def _run(self):
        while (self.pending or self.preparation) and not self.stop_event.is_set():
            background=not self.pending
            key,path=(self.preparation if background else self.pending).popitem(last=False)
            self.running_background=background
            self.interrupt_warm.clear()
            self.promote_warm.clear()
            self.running=key
            deadline=time.monotonic()+15 if background else float("inf")
            def stopping():
                return self.stop_event.is_set() or (background and not self.promote_warm.is_set()
                    and (self.interrupt_warm.is_set() or time.monotonic()>deadline))
            def measure():
                if path.resolve()!=path or self.stamp(path)!=key[2]:
                    raise ValueError("Source changed")
                value=self.analyzer(path,stopping)
                if stopping() or path.resolve()!=path or self.stamp(path)!=key[2]:
                    raise ValueError("Source changed or preparation timed out")
                return value
            try:
                value=await asyncio.to_thread(measure)
                result={"status":"ready","map":value}
                if self.store is not None:
                    await asyncio.to_thread(self.store.write,key,value)
            except (OSError,ValueError,InterruptedError,RuntimeError):
                # A warm timeout is not proof that audio is unavailable;
                # the foreground planner may still measure it with its own limit.
                result=None if background and (not self.promote_warm.is_set() or self.interrupt_warm.is_set()
                    or time.monotonic()>deadline) else {"status":"unavailable"}
            finally:
                self.running=None
                self.running_background=False
            if result is not None:
                self.ready[key]=result
                self._trim()
            if background:
                await asyncio.sleep(.1)
        self.pending.clear()
        self.preparation.clear()

    async def close(self):
        self.stop_event.set()
        self.pending.clear()
        self.preparation.clear()
        if self.worker:
            await self.worker
        if self.restore_task:
            await self.restore_task
