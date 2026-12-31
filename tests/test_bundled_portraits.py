"""Verify the shipped portrait catalogue, not a network-based provider."""
import json
from pathlib import Path

from apps.server import portraits
from apps.server.albums import key
from apps.server.main import LIB, create_app
from tests.test_server import ADMIN, sample, wait_for_scan
from tests.wav_tags import write_wav_id3


def test_bundle_bytes_credit_and_exact_name_coverage():
    root = portraits.bundled_data()
    counts = json.loads((root / "BUNDLE.json").read_text())
    rows = portraits.manifest(root)
    assert counts["names"] == len(rows)
    assert 1 <= counts["core"] <= 1000 and counts["hungary"] == 50
    assert len({row["file"] for row in rows.values()}) == counts["portraits"]
    for group in ("core", "hungary"):
        source = json.loads((root / group / "manifest.json").read_text())
        assert len(source["entries"]) == counts[group]
        assert (root / group / "CREDITS.md").stat().st_size
        assert (root / group / "ACQUISITION-REVIEW.json").stat().st_size
        for entry in source["entries"]:
            for name in [entry["artist"], *entry.get("aliases", [])]:
                row = rows[key(name)]
                assert row["file"].startswith(entry["sha256"] + ".")
                assert portraits.asset_bytes(root, row["file"])
                credits = portraits.get_credits(rows, [name])[name]
                for field in ("title", "creator", "license", "license_url", "source", "changes"):
                    assert credits[field] == entry[field]


async def test_default_catalogue_with_custom_override_and_opt_out(tmp_path, monkeypatch, aiohttp_client):
    folder = tmp_path / "music"
    data = tmp_path / "data"
    monkeypatch.setenv("MUSIC_DIRS", str(folder))
    monkeypatch.setenv("DATA_DIR", str(data))
    monkeypatch.setenv("SETUP_KEY", ADMIN["key"])
    monkeypatch.delenv("YAM_BUNDLED_ARTIST_PORTRAITS", raising=False)
    for i, artist in enumerate(("Kendrick Lamar", "Azahriah", "Unmatched Fictional Artist")):
        path = folder / f"{i}.wav"
        sample(path)
        write_wav_id3(path, {"TIT2": f"Fixture {i}", "TPE1": artist, "TALB": "Fixture Album"})
    c = await aiohttp_client(create_app())
    await wait_for_scan(c.app[LIB])
    assert (await c.post("/api/setup", json=ADMIN)).status == 200
    async def tracks():
        return {t["artist"]: t for t in await (await c.get("/api/tracks")).json()}
    initial = await tracks()
    assert len(initial) == 3
    assert not portraits.directory(data).exists()
    for artist in ("Kendrick Lamar", "Azahriah"):
        filename = initial[artist]["artist_portraits"][artist]
        assert initial[artist]["artist_portrait_credits"][artist]["creator"]
        response = await c.get("/api/art/" + filename)
        assert response.status == 200 and response.content_type == "image/webp"
        assert await response.read() == portraits.asset_bytes(portraits.bundled_data(), filename)
    assert not initial["Unmatched Fictional Artist"].get("artist_portraits")
    custom = portraits.import_portrait(data, "Kendrick Lamar", Path("apps/web/icon-192.png"),
                                  creator="Administrator fixture")
    updated = await tracks()
    assert updated["Kendrick Lamar"]["artist_portraits"]["Kendrick Lamar"] == custom
    assert updated["Kendrick Lamar"]["artist_portrait_credits"]["Kendrick Lamar"]["creator"] == "Administrator fixture"
    monkeypatch.setenv("YAM_BUNDLED_ARTIST_PORTRAITS", "0")
    disabled = await tracks()
    assert disabled["Kendrick Lamar"]["artist_portraits"]["Kendrick Lamar"] == custom
    assert not disabled["Azahriah"].get("artist_portraits")
    bundle_filename = initial["Azahriah"]["artist_portraits"]["Azahriah"]
    assert (await c.get("/api/art/" + bundle_filename)).status == 404
    await c.post("/api/logout", json={})
    assert (await c.get("/api/art/" + custom)).status == 401
