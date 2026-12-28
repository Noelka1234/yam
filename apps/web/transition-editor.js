import { SMART_TRANSITION, smartOverlap } from './smart-transition.js'

const cache = new Map()
const clip = (value, min, max) => Math.min(max, Math.max(min, value))

// Pure geometry and unit conversion are shared by the UI and fixture tests.
// Bars are an explicit four-beat estimate, never a detected meter or grid.
export function overlapSeconds(amount, unit, bpm) {
  if (unit === 'seconds') return amount
  if (!(bpm > 0) || !Number.isFinite(bpm)) return NaN
  return amount * 60 / bpm * (unit === 'bars' ? 4 : 1)
}

export function previewGeometry(a, b, overlap) {
  const left = Math.max(.001, a)
  const right = Math.max(.001, b)
  const mix = clip(overlap, 0, Math.min(left, right))
  const total = left + right - mix
  return { outgoing: left / total * 1000, incoming: (left - mix) / total * 1000 }
}

async function waveform(track, edge, profile, signal) {
  const key = profile + ':' + track.id + ':' + track.duration + ':' + edge
  const cached = cache.get(key)
  if (cached && Date.now() - cached.time < 60000) return cached.data
  const response = await fetch('/api/waveform/' + track.id + '?edge=' + edge, {
    signal, headers: { 'X-Yam-Profile': profile },
  })
  if (!response.ok) throw Error('Waveform unavailable; you can still choose an overlap.')
  const data = await response.json()
  if (!Array.isArray(data.peaks) || !Number.isFinite(data.duration) || data.duration <= 0 ||
      data.peaks.length > 96 || data.peaks.some(value => !Number.isFinite(value) || value < 0 || value > 1))
    throw Error('Invalid waveform.')
  if (cache.size >= 24) cache.delete(cache.keys().next().value)
  cache.set(key, { time: Date.now(), data })
  return data
}

// Preview uses the existing bounded PCM playback windows, never the main
// player's graph, queue, EQ, or history. Limit to at most three windows and
// only after an explicit click while the main player is paused.
async function previewWindow(context, track, part, profile, signal) {
  const response = await fetch('/api/stream/' + track.id + '?part=' + part +
    '&rate=' + context.sampleRate + '&format=wav', {
    signal, headers: { 'X-Yam-Profile': profile },
  })
  if (!response.ok) throw Error('Could not prepare preview audio.')
  const lead = Number(response.headers.get('X-Yam-Lead'))
  const frames = Number(response.headers.get('X-Yam-Frames'))
  const buffer = await context.decodeAudioData(await response.arrayBuffer())
  if (!(frames > lead) || lead < 0 || !Number.isFinite(lead)) throw Error('Missing audio timing.')
  return { buffer, start: lead, end: Math.min(frames, buffer.length) }
}

