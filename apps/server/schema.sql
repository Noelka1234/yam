PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS tracks (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    root TEXT NOT NULL, path TEXT UNIQUE NOT NULL, stamp TEXT NOT NULL,
    title TEXT NOT NULL, artist TEXT NOT NULL, album TEXT NOT NULL,
    album_artist TEXT NOT NULL, genre TEXT, year TEXT,
    track_number INTEGER, disc_number INTEGER, duration REAL NOT NULL,
    format TEXT NOT NULL, art TEXT,
    album_artist_tag TEXT, release_id TEXT, compilation INTEGER NOT NULL DEFAULT 0,
    album_tag_version INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS album_members (
    track INTEGER PRIMARY KEY REFERENCES tracks ON DELETE CASCADE,
    album_id TEXT NOT NULL, album_title TEXT NOT NULL, album_artist TEXT NOT NULL
);
-- A mounted directory can briefly look empty after a NAS restart. Removing
-- rows here would cascade through listening history, likes and playlists.
CREATE TABLE IF NOT EXISTS unavailable (
    track INTEGER PRIMARY KEY REFERENCES tracks ON DELETE CASCADE,
    since INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE VIEW IF NOT EXISTS available_tracks AS
    SELECT t.* FROM tracks t WHERE NOT EXISTS (
        SELECT 1 FROM unavailable u WHERE u.track=t.id
    );
CREATE TRIGGER IF NOT EXISTS restore_track AFTER UPDATE OF stamp ON tracks
BEGIN
    DELETE FROM unavailable WHERE track=NEW.id;
END;
CREATE TABLE IF NOT EXISTS audio_features (
    track INTEGER PRIMARY KEY REFERENCES tracks ON DELETE CASCADE,
    version INTEGER NOT NULL,
    failed INTEGER NOT NULL DEFAULT 0,
    bpm REAL, energy REAL, loudness_db REAL, musical_key TEXT,
    centroid_hz REAL, flatness REAL, bass REAL, dynamics_db REAL, pulse REAL
);
CREATE TRIGGER IF NOT EXISTS invalidate_audio AFTER UPDATE OF stamp ON tracks
WHEN NEW.stamp != OLD.stamp
BEGIN
    DELETE FROM audio_features WHERE track=NEW.id;
END;
CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY, name TEXT UNIQUE COLLATE NOCASE NOT NULL,
    salt BLOB NOT NULL, password BLOB NOT NULL, admin INTEGER NOT NULL,
    theme TEXT DEFAULT 'glass', playback TEXT DEFAULT '{}'
);
-- Only a local shell can issue a setup link; store the digest, not the token.
CREATE TABLE IF NOT EXISTS bootstrap_token (
    id INTEGER PRIMARY KEY CHECK(id=1), digest BLOB NOT NULL, expires INTEGER NOT NULL
);
-- Existing installations never retain a usable onboarding capability.
DELETE FROM bootstrap_token WHERE EXISTS(SELECT 1 FROM users);
CREATE TABLE IF NOT EXISTS sessions (
    digest BLOB PRIMARY KEY, user INTEGER REFERENCES users ON DELETE CASCADE,
    expires INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS likes (
    user INTEGER REFERENCES users ON DELETE CASCADE,
    track INTEGER REFERENCES tracks ON DELETE CASCADE,
    UNIQUE(user,track)
);
CREATE TABLE IF NOT EXISTS history (
    user INTEGER REFERENCES users ON DELETE CASCADE,
    track INTEGER REFERENCES tracks ON DELETE CASCADE,
    played INTEGER DEFAULT (unixepoch())
);
CREATE INDEX IF NOT EXISTS plays ON history(user,played DESC);
CREATE TABLE IF NOT EXISTS playlists (
    id INTEGER PRIMARY KEY AUTOINCREMENT, user INTEGER REFERENCES users ON DELETE CASCADE,
    name TEXT NOT NULL COLLATE NOCASE, UNIQUE(user,name)
);
CREATE TABLE IF NOT EXISTS entries (
    playlist INTEGER REFERENCES playlists ON DELETE CASCADE,
    track INTEGER REFERENCES tracks ON DELETE CASCADE,
    UNIQUE(playlist,track)
);
CREATE TABLE IF NOT EXISTS equalizers (
    user INTEGER PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    settings TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS profile_keys (
    user INTEGER PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    key TEXT NOT NULL DEFAULT (lower(hex(randomblob(16))))
);
CREATE TRIGGER IF NOT EXISTS new_profile_key AFTER INSERT ON users
BEGIN
    INSERT INTO profile_keys(user) VALUES(NEW.id);
END;
INSERT OR IGNORE INTO profile_keys(user) SELECT id FROM users;
-- A small checkpoint never rewrites the user's entire queue.
CREATE TABLE IF NOT EXISTS playback_cursors (
    user INTEGER PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    revision TEXT NOT NULL,
    queue_length INTEGER NOT NULL,
    current_index INTEGER NOT NULL,
    position REAL NOT NULL
);

-- User-initiated transfer; separate from the passive resume cursor so another
-- device's ordinary listening cannot silently replace a prepared handoff.
CREATE TABLE IF NOT EXISTS playback_handoffs (
    user INTEGER PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    token TEXT NOT NULL, state TEXT NOT NULL,
    created INTEGER NOT NULL DEFAULT (unixepoch())
);

-- Music-taste priors are not synthetic listening history and never enter Replay.
CREATE TABLE IF NOT EXISTS taste_manual (
    user INTEGER NOT NULL REFERENCES users ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK(kind IN ('artists', 'genres')),
    value TEXT NOT NULL,
    PRIMARY KEY(user,kind,value)
);
CREATE TABLE IF NOT EXISTS taste_import (
    user INTEGER NOT NULL REFERENCES users ON DELETE CASCADE,
    artist TEXT NOT NULL, title TEXT NOT NULL, album TEXT NOT NULL,
    weight REAL NOT NULL CHECK(weight > 0 AND weight <= 4),
    PRIMARY KEY(user,artist,title,album)
);
