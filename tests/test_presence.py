"""Ephemeral presence is independent of queue state and profile-scoped."""
import aiohttp

from apps.server.main import PRESENCE, PRESENCE_TTL, PRESENCE_PER_PROFILE
from tests.test_server import ADMIN, OTHER, server  # noqa:F401

A = 'a' * 32
B = 'b' * 32
def beat(device=A, state='playing', **kwargs):
    return {'device': device, 'label': 'Browser', 'state': state,
            'track': 1, 'position': .3, **kwargs}

async def test_presence_isolated_and_expiring(server):
    c = server
    assert (await c.put('/api/presence', json=beat())).status == 401
    assert (await c.post('/api/setup', json=ADMIN)).status == 200
    assert (await c.post('/api/users', json=OTHER)).status == 201
    me = await (await c.get('/api/me')).json()
    header = {'X-Yam-Profile': me['profileKey']}
    assert (await c.put('/api/presence', json=beat())).status == 403
    assert (await c.put('/api/presence', json=beat(), headers={**header, 'Origin':'https://wrong.invalid'})).status == 403
    assert (await c.put('/api/presence', json=beat(), headers=header)).status == 200
    assert await (await c.put('/api/presence', json=beat(), headers=header)).json() == {'devices': []}
    async with aiohttp.ClientSession(cookie_jar=aiohttp.CookieJar(unsafe=True)) as phone:
        url = c.make_url
        assert (await phone.post(url('/api/login'), json=OTHER)).status == 200
        other = await (await phone.get(url('/api/me'))).json()
        h = {'X-Yam-Profile': other['profileKey']}
        assert await (await phone.put(url('/api/presence'), json=beat(B,'idle'), headers=h)).json() == {'devices':[]}
        assert (await phone.post(url('/api/login'), json=ADMIN)).status == 200
        async def read():
            r = await phone.put(url('/api/presence'), json=beat(B,'idle',label='Android'), headers=header)
            assert r.status == 200
            return (await r.json())['devices']
        seen = await read()
        assert len(seen) == 1 and seen[0]['state'] == 'playing'
        assert seen[0]['track']['id'] == 1 and seen[0]['position'] == .3
        assert set(seen[0]) == {'state','label','track','position'}
        assert (await c.put('/api/presence', json=beat(state='paused',position=80), headers=header)).status == 200
        seen = await read()
        assert seen[0]['state'] == 'paused' and seen[0]['position'] == 1
        assert (await c.put('/api/presence', json=beat(state='idle'), headers=header)).status == 200
        assert await read() == []
        await c.put('/api/presence', json=beat(), headers=header)
        for record in c.app[PRESENCE].values():
            record['seen'] -= PRESENCE_TTL
        assert await read() == []
        await c.put('/api/presence', json=beat(), headers=header)
        await c.post('/api/logout', json={})
        assert await read() == []
        assert (await phone.get(url('/api/me'))).status == 200
        assert (await (await phone.get(url('/api/me'))).json())['playback'] == me['playback']

async def test_presence_validation_and_bounds(server):
    c = server
    await c.post('/api/setup', json=ADMIN)
    header = {'X-Yam-Profile': (await (await c.get('/api/me')).json())['profileKey']}
    for bad in ({'device':'x'}, {'label':'free text'}, {'state':'unknown'}, {'track':True},
                {'position':-1}, {'position':True}, {'position':1e8}):
        assert (await c.put('/api/presence', json={**beat(), **bad}, headers=header)).status == 400
    assert (await c.put('/api/presence', json=beat(track=999), headers=header)).status == 404
    for i in range(PRESENCE_PER_PROFILE + 5):
        assert (await c.put('/api/presence', json=beat(format(i, '032x')), headers=header)).status == 200
    assert len(c.app[PRESENCE]) == PRESENCE_PER_PROFILE
