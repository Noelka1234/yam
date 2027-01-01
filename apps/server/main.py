"""Single-process Yam HTTP server."""

import asyncio
import hashlib
import hmac
import json
import math
import os
import re
import secrets
import sqlite3
import tempfile
import time
import wave
from contextlib import closing
from datetime import datetime, timezone
from pathlib import Path

from aiohttp import web

from . import artists, audio, bootstrap, dj_cues, lyrics, portraits, taste
from .artist_page import artist_stats
from .library import Library, connect, file_stamp
from .mixes import (AUTOPLAY_EXCLUSIONS, DJ_EXCLUSIONS, DJ_MOODS, DJ_STYLES,
                    TIMED_CANDIDATES, Recommendations, autoplay_batch, daily_mixes, dj_batch,
                    song_radio, timed_mix)
from .replay import PERIODS, listening_report

WEB = Path(__file__).resolve().parents[1] / "web"
DB = web.AppKey("db", sqlite3.Connection)
LIB = web.AppKey("library", Library)
ATTEMPTS = web.AppKey("attempts", dict)
HASH_SLOTS = web.AppKey("hash_slots", asyncio.Semaphore)
ENCODERS = web.AppKey("encoders", asyncio.Semaphore)
WAVEFORM_SLOT = web.AppKey("waveform_slot", asyncio.Semaphore)
WAVEFORMS = web.AppKey("waveforms", dict)
DJ_CUES = web.AppKey("dj_cues", dj_cues.CueCache)
PRESENCE = web.AppKey("playback_presence", dict)
PRESENCE_TTL = 45
PRESENCE_PER_PROFILE = 16
PRESENCE_MAX = 1024
BODY = web.RequestKey("body", dict)
USER = web.RequestKey("user", sqlite3.Row)
UID = web.RequestKey("uid", int)
TTL = 30 * 86400
routes = web.RouteTableDef()
reply = web.json_response


def require(condition, message="Invalid request", status=400):
    if not condition:
        raise Problem(message, status)


class Problem(Exception):
    def __init__(self, message, status):
        self.message, self.status = message, status


def session_id(request):
    return hashlib.sha256(request.cookies.get("session", "").encode()).digest()


def current_user(request):
    return (
        request.app[DB]
        .execute(
            """
        SELECT users.id,name,admin,theme,profile_keys.key AS profileKey
        FROM sessions JOIN users ON sessions.user=users.id
        JOIN profile_keys ON profile_keys.user=users.id
        WHERE digest=? AND expires>unixepoch()
    """,
            (session_id(request),),
        )
        .fetchone()
    )


@web.middleware
async def guard(request, handler):
    try:
        if request.path.startswith("/api/"):
            origin = request.headers.get("Origin")
            if origin:
                require(
                    origin.lower() == expected_origin(request),
                    "Cross-origin request rejected",
                    403,
                )
            if request.method in ("POST", "PUT", "PATCH"):
                require(request.content_type == "application/json", "Send JSON", 415)
                request[BODY] = await request.json()
                require(isinstance(request[BODY], dict))
            if request.path not in ("/api/status", "/api/login", "/api/setup"):
                user = current_user(request)
                require(user, "Sign in again", 401)
                expected = request.headers.get("X-Yam-Profile")
                if expected is not None:
                    require(
                        expected == user["profileKey"],
                        "Profile changed. Sign in again.",
                        409,
                    )
                request[USER], request[UID] = user, user["id"]
        return await handler(request)
    except Problem as exc:
        return reply({"error": exc.message}, status=exc.status)
    except sqlite3.IntegrityError:
        return reply({"error": "Name already in use or item unavailable"}, status=409)
    except (ValueError, OverflowError):
        return reply({"error": "Invalid value"}, status=400)


def expected_origin(request):
    scheme = "https" if request.secure or os.getenv("SECURE_COOKIE") == "1" else "http"
    return f"{scheme}://{request.host.lower()}"


async def headers(request, response):
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers.setdefault(
        "Content-Security-Policy",
        "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; "
        "connect-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'",
    )
    response.headers["Cache-Control"] = (
        "private, no-store"
        if request.path.startswith("/api/") or request.path == "/custom-host"
        else "no-cache"
    )


def name_of(body):
    name = body.get("name")
    require(
        isinstance(name, str) and 1 <= len(name.strip()) <= 60,
        "Enter a name (1–60 characters)",
    )
    return name.strip()


def derive(password, salt):
    return hashlib.scrypt(
        password.encode(), salt=salt, n=2**15, r=8, p=2, maxmem=67108864
    )


def rate_limit(request):
    attempts, ip = request.app[ATTEMPTS], request.remote
    now = time.monotonic()
    if len(attempts) >= 1024:
        for key in list(attempts):
            if not attempts[key] or attempts[key][-1] <= now - 60:
                del attempts[key]
    attempts[ip] = [t for t in attempts.get(ip, []) if t > now - 60]
    require(len(attempts[ip]) < 12, "Too many attempts. Try again in a minute.", 429)
    attempts[ip].append(now)


@routes.get("/api/status")
async def status(request):
    first = not request.app[DB].execute("SELECT 1 FROM users LIMIT 1").fetchone()
    return reply(
        {
            "application": "Yam",
            "apiVersion": 2,
            "setup": first,
            "authenticated": bool(current_user(request)),
            "keyRequired": first and bool(os.getenv("SETUP_KEY")),
            "localSetupRequired": first and not bool(os.getenv("SETUP_KEY")),
        }
    )


