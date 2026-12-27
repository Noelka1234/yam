// Test the actual browser player module with controllable diagnostic media.
// No real music or media files are needed, and no DOM/browser is required.
import assert from 'node:assert/strict'
import { createPlayer } from '../apps/web/player.js'

const nodes = new Map()
const element = (id) => {
  if (!nodes.has(id)) nodes.set(id, {
    innerHTML: '', classList: { toggle() {} },
    style: { setProperty() {} }, setAttribute() {}, matches() { return false },
    querySelector() { return null },
  })
  return nodes.get(id)
}
let src
const media = {
  currentTime: 0, paused: true, ended: false, volume: 1,
  set src(value) { src = value; this.currentTime = 0 },
  get src() { return src },
  removeAttribute() { src = null; this.currentTime = 0 },
  load() { this.paused = true },
  async play() { this.paused = false; this.onplay?.(); this.onplaying?.() },
  pause() { this.paused = true; this.onpause?.() },
}
globalThis.document = {
  querySelector(selector) { return selector === 'audio' ? media : element(selector.slice(1)) },
  getElementById: element,
  body: element('body'),
  addEventListener() {},
  dispatchEvent() {},
}
globalThis.window = {}
globalThis.localStorage = { getItem() { return null } }
const tracks = new Map(Array.from({ length: 18 }, (_, i) => [
  i + 1, { id: i + 1, title: 'Test ' + (i + 1), duration: 180 },
]))
let calls = []
let refill
let event = 0
const api = async (path, method, data) => {
  calls.push({ path, method, data })
  if (path === 'dj') {
    if (!data.exclude) return { tracks: [1, 2, 3, 4, 5, 6], mode: 'audio', reasons: { 1: ['You liked this song.'] } }
    return await new Promise(resolve => { refill = resolve })
  }
  if (path === 'me') return { revision: 'abc' }
  return {}
}
const player = createPlayer({
  tracks, state: {}, api, notify() {}, changed() {},
  played: async () => ({ play: ++event }), eq: { enabled: false, bands: [] },
  profile: 'fixture',
})
const flush = () => new Promise(resolve => setImmediate(resolve))
player.init()
await player.startDj('auto', 'discover')
assert.deepEqual(calls.find(c => c.path === 'dj').data, { mood: 'auto', discovery: 'discover' })
assert.deepEqual(player.djReason(), ['You liked this song.'])
assert.deepEqual(player.queue, [1, 2, 3, 4, 5, 6])
assert.equal(player.current().id, 1)
for (let i = 0; i < 3; i++) {
  await element('next').onclick()
  await flush()
}
assert.equal(player.current().id, 4)
assert.ok(calls.some(c => c.path === 'history/3' && c.data?.outcome === 'skip'))
assert.ok(refill)
const continuation = calls.find(c => c.path === 'dj' && c.data.exclude)
assert.deepEqual(continuation.data, { mood: 'auto', discovery: 'discover', seed: 6, exclude: [1, 2, 3, 4, 5, 6] })
refill({ tracks: [7, 8, 9, 10, 11, 12], reasons: { 10: ['Outside your recent listening rotation.'] } })
await flush()
assert.deepEqual(player.queue, Array.from({ length: 12 }, (_, i) => i + 1))
assert.equal(player.current().id, 4)
assert.equal(player.position(), 0)
for (let i = 0; i < 6; i++) {
  await element('next').onclick()
  await flush()
}
assert.equal(player.current().id, 10)
assert.deepEqual(player.djReason(), ['Outside your recent listening rotation.'])
// Supersede an outstanding DJ refill with an ordinary queue: the stale
// result cannot mutate it even after the promise resolves.
const requestCount = calls.filter(c => c.path === 'dj').length
player.start([16, 17, 18])
refill({ tracks: [13, 14, 15] })
await flush()
assert.deepEqual(player.queue, [16, 17, 18])
assert.deepEqual(player.djReason(10), [])
await element('next').onclick()
await flush()
assert.equal(calls.filter(c => c.path === 'dj').length, requestCount)
console.log('Yam DJ player queue continuation and stale-response protection passed')
