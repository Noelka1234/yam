# Included offline artist portraits

The reviewed images and full per-image credits are stored in the indexed ZIP chunks in this folder. Yam verifies and prepares them automatically in a private temporary directory; no network, manual extraction or changes to your library are needed. Refer to docs/artist-portraits.md.

Yam includes 1050 independently reviewed portraits (1000 global, 50 Hungarian), serving 1093 exact normalized names and reviewed aliases. They are used automatically in source and Docker installs: no download, import command, or internet connection is needed. Administrator-imported photos take precedence; unmatched names retain initials.

316 global portraits exactly match MusicBrainz identities in the committed 2025 ListenBrainz community chart snapshot; remaining portraits are notability/editorial selections. This is not a Spotify top-1000 ranking. 15 Hungarian portraits match the original chart-backed roster, with 35 additional verified established artists. See REGIONAL-COVERAGE.json.

Each photo has its own license and credit, recorded in core/ and hungary/ CREDITS.md, source manifests, and acquisition reviews. Content-hashed WebP files are kept under artist-portraits/. These are contextual artist identification assets, not an endorsement, and are not licensed under Yam's MIT code license.

STANDALONE-ARCHIVE-README.md preserves the original ZIP instructions for optional manual installation of that separately extracted archive; those commands are not needed for this bundled source layout. See docs/artist-portraits.md for customization and opt-out.
