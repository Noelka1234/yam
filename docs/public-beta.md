# Yam 0.1.0 Beta 2

Run a private music server from your own files. This is a **source-only prerelease** for Linux Docker hosts. It includes the server, web player, standalone silent demo and native client source. No prebuilt container, APK or music is distributed.

## What changed since beta 1

- Set Off, Auto, Fade or Custom once for a playlist or mix. Auto adjusts each join. The waveform editor previews one example. Timing still depends on the tracks and the device.
- Android can prepare the next converted file during playback and use local EQ on compatible devices. Slow conversions can still leave a gap.
- The scanner now uses FFprobe and FFmpeg for local tags and artwork. Please report missing or incorrect metadata with a description of the tag layout.
- Fresh setup can detect a busy port before creating a configuration when host Python 3 is available. Run `bash yam.sh status` in a managed installation for the address and first sign-in guidance.
- Try the [silent demo](https://github.com/Noelka1234/yam/tree/v0.1.0-beta.2/website/demo) or the [disposable test player](https://github.com/Noelka1234/yam/blob/v0.1.0-beta.2/CONTRIBUTING.md) without pointing Yam at personal music.

## First install

1. Download **Source code (tar.gz)** below and extract it to a new directory on a Linux filesystem. Install Docker Engine and Compose with support for startup health checks.
2. Run `bash yam.sh setup` from that directory and enter the absolute path to your existing music folder. Music is mounted read-only. The first build needs internet to download dependencies.
3. Open the printed address on the server. Use the private setup key in `.env` to create the administrator. The [install guide](https://github.com/Noelka1234/yam/blob/v0.1.0-beta.2/docs/install.md) covers SSH, LAN access, ports and OpenMediaVault.

## Upgrading from beta 1

Keep the original project name, installation path, private `.env` and data volume. Back up the configuration and library first. Follow the [Git or archive upgrade instructions](https://github.com/Noelka1234/yam/blob/v0.1.0-beta.2/README.md#upgrading-an-existing-installation) for your installation. The managed upgrade builds before stopping the service and checks a private library backup before starting the new code. Never remove the data volume to upgrade.

## Limitations and feedback

Browser playback and DJ need access to your server, even on an offline LAN. Only the native client can save songs for disconnected listening. Locally cached downloads may be reclaimed by the OS. Physical iOS playback has not been verified for this release.

[Report a problem](https://github.com/Noelka1234/yam/issues/new/choose) with your version, platform, steps and expected result. Keep real music, private addresses, setup keys and unredacted logs out of public reports.
