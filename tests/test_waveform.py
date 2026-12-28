"""Authenticated bounded peak envelopes, no writes to the user media file."""
import hashlib
import shutil
import wave

import numpy as np
import pytest

from apps.server.main import LIB, WAVEFORMS, create_app
from tests.test_recommendations import library_dir
from tests.test_server import ADMIN, wait_for_scan


@pytest.mark.skipif(not shutil.which("ffmpeg"), reason="requires FFmpeg")
async def test_waveform(library_dir, aiohttp_client):
    path = library_dir / "Diagnostic.wav"
    rate = 8000
    signal = np.sin(np.arange(rate*15)*2*np.pi*90/rate)
    signal[:rate*2] *= .2
    signal[rate*2:] *= .6
    with wave.open(str(path), "wb") as file:
        file.setparams((1, 2, rate, 0, "NONE", "NONE"))
        file.writeframes((signal*32767).astype("<i2").tobytes())
    before = hashlib.sha256(path.read_bytes()).digest()
    client = await aiohttp_client(create_app())
    await wait_for_scan(client.app[LIB])
    assert (await client.get("/api/waveform/1?edge=intro")).status == 401
    await client.post("/api/setup", json=ADMIN)
    assert (await client.get("/api/waveform/1?edge=anything")).status == 400
    assert (await client.get("/api/waveform/999?edge=intro")).status == 404
    intro = await (await client.get("/api/waveform/1?edge=intro")).json()
    outro = await (await client.get("/api/waveform/1?edge=outro")).json()
    assert intro["duration"] == outro["duration"] == 12
    assert intro["start"] == 0 and outro["start"] == 3
    assert len(intro["peaks"]) == len(outro["peaks"]) == 96
    assert intro["timing"]["quiet"] == 0 and outro["timing"]["quiet"] == 0
    assert intro["timing"]["beat"] is None and outro["timing"]["beat"] is None
    assert max(intro["peaks"][:10]) < .3
    assert min(outro["peaks"]) > .5
    assert len(client.app[WAVEFORMS]) == 2
    assert (await (await client.get("/api/waveform/1?edge=intro")).json()) == intro
    assert len(client.app[WAVEFORMS]) == 2
    assert hashlib.sha256(path.read_bytes()).digest() == before
