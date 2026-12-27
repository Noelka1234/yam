import assert from 'node:assert/strict'
import { replayReport } from '../apps/web/replay.js'

const esc = v => String(v).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;')
const tracks = new Map([[1, { id: 1 }], [2, { id: 2 }]])
const fixture = {
  from: '2026-12-21', through: '2026-12-27',
  previousFrom: '2026-12-14', previousThrough: '2026-12-20',
  plays: 4, previousPlays: 1, uniqueTracks: 2, uniqueArtists: 1, activeDays: 2,
  finished: 3, skipped: 0, unknown: 1,
  days: Array.from({length: 7}, (_, i) => ({date: '2026-12-' + (21 + i), plays: i === 6 ? 4 : 0})),
  topTracks: [{id: 1, title: '<script>tone</script>', artist: 'Example', plays: 4, available: true}],
  topArtists: [{name: 'Example', plays: 4}],
  genres: [{name: 'Jazz', plays: 4, previousPlays: 1}],
  rediscover: [{id: 2, title: 'Signal', artist: 'Example', plays: 1, lastPlayed: '2026-11-24'}],
}
const render = (report, error) => replayReport({ report, error, period: 7, esc, cover: () => '', tracks, icon: () => '' })
const filled = render(fixture)
assert(filled.includes('&lt;script&gt;'))
assert(!filled.includes('<script>'))
assert(filled.includes('+3 plays'))
assert(filled.includes('Play rediscovery'))
assert(filled.includes('2026-11-24'))
assert(filled.includes('--bar-height:100%'))
assert.equal((filled.match(/class="replay-day"/g) || []).length, 7)
const empty = render({...fixture, plays: 0, previousPlays: 0, uniqueTracks: 0, uniqueArtists: 0, activeDays: 0,
  finished: 0, unknown: 0, days: fixture.days.map(d => ({...d, plays: 0})), topTracks: [], topArtists: [], genres: [], rediscover: []})
assert(empty.includes('No recorded plays yet'))
assert(!empty.includes('Play rediscovery'))
assert(!empty.includes('NaN'))
assert(render(null, 'Connection <lost>').includes('Connection &lt;lost&gt;'))
assert(render(null).includes('Preparing your listening report'))
console.log('Replay rendering checks passed')
