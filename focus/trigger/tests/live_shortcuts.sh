#!/bin/sh
# Isolated live check of the test shortcuts: starts a throwaway Hammerspoon whose only configuration is a private
# init.lua, runs trigger/tests/live_shortcuts.lua in it (real hotkeys, posted key events), and ends only its own pid.
#   sh trigger/tests/live_shortcuts.sh
set -u

if pgrep -x Hammerspoon >/dev/null 2>&1; then
  echo "Hammerspoon is already running; refusing to start a second one." >&2
  exit 2
fi

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
dir=$(mktemp -d /tmp/focus-live-XXXXXX)
log="$dir/log.txt"
: > "$log"

cat > "$dir/init.lua" <<EOF
-- Throwaway configuration for one live shortcuts check.
FOCUS_LIVE_DIR = [==[$dir]==]
FOCUS_ROOT = [==[$root]==]
dofile(FOCUS_ROOT .. "/trigger/tests/live_shortcuts.lua")
EOF

pid=
finish() {    # $1: exit status
  echo "--- log ---"
  cat "$log"
  # Only ever the pid from its own SENTINEL line, and only while its arguments still name this run's init.lua.
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && ps -o args= -p "$pid" | grep -qF "$dir/init.lua"; then
    kill "$pid"
    tries=0
    while kill -0 "$pid" 2>/dev/null && [ "$tries" -lt 25 ]; do sleep 0.2; tries=$((tries + 1)); done
    if kill -0 "$pid" 2>/dev/null; then echo "The throwaway Hammerspoon $pid did not end." >&2; rm -rf "$dir"; exit 1; fi
  fi
  rm -rf "$dir"
  exit "$1"
}

open -g -n -a /Applications/Hammerspoon.app --args -MJConfigFile "$dir/init.lua"

tries=0
until grep -q '^SENTINEL pid=[0-9][0-9]*$' "$log" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 25 ]; then
    echo "No SENTINEL within 5 seconds: the configuration override did not take." >&2
    finish 1
  fi
  sleep 0.2
done
pid=$(sed -n 's/^SENTINEL pid=\([0-9][0-9]*\)$/\1/p' "$log" | head -n 1)
echo "Throwaway Hammerspoon: pid $pid"

tries=0
until grep -q '^EXIT' "$log" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 70 ]; then break; fi
  sleep 0.2
done
sleep 0.5    # let the 0.3 s exit timer run

status=0
grep -q '^EXIT' "$log" || { echo "No EXIT within 14 seconds." >&2; status=1; }
if grep -q '^FAIL\|^ERROR' "$log"; then status=1; fi
finish "$status"
