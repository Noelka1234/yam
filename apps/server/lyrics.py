"""Read user-owned lyrics locally; never download lyrics or modify media."""

import os
import re
import stat

from mutagen import File

MAX_BYTES = 256 * 1024
MAX_LINES = 4000
STAMP = re.compile(r"\[(\d{1,4}):(\d{2})(?:[.:](\d{1,3}))?\]")
OFFSET = re.compile(r"\[offset\s*:\s*([+-]?\d{1,9})\s*\]", re.I)
META = re.compile(r"^\[[a-z][a-z0-9_-]*:.*\]$", re.I)


def parse_lyrics(text):
    """Return sorted milliseconds or untimed lines, including repeated timestamps."""
    if len(text.encode('utf-8')) > MAX_BYTES:
        return {"synced": False, "lines": []}
    offsets = OFFSET.findall(text)
    offset = int(offsets[-1]) if offsets else 0
    timed, plain = [], []
    for row in text.splitlines()[:MAX_LINES]:
        row = row.strip()
        stamps = list(STAMP.finditer(row))
        if stamps and stamps[0].start() == 0:
            # Standard LRC permits multiple leading time tags for one line.
            end = 0
            times = []
            for stamp in stamps:
                if stamp.start() != end:
                    break
                end = stamp.end()
                minute, second, fraction = stamp.groups()
                if int(second) < 60:
                    times.append(max(0, (int(minute) * 60 + int(second)) * 1000
                                     + int((fraction or '').ljust(3, '0')) + offset))
            line = row[end:].strip()
            timed.extend({"time_ms": time, "text": line} for time in times)
        elif row and not META.fullmatch(row):
            plain.append({"text": row})
    if timed and any(line['text'] for line in timed):
        return {"synced": True, "lines": sorted(timed, key=lambda line: line['time_ms'])[:MAX_LINES]}
    return {"synced": False, "lines": plain}


def sidecar(path):
    # Reject symlinks, non-regular files and oversized data. Only a same-stem
    # file next to the already-authorized track can be read.
    try:
        if path.resolve() != path:
            return None
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, 'rb') as file:
            info = os.fstat(file.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_BYTES:
                return None
            data = file.read(MAX_BYTES + 1)
        if len(data) > MAX_BYTES:
            return None
        if data.startswith((b'\xff\xfe', b'\xfe\xff')):
            return data.decode('utf-16')
        return data.decode('utf-8-sig')
    except (OSError, UnicodeError, RuntimeError):
        return None


def read_lyrics(path):
    for suffix in ('.lrc', '.LRC', '.txt', '.TXT'):
        text = sidecar(path.with_suffix(suffix))
        if text:
            result = parse_lyrics(text)
            if result['lines']:
                return result
    # Common embedded (unsynchronized or LRC-formatted) text tags.
    try:
        media = File(path)
        tags = media.tags if media else None
        if tags:
            for key, value in tags.items():
                if key.startswith('USLT:'):
                    candidates = [getattr(value, 'text', '')]
                elif key.casefold() in ('lyrics', 'unsyncedlyrics', '©lyr'):
                    candidates = value if isinstance(value, list) else [value]
                else:
                    continue
                for text in candidates:
                    if isinstance(text, str) and text:
                        result = parse_lyrics(text)
                        if result['lines']:
                            return result
    except Exception:
        # Invalid tags must never interfere with playback. Mutagen supports
        # many formats, each with its own malformed-file exceptions.
        pass
    return {"synced": False, "lines": []}
