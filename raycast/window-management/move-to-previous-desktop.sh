#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Move to Previous Desktop
# @raycast.mode silent
# @raycast.packageName Window Management
# @raycast.description Move the focused window to the desktop on the left, creating one if needed.

exec /bin/bash "$(/usr/bin/dirname "$0")/move-desktop.sh" previous
