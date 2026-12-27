import hashlib
import json
import sqlite3
import subprocess
import sys
from pathlib import Path

import pytest


def digest(path):
    return hashlib.sha256(path.read_bytes()).digest()


@pytest.fixture
def backup_and_yam(tmp_path):
    backup = tmp_path / 'navidrome-backup.db'
    yam = tmp_path / 'library.db'
    with sqlite3.connect(backup) as db:
        db.executescript('''
            CREATE TABLE user(id TEXT PRIMARY KEY, user_name TEXT, password TEXT);
            CREATE TABLE media_file(id TEXT PRIMARY KEY,path TEXT,title TEXT,artist TEXT,album TEXT,
                duration REAL, track_number INTEGER,disc_number INTEGER);
            CREATE TABLE annotation(user_id TEXT,item_id TEXT,item_type TEXT,starred INTEGER,
                play_count INTEGER,play_date);
            CREATE TABLE playlist(id TEXT PRIMARY KEY,name TEXT,owner_id TEXT,rules TEXT);
            CREATE TABLE playlist_tracks(id INTEGER,playlist_id TEXT,media_file_id TEXT);
            CREATE TABLE scrobbles(id INTEGER PRIMARY KEY,user_id TEXT,media_file_id TEXT,submission_time INTEGER);
            INSERT INTO user VALUES ('nd1','alice','private password hash'),('nd2','bob','private hash');
            INSERT INTO media_file VALUES
                ('t1','The Artist/Record/01.flac','Title','The Artist','Record',181.5,1,1),
                ('t2','/old/path/02.flac','Track Two','The Artist','Record',192,2,1),
                ('t3','unknown/03.flac','Missing','Artist','Album',250,3,1),
                ('t4','unknown/04.flac','Ambiguous','Artist','Album',200,4,1),
                ('t5','Wrong Album/01.flac','Unavailable','Artist','Wrong Album',180,1,1);
            INSERT INTO annotation VALUES
                ('nd1','t1','media_file',1,5,1700000000000),
                ('nd1','t2','media_file',1,12,'2023-10-27 12:00:00+00:00'),
                ('nd1','t3','media_file',1,1,NULL),
                ('nd1','t4','media_file',1,1,NULL),
                ('nd1','t5','media_file',1,1,NULL),
                ('nd2','t1','media_file',1,100,1700000000000),
                ('nd1','t1','album',1,100,1700000000000);
            INSERT INTO playlist VALUES ('p1','Work','nd1',NULL),('p2','Secret','nd2',NULL),('p3','Smart','nd1','{"all":[]}');
            INSERT INTO playlist_tracks VALUES (1,'p1','t2'),(2,'p1','t1'),(3,'p1','t2'),
                (4,'p1','t3'),(5,'p1','t4'),(1,'p2','t1');
            INSERT INTO scrobbles VALUES (1,'nd1','t1',1699999990),(2,'nd1','t1',1700000000),
                (3,'nd2','t2',1700000000),(4,'nd1','t1',1700000000);
        ''')
    with sqlite3.connect(yam) as db:
        db.executescript(Path('apps/server/schema.sql').read_text())
        db.execute('ALTER TABLE history ADD COLUMN outcome TEXT')
        db.execute("INSERT INTO users(id,name,salt,password,admin) VALUES (1,'Alex',x'01',x'02',1),(2,'Jay',x'03',x'04',0)")
        db.executemany('''INSERT INTO tracks(id,root,path,stamp,title,artist,album,album_artist,duration,format,track_number,disc_number)
            VALUES(?, '/music', ?, 'x', ?, ?, ?, ?, ?, 'flac', ?,1)''', [
            (1, '/music/The Artist/Record/01.flac','Title','The Artist','Record','The Artist',181.8,1),
            (2, '/music/new/02.flac','Track Two','The Artist','Record','The Artist',192,2),
            (3, '/music/edition1/04.flac','Ambiguous','Artist','Album','Artist',200,4),
            (4, '/music/edition2/04.flac','Ambiguous','Artist','Album','Artist',200,4),
            (5, '/music/Wrong Album/01.flac','Unavailable','Artist','Wrong Album','Artist',180,1),
        ])
        db.execute('INSERT INTO unavailable(track) VALUES(5)')
        db.execute("INSERT INTO playlists(user,name) VALUES(1,'Work')")
        db.execute('INSERT INTO entries VALUES(1,3)')
        db.execute("INSERT INTO history(user,track,played,outcome) VALUES(1,3,1800000000,'finish')")
        db.execute('INSERT INTO likes VALUES(2,2)')
    return backup, yam


