import assert from 'node:assert/strict'
import { spotifyTaste, spotifyLikes } from '../apps/web/taste-import.js'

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

const saved = { artist: 'The Lakes', track: 'Dawn', album: 'Harbor', uri: 'spotify:track:' + 'A'.repeat(22) }
const raw = { tracks: [saved, {...saved, artist:' THE LAKES '}, {...saved, uri:'spotify:episode:' + 'B'.repeat(22)},
  {...saved, uri:'spotify:local:artist:album:track:99'}, {...saved, album:''}],
  albums:[{artist:'Private album artist'}], username:'private username' }
const parsed = await spotifyLikes(file(raw))
assert.deepEqual(parsed, { entries:[{artist:'The Lakes', title:'Dawn', album:'Harbor'}], skipped:3 })
await assert.rejects(() => spotifyLikes(file([base])), /YourLibrary.json/)
await assert.rejects(() => spotifyLikes(file({playlists:[{tracks:[saved]}]})), /YourLibrary.json/)
await assert.rejects(() => spotifyLikes(file({tracks:[{...saved, uri:'spotify:episode:private'}]})), /No supported/)
await assert.rejects(() => spotifyLikes(file({tracks:Array(5001).fill(saved)})), /5,000/)
console.log('Spotify saved tracks: only saved music, private fields discarded, deduplication, unsupported and oversized files passed')
