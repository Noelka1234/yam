"""Supply the debug iPhone fixture with an exact reviewed bundled portrait.

No internet, no real audio, no credentials. Song and release names are
fictional in the Dart fixture, rather than actual recordings by the artist.
"""
import argparse
import json
from pathlib import Path

from apps.server import portrait_archive, portraits
from apps.server.albums import key

ARTIST = "Kendrick Lamar"


def prepare(documents):
    documents = Path(documents)
    documents.mkdir(parents=True, exist_ok=True)
    source = Path(__file__).resolve().parents[3] / "portrait-packs" / "bundled"
    with portrait_archive.unpack(source) as folder:
        rows = portraits.manifest(folder, [ARTIST])
        name = rows[key(ARTIST)]["file"]
        image = portraits.asset_bytes(folder, name)
        credit = portraits.get_credits(rows, [ARTIST])[ARTIST]
        assert image and name.endswith(".webp") and all(
            credit.get(field) for field in ("title", "creator", "license", "license_url", "source", "changes")
        )
        (documents / "yam-preview-artist.webp").write_bytes(image)
        (documents / "yam-preview-artist.json").write_text(json.dumps({
            "name": ARTIST, "file": name, "credit": credit,
        }, ensure_ascii=False), encoding="utf-8")
        print(f"Prepared verified portrait for {ARTIST} ({name}); fictional fixture tracks only.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("documents")
    args = parser.parse_args()
    prepare(args.documents)