@routes.post("/api/login")
@routes.post("/api/setup")
@routes.post("/api/users")
async def account(request):
    db, body = request.app[DB], request[BODY]
    login = request.path.endswith("/login")
    setup = request.path.endswith("/setup")
    if setup:
        require(
            not db.execute("SELECT 1 FROM users").fetchone(), "Already configured", 409
        )
    elif not login:
        require(request[USER]["admin"], "Administrator only", 403)
    name = name_of(body)
    password = body.get("password")
    require(
        isinstance(password, str) and 8 <= len(password) <= 256,
        "Use 8–256 password characters",
    )
    if setup:
        configured_key = os.getenv("SETUP_KEY", "")
        if configured_key:
            rate_limit(request)
            require(
                secrets.compare_digest(
                    str(body.get("key", "")).encode(), configured_key.encode()
                ),
                "Incorrect setup key", 403,
            )
        else:
            require(
                bootstrap.valid_token(db, body.get("setupToken")),
                "Open a fresh setup link generated on the server.", 403,
            )
            # Do not let unauthenticated traffic from a shared proxy exhaust
            # the valid link's rate limit before the owner can use it.
            rate_limit(request)
    else:
        rate_limit(request)
    row = (
        db.execute("SELECT * FROM users WHERE name=?", (name,)).fetchone()
        if login
        else None
    )
    salt = row["salt"] if row else secrets.token_bytes(16)
    async with request.app[HASH_SLOTS]:
        hashed = await asyncio.to_thread(derive, password, salt)
    with db:
        if login:
            require(
                row and hmac.compare_digest(hashed, row["password"]),
                "Incorrect name or password",
                401,
            )
            uid = row["id"]
            require(
                db.execute(
                    "SELECT 1 FROM users WHERE id=? AND password=?", (uid, hashed)
                ).fetchone(),
                "Password changed. Sign in again.",
                401,
            )
        else:
            if setup:
                # The local issuing process and concurrent HTTP requests
                # compete under the same SQLite write lock. Revalidate after
                # hashing so a rotated or expired token cannot create a user.
                db.execute("BEGIN IMMEDIATE")
                require(
                    not db.execute("SELECT 1 FROM users").fetchone(),
                    "Already configured", 409,
                )
                if not configured_key:
                    require(
                        bootstrap.valid_token(db, body.get("setupToken")),
                        "Open a fresh setup link generated on the server.", 403,
                    )
            uid = db.execute(
                "INSERT INTO users(name,salt,password,admin,theme) VALUES(?,?,?,?,'glass')",
                (name, salt, hashed, setup),
            ).lastrowid
            if setup:
                db.execute("DELETE FROM bootstrap_token")
            if not setup:
                return reply({"id": uid}, status=201)
        token = secrets.token_urlsafe(32)
        db.execute(
            "DELETE FROM sessions WHERE expires<=unixepoch() OR digest=?",
            (session_id(request),),
        )
        db.execute(
            "INSERT INTO sessions VALUES(?,?,unixepoch()+?)",
            (hashlib.sha256(token.encode()).digest(), uid, TTL),
        )
    request.app[ATTEMPTS].pop(request.remote, None)
    response = reply({"id": uid})
    response.set_cookie(
        "session",
        token,
        httponly=True,
        samesite="Strict",
        max_age=TTL,
        secure=request.secure or os.getenv("SECURE_COOKIE") == "1",
    )
    return response


@routes.post("/api/logout")
async def logout(request):
    db = request.app[DB]
    with db:
        db.execute("DELETE FROM sessions WHERE digest=?", (session_id(request),))
    response = reply({})
    response.del_cookie("session")
    return response


@routes.put("/api/me/password")
async def change_password(request):
    db, uid, body = request.app[DB], request[UID], request[BODY]
    old, new = body.get("current"), body.get("password")
    require(
        isinstance(old, str) and 8 <= len(old) <= 256, "Enter your current password"
    )
    require(
        isinstance(new, str) and 8 <= len(new) <= 256 and old != new,
        "Choose a different password of 8–256 characters",
    )
    rate_limit(request)
    row = db.execute("SELECT salt,password FROM users WHERE id=?", (uid,)).fetchone()
    salt = secrets.token_bytes(16)
    async with request.app[HASH_SLOTS]:
        existing = await asyncio.to_thread(derive, old, row["salt"])
        require(
            hmac.compare_digest(existing, row["password"]),
            "Incorrect current password",
            403,
        )
        password = await asyncio.to_thread(derive, new, salt)
    with db:
        require(current_user(request), "Sign in again", 401)
        updated = db.execute(
            "UPDATE users SET salt=?,password=? WHERE id=? AND password=?",
            (salt, password, uid, existing),
        )
        require(updated.rowcount, "Password changed. Sign in again.", 409)
        db.execute(
            "DELETE FROM sessions WHERE user=? AND digest!=?",
            (uid, session_id(request)),
        )
    request.app[ATTEMPTS].pop(request.remote, None)
    return reply({})


@routes.post("/api/me/signout-others")
async def signout_others(request):
    db = request.app[DB]
    with db:
        db.execute(
            "DELETE FROM sessions WHERE user=? AND digest!=?",
            (request[UID], session_id(request)),
        )
    return reply({})


@routes.get("/api/me")
async def profile(request):
    db, uid = request.app[DB], request[UID]
    data = dict(request[USER])
    data["sessions"] = db.execute(
        "SELECT count(*) FROM sessions WHERE user=? AND expires>unixepoch()", (uid,)
    ).fetchone()[0]
    data["playback"] = json.loads(
        db.execute("SELECT playback FROM users WHERE id=?", (uid,)).fetchone()[0]
    )
    cursor = db.execute(
        "SELECT * FROM playback_cursors WHERE user=?", (uid,)
    ).fetchone()
    if cursor:
        data["playback"].update(
            index=cursor["current_index"], position=cursor["position"]
        )
        data["playbackRevision"] = cursor["revision"]
    eq = db.execute("SELECT settings FROM equalizers WHERE user=?", (uid,)).fetchone()
    data["eq"] = json.loads(eq[0]) if eq else {"enabled": False, "bands": [0] * 10}
    data["profiles"] = [r[0] for r in db.execute("SELECT name FROM users ORDER BY id")]
    data["likes"] = [
        r[0]
        for r in db.execute(
            """SELECT track FROM likes JOIN available_tracks ON track=id
            WHERE user=? ORDER BY likes.rowid DESC""",
            (uid,),
        )
    ]
    data["history"] = [
        dict(r)
        for r in db.execute(
            """SELECT track,played FROM history JOIN available_tracks ON track=id
            WHERE user=? ORDER BY history.played DESC,history.rowid DESC LIMIT 200""",
            (uid,),
        )
    ]
    lists = {}
    for pid, name, track in db.execute(
        """
        SELECT p.id,p.name,e.track FROM playlists p LEFT JOIN entries e ON e.playlist=p.id
        AND e.track NOT IN (SELECT track FROM unavailable)
        WHERE p.user=? ORDER BY p.id,e.rowid""",
        (uid,),
    ):
        item = lists.setdefault(pid, {"id": pid, "name": name, "tracks": []})
        if track:
            item["tracks"].append(track)
    data["playlists"] = list(lists.values())
    return reply(data)


