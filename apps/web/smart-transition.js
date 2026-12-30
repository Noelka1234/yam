// A small, deterministic planner using the existing local catalogue analysis.
// We do not infer beat phase from BPM alone or stretch either track.
// Compatible pairs use beat-length overlaps, with optional measured local
// onset alignment when both already-decoded windows are sufficiently stable.
export const SMART_TRANSITION = 'smart'
export const SMART_MAX_OVERLAP = 6 // Existing Balanced default.
export const SMART_STRENGTHS = ['gentle', 'balanced', 'strong']
export function smartSetting(strength = 'balanced', maxOverlap = SMART_MAX_OVERLAP) {
  return Object.freeze({
    mode: SMART_TRANSITION,
    strength: SMART_STRENGTHS.includes(strength) ? strength : 'balanced',
    maxOverlap: Number.isInteger(maxOverlap) && maxOverlap >= 1 && maxOverlap <= 10
      ? maxOverlap : SMART_MAX_OVERLAP,
  })
}
export const isSmartSetting = value => value === SMART_TRANSITION || value?.mode === SMART_TRANSITION
const DEFAULT_SMART = smartSetting()
const preferences = value => isSmartSetting(value) && typeof value === 'object'
  ? SMART_STRENGTHS.includes(value.strength) && Number.isInteger(value.maxOverlap) &&
      value.maxOverlap >= 1 && value.maxOverlap <= 10
    ? value : smartSetting(value.strength, value.maxOverlap)
  : DEFAULT_SMART


const keys = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B']
function fifths(key) {
  if (typeof key !== 'string') return null
  const [name, mode] = key.split(' ')
  const root = keys.indexOf(name)
  if (root < 0 || !['major', 'minor'].includes(mode)) return null
  return ((root + (mode === 'minor' ? 3 : 0)) * 7) % 12
}

function keyDistance(a, b) {
  const x = fifths(a), y = fifths(b)
  if (x == null || y == null) return null
  const delta = Math.abs(x - y)
  return Math.min(delta, 12 - delta)
}

function analysed(track) {
  return !!track && !track.analysis_failed &&
    Number.isFinite(track.bpm) && track.bpm >= 55 && track.bpm <= 200 &&
    Number.isFinite(track.pulse) && track.pulse >= .25 &&
    Number.isFinite(track.energy) && track.energy >= 0 && track.energy <= 1 &&
    Number.isFinite(track.loudness_db) && track.loudness_db > -65
}

export function smartOverlap(outgoing, incoming, setting = SMART_TRANSITION) {
  const { strength, maxOverlap } = preferences(setting)
  if (!outgoing || !incoming) return 0
  // Repeating the exact same recording on top of itself can sound hollow.
  if (outgoing.id != null && outgoing.id === incoming.id) return 0
  // No reliable tempo: a gentle fixed overlap is safer than pretending to
  // know the rhythm. The scheduler further shortens it for short tracks.
  if (!analysed(outgoing) || !analysed(incoming)) return 1

  const tempoDelta = Math.abs(outgoing.bpm - incoming.bpm) / Math.min(outgoing.bpm, incoming.bpm)
  const energyDelta = Math.abs(outgoing.energy - incoming.energy)
  const levelDelta = Math.abs(outgoing.loudness_db - incoming.loudness_db)
  const harmony = keyDistance(outgoing.musical_key, incoming.musical_key)
  // Large differences would clash in a long blend. Avoid assuming that a
  // half/double BPM estimate means the songs actually share a beat grid.
  if (tempoDelta > .075 || energyDelta > .35 || levelDelta > 12 || (harmony != null && harmony >= 4)) return .65

  let beats = 2
  if (tempoDelta <= .045 && energyDelta <= .25 && levelDelta <= 8 &&
      (harmony == null || harmony <= 2)) beats = 4
  if (tempoDelta <= .025 && energyDelta <= .18 && levelDelta <= 6 &&
      harmony != null && harmony <= 1 && Math.min(outgoing.pulse, incoming.pulse) >= .4) beats = 8

  // Strength only changes compatible beat groups. Poor or unknown matches
  // keep their conservative fallback; the cap is always a ceiling.
  if (strength === 'gentle') beats = Math.max(1, beats / 2)
  else if (strength === 'strong') beats *= 2
  const period = 60 / outgoing.bpm
  // Cap by whole beat lengths, not by an arbitrary fractional beat. Actual
  // duration may be shorter when preloading finishes late or a track is short.
  while (beats > 1 && beats * period > maxOverlap) beats /= 2
  return Math.min(maxOverlap, beats * period)
}

// Numeric fixed crossfades and gapless joins keep their existing behavior.
export const plannedOverlap = (setting, outgoing, incoming) =>
  isSmartSetting(setting) ? smartOverlap(outgoing, incoming, setting) : setting
