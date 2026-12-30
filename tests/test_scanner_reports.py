"""Public duplicate-report walkthrough, isolated from the user's library."""

import json
import subprocess
import sys
import wave

import pytest

from packages.library_scanner.report import write_report
from packages.library_scanner import scanner
from tests.wav_tags import write_wav_id3


def sample(path, frames=8000):
    with wave.open(str(path), "wb") as file:
        file.setparams((1, 2, 8000, 0, "NONE", "NONE"))
        file.writeframes(bytes(frames * 2))
    write_wav_id3(path, {"TIT2": "Harbor Bell", "TPE1": "Lantern Workshop", "TALB": "Example Sessions"})


def export(tool, source, output):
    return subprocess.run(
        [sys.executable, "-m", f"packages.library_scanner.{tool}",
         str(source), "--output", str(output)],
        capture_output=True, text=True,
    )


def test_cli_keeps_audio_and_scan_input_intact(tmp_path):
    music = tmp_path / "music"
    music.mkdir()
    track = music / "sample.wav"
    sample(track)
    original = track.read_bytes()
    scan = tmp_path / "scan.json"
    scan.write_text("[]")
    alias = tmp_path / "linked.json"
    alias.symlink_to(track)
    hard_link = tmp_path / "another.json"
    hard_link.hardlink_to(track)
    for tool, source in (("scanner", music), ("normalizer", scan)):
        for path in (track, alias, hard_link):
            result = export(tool, source, path)
            assert result.returncode != 0
            assert track.read_bytes() == original
    assert export("normalizer", scan, scan).returncode != 0
    assert scan.read_text() == "[]"
    assert alias.is_symlink() and hard_link.samefile(track)


def test_cli_skips_linked_tracks_and_retains_real_copies(tmp_path):
    music = tmp_path / "music"
    music.mkdir()
    track = music / "one.wav"
    sample(track)
    copy = music / "copy.wav"
    copy.write_bytes(track.read_bytes())
    edit = music / "edit.wav"
    sample(edit, frames=4000)
    (music / "alias.wav").symlink_to(track)
    outside = tmp_path / "outside.wav"
    outside.write_bytes(track.read_bytes())
    (music / "linked.wav").symlink_to(outside)

    scan = tmp_path / "reports" / "scan.json"
    report = scan.with_name("duplicates.json")
    result = export("scanner", music, scan)
    assert result.returncode == 0, result.stderr
    before = scan.read_bytes()
    assert [r["file"] for r in json.loads(before)] == [str(copy), str(edit), str(track)]
    result = export("normalizer", scan, report)
    assert result.returncode == 0, result.stderr
    assert scan.read_bytes() == before
    data = json.loads(report.read_bytes())
    exact, = data["exact_duplicates"]
    possible, = data["possible_recording_duplicates"]
    assert exact["files"] == [str(copy), str(track)]
    assert possible["files"] == [str(copy), str(edit), str(track)]
    assert possible["status"] == "needs_review"


def test_failed_report_does_not_replace_previous_export(tmp_path):
    saved = tmp_path / "report.json"
    saved.write_text("[]")
    assert export("scanner", tmp_path / "missing", saved).returncode != 0
    invalid = tmp_path / "invalid.json"
    invalid.write_text("broken")
    assert export("normalizer", invalid, saved).returncode != 0
    with pytest.raises(TypeError):
        write_report(saved, [{"valid": "first"}, object()])
    assert saved.read_text() == "[]"
    assert set(tmp_path.iterdir()) == {saved, invalid}
    write_report(saved, [{"title": "Café"}])
    assert json.loads(saved.read_text()) == [{"title": "Café"}]


def test_artwork_export_does_not_follow_links(tmp_path, monkeypatch):
    monkeypatch.setattr(scanner, "extract_artwork", lambda *_: (b"example", "image/jpeg"))
    covers = tmp_path / "covers"
    track = tmp_path / "track.wav"
    assert scanner.save_artwork(track, covers)
    target, = covers.iterdir()
    target.unlink()
    target.symlink_to(tmp_path / "outside")
    assert scanner.save_artwork(track, covers) is None
    assert not (tmp_path / "outside").exists()
    alias = tmp_path / "alias"
    alias.symlink_to(covers, target_is_directory=True)
    assert scanner.save_artwork(track, alias) is None
