#!/usr/bin/env bash
# Setup for Linux (or macOS). Safe to run again.
set -euo pipefail
cd "$(dirname "$0")"
PY=${PYTHON:-python3}
"$PY" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' || { echo "Needs Python 3.11 or newer."; exit 1; }
[ -x .venv/bin/python ] || "$PY" -m venv .venv
.venv/bin/python -m pip install --upgrade pip >/dev/null
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python -m playwright install chromium || echo "(Backup browser not installed; fine if Google Chrome is installed.)"
.venv/bin/python -m stormengine init
.venv/bin/python -m stormengine check || true
.venv/bin/python -m stormengine phone-setup
echo "Setup finished. Start with ./run.sh"
