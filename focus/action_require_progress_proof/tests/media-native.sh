#!/bin/sh
# Builds the media helper and runs its sampler on generated media only. Requires ffmpeg and Python 3 for fixtures.
# It never records the screen: a shell is not Hammerspoon, and macOS would ask Kevin for permission.
set -eu

source_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d "${FOCUS_MEDIA_TEST_DIR:-${TMPDIR:-/tmp}}/native-media.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
/bin/sh "$source_dir/native/build.sh"
app="$source_dir/.build/FocusProofMedia.app"
/usr/bin/codesign --verify --strict "$app"
if /usr/libexec/PlistBuddy -c 'Print :NSCameraUsageDescription' "$app/Contents/Info.plist" >/dev/null 2>&1; then
  echo 'The media helper must not ask for the camera.' >&2
  exit 1
fi
helper="$app/Contents/MacOS/FocusProofMedia"

mkdir "$scratch/frames" "$scratch/invalid-frames"
ffmpeg -hide_banner -loglevel error -f lavfi -i 'testsrc2=size=320x240:rate=12' \
  -t 12 -an -c:v libx264 "$scratch/video.mp4"
before=$(shasum -a 256 "$scratch/video.mp4")
"$helper" sample "$scratch/video.mp4" "$scratch/frames" > "$scratch/result.json"
[ "$before" = "$(shasum -a 256 "$scratch/video.mp4")" ]

python3 - "$scratch" <<'PY'
import hashlib
import json
import pathlib
import struct
import sys

root = pathlib.Path(sys.argv[1])
metadata = json.loads((root / 'result.json').read_text())
assert metadata['count'] == 6 and abs(metadata['duration'] - 12) < 0.1, metadata
frames = [(root / 'frames' / f'frame-{index}.png').read_bytes() for index in range(1, 7)]
assert len({hashlib.sha256(frame).digest() for frame in frames}) == 6
for frame in frames:
    assert frame.startswith(b'\x89PNG\r\n\x1a\n')
    assert struct.unpack('>II', frame[16:24]) == (320, 240)
PY

printf 'This is not a video.' > "$scratch/invalid.mp4"
status=0
"$helper" sample "$scratch/invalid.mp4" "$scratch/invalid-frames" || status=$?
[ "$status" -eq 5 ]
[ -z "$(ls -A "$scratch/invalid-frames")" ]

# record-screen with bad arguments refuses before touching ScreenCaptureKit.
for args in "record-screen" "record-screen $scratch" "record-screen $scratch main" "record-screen $scratch 1 extra" "record $scratch"; do
  status=0
  # shellcheck disable=SC2086
  "$helper" $args || status=$?
  [ "$status" -ne 0 ] || { echo "Expected a refusal for: $args" >&2; exit 1; }
done
[ ! -e "$scratch/recording.mov" ]

printf '%s\n' 'media-native: signed helper, no camera, six distinct frames, measured duration, invalid movie rejection, and record-screen argument checks passed'
