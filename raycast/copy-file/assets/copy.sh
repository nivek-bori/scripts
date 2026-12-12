#!/bin/bash

set -euo pipefail

SOURCE_INPUT="${1:-$HOME/Downloads}"
TARGET_INPUT="${2:-}"

if [[ -z "$TARGET_INPUT" ]]; then
    echo "Error: provide a destination file or directory path." >&2
    exit 1
fi

# Raycast passes paths as literal strings, so expand the common home-directory forms.
expand_path() {
    case "$1" in
        '~')
            printf -v "$2" '%s' "$HOME"
            ;;
        '~/'*)
            printf -v "$2" '%s' "$HOME/${1#\~/}"
            ;;
        '$HOME')
            printf -v "$2" '%s' "$HOME"
            ;;
        '$HOME/'*)
            printf -v "$2" '%s' "$HOME/${1#\$HOME/}"
            ;;
        /*)
            printf -v "$2" '%s' "$1"
            ;;
        *)
            printf -v "$2" '%s' "$HOME/$1"
            ;;
    esac
}

expand_path "$SOURCE_INPUT" SOURCE_PATH
expand_path "$TARGET_INPUT" TARGET_PATH

if [[ ! -d "$SOURCE_PATH" && ! -f "$SOURCE_PATH" ]]; then
    echo "Error: source must be an existing file or directory: $SOURCE_PATH" >&2
    exit 1
fi

if [[ ! -d "$TARGET_PATH" && ! -f "$TARGET_PATH" ]]; then
    echo "Error: destination must be an existing file or directory: $TARGET_PATH" >&2
    exit 1
fi

if [[ -d "$SOURCE_PATH" ]]; then
    # Find the newest regular file directly inside the source directory.
    shopt -s nullglob dotglob
    LATEST_FILE=""
    LATEST_MTIME=0

    for CANDIDATE in "$SOURCE_PATH"/*; do
        [[ -f "$CANDIDATE" ]] || continue

        CANDIDATE_MTIME="$(stat -f '%m' "$CANDIDATE")"
        if [[ -z "$LATEST_FILE" ]] || (( CANDIDATE_MTIME > LATEST_MTIME )); then
            LATEST_FILE="$CANDIDATE"
            LATEST_MTIME="$CANDIDATE_MTIME"
        fi
    done
else
    LATEST_FILE="$SOURCE_PATH"
fi

if [[ -z "$LATEST_FILE" ]]; then
    echo "Error: no files found in $SOURCE_PATH" >&2
    exit 1
fi

FILE_NAME="${LATEST_FILE##*/}"
if [[ -d "$TARGET_PATH" ]]; then
    DESTINATION="$TARGET_PATH/$FILE_NAME"
else
    DESTINATION="$TARGET_PATH"
fi

if [[ -e "$DESTINATION" && "$LATEST_FILE" -ef "$DESTINATION" ]]; then
    echo "File is already at the destination: $DESTINATION"
    exit 0
fi

if [[ -d "$DESTINATION" && ! -L "$DESTINATION" ]]; then
    echo "Error: destination already contains a directory named $FILE_NAME." >&2
    exit 1
fi

# Publish the copy only after it is complete. Replacing the destination entry
# also leaves any file linked from that entry untouched.
STAGING_DIR="$(mktemp -d "${DESTINATION%/*}/.copy-file.XXXXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT
cp -pN "$LATEST_FILE" "$STAGING_DIR/file"
mv -fh "$STAGING_DIR/file" "$DESTINATION"
echo "Copied $FILE_NAME to $DESTINATION"
