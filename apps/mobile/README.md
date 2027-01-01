# Yam for Android and iOS

The Flutter client connects directly to your Yam server. Start with the server address (for example `192.168.0.202:8040` on a trusted LAN) and your own Yam login. Use HTTPS on shared networks. A public address requires HTTPS. On iOS, allow local network access when prompted.

- Browse mixes and Song Radio, search the library and edit playlists. The queue supports shuffle, repeat, reordering and duplicate songs.
- Background playback uses native audio controls. The app streams originals and can request converted MP3 or the server equalizer. Android supports gapless playback and transitions for whole playlists and mixes. The web player also offers timed transitions and an independent join preview.
- Open Lyrics from Now Playing on either Android or iOS. Local synchronized lyrics follow playback and seeks; plain lyrics are readable too. Downloaded tracks cache available lyrics automatically, and existing downloads can cache lyrics by opening them while connected. Lyrics disappear with the song download or profile logout. Yam does not contact an external lyrics provider. Physical iPhone and Android verification is still pending.
- Download songs for offline listening. Downloads are private to the profile and live in the app cache, which the OS may reclaim. Logging out removes the downloads. Android devices with Dynamics Processing support apply all ten EQ bands in the local audio session, including to downloaded songs. Unsupported devices retain the finite server conversion for streamed EQ; offline files then play without server EQ. EQ failures preserve your settings. Offline playback does not sync history.
- Appearance shares profile preferences with the web player. Transparent uses a blurred local artwork backdrop and translucent native controls, with a solid accessibility fallback. CSS and JavaScript customization stays in the web player.

### Yam DJ

DJ remains exclusively in Mixes. On either native platform the session can request more recommendations from the connected server even while its final queued song is finishing. On devices whose native output supports Smart transitions, the DJ Smart mixing switch applies only to that session, not to ordinary playlists. Android has the existing native Smart mixing path; iOS currently uses standard playback and does not advertise Smart mixing. Native iOS multi-deck, gapless and offline EQ need separate platform work and physical-device validation.

### Timed mixes

On either Android or iOS, open **Mixes → Timed mix**. Enter 1–120 minutes and choose a mood. Preview the whole songs in order, then explicitly save them as a playlist. Previewing never starts playback or creates a playlist. A saved playlist is available to other clients on the same profile. The time shown is before fades; songs are never truncated to fit. Reconnect to the server for recommendations or save, and download the saved playlist for offline listening.

## Build and test

