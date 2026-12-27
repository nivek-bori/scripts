#!/bin/sh
# Isolated live check of the one-screen proof window: starts a throwaway Hammerspoon whose only configuration is a private
# init.lua (through -MJConfigFile), runs action_require_progress_proof/tests/live_window.lua in it, and quits.
# Kevin's own configuration is never read. The panel is on screen for a few seconds. It refuses to run while any
# Hammerspoon is running, and only ever stops the one it started.
#   sh action_require_progress_proof/tests/live_window.sh preview-live
#   sh action_require_progress_proof/tests/live_window.sh resumed
set -u

scenario=${1:-}
case "$scenario" in
  preview-live|resumed) ;;
  *) echo "usage: sh action_require_progress_proof/tests/live_window.sh preview-live|resumed" >&2; exit 2 ;;
esac

if pgrep -x Hammerspoon >/dev/null 2>&1; then
  echo "Hammerspoon is already running; refusing to start a second one." >&2
  exit 2
fi

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
dir=$(mktemp -d /tmp/focus-live-XXXXXX)
log="$dir/log.txt"
: > "$log"
pid=

cat > "$dir/init.lua" <<EOF
-- Throwaway configuration for one live window check.
FOCUS_LIVE_DIR = [==[$dir]==]
FOCUS_LIVE_SCENARIO = [==[$scenario]==]
FOCUS_ROOT = [==[$root]==]
dofile(FOCUS_ROOT .. "/action_require_progress_proof/tests/live_window.lua")
EOF

finish() {    # $1: exit status
  echo "--- log ($scenario) ---"
  cat "$log"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then kill "$pid"; fi
  tries=0
  while [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ "$tries" -lt 25 ]; do sleep 0.2; tries=$((tries + 1)); done
  if [ -f "$dir/snapshot.png" ]; then
    shot=/tmp/focus-proof-one-screen.png
    [ "$scenario" = resumed ] && shot=/tmp/focus-proof-one-screen-resumed.png
    cp "$dir/snapshot.png" "$shot"
    echo "snapshot: $shot"
  fi
  rm -rf "$dir"
  exit "$1"
}

open -g -n -a /Applications/Hammerspoon.app --args -MJConfigFile "$dir/init.lua"
tries=0
while [ -z "$pid" ] && [ "$tries" -lt 25 ]; do    # none was running before, so this is the one just started
  pid=$(pgrep -x Hammerspoon | head -n 1)
  [ -n "$pid" ] || sleep 0.2
  tries=$((tries + 1))
done

tries=0
until grep -q SENTINEL "$log" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 25 ]; then
    echo "No SENTINEL within 5 seconds: the configuration override did not take." >&2
    finish 1
  fi
  sleep 0.2
done

tries=0
until grep -q '^EXIT' "$log" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 150 ]; then break; fi
  sleep 0.2
done
sleep 0.5    # let the 0.3 s exit timer run

status=0
grep -q '^EXIT' "$log" || { echo "No EXIT within 30 seconds." >&2; status=1; }
if grep -q '^FAIL\|^ERROR' "$log"; then status=1; fi
finish "$status"
