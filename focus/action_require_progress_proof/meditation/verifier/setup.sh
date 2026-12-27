#!/bin/sh
# Prepares the private Python environment verify.py needs (.venv) and checks the model files.
# The only step of the eye check that uses the internet. Safe to run again; prints READY last.

HERE=$(cd "$(dirname "$0")" && pwd)
VENV="$HERE/.venv"
PY="$VENV/bin/python"
REQ="$HERE/requirements.txt"
LOG="$VENV/setup.log"
TMP="$VENV/models.tmp"

fail() {
  rm -f "$VENV/READY"
  echo "setup.sh: $1" >&2
  exit 1
}

[ -f "$REQ" ] || fail "requirements.txt is missing."
mkdir -p "$VENV" || fail "could not create $VENV."
WANT=$(shasum -a 256 "$REQ" | cut -d' ' -f1)

check_models() {
  # Every model listed in MODELS.md (lines "- File: `models/NAME`" and "- SHA-256: `HASH`") must match.
  [ -f "$HERE/MODELS.md" ] || fail "MODELS.md is missing."
  grep -E '^- (File|SHA-256):' "$HERE/MODELS.md" | sed -E 's/.*`([^`]+)`.*/\1/' | paste - - > "$TMP" \
    || fail "could not read MODELS.md."
  [ -s "$TMP" ] || { rm -f "$TMP"; fail "MODELS.md lists no model files."; }
  while read -r file hash; do
    [ -f "$HERE/$file" ] || { rm -f "$TMP"; fail "model file $file is missing."; }
    got=$(shasum -a 256 "$HERE/$file" | cut -d' ' -f1)
    [ "$got" = "$hash" ] || { rm -f "$TMP"; fail "model file $file does not match its SHA-256 in MODELS.md."; }
  done < "$TMP"
  rm -f "$TMP"
}

# Fast path: already set up for this requirements.txt.
if [ -f "$VENV/READY" ] && [ "$(cat "$VENV/READY")" = "$WANT" ] && [ -x "$PY" ]; then
  check_models
  echo READY
  exit 0
fi

rm -f "$VENV/READY"
if [ ! -x "$PY" ]; then
  /usr/bin/python3 -m venv "$VENV" > "$LOG" 2>&1 || fail "could not create the Python environment (see $LOG)."
fi
"$PY" -m pip install --no-cache-dir --disable-pip-version-check -q -r "$REQ" > "$LOG" 2>&1 \
  || fail "could not install the Python packages; check the internet connection (see $LOG)."
"$PY" -c "import cv2, numpy; cv2.FaceDetectorYN; cv2.dnn.readNetFromONNX" > "$LOG" 2>&1 \
  || fail "OpenCV or numpy does not import in the Python environment (see $LOG)."
check_models
rm -f "$LOG"
echo "$WANT" > "$VENV/READY" || fail "could not write $VENV/READY."
echo READY
