# Server and client architecture

A single aiohttp application serves static assets, JSON, WebSockets and media on one origin. Run one process per SQLite volume. The browser needs no API token in local storage. A random 30-day HttpOnly SameSite cookie authenticates API calls, media requests and the WebSocket handshake. The database stores a digest of the token and salted scrypt password hashes. Session state is local to this server.

## Data flow

1. A background thread walks the configured roots and reads metadata from changed files. Automatic scans skip unchanged paths. Manual refreshes coalesce while a scan runs.
2. SQLite runs in WAL mode. The scanner and HTTP handlers have separate connections. Path-based upserts preserve track IDs. Missing paths from a completed walk and removed roots enter `unavailable`. The `available_tracks` view hides them until a rescan sees the same path again, retaining their IDs, likes, history and playlist positions. The artwork cache uses content hashes. Unreferenced covers can remain until the cache is cleared and rescanned.
3. The web client loads a metadata snapshot, groups albums by album artist and title and filters locally. It renders rows in batches of 80. The whole catalogue still needs to fit in client memory. An authenticated WebSocket reports scan start and completion. A changed revision triggers a fresh snapshot.
4. The player streams originals directly or uses one of three on-demand encoders. It records playback starts and checkpoints the queue and position on pause, seek, track change and approximately every 15 seconds of playback. A full queue write creates a new revision. A position update with an older revision gets HTTP 409. Two devices on the same revision still share a last-write-wins cursor. Missing IDs are filtered on restore.

See [schema.sql](../apps/server/schema.sql) for tables and constraints. The server shares tracks between listeners. Only profile names are shared for avatar display. Likes, history, playlists, playback and themes belong to the authenticated user. Profile creation and manual scans require administrator rights.

## Offline audio analysis

After the metadata pass, one background worker fills missing rows in `audio_features`. Every result belongs to a track ID and an analyzer version. A SQLite trigger invalidates the row on a file stamp change (mtime in nanoseconds, size or inode). Track deletion cascades to its features. Startup removes incompatible versions and picks up unfinished work, including older libraries that only have tags. A manual scan retries failed decodes. A failed analysis leaves the original file available for playback.

[The analyzer](../apps/server/audio.py) reads the first audio stream as mono 12 kHz PCM in 16-second blocks. It accumulates statistics over the whole recording without saving PCM. It checks the file stamp on both sides of decoding and commits only if the database still refers to that file version. No database lock is held during audio processing.

| Field in GET /api/tracks | Meaning |
| --- | --- |
| `analysis_failed` | null while pending, 0 on success, 1 if decoding or analysis failed |
| `bpm`, `pulse` | Estimated tempo from autocorrelation of spectral changes and beat strength. Uncertain tempo is null |
| `musical_key` | Major or minor estimate from pitch-class peaks, null when ambiguous |
| `loudness_db` | Whole-track RMS in dBFS with a −100 dB floor. This is a level estimate, distinct from integrated LUFS |
| `energy` | Relative intensity from level, brightness, pulse and tempo, on a 0–1 scale |
| `centroid_hz`, `flatness`, `bass` | Spectral brightness, noise-like character and low-frequency power fraction |
| `dynamics_db` | Difference between the 90th and 10th percentiles of active frame levels |

## Listening and recommendations

The web player posts a start when audio begins, then reports a finish at the natural end or a skip when Next is pressed before 30 seconds and before 40% of the track. Each play accepts at most one outcome from its owner. Older history entries still count as starts.

[The ranking model](../apps/server/mixes.py) builds a private profile on demand from the listener’s current likes and latest 5,000 plays. Each play contributes once. A finish adds 3 points, a start without an outcome adds 0.6 and an early skip subtracts 3. The influence of each event halves every 21 days. Each current like adds 5 points. Repeat plays accumulate before saturation. Tracks with a net signal of −1 or less stay out of automatic queues.

Tune the four contributions in `WEIGHTS`. Each has a 0–1 scale.

| Weight | Contribution |
| --- | --- |
| 40% | Sound similarity to up to 12 favored tracks, a daily cluster, a mood target or a radio seed. Distances include timbre, dynamics, energy, rhythm and key when available |
| 30% | Direct listening and like signals for the track |
| 20% | Artist and genre affinity derived from the same listener’s signals |
| 10% | Time since last listen, daily variation seeded by user ID and UTC date, and a bonus for changing artist or album between songs |

Daily mixes start with the highest-ranked track and choose up to two further seeds that balance affinity and distance from existing seeds. Each eligible recording joins its closest group. Each list has up to 25 distinct IDs. Small or homogeneous collections may have just one daily mix. Other lists can overlap.

On Rotation prioritizes favorites and fills spare places with related tracks. Discover excludes current likes and plays from the last 14 days in the history window. Mood lists filter by sound before ranking. Chill favors softer, slower tracks, Workout favors energetic beats and Focus favors steady levels and moderate tempos. These are estimates, and Focus can include vocals. Song Radio ranks the selected track’s closest neighbors and falls back to matching tags if the seed or all candidates lack usable audio. Silence and tracks below −65 dBFS are excluded from sound-based selection.

DJ uses a separate six-song batch ranking that blends measured similarity, listener history, artist/genre affinity, novelty and a small daily variation. The familiar/discover styles redistribute the existing weights toward history/novelty respectively; balanced retains the original weights. Mood, flow and diversity still affect all modes. Per-track reasons reflect positive scoring evidence, or openly state the absence of a strong signal or usable sound measurements. Batches and explanations are computed on the server for the authenticated profile, with no external service.


