# Yam for Android and iOS

The Flutter client connects directly to your Yam server. Start with the server address (for example `192.168.0.202:8040` on a trusted LAN) and your own Yam login. Use HTTPS on shared networks. A public address requires HTTPS. On iOS, allow local network access when prompted.

- Browse mixes and Song Radio, search the library and edit playlists. The queue supports shuffle, repeat, reordering and duplicate songs.
- Background playback uses native audio controls. The app streams originals and can request converted MP3 or the server equalizer. Use the web player for timed gapless and crossfade transitions.
- Download songs for offline listening. Downloads are private to the profile and live in the app cache, which the OS may reclaim. Logging out removes the downloads. If server EQ fails, a downloaded copy can play without EQ. Offline playback does not sync history.
- Appearance shares profile preferences with the web player. Liquid Glass uses a blurred local artwork backdrop and translucent native controls, with a solid accessibility fallback. CSS and JavaScript customization stays in the web player.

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