@routes.put("/api/me")
async def update(request):
    db, uid, body = request.app[DB], request[UID], request[BODY]
    result = {}
    with db:
        if "eq" in body:
            eq = body["eq"]
            require(isinstance(eq, dict) and type(eq.get("enabled")) is bool)
            bands = eq.get("bands")
            require(
                isinstance(bands, list)
                and len(bands) == 10
                and all(type(v) is int and -12 <= v <= 12 for v in bands)
            )
            db.execute(
                "INSERT OR REPLACE INTO equalizers VALUES (?,?)",
                (uid, json.dumps({"enabled": eq["enabled"], "bands": bands})),
            )
        if "theme" in body:
            require(
                body["theme"]
                in ("ember", "lagoon", "paper", "glass", "glass-light", "glass-dark")
            )
            db.execute("UPDATE users SET theme=? WHERE id=?", (body["theme"], uid))
        if "playback" in body:
            state = body["playback"]
            require(isinstance(state, dict))
            queue = state.get("queue")
            require(
                isinstance(queue, list)
                and len(queue) <= 100000
                and all(type(i) is int and 0 < i < 2**53 for i in queue)
            )
            require(
                type(state.get("index")) is int
                and 0 <= state["index"] < max(1, len(queue))
            )
            pos = state.get("position")
            require(type(pos) in (float, int) and math.isfinite(pos) and 0 <= pos < 1e7)
            db.execute(
                "UPDATE users SET playback=? WHERE id=?",
                (
                    json.dumps(
                        {
                            "queue": queue,
                            "index": state["index"],
                            "position": pos,
                        }
                    ),
                    uid,
                ),
            )
            revision = secrets.token_hex(16)
            db.execute(
                "INSERT OR REPLACE INTO playback_cursors VALUES(?,?,?,?,?)",
                (uid, revision, len(queue), state["index"], pos),
            )
            result["revision"] = revision
    return reply(result)


@routes.patch("/api/playback")
async def checkpoint(request):
    """Only the device holding the latest queue may update its cursor."""
    db, uid, body = request.app[DB], request[UID], request[BODY]
    revision, index, pos = body.get("revision"), body.get("index"), body.get("position")
    require(isinstance(revision, str) and type(index) is int and index >= 0)
    require(type(pos) in (float, int) and math.isfinite(pos) and 0 <= pos < 1e7)
    with db:
        result = db.execute(
            """UPDATE playback_cursors SET current_index=?,position=?
            WHERE user=? AND revision=? AND queue_length>?""",
            (index, pos, uid, revision, index),
        )
    require(result.rowcount, "Playback moved to another device", 409)
    return reply({})


@routes.put("/api/presence")
async def playback_presence(request):
    """Ephemeral, authenticated status only; never alters the resume queue."""
    uid, body = request[UID], request[BODY]
    require(request.headers.get("X-Yam-Profile") == request[USER]["profileKey"],
            "Profile required", 403)
    device, label, state = (body.get(k) for k in ("device", "label", "state"))
    require(isinstance(device, str) and re.fullmatch(r"[a-f0-9]{32}", device))
    require(label in ("Browser", "Android", "iPhone", "Desktop"))
    require(state in ("idle", "playing", "paused", "buffering"))
    song = None
    if state != "idle":
        track, position = body.get("track"), body.get("position")
        require(type(track) is int and 0 < track < 2**53)
        require(type(position) in (float, int) and math.isfinite(position) and 0 <= position < 1e7)
        song = request.app[DB].execute(
            "SELECT id,title,artist,duration FROM available_tracks WHERE id=?",
            (track,),
        ).fetchone()
        require(song, "Track unavailable", 404)
    now = time.monotonic()
    records = request.app[PRESENCE]
    for key, value in list(records.items()):
        if now - value["seen"] >= PRESENCE_TTL:
            del records[key]
    # Revoked sessions cannot be observed, even during the heartbeat TTL.
    active = {r[0] for r in request.app[DB].execute(
        "SELECT digest FROM sessions WHERE user=? AND expires>unixepoch()", (uid,))}
    for key in list(records):
        if key[0] == uid and key[1] not in active:
            del records[key]
    own = (uid, session_id(request), device)
    if state == "idle":
        records.pop(own, None)
    else:
        if own not in records:
            own_keys = [key for key in records if key[0] == uid]
            if len(own_keys) >= PRESENCE_PER_PROFILE:
                records.pop(min(own_keys, key=lambda key: records[key]["seen"]))
            if len(records) >= PRESENCE_MAX:
                records.pop(min(records, key=lambda key: records[key]["seen"]))
        records[own] = {
            "seen": now, "label": label, "state": state,
            "track": dict(song), "position": min(position, song["duration"]),
        }
    # Exclude this exact instance; several browser tabs may share a cookie.
    others = sorted(
        (value for key, value in records.items() if key[0] == uid and key != own),
        key=lambda value: (value["state"] == "playing", value["seen"]), reverse=True,
    )
    return reply({"devices": [
        {key: value for key, value in record.items() if key != "seen"}
        for record in others
    ]})


HANDOFF_TTL = 24 * 60 * 60


def handoff_state(db, state):
    queue, index, pos, repeat = (state.get(k) for k in ("queue", "index", "position", "repeat"))
    require(isinstance(queue, list) and 1 <= len(queue) <= 100000
            and all(type(i) is int and 0 < i < 2**53 for i in queue))
    require(type(index) is int and 0 <= index < len(queue))
    require(type(pos) in (float, int) and math.isfinite(pos) and 0 <= pos < 1e7)
    require(type(repeat) is int and 0 <= repeat <= 2)
    song = db.execute(
        "SELECT id,title,artist,duration FROM available_tracks WHERE id=?",
        (queue[index],),
    ).fetchone()
    require(song, "The current song is unavailable", 404)
    return {
        "queue": queue, "index": index,
        "position": min(pos, song["duration"]), "repeat": repeat,
    }, song


@routes.put("/api/handoff")
async def send_handoff(request):
    """Prepare a frozen resume point, explicitly replacing any pending transfer."""
    db, uid = request.app[DB], request[UID]
    with db:
        state, _ = handoff_state(db, request[BODY])
        db.execute(
            "INSERT OR REPLACE INTO playback_handoffs(user,token,state) VALUES(?,?,?)",
            (uid, secrets.token_hex(16), json.dumps(state)),
        )
    return reply({})


@routes.get("/api/handoff")
async def preview_handoff(request):
    db, uid = request.app[DB], request[UID]
    row = db.execute(
        "SELECT token,state,created FROM playback_handoffs WHERE user=? AND created>unixepoch()-?",
        (uid, HANDOFF_TTL),
    ).fetchone()
    if not row:
        with db:
            db.execute(
                "DELETE FROM playback_handoffs WHERE user=? AND created<=unixepoch()-?",
                (uid, HANDOFF_TTL),
            )
        return reply({"pending": False})
    state, song = handoff_state(db, json.loads(row["state"]))
    return reply({
        "pending": True, "token": row["token"], "created": row["created"],
        "song": {"id": song["id"], "title": song["title"], "artist": song["artist"]},
        "position": state["position"], "count": len(state["queue"]),
    })


