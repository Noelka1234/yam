import assert from 'node:assert/strict'
import test from 'node:test'
import { artistCollections } from '../apps/web/artist-page.js'

test('group by canonical release identity and count only true co-credits', () => {
  const songs = [
    {id: 1, album_id:'a',album:'Horizon',year:'2023',artist_names:['Signal'],album_artist:'Signal'},
    {id: 2, album_id:'a',album:'Horizon',year:'2023',artist_names:['Signal','Guest','Guest'],album_artist:'Signal'},
    {id: 3, album_id:'b',album:'Horizon',year:'2024',artist_names:['Signal','Guest'],album_artist:'Guest'},
    {id: 4, album_id:'c',album:'Horizon',year:'2025',artist_names:['Signal'],album_artist:'Signal'},
  ]
  const options = {artistNames:t=>t.artist_names, albumKey:t=>t.album_id, albumArtist:t=>t.album_artist}
  const result = artistCollections('Signal', songs, [songs[0],songs[2],songs[3]], options)
  assert.equal(result.count,3)
  assert.deepEqual(result.releases.map(t=>t.id),[4,1])
  assert.deepEqual(result.appearances.map(t=>t.id),[3])
  assert.deepEqual(result.collaborators,[['Guest',2]])
  assert.equal(artistCollections('Signal', [], [], options).count, 0)
})
