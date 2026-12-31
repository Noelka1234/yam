# Offline artist portraits

## Included library

Yam ships a reviewed, offline portrait library under `portrait-packs/bundled/`.
On a source or Docker installation, the server verifies the immutable local ZIP
chunks and their SHA-256 index, then prepares a private process-owned temporary
directory automatically. It serves content-verified images through its
authenticated artwork endpoint. The expanded bundle is bounded to 64 MiB,
and unsafe or damaged archives fail closed to initials/local administrator
photos. It is not written to the user's data volume; normal process shutdown
cleans up the temporary cache. The existing read-only container filesystem
and writable /tmp work unchanged. No installation step, outgoing connection, or catalogue creation
is involved. Valid administrator-imported portraits and their credits take
precedence; unmatched names retain their initials. To disable only the bundled
portraits, set `YAM_BUNDLED_ARTIST_PORTRAITS=0` in the server environment (or
Compose service environment). Local imports and the separate pilot installer
continue to work. The bundled core and Hungarian regional sources retain
separate per-image credits, original manifests and acquisition reviews. They
are licensed individually, not under Yam's MIT code license. The server does
not follow credit URLs.

The local-only maintainer command
`python -m scripts.bundle_artist_portraits /path/to/verified/extracted-bundle /path/to/new-output`
creates a fresh source-ready directory. It verifies both packs and renders
content-hashed filenames without downloading or writing to server data. Review
the complete output, then run
`python -m scripts.pack_bundled_portraits /path/to/new-output /path/to/compact-output`.
This deterministically creates the indexed, at-most-256-KiB binary chunks and
verifies that every expanded byte matches. Replace `portrait-packs/bundled/`
with the compact output in a dedicated asset commit; never overwrite a user's
persistent imports. To inspect the exact standalone documentation, manifests,
and photo credits outside Yam, concatenate the numbered chunks in sequence
into a ZIP and compare the resulting SHA-256 with `INDEX.json`. This is only
for maintainer/audit use; installation requires no manual extraction.

## Administrator imports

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
your library tags the artist as Jay-Z instead of JAŸ-Z, the larger reviewed
pack can include separately verified spelling aliases; the original pilot
still uses exact manifest names. You can also use manual local import. `portrait-packs/pilot/CREDITS.md` explains each image's source,
author, license, and transformations; full provenance remains in the manifest
and installed data. Artist detail pages display the photo credit, source, license and modifications
without contacting the source websites. Before public pack release, independently
review every image, artist identity, and applicable image/personality rights. This review only tests
manual, name-based mapping; a QID/MBID in the pack is audit metadata, not yet a
runtime music-library identity match.

## Optional larger portrait packs (up to 1,000 core + 50 regional artists)

