const paths = {
  radio:
    'M12 9a3 3 0 1 0 0 6 3 3 0 1 0 0-6M7 7a7 7 0 0 0 0 10M17 7a7 7 0 0 1 0 10M4 4a11 11 0 0 0 0 16M20 4a11 11 0 0 1 0 16',
  eq: 'M5 3v9m0 4v5M3 12h4v4H3zM12 3v3m0 4v11M10 6h4v4h-4zM19 3v11m0 4v3M17 14h4v4h-4z',
  home: 'M3 10 12 3l9 7v10H15v-7H9v7H3z',
  music: 'M9 17V5l12-2v12M9 17a3.5 3 0 1 1-7 0 3.5 3 0 1 1 7 0M21 15a3.5 3 0 1 1-7 0 3.5 3 0 1 1 7 0',
  albums: 'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z',
  heart: 'M12 21 3.8 13C-2 6 6 0 12 6.5 18 0 26 6 20.2 13Z',
  time: 'M3 12a9 9 0 1 1 9 9 9 9 0 0 1-9-9M12 6v6l4 2',
  plus: 'M5 12h14M12 5v14',
  close: 'M5 5l14 14M19 5 5 19',
  arrow: 'M3 12h17m-6-6 6 6-6 6',
  back: 'M20 12H3m6-6-6 6 6 6',
  queue: 'M3 6h18M3 12h11M3 18h8m5-4 5 3-5 3z',
  list: 'M3 5h17M3 11h10M3 17h6m11 0V10l2-1M20 17a3 3 0 1 1-6 0 3 3 0 1 1 6 0',
  search: 'M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0M15 15l6 6',
  play: 'M6 4v16l14-8z',
  pause: 'M6 4h4v16H6zM14 4h4v16h-4z',
  next: 'M5 5v14l11-7zM18 5v14',
  prev: 'M19 5v14L8 12zM6 5v14',
  shuffle: 'M3 6h2c6 0 7 12 13 12h3m-3-3 3 3-3 3M3 18h2q2 0 4-3M15 8q1-2 3-2h3m-3-3 3 3-3 3',
  repeat: 'M3 11V9q0-3 3-3h14m-3-3 3 3-3 3M21 13v2q0 3-3 3H4m3-3-3 3 3 3',
  volume: 'M3 9h4l5-4v14l-5-4H3zM16 9q3 3 0 6M19 6q6 6 0 12',
  mute: 'M3 9h4l5-4v14l-5-4H3zM16 9l6 6M22 9l-6 6',
  more: 'M5 12h.2M12 12h.2M19 12h.2',
  scan: 'M4 10a8 8 0 0 1 14-3l2 3m0-6v6h-6m6 4a8 8 0 0 1-14 3l-2-3m0 6v-6h6',
  server: 'M3 4h18v6H3zM3 14h18v6H3zM7 7h1M7 17h1',
  user: 'M16 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0M4 21q0-7 8-7t8 7',
  lock: 'M5 10h14v11H5zM8 10V7a4 4 0 1 1 8 0v3',
  check: 'M4 12l5 5L20 6',
  down: 'M6 9l6 6 6-6',
  disc: 'M2 12a10 10 0 1 0 20 0 10 10 0 1 0-20 0M9 12a3 3 0 1 0 6 0 3 3 0 1 0-6 0M5 12q0-6 6-7',
  bars: 'M4 6h16M4 12h16M4 18h16',
  edit: 'M4 16 17 3l4 4L8 20H4zM14 6l4 4',
}
export function icon(name, size = 20) {
  const filled = ['play', 'pause', 'next', 'prev'].includes(name)
  return `<svg aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 24 24" fill="${filled ? 'currentColor' : 'none'}" stroke="currentColor" stroke-width="${name === 'more' ? 3.5 : 1.8}" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[name]}"/></svg>`
}
