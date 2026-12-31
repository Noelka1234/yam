"""Generate an immutable, local-only source bundle from a verified archive extraction."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from apps.server import portrait_pack, portraits


def build(source, destination):
    source, destination = Path(source), Path(destination)
    if destination.exists() or destination.is_symlink():
        raise ValueError("Bundle destination must not exist")
    core, regional = source / "core", source / "hungary"
    entries = portrait_pack.verify_bundle(core, regional)
    # Build away from the destination, publish only after verifying all bytes.
    destination.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=destination.parent) as temp:
        stage = Path(temp) / "bundle"
        stage.mkdir()
        installed, skipped = portrait_pack.install(core, stage, regional)
        if skipped or not installed:
            raise ValueError("Unexpected overlap or empty pack")
        for group in ("core", "hungary"):
            target = stage / group
            target.mkdir()
            for filename in ("manifest.json", "CREDITS.md", "ACQUISITION-REVIEW.json"):
                blob = portrait_pack.bounded_pack_file(source / group / filename, 16 * 1024 * 1024)
                (target / filename).write_bytes(blob)
        # Keep the original ZIP instructions byte-for-byte, but they describe
        # the standalone layout (original filenames), not this shipped layout.
        (stage / "STANDALONE-ARCHIVE-README.md").write_bytes(
            portrait_pack.bounded_pack_file(source / "README.md", 1024 * 1024))
        (stage / "REGIONAL-COVERAGE.json").write_bytes(
            portrait_pack.bounded_pack_file(source / "REGIONAL-COVERAGE.json", 1024 * 1024))
        rows = portraits.manifest(stage)
        if len(rows) != len(installed) or any(
            portraits.asset_bytes(stage, row["file"]) is None for row in rows.values()
        ):
            raise ValueError("Bundled content integrity verification failed")
        core_entries = portrait_pack.verify(core)
        regional_entries = portrait_pack.verify(regional)
        counts = {"version": 1, "portraits": len(entries), "core": len(core_entries),
                  "hungary": len(regional_entries), "names": len(rows)}
        (stage / "BUNDLE.json").write_text(json.dumps(counts, indent=2) + "\n")
        # Use the committed chart identity snapshot; never claim an exact
        # platform ranking merely from matching names or notable artists.
        ranking = Path(__file__).resolve().parents[1] / "portrait-packs/candidates/listenbrainz-top1000-2025.json"
        chart = json.loads(ranking.read_text(encoding="utf-8"))["payload"]["artists"]
        matched = len({row["artist_mbid"] for row in chart} &
                      {row["musicbrainz"] for row, _ in core_entries})
        coverage = json.loads((stage / "REGIONAL-COVERAGE.json").read_text(encoding="utf-8"))
        (stage / "README.md").write_text(
            "# Included offline artist portraits\n\n"
            f"Yam includes {counts['portraits']} independently reviewed portraits "
            f"({counts['core']} global, {counts['hungary']} Hungarian), serving "
            f"{counts['names']} exact normalized names and reviewed aliases. "
            "They are used automatically in source and Docker installs: no "
            "download, import command, or internet connection is needed. "
            "Administrator-imported photos take precedence; unmatched names retain initials.\n\n"
            f"{matched} global portraits exactly match MusicBrainz identities in the "
            "committed 2025 ListenBrainz community chart snapshot; remaining "
            "portraits are notability/editorial selections. This is not a "
            "Spotify top-1000 ranking. "
            f"{len(coverage['original_chart_verified'])} Hungarian portraits match the original "
            f"chart-backed roster, with {len(coverage['editorial_additional_verified'])} "
            "additional verified established artists. See REGIONAL-COVERAGE.json.\n\n"
            "Each photo has its own license and credit, recorded in core/ and hungary/ "
            "CREDITS.md, source manifests, and acquisition reviews. Content-hashed WebP "
            "files are kept under artist-portraits/. These are contextual artist "
            "identification assets, not an endorsement, and are not licensed under "
            "Yam's MIT code license.\n\n"
            "STANDALONE-ARCHIVE-README.md preserves the original ZIP instructions "
            "for optional manual installation of that separately extracted archive; "
            "those commands are not needed for this bundled source layout. "
            "See docs/artist-portraits.md for customization and opt-out.\n",
            encoding="utf-8")
        # Unlike private server data, this directory contains public release
        # assets. A source build copies the original permissions into a root-
        # owned image; the container's unprivileged listener must read them.
        for item in stage.rglob("*"):
            item.chmod(0o755 if item.is_dir() else 0o644)
        stage.chmod(0o755)
        stage.rename(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source")
    parser.add_argument("destination")
    args = parser.parse_args()
    build(args.source, args.destination)