@routes.post("/api/handoff/claim")
async def claim_handoff(request):
    """Consume only the transfer previewed by this profile, and fence old cursors."""
    db, uid = request.app[DB], request[UID]
    token = request[BODY].get("token")
    require(isinstance(token, str) and re.fullmatch(r"[a-f0-9]{32}", token))
    with db:
        row = db.execute(
            "SELECT state FROM playback_handoffs WHERE user=? AND token=? AND created>unixepoch()-?",
            (uid, token, HANDOFF_TTL),
        ).fetchone()
        require(row, "Transfer expired or changed. Check again.", 409)
        state, _ = handoff_state(db, json.loads(row["state"]))
        revision = secrets.token_hex(16)
        # Keep legacy playback responses compatible; the explicit claim includes
        # repeat mode, while the ordinary resume cursor uses its original fields.
        playback = {k: state[k] for k in ("queue", "index", "position")}
        db.execute("UPDATE users SET playback=? WHERE id=?", (json.dumps(playback), uid))
        db.execute(
            "INSERT OR REPLACE INTO playback_cursors VALUES(?,?,?,?,?)",
            (uid, revision, len(state["queue"]), state["index"], state["position"]),
        )
        db.execute("DELETE FROM playback_handoffs WHERE user=? AND token=?", (uid, token))
    return reply({"playback": state, "revision": revision})


def item_id(request, key="id"):
    return int(request.match_info[key])


@routes.post("/api/history/{id}")
@routes.put("/api/likes/{id}")
@routes.delete("/api/likes/{id}")
async def mark(request):
    db = request.app[DB]
    pair = request[UID], item_id(request)
    with db:
        if request.method != "DELETE":
            require(
                db.execute(
                    "SELECT 1 FROM available_tracks WHERE id=?", (pair[1],)
                ).fetchone(),
                "Track unavailable",
                404,
            )
        if request.method == "POST":
            cursor = db.execute("INSERT INTO history(user,track) VALUES(?,?)", pair)
            return reply({"play": cursor.lastrowid})
        elif request.method == "PUT":
            db.execute("INSERT OR IGNORE INTO likes VALUES(?,?)", pair)
        else:
            db.execute("DELETE FROM likes WHERE user=? AND track=?", pair)
    return reply({})


@routes.put("/api/history/{id}")
async def outcome(request):
    value = request[BODY].get("outcome")
    track = request[BODY].get("track")
    require(type(track) is int and value in ("skip", "finish"))
    db = request.app[DB]
    with db:
        row = db.execute(
            "UPDATE history SET outcome=? WHERE rowid=? AND user=? AND track=? AND outcome IS NULL",
            (
                value,
                item_id(request),
                request[UID],
                track,
            ),
        )
        require(row.rowcount, "Play unavailable", 404)
    return reply({})


@routes.get("/api/mixes")
async def mixes(request):
    return reply(
        await asyncio.to_thread(daily_mixes, request.app[LIB].data, request[UID])
    )


@routes.get("/api/taste")
async def taste_summary(request):
    return reply(await asyncio.to_thread(taste.summary_for_data, request.app[LIB].data, request[UID]))


@routes.put("/api/taste/manual")
async def set_manual_taste(request):
    try:
        values = taste.normalize_manual(request[BODY])
    except ValueError as exc:
        raise Problem(str(exc), 400) from exc
    taste.replace_manual(request.app[DB], request[UID], values)
    return reply(await asyncio.to_thread(taste.summary_for_data, request.app[LIB].data, request[UID]))


@routes.post("/api/taste/spotify/preview")
@routes.put("/api/taste/spotify")
async def spotify_taste(request):
    try:
        entries = taste.normalize_import(request[BODY])
    except ValueError as exc:
        raise Problem(str(exc), 400) from exc
    db, uid = request.app[DB], request[UID]
    if request.method == 'PUT':
        taste.replace_import(db, uid, entries)
    return reply(await asyncio.to_thread(taste.summary_for_data, request.app[LIB].data, uid, entries))


@routes.post("/api/taste/spotify/likes/preview")
@routes.put("/api/taste/spotify/likes")
async def spotify_saved_likes(request):
    try:
        identities, expected = taste.normalize_likes(request[BODY], apply=request.method == 'PUT')
    except ValueError as exc:
        raise Problem(str(exc), 400) from exc
    result = await asyncio.to_thread(taste.saved_likes, request.app[LIB].data,
                                     request[UID], identities, expected)
    require(result is not None, "Library changed. Preview the saved songs again.", 409)
    return reply(result)


@routes.delete("/api/taste/spotify")
async def remove_spotify_taste(request):
    taste.replace_import(request.app[DB], request[UID], [])
    return reply(await asyncio.to_thread(taste.summary_for_data, request.app[LIB].data, request[UID]))


@routes.post("/api/mixes/timed")
async def preview_timed_mix(request):
    body = request[BODY]
    minutes, mood = body.get("minutes"), body.get("mood", "auto")
    require(type(minutes) is int and 1 <= minutes <= 120, "Choose 1 to 120 whole minutes")
    require(isinstance(mood, str) and mood in DJ_MOODS, "Choose a mix mood")
    return reply(await asyncio.to_thread(
        timed_mix, request.app[LIB].data, request[UID], minutes, mood
    ))


@routes.get("/api/artists/stats")
async def artist_page_stats(request):
    name = request.query.get("name", "")
    require(0 < len(name) <= 1024, "Choose an artist")
    return reply(await asyncio.to_thread(
        artist_stats, request.app[LIB].data, request[UID], name
    ))


@routes.get("/api/replay")
async def replay(request):
    period = request.query.get("days", "7")
    require(period in tuple(map(str, PERIODS)), "Choose 7 or 30 days")
    return reply(await asyncio.to_thread(
        listening_report, request.app[LIB].data, request[UID], int(period)
    ))


