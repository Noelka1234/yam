# Third-party notices and release checklist

Yam's original repository code is provided under the MIT license. This does
not change the licenses of independently developed components or rights in
media files, trademarks, fonts, or artwork.

## Components and sources

- **FFmpeg**: The container installs Debian's FFmpeg package and the server
  invokes FFmpeg and FFprobe as separate executables for scanning, artwork,
  lyrics and audio conversion. FFmpeg licensing depends on the
  enabled build components. See [FFmpeg licensing and legal
  considerations](https://ffmpeg.org/legal.html). Check the exact distributed
  Debian build and preserve its copyright and license files; arrange access
  to matching source and any required build information before distributing
  binaries or images.
- **Flutter Material UI and mobile plugins**: The Flutter client uses
  dependencies pinned by `apps/mobile/pubspec.lock`. Material UI and Cupertino
  UI are published under BSD-3-Clause ([Material UI license](https://pub.dev/packages/material_ui/license),
  [Cupertino UI license](https://pub.dev/packages/cupertino_ui/license)).
  The mobile Settings "Open-source licenses" page displays package notices
  registered with Flutter's license registry. Check the final release bundle
  for complete notices, including transitive native dependencies and icons.
- **Python and platform dependencies**: The server also distributes aiohttp,
  NumPy and their dependencies. Preserve the versions' copyright and license
  notices, together with the Python/Debian base image notices. Review the
  complete installed image, not just the direct requirements.

## Optional artist portrait pilot

The optional `portrait-packs/pilot/` files have their own image-specific
licenses, not the MIT license for Yam's code. See [the portrait credits](portrait-packs/pilot/CREDITS.md)
and [machine-readable attribution manifest](portrait-packs/pilot/manifest.json)
for each creator, license, source URL and modification note. The pack remains
opt-in and is not included in the Docker image or automatically installed.
Independently review each image, identity and applicable image/personality
rights before distributing a public pack; no artist endorsement is implied.

## Before publishing binary releases

See [the container distribution checklist](docs/container-distribution.md) for
details on collecting exact source and license information for a public image.

1. Produce a dependency and license inventory for each final APK, iOS build
   and Docker image; record exact versions and retain license texts and
   required notices.
2. Review GPL/LGPL obligations and the method for providing complete
   corresponding source for covered components. Review applicable codec
   patents and distribution obligations with qualified advice where needed.
   Do not assume that an open-source repository is itself proof of compliance.
3. Clear the proposed product name and logo in the relevant markets, including
   potentially confusing software and audio-related marks. A name search is
   not a legal clearance opinion.
4. Use original or appropriately licensed artwork, icons and demo media. Do
   not imply endorsement or affiliation with Apple, Spotify, or another
   service. The Transparent theme is Yam's independent UI treatment.
5. Users are responsible for rights to music, artwork and lyrics they add or
   distribute. No third-party catalogue, downloader, or music license is
   included. Keep publicly distributed demos synthetic or expressly licensed.

This checklist is a starting point for release preparation, not a complete
license-compliance report or legal opinion.