async function audition(context, outgoing, incoming, overlap, profile, signal) {
  const rate = context.sampleRate
  let part = Math.max(0, Math.ceil(outgoing.duration / 16) - 1)
  const last = await previewWindow(context, outgoing, part, profile, signal)
  const end = last.end
  const required = Math.ceil((overlap + 2) * rate)
  const lastCount = Math.min(end - last.start, required)
  const windows = [ { ...last, start: end - lastCount } ]
  if (lastCount < required && part > 0) {
    const previous = await previewWindow(context, outgoing, part - 1, profile, signal)
    // Each nonfinal window includes a codec preroll and a small over-read.
    const previousEnd = Math.min(previous.end, previous.start + 16 * rate)
    const previousCount = Math.min(previousEnd - previous.start, required - lastCount)
    windows.unshift({ ...previous, start: previousEnd - previousCount, end: previousEnd })
  }
  const first = await previewWindow(context, incoming, 0, profile, signal)
  if (signal.aborted) return
  const inCount = Math.min(first.end - first.start, required)
  const outCount = windows.reduce((sum, window) => sum + window.end - window.start, 0)
  const outBuffer = context.createBuffer(2, outCount, rate)
  const inBuffer = context.createBuffer(2, inCount, rate)
  for (let channel = 0; channel < 2; channel++) {
    let at = 0
    for (const window of windows) {
      const samples = window.buffer.getChannelData(Math.min(channel, window.buffer.numberOfChannels-1))
      outBuffer.copyToChannel(samples.subarray(window.start, window.end), channel, at)
      at += window.end - window.start
    }
    const samples = first.buffer.getChannelData(Math.min(channel, first.buffer.numberOfChannels-1))
    inBuffer.copyToChannel(samples.subarray(first.start, first.start + inCount), channel)
  }
  const mix = Math.min(overlap, outCount/rate, inCount/rate)
  const start = context.currentTime + .06
  const join = start + outCount/rate - mix
  const endTime = start + outCount/rate
  const master = context.createGain()
  master.gain.value = .35 // conservative preview gain; equal-gain linear fade
  master.connect(context.destination)
  const out = context.createBufferSource(), into = context.createBufferSource()
  out.buffer = outBuffer
  into.buffer = inBuffer
  const outGain = context.createGain(), inGain = context.createGain()
  out.connect(outGain).connect(master)
  into.connect(inGain).connect(master)
  // Tiny fades at the edges of the audition avoid artificial preview clicks.
  outGain.gain.setValueAtTime(0, start)
  outGain.gain.linearRampToValueAtTime(1, Math.min(start+.025, join))
  outGain.gain.setValueAtTime(1, join)
  outGain.gain.linearRampToValueAtTime(0, endTime)
  inGain.gain.setValueAtTime(0, join)
  inGain.gain.linearRampToValueAtTime(1, endTime)
  const final = join + inCount/rate
  inGain.gain.setValueAtTime(1, Math.max(endTime, final-.025))
  inGain.gain.linearRampToValueAtTime(0, final)
  out.start(start, 0, outBuffer.duration)
  into.start(join, 0, inBuffer.duration)
  return into
}

