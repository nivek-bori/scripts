#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Move to Next Desktop
# @raycast.mode silent
# @raycast.packageName Window Management
# @raycast.description Move the focused window to the desktop on the right, creating one if needed.

exec /bin/bash "$(/usr/bin/dirname "$0")/move-desktop.sh" next
