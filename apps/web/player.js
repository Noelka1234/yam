import { createEqualizer } from './equalizer.js'
import { createMediaTimeline } from './media-timeline.js'
import { createTimeline } from './timeline.js'
import { icon } from './icons.js'
import { smartSetting } from './smart-transition.js'

export const clock = (seconds) => {
  const t = Math.max(0, Math.floor(seconds || 0))
  return Math.floor(t / 60) + ':' + String(t % 60).padStart(2, '0')
}

// iOS Home Screen apps can freeze an AudioContext when backgrounded even
// when a media element is routed through it. Keep the audible source on the
// native HTMLAudioElement there, including on iPadOS desktop-style UA.
export function prefersNativeBackgroundPlayback(nav, matchMode) {
  const appleMobile = /iPhone|iPad|iPod/.test(nav.userAgent || '') ||
    nav.platform === 'MacIntel' && nav.maxTouchPoints > 1
  return !!(appleMobile && (nav.standalone === true || matchMode?.('(display-mode: standalone)')?.matches))
}

export function setPlaybackAudioSession(nav) {
  try { if (nav.audioSession) nav.audioSession.type = 'playback' }
  catch { /* Older/unsupported browsers retain normal media behavior. */ }
}

export function createPlayer({
  tracks,
  state,
  api,
  notify,
  changed,
  played,
  eq,
  revision,
  profile,
  listeningChanged = () => {},
}) {
  const audio = document.querySelector('audio')
  const nativeBackground = prefersNativeBackgroundPlayback(navigator, window.matchMedia?.bind(window))
  if (nativeBackground) setPlaybackAudioSession(navigator)
  const el = (id) => document.getElementById(id)
  let queue = [],
    index = 0,
    offset = 0,
    repeat = 0,
    started = false,
    converting = false
  let volumeLevel = 1, muted = false
  const outputVolume = () => muted ? 0 : volumeLevel ** 2
  let lastSave = 0,
    loaded = false,
    order = null,
    saving = Promise.resolve()
  let generation = 0,
    saved = revision ? 0 : -1,
    following = false,
    interacted = false
  let dj = null, djRequest = 0
  const deadline = async (promise,ms=8000) => {
    let timer
    try { return await Promise.race([promise,new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('DJ request timed out')),ms)})]) }
    finally { clearTimeout(timer) }
  }
  const djCanMix = () => supported && !nativeBackground
  let autoplayRequest = 0, autoplayEnabled = true, soughtToEnd = false
  const autoplayPreference = 'yam.autoplay.' + profile
  try { autoplayEnabled = localStorage.getItem(autoplayPreference) !== 'false' } catch {}
  const cancelAutoplay = () => { autoplayRequest++ }
  const stopDj = () => { dj = null; djRequest++; cancelAutoplay() }
  const queueChanged = (keepDj = false) => {
    cancelAutoplay()
    if (!keepDj) stopDj()
    setScope(null)
    generation++
    following = false
    interacted = true
  }
  async function replenishDj() {
    const session = dj
    if (!session || session.exhausted || following || queue.length - index > 3) return
    if (session.pending) return session.pending
    if (queue.length >= 1000) { session.exhausted = true; return }
    let settle
    session.pending = new Promise(resolve => { settle = resolve })
    try {
      const result = await deadline(api('dj', 'POST', {
        mood: session.mood, discovery: session.discovery,
        seed: queue.at(-1), exclude: queue.slice(), ...(session.early ? {sections: true} : {}),
      }))
      // A user could have replaced the queue or another device could have
      // taken over while the recommendation request was in flight.
      if (dj !== session || following) return
      const available = result.tracks.filter((id) => tracks.has(id) && !queue.includes(id))
      if (!available.length) { session.exhausted = true; return }
      const appended = available.slice(0, 1000 - queue.length)
      for (const id of appended) {
        const reasons = result.reasons?.[id]
        if (Array.isArray(reasons)) session.reasons[id] = reasons.filter(r => typeof r === 'string')
      }
      queue.push(...appended)
      generation++
      following = false
      interacted = true
      replan()
      changed()
      save()
    } catch (e) {
      // Radio failure must never interrupt a track or retry endlessly.
      if (dj === session) {
        session.exhausted = true
        notify('Yam DJ could not find more songs. Your current queue is unchanged.')
      }
    } finally { session.pending = null; settle() }
  }
  async function startDj(mood, discovery = 'balanced', preview = null, options = {}) {
    cancelAutoplay()
    const request = ++djRequest
    const result = preview ?? await api('dj', 'POST', { mood, discovery, ...(options.early === true && options.mix !== false && djCanMix() ? {sections: true} : {}) })
    if (request !== djRequest) return
    const picks = result.tracks.filter((id) => tracks.has(id))
    if (preview && picks.length !== result.tracks.length) throw Error('Your library changed. Refresh the DJ preview first.')
    if (!picks.length) return notify('No eligible songs for Yam DJ yet.')
    if (current()?.id !== picks[0]) skip()
    order = null
    repeat = 0
    el('shuffle').setAttribute('aria-pressed', false)
    el('repeat').setAttribute('aria-pressed', false)
    el('repeat').setAttribute('aria-label', 'Repeat off')
    el('repeat').title = 'Repeat off'
    el('repeat').innerHTML = icon('repeat')
    queue = picks
    index = 0
    queueChanged()
    dj = { mood, discovery, pending: null, exhausted: false, reasons: {},
      mix: options.mix !== false && djCanMix(),
      early: options.early === true && options.mix !== false && djCanMix(),
      plan: null, planner: false, lastPlan: 0, planTrack: null,
    }
    for (const id of picks) {
      const reasons = result.reasons?.[id]
      if (Array.isArray(reasons)) dj.reasons[id] = reasons.filter(r => typeof r === 'string')
    }
    load()
    notify('Yam DJ started' + (result.mode === 'metadata' ? ' · learning from your library tags' : ''), true)
  }
  function shuffle() {
    order = queue.map((_, i) => i).filter((i) => i !== index)
    for (let i = order.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1))
      ;[order[i], order[j]] = [order[j], order[i]]
    }
    if (queue.length) order.unshift(index)
  }
  const equalizer = createEqualizer(audio, eq, api, notify, {
    nativePlayback: nativeBackground,
    onSaved() {
      if (nativeBackground && current()) source(position(), isPlaying(), el('convert').checked, true)
    },
  })
  const preference = 'yam.transitions.' + profile
  let mode = 'direct',
    fade = 4,
    timed = false,
    timeline
  const supported = !nativeBackground && !!(window.AudioContext || window.webkitAudioContext)
  try {
    const saved = JSON.parse(localStorage.getItem(preference))
    if (['gapless', 'crossfade'].includes(saved?.mode)) mode = saved.mode
    if (Number.isInteger(saved?.fade) && saved.fade >= 1 && saved.fade <= 10) fade = saved.fade
  } catch {
    /* Start in direct mode if storage is unavailable. */
  }
  // The server issues a new revision for every queue replacement. Matching
  // song IDs alone cannot distinguish playlists with identical contents.
  const storage = 'yam.list-policies.' + profile
  let scope = null, temporary = null
  const policies = new Map()
  const normalize = value => {
    const { strength, maxOverlap } = smartSetting(value?.strength, value?.maxOverlap)
    const seconds = value?.seconds
    return {
      preset: ['smart', 'fade', 'custom'].includes(value?.preset) ? value.preset : 'off',
      seconds: Number.isFinite(seconds) && seconds >= .25 && seconds <= 10 ? seconds : 4,
      strength, maxOverlap,
    }
  }
  const validKey = key => typeof key === 'string' && /^(playlist:\d+|mix:.{1,160})$/.test(key)
  const listPolicy = key => normalize(key ? policies.get(key) : temporary)
  const setScope = key => {
    scope = validKey(key) ? key : null
    temporary = null
  }
  try {
    const data = JSON.parse(localStorage.getItem(storage))
    for (const [key, value] of Object.entries(data?.lists || {}))
      if (validKey(key)) policies.set(key, normalize(value))
    if (revision && revision === data?.revision) {
      setScope(data.scope)
      if (!scope && data.temporary) temporary = normalize(data.temporary)
    }
  } catch { /* Missing or malformed preferences start with Off. */ }
  function persistPolicy() {
    try {
      localStorage.setItem(storage, JSON.stringify({
        lists: Object.fromEntries(policies), scope, temporary,
        revision: saved === generation ? revision : null,
      }))
    } catch { notify('Transitions apply until this tab closes.') }
  }
  function savePolicy(key, version, from, to, policy) {
    if (version != null && (generation !== version || scope !== key ||
        from !== current()?.id || to !== nextChoice()?.id))
      throw Error('The next song changed. Reopen the editor for the current queue.')
    if (validKey(key)) policies.set(key, normalize(policy))
    else if (!key && !scope) temporary = normalize(policy)
    else throw Error('Reopen the list to apply changes.')
    persistPolicy()
    if (scope === key) replan()
  }
  const activePolicy = () => dj ? (dj.mix ? {preset:"smart",strength:"balanced",maxOverlap:4} : {preset:"off"}) : scope ? policies.get(scope) : temporary
  const overlap = () => {
    const value = activePolicy()
    if (!value) return !scope && mode === 'crossfade' ? fade : 0
    if (value.preset === 'smart') return smartSetting(value.strength, value.maxOverlap)
    return value.preset === 'off' ? 0 : value.seconds
  }
  const useTimed = () => !nativeBackground && (dj ? dj.mix : scope || temporary ? !!overlap() || mode === 'gapless' : mode !== 'direct')
  const scheduledNext = () => useTimed() ? nextChoice() : null
  const isPlaying = () => (timed ? !!timeline?.running : !audio.paused)
  function replan() {
    if (!timed && current() && useTimed()) {
      source(position(), isPlaying(), converting)
    } else timeline?.replan(overlap())
    if (el('content')?.querySelector('.listening')) changed()
  }
  function bindTransitions() {
    const select = el('transition'),
      slider = el('fade'),
      label = el('fade-setting')
    const autoplay = el('autoplay')
    autoplay.checked = autoplayEnabled
    autoplay.onchange = () => {
      autoplayEnabled = autoplay.checked
      cancelAutoplay()
      try { localStorage.setItem(autoplayPreference, String(autoplayEnabled)) }
      catch { notify('Playback settings apply until this tab closes.') }
    }
    select.value = mode
    slider.value = fade
    select.disabled = slider.disabled = nativeBackground
    function draw() {
      label.hidden = mode !== 'crossfade'
      const value = slider.value + ' s'
      label.querySelector('output').value = value
      slider.setAttribute('aria-valuetext', slider.value + ' seconds')
      slider.style.setProperty('--progress', ((slider.value - 1) / 9) * 100 + '%')
      el('transition-note').textContent =
        nativeBackground
            ? 'iPhone / iPad Home Screen playback uses native audio for background listening. Advanced fades and gapless processing are unavailable here; saved settings are kept.'
          : !supported && mode !== 'direct'
            ? 'This browser preloads songs. Precise timing and fades depend on media support.'
            : mode === 'direct'
              ? 'Play each file as a separate stream. Saved for this profile on this device.'
              : (mode === 'gapless'
                  ? 'Join songs without adding a pause.'
                  : 'Blend consecutive songs. Short songs use a shorter fade.') +
                ' Yam buffers suitable originals and converts other tracks locally on your server.'
    }
    function update() {
      const wasDirect = mode === 'direct'
      mode = select.value
      fade = Number(slider.value)
      draw()
      try {
        localStorage.setItem(preference, JSON.stringify({ mode, fade }))
      } catch {
        notify('Playback settings apply until this tab closes.')
      }
      if (!scope && !temporary && current() && (wasDirect !== (mode === 'direct') || timed !== useTimed()))
        source(position(), isPlaying(), converting)
      else replan()
    }
    select.onchange = slider.onchange = update
    slider.oninput = draw
    draw()
  }
  let playEvent
  function report(outcome, event = playEvent) {
    if (event === playEvent) playEvent = null
    if (event)
      event.promise
        .then(async (result) => {
          if (!result) return
          await api('history/' + result.play, 'PUT', { track: event.track, outcome })
          listeningChanged()
          replenishDj()
          void refreshDjPlan(true)
        })
        .catch((e) => notify(e.message))
  }
  function skip() {
    if (playEvent && position() < Math.min(30, playEvent.duration * 0.4)) report('skip')
  }
  let requestedPlay = false
  const current = () => tracks.get(queue[index])
  const position = () =>
    timed ? (timeline?.running ? timeline.position() : offset) : audio.currentTime + offset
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
          if (revision && version === generation) { saved = version; persistPolicy() }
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
    const playing = isPlaying()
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
  function nextChoice() {
    if (!queue.length) return null
    const at = order ? order.indexOf(index) : index
    if (!repeat && at === queue.length - 1) return null
    const slot = (at + 1) % queue.length
    const target = repeat === 2 ? index : order ? order[slot] : slot
    return { index: target, id: queue[target] }
  }
  function announce(t) {
    if ('mediaSession' in navigator && 'MediaMetadata' in window) {
      navigator.mediaSession.metadata = new MediaMetadata({
        title: t.title,
        artist: t.artist,
        album: t.album,
        artwork: [{ src: t.art ? '/api/art/' + t.art : '/icon-512.png' }],
      })
    }
  }
  function beginHistory() {
    if (current() && !started) {
      started = true
      document.dispatchEvent(new Event('yam:player'))
      playEvent = { track: current().id, duration: current().duration, promise: played(current().id) }
      // Later skips may not be marked as early skips; a new play still
      // provides a weak signal and another chance to fill the queue.
      const session = dj
      playEvent.promise.then(() => { if (dj === session) { replenishDj(); void refreshDjPlan(true) } }).catch(() => {})
    }
  }
  async function refreshDjPlan(force = false) {
    const session = dj, source = current()?.id
    if (!session || !source || following || repeat || order ||
        session.planner || timeline?.canRerank === false || !isPlaying()) return
    const choices = queue.slice(index+1,index+5)
    if (!choices.length || position() >= current().duration - 8) return
    const at = position(), now = Date.now()
    const changedTrack = session.planTrack !== source
    if (!force && !changedTrack && now-session.lastPlan < (session.plan ? 15000 : 3500)) return
    if (changedTrack) session.plan = null
    session.planTrack = source
    session.lastPlan = now
    session.planner = true
    const originalGeneration = generation, originalRequest = autoplayRequest
    try {
      const result = await deadline(api('dj/plan','POST',{current:source,choices,after:at,
        sections:session.early,mood:session.mood,discovery:session.discovery}))
      if (session !== dj || source !== current()?.id || generation !== originalGeneration || autoplayRequest !== originalRequest ||
          result?.current !== source || timeline?.canRerank === false || following ||
          repeat || order || choices.some((id,i)=>queue[index+1+i]!==id) ||
          !Array.isArray(result.ranked)) return
      const ranked = result.ranked.filter(row=>choices.includes(row.id))
      if (!ranked.length) return
      let plan, selected = ranked[0]
      if (session.early) {
        // Only choose among the next four taste-ranked songs. Require a fully
        // measured, source-versioned early join, not simply a BPM match.
        for (const candidate of ranked) {
          const cue = candidate.candidates?.find(c =>
            Number.isFinite(c.start) && Number.isFinite(c.end) &&
            c.start > position()+3 && c.end < current().duration-12 &&
            c.end-c.start >= 1.4 && c.end-c.start <= 4 &&
            typeof candidate.sourceVersion === 'string' &&
            typeof candidate.targetVersion === 'string')
          if (cue) {
            selected = candidate
            plan = {...cue,from:source,to:candidate.id,
              sourceVersion:candidate.sourceVersion,targetVersion:candidate.targetVersion}
            break
          }
        }
      }
      const updated = [selected.id,...ranked.map(row=>row.id).filter(id=>id!==selected.id)]
      for (const id of choices) if (!updated.includes(id)) updated.push(id)
      for (const row of ranked) if (Array.isArray(row.reasons))
        session.reasons[row.id] = row.reasons.filter(r=>typeof r==='string')
      if (plan) session.reasons[selected.id] = [
        'Potential measured section blend (when both tracks are ready)',...(session.reasons[selected.id] || [])]
      session.plan = plan || null
      if (updated.some((id,i)=>id!==choices[i])) {
        queue.splice(index+1,choices.length,...updated)
        generation++
        changed()
        save()
      }
      timeline?.replan(overlap())
      changed()
    } catch { /* Optional local planning must not disrupt playback. */ }
    finally { session.planner = false }
  }
  function tick() {
    if (!el('seek').matches(':active')) progress()
    if (dj) void refreshDjPlan()
    if (isPlaying() && Date.now() - lastSave > 15000) save()
  }
  function fallback(at) {
    notify('Timed playback unavailable. Using direct streaming for this song.')
    source(at, true, converting, true)
  }
  function scheduled() {
    const graph = equalizer.wake(undefined, true)
    if (graph && ![44100, 48000].includes(graph.context.sampleRate)) return fallback(offset)
    if (!graph && dj?.mix) { dj.mix = dj.early = false; return fallback(offset) }
    const create = graph ? createTimeline : createMediaTimeline
    timeline ??= create({
      tracks,
      serverEq: !graph && eq.enabled,
      ...graph,
      profile,
      trimQuietOutro: () => mode === 'gapless',
      progressive: () => !!dj?.early,
      earlyPlan: () => dj?.early ? dj.plan : null,
      next: scheduledNext,
      queueNext: nextChoice,
      tick,
      fallback,
      started: beginHistory,
      advance(target, early = false) {
        const previous = playEvent || null
        playEvent = null
        index = target
        started = false
        announce(current())
        changed()
        controls()
        save()
        return () => { if (!early) report('finish', previous) }
      },
      ended(failed) {
        report('finish')
        const choice = nextChoice()
        if (failed && choice) {
          index = choice.index
          load(true, 0, true)
          notify('Could not prepare the next track. Using direct streaming.')
        } else step(1, true)
      },
    })
    timeline.volume(outputVolume())
    if (!timeline.resume()) timeline.start(current().id, offset, converting, overlap())
    controls()
  }
  function play() {
    cancelAutoplay()
    if (!current()) return
    interacted = true
    if (following) queueChanged()
    requestedPlay = true
    if (nativeBackground) setPlaybackAudioSession(navigator)
    if (timed) {
      if (timeline?.running) return
      try {
        scheduled()
      } catch {
        fallback(offset)
      }
      return
    }
    equalizer.wake()
    audio.play().catch((e) => {
      if (e.name === 'NotAllowedError') notify('Tap Play to start')
    })
  }
  function pause() {
    cancelAutoplay()
    requestedPlay = false
    if (!timed) return audio.pause()
    offset = position()
    timeline?.pause()
    controls()
    save()
  }
  function source(seconds, resume, mp3, direct = false) {
    cancelAutoplay()
    soughtToEnd = false
    timeline?.stop()
    timed = useTimed() && !direct
    requestedPlay = resume
    const serverEq = nativeBackground && equalizer.enabled
    // Keep EQ processing off the iOS Web Audio graph. The existing authenticated
    // server transcoding endpoint can apply the profile's bands to MP3.
    mp3 = mp3 || serverEq
    converting = mp3
    offset = timed || mp3 ? seconds : 0
    if (timed) {
      if (audio.hasAttribute('src')) {
        audio.removeAttribute('src')
        audio.load()
      }
    } else {
      audio.src = '/api/stream/' + current().id + (mp3 ? '?format=mp3&start=' + seconds + (serverEq ? '&eq=1' : '') : '')
      if (!mp3 && seconds) audio.currentTime = seconds
    }
    if (resume) play()
    progress()
  }
  function load(resume = true, seconds = 0, direct = false) {
    loaded = true
    started = false
    playEvent = null
    const t = current()
    if (t) {
      source(seconds, resume, el('convert').checked, direct)
      announce(t)
    } else {
      timeline?.stop()
      timed = false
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
    cancelAutoplay()
    soughtToEnd = at === current().duration
    if (dj) { dj.plan = null; dj.planTrack = null; dj.lastPlan = 0 }
    if (timed && soughtToEnd && isPlaying()) {
      report('finish')
      return step(1, true, false)
    }
    if (timed || converting) {
      source(at, isPlaying(), converting)
      soughtToEnd = at === current().duration
    } else audio.currentTime = at
    progress()
    save()
  }
  async function continueListening(seed) {
    // Only natural ordinary-queue completion is allowed to start this
    // request. Stop/restart, handoff, queue edits and settings changes fence it.
    if (!autoplayEnabled || dj || repeat || following || !seed || queue.length >= 100000) return
    const request = ++autoplayRequest
    try {
      const result = await api('autoplay/' + seed, 'POST', { exclude: [...new Set(queue)] })
      if (request !== autoplayRequest || following || repeat || !autoplayEnabled || isPlaying()) return
      const seen = new Set(queue)
      const additions = []
      for (const id of result.tracks || []) {
        if (tracks.has(id) && !seen.has(id)) { seen.add(id); additions.push(id) }
      }
      const appended = additions.slice(0, 100000 - queue.length)
      if (!appended.length) return
      const at = queue.length
      queue.push(...appended)
      if (order) order.push(...appended.map((_, i) => at + i))
      index = at
      queueChanged()
      load()
      notify('Continuing with similar songs from your library.', true)
    } catch {
      // Old servers, disconnections and unavailable tracks must stop cleanly.
      if (request === autoplayRequest) notify('Could not continue with similar songs.')
    }
  }
  async function continueDjAtEnd(seed) {
    const session = dj, token = ++autoplayRequest
    if (!session || session.exhausted || !seed) return
    await replenishDj()
    if (dj !== session || token !== autoplayRequest || following || current()?.id !== seed) return
    const next = nextChoice()
    if (!next) return
    index = next.index
    load()
  }
  function step(direction, auto = false, natural = auto && !soughtToEnd) {
    if (!queue.length) return
    if (auto) {
      const choice = nextChoice()
      if (!choice) {
        const seed = current()?.id
        load(false)
        save()
        if (natural) return dj ? continueDjAtEnd(seed) : continueListening(seed)
        return
      }
      index = choice.index
    } else {
      skip()
      const currentIndex = order ? order.indexOf(index) : index
      const next = (currentIndex + direction + queue.length) % queue.length
      index = order ? order[next] : next
    }
    load()
  }
  function toggle() {
    if (isPlaying()) pause()
    else play()
  }
  function volume() {
    const value = outputVolume()
    audio.muted = value === 0
    equalizer.setDirectVolume(value)
    timeline?.volume(value)
    const silent = value === 0
    el('mute').innerHTML = icon(silent ? 'mute' : 'volume')
    el('mute').setAttribute('aria-label', silent ? 'Unmute' : 'Mute')
    el('volume').value = muted ? 0 : volumeLevel
    if (nativeBackground) {
      el('volume').disabled = true
      el('volume').title = 'Use your iPhone or iPad volume buttons'
      el('volume').setAttribute('aria-label', el('volume').title)
    }
    el('volume').style.setProperty('--progress', el('volume').value * 100 + '%')
  }
  el('toggle').onclick = toggle
  el('prev').onclick = () => step(-1)
  el('next').onclick = () => step(1)
  el('seek').onchange = (e) => seek(Number(e.target.value))
  el('volume').oninput = (e) => {
    muted = false
    volumeLevel = Number(e.target.value)
    volume()
  }
  el('mute').onclick = () => {
    if (!volumeLevel) {
      volumeLevel = 0.6
      muted = false
    } else muted = !muted
    volume()
  }
  el('shuffle').onclick = (e) => {
    stopDj()
    if (order) order = null
    else shuffle()
    e.currentTarget.setAttribute('aria-pressed', !!order)
    replan()
    notify(order ? 'Shuffle on' : 'Shuffle off')
    document.dispatchEvent(new Event('yam:player'))
  }
  el('repeat').onclick = (e) => {
    stopDj()
    repeat = (repeat + 1) % 3
    const label = ['Repeat off', 'Repeat queue', 'Repeat song'][repeat]
    e.currentTarget.setAttribute('aria-pressed', !!repeat)
    e.currentTarget.setAttribute('aria-label', label)
    e.currentTarget.title = label
    e.currentTarget.innerHTML = icon('repeat') + (repeat === 2 ? '<sup>1</sup>' : '')
    replan()
    notify(label)
    document.dispatchEvent(new Event('yam:player'))
  }
  try { el('convert').checked = localStorage.getItem('mp3') === 'true' }
  catch { el('convert').checked = false }
  el('convert').onchange = (e) => {
    try { localStorage.setItem('mp3', String(e.target.checked)) }
    catch { notify('Playback settings apply until this tab closes.') }
    if (current()) source(position(), isPlaying(), e.target.checked)
  }
  audio.onplay = () => {
    if (!timed) controls()
  }
  audio.onplaying = () => {
    if (!timed && !audio.paused) {
      beginHistory()
      document.dispatchEvent(new Event('yam:player'))
    }
  }
  audio.onwaiting = () => document.dispatchEvent(new Event('yam:player'))
  audio.onpause = () => {
    if (timed || !audio.paused) return
    if (!audio.ended) requestedPlay = false
    controls()
    save()
  }
  audio.onended = () => {
    if (timed || !audio.ended) return
    report('finish')
    step(1, true)
  }
  audio.ontimeupdate = () => {
    if (!timed) tick()
  }
  audio.onerror = () => {
    if (timed || !current() || !audio.error) return
    if (!converting && [3, 4].includes(audio.error?.code)) {
      source(position(), requestedPlay, true)
      notify('Switched to MP3')
    } else notify('Playback failed. Check the file or try MP3 mode.')
  }
  if ('mediaSession' in navigator) {
    const actions = {
      play,
      pause,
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
    if (document.hidden && isPlaying()) save()
  })
  // Only an explicit user action prepares or consumes a handoff. Ordinary
  // playback checkpoints never modify the pending transfer.
  async function sendHandoff() {
    if (!current()) throw Error('Choose a song first.')
    stopDj()
    // Freeze first, and fence queued autosaves before publishing the snapshot.
    const wasFollowing = following
    following = true
    pause()
    try {
      const arranged = order ? order.map((slot) => queue[slot]) : queue.slice()
      const snapshot = {
        queue: arranged,
        index: order ? order.indexOf(index) : index,
        position: Math.max(0, Math.min(current().duration, position())),
        repeat,
      }
      await saving
      await api('handoff', 'PUT', snapshot)
      notify('Playback ready on another device. Resume within 24 hours.', true)
    } catch (error) {
      following = wasFollowing
      throw error
    }
  }
  async function resumeHandoff(preview) {
    if (!tracks.has(preview.song.id)) throw Error('Refresh your library to find this song.')
    const wasFollowing = following
    following = true
    let transfer
    try {
      await saving
      transfer = await api('handoff/claim', 'POST', { token: preview.token })
    } catch (error) {
      following = wasFollowing
      throw error
    }
    stopDj()
    pause()
    setScope(null)
    const { playback } = transfer
    const original = playback.queue
    const target = original[playback.index]
    queue = original.filter((id) => tracks.has(id))
    index = original.slice(0, playback.index).filter((id) => tracks.has(id)).length
    if (queue[index] !== target) {
      // The library changed while the transfer was in flight. Its saved server
      // state remains available after the next catalogue refresh.
      index = Math.min(index, Math.max(0, queue.length - 1))
    }
    order = null
    repeat = playback.repeat
    el('shuffle').setAttribute('aria-pressed', false)
    el('repeat').setAttribute('aria-pressed', repeat !== 0)
    el('repeat').setAttribute('aria-label', ['Repeat off', 'Repeat queue', 'Repeat song'][repeat])
    el('repeat').title = ['Repeat off', 'Repeat queue', 'Repeat song'][repeat]
    el('repeat').innerHTML = icon('repeat') + (repeat === 2 ? '<sup>1</sup>' : '')
    generation++
    revision = transfer.revision
    saved = queue.length === original.length ? generation : -1
    interacted = false
    load(false, queue[index] === target ? playback.position : 0)
    following = false
    // A mobile browser can require a second tap after the network round trip.
    if (current()) play()
  }
  function restore() {
    cancelAutoplay()
    const selected = queue[index]
    const before = queue.slice(0, index).filter((id) => tracks.has(id)).length
    const oldLength = queue.length
    queue = queue.filter((id) => tracks.has(id))
    index = Math.min(before, Math.max(0, queue.length - 1))
    if (oldLength !== queue.length) {
      setScope(null)
      generation++
      if (order) shuffle()
    }
    if (selected !== queue[index]) {
      interacted = false
      load(false)
    } else {
      if (oldLength !== queue.length) replan()
      changed()
    }
  }
  return {
    pause,
    bindTransitions,
    nativeBackground,
    get playing() {
      return isPlaying()
    },
    get presenceState() {
      if (!current()) return 'idle'
      if (!isPlaying()) return started ? 'paused' : 'idle'
      return (timed ? timeline?.audible : audio.readyState >= 3 && !audio.ended)
        ? 'playing' : 'buffering'
    },
    nextTrack() {
      return tracks.get(nextChoice()?.id)
    },
    current,
    listPolicy, savePolicy,
    transitionScope: () => ({ key: scope, version: generation }),
    startDj,
    djStatus() { return dj ? { mood: dj.mood, discovery: dj.discovery, tracks: queue.slice(index),
      exhausted: dj.exhausted, mix:dj.mix, early:dj.early } : null },
    djCanMix,
    djFeedback() { if (dj) void refreshDjPlan(true) },
    djReason(id = current()?.id) {
      return dj?.reasons?.[id]?.slice() || []
    },
    position,
    equalizer,
    toggle,
    save,
    sendHandoff,
    resumeHandoff,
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
      if (ids.length !== queue.length) { generation++; setScope(null) }
      index = ids.slice(0, state.index).filter((id) => tracks.has(id)).length
      if (index >= queue.length) index = 0
      load(false, queue[index] === ids[state.index] ? state.position || 0 : 0)
    },
    jump(at) {
      if (!Number.isInteger(at) || at < 0 || at >= queue.length) return
      if (at !== index) skip()
      index = at
      load()
    },
    start(ids, at = 0, key = null) {
      if (!ids.length) return
      if (ids.length > 100000) return notify('Choose up to 100,000 songs for the queue')
      if (queue[index] !== ids[at]) skip()
      queue = ids.slice()
      index = at
      if (order) shuffle()
      queueChanged()
      setScope(key)
      load()
    },
    add(id, next = false) {
      if (queue.length >= 100000) return notify('The queue is full')
      const at = next && queue.length ? index + 1 : queue.length
      queue.splice(at, 0, id)
      if (order) {
        // Shuffle traverses queue positions, including repeated song IDs.
        order = order.map((i) => (i >= at ? i + 1 : i))
        order.splice(next ? order.indexOf(index) + 1 : order.length, 0, at)
      }
      queueChanged()
      if (queue.length === 1) load(false)
      else {
        replan()
        changed()
      }
      save()
      notify(next ? 'Playing next' : 'Added to queue', true)
    },
    move(at, to) {
      if (at === to || to < 0 || to >= queue.length || at < 0 || at >= queue.length) return
      queue.splice(to, 0, queue.splice(at, 1)[0])
      const remap = (i) => {
        if (at === i) return to
        if (at < i && to >= i) return i - 1
        if (at > i && to <= i) return i + 1
        return i
      }
      index = remap(index)
      if (order) order = order.map(remap)
      queueChanged()
      replan()
      changed()
      save()
    },
    clear() {
      queue = []
      if (order) order = []
      index = 0
      queueChanged()
      load(false)
      save()
    },
    remove(at) {
      const wasPlaying = isPlaying()
      const removingCurrent = at === index
      const slot = order?.indexOf(index)
      queue.splice(at, 1)
      if (order) order = order.filter((i) => i !== at).map((i) => (i > at ? i - 1 : i))
      if (removingCurrent && order?.length) index = order[Math.min(slot, order.length - 1)]
      else if (at < index) index--
      else if (at === index) index = Math.min(index, Math.max(0, queue.length - 1))
      queueChanged()
      if (removingCurrent) {
        load(wasPlaying)
      } else {
        replan()
        changed()
      }
      save()
    },
  }
}
