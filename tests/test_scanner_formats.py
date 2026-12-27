"""Regression coverage for the FFprobe scanner using synthetic silent files."""
import shutil
import subprocess
from pathlib import Path

import pytest

from apps.server.lyrics import read_lyrics
from packages.library_scanner.scanner import scan_file
from tests.test_server import sample


@pytest.mark.skipif(not shutil.which("ffmpeg") or not shutil.which("ffprobe"), reason="requires FFmpeg and FFprobe")
@pytest.mark.parametrize("ext,encoder", [("mp3","libmp3lame"), ("flac","flac"), ("m4a","aac"), ("ogg","libvorbis"), ("opus","libopus"), ("wav","pcm_s16le")])
def test_formats(tmp_path, ext, encoder):
    source = tmp_path / "source.wav"
    sample(source)
    track = tmp_path / ("12 - Fallback." + ext)
    args = ["ffmpeg", "-v", "error", "-i", str(source), "-c:a", encoder]
    if ext in ("mp3", "flac", "m4a"):
        args = ["ffmpeg", "-v", "error", "-i", str(source), "-i", "apps/web/icon-192.png",
                "-map", "0:a", "-map", "1:v", "-c:a", encoder,
                "-c:v", "png", "-disposition:v", "attached_pic"]
    args += ["-metadata", "title=Fixture", "-metadata", "artist=Example",
             "-metadata", "album=Test album", "-metadata", "track=2/8",
             "-metadata", "date=2026", "-metadata", "genre=Test",
             "-metadata", "lyrics=Embedded fixture", str(track)]
    subprocess.run(args, check=True, capture_output=True)
    before = track.read_bytes()
    item = scan_file(track, tmp_path / "art")
    assert "error" not in item, item
    assert (item["title"], item["artist"], item["album"], item["track_number"]) == ("Fixture", "Example", "Test album", "2/8")
    assert item["channels"] == 1
    assert 0.9 < item["duration_seconds"] < 1.2
    if ext in ("mp3", "flac", "m4a"):
        assert Path(item["artwork_path"]).read_bytes().startswith(b"\x89PNG")
    if ext != "wav":  # WAV RIFF INFO cannot represent lyrics; ID3 is covered separately.
        assert read_lyrics(track)["lines"] == [{"text": "Embedded fixture"}]
    assert track.read_bytes() == before


def test_reject_renamed_playlist(tmp_path):
    fake = tmp_path / "spoof.mp3"
    fake.write_text("#EXTM3U\nhttps://example.invalid/never-fetch.mp3\n")
    item = scan_file(fake, tmp_path / "art")
    assert "error" in item


def test_legacy_ogg_cover_tag(tmp_path):
    import base64
    source = tmp_path / "source.wav"
    sample(source)
    track = tmp_path / "legacy.ogg"
    cover = Path("apps/web/icon-192.png").read_bytes()
    subprocess.run(["ffmpeg", "-v", "error", "-i", str(source), "-c:a", "libvorbis",
                    "-metadata", "coverart=" + base64.b64encode(cover).decode(),
                    "-metadata", "coverartmime=image/png", str(track)], check=True)
    item = scan_file(track, tmp_path / "art")
    assert Path(item["artwork_path"]).read_bytes() == cover


def test_standard_ogg_picture(tmp_path):
    import base64
    import struct
    source = tmp_path / "source.wav"
    sample(source)
    track = tmp_path / "standard.opus"
    cover = Path("apps/web/icon-192.png").read_bytes()
    mime = b"image/png"
    picture = struct.pack(">II", 3, len(mime)) + mime + struct.pack(">IIIIII", 0, 192, 192, 24, 0, len(cover)) + cover
    subprocess.run(["ffmpeg", "-v", "error", "-i", str(source), "-c:a", "libopus",
                    "-metadata", "METADATA_BLOCK_PICTURE=" + base64.b64encode(picture).decode(), str(track)], check=True)
    item = scan_file(track, tmp_path / "art")
    assert Path(item["artwork_path"]).read_bytes() == cover
