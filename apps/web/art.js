// A small, deterministic landscape for the welcome panel and library banner.
// Render once per layout change. CSS handles the moving light.
export function landscape(canvas) {
  const c = canvas.getContext('2d')
  let seed = 164
  const random = () => (seed = (seed * 16807) % 2147483647) / 2147483647
  function draw() {
    seed = 164
    const ratio = canvas.clientWidth / canvas.clientHeight
    if (!Number.isFinite(ratio) || ratio <= 0) return
    const w = (canvas.width = 1500)
    const h = (canvas.height = Math.min(2300, Math.round(w / ratio)))
    const x = w * (ratio > 1.65 ? 0.747 : 0.52)
    const y = h * (ratio > 1.65 ? 0.42 : 0.44)
    const r = Math.min(h * 0.32, w * 0.245)
    const horizon = h * 0.69
    function gradient(top, bottom, ...colors) {
      const g = c.createLinearGradient(0, top, 0, bottom)
      colors.forEach((v, i) => g.addColorStop(i / (colors.length - 1), v))
      return g
    }
    function circle(cx, cy, rad, fill) {
      c.beginPath()
      c.arc(cx, cy, rad, 0, Math.PI * 2)
      if (fill) {
        c.fillStyle = fill
        c.fill()
      } else c.stroke()
    }
    c.fillStyle = gradient(0, horizon, '#201936', '#523361', '#a25076', '#fb7865', '#ffc17e')
    c.fillRect(0, 0, w, h)
    for (let i = 0; i < 500; i++) {
      circle(random() * w, random() * y * 1.1, random() * 2, '#fff6dba0')
    }
    c.strokeStyle = '#ffdbaf72'
    c.lineWidth = 1.6
    for (const scale of [1.08, 1.115, 1.34, 1.8]) circle(x, y, r * scale)
    circle(x, y, r, gradient(y - r, y + r, '#fff7ca', '#ffce83', '#ff8162'))
    c.save()
    c.clip()
    for (let i = 0; i < 16; i++) {
      c.fillStyle = '#ef674e'
      c.fillRect(x - r, y + (r * i) / 16, 2 * r, (i * r) / 315)
    }
    c.restore()
    function ridge(base, height, color, trees) {
      let noise = 0
      c.fillStyle = color
      c.beginPath()
      c.moveTo(0, h)
      for (let i = 0; i < w + 4; i += 3) {
        const d = (i - x) / w
        noise = noise * 0.92 + (random() - 0.5) * height * 0.08
        const wave = Math.sin(i * 0.015 + base) * 0.12 + Math.cos(i * 0.049) * 0.04
        const level = base - height * (Math.min(1.3, Math.abs(d) * 2.8) + wave) + noise
        c.lineTo(i, level)
        if (trees && random() < 0.4) {
          const t = trees * random() ** 3 * (0.22 + Math.abs(d) * 2)
          for (let j = 1; j <= 4; j++) {
            c.lineTo(i - t * 0.04 * (5 - j), level - t * 0.2 * (j - 1))
            c.lineTo(i, level - t * 0.25 * j)
          }
          for (let j = 4; j > 0; j--) {
            c.lineTo(i + t * 0.04 * (5 - j), level - t * 0.2 * (j - 1))
            c.lineTo(i, level - t * 0.2 * (j - 1))
          }
        }
      }
      c.lineTo(w, h)
      c.fill()
    }
    ridge(h * 0.65, h * 0.33, '#b55269')
    ridge(h * 0.682, h * 0.26, '#753762')
    ridge(h * 0.717, h * 0.235, '#452951', h * 0.065)
    c.fillStyle = gradient(horizon, h, '#fa8966', '#9f466c', '#281e44')
    c.fillRect(0, horizon, w, h - horizon)
    for (let i = 0; i < 760; i++) {
      const depth = random()
      c.fillStyle = random() < 0.45 ? '#ffe8a785' : '#6222654a'
      c.fillRect(
        x + (random() - 0.5) * r * (1.9 + depth),
        horizon + depth * (h - horizon),
        random() * r * 0.35,
        random() * 4,
      )
    }
    ridge(h * 0.855, h * 0.29, '#291e40', h * 0.14)
    ridge(h * 1.04, h * 0.42, '#17152a', h * 0.25)
    const pixels = c.getImageData(0, 0, w, h)
    for (let i = 0; i < pixels.data.length; i += 4) {
      const grain = (random() - 0.5) * 22
      for (let j = 0; j < 3; j++) pixels.data[i + j] += grain
    }
    c.putImageData(pixels, 0, 0)
  }
  const obs = new ResizeObserver(draw)
  obs.observe(canvas)
  return () => obs.disconnect()
}
