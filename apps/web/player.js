import { createEqualizer } from './equalizer.js'
import { icon } from './icons.js'

export const clock = (seconds) => {
  const t = Math.max(0, Math.floor(seconds || 0))
  return Math.floor(t / 60) + ':' + String(t % 60).padStart(2, '0')
}

export function createPlayer({ tracks, state, api, notify, changed, played, eq, revision, listeningChanged = () => {} }) {
  const audio = document.querySelector('audio')
  const el = (id) => document.getElementById(id)
  let queue = [],
    index = 0,
    offset = 0,
    repeat = 0,
    started = false,
    converting = false
  let lastSave = 0,
    loaded = false,
    order = null,
    saving = Promise.resolve()
  let generation = 0,
    saved = revision ? 0 : -1,
    following = false,
    interacted = false
  const queueChanged = () => {
    generation++
    following = false
    interacted = true
    if (order) shuffle()
  }
  function shuffle() {
    order = queue.map((_, i) => i).filter((i) => i !== index)
    for (let i = order.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1))
      ;[order[i], order[j]] = [order[j], order[i]]
    }
    if (queue.length) order.unshift(index)
  }
  const equalizer = createEqualizer(audio, eq, api, notify)
  let playEvent
  function report(outcome) {
    const event = playEvent
    playEvent = null
    if (event)
      event.promise
        .then(async (result) => {
          if (!result) return
          await api('history/' + result.play, 'PUT', { track: event.track, outcome })
          listeningChanged()
        })
        .catch((e) => notify(e.message))
  }
  function skip() {
    if (playEvent && position() < Math.min(30, playEvent.duration * 0.4)) report('skip')
  }
  let requestedPlay = false
  const current = () => tracks.get(queue[index])
  const position = () => audio.currentTime + offset
  function save() {
    if (!loaded || !interacted || following) return saving
    lastSave = Date.now()
    const version = generation
    const cursor = { index, position: current() ? position() : 0 }
    const snapshot = saved !== version ? queue.slice() : null
    saving = saving
      .then(async () => {
        if (version !== generation || following) return
        if (version !== saved) {
          const result = await api('me', 'PUT', { playback: { queue: snapshot, ...cursor } })
          revision = result.revision
          if (revision) saved = version
        } else {
          await api('playback', 'PATCH', { revision, ...cursor })
        }
      })
      .catch((e) => {
        if (version === generation && e.status === 409) following = true
        notify(e.message)
      })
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
    if (duration && navigator.mediaSession?.setPositionState && !audio.seeking) {
      navigator.mediaSession.setPositionState({ duration, position: elapsed, playbackRate: 1 })
    }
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
    if ('mediaSession' in navigator)
      navigator.mediaSession.playbackState = !current() ? 'none' : playing ? 'playing' : 'paused'
    document.dispatchEvent(new Event('yam:player'))
  }
  function play() {
    if (!current()) return
    interacted = true
    if (following) queueChanged()
    equalizer.wake()
    requestedPlay = true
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
      if ('mediaSession' in navigator && 'MediaMetadata' in window) {
        navigator.mediaSession.metadata = new MediaMetadata({
          title: t.title,
          artist: t.artist,
          album: t.album,
          artwork: [{ src: t.art ? '/api/art/' + t.art : '/icon-512.png' }],
        })
      }
    } else {
      offset = 0
      requestedPlay = false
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
    interacted = true
    const at = Math.max(0, Math.min(seconds, current().duration))
    if (converting) source(at, !audio.paused, true)
    else audio.currentTime = at
    progress()
    save()
  }
  function step(direction, auto = false) {
    if (!queue.length) return
    if (auto && repeat === 2) return load()
    const currentIndex = order ? order.indexOf(index) : index
    if (auto && !repeat && currentIndex === queue.length - 1) {
      load(false)
      save()
      return
    }
    if (!auto) skip()
    const next = (currentIndex + direction + queue.length) % queue.length
    index = order ? order[next] : next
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
  el('shuffle').onclick = (e) => {
    if (order) order = null
    else shuffle()
    e.currentTarget.setAttribute('aria-pressed', !!order)
    notify(order ? 'Shuffle on' : 'Shuffle off')
  }
  el('repeat').onclick = (e) => {
    repeat = (repeat + 1) % 3
    const label = ['Repeat off', 'Repeat queue', 'Repeat song'][repeat]
    e.currentTarget.setAttribute('aria-pressed', !!repeat)
    e.currentTarget.setAttribute('aria-label', label)
    e.currentTarget.title = label
    e.currentTarget.innerHTML = icon('repeat') + (repeat === 2 ? '<sup>1</sup>' : '')
    notify(label)
  }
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
    if (audio.paused && !audio.ended) requestedPlay = false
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
    const oldLength = queue.length
    queue = queue.filter((id) => tracks.has(id))
    index = Math.min(before, Math.max(0, queue.length - 1))
    if (oldLength !== queue.length) {
      generation++
      if (order) shuffle()
    }
    if (selected !== queue[index]) {
      interacted = false
      load(false)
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
      if (ids.length !== queue.length) generation++
      index = ids.slice(0, state.index).filter((id) => tracks.has(id)).length
      if (index >= queue.length) index = 0
      load(false, queue[index] === ids[state.index] ? state.position || 0 : 0)
    },
    start(ids, at = 0) {
      if (!ids.length) return
      if (ids.length > 100000) return notify('Choose up to 100,000 songs for the queue')
      if (queue[index] !== ids[at]) skip()
      queue = ids.slice()
      index = at
      queueChanged()
      load()
    },
    add(id, next = false) {
      if (queue.length >= 100000) return notify('The queue is full')
      if (next) queue.splice(index + 1, 0, id)
      else queue.push(id)
      queueChanged()
      if (next && order && order.length > 1) {
        order.splice(order.indexOf(index + 1), 1)
        order.splice(1, 0, index + 1)
      }
      if (queue.length === 1) load(false)
      else changed()
      save()
      notify(next ? 'Playing next' : 'Added to queue', true)
    },
    move(at, to) {
      if (at === to || to < 0 || to >= queue.length || at < 0 || at >= queue.length) return
      queue.splice(to, 0, queue.splice(at, 1)[0])
      if (at === index) index = to
      else if (at < index && to >= index) index--
      else if (at > index && to <= index) index++
      queueChanged()
      changed()
      save()
    },
    clear() {
      queue = []
      index = 0
      queueChanged()
      load(false)
      save()
    },
    remove(at) {
      const wasPlaying = !audio.paused
      const removingCurrent = at === index
      queue.splice(at, 1)
      if (at < index) index--
      else if (at === index) index = Math.min(index, Math.max(0, queue.length - 1))
      queueChanged()
      if (removingCurrent) {
        load(wasPlaying)
      } else {
        changed()
      }
      save()
    },
  }
}
