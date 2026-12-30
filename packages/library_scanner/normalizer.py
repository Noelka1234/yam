import argparse
import json
import re
import unicodedata
from collections import defaultdict
from pathlib import Path


if __package__:
    from .report import check_output, write_report
else:  # Running the file directly.
    from report import check_output, write_report


def clean_text(value):
    """Normalize Unicode and whitespace without changing intended casing."""
    if not isinstance(value, str):
        return value

    value = unicodedata.normalize("NFC", value)
    value = re.sub(r"\s+", " ", value).strip()

    return value or None


def comparison_key(value):
    """Create a case-insensitive comparison key."""
    value = clean_text(value)

    if not value:
        return None

    return value.casefold()


def normalize_number(value):
    """
    Normalize track/disc numbers.

    Examples:
    01       -> number 1
    03/12    -> number 3, total 12
    1 of 12  -> number 1, total 12
    """
    if value is None:
        return None, None

    match = re.match(r"^\s*(\d+)(?:\s*(?:/|of)\s*(\d+))?", str(value), re.IGNORECASE)

    if not match:
        return clean_text(str(value)), None

    number = int(match.group(1))
    total = int(match.group(2)) if match.group(2) else None

    return number, total


def normalize_date(value):
    """Normalize common date formats while preserving uncertain values."""
    value = clean_text(value)

    if not value:
        return None

    match = re.match(r"^(\d{4})(?:[-/]\d{1,2}(?:[-/]\d{1,2})?)?$", value)

    if match:
        return match.group(1)

    return value


def normalize_record(record):
    """Create normalized metadata without modifying the original record."""

    normalized = dict(record)

    text_fields = [
        "title",
        "artist",
        "album",
        "album_artist",
        "genre",
    ]

    for field in text_fields:
        normalized[field] = clean_text(record.get(field))

    normalized["date"] = normalize_date(record.get("date"))

    track_number, track_total = normalize_number(record.get("track_number"))

    disc_number, disc_total = normalize_number(record.get("disc_number"))

    normalized["track_number"] = track_number
    normalized["track_total"] = track_total
    normalized["disc_number"] = disc_number
    normalized["disc_total"] = disc_total

    # Keep comparison keys separate from display metadata.
    normalized["_comparison"] = {
        "title": comparison_key(normalized["title"]),
        "artist": comparison_key(normalized["artist"]),
        "album": comparison_key(normalized["album"]),
        "album_artist": comparison_key(normalized["album_artist"]),
    }

    return normalized


def find_exact_duplicates(records):
    """Group files containing exactly the same bytes."""
    groups = defaultdict(list)

    for record in records:
        digest = record.get("sha256")

        if digest:
            groups[digest].append(record["file"])

    return [
        {
            "sha256": digest,
            "files": files,
            "count": len(files),
        }
        for digest, files in groups.items()
        if len(files) > 1
    ]


def find_possible_recording_duplicates(records):
    """
    Find possible copies of the same recording.

    These are candidates only. Different versions or edits can
    have identical metadata.
    """
    groups = defaultdict(list)

    for record in records:
        comparison = record["_comparison"]

        title = comparison["title"]
        artist = comparison["artist"]
        album = comparison["album"]

        if not title or not artist or not album:
            continue

        key = (title, artist, album)
        groups[key].append(record)

    candidates = []

    for key, matches in groups.items():
        if len(matches) > 1:
            candidates.append(
                {
                    "title": matches[0]["title"],
                    "artist": matches[0]["artist"],
                    "album": matches[0]["album"],
                    "files": [item["file"] for item in matches],
                    "count": len(matches),
                    "status": "needs_review",
                }
            )

    return candidates


def normalize_library(input_file, output_file):
    input_path = Path(input_file)
    output_path = Path(output_file)

    if not input_path.exists():
        raise FileNotFoundError(f"Input file not found: {input_path}")

    check_output(output_path, input_path)

    with input_path.open("r", encoding="utf-8") as file:
        original_records = json.load(file)

    if not isinstance(original_records, list):
        raise ValueError("Input JSON must contain a list of tracks.")

    normalized_records = []

    for record in original_records:
        if not isinstance(record, dict):
            continue

        # Preserve failed scans separately.
        if record.get("error"):
            normalized_records.append(dict(record))
            continue

        normalized_records.append(normalize_record(record))

    successful_records = [
        record for record in normalized_records if not record.get("error")
    ]

    exact_duplicates = find_exact_duplicates(successful_records)

    possible_duplicates = find_possible_recording_duplicates(successful_records)

    # Internal comparison keys are not needed in the exported JSON.
    exported_records = []

    for record in normalized_records:
        exported = dict(record)
        exported.pop("_comparison", None)
        exported_records.append(exported)

    report = {
        "summary": {
            "total_files": len(normalized_records),
            "successful_files": len(successful_records),
            "failed_files": len(normalized_records) - len(successful_records),
            "exact_duplicate_groups": len(exact_duplicates),
            "possible_recording_duplicate_groups": len(possible_duplicates),
        },
        "tracks": exported_records,
        "exact_duplicates": exact_duplicates,
        "possible_recording_duplicates": possible_duplicates,
    }

    write_report(output_path, report)

    print("\nNormalization completed.")
    print(f"Tracks processed: {len(normalized_records)}")
    print(f"Successful: {len(successful_records)}")
    print(f"Exact duplicate groups: {len(exact_duplicates)}")
    print(f"Possible duplicate groups: {len(possible_duplicates)}")
    print(f"Report saved to: {output_path.resolve()}")


def main():
    parser = argparse.ArgumentParser(description="Offline music metadata normalizer")

    parser.add_argument("input", help="Scanner JSON input file")

    parser.add_argument(
        "--output",
        default="normalized_library.json",
        help="Normalized JSON output file",
    )

    args = parser.parse_args()

    try:
        normalize_library(args.input, args.output)

    except (OSError, ValueError) as error:
        parser.error(f"Normalization failed: {error}")


if __name__ == "__main__":
    main()
