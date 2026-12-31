"""Offline compact archive fails closed and never extracts untrusted paths."""
import hashlib
import io
import json
from pathlib import Path
import shutil
import zipfile

import pytest

from apps.server import portrait_archive, portraits


SOURCE = Path("portrait-packs/bundled")


def test_compact_archive_cached_and_exactly_reviewed():
    index = json.loads((SOURCE / "INDEX.json").read_text())
    assert all(0 < row["bytes"] <= 256 * 1024 for row in index["chunks"])
    root = portraits.bundled_data()
    assert root and root == portraits.bundled_data()
    assert len(list((root / "artist-portraits").glob("*.webp"))) == 1050
    assert len(portraits.manifest(root)) == 1093
    for name, row in index["members"].items():
        blob = (root / name).read_bytes()
        assert len(blob) == row["bytes"] and hashlib.sha256(blob).hexdigest() == row["sha256"]
    assert (root / "core/CREDITS.md").stat().st_size
    assert (root / "hungary/CREDITS.md").stat().st_size
    assert not (SOURCE / "artist-portraits").exists()


@pytest.mark.parametrize("attack", ["corrupt", "traversal-index", "unsafe-chunk", "symlink", "unexpected"])
def test_compact_archive_failure(tmp_path, attack):
    pack = tmp_path / "pack"
    shutil.copytree(SOURCE, pack)
    index_path = pack / "INDEX.json"
    index = json.loads(index_path.read_text())
    first = pack / index["chunks"][0]["file"]
    if attack == "corrupt":
        content = first.read_bytes()
        first.write_bytes(bytes([content[0] ^ 1]) + content[1:])
    elif attack == "traversal-index":
        index["members"]["../outside"] = {"bytes": 1, "sha256": "a" * 64}
    elif attack == "unsafe-chunk":
        index["chunks"][0]["file"] = "../outside"
    elif attack == "symlink":
        target = tmp_path / "untrusted"
        first.rename(target)
        first.symlink_to(target)
    else:
        (pack / "unexpected.bin").write_bytes(b"not in manifest")
    index_path.write_text(json.dumps(index))
    assert portrait_archive.local_data(pack) is None
    assert not (tmp_path / "outside").exists()


@pytest.mark.parametrize("extra", ["../outside", "README.md"])
def test_actual_zip_traversal_and_duplicate_entries_rejected(tmp_path, extra):
    """Even a rewritten index with matching archive/chunk hashes cannot smuggle files."""
    pack = tmp_path / "pack"
    pack.mkdir()
    entries = {name: b"{}" for name in portrait_archive.META}
    output = io.BytesIO()
    with zipfile.ZipFile(output, "w") as archive:
        for name, data in entries.items():
            archive.writestr(name, data)
        if extra == "README.md":
            with pytest.warns(UserWarning):
                archive.writestr(extra, b"smuggled")
        else:
            archive.writestr(extra, b"smuggled")
    blob = output.getvalue()
    (pack / "chunk-000.bin").write_bytes(blob)
    (pack / "README.md").write_text("Fixture")
    (pack / "INDEX.json").write_text(json.dumps({
        "version": 1, "bytes": len(blob), "sha256": portrait_archive.digest(blob),
        "chunks": [{"file": "chunk-000.bin", "bytes": len(blob), "sha256": portrait_archive.digest(blob)}],
        "members": {name: {"bytes": len(data), "sha256": portrait_archive.digest(data)}
                    for name, data in entries.items()},
    }))
    assert portrait_archive.local_data(pack) is None
    assert not (tmp_path / "outside").exists()


def test_corrupt_default_bundle_keeps_local_admin_override(tmp_path, monkeypatch):
    from apps.server import portraits
    filename = portraits.import_portrait(tmp_path, "Override Artist", Path("apps/web/icon-192.png"),
                                         creator="Administrator fixture")
    monkeypatch.setattr(portraits, "bundled_data", lambda: None)
    matched = portraits.catalogue_manifest(tmp_path, ["Override Artist", "Unknown"])
    assert portraits.get_art(matched, ["Override Artist", "Unknown"]) == {"Override Artist": filename}
    assert portraits.catalogue_asset_bytes(tmp_path, filename) == Path("apps/web/icon-192.png").read_bytes()
    assert portraits.catalogue_asset_bytes(tmp_path, "a" * 64 + ".webp") is None
