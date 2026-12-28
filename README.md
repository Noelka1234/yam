# Yam

Stream a music collection you control from a single self-hosted container. The Python server, SQLite catalogue, FFmpeg and installable web player run together. Playback, artwork, search, authentication and playlists work on your LAN without a cloud account or an external metadata service.

**Public beta:** see [beta notes and limitations](docs/public-beta.md) and [report bugs or share feedback](https://github.com/Noelka1234/yam/issues/new/choose).

## Web player preview

Actual browser screenshots from the public beta, captured with an isolated fictional library and demonstration listening history. [Quick start](#quick-start) to run Yam with your own music.

[![Yam Home with personalized daily mixes and Yam DJ](docs/screenshots/home.webp)](docs/screenshots/home.webp)

| Adaptive DJ and mixes | Now Playing and recommendation explanations |
| --- | --- |
| [![Yam DJ mood choices and daily mixes](docs/screenshots/mixes.webp)](docs/screenshots/mixes.webp) | [![Now Playing with album art and Why this song explanation](docs/screenshots/now-playing.webp)](docs/screenshots/now-playing.webp) |
| **Album library** | **Private listening recap** |
| [![Yam album library with demo covers](docs/screenshots/albums.webp)](docs/screenshots/albums.webp) | [![Yam Replay showing weekly recorded listening activity](docs/screenshots/replay.webp)](docs/screenshots/replay.webp) |

[See the full-screen player for TVs and monitors](docs/screenshots/fullscreen.webp).

## Quick start

On a Linux host, install Docker Engine and the Docker Compose v2 plugin first. Then get the Yam source and run the local setup helper:

```sh
git clone --depth 1 https://github.com/Noelka1234/yam.git
cd yam
./yam.sh setup
```

**No Git on the server?** Download **Source code (tar.gz)** for a specific tag or reviewed commit from the [official Yam GitHub repository](https://github.com/Noelka1234/yam) on any computer. Copy it to the Docker host. Extract into a fresh, stable directory on a Linux filesystem, then invoke the helper with Bash:

```sh
mkdir yam
# Replace yam-source.tar.gz with the official archive you downloaded.
tar -xzf yam-source.tar.gz --strip-components=1 -C yam
cd yam
bash yam.sh setup
```

The archive contains everything needed to build Yam; neither Git nor a registry login is required on the Docker host. Keep this same `yam` directory and `.env` for later upgrades. Do not pipe downloaded scripts into a shell.

The helper asks for your existing music folder, creates a private `.env` with a random one-time administrator setup key, builds the container locally, and starts it. You do not need a registry account, a prebuilt Yam image, or another container. The initial local build still needs internet access to obtain its base image, FFmpeg and Python dependencies. Later source-only builds reuse the dependency layers from Docker’s local cache; no feature or codec has been removed.

For unattended use or a preview:

```sh
./yam.sh setup --music '/absolute/path/to/your/music' --port 8081 --dry-run
./yam.sh setup --music '/absolute/path/to/your/music' --port 8081
```

Open the printed address (default `http://127.0.0.1:8080/`) **on the Docker host**. For headless servers, use an SSH local port forward, or explicitly select your private LAN address at initial setup with `--bind 192.168.1.20`. Do not forward the Yam port directly to the internet; use a trusted HTTPS reverse proxy for remote access. The bootstrap binds to localhost by default to avoid exposing your unconfigured server.

Run `grep '^SETUP_KEY=' .env` on the host's terminal to find the key; paste only its value into the first-run browser form. Keep this key and your `.env` private. Create your administrator username and password. Yam automatically scans your mounted library.

**Rerun:** `./yam.sh setup` reuses its unchanged private `.env` and project data. It refuses to overwrite a manually configured project, existing container volume, or custom Compose configuration. If Docker cannot start, confirm the daemon is running and your account has access to its socket; the helper will not change Docker or system permissions. For a failed build or startup, check available Docker disk space and `docker compose logs -f music`. If the port is occupied, choose a free port at initial setup; an existing `.env` can be edited deliberately with Yam stopped. Existing manual installations can continue using their usual Compose commands.

**OpenMediaVault:** keep the Yam checkout/configuration and Docker data on a Linux filesystem (e.g. ext4), rather than a mixed NTFS/mergerfs storage pool. The bootstrap requires `.env` mode `600`; it won't write a setup key to an insecure filesystem. Music can remain on the media pool as a read-only mount. Give container UID 10001 read/traverse permission; the helper will not change file ownership or permissions.

<details>
<summary>Manual Compose setup (advanced)</summary>

Create a private `.env` (mode 600) in the repository root with your existing music directory and a strong random setup key. Set the bind address explicitly:

```dotenv
MUSIC_PATH='/absolute/path/to/your/music'
SETUP_KEY=replace-this-with-a-long-random-value
BIND_ADDRESS=127.0.0.1
```

```sh
docker compose up --build -d
docker compose logs -f music
```

Without a setup key, the first person who reaches an unconfigured server can claim it. Finish setup on a trusted network. Preserve your existing `.env` on upgrades.

</details>

The music mount is read-only. Give container UID 10001 read and directory traversal permission. Add files on the host. A scan runs at startup and every minute. Use **+ → Scan library** to reread all tags. Open **Songs** to start a queue or **Shuffle all** to shuffle everything. The song menu adds items to playlists and the queue. Songs, search results and liked songs can be sorted and filtered by genre. Press `/` to focus search, Space to play/pause from the page, or Shift with the left/right arrows to change tracks.

## Daily mixes and EQ

On Home, pick a numbered **Daily mix** to play songs with a similar sound. Open **Mixes** for all the selections. Yam aims to keep each mix useful (up to 25 tracks, with a 10-track balancing target where the analyzed library supports it). Small clusters can borrow closely related tracks from larger clusters without duplicating them across mixes. A genuinely small or distinctive group may stay shorter rather than be padded with unrelated songs. They refresh at midnight UTC, when you revisit Home or Mixes, and shortly after a saved like or listening event while either overview is open. An open track list and the play queue keep their order.

- **On Rotation** starts with recent favorites and likes. A fresh profile gets **Library picks** until it has listening history or likes.
- **Discover** finds unsaved songs you haven't played in the last two weeks.
- **Chill**, **Workout** and **Focus** use the sound of the music and work from the first analyzed tracks, even on a new profile.
- For **Song Radio**, open a song’s **…** menu. Yam finds similar tracks and leaves the original out of the list. If audio measurements are pending or unavailable, the player identifies matches based on tags.

Yam uses FFmpeg and NumPy on your server to measure each track in the background. Nothing is uploaded. You can play songs as soon as they appear. Check **Profiles & settings → Library** for progress. The **…** menu shows estimated tempo, key, energy and loudness when available. Some recordings lack a clear beat or key, and tempo can read at half or double speed.

Open **Equalizer** in the player or under **Profiles & settings**. Try a preset or adjust ten bands between 32 Hz and 16 kHz. Changes preview live. Toggle Off to compare and select **Save EQ** to keep the curve on your profile. The filters run in your browser and apply to both original and converted streams.

### Yam DJ

Choose **Yam DJ** on Home or Mixes and select **For me**, **Chill**, **Focus**, or
**Workout**. Before launching a session, select **More familiar** for a stronger
preference toward songs you already enjoy, **Balanced** for the original
blend, or **Discover more** to prioritize songs outside your recent rotation.
The DJ card shows your initial tracks, with artwork and selection evidence.
Change the mood or listening style, or select **Refresh picks**, to preview
a new plan without changing your queue or listening history. **Play DJ** starts
the exact preview. Once playing, the card updates to show the current and
upcoming tracks directly; future batches adapt to how you listen.
These choices do not change ordinary mixes or your saved music library.
Open Now Playing and select **Why this song?** to see the actual local
recommendation evidence, such as a saved like, sound similarity, or a match to
the selected mood. Reasons belong to the DJ session and are not invented by a
cloud model. DJ starts a short queue using your saved likes, recent finishes,
skips and repeated listens, considers the measured sound and keeps the selected
mood in mind. It adds fresh songs as the session progresses, re-reading the
profile’s local listening history for every batch. Songs already in the session
are excluded and early skips reduce the weight of disliked songs and sounds.
When your library is still being analyzed, the remaining tags and listening
history provide a useful starting point.

This is local analysis, not a cloud DJ. It does not generate audio or download
music. DJ needs access to your Yam server (LAN is enough); offline downloads are
unchanged. You can play ordinary mixes or edit, clear, shuffle or repeat the
queue to leave DJ mode; the already selected songs remain unless replaced or
cleared. Closing the app saves the queue as usual but ends the adaptive session.

### Yam Replay

Open **Yam Replay** in web navigation or the native Home screen for a private
weekly or monthly listening report. Last 7 or 30 days includes today and the
preceding UTC calendar dates, compared with the equally sized preceding date
window. Today is partial. Replay shows actual recorded play events, distinct
tracks and credited artists, activity by day, top tracks and artists, and
current versus previous tagged genres. Collaborators receive individual artist
credits; missing tags are shown as Untagged. Known completed plays and early
skips are separate from events without a recorded outcome.

Replay counts timestamped history, not minutes or listening duration. Recorded
Navidrome history imported with an actual timestamp is included; undated
lifetime counts and offline listening that has not been recorded by the server
are excluded. Rediscovery offers earlier played, available songs outside the
selected dates, preferring known completed plays over ambiguous history. It
does not invent songs when a profile lacks listening history. All calculations
stay on your own server and results are restricted to your signed-in profile.

### Full-screen display

Click the current album cover in the transport bar, or open Now Playing and select its artwork or full-screen button. The display is designed for TVs and monitors, with large artwork, readable track details, a soft artwork backdrop and the same playback controls. It uses browser fullscreen where available, with a viewport-filling fallback. Exit with the button or Escape. No new player or queue is created.

### Gapless playback and crossfade

Open **Profiles & settings → Playback → Between songs** in the web player. Yam remembers this choice for your profile in this browser.

- **Direct streaming** is the default. Use it for original file playback and low server load.
- **Gapless** schedules the next song immediately after the final audio frame. Silence already in the recording stays intact.
- **Crossfade** overlaps adjacent songs for 1–10 seconds. The default is 4 seconds. The player shortens the fade for short recordings and late arrivals. Pressing Next still switches immediately.
- **Smart transitions (adaptive)** uses the BPM, pulse strength, energy, estimated musical key and loudness that Yam already analyzes on your local server. Compatible songs receive a short overlap measured in beat lengths (up to 6 seconds). Mismatched or unanalysed songs use a gentle short fade. For stable, close rhythms in Web Audio, Yam can adjust the overlap by a beat using measured onsets from the already-decoded beginning and ending windows. When confidence is poor, the beat-length fade stays unchanged. This is not full beat-grid or tempo synchronization: both recordings play at their original speed, incoming tracks begin at the start, and outgoing tracks reach their end. There is no library reanalysis, external music service or extra decoding or network request beyond normal playback buffering. The mode is opt-in and saved on this browser. Open the Smart settings to
choose **Gentle** (shorter compatible beat groups), **Balanced** (existing
default), or **Strong** (longer compatible beat groups), and set a maximum
overlap of 1–10 seconds (default 6). Unknown or poorly matching tracks use
a conservative short fade regardless of strength. The maximum is a
ceiling, not a guaranteed length. Fixed/custom pair edits take priority;
pair Auto follows the stored global strength and ceiling even in Direct
mode.

On Android, open **Profile → Settings → Playback transitions** to enable
**Gapless playback** or **Smart transitions** (both off by default).
Gapless prepares only pairs of existing downloaded files on one native player; streamed and mixed pairs use direct playback to avoid an observed end-of-track loop on older Android. Smart mode
uses a bounded second native player near the song's end to overlap audio for
up to six seconds, using existing local BPM, pulse, estimated key, energy and
loudness to choose the fade. Uncertain analysis uses a gentle short fade.
Both recordings retain their original speed and the outgoing track reaches
native completion. This is adaptive crossfade, not beat-grid synchronization.
Downloads work offline; converted streams and server EQ use direct playback.
If a standby cannot be prepared or stalls, Yam keeps the original playback
and rejoins normally. The two modes are exclusive, saved on this device,
and the actual Android audio and timing still depend on device performance.

With Web Audio, Yam schedules both songs on the same clock through the same EQ. Short, supported FLAC, MP3, Vorbis and Opus files can play from memory without server conversion. Larger files and unsupported codecs use local FFmpeg windows. Select **Stream as MP3** to request 192 kbps MP3 instead of PCM windows.

Yam retries interrupted downloads while buffered audio plays. If you lose the network for longer than the buffer lasts or the browser suspends audio, playback may pause. Without Web Audio, Yam preloads a second media element. Timing then depends on the browser, and crossfade requires volume control on each element.

### Visual transition editor

Open **Now Playing → Edit transition** (also available from the Transparent
queue drawer) when there are two different consecutive songs. Yam requests
only small local audio peak envelopes on demand, not full waveforms during
ordinary playback. Compare the outgoing tail and incoming beginning, with
cached BPM and key labels. Choose **Auto** for the existing adaptive Smart
planner, **Fade** for a fixed overlap, or **Custom** for a fixed overlap
expressed as seconds, estimated beats or four-beat bars. The ten-second
ceiling and short-song limit keep both recordings intact. The visual
shading estimates the plan; actual timing can be shortened by buffering,
browser support and adaptive phase alignment.

Pause playback before opening the editor if you want to audition the
join. The preview decodes at most three bounded local PCM windows and
uses its own conservative-volume audio graph; it never replaces the
queue, records listening history or changes the source files. Auto
audition uses the estimated overlap before optional phase refinement.
Closing the editor, changing the controls or resuming normal playback
stops it. **Apply to next transition** saves the override for that
adjacent pair and profile in this browser (up to 100 pairs). Other
pairs retain the normal playback mode; **Use playback default** removes
the override. Applying in Direct mode may briefly restart timed
streaming at the current position. This is a browser feature, not yet
a native mobile editor.

### Autoplay similar songs

When an album or ordinary playback queue ends naturally, Yam can continue
with up to ten related tracks from your own library at a time. This uses
local sound analysis and listening history, with artist/genre tags as a
fallback; it excludes songs already queued, the last song's known album,
and tracks with negative listening signals. If no suitable song remains,
playback stops rather than filling the queue with random music. Repeat
modes and Yam DJ take priority, and manually skipping or clearing a queue
does not start a new autoplay session.

Browser autoplay is enabled by default. Change it in **Profiles & settings
→ Playback → Autoplay similar songs**. The preference is saved for your
profile in that browser. In Android **Profile → Settings → Autoplay → Continue with similar songs** is also enabled by default. Offline or older servers stop normally. Autoplay requires access to your own Yam server,
not the internet or an external music service.

### Transparent

In **Profiles & settings → Appearance**, choose **Transparent**. Preview **System**, **Light** or **Dark** anywhere in the player. **Save appearance** stores the selection on your profile. **Cancel** returns to the saved theme. **Reset to Transparent** restores the default system appearance and leaves custom CSS and JavaScript intact.

The web player samples a tiny copy of the active cover locally. Untagged albums use Yam’s printed sleeve colors. In this theme the queue opens beside the player. Use Escape or its close button to dismiss it. The system’s reduced transparency, higher contrast and reduced motion preferences simplify the effects. The underlying player uses the same CSS variables, including `--text`, `--accent`, `--panel` and `--line`.

### Profiles and customization

In **Profiles & settings** you can change your password or sign out other devices. Under **Appearance → Custom CSS & JavaScript**, try **Insert example**, then **Preview** before saving. Code is opt-in and stored per profile in this browser. Use only code you trust. Visit `/?safe=1` on your server to bypass it and reset both tabs.

CSS applies to the signed-in player. Use `:scope` to change theme variables. Scripts run in a separate worker on track, play state, page and theme changes, with a one-second limit. Use `yam.track`, `yam.playing`, `yam.page` and `yam.theme` with `yam.css(text)`, `yam.title(text)` and `yam.caption(text)`. Direct DOM access, external resources and network calls are disabled.

### Moving from Navidrome

Import one account’s favorites, playlists and available listening history from a private local backup. Start Yam, create the destination profile and scan your music first. Then run `./yam.sh migrate` to preview an import; the helper prompts for the backup and account names. See [the migration guide](docs/navidrome-import.md) for reviewing and applying the migration safely.

### Upgrading an existing installation

For a bootstrap installation made with `yam.sh`, update source in the **original checkout** and run the upgrade helper:

```sh
git pull --ff-only        # Review and fetch the intended revision first.
./yam.sh upgrade --dry-run
./yam.sh upgrade
```

`upgrade` does not fetch source or rewrite `.env`. It builds the image before stopping the old service, then saves a private, compressed snapshot of the stopped `library` volume in `backups/` (directory mode 700, backup mode 600). It checks that the archive contains the library database before starting the new code. A failed build leaves the original service running; a failed backup refuses to replace it and tries to resume it if it was previously running. If the new service fails a health check, the backup remains intact and no automatic schema rollback is attempted. Keep enough free space for the backup and image build. Store copies securely; these archives contain private account and listening data and do not include the music files or `.env`.

For **no-Git archive updates**, keep your music in a separate directory outside the Yam checkout. Download the intended official source archive to the parent directory and extract it to a new empty directory. Stop Yam, retain the previous source directory as a backup, and replace it with the freshly extracted directory at the exact same path (for example `yam`). Copy the original `.env` to the new source using `install -m 600`; keep the original Compose project name. Do not extract a new release over the old source or delete the named Docker volume. Run `bash yam.sh upgrade` in the replacement directory. If anything fails before the new container starts, you can still start the original stopped container using `docker compose start music` from the original directory path.

For manual/custom Compose installations, back up your complete library volume with the service stopped and preserve your configuration before running your usual `docker compose up --build -d`. The helper deliberately refuses to reinterpret custom configuration. Never use `docker compose down -v` to update Yam.

The first start migrates the database automatically and analyzes previously indexed files one at a time. This can take a while for large libraries. SQLite keeps completed results between restarts. A manual scan retries decoder failures and reuses successful results for unchanged files. Existing themes are preserved. New profiles start with **Transparent** in System mode. Select **Paper** for the warm light palette, or choose Ember or Lagoon. Existing profiles keep their saved appearance.

### Configuration

| Compose variable | Default | Purpose |
| --- | --- | --- |
| MUSIC_PATH | ./music | Host folder mapped to /music |
| MUSIC_PORT | 8080 | Published HTTP port |
| BIND_ADDRESS | 0.0.0.0 (legacy Compose), 127.0.0.1 (bootstrap) | Use 127.0.0.1 for host-only access |
| SCAN_INTERVAL | 60 | Seconds between directory walks, minimum 2 |
| SETUP_KEY | empty | Optional one-time administrator setup secret |
| SECURE_COOKIE | 0 | Set to 1 when serving over HTTPS |

To index multiple roots, add another read-only bind mount to the service, such as `/mnt/records:/records:ro`, and set `MUSIC_DIRS: /music:/records` in its environment. Keep roots separate from each other and from `DATA_DIR` (default container path `/data`). Make sure mounts are present before startup. An unreadable directory preserves its index. A successful scan of an empty directory or removal of a configured root marks missing tracks unavailable. Returning files at their previous paths restores their likes, playlist entries and history. Unavailable metadata stays in SQLite.

The named volume `library` holds private SQLite data and extracted covers. Stop the service and back up the entire volume before migrating. Preserve the same container paths to keep track IDs. `docker compose down` retains the volume. Deleting the volume removes accounts and listening data. Back up your original audio separately.

### Phones and tablets

Open your server URL directly in Safari or Chrome. Use **Add to Home Screen** or **Install app** where available. To switch servers, select the address on the sign-in screen or **Change server** under settings. The browser navigates to the new origin before you enter credentials.

For installations and service workers, serve over HTTPS or use localhost. Plain HTTP on a LAN exposes credentials and music in transit. For remote use, terminate TLS in front of the server, forward the original Host and WebSocket upgrade headers, and enable secure cookies. The web app expects the root path. The offline cache only stores UI files. Music requires a connection. Media Session controls and background playback depend on the device and browser.

#### Playback status across devices

On the browser and native app, Yam displays **Playing on another device**,
**Paused on another device**, or **Buffering on another device** with the track
and device type when another instance is active on the same server and profile.
Updates usually arrive within 15 seconds. The server discards stale status after
45 seconds without a heartbeat, and revoked sessions are excluded. This temporary
status is kept in server memory, not listening history; it does not start audio
or take over the queue. Fully offline listening remains local. Use the explicit
move action below to transfer playback when you choose.

#### Move playback between devices

On the device you are listening on, open **Profiles & settings → Move playback
between devices → Send to another device** (or **Settings** in the native app).
Confirm to pause and save the current song, position, queue, shuffle traversal and
repeat mode. On another signed-in device on the same server and profile, choose
**Resume here**, check the song and position, and confirm. If Safari requires it,
tap Play once more. This replaces only the receiving device's queue. The original
is paused, but Yam does not remotely stop other devices.

Transfers are stored privately on your server and available for 24 hours; one
pending transfer per profile may be claimed once. Sending a new transfer replaces
the pending one. Both devices need a connection to the server to send or receive;
ordinary offline listening is unchanged. The receiving device skips missing
queue entries, and requests a library refresh if the current track is unavailable.
No files are moved or uploaded.

The responsive PWA remains available. The Flutter source in [apps/mobile](apps/mobile) provides separate Android and iOS clients with server sign-in, background playback and local downloads. Debug APK and simulator verification builds are not signed public releases.

### Smart album grouping

Yam groups tracks on the server and shares the same album identity with web and mobile clients. It uses normalized release titles and album artists, embedded MusicBrainz release IDs, year, disc and track positions, and matching local folders or cover art when tags are incomplete. Missing album-artist tags and featured artists can be reconciled; known different releases and conflicting editions stay separate. Yam never rewrites audio files or tags. Existing libraries refresh their album metadata automatically on the first scan after upgrading; track IDs, likes and playlists stay intact.

### Audio and metadata

MP3, FLAC, M4A, Ogg Vorbis, Opus and WAV are indexed with the local FFprobe and FFmpeg executables. Embedded tags and artwork take priority. For untagged files, use `Artist/Album/01 - Title.wav` or `Artist - Title.mp3`. Generated covers take the place of missing art. The scanner compares size, timestamp and inode before rereading tags. Edits at the same path preserve IDs. Moving a file to a new path creates a separate entry. Failed scans are logged and retried. The optional CLI scanner and duplicate report remain available in `packages/library_scanner`.

Original files support HTTP byte ranges and seeking. Select **Stream as MP3** for 192 kbps conversion on this device. The client also attempts conversion after unsupported format or decoding errors. Converted streams seek by restarting FFmpeg at a time offset. For scheduled transitions, see [Gapless playback and crossfade](#gapless-playback-and-crossfade).

## Development

Use Python 3.12, FFprobe, and FFmpeg with libmp3lame on PATH. The frontend is served directly from `apps/web` and requires no JavaScript build step.

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
python -m pytest -q
python -m playwright install chromium --only-shell
python -m tests.browser
MUSIC_DIRS=/path/to/music DATA_DIR=./data PORT=8080 python -m apps.server.main
```

To run just the audio transition checks, use `python -m tests.transitions`. Tests use temporary WAV files with silence, tones and pulses alongside isolated accounts. Install FFmpeg for the decoder, transcoder and browser tests. Set `SCREENSHOTS` to an existing directory to capture the browser run. See the [API and architecture notes](docs/architecture.md) and [interaction checklist](docs/interactions.md).

Yam’s original source is offered under the [MIT license](LICENSE). Third-party components retain their own licenses. See [Third-party notices and distribution checklist](THIRD_PARTY_NOTICES.md) before publishing a packaged APK, iOS app, or container image.

Yam is an independent, self-hosted player, not affiliated with any commercial music or device platform. It does not provide music downloads or a licensed music catalogue. Only add, play and share media for which you have the appropriate rights.

### Local lyrics in full-screen Now Playing

Open the album artwork in Now Playing, then choose **Lyrics**. Yam reads same-name
`.lrc` files beside tracks (e.g. `01 - Tune.wav` and `01 - Tune.lrc`), or `.txt`
files and common embedded lyrics tags. Timed LRC text follows playback and seeking;
untimed text remains scrollable. No lyrics are downloaded, and music files are
never modified. Turn Lyrics off to use the original TV display.
