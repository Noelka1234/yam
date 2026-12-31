"""Taste imports are previewed locally, user-scoped and not Yam listening events."""

from datetime import datetime, timezone

from apps.server.main import DB, LIB, create_app
from apps.server.mixes import Recommendations, daily_mixes
from tests.test_recommendations import analyzed, library_dir
from tests.test_server import ADMIN, OTHER


def populate(db):
    with db:
        for i, artist, genre, title, album in [
            (1, 'The Lakes', 'Rock', 'Harbor', 'First'),
            (2, 'The Lakes', 'Rock', 'Harbor', 'Second'),
            (3, 'The Lakes', 'Rock', 'Dawn', 'First'),
            (4, 'North', 'Jazz', 'Wave', 'Other'),
            (5, 'North', 'Jazz', 'Glass', 'Other'),
            (6, 'South', 'Jazz', 'Night', 'Other'),
            (7, 'West', 'Jazz', 'East', 'Other'),
            (8, 'Sky', 'Jazz', 'Cloud', 'Other'),
        ]:
            db.execute('''INSERT INTO tracks(id,root,path,stamp,title,artist,genre,album,album_artist,duration,format)
                VALUES (?, 'fixture', ?, '0', ?, ?, ?, ?, ?, 180, 'wav')''',
                (i, str(i), title, artist, genre, album, artist))


def entry(artist, title, album='', weight=4):
    return dict(artist=artist,title=title,album=album,weight=weight)


async def test_taste_import_changes_ranking_and_preserves_privacy(library_dir, aiohttp_client):
    c = await aiohttp_client(create_app())
    await analyzed(c, 0)
    assert (await c.get('/api/taste')).status == 401
    assert (await c.put('/api/taste/manual', json={'artists':['The Lakes'], 'genres':[]})).status == 401
    assert (await c.post('/api/setup', json=ADMIN)).ok
    assert (await c.post('/api/users', json=OTHER)).ok
    db, data = c.app[DB], c.app[LIB].data
    populate(db)
    empty = await (await c.get('/api/taste')).json()
    assert empty['manual'] == {'artists': [], 'genres': []}
    assert empty['spotify']['tracks'] == 0
    before = await (await c.get('/api/me')).json()
    replay = await (await c.get('/api/replay?days=7')).json()
    now = datetime.now(timezone.utc)
    other_before = daily_mixes(data, 2, now)
    original = Recommendations(data, 1, now)
    entries = [entry(' the lakes ', 'harbor', 'first'),
               entry('THE LAKES', 'Harbor', 'First', 2),  # duplicate identity, bounded max
               entry('The Lakes', 'Harbor'),             # ambiguous across versions
               entry('The Lakes', 'Absent song'),        # artist only
               entry('Unknown artist', 'No'),            # cannot match
               entry('South', 'Night', 'Wrong album')]
    result = await c.post('/api/taste/spotify/preview', json={'entries': entries})
    assert result.ok
    stats = (await result.json())['spotify']
    assert stats == {'tracks':5,'matched':1,'ambiguous':1,'unmatched':3,'artists':2}
    assert db.execute('SELECT COUNT(*) FROM taste_import').fetchone()[0] == 0
    for _ in range(2):  # replace is idempotent
        applied = await c.put('/api/taste/spotify', json={'entries':entries})
        assert applied.ok and (await applied.json())['spotify'] == stats
    assert db.execute('SELECT COUNT(*) FROM taste_import WHERE user=1').fetchone()[0] == 5
    assert db.execute('SELECT COUNT(*) FROM taste_import WHERE user=2').fetchone()[0] == 0
    seeded = Recommendations(data, 1, now)
    assert seeded.taste.imported.tolist() == [4,0,0,0,0,0,0,0]
    assert seeded.taste.imported_artist[2] == 4
    assert seeded.taste.signal.tolist() == original.taste.signal.tolist() == [0] * 8
    assert seeded.score(seeded.match)[0] > original.score(original.match)[0]
    assert daily_mixes(data, 2, now) == other_before
    mixes = await (await c.get('/api/mixes')).json()
    rotation = mixes['mixes'][0]
    assert rotation['title'] == 'Taste picks'
    assert 1 in rotation['tracks']
    assert 1 not in mixes['mixes'][1]['tracks']
    assert rotation['duration'] == 180 * len(rotation['tracks'])
    assert 'The Lakes' in rotation['artists'] and 'Rock' in rotation['genres']
    assert any('imported Spotify' in reason for reason in rotation['reasons']['1'])
    dj = await (await c.post('/api/dj', json={'discovery':'familiar'})).json()
    assert 1 in dj['tracks'] and any('imported Spotify' in r for r in dj['reasons']['1'])
    after = await (await c.get('/api/me')).json()
    assert after['history'] == before['history'] and after['likes'] == before['likes']
    assert await (await c.get('/api/replay?days=7')).json() == replay
    # Real local dislike remains dominant over imported taste.
    played = await (await c.post('/api/history/1', json={})).json()
    assert (await c.put(f"/api/history/{played['play']}", json={'track':1,'outcome':'skip'})).ok
    dj = await (await c.post('/api/dj', json={'discovery':'familiar'})).json()
    assert 1 not in dj['tracks']
    assert (await c.put('/api/taste/manual', json={'artists':['North','north'], 'genres':['Jazz']})).ok
    picks = await (await c.get('/api/taste')).json()
    assert len(picks['manual']['artists']) == 1 and picks['manual']['genres'] == ['Jazz']
    assert (await c.post('/api/login', json=OTHER)).ok
    assert await (await c.get('/api/taste')).json() == empty
    assert (await c.delete('/api/taste/spotify')).ok
    assert (await c.post('/api/login', json=ADMIN)).ok
    assert (await (await c.get('/api/taste')).json())['spotify']==stats
    assert (await c.delete('/api/taste/spotify')).ok
    assert (await (await c.get('/api/taste')).json())['spotify']['tracks'] == 0
    assert (await (await c.get('/api/taste')).json())['manual']['genres'] == ['Jazz']


