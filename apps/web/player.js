import { createEqualizer } from './equalizer.js'
import { icon } from './icons.js'

export const clock = (seconds) => {
  const t = Math.max(0, Math.floor(seconds || 0))
  return Math.floor(t / 60) + ':' + String(t % 60).padStart(2, '0')
}

export function createPlayer({ tracks, state, api, notify, changed, played, eq }) {
  const audio = document.querySelector('audio')
  const el = (id) => document.getElementById(id)
  let queue = [],
    index = 0,
    offset = 0,
    repeat = false,
    started = false,
    converting = false
  let lastSave = 0,
    loaded = false,
    random = false,
    saving = Promise.resolve()
  const equalizer = createEqualizer(audio, eq, api, notify)
  let playEvent
  function report(outcome) {
    const event = playEvent
    playEvent = null
    if (event)
      event.promise
        .then((result) => result && api('history/' + result.play, 'PUT', { track: event.track, outcome }))
        .catch((e) => notify(e.message))
  }
  function skip() {
    if (playEvent && position() < Math.min(30, playEvent.duration * 0.4)) report('skip')
  }
  let requestedPlay = false
  const current = () => tracks.get(queue[index])
  const position = () => audio.currentTime + offset
  function save() {
    if (!loaded) return saving
    lastSave = Date.now()
    const playback = { queue: [...queue], index, position: position() }
    saving = saving.then(() => api('me', 'PUT', { playback })).catch((e) => notify(e.message))
    return saving
  }
  function progress() {
    const duration = current()?.duration || 0
    const elapsed = Math.min(duration, position())
    el('elapsed').textContent = clock(elapsed)
    el('duration').textContent = clock(duration)
    el('seek').max = duration || 1
    el('seek').value = elapsed
    el('seek').style.setProperty('--progress', (elapsed / (duration || 1)) * 100 + '%')
  }
  function controls() {
    const playing = !audio.paused
    const label = playing ? 'Pause' : 'Play'
    el('toggle').innerHTML = icon(label.toLowerCase(), 22)
    el('toggle').setAttribute('aria-label', label)
    el('toggle').title = label
    el('toggle').disabled = !current()
    const status = el('play-status')
    status.innerHTML = '<span class="swap">' + (playing ? 'Now playing' : 'Paused') + '</span>'
    status.classList.toggle('shine', playing)
    document.body.classList.toggle('playing', playing)
    if ('mediaSession' in navigator) navigator.mediaSession.playbackState = playing ? 'playing' : 'paused'
  }
  function play() {
    equalizer.wake()
    requestedPlay = true
    if (current())
      audio.play().catch((e) => {
        if (e.name === 'NotAllowedError') notify('Tap Play to start')
      })
  }
  function source(seconds, resume, mp3) {
    requestedPlay = resume
    converting = mp3
    offset = mp3 ? seconds : 0
    audio.src = '/api/stream/' + current().id + (mp3 ? '?format=mp3&start=' + seconds : '')
    if (!mp3 && seconds) audio.currentTime = seconds
    if (resume) play()
    progress()
  }
  function load(resume = true, seconds = 0) {
    loaded = true
    started = false
    playEvent = null
    const t = current()
    if (t) {
      source(seconds, resume, el('convert').checked)
      if ('mediaSession' in navigator) {
        navigator.mediaSession.metadata = new MediaMetadata({
          title: t.title,
          artist: t.artist,
          album: t.album,
          artwork: [{ src: t.art ? '/api/art/' + t.art : '/icon-512.png' }],
        })
      }
    } else {
      audio.removeAttribute('src')
      audio.load()
      if ('mediaSession' in navigator) navigator.mediaSession.metadata = null
    }
    changed()
    controls()
    progress()
    if (resume) save()
  }
  function seek(seconds) {
    if (!current()) return
    const at = Math.max(0, Math.min(seconds, current().duration))
    if (converting) source(at, !audio.paused, true)
    else audio.currentTime = at
    progress()
    save()
  }
  function step(direction, auto = false) {
    if (!queue.length) return
    if (auto && !repeat && !random && index === queue.length - 1) {
      load(false)
      save()
      return
    }
    if (!auto && direction > 0) skip()
    const jump =
      random && direction > 0 && queue.length > 1
        ? 1 + Math.floor(Math.random() * (queue.length - 1))
        : direction
    index = (index + jump + queue.length) % queue.length
    load()
  }
  function toggle() {
    if (audio.paused) play()
    else audio.pause()
  }
  function volume() {
    const muted = audio.muted || audio.volume === 0
    el('mute').innerHTML = icon(muted ? 'mute' : 'volume')
    el('mute').setAttribute('aria-label', muted ? 'Unmute' : 'Mute')
    el('volume').value = audio.muted ? 0 : audio.volume
    el('volume').style.setProperty('--progress', el('volume').value * 100 + '%')
  }
  el('toggle').onclick = toggle
  el('prev').onclick = () => step(-1)
  el('next').onclick = () => step(1)
  el('seek').onchange = (e) => seek(Number(e.target.value))
  el('volume').oninput = (e) => {
    audio.muted = false
    audio.volume = Number(e.target.value)
  }
  el('mute').onclick = () => {
    if (!audio.volume) {
      audio.volume = 0.6
      audio.muted = false
    } else audio.muted = !audio.muted
  }
  el('shuffle').onclick = (e) => e.currentTarget.setAttribute('aria-pressed', (random = !random))
  el('repeat').onclick = (e) => e.currentTarget.setAttribute('aria-pressed', (repeat = !repeat))
  el('convert').checked = localStorage.mp3 === 'true'
  el('convert').onchange = (e) => {
    localStorage.mp3 = e.target.checked
    if (current()) source(position(), !audio.paused, e.target.checked)
  }
  audio.onvolumechange = volume
  audio.onplay = controls
  audio.onplaying = () => {
    if (current() && !started) {
      started = true
      playEvent = { track: current().id, duration: current().duration, promise: played(current().id) }
    }
  }
  audio.onpause = () => {
    controls()
    save()
  }
  audio.onended = () => {
    report('finish')
    step(1, true)
  }
  audio.ontimeupdate = () => {
    if (!el('seek').matches(':active')) progress()
    if (!audio.paused && Date.now() - lastSave > 15000) save()
  }
  audio.onerror = () => {
    if (!current()) return
    if (!converting && [3, 4].includes(audio.error?.code)) {
      source(position(), requestedPlay, true)
      notify('Switched to MP3')
    } else notify('Playback failed. Check the file or try MP3 mode.')
  }
  if ('mediaSession' in navigator) {
    const actions = {
      play,
      pause: () => audio.pause(),
      nexttrack: () => step(1),
      previoustrack: () => step(-1),
      seekto: (e) => seek(e.seekTime),
      seekbackward: (e) => seek(position() - (e.seekOffset || 10)),
      seekforward: (e) => seek(position() + (e.seekOffset || 10)),
    }
    for (const [action, handler] of Object.entries(actions)) {
      try {
        navigator.mediaSession.setActionHandler(action, handler)
      } catch {
        /* optional action */
      }
    }
  }
  document.addEventListener('visibilitychange', () => {
    if (document.hidden && !audio.paused) save()
  })
  function restore() {
    const selected = queue[index]
    const before = queue.slice(0, index).filter((id) => tracks.has(id)).length
    queue = queue.filter((id) => tracks.has(id))
    index = Math.min(before, Math.max(0, queue.length - 1))
    if (selected !== queue[index]) {
      load(false)
      save()
    } else changed()
  }
  return {
    current,
    equalizer,
    toggle,
    save,
    restore,
    get queue() {
      return queue
    },
    get index() {
      return index
    },
    init() {
      volume()
      const ids = state.queue || []
      queue = ids.filter((id) => tracks.has(id))
      index = ids.slice(0, state.index).filter((id) => tracks.has(id)).length
      if (index >= queue.length) index = 0
      load(false, queue[index] === ids[state.index] ? state.position || 0 : 0)
    },
    start(ids, at = 0) {
      if (!ids.length) return
      queue = ids.slice()
      index = at
      load()
    },
    add(id) {
      queue.push(id)
      if (queue.length === 1) load(false)
      else changed()
      save()
      notify('Added to queue', true)
    },
    remove(at) {
      const wasPlaying = !audio.paused
      queue.splice(at, 1)
      if (at === index) {
        index = Math.min(index, Math.max(0, queue.length - 1))
        load(wasPlaying)
      } else {
        if (at < index) index--
        changed()
      }
      save()
    },
  }
}
