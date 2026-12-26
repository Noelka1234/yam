# Yam

Stream a music collection you control from a single self-hosted container. The Python server, SQLite catalogue, FFmpeg and installable web player run together. Playback, artwork, search, authentication and playlists work on your LAN without a cloud account or an external metadata service.

## Quick start

Install Docker with Compose. In the repository root, create a file named `.env` and set your music folder and a private setup key.

```dotenv
MUSIC_PATH=/absolute/path/to/your/music
SETUP_KEY=replace-this-with-a-long-random-value
```

```sh
docker compose up --build -d
docker compose logs -f music
```

Open [localhost on port 8080](http://localhost:8080) or enter the host's address, for example `http://192.168.1.20:8080`. Create the first profile with the setup key. This account can rescan and create other listeners under **Profiles & settings**. Without a setup key, the first person who reaches an unconfigured server can claim it. Finish setup on a trusted network.

The music mount is read-only. Give container UID 10001 read and directory traversal permission. Add files on the host. A scan runs at startup and every minute. Use **+ → Scan library** to reread all tags. Open **Songs** to start a queue or **Shuffle all** to shuffle everything. The song menu adds items to playlists and the queue.

## Daily mixes and EQ

Choose a numbered mix on Home, then select **Play mix** or **Track list**. New listeners start with selections from their own library. **On rotation** favors repeat listens and likes. **Deep cuts** brings back less familiar tracks from artists and genres you play. The third mix builds a radio queue around a favorite artist. The selections rotate at midnight UTC and adapt when you return to Home. Nothing leaves your server.

Open **Equalizer** in the player or under **Profiles & settings**. Try a preset or adjust ten bands between 32 Hz and 16 kHz. Changes preview live. Toggle Off to compare and select **Save EQ** to keep the curve on your profile. The filters run in your browser and apply to both original and converted streams.

### Upgrading an existing installation

Run these commands in the original checkout. Keeping the same Compose project and directory preserves the named data volume, relative music path and local port settings.

```sh
git pull --ff-only
docker compose up --build -d
```

The first start migrates the database automatically. Existing themes are preserved. Select **Paper** for the warm light palette. New profiles start with Paper.

### Configuration

| Compose variable | Default | Purpose |
| --- | --- | --- |
| MUSIC_PATH | ./music | Host folder mapped to /music |
| MUSIC_PORT | 8080 | Published HTTP port |
| BIND_ADDRESS | 0.0.0.0 | Bind to 127.0.0.1 for host-only access |
| SCAN_INTERVAL | 60 | Seconds between directory walks, minimum 2 |
| SETUP_KEY | empty | Optional one-time administrator setup secret |
| SECURE_COOKIE | 0 | Set to 1 when serving over HTTPS |

To index multiple roots, add another read-only bind mount to the service, such as `/mnt/records:/records:ro`, and set `MUSIC_DIRS: /music:/records` in its environment. Keep roots separate from each other and from `DATA_DIR` (default container path `/data`). Make sure mounts are present before startup. A missing directory preserves its index, but a readable empty folder counts as a deletion. Removing a configured root also removes its tracks from the catalogue.

The named volume `library` holds private SQLite data and extracted covers. Stop the service and back up the entire volume before migrating. Preserve the same container paths to keep track IDs. `docker compose down` retains the volume. Deleting the volume removes accounts and listening data. Back up your original audio separately.

### Phones and tablets

Open your server URL directly in Safari or Chrome. Use **Add to Home Screen** or **Install app** where available. To switch servers, select the address on the sign-in screen or **Change server** under settings. The browser navigates to the new origin before you enter credentials.

For installations and service workers, serve over HTTPS or use localhost. Plain HTTP on a LAN exposes credentials and music in transit. For remote use, terminate TLS in front of the server, forward the original Host and WebSocket upgrade headers, and enable secure cookies. The web app expects the root path. The offline cache only stores UI files. Music requires a connection. Media Session controls and background playback depend on the device and browser.

The current mobile client is the responsive PWA. A native wrapper can start with an origin picker, open the selected server in a same-origin WebView and later replace the audio element with platform playback and download services. No native packages are required or included.

### Audio and metadata

MP3, FLAC, M4A, Ogg Vorbis, Opus and WAV are indexed using Mutagen. Embedded tags and artwork take priority. For untagged files, use `Artist/Album/01 - Title.wav` or `Artist - Title.mp3`. Generated covers take the place of missing art. The scanner compares size, timestamp and inode before rereading tags. Edits at the same path preserve IDs. Moving a file counts as deletion and addition. Failed scans are logged and retried. The optional CLI scanner and duplicate report remain available in `packages/library_scanner`.

Original files support HTTP byte ranges and seeking. Select **Stream as MP3** for 192 kbps conversion on this device. The client also attempts conversion after unsupported format or decoding errors. Converted streams seek by restarting FFmpeg at a time offset. Seamless transitions between different files depend on the browser and codecs.

## Development

Use Python 3.12 and FFmpeg with libmp3lame on PATH. The frontend is served directly from `apps/web` and requires no JavaScript build step.

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
python -m pytest -q
python -m playwright install chromium --only-shell
python -m tests.browser
MUSIC_DIRS=/path/to/music DATA_DIR=./data PORT=8080 python -m apps.server.main
```

The test server uses temporary silent WAV fixtures and isolated accounts. The FFmpeg test skips when the executable is missing. Set `SCREENSHOTS` to an existing directory to capture the browser run. See the [API and architecture notes](docs/architecture.md) and [interaction checklist](docs/interactions.md).

The repository uses the [MIT license](LICENSE). Third-party software, including Mutagen and FFmpeg, retains its own licenses.
