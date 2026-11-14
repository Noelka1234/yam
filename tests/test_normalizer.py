
import pytest

from packages.library_scanner.normalizer import (
    clean_text,
    normalize_number,
    normalize_date,
    normalize_record,
    find_exact_duplicates,
    find_possible_recording_duplicates,
)


def test_clean_text():
    assert clean_text("  Ariana   Grande  ") == "Ariana Grande"


def test_clean_text_preserves_capitalization():
    assert clean_text("J. Cole") == "J. Cole"


@pytest.mark.parametrize(
    "value, expected_number, expected_total",
    [
        ("01", 1, None),
        ("03/12", 3, 12),
        ("1 of 12", 1, 12),
        ("10", 10, None),
        (None, None, None),
    ],
)
def test_normalize_number(value, expected_number, expected_total):
    assert normalize_number(value) == (expected_number, expected_total)


def test_normalize_date():
    assert normalize_date("2019-02-08") == "2019"
    assert normalize_date("2014") == "2014"


def make_track(file, title, artist, album, sha256):
    return {
        "file": file,
        "title": title,
        "artist": artist,
        "album": album,
        "sha256": sha256,
    }


def test_normalize_record():
    track = make_track(
        "song.mp3",
        "  imagine ",
        "Ariana Grande",
        "thank u, next",
        "abc123",
    )

    result = normalize_record(track)

    assert result["title"] == "imagine"
    assert result["artist"] == "Ariana Grande"
    assert result["track_number"] is None


def test_exact_duplicate_detection():
    tracks = [
        make_track("one.mp3", "Song", "Artist", "Album", "samehash"),
        make_track("two.mp3", "Song", "Artist", "Album", "samehash"),
        make_track("three.mp3", "Other", "Artist", "Album", "different"),
    ]

    duplicates = find_exact_duplicates(tracks)

    assert len(duplicates) == 1
    assert duplicates[0]["count"] == 2


def test_possible_recording_duplicates():
    tracks = [
        normalize_record(make_track(
            "one.mp3", "Song", "Artist", "Album", "hash1"
        )),
        normalize_record(make_track(
            "two.flac", "Song", "Artist", "Album", "hash2"
        )),
    ]

    duplicates = find_possible_recording_duplicates(tracks)

    assert len(duplicates) == 1
    assert duplicates[0]["status"] == "needs_review"


def test_different_artists_are_not_merged():
    tracks = [
        normalize_record(make_track(
            "one.mp3", "Song", "Artist A", "Album", "hash1"
        )),
        normalize_record(make_track(
            "two.mp3", "Song", "Artist B", "Album", "hash2"
        )),
    ]

    assert find_possible_recording_duplicates(tracks) == []
