// Only static UI resources belong in the offline cache.
const cacheName = 'yam-shell-22'
const shell = [
  '/',
  '/app.js',
  '/taste-import.js',
  '/artist-page.js',
  '/glass.js',
  '/glass.css',
  '/replay.js',
  '/replay.css',
  '/player.js',
  '/equalizer.js',
  '/timeline.js',
  '/smart-transition.js',
  '/transition-editor.js',
  '/presence.js',
  '/media-timeline.js',
  '/customize.js',
  '/art.js',
  '/icons.js',
  '/style.css',
  '/manifest.webmanifest',
  '/icon.svg',
  '/icon-192.png',
  '/icon-512.png',
]
self.addEventListener('install', (event) =>
  event.waitUntil(
    caches
      .open(cacheName)
      .then((cache) => cache.addAll(shell))
      .then(() => self.skipWaiting()),
  ),
)
self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim())
  // The new shell finished installing. Reclaim only older Yam versions.
  event.waitUntil(caches.keys().then((keys) => Promise.all(
    keys.filter((key) => key !== cacheName && /^yam-shell-\d+$/.test(key))
      .map((key) => caches.delete(key)),
  )).catch(() => {}))
})
self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url)
  if (event.request.method !== 'GET' || url.origin !== location.origin || !shell.includes(url.pathname))
    return
  event.respondWith(
    fetch(event.request)
      .then((response) => {
        // Cache storage can be full or denied. A failed write must never
        // discard a working network response or substitute an older module.
        if (response.status === 200) {
          const copy = response.clone()
          event.waitUntil(caches.open(cacheName)
            .then((cache) => cache.put(url.pathname, copy))
            .catch(() => {}))
        }
        return response
      }, () => caches.open(cacheName).then((cache) => cache.match(url.pathname))),
  )
})
