import argparse
import base64
import hashlib
import json
import mimetypes
import re
from pathlib import Path

from mutagen import File as MutagenFile
from mutagen.flac import Picture

SUPPORTED_FORMATS = {".mp3", ".flac", ".wav", ".m4a", ".ogg", ".opus"}


def get_tag(tags, *names):
    """Return the first available metadata value."""
    if not tags:
        return None

    for name in names:
        value = tags.get(name)

        if value is None:
            continue

        if isinstance(value, (list, tuple)):
            value = value[0] if value else None

        if value is not None:
            value = str(value).strip()
            if value:
                return value

    return None


def parse_filename(path):
    """
    Recognize filenames such as:
    01 - Song.mp3
    1. Song.mp3
    10. Song.mp3
    """
    stem = path.stem

    match = re.match(r"^\s*(\d{1,3})(?:\s*[._-]\s*|\s+)(.+?)\s*$", stem)

    if match:
        return match.group(1), match.group(2).strip()

    return None, stem.strip()


def calculate_sha256(path):
    """Calculate a file hash without loading the whole file."""
    digest = hashlib.sha256()

    with path.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(chunk)

    return digest.hexdigest()


def image_extension(data, mime=None):
    """Identify an image from its actual file contents."""
    if data.startswith(b"\xff\xd8\xff"):
        return ".jpg"

    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return ".png"

    if data.startswith((b"GIF87a", b"GIF89a")):
        return ".gif"

    if data.startswith(b"RIFF") and data[8:12] == b"WEBP":
        return ".webp"

    return mimetypes.guess_extension(mime or "") or ".img"


def extract_artwork(path):
    """
    Extract embedded artwork from common audio formats.
    Returns (image_bytes, mime_type).
    """
    audio = MutagenFile(path)

    if audio is None:
        return None, None

    tags = getattr(audio, "tags", None)

    if tags is not None:
        # MP3 and other ID3-tagged files
        if hasattr(tags, "getall"):
            for frame in tags.getall("APIC"):
                if frame.data:
                    return frame.data, frame.mime

        # FLAC embedded pictures
        pictures = getattr(audio, "pictures", [])
        if pictures:
            picture = pictures[0]
            return picture.data, picture.mime

        # M4A / MP4 artwork
        covers = tags.get("covr", [])
        for cover in covers:
            data = bytes(cover)
            mime = (
                "image/png" if getattr(cover, "imageformat", 0) == 14 else "image/jpeg"
            )

            if data:
                return data, mime

        # OGG / OPUS embedded FLAC picture blocks
        encoded_pictures = tags.get("metadata_block_picture", [])

        if isinstance(encoded_pictures, str):
            encoded_pictures = [encoded_pictures]

        for encoded in encoded_pictures:
            picture = Picture(base64.b64decode(encoded))
            if picture.data:
                return picture.data, picture.mime

        # Older OGG cover-art format
        cover_art = tags.get("coverart", [])

        if isinstance(cover_art, str):
            cover_art = [cover_art]

        if cover_art:
            mime = get_tag(tags, "coverartmime")
            return base64.b64decode(cover_art[0]), mime

    return None, None


def save_artwork(path, artwork_dir):
    """Save embedded artwork without creating duplicate images."""
    try:
        data, mime = extract_artwork(path)

        if not data:
            return None

        artwork_dir.mkdir(parents=True, exist_ok=True)

        image_hash = hashlib.sha256(data).hexdigest()
        extension = image_extension(data, mime)

        destination = artwork_dir / f"{image_hash}{extension}"

        if not destination.exists():
            destination.write_bytes(data)

        return str(destination)

    except Exception as error:
        print(f"Artwork warning ({path.name}): {error}")
        return None


