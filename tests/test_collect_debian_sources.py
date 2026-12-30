import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts.collect_debian_sources import collect, load_inventory, verify_source


class SourceCollectorTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.inventory = self.root / "packages.tsv"
        self.inventory.write_text("ffmpeg\t7:5.1.9-0+deb12u1\tffmpeg\t7:5.1.9-0+deb12u1\n"
                                  "libavcodec59:amd64\t7:5.1.9-0+deb12u1+b1\tffmpeg\t7:5.1.9-0+deb12u1\n"
                                  "libc6:amd64\t2.36-9+deb12u13\tglibc\t2.36-9+deb12u13\n")

    def generate_source(self, folder, version="7:5.1.9-0+deb12u1"):
        folder.mkdir(exist_ok=True)
        file = folder / "ffmpeg.orig.tar.xz"
        payload = b"synthetic example of source archive bytes"
        file.write_bytes(payload)
        digest = hashlib.sha256(payload).hexdigest()
        (folder / "ffmpeg.dsc").write_text(f"Source: ffmpeg\nVersion: {version}\nChecksums-Sha256:\n {digest} {len(payload)} {file.name}\n")
        return file

    def test_exact_source_dedup_plan(self):
        groups = load_inventory(self.inventory)
        self.assertEqual(len(groups), 2)
        self.assertEqual(len(groups[("ffmpeg", "7:5.1.9-0+deb12u1")]), 2)
        result = collect(self.inventory, self.root, ["ffmpeg"])
        self.assertEqual(result["selected"], 1)
        self.assertFalse(result["complete_debian_file_coverage"])
        self.assertEqual(result["packages"][0]["status"], "planned")
        self.assertIn("7%3A5.1.9", result["packages"][0]["snapshot_lookup"])
        with self.assertRaises(ValueError):
            collect(self.inventory, self.root, ["not-in-image"])

    def test_verify_exact_identity_and_checksum(self):
        folder = self.root / "good"
        file = self.generate_source(folder)
        self.assertEqual(len(verify_source(folder, "ffmpeg", "7:5.1.9-0+deb12u1")), 2)
        with self.assertRaises(ValueError):
            verify_source(folder, "ffmpeg", "7:5.1.10-0+deb12u1")
        file.write_bytes(b"corrupt")
        with self.assertRaises(ValueError):
            verify_source(folder, "ffmpeg", "7:5.1.9-0+deb12u1")

    def test_wrong_version_download_does_not_count(self):
        def fake_apt(command, cwd, **kwargs):
            self.assertEqual(command[-1], "ffmpeg=7:5.1.9-0+deb12u1")
            self.generate_source(cwd, "7:5.1.10-0+deb12u1")
        with patch("scripts.collect_debian_sources.subprocess.run", side_effect=fake_apt):
            result = collect(self.inventory, self.root / "out", ["ffmpeg"], download=True)
        self.assertEqual(result["verified_files"], 0)
        self.assertEqual(result["packages"][0]["status"], "missing-or-unverified")
        self.assertFalse((self.root / "out/ffmpeg/7:5.1.9-0+deb12u1").exists())

    def test_verified_partial_download_and_reuse(self):
        def fake_apt(command, cwd, **kwargs):
            self.generate_source(cwd)
        out = self.root / "out"
        with patch("scripts.collect_debian_sources.subprocess.run", side_effect=fake_apt) as fake:
            result = collect(self.inventory, out, ["ffmpeg"], download=True)
            result2 = collect(self.inventory, out, ["ffmpeg"], download=True)
        self.assertEqual(fake.call_count, 1)
        self.assertEqual(result, result2)
        self.assertEqual(result["verified_files"], 1)
        self.assertFalse(result["complete_debian_file_coverage"])

    def test_unsafe_inventory(self):
        self.inventory.write_text("name\t1.0\t../../etc\t1.0\n")
        with self.assertRaises(ValueError):
            load_inventory(self.inventory)

    def test_incomplete_sha256_list_cannot_mark_source_complete(self):
        folder = self.root / "source"
        archive = self.generate_source(folder)
        descriptor = folder / "ffmpeg.dsc"
        with descriptor.open("a") as out:
            out.write(f"Files:\n {'0' * 32} {archive.stat().st_size} {archive.name}\n")
        self.assertEqual(len(verify_source(folder, "ffmpeg", "7:5.1.9-0+deb12u1")), 2)
        with descriptor.open("a") as out:
            out.write(f" {'0' * 32} 123 missing-patch.tar.gz\n")
        with self.assertRaisesRegex(ValueError, "Files"):
            verify_source(folder, "ffmpeg", "7:5.1.9-0+deb12u1")
