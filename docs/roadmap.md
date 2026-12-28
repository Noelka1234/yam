# Yam roadmap

Yam is a source beta for people who already have a music collection. The next milestone is a reliable first listen on a home server and a clear way to help improve it.

| Priority | What people should be able to do | Evidence to collect |
| --- | --- | --- |
| First listen | Choose the right version, try the demo, install on Linux or a NAS and play one track without exposing a server | A fresh tester follows the guide unaided, including a busy port and a headless host. A restart retains the profile and playlist. |
| First contribution | Reproduce an issue without sharing a personal library and submit a focused fix | A new contributor runs a targeted test and a reviewer can reproduce the improvement. Start with [starter issues](https://github.com/Noelka1234/yam/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22). |
| Library fidelity and accessibility | See the right artwork and tags, navigate by keyboard and hear useful playback values with a screen reader | Small synthetic metadata fixtures and browser checks, backed by an assistive technology retest. |
| Listening away from home | Understand which features need the server and recover from interrupted downloads | A downloaded track survives a failed update and a missing cover can recover. Verify offline playback on hardware before expanding device claims. |

## Release boundaries

- Preserve Transparent, read-only media, local analysis and playback without an internet connection. Streaming still needs a route to the server.
- Test both first install and a backed-up upgrade, including rollback instructions, before recommending another release. Distinguish published tags from features on main.
- Keep image and mobile distribution paused until platform testing, [third-party review](../THIRD_PARTY_NOTICES.md) and [container distribution requirements](container-distribution.md) are complete and publication is approved.
- Defer feature expansion while maintainers have unresolved data-loss, playback, setup or first-contribution blockers.

Use the [contribution guide](../CONTRIBUTING.md) to try a small change or verify a report. Priorities can change with reproducible feedback.
