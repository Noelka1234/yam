"""Import one listener's preferences from a local Navidrome SQLite backup.

No network, no credentials, no reads of source audio. Dry run is the default.
"""

import argparse
import json
import math
import os
import sqlite3
import time
import unicodedata
from collections import Counter, defaultdict
from contextlib import closing
from datetime import datetime, timezone
from pathlib import Path, PurePosixPath


TABLES = (
    """CREATE TABLE IF NOT EXISTS navidrome_imported_playlists (
        user INTEGER NOT NULL REFERENCES users ON DELETE CASCADE,
        source TEXT NOT NULL, external_id TEXT NOT NULL,
        playlist INTEGER REFERENCES playlists ON DELETE SET NULL,
        PRIMARY KEY(user, source, external_id))""",
    """CREATE TABLE IF NOT EXISTS navidrome_imported_plays (
        user INTEGER NOT NULL REFERENCES users ON DELETE CASCADE,
        source TEXT NOT NULL, track INTEGER NOT NULL REFERENCES tracks ON DELETE CASCADE,
        played INTEGER NOT NULL, occurrence INTEGER NOT NULL,
        PRIMARY KEY(user, source, track, played, occurrence))""",
    """CREATE TABLE IF NOT EXISTS navidrome_imported_counts (
        user INTEGER NOT NULL REFERENCES users ON DELETE CASCADE,
        source TEXT NOT NULL, track INTEGER NOT NULL REFERENCES tracks ON DELETE CASCADE,
        play_count INTEGER NOT NULL, last_played INTEGER,
        PRIMARY KEY(user, source, track))""",
)


class ImportError(ValueError):
    """An invalid or unsupported local backup."""


def open_database(path, *, writable=False, snapshot=False):
    path = Path(path).expanduser().resolve(strict=True)
    if not path.is_file():
        raise ImportError("Expected a SQLite database file")
    if snapshot and (Path(str(path) + "-wal").exists() or Path(str(path) + "-journal").exists()):
        raise ImportError("Use a completed Navidrome backup, not its live database")
    uri = path.as_uri() + ("?mode=rw" if writable else "?mode=ro")
    if snapshot:
        uri += "&immutable=1"
    db = sqlite3.connect(uri, uri=True, timeout=10)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA trusted_schema=OFF")
    db.execute("PRAGMA foreign_keys=ON")
    if not writable:
        db.execute("PRAGMA query_only=ON")
    return db


def columns(db, table):
    # Only ordinary tables are accepted from the foreign database. Table names
    # are constants at call sites, not values supplied by the source file.
    if not db.execute("SELECT 1 FROM sqlite_schema WHERE name=? AND type='table' "
                      "AND sql NOT LIKE 'CREATE VIRTUAL TABLE%'", (table,)).fetchone():
        return set()
    return {r["name"] for r in db.execute(f'PRAGMA table_info("{table}")')}


def require_columns(db, table, needed):
    available = columns(db, table)
    if not set(needed) <= available:
        raise ImportError(f"Unsupported database schema: {table}")
    return available


def normal(value):
    return " ".join(unicodedata.normalize("NFC", str(value or "")).casefold().split())


def path_parts(value):
    # Source paths serve only as strings for matching. Never open these paths.
    if not isinstance(value, str) or not value or "\0" in value:
        return None
    path = PurePosixPath(value.replace("\\", "/"))
    if ".." in path.parts:
        return None
    return path


def metadata_key(row):
    fields = tuple(normal(row[k]) for k in ("title", "artist", "album"))
    return fields if all(fields) else None


def duration_matches(old, new):
    try:
        a, b = float(old["duration"]), float(new["duration"])
        return math.isfinite(a) and math.isfinite(b) and a > 0 and b > 0 and abs(a-b) <= 2
    except (TypeError, ValueError):
        return False


def number_matches(old, new, key):
    # Null and zero represent an unknown track/disc number.
    a, b = old[key], new[key]
    return not a or not b or str(a) == str(b)


