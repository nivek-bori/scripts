#!/bin/bash
set -euo pipefail

case "${1:-}" in
    next|previous) direction="$1" ;;
    *) printf '%s\n' 'Expected next or previous.'; exit 2 ;;
esac

script_dir="$(cd -- "$(/usr/bin/dirname "$0")" && pwd -P)"
lua_path="$(printf '%s' "$script_dir/move-desktop.lua" | /usr/bin/base64)"

if ! result="$(/usr/bin/osascript - "$lua_path" "$direction" <<'APPLESCRIPT'
on run argv
    set startCode to "return assert(loadfile(hs.base64.decode('" & item 1 of argv & "')))('" & item 2 of argv & "')"
    set pollCode to "local job = raycastDesktopMove; if not job then return 'error:Desktop move was interrupted.' end; if not job.result then return 'pending' end; raycastDesktopMove = nil; return job.result"

    tell application "/Applications/Hammerspoon.app"
        set moveResult to «event HmSpEXEC» startCode
        repeat 80 times
            if moveResult is not "pending" then return moveResult
            delay 0.2
            set moveResult to «event HmSpEXEC» pollCode
        end repeat
    end tell

    return "error:Desktop move timed out."
end run
APPLESCRIPT
)"; then
    printf '%s\n' 'Could not contact Hammerspoon. Check its AppleScript setting and Raycast’s Automation access.'
    exit 1
fi

case "$result" in
    ok:*) printf '%s\n' "${result#ok:}" ;;
    error:*) printf '%s\n' "${result#error:}"; exit 1 ;;
    *) printf '%s\n' "${result:-Hammerspoon returned no result.}"; exit 1 ;;
esac
