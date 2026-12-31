// Parse only selected official Spotify streaming-history JSON in the browser.
// Never upload account archives, raw plays, dates, source IDs, network data or usernames.
const MAX_FILE = 24 * 1024 * 1024
const MAX_TOTAL = 60 * 1024 * 1024
const MAX_ROWS = 300000
const MAX_TRACKS = 1000
const clean = value => {
  if (typeof value !== 'string' || value.length > 180) return ''
  const normalized = value.normalize('NFKC').trim().replace(/\s+/gu, ' ')
  return normalized.length <= 180 ? normalized : ''
}
const key = value => clean(value).toLowerCase()

export async function spotifyTaste(files, now = Date.now()) {
  const selected = [...files]
  if (!selected.length || selected.length > 20 || selected.some(f => f.size > MAX_FILE) ||
      selected.reduce((sum, f) => sum + f.size, 0) > MAX_TOTAL)
    throw Error('Select up to 20 streaming history JSON files, each under 24 MB (60 MB total).')
  let format, scanned = 0
  const entries = new Map(), events = new Set()
  for (const file of selected) {
    let rows
    try { rows = JSON.parse(await file.text()) }
    catch (_) { throw Error('Choose a valid Spotify streaming history JSON file, not the full archive.') }
    if (!Array.isArray(rows) || rows.length && !rows.some(row => row && (
      'msPlayed' in Object(row) || 'ms_played' in Object(row))))
      throw Error('This is not a recognized Spotify streaming history file. Select only the music history JSON.')
    scanned += rows.length
    if (scanned > MAX_ROWS) throw Error('Select a smaller history export (up to 300,000 records).')
    for (const row of rows) {
      if (!row || typeof row !== 'object') continue
      const extended = Object.hasOwn(row, 'ms_played')
      const basic = Object.hasOwn(row, 'msPlayed')
      if (basic === extended) continue
      const kind = extended ? 'extended' : 'basic'
      if (format && format !== kind)
        throw Error('Import either standard or extended streaming history, not both, to avoid duplicate plays.')
      format = kind
      if (extended && (row.episode_name || row.episode_show_name || row.audiobook_title)) continue
      const artist = clean(extended ? row.master_metadata_album_artist_name : row.artistName)
      const title = clean(extended ? row.master_metadata_track_name : row.trackName)
      const album = extended ? clean(row.master_metadata_album_album_name) : ''
      const played = extended ? row.ms_played : row.msPlayed
      const rawDate = extended ? row.ts : row.endTime
      if (!artist || !title || typeof played !== 'number' || !Number.isFinite(played) ||
          played < 10000 || typeof rawDate !== 'string') continue
      const date = Date.parse(extended ? rawDate : rawDate.replace(' ', 'T') + 'Z')
      if (!Number.isFinite(date) || date > now + 86400000) continue
      const identity = JSON.stringify([key(artist), key(title), key(album)])
      // Exports may overlap. The dedupe signature never persists or leaves the browser.
      const event = JSON.stringify([identity, date, played])
      if (events.has(event)) continue
      events.add(event)
      const age = Math.max(0, now - date) / 86400000
      const minutes = Math.min(played / 60000, 10) * Math.max(.1, 0.5 ** (age / 180))
      const previous = entries.get(identity)
      if (previous) previous.minutes += minutes
      else entries.set(identity, { artist, title, album, minutes })
    }
  }
  if (!entries.size) throw Error('No usable music plays found in these Spotify history files.')
  // Retain a bounded set of the strongest music identities and preference weights.
  return [...entries.values()].sort((a, b) => b.minutes - a.minutes ||
    key(a.artist).localeCompare(key(b.artist)) || key(a.title).localeCompare(key(b.title)) ||
    key(a.album).localeCompare(key(b.album))).slice(0, MAX_TRACKS).map(({ artist, title, album, minutes }) => ({
    artist, title, album, weight: Math.min(4, Math.round((.5 + Math.log1p(minutes) / 1.3) * 1000) / 1000),
  }))
}

// Read only explicitly saved Spotify music tracks, never history, playlists,
// saved albums/artists or episodes. The URI is checked locally and discarded.
export async function spotifyLikes(file) {
  if (!file || file.size > MAX_FILE)
    throw Error('Select YourLibrary.json from Spotify Account data (up to 24 MB).')
  let data
  try { data = JSON.parse(await file.text()) }
  catch (_) { throw Error('Choose a valid YourLibrary.json file, not the full archive.') }
  if (!data || !Array.isArray(data.tracks) || data.tracks.length > 5000 ||
      data.tracks.some(row => !row || !['artist', 'track', 'album', 'uri'].every(k => Object.hasOwn(row, k))))
    throw Error('Select Spotify YourLibrary.json, with up to 5,000 saved tracks. History and playlist files are not supported here.')
  const unique = new Map()
  let skipped = 0
  for (const row of data.tracks) {
    const artist = clean(row.artist), title = clean(row.track), album = clean(row.album)
    if (!artist || !title || !album || typeof row.uri !== 'string' || !/^spotify:track:[A-Za-z0-9]{22}$/.test(row.uri)) {
      skipped++
      continue
    }
    const identity = JSON.stringify([key(artist), key(title), key(album)])
    if (!unique.has(identity)) unique.set(identity, { artist, title, album })
  }
  const entries = [...unique.values()]
  if (!entries.length) throw Error('No supported saved songs found in this file. Local-only Spotify entries and incomplete names are not imported.')
  if (new TextEncoder().encode(JSON.stringify({ entries })).length > 1800000)
    throw Error('This saved song export is too large to import safely.')
  return { entries, skipped }
}
