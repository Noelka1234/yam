"""Private, atomic JSON exports for the optional command-line tools."""

import json
from pathlib import Path
from tempfile import NamedTemporaryFile


def check_output(path, source=None):
    """Reject ambiguous destinations before reading music or extracting covers."""
    if path.is_symlink():
        raise ValueError("Choose a report output that is not a symbolic link.")
    if not path.exists():
        return
    if source is not None and path.samefile(source):
        raise ValueError("The output must be separate from the scanner input.")
    if not path.is_file() or path.suffix.lower() != ".json":
        raise ValueError("Refusing to overwrite an existing non-JSON report path.")
    if path.stat().st_nlink != 1:
        raise ValueError("Choose a report output without hard links.")


def write_report(path, data):
    # A failed export must leave the previous report usable. Creating the
    # temporary file beside the target keeps the rename on one filesystem.
    path.parent.mkdir(parents=True, exist_ok=True)
    file = NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False)
    temporary = Path(file.name)
    try:
        with file:
            json.dump(data, file, indent=4, ensure_ascii=False)
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)