def scan_file(path, artwork_dir, *, hash_audio=True):
    """Extract metadata and technical information from one file."""

    try:
        audio = MutagenFile(path, easy=True)

        if audio is None:
            return {
                "file": str(path),
                "error": "Unsupported or unreadable audio file",
            }

        tags = audio.tags
        # WAV exposes raw ID3 frames even in Mutagen easy mode.
        if hasattr(tags, "getall"):
            tags = {
                name: str(tags[frame])
                for name, frame in {
                    "title": "TIT2",
                    "artist": "TPE1",
                    "album": "TALB",
                    "albumartist": "TPE2",
                    "genre": "TCON",
                    "date": "TDRC",
                    "tracknumber": "TRCK",
                    "discnumber": "TPOS",
                    "musicbrainz_albumid": "TXXX:MusicBrainz Album Id",
                    "compilation": "TCMP",
                }.items()
                if frame in tags
            }
        info = audio.info

        filename_track, filename_title = parse_filename(path)

        embedded_title = get_tag(tags, "title")
        embedded_track = get_tag(tags, "tracknumber")

        title = embedded_title or filename_title
        track_number = embedded_track or filename_track

        return {
            "file": str(path),
            # Music metadata
            "title": title,
            "title_source": ("embedded" if embedded_title else "filename"),
            "artist": get_tag(tags, "artist"),
            "album": get_tag(tags, "album"),
            "album_artist": get_tag(tags, "albumartist"),
            "release_id": get_tag(tags, "musicbrainz_albumid", "musicbrainz album id"),
            "compilation": get_tag(tags, "compilation"),
            "genre": get_tag(tags, "genre"),
            "date": get_tag(tags, "date", "year"),
            "track_number": track_number,
            "track_number_source": (
                "embedded" if embedded_track else "filename" if filename_track else None
            ),
            "disc_number": get_tag(tags, "discnumber"),
            # Technical metadata
            "format": path.suffix.lower(),
            "file_size_bytes": path.stat().st_size,
            "duration_seconds": round(info.length, 2),
            "bitrate": getattr(info, "bitrate", None),
            "sample_rate": getattr(info, "sample_rate", None),
            "channels": getattr(info, "channels", None),
            "bits_per_sample": getattr(info, "bits_per_sample", None),
            # Artwork
            "artwork_path": save_artwork(path, artwork_dir),
            # File identification
            "sha256": calculate_sha256(path) if hash_audio else None,
            # Important fields that still need attention
            "missing_metadata": [
                field
                for field in ("title", "artist", "album")
                if not (title if field == "title" else get_tag(tags, field))
            ],
        }

    except Exception as error:
        return {
            "file": str(path),
            "error": str(error),
        }


def scan_folder(folder, artwork_dir):
    """Recursively scan a music directory."""
    root = Path(folder).expanduser()

    if not root.exists() or not root.is_dir():
        raise ValueError(f"Music directory does not exist: {root}")

    results = []

    for path in sorted(root.rglob("*")):
        if path.is_file() and path.suffix.lower() in SUPPORTED_FORMATS:
            print(f"Scanning: {path.name}")
            results.append(scan_file(path, artwork_dir))

    return results


def main():
    parser = argparse.ArgumentParser(description="Offline music metadata scanner")

    parser.add_argument("folder", help="Path to your music directory")

    parser.add_argument(
        "--output", default="scan_results.json", help="Output JSON file"
    )

    args = parser.parse_args()

    try:
        output = Path(args.output)
        output.parent.mkdir(parents=True, exist_ok=True)

        artwork_dir = output.parent / f"{output.stem}_artwork"

        results = scan_folder(args.folder, artwork_dir)

        output.write_text(
            json.dumps(results, indent=4, ensure_ascii=False), encoding="utf-8"
        )

        successful = sum("error" not in item for item in results)

        failed = len(results) - successful

        with_artwork = sum(bool(item.get("artwork_path")) for item in results)

        print("\nScan completed.")
        print(f"Files found: {len(results)}")
        print(f"Successful: {successful}")
        print(f"Failed: {failed}")
        print(f"Files with artwork: {with_artwork}")
        print(f"JSON saved to: {output.resolve()}")
        print(f"Artwork saved to: {artwork_dir.resolve()}")

    except (ValueError, OSError) as error:
        print(f"Scan failed: {error}")


if __name__ == "__main__":
    main()


# 你想吃宾尼甘吗
