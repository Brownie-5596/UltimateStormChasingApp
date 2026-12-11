#!/usr/bin/env bash
# Runs an engine command on Linux: ./run.sh (start), ./run.sh login, ./run.sh test-ping, ./run.sh check ...
cd "$(dirname "$0")"
exec .venv/bin/python -m stormengine "${@:-run}"
