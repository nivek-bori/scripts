#!/bin/bash
# @raycast.schemaVersion 1
# @raycast.title Pause MyDay
# @raycast.mode compact
# @raycast.icon myday.png
# @raycast.argument1 { "type": "text", "placeholder": "Hours", "optional": true }
# @raycast.argument2 { "type": "text", "placeholder": "Minutes", "optional": true }

hours=${1:-0}
minutes=${2:-0}
if [[ $# -gt 2 || ! $hours =~ ^[0-9]{1,5}$ || ! $minutes =~ ^[0-9]{1,5}$ ]]; then
  echo "Enter whole numbers for Hours and Minutes."
  exit 1
fi

total=$((10#$hours * 60 + 10#$minutes))
if (( total == 0 )); then
  echo "Enter at least one minute."
  exit 1
elif (( total > 10080 )); then
  echo "Maximum pause is 7 days."
  exit 1
fi

socket="$HOME/Library/Application Support/Myday/myday.pause/command"
if [[ ! -S "$socket" ]]; then
  echo "Open a version of MyDay that supports timed pause."
  exit 1
fi

reply=$(printf '%sm\n' "$total" | /usr/bin/nc -U -w 15 "$socket" 2>/dev/null) || reply=
case "$reply" in
  "MyDay paused until "*) echo "$reply" ;;
  "Maximum pause is 7 days.") echo "$reply"; exit 1 ;;
  *) echo "Pause unconfirmed. Check MyDay before continuing."; exit 1 ;;
esac