@routes.post("/api/dj")
async def dj(request):
    body = request[BODY]
    mood, seed, exclude = body.get("mood", "auto"), body.get("seed"), body.get("exclude", [])
    require(isinstance(mood, str) and mood in DJ_MOODS, "Choose a DJ mood")
    discovery = body.get("discovery", "balanced")
    require(isinstance(discovery, str) and discovery in DJ_STYLES, "Choose a DJ listening style")
    require(seed is None or (type(seed) is int and 0 < seed < 2**63))
    require(isinstance(exclude, list) and len(exclude) <= DJ_EXCLUSIONS and
            all(type(tid) is int and 0 < tid < 2**63 for tid in exclude))
    sections = body.get("sections", False)
    require(type(sections) is bool)
    cache = request.app[DJ_CUES]
    if sections:
        await cache.restore()
    result = await asyncio.to_thread(
        dj_batch, request.app[LIB].data, request[UID], mood, seed, exclude,
        discovery=discovery, cue_maps=cache.snapshot() if sections else None,
        prepare=sections
    )
    if sections:
        ids = result.pop("_prepare",[])
        rows = [request.app[DB].execute(
            "SELECT id,root,path,stamp,duration FROM available_tracks WHERE id=?",(tid,)).fetchone()
            for tid in ids]
        roots = request.app[LIB].roots
        valid = await asyncio.to_thread(lambda: [checked_cue_source(row,roots) for row in rows])
        statuses={}
        for entry in valid:
            if entry is not None:
                tid,path,stamp=entry
                statuses[tid]=cache.request(tid,path,stamp,background=True)["status"]
        result["preparation"]={"ready":sum(statuses.get(tid)=="ready" for tid in result["tracks"]),
            "pending":sum(statuses.get(tid)=="pending" for tid in result["tracks"]),
            "total":len(result["tracks"])}
    return reply(result)


def checked_cue_source(row,roots):
    if not row or not row["duration"] or not 8<=row["duration"]<=dj_cues.MAX_SECONDS:
        return None
    root,path=Path(row["root"]),Path(row["path"])
    try:
        if (root in roots and path.resolve()==path and path.is_relative_to(root)
                and path.is_file() and file_stamp(path)==row["stamp"]):
            return row["id"],path,row["stamp"]
    except (OSError,ValueError,RuntimeError):
        pass
    return None


@routes.post("/api/dj/plan")
async def dj_plan(request):
    """Plan a bounded set of uncommitted successor candidates, never a queue
    mutation. Personal rank comes from the authenticated user's live taste.
    Decoder work is asynchronous and only requested by opt-in DJ."""
    body=request[BODY]
    seed,choices,after=body.get("current"),body.get("choices"),body.get("after",0)
    mood,style=body.get("mood","auto"),body.get("discovery","balanced")
    sections=body.get("sections",True)
    rank_sections=body.get("rankSections",False)
    require(type(sections) is bool and type(rank_sections) is bool)
    valid_id=lambda v:type(v) is int and 0<v<2**63
    require(valid_id(seed) and isinstance(choices,list) and 1<=len(choices)<=4
            and all(valid_id(x) and x!=seed for x in choices)
            and len(set(choices))==len(choices), "Choose up to four DJ successors")
    require(type(after) in (int,float) and math.isfinite(after) and 0<=after<=dj_cues.MAX_SECONDS)
    require(isinstance(mood,str) and mood in DJ_MOODS and isinstance(style,str) and style in DJ_STYLES)
    db=request.app[DB]
    cache=request.app[DJ_CUES]
    if sections or rank_sections:
        await cache.restore()
    states={}
    versions={}
    etags={}
    for tid in (seed,*choices):
        if not sections:
            states[tid]={"status":"disabled"}
            continue
        row=db.execute("SELECT id,root,path,stamp,duration FROM available_tracks WHERE id=?",(tid,)).fetchone()
        entry=checked_cue_source(row,request.app[LIB].roots)
        if entry is None:
            states[tid]={"status":"unavailable"}
            continue
        _,path,stamp=entry
        versions[tid]=dj_cues.source_version(tid,stamp)
        etags[tid]=dj_cues.source_etag(stamp)
        states[tid]=request.app[DJ_CUES].request(tid,path,stamp)
    rank_maps=cache.snapshot() if rank_sections else None
    rank=await asyncio.to_thread(lambda:Recommendations(request.app[LIB].data,
        request[UID],datetime.now(timezone.utc)).dj(mood,seed,(),style,include=choices,
            cue_maps=rank_maps))
    rows=[]
    for tid in rank["tracks"]:
        source,sink=states[seed],states[tid]
        result={"id":tid,"sourceVersion":versions.get(seed),"targetVersion":versions.get(tid),"sourceETag":etags.get(seed),"targetETag":etags.get(tid),
                "sourceStatus":source["status"],"targetStatus":sink["status"],
                "reasons":rank["reasons"].get(str(tid),[]),"candidates":[]}
        if source["status"]==sink["status"]=="ready":
            result.update(dj_cues.pair_plan(source["map"],sink["map"],after))
            result["sourceCounts"]=source["map"]["counts"]
            result["targetCounts"]=sink["map"]["counts"]
        rows.append(result)
    return reply({"current":seed,"ranked":rows},headers={"Cache-Control":"private, no-store"})


@routes.get("/api/radio/{id}")
async def radio(request):
    result = await asyncio.to_thread(
        song_radio, request.app[LIB].data, request[UID], item_id(request)
    )
    require(result is not None, "Track unavailable", 404)
    return reply(result)


@routes.post("/api/autoplay/{id}")
async def autoplay(request):
    exclude = request[BODY].get("exclude", [])
    require(isinstance(exclude, list) and len(exclude) <= AUTOPLAY_EXCLUSIONS and
            all(type(tid) is int and 0 < tid < 2**63 for tid in exclude))
    result = await asyncio.to_thread(
        autoplay_batch, request.app[LIB].data, request[UID], item_id(request), exclude
    )
    require(result is not None, "Track unavailable", 404)
    return reply(result)


@routes.post("/api/playlists")
async def create_playlist(request):
    db = request.app[DB]
    tracks = request[BODY].get("tracks", [])
    require(isinstance(tracks, list) and len(tracks) <= TIMED_CANDIDATES
            and all(type(tid) is int and 0 < tid < 2**63 for tid in tracks)
            and len(set(tracks)) == len(tracks), "Choose a list of distinct tracks")
    with db:
        pid = db.execute(
            "INSERT INTO playlists(user,name) VALUES(?,?)",
            (request[UID], name_of(request[BODY])),
        ).lastrowid
        if tracks:
            # Validate after taking the write lock. One disappeared track
            # must roll back the playlist as well as all of its entries.
            params = ",".join("?" for _ in tracks)
            count = db.execute(
                f"SELECT COUNT(*) FROM available_tracks WHERE id IN ({params})", tracks
            ).fetchone()[0]
            require(count == len(tracks), "Track unavailable. Preview again.", 409)
            db.executemany("INSERT INTO entries(playlist,track) VALUES(?,?)",
                           ((pid, tid) for tid in tracks))
    return reply({"id": pid}, status=201)


