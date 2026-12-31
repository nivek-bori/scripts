#!/bin/bash
# @raycast.schemaVersion 1
# @raycast.title Pause MyDay
# @raycast.mode compact
# @raycast.argument1 { "type": "text", "placeholder": "15m or 2h" }

if [[ $# != 1 || ! $1 =~ ^[1-9][0-9]{0,4}[mh]$ ]]; then
  echo "Enter minutes or hours, e.g. 15m or 2h (maximum 7 days)."
  exit 1
fi

socket="$HOME/Library/Application Support/Myday/myday.pause/command"
if [[ ! -S "$socket" ]]; then
  echo "Open a version of MyDay that supports timed pause."
  exit 1
fi

reply=$(printf '%s\n' "$1" | /usr/bin/nc -U -w 15 "$socket" 2>/dev/null) || reply=
case "$reply" in
  "MyDay paused until "*) echo "$reply" ;;
  "Maximum pause is 7 days.") echo "$reply"; exit 1 ;;
  *) echo "Pause unconfirmed. Check MyDay before continuing."; exit 1 ;;
esac
