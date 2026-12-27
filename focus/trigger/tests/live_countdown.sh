#!/bin/sh
# View-only live check of the grace countdown window: starts a second, throwaway Hammerspoon beside the running one,
# whose only configuration is a private init.lua that loads trigger/tests/live_countdown.lua. Ends only its own pid.
#   sh trigger/tests/live_countdown.sh
set -u

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
dir=$(mktemp -d /tmp/focus-live-XXXXXX)
log="$dir/log.txt"
: > "$log"
pgrep -x Hammerspoon | sort > "$dir/before"

cat > "$dir/init.lua" <<EOF
-- Throwaway configuration for one live countdown check.
FOCUS_LIVE_DIR = [==[$dir]==]
FOCUS_ROOT = [==[$root]==]
dofile(FOCUS_ROOT .. "/trigger/tests/live_countdown.lua")
EOF

pid=
finish() {    # $1: exit status
  echo "--- log ---"
  cat "$log"
  # Only ever the new pid, and only while its arguments still name this run's init.lua.
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && ps -o args= -p "$pid" | grep -qF "$dir/init.lua"; then
    kill "$pid"
    tries=0
    while kill -0 "$pid" 2>/dev/null && [ "$tries" -lt 25 ]; do sleep 0.2; tries=$((tries + 1)); done
  fi
  alive=yes
  for before in $(cat "$dir/before"); do
    if kill -0 "$before" 2>/dev/null; then echo "Hammerspoon $before (running before) is still running."
    else echo "Hammerspoon $before (running before) is NOT running." >&2; alive=no; fi
  done
  [ -s "$dir/before" ] || echo "No Hammerspoon was running before."
  rm -rf "$dir"
  [ "$alive" = yes ] || exit 1
  exit "$1"
}

open -g -n -a /Applications/Hammerspoon.app --args -MJConfigFile "$dir/init.lua"

# The new process: the one pid in "after" that was not in "before". The only process this script may signal.
tries=0
while :; do
  pgrep -x Hammerspoon | sort > "$dir/after"
  new=$(comm -13 "$dir/before" "$dir/after")
  if [ -n "$new" ] && [ "$(printf '%s\n' "$new" | wc -l | tr -d ' ')" = 1 ]; then pid=$new; break; fi
  tries=$((tries + 1))
  if [ "$tries" -gt 25 ]; then echo "No single new Hammerspoon within 5 seconds (found: ${new:-none})." >&2; finish 1; fi
  sleep 0.2
done
echo "Throwaway Hammerspoon: pid $pid"

tries=0
until grep -q "^SENTINEL pid=$pid\$" "$log" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 25 ]; then
    echo "No SENTINEL from pid $pid within 5 seconds: the configuration override did not take." >&2
    finish 1
  fi
  sleep 0.2
done

tries=0
until grep -q '^EXIT' "$log" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 100 ]; then break; fi
  sleep 0.2
done
sleep 0.5    # let the 0.3 s exit timer run

status=0
grep -q '^EXIT' "$log" || { echo "No EXIT within 20 seconds." >&2; status=1; }
if grep -q '^FAIL\|^ERROR' "$log"; then status=1; fi
finish "$status"
