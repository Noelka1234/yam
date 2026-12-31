"""Repack the already verified source portrait directory into small offline ZIP chunks."""
import argparse
import io
import json
from pathlib import Path
import zipfile

from apps.server import portrait_archive


def build(source, destination):
    source, destination = Path(source), Path(destination)
    if destination.exists() or destination.is_symlink():
        raise ValueError("Destination must not exist")
    members = {}
    output = io.BytesIO()
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for path in sorted(p for p in source.rglob("*") if p.is_file()):
            name = path.relative_to(source).as_posix()
            if not portrait_archive.member_allowed(name):
                raise ValueError("Unexpected original source resource")
            blob = portrait_archive.read_regular(path, portrait_archive.MAX_MEMBER)
            members[name] = {"bytes": len(blob), "sha256": portrait_archive.digest(blob)}
            info = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, blob, compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)
    blob = output.getvalue()
    destination.mkdir(parents=True)
    (destination / "README.md").write_text(
        "# Included offline artist portraits\n\n"
        "The reviewed images and full per-image credits are stored in the indexed "
        "ZIP chunks in this folder. Yam verifies and prepares them automatically "
        "in a private temporary directory; no network, manual extraction or "
        "changes to your library are needed. Refer to docs/artist-portraits.md.\n\n"
        + (source / "README.md").read_text(encoding="utf-8").split("\n\n", 1)[1],
        encoding="utf-8")
    chunks = []
    for i, offset in enumerate(range(0, len(blob), portrait_archive.MAX_CHUNK)):
        part = blob[offset:offset + portrait_archive.MAX_CHUNK]
        name = f"chunk-{i:03}.bin"
        (destination / name).write_bytes(part)
        chunks.append({"file": name, "bytes": len(part), "sha256": portrait_archive.digest(part)})
    (destination / "INDEX.json").write_text(json.dumps({
        "version": 1, "bytes": len(blob), "sha256": portrait_archive.digest(blob),
        "chunks": chunks, "members": members,
    }, indent=2) + "\n", encoding="utf-8")
    # Verify the actual generated chunks against the original directory before
    # declaring the compact candidate complete.
    with portrait_archive.unpack(destination) as extracted:
        for name in members:
            if (Path(extracted) / name).read_bytes() != (source / name).read_bytes():
                raise ValueError("Packed bytes differ from reviewed source")
    for item in destination.iterdir():
        item.chmod(0o644)
    destination.chmod(0o755)
    print(f"{len(chunks)} chunks, {len(blob)} archive bytes, {len(members)} exact members")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source")
    parser.add_argument("destination")
    args = parser.parse_args()
    build(args.source, args.destination)
