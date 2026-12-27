#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Youtube Download
# @raycast.mode compact

# Optional parameters:
# @raycast.icon 🎥
# @raycast.argument1 {"type": "text", "placeholder": "link"}

# Documentation:
# @raycast.author nivek

LINK=${1:-""}
YOUTUBE_URL='^https?://((www\.|m\.|music\.)?youtube\.com|youtu\.be|(www\.)?youtube-nocookie\.com)/[^/?#[:space:]][^[:space:]]*$'

shopt -s nocasematch
if [[ ! $LINK =~ $YOUTUBE_URL ]]; then
    printf '%s\n' 'Enter a valid YouTube link beginning with https:// or http://.' >&2
    exit 1
fi

if ! command -v yt-dlp >/dev/null 2>&1; then
    printf '%s\n' "yt-dlp was not found on PATH. Install it or add its install directory to Raycast's PATH." >&2
    exit 127
fi

yt-dlp -P "~/Downloads" -t mp4 -o "%(title)s - %(uploader)s.%(ext)s" "$LINK" || {
    status=$?
    if ! command -v ffmpeg >/dev/null 2>&1 || ! command -v ffprobe >/dev/null 2>&1; then
        printf '%s\n' "If merging failed, install FFmpeg and make sure ffmpeg and ffprobe are on Raycast's PATH." >&2
    fi
    exit "$status"
}
echo "Download of $LINK finished"
