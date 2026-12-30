"""Inventory Python distribution metadata and license texts from the running image.

This is evidence for review, not a declaration of license compliance.
Run inside the exact image being considered for distribution.
"""
import importlib.metadata as metadata
import json
import re
from pathlib import Path
import sys
import sysconfig
import tarfile


def collect(output):
    inventory = []
    with tarfile.open(output, mode="w:gz") as archive:
        for dist in sorted(metadata.distributions(), key=lambda d: d.metadata["Name"].casefold()):
            name, version = dist.metadata["Name"], dist.version
            files = []
            native_files = []
            for entry in dist.files or []:
                # The entire dist-info license directory may contain component
                # notices whose filenames are not literally LICENSE.
                parts = [part.casefold() for part in entry.parts]
                basename = parts[-1] if parts else ""
                if basename.endswith((".a", ".dylib", ".dll", ".pyd")) or re.search(r"\.so(?:\.|$)", basename):
                    native_files.append(str(entry))
                if ("licenses" in parts or basename.startswith(("license", "copying", "notice", "copyright"))
                        or basename == "metadata" and any(part.endswith(".dist-info") for part in parts)):
                    path = Path(dist.locate_file(entry))
                    if path.is_file() and not path.is_symlink() and ".." not in entry.parts:
                        archive.add(path, arcname=f"packages/{name}-{version}/{entry}", recursive=False)
                        files.append(str(entry))
            inventory.append({"name": name, "version": version,
                              "license_expression": dist.metadata.get("License-Expression"),
                              "license": dist.metadata.get("License"),
                              "license_files": sorted(files),
                              "native_files_for_review": sorted(native_files)})
        python_license = Path(sysconfig.get_path("stdlib")) / "LICENSE.txt"
        if python_license.is_file():
            archive.add(python_license, arcname="python/LICENSE.txt", recursive=False)
    return inventory


if __name__ == "__main__":
    print(json.dumps(collect(sys.argv[1]), indent=2))
