// Take one tiny, still sample per cover. No reading user code, remote images,
// raw media or audio data. The background stays out of the accessibility tree.
const systemDark = matchMedia('(prefers-color-scheme: dark)')
const solid = matchMedia(
  '(prefers-reduced-transparency: reduce), (prefers-contrast: more), (forced-colors: active)',
)
const canvas = document.createElement('canvas')
canvas.id = 'art-light'
canvas.width = canvas.height = 18
canvas.setAttribute('aria-hidden', 'true')
const sample = document.createElement('canvas')
sample.width = sample.height = 18
const brush = sample.getContext('2d')
const surface = canvas.getContext('2d')
function diffuse() {
  // Blur just 324 pixels, once per image, before scaling to the viewport.
  surface.clearRect(0, 0, 18, 18)
  surface.filter = 'blur(1.35px)'
  surface.drawImage(sample, -2, -2, 22, 22)
}
let theme, current, identity

export const isGlass = (value) => ['glass', 'glass-light', 'glass-dark'].includes(value)

function paperSleeve(key) {
  let seed = 0
  for (const char of key) seed = (31 * seed + char.codePointAt(0)) >>> 0
  // Use the same album identity as the generated sleeve.
  brush.fillStyle = ['#d3c5a5', '#c48561', '#ddd8cf', '#343a41'][seed % 4]
  brush.fillRect(0, 0, 18, 18)
  brush.fillStyle = '#ed5128'
  brush.beginPath()
  brush.arc(3 + (seed % 7), 7 + (seed % 4), 6, 0, Math.PI * 2)
  brush.fill()
  brush.fillStyle = '#181716'
  brush.beginPath()
  brush.arc(14, 17, 7, 0, Math.PI * 2)
  brush.fill()
  brush.fillStyle = '#fff4da'
  brush.fillRect(10, 0, 8, 6)
}

export function illuminate(track) {
  current = track
  if (!brush || !surface || !isGlass(theme) || solid.matches) {
    canvas.remove()
    identity = undefined
    return
  }
  const key = track?.art || (track ? track.album + track.album_artist : '')
  if (identity === key) return
  identity = key
  if (!canvas.isConnected) document.body.prepend(canvas)
  if (
    CSS.supports('backdrop-filter', 'url(#rim)') &&
    !document.querySelector('#rim-map').hasAttribute('href')
  )
    lensMap()
  paperSleeve(key)
  diffuse()
  if (!track?.art || !/^[a-f0-9]{64}\.(png|webp|gif|jpg)$/.test(track.art)) return
  const image = new Image()
  image.decoding = 'async'
  image.onload = () => {
    if (identity !== key) return
    // Downsample once, including animated covers. CSS limits the final
    // luminance range independently of the supplied artwork.
    brush.imageSmoothingQuality = 'high'
    brush.drawImage(image, 0, 0, 18, 18)
    diffuse()
  }
  image.src = '/api/art/' + track.art
}

export function appearance(value) {
  theme = value
  const body = document.body
  body.dataset.theme = value
  if (isGlass(value)) {
    const dark = value === 'glass-dark' || (value === 'glass' && systemDark.matches)
    body.dataset.glass = dark ? 'dark' : 'light'
  } else delete body.dataset.glass
  illuminate(current)
  const base = getComputedStyle(body).getPropertyValue('--bg').trim()
  document.querySelector('meta[name=theme-color]').content = base
}
systemDark.addEventListener?.('change', () => {
  if (theme === 'glass') appearance(theme)
})
solid.addEventListener?.('change', () => illuminate(current))

// A small, static normal map bends only the backdrop at the player rim.
// The red and green channels encode horizontal and vertical displacement.
function lensMap() {
  const edge = document.createElement('canvas')
  edge.width = 160
  edge.height = 40
  const ctx = edge.getContext('2d')
  if (!ctx) return
  const pixels = ctx.createImageData(edge.width, edge.height)
  for (let y = 0; y < edge.height; y++) {
    for (let x = 0; x < edge.width; x++) {
      const dx = x < 3 ? 3 - x : Math.min(0, 156 - x)
      const dy = y < 5 ? 5 - y : Math.min(0, 34 - y)
      const i = (y * edge.width + x) * 4
      pixels.data[i] = 128 + dx * 38
      pixels.data[i + 1] = 128 + dy * 24
      pixels.data[i + 3] = 255
    }
  }
  ctx.putImageData(pixels, 0, 0)
  document.querySelector('#rim-map').setAttribute('href', edge.toDataURL())
}