export function openTransitionEditor({ dialog, player, profile, notify }) {
  const outgoing = player.current(), incoming = player.nextTrack()
  if (!outgoing || !incoming || outgoing.id === incoming.id)
    return notify('Choose two different songs in your playback queue first.')
  const limit = Math.min(10, outgoing.duration / 2, incoming.duration / 2)
  if (!(limit >= .25)) return notify('These songs are too short for a custom overlap.')
  const saved = player.pairOverride(outgoing.id, incoming.id)
  const controller = new AbortController()
  dialog.classList.add('transition-editor')
  dialog.setAttribute('aria-labelledby', 'transition-editor-title')
  dialog.innerHTML = `<form>
    <div class="heading"><h2 id="transition-editor-title">Edit transition</h2><button type="button" class="subtle" id="join-close" aria-label="Close transition editor">Close</button></div>
    <div class="join-tracks">
      <div class="join-track"><small>OUTGOING · END</small><strong id="join-out-title"></strong><span id="join-out-meta"></span></div>
      <div class="join-track"><small>INCOMING · START</small><strong id="join-in-title"></strong><span id="join-in-meta"></span></div>
    </div>
    <div class="join-chart" aria-hidden="true">
      <svg viewBox="0 0 1000 220" preserveAspectRatio="none">
        <rect class="join-overlap" y="0" height="220"/>
        <line x1="0" x2="1000" y1="53" y2="53" class="join-axis"/>
        <line x1="0" x2="1000" y1="167" y2="167" class="join-axis"/>
        <g class="join-out"></g><g class="join-in"></g>
      </svg>
    </div>
    <p id="join-wave-status" role="status">Loading local audio envelopes…</p>
    <fieldset class="join-presets"><legend>Transition</legend>
      <label><input type="radio" name="join-mode" value="smart"> Auto</label>
      <label><input type="radio" name="join-mode" value="fade"> Fade</label>
      <label><input type="radio" name="join-mode" value="custom"> Custom</label>
    </fieldset>
    <div class="join-controls">
      <label for="join-amount">Overlap length<input id="join-amount" type="number" step="any" min="0.01" value="4"></label>
      <label for="join-unit">Unit<select id="join-unit"><option value="seconds">Seconds</option><option value="beats">Beats</option><option value="bars">Bars (4 beats)</option></select></label>
    </div>
    <label class="join-range" for="join-range">Adjust overlap<input id="join-range" type="range" min="0.25" max="10" step=".05" value="4"></label>
    <p><output id="join-result" aria-live="polite"></output></p>
    <p class="join-note">Original speed · local audio · saved for this song pair</p>
    <details class="join-note"><summary>About timing and preview</summary>
      <p>The envelopes are a guide, not a detected beat grid. Pair Auto follows your saved Smart strength and maximum, even in Direct mode. It previews the estimated overlap before optional beat-phase refinement. Short tracks, buffering and browser support may shorten the join.</p>
      <p>Both songs stay intact. In direct mode, applying can briefly restart timed streaming at the same position; no files are edited. Pause playback before opening the editor to audition.</p>
    </details>
    <div class="error" role="alert"></div>
    <div class="actions"><button type="button" id="join-preview" class="secondary">Preview transition</button><button type="button" id="join-reset" class="subtle">Use playback default</button><button type="submit" class="primary">Apply to next transition</button></div>
  </form>`
  const $ = selector => dialog.querySelector(selector)
  const amount = $('#join-amount'), unit = $('#join-unit'), range = $('#join-range')
  const mode = () => $('input[name="join-mode"]:checked').value
  const bpm = Number(outgoing.bpm)
  const meta = track => [track.artist, track.bpm ? Math.round(track.bpm) + ' BPM' : 'Tempo unknown',
    track.musical_key || 'Key unknown'].filter(Boolean).join(' · ')
  $('#join-out-title').textContent = outgoing.title
  $('#join-in-title').textContent = incoming.title
  $('#join-out-meta').textContent = meta(outgoing)
  $('#join-in-meta').textContent = meta(incoming)
  unit.querySelector('[value="beats"]').disabled = unit.querySelector('[value="bars"]').disabled = !(bpm > 0)
  const initialMode = saved === SMART_TRANSITION || saved === undefined && player.transitionSetting() === SMART_TRANSITION
    ? 'smart' : saved === undefined ? 'fade' : 'custom'
  $(`input[value="${initialMode}"]`).checked = true
  amount.value = saved && saved !== SMART_TRANSITION ? saved : 4
  range.max = String(limit)
  let a, b, preview = null
  let seconds = 4
  const previewButton = $('#join-preview')
  function stopPreview() {
    if (!preview) return
    const session = preview
    preview = null
    session.controller.abort()
    session.context.close().catch(() => {})
    previewButton.textContent = 'Preview transition'
  }
  previewButton.onclick = async () => {
    if (preview) return stopPreview()
    if (player.playing) {
      $('.error').textContent = 'Pause playback, then reopen the editor to preview without interrupting your queue.'
      return
    }
    const Audio = window.AudioContext || window.webkitAudioContext
    if (!Audio) {
      $('.error').textContent = 'This browser cannot audition the join. You can still apply the transition.'
      return
    }
    let context, session
    try {
      context = new Audio({ sampleRate: 48000 })
      if (![44100, 48000].includes(context.sampleRate)) throw Error('Unsupported preview sample rate.')
      session = { context, controller: new AbortController() }
      preview = session
      previewButton.textContent = 'Stop preview'
      $('.error').textContent = ''
      await context.resume()
      const node = await audition(context, outgoing, incoming, seconds, profile, session.controller.signal)
      if (preview === session && node) node.onended = () => { if (preview === session) stopPreview() }
    } catch (error) {
      const cancelled = session?.controller.signal.aborted
      if (preview === session) stopPreview()
      else context?.close().catch(() => {})
      if (!controller.signal.aborted && !cancelled) $('.error').textContent = 'Preview unavailable. Your playback queue is unchanged.'
    }
  }
  const onPlayer = () => { if (player.playing) stopPreview() }
  document.addEventListener('yam:player', onPlayer)
  const requested = () => mode() === SMART_TRANSITION
    ? smartOverlap(outgoing, incoming, player.smartPolicy())
    : overlapSeconds(amount.valueAsNumber, unit.value, bpm)
  function drawWave(target, data, start, end, center) {
    const group = $(target)
    group.replaceChildren()
    if (!data) return
    const width = (end - start) / data.peaks.length
    const ns = 'http://www.w3.org/2000/svg'
    for (const [i, peak] of data.peaks.entries()) {
      const bar = document.createElementNS(ns, 'rect')
      const height = Math.max(1, peak * 90)
      bar.setAttribute('x', start + width*i)
      bar.setAttribute('y', center - height/2)
      bar.setAttribute('height', height)
      bar.setAttribute('width', Math.max(.4, width * .75))
      group.append(bar)
    }
  }
  function draw(stop = true) {
    if (stop !== false) stopPreview()
    const estimate = requested()
    const valid = Number.isFinite(estimate) && estimate >= .25
    seconds = valid ? clip(estimate, .25, limit) : 0
    const smart = mode() === SMART_TRANSITION
    amount.disabled = range.disabled = smart
    unit.disabled = mode() !== 'custom'
    if (valid) range.value = String(seconds)
    $('#join-result').textContent = valid
      ? (smart ? 'Estimated auto overlap: ' : 'Planned overlap: ') + seconds.toFixed(2) + ' s' +
        (estimate > limit ? ' (shortened to fit both songs)' : '') +
        (unit.value !== 'seconds' && !smart ? ' · estimated from outgoing BPM' : '')
      : 'Choose at least 0.25 seconds.'
    const layout = previewGeometry(a?.duration || Math.min(12, outgoing.duration),
      b?.duration || Math.min(12, incoming.duration), seconds)
    const overlay = $('.join-overlap')
    overlay.setAttribute('x', layout.incoming)
    overlay.setAttribute('width', Math.max(0, layout.outgoing - layout.incoming))
    drawWave('.join-out', a, 0, layout.outgoing, 53)
    drawWave('.join-in', b, layout.incoming, 1000, 167)
    $('button[type="submit"]').disabled = !valid
    previewButton.disabled = !valid
  }
  for (const button of dialog.querySelectorAll('input[name="join-mode"]')) {
    button.onchange = () => {
      if (mode() === 'fade') { unit.value = 'seconds'; amount.value = 4 }
      draw()
    }
  }
  amount.oninput = draw
  unit.onchange = () => {
    amount.value = Number((seconds / overlapSeconds(1, unit.value, bpm)).toFixed(3))
    draw()
  }
  range.oninput = () => {
    amount.value = Number((range.valueAsNumber / overlapSeconds(1, unit.value, bpm)).toFixed(3))
    draw()
  }
  function finish(setting) {
    try {
      player.savePair(outgoing.id, incoming.id, setting)
      dialog.close()
      notify(setting == null ? 'Playback default restored.' : 'Transition saved for this song pair.', true)
    } catch (error) {
      $('.error').textContent = error.message
    }
  }
  $('#join-reset').onclick = () => finish(null)
  $('#join-close').onclick = () => dialog.close()
  $('form').onsubmit = event => {
    event.preventDefault()
    if (seconds >= .25) finish(mode() === SMART_TRANSITION ? SMART_TRANSITION : seconds)
  }
  dialog.addEventListener('close', () => {
    controller.abort()
    stopPreview()
    document.removeEventListener('yam:player', onPlayer)
    dialog.classList.remove('transition-editor')
    dialog.removeAttribute('aria-labelledby')
  }, { once: true })
  dialog.showModal()
  draw()
  // Sequential requests respect the dedicated single waveform worker.
  void (async () => {
    try {
      a = await waveform(outgoing, 'outro', profile, controller.signal)
      if (controller.signal.aborted) return
      draw(false)
      b = await waveform(incoming, 'intro', profile, controller.signal)
      if (controller.signal.aborted) return
      draw(false)
      $('#join-wave-status').textContent = 'Local peak envelopes · shaded region is the planned overlap'
    } catch (error) {
      if (!controller.signal.aborted) $('#join-wave-status').textContent = 'Waveform unavailable. Overlap controls still work.'
    }
  })()
}
