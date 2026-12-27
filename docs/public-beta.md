# Yam 0.1.0 Public Beta

Yam is an independent, self-hosted music player for your own music library. This is an early **source-only prerelease** for people who want to try Yam on their own Linux Docker host and help improve it.

## Install

1. Download the `Source code (tar.gz)` archive from this GitHub release.
2. On a Linux filesystem, extract it into a stable directory named `yam`. Install Docker Engine and Docker Compose v2 first.
3. From inside that directory, run `bash yam.sh setup` and choose your existing music directory.
4. Open the printed local address and use the private setup key in `.env` to create your administrator account.

See the [installation and upgrade guide](https://github.com/Noelka1234/yam/blob/v0.1.0-beta.1/README.md#quick-start). Yam builds locally, so the first build needs internet access to obtain dependencies. No registry login is needed. The music mount is read-only and the library database persists across restarts.

## What to try

- Personalized mixes, Yam DJ styles and explanations, and track discovery from your own library.
- Replay listening reports, smart album and artist grouping, playlists and search.
- Web player on desktop and phone, device handoff, equalizer, and optional crossfade.
- First setup, library scanning, safe upgrades, and preserving settings and playlists.

## Beta limitations

- This release includes source code, not a prebuilt Docker image or a publicly distributed native APK.
- iPhone users can access their own Yam server with Safari; native iOS builds and real-device Safari behavior have not been verified for this release.
- DJ and Replay are still being refined. Recommendations depend on your library and listening history. Replay excludes offline events not recorded by the server.
- Keep backups and do not expose an unconfigured server to the internet. Use HTTPS for remote access. No public music catalogue is included.

## Feedback

Please use [GitHub Issues](https://github.com/Noelka1234/yam/issues/new/choose) for bugs and feedback. Include your version, device/browser or Docker host, steps to reproduce, and what you expected versus what happened. Issues are public: do not post passwords, setup keys, private server addresses, music files or unredacted logs.

Thank you for trying Yam!