def import_cli(backup, yam, *args):
    return subprocess.run([sys.executable, '-m', 'apps.server.navidrome_import', '--backup', str(backup),
        '--yam-db', str(yam), '--source-user', 'alice', '--target-user', 'Alex', *args],
        capture_output=True, text=True, check=False)


def test_preview_and_repeated_apply(backup_and_yam):
    backup, yam = backup_and_yam
    original_backup, original_yam = digest(backup), digest(yam)
    preview = import_cli(backup, yam)
    assert preview.returncode == 0, preview.stderr
    report = json.loads(preview.stdout)
    assert report['mode'] == 'dry-run'
    assert report['track_matches'] == {'path': 1, 'metadata': 1, 'unmatched': 2, 'ambiguous': 1}
    assert report['counts']['favorites_to_add'] == 2
    assert report['counts']['history_events_to_add'] == 4
    assert report['counts']['source_reported_plays'] == 17
    assert report['counts']['smart_playlists_skipped'] == 1
    assert report['playlists'] == [{'name':'Work (Navidrome)', 'matched':2,'to_add':2,'unmatched':2,'duplicates':1}]
    assert digest(backup) == original_backup
    assert digest(yam) == original_yam
    for _ in range(2):
        applied = import_cli(backup, yam, '--apply')
        assert applied.returncode == 0, applied.stderr
    assert digest(backup) == original_backup
    with sqlite3.connect(yam) as db:
        assert db.execute('SELECT user,track FROM likes ORDER BY user,track').fetchall() == [(1,1),(1,2),(2,2)]
        assert db.execute('SELECT name FROM playlists ORDER BY id').fetchall() == [('Work',),('Work (Navidrome)',)]
        assert db.execute('SELECT track FROM entries WHERE playlist=1').fetchall() == [(3,)]
        assert db.execute('SELECT track FROM entries WHERE playlist=2 ORDER BY rowid').fetchall() == [(2,),(1,)]
        assert db.execute('SELECT track,play_count FROM navidrome_imported_counts ORDER BY track').fetchall() == [(1,5),(2,12)]
        assert db.execute('SELECT track,played,outcome FROM history ORDER BY played,rowid').fetchall() == [
            (2,1698408000,None),(1,1699999990,None),(1,1700000000,None),(1,1700000000,None),(3,1800000000,'finish')]
        assert not db.execute('SELECT 1 FROM history WHERE user=2').fetchone()
    again = import_cli(backup, yam)
    assert again.returncode == 0, again.stderr
    counts = json.loads(again.stdout)['counts']
    assert counts['favorites_to_add'] == counts['history_events_to_add'] == counts['playlist_entries_to_add'] == 0


def test_older_backup_and_wrong_profile(backup_and_yam):
    backup,yam = backup_and_yam
    with sqlite3.connect(backup) as db:
        db.execute('DROP TABLE scrobbles')
    denied = import_cli(backup,yam,'--target-user','Absent','--apply')
    assert denied.returncode == 1
    applied = import_cli(backup,yam,'--apply')
    assert applied.returncode == 0, applied.stderr
    assert json.loads(applied.stdout)['counts']['history_events_to_add'] == 2
    with sqlite3.connect(yam) as db:
        assert db.execute('SELECT count(*) FROM history').fetchone()[0] == 3


def test_reject_live_wal_and_wrong_source(backup_and_yam):
    backup,yam = backup_and_yam
    Path(str(backup)+'-wal').touch()
    rejected = import_cli(backup,yam,'--apply')
    assert rejected.returncode == 1 and 'completed Navidrome backup' in rejected.stderr
    Path(str(backup)+'-wal').unlink()
    with sqlite3.connect(backup) as db:
        db.execute('DROP TABLE playlist_tracks')
    rejected = import_cli(backup,yam,'--apply')
    assert rejected.returncode == 1 and 'Unsupported database schema' in rejected.stderr
    with sqlite3.connect(yam) as db:
        assert db.execute("SELECT 1 FROM sqlite_schema WHERE name='navidrome_imported_plays'").fetchone() is None
