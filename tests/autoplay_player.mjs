// Test the actual browser player module with controllable diagnostic media.
// No real music or media files are needed, and no DOM/browser is required.
import assert from 'node:assert/strict'
import { createPlayer } from '../apps/web/player.js'

const nodes = new Map()
const element = (id) => {
  if (!nodes.has(id)) nodes.set(id, {
    innerHTML: '', classList: { toggle() {} },
    style: { setProperty() {} }, setAttribute() {}, matches() { return false },
    querySelector() { return {} },
  })
  return nodes.get(id)
}
let src
const media = {
  currentTime: 0, paused: true, ended: false, volume: 1,
  set src(value) { src = value; this.currentTime = 0; this.ended = false; this.paused = true },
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
const values = new Map()
globalThis.localStorage = { getItem(key) { return values.get(key) ?? null }, setItem(key, value) { values.set(key, value) } }
const tracks = new Map(Array.from({ length: 18 }, (_, i) => [
  i + 1, { id: i + 1, title: 'Test ' + (i + 1), duration: 180 },
]))

let calls = []
let resolve
let event = 0
const api = async (path, method, data) => {
  calls.push({ path, method, data })
  if (path.startsWith('autoplay/')) return new Promise(r => { resolve = r })
  if (path === 'me') return { revision: 'abc' }
  return {}
}
const config = {
  tracks, state: {}, api, notify() {}, changed() {},
  played: async () => ({ play: ++event }), eq: { enabled: false, bands: [] },
  profile: 'fixture',
}
const player = createPlayer(config)
const flush = () => new Promise(resolve => setImmediate(resolve))
const end = async () => {
  media.ended = true
  media.paused = true
  media.onended()
  await flush()
}
const requests = () => calls.filter(c => c.path.startsWith('autoplay/'))
const repeat = () => element('repeat').onclick({ currentTarget: element('repeat') })
player.init()
player.bindTransitions()
assert.equal(element('autoplay').checked, true)
player.start([1, 2])
await end()
assert.equal(player.current().id, 2)
assert.equal(requests().length, 0)
await end()
assert.deepEqual(requests()[0], { path: 'autoplay/2', method: 'POST', data: { exclude: [1,2] } })
resolve({ tracks: [1,3,3,4,99] })
await flush()
assert.deepEqual(player.queue, [1,2,3,4])
assert.equal(player.current().id, 3)
assert.equal(player.playing, true)
await end()
await end()
assert.deepEqual(requests().at(-1).data.exclude, [1,2,3,4])
resolve({ tracks: [] })
await flush()
assert.equal(player.playing, false)
assert.deepEqual(player.queue, [1,2,3,4])
// A stale response must not restart after the queue is replaced.
player.start([5])
await end()
player.start([6,7])
resolve({ tracks: [8] })
await flush()
assert.deepEqual(player.queue, [6,7])
assert.equal(player.current().id, 6)
const beforeRepeat = requests().length
repeat()
player.start([5])
await end()
assert.equal(player.current().id, 5)
assert.equal(requests().length, beforeRepeat)
repeat()
await end()
assert.equal(requests().length, beforeRepeat)
repeat()
element('next').onclick()
await flush()
assert.equal(requests().length, beforeRepeat)
player.start([5])
await end()
player.clear()
resolve({ tracks: [8] })
await flush()
assert.deepEqual(player.queue, [])
element('autoplay').checked = false
element('autoplay').onchange()
assert.equal(values.get('yam.autoplay.fixture'), 'false')
const beforeDisabled = requests().length
player.start([5])
await end()
assert.equal(requests().length, beforeDisabled)
const restored = createPlayer(config)
restored.init()
restored.bindTransitions()
assert.equal(element('autoplay').checked, false)
console.log('Natural album autoplay, duplication, exhaustion, stale response, repeat, manual skip and persistence checks passed')

// Browsers may deny access to storage altogether, or allow reads while
// refusing writes. Neither condition should prevent playback or conversion.
const storage = Object.getOwnPropertyDescriptor(globalThis, 'localStorage')
try {
  for (const blocked of [true, false]) {
    const full = {
      getItem() { return null },
      setItem() { throw new DOMException('Full', 'QuotaExceededError') },
      set mp3(_) { throw new DOMException('Full', 'QuotaExceededError') },
    }
    Object.defineProperty(globalThis, 'localStorage', {
      configurable: true,
      get() {
        if (blocked) throw new DOMException('Blocked', 'SecurityError')
        return full
      },
    })
    const session = createPlayer(config)
    session.init()
    session.start([1, 2])
    media.currentTime = 12
    const convert = element('convert')
    assert.equal(convert.checked, false)
    convert.checked = true
    convert.onchange({ target: convert })
    assert.equal(media.src, '/api/stream/1?format=mp3&start=12')
    assert.equal(session.playing, true)
    assert.equal(session.position(), 12)
    await session.save()
  }
} finally {
  Object.defineProperty(globalThis, 'localStorage', storage)
}
