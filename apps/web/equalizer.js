import { icon } from './icons.js'

const hz = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
const presets = {
  Flat: hz.map(() => 0),
  Bass: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
  Vocal: [-3, -2, -1, 0, 1, 3, 4, 2, 0, -1],
  Bright: [-1, -1, 0, 0, 0, 1, 2, 3, 4, 4],
  Warm: [2, 3, 3, 2, 1, 0, -1, -1, -2, -2],
}

export function createEqualizer(audio, initial, api, notify, {nativePlayback = false, onSaved = () => {}} = {}) {
  let context,
    volume,
    directGain,
    filters,
    settings = initial
  const AudioEngine = window.AudioContext || window.webkitAudioContext
  function apply(eq) {
    if (!context) return
    const values = eq.enabled ? eq.bands : presets.Flat
    // Allow headroom for boosts and smooth changes to prevent clicks.
    volume.gain.setTargetAtTime(10 ** (-Math.max(0, ...values) / 20), context.currentTime, 0.015)
    filters.forEach((f, i) => f.gain.setTargetAtTime(values[i], context.currentTime, 0.015))
  }
  function wake(eq = settings, scheduled = false, resume = true) {
    if (nativePlayback || !AudioEngine) return
    if (!context && (eq.enabled || scheduled)) {
      context = new AudioEngine()
      volume = context.createGain()
      directGain = context.createGain()
      filters = hz.map((freq) => {
        const f = context.createBiquadFilter()
        f.type = 'peaking'
        f.frequency.value = Math.min(freq, context.sampleRate * 0.48)
        f.Q.value = 1.4
        return f
      })
      const input = context.createMediaElementSource(audio)
      filters.reduce((previous, f) => previous.connect(f), input.connect(directGain).connect(volume)).connect(context.destination)
      apply(eq)
    }
    if (resume && context && context.state !== 'running')
      context.resume().catch(() => notify('Tap Play to resume audio'))
    return { context, input: volume }
  }
  function setDirectVolume(value) {
    // Prefer native media volume; iOS browsers can ignore this setter.
    try {
      audio.volume = value
    } catch { /* Use the Web Audio fallback if available. */ }
    if (Math.abs(audio.volume - value) < 0.00001) {
      if (directGain) directGain.gain.setTargetAtTime(1, context.currentTime, .008)
      return
    }
    // Never force an iOS Home Screen media element onto a Web Audio graph.
    // The operating system's hardware volume is authoritative there.
    if (nativePlayback || !AudioEngine) return
    const newGraph = !context
    wake(settings, true, false)
    // Keep scheduled decks on the shared EQ input, not this media-only gain.
    // Avoid applying the attenuation twice if native volume was quantized.
    try { audio.volume = 1 } catch { /* Native volume is unavailable. */ }
    if (newGraph) directGain.gain.value = value
    else directGain.gain.setTargetAtTime(value, context.currentTime, .008)
    if (!audio.paused) wake(settings)
  }
  function open() {
    if (!AudioEngine && !nativePlayback) return notify('This browser does not support the equalizer.')
    const dialog = document.querySelector('dialog')
    const draft = { enabled: settings.enabled, bands: settings.bands.slice() }
    dialog.classList.add('eq')
    dialog.innerHTML = `<form><div class="heading"><h2>Equalizer</h2>
      <button type="button" class="bypass"></button></div>
      <div class="presets">${Object.keys(presets)
        .map((n) => `<button type="button">${n}</button>`)
        .join('')}</div>
      <div class="bands">${hz
        .map(
          (freq, i) => `<label><output></output>
        <input aria-label="${freq} Hz" type="range" min="-12" max="12" value="${draft.bands[i]}">
        ${freq < 1000 ? freq : freq / 1000 + 'k'}</label>`,
        )
        .join('')}</div>
      <p>Gain in dB · Frequency in Hz${nativePlayback ? ' · Applied by your server on Save; no live preview.' : ''}</p><div class="error" role="alert"></div>
      <div class="actions"><button type="button" data-act="dismiss">Cancel</button>
      <button class="primary">Save EQ ${icon('check', 16)}</button></div></form>`
    const toggle = dialog.querySelector('.bypass')
    const sliders = [...dialog.querySelectorAll('input')]
    const buttons = [...dialog.querySelectorAll('.presets button')]
    function update() {
      toggle.textContent = draft.enabled ? 'On' : 'Off'
      toggle.setAttribute('aria-pressed', draft.enabled)
      buttons.forEach((b) =>
        b.setAttribute(
          'aria-pressed',
          presets[b.textContent].every((v, i) => v === draft.bands[i]),
        ),
      )
      sliders.forEach((s, i) => {
        const v = draft.bands[i]
        s.value = v
        s.style.setProperty('--progress', ((v + 12) / 24) * 100 + '%')
        s.previousElementSibling.value = (v > 0 ? '+' : '') + v
        s.setAttribute('aria-valuetext', v + ' dB')
      })
      if (!nativePlayback) {
        wake(draft, false, !audio.paused)
        apply(draft)
      }
    }
    toggle.onclick = () => {
      draft.enabled = !draft.enabled
      update()
    }
    buttons.forEach(
      (b) =>
        (b.onclick = () => {
          draft.bands = presets[b.textContent].slice()
          draft.enabled = true
          update()
        }),
    )
    sliders.forEach(
      (s, i) =>
        (s.oninput = () => {
          draft.bands[i] = Number(s.value)
          draft.enabled = true
          update()
        }),
    )
    dialog.onclose = () => {
      apply(settings)
      dialog.classList.remove('eq')
      dialog.onclose = null
    }
    dialog.querySelector('form').onsubmit = async (e) => {
      e.preventDefault()
      const saved = { enabled: draft.enabled, bands: draft.bands.slice() }
      try {
        await api('me', 'PUT', { eq: saved })
        settings = saved
        document.querySelector('#equalizer').setAttribute('aria-pressed', saved.enabled)
        dialog.close()
        onSaved()
        notify('Equalizer saved', true)
      } catch (error) {
        dialog.querySelector('.error').textContent = error.message
      }
    }
    update()
    dialog.showModal()
  }
  document.querySelector('#equalizer').setAttribute('aria-pressed', settings.enabled)
  return { wake, open, setDirectVolume, get enabled() { return settings.enabled } }
}
