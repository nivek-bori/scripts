#!/bin/sh
# Isolated live check of the time trigger: starts a throwaway Hammerspoon whose only configuration is a private init.lua
# (through -MJConfigFile), runs trigger/tests/live_clock.lua in it, and quits. Kevin's own configuration is never read.
# It ends only the process it started, by the pid that process logs on its SENTINEL line.
#   sh trigger/tests/live_clock.sh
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
-- Throwaway configuration for one live clock run.
FOCUS_LIVE_DIR = [==[$dir]==]
FOCUS_ROOT = [==[$root]==]
dofile(FOCUS_ROOT .. "/trigger/tests/live_clock.lua")
EOF

own_pid() {    # the pid from the SENTINEL line, or else the one Hammerspoon started with this run's init.lua
  pid=$(sed -n 's/^SENTINEL pid=\([0-9][0-9]*\)$/\1/p' "$log" 2>/dev/null | head -n 1)
  if [ -z "$pid" ]; then pid=$(pgrep -f -- "-MJConfigFile $dir/init.lua" 2>/dev/null | head -n 1); fi
  echo "$pid"
}

finish() {    # $1: exit status
  echo "--- log (live clock) ---"
  cat "$log"
  pid=$(own_pid)
  if [ -n "$pid" ]; then
    tries=0
    while kill -0 "$pid" 2>/dev/null && [ "$tries" -lt 10 ]; do sleep 0.2; tries=$((tries + 1)); done
    if kill -0 "$pid" 2>/dev/null; then
      case "$(ps -p "$pid" -o comm= 2>/dev/null)" in
        *Hammerspoon*) kill "$pid" ;;
      esac
      tries=0
      while kill -0 "$pid" 2>/dev/null && [ "$tries" -lt 25 ]; do sleep 0.2; tries=$((tries + 1)); done
    fi
    if kill -0 "$pid" 2>/dev/null; then echo "The throwaway Hammerspoon (pid $pid) is still running." >&2; set -- 1; fi
  fi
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