@routes.delete("/api/playlists/{id}")
@routes.put("/api/playlists/{id}")
@routes.put("/api/playlists/{id}/tracks/{track}")
@routes.delete("/api/playlists/{id}/tracks/{track}")
async def playlist(request):
    db, pid = request.app[DB], item_id(request)
    with db:
        require(
            db.execute(
                "SELECT 1 FROM playlists WHERE id=? AND user=?", (pid, request[UID])
            ).fetchone(),
            "Playlist unavailable",
            404,
        )
        if "track" in request.match_info:
            if request.method == "PUT":
                require(
                    db.execute(
                        "SELECT 1 FROM available_tracks WHERE id=?",
                        (item_id(request, "track"),),
                    ).fetchone(),
                    "Track unavailable",
                    404,
                )
            sql = (
                "DELETE FROM entries WHERE playlist=? AND track=?"
                if request.method == "DELETE"
                else "INSERT OR IGNORE INTO entries VALUES(?,?)"
            )
            db.execute(sql, (pid, item_id(request, "track")))
        elif request.method == "DELETE":
            db.execute("DELETE FROM playlists WHERE id=?", (pid,))
        else:
            db.execute(
                "UPDATE playlists SET name=? WHERE id=?", (name_of(request[BODY]), pid)
            )
    return reply({})


def catalogue(data, before, limit):
    # Keep serialization of a large library off the HTTP / playback loop.
    with closing(connect(data)) as db:
        # All available credits are used for consistent identities across pages.
        credits = artists.artist_credits(db.execute(
            "SELECT DISTINCT artist,album_artist_tag FROM available_tracks"
        ))
        rows = db.execute(
            """
        SELECT t.id,title,artist,album,t.album_artist,t.album_artist_tag,genre,year,track_number,disc_number,
               duration,format,art, bpm,energy,loudness_db,musical_key,centroid_hz,
               flatness,bass,dynamics_db,pulse,failed AS analysis_failed,
               m.album_id,m.album_title,m.album_artist AS album_display_artist
        FROM available_tracks t LEFT JOIN audio_features f ON f.track=t.id
        LEFT JOIN album_members m ON m.track=t.id
        WHERE t.id<? ORDER BY t.id DESC LIMIT ?""",
            (before, limit),
        )
        result = []
        requested_artists = set()
        for row in rows:
            item = dict(row)
            tag = item.pop('album_artist_tag')
            item['artist_names'] = credits.get((item['artist'], tag), [item['artist']])
            requested_artists.update(item['artist_names'])
            result.append(item)
        portrait_rows = portraits.catalogue_manifest(data, requested_artists)
        for item in result:
            if art := portraits.get_art(portrait_rows, item['artist_names']):
                item['artist_portraits'] = art
                if credit := portraits.get_credits(portrait_rows, list(art)):
                    item['artist_portrait_credits'] = credit
        return json.dumps(result, separators=(",", ":"), ensure_ascii=False).encode()


@routes.get("/api/tracks")
async def tracks(request):
    before = int(request.query.get("before", 2**63 - 1))
    limit = int(request.query["limit"]) if "limit" in request.query else -1
    require(before > 0 and ("limit" not in request.query or 1 <= limit <= 5000))
    body = await asyncio.to_thread(catalogue, request.app[LIB].data, before, limit)
    response = web.Response(
        body=body, content_type="application/json", zlib_executor_size=65536
    )
    if len(body) > 4096:
        response.enable_compression()
    return response


@routes.get("/api/scan")
@routes.post("/api/scan")
async def scan(request):
    library = request.app[LIB]
    if request.method == "POST":
        require(request[USER]["admin"], "Administrator only", 403)
        library.refresh.set()
    return reply(library.status)


@routes.get("/api/events")
async def events(request):
    ws = web.WebSocketResponse(heartbeat=25, max_msg_size=1024)
    await ws.prepare(request)
    library = request.app[LIB]
    library.sockets.add(ws)
    try:
        await ws.send_json(library.status)
        while not ws.closed:
            try:
                await ws.receive(timeout=30)
            except TimeoutError:
                pass
            if not current_user(request):
                await ws.close()
    finally:
        library.sockets.discard(ws)
    return ws


@routes.get("/api/art/{name}")
async def artwork(request):
    name = request.match_info["name"]
    require(
        re.fullmatch(r"[a-f0-9]{64}\.(jpg|png|gif|webp)", name), "Unknown cover", 404
    )
    data = request.app[LIB].data
    cover = data / "art" / name
    if cover.is_file():
        return web.FileResponse(cover)
    if (blob := await asyncio.to_thread(portraits.catalogue_asset_bytes, data, name)) is not None:
        mime = {"jpg": "image/jpeg", "png": "image/png", "webp": "image/webp"}
        return web.Response(body=blob, content_type=mime[name.rsplit(".", 1)[-1]])
    return web.FileResponse(cover)


def equalizer_filters(request):
    """Native clients may opt into the same ten profile bands as the web player."""
    if request.query.get("eq") != "1":
        return []
    row = (
        request.app[DB]
        .execute("SELECT settings FROM equalizers WHERE user=?", (request[UID],))
        .fetchone()
    )
    if not row:
        return []
    eq = json.loads(row[0])
    if not eq["enabled"]:
        return []
    bands = eq["bands"]
    frequencies = (32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000)
    filters = ["aresample=44100", f"volume={-max(0, *bands)}dB"]
    filters += [
        f"equalizer=f={hz}:t=q:w=1.4:g={int(gain)}"
        for hz, gain in zip(frequencies, bands, strict=True)
        if gain
    ]
    return ["-af", ",".join(filters)]


async def transcode(request, path):
    start = float(request.query.get("start", "0"))
    require(0 <= start < 1e7)
    response = web.StreamResponse(
        headers={"Content-Type": "audio/mpeg", "Accept-Ranges": "none"}
    )
    if request.method == "HEAD":
        return response
    slots = request.app[ENCODERS]
    require(not slots.locked(), "Encoders busy", 503)
    async with slots:
        try:
            proc = await asyncio.create_subprocess_exec(
                "ffmpeg",
                "-nostdin",
                "-v",
                "error",
                "-protocol_whitelist",
                "file",
                "-ss",
                str(start),
                "-i",
                str(path),
                "-map",
                "0:a:0",
                "-vn",
                *equalizer_filters(request),
                "-codec:a",
                "libmp3lame",
                "-b:a",
                "192k",
                "-f",
                "mp3",
                "pipe:1",
                stdout=asyncio.subprocess.PIPE,
            )
        except FileNotFoundError:
            raise Problem("FFmpeg unavailable", 503)
        try:
            first = await asyncio.wait_for(proc.stdout.read(65536), timeout=30)
            require(first, "Cannot decode this track", 422)
            await response.prepare(request)
            await response.write(first)
            while chunk := await proc.stdout.read(65536):
                await response.write(chunk)
        except asyncio.TimeoutError:
            raise Problem("Audio conversion timed out", 504)
        finally:
            if proc.returncode is None:
                proc.kill()
            await proc.communicate()
    return response


