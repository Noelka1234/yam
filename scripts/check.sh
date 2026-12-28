#!/usr/bin/env bash
# Repository-local checks. Never installs packages or starts a Docker project.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  cat <<'HELP'
Usage: bash scripts/check.sh [quick|server|browser|all]
  quick    Bash syntax, player and static demo tests (default)
  server   Python suite, including isolated installer tests
  browser  Chromium workflows on temporary Yam servers
  all      Run the three groups above. Docker and mobile are separate.
See CONTRIBUTING.md for dependencies and single-test commands.
HELP
}

need() {
  command -v "$1" >/dev/null || {
    echo "Missing $1. See CONTRIBUTING.md for setup." >&2
    exit 1
  }
}

quick() {
  need node
  bash -n yam.sh
  for file in tests/*.mjs website/demo/demo.test.cjs; do
    echo "Running node $file"
    node "$file"
  done
}

python_tools() {
  need python
  need ffmpeg
  need ffprobe
  python -c 'import aiohttp, numpy, pytest, pytest_aiohttp, playwright' || {
    echo "Activate the development environment and install requirements-dev.txt." >&2
    exit 1
  }
}

browser() {
  # tests.browser includes albums_browser, glass and transitions.
  for file in tests/*_browser.py tests/browser.py; do
    [[ "$file" == tests/albums_browser.py ]] && continue
    module="${file##*/}"
    echo "Running python -m tests.${module%.py}"
    python -m "tests.${module%.py}"
  done
}

if (( $# > 1 )); then usage >&2; exit 2; fi
case "${1:-quick}" in
  quick) quick ;;
  server) python_tools; python -m pytest -q ;;
  browser) python_tools; browser ;;
  all) quick; python_tools; python -m pytest -q; browser ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
echo "Yam ${1:-quick} checks passed."
