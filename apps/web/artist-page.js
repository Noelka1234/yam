// Presentation derived from the exact same album/artist identities used by the local library.
export function artistCollections(name, songs, albums, { artistNames, albumKey, albumArtist }) {
  const keys = new Map(), collaborators = new Map()
  for (const song of songs) {
    const key = albumKey(song)
    if (!keys.has(key) || !keys.get(key).art && song.art) keys.set(key, song)
    for (const artist of new Set(artistNames(song))) {
      if (artist !== name) collaborators.set(artist, (collaborators.get(artist) || 0) + 1)
    }
  }
  // Prefer the full album's cover/title metadata, not necessarily the artist's
  // credited track. Album identities deliberately distinguish different editions.
  const releases = albums.filter(album => keys.has(albumKey(album)))
  const selected = new Set(releases.map(albumKey))
  releases.push(...[...keys].filter(([key]) => !selected.has(key)).map(([, song]) => song))
  const byYear = (item) => Number.parseInt(item.year, 10) || 0
  releases.sort((a, b) => byYear(b) - byYear(a) ||
    String(a.album_title || a.album).localeCompare(String(b.album_title || b.album)))
  const normal = (value) => String(value || '').normalize('NFKC').trim().replace(/\s+/g, ' ').toLowerCase()
  return {
    releases: releases.filter(album => normal(albumArtist(album)) === normal(name)),
    appearances: releases.filter(album => normal(albumArtist(album)) !== normal(name)),
    count: releases.length,
    collaborators: [...collaborators].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])),
  }
}