# Decodable, bounded windows for Web Audio. Keep the range and streaming
# endpoints unchanged for normal playback. One second of preroll lets the
# resampler and compressed codecs settle before each interior cut.
WINDOW = 16


def mp3_timing(data):
    """Count audible samples in our FFmpeg stereo MPEG-1 CBR output only.

    The Info frame includes the encoder delay and end padding packed into two
    12-bit fields. Duration estimates from file size count both as music.
    """
    info = data[36:180]  # 4-byte MPEG header + 32 bytes of stereo side info
    require(
        len(info) == 144 and info[:8] == b"Info\x00\x00\x00\x0f",
        "Missing MP3 timing information",
        422,
    )
    count = int.from_bytes(info[8:12])
    trim = int.from_bytes(info[141:144])
    coded = count * 1152
    delay = trim >> 12
    # MPEG-1 Layer III synthesis adds another 529 samples at the decoder.
    return coded - delay - (trim & 4095), coded, delay + 529


async def audio_window(request, path):
    stamp = file_stamp(path)
    part = int(request.query["part"])
    rate = int(request.query.get("rate", "48000"))
    fmt = request.query.get("format", "wav")
    require(0 <= part <= 625000 and rate in (44100, 48000) and fmt in ("mp3", "wav"))
    mp3 = fmt == "mp3"
    lead = 1 if part else 0
    slots = request.app[ENCODERS]
    require(not slots.locked(), "Encoders busy", 503)
    async with slots:
        # A seekable output lets FFmpeg finalize the WAV length or MP3 Xing
        # delay/padding tags. Never create output alongside the source file.
        with tempfile.TemporaryDirectory(prefix="yam-window-") as folder:
            target = Path(folder) / ("audio." + fmt)
            codec = (
                [
                    "-c:a",
                    "libmp3lame",
                    "-b:a",
                    "192k",
                    "-id3v2_version",
                    "0",
                    "-write_xing",
                    "1",
                ]
                if mp3
                else ["-c:a", "pcm_s16le"]
            )
            try:
                proc = await asyncio.create_subprocess_exec(
                    "ffmpeg",
                    "-nostdin",
                    "-v",
                    "error",
                    "-protocol_whitelist",
                    "file",
                    # Avoid input -ss 0, which can discard the first AAC
                    # packet. Seek early, then align timestamps after decode.
                    *(["-ss", str(part * WINDOW - lead - 1)] if part else []),
                    "-i",
                    str(path),
                    *(["-ss", "1"] if part else []),
                    "-af",
                    f"aresample={rate}:first_pts=0",
                    "-map",
                    "0:a:0",
                    "-map_metadata",
                    "-1",
                    "-vn",
                    "-t",
                    str(lead + WINDOW + 0.25),
                    "-ar",
                    str(rate),
                    "-ac",
                    "2",
                    *codec,
                    str(target),
                )
            except FileNotFoundError:
                raise Problem("FFmpeg unavailable", 503)
            try:
                await asyncio.wait_for(proc.wait(), timeout=20)
            except TimeoutError:
                raise Problem("Audio conversion timed out", 504)
            finally:
                if proc.returncode is None:
                    proc.kill()
                    await proc.wait()
            require(proc.returncode == 0, "Cannot decode this track", 422)
            data = await asyncio.to_thread(target.read_bytes)
            try:
                if mp3:
                    frames, coded, skip = mp3_timing(data)
                else:
                    with wave.open(str(target), "rb") as wav:
                        frames = coded = wav.getnframes()
                        skip = 0
            except (wave.Error, EOFError):
                raise Problem("No audio in this window", 416)
    require(frames > lead * rate, "No audio in this window", 416)
    require(file_stamp(path) == stamp, "Source changed during decode", 409)
    return web.Response(
        body=data,
        content_type="audio/mpeg" if mp3 else "audio/wav",
        headers={
            "X-Yam-Source-Version": dj_cues.source_version(item_id(request),stamp),
            "X-Yam-Frames": str(frames),
            "X-Yam-Coded-Frames": str(coded),
            "X-Yam-Skip": str(skip),
            "X-Yam-Lead": str(lead * rate),
            "X-Yam-Window": str(WINDOW * rate),
        },
    )