class Matcher:
    def __init__(self, yam, source_root=None):
        self.paths, self.tags = defaultdict(list), defaultdict(list)
        self.source_root = path_parts(source_root) if source_root else None
        if source_root and (self.source_root is None or not self.source_root.is_absolute()):
            raise ImportError("--source-root must be an absolute Navidrome library path")
        for row in yam.execute("SELECT id,root,path,title,artist,album,track_number,disc_number,duration "
                               "FROM available_tracks ORDER BY id"):
            path, root = path_parts(row["path"]), path_parts(row["root"])
            if path and root:
                self.paths[path].append(row)
                if path.is_relative_to(root):
                    self.paths[path.relative_to(root)].append(row)
            key = metadata_key(row)
            if key:
                self.tags[key].append(row)

    @staticmethod
    def compatible(old, new):
        return duration_matches(old, new) and all(number_matches(old, new, k)
                                               for k in ("track_number", "disc_number"))

    def match(self, row):
        path = path_parts(row["path"])
        candidates = {}
        key = metadata_key(row)
        if path:
            paths = [path]
            if self.source_root and path.is_relative_to(self.source_root):
                paths.append(path.relative_to(self.source_root))
            for p in paths:
                for new in self.paths.get(p, ()):
                    if self.compatible(row, new):
                        # A conflicting title/artist/album is evidence of a
                        # replaced file, not a match. Missing tags are okay
                        # only for an otherwise exact path + duration match.
                        if all(not normal(row[k]) or normal(row[k]) == normal(new[k])
                               for k in ("title", "artist", "album")):
                            candidates[new["id"]] = new
        if len(candidates) == 1:
            return next(iter(candidates)), "path"
        if len(candidates) > 1:
            return None, "ambiguous"
        candidates = {new["id"] for new in self.tags.get(key, ())
                      if self.compatible(row, new)} if key else set()
        if len(candidates) == 1:
            return next(iter(candidates)), "metadata"
        return None, "ambiguous" if candidates else "unmatched"


def timestamp(value):
    """Old annotation dates are ISO-8601; current dates are Unix milliseconds."""
    try:
        if isinstance(value, int):
            result = value // 1000 if value >= 10**11 else value
        elif isinstance(value, str) and value:
            date = datetime.fromisoformat(value.replace("Z", "+00:00"))
            result = int(date.replace(tzinfo=timezone.utc).timestamp()
                         if date.tzinfo is None else date.timestamp())
        else:
            return None
        return result if 0 < result <= int(time.time()) + 86400 else None
    except (ValueError, OverflowError, OSError):
        return None


def next_name(db, user, name, reserved):
    name = str(name or "").strip() or "Imported playlist"
    # Don't overwrite an existing Yam playlist with the same name.
    for i in range(10000):
        suffix = "" if i == 0 else " (Navidrome)" if i == 1 else f" (Navidrome {i})"
        candidate = name[:60 - len(suffix)] + suffix
        if (normal(candidate) not in reserved and not db.execute(
                "SELECT 1 FROM playlists WHERE user=? AND name=?", (user, candidate)).fetchone()):
            reserved.add(normal(candidate))
            return candidate
    raise ImportError("Too many playlists with the same name")