export const bufferOverlap = (setting) =>
  isSmartSetting(setting) ? preferences(setting).maxOverlap : setting

// Only inspect the ends of buffers Yam has already decoded for playback.
// Each measurement reads at most eight seconds, at stride 8, into ~800
// 10-ms energy bins. Nothing is retained except three numeric estimates.
export const PHASE_WINDOW = 8

export function measureBeatPhase(buffer, offset, length, origin, bpm) {
  if (!Number.isFinite(bpm) || bpm < 55 || bpm > 200) return null
  const rate = buffer.sampleRate, hop = Math.round(rate / 100)
  const expected = 60 / bpm
  const count = Math.min(Math.floor(length / hop), Math.floor(PHASE_WINDOW * rate / hop))
  if (count * hop / rate < 4 * expected) return null
  if (!buffer.numberOfChannels) return null
  const left = buffer.getChannelData(0)
  const right = buffer.numberOfChannels > 1 ? buffer.getChannelData(1) : null
  const normalizer = 5000 / (Math.ceil(hop / 8) * (right ? 2 : 1))
  // Bound main-thread work well below the scheduler's 45ms start headroom.
  // Slow devices keep the ordinary adaptive fade without the phase refinement.
  const deadline = performance.now() + 8
  const flux = new Float64Array(count)
  let previous = 0, strongest = 0
  for (let bin = 0; bin < count; bin++) {
    if ((bin & 31) === 0 && performance.now() > deadline) return null
    let power = 0
    const start = offset + bin * hop
    for (let at = start; at < start + hop; at += 8) {
      const l = left[at], r = right ? right[at] : 0
      power += l*l + r*r
    }
    const level = Math.log1p(normalizer * power)
    if (bin) flux[bin] = Math.max(0, level - previous)
    strongest = Math.max(strongest, flux[bin])
    previous = level
  }
  if (!(strongest >= .2)) return null
  const peaks = []
  for (let bin = 1; bin < count - 1; bin++) {
    if (flux[bin] >= Math.max(.2, strongest * .18) &&
        flux[bin] >= flux[bin - 1] && flux[bin] > flux[bin + 1])
      peaks.push([origin + (bin + .5) * hop / rate, flux[bin]])
  }
  if (peaks.length < 4 || peaks.at(-1)[0] - peaks[0][0] < 3 * expected) return null
  const weight = peaks.reduce((sum, peak) => sum + peak[1], 0)
  if (strongest > .38 * weight) return null

  // Refine slightly around the already cached tempo, rather than inventing a
  // new BPM. Strong circular coherence means the onset positions repeat.
  let best = null
  for (let step = -6; step <= 6; step++) {
    if (performance.now() > deadline) return null
    const period = expected * (1 + step * .0025)
    let x = 0, y = 0
    for (const [time, strength] of peaks) {
      const angle = 2 * Math.PI * time / period
      x += strength * Math.cos(angle)
      y += strength * Math.sin(angle)
    }
    const confidence = Math.hypot(x, y) / weight
    if (!best || confidence > best.confidence) {
      const phase = ((Math.atan2(y, x) / (2 * Math.PI) + 1) % 1) * period
      best = {period, phase, confidence}
    }
  }
  return best.confidence >= .72 ? best : null
}

// The outgoing phase uses a clock relative to the final sample; the incoming
// phase uses a clock relative to its first sample. Choose a nearby overlap
// which lets the incoming beat land on the outgoing beat at original speed.
export function alignOverlap(target, limit, outgoing, incoming, maxOverlap = SMART_MAX_OVERLAP, quietFloor = 0) {
  if (!outgoing || !incoming || target < 1.5 || limit < target - outgoing.period) return null
  const period = outgoing.period
  if (Math.abs(period - incoming.period) / period > .015) return null
  const remainder = ((incoming.phase - outgoing.phase) % period + period) % period
  const max = Math.min(limit, maxOverlap, target + period)
  const min = Math.max(.75, target - period, quietFloor)
  const nearest = Math.round((target - remainder) / period)
  let chosen = null
  for (const k of [nearest, nearest - 1, nearest + 1]) {
    const overlap = remainder + k * period
    if (overlap < min || overlap > max) continue
    // Do not call it alignment if the rhythms would noticeably drift apart.
    if (Math.abs(period - incoming.period) * overlap / period > .045) continue
    if (chosen == null || Math.abs(target - overlap) < Math.abs(target - chosen)) chosen = overlap
  }
  return chosen
}

// Same bounded, power-shaped gain as the native two-deck player. A joint
// peak guard limits extra gain without the pronounced linear midpoint dip.
export function blendGains(progress) {
  const phase = Math.max(0, Math.min(1, progress)) * Math.PI / 2
  const a = Math.cos(phase), b = Math.sin(phase)
  const scale = Math.min(1, 1.25 / (a + b))
  return [a * scale, b * scale]
}

