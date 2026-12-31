"""Optional, local-only artist portrait manifest. No remote image fetching."""

import argparse
import hashlib
import json
import os
import re
import stat
import tempfile
from pathlib import Path

from .albums import key

MAX_IMAGE = 1024 * 1024
# Bound the installed metadata while allowing 1000 individually credited portraits.
MAX_MANIFEST = 4 * 1024 * 1024
FILENAME = re.compile(r"[a-f0-9]{64}\.(?:jpg|png|webp)")


def directory(data):
    return Path(data) / "artist-portraits"


def portrait_file(data, name):
    """Never return a path outside the portrait directory or a symlink."""
    if not FILENAME.fullmatch(name):
        return None
    folder = directory(data)
    path = folder / name
    try:
        if folder.is_symlink() or path.is_symlink() or not path.is_file():
            return None
        info = path.stat()
        if stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and 0 < info.st_size <= MAX_IMAGE:
            return path
    except OSError:
        pass
    return None


def asset_bytes(data, name):
    """Return bounded, content-verified image bytes; never return a raw path.

    This is a separate host-admin directory, not a network upload endpoint.
    Refuse both link files and digest/extension mismatches so the shared album
    artwork cache always identifies its actual content.
    """
    path = portrait_file(data, name)
    if path is None:
        return None
    try:
        # The file descriptor cannot follow a symlink if a local process swaps
        # the file in the gap between the check and open on Linux/Docker.
        flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
        if os.open in os.supports_dir_fd and hasattr(os, "O_DIRECTORY"):
            folder_fd = os.open(path.parent, flags | os.O_DIRECTORY)
            try:
                fd = os.open(name, flags, dir_fd=folder_fd)
            finally:
                os.close(folder_fd)
        else:
            fd = os.open(path, flags)
        with os.fdopen(fd, 'rb') as file:
            info = os.fstat(file.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_size > MAX_IMAGE:
                return None
            blob = file.read(MAX_IMAGE + 1)
        if 0 < len(blob) <= MAX_IMAGE and name == hashlib.sha256(blob).hexdigest() + "." + image_extension(blob):
            return blob
    except (OSError, ValueError):
        pass
    return None


def manifest(data, artist_names=None):
    """Read the local manifest; check only requested names when supplied.

    All normalized keys for those names are considered, preserving ambiguity
    detection. Unrequested portrait files incur no filesystem lookups.
    """
    requested = None if artist_names is None else {key(name) for name in artist_names}
    if requested == set():
        return {}
    path = directory(data) / "manifest.json"
    try:
        if directory(data).is_symlink() or path.is_symlink() or path.stat().st_size > MAX_MANIFEST:
            return {}
        raw = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(raw, dict):
            return {}
        result = {}
        ambiguous = set()
        for name, row in raw.items():
            if not isinstance(row, dict) or not name.strip():
                continue
            filename = row.get("file")
            k = key(name)
            if requested is not None and k not in requested:
                continue
            if not isinstance(filename, str) or not portrait_file(data, filename):
                continue
            if k in result and result[k]["file"] != filename:
                ambiguous.add(k)
            result[k] = row
        return {k: v for k, v in result.items() if k not in ambiguous}
    except (OSError, ValueError, UnicodeError):
        return {}


def bundled_data():
    """Immutable application resources, not the user's persistent data."""
    from .portrait_archive import local_data
    root = Path(__file__).resolve().parents[2] / "portrait-packs" / "bundled"
    return local_data(root)


def bundled_enabled():
    return os.getenv("YAM_BUNDLED_ARTIST_PORTRAITS", "1") != "0"


def catalogue_manifest(data, artist_names):
    """Local-only lookup. Bundled art supplies existing catalogue names only;
    valid administrator portraits take precedence and keep their own credits.
    """
    names = set(artist_names)
    local = manifest(data, names)
    if not bundled_enabled():
        return local
    missing = {name for name in names if key(name) not in local}
    root = bundled_data() if missing else None
    return {**(manifest(root, missing) if root is not None else {}), **local}


def catalogue_asset_bytes(data, name):
    """Serve locally installed or immutable bundled content through /api/art."""
    blob = asset_bytes(data, name)
    if blob is None and bundled_enabled():
        root = bundled_data()
        if root is not None:
            blob = asset_bytes(root, name)
    return blob


def get_art(manifest_rows, artist_names):
    return {name: manifest_rows[key(name)]["file"] for name in artist_names if key(name) in manifest_rows}


def get_credits(manifest_rows, artist_names):
    """Return only explicitly public, bounded credit strings, never paths.

    URLs are displayed as text by clients: no external request is implied.
    Local administrators must not put private information in credit fields.
    """
    result = {}
    for name in artist_names:
        row = manifest_rows.get(key(name))
        if not row:
            continue
        attribution = row.get("attribution")
        attribution = attribution if isinstance(attribution, dict) else {}
        values = {"title": attribution.get("title"), "creator": row.get("creator"),
                  "license": attribution.get("license") or row.get("license"),
                  "license_url": attribution.get("license_url") or row.get("license"),
                  "source": row.get("source"), "changes": attribution.get("changes")}
        public = {}
        for field, value in values.items():
            if not isinstance(value, str) or not value.strip() or len(value) > 1024:
                continue
            if field in ("source", "license_url") and not value.startswith("https://"):
                continue
            public[field] = value
        if public:
            result[name] = public
    return result


def image_extension(blob):
    if blob.startswith(b"\xff\xd8\xff"):
        return "jpg"
    if blob.startswith(b"\x89PNG\r\n\x1a\n"):
        return "png"
    if len(blob) >= 12 and blob[:4] == b"RIFF" and blob[8:12] == b"WEBP":
        return "webp"
    raise ValueError("Use a JPEG, PNG or WebP image")


def atomic_write(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        staging = Path(out.name)
        try:
            out.write(data)
            out.close()
            staging.replace(path)
        finally:
            staging.unlink(missing_ok=True)


def import_portrait(data, artist, source, *, creator="", license="", origin="", attribution=None):
    """Host-admin import only. Importing does not grant redistribution rights."""
    artist = " ".join(str(artist).split())
    if not artist or len(artist) > 200:
        raise ValueError("Enter an artist name (1–200 characters)")
    source = Path(source)
    if not source.is_file() or source.stat().st_size > MAX_IMAGE:
        raise ValueError("Choose a local image no larger than 1 MiB")
    with source.open("rb") as file:
        blob = file.read(MAX_IMAGE + 1)
    if not blob or len(blob) > MAX_IMAGE:
        raise ValueError("Choose a local image no larger than 1 MiB")
    filename = hashlib.sha256(blob).hexdigest() + "." + image_extension(blob)
    folder = directory(data)
    folder.mkdir(parents=True, exist_ok=True)
    if folder.is_symlink():
        raise ValueError("Portrait directory cannot be a symbolic link")
    path = folder / filename
    # Preserve the raw manifest when adding or replacing a single entry.
    # A missing or malformed photo must not delete unrelated mappings.
    manifest_path = folder / "manifest.json"
    if manifest_path.exists() or manifest_path.is_symlink():
        if manifest_path.is_symlink() or not manifest_path.is_file() or manifest_path.stat().st_size > MAX_MANIFEST:
            raise ValueError("Invalid portrait manifest; repair it before importing")
        rows = json.loads(manifest_path.read_text(encoding="utf-8"))
        if not isinstance(rows, dict):
            raise ValueError("Invalid portrait manifest; repair it before importing")
    else:
        rows = {}
    entries = [name for name in rows if key(name) == key(artist)]
    for name in entries:
        del rows[name]
    rows[key(artist)] = {"file": filename, "artist": artist, "creator": creator,
                         "license": license, "source": origin}
    if attribution is not None:
        rows[key(artist)]["attribution"] = attribution
    manifest_bytes = json.dumps(rows, ensure_ascii=False, indent=2).encode()
    if len(manifest_bytes) > MAX_MANIFEST:
        raise ValueError("Portrait manifest is full")
    atomic_write(path, blob)
    atomic_write(folder / "manifest.json", manifest_bytes)
    return filename


def main():
    parser = argparse.ArgumentParser(description="Import a local artist portrait")
    parser.add_argument("artist")
    parser.add_argument("image", type=Path)
    parser.add_argument("--creator", default="")
    parser.add_argument("--license", default="")
    parser.add_argument("--source", default="")
    args = parser.parse_args()
    print(import_portrait(Path(os.getenv("DATA_DIR", "data")), args.artist, args.image,
                          creator=args.creator, license=args.license, origin=args.source))


if __name__ == "__main__":
    main()
