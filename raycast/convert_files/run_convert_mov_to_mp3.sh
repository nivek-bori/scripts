#!/bin/bash

set -euo pipefail

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Convert MOV to MP3 Audio
# @raycast.mode compact

# Optional parameters:
# @raycast.icon Icon.BlankDocument
# @raycast.argument1 { "type": "text", "placeholder": "File or folder path, or Finder selection", "optional": true }
# @raycast.description Converts a MOV file, a folder of them, or the Finder selection to MP3 audio and deletes each original.

# Raycast does not always inherit the interactive shell's Homebrew PATH.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

CONVERTER_SCRIPT="$HOME/Github/scripts/convert/convert_mov_to_mp3.sh"
INPUT_PATH="${1:-}"

if [ ! -x "$CONVERTER_SCRIPT" ]; then
    echo "Error: converter script not found or not executable: $CONVERTER_SCRIPT" >&2
    exit 1
fi

TARGETS=()
if [ -n "$INPUT_PATH" ]; then
    case "$INPUT_PATH" in
        '$HOME')
            TARGETS=("$HOME")
            ;;
        '$HOME/'*)
            TARGETS=("$HOME/${INPUT_PATH#\$HOME/}")
            ;;
        '~')
            TARGETS=("$HOME")
            ;;
        '~/'*)
            TARGETS=("$HOME/${INPUT_PATH#\~/}")
            ;;
        /*)
            TARGETS=("$INPUT_PATH")
            ;;
        *)
            TARGETS=("$HOME/$INPUT_PATH")
            ;;
    esac

    if [ ! -e "${TARGETS[0]}" ]; then
        echo "Error: path does not exist: ${TARGETS[0]}" >&2
        exit 1
    fi
else
    # A blank path means the files and folders selected in Finder, and nothing else:
    # an empty selection is an error rather than a fallback to the open folder.
    # NUL separators preserve Finder paths containing spaces, commas, or newlines.
    while IFS= read -r -d '' SELECTED; do
        TARGETS+=("$SELECTED")
    done < <(/usr/bin/osascript <<'APPLESCRIPT'
set paths to ""
tell application "Finder"
    repeat with selectedItem in (get selection)
        set paths to paths & (POSIX path of (selectedItem as alias)) & (character id 0)
    end repeat
end tell
return paths
APPLESCRIPT
    )

    if [ "${#TARGETS[@]}" -eq 0 ]; then
        echo "Select files or folders in Finder, or enter a path." >&2
        exit 1
    fi
fi

"$CONVERTER_SCRIPT" "${TARGETS[@]}"
