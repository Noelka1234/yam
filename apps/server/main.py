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
import time
from pathlib import Path
from urllib.parse import urlsplit

from aiohttp import web

from . import audio
from .library import Library, connect
from .mixes import daily_mixes, song_radio

WEB = Path(__file__).resolve().parents[1] / "web"
DB = web.AppKey("db", sqlite3.Connection)
LIB = web.AppKey("library", Library)
ATTEMPTS = web.AppKey("attempts", dict)
HASH_SLOTS = web.AppKey("hash_slots", asyncio.Semaphore)
ENCODERS = web.AppKey("encoders", asyncio.Semaphore)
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
        SELECT users.id,name,admin,theme,playback FROM sessions JOIN users ON user=users.id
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
                    urlsplit(origin).netloc.lower() == request.host.lower(),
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
                request[USER], request[UID] = user, user["id"]
        return await handler(request)
    except Problem as exc:
        return reply({"error": exc.message}, status=exc.status)
    except sqlite3.IntegrityError:
        return reply({"error": "Name already in use or item unavailable"}, status=409)
    except (ValueError, OverflowError):
        return reply({"error": "Invalid value"}, status=400)


async def headers(request, response):
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["Content-Security-Policy"] = (
        "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; "
        "connect-src 'self' ws: wss:; object-src 'none'; frame-ancestors 'none'; base-uri 'none'"
    )
    response.headers["Cache-Control"] = (
        "private, no-store" if request.path.startswith("/api/") else "no-cache"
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


@routes.get("/api/status")
async def status(request):
    first = not request.app[DB].execute("SELECT 1 FROM users LIMIT 1").fetchone()
    return reply(
        {
            "setup": first,
            "authenticated": bool(current_user(request)),
            "keyRequired": first and bool(os.getenv("SETUP_KEY")),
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
    attempts = request.app[ATTEMPTS]
    now = time.monotonic()
    ip = request.remote
    attempts[ip] = [t for t in attempts.get(ip, []) if t > now - 60]
    require(len(attempts[ip]) < 12, "Too many attempts. Try again in a minute.", 429)
    attempts[ip].append(now)
    if setup:
        require(
            secrets.compare_digest(
                str(body.get("key", "")).encode(), os.getenv("SETUP_KEY", "").encode()
            ),
            "Incorrect setup key",
            403,
        )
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
        else:
            if setup:
                require(
                    not db.execute("SELECT 1 FROM users").fetchone(),
                    "Already configured",
                    409,
                )
            uid = db.execute(
                "INSERT INTO users(name,salt,password,admin,theme) VALUES(?,?,?,?,'paper')",
                (name, salt, hashed, setup),
            ).lastrowid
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
    attempts.pop(ip, None)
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


@routes.get("/api/me")
async def profile(request):
    db, uid = request.app[DB], request[UID]
    data = dict(request[USER])
    data["playback"] = json.loads(data["playback"])
    eq = db.execute("SELECT settings FROM equalizers WHERE user=?", (uid,)).fetchone()
    data["eq"] = json.loads(eq[0]) if eq else {"enabled": False, "bands": [0] * 10}
    data["profiles"] = [r[0] for r in db.execute("SELECT name FROM users ORDER BY id")]
    data["likes"] = [
        r[0]
        for r in db.execute(
            "SELECT track FROM likes WHERE user=? ORDER BY rowid DESC", (uid,)
        )
    ]
    data["history"] = [
        dict(r)
        for r in db.execute(
            "SELECT track,played FROM history WHERE user=? ORDER BY rowid DESC LIMIT 200",
            (uid,),
        )
    ]
    lists = {}
    for pid, name, track in db.execute(
        """
        SELECT p.id,p.name,e.track FROM playlists p LEFT JOIN entries e ON e.playlist=p.id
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
            require(body["theme"] in ("ember", "lagoon", "paper"))
            db.execute("UPDATE users SET theme=? WHERE id=?", (body["theme"], uid))
        if "playback" in body:
            state = body["playback"]
            require(isinstance(state, dict))
            queue = state.get("queue")
            require(
                isinstance(queue, list)
                and len(queue) <= 100000
                and all(type(i) is int and i > 0 for i in queue)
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
    return reply({})


def item_id(request, key="id"):
    return int(request.match_info[key])


@routes.post("/api/history/{id}")
@routes.put("/api/likes/{id}")
@routes.delete("/api/likes/{id}")
async def mark(request):
    db = request.app[DB]
    pair = request[UID], item_id(request)
    with db:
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


@routes.get("/api/radio/{id}")
async def radio(request):
    result = await asyncio.to_thread(
        song_radio, request.app[LIB].data, request[UID], item_id(request)
    )
    require(result is not None, "Track unavailable", 404)
    return reply(result)


@routes.post("/api/playlists")
async def create_playlist(request):
    db = request.app[DB]
    with db:
        pid = db.execute(
            "INSERT INTO playlists(user,name) VALUES(?,?)",
            (request[UID], name_of(request[BODY])),
        ).lastrowid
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


@routes.get("/api/tracks")
async def tracks(request):
    rows = request.app[DB].execute("""
        SELECT id,title,artist,album,album_artist,genre,year,track_number,disc_number,
               duration,format,art, bpm,energy,loudness_db,musical_key,centroid_hz,
               flatness,bass,dynamics_db,pulse,failed AS analysis_failed
        FROM tracks LEFT JOIN audio_features ON track=tracks.id ORDER BY id DESC""")
    return reply([dict(row) for row in rows])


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
    return web.FileResponse(request.app[LIB].data / "art" / name)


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
            await response.prepare(request)
            while chunk := await proc.stdout.read(65536):
                await response.write(chunk)
        finally:
            if proc.returncode is None:
                proc.kill()
            await proc.communicate()
    return response


@routes.get("/api/stream/{id}")
async def stream(request):
    row = (
        request.app[DB]
        .execute("SELECT root,path,format FROM tracks WHERE id=?", (item_id(request),))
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
    return web.FileResponse(path, headers={"Content-Type": types[row["format"]]})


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
    app[LIB] = Library(data, roots, max(2, int(os.getenv("SCAN_INTERVAL", "60"))))
    app[ATTEMPTS] = {}
    app[HASH_SLOTS] = asyncio.Semaphore(2)
    app[ENCODERS] = asyncio.Semaphore(3)
    app.add_routes(routes)
    app.on_response_prepare.append(headers)
    app.on_shutdown.append(shutdown)
    app.cleanup_ctx.append(lifecycle)
    return app


if __name__ == "__main__":
    web.run_app(
        create_app(), port=int(os.getenv("PORT", "8080")), handler_cancellation=True
    )
