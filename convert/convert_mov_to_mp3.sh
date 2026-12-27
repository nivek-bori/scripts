#!/usr/bin/env bash

set -euo pipefail

usage() {
    echo "Usage: $0 [-r] <file-or-directory>..."
    exit 1
}

RECURSIVE=false
if [ "${1:-}" = "-r" ]; then
    RECURSIVE=true
    shift
fi
[ "$#" -ge 1 ] || usage

if ! command -v ffmpeg >/dev/null 2>&1; then
    echo "Error: ffmpeg is not installed or not available in PATH"
    exit 1
fi

converted=0
skipped=0
failed=0

# Converts one MOV to an MP3 next to it and deletes the MOV once the MP3 exists.
convert_file() {
    local input_file="$1" extension output_file
    extension="$(printf '%s' "${input_file##*.}" | tr '[:upper:]' '[:lower:]')"

    if [ "$extension" != "mov" ]; then
        echo "Skipping unsupported file:"
        echo "  $input_file"
        skipped=$((skipped + 1))
        return 0
    fi

    output_file="${input_file%.*}.mp3"

    # If a valid MP3 already exists, just remove the MOV
    if [ -s "$output_file" ]; then
        echo "MP3 already exists, deleting MOV:"
        echo "  $input_file"
        rm -- "$input_file"
        converted=$((converted + 1))
        return 0
    fi

    echo "Converting MOV:"
    echo "  $input_file"
    echo "  -> $output_file"

    local status=0
    # -nostdin keeps ffmpeg from swallowing the file list this loop reads.
    ffmpeg \
        -nostdin \
        -hide_banner \
        -loglevel error \
        -y \
        -i "$input_file" \
        -map 0:a:0 \
        -vn \
        -c:a libmp3lame \
        -b:a 192k \
        -map_metadata 0 \
        "$output_file" || status=$?

    if [ "$status" -eq 0 ] && [ -s "$output_file" ]; then
        echo "Deleting original:"
        echo "  $input_file"
        rm -- "$input_file"
        converted=$((converted + 1))
    else
        echo "Error: output was not created successfully:"
        echo "  $output_file"
        rm -f -- "$output_file"
        failed=$((failed + 1))
    fi
}

for target in "$@"; do
    if [ -d "$target" ]; then
        FIND_ARGS=("$target")
        $RECURSIVE || FIND_ARGS+=(-maxdepth 1)
        while IFS= read -r -d '' input_file; do
            convert_file "$input_file"
        done < <(find "${FIND_ARGS[@]}" -type f -iname "*.mov" -print0)
    elif [ -f "$target" ]; then
        convert_file "$target"
    else
        echo "Error: not a file or directory:"
        echo "  $target"
        failed=$((failed + 1))
    fi
done

# Raycast's compact mode shows only this last line.
if [ "$failed" -gt 0 ]; then
    echo "Converted $converted, failed $failed."
    exit 1
elif [ "$converted" -eq 0 ]; then
    echo "No MOV files to convert."
    exit 1
elif [ "$converted" -eq 1 ]; then
    echo "Converted 1 file."
else
    echo "Converted $converted files."
fi
