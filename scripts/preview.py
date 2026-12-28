"""Run an isolated, local Yam preview with the browser suite's test tones."""

import asyncio
import os
import secrets
import tempfile
from pathlib import Path

from aiohttp.test_utils import TestServer

from apps.server.main import create_app
from tests.browser import fixture


async def main():
    with tempfile.TemporaryDirectory(prefix="yam-preview-") as folder:
        root = Path(folder)
        music = root / "music"
        if os.pathsep in str(music):
            raise ValueError(f"Choose a temporary directory without {os.pathsep!r}")
        fixture(music)
        key = secrets.token_urlsafe(16)
        os.environ.update(
            DATA_DIR=str(root / "data"),
            MUSIC_DIRS=str(music),
            SETUP_KEY=key,
            SECURE_COOKIE="0",
            SCAN_INTERVAL="60",
        )
        async with TestServer(create_app(), host="127.0.0.1") as server:
            print(
                f"Open {server.make_url('/')} and create a disposable account.\n"
                f"Temporary setup key (no .env file) {key}\n"
                "Turn down the volume before playing test tones. "
                "Press Ctrl+C to stop and discard the preview.",
                flush=True,
            )
            await asyncio.Event().wait()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
