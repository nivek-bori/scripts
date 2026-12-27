#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Prevent Sleep
# @raycast.mode silent
# @raycast.description Keep the Mac awake, even with the lid closed; the display follows its normal timeout. Leave both fields blank to run until stopped.
# @raycast.argument1 { "type": "text", "placeholder": "Hours", "optional": true }
# @raycast.argument2 { "type": "text", "placeholder": "Minutes", "optional": true }

exec /bin/bash "$(/usr/bin/dirname "$0")/../sleep/set-lid-sleep.sh" 1 "$@"
