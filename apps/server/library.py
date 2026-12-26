"""Incrementally reconcile mounted music with the local catalogue."""

import asyncio
import logging
import os
import sqlite3
from contextlib import closing
from pathlib import Path

from packages.library_scanner.normalizer import normalize_record
from packages.library_scanner.scanner import SUPPORTED_FORMATS, scan_file

log = logging.getLogger(__name__)


def connect(data):
    db = sqlite3.connect(data / "library.db", timeout=10)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA foreign_keys=ON")
    return db


def metadata(root, path, art):
    raw = scan_file(path, art, hash_audio=False)
    if "error" in raw:
        raise ValueError(raw["error"])
    row = normalize_record(raw)
    folders = path.relative_to(root).parts[:-1]
    artist = row["artist"] or row["album_artist"]
    title = row["title"] or path.stem
    if not artist and raw["title_source"] == "filename" and " - " in title:
        artist, title = title.split(" - ", 1)
    artist = artist or (folders[-2] if len(folders) >= 2 else "Unknown artist")
    album = row["album"] or (folders[-1] if folders else "Unknown album")
    cover = Path(row["artwork_path"]).name if row["artwork_path"] else None
    return (
        title,
        artist,
        album,
        row["album_artist"] or artist,
        row["genre"],
        row["date"],
        row["track_number"],
        row["disc_number"],
        row["duration_seconds"],
        row["format"][1:],
        cover,
    )


UPSERT = """
INSERT INTO tracks(root,path,stamp,title,artist,album,album_artist,genre,year,
                   track_number,disc_number,duration,format,art)
VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)
ON CONFLICT(path) DO UPDATE SET
    root=excluded.root, stamp=excluded.stamp, title=excluded.title,
    artist=excluded.artist, album=excluded.album, album_artist=excluded.album_artist,
    genre=excluded.genre, year=excluded.year, track_number=excluded.track_number,
    disc_number=excluded.disc_number, duration=excluded.duration,
    format=excluded.format, art=excluded.art
"""


class Library:
    def __init__(self, data, roots, interval):
        self.data, self.roots, self.interval = data, roots, interval
        self.refresh = asyncio.Event()
        self.status = {"scanning": False, "revision": 0, "errors": 0, "changed": 0}
        self.sockets = set()
        self.stopping = False

    def reconcile(self, force):
        changed = errors = 0
        with closing(connect(self.data)) as db:
            for root in self.roots:
                known = dict(
                    db.execute(
                        "SELECT path,stamp FROM tracks WHERE root=?", (str(root),)
                    )
                )
                failures = []
                for folder, dirs, names in os.walk(root, onerror=failures.append):
                    for name in sorted(names):
                        if self.stopping:
                            return changed, errors
                        path = Path(folder) / name
                        if (
                            path.suffix.lower() not in SUPPORTED_FORMATS
                            or path.is_symlink()
                        ):
                            continue
                        old = known.pop(str(path), None)
                        try:
                            info = path.stat()
                            if not path.is_file():
                                continue
                            stamp = f"{info.st_mtime_ns}:{info.st_size}:{info.st_ino}"
                            if not force and old == stamp:
                                continue
                            values = metadata(root, path, self.data / "art")
                            with db:
                                db.execute(
                                    UPSERT, (str(root), str(path), stamp, *values)
                                )
                            changed += 1
                        except Exception:
                            log.exception("Cannot index %s", path)
                            errors += 1
                # Preserve playlist references when a mount is offline or unreadable.
                if failures:
                    errors += len(failures)
                    log.warning("Incomplete walk: %s", failures[0])
                else:
                    with db:
                        db.executemany(
                            "DELETE FROM tracks WHERE path=?", ((p,) for p in known)
                        )
                    changed += len(known)
            with db:
                slots = ",".join("?" for _ in self.roots)
                changed += db.execute(
                    f"DELETE FROM tracks WHERE root NOT IN ({slots})",
                    tuple(map(str, self.roots)),
                ).rowcount
        return changed, errors

    async def publish(self):
        await asyncio.gather(
            *(ws.send_json(self.status) for ws in self.sockets), return_exceptions=True
        )

    async def watch(self):
        while not self.stopping:
            force = self.refresh.is_set()
            self.refresh.clear()
            self.status.update(scanning=True, manual=force)
            await self.publish()
            try:
                changed, errors = await asyncio.to_thread(self.reconcile, force)
            except Exception:
                log.exception("Library reconciliation failed")
                changed, errors = 0, 1
            self.status.update(
                scanning=False,
                changed=changed,
                errors=errors,
                revision=self.status["revision"] + 1,
            )
            await self.publish()
            try:
                await asyncio.wait_for(self.refresh.wait(), self.interval)
            except TimeoutError:
                pass