def run_import(source, yam, source_user, target_user, *, apply=False, source_root=None, source_name="navidrome"):
    """Return a report and make additive changes only on explicit apply."""
    # Explicit, unique source and destination users; never copy passwords.
    require_columns(source, "user", ("id", "user_name"))
    require_columns(source, "media_file", ("id", "path", "title", "artist", "album", "duration", "track_number", "disc_number"))
    require_columns(source, "annotation", ("user_id", "item_id", "item_type", "starred", "play_count", "play_date"))
    playlist_columns = require_columns(source, "playlist", ("id", "name", "owner_id"))
    require_columns(source, "playlist_tracks", ("id", "playlist_id", "media_file_id"))
    source_row = source.execute("SELECT id FROM user WHERE user_name=?", (source_user,)).fetchone()
    target_row = yam.execute("SELECT id FROM users WHERE name=?", (target_user,)).fetchone()
    if not source_row:
        raise ImportError("Navidrome user not found")
    if not target_row:
        raise ImportError("Yam profile not found; create it and scan the library first")
    sid, uid = source_row[0], target_row[0]
    namespace = source_name + ":" + str(sid)
    stats = Counter({key: 0 for key in (
        "favorites_matched", "favorites_to_add", "history_events_matched", "history_events_to_add",
        "aggregate_tracks", "source_reported_plays", "playlists_to_create", "playlist_entries_to_add",
        "unmatched_annotations", "playlist_entries_unmatched", "playlist_duplicate_entries_skipped",
        "scrobbles_skipped", "smart_playlists_skipped", "deleted_imported_playlists_skipped",
    )})
    matcher = Matcher(yam, source_root)
    matches = {}
    reasons = Counter()
    report = {"mode": "apply" if apply else "dry-run", "source_user": source_user,
              "target_user": target_user, "playlists": [], "unmatched_examples": []}

    def match(external):
        if external not in matches:
            row = source.execute("SELECT path,title,artist,album,duration,track_number,disc_number "
                                 "FROM media_file WHERE id=?", (external,)).fetchone()
            tid, reason = matcher.match(row) if row else (None, "unmatched")
            matches[external] = tid
            reasons[reason] += 1
            if tid is None and len(report["unmatched_examples"]) < 20:
                report["unmatched_examples"].append({"title": row["title"] if row else "(missing source track)",
                    "artist": row["artist"] if row else "", "reason": reason})
        return matches[external]

    # When dry-running an installation never modified by this importer, its
    # private migration ledger may not exist yet; don't create it in preview.
    known_tables = {r[0] for r in yam.execute("SELECT name FROM sqlite_schema WHERE type='table'")}
    if apply:
        for sql in TABLES:
            yam.execute(sql)
        known_tables.update(("navidrome_imported_playlists", "navidrome_imported_plays", "navidrome_imported_counts"))

    annotations = source.execute("SELECT item_id,starred,play_count,play_date FROM annotation "
                                 "WHERE user_id=? AND item_type='media_file' AND "
                                 "(starred=1 OR play_count>0 OR play_date IS NOT NULL)", (sid,))
    counts = {}
    favorites = set()
    for old in annotations:
        tid = match(old["item_id"])
        if tid is None:
            stats["unmatched_annotations"] += 1
            continue
        if old["starred"] == 1 and tid not in favorites:
            favorites.add(tid)
            stats["favorites_matched"] += 1
            existed = yam.execute("SELECT 1 FROM likes WHERE user=? AND track=?", (uid, tid)).fetchone()
            if not existed:
                stats["favorites_to_add"] += 1
                if apply:
                    yam.execute("INSERT OR IGNORE INTO likes(user,track) VALUES(?,?)", (uid, tid))
        last = timestamp(old["play_date"])
        count = old["play_count"] if type(old["play_count"]) is int and old["play_count"] >= 0 else 0
        if count or last:
            before = counts.get(tid, (0, None))
            counts[tid] = (max(count, before[0]), max(last or 0, before[1] or 0) or None)

    # Real scrobbles are individual events. Older backups only provide an
    # aggregate and last-play time; keep that aggregate without fabricating
    # missing historical events or claiming that a track finished.
    events = Counter()
    if columns(source, "scrobbles"):
        require_columns(source, "scrobbles", ("user_id", "media_file_id", "submission_time"))
        for old in source.execute("SELECT media_file_id,submission_time FROM scrobbles WHERE user_id=?", (sid,)):
            tid, played = match(old["media_file_id"]), timestamp(old["submission_time"])
            if tid is None or played is None:
                stats["scrobbles_skipped"] += 1
                continue
            events[tid, played] += 1
    for tid, (count, last) in counts.items():
        stats["aggregate_tracks"] += 1
        stats["source_reported_plays"] += count
        if last and not events[tid, last]:
            events[tid, last] = 1
        if apply:
            yam.execute("""INSERT INTO navidrome_imported_counts VALUES(?,?,?,?,?)
                ON CONFLICT(user,source,track) DO UPDATE SET
                play_count=max(play_count,excluded.play_count),
                last_played=nullif(max(coalesce(last_played,0),coalesce(excluded.last_played,0)),0)""",
                (uid, namespace, tid, count, last))
    for (tid, played), count in sorted(events.items(), key=lambda item: (item[0][1], item[0][0])):
        existing = 0
        if "navidrome_imported_plays" in known_tables:
            existing = yam.execute("SELECT count(*) FROM navidrome_imported_plays WHERE user=? AND source=? "
                                   "AND track=? AND played=? AND occurrence<=?", (uid, namespace, tid, played, count)).fetchone()[0]
        stats["history_events_matched"] += count
        stats["history_events_to_add"] += count - existing
        if apply:
            for occurrence in range(1, count+1):
                cursor = yam.execute("INSERT OR IGNORE INTO navidrome_imported_plays VALUES(?,?,?,?,?)",
                                     (uid, namespace, tid, played, occurrence))
                if cursor.rowcount:
                    yam.execute("INSERT INTO history(user,track,played) VALUES(?,?,?)", (uid, tid, played))

    reserved = set()
    rules = "rules" if "rules" in playlist_columns else "NULL AS rules"
    for playlist in source.execute(f"SELECT id,name,{rules} FROM playlist WHERE owner_id=? ORDER BY name,id", (sid,)):
        if playlist["rules"] and str(playlist["rules"]).strip():
            stats["smart_playlists_skipped"] += 1
            continue
        pid = None
        if "navidrome_imported_playlists" in known_tables:
            remembered = yam.execute("SELECT playlist FROM navidrome_imported_playlists "
                                     "WHERE user=? AND source=? AND external_id=?", (uid, namespace, playlist["id"])).fetchone()
            if remembered:
                pid = remembered[0]
                if pid is None:
                    stats["deleted_imported_playlists_skipped"] += 1
                    continue
        entry_ids = []
        seen = set()
        missed = duplicate = 0
        for entry in source.execute("SELECT media_file_id FROM playlist_tracks WHERE playlist_id=? ORDER BY id", (playlist["id"],)):
            tid = match(entry[0])
            if tid is None:
                missed += 1
            elif tid in seen:
                duplicate += 1
            else:
                seen.add(tid)
                entry_ids.append(tid)
        if pid is None:
            name = next_name(yam, uid, playlist["name"], reserved)
            stats["playlists_to_create"] += 1
            if apply:
                pid = yam.execute("INSERT INTO playlists(user,name) VALUES(?,?)", (uid, name)).lastrowid
                yam.execute("INSERT INTO navidrome_imported_playlists VALUES(?,?,?,?)",
                            (uid, namespace, playlist["id"], pid))
        else:
            name = yam.execute("SELECT name FROM playlists WHERE id=? AND user=?", (pid, uid)).fetchone()[0]
        existing = {r[0] for r in yam.execute("SELECT track FROM entries WHERE playlist=?", (pid,))} if pid else set()
        additions = [tid for tid in entry_ids if tid not in existing]
        if apply:
            yam.executemany("INSERT OR IGNORE INTO entries(playlist,track) VALUES(?,?)", ((pid, tid) for tid in additions))
        stats["playlist_entries_to_add"] += len(additions)
        stats["playlist_entries_unmatched"] += missed
        stats["playlist_duplicate_entries_skipped"] += duplicate
        report["playlists"].append({"name": name, "matched": len(entry_ids), "to_add": len(additions),
                                    "unmatched": missed, "duplicates": duplicate})
    report["track_matches"] = dict(reasons)
    report["counts"] = dict(stats)
    return report


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--backup", type=Path, required=True, help="Completed Navidrome backup .db (read only)")
    parser.add_argument("--yam-db", type=Path, default=Path(os.environ.get("DATA_DIR", "data")) / "library.db")
    parser.add_argument("--source-user", required=True, help="Navidrome username")
    parser.add_argument("--target-user", required=True, help="Existing Yam profile name")
    parser.add_argument("--source-root", help="Optional old absolute Navidrome library root")
    parser.add_argument("--source-name", default="navidrome", help="Stable label if migrating distinct servers")
    parser.add_argument("--apply", action="store_true", help="Write the additive import (default is read-only report)")
    args = parser.parse_args(argv)
    try:
        if args.backup.samefile(args.yam_db):
            raise ImportError("Source and Yam database must be separate files")
        with closing(open_database(args.backup, snapshot=True)) as source, closing(open_database(args.yam_db, writable=args.apply)) as yam:
            # Keep all matches + writes within a consistent snapshot. Roll back
            # the entire apply if any unsupported/malformed data is detected.
            source.execute("BEGIN")
            with yam:
                yam.execute("BEGIN IMMEDIATE" if args.apply else "BEGIN")
                report = run_import(source, yam, args.source_user, args.target_user,
                                    apply=args.apply, source_root=args.source_root, source_name=args.source_name)
    except (ImportError, sqlite3.Error, OSError, TypeError, ValueError) as exc:
        parser.exit(1, f"Import failed without committing changes: {exc}\n")
    print(json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
