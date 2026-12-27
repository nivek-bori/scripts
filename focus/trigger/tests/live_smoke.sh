#!/bin/sh
# Isolated live smoke test: starts a throwaway Hammerspoon whose only configuration is a private init.lua
# (through -MJConfigFile), runs trigger/tests/live_smoke.lua in it, and quits. Kevin's own configuration is never read.
#   sh trigger/tests/live_smoke.sh grace_trigger
#   sh trigger/tests/live_smoke.sh immediate_trigger
set -u

trigger=${1:-}
case "$trigger" in
  immediate_trigger|grace_trigger) ;;
  *) echo "usage: sh trigger/tests/live_smoke.sh immediate_trigger|grace_trigger" >&2; exit 2 ;;
esac

if pgrep -x Hammerspoon >/dev/null 2>&1; then
  echo "Hammerspoon is already running; refusing to start a second one." >&2
  exit 2
fi

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
dir=$(mktemp -d /tmp/focus-live-XXXXXX)
log="$dir/log.txt"
: > "$log"

cat > "$dir/init.lua" <<EOF
-- Throwaway configuration for one live smoke run.
FOCUS_LIVE_DIR = [==[$dir]==]
FOCUS_LIVE_TRIGGER = [==[$trigger]==]
FOCUS_ROOT = [==[$root]==]
dofile(FOCUS_ROOT .. "/trigger/tests/live_smoke.lua")
EOF

finish() {    # $1: exit status
  echo "--- log ($trigger) ---"
  cat "$log"
  if pgrep -x Hammerspoon >/dev/null 2>&1; then pkill -x Hammerspoon; fi
  tries=0
  while pgrep -x Hammerspoon >/dev/null 2>&1 && [ "$tries" -lt 25 ]; do sleep 0.2; tries=$((tries + 1)); done
  rm -rf "$dir"
  exit "$1"
}

open -g -n -a /Applications/Hammerspoon.app --args -MJConfigFile "$dir/init.lua"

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
