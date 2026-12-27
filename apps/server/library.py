"""Incrementally reconcile mounted music with the local catalogue."""

import asyncio
import logging
import os
import sqlite3
import time
from contextlib import closing
from dataclasses import astuple, fields
from pathlib import Path

from packages.library_scanner.normalizer import normalize_record
from packages.library_scanner.scanner import SUPPORTED_FORMATS, scan_file

from . import audio, albums

log = logging.getLogger(__name__)


def connect(data):
    db = sqlite3.connect(data / "library.db", timeout=10)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA foreign_keys=ON")
    return db


def file_stamp(path):
    info = path.stat()
    return f"{info.st_mtime_ns}:{info.st_size}:{info.st_ino}"


def metadata(root, path, art):
    raw = scan_file(path, art, hash_audio=False)
    if "error" in raw:
        raise ValueError(raw["error"])
    row = normalize_record(raw)
    folder, inferred_disc = albums.directory(path)
    folders = folder.relative_to(root).parts if folder.is_relative_to(root) else ()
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
        row["disc_number"] or inferred_disc,
        row["duration_seconds"],
        row["format"][1:],
        cover,
        row['album_artist'],
        albums.release_id(raw.get('release_id')),
        int(albums.key(raw.get('compilation')) in ('1', 'true', 'yes')),
        1,
    )


UPSERT = """
INSERT INTO tracks(root,path,stamp,title,artist,album,album_artist,genre,year,
                   track_number,disc_number,duration,format,art,album_artist_tag,
                   release_id,compilation,album_tag_version)
VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
ON CONFLICT(path) DO UPDATE SET
    root=excluded.root, stamp=excluded.stamp, title=excluded.title,
    artist=excluded.artist, album=excluded.album, album_artist=excluded.album_artist,
    genre=excluded.genre, year=excluded.year, track_number=excluded.track_number,
    disc_number=excluded.disc_number, duration=excluded.duration,
    format=excluded.format, art=excluded.art,
    album_artist_tag=excluded.album_artist_tag, release_id=excluded.release_id,
    compilation=excluded.compilation, album_tag_version=excluded.album_tag_version
"""


class Library:
    def __init__(self, data, roots, interval):
        self.data, self.roots, self.interval = data, roots, interval
        self.refresh = asyncio.Event()
        self.analysis_requested = asyncio.Event()
        self.status = {
            "scanning": False,
            "revision": 0,
            "errors": 0,
            "changed": 0,
            "unavailable": 0,
            "analysis": dict(done=0, total=0, failed=0, revision=0),
        }
        self.sockets = set()
        self.stopping = False

    def reconcile(self, force):
        changed = errors = 0
        with closing(connect(self.data)) as db:
            for root in self.roots:
                known = {
                    row['path']: (row['stamp'], row['album_tag_version'])
                    for row in db.execute(
                        "SELECT path,stamp,album_tag_version FROM available_tracks WHERE root=?",
                        (str(root),),
                    )
                }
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
                            if not path.is_file():
                                continue
                            stamp = file_stamp(path)
                            if not force and old == (stamp, 1):
                                continue
                            values = metadata(root, path, self.data / "art")
                            if path.resolve() != path or file_stamp(path) != stamp:
                                # Do not publish partially copied files.
                                errors += 1
                                continue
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
                            "INSERT OR IGNORE INTO unavailable(track) SELECT id FROM tracks WHERE path=?",
                            ((p,) for p in known),
                        )
                    changed += len(known)
            with db:
                # Retry decoder failures only on explicit refresh. Successful
                # analyses survive a manual tag refresh and server restarts.
                if force:
                    db.execute("DELETE FROM audio_features WHERE failed=1")
                slots = ",".join("?" for _ in self.roots)
                changed += db.execute(
                    f"INSERT OR IGNORE INTO unavailable(track) SELECT id FROM tracks WHERE root NOT IN ({slots})",
                    tuple(map(str, self.roots)),
                ).rowcount
                self.status["unavailable"] = db.execute(
                    "SELECT COUNT(*) FROM unavailable"
                ).fetchone()[0]
            if changed or force or self.status['revision'] == 0:
                albums.rebuild(db)
        return changed, errors

    def pending(self):
        with closing(connect(self.data)) as db:
            db.execute("BEGIN")
            rows = db.execute("""
                SELECT t.id, t.path, t.stamp FROM available_tracks t
                LEFT JOIN audio_features f ON f.track=t.id
                WHERE f.track IS NULL ORDER BY t.id
            """).fetchall()
            done, failed = db.execute(
                "SELECT count(*),coalesce(sum(failed),0) FROM audio_features JOIN available_tracks ON track=id"
            ).fetchone()
        return rows, done, failed

    def analyze_track(self, row):
        """Decode without holding a SQLite transaction. Reject stale work."""
        track, name, stamp = row
        path = Path(name)
        if (
            not path.is_file()
            or path.resolve() != path
            or not any(path.is_relative_to(root) for root in self.roots)
            or file_stamp(path) != stamp
        ):
            return None
        try:
            values = astuple(audio.analyze(path, lambda: self.stopping))
            failed = 0
        except InterruptedError:
            return None
        except Exception:
            log.exception("Cannot analyze %s", path)
            values = (None,) * len(fields(audio.Features))
            failed = 1
        if file_stamp(path) != stamp:
            return None
        with closing(connect(self.data)) as db, db:
            result = db.execute(
                """
                INSERT OR IGNORE INTO audio_features (
                    track,version,failed,bpm,energy,loudness_db,musical_key,
                    centroid_hz,flatness,bass,dynamics_db,pulse
                )
                SELECT id,?,?,?,?,?,?,?,?,?,?,? FROM available_tracks WHERE id=? AND stamp=?
            """,
                (audio.VERSION, failed, *values, track, stamp),
            )
            return failed if result.rowcount else None

    async def analyze_library(self):
        # One decoder at a time, independent of automatic metadata scans.
        revision = 0
        while not self.stopping:
            await self.analysis_requested.wait()
            self.analysis_requested.clear()
            if self.stopping:
                break
            try:
                rows, done, failed = await asyncio.to_thread(self.pending)
                total = len(rows) + done
                last_update = last_refresh = time.monotonic()
                refreshed = done
                previous = self.status["analysis"]
                progress = self.status["analysis"] = dict(
                    total=total, done=done, failed=failed, revision=revision
                )
                if not rows and previous == progress:
                    continue
                if rows:
                    await self.publish()
                for row in rows:
                    if self.stopping:
                        return
                    try:
                        result = await asyncio.to_thread(self.analyze_track, row)
                    except OSError:
                        # Mount disappeared, or the file moved during analysis.
                        continue
                    if result is None:
                        continue
                    progress["done"] += 1
                    progress["failed"] += result
                    now = time.monotonic()
                    if now - last_update >= 3:
                        last_update = now
                        # Make initial results available on large imports without
                        # reloading the full catalogue on each progress event.
                        if now - last_refresh >= 60 or (not done and not refreshed):
                            revision += 1
                            progress["revision"] = revision
                            last_refresh = now
                            refreshed = progress["done"]
                        await self.publish()
                if progress["done"] > refreshed:
                    revision += 1
                    progress["revision"] = revision
                await self.publish()
            except Exception:
                log.exception("Audio analysis failed")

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
            analysis = self.status["analysis"]
            if (
                changed
                or force
                or self.status["revision"] == 1
                or analysis["done"] < analysis["total"]
            ):
                self.analysis_requested.set()
            try:
                await asyncio.wait_for(self.refresh.wait(), self.interval)
            except TimeoutError:
                pass
