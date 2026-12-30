# Yam 0.1.0 Beta 3

Run a private music server from your own files. This is a **source-only prerelease** for Linux Docker hosts. It includes the server, web player, standalone silent demo and native client source. No prebuilt container, APK or music is distributed.

## What changed since beta 2

- **Simpler fresh Docker installation:** [`compose.source.yml`](https://github.com/Noelka1234/yam/blob/v0.1.0-beta.3/compose.source.yml) can build the reviewed application source directly without a Git checkout or container registry account. It still builds locally, mounts existing music read-only and requires a private setup key. The Compose file pins immutable application commit `0de6d28bbfa747bea27553f80ca9bca5da5bc443`; the beta 3 release tag additionally contains packaging and documentation changes.
- **Yam DJ lives in Mixes** on web, Android and iOS, leaving Home for daily mixes and library discovery. An active DJ session continues when leaving Mixes. The [standalone silent demo](https://github.com/Noelka1234/yam/tree/v0.1.0-beta.3/website/demo) follows the same navigation; the separately hosted [live demo](https://useyam.org/demo/) may still show the beta 2 layout until it is refreshed.
- **Timed mixes in the web player:** open Mixes → Timed mix, request 1–120 minutes and choose a mood. Preview the ordered whole songs and duration without changing listening history or playback, then save an ordered playlist. The duration is approximate and measured before transition overlap; an unavailable track cancels the entire save rather than creating a partial playlist. This new editor is web-only.
- **Local-library and playback reliability:** report commands refuse to overwrite input/music files, skip symbolic links and write reports atomically; the browser handles denied storage and full static cache without replacing fresh responses, corrects a compact Transparent dialog, and keeps normal and converted playback usable. Installation diagnostics check Compose ownership and missing mounts, preserve existing setup files, and reject incomplete Debian source evidence. These changes do not add telemetry or external services.
- The [read-only duplicate report walkthrough](https://github.com/Noelka1234/yam/blob/v0.1.0-beta.3/docs/duplicate-report.md), contributed by [@trydavidqix](https://github.com/trydavidqix), explains how to identify exact duplicates and possible matches without deleting or changing music files. Thank you for the contribution!
- The release retains beta 2’s per-list Smart transitions and visual editor, native offline downloads and private local recommendations. Try the [disposable test player](https://github.com/Noelka1234/yam/blob/v0.1.0-beta.3/CONTRIBUTING.md) without pointing Yam at personal music.

## First install

Choose either installation method on a **fresh** project, not both:

- **One-file Compose:** follow the [step-by-step source Compose guide](https://github.com/Noelka1234/yam/blob/v0.1.0-beta.3/docs/source-compose.md), including a unique project, private `.env`, absolute music path and private setup key. Use Docker Engine, Compose v2 and BuildKit. Internet is required for the initial local build; listening on your local network does not require the internet.
- **Managed setup:** download **Source code (tar.gz)** below and extract it to a new directory on a Linux filesystem. Install Docker Engine and Compose with support for startup health checks. Run `bash yam.sh setup` from that directory and enter the absolute path to your existing music folder. Music is mounted read-only. Open the printed server address and enter the private setup key to create the administrator. The [install guide](https://github.com/Noelka1234/yam/blob/v0.1.0-beta.3/docs/install.md) covers SSH, LAN access, ports and OpenMediaVault.

## Upgrading from an earlier beta

Keep the original project name, installation path, private `.env` and data volume. Back up the configuration and library first. Follow the [Git or archive upgrade instructions](https://github.com/Noelka1234/yam/blob/v0.1.0-beta.3/README.md#upgrading-an-existing-installation) for your managed installation. The managed upgrade builds before stopping the service and checks a private library backup before starting the new code. Never remove the data volume to upgrade. The new one-file Compose option is documented for fresh installs rather than an in-place migration from a managed project.

## Limitations and feedback

The [voluntary first-play discussion](https://github.com/Noelka1234/yam/issues/17) is open for beta feedback, including setup and playback experiences.

Browser playback and DJ need access to your server, even on an offline LAN. Only the native client can save songs for disconnected listening. Locally cached downloads may be reclaimed by the OS. Native build and simulator checks do not substitute for physical device testing; physical iOS playback has not been verified for this release. Prebuilt distribution remains paused while third-party source and licensing obligations are reviewed.

[Report a problem](https://github.com/Noelka1234/yam/issues/new/choose) with your version, platform, steps and expected result. Keep real music, private addresses, setup keys and unredacted logs out of public reports.