Use Flutter 3.50.4 with Dart 3.14.4. From this directory run

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter devices
flutter run -d DEVICE_ID
```

For the full integration suite, install the server development requirements and FFmpeg and run `python -m tests.mobile` from the repository root. This launches a temporary loopback server and exercises real authentication, ranges, downloads, EQ conversion and history. The tests substitute a controlled audio output. Check playback on physical hardware separately.

Android builds need the Android SDK and Java 17. To install an isolated testing copy alongside the existing app, set `YAM_TEST_INSTALL=1` when building a debug APK; it uses a separate package and storage. Run `flutter build apk --debug` for a test APK. For distribution, set YAM_KEYSTORE to an absolute path outside this repository and supply YAM_STORE_PASSWORD, YAM_KEY_ALIAS and YAM_KEY_PASSWORD privately.

iOS builds require macOS and Xcode. Use `flutter build ios --simulator` for a simulator. For hardware, select your signing team and a unique bundle identifier in `ios/Runner.xcworkspace` before running on the device.


### Android visual transition editor

Open **Transitions** inside a playlist or mix. Pick Off, Auto, Fade or Custom
and apply once to the whole list. Now Playing and Play Queue use the same
editor. The waveform shows an example of a join. It requests small local peak
envelopes on demand. Offline, the timing controls still work. Independent
audio audition is available in the web player.

Auto adapts every join to local analysis, with Gentle, Balanced or Strong
and a 1–10 second ceiling. Fade and Custom use one duration throughout.
Estimated beats and four-beat bars convert to seconds at the preview tempo.
Fades shorten to fit the recordings. A fade that already started can finish.
Auto can use measured quiet lead-in/outro and confident compatible beat phase
from the updated local server. Bounded preparation and missing/older server
fallback preserve ordinary playback, including offline files. Both decks use
a power-shaped, peak-guarded fade. There is no tempo stretching or audio
analysis on the Android playback thread.

Each profile stores policies locally by playlist ID, named mix slot or radio
seed. A saved queue restores the policy only for a matching server revision.
Shuffle and repeat keep the association. Queue edits, handoff and autoplay
discard it. Legacy pair and global Smart values are ignored.

### Android converted audio and EQ

Original tracks continue to stream normally; downloaded originals still play
offline. When Android needs server-side EQ or an MP3 conversion, Yam prepares
one finite 192 kbps MP3 in the private profile cache before starting playback.
This avoids unknown-duration live MP3 decoder loops on some devices. Seeking
uses the same finite file, and no offline download or original file is
created or changed. Skip, stop, logout and the next track release temporary
audio; abandoned files are removed at the next cache load.

A converted transfer is capped at 64 MiB and two minutes; unusually long
tracks or interrupted conversion show a clear error without silently disabling
EQ or skipping the song. The existing Yam server MP3 endpoint is sufficient.

### Android Preview performance and converted playback

Use a locally signed optimized **release** Preview for physical-device performance
checks (the debug build includes Flutter development overhead). With the existing
Preview signing identity supplied through the local signing environment, run:

```sh
YAM_TEST_INSTALL=1 flutter build apk --release --target-platform android-arm64 --build-number <next-version-code>
```

The suffix is still `dev.noelka.yam.preview` and the label is Yam Preview;
the normal production application ID is unchanged when the environment flag is
absent. Verify the signing certificate against the installed Preview before
installing; never upload the local key or its passwords. Release mode disables
debug tooling; the restricted YamPlayback diagnostics remain available.

On Android, while the current converted finite recording is playing, Yam can
prepare one upcoming converted recording privately in the background. This
avoids competing with a foreground network audio stream and keeps at most the
active recording and its successor (64 MiB/120 seconds per conversion).
Direct mode opens the prepared successor only at native EOF. Gapless and list transitions
can use that finite successor when ready. Otherwise
the established on-demand conversion remains the fallback. Short tracks or
late seeks do not launch speculative conversions. Queue/profile/EQ changes and
stop cancel stale work, and seeking reuses an in-flight or
completed conversion when the source and EQ are unchanged. Nothing becomes an offline
download or alters source media. Initial load and uncached/manual skips can
still take time while the server encodes the recording.

### DJ session adaptation and section-rendering development

Both native clients can use the server's live, profile-scoped rank to reorder a small later window, keeping the current song and its immediately prepared successor committed. Ordinary queues and Daily Mixes are unaffected. The production iOS client retains standard native playback; it does not advertise Smart mixing.

The Android measured section PCM path is an experimental Preview-only path. It requires both `--dart-define=YAM_PCM_TRANSITIONS=true` and `--dart-define=YAM_DJ_SECTION_TRANSITIONS=true`. The additional opt-in in Mixes accepts a conservative server cue only for authenticated original streams with matching strong source ETag/version; offline files, converted streams, late or incompatible joins retain full-track playback. The existing private finite PCM renderer and native clip handoff execute the blend, and a section handoff is neither a completed nor a skipped listen. Default builds do not enable this. Controlled Flutter tests are not physical Android audio validation.

For iOS, the separately gated finite AVFoundation renderer is experimental: it additionally requires `--dart-define=YAM_IOS_DJ_SECTION_TRANSITIONS=true` alongside the two Android experiment flags. It uses [AVAudioFile](https://developer.apple.com/documentation/avfaudio/avaudiofile) and [AVAudioConverter](https://developer.apple.com/documentation/avfaudio/avaudioconverter) to read exact playable frame windows, convert to 48 kHz PCM and write only the disposable stereo blend. The existing native player commits a pre-rendered section clip followed by the incoming track, keeping a single audible native output and [playback audio session](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playback). If the render is late, invalid or unsupported, standard playback continues. Other playlists still do not advertise native iOS Smart/gapless support. Linux Flutter tests cover the shared section-only state machine; the macOS simulator CI must compile and test the Swift renderer before device use. Real iPhone testing is still necessary for clip continuity, decoder timing, pause/seek/skip and cancellation, lock-screen controls, interruptions, headphones/Bluetooth, downloaded formats, and actual frame/clock measurements; do not activate these experimental flags in release builds.
