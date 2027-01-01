"""DJ is local, profile-scoped, bounded and responsive to listening signals."""

from datetime import datetime, timezone

from apps.server import audio
from apps.server.main import DB, LIB, create_app
from apps.server.mixes import DJ_BATCH, dj_batch
from tests.test_recommendations import analyzed, library_dir
from tests.test_server import ADMIN, OTHER


async def test_dj_mood_feedback_and_profile_scope(library_dir, aiohttp_client):
    client = await aiohttp_client(create_app())
    await analyzed(client, 0)
    assert (await client.post("/api/dj", json={})).status == 401
    await client.post("/api/setup", json=ADMIN)
    await client.post("/api/users", json=OTHER)
    assert (await (await client.post("/api/dj", json={})).json())["tracks"] == []
    for invalid in (
        {"mood": "random"},
        {"discovery": "random"},
        {"discovery": ["familiar"]},
        {"seed": True},
        {"exclude": [True]},
        {"exclude": list(range(1, 1002))},
    ):
        assert (await client.post("/api/dj", json=invalid)).status == 400
    db, data = client.app[DB], client.app[LIB].data
    groups = [
        (72, 0.1, -36, "A minor", 410, 0.03, 0.22, 16, 0.10),
        (150, 0.96, -8, "Eb major", 2900, 0.25, 0.67, 9, 0.60),
        (98, 0.41, -21, "C major", 690, 0.11, 0.32, 1, 0.15),
    ]
    with db:
        for i in range(1, 19):
            db.execute(
                """INSERT INTO tracks(root,path,stamp,title,artist,genre,album,album_artist,duration,format)
                        VALUES ('root',?,'0',?,?,?,'Record','Various',180,'mp3')""",
                (str(i), f"Song {i}", f"Artist {i}", str(i)),
            )
            db.execute("INSERT INTO audio_features VALUES (?,?,0,?,?,?,?,?,?,?,?,?)",
                       (i, audio.VERSION, *groups[(i - 1) // 6]))

    chill = await (await client.post("/api/dj", json={"mood": "chill"})).json()
    workout = await (await client.post("/api/dj", json={"mood": "workout"})).json()
    assert chill["mode"] == workout["mode"] == "audio"
    assert set(chill["tracks"]) == set(range(1, 7))
    assert set(workout["tracks"]) == set(range(7, 13))
    assert len(chill["tracks"]) == DJ_BATCH
    assert set(chill["reasons"]) == {str(tid) for tid in chill["tracks"]}
    assert any("Chill mood" in reason for reasons in chill["reasons"].values() for reason in reasons)
    assert any("Workout mood" in reason for reasons in workout["reasons"].values() for reason in reasons)

    now = datetime.now(timezone.utc)
    baseline_other = dj_batch(data, 2, "auto", now=now)
    # A repeated finished track creates a positive sonic anchor; an early
    # skipped track must leave the eligible set for this profile alone.
    for _ in range(5):
        responded = await (await client.post("/api/history/1", json={})).json()
        assert (await client.put(
            f"/api/history/{responded['play']}", json={"track": 1, "outcome": "finish"}
        )).ok
    rejected = await (await client.post("/api/history/2", json={})).json()
    assert (await client.put(
        f"/api/history/{rejected['play']}", json={"track": 2, "outcome": "skip"}
    )).ok
    personalized = await (await client.post("/api/dj", json={})).json()
    assert 2 not in personalized["tracks"]
    assert sum(i in range(1, 7) for i in personalized["tracks"]) >= 4
    assert dj_batch(data, 2, "auto", now=now) == baseline_other
    next_batch = await (await client.post("/api/dj", json={
        "seed": personalized["tracks"][-1], "exclude": personalized["tracks"]
    })).json()
    assert len(next_batch["tracks"]) == DJ_BATCH
    assert not set(next_batch["tracks"]) & set(personalized["tracks"])
    assert len(set(next_batch["tracks"])) == DJ_BATCH

    exhausted = await (await client.post("/api/dj", json={
        "exclude": list(range(1, 19))
    })).json()
    assert exhausted["tracks"] == []
    with db:
        db.execute("DELETE FROM audio_features")
    fallback = await (await client.post("/api/dj", json={"mood": "focus"})).json()
    assert fallback["mode"] == "metadata"
    assert len(fallback["tracks"]) == DJ_BATCH and 2 not in fallback["tracks"]


async def test_dj_listening_styles_and_honest_local_reasons(library_dir, aiohttp_client):
    client = await aiohttp_client(create_app())
    await analyzed(client, 0)
    await client.post("/api/setup", json=ADMIN)
    await client.post("/api/users", json=OTHER)
    db, data = client.app[DB], client.app[LIB].data
    with db:
        for i in range(1, 19):
            db.execute(
                """INSERT INTO tracks(root,path,stamp,title,artist,genre,album,album_artist,duration,format)
                        VALUES ('root',?,'0',?,?,?,'Record','Various',180,'mp3')""",
                (str(i), f"Song {i}", f"Artist {i}", str(i)),
            )
        # Simulate known favorites with fresh history and untouched songs.
        for i in range(1, 7):
            db.execute("INSERT INTO likes VALUES(1,?)", (i,))
            db.execute("INSERT INTO history(user,track,outcome) VALUES(1,?,'finish')", (i,))
    familiar = await (await client.post("/api/dj", json={"discovery": "familiar"})).json()
    discover = await (await client.post("/api/dj", json={"discovery": "discover"})).json()
    default = await (await client.post("/api/dj", json={})).json()
    balanced = await (await client.post("/api/dj", json={"discovery": "balanced"})).json()
    assert familiar["discovery"] == "familiar"
    assert discover["discovery"] == "discover"
    assert default == balanced
    assert set(familiar["tracks"]) == set(range(1, 7))
    assert set(discover["tracks"]).isdisjoint(familiar["tracks"])
    for reasons in familiar["reasons"].values():
        assert "You liked this song." in reasons
        assert any("Sound measurements are unavailable" in reason for reason in reasons)
    for reasons in discover["reasons"].values():
        assert "Outside your recent listening rotation." in reasons
        assert not any("You liked" in reason or "measured sound fits" in reason for reason in reasons)
    other = dj_batch(data, 2, "auto", discovery="familiar")
    assert all("You liked this song." not in reasons for reasons in other["reasons"].values())
    assert all(any("learns your listening taste" in reason for reason in reasons)
               for reasons in other["reasons"].values())


async def test_dj_section_shortlist_uses_verified_cache_and_cold_bpm(library_dir, aiohttp_client):
    from apps.server.main import DJ_CUES
    from apps.server import dj_cues
    from tests.test_dj_cues import map_for, recording

    client = await aiohttp_client(create_app())
    await analyzed(client, 0)
    await client.post('/api/setup', json=ADMIN)
    db = client.app[DB]
    # Near-identical sound and preferences, with six initially preferred
    # candidates whose real intro grids are incompatible with the seed.
    with db:
        for i in range(1, 13):
            db.execute("""INSERT INTO tracks(root,path,stamp,title,artist,genre,album,album_artist,duration,format)
                           VALUES ('root',?,'0',?,?,?,'Record','Various',92,'wav')""",
                       (str(i),f'Song {i}',f'Artist {i}','Genre'))
            db.execute('INSERT INTO audio_features VALUES (?,?,0,?,?,?,?,?,?,?,?,?)',
                       (i,audio.VERSION,120,0.4,-20,'C major',690,.1,.3,12,.2))
    body={'seed':1, 'discovery':'balanced'}
    baseline = await (await client.post('/api/dj',json=body)).json()
    target = next(i for i in range(2,13) if i not in baseline['tracks'])
    source=map_for(recording())
    good=map_for(recording(boundary=None,phase=.10))
    bad=map_for(recording(boundary=None,interval=.37))
    assert dj_cues.pair_plan(source,good)['candidates']
    assert not dj_cues.pair_plan(source,bad)['candidates']
    cache=client.app[DJ_CUES]
    cold=await (await client.post('/api/dj',json={**body,'sections':True})).json()
    assert len(cold['tracks']) == DJ_BATCH
    assert not cache.pending and cache.worker is None
    # Catalogue-wide half/double BPM is only an advisory on cold start;
    # even with a plausible candidate the strict planner has no source proof.
    with db:
        db.execute('UPDATE audio_features SET bpm=95 WHERE track>1')
        db.execute('UPDATE audio_features SET bpm=60 WHERE track=?',(target,))
    advisory=await (await client.post('/api/dj',json={**body,'sections':True})).json()
    assert advisory['tracks'][0] == target, advisory
    plan=await (await client.post('/api/dj/plan',json={'current':1,'choices':[target],'sections':True})).json()
    assert not plan['ranked'][0]['candidates']
    assert not cache.pending and cache.worker is None
    with db:
        db.execute('UPDATE audio_features SET bpm=120')
    cache.ready[(1,'1','0')]={'status':'ready','map':source}
    for i in range(2,13):
        cache.ready[(i,str(i),'0')]={'status':'ready','map':good if i==target else bad}
    ranked=await (await client.post('/api/dj',json={**body,'sections':True})).json()
    assert ranked['tracks'][0] == target, (target,baseline,ranked)
    assert not cache.pending and cache.worker is None
    assert await (await client.post('/api/dj',json=body)).json() == baseline
    # Cached evidence from the wrong source stamp must not be preferred.
    cache.ready.pop((target,str(target),'0'))
    cache.ready[(target,str(target),'old')]={'status':'ready','map':good}
    assert (target,str(target),'0') not in cache.snapshot()
    cache.ready[(target,str(target),'0')]={'status':'ready','map':{**good,'version':-1}}
    assert (target,str(target),'0') not in cache.snapshot()
    # A cold target's inaccurate global BPM also cannot trump a known bad
    # measured source: no exits -> no section preference at all.
    cache.ready[(1,'1','0')]={'status':'ready','map':map_for(recording(boundary=None))}
    fallback=await (await client.post('/api/dj',json={**body,'sections':True})).json()
    assert fallback['tracks'][0] == baseline['tracks'][0]
    # Excluded/rejected candidates are never resurrected by their cues.
    cache.ready[(1,'1','0')]={'status':'ready','map':source}
    cache.ready[(target,str(target),'0')]={'status':'ready','map':good}
    excluded=await (await client.post('/api/dj',json={**body,'sections':True,'exclude':[target]})).json()
    assert target not in excluded['tracks']
    with db:
        db.execute("INSERT INTO history(user,track,outcome) VALUES(1,?,'skip')",(target,))
    rejected=await (await client.post('/api/dj',json={**body,'sections':True})).json()
    assert target not in rejected['tracks']
    assert (await client.post('/api/dj',json={**body,'sections':'true'})).status==400


async def test_sparse_verified_dj_journey_prefers_eligible_compatible_graph(library_dir,aiohttp_client):
    from apps.server.main import DJ_CUES
    from apps.server import dj_cues
    from tests.test_dj_cues import map_for,recording
    client=await aiohttp_client(create_app())
    await analyzed(client,0)
    await client.post('/api/setup',json=ADMIN)
    db=client.app[DB]
    with db:
        for i in range(1,31):
            db.execute("""INSERT INTO tracks(root,path,stamp,title,artist,genre,album,album_artist,duration,format)
                           VALUES ('root',?,'0',?,?,?,'Record','Various',92,'wav')""",
                       (str(i),f'Song {i}',f'Artist {i}','Genre'))
            db.execute('INSERT INTO audio_features VALUES (?,?,0,?,?,?,?,?,?,?,?,?)',
                       (i,audio.VERSION,120,.4,-20,'C major',690,.1,.3,12,.2))
            if 1<i<26:
                db.execute('INSERT INTO likes VALUES(1,?)',(i,))
                for _ in range(3):
                    db.execute("INSERT INTO history(user,track,outcome) VALUES(1,?,'finish')",(i,))
    good=map_for(recording()); bad=map_for(recording(interval=.37,boundary=None))
    assert dj_cues.pair_plan(good,good)['candidates']
    cache=client.app[DJ_CUES]
    maps={i:good if i==1 or i>=26 else bad for i in range(1,31)}
    for i,value in maps.items():
        cache.ready[(i,str(i),'0')]={'status':'ready','map':value}
    body={'seed':1,'discovery':'familiar'}
    assert not cache.store.path.exists()
    baseline=await (await client.post('/api/dj',json=body)).json()
    assert not cache.store.path.exists(), 'Ordinary DJ must not initialize its derived index'
    improved=await (await client.post('/api/dj',json={**body,'sections':True})).json()
    def safe(result):
        chain=[1]+result['tracks']
        return sum(bool(dj_cues.pair_plan(maps[a],maps[b])['candidates']) for a,b in zip(chain,chain[1:]))
    print('Sparse synthetic DJ safe joins:',safe(baseline),'->',safe(improved), 'of',DJ_BATCH)
    assert safe(baseline)==0
    assert safe(improved)>=4,improved
    assert len(set(improved['tracks']))==DJ_BATCH
    assert not cache.pending and not cache.preparation and cache.worker is None
    # A rejected track remains excluded from the broader verified window.
    rejected=improved['tracks'][0]
    with db:
        db.execute("INSERT INTO history(user,track,outcome) VALUES(1,?,'skip')",(rejected,))
    altered=await (await client.post('/api/dj',json={**body,'sections':True})).json()
    assert rejected not in altered['tracks']
