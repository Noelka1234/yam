# Review duplicate reports without changing your music

Yam's optional command-line scanner and normalizer can help you find files worth reviewing before you organize a library. They read the original audio and write separate reports; they do not rename, move, retag or delete tracks.

## Scan and normalize

From the Yam checkout on Linux, macOS or WSL, with Python and FFmpeg/FFprobe installed, follow the [development setup](../CONTRIBUTING.md#run-the-real-player-with-disposable-data) for the virtual environment and dependencies. You do not need to start the preview server.

Set `music_dir` to the location of your music and use a new, private output directory **outside** that library (including any linked directories). The following example assumes the music lives in `$HOME/Music` and the temporary directory is outside it:

```sh
music_dir="$HOME/Music"
report_dir="$(mktemp -d "${TMPDIR:-/tmp}/yam-report.XXXXXX")"
python -m packages.library_scanner.scanner "$music_dir" --output "$report_dir/scan.json"
python -m packages.library_scanner.normalizer "$report_dir/scan.json" --output "$report_dir/duplicates.json"
```

The scanner writes `scan.json`. If a track contains embedded artwork, the scanner copies it into `scan_artwork/` next to that JSON; it creates this folder only when it has artwork to save. The normalizer reads `scan.json` and writes `duplicates.json` without changing the scanner input or the source music. Check the printed summary for failures before relying on your report; unreadable files cannot be included in the duplicate groups.

Keep the two output names separate. In a current source checkout, a failed export returns a nonzero exit code and leaves the previous report intact. The tools skip symbolic links to tracks and refuse to replace a linked file, the normalizer input or an existing file without a `.json` extension. They can still replace an unrelated JSON file, so use a fresh directory.

## Understand both groups

Open `duplicates.json` in a local text editor. Its `tracks` list contains normalized metadata, `summary` gives counts, and two collections describe different kinds of matches:

- **`exact_duplicates`** groups files that have the same SHA-256 hash of their entire file contents. The `files` and `count` fields list the matching paths and the group size. The hash includes embedded metadata and other file contents, not just decoded audio.
- **`possible_recording_duplicates`** groups successfully scanned tracks with matching title, artist and album after whitespace, Unicode and case normalization. Each group has `files`, `count`, and `status: "needs_review"`. A possible match is not proof of identical audio. Different edits or encodings can match the same tags, while recordings with changed or missing tags might not match at all. A group may overlap an exact duplicate group.

For example, consider these invented tags and three WAV files:

| File | Artist | Album | Title | Audio |
| --- | --- | --- | --- | --- |
| `one.wav` | Lantern Workshop | Example Sessions | Harbor Bell | Original test tone |
| `copy.wav` | Lantern Workshop | Example Sessions | Harbor Bell | Byte-for-byte copy of `one.wav` |
| `edit.wav` | Lantern Workshop | Example Sessions | Harbor Bell | Different test tone, same tags |

The exact group contains `one.wav` and `copy.wav` (`count: 2`). The possible recording group contains all three (`count: 3`, `status: "needs_review"`). The differently recorded `edit.wav` is a false positive if you assume all three are identical. These groups are not instructions to delete files. Review each track and its context independently, leaving the originals untouched.

Keep both JSON exports and copied artwork private: they can reveal file paths, titles, artists, albums and library details, including artwork itself. When reporting a problem, reproduce it with synthetic files and invented tags instead of uploading your real reports, screenshots or media.
