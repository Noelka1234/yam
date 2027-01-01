import { appearance, illuminate, isGlass } from './glass.js'
import { createCustomizations } from './customize.js'
import { icon } from './icons.js'
import { sleeve } from './art.js'
import { clock, createPlayer } from './player.js'
import { replayReport } from './replay.js'
import { openTransitionEditor } from './transition-editor.js'
import { createPresence } from './presence.js'
import { spotifyTaste, spotifyLikes } from './taste-import.js'
import { artistCollections } from './artist-page.js'

const $ = (selector) => document.querySelector(selector)
const all = (selector) => [...document.querySelectorAll(selector)]
const root = $('#root'),
  dialog = $('dialog'),
  menu = $('#menu')
const reduced = matchMedia('(prefers-reduced-motion: reduce)')
const esc = (value) =>
  String(value ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;')
const brand = '<div class="brand"><img src="/icon.svg" width="36" alt="">Yam</div>'
const btn = (action, symbol, label, attr = '') =>
  `<button data-act="${action}" title="${esc(label)}" aria-label="${esc(label)}" ${attr}>${icon(symbol)}</button>`
const tracks = new Map()
const artistPortraits = new Map()
const artistPortraitCredits = new Map()
const libraryViews = new Map()
const sortablePage = () => ['songs', 'search', 'likes'].includes(page)
const libraryView = () => {
  if (!libraryViews.has(page)) libraryViews.set(page, { sort: 'default', genre: '' })
  return libraryViews.get(page)
}
const librarySorts = { default: 'Library order', title: 'Title A–Z', artist: 'Artist A–Z', album: 'Album A–Z', shortest: 'Shortest first', longest: 'Longest first' }
const genreKey = (track) => track.genre?.trim() ? 'genre:' + track.genre.trim().toLowerCase() : 'missing'
const textOrder = (a, b) => String(a || '').localeCompare(String(b || ''), undefined, { sensitivity: 'base', numeric: true })
function libraryTools(input) {
  const view = libraryView()
  const genres = new Map()
  for (const track of input) genres.set(genreKey(track), track.genre?.trim() || 'Untagged')
  if (view.genre && !genres.has(view.genre)) view.genre = ''
  const options = [['', 'All genres'], ...[...genres].sort((a, b) => textOrder(a[1], b[1]))]
  const select = (id, label, entries, value) => `<label>${label}<select id="${id}" aria-label="${label}">${entries.map(([key, name]) => `<option value="${esc(key)}"${value === key ? ' selected' : ''}>${esc(name)}</option>`).join('')}</select></label>`
  const toolbar = `<div class="library-tools">${select('library-sort', 'Sort by', Object.entries(librarySorts), view.sort)}${select('library-genre', 'Genre', options, view.genre)}</div>`
  const filtered = view.genre ? input.filter((track) => genreKey(track) === view.genre) : input.slice()
  const compare = (a, b) => {
    if (view.sort === 'shortest' || view.sort === 'longest') return (a.duration - b.duration) * (view.sort === 'longest' ? -1 : 1) || textOrder(a.title, b.title)
    return textOrder(a[view.sort], b[view.sort]) || textOrder(a.artist, b.artist) || textOrder(a.album, b.album) || textOrder(a.title, b.title)
  }
  if (view.sort !== 'default') filtered.sort(compare)
  return { rows: filtered, toolbar }
}
let me,
  presence,
  player,
  custom,
  preview,
  replayPeriod = 7, replayData, replayError, replayRequest = 0,
  savingTheme = false,
  drawerStart = 0,
  unavailable = 0,
  page = 'home',
  selected,
  rows = [],
  albums = [],
  artistNames = [],
  limit = 80
let artistStats, artistStatsError, artistStatsRequest = 0, artistReleaseLimit = 12
let displayOwned = false, displayTimer
let lyricsOn = false, lyricsTrack = null, lyricsData = null, lyricsRequest = 0, lyricsTimer, lyricsError = false
function stopLyrics() {
  clearInterval(lyricsTimer)
  lyricsTimer = null
  lyricsTrack = null
  lyricsData = null
  lyricsError = false
  lyricsRequest++
}
function updateLyrics() {
  const stage = $('#tv-lyrics')
  if (!stage || !lyricsOn || !lyricsData?.synced) return
  const lines = lyricsData.lines
  const ms = player.position() * 1000
  let lo = 0, hi = lines.length
  while (lo < hi) {
    const mid = (lo + hi) >>> 1
    if (lines[mid].time_ms <= ms) lo = mid + 1
    else hi = mid
  }
  const active = lo - 1
  if (stage.dataset.active === String(active)) return
  stage.dataset.active = active
  const start = Math.max(0, active - 1)
  const end = Math.min(lines.length, Math.max(0, active) + 3)
  stage.replaceChildren(...lines.slice(start, end).map((line, index) => {
    const el = document.createElement('p')
    el.textContent = line.text || '♪'
    const current = start + index === active
    el.className = current ? 'lyric-active' : 'lyric-muted'
    if (current) el.setAttribute('aria-current', 'true')
    return el
  }))
}
function paintLyrics() {
  const stage = $('#tv-lyrics')
  if (!stage) return
  delete stage.dataset.active
  if (!lyricsData?.lines?.length) {
    stage.textContent = lyricsError ? 'Lyrics unavailable. Try again.' : lyricsData ? 'No local lyrics for this song.' : 'Loading lyrics…'
    return
  }
  if (lyricsData.synced) updateLyrics()
  else {
    stage.replaceChildren(...lyricsData.lines.map(line => {
      const p = document.createElement('p')
      p.textContent = line.text
      return p
    }))
    stage.classList.add('lyrics-untimed')
    stage.tabIndex = 0
    stage.setAttribute('aria-label', 'Unsynchronized lyrics')
  }
}
function syncLyrics() {
  if (page !== 'display' || !lyricsOn || !player.current()) return stopLyrics()
  const id = player.current().id
  if (lyricsTrack !== id) {
    stopLyrics()
    lyricsTrack = id
    const request = ++lyricsRequest
    api('lyrics/' + id).then(data => {
      if (request !== lyricsRequest || page !== 'display' || player.current()?.id !== id) return
      lyricsData = data
      paintLyrics()
    }).catch(() => {
      if (request !== lyricsRequest) return
      lyricsError = true
      paintLyrics()
    })
  }
  paintLyrics()
  if (!lyricsTimer) lyricsTimer = setInterval(updateLyrics, 150)
}
let daily = { mixes: [] },
  activeMix = 0,
  toastTimer,
  scanRevision,
  audioRevision,
  analysisStatus,
  menuTrack,
  socket,
  mixRefreshTimer,
  mixRefreshRequest = 0
const lists = () => me.playlists.find((p) => p.id === selected)
const icons = {
  home: 'home',
  mixes: 'disc',
  songs: 'music',
  albums: 'albums',
  artists: 'user',
  likes: 'heart',
  history: 'time',
  replay: 'radio',
  queue: 'queue',
  settings: 'user',
}
const labels = {
  home: 'Home',
  mixes: 'Mixes',
  songs: 'Songs',
  albums: 'Albums',
  artists: 'Artists',
  likes: 'Liked songs',
  history: 'Recently played',
  replay: 'Yam Replay',
  queue: 'Play queue',
  settings: 'Profiles & settings',
}

async function api(path, method = 'GET', body = {}) {
  const options = { method, headers: {}, signal: AbortSignal.timeout(45000) }
  if (me?.profileKey) options.headers['X-Yam-Profile'] = me.profileKey
  if (method !== 'GET') {
    options.headers['Content-Type'] = 'application/json'
    options.body = JSON.stringify(body)
    options.keepalive = options.body.length < 50000
  }
  const response = await fetch('/api/' + path, options).catch((error) => {
    throw Error(
      error.name === 'TimeoutError'
        ? 'The server took too long to respond.'
        : 'Connection lost. Check your server and try again.',
    )
  })
  if (response.status === 401 && me) location.reload()
  const data = await response.json().catch(() => ({ error: 'Server error' }))
  if (!response.ok) {
    if (response.status === 409 && data.error?.startsWith('Profile changed')) location.reload()
    throw Object.assign(Error(data.error || 'Request failed'), { status: response.status })
  }
  return data
}
function notify(text, ok = false) {
  const el = $('#toast')
  el.innerHTML = (ok ? icon('check') : '') + esc(text)
  el.classList.add('open')
  clearTimeout(toastTimer)
  toastTimer = setTimeout(() => el.classList.remove('open'), 2900)
}
function burst(target, heart = false) {
  if (reduced.matches || document.body.dataset.glass || !target) return
  const { left, top, width, height } = target.getBoundingClientRect()
  for (let i = 0; i < (heart ? 10 : 48); i++) {
    const p = document.createElement('i'),
      angle = Math.random() * Math.PI * 2
    const radius = heart ? 25 : 60 + Math.random() * 180
    p.className = heart ? 'spark' : 'confetti'
    p.style.cssText = `top:${top + height / 2}px;left:${left + width / 2}px;background:${['var(--accent)', 'var(--text)', 'var(--dim)', 'var(--accent)'][i % 4]}`
    document.body.append(p)
    p.animate(
      [
        { transform: 'scale(.4)' },
        { opacity: 1, offset: 0.35 },
        {
          transform: `translate(${Math.cos(angle) * radius}px,${Math.sin(angle) * radius + (heart ? 0 : 55)}px) rotate(370deg)`,
          opacity: 0,
        },
      ],
      { duration: heart ? 420 : 1060, easing: 'ease-out' },
    ).onfinish = () => p.remove()
  }
}
function fail(form, message) {
  form.querySelector('.error').textContent = message
  form.classList.remove('shake')
  void form.offsetWidth
  form.classList.add('shake')
}
const credentials = (
  setup,
) => `<label>Username<span class="field">${icon('user')}<input name="name" autocomplete="username" required maxlength="60" placeholder="Your name"></span></label>
  <label>Password<span class="field">${icon('lock')}<input name="password" type="password" required minlength="8" maxlength="256" placeholder="${setup ? 'At least 8 characters' : 'Your password'}" autocomplete="${setup ? 'new' : 'current'}-password"></span></label>`
// A setup link is an ephemeral capability, never an address parameter or
// saved setting. Strip the fragment before rendering or fetching API state.
let setupToken = /^#yam-setup=([A-Za-z0-9_-]{43})$/.exec(location.hash)?.[1]
if (location.hash.startsWith('#yam-setup=')) {
  history.replaceState(history.state, '', location.pathname + location.search)
}
// Paste/open a fresh fragment on the existing setup tab as well as a new tab.
window.addEventListener('hashchange', () => {
  if (location.hash.startsWith('#yam-setup=')) location.reload()
})

function signIn({ setup, keyRequired, localSetupRequired }) {
  if (setup && localSetupRequired && !setupToken) {
    root.innerHTML = `<main class="welcome">
      <section class="poster">${brand}${sleeve(0)}<div class="tagline">Your Audio Machine</div></section>
      <section class="entry"><form id="auth">
        <small><i class="dot"></i> SERVER SETUP</small>
        <h1>Set up Yam privately</h1>
        <p>To protect your new library, create the first profile from a private setup link. On the Docker host, open a terminal in your Yam installation directory and run:</p>
        <p class="setup-help"><code>docker compose exec music python -m apps.server.bootstrap</code></p>
        <p>Open the link it prints here and choose your username and password. If this server uses another port, add <code>--url http://127.0.0.1:YOUR_PORT</code>. On a remote host use an SSH tunnel or a trusted HTTPS address.</p>
        <button type="button" class="primary" id="setup-refresh">Check again ${icon('arrow')}</button>
      </form></section></main>`
    $('#setup-refresh').onclick = () => location.reload()
    return
  }
  if (!setup || keyRequired) setupToken = undefined
  root.innerHTML = `<main class="welcome">
    <section class="poster">${brand}${sleeve(0)}<div class="tagline">Your Audio Machine</div></section>
    <section class="entry"><form id="auth">
      ${setup ? '<small><i class="dot"></i> SERVER SETUP</small>' : ''}
      <h1>${setup ? 'Create your profile' : 'Welcome back'}</h1>
      <p>${setup ? 'Your first profile is the administrator. It manages listeners and the music library.' : 'Sign in to your music library.'}</p>
      ${credentials(setup)}
      ${keyRequired ? '<label>Setup key<input name="key" type="password" autocomplete="off" required aria-describedby="setup-help"></label><p class="setup-help" id="setup-help">Find SETUP_KEY in the server’s private .env file. Enter only its value.</p>' : setup && localSetupRequired ? '<p class="setup-help">Private setup link ready. Choose your administrator credentials. If it expires, run the setup link command again.</p>' : ''}
      <div class="error" role="alert"></div>
      <button class="primary">${setup ? 'Create profile' : 'Sign in'} ${icon('arrow')}</button>
      <button type="button" class="address" data-act="server">${icon('server', 17)} ${esc(location.host)} ${icon('down', 15)}</button>
    </form></section></main>`
  $('#auth').onsubmit = async (e) => {
    e.preventDefault()
    const form = e.target
    form.querySelector('.primary').disabled = true
    try {
      const details = Object.fromEntries(new FormData(form))
      if (setup && localSetupRequired) details.setupToken = setupToken
      await api(setup ? 'setup' : 'login', 'POST', details)
      setupToken = undefined
      await boot()
      notify('Connected to your server', true)
    } catch (error) {
      fail(form, error.message)
      form.querySelector('.primary').disabled = false
    }
  }
}
function modal(title, fields, submit, handler) {
  dialog.innerHTML = `<form><div class="heading"><h2>${esc(title)}</h2>${btn('dismiss', 'close', 'Close', 'type="button"')}</div>
    ${fields}<div class="error" role="alert"></div><button class="primary">${esc(submit)}</button></form>`
  dialog.showModal()
  dialog.querySelector('form').onsubmit = async (e) => {
    e.preventDefault()
    e.submitter.disabled = true
    try {
      await handler(Object.fromEntries(new FormData(e.target)))
      dialog.close()
    } catch (error) {
      fail(e.target, error.message)
    } finally {
      e.submitter.disabled = false
    }
  }
}
function changeServer() {
  modal(
    'Connect to server',
    `<label>Server URL or IP<input name="url" required value="${esc(location.origin)}" placeholder="192.168.1.20:8080"></label>
    <p>Opens the server in this window. Sign in there to access its library.</p>`,
    'Open server',
    ({ url }) => {
      if (!/^[a-z]+:\/\//i.test(url)) url = 'http://' + url
      const next = new URL(url)
      if (
        !['http:', 'https:'].includes(next.protocol) ||
        next.username ||
        next.password ||
        next.pathname !== '/' ||
        next.search ||
        next.hash
      )
        throw Error('Enter a server origin with an optional port')
      location.assign(next.origin)
    },
  )
}
function avatars() {
  const names = [me.name, ...me.profiles.filter((n) => n !== me.name)]
  return `<button class="avatars" data-act="settings" aria-label="Profiles and settings" title="Profiles and settings">${names
    .slice(0, 4)
    .map((n) => `<span title="${esc(n)}">${esc(n[0].toUpperCase())}</span>`)
    .join('')}${icon('down', 16)}</button>`
}
function navigation() {
  $('#nav').innerHTML =
    ['home', 'mixes', 'songs', 'albums', 'artists', 'likes', 'history', 'replay']
      .map((key) => `<button data-act="${key}">${icon(icons[key])}${labels[key]}</button>`)
      .join('') +
    `<div class="heading"><small>PLAYLISTS</small>${btn('create', 'plus', 'New playlist')}</div>` +
    me.playlists
      .map(
        (p) =>
          `<button data-act="playlist" data-id="${p.id}">${icon('list')}<span>${esc(p.name)}</span></button>`,
      )
      .join('') +
    (!me.playlists.length ? '<button data-act="create" class="subtle">Create a playlist</button>' : '')
  $('#people').innerHTML = avatars()
  markPage()
}
function markPage() {
  all('#nav button').forEach((b) =>
    b.classList.toggle(
      'active',
      b.dataset.act === (page === 'daily' ? 'mixes' : page) &&
        (page !== 'playlist' || +b.dataset.id === selected),
    ),
  )
}
function shell() {
  root.innerHTML = `<aside>${brand}${btn('sidebar', 'close', 'Close navigation', 'class="mobile"')}
    <nav id="nav"></nav>
    <button id="connection" data-act="settings" hidden><i class="dot"></i><span></span></button></aside>
    <button id="shade" data-act="sidebar" aria-label="Dismiss navigation"></button>
    <main class="library">
      <header>${btn('sidebar', 'bars', 'Navigation', 'class="mobile"')}
        <div class="search">${icon('search')}<input id="query" type="text" placeholder="Search songs, artists, albums" aria-label="Search">
        ${btn('clear', 'close', 'Clear search', 'hidden')}</div>
        <div class="quick"><div class="blob"><i></i><i></i><i></i></div>
        ${btn('quick', 'plus', 'Quick actions', 'aria-expanded="false"')}
        ${btn('create', 'list', 'New playlist', 'tabindex="-1"')}
        ${me.admin ? btn('scan', 'scan', 'Scan library', 'tabindex="-1"') : btn('likes', 'heart', 'Liked songs', 'tabindex="-1"')}</div>
        <div id="people"></div>
      </header>
    <div id="preview-tools" hidden><span>Preview</span>
      <button data-act="cancelTheme">Cancel</button><button data-act="saveTheme" class="primary">Save</button>
    </div>
      <p id="remote-presence" role="status" hidden></p>
      <section id="content" tabindex="-1"><div class="grid">${'<div class="skeleton"></div>'.repeat(6)}</div></section>
    </main>
    <section id="up-next" aria-label="Play queue" tabindex="-1" hidden></section>
    <footer><div id="now"></div>
      <div class="transport"><div class="controls">
        ${btn('', 'shuffle', 'Shuffle', 'id="shuffle" aria-pressed="false"')}
        ${btn('', 'prev', 'Previous', 'id="prev"')}${btn('', 'play', 'Play', 'id="toggle"')}
        ${btn('', 'next', 'Next', 'id="next"')}${btn('', 'repeat', 'Repeat queue', 'id="repeat" aria-pressed="false"')}</div>
        <div class="timeline"><span id="elapsed">0:00</span><input id="seek" aria-label="Seek" type="range" min="0" step=".1" value="0"><span id="duration">0:00</span></div>
      </div>
      <div class="tools">${btn('eq', 'eq', 'Equalizer', 'id="equalizer"')}${btn('queue', 'queue', 'Play queue')}${btn('', 'volume', 'Mute', 'id="mute"')}
        <input id="volume" aria-label="Volume" type="range" min="0" max="1" step=".01" value="1"></div>
    </footer>
    <label id="conversion" hidden><input type="checkbox" id="convert"><span class="box">${icon('check', 16)}</span>Stream as MP3 on this device</label>`
  navigation()
  const query = $('#query')
  searchHint()
  query.oninput = () => {
    $('[data-act="clear"]').hidden = !query.value
    go(query.value ? 'search' : 'home', null, false)
  }
}
function cover(t) {
  if (!t) return '<span class="cover blank">' + icon('disc', 32) + '</span>'
  if (t.art && /\.(png|webp|gif|jpg)$/.test(t.art))
    return `<img class="cover" loading="lazy" src="/api/art/${esc(t.art)}" alt="">`
  let hash = 0
  for (const char of t.album + t.album_artist) hash = (hash * 31 + char.charCodeAt(0)) >>> 0
  return `<span class="cover abstract motif${hash % 4}" style="--h:${hash % 360};--rot:${hash % 120}deg"></span>`
}
// Offline artist identity: optional local portrait, otherwise initials.
function artistAvatar(name) {
  const words = String(name).normalize('NFC').match(/[\p{L}\p{N}]+/gu) || []
  const initials = words.slice(0, 2).map(word => Array.from(word)[0].toLocaleUpperCase()).join('') || '?'
  let hash = 0
  for (const char of String(name).normalize('NFC')) hash = (hash * 31 + char.codePointAt(0)) >>> 0
  const art = artistPortraits.get(name)
  const portrait = /^[a-f0-9]{64}\.(jpg|png|webp)$/.test(art || '')
    ? `<img class="artist-portrait" loading="lazy" src="/api/art/${esc(art)}" alt="">` : ''
  return `<span class="cover artist-avatar" aria-hidden="true" style="--artist-hue:${hash % 360}">${esc(initials)}${portrait}</span>`
}
function artistPhotoCredit(name) {
  const credit = artistPortraitCredits.get(name)
  if (!credit) return ''
  const fields = [['title', 'Photo'], ['creator', 'By'], ['source', 'Source'], ['license', 'License'], ['license_url', 'License URL'], ['changes', 'Changes']]
  return `<details class="artist-photo-credit"><summary>Photo credit</summary>${fields.filter(([key]) => credit[key]).map(([key, label]) => `<p><b>${label}:</b> ${esc(credit[key])}</p>`).join('')}</details>`
}
const likeButton = (id) =>
  btn('like', 'heart', 'Like song', `data-id="${id}" aria-pressed="${me.likes.includes(id)}"`)
// The player also calls changed() for queue edits, restores and DJ refills.
// Animate only when it actually moves to another song, not on those redraws.
let displayedTrack
function playerChanged() {
  const t = player.current()
  const trackChanged = displayedTrack != null && t != null && displayedTrack !== t.id
  displayedTrack = t?.id
  illuminate(t)
  $('#now').innerHTML =
    `<button id="now-info" data-act="now" aria-label="Now playing" ${t ? '' : 'disabled'}>${cover(t)}<div class="text-reveal now-copy"><small id="play-status" class="${$('.playing') ? 'shine' : ''}">${player.playing ? 'Now playing' : 'Paused'}</small>
    <b>${esc(t?.title || 'Nothing playing')}</b><span>${esc(t?.artist || 'Choose a song')}</span><span id="custom-caption" hidden></span></div></button>${t ? likeButton(t.id) : ''}`
  const queue = $('.tools [data-act="queue"]')
  if (!$("#up-next").hidden) drawQueue()
  queue.innerHTML = icon('queue') + `<sup class="pop">${player.queue.length}</sup>`
  if (['queue', 'now', 'display'].includes(page)) render()
  else all('.row').forEach((row) => row.classList.toggle('current', +row.dataset.id === t?.id))
  syncDjCard()
  if (trackChanged && !reduced.matches) {
    for (const art of all('#now-info > .cover, .listening-cover > .cover, .tv-art > .cover'))
      art.classList.add('track-incoming-art')
    for (const copy of all('#now-info > .now-copy, .listening h1, .listening .artist-link, .listening .record-link, .tv-copy > h1, .tv-copy > p'))
      copy.classList.add('track-incoming-copy')
    $('.tv-backdrop')?.classList.add('track-incoming-backdrop')
  }
}
function go(next, id = null, clear = true, fromHistory = false) {
  closeQueue()
  if (!fromHistory && player) {
    const replace = next === page && (id === selected || next === 'search')
    const entry = { page: next, id, query: clear ? '' : $('#query').value, profile: me.profileKey }
    if (replace) history.replaceState(entry, '')
    else history.pushState(entry, '')
  }
  if (clear) {
    $('#query').value = ''
    $('[data-act="clear"]').hidden = true
  }
  if (next === 'home' || next === 'mixes') refreshMixes()
  page = next
  if (page === 'replay') void refreshReplay()
  document.body.classList.toggle('tv-display', page === 'display')
  if (page !== 'display') {
    clearTimeout(displayTimer)
    document.body.classList.remove('tv-idle')
    stopLyrics()
    if (displayOwned) {
      displayOwned = false
      if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {})
    }
  } else wakeDisplay()
  selected = id
  artistStats = null
  artistStatsError = false
  artistStatsRequest++
  artistReleaseLimit = 12
  if (page === 'artist') void refreshArtistStats()
  limit = 80
  document.body.classList.remove('open-nav')
  markPage()
  render()
  window.scrollTo(0, 0)
}
window.addEventListener('popstate', ({ state }) => {
  if (!player) return
  dialog.close()
  menu.hidden = true
  const destination = state?.profile === me.profileKey ? state : null
  $('#query').value = destination?.query || ''
  $('[data-act="clear"]').hidden = !$('#query').value
  go(destination?.page || 'home', destination?.id, false, true)
})
const trackArtists = (t) => t?.artist_names?.length ? t.artist_names : t ? [t.artist] : []
const albumTitle = (t) => t.album_title || t.album
const albumArtist = (t) => t.album_display_artist || t.album_artist
function albumKey(t) {
  return t.album_id || JSON.stringify([t.album_artist, t.album].map(value =>
    String(value || '').normalize('NFKC').trim().replace(/\s+/g, ' ').toLowerCase()))
}
function cards(items) {
  return `<div class="grid">${items
    .map(
      (t) => `<div class="card">
    <button class="open-album" data-act="album" data-id="${t.id}"><div class="stack">${cover(t)}</div><b>${esc(albumTitle(t))}</b><span>${esc(albumArtist(t))}</span></button>
    ${btn('playAlbum', 'play', 'Play ' + albumTitle(t), `class="float-play" data-id="${t.id}"`)}</div>`,
    )
    .join('')}</div>`
}
function albumSongs(t) {
  return [...tracks.values()]
    .filter((v) => albumKey(v) === albumKey(t))
    .sort(
      (a, b) =>
        a.disc_number - b.disc_number || a.track_number - b.track_number || a.title.localeCompare(b.title),
    )
}
function currentArtist() {
  return typeof selected === 'string' ? selected : trackArtists(tracks.get(selected))[0]
}
async function refreshArtistStats() {
  const name = currentArtist()
  if (!name) return
  const profile = me.profileKey, request = ++artistStatsRequest
  try {
    const result = await api('artists/stats?name=' + encodeURIComponent(name))
    if (request !== artistStatsRequest || page !== 'artist' || me.profileKey !== profile) return
    artistStats = result.artist === name && Array.isArray(result.topTracks) ? result : null
    artistStatsError = !artistStats
  } catch {
    if (request !== artistStatsRequest || page !== 'artist' || me.profileKey !== profile) return
    artistStatsError = true
  }
  const content = $('#artist-top-content')
  if (content) content.innerHTML = artistTopContent()
}
function artistTopContent() {
  const top = artistStats?.topTracks?.filter(item => rows.some(track => track.id === item.id)) || []
  const line = (items) => items.map(item => {
    const t = tracks.get(item.id)
    return `<button class="artist-top-track" data-act="artistTopPlay" data-id="${t.id}" aria-label="Play ${esc(t.title)}">
      ${cover(t)}<span><b>${esc(t.title)}</b><small>${esc(albumTitle(t))}</small></span><small>${counted(item.plays, 'play')}</small></button>`
  }).join('')
  return top.length ? '<div class="artist-top-list">' + line(top) + '</div>' : `<p class="artist-note" role="status">${artistStatsError ? 'Listening stats unavailable. Your library is still here.' : artistStats ? 'No completed plays recorded for this artist yet.' : 'Loading listening stats…'}</p>`
}
function artistPage(name) {
  const collection = artistCollections(name, rows, albums, { artistNames: trackArtists, albumKey, albumArtist })
  const likes = new Set(me.likes)
  const liked = rows.filter(track => likes.has(track.id)).length
  const releases = (title, items) => items.length ? `<section class="artist-section"><h2>${title}</h2><div class="artist-releases">
    ${items.slice(0, artistReleaseLimit).map(t => `<button class="artist-release" data-act="album" data-id="${t.id}">
      ${cover(t)}<b>${esc(albumTitle(t))}</b><small>${esc([t.year, albumArtist(t)].filter(Boolean).join(' · '))}</small></button>`).join('')}
    </div>${items.length > artistReleaseLimit ? '<button class="secondary" data-act="artistMoreReleases">Show more releases</button>' : ''}</section>` : ''
  return `<section class="collection artist-profile-hero">
    ${artistAvatar(name)}<div class="artist-profile-copy"><h1>${esc(name)}</h1>
      <p>${counted(rows.length, 'song')} · ${counted(collection.count, 'release')}${liked ? ' · ' + counted(liked, 'liked song') : ''}</p>
      ${artistPhotoCredit(name)}
      ${rows.length ? '<div class="actions"><button class="primary" data-act="play" data-index="0">' + icon('play', 16) + ' Play all</button><button class="secondary" data-act="artistShuffle">' + icon('shuffle', 16) + ' Shuffle</button></div>' : ''}
    </div></section>
    ${rows.length ? `<section class="artist-section"><h2>Your top songs</h2><p class="artist-note">Based on completed plays recorded by Yam for your profile, not global streams.</p>
    <div id="artist-top-content">${artistTopContent()}</div></section>
    ${releases('Discography', collection.releases)}
    ${releases('Appears on', collection.appearances)}
    ${collection.collaborators.length ? `<section class="artist-section"><h2>Collaborators in your library</h2><div class="artist-collaborators">${collection.collaborators.slice(0, 8).map(([artist, count]) => `<button data-act="artist" data-artist="${esc(artist)}">${artistAvatar(artist)}<b>${esc(artist)}</b><small>${counted(count, 'shared song')}</small></button>`).join('')}</div></section>` : ''}
    <section class="artist-section"><h2>All songs</h2>${songList()}</section>` : '<p>No songs by this artist are available in your library.</p>'}`
}
function song(t, i, drawer = false) {
  const queued = drawer || page === 'queue'
  const active = queued ? player.index === i : player.current()?.id === t.id
  return `<div class="row ${active ? 'current' : ''}" data-id="${t.id}">
    <button class="song" data-act="${queued ? 'jump' : 'play'}" data-index="${i}" aria-label="Play ${esc(t.title)}">
      <span class="num">${i + 1}</span>${cover(t)}<span><b>${esc(t.title)}</b><span>${esc(t.artist)}</span>${page === 'daily' && selected?.reasons?.[t.id]?.[0] ? `<small class="mix-track-reason">${esc(selected.reasons[t.id][0])}</small>` : ''}</span></button>
    <button class="album" data-act="album" data-id="${t.id}">${esc(t.album)}</button>
    ${likeButton(t.id)}<time>${clock(t.duration)}</time>${btn('more', 'more', 'Song options', `data-id="${t.id}" data-index="${i}"`)}</div>`
}
function songList() {
  return `<div class="songs">${rows.slice(0, limit).map((t, i) => song(t, i)).join('')}</div>` + more(rows.length)
}
const more = (n) => (n > limit ? '<button class="secondary" data-act="moreRows">Show more</button>' : '')
const learn = (act, label) => `<button class="learn" data-act="${act}">${label}${icon('arrow', 16)}</button>`
const heading = (title, action = '') => `<div class="heading"><h2>${esc(title)}</h2>${action}</div>`
const counted = (n, word) => `<span class="pop">${n.toLocaleString()}</span> ${word}${n === 1 ? '' : 's'}`
const fromIds = (ids) => ids.map((id) => tracks.get(id)).filter(Boolean)
const mixKey = mix => mix.radioSeed ? 'mix:radio:' + mix.radioSeed : 'mix:' + mix.title
const listKey = () => page === 'daily' ? mixKey(selected) : page === 'playlist' ? 'playlist:' + selected : null
const featured = () => (daily.daily?.length ? daily.daily : daily.mixes.filter((m) => m.tracks.length))
const mixArtists = (mix) => [...new Set(fromIds(mix.tracks).map((t) => t.artist))].slice(0, 3).join(' · ')
const descriptions = {
  Chill: 'Lower energy and softer sounds',
  Workout: 'Fast tempos and a strong beat',
  Focus: 'Steady levels and a gentler pace',
  Discover: 'Songs outside your recent rotation',
  'On Rotation': 'Recent favorites and familiar sounds',
}
function analysisText() {
  if (!analysisStatus?.total) return ''
  const { done, total, failed } = analysisStatus
  const retry = failed && me.admin ? ' Scan the library to retry.' : ''
  return `${done - failed} of ${total} songs analyzed.${failed ? ' Failed to analyze ' + failed + '.' + retry : ''}`
}
let djMix = true, djEarly = false
let djDiscovery = 'balanced', djMood = 'auto', djPlan, djError, djLoading = false, djRequest = 0, djLive = false, djShowAll = false, djPaintKey
const djMoods = [['auto', 'For me'], ['chill', 'Chill'], ['focus', 'Focus'], ['workout', 'Workout']]
const djStyles = [['familiar', 'More familiar'], ['balanced', 'Balanced'], ['discover', 'Discover more']]
const djLiveStatus = () => djLive && player?.djStatus()
function djControls() {
  const active = djLiveStatus()
  const picks = fromIds(active?.tracks || djPlan?.tracks || [])
  const visible = djShowAll ? picks : picks.slice(0, 3)
  const ready = !!djPlan && !djLoading && picks.length > 0
  const reason = (song) => active ? player.djReason(song.id)[0] : djPlan?.reasons?.[song.id]?.[0]
  const select = (id, label, options, chosen) => `<label class="dj-select">${label}<select id="${id}" aria-label="${label}">${options.map(([value, name]) =>
    `<option value="${value}" ${chosen === value ? 'selected' : ''}>${name}</option>`).join('')}</select></label>`
  return `<section class="dj-section" aria-label="Yam DJ">
    <div class="dj-hero">
      <h2 class="dj-title">Yam DJ</h2>
      <p>Made for the moment. A personal session that adapts as you listen.</p>
      <div class="dj-preferences">${select('dj-mood', 'Mood', djMoods, djMood)}
      ${select('dj-discovery', 'Listening style for the next session', djStyles, djDiscovery)}</div>
      ${player?.djCanMix() ? `<label class="dj-select"><input id="dj-mix" type="checkbox" ${(active?.mix ?? djMix) ? 'checked' : ''} ${active ? 'disabled' : ''}>Smart mixing</label>
      <label class="dj-select"><input id="dj-early" type="checkbox" ${(active?.early ?? djEarly) ? 'checked' : ''} ${active || !djMix ? 'disabled' : ''}>Shorter DJ set (measured section joins)</label>` :
       '<p>Standard playback · Smart mixing is not available on this device.</p>'}

      ${active
        ? `<div class="dj-live"><span></span>${player.playing ? 'DJ session playing' : 'DJ session paused'}</div><button class="secondary" data-act="refreshDj">Preview a new session</button>`
        : `<button class="primary dj-play" data-act="startDj" ${ready ? '' : 'disabled'}>${icon('play', 18)} Play DJ</button>`}
    </div>
    <div class="dj-preview"><div class="dj-preview-head"><h3>${active ? 'In this session' : 'Your first tracks'}</h3>
      ${active ? '' : `<button class="subtle dj-refresh" data-act="refreshDj" ${djLoading ? 'disabled' : ''}>Refresh picks</button>`}</div>
      ${djLoading && !active ? '<p role="status">Choosing your tracks…</p>' :
        djError && !active ? `<p role="status">${esc(djError)}</p>` :
        !picks.length ? '<p role="status">No eligible tracks yet. Scan or add songs to your library, then refresh.</p>' :
        `<ol class="dj-tracks">${visible.map((song, i) => `<li class="dj-track ${active && i === 0 ? 'dj-current' : ''}">${cover(song)}<div><b>${esc(song.title)}</b><span>${esc(song.artist)}</span><small>${esc(songContext(song))}</small><small>${esc(reason(song) || (active && i === 0 ? 'Current song' : 'Selected for this session'))}</small></div><i>${active && i === 0 ? 'Current' : String(i + (active ? 0 : 1)).padStart(2, '0')}</i></li>`).join('')}</ol>
        ${picks.length > 3 ? `<button class="subtle dj-more" data-act="moreDj" aria-expanded="${djShowAll}">${djShowAll ? 'Show less' : 'See all ' + picks.length + ' tracks'}</button>` : ''}`}
      ${!active && djEarly && Number.isInteger(djPlan?.preparation?.ready) && Number.isInteger(djPlan?.preparation?.total)
        ? `<p class="dj-caption" role="status">${djPlan.preparation.ready} of ${djPlan.preparation.total} tracks analyzed for section joins. Start anytime; Yam plays full songs when no safe join is ready.</p>` : ''}
      <p class="dj-caption">${active ? 'Yam chooses more tracks as you listen.' : 'These are the tracks you’ll start with. Nothing plays until you press Play DJ.'}</p>
    </div></section>`
}
function updateDjCard() {
  const card = $('.dj-section')
  if (!card) return
  const active = djLiveStatus()
  const key = JSON.stringify([djMood, djDiscovery, djMix, djEarly, djLoading, djError, djShowAll, djPlan?.tracks, djRequest, active, active && player.playing])
  if (key === djPaintKey) return
  djPaintKey = key
  const focus = document.activeElement?.closest('.dj-section') ? document.activeElement : null
  const selector = focus?.id ? '#' + focus.id : focus?.dataset.act ? '[data-act="' + focus.dataset.act + '"]' : null
  card.outerHTML = djControls()
  if (selector) $('.dj-section')?.querySelector(selector)?.focus({ preventScroll: true })
}
function syncDjCard() {
  if (djLive && !player?.djStatus()) {
    djLive = false; djPlan = null
    queueMicrotask(() => requestDjPreview())
  }
  updateDjCard()
}
document.addEventListener('yam:player', () => { if (djLive) syncDjCard() })
async function requestDjPreview(force = false) {
  if (!player || !$('.dj-section')) return
  if (force) {
    djLive = false; djPlan = null; djLoading = false; djError = null; djShowAll = false
  }
  if (djLiveStatus() || djLoading || djPlan || djError) return
  const request = ++djRequest
  djLoading = true
  updateDjCard()
  try {
    const plan = await api('dj', 'POST', { mood: djMood, discovery: djDiscovery, ...(djEarly && djMix ? {sections: true} : {}) })
    if (request !== djRequest) return
    // A scan may finish before the browser receives its catalogue event.
    // Refresh once rather than silently dropping songs from the preview.
    if (plan.tracks.some(id => !tracks.has(id))) {
      await catalogue()
      if (request !== djRequest) return
    }
    if (plan.tracks.some(id => !tracks.has(id))) throw Error('Your library changed. Refresh picks.')
    djPlan = plan
  } catch (error) {
    if (request === djRequest) djError = error.message
  } finally {
    if (request === djRequest) { djLoading = false; updateDjCard() }
  }
}
function timedMix() {
  const profile = me.profileKey
  const heading = `<div class="heading"><h2>Timed mix</h2>${btn('dismiss', 'close', 'Close', 'type="button"')}</div>`
  const error = '<div class="error" role="alert"></div>'
  dialog.innerHTML = '<form class="timed-mix"></form>'
  const form = dialog.querySelector('form')
  const active = () => dialog.open && form.isConnected && me?.profileKey === profile
  let minutes = 30, mood = 'auto', preview = null

  function settings() {
    preview = null
    form.innerHTML = heading + `<p>How much time do you have? Pick a length and preview whole songs from your library.</p>
      <div class="dj-preferences">
        <label>Minutes<input autofocus name="minutes" type="number" inputmode="numeric" min="1" max="120" required value="${minutes}"></label>
        <label>Mood<select name="mood">${djMoods.map(([value, name]) =>
          `<option value="${value}" ${mood === value ? 'selected' : ''}>${name}</option>`).join('')}</select></label>
      </div>${error}<button class="primary">Preview</button>`
    if (dialog.open) form.elements.minutes.focus()
  }

  function showPreview(result) {
    const songs = fromIds(result.tracks)
    if (!songs.length) throw Error(mood === 'auto'
      ? 'No whole songs fit. Try a longer time.'
      : 'No analyzed songs fit. Try For me or a longer time.')
    if (songs.length !== result.tracks.length) throw Error('Your library changed. Refresh and try again.')
    preview = result.tracks
    const title = djMoods.find(([value]) => value === mood)[1] + ' · ' + minutes + ' min'
    let name = title
    const names = new Set(me.playlists.map(list => list.name.toLowerCase()))
    for (let n = 2; names.has(name.toLowerCase()); n++) name = title + ' (' + n + ')'
    form.innerHTML = heading + `<div id="timedPreview">
      <p tabindex="-1">${counted(songs.length, 'song')} · ${clock(result.duration)} of ${minutes} min before fades</p>
      <ol class="dj-tracks" tabindex="0" aria-label="Songs in order">${songs.map(song =>
        `<li class="dj-track">${cover(song)}<div><b>${esc(song.title)}</b><span>${esc(song.artist)}</span></div><i>${clock(song.duration)}</i></li>`
      ).join('')}</ol></div>
      <label>Playlist name<input name="name" required maxlength="60" value="${esc(name)}"></label>
      ${error}<button class="primary">Save playlist</button>
      <button type="button" class="secondary">Adjust mix</button>`
    form.querySelector('.secondary').onclick = settings
    form.querySelector('p').focus()
  }

  form.onsubmit = async event => {
    event.preventDefault()
    if (form.ariaBusy === 'true') return
    form.ariaBusy = 'true'
    const controls = [...form.querySelectorAll('input, select, .primary, .secondary')]
    controls.forEach(control => { control.disabled = true })
    form.querySelector('.error').textContent = ''
    try {
      if (!preview) {
        minutes = Number(form.elements.minutes.value)
        mood = form.elements.mood.value
        const result = await api('mixes/timed', 'POST', { minutes, mood })
        if (active()) showPreview(result)
      } else {
        const name = form.elements.name.value.trim()
        const result = await api('playlists', 'POST', { name, tracks: preview })
        if (me?.profileKey !== profile) return
        // The server saved exactly these tracks. No second request to retry
        // (and accidentally duplicate) a successful write after a disconnect.
        if (!me.playlists.some(list => list.id === result.id))
          me.playlists.push({ id: result.id, name, tracks: preview })
        navigation()
        if (!active()) return
        dialog.close()
        go('playlist', result.id)
        notify('Playlist saved', true)
      }
    } catch (error) {
      if (active()) fail(form, error.message)
    } finally {
      controls.forEach(control => { control.disabled = false })
      form.ariaBusy = 'false'
    }
  }
  settings()
  dialog.showModal()
}
const tasteSummary = stats => `${counted(stats.tracks, 'track preference')} · ${stats.matched} matched · ${stats.ambiguous} ambiguous · ${stats.unmatched} unmatched · ${counted(stats.artists, 'artist')} in your library`
const mixArtistsAndLength = mix => [mix.artists?.join(' · ') || mixArtists(mix),
  mix.genres?.join(' / '), mix.duration ? Math.round(mix.duration / 60) + ' min' : ''].filter(Boolean).join(' · ')
const mixDetails = mix => [mix.description || descriptions[mix.title], mixArtistsAndLength(mix)].filter(Boolean).join(' · ')
const songContext = song => [song.album, song.year, song.genre,
  song.bpm ? Math.round(song.bpm) + ' BPM' : '', song.musical_key].filter(Boolean).join(' · ')
async function tasteProfile() {
  const profile = me.profileKey
  const current = await api('taste')
  if (me?.profileKey !== profile) return
  dialog.innerHTML = `<section class="taste-profile">
    ${heading('Your music taste', btn('dismiss', 'close', 'Close'))}
    <p>Optional preferences for your Daily Mixes and DJ. Choose favorites or import listening history from Spotify. Yam recommends only music in your own library.</p>
    <form id="taste-manual">
      <h3>Favorite artists and genres</h3>
      <label>Artists (one name per line)<textarea name="artists" rows="3" maxlength="9050" placeholder="${esc(artistNames.slice(0, 2).join('\n'))}">${esc(current.manual.artists.join('\n'))}</textarea></label>
      <label>Genres (one name per line)<textarea name="genres" rows="2" maxlength="9050" placeholder="${esc([...new Set([...tracks.values()].map(song => song.genre).filter(Boolean))].slice(0, 2).join('\n'))}">${esc(current.manual.genres.join('\n'))}</textarea></label>
      <p>Use names from your library. Leave empty to remove manual preferences.</p>
      <button class="primary">Save favorites</button>
    </form>
    <form id="taste-import">
      <h3>Spotify listening history</h3>
      <p>Select the music history JSON files from Spotify’s Download your data export, not the entire ZIP archive. Files are read in this browser; only track names and aggregated preferences go to your Yam server.</p>
      <p id="taste-existing">${esc(current.spotify.tracks ? tasteSummary(current.spotify) : 'No imported taste yet.')}</p>
      <label>Spotify streaming history JSON<input type="file" name="files" multiple accept=".json,application/json"></label>
      <button type="submit" class="secondary" id="taste-preview">Preview import</button>
      <p id="taste-preview-result" role="status"></p>
      <div class="actions"><button type="button" class="primary" id="taste-apply" disabled>Replace imported taste</button>
      <button type="button" class="secondary" id="taste-remove" ${current.spotify.tracks ? '' : 'disabled'}>Remove import</button></div>
      <p>Listening-history import never changes Yam listening history or liked songs. Ambiguous tracks are not matched automatically; known artists can still influence mixes. Apple Music data import is not available yet; use manual favorites for now.</p>
    </form>
    <h3>Spotify saved songs</h3><p>Already have a collection of Liked Songs on Spotify? Import the songs that exist in your Yam library separately.</p>
    <button class="secondary" data-act="spotifyLikes">Import Spotify liked songs</button>
    <p class="error" role="alert"></p></section>`
  const section = dialog.querySelector('.taste-profile')
  const active = () => dialog.open && section.isConnected && me?.profileKey === profile
  const manual = section.querySelector('#taste-manual'), imported = section.querySelector('#taste-import')
  const previewResult = section.querySelector('#taste-preview-result')
  const apply = section.querySelector('#taste-apply'), remove = section.querySelector('#taste-remove')
  const error = section.querySelector('.error')
  let entries = null, busy = false
  const refresh = async message => {
    if (me?.profileKey !== profile) return
    // Invalidate stale DJ previews; don't replace any playing session.
    djPlan = null
    djPaintKey = null
    djRequest++
    djLoading = false
    const result = await api('mixes')
    if (!active()) return
    daily = result
    dialog.close()
    render()
    notify(message, true)
  }
  const run = async handler => {
    if (busy) return
    busy = true
    error.textContent = ''
    const buttons = [...section.querySelectorAll('button:not([data-act="dismiss"]), input, textarea')]
    const previous = buttons.map(button => button.disabled)
    buttons.forEach(button => { button.disabled = true })
    try { await handler() }
    catch (e) { if (active()) error.textContent = e.message }
    finally {
      buttons.forEach((button, index) => { button.disabled = previous[index] })
      apply.disabled = !entries
      busy = false
    }
  }
  const names = value => value.split('\n').map(s => s.trim()).filter(Boolean)
  manual.onsubmit = event => {
    event.preventDefault()
    run(async () => {
      await api('taste/manual', 'PUT', { artists: names(manual.elements.artists.value), genres: names(manual.elements.genres.value) })
      await refresh('Music taste saved')
    })
  }
  imported.elements.files.onchange = () => { entries = null; apply.disabled = true; previewResult.textContent = '' }
  imported.onsubmit = event => {
    event.preventDefault()
    run(async () => {
      entries = null
      previewResult.textContent = ''
      const summary = await spotifyTaste(imported.elements.files.files)
      if (!active()) return
      const result = await api('taste/spotify/preview', 'POST', { entries: summary })
      if (!active()) return
      entries = summary
      previewResult.textContent = tasteSummary(result.spotify)
    })
  }
  apply.onclick = () => run(async () => {
    if (!entries) return
    await api('taste/spotify', 'PUT', { entries })
    await refresh('Imported taste saved')
  })
  remove.onclick = () => run(async () => {
    await api('taste/spotify', 'DELETE')
    await refresh('Imported taste removed')
  })
  dialog.showModal()
}
function spotifyLikesProfile() {
  const profile = me.profileKey
  dialog.innerHTML = `<section class="taste-profile">
    ${heading('Import Spotify liked songs', btn('dismiss', 'close', 'Close'))}
    <p>Request Account data from Spotify and select <b>YourLibrary.json</b> after extracting it. Only saved songs are considered, not streaming history, playlists or saved albums. No Spotify connection or audio download is needed.</p>
    <form id="spotify-likes">
      <label>Spotify YourLibrary.json<input type="file" name="file" accept=".json,application/json" required></label>
      <button class="secondary">Preview saved songs</button>
      <p id="spotify-likes-preview" role="status"></p>
      <button class="primary" type="button" id="spotify-likes-apply" disabled>Add matched songs to Liked Songs</button>
      <p>Only unique matches on artist, song title and album are added. Existing Yam likes stay; unmatched and ambiguous songs are skipped. This is a one-time import into your signed-in profile, not a sync. The source file stays in your browser.</p>
    </form><p class="error" role="alert"></p></section>`
  const section = dialog.querySelector('.taste-profile')
  const active = () => dialog.open && section.isConnected && me?.profileKey === profile
  const form = section.querySelector('#spotify-likes'), input = form.elements.file
  const result = section.querySelector('#spotify-likes-preview'), apply = section.querySelector('#spotify-likes-apply')
  const error = section.querySelector('.error')
  let pending = null, busy = false
  const run = async handler => {
    if (busy) return
    busy = true
    error.textContent = ''
    const controls = [...form.querySelectorAll('input, button')]
    controls.forEach(b => b.disabled = true)
    try { await handler() }
    catch (e) { if (active()) error.textContent = e.message }
    finally {
      controls.forEach(b => b.disabled = false)
      apply.disabled = !pending
      busy = false
    }
  }
  input.onchange = () => { pending = null; apply.disabled = true; result.textContent = ''; error.textContent = '' }
  form.onsubmit = event => {
    event.preventDefault()
    run(async () => {
      pending = null
      result.textContent = ''
      const { entries, skipped } = await spotifyLikes(input.files[0])
      if (!active()) return
      const summary = await api('taste/spotify/likes/preview', 'POST', { entries })
      if (!active()) return
      result.textContent = `${counted(summary.tracks, 'saved song')} · ${summary.matched} matched · ${summary.ambiguous} ambiguous · ${summary.unmatched} unmatched · ${summary.already_liked} already liked · ${summary.new} to add` +
        (skipped ? ` · ${skipped} unsupported entries skipped` : '')
      if (summary.new > 0) pending = { entries, matches: summary.matches }
    })
  }
  apply.onclick = () => run(async () => {
    if (!pending || !active()) return
    const body = pending
    pending = null  // Any failed apply requires a fresh preview.
    const summary = await api('taste/spotify/likes', 'PUT', body)
    if (me?.profileKey !== profile) return
    const updated = await api('me')
    if (me?.profileKey !== profile || updated.profileKey !== profile) return
    me = updated
    djPlan = null
    djPaintKey = null
    djRequest++
    djLoading = false
    if (!active()) { render(); return }
    dialog.close()
    go('likes')
    notify(`${counted(summary.new, 'song')} added to Liked Songs`, true)
  })
  if (!dialog.open) dialog.showModal()
}
function mixLibrary() {
  if (!tracks.size) return '<h1>Mixes</h1><p>Add songs to your library to get started.</p>'

  function section(group, title, caption) {
    const mixes = daily[group]
    if (!mixes?.length) return ''
    return `<section class="mix-section"><div><h2>${title}</h2><p>${caption}</p></div><div>${mixes
      .map((mix, i) => {
        const picks = fromIds(mix.tracks)
        const attrs = `data-group="${group}" data-id="${i}"`
        if (!picks.length)
          return '<p class="mix-empty">Discover will return when there are more songs outside your recent rotation.</p>'
        return `<div class="mix-row">
          ${btn('playStation', 'play', 'Play ' + mix.title, attrs)}
          <button data-act="openMix" ${attrs}>
          ${cover(picks[0])}<span class="mix-name"><b>${esc(mix.title)}</b><span>${esc(mixArtistsAndLength(mix))}</span>${mix.description ? `<small>${esc(mix.description)}</small>` : ''}</span>
          <span class="mix-count">${counted(picks.length, 'song')}</span>${icon('arrow', 18)}</button></div>`
      })
      .join('')}</div></section>`
  }
  return (
    `<div class="heading"><h1>Mixes</h1><div class="actions"><button class="secondary" data-act="tasteProfile">Your music taste</button><button class="secondary" data-act="timedMix">${icon('time', 18)} Timed mix</button></div></div>` + djControls() +
    section('daily', 'Daily mixes', 'Songs grouped by sound, refreshed each day.') +
    section('mixes', 'For you', 'Based on your likes, plays and skips.') +
    (section('moods', 'By mood', 'Selected by tempo, energy and tone.') ||
      '<p>Daily and mood mixes need audio measurements from your library.</p>') +
    '<p>Open a song’s options and choose Song Radio for similar tracks.</p>'
  )
}
function wakeDisplay() {
  if (page !== 'display') return
  document.body.classList.remove('tv-idle')
  clearTimeout(displayTimer)
  if (matchMedia('(hover: hover) and (pointer: fine)').matches) {
    displayTimer = setTimeout(() => {
      if (page === 'display' && player?.playing && !document.activeElement?.closest('footer'))
        document.body.classList.add('tv-idle')
    }, 3500)
  }
}
function showDisplay() {
  if (!player.current() || page === 'display') return
  go('display')
  $('#tv-exit')?.focus({preventScroll:true})
  if (document.documentElement.requestFullscreen && !document.fullscreenElement) {
    document.documentElement.requestFullscreen().then(() => {
      displayOwned = true
      if (page !== 'display') {
        displayOwned = false
        document.exitFullscreen?.().catch(() => {})
      }
    }).catch(() => {}) // The display also fills the viewport without native fullscreen.
  }
}
function closeDisplay() {
  if (page === 'display') history.back()
}
document.addEventListener('fullscreenchange', () => {
  if (displayOwned && !document.fullscreenElement) {
    displayOwned = false
    closeDisplay()
  }
})
for (const event of ['pointermove', 'pointerdown', 'focusin', 'keydown']) {
  document.addEventListener(event, wakeDisplay, {passive:true})
}
document.addEventListener('yam:player', () => {
  if (page !== 'display') return
  const status = $('#tv-status')
  if (status) status.textContent = player.playing ? 'NOW PLAYING' : 'PAUSED'
  wakeDisplay()
  updateLyrics()
})
function display() {
  const song = player.current()
  return `<section class="tv-stage" aria-label="Full-screen Now Playing">
    <div class="tv-backdrop" aria-hidden="true">${song ? cover(song) : ''}</div>
    <div class="tv-top">${brand}<div class="tv-actions">${song ? `<button id="tv-lyrics-toggle" data-act="toggleLyrics" aria-pressed="${lyricsOn}">Lyrics</button>` : ''}<button id="tv-exit" data-act="closeDisplay" aria-label="Exit full-screen display">${icon('shrink', 24)}<span>Exit display</span></button></div></div>
    ${song ? `<div class="tv-content${lyricsOn ? ' tv-with-lyrics' : ''}"><div class="tv-art">${cover(song)}</div><div class="tv-copy"><small id="tv-status" role="status">${player.playing ? 'NOW PLAYING' : 'PAUSED'}</small><h1>${esc(song.title)}</h1><p>${esc(song.artist)}</p><p class="tv-album">${esc(song.album)}</p>${lyricsOn ? '<div id="tv-lyrics" role="region" aria-label="Lyrics"></div>' : ''}</div></div>` : '<div class="tv-empty"><h1>Nothing playing</h1></div>'}
    </section>`
}
function listening() {
  const song = player.current()
  if (!song) return '<h1>Nothing playing</h1>' + learn('songs', 'Browse songs')
  const details = [
    song.format.toUpperCase(),
    song.year,
    song.genre,
    song.bpm && Math.round(song.bpm) + ' BPM',
    song.musical_key,
  ].filter(Boolean)
  const next = player.nextTrack()
  const reasons = player.djReason()
  return `<section class="listening"><button class="listening-cover" data-act="display" aria-label="Open full-screen display" title="Open full-screen display">${cover(song)}</button><div>
    <small>NOW PLAYING / ${player.index + 1} OF ${player.queue.length}</small>
    <h1>${esc(song.title)}</h1>
    <button class="artist-link" data-act="artist" data-id="${song.id}">${esc(song.artist)}</button>
    <button class="record-link" data-act="album" data-id="${song.id}">${esc(song.album)}</button>
    <p>${esc(details.join(' · '))}</p>
    ${reasons.length ? `<details class="dj-reason"><summary>Why this song?</summary><ul>${reasons.map(reason => `<li>${esc(reason)}</li>`).join('')}</ul></details>` : ''}
    <div class="actions">${likeButton(song.id)}${btn('enqueue', 'queue', 'Add to queue', `data-id="${song.id}"`)}
    <button class="secondary" data-act="radio" data-id="${song.id}">${icon('radio', 16)}Song Radio</button>
    ${btn('more', 'more', 'Song options', `data-id="${song.id}" data-index="${player.index}"`)}
    ${btn('display', 'expand', 'Full-screen display')}
    ${next && next.id !== song.id ? '<button class="secondary" data-act="transitionEditor">Edit transition</button>' : ''}</div></div></section>
    ${document.body.dataset.glass ? `<div class="glass-next">
      ${next ? cover(next) : ''}
      <div><small>${next ? 'UP NEXT' : 'END OF QUEUE'}</small>
      ${next ? `<b>${esc(next.title)}</b><span>${esc(next.artist)}</span><small>${esc(songContext(next))}</small>` : ''}</div>
      ${btn('queue', 'queue', 'View queue')}</div>` : `
    ${heading('Play queue', learn('queue', 'View queue'))}
    <p>${next ? 'Next in queue · ' + esc(next.title) + ' · ' + esc(next.artist) + ' · ' + esc(songContext(next)) : 'End of queue'}</p>`}`
}
function closeQueue(focus = false) {
  const drawer = $('#up-next')
  if (!drawer || drawer.hidden) return
  drawer.hidden = true
  drawer.replaceChildren()
  const toggle = $('.tools [data-act="queue"]')
  toggle.setAttribute('aria-expanded', 'false')
  if (focus) toggle.focus()
}
function drawQueue(center = false) {
  const drawer = $('#up-next')
  const focus = drawer.contains(document.activeElement) ? document.activeElement.dataset : null
  const ids = player.queue
  if (center) drawerStart = Math.max(0, player.index - 2)
  drawerStart = Math.min(drawerStart, Math.max(0, ids.length - 1))
  const end = Math.min(ids.length, drawerStart + 80)
  const scroll = drawer.querySelector('.drawer-list')?.scrollTop || 0
  drawer.innerHTML = `<div class="heading"><h2>Play queue</h2>
    ${btn('dismissQueue','close','Close queue')}</div>
    <div class="drawer-list">
      ${drawerStart ? '<button data-act="earlier">Earlier songs</button>' : ''}
      ${ids.length ? ids.slice(drawerStart,end).map((id,i)=>song(tracks.get(id),i+drawerStart,true)).join('') : '<p>Your queue is empty.</p>'}
      ${end < ids.length ? '<button data-act="later">More songs</button>' : ''}
    </div>
    <div class="actions"><span>${counted(ids.length,'song')}</span>
      ${ids.length ? '<button data-act="findActive">Playing now</button><button data-act="clearQueue">Clear queue</button>' : ''}
      ${player.nextTrack() && player.nextTrack().id !== player.current()?.id ? '<button data-act="transitionEditor">Edit transition</button>' : ''}
    </div>`
  drawer.querySelector('.drawer-list').scrollTop = center ? 0 : scroll
  if (focus?.act) {
    const target = [...drawer.querySelectorAll('button')].find((button) =>
      button.dataset.act === focus.act && button.dataset.index === focus.index)
    ;(target || drawer).focus({preventScroll:true})
  }
}
function showQueue() {
  const drawer = $('#up-next')
  if (!drawer.hidden) return closeQueue(true)
  drawer.hidden = false
  $('.tools [data-act="queue"]').setAttribute('aria-expanded', 'true')
  drawQueue(true)
  drawer.focus({preventScroll:true})
}
const narrowSearch = matchMedia('(max-width: 430px)')
function searchHint() {
  const query = $('#query')
  if (query) query.placeholder = narrowSearch.matches && document.body.dataset.glass
    ? 'Search library'
    : 'Search songs, artists, albums'
}
narrowSearch.addEventListener?.('change', searchHint)

function syncAppearance() {
  searchHint()
  const value = preview ?? me.theme
  const glass = isGlass(value)
  if (!glass) closeQueue()
  $('#preview-tools').hidden = !preview || page === 'settings'
  const queue = $('.tools [data-act="queue"]')
  if (glass) {
    queue.setAttribute('aria-controls','up-next')
    queue.setAttribute('aria-expanded', !$('#up-next').hidden)
  } else {
    queue.removeAttribute('aria-controls')
    queue.removeAttribute('aria-expanded')
  }
  if (page !== 'settings') return
  $('#glass-options').hidden = !glass
  $('#preview-actions').hidden = !preview
  for (const button of all('.theme')) {
    button.setAttribute('aria-pressed', button.dataset.theme === 'glass' ? glass : button.dataset.theme === value)
  }
  for (const button of all('[data-glass-mode]')) button.setAttribute('aria-pressed', value === button.dataset.glassMode)
}
function previewTheme(value) {
  if (savingTheme) return
  preview = value === me.theme ? undefined : value
  appearance(preview ?? me.theme)
  syncAppearance()
  if (page === 'now') render()
  custom?.refresh()
}
async function saveTheme(value) {
  if (!value || savingTheme) return
  savingTheme = true
  try {
    await api('me', 'PUT', {theme:value})
    me.theme = value
    preview = undefined
    appearance(value)
    syncAppearance()
    if (page === 'now') render()
    custom?.refresh()
    notify('Appearance saved', true)
  } finally { savingTheme = false }
}
function settings() {
  return `<h1>Profiles & settings</h1>
    <article>${heading(me.name, avatars())}<p>${me.admin ? 'Administrator' : 'Listener'} · ${esc(location.host)}</p>
    <div class="actions">${me.admin ? '<button class="primary" data-act="user">Add profile</button>' : ''}
    <button class="secondary" data-act="logout">Sign out</button>${learn('server', 'Change server')}</div></article>
    <article>${heading('Your music taste')}<p>Personalize DJ and Daily Mixes without any streaming service connection.</p><button class="secondary" data-act="tasteProfile">Manage music taste</button></article>
    <article>${heading('Appearance', learn('customize', 'Custom CSS &amp; JavaScript'))}<div class="actions">
      <button class="theme" data-theme="glass" data-act="previewGlass"><i></i>Transparent</button>
      ${[
      'paper',
      'ember',
      'lagoon',
    ]
      .map(
        (theme) =>
          `<button class="theme" data-theme="${theme}" data-act="theme" aria-pressed="${me.theme === theme}"><i></i>${theme}</button>`,
      )
      .join('')}
      </div>
      <div id="glass-options" hidden>
      <div class="glass-modes" role="group" aria-label="Transparent appearance">
        ${[['glass','System'],['glass-light','Light'],['glass-dark','Dark']].map(([value,label]) =>
          `<button data-act="glassMode" data-glass-mode="${value}">${label}</button>`).join('')}
      </div>
      <p>Color follows the album artwork. System follows your device’s light or dark appearance.</p>
      <div class="actions" id="preview-actions" hidden>
        <span role="status">Live preview</span>
        <button data-act="cancelTheme">Cancel</button>
        <button class="primary" data-act="saveTheme">Save appearance</button>
      </div></div>
      <button class="subtle" data-act="resetTheme">Reset to Transparent</button></article>
    <article>${heading('Playback', learn('eq', 'Equalizer'))}<div id="pref"></div><p>Use 192 kbps MP3 for formats this browser can’t play directly.</p>
    <div class="transitions">
      <label for="transition">Outside mixes and playlists</label>
      <select id="transition"><option value="direct">Direct streaming</option><option value="gapless">Gapless</option><option value="crossfade">Crossfade</option></select>
      <label id="fade-setting" hidden>Overlap <input id="fade" type="range" min="1" max="10" step="1"><output for="fade"></output></label>
      <p id="transition-note"></p>
      <label><input id="autoplay" type="checkbox"> Autoplay similar songs</label>
      <p>Continue with related tracks from your own library when your queue ends naturally. Repeat settings take priority.</p>
    </div><p class="shortcut-hint">Keyboard: <kbd>/</kbd> search · <kbd>Space</kbd> play/pause · <kbd>Shift</kbd> + <kbd>←</kbd>/<kbd>→</kbd> previous/next</p></article>
    <article>${heading('Library')}<p>${counted(tracks.size, 'song')} · ${counted(albums.length, 'album')}</p>
    <p id="analysis">${esc(analysisText())}</p>
    ${unavailable ? `<p>${counted(unavailable, 'song')} unavailable. Check your music folders. Returning files recover their likes and playlist entries.</p>` : ''}
    ${me.admin ? '<button class="secondary" data-act="scan">' + icon('scan') + ' Scan library</button>' : ''}</article>
    <article>${heading('Move playback between devices')}<p>Pause and save this queue and exact position on your server. Open Yam with the same profile on your other device to resume within 24 hours.</p>
    <div class="actions"><button class="secondary" data-act="sendHandoff">Send to another device</button>
    <button class="secondary" data-act="resumeHandoff">Resume here</button></div></article>
    <article>${heading('Sign-in & devices')}<p>${counted(me.sessions, 'active session')} including this browser</p>
    <div class="actions"><button data-act="password" class="secondary">Change password</button>
    ${me.sessions > 1 ? '<button data-act="signoutOthers" class="subtle">Sign out other devices</button>' : ''}
    </div></article>`
}
async function refreshReplay() {
  const request = ++replayRequest
  replayData = replayError = undefined
  if (page === 'replay') render()
  try {
    const report = await api('replay?days=' + replayPeriod)
    if (request === replayRequest) replayData = report
  } catch (error) {
    if (request === replayRequest) replayError = error.message
  } finally {
    if (request === replayRequest && page === 'replay') render()
  }
}
function render() {
  root.append($('#conversion'))
  $('#conversion').hidden = true
  const library = [...tracks.values()]
  const target = $('#content')
  let html = '',
    title = labels[page],
    sub = '',
    extra = ''
  rows = library
  if (page === 'settings') html = settings()
  else if (page === 'mixes') html = mixLibrary()
  else if (page === 'replay') html = replayReport({report: replayData, error: replayError, period: replayPeriod, esc, cover, tracks, icon})
  else if (page === 'now') html = listening()
  else if (page === 'display') html = display()
  else if (page === 'home') {
    const recent = fromIds([...new Set(me.history.map((h) => h.track))])
    const full = library.length > 0
    const mixes = featured()
    if (!mixes[activeMix]) activeMix = 0
    const mix = mixes[activeMix]
    const picks = mix ? fromIds(mix.tracks) : []
    html = `<section class="banner">
      <div class="hero-text">
        ${full ? '' : '<small>YAM / LIBRARY</small>'}
        <h1>${full && mix ? esc(mix.title) : 'Welcome, ' + esc(me.name)}</h1>
        <p>${full ? (mix ? esc(mixArtists(mix)) : 'Play or like a song to refresh your mixes.') : 'Add songs to your music folder to get started.'}</p>
        <div class="actions">${picks.length ? `<button class="primary" data-act="playMix">${icon('play', 16)} Play mix</button>${learn('daily', 'Track list')}` : full ? learn('songs', 'Browse songs') : me.admin ? '<button class="primary" data-act="scan">' + icon('scan') + ' Scan library</button>' : ''}</div>
      </div>
      ${sleeve(activeMix)}
      ${full ? `<div class="mix-index">${mixes.map((m, i) => `<button data-act="selectMix" data-id="${i}" aria-pressed="${i === activeMix}"><small>0${i + 1}</small><span>${esc(daily.daily?.length ? tracks.get(m.tracks[0])?.artist || m.title : m.title)}</span></button>`).join('')}${learn('mixes', 'All mixes')}</div>` : ''}
    </section>`
    if (full) {
      rows = (recent.length ? recent : library).slice(0, 8)
      html += heading(
          'Recently added',
          '<div class="actions"><button data-act="mix" class="shuffle-all">' +
            icon('shuffle', 16) +
            ' Shuffle all</button>' +
            learn('albums', 'All albums') +
            '</div>',
        ) +
        cards(albums.slice(0, 6)) +
        heading(
          recent.length ? 'Recently played' : 'Songs',
          learn(recent.length ? 'history' : 'songs', 'View all'),
        ) +
        songList()
    } else
      html +=
        '<article><h2>Your library is empty</h2><p>' +
        (unavailable
          ? 'Check the music mount. Likes, listening history and playlist entries are saved for missing files.'
          : 'Copy audio files into a mounted music folder. New songs appear automatically after the next scan.') +
        '</p></article>'
  } else if (page === 'albums') html = '<h1>Albums</h1>' + cards(albums.slice(0, limit)) + more(albums.length)
  else if (page === 'artist') {
    const name = currentArtist()
    if (!name) return go('artists')
    rows = library.filter(t => trackArtists(t).includes(name))
    html = artistPage(name)
  } else if (page === 'artists')
    html =
      '<h1>Artists</h1><div class="grid">' +
      artistNames
        .slice(0, limit)
        .map(
          name =>
            `<button class="card artist" data-act="artist" data-artist="${esc(name)}">${artistAvatar(name)}<b>${esc(name)}</b></button>`,
        )
        .join('') +
      '</div>' +
      more(artistNames.length)
  else {
    if (page === 'daily') {
      // A background scan or a new day must not change an open track list.
      rows = fromIds(selected.tracks)
      title = selected.title
      sub = selected.subtitle || mixDetails(selected)
      extra = learn('mixes', 'All mixes')
    }
    if (page === 'likes') {
      rows = fromIds(me.likes)
      extra = '<button class="secondary" data-act="spotifyLikes">Import Spotify liked songs</button>'
    }
    if (page === 'history') rows = fromIds(me.history.map((h) => h.track))
    if (page === 'queue') {
      rows = fromIds(player.queue)
      if (rows.length) extra = '<button class="subtle" data-act="clearQueue">Clear queue</button>'
    }
    if (page === 'playlist') {
      const list = lists()
      if (!list) return go('home')
      title = list.name
      rows = fromIds(list.tracks)
      extra =
        btn('rename', 'edit', 'Rename playlist') +
        '<button class="subtle" data-act="delete">Delete playlist</button>'
    }
    if (listKey() && rows.length) {
      const mode = player.listPolicy(listKey()).preset
      const label = mode === 'smart' ? 'Auto' : mode[0].toUpperCase() + mode.slice(1)
      extra = '<button class="secondary" data-act="listTransitions">Transitions · ' + label + '</button>' + extra
    }
    if (page === 'album') {
      const t = tracks.get(selected)
      if (!t) return go('home')
      title = albumTitle(t)
      sub = [albumArtist(t), t.year, t.genre].filter(Boolean).join(' · ')
      rows = albumSongs(t)
    }
    if (page === 'search') {
      title = 'Search results'
      const terms = fold($('#query').value).split(/\s+/)
      rows = library.filter((t) => terms.every((term) => t.searchText.includes(term)))
    }
    let toolbar = ''
    if (sortablePage() && rows.length) {
      const view = libraryTools(rows)
      rows = view.rows
      toolbar = view.toolbar
    }
    html =
      `<div class="collection">${page === 'album' ? cover(rows.find(t => t.art) || rows[0]) : ''}<div><h1>${esc(title)}</h1>
      <p>${sub ? esc(sub) + ' · ' : ''}${counted(rows.length, 'song')}</p>
      <div class="actions">${rows.length ? '<button class="primary" data-act="play" data-index="0">' + icon('play', 16) + ' Play all</button>' : ''}${extra}</div></div></div>` +
      toolbar + (rows.length ? songList() : '<p>No songs here yet.</p>' + learn('songs', 'Browse songs'))
  }
  target.innerHTML = html
  djPaintKey = null
  if ($('.dj-section')) queueMicrotask(() => requestDjPreview())
  if (page === 'display') syncLyrics()
  syncAppearance()
  if ($('#pref')) {
    $('#pref').append($('#conversion'))
    $('#conversion').hidden = false
    player.bindTransitions()
  }
  custom?.refresh()
}
function options(trigger, id) {
  const queued = page === 'queue' || trigger.closest('#up-next')
  menuTrack = id
  const t = tracks.get(id)
  const entry = (act, symbol, label) =>
    `<button data-act="${act}" data-id="${id}" data-index="${trigger.dataset.index}">${icon(symbol, 17)}${label}</button>`
  const details = [
    t.format.toUpperCase(),
    t.year,
    t.genre,
    t.bpm && Math.round(t.bpm) + ' BPM',
    t.musical_key,
    t.energy != null && Math.round(100 * t.energy) + '% energy',
    t.loudness_db != null && Math.round(t.loudness_db) + ' dBFS',
    t.analysis_failed && 'Audio analysis unavailable',
  ]
  menu.innerHTML =
    entry('nextInQueue', 'next', 'Play next') +
    entry('enqueue', 'queue', 'Add to queue') +
    entry('choose', 'list', 'Add to playlist') +
    entry('radio', 'radio', 'Song Radio') +
    entry('artist', 'user', 'View artist') +
    entry('album', 'disc', 'View album') +
    (page === 'playlist' ? entry('remove', 'close', 'Remove from playlist') : '') +
    (queued && +trigger.dataset.index > 0 ? entry('upQueue', 'up', 'Move up') : '') +
    (queued && +trigger.dataset.index < player.queue.length - 1
      ? entry('downQueue', 'down', 'Move down')
      : '') +
    (queued ? entry('dequeue', 'close', 'Remove from queue') : '') +
    `<p>${esc(details.filter(Boolean).join(' · '))}</p>`
  menu.hidden = false
  const box = trigger.getBoundingClientRect()
  const above = box.bottom + menu.offsetHeight > innerHeight
  menu.style.top = Math.max(8, above ? box.top - menu.offsetHeight : box.bottom) + 'px'
  menu.style.left = Math.max(8, box.right - menu.offsetWidth) + 'px'
  menu.style.transformOrigin = above ? 'bottom right' : 'top right'
  menu.querySelector('button').focus({ preventScroll: true })
}
async function refreshProfile() {
  me = await api('me')
  navigation()
}
function playlistForm(id, rename = false) {
  modal(
    rename ? 'Rename playlist' : 'New playlist',
    `<label>Playlist name<input name="name" autofocus required maxlength="60" value="${rename ? esc(lists().name) : ''}" placeholder="Road trip"></label>`,
    rename ? 'Save' : 'Create playlist',
    async (body) => {
      const result = await api(rename ? 'playlists/' + selected : 'playlists', rename ? 'PUT' : 'POST', body)
      if (id) await api('playlists/' + result.id + '/tracks/' + id, 'PUT')
      await refreshProfile()
      go('playlist', rename ? selected : result.id)
      notify(rename ? 'Playlist saved' : 'Playlist created', true)
      if (!rename) burst($('.collection h1'))
    },
  )
}
function chooseList() {
  if (!me.playlists.length) return playlistForm(menuTrack)
  dialog.innerHTML =
    heading('Add to playlist', btn('dismiss', 'close', 'Close')) +
    me.playlists
      .map(
        (p) =>
          `<button class="choice" data-act="add" data-id="${p.id}">${icon(p.tracks.includes(menuTrack) ? 'check' : 'list')}${esc(p.name)}</button>`,
      )
      .join('') +
    '<button data-act="newWithSong" class="secondary">New playlist</button>'
  dialog.showModal()
}
async function like(id, element) {
  const liked = me.likes.includes(id)
  await api('likes/' + id, liked ? 'DELETE' : 'PUT')
  me.likes = liked ? me.likes.filter((n) => n !== id) : [id, ...me.likes]
  all(`[data-act="like"][data-id="${id}"]`).forEach((b) => b.setAttribute('aria-pressed', !liked))
  if (!liked) burst(element, true)
  if (page === 'likes') render()
  scheduleMixRefresh()
  player?.djFeedback()
}
function quick(open) {
  const group = $('.quick')
  if (!group) return
  group.classList.toggle('expanded', open)
  group.querySelector('button').setAttribute('aria-expanded', open)
  group.querySelectorAll('button:not(:first-of-type)').forEach((b) => (b.tabIndex = open ? 0 : -1))
}
async function action(b) {
  const { act, theme } = b.dataset,
    id = Number(b.dataset.id),
    at = Number(b.dataset.index)
  if (act !== 'quick') quick(false)
  if (act === 'queue' && document.body.dataset.glass) return showQueue()
  if (act === 'artist') return go('artist', b.dataset.artist || trackArtists(tracks.get(id))[0])
  if (Object.hasOwn(labels, act) || ['playlist', 'album'].includes(act)) return go(act, id)
  switch (act) {
    case 'spotifyLikes':
      spotifyLikesProfile()
      break
    case 'tasteProfile':
      await tasteProfile()
      break
    case 'timedMix':
      timedMix()
      break
    case 'replayPeriod':
      if (id === 7 || id === 30) {
        replayPeriod = id
        await refreshReplay()
      }
      break
    case 'replayRefresh':
      await refreshReplay()
      break
    case 'replayTrack':
      if (tracks.has(id)) player.start([id])
      break
    case 'replayRediscover': {
      const ids = (replayData?.rediscover || []).map(item => item.id).filter(id => tracks.has(id))
      if (ids.length) player.start(ids)
      break
    }
    case 'dismissQueue':
      closeQueue(true)
      break
    case 'findActive':
      drawQueue(true)
      break
    case 'earlier':
    case 'later':
      drawerStart = Math.max(0,drawerStart + (act === 'earlier' ? -80 : 80))
      drawQueue()
      $('#up-next .drawer-list').scrollTop = 0
      break
    case 'jump':
      player.jump(at)
      break
    case 'display':
      showDisplay()
      break
    case 'toggleLyrics':
      lyricsOn = !lyricsOn
      render()
      $('#tv-lyrics-toggle')?.focus({preventScroll:true})
      break
    case 'closeDisplay':
      closeDisplay()
      break
    case 'now':
      if (page === 'now') history.back()
      else go('now')
      break
    case 'customize':
      custom.open()
      break
    case 'password':
      modal(
        'Change password',
        `<label>Current password<input name="current" type="password" required autocomplete="current-password"></label>
        <label>New password<input name="password" type="password" required minlength="8" maxlength="256" autocomplete="new-password"></label>
        <p>Changing your password signs out other devices.</p>`,
        'Change password',
        async (body) => {
          await api('me/password', 'PUT', body)
          await refreshProfile()
          render()
          notify('Password updated', true)
        },
      )
      break
    case 'signoutOthers':
      modal(
        'Sign out other devices?',
        '<p>This browser will stay signed in.</p>',
        'Sign out others',
        async () => {
          await api('me/signout-others', 'POST')
          await refreshProfile()
          render()
          notify('Other devices signed out', true)
        },
      )
      break
    case 'listTransitions':
      openTransitionEditor({ dialog, player, profile: me.profileKey, notify,
        list: { key: listKey(), songs: rows.slice(0, 2), title: page === 'playlist' ? lists().name : selected.title },
        applied: render })
      break
    case 'transitionEditor':
      openTransitionEditor({ dialog, player, profile: me.profileKey, notify })
      break
    case 'eq':
      player.equalizer.open()
      break
    case 'selectMix':
      activeMix = id
      render()
      break
    case 'daily':
      go('daily', featured()[activeMix])
      break
    case 'openMix':
      go('daily', daily[b.dataset.group][id])
      break
    case 'startDj': {
      if (!djPlan || djLoading || !djPlan.tracks.length) break
      const plan = djPlan
      await player.startDj(djMood, djDiscovery, plan, {mix:djMix,early:djEarly})
      if (player.djStatus()) { djLive = true; djPlan = null; djShowAll = false; updateDjCard() }
      break
    }
    case 'refreshDj':
      await requestDjPreview(true)
      break
    case 'moreDj':
      djShowAll = !djShowAll
      updateDjCard()
      break
    case 'playStation':
    case 'playMix': {
      const mix = act === 'playMix' ? featured()[activeMix] : daily[b.dataset.group][id]
      player.start(mix.tracks.filter((id) => tracks.has(id)), 0, mixKey(mix))
      break
    }
    case 'radio': {
      const seed = tracks.get(id)
      const station = await api('radio/' + id)
      if (!station.tracks.length) return notify('No similar tracks found in this library yet.')
      const source = station.mode === 'audio' ? 'Similar sound' : 'Matched by tags'
      go('daily', {
        ...station, radioSeed: id,
        title: 'Song Radio',
        subtitle: `${seed.title} by ${seed.artist} · ${source}`,
      })
      break
    }
    case 'sidebar':
      document.body.classList.toggle('open-nav')
      break
    case 'retry':
      location.reload()
      break
    case 'server':
      changeServer()
      break
    case 'dismiss':
      dialog.close()
      break
    case 'more':
      options(b, id)
      break
    case 'moreRows':
      limit += 80
      render()
      break
    case 'quick':
      quick(!$('.expanded'))
      break
    case 'clear': {
      const field = $('#query')
      if (!reduced.matches)
        await field.animate(
          [{ opacity: 1 }, { opacity: 0, filter: 'blur(6px)', transform: 'translateX(-8px)' }],
          190,
        ).finished
      go('home')
      field.focus()
      break
    }
    case 'play':
      if (page === 'queue') { player.jump(at); break }
      player.start(
        rows.map((t) => t.id),
        at, listKey(),
      )
      break
    case 'artistMoreReleases':
      if (page === 'artist') { artistReleaseLimit += 12; render() }
      break
    case 'artistTopPlay': {
      if (page !== 'artist') break
      const ids = (artistStats?.topTracks || []).map(item => item.id).filter(id => rows.some(t => t.id === id))
      const index = ids.indexOf(id)
      if (index >= 0) player.start(ids, index)
      break
    }
    case 'artistShuffle': {
      if (page !== 'artist') break
      const ids = rows.map(t => t.id)
      for (let i = ids.length - 1; i > 0; i--) {
        const j = Math.floor(Math.random() * (i + 1))
        ;[ids[i], ids[j]] = [ids[j], ids[i]]
      }
      if (ids.length) player.start(ids)
      break
    }
    case 'playAlbum':
      player.start(albumSongs(tracks.get(id)).map((t) => t.id))
      break
    case 'mix': {
      const ids = [...tracks.keys()]
      for (let i = ids.length - 1; i > 0; i--) {
        const j = Math.floor(Math.random() * (i + 1))
        ;[ids[i], ids[j]] = [ids[j], ids[i]]
      }
      player.start(ids)
      break
    }
    case 'like':
      await like(id, b)
      break
    case 'sendHandoff':
      if (!player.current()) return notify('Choose a song first.')
      modal('Send playback to another device?',
        '<p>Playback pauses on this device. The queue and exact position replace any pending transfer for your profile and stay ready for 24 hours.</p>',
        'Pause and send', () => player.sendHandoff())
      break
    case 'resumeHandoff': {
      const pending = await api('handoff')
      if (!pending.pending) return notify('No pending transfer. Send from your other device first.')
      modal('Resume playback here?',
        `<p>${esc(pending.song.title)} · ${esc(pending.song.artist)} at ${clock(pending.position)} · ${counted(pending.count, 'song')}</p>
        <p>This replaces this device’s current queue. Other devices are not remotely stopped.</p>`,
        'Resume here', () => player.resumeHandoff(pending))
      break
    }
    case 'clearQueue':
      modal(
        'Clear the play queue?',
        '<p>Playback will stop. Your playlists will stay intact.</p>',
        'Clear queue',
        () => player.clear(),
      )
      break
    case 'nextInQueue':
      player.add(id, true)
      break
    case 'upQueue':
    case 'downQueue':
      player.move(at, at + (act === 'upQueue' ? -1 : 1))
      break
    case 'enqueue':
      player.add(id)
      break
    case 'dequeue':
      player.remove(at)
      break
    case 'choose':
      chooseList()
      break
    case 'create':
      playlistForm()
      break
    case 'rename':
      playlistForm(null, true)
      break
    case 'newWithSong':
      dialog.close()
      playlistForm(menuTrack)
      break
    case 'delete':
      modal(
        'Delete playlist?',
        `<p>${esc(lists().name)} will be removed. Your music files will stay on the server.</p>`,
        'Delete',
        async () => {
          await api('playlists/' + selected, 'DELETE')
          await refreshProfile()
          go('home')
          notify('Playlist deleted', true)
        },
      )
      break
    case 'add':
    case 'remove':
      await api(
        'playlists/' + (act === 'add' ? id : selected) + '/tracks/' + menuTrack,
        act === 'add' ? 'PUT' : 'DELETE',
      )
      dialog.close()
      await refreshProfile()
      render()
      notify(act === 'add' ? 'Added to playlist' : 'Removed from playlist', true)
      break
    case 'user':
      modal('Add profile', credentials(true), 'Create profile', async (data) => {
        await api('users', 'POST', data)
        await refreshProfile()
        render()
        notify('Profile created', true)
      })
      break
    case 'previewGlass':
      previewTheme(isGlass(me.theme) ? me.theme : 'glass')
      break
    case 'glassMode':
      previewTheme(b.dataset.glassMode)
      break
    case 'cancelTheme':
      previewTheme(me.theme)
      break
    case 'saveTheme':
      await saveTheme(preview)
      break
    case 'resetTheme':
      await saveTheme('glass')
      break
    case 'theme':
      await saveTheme(theme)
      break
    case 'scan':
      await api('scan', 'POST')
      notify('Scanning music folders…')
      break
    case 'logout':
      void presence?.stop()
      player.pause()
      await player.save()
      await api('logout', 'POST')
      location.reload()
  }
}
document.addEventListener('click', (e) => {
  if (!e.target.closest('#up-next, #menu, dialog, footer, [data-act="queue"]')) closeQueue()
  const button = e.target.closest('button[data-act]')
  menu.hidden = true
  if (button && e.target.closest('#now-info .cover')) { showDisplay(); return }
  if (button) action(button).catch((err) => notify(err.message))
  else if (!e.target.closest('.quick')) quick(false)
})
document.addEventListener('change', (e) => {
  if (e.target.id === 'dj-mix' || e.target.id === 'dj-early') {
    const previousEarly = djEarly
    if (e.target.id === 'dj-mix') {
      djMix = e.target.checked
      if (!djMix) djEarly = false
    } else djEarly = e.target.checked
    if (!djLiveStatus() && previousEarly !== djEarly) void requestDjPreview(true)
    else updateDjCard()
    return
  }
  if (e.target.id === 'dj-discovery' || e.target.id === 'dj-mood') {
    if (e.target.id === 'dj-discovery') djDiscovery = e.target.value
    else djMood = e.target.value
    requestDjPreview(true)
    return
  }
  if (!sortablePage() || !['library-sort', 'library-genre'].includes(e.target.id)) return
  const id = e.target.id
  libraryView()[id === 'library-sort' ? 'sort' : 'genre'] = e.target.value
  limit = 80
  render()
  document.getElementById(id)?.focus({ preventScroll: true })
})
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') {
    if (page === 'display' && menu.hidden && !dialog.open && $('#up-next')?.hidden) { e.preventDefault(); closeDisplay(); return }
    if (menu.hidden && !dialog.open) closeQueue(true)
    menu.hidden = true
    quick(false)
    document.body.classList.remove('open-nav')
  }
  if (
    e.defaultPrevented || !player || dialog.open || e.altKey || e.ctrlKey || e.metaKey ||
    e.target.closest?.('input, textarea, select, [contenteditable]')
  ) return
  if (page === 'display' && e.key === 'f') { e.preventDefault(); closeDisplay() }
  else if (page === 'display' && e.code === 'Space' && !e.target.closest?.('button')) { e.preventDefault(); player.toggle() }
  else if (e.key === '/' && page !== 'display') {
    e.preventDefault()
    $('#query').focus()
  } else if (e.shiftKey && ['ArrowLeft', 'ArrowRight'].includes(e.key)) {
    e.preventDefault()
    $(e.key === 'ArrowLeft' ? '#prev' : '#next').click()
  } else if (e.code === 'Space' && e.target === document.body) {
    e.preventDefault()
    player.toggle()
  }
})
document.addEventListener('pointermove', (e) => {
  const card = e.target.closest('.card')
  if (!card || reduced.matches || e.pointerType !== 'mouse') return
  const box = card.getBoundingClientRect()
  card.style.transform = `perspective(620px) rotateY(${12 * ((e.clientX - box.x) / box.width - 0.5)}deg) rotateX(${-12 * ((e.clientY - box.y) / box.height - 0.5)}deg)`
})
document.addEventListener('pointerout', (e) => {
  const card = e.target.closest('.card')
  if (card && !card.contains(e.relatedTarget)) card.style.transform = ''
})
window.addEventListener('scroll', () => (menu.hidden = true))
const fold = (value) => value.normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase().trim()
async function loadTracks() {
  const result = []
  const size = 2000
  while (true) {
    const last = result.at(-1)?.id
    const slice = await api('tracks?limit=' + size + (last ? '&before=' + last : ''))
    if (slice.length && last && slice[0].id >= last) throw Error('Catalogue changed. Please reload.')
    result.push(...slice)
    if (slice.length < size) return result
  }
}
async function catalogue() {
  const [data, mixes] = await Promise.all([loadTracks(), api('mixes')])
  daily = mixes
  tracks.clear()
  artistPortraits.clear()
  artistPortraitCredits.clear()
  const records = new Map(),
    artists = new Set()
  for (const t of data) {
    t.searchText = fold([t.title, t.artist, t.album, t.album_artist, albumTitle(t), albumArtist(t), t.genre, t.year].join(' '))
    tracks.set(t.id, t)
    const key = albumKey(t)
    if (!records.has(key) || !records.get(key).art && t.art) records.set(key, t)
    for (const name of trackArtists(t)) {
      artists.add(name)
      if (t.artist_portraits?.[name]) {
        artistPortraits.set(name, t.artist_portraits[name])
        if (t.artist_portrait_credits?.[name]) artistPortraitCredits.set(name, t.artist_portrait_credits[name])
        else artistPortraitCredits.delete(name)
      }
    }
  }
  albums = [...records.values()]
  artistNames = [...artists].sort((a, b) => a.localeCompare(b))
}
document.addEventListener(
  'error',
  (event) => {
    const img = event.target
    if (img instanceof HTMLImageElement && img.matches('.artist-portrait')) img.remove()
    else if (img instanceof HTMLImageElement && img.matches('.cover') && !img.src.endsWith('/icon.svg'))
      img.src = '/icon.svg'
  },
  true,
)
async function scanUpdate(scan) {
  const analysis = scan.analysis
  analysisStatus = analysis
  unavailable = scan.unavailable || 0
  if ($('#analysis')) $('#analysis').textContent = analysisText()
  const working = analysis && analysis.done < analysis.total
  const el = $('#connection span')
  el.classList.toggle('shine', !!(scan.scanning || working))
  el.textContent = scan.scanning
    ? 'Scanning…'
    : scan.errors
      ? scan.errors + ' scan errors'
      : working
        ? `Analyzing ${analysis.done}/${analysis.total}`
        : analysis?.failed
          ? analysis.failed + ' analysis errors'
          : ''
  $('#connection').hidden = !el.textContent
  if (scan.scanning) return
  const changed =
    scanRevision !== scan.revision &&
    (scan.changed || scanRevision === undefined || scanRevision + 1 !== scan.revision)
  if (changed) {
    await Promise.all([catalogue(), refreshProfile()])
    player.restore()
    render()
  } else if (audioRevision !== analysis?.revision) {
    await catalogue()
    if (page === 'home' || page === 'mixes') render()
  }
  if (scan.manual && scan.revision !== scanRevision) {
    notify(scan.errors ? 'Scan completed with errors' : 'Scan complete', !scan.errors)
  }
  scanRevision = scan.revision
  audioRevision = analysis?.revision
}
function listen() {
  socket = new WebSocket(
    (location.protocol === 'https:' ? 'wss://' : 'ws://') + location.host + '/api/events',
  )
  let pending = Promise.resolve()
  socket.onmessage = (e) => {
    pending = pending.then(() => scanUpdate(JSON.parse(e.data))).catch((error) => notify(error.message))
  }
  socket.onclose = () => {
    $('#connection').hidden = false
    $('#connection span').textContent = 'Reconnecting…'
    scanRevision = undefined
    setTimeout(listen, 3500)
  }
}
async function boot() {
  const status = await api('status')
  if (!status.authenticated) return signIn(status)
  me = await api('me')
  appearance(me.theme)
  shell()
  const scan = await api('scan')
  scanRevision = scan.revision
  audioRevision = scan.analysis?.revision
  analysisStatus = scan.analysis
  unavailable = scan.unavailable || 0
  await catalogue()
  player = createPlayer({
    tracks,
    state: me.playback,
    profile: me.profileKey,
    revision: me.playbackRevision,
    eq: me.eq,
    api,
    notify,
    changed: playerChanged,
    listeningChanged: scheduleMixRefresh,
    played: (id) => {
      me.history.unshift({ track: id, played: Math.floor(Date.now() / 1000) })
      me.history.length = Math.min(200, me.history.length)
      return api('history/' + id, 'POST')
        .then((result) => {
          scheduleMixRefresh()
          return result
        })
        .catch((e) => notify(e.message))
    },
  })
  player.init()
  presence = createPresence({
    api,
    state: () => {
      const state = player.presenceState, song = player.current()
      return state === 'idle' ? { state } : {
        state, track: song.id, position: Math.max(0, Math.min(song.duration, player.position())),
      }
    },
    show: devices => {
      const target = $('#remote-presence')
      if (!target) return
      const first = devices[0]
      target.hidden = !first
      const text = first ? (first.state === 'playing' ? 'Playing on another device'
        : first.state === 'buffering' ? 'Buffering on another device' : 'Paused on another device') +
        ' · ' + first.label + ' · ' + first.track.title +
        (devices.length > 1 ? ' (+' + (devices.length - 1) + ' more)' : '') : ''
      if (target.textContent !== text) target.textContent = text
    },
  })
  document.addEventListener('yam:player', () => presence?.changed())
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden) presence?.refresh()
  })
  window.addEventListener('online', () => presence?.refresh())
  history.replaceState({ page: 'home', profile: me.profileKey }, '')
  render()
  custom = createCustomizations(
    me.profileKey,
    () => {
      const song = player.current()
      const track = song
        ? Object.fromEntries(
            [
              'title',
              'artist',
              'album',
              'genre',
              'year',
              'duration',
              'bpm',
              'musical_key',
              'energy',
              'format',
            ].map((k) => [k, song[k]]),
          )
        : null
      return { page, theme: preview ?? me.theme, track, playing: player.playing }
    },
    notify,
  )
  listen()
  setInterval(() => {
    if ((page === 'home' || page === 'mixes') && new Date().toISOString().slice(0, 10) !== daily.day)
      refreshMixes()
  }, 60000)
}
const mixOverview = () => page === 'home' || page === 'mixes'
function scheduleMixRefresh() {
  clearTimeout(mixRefreshTimer)
  if (!mixOverview()) return
  // Coalesce a track outcome and the next start. Do not disturb open menus or track lists.
  mixRefreshTimer = setTimeout(() => {
    if (!mixOverview()) return
    if (dialog.open || !menu.hidden) return scheduleMixRefresh()
    refreshMixes()
  }, 650)
}
async function refreshMixes() {
  clearTimeout(mixRefreshTimer)
  const request = ++mixRefreshRequest
  try {
    const next = await api('mixes')
    if (request !== mixRefreshRequest || !mixOverview()) return
    if (dialog.open || !menu.hidden) return scheduleMixRefresh()
    if (JSON.stringify(next) !== JSON.stringify(daily)) {
      daily = next
      render()
    }
  } catch (error) {
    if (request === mixRefreshRequest) notify(error.message)
  }
}
boot().catch((error) => {
  root.innerHTML = `<article><h2>Cannot reach your library</h2><p>${esc(error.message)}</p><div class="actions"><button class="primary" data-act="retry">Try again</button><button class="secondary" data-act="server">Change server</button></div></article>`
})
if ('serviceWorker' in navigator)
  navigator.serviceWorker.register('/sw.js').catch(() => notify('Offline shell unavailable'))
