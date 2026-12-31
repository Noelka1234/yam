import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import vm from 'node:vm'

const script = readFileSync(new URL('../apps/web/sw.js', import.meta.url), 'utf8')
const origin = 'http://localhost:8080'

function worker({ offline = false, failWrite = false } = {}) {
  const handlers = {}, removed = [], writes = []
  const cache = {
    async put(key, response) {
      if (failWrite) throw new DOMException('Full', 'QuotaExceededError')
      writes.push([key, await response.text()])
    },
    async match() { return new Response('cached shell') },
  }
  const current = vm.runInNewContext(script + '\ncacheName', {
    URL, location: { origin },
    self: {
      addEventListener(name, callback) { handlers[name] = callback },
      clients: { async claim() {} },
    },
    async fetch() {
      if (offline) throw new TypeError('Connection lost')
      return new Response('live shell')
    },
    caches: {
      async open() { return cache },
      async keys() { return [current, 'yam-shell-1', 'yam-shell-17', 'other-app', 'yam-shell-user'] },
      async delete(key) { removed.push(key) },
    },
  })
  async function dispatch(name, path = '/') {
    const pending = []
    let response
    handlers[name]({
      request: new Request(new URL(path, origin)),
      waitUntil(task) { pending.push(task) },
      respondWith(task) { response = task },
    })
    const result = await response
    await Promise.all(pending)
    return result?.text()
  }
  return { dispatch, removed, writes }
}

test('cache quota does not replace a successful response with stale UI', async () => {
  const shell = worker({ failWrite: true })
  assert.equal(await shell.dispatch('fetch', '/player.js'), 'live shell')
})

test('only shell files are stored and offline fallback uses the shell cache', async () => {
  const live = worker()
  for (const path of ['/api/stream/1', '/api/me', '/api/artists/stats?name=Signal', '/api/art/cover.jpg', 'https://other.invalid/app.js']) {
    assert.equal(await live.dispatch('fetch', path), undefined)
  }
  assert.equal(await live.dispatch('fetch', '/player.js'), 'live shell')
  assert.equal(await live.dispatch('fetch', '/taste-import.js'), 'live shell')
  assert.equal(await live.dispatch('fetch', '/artist-page.js'), 'live shell')
  assert.deepEqual(live.writes, [['/player.js', 'live shell'], ['/taste-import.js', 'live shell'], ['/artist-page.js', 'live shell']])
  assert.equal(await worker({ offline: true }).dispatch('fetch', '/player.js'), 'cached shell')
})

test('activation removes only obsolete Yam shell caches', async () => {
  const shell = worker()
  await shell.dispatch('activate')
  assert.deepEqual(shell.removed, ['yam-shell-1', 'yam-shell-17'])
})
