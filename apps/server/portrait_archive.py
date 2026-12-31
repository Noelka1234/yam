"""Bounded verified local archive for the immutable shipped portrait resources.

No network, no administrator-data writes, no extraction of arbitrary paths.
The verified cache is private to this process and cleaned up when it exits.
"""
from functools import lru_cache
import hashlib
import io
import json
from pathlib import Path
import re
import stat
import tempfile
import threading
import zipfile
import zlib

MAX_CHUNK = 256 * 1024
MAX_ARCHIVE = 32 * 1024 * 1024
MAX_EXPANDED = 64 * 1024 * 1024
MAX_MEMBER = 8 * 1024 * 1024
MAX_INDEX = 512 * 1024
MAX_MEMBERS = 1200
HEX = re.compile(r"[0-9a-f]{64}")
PHOTO = re.compile(r"artist-portraits/[0-9a-f]{64}\.webp")
META = {
    "BUNDLE.json", "README.md", "STANDALONE-ARCHIVE-README.md", "REGIONAL-COVERAGE.json",
    "artist-portraits/manifest.json",
    *(f"{group}/{name}" for group in ("core", "hungary")
      for name in ("ACQUISITION-REVIEW.json", "CREDITS.md", "manifest.json")),
}
_LOCK = threading.Lock()


def digest(blob):
    return hashlib.sha256(blob).hexdigest()


def read_regular(path, limit):
    """Read only bounded, regular, unlinked resources from local source tree."""
    import os
    path = Path(path)
    if path.parent.is_symlink() or path.is_symlink():
        raise ValueError("Unsafe bundled archive resource")
    with os.fdopen(os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) |
                           getattr(os, "O_NONBLOCK", 0)), "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or not 0 < info.st_size <= limit:
            raise ValueError("Invalid bundled archive resource")
        blob = stream.read(limit + 1)
    if not 0 < len(blob) <= limit:
        raise ValueError("Oversized bundled archive resource")
    return blob


def member_allowed(name):
    return isinstance(name, str) and (name in META or PHOTO.fullmatch(name) is not None)


def declared(row, max_size):
    return (isinstance(row, dict) and type(row.get("bytes")) is int
            and 0 < row["bytes"] <= max_size and isinstance(row.get("sha256"), str)
            and HEX.fullmatch(row["sha256"]) is not None)


