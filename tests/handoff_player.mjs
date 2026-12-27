// Test the real web player's explicit transfer logic with a controllable audio
// output. Browser integration coverage is also in handoff_browser.py.
import assert from 'node:assert/strict'
import { createPlayer } from '../apps/web/player.js'

const catalogue = new Map([
  [1, { id: 1, title: 'First', duration: 45 }],
  [2, { id: 2, title: 'Second', duration: 45 }],
])
let pending, writes = []
const api = async (path, method, data) => {
  writes.push({ path, method, data })
  if (path === 'handoff') pending = structuredClone(data)
  if (path === 'handoff/claim') return { playback: pending, revision: 'received' }
  return { revision: 'original' }
}

function device() {
  const elements = new Map()
  function element(id) {
    if (!elements.has(id)) elements.set(id, {
      attrs: {}, value: 0, style: { setProperty() {} },
      classList: { toggle() {} },
      setAttribute(key, value) { this.attrs[key] = value },
      querySelector() { return null },
      matches() { return false },
    })
    return elements.get(id)
  }
  const audio = {
    paused: true, ended: false, volume: 1, currentTime: 0,
    get src() { return this.source },
    set src(value) { this.source = value; this.currentTime = 0 },
    removeAttribute() { this.source = ''; this.currentTime = 0 },
    load() {},
    async play() {
      this.paused = false
      this.onplay?.()
      this.onplaying?.()
    },
    pause() {
      if (!this.paused) {
        this.paused = true
        this.onpause?.()
      }
    },
  }
  globalThis.window = {}
  globalThis.localStorage = { getItem: () => null }
  globalThis.document = {
    querySelector: selector => selector === 'audio' ? audio : element(selector.slice(1)),
    getElementById: element,
    body: { classList: { toggle() {} } },
    addEventListener() {},
    dispatchEvent() {},
  }
  const player = createPlayer({
    tracks: catalogue, state: {}, api, notify() {}, changed() {},
    played: async () => ({ play: 1 }), eq: {enabled: false, bands: Array(10).fill(0)},
    profile: 'fixture',
  })
  player.init()
  return { player, audio, element }
}

const source = device()
source.player.start([1, 2, 1], 1)
source.audio.currentTime = 12.375
source.element('shuffle').onclick({currentTarget: source.element('shuffle')})
source.element('repeat').onclick({currentTarget: source.element('repeat')})
source.element('repeat').onclick({currentTarget: source.element('repeat')})
await source.player.sendHandoff()
assert(source.audio.paused)
assert.deepEqual(pending, { queue: [2, 1, 1], index: 0, position: 12.375, repeat: 2 })
const count = writes.length
await source.player.save()
assert.equal(writes.length, count, 'source cannot send passive checkpoint after preparing transfer')

const destination = device()
destination.player.start([1])
await destination.player.resumeHandoff({ song: { id: 2 }, token: 'preview' })
assert.equal(destination.player.current().id, 2)
assert.deepEqual(destination.player.queue, pending.queue)
assert.equal(destination.audio.currentTime, 12.375)
assert(!destination.audio.paused)
assert.equal(destination.element('repeat').attrs['aria-label'], 'Repeat song')
assert.equal(destination.element('shuffle').attrs['aria-pressed'], false)
assert(source.audio.paused)
await destination.player.save()
assert.equal(writes.at(-1).method, 'PATCH')
assert.equal(writes.at(-1).data.revision, 'received')
console.log('Web player handoff logic passed')
