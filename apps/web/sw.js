// Only static UI resources belong in the offline cache.
const cacheName = 'yam-shell-16'
const shell = [
  '/',
  '/app.js',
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
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()))
self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url)
  if (event.request.method !== 'GET' || url.origin !== location.origin || !shell.includes(url.pathname))
    return
  event.respondWith(
    fetch(event.request)
      .then(async (response) => {
        if (response.ok) {
          const cache = await caches.open(cacheName)
          await cache.put(url.pathname, response.clone())
        }
        return response
      })
      .catch(() => caches.open(cacheName).then((cache) => cache.match(url.pathname))),
  )
})
