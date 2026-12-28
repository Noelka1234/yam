// A tab-scoped heartbeat reports status only. No queue or audio controls here.
export function createPresence({ api, state, show, interval = 15000,
  device = Array.from(crypto.getRandomValues(new Uint8Array(16)), x => x.toString(16).padStart(2, '0')).join('') }) {
  let previous, active = true, pending = false, again = false, timer,
    disabled = false, epoch = 0
  const heartbeat = async (idle = false) => {
    if (!active && !idle || disabled) return
    if (pending && !idle) { again = true; return }
    const token = ++epoch
    pending = true
    const snapshot = idle ? { state: 'idle' } : state()
    previous = snapshot.state + ':' + (snapshot.track ?? '')
    try {
      const result = await api('presence', 'PUT', { device, label: 'Browser', ...snapshot })
      if (active && token === epoch) show(Array.isArray(result.devices) ? result.devices : [])
    } catch (error) {
      // Older servers and offline listening retain the original local player.
      if (active && token === epoch) show([])
      if (error?.status === 404 && snapshot.state === 'idle') disabled = true
    } finally {
      if (token === epoch) {
        pending = false
        if (again && active) { again = false; void heartbeat() }
      }
    }
  }
  const changed = () => {
    const next = state()
    if (previous !== next.state + ':' + (next.track ?? '')) {
      clearTimeout(timer)
      timer = setTimeout(() => { void heartbeat() }, 200)
    }
  }
  const repeating = setInterval(() => { void heartbeat() }, interval)
  void heartbeat()
  return {
    changed,
    refresh: () => { void heartbeat() },
    stop: () => {
      active = false
      clearTimeout(timer)
      clearInterval(repeating)
      show([])
      return heartbeat(true)
    },
  }
}
