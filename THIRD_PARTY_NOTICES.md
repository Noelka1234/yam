# Third-party notices and release checklist

Yam's original repository code is provided under the MIT license. This does
not change the licenses of independently developed components or rights in
media files, trademarks, fonts, or artwork.

## Components and sources

- **Mutagen** (version pinned in `requirements.txt`): GPL version 2 or later.
  See [upstream documentation](https://mutagen.readthedocs.io/en/latest/) and
  [upstream source](https://github.com/quodlibet/mutagen). Yam imports Mutagen
  in its Python scanner. Review the applicable GPL obligations of the
  distributed server as a whole; the repository's MIT notice alone is not
  sufficient to make that determination.
- **FFmpeg**: The container installs Debian's FFmpeg package and the server
  invokes it as a separate executable. FFmpeg licensing depends on the
  enabled build components. See [FFmpeg licensing and legal
  considerations](https://ffmpeg.org/legal.html). Check the exact distributed
  Debian build and preserve its copyright and license files; arrange access
  to matching source and any required build information before distributing
  binaries or images.
- **Flutter Material UI and mobile plugins**: The Flutter client uses
  dependencies pinned by `apps/mobile/pubspec.lock`. Material UI is published
  under BSD-3-Clause ([upstream license](https://pub.dev/packages/material_ui/license)).
  The mobile Settings "Open-source licenses" page displays package notices
  registered with Flutter's license registry. Check the final release bundle
  for complete notices, including transitive native dependencies and icons.
- **Python and platform dependencies**: The server also distributes aiohttp,
  NumPy and their dependencies. Preserve the versions' copyright and license
  notices, together with the Python/Debian base image notices. Review the
  complete installed image, not just the direct requirements.

## Before publishing binary releases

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
