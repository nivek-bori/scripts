#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Reload Spotify
# @raycast.mode compact

# Optional parameters:
# @raycast.icon Icon.Music

# Documentation:
# @raycast.author nivek_bori
# @raycast.authorURL https://raycast.com/nivek_bori

LOCAL_SCRIPT_PATH="/Users/kevinboriboonsomsin/Github/scripts/spotify/run_spiced_spotify.sh"

if [[ -f "$LOCAL_SCRIPT_PATH" ]]; then
    LOG_FILE="${TMPDIR:-/tmp}/reload-spotify-${UID}.log"
    if bash "$LOCAL_SCRIPT_PATH" >"$LOG_FILE" 2>&1; then
        echo "Spotify reloaded with Spicetify"
    else
        echo "Reload failed, see $LOG_FILE"
        exit 1
    fi
else
    open "/Applications/Ghostty.app"
    echo -n "bash <(curl -sSL https://raw.githubusercontent.com/nivek-bori/scripts/refs/heads/main/run_spiced_spotify.sh) && spicetify backup apply && spicetify apply" | pbcopy
fi