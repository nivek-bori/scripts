#!/bin/sh
# Runs every test of the eye check with its own Python environment. Needs no network.
HERE=$(cd "$(dirname "$0")" && pwd)
PY="$HERE/../.venv/bin/python"
[ -x "$PY" ] || { echo "tests/run.sh: run verifier/setup.sh first" >&2; exit 1; }
cd "$HERE" && "$PY" -B -m unittest discover -s "$HERE" -p 'test_*.py' -v
