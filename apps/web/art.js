// Three printed sleeves, drawn from the same record grooves and registration marks.
export function sleeve(index) {
  const repeat = (n, draw) => Array.from({ length: n }, (_, i) => draw(i)).join('')
  const disc = (x, y, r, paper, ink) => `<g transform="translate(${x} ${y})">
    <circle r="${r}" fill="${ink}"/>
    <g class="glow" fill="none" stroke="${paper}" stroke-width="1">
    ${repeat(29, (i) => `<circle r="${r * (0.39 + i * 0.02)}" opacity="${i % 7 === 0 ? 0.85 : 0.22}"/>`)}
    </g><circle r="${r * 0.32}" fill="${paper}"/><circle r="6" fill="${ink}"/></g>`
  const paper = '#f8f7f4',
    ink = '#141413',
    red = '#ed4925'
  const designs = [
    `<rect width="600" height="360" fill="${red}"/>${disc(438, 166, 224, paper, ink)}
    <path d="M0 0H323L126 360H0Z" fill="${paper}"/>
    ${repeat(13, (i) => `<path d="M${36 + i * 22} 0l-197 360" stroke="${ink}" stroke-width="${2 + i * 0.9}"/>`)}`,
    `<rect width="600" height="360" fill="${ink}"/>${disc(155, 215, 214, ink, red)}${disc(470, 90, 183, ink, paper)}`,
    `<rect width="600" height="360" fill="${paper}"/>${repeat(11, (i) => `<ellipse cx="${36 + i * 54}" cy="180" rx="56" ry="215" transform="rotate(22 ${36 + i * 54} 180)" fill="${i < 7 ? ink : red}" stroke="${paper}" stroke-width="3"/>`)}`,
  ]
  return `<svg class="sleeve" viewBox="0 0 600 360" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
    ${designs[index]}
    <g class="stamp"><rect x="22" y="22" width="79" height="31" fill="${ink}"/>
    <text x="32" y="43" font-size="16" font-family="monospace" fill="${paper}">YAM–00${index + 1}</text></g>
    </svg>`
}
