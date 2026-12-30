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
not a fetch target. The original image and music library are left unchanged.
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

## Optional public portrait pack (not shipped)

A separately licensed, versioned pack could include a few hundred popular
artists. A 500-image pack at 20–60 KB/image is an estimated 10–30 MB. Choose
files from Wikimedia Commons with verified CC BY, CC BY-SA, CC0, or public-domain
status and review identity and non-copyright rights. A MusicBrainz artist ID and
Wikidata QID provide a better identity than a bare artist-name string; use exact
confirmed aliases and skip ambiguous names. See [Commons reuse guidance](https://commons.wikimedia.org/wiki/Commons:Reusing_content_outside_Wikimedia)
and [Commons machine-readable metadata](https://commons.wikimedia.org/wiki/Commons:Machine-readable_data).

Before distributing any pack, preserve the correct per-image creator, title,
source, license URL and modification notes (including crop/recompression),
maintain a local credits screen and notices, honor share-alike where required,
and avoid suggesting artist endorsement. Images are not automatically MIT
licensed along with Yam's code. This review does not bundle any real portraits
or authorize redistribution of user-provided files.
