"""Run Flutter tests against an isolated, loopback-only Yam server."""

import asyncio
import os
import tempfile
from pathlib import Path

from aiohttp.test_utils import TestServer

from apps.server.main import DB, LIB, create_app
from tests.browser import fixture


async def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        fixture(root / "music")
        os.environ.update(
            DATA_DIR=str(root / "data"),
            MUSIC_DIRS=str(root / "music"),
            SCAN_INTERVAL="300",
            SETUP_KEY="test-only-key",
            SECURE_COOKIE="0",
        )
        async with TestServer(create_app()) as server:
            async with asyncio.timeout(90):
                while server.app[LIB].status["analysis"]["done"] < 18:
                    await asyncio.sleep(0.05)
            assert not server.app[LIB].status["analysis"]["failed"]
            process = await asyncio.create_subprocess_exec(
                "flutter",
                "test",
                "--no-pub",
                "--reporter=expanded",
                f"--dart-define=YAM_TEST_URL={server.make_url('/')}",
                cwd="apps/mobile",
            )
            if await process.wait():
                raise SystemExit(1)
            outcomes = [
                tuple(row)
                for row in server.app[DB].execute(
                    "SELECT track,outcome FROM history ORDER BY rowid"
                )
            ]
            assert outcomes[:2] == [(18, "skip"), (17, "finish")], outcomes


if __name__ == "__main__":
    asyncio.run(main())
