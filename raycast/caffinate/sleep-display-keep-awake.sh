#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Feign Sleep
# @raycast.mode silent
# @raycast.argument1 { "type": "text", "placeholder": "Hours", "optional": true }
# @raycast.argument2 { "type": "text", "placeholder": "Minutes", "optional": true }
# @raycast.description Sleep the display now and prevent idle system sleep for the given duration.

hours=${1:-0}
minutes=${2:-0}
if [[ ! $hours =~ ^[0-9]{1,9}$ || ! $minutes =~ ^[0-9]{1,9}$ ]]; then
  echo "Enter hours and minutes as whole numbers of up to 9 digits each."
  exit 1
fi

seconds=$((10#$hours * 3600 + 10#$minutes * 60))
if (( seconds == 0 )); then
  echo "Enter at least one minute."
  exit 1
fi
if (( seconds > 2147483647 )); then
  echo "The duration exceeds the macOS timer limit."
  exit 1
fi

/usr/bin/nohup /usr/bin/caffeinate -i -t "$seconds" </dev/null >/dev/null 2>&1 &
timer_pid=$!
if ! /usr/bin/pmset displaysleepnow; then
  kill "$timer_pid" 2>/dev/null
  echo "macOS could not put the display to sleep."
  exit 1
fi

echo "Keeping Mac awake for $((seconds / 3600))h $((seconds / 60 % 60))m."
