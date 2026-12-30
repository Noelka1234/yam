import assert from 'node:assert/strict'
import { spotifyTaste } from '../apps/web/taste-import.js'

const now = Date.parse('2026-12-30T00:00:00Z')
const file = rows => { const raw = JSON.stringify(rows); return { size: raw.length, text: async () => raw } }
const base = { ts:'2026-12-29T11:00:00Z', ms_played: 200000,
  master_metadata_album_artist_name:'The Lakes', master_metadata_track_name:'Dawn',
  master_metadata_album_album_name:'Harbor', username:'do not send', ip_addr:'private', platform:'secret device' }
const extended = await spotifyTaste([file([base, base, {...base, master_metadata_track_name: 'Other', ms_played:300},
  {...base, master_metadata_track_name:'Podcast', episode_name:'Private podcast'}])], now)
assert.equal(extended.length, 1)
assert.deepEqual(Object.keys(extended[0]), ['artist','title','album','weight'])
assert.equal(extended[0].artist, 'The Lakes')
assert.equal(extended[0].title, 'Dawn')
assert.equal(extended[0].album, 'Harbor')
assert.equal(JSON.stringify(extended), JSON.stringify(await spotifyTaste([file([base])], now)))
const standard = [{endTime:'2026-12-29 12:00', artistName:'North', trackName:'Wave', msPlayed:150000}]
assert.equal((await spotifyTaste([file(standard)], now))[0].album, '')
await assert.rejects(() => spotifyTaste([file(standard),file([base])], now), /either standard or extended/)
await assert.rejects(() => spotifyTaste([file({username:'private'})], now), /not a recognized/)
await assert.rejects(() => spotifyTaste([file([{...base, ms_played: 1}])], now), /No usable/)
console.log('Spotify importer: privacy, dedupe, export variants and invalid inputs passed')
