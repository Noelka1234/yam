# Yam for Android and iOS

The Flutter client connects directly to your Yam server. Start with the server address (for example `192.168.0.202:8040` on a trusted LAN) and your own Yam login. Use HTTPS on shared networks. A public address requires HTTPS. On iOS, allow local network access when prompted.

- Browse mixes and Song Radio, search the library and edit playlists. The queue supports shuffle, repeat, reordering and duplicate songs.
- Background playback uses native audio controls. The app streams originals and can request converted MP3 or the server equalizer. Android supports optional native gapless and Smart transitions; the visual editor customizes individual song pairs. The web player also offers timed transitions and an independent join preview.
- Download songs for offline listening. Downloads are private to the profile and live in the app cache, which the OS may reclaim. Logging out removes the downloads. If server EQ fails, a downloaded copy can play without EQ. Offline playback does not sync history.
- Appearance shares profile preferences with the web player. Transparent uses a blurred local artwork backdrop and translucent native controls, with a solid accessibility fallback. CSS and JavaScript customization stays in the web player.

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

Open Now Playing and tap **Edit transition** (the waveform icon), or open the
Play Queue and tap **Edit transition**, with two distinct adjacent tracks.
The editor requests bounded intro/outro peak envelopes from your own Yam
server only while open. Previously requested envelopes stay in a small
profile-scoped memory cache; without an available envelope, the editor
shows an honest offline/unavailable state and the overlap controls still
work. Update your server if it does not yet support the waveform endpoint.

Choose **Auto** for Yam's local adaptive planner, **Fade** for fixed seconds,
or **Custom** for seconds, estimated beats or four-beat bars. The slider
and number field adjust the planned overlap, up to 10 seconds (and at most
half the shorter track). Auto follows the global Smart transition policy. Balanced defaults to a six-second ceiling; Gentle and Strong adjust compatible beat lengths, and the maximum is adjustable from one to ten seconds. Poorly matched or unmeasured audio retains a short conservative fade.
The saved preference is local to this profile/device and this ordered song
pair, with other joins retaining the normal Direct, Gapless or Smart mode.
Repeat-one cannot overlap a song with itself. Saving an edit after a join
has already begun affects the next time that pair plays, without cutting
the current fade. Converted playback, server EQ, unavailable tracks and late
preloading fall back safely to the established playback behavior.

This native editor does not yet independently audition the join: apply
the setting and allow the current track to finish naturally to hear the
transition. No song is retimed, truncated, uploaded or modified. Bars are
tempo-based estimates, not measured meter or synchronized beat grids.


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
Direct mode opens the prepared successor only at native EOF. Gapless and Smart
can use that finite successor if ready, including a Custom/Fade pair; otherwise
the established on-demand conversion remains the fallback. Short tracks or
late seeks do not launch speculative conversions. Queue/profile/EQ changes and
stop cancel stale work, and a seek cancels any in-flight conversion; a completed
file can still be reused for the unchanged pair. Nothing becomes an offline
download or alters source media. Initial load and uncached/manual skips can
still take time while the server encodes the recording.
