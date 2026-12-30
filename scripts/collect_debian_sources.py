"""Plan, fetch and verify exact Debian source packages for a reviewed image.

Input is the dpkg-query TSV from that exact image (binary name/version and
source name/version). Download mode requires an already configured, trusted
APT source index; it neither installs packages nor changes APT configuration.
Use a disposable build/review environment. The ledger is evidence only, not a
legal-compliance determination or permission to distribute the image.
"""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile
from urllib.parse import quote


PACKAGE = re.compile(r"[a-z0-9][a-z0-9+.-]*\Z")
VERSION = re.compile(r"[0-9][A-Za-z0-9.+:~\-]*\Z")
SHA256 = re.compile(r"[a-fA-F0-9]{64}\Z")


def load_inventory(path):
    groups = {}
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        parts = line.split("\t")
        if len(parts) != 4:
            raise ValueError(f"Invalid inventory row {number}")
        binary, binary_version, source, version = parts
        if (not binary or not VERSION.fullmatch(binary_version)
                or not PACKAGE.fullmatch(source) or not VERSION.fullmatch(version)):
            raise ValueError(f"Invalid or missing package/version on row {number}")
        key = source, version
        groups.setdefault(key, set()).add((binary, binary_version))
    if not groups:
        raise ValueError("Package inventory must not be empty")
    return groups


def sha256(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def verify_source(directory, source, version):
    """Verify exact identity and all files listed by a single Debian .dsc."""
    descriptors = list(directory.glob("*.dsc"))
    if len(descriptors) != 1 or descriptors[0].is_symlink() or not descriptors[0].is_file():
        raise ValueError("Expected exactly one regular source descriptor")
    dsc = descriptors[0]
    fields = {}
    current = None
    for line in dsc.read_text(encoding="utf-8").splitlines():
        if line.startswith("-----BEGIN PGP SIGNATURE-----"):
            break
        if line.startswith((" ", "\t")) and current:
            fields[current] += "\n" + line.strip()
        elif ":" in line and not line.startswith("-"):
            current, value = line.split(":", 1)
            if current in fields:
                raise ValueError(f"Duplicate .dsc field {current}")
            fields[current] = value.strip()
        else:
            current = None
    if fields.get("Source") != source or fields.get("Version") != version:
        raise ValueError("Descriptor source/version does not match binary inventory")
    files = [{"name": dsc.name, "bytes": dsc.stat().st_size, "sha256": sha256(dsc)}]
    seen = {dsc.name}
    for line in fields.get("Checksums-Sha256", "").splitlines():
        if not line.strip():
            continue
        columns = line.split()
        if len(columns) != 3:
            raise ValueError("Invalid SHA256 file record in .dsc")
        digest, size, name = columns
        if (not SHA256.fullmatch(digest) or not size.isdecimal() or not name
                or Path(name).name != name or name in (".", "..") or name in seen):
            raise ValueError(f"Invalid or duplicate .dsc file record: {name}")
        seen.add(name)
        path = directory / name
        if not path.is_file() or path.is_symlink() or path.stat().st_size != int(size):
            raise ValueError(f"Missing or wrong-size source file: {name}")
        if sha256(path) != digest.lower():
            raise ValueError(f"SHA256 mismatch: {name}")
        files.append({"name": name, "bytes": int(size), "sha256": digest.lower()})
    if len(files) < 2:
        raise ValueError("Descriptor has no SHA256-listed source files")
    # A truncated SHA256 section can look self-consistent when the missing
    # archive is also absent from disk. Cross-check the other declared lists.
    verified = {entry["name"]: entry["bytes"] for entry in files[1:]}
    for field in ("Files", "Checksums-Sha1"):
        if field not in fields:
            continue
        listed = {}
        for line in fields[field].splitlines():
            if not line.strip():
                continue
            columns = line.split()
            if len(columns) != 3 or not columns[1].isdecimal() or columns[2] in listed:
                raise ValueError(f"Invalid or duplicate record in {field}")
            listed[columns[2]] = int(columns[1])
        if listed != verified:
            raise ValueError(f"{field} does not match the SHA256 source file list")
    if {p.name for p in directory.iterdir()} != seen:
        raise ValueError("Unexpected extra files in source package directory")
    return files


def fetch_source(output, source, version):
    target = output / source / version
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists():
        return verify_source(target, source, version), target
    with tempfile.TemporaryDirectory(prefix="source-download-", dir=target.parent) as temp:
        stage = Path(temp)
        subprocess.run(["apt-get", "source", "--download-only", "--only-source", f"{source}={version}"],
                       cwd=stage, check=True, stdout=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
        files = verify_source(stage, source, version)
        stage.rename(target)
    return files, target


def collect(inventory, output, packages=None, download=False):
    groups = load_inventory(inventory)
    requested = set(packages or [])
    known = {source for source, _ in groups}
    if requested - known:
        raise ValueError(f"Requested source package not in image: {', '.join(sorted(requested - known))}")
    selected = 0
    rows = []
    for (source, version), binaries in sorted(groups.items()):
        row = {"source": source, "version": version,
               "binary_packages": [{"name": n, "version": v} for n, v in sorted(binaries)],
               "snapshot_lookup": f"https://snapshot.debian.org/package/{quote(source, safe='')}/{quote(version, safe='')}/"}
        if requested and source not in requested:
            row["status"] = "not-selected"
        else:
            selected += 1
            row["status"] = "planned"
            if download:
                try:
                    files, target = fetch_source(output, source, version)
                    row.update(status="verified-files", directory=str(target.relative_to(output)), files=files)
                except (ValueError, OSError, subprocess.SubprocessError) as exc:
                    row.update(status="missing-or-unverified", error=str(exc))
        rows.append(row)
    verified = sum(row["status"] == "verified-files" for row in rows)
    return {"scope": "Debian packages only; Python/runtime/third-party sources and legal review are separate",
            "inventory_sha256": sha256(inventory), "source_versions_total": len(rows),
            "selected": selected, "verified_files": verified,
            "complete_debian_file_coverage": verified == len(rows), "packages": rows}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("inventory", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--package", action="append", help="Source package name; repeat for a partial trial")
    parser.add_argument("--download", action="store_true", help="Use trusted configured APT sources; otherwise only produce a plan")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    ledger = collect(args.inventory, args.output, args.package, args.download)
    (args.output / "debian-source-ledger.json").write_text(json.dumps(ledger, indent=2) + "\n", encoding="utf-8")
    print(f"Debian source versions: {ledger['source_versions_total']}; selected {ledger['selected']}; verified files {ledger['verified_files']}")
    if args.download and ledger["verified_files"] != ledger["selected"]:
        raise SystemExit("Source collection incomplete; inspect ledger and review exact snapshot versions. Never substitute newer releases.")


if __name__ == "__main__":
    main()
