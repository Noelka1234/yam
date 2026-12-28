import { plannedOverlap, blendGains } from './smart-transition.js'

// Best effort for browsers without Web Audio. Only move the queue when
// the incoming element actually plays. The media clock drives both gains.
export function createMediaTimeline({ tracks, serverEq, next, queueNext = next, pairOverlap = (_from, _to, setting) => setting, advance, ended, started, tick, fallback }) {
  let active,
    upcoming,
    tail,
    timer,
    paused = false,
    volume = 1,
    fade = 0,
    convert = false
  const position = () => (active ? active.offset + active.audio.currentTime : 0)
  const running = () => !!active && !paused

  function make(id, at = 0) {
    const audio = new Audio()
    const deck = { audio, id, offset: convert ? at : 0 }
    audio.preload = 'auto'
    audio.onplaying = () => {
      if (!running()) return
      if (deck === upcoming) {
        tail = active
        active = deck
        upcoming = null
        tail.finish = advance(active.index)
      }
      if (deck === active) {
        if (!deck.announced) started()
        deck.announced = true
        pump()
      }
    }
    audio.onended = pump
    audio.onerror = () => fail(deck)
    audio.src = '/api/stream/' + id + (convert ? '?format=mp3&start=' + at + (serverEq ? '&eq=1' : '') : '')
    if (!convert && at) audio.currentTime = at
    return deck
  }
  function release(deck) {
    if (!deck) return
    const a = deck.audio
    a.onended = a.onplaying = a.onerror = null
    a.pause()
    a.removeAttribute('src')
    a.load()
  }
  function stop() {
    clearInterval(timer)
    release(active)
    release(upcoming)
    release(tail)
    active = upcoming = tail = null
    paused = false
  }
  function fail(deck) {
    if (deck === upcoming) {
      deck.failed = true
      if (active.audio.ended && running()) pump()
    } else if (deck === active && running()) {
      const at = position()
      stop()
      fallback(at)
    }
  }
  function begin(deck) {
    deck.requested = true
    deck.audio.play().catch((e) => {
      if (e.name !== 'AbortError') fail(deck)
    })
  }
  function level(deck, gain) {
    deck.audio.muted = volume === 0
    deck.audio.volume = volume * gain
  }
  function pump() {
    if (!running()) return
    if (tail && (tail.audio.ended || !active.overlap)) {
      tail.finish()
      release(tail)
      tail = null
    }
    if (tail) {
      const mix = Math.min(1, active.audio.currentTime / active.overlap)
      const [out, into] = blendGains(mix)
      level(active, into)
      level(tail, out)
    } else level(active, 1)
    if (!tail && !upcoming) {
      const choice = next()
      if (choice) {
        upcoming = make(choice.id)
        upcoming.index = choice.index
        upcoming.plannedOverlap = plannedOverlap(pairOverlap(active.id, choice.id, fade), tracks.get(active.id), tracks.get(choice.id))
      }
    }
    if (active.audio.ended && (!upcoming || upcoming.failed)) {
      const failed = !!upcoming
      stop()
      ended(failed)
      return
    }
    if (upcoming && !upcoming.failed && !upcoming.requested) {
      const length = tracks.get(active.id).duration
      const left = length - position()
      const overlap = Math.min(upcoming.plannedOverlap, length / 2, tracks.get(upcoming.id).duration / 2)
      if (active.audio.ended) {
        level(upcoming, 1)
        begin(upcoming)
      } else if (overlap && left > 0 && left <= overlap && upcoming.audio.readyState >= 3) {
        level(upcoming, 0)
        // Some mobile browsers ignore the media volume setter.
        if (upcoming.audio.volume === 0 && active.audio.volume === volume) {
          upcoming.overlap = left
          begin(upcoming)
        }
      }
    }
    tick()
  }
  function resume() {
    if (!paused || !active) return false
    paused = false
    if (!active.audio.ended) begin(active)
    if (tail && !tail.audio.ended) begin(tail)
    timer = setInterval(pump, 60)
    pump()
    return true
  }
  return {
    stop,
    position,
    resume,
    get running() {
      return running()
    },
    get audible() {
      return running() && !active.audio.paused && !active.audio.ended && active.audio.readyState >= 3
    },
    start(id, at, mp3, seconds) {
      stop()
      convert = mp3 || serverEq
      fade = seconds
      active = make(id, at)
      level(active, 1)
      paused = true
      resume()
    },
    pause() {
      if (!running()) return
      paused = true
      clearInterval(timer)
      active.audio.pause()
      tail?.audio.pause()
      if (upcoming?.requested) {
        upcoming.audio.pause()
        upcoming.requested = false
      }
    },
    replan(seconds) {
      fade = seconds
      if (upcoming) {
        const adjacent = queueNext()
        if (upcoming.requested && !upcoming.audio.paused &&
            upcoming.audio.currentTime > 0 && adjacent?.id === upcoming.id) {
          upcoming.index = adjacent.index
          return // onplaying owns the already audible handoff
        }
        const choice = next()
        if (choice?.id === upcoming.id && !upcoming.failed) {
          upcoming.index = choice.index
          if (!upcoming.requested)
            upcoming.plannedOverlap = plannedOverlap(pairOverlap(active.id, upcoming.id, fade), tracks.get(active.id), tracks.get(upcoming.id))
        } else {
          release(upcoming)
          upcoming = null
        }
      }
      pump()
    },
    volume(value) {
      volume = value
      pump()
    },
  }
}
