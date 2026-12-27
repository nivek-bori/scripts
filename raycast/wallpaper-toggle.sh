#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Toggle Wallpaper
# @raycast.mode compact
# @raycast.packageName Wallpaper
# @raycast.description Toggle between the native Macintosh and Sonoma Evening wallpapers.

set -e
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
exec /usr/bin/python3 "$script_dir/wallpaper/toggle.py" "$@"
