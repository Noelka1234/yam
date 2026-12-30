# Offline artist portraits (review prototype)

Yam can display a portrait supplied by the administrator from a local JPEG, PNG,
or WebP file (at most 1 MiB). Unknown artists still show their stable initials.
No external music account, URL, image lookup, or network connection is needed.
The portrait belongs to the **artist name** as shown by Yam, not to an album.
For this prototype, use manually confirmed identities; names that denote more
than one real artist should not be used for automatic matching.

## Local host import

From the Yam source directory, with `DATA_DIR` set to the same persistent data
folder used by the server, run as the same operating-system user as Yam:

```sh
python -m apps.server.portraits "Example Artist" /path/to/portrait.jpg \
  --creator "Photographer Name" --license "CC BY 4.0" \
  --source "https://example.org/original-file"
```

Only local file contents are copied; the optional source string is attribution,
not a fetch target. The supplied credit strings are visible to signed-in Yam
users on the artist detail page; keep them public and avoid sensitive paths or
personal contact details. The original image and music library are left unchanged.
Use a reasonably small square (256–384 px) portrait, and remove unnecessary EXIF
from the input before importing. Imports of the same name replace that name's
mapping. Reload the library afterwards to see the image; older app versions
continue showing initials. The Android/iOS prototype uses the existing local
image cache, so previously loaded portraits can be viewed without a server
connection. Missing or invalid ones fall back gracefully.

For Docker, make the photo visible in the container (for example via a separate
read-only import bind mount); invoke `docker compose exec music python -m
apps.server.portraits "Example Artist" /imports/portrait.jpg` in the Compose
project. The photo and metadata will be in the existing data volume under
`artist-portraits/`, separate from track art. Back up that data directory the
same way as the rest of the Yam data. No browser upload API is introduced.

## Optional local portrait pack (review pilot)

A curated pack can be checked and imported without contacting any external service:

```sh
python -m scripts.install_artist_portrait_pack portrait-packs/pilot
DATA_DIR=/path/to/yam-data python -m scripts.install_artist_portrait_pack portrait-packs/pilot --install
```

Run the import on the host as Yam's operating-system user. It validates every
pack entry before writing and preserves existing recognized local-portrait
mappings. The review pilot is opt-in and not part of Docker's default install.
It contains eleven actual, individually reviewed photos at 256×256 px: Nas,
Kendrick Lamar, J. Cole, JAŸ-Z, John Legend, Drake, Future, Ariana Grande,
Kanye West, Kid Cudi and Nicki Minaj. It is not a 500-artist pack. These
images total about 110 KB. Name matching is exact after normalization; if
your library tags the artist as Jay-Z instead of JAŸ-Z, use the manual local
import to choose that verified artist explicitly. `portrait-packs/pilot/CREDITS.md` explains each image's source,
author, license, and transformations; full provenance remains in the manifest
and installed data. Artist detail pages display the photo credit, source, license and modifications
without contacting the source websites. Before public pack release, independently
review every image, artist identity, and applicable image/personality rights. This review only tests
manual, name-based mapping; a QID/MBID in the pack is audit metadata, not yet a
runtime music-library identity match.

## Scaling the optional portrait pack

A separately licensed, versioned pack could include a few hundred popular
artists. A 500-image pack at 20–60 KB/image is an estimated 10–30 MB. Choose
files from Wikimedia Commons with verified CC BY, CC BY-SA, CC0, or public-domain
status and review identity and non-copyright rights. A MusicBrainz artist ID and
Wikidata QID provide a better identity than a bare artist-name string; use exact
confirmed aliases and skip ambiguous names. See [Commons reuse guidance](https://commons.wikimedia.org/wiki/Commons:Reusing_content_outside_Wikimedia)
and [Commons machine-readable metadata](https://commons.wikimedia.org/wiki/Commons:Machine-readable_data).

Before distributing any pack, preserve the correct per-image creator, title,
source, license URL and modification notes (including crop/recompression),
maintain in-app credits and notices, honor share-alike where required,
and avoid suggesting artist endorsement. Images are not automatically MIT
licensed along with Yam's code. Do not copy arbitrary photos, album artwork, or artwork from subscription
services, and do not infer identity based on name similarity alone. The pilot
contains only its explicitly listed Commons images; user-provided files remain
private to the user's deployment and are never automatically redistributed.
