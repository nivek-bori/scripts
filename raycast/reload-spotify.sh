#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Reload Spotify
# @raycast.mode compact
# @raycast.argument1 { "type": "dropdown", "placeholder": "Appearance", "optional": true, "data": [{ "title": "Default", "value": "default" }, { "title": "Text UI", "value": "textui" }] }

# Optional parameters:
# @raycast.icon Icon.Music

# Documentation:
# @raycast.author nivek_bori
# @raycast.authorURL https://raycast.com/nivek_bori

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../spotify" && pwd)/run_spiced_spotify.sh"
if [[ ! -f "$SCRIPT_PATH" ]]; then
    echo "Spotify setup script not found"
    exit 1
fi

LOG_FILE="${TMPDIR:-/tmp}/reload-spotify-${UID}.log"
if bash "$SCRIPT_PATH" "$@" >"$LOG_FILE" 2>&1; then
    echo "Spotify reloaded with ${1:-default} appearance"
else
    echo "Reload failed, see $LOG_FILE"
    exit 1
fi