// Short linear segments let replan cancel scheduled fades safely.
export function scheduleBlend(out, into, start, end) {
  out.setValueAtTime(1, start)
  into.setValueAtTime(0, start)
  for (let i=1; i<=16; i++) {
    const [a,b] = blendGains(i/16)
    const time = start + (end-start)*i/16
    out.linearRampToValueAtTime(i===16 ? 0 : a, time)
    into.linearRampToValueAtTime(b, time)
  }
}

// Detect contiguous quiet edge samples in already-decoded audio only.
// Inspect up to 8s with a hard budget, and never seek past music.
export function measureQuietEdge(buffer, offset, length, edge) {
  if (!buffer.numberOfChannels) return 0
  const rate = buffer.sampleRate, hop = Math.round(rate/100)
  const count = Math.min(Math.floor(length/hop), 800)
  if (count < 10) return 0
  const source = buffer.getChannelData(0)
  const other = buffer.numberOfChannels > 1 ? buffer.getChannelData(1) : null
  const levels = []
  const deadline = performance.now() + 4
  const start = edge === 'outro' ? offset+length-count*hop : offset
  for (let bin=0; bin<count; bin++) {
    if ((bin & 31)===0 && performance.now()>deadline) return 0
    let power = 0, n = 0
    for (let k=0; k<hop; k+=16) {
      const l = source[start+bin*hop+k], r = other ? other[start+bin*hop+k] : 0
      power += l*l+r*r
      n += other ? 2 : 1
    }
    levels.push(Math.sqrt(power/n))
  }
  const sorted = [...levels].sort((a,b)=>a-b)
  const peak = sorted[Math.floor((count-1)*.98)]
  if (peak < .012) return 0
  const threshold = Math.min(.012, Math.max(.0018, peak*.045))
  if (edge === 'outro') levels.reverse()
  for (let i=0; i<count-4; i++) {
    if (levels.slice(i,i+5).filter(v=>v>threshold).length>=3)
      return Math.min(4, Math.max(0, (i-2)*hop/rate))
  }
  return 0
}

// Verify the last ten seconds of already-decoded PCM, across adjacent
// scheduled blocks when the final block is short. Use every sample on
// every channel (not the sparse RMS waveform) and keep half a second.
// A dynamic web EQ may amplify faint material, so only digital zeros
// are eligible. On an uncertain, incomplete or overloaded path keep EOF.
export function verifiedSilentOutro(windows, rate) {
  const hop = rate / 10
  if (![44100, 48000].includes(rate) || !windows.length ||
      windows.reduce((n, w) => n + w.length, 0) < rate * 10) return 0
  let wi = windows.length - 1, remaining = windows[wi].length
  let channels, offset
  function load() {
    const w = windows[wi]
    if (!w || w.buffer.sampleRate !== rate || ![1, 2].includes(w.buffer.numberOfChannels) ||
        !Number.isInteger(w.offset) || !Number.isInteger(w.length) ||
        w.offset < 0 || w.length <= 0 || w.offset + w.length > w.buffer.length) return false
    channels = Array.from({length: w.buffer.numberOfChannels}, (_, i) => w.buffer.getChannelData(i))
    offset = w.offset
    return true
  }
  if (!load()) return 0
  let quiet = 0, audible = 0, reference = 0, stillQuiet = true
  const deadline = performance.now() + 24
  for (let bin = 0; bin < 100; bin++) {
    if (performance.now() > deadline) return 0
    let peak = 0, left = hop
    while (left > 0) {
      if (!remaining) {
        --wi
        if (!load()) return 0
        remaining = windows[wi].length
      }
      const take = Math.min(left, remaining)
      for (const channel of channels) {
        for (let j = offset + remaining - take; j < offset + remaining; j++) {
          const sample = channel[j]
          // Fast path for the digital zeros this detector is designed for.
          // A non-finite value cannot be evidence of a safe cut.
          if (sample !== 0) {
            const amplitude = Math.abs(sample)
            if (!Number.isFinite(amplitude)) return 0
            if (amplitude > peak) peak = amplitude
          }
        }
      }
      remaining -= take
      left -= take
    }
    if (stillQuiet && peak === 0) quiet++
    else {
      stillQuiet = false
      // Once a late nonzero sample appears, there cannot be 1.8 s of
      // proven trailing silence. Avoid scanning ordinary audible endings.
      if (quiet < 18) return 0
    }
    if (peak >= .02) audible++
    reference = Math.max(reference, peak)
    // Once we proved the complete quiet suffix and enough earlier audio,
    // the rest of the prefix is irrelevant to the safe boundary.
    if (quiet >= 18 && audible >= 10 && reference >= .05) return (quiet - 5) / 10
  }
  return 0
}
