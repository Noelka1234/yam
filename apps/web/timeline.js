// The rendering clock owns every join. Timers only fetch more audio, update
// the UI and retire finished tracks. All scheduling math uses integer frames.
import {
  isSmartSetting, PHASE_WINDOW, bufferOverlap, plannedOverlap,
  measureBeatPhase, alignOverlap, measureQuietEdge, scheduleBlend, verifiedSilentOutro,
} from './smart-transition.js'

const secondsPerPart = 16

export function createTimeline({
  context,
  input,
  tracks,
  next,
  queueNext = next,
  pairOverlap = (_from, _to, setting) => setting,
  advance,
  ended,
  started,
  tick,
  fallback,
  profile,
  trimQuietOutro = () => false,
  progressive = () => false,
  earlyPlan = () => null,
}) {
  const rate = context.sampleRate
  const partSize = secondsPerPart * rate
  const now = () => Math.round(context.currentTime * rate)
  const master = context.createGain()
  master.connect(input)
  let active,
    upcoming,
    tail,
    timer,
    paused = false,
    fade = 0,
    mp3 = false

  // Cap both compressed transfer size and estimated decoded stereo memory.
  // Leave room for an overlapping pair and the next preload on phones.
  const smallDevice = navigator.deviceMemory <= 4 || matchMedia('(pointer: coarse)').matches
  const maxDuration = smallDevice ? 90 : 210
  const maxBytes = (smallDevice ? 5 : 12) * 1024 * 1024

  async function read(deck, url, original = false) {
    const { signal } = deck.abort
    const headers = { 'X-Yam-Profile': profile }
    if (original) headers.Range = 'bytes=0-' + (maxBytes - 1)
    for (let attempt = 0; ; attempt++) {
      let response
      try {
        response = await fetch(url, { signal, headers })
        if (!response.ok) throw Error('Audio unavailable')
        if (original) {
          const size = Number(response.headers.get('Content-Length'))
          const range = response.headers.get('Content-Range')
          if (
            !(size > 0 && size <= maxBytes) ||
            (response.status === 206 && range !== 'bytes 0-' + (size - 1) + '/' + size)
          ) {
            await response.body?.cancel()
            return null
          }
        }
        return { response, data: await response.arrayBuffer() }
      } catch (error) {
        if (signal.aborted || (response && !response.ok && response.status < 500)) throw error
        // Retry dropped bodies too. Keep rendering any already scheduled
        // frames while the server recovers, without advancing queue history.
        const buffered = ((deck.through ?? active?.end ?? 0) - now()) / rate
        if (attempt >= 3 && (buffered < 1 || attempt >= 10)) throw error
        await new Promise((resolve) => {
          const done = () => {
            clearTimeout(timer)
            signal.removeEventListener('abort', done)
            window.removeEventListener('online', done)
            resolve()
          }
          const timer = setTimeout(done, Math.min(1500, 180 * 2 ** attempt))
          signal.addEventListener('abort', done)
          window.addEventListener('online', done)
        })
        if (signal.aborted) throw error
      }
    }
  }

  async function decode(deck, part) {
    const song = tracks.get(deck.id)
    const stream = '/api/stream/' + deck.id
    if (
      !mp3 && !progressive() &&
      part === Math.floor(deck.from / partSize) &&
      song?.duration > 0 &&
      song.duration <= maxDuration &&
      ['flac', 'mp3', 'ogg', 'opus'].includes(song.format)
    ) {
      // Short originals use no encoder slots. The browser decodes at the
      // output rate and keeps both sides of the join in memory.
      const source = await read(deck, stream, true)
      if (source && !deck.abort.signal.aborted) {
        try {
          const buffer = await context.decodeAudioData(source.data)
          const offset = part * partSize
          if (
            buffer.numberOfChannels <= 2 &&
            buffer.length > deck.from &&
            Math.abs(buffer.duration - song.duration) < 0.25
          )
            return { buffer, offset, length: buffer.length - offset, last: true }
        } catch {
          // Browser codec unavailable. Use the same timed conversion as a long file.
        }
      }
    }
    const format = mp3 ? 'mp3' : 'wav'
    const url = stream + '?part=' + part + '&rate=' + rate + '&format=' + format
    const { response, data } = await read(deck, url)
    const frames = Number(response.headers.get('X-Yam-Frames'))
    const lead = Number(response.headers.get('X-Yam-Lead'))
    if (Number(response.headers.get('X-Yam-Window')) !== partSize || !(frames > lead))
      throw Error('Missing audio timing')
    const buffer = await context.decodeAudioData(data)
    // Some native decoders include the encoder and decoder delays instead
    // of honoring the Xing tag. Reject ambiguous lengths instead of drifting.
    let trim = 0
    if (buffer.length !== frames) {
      const coded = Number(response.headers.get('X-Yam-Coded-Frames'))
      const extra = buffer.length - coded
      if (!mp3 || (extra !== 0 && extra !== 1152)) throw Error('Unsupported decoder timing')
      trim = Number(response.headers.get('X-Yam-Skip')) + extra
      if (trim + frames > buffer.length) throw Error('Incomplete audio')
    }
    const length = Math.min(partSize, frames - lead)
    return { buffer, offset: lead + trim, length, last: frames - lead <= partSize,
      version: response.headers.get("X-Yam-Source-Version") }
  }

  function make(id, position = 0) {
    const gain = context.createGain()
    gain.connect(master)
    return {
      id,
      gain,
      from: Math.round(position * rate),
      part: Math.floor(position / secondsPerPart),
      abort: new AbortController(),
      nodes: new Set(),
      through: null,
      end: null,
      version: null,
      rejectedEarly: null,
    }
  }

  function retire(deck) {
    if (!deck) return
    deck.abort.abort()
    deck.gain.disconnect()
    for (const node of deck.nodes) {
      node.onended = null
      node.stop()
      node.disconnect()
    }
    deck.nodes.clear()
  }

  function stop() {
    clearInterval(timer)
    paused = false
    retire(active)
    retire(upcoming)
    retire(tail)
    active = upcoming = tail = null
  }

  function position() {
    if (!active) return 0
    if (active.through === null) return active.from / rate
    return Math.max(active.from, Math.min(now(), active.through) - active.origin) / rate
  }

  function earlyKey(plan) {
    return plan && `${plan.from}:${plan.to}:${plan.sourceVersion}:${plan.targetVersion}:${plan.start}:${plan.end}`
  }

  function viableEarly(plan, deck, block, ready) {
    if (!plan || !active || plan.from !== active.id || plan.to !== deck.id ||
        !active.version || block.version !== plan.targetVersion ||
        active.version !== plan.sourceVersion || deck.from !== 0 ||
        active.origin == null || !Number.isFinite(plan.start) || !Number.isFinite(plan.end)) return null
    const start = active.origin + Math.round(plan.start * rate)
    const boundary = active.origin + Math.round(plan.end * rate)
    const overlap = boundary-start
    if (overlap < rate*1.4 || overlap > rate*4 || start < ready+rate*.12 ||
        active.through < boundary || active.soloAt > start ||
        block.length < overlap + rate*.25 ||
        (block.last && block.length < overlap*2) ||
        (active.end != null && boundary >= active.end)) return null
    return {start,boundary}
  }

  function schedule(deck, block) {
    if (block.version) {
      if (deck.version && deck.version !== block.version) throw Error('Audio source changed')
      deck.version = block.version
    }
    const partStart = deck.part * partSize
    const skip = Math.max(0, deck.from - partStart)
    const length = block.length - skip
    if (length <= 0) throw Error('Past end of track')
    const ready = now() + Math.ceil(rate * 0.045)
    let start = deck.through ?? ready
    let join = null
    if (deck === upcoming && deck.through === null && deck.early) {
      const timing = viableEarly(deck.early, deck, block, ready)
      if (!timing) throw Error('Measured DJ join no longer ready')
      start = timing.start
      deck.soloAt = timing.boundary
      join = { predecessor: active, boundary: timing.boundary, early: true }
    } else if (deck === upcoming && deck.through === null) {
      // A verified silent tail is optional. Only shorten a Smart + Gapless
      // join after its successor decoded, with enough scheduling headroom.
      // The untrimmed source remains available if the plan is cancelled.
      const originalEnd = active.end
      const trim = isSmartSetting(deck.setting) && trimQuietOutro() && deck.plannedOverlap > 0
        ? Math.round((active.verifiedSilentOutro ?? 0) * rate) : 0
      const requestedFrames = Math.floor(deck.plannedOverlap * rate)
      const shortenedEnd = originalEnd - trim
      const applyTrim = trim > 0 && shortenedEnd - ready >= requestedFrames &&
        shortenedEnd - (active.soloAt ?? active.start) >= requestedFrames &&
        shortenedEnd > active.start
      const end = applyTrim ? shortenedEnd : originalEnd
      // Short recordings cannot have intersecting fade-in and fade-out.
      const limit = Math.max(0, Math.floor(Math.min(
        bufferOverlap(deck.setting) * rate,
        (end - active.start) / 2,
        end - (active.soloAt ?? active.start),
        block.last ? length / 2 : Infinity,
        end - ready,
      )))
      let overlap = Math.min(limit, Math.floor(deck.plannedOverlap * rate))
      if (isSmartSetting(deck.setting) && deck.plannedOverlap > 0) {
        const incoming = tracks.get(deck.id)
        const leadLength = Math.min(length, PHASE_WINDOW * rate)
        const introQuiet = measureQuietEdge(block.buffer, block.offset + skip, leadLength, 'intro')
        const quietSum = Math.max(0, (active.endingQuiet ?? 0) - (applyTrim ? trim / rate : 0)) + introQuiet
        // A normal inter-beat gap is not a silent outro/intro.
        const quietFloor = Math.min(limit / rate, quietSum >= 1 ? quietSum + .6 : .6)
        const target = Math.min(limit / rate, Math.max(deck.plannedOverlap, quietFloor))
        overlap = Math.min(limit, Math.floor(target * rate))
        if (!applyTrim && deck.plannedOverlap >= 1.5 && active.endingBeat) {
          // The incoming deck begins at zero. Inspect the decoded first
          // window once before scheduling, not during the playback pump.
          const firstBeat = measureBeatPhase(block.buffer, block.offset + skip,
            leadLength, 0, incoming?.bpm)
          const aligned = alignOverlap(target, limit / rate, active.endingBeat, firstBeat, bufferOverlap(deck.setting), quietFloor)
          if (aligned != null) overlap = Math.min(limit, Math.floor(aligned * rate))
        }
      }
      // Do not truncate a tail when a zero-overlap fallback is necessary.
      const boundary = overlap > 0 ? end : originalEnd
      start = Math.max(ready, boundary - overlap)
      deck.soloAt = boundary
      if (overlap > 0) join = { predecessor: active, boundary }
    }
    // A stalled connection may miss the render deadline. Resume from the
    // first unsent frame without dropping samples or counting the stall.
    if (start < now()) {
      if (join?.early) throw Error("Measured DJ render deadline passed")
      start = now() + Math.ceil(rate * .045)
      // If the render clock passed our planned overlap during preparation,
      // retain the original ending rather than scheduling an inverted fade.
      if (join && start >= join.boundary) {
        start = Math.max(start, active.end)
        deck.soloAt = active.end
        join = null
      }
    }
    if (deck.through === null) deck.start = start
    deck.origin = start - partStart - skip
    deck.through = start + length
    if (block.last) deck.end = deck.through
    deck.part++
    const node = context.createBufferSource()
    node.buffer = block.buffer
    node.connect(deck.gain)
    deck.nodes.add(node)
    node.onended = () => {
      node.disconnect()
      deck.nodes.delete(node)
      pump()
    }
    node.start(start / rate, (block.offset + skip) / rate, length / rate)
    if (join) {
      const {predecessor, boundary} = join
      scheduleBlend(predecessor.gain.gain, deck.gain.gain, start / rate, boundary / rate)
      if (join.early) {
        // Keep the original EOF until the incoming deck actually becomes
        // audible. Cancelling beforehand leaves a fully playable original.
        deck.earlyBoundary = boundary
      } else if (boundary < predecessor.end) {
        predecessor.untrimmedEnd = predecessor.end
        predecessor.end = boundary
      }
    }
    const audioWindow = {buffer: block.buffer, offset: block.offset + skip, length}
    if (!block.last) deck.previousAudio = audioWindow
    if (block.last) {
      const song = tracks.get(deck.id)
      if (isSmartSetting(fade) && song?.duration >= 12) {
        const windows = [deck.previousAudio, audioWindow].filter(Boolean)
        deck.verifiedSilentOutro = verifiedSilentOutro(windows, rate)
      }
      deck.previousAudio = null
      if (isSmartSetting(fade) ||
          (deck === active && isSmartSetting(pairOverlap(deck.id, next()?.id, fade)))) {
        const count = Math.min(length, PHASE_WINDOW * rate)
        deck.endingQuiet = measureQuietEdge(block.buffer, block.offset + skip + length - count,
          count, 'outro')
        // Relative to the decoded final sample, not the rounded catalogue duration.
        // Schedule the audio first: measuring the ending never delays its start.
        if (song?.pulse >= .25 && !song.analysis_failed) {
          deck.endingBeat = measureBeatPhase(block.buffer, block.offset + skip + length - count,
            count, -count / rate, song.bpm)
        }
      }
    }
  }

  async function fill(deck) {
    if (deck.fetching || deck.end !== null || deck.failed) return
    const choice = deck === active ? next() : null
    const lookahead = choice ? pairOverlap(deck.id, choice.id, fade) : fade
    if (deck.through !== null && deck.through - now() > (10 + bufferOverlap(lookahead)) * rate) return
    deck.fetching = true
    const timeout = setTimeout(() => deck.abort.abort(), 25000)
    try {
      const block = await decode(deck, deck.part)
      if (deck.abort.signal.aborted) throw Error('Cancelled')
      if (deck !== active && deck !== upcoming) return
      schedule(deck, block)
    } catch {
      if (deck !== active && deck !== upcoming) return
      deck.failed = true
    } finally {
      clearTimeout(timeout)
      deck.fetching = false
    }
    pump()
  }

  function finishTail(time) {
    if (!tail || time < tail.end) return
    tail.finish()
    retire(tail)
    tail = null
  }

  function pump() {
    if (!active || paused) return
    const time = now()
    finishTail(time)
    if (upcoming?.start != null && time >= upcoming.start) {
      tail = active
      active = upcoming
      upcoming = null
      if (active.earlyBoundary != null) tail.end = active.earlyBoundary
      tail.finish = advance(active.index, active.earlyBoundary != null)
      finishTail(time)
    }
    if (active.failed) {
      const at = position()
      stop()
      fallback(at)
      return
    }
    if (!active.announced && time >= active.start) {
      active.announced = true
      started()
    }
    if (upcoming?.early && upcoming.failed) {
      active.rejectedEarly = earlyKey(upcoming.early)
      retire(upcoming)
      upcoming = null
    }
    if (!upcoming && progressive() && active.announced && active.origin != null) {
      const choice = next(), plan = earlyPlan()
      if (choice && plan?.from === active.id && plan.to === choice.id &&
          earlyKey(plan) !== active.rejectedEarly && active.version === plan.sourceVersion) {
        const start = active.origin + Math.round(plan.start*rate)
        const boundary = active.origin + Math.round(plan.end*rate)
        // Do not touch outgoing gain until the necessary outgoing frames and
        // enough incoming decoded data exist. Begin preparation within 12s.
        if (start-time > rate*.6 && start-time < rate*12 &&
            active.through >= boundary && (active.end == null || boundary < active.end)) {
          upcoming = make(choice.id)
          upcoming.index = choice.index
          upcoming.setting = pairOverlap(active.id, choice.id, fade)
          upcoming.early = {...plan}
          upcoming.plannedOverlap = plan.end-plan.start
        }
      }
    }
    if (active.end === null) {
      if (!upcoming?.early || upcoming.start == null) void fill(active)
      if (upcoming?.early) void fill(upcoming)
    } else {
      const choice = !upcoming && next()
      if (choice) {
        upcoming = make(choice.id)
        upcoming.index = choice.index
        upcoming.setting = pairOverlap(active.id, choice.id, fade)
        upcoming.plannedOverlap = plannedOverlap(upcoming.setting, tracks.get(active.id), tracks.get(choice.id))
      }
      if (upcoming) void fill(upcoming)
      if (time >= active.end && (!upcoming || upcoming.failed)) {
        const failed = !!upcoming
        stop()
        ended(failed)
        return
      }
    }
    tick()
  }

  function replan(seconds) {
    fade = seconds
    if (!active) return
    const adjacent = queueNext()
    if (upcoming?.start != null && now() >= upcoming.start && adjacent?.id === upcoming.id) {
      // The join has already begun on the render clock; never retire its
      // audible deck just because the editor was saved on this pump tick.
      // An actual queue replacement still cancels the obsolete deck.
      upcoming.index = adjacent.index
      if (!paused) pump()
      return
    }
    if (upcoming) {
      const choice = next()
      if (choice?.id === upcoming.id && !upcoming.failed &&
          (upcoming.early ? earlyKey(upcoming.early) === earlyKey(earlyPlan()) &&
             progressive() : upcoming.setting === pairOverlap(active.id, choice.id, fade))) {
        upcoming.index = choice.index
        return
      }
      retire(upcoming)
      upcoming = null
      if (active.untrimmedEnd != null) {
        active.end = active.untrimmedEnd
        active.untrimmedEnd = null
      }
      const gain = active.gain.gain
      // Preserve the fade-in if this track is still crossing its predecessor.
      const restore = Math.max(context.currentTime, (tail?.end ?? 0) / rate)
      gain.cancelScheduledValues(restore + 1 / rate)
      gain.setValueAtTime(1, restore + 1 / rate)
    }
    pump()
  }

  return {
    stop,
    position,
    replan,
    get canRerank() { return !upcoming && !tail },
    get running() {
      return !!active && !paused
    },
    get audible() {
      return !!active && !paused && active.start != null && active.through != null &&
        now() >= active.start && now() < active.through && context.state === 'running'
    },
    pause() {
      if (!active || paused) return
      paused = true
      clearInterval(timer)
      // Freeze the rendering clock, including both halves of a crossfade.
      context.suspend().catch(stop)
    },
    resume() {
      if (!paused) return false
      paused = false
      timer = setInterval(pump, 80)
      pump()
      return true
    },
    volume(value) {
      master.gain.setTargetAtTime(value, context.currentTime, 0.008)
    },
    start(id, at, convert, seconds) {
      stop()
      mp3 = convert
      fade = seconds
      active = make(id, at)
      timer = setInterval(pump, 80)
      pump()
    },
  }
}
