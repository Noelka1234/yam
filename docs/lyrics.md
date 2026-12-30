# Local lyrics: why they may be missing or out of date

Yam reads lyrics only from your own library: a text file beside the track, or
lyrics embedded in the track's tags. Nothing is downloaded and your music
files are never modified. Lyrics are shown in the full-screen Now Playing
display after you choose **Lyrics**.

## Which source wins

For a track such as `Track.wav`, Yam looks in the same folder for a file with
the same name stem, in this exact order:

1. `Track.lrc`
2. `Track.LRC`
3. `Track.txt`
4. `Track.TXT`
5. Lyrics embedded in the track's tags

The first usable source wins and the rest are ignored. That is why updating
embedded lyrics may change nothing on screen: an older `Track.lrc` or
`Track.txt` beside the track still takes priority. To see the embedded text,
rename or remove the sidecar files (or update the sidecar itself).

Only the final extension is replaced, so `Track.live.wav` pairs with
`Track.live.lrc`, not `Track.lrc`. The stem must match exactly, including
spelling and spaces.

## When a file is skipped

An unusable sidecar does not stop the search. Yam moves on to the next
candidate, and finally to embedded tags, when a file is:

- empty, or contains no lyric lines (for example only metadata tags such as
  `[ar:Example]`, or only invalid timestamps);
- larger than 256 KiB (262,144 bytes) — oversized files are rejected whole,
  not truncated;
- not decodable as UTF-8 (a UTF-8 byte order mark is fine) or as UTF-16 with
  a byte order mark. UTF-16 without a BOM, and other encodings such as
  Latin-1 with non-ASCII bytes, are not detected; re-save the file as UTF-8;
- a symbolic link, or not a regular file. Replace the link with a regular
  copy of the lyrics file in the track's folder;
- unreadable by the Yam server.

At most the first 4,000 lines of a source are considered, and at most 4,000
timed cues are kept, so text beyond that point never appears.

## Timed (LRC) text

A line starting with a timestamp becomes a timed cue:

```text
[offset:+250]
[00:01.00]First cue
[00:03.50][00:05.25]Repeated cue
[00:07]Last cue
```

- The fraction is in milliseconds: `.5` means 500 ms, `.05` means 50 ms and
  `.005` means 5 ms. Seconds must be below 60.
- Several leading timestamps repeat the same line at each time.
- `[offset:...]` shifts every cue by that many milliseconds; a positive
  offset makes cues appear later, a negative offset earlier, and cues never
  move before the start of the track. If several offset tags are present, the
  last one wins.
- If a file contains any timed line with text, only the timed cues are shown;
  untimed lines in the same file are ignored. A file with no usable timed
  lines is shown as plain, scrollable text instead.

## Refreshing the display

Lyrics are read when you turn **Lyrics** on and when the track changes.
Editing a sidecar or a tag while lyrics are already on screen does not update
the display: turn **Lyrics** off and on again to re-read the sources.

## Checklist for an empty or unexpected display

- Are you in the full-screen Now Playing display with **Lyrics** turned on?
- Is the sidecar in the same folder as the track, with the exact same stem
  (for example `Track.wav` beside `Track.lrc`)?
- Is a higher-priority file shadowing the source you edited — a `.lrc` over a
  `.txt`, or any sidecar over embedded tags?
- Is the file a regular file (not a symlink), 256 KiB or smaller, and saved
  as UTF-8 or BOM-marked UTF-16?
- Does it contain actual lyric lines within the first 4,000 lines, rather
  than only metadata or invalid timestamps?
- After changing any file or tag, did you turn **Lyrics** off and on again?

If every source is missing or unusable, Yam shows "No local lyrics for this
song." instead of guessing or downloading text.