# Only a small peak envelope leaves the server. Decode on demand, never
# during scanning or playback; one low-rate worker cannot exhaust the
# normal playback encoders. Cache at most 64 tiny envelopes in memory.
@routes.get("/api/waveform/{id}")
async def waveform(request):
    import array
    import sys
    from .transition_timing import edge_timing

    edge = request.query.get("edge")
    require(edge in ("intro", "outro"), "Choose intro or outro")
    row = request.app[DB].execute(
        "SELECT t.root,t.path,t.duration,CASE WHEN f.failed=0 THEN f.bpm END AS bpm "
        "FROM available_tracks t LEFT JOIN audio_features f ON f.track=t.id WHERE t.id=?",
        (item_id(request),),
    ).fetchone()
    require(row, "Track unavailable", 404)
    root, path = Path(row["root"]), Path(row["path"])
    require(root in request.app[LIB].roots and path.resolve() == path
            and path.is_relative_to(root) and path.is_file(), "File unavailable", 404)
    stat = path.stat()
    key = (str(path), stat.st_mtime_ns, stat.st_size, edge, row["bpm"])
    cache = request.app[WAVEFORMS]
    if key in cache:
        return reply(cache[key], headers={"Cache-Control": "private, no-store"})
    slot = request.app[WAVEFORM_SLOT]
    require(not slot.locked(), "Waveform worker busy; try again", 503)
    async with slot:
        rate, window = 4000, 12
        start = max(0, row["duration"] - window) if edge == "outro" else 0
        try:
            proc = await asyncio.create_subprocess_exec(
                "ffmpeg", "-nostdin", "-v", "error", "-protocol_whitelist", "file",
                "-threads", "1", "-ss", str(start), "-i", str(path),
                "-t", str(window), "-map", "0:a:0", "-vn", "-ac", "1", "-ar", str(rate),
                "-f", "s16le", "pipe:1", stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL,
            )
        except FileNotFoundError:
            raise Problem("FFmpeg unavailable", 503)
        try:
            raw, _ = await asyncio.wait_for(proc.communicate(), timeout=12)
        except TimeoutError:
            raise Problem("Waveform conversion timed out", 504)
        finally:
            if proc.returncode is None:
                proc.kill()
                await proc.wait()
        require(proc.returncode == 0 and len(raw) >= 2, "Cannot read waveform", 422)
        samples = array.array("h")
        samples.frombytes(raw)
        if sys.byteorder != "little":
            samples.byteswap()
        count = min(96, len(samples))
        peaks = [
            round(max(abs(value) for value in samples[i*len(samples)//count:
                  (i+1)*len(samples)//count]) / 32768, 3)
            for i in range(count)
        ]
        data = {"edge": edge, "start": start, "duration": len(samples) / rate, "peaks": peaks,
                "timing": edge_timing(samples, rate, edge, row["bpm"])}
        if len(cache) >= 64:
            del cache[next(iter(cache))]
        cache[key] = data
    return reply(data, headers={"Cache-Control": "private, no-store"})


@routes.get("/api/lyrics/{id}")
async def track_lyrics(request):
    row = request.app[DB].execute(
        "SELECT root,path FROM available_tracks WHERE id=?", (item_id(request),)
    ).fetchone()
    require(row, "Track unavailable", 404)
    root, path = Path(row["root"]), Path(row["path"])
    require(root in request.app[LIB].roots and path.resolve() == path
            and path.is_relative_to(root) and path.is_file(), "File unavailable", 404)
    data = await asyncio.to_thread(lyrics.read_lyrics, path)
    return reply(data, headers={"Cache-Control": "private, no-store"})


@routes.get("/api/stream/{id}")
async def stream(request):
    row = (
        request.app[DB]
        .execute(
            "SELECT root,path,format FROM available_tracks WHERE id=?",
            (item_id(request),),
        )
        .fetchone()
    )
    require(row, "Track unavailable", 404)
    root, path = Path(row["root"]), Path(row["path"])
    require(
        root in request.app[LIB].roots
        and path.resolve() == path
        and path.is_relative_to(root)
        and path.is_file(),
        "File unavailable",
        404,
    )
    if "part" in request.query:
        return await audio_window(request, path)
    if request.query.get("format") == "mp3":
        return await transcode(request, path)
    types = {
        "mp3": "audio/mpeg",
        "m4a": "audio/mp4",
        "ogg": "audio/ogg",
        "opus": "audio/ogg",
        "wav": "audio/wav",
        "flac": "audio/flac",
    }
    # FileResponse handles HEAD, validators, byte ranges, and kernel sendfile.
    return web.FileResponse(path, headers={"Content-Type": types[row["format"]],
        "X-Yam-Source-Version": dj_cues.source_version(item_id(request), file_stamp(path))})


@routes.get("/custom-host")
async def custom_host(request):
    # Give the trusted launcher an opaque origin. Only the worker gets the
    # listener's code. No eval or blob scripts are enabled on the main page.
    nonce = secrets.token_urlsafe(24)
    policy = (
        f"default-src 'none'; script-src 'nonce-{nonce}'; worker-src blob:; "
        "connect-src 'none'; frame-ancestors 'self'; base-uri 'none'; "
        "form-action 'none'; sandbox allow-scripts"
    )
    script = (WEB / "custom-host.js").read_text()
    return web.Response(
        text=f'<!doctype html><meta charset="utf-8"><script nonce="{nonce}">{script}</script>',
        content_type="text/html",
        headers={"Content-Security-Policy": policy},
    )


@routes.get("/")
@routes.get("/{asset}")
async def static(request):
    name = request.match_info.get("asset", "index.html")
    if name.startswith(".") or "/" in name or not (WEB / name).is_file():
        raise web.HTTPNotFound()
    return web.FileResponse(WEB / name)


async def lifecycle(app):
    library = app[LIB]
    task = asyncio.create_task(library.watch())
    analysis = asyncio.create_task(library.analyze_library())
    yield
    library.stopping = True
    library.refresh.set()
    library.analysis_requested.set()
    await asyncio.gather(task, analysis)
    await app[DJ_CUES].close()
    app[DB].close()


async def shutdown(app):
    await asyncio.gather(*(ws.close(code=1001) for ws in app[LIB].sockets))


def create_app():
    data = Path(os.getenv("DATA_DIR", "data")).resolve()
    data.mkdir(parents=True, exist_ok=True)
    roots = [
        Path(p).expanduser().resolve()
        for p in os.getenv("MUSIC_DIRS", "music").split(os.pathsep)
        if p
    ]
    if any(
        a.is_relative_to(b)
        for i, a in enumerate(roots)
        for j, b in enumerate(roots)
        if i != j
    ):
        raise ValueError("Music directories must not overlap")
    if not roots or any(
        data.is_relative_to(p) or p.is_relative_to(data) for p in roots
    ):
        raise ValueError("Provide separate music and data directories")
    app = web.Application(middlewares=[guard], client_max_size=2**21)
    app[DB] = connect(data)
    app[DB].executescript(Path(__file__).with_name("schema.sql").read_text())
    with app[DB]:
        app[DB].execute("DELETE FROM audio_features WHERE version!=?", (audio.VERSION,))
    if "outcome" not in {
        r["name"] for r in app[DB].execute("PRAGMA table_info(history)")
    }:
        app[DB].execute("ALTER TABLE history ADD COLUMN outcome TEXT")
    track_columns = {r['name'] for r in app[DB].execute('PRAGMA table_info(tracks)')}
    for column, definition in (
        ('album_artist_tag', 'TEXT'), ('release_id', 'TEXT'),
        ('compilation', 'INTEGER NOT NULL DEFAULT 0'),
        ('album_tag_version', 'INTEGER NOT NULL DEFAULT 0'),
    ):
        if column not in track_columns:
            app[DB].execute(f'ALTER TABLE tracks ADD COLUMN {column} {definition}')
    app[LIB] = Library(data, roots, max(2, int(os.getenv("SCAN_INTERVAL", "60"))))
    app[ATTEMPTS] = {}
    app[HASH_SLOTS] = asyncio.Semaphore(2)
    app[ENCODERS] = asyncio.Semaphore(3)
    app[WAVEFORM_SLOT] = asyncio.Semaphore(1)
    app[WAVEFORMS] = {}
    app[DJ_CUES] = dj_cues.CueCache(file_stamp,store=dj_cues.CueStore(data / "dj-cues.db"))
    app[PRESENCE] = {}
    app.add_routes(routes)
    app.on_response_prepare.append(headers)
    app.on_shutdown.append(shutdown)
    app.cleanup_ctx.append(lifecycle)
    return app


if __name__ == "__main__":
    web.run_app(
        create_app(), port=int(os.getenv("PORT", "8080")), handler_cancellation=True
    )