async def test_invalid_taste_summary_does_not_replace_existing(library_dir, aiohttp_client):
    c = await aiohttp_client(create_app())
    await analyzed(c, 0)
    await c.post('/api/setup', json=ADMIN)
    valid = {'entries':[entry('The Lakes','Dawn')]}
    assert (await c.put('/api/taste/spotify', json=valid)).ok
    for body in ({'entries':[]}, {'entries':[dict(entry('The Lakes','Dawn'), ip='example')]},
                 {'entries':[entry('The Lakes','Dawn',weight=55)]},
                 {'entries':[entry('The Lakes','Dawn',weight=True)]},
                 {'entries':[entry('a'*181,'Dawn')]},
                 {'uid':2, **valid}):
        assert (await c.put('/api/taste/spotify', json=body)).status == 400
    assert (await (await c.get('/api/taste')).json())['spotify']['tracks'] == 1
    assert (await c.put('/api/taste/manual', json={'artists':['The Lakes'],'genres':[], 'uid':2})).status == 400
    assert db_count(c.app[DB]) == 1


def db_count(db):
    return db.execute('SELECT COUNT(*) FROM taste_import').fetchone()[0]


async def test_saved_likes_are_explicit_additive_and_user_scoped(library_dir, aiohttp_client):
    c = await aiohttp_client(create_app())
    await analyzed(c, 0)
    endpoint = '/api/taste/spotify/likes'
    assert (await c.post(endpoint + '/preview', json={'entries': []})).status == 401
    await c.post('/api/setup', json=ADMIN)
    await c.post('/api/users', json=OTHER)
    db = c.app[DB]
    populate(db)
    with db:
        db.execute("""INSERT INTO tracks(id,root,path,stamp,title,artist,genre,album,album_artist,duration,format)
            VALUES (9, 'fixture', '9', '0', 'Harbor', 'The Lakes', 'Rock', 'Second', 'The Lakes', 180, 'wav')""")
        db.execute('INSERT INTO unavailable(track) VALUES(8)')
    assert (await c.put('/api/likes/3', json={})).ok
    assert (await c.post('/api/login', json=OTHER)).ok
    assert (await c.put('/api/likes/6', json={})).ok
    assert (await c.post('/api/login', json=ADMIN)).ok
    before = await (await c.get('/api/me')).json()
    replay = await (await c.get('/api/replay?days=7')).json()
    def saved(artist, title, album):
        return dict(artist=artist,title=title,album=album)
    entries = [saved(' the lakes ', 'harbor', 'FIRST'), saved('The Lakes','Harbor','First'),
               saved('The Lakes','Harbor','Second'), saved('The Lakes','Dawn','First'),
               saved('South','Night','Wrong album'), saved('Sky','Cloud','Other')]
    body = {'entries':entries}
    expected = {'tracks':5,'matched':2,'ambiguous':1,'unmatched':2,
                'already_liked':1,'new':1,'matches':[1,3]}
    preview = await c.post(endpoint+'/preview', json=body)
    assert preview.ok and await preview.json() == expected
    assert (await (await c.get('/api/me')).json())['likes'] == [3]
    assert (await c.put(endpoint, json=body)).status == 400  # explicit preview required
    assert (await c.put(endpoint, json={**body, 'matches':[2,3]})).status == 409
    assert (await c.put(endpoint, json={**body, 'matches':[1,3], 'uid':2})).status == 400
    assert (await c.post(endpoint+'/preview', json={'entries':[saved('South','Night','')]})).status == 400
    assert (await c.post(endpoint+'/preview', json={'entries':[dict(entries[0],uri='secret')]})).status == 400
    # Change an available match between preview and confirmation. No partial import.
    with db: db.execute('INSERT INTO unavailable(track) VALUES(1)')
    assert (await c.put(endpoint, json={**body,'matches':[1,3]})).status == 409
    assert (await (await c.get('/api/me')).json())['likes'] == [3]
    with db: db.execute('DELETE FROM unavailable WHERE track=1')
    applied = await c.put(endpoint, json={**body,'matches':[1,3]})
    assert applied.ok and await applied.json() == expected
    repeated = await c.put(endpoint, json={**body,'matches':[1,3]})
    assert repeated.ok and (await repeated.json())['new'] == 0
    after = await (await c.get('/api/me')).json()
    assert set(after['likes']) == {1,3}
    assert before['history'] == after['history']
    assert await (await c.get('/api/replay?days=7')).json() == replay
    assert (await (await c.get('/api/taste')).json())['spotify']['tracks'] == 0
    assert (await c.post('/api/login', json=OTHER)).ok
    assert (await (await c.get('/api/me')).json())['likes'] == [6]
