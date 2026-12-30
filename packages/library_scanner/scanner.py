import argparse
import base64
import hashlib
import json
import mimetypes
import math
import subprocess
import re
from pathlib import Path

if __package__:
    from .report import check_output, write_report
else:  # Running the file directly.
    from report import check_output, write_report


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


# Restrict probing to the supported local audio containers, never follow
# playlists or remote URLs embedded in a file.
INPUT_OPTIONS = ["-protocol_whitelist", "file,pipe", "-format_whitelist",
                 "mp3,flac,wav,mov,mp4,m4a,3gp,3g2,mj2,ogg"]
MAX_ARTWORK = 32 * 1024 * 1024


def probe_audio(path):
    """Extract local metadata via the separate FFprobe executable."""
    result = subprocess.run(
        ["ffprobe", "-v", "error", *INPUT_OPTIONS, "-show_format",
         "-show_streams", "-of", "json", str(Path(path).resolve())],
        capture_output=True, timeout=30, check=True,
    )
    probe = json.loads(result.stdout)
    audio = next((stream for stream in probe.get("streams", [])
                  if stream.get("codec_type") == "audio"), None)
    if audio is None:
        raise ValueError("Unsupported or unreadable audio file")
    return probe, audio


def probe_tags(probe, audio):
    # Ogg/Opus tags are on the stream; other containers use format tags.
    tags = {}
    for source in (audio, probe.get("format", {})):
        tags.update({key.casefold(): value for key, value in source.get("tags", {}).items()})
    return tags


def number(value, kind=int):
    try:
        result = kind(value)
        return result if math.isfinite(result) and result > 0 else None
    except (ValueError, TypeError, OverflowError):
        return None


def extract_artwork(path, probe=None, audio=None):
    """Copy the existing attached image without decoding or modifying it."""
    if probe is None:
        probe, audio = probe_audio(path)
    pictures = [stream for stream in probe.get("streams", [])
                if stream.get("disposition", {}).get("attached_pic") == 1
                and stream.get("codec_type") == "video"]
    for picture in pictures:
        try:
            result = subprocess.run(
                ["ffmpeg", "-nostdin", "-v", "error", *INPUT_OPTIONS, "-i",
                 str(Path(path).resolve()), "-map", f"0:{int(picture['index'])}",
                 "-frames:v", "1", "-c:v", "copy", "-fs", str(MAX_ARTWORK),
                 "-f", "image2pipe", "pipe:1"],
                capture_output=True, timeout=30, check=True,
            )
            if 0 < len(result.stdout) < MAX_ARTWORK:
                mime = {"mjpeg": "image/jpeg", "png": "image/png",
                        "gif": "image/gif", "webp": "image/webp"}.get(picture.get("codec_name"))
                return result.stdout, mime
        except (subprocess.SubprocessError, OSError, KeyError, ValueError):
            continue
    # Older Ogg cover art may appear as a base64 tag rather than a stream.
    tags = probe_tags(probe, audio or {})
    encoded = get_tag(tags, "coverart")
    if encoded and len(encoded) < MAX_ARTWORK * 4 // 3:
        try:
            data = base64.b64decode(encoded, validate=True)
            if data:
                return data, get_tag(tags, "coverartmime")
        except ValueError:
            pass
    return None, None


def save_artwork(path, artwork_dir, probe=None, audio=None):
    """Save embedded artwork without creating duplicate images."""
    try:
        data, mime = extract_artwork(path, probe, audio)

        if not data:
            return None

        if artwork_dir.is_symlink():
            return None
        artwork_dir.mkdir(parents=True, exist_ok=True)

        image_hash = hashlib.sha256(data).hexdigest()
        extension = image_extension(data, mime)

        destination = artwork_dir / f"{image_hash}{extension}"

        try:
            with destination.open("xb") as file:
                file.write(data)
        except FileExistsError:
            if destination.is_symlink() or not destination.is_file():
                return None

        return str(destination)

    except Exception as error:
        print(f"Artwork warning ({path.name}): {error}")
        return None


def scan_file(path, artwork_dir, *, hash_audio=True):
    """Extract metadata and technical information from one file."""

    try:
        probe, audio = probe_audio(path)
        tags = probe_tags(probe, audio)
        container = probe.get("format", {})
        duration = number(audio.get("duration"), float) or number(container.get("duration"), float)
        if duration is None:
            raise ValueError("Missing or invalid audio duration")
        filename_track, filename_title = parse_filename(path)

        embedded_title = get_tag(tags, "title")
        embedded_track = get_tag(tags, "track", "tracknumber")

        title = embedded_title or filename_title
        track_number = embedded_track or filename_track

        return {
            "file": str(path),
            # Music metadata
            "title": title,
            "title_source": ("embedded" if embedded_title else "filename"),
            "artist": get_tag(tags, "artist"),
            "album": get_tag(tags, "album"),
            "album_artist": get_tag(tags, "album_artist", "albumartist", "album artist"),
            "release_id": get_tag(tags, "musicbrainz_albumid", "musicbrainz album id", "musicbrainz albumid"),
            "compilation": get_tag(tags, "compilation"),
            "genre": get_tag(tags, "genre"),
            "date": get_tag(tags, "date", "year"),
            "track_number": track_number,
            "track_number_source": (
                "embedded" if embedded_track else "filename" if filename_track else None
            ),
            "disc_number": get_tag(tags, "disc", "discnumber"),
            # Technical metadata
            "format": path.suffix.lower(),
            "file_size_bytes": path.stat().st_size,
            "duration_seconds": round(duration, 2),
            "bitrate": number(audio.get("bit_rate")) or number(container.get("bit_rate")),
            "sample_rate": number(audio.get("sample_rate")),
            "channels": number(audio.get("channels")),
            "bits_per_sample": number(audio.get("bits_per_raw_sample")) or number(audio.get("bits_per_sample")),
            # Artwork
            "artwork_path": save_artwork(path, artwork_dir, probe, audio),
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
        if path.suffix.lower() in SUPPORTED_FORMATS and not path.is_symlink() and path.is_file():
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
        check_output(output)

        artwork_dir = output.parent / f"{output.stem}_artwork"

        results = scan_folder(args.folder, artwork_dir)

        write_report(output, results)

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
        parser.error(f"Scan failed: {error}")


if __name__ == "__main__":
    main()


# 你想吃宾尼甘吗