def unpack(root):
    """Return a live TemporaryDirectory or raise; no partial cache is published."""
    root = Path(root)
    if root.is_symlink():
        raise ValueError("Unsafe bundled archive directory")
    index = json.loads(read_regular(root / "INDEX.json", MAX_INDEX))
    if not isinstance(index, dict) or index.get("version") != 1:
        raise ValueError("Unsupported bundled archive index")
    chunks, members = index.get("chunks"), index.get("members")
    if (not isinstance(chunks, list) or not 1 <= len(chunks) <= MAX_ARCHIVE // MAX_CHUNK + 1
            or not isinstance(members, dict) or not 1 <= len(members) <= MAX_MEMBERS
            or not declared(index, MAX_ARCHIVE)):
        raise ValueError("Invalid bundled archive bounds")
    if any(not declared(row, MAX_CHUNK) or row.get("file") != f"chunk-{i:03}.bin"
           for i, row in enumerate(chunks)):
        raise ValueError("Invalid bundled chunk list")
    if sum(row["bytes"] for row in chunks) != index["bytes"]:
        raise ValueError("Bundled archive length mismatch")
    if any(not member_allowed(name) or not declared(row, MAX_MEMBER)
           for name, row in members.items()) or set(META) - set(members):
        raise ValueError("Invalid bundled archive member list")
    if sum(row["bytes"] for row in members.values()) > MAX_EXPANDED:
        raise ValueError("Bundled archive expansion exceeds limit")
    if {p.name for p in root.iterdir()} != {"INDEX.json", "README.md", *(r["file"] for r in chunks)}:
        raise ValueError("Unexpected bundled archive file")
    assembled = io.BytesIO()
    for row in chunks:
        blob = read_regular(root / row["file"], MAX_CHUNK)
        if len(blob) != row["bytes"] or digest(blob) != row["sha256"]:
            raise ValueError("Bundled chunk hash mismatch")
        assembled.write(blob)
    if digest(assembled.getbuffer()) != index["sha256"]:
        raise ValueError("Bundled archive hash mismatch")
    cache = tempfile.TemporaryDirectory(prefix="yam-portrait-cache-")
    try:
        with zipfile.ZipFile(assembled) as archive:
            infos = archive.infolist()
            if len(infos) != len(members) or {i.filename for i in infos} != set(members):
                raise ValueError("Unexpected or duplicate archive member")
            for info in infos:
                name = info.filename
                row = members[name]
                mode = info.external_attr >> 16
                if (not member_allowed(name) or info.is_dir() or stat.S_ISLNK(mode)
                        or info.file_size != row["bytes"] or info.flag_bits & 1
                        or info.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)):
                    raise ValueError("Unsafe bundled archive member")
                # The declared expanded size is bounded before any decompression.
                with archive.open(info) as member:
                    blob = member.read(row["bytes"] + 1)
                if len(blob) != row["bytes"] or digest(blob) != row["sha256"]:
                    raise ValueError("Bundled member hash mismatch")
                if PHOTO.fullmatch(name) and (
                    Path(name).stem != row["sha256"] or blob[:4] != b"RIFF" or blob[8:12] != b"WEBP"
                ):
                    raise ValueError("Bundled image identity mismatch")
                destination = Path(cache.name) / name
                destination.parent.mkdir(parents=True, exist_ok=True)
                destination.write_bytes(blob)
                destination.chmod(0o400)
        # Reject any missing or unreferenced image, ambiguous name, or mismatch
        # between the installed and source manifests before exposing the cache.
        from .albums import key
        from . import portraits
        folder = Path(cache.name)
        rows = portraits.manifest(folder)
        counts = json.loads((folder / "BUNDLE.json").read_text())
        all_entries = []
        for group in ("core", "hungary"):
            entries = json.loads((folder / group / "manifest.json").read_text())["entries"]
            if len(entries) != counts[group]:
                raise ValueError("Bundled source count mismatch")
            all_entries.extend(entries)
        assets = {Path(name).name for name in members if PHOTO.fullmatch(name)}
        expected = {}
        for entry in all_entries:
            filename = entry["sha256"] + ".webp"
            for name in [entry["artist"], *entry.get("aliases", [])]:
                k = key(name)
                if k in expected:
                    raise ValueError("Ambiguous bundled name")
                expected[k] = filename
                row = rows.get(k, {})
                for field in ("creator", "source"):
                    if row.get(field) != entry[field]:
                        raise ValueError("Bundled attribution mismatch")
                credits = portraits.get_credits(rows, [name]).get(name, {})
                if any(credits.get(field) != entry[field] for field in
                       ("title", "creator", "license", "license_url", "source", "changes")):
                    raise ValueError("Incomplete bundled attribution")
        if (counts["portraits"] != len(all_entries) or counts["names"] != len(rows)
                or len({e["wikidata"] for e in all_entries}) != len(all_entries)
                or len({e["musicbrainz"] for e in all_entries}) != len(all_entries)
                or len(assets) != len(all_entries) or set(expected.values()) != assets
                or {k: row["file"] for k, row in rows.items()} != expected):
            raise ValueError("Bundled identity manifest mismatch")
        return cache
    except BaseException:
        cache.cleanup()
        raise


@lru_cache(maxsize=1)
def _load(root):
    try:
        return unpack(root)
    except (OSError, ValueError, UnicodeError, KeyError, TypeError, RuntimeError,
            zipfile.BadZipFile, zlib.error, EOFError, OverflowError):
        return None


def local_data(root):
    """One verified cache per process; failure leaves normal initials/overrides."""
    with _LOCK:
        cache = _load(Path(root))
    return Path(cache.name) if cache else None
