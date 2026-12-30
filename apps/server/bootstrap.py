"""Issue a short-lived first-run browser link from the server's local shell.

No HTTP API issues these tokens. Docker exec access (or equivalent write
access to the private Yam database) is deliberately the bootstrap authority.
"""
import argparse
import hashlib
import os
import re
import secrets
import sqlite3
from contextlib import closing
from pathlib import Path
from urllib.parse import urlsplit

from .library import connect

TOKEN_TTL = 600
TOKEN_FORMAT = re.compile(r"[A-Za-z0-9_-]{43}")


def issue_token(db):
    """Replace any outstanding token. Caller has local database access."""
    token = secrets.token_urlsafe(32)
    digest = hashlib.sha256(token.encode()).digest()
    with db:
        db.execute("BEGIN IMMEDIATE")
        if db.execute("SELECT 1 FROM users LIMIT 1").fetchone():
            raise ValueError("Yam is already configured. Sign in normally.")
        if os.getenv("SETUP_KEY"):
            raise ValueError("A setup key is explicitly configured. Use it at the existing sign-in page.")
        db.execute(
            "INSERT OR REPLACE INTO bootstrap_token VALUES(1,?,unixepoch()+?)",
            (digest, TOKEN_TTL),
        )
    return token


def valid_token(db, token):
    if not isinstance(token, str) or not TOKEN_FORMAT.fullmatch(token):
        return False
    return bool(db.execute(
        "SELECT 1 FROM bootstrap_token WHERE id=1 AND digest=? AND expires>unixepoch()",
        (hashlib.sha256(token.encode()).digest(),),
    ).fetchone())


def setup_url(origin, token):
    parsed = urlsplit(origin)
    if (origin != origin.strip() or any(ord(char) < 32 or ord(char) == 127 for char in origin)
            or "?" in origin or "#" in origin):
        raise ValueError("Use a localhost HTTP or trusted HTTPS server URL.")
    if (parsed.scheme not in ("http", "https") or not parsed.hostname
            or parsed.username is not None or parsed.password is not None or parsed.path not in ("", "/")
            or parsed.query or parsed.fragment
            or (parsed.scheme == "http" and parsed.hostname not in ("127.0.0.1", "localhost", "::1"))):
        raise ValueError("Use a localhost HTTP or trusted HTTPS server URL.")
    # Validate a supplied port before issuing a capability.
    _ = parsed.port
    return origin.rstrip("/") + "/#yam-setup=" + token


def main():
    parser = argparse.ArgumentParser(description="Create a private first-run Yam browser link.")
    parser.add_argument("--url", default="http://127.0.0.1:8080", help="Localhost HTTP or trusted HTTPS player URL")
    args = parser.parse_args()
    try:
        setup_url(args.url, "")
        data = Path(os.getenv("DATA_DIR", "data")).resolve()
        if not (data / "library.db").is_file():
            raise ValueError("Start Yam before generating its setup link.")
        with closing(connect(data)) as db:
            link = setup_url(args.url, issue_token(db))
    except (ValueError, OSError) as exc:
        parser.exit(1, f"Yam: {exc}\n")
    except sqlite3.Error:
        parser.exit(1, "Yam: Could not access the live Yam setup database. Start the server and retry.\n")
    print("Open this private link in your browser within 10 minutes (one use).")
    print(link)
    print("Do not share the link. Create your administrator username and password there.")


if __name__ == "__main__":
    main()
