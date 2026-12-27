#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Allow Sleep
# @raycast.mode silent
# @raycast.description End the keep-awake session and allow normal sleep.

exec /bin/bash "$(/usr/bin/dirname "$0")/../sleep/set-lid-sleep.sh" 0
