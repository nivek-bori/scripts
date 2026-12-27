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

if ! command -v sips >/dev/null 2>&1; then
    echo "Error: sips is not available"
    exit 1
fi

converted=0
skipped=0
failed=0

# Converts one file next to itself and deletes the original once the output exists.
convert_file() {
    local input_file="$1" extension output_file label
    extension="$(printf '%s' "${input_file##*.}" | tr '[:upper:]' '[:lower:]')"

    case "$extension" in
        mov)
            label="MOV"
            output_file="${input_file%.*}.mp4"
            ;;
        heic)
            label="HEIC"
            output_file="${input_file%.*}.png"
            ;;
        *)
            echo "Skipping unsupported file:"
            echo "  $input_file"
            skipped=$((skipped + 1))
            return 0
            ;;
    esac

    if [ -s "$output_file" ]; then
        echo "${output_file##*.} already exists, deleting $label:"
        echo "  $input_file"
        rm -- "$input_file"
        converted=$((converted + 1))
        return 0
    fi

    echo "Converting $label:"
    echo "  $input_file"
    echo "  -> $output_file"

    local status=0
    if [ "$label" = "MOV" ]; then
        # -nostdin keeps ffmpeg from swallowing the file list this loop reads.
        ffmpeg \
            -nostdin \
            -hide_banner \
            -loglevel error \
            -y \
            -i "$input_file" \
            -c:v libx264 \
            -crf 23 \
            -preset medium \
            -c:a aac \
            -b:a 192k \
            "$output_file" || status=$?
    else
        sips \
            -s format png \
            "$input_file" \
            --out "$output_file" \
            >/dev/null || status=$?
    fi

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
        done < <(find "${FIND_ARGS[@]}" -type f \( -iname "*.mov" -o -iname "*.heic" \) -print0)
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
    echo "No MOV or HEIC files to convert."
    exit 1
elif [ "$converted" -eq 1 ]; then
    echo "Converted 1 file."
else
    echo "Converted $converted files."
fi
