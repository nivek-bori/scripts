#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Feign Sleep
# @raycast.mode silent
# @raycast.argument1 { "type": "text", "placeholder": "Hours", "optional": true }
# @raycast.argument2 { "type": "text", "placeholder": "Minutes", "optional": true }
# @raycast.description Sleep the display now and prevent idle system sleep for the given duration.

exec /bin/bash "$(/usr/bin/dirname "$0")/../sleep/set-lid-sleep.sh" display "$@"