The equalizer stores settings per user. The browser applies a gain stage for headroom and ten peaking filters to the audio element. The original files stay untouched.

## HTTP contract

All paths below start with `/api`. Send JSON for POST, PUT and PATCH, including `{}` when no parameters are needed. Keep cookies between requests. Send the `profileKey` from the signed-in profile as `X-Yam-Profile` to reject requests from stale tabs after switching profiles. This marker grants no access by itself. The status, setup and login routes are public. Use the same origin for browser requests. Errors use HTTP status codes and generally include an `error` field.

| Method and path | Request or result |
| --- | --- |
| GET /status | application (Yam), apiVersion (2), setup, authenticated, keyRequired, localSetupRequired |
| POST /setup | name, password, optional key. Creates and signs in the first administrator |
| POST /login | name, password. Sets session cookie |
| POST /logout | Revokes the session |
| POST /users | name, password. Creates a listener without changing the caller's session |
| PUT /me/password | current and password. Revokes all other sessions |
| POST /me/signout-others | Revoke other sessions |
| GET /me | Profile, profileKey, sessions, playbackRevision, profile names, liked IDs, up to 200 recent plays, playlists with ordered IDs, playback and theme |
| PUT /me | Optional eq object (enabled boolean and ten integer bands from −12 to +12 dB), theme (ember, lagoon, paper, glass, glass-light or glass-dark) and playback object with queue of track IDs, zero-based index and position in seconds |
| PATCH /playback | revision from the last full playback PUT, index and position. Updates the cursor without resending the queue |
| GET /tracks | Newest indexed first. Optional limit (1–5000) and before (exclusive ID). Returns metadata, duration in seconds, format, optional art key and audio fields above |
| GET /art/{key} | Embedded image by content key |
| GET or HEAD /stream/{id} | Original audio. Single byte ranges return 206 or 416 |
| GET /stream/{id}?format=mp3&start=12.5 | Converted stream starting at 12.5 seconds. Add eq=1 to apply the stored curve on the server for clients without local EQ |
| GET /stream/{id}?part=0&rate=48000&format=wav | Bounded audio for scheduled playback. Supports wav or mp3, 44100 or 48000 Hz, and a zero-based 16-second part number |
| GET or POST /scan | Read status or enqueue a full refresh |
| WS /events | Scan snapshots with scanning, revision, errors, unavailable, changed, manual and analysis (total, done, failed, revision). Done includes failures. A new analysis revision signals fresh results |
| PUT or DELETE /likes/{id} | Like or unlike a track |
| POST /history/{id} | Record a start for this track and return its play ID |
| PUT /history/{play} | Supply track ID in track and either finish or skip in outcome |
| GET /mixes | UTC day and three arrays of titled, ordered track ID lists. `daily` holds sound clusters, `mixes` holds personal selections and artist radio, and `moods` holds sound-based lists |
| POST /dj | Accepts `mood` (auto/chill/focus/workout), optional `discovery` (familiar/balanced/discover, default balanced), optional `seed` and up to 1,000 previously queued IDs in `exclude`. Returns up to six ordered tracks, `mood`, `discovery`, `mode` and `reasons` keyed by track ID (arrays of readable evidence strings). Empty eligible sets return empty tracks and reasons. |
| GET /radio/{id} | Selected track ID in `seed`, matching `mode` (audio or metadata), and ordered `tracks` excluding the seed. Returns 404 for an unknown ID |
| POST /playlists | name. Returns a playlist ID |
| PUT or DELETE /playlists/{id} | Rename with name or delete |
| PUT or DELETE /playlists/{id}/tracks/{track} | Append once or remove |

Example for an authenticated browser console on this origin

```js
const tracks = await fetch('/api/tracks').then(response => response.json())
const events = new WebSocket(location.origin.replace(/^http/, 'ws') + '/api/events')
events.onmessage = event => console.log(JSON.parse(event.data))
```

## Scheduled audio

The default remains direct streaming. In a timed mode, the player tries a bounded byte range for an eligible compressed original before using FFmpeg. The limits are 5 MiB and 90 seconds on coarse-pointer or low-memory devices, and 12 MiB and 210 seconds otherwise. The client checks the returned range and decoded duration. A partial response, unsupported codec or incompatible channel count uses the window path. Forced conversion always uses MP3 windows. Decoded media stays in memory and is never placed in the service worker cache.

Both paths retry dropped requests and server failures with bounded backoff. Removing a queued song cancels its pending request and scheduled source. Without a Web Audio clock, two preloaded HTML audio elements use media events and per-element volume for best-effort transitions. In this fallback, an enabled profile EQ requests server processing with `eq=1`.

The optional `part` query requests independently decodable, stereo FFmpeg windows. They share the three encoder slots with MP3 streams. Each job writes a temporary file outside the music mount, finalizes its WAV or MP3 timing headers, reads the bounded result and removes the file. The first request skips input seeking to preserve AAC priming. Later windows include a second of preroll and up to 250 ms beyond their nominal end.

Header counts are sample frames at the requested rate. `X-Yam-Frames` gives the audible count before cutting out the margins. `X-Yam-Lead` is the preroll. Play at most `X-Yam-Window` frames after it. A remaining count at or below that limit identifies the last window. MP3 decoders that expose encoder padding can use `X-Yam-Coded-Frames` and `X-Yam-Skip` to align the decoded signal. Direct range streaming and continuous MP3 conversion omit the part parameter.