The repository includes the individually credited pilot and tooling for larger
separately licensed, versioned offline packs. Use the actual verified count in
each bundle README, not the target as a claim of coverage. Only choose
files from Wikimedia Commons with verified CC BY, CC BY-SA, CC0, or public-domain
status and review identity and non-copyright rights. A MusicBrainz artist ID and
Wikidata QID provide a better identity than a bare artist-name string; use exact
confirmed aliases and skip ambiguous names. See [Commons reuse guidance](https://commons.wikimedia.org/wiki/Commons:Reusing_content_outside_Wikimedia)
and [Commons machine-readable metadata](https://commons.wikimedia.org/wiki/Commons:Machine-readable_data).

Before distributing any pack, preserve the correct per-image creator, title,
source, license URL and modification notes (including crop/recompression),
maintain in-app credits and notices, honor share-alike where required,
retain original EXIF Artist/Copyright notice fields in each converted image while
stripping unrelated camera, location and other metadata,
and avoid suggesting artist endorsement. Images are not automatically MIT
licensed along with Yam's code. Do not copy arbitrary photos, album artwork, or artwork from subscription
services, and do not infer identity based on name similarity alone. The pilot
contains only its explicitly listed Commons images; user-provided files remain
private to the user's deployment and are never automatically redistributed.

### Building a larger pack (maintainers only)

The `portrait-packs/candidates/ranking-2026-12-31.json` snapshot contains **1,000
candidate identities**, not a 1,000-photo release. Its transparent popularity
proxy is the count of Wikimedia language/project sitelinks on Wikidata, filtered
for direct music occupations or musical groups with a MusicBrainz artist ID.
It is neither the Spotify popularity chart nor a claim of genre balance. Some
entries may be historical, only incidentally musicians, or not have usable photos;
exclude them rather than claim full coverage. The source query, scores, QIDs,
rank and snapshot date are recorded in the JSON file. To include a music-library
favorite omitted by that proxy, collect a separate JSON list passed as
`--editorial-supplement`, e.g. `[{"wikidata":"Q123","reason":"Exact artist
identity reviewed for editorial coverage"}]` (placeholder). Such candidates
record a null rank rather than invent a popularity score and are reviewed
under identical source/identity/rights rules.

The follow-up `ranking-recording-2026-12-31.json` snapshot contains 2,500
candidate identities with the same direct occupation/group and MusicBrainz
requirements, plus an existing Commons image (P18) and Spotify artist identifier
(P1902, identity only). It prioritizes real recording artists and allows room
for exclusions. This is still a Wikimedia sitelink ranking: no Spotify listening
data were fetched and actors or other incidental recording artists may remain.
Generate a fresh snapshot with `rank --recording-artists --count 2500`. Keep
each source ranking snapshot and collect only unreviewed candidates; new records
bind their rank to the SHA-256 of the precise canonical JSON ranking snapshot.
The final pack remains capped at 1,000 verified images, not 2,500.

A separate open-data listener-popularity reference, `listenbrainz-top1000-2025.json`,
records the actual sitewide [ListenBrainz artist statistics API](https://listenbrainz.readthedocs.io/en/latest/users/api/statistics.html)
response for calendar year 2025, retrieved December 31, 2026. ListenBrainz states
its listening data and text are published under [CC0](https://listenbrainz.org/data/).
The 1,000 chart rows are community listening counts, not a Spotify or universal
world ranking; 976 rows have a MusicBrainz artist ID. Use this as a listening-based
priority reference to complement notability and documented regional/genre coverage.
The maintainer-only resolver matches exact MusicBrainz IDs to unique Wikidata items,
serially in batches of twenty and with cached progress. Rows without IDs, missing
matches or multiple identities remain unresolved; none becomes an approved photo.
Do not run it concurrently with the Wikimedia image collector.

```sh
python -m scripts.resolve_portrait_popularity portrait-packs/candidates/listenbrainz-top1000-2025.json /tmp/yam-portraits/listenbrainz-resolved.json --contact https://github.com/Noelka1234/yam --first 1 --last 200
```

Use the unique returned QIDs to prioritize existing ranked rows or to create an
explicit editorial supplement, retaining chart rank and aggregate source evidence.
The snapshot contains no personal listening histories or runtime API instructions.

Pack acquisition is a separate, explicit maintainer operation; Yam never queries
Wikimedia at runtime. Install the development requirements (including Pillow)
with `python -m pip install -r requirements-dev.txt` in a maintainer environment.
Pillow is used only for preparing and verifying portraits, never for Yam playback
or its runtime container. Then:

```sh
python -m scripts.prepare_artist_portrait_pack rank /tmp/yam-portraits --contact https://github.com/Noelka1234/yam
# Or copy the committed ranking snapshot to /tmp/yam-portraits/ranking.json.
python -m scripts.prepare_artist_portrait_pack collect /tmp/yam-portraits --first 1 --last 1000 --contact https://github.com/Noelka1234/yam --delay 1.2
```

The collector serially queries Wikidata/Commons, checks source hosts, metadata,
creator, license URL and file bounds, then saves candidates and explicit rejection
reasons. It uses API etiquette, caching, batching and waits on server requests to
slow down. Do not circumvent refusal or throttling. Its allowed automatic
candidate licenses are the exact CC BY, CC BY-SA or CC0 variants in the installer.
The exact CC BY 2.0 Korea port is allowed because its [official legalcode, section 3](https://creativecommons.org/licenses/by/2.0/kr/legalcode), grants worldwide redistribution and adaptations; preserve the exact Korean port URL and credit. As before, public-domain status is accepted only with an independently reviewed rights basis. For public-domain images, the Commons metadata must explicitly mark the work
not copyrighted before it is considered, and the reviewer must record a specific
independent public-domain basis (including relevant origin and US status) in
`public_domain_basis`. If the basis is doubtful, skip the image. Never treat a
public-domain marking as a worldwide license guarantee. US government work status
alone is not enough for this internationally redistributable pack. The collector does not approve any image. A JSON list of existing candidate
QIDs passed with `--priority` collects selected artists first without changing
the ranking. The documented Commons `personality` restriction keyword remains
visible and requires context review; other restrictions and deletion warnings
are rejected. An explicit one-time `--retry-restrictions` after an updated
metadata parser can revisit prior restriction rejections, and `--retry-licenses`
can explicitly revisit old license metadata rejections after a parser correction.
If the exact Wikidata item lacks an English label, its linked English
Wikipedia article title is an identity hint; a valid unique MusicBrainz ID
is still required, and exact library name must be reviewed. `--retry-identities`
can revisit missing-label rejects once after this parser correction.
When multiple MusicBrainz IDs are genuinely linked to one Wikidata item, an
explicit `--identity-map` may select the primary verified ID with the exact current
Wikidata label and `https://musicbrainz.org/artist/<id>` source. An ID that is not
actually linked, or an exact label mismatch, remains withheld.
Rejection history is retained; do not loop these options. If the primary P18
file cannot be safely distributed or depicts a stage rather than the artist,
use `--alternate-map alternates.json` containing an exact QID-to-`File:`-title
map of alternate Commons photos found via source review. It applies the same
checks and stores prior metadata and images for audit. The proposed alternate
still needs its own review, and any previously approved source must not be
replaced in a reviewed pack without rebuilding and validating the new manifest.

Review every candidate's original Commons page, creator/license, filename,
actual subject and MusicBrainz identity, any other applicable rights, and the
proposed crop. Exclude non-musicians, ambiguous people or bands, portraits that
misidentify the artist, uncertain provenance, and additional rights restrictions
unless separately resolved. Never imply endorsement. For same-name artists,
manual administrator review remains necessary; no online identity resolver is
introduced. A local review JSON has the following structure (placeholder values):

```json
{"approved": [{"wikidata":"Q123", "metadata_sha256":"<candidate digest>",
 "image_sha256":"<photo digest>", "reviewed":"2026-12-31",
 "identity_confirmed":true, "license_confirmed":true,
 "noncopyright_rights_reviewed":true, "crop":[0,0,320,320],
 "review_note":"<specific evidence from actual review>"}]}
```

Set `artist` only if a different exact local-library name has been verified for
that artist. `additional_credit` may append a specific credit line shown on the
Commons page (for example the photographer and publication), without replacing
the original API credit. `crop` is x, y, width, height on the orientation-corrected candidate. For
wide group photographs, explicitly review `"fit":"contain"` instead of `crop`;
this preserves the entire image in a neutral square without losing members.
If a full group is recognizable but a presenter or empty space must be excluded,
use `"fit":"group-crop"` with an explicitly reviewed rectangle `[x,y,w,h]` and
then the entire selected group is inset into the square. Do not remove any source
copyright notice. The collector may request one wider thumbnail (up to 1200px)
when a 500px wide panorama is too short and the exact original has adequate
resolution; source title and Commons file hash must remain the same.
Never generate blanket approvals. The builder requires each image and metadata
hash to match its approval, converts to 256 px square WebP, emits per-image
attribution and modification notices, and refuses duplicate names or identities.
`ACQUISITION-REVIEW.json` preserves the reviewed metadata, source-image hash,
approval and final asset hash for new portraits (the original pilot already
has individual provenance in its manifest); no raw or unreviewed images are
included.
The existing pilot can be incorporated without modifying any of its images:

```sh
python -m scripts.prepare_artist_portrait_pack build /tmp/yam-portraits approved.json reviewed-pack --pilot portrait-packs/pilot
python -m scripts.install_artist_portrait_pack reviewed-pack
DATA_DIR=/path/to/yam-data python -m scripts.install_artist_portrait_pack reviewed-pack --install
```

Use the installer with Yam stopped (to avoid competing administrator writes).
It verifies all rows and bytes before publishing the local manifest, preserves
existing names, and accepts up to 1,000 images / 64 MiB total. A reviewed output
pack can be distributed separately from the MIT app only after a final audit,
including CREDITS.md and all per-image licenses; report actual coverage and size.
Unreviewed candidate files must remain out of the app and any distributed pack.

Explicit alias lists are optional (up to four precise reviewed aliases per artist),
with the exact MusicBrainz identity's aliases page or artist profile (for its
verified canonical/legal name or specific recording credit) as provenance. No accent-stripping
or fuzzy matching. Example: the existing JAŸ-Z portrait can match the separately
verified Jay-Z and JAY Z credits. Existing administrator overrides are preserved.
The allowed license list also includes CC BY-SA 3.0 Netherlands, whose official
legalcode section 3 grants worldwide reuse rights; the exact jurisdiction-specific
license link is retained rather than relabeling it as the unported license.

When Wikidata links several legitimate MusicBrainz stage identities for the
same performer, `--identity-map` permits a reviewer to select an exact linked
MBID for the exact artist name, citing the MusicBrainz artist page. Unrelated or
unlinked identifiers are rejected; the original linked MBIDs and selection
remain in the acquisition audit. This does not resolve an ambiguous name or file.

### Regional supplements

A reviewed regional collection, such as a Hungarian music portrait pack, can
contain up to 50 additional artists, independently of the 1,000-photo core
limit. Neither target is a claim of completed coverage. Put both reviewed
directories in the same offline bundle, for example `core/` and `hungary/`;
then verify or install both with one command:

```sh
python -m scripts.install_artist_portrait_pack core --supplement hungary
DATA_DIR=/path/to/yam-data python -m scripts.install_artist_portrait_pack core --supplement hungary --install
```

All files of both collections are checked before the installation starts,
and duplicate artist names/aliases, IDs or portrait hashes across collections
are rejected rather than counted twice. Existing administrator portraits
are still preserved. The regional candidate list is a chart-backed proxy
and not an official combined popularity ranking; missing or uncertain
artist photographs retain the offline fallback. The original 50-chart roster and
its exact verified/missing coverage remain in `hungarian-artists-50-2026-12-31.json`
and `hungarian-coverage-2026-12-31.json`. The separate
`hungarian-editorial-extras-2026-12-31.json` contains additional widely recognized
Hungarian recording acts across earlier generations. These may fill the regional
pack up to 50 only after full review; report the original chart matches and
editorial additions separately. Never claim an editorial addition was an original
chart match or count an artist twice across the core and regional pack.
For Hungarian regional artists with no direct English label or article, the
collector may use the exact linked Hungarian Wikipedia article title; the
linked MusicBrainz identity and file must still be unique and reviewed.

Maintainers can create a reproducible downloadable bundle after both packs
have been individually reviewed and built:

```sh
python -m scripts.prepare_artist_portrait_pack archive reviewed-core yam-portraits.zip --supplement reviewed-hungary --regional-chart-roster portrait-packs/candidates/hungarian-artists-50-2026-12-31.json
```

This validates the acquisition audit against each reviewed image, refuses
unexpected files (such as raw/unreviewed downloads), verifies both packs
and the archive's CRCs, and writes the actual image counts and offline
installation instructions in the bundle README. Omit `--supplement` for a
core-only archive.

### Docker import of an offline bundle

The importer lives in `apps.server.portrait_pack` and is included in new
compatible Yam server images. Existing source-folder command
`python -m scripts.install_artist_portrait_pack` remains supported.
No network access or registry download is required for importing into an
already-built compatible image.

Extract the archive into a directory containing `core/` and optionally
`hungary/`. In the Compose project, stop only the Yam service, then run a
one-off container with the **same existing persistent data volume** and a
read-only bind mount of the extracted pack:

```sh
docker compose stop music
docker compose run --rm --no-deps --pull never -v /absolute/path/to/extracted-bundle:/imports:ro music python -m apps.server.portrait_pack /imports/core --supplement /imports/hungary --install
docker compose start music
```

Omit `--supplement /imports/hungary` for a core-only archive. Older images
without the importer module need an update to a reviewed compatible release
first. Do not remove the data volume, change the ownership of a media
library, or use `docker compose down -v`. The music mount remains read-only.

The importer also recognizes exact generic CC BY and CC BY-SA 1.0 and 2.5
licenses, whose official Creative Commons legalcode section 3 grants worldwide
reuse and adaptation. Preserve that exact source license and attribution.
This does not permit a different jurisdiction-specific license, Creative
Commons NC/ND, an unverified upload, or a claim that bypasses review.

Examples of explicit source-verified spellings in the expanded snapshot:
Beyonce/Beyoncé and credited Knowles variants, J Cole/J.Cole, Dr Dre/Dr.Dre,
B.B. King and P!nk. The BLACKPINK solo performer uses the distinctive
recording credit LISA of BLACKPINK and the exact legal-name spellings shown in
her MusicBrainz identity; generic Lisa is not automatically mapped.
