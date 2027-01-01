# Yam

**A private DJ for the music you already own.** Run one container on your home server. Stream your files in a browser, with no cloud account or internet required for playback on your network.

[Website](https://useyam.org/) · [Live demo](https://useyam.org/demo/) · [Install the beta](#quick-start) · [Contribute](CONTRIBUTING.md) · [Roadmap](docs/roadmap.md)

- **Yam DJ** builds a queue from local listening history and the sound of your tracks. Open *Why this song?* to see what influenced a pick.
- **Daily mixes** group similar tracks. Change the mood or explore songs you’ve overlooked.
- **Smart transitions** let you set one rule for an entire list. Auto adjusts the overlap at each join.
- **Offline listening** works with songs saved in the native client. The web player needs a connection to your server, even when installed on a phone.

[![Yam Home in a browser with daily mixes (Beta 3)](docs/screenshots/home.webp)](docs/screenshots/home.webp)

## Try Yam

[Open the live interactive demo](https://useyam.org/demo/) to explore the web player with fictional music and artwork, without signing in or running a server. Playback in the demo is silent. The hosted demo may still show the beta 2 layout until its separate website update; the standalone beta 3 demo below has the new Mixes layout. [Website and installation guide](https://useyam.org/download/).

**For the standalone offline demo**, download [the standalone HTML demo](https://github.com/Noelka1234/yam/raw/refs/tags/v0.1.0-beta.3/website/demo/index.html) from beta 3, or open [website/demo/index.html](website/demo/index.html) in your checkout. Open **Mixes → Yam DJ**. Open **Smart transitions** on Home to compare Auto and Fade across two joins. The demo uses fictional listening data, plays no audio and needs no server. [Demo guide](website/demo/README.md)

**For real playback without sharing a music folder**, run the [disposable local player](CONTRIBUTING.md#run-the-real-player-with-disposable-data) with generated test tones. Lower your volume first.

**Trying Yam on Linux or a NAS?** [Tell us where you got to](https://github.com/Noelka1234/yam/issues/17), even if installation failed. If you already run Navidrome, you can test with a small folder and a different port. No migration needed.

<details>
<summary>More web player screenshots from the beta</summary>

| Adaptive DJ and mixes | Now Playing and recommendation explanations |
| --- | --- |
| [![Yam DJ mood choices and daily mixes](docs/screenshots/mixes.webp)](docs/screenshots/mixes.webp) | [![Now Playing with album art and Why this song explanation](docs/screenshots/now-playing.webp)](docs/screenshots/now-playing.webp) |
| **Album library** | **Private listening recap** |
| [![Yam album library with demo covers](docs/screenshots/albums.webp)](docs/screenshots/albums.webp) | [![Yam Replay showing weekly recorded listening activity](docs/screenshots/replay.webp)](docs/screenshots/replay.webp) |

[See the full-screen player for TVs and monitors](docs/screenshots/fullscreen.webp).

</details>

## Quick start

[Beta 3](https://github.com/Noelka1234/yam/releases/tag/v0.1.0-beta.3) is a source prerelease with an optional one-file Compose installation, timed mixes in the web player, and Yam DJ exclusively in Mixes across web and native clients. It retains beta 2’s per-list Smart transitions and visual editor. It builds locally. There is no official prebuilt image or public mobile binary. [Release notes and limitations](docs/public-beta.md) · [Native client source](apps/mobile/README.md)

On Linux with Git and [Docker Engine and Compose](docs/install.md#before-you-start), point Yam at a folder you can already read on that host. For **beta 3**, start in a directory that doesn’t already contain a folder named `yam`.

```sh
git clone --depth 1 --branch v0.1.0-beta.3 https://github.com/Noelka1234/yam.git yam &&
cd yam &&
bash yam.sh setup
```

Prefer a single Compose file? [Build beta 3 from remote source](docs/source-compose.md) on a fresh Docker project, without a Git checkout. This still builds locally.

For current development code, omit `--branch v0.1.0-beta.3` from the clone command. Without Git, follow the [source archive instructions](docs/install.md#install-without-git). If you already have Yam, follow [the upgrade instructions](#upgrading-an-existing-installation) instead.

1. Enter the absolute path to your existing music folder. The first build downloads dependencies. Yam mounts your music read-only and keeps SQLite and covers in a separate Docker volume.
2. Open **http://127.0.0.1:8080/** on the host. For a headless server, use [an SSH tunnel or private LAN binding](docs/install.md#connect-from-another-computer).
3. For the beta 3 (or beta 2) source archive, find its private setup key with `sed -n 's/^SETUP_KEY=//p' .env` and enter it in the first-run form. For development source with private-link setup, open the link printed by the helper or run `bash yam.sh bootstrap`, then choose your administrator username and password. [Private setup guide](docs/private-setup.md).
4. Open **Songs** and play a track as soon as it appears. Background analysis improves the mixes over time.

[Custom port, OpenMediaVault and troubleshooting](docs/install.md) · [Report a problem](https://github.com/Noelka1234/yam/issues/new/choose) · [Import from Navidrome](docs/navidrome-import.md)

## Your first queue

Add music to the folder on the host. A scan runs at startup and every minute by default. Choose **+ → Scan library** to reread tags. Use a song’s menu for playlist and queue actions. Sort and filter by genre in Songs, search and liked songs. Press `/` to search, Space to toggle playback, or Shift with the left or right arrow to change tracks.

### Fit a playlist to your walk

In the **beta 3 web player**, open **Mixes → Timed mix**. Enter 1–120 minutes and choose **For me**, **Chill**, **Focus** or **Workout**. Preview the order and total before you save. Adjust the request or close it without touching your queue or listening history.

Yam uses your profile and local audio analysis to fit whole songs into the time available. It considers up to 256 top matches. **For me** also works while analysis is pending. Other moods need analyzed songs. A short library may finish early. The estimate uses track lengths before fades, and normal repeat and autoplay settings still apply.

Save to a regular playlist for playback on your devices. To listen away from the server, download the songs in the [native client](apps/mobile/README.md) first. The web player still needs your server.

## Daily mixes and EQ

On Home, pick a numbered **Daily mix** to play songs with a similar sound. Open **Mixes** for all the selections. Yam aims to keep each mix useful (up to 25 tracks, with a 10-track balancing target where the analyzed library supports it). Small clusters can borrow closely related tracks from larger clusters without duplicating them across mixes. A genuinely small or distinctive group may stay shorter rather than be padded with unrelated songs. They refresh at midnight UTC, when you revisit Home or Mixes, and shortly after a saved like or listening event while either overview is open. An open track list and the play queue keep their order.

- **On Rotation** starts with recent favorites and likes. A fresh profile gets **Library picks** until it has listening history or likes.
- **Discover** finds unsaved songs you haven't played in the last two weeks.
- **Chill**, **Workout** and **Focus** use the sound of the music and work from the first analyzed tracks, even on a new profile.
- For **Song Radio**, open a song’s **…** menu. Yam finds similar tracks and leaves the original out of the list. If audio measurements are pending or unavailable, the player identifies matches based on tags.

Yam uses FFmpeg and NumPy on your server to measure each track in the background. Nothing is uploaded. You can play songs as soon as they appear. Check **Profiles & settings → Library** for progress. The **…** menu shows estimated tempo, key, energy and loudness when available. Some recordings lack a clear beat or key, and tempo can read at half or double speed.

Open **Equalizer** in the player or under **Profiles & settings**. Try a preset or adjust ten bands between 32 Hz and 16 kHz. Changes preview live. Toggle Off to compare and select **Save EQ** to keep the curve on your profile. The filters run in your browser and apply to both original and converted streams.

### Yam DJ

Open **Mixes → Yam DJ** and select **For me**, **Chill**, **Focus**, or
**Workout**. Before launching a session, select **More familiar** for a stronger
preference toward songs you already enjoy, **Balanced** for the original
blend, or **Discover more** to prioritize songs outside your recent rotation.
The DJ card shows your initial tracks, with artwork and selection evidence.
Change the mood or listening style, or select **Refresh picks**, to preview
a new plan without changing your queue or listening history. **Play DJ** starts
the first previewed song and initial queue. Once playing, the card updates to show the current and
upcoming tracks directly; the next few uncommitted choices and additional batches adapt to how you listen.
These choices do not change ordinary mixes or your saved music library.

In a supported Web Audio browser, **Smart mixing** is scoped to the DJ
session. **Shorter DJ set (measured section joins)** is optional and off by
default. When enabled, Yam analyzes local sections as needed, checks actual
local beat phase, repeated-accent evidence where available, texture, level
and harmonic compatibility, then tries a bounded fade into a prepared
successor. This may leave a song earlier; it is not guaranteed to identify
verses or choruses, and uncertain or unavailable analysis falls back to
ordinary full-track playback. The original files remain unchanged. The
source-versioned preparation is opt-in: the preview shows how many selected
tracks have been analyzed, and **Refresh picks** can use newly prepared
alternatives. With prepared cues, Yam can look ahead across its short
DJ queue for a compatible sequence instead of taking a promising transition
that leads to a dead end. Your listening history, mood and exclusions still
constrain those picks; actual joins are independently checked at playback.
You can start immediately; a cold library may still play full songs. A single worker prioritizes live plans over a bounded optional batch
of nearby personalized tracks (up to 30 minutes per track), with no default
whole-library cue scan. A disposable private `dj-cues.db` in Yam's data
directory stores up to 512 compact measured cue maps and local source/version
identities, not audio files, listening history or profile taste; changed
sources are rechecked before a join. It can be removed with Yam stopped.
iPhone Home Screen playback and native apps retain their existing capabilities;
native early joins remain experimental and require an explicitly enabled
supported renderer. A planned section transition does not create
a false completed or skipped listen. Actual coverage depends on the library.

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

### Local lyrics in full-screen Now Playing

Open the album artwork in Now Playing, then choose **Lyrics**. Yam reads same-name
`.lrc` files beside tracks (e.g. `01 - Tune.wav` and `01 - Tune.lrc`), or `.txt`
files and common embedded lyrics tags. Timed LRC text follows playback and seeking;
untimed text remains scrollable. No lyrics are downloaded, and music files are
never modified. Turn Lyrics off to use the original TV display. If lyrics are missing or an older file keeps winning, see the [local lyrics guide](docs/lyrics.md) for the search order and a checklist.

### Mix and playlist transitions

Open a mix's **Track list** or a playlist and choose **Transitions**. The two
displayed songs illustrate one join. **Apply to entire mix** or **Apply to
entire playlist** sets the policy for every consecutive song in that list.

- **Off** keeps songs separate. Gapless playback can still join them without a fade.
- **Auto** evaluates each new join using cached tempo, pulse, energy, key and loudness. Choose Gentle, Balanced or Strong and a 1–10 second maximum. The default is Balanced with a six-second ceiling. Unknown or poorly matched tracks get a short fade. On compatible tracks, the browser measures onsets from buffered audio; Android may use the server’s small, locally measured edge timing. Quiet intros/outros can extend Auto up to its cap. Weak or incompatible beat grids fall back instead of stretching tempo.
- **Fade** sets a fixed duration in seconds.
- **Custom** also accepts beats or four-beat bars. The editor converts those estimates to one duration using the outgoing preview tempo. Short recordings and late preparation can shorten an individual join.

Each profile on this device remembers its own list choices. A daily mix is
identified by its named slot across refreshes. The queue remembers its source
only while its saved revision still matches. Shuffle and repeat preserve the
list. Replacing or manually editing the queue, accepting a handoff, or
continuing with autoplay clears that association. Old song-pair edits and
global Smart settings are ignored. **Now Playing → Edit transition** also
works for an ordinary queue and applies only to that queue.

Web playback settings retain Direct, Gapless and Crossfade for ordinary
listening. On Android, the Gapless preference joins compatible local files.
List fades use a second decoder when available. The playing song owns the
queue until native completion. Compatible Android devices run EQ locally. When server conversion is needed,
Yam can prepare one finite MP3 successor during playback. A late or unavailable
successor can still cause a pause. Both use a power-shaped fade with limited
joint gain to reduce the midpoint volume dip. Neither platform changes playback
speed or guarantees beat matching for unrelated tempos.

With Web Audio, Yam schedules both songs on the same clock through the same EQ. Short, supported FLAC, MP3, Vorbis and Opus files can play from memory without server conversion. Larger files and unsupported codecs use local FFmpeg windows. Select **Stream as MP3** to request 192 kbps MP3 instead of PCM windows.

Yam retries interrupted downloads while buffered audio plays. If you lose the network for longer than the buffer lasts or the browser suspends audio, playback may pause. Without Web Audio, Yam preloads a second media element. Timing then depends on the browser, and crossfade requires volume control on each element.

### Visual transition editor

Open **Now Playing → Edit transition** (also available from the Transparent
queue drawer) when there are two different consecutive songs. Yam requests
small local audio peak envelopes and timing summaries, never complete audio
waveforms. Android Auto can request the same bounded, cached summaries in
advance. An older or unreachable server uses the ordinary fade. Compare the outgoing tail and incoming beginning, with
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
stops it. Applying from Direct mode may briefly restart timed streaming at
the current position. Independent audio audition is available on the web.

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

### Personalize your taste

1. Request **Account data** from [Spotify account privacy](https://www.spotify.com/account/privacy/) (or choose Extended streaming history for longer listening history). Unzip the download on your device.
2. In Yam's browser player, open **Mixes → Your music taste** and preview the streaming-history JSON files to personalize DJ and Daily Mixes. This does not create likes or plays.
3. To copy your explicitly saved tracks, open **Liked songs → Import Spotify liked songs**, select `YourLibrary.json`, preview the matches and choose **Add matched songs to Liked Songs**. Existing likes stay; only uniquely matched music already in Yam is added.

For Apple Music, you can request data from [Apple Data & Privacy](https://privacy.apple.com/), but direct Apple Music import is not supported yet. For now, enter favorite artists and genres under **Your music taste**. [Full music taste and saved songs guide](docs/taste-import.md).

### Moving from Navidrome

Import one account’s favorites, playlists and available listening history from a private local backup. Start Yam, create the destination profile and scan your music first. Then run `./yam.sh migrate` to preview an import; the helper prompts for the backup and account names. See [the migration guide](docs/navidrome-import.md) for reviewing and applying the migration safely.

### Upgrading an existing installation

For installations made with `yam.sh`, back up your private `.env` separately and keep the **original installation path**. If you used a Git clone, start with a clean `git status --short` and review the target revision before changing the source. For source archives, use the no-Git procedure below.

- For a Git clone pinned to beta 1 or 2, run `git fetch origin tag v0.1.0-beta.3`, then `git switch --detach v0.1.0-beta.3`. Confirm the tag with `git describe --tags --exact-match`. Do not use `git pull` on a detached checkout.
- For a checkout tracking main, use `git pull --ff-only` after reviewing the changes.

Once the intended source is in place, preview and run the upgrade.

```sh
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
| SETUP_KEY | empty | Optional legacy setup secret; development source requires a locally generated private link when empty |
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

### Offline artist portraits

Yam includes individually reviewed, credited artist portraits in its source distribution and matches them to existing local artist names without internet requests. Administrator-supplied portraits take precedence; artists without a match retain stable initials. See the [portrait guide and license information](docs/artist-portraits.md).

### Audio and metadata

MP3, FLAC, M4A, Ogg Vorbis, Opus and WAV are indexed with the local FFprobe and FFmpeg executables. Embedded tags and artwork take priority. For untagged files, use `Artist/Album/01 - Title.wav` or `Artist - Title.mp3`. Generated covers take the place of missing art. The scanner compares size, timestamp and inode before rereading tags. Edits at the same path preserve IDs. Moving a file to a new path creates a separate entry. Failed scans are logged and retried. The optional CLI scanner and duplicate report remain available in `packages/library_scanner`; see the [read-only duplicate report walkthrough](docs/duplicate-report.md).

Original files support HTTP byte ranges and seeking. Select **Stream as MP3** for 192 kbps conversion on this device. The client also attempts conversion after unsupported format or decoding errors. Converted streams seek by restarting FFmpeg at a time offset. For scheduled transitions, see [Mix and playlist transitions](#mix-and-playlist-transitions).

## Development

Start with [CONTRIBUTING.md](CONTRIBUTING.md). Run `bash scripts/check.sh` for the quick checks with Bash and Node. Browse [starter issues](https://github.com/Noelka1234/yam/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22) for focused changes and ways to verify them. See the [API and architecture notes](docs/architecture.md) and [interaction checklist](docs/interactions.md).

Yam’s original source is offered under the [MIT license](LICENSE). Third-party components retain their own licenses. See [Third-party notices and distribution checklist](THIRD_PARTY_NOTICES.md) before publishing a packaged APK, iOS app, or container image.

Yam is an independent player for your files. No third-party music catalogue is included. Only add, play and share media for which you have the appropriate rights.
