# Server and client architecture

A single aiohttp application serves static assets, JSON, WebSockets and media on one origin. Run one process per SQLite volume. The browser needs no API token in local storage. A random 30-day HttpOnly SameSite cookie authenticates API calls, media requests and the WebSocket handshake. The database stores a digest of the token and salted scrypt password hashes. Session state is local to this server.

## Data flow

1. A background thread walks the configured roots and reads metadata from changed files. Automatic scans skip unchanged paths. Manual refreshes coalesce while a scan runs.
2. SQLite runs in WAL mode. The scanner and HTTP handlers have separate connections. Path-based upserts preserve track IDs, and deletion cascades to likes, listening history and playlist entries. The artwork cache uses content hashes. Unreferenced covers can remain until the cache is cleared and rescanned.
3. The web client loads a metadata snapshot, groups albums by album artist and title and filters locally. It renders rows in batches of 80. The whole catalogue still needs to fit in client memory. An authenticated WebSocket reports scan start and completion. A changed revision triggers a fresh snapshot.
4. The player streams originals directly or uses one of three on-demand encoders. It records playback starts and checkpoints the queue and position on pause, seek, track change and approximately every 15 seconds of playback. The last device to save wins. Missing IDs are filtered on restore.

See [schema.sql](../apps/server/schema.sql) for tables and constraints. The server shares tracks between listeners. Only profile names are shared for avatar display. Likes, history, playlists, playback and themes belong to the authenticated user. Profile creation and manual scans require administrator rights.

## HTTP contract

All paths below start with `/api`. Send JSON for POST and PUT, including `{}` when no parameters are needed. Keep cookies between requests. The status, setup and login routes are public. Use the same origin for browser requests. Errors use HTTP status codes and generally include an `error` field.

| Method and path | Request or result |
| --- | --- |
| GET /status | setup, authenticated, keyRequired |
| POST /setup | name, password, optional key. Creates and signs in the first administrator |
| POST /login | name, password. Sets session cookie |
| POST /logout | Revokes the session |
| POST /users | name, password. Creates a listener without changing the caller's session |
| GET /me | Profile, profile names, liked IDs, up to 200 recent plays, playlists with ordered IDs, playback and theme |
| PUT /me | Optional theme (ember, lagoon or paper) and playback object with queue of track IDs, zero-based index and position in seconds |
| GET /tracks | Newest indexed first. Returns metadata, duration in seconds, format and optional art key |
| GET /art/{key} | Embedded image by content key |
| GET or HEAD /stream/{id} | Original audio. Single byte ranges return 206 or 416 |
| GET /stream/{id}?format=mp3&start=12.5 | Converted stream starting at 12.5 seconds |
| GET or POST /scan | Read status or enqueue a full refresh |
| WS /events | JSON snapshots with scanning, revision, errors, changed and manual fields |
| PUT or DELETE /likes/{id} | Like or unlike a track |
| POST /history/{id} | Record a play |
| POST /playlists | name. Returns a playlist ID |
| PUT or DELETE /playlists/{id} | Rename with name or delete |
| PUT or DELETE /playlists/{id}/tracks/{track} | Append once or remove |

Example for an authenticated browser console on this origin

```js
const tracks = await fetch('/api/tracks').then(response => response.json())
const events = new WebSocket(location.origin.replace(/^http/, 'ws') + '/api/events')
events.onmessage = event => console.log(JSON.parse(event.data))
```
